import AVFoundation
import TextMouthBase
import TextMouthParsers

extension AudioEditList {
    /// Compare the applied edits and their base. Storage rounds dates,
    /// and the editor keeps its own markers independently of the audio.
    func matchesPreview(_ preview: AudioEditList) -> Bool {
        file.checksum == preview.file.checksum && original?.file == preview.original?.file
            && original?.sections == preview.original?.sections && baseCursor == preview.baseCursor
            && appliedEntries.elementsEqual(preview.appliedEntries, by: { $0.id == $1.id && $0.edit == $1.edit })
    }
}

/// Renders the edits of one audio file of a book into that file, replacing
/// it (FR04): what saving in the editor does. The library model runs it off
/// the main thread, as storage work, while it holds a use of the book
/// (`LibraryViewModel.saveAudioEdits`), and then publishes the book's new
/// file, content index, and fingerprint.
///
/// The steps, each safe to stop after:
///
/// 1. Under the edit history's lock: an imported file never rendered into,
///    under a policy that keeps originals, has its original kept first, a
///    clone of the file as it is (`AudioEditPackage.keepOriginal`).
/// 2. The edits not yet in the audio they start from are applied to it, and
///    the result is rendered into a hidden file beside the book's file, in
///    the file's own format wherever TextMouth can write it
///    (`AudioRenderFormat.inPlace`).
/// 3. The rendered file is read back: it must open as audio and last as
///    long as the edits say, to within a few milliseconds.
/// 4. Under the lock again: the list notes the save, naming the file in place
///    and the rendered one by their checksums, with the edits each holds
///    (B260). Then the rendered one takes the place of the book's file in one
///    step: an atomic replace under the same name, or, for a format of another
///    extension, a move to the new name, the old file staying until the book's
///    record names the new one (the caller removes it).
/// 5. The caller, once the book's record describes the file, notes that the
///    save is finished (`AudioEditHistoryStore.finishSave`).
///
/// A stop between 4 and 5 leaves the note, and whoever looks at the list next
/// is told what the file that is in place holds. So an edit is never made
/// twice in the only copy of a recording. A render of a list whose save is
/// only to be finished gives the file as it is.
enum AudioEditBookRender {
    /// What to render.
    struct Request: Sendable {
        /// The book's package.
        var package: URL
        /// The book's file, by its path inside the package: a recording's
        /// take is the original of this file (`AudioEditHistoryStore`).
        let bookFile: String
        /// The audio file to render, by its path inside the package.
        let audioFile: String
        /// The global original policy, which the book's own may override.
        let globalPolicy: AudioOriginalPolicy
        /// The tags the rendered file gets.
        let metadata: AudioRenderMetadata
        /// This Mac's scratch folder for the book (`AudioEditScratch`).
        let scratch: URL
        /// Makes what renders filters and gain changes for edits whose
        /// stretches come from the sources given; nil refuses them.
        let makeProcessor: AudioEditProcessorFactory
        /// The installed ffmpeg TextMouth may use, which writes an MP3
        /// book's file should the LAME built in be unavailable (`MP3Route`);
        /// with neither, an MP3 book is written as AAC in an .m4a file.
        let ffmpeg: FFmpeg?
        /// Asked just before the book's file is replaced: false, as when the
        /// book was opened in a reader meanwhile, stops the render with
        /// `AudioEditError.bookIsOpen`.
        let mayReplace: @Sendable () -> Bool
        /// How the book's places are to follow the sound, for the note of the
        /// save; nil when that isn't known.
        var move: AudioEditPlaces.Move?
        /// Cancellation follows the caller across the storage queue and async bridge.
        var cancellation: ImportCancellation?
        /// Only a private package copy can receive a segmented render.
        var stagingSections = false
        /// The timeline that supplied the editor's marks, when open.
        var expectedClock: AudioSectionClock?
        /// The manifest that supplied those marks can change while the editor is open.
        var expectedManifest: String?
        /// Two sets of edits can have the same lengths and different
        /// recordings. An open editor identifies the one it previewed.
        var expectedEdits: AudioEditList?

        /// Stop before any irrevocable change. Once installed, finish the record.
        func checkCancellation() throws {
            try Task.checkCancellation()
            if cancellation?.isCancelled == true { throw CancellationError() }
        }
    }

    /// What a render did.
    struct Result: Equatable, Sendable {
        /// The audio file, by its path inside the package now: another name
        /// when its format's extension changed.
        let audioFile: String
        /// The file's old path inside the package, when the render wrote the
        /// audio under a new name; the old file stays until the book's
        /// record names the new one.
        let replacedFile: String?
        /// How long the audio lasts now, in seconds.
        let duration: TimeInterval
        /// Whether the book has a file its record doesn't describe yet: false
        /// when it already held every applied edit, and that save is finished.
        let rendered: Bool
        /// The note of the save that put the file there, when that is an
        /// earlier one, stopped before it was finished (B260): how much of
        /// the record it wrote isn't known.
        var leftUnfinished: AudioEditUnfinishedSave?
        /// How many edits the file holds now: none when every edit was
        /// undone and the original audio was rendered back, which the
        /// podcast chapters kept beside it fit again.
        let appliedEditCount: Int
        /// Names this render of one track even when the folder's checksum stays the same.
        var checksum: String?
        /// The marker loss to report once the new audio is in place.
        var chapterLoss: AudioEditRenderer.ChapterLoss?
        /// The clock that actually rendered the file, before publishing.
        var sectionClock: AudioSectionClock?
        /// The exact route, also kept with the unfinished-save note.
        var sectionMove: AudioEditPlaces.Move?
    }

    /// Renders `request` at `now`, telling `progress` how far it is.
    /// - Throws: the history store's errors; `AudioEditError.originalNeeded`
    ///   when the edits wait for an original that is gone; `.editDoesNotFit`
    ///   when they are to be made in the book's file and another one is in its
    ///   place, as when a sync has brought only half of a save; the timeline's,
    ///   composition's, and renderer's errors; `.bookIsOpen`; or
    ///   `CancellationError`. Nothing the book plays is changed by a failure.
    static func run(
        _ request: Request,
        now: Date = Date(),
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Result {
        try request.checkCancellation()
        let package = request.package
        if !request.stagingSections, request.audioFile != request.bookFile,
           try AudioEditorTracks.manifest(in: package.appendingPathComponent(request.bookFile), package: package)?.manifest.segments?.isEmpty == false {
            throw AudioEditError.sectionTiming
        }
        guard let bookFileURL = AudioEditPackage.url(of: request.audioFile, in: package) else {
            throw AudioEditError.fileOutsidePackage
        }

        // The book's file as it is, stamped before anything is read from it: a
        // sync can put another in its place at any moment, and what was
        // measured, or read, of this one is then true of no file.
        let atStart = FileStamp(of: bookFileURL)
        let current = try await AudioEditBase.load(bookFileURL, name: request.audioFile)
        guard let stamp = atStart, let checksum = AudioEditPackage.checksum(of: request.audioFile, in: package) else {
            throw AudioEditError.unreadableAudio
        }
        let requireUnchanged: @Sendable () throws -> Void = {
            guard FileStamp(of: bookFileURL) == stamp else { throw AudioEditError.fileChanged }
        }
        let isSaved: (AudioEditList) -> Bool = { $0.holdsAppliedEdits && $0.continues(from: checksum) }

        // 1. The list as it is now, with an original kept first when it is
        // the file's first render and the policy keeps one.
        let list = try AudioEditHistoryStore.update(package: package, bookFile: request.bookFile) { history in
            var list = history.listOrNew(for: request.audioFile)
            if request.stagingSections, let preview = request.expectedEdits {
                guard request.expectedClock != nil, list.matchesPreview(preview) else { throw AudioEditError.fileChanged }
            }
            // The book's places go along with the edits that the open editor showed, and with no others (B503).
            if let preview = request.expectedEdits, !list.isUnchanged(since: preview) { throw AudioEditError.fileChanged }
            guard !isSaved(list) else { return list }
            if request.stagingSections {
                // The current file can hold a discarded redo, but must
                // still be the one described by the published timings.
                guard (list.file.checksum ?? checksum) == checksum else { throw AudioEditError.fileChanged }
                try list.checkSectionOriginal(in: package)
            }
            // Without an original the edits go on from this very file.
            guard list.original != nil || list.continues(from: checksum) else { throw AudioEditError.anotherFile }
            // The setting in force at this save goes with the book, so every device the book travels to
            // keeps its originals as long as this one does (FU29).
            history.policyAtLastEdit = request.globalPolicy
            if list.original == nil {
                guard list.lastRenderedAt == nil else {
                    // Edits waiting for an original that is gone: only the
                    // audio as last rendered can be built on, and the list's
                    // state isn't that audio plus later edits.
                    guard let rendered = list.renderedCursor, rendered <= list.cursor else {
                        throw AudioEditError.originalNeeded
                    }
                    return list
                }
                if history.effectivePolicy(global: request.globalPolicy) != .delete {
                    let original = try AudioEditPackage.keepOriginal(ofAudioFile: request.audioFile, inPackage: package, at: now)
                    do {
                        try requireUnchanged()
                    } catch {
                        try? FileManager.default.removeItem(at: package.appendingPathComponent(original.file))
                        throw error
                    }
                    list.keepOriginal(original)
                    history.setList(list)
                }
            }
            return list
        }
        guard !isSaved(list) else {
            return Result(
                audioFile: request.audioFile,
                replacedFile: list.replacedFile,
                duration: Double(current.frames) / current.sampleRate,
                rendered: list.isSavedOnlyInFile,
                leftUnfinished: list.isSavedOnlyInFile ? list.unfinishedSave : nil,
                appliedEditCount: list.appliedEntries.count, checksum: list.file.checksum
            )
        }
        let renderedIDs = list.appliedEntries.map(\.id)

        // 2. The edits applied to the audio they start from, rendered beside
        // the book's file.
        let baseFile = list.original?.file ?? request.audioFile
        guard let baseURL = AudioEditPackage.url(of: baseFile, in: package) else { throw AudioEditError.fileOutsidePackage }
        var base = baseFile == request.audioFile ? current : try await AudioEditBase.load(baseURL, name: baseFile)
        if request.stagingSections { base.sectionMarks = [] }
        let sources = AudioEditComposition.Sources(base: base, package: package, scratch: request.scratch)
        let processor = request.makeProcessor(sources)
        var timeline = base.timeline
        for entry in list.entriesOverBase {
            try request.checkCancellation()
            try await timeline.apply(entry.edit, processor: processor)
        }
        if let expected = request.expectedClock, expected != timeline.sectionClock { throw AudioEditError.sectionTiming }
        let format = AudioRenderFormat.inPlace(
            forFileNamed: bookFileURL.lastPathComponent,
            stored: current.format,
            ffmpeg: request.ffmpeg
        )
        let folder = bookFileURL.deletingLastPathComponent()
        let newName = format.fileName(replacing: bookFileURL.lastPathComponent)
        let destination = newName == bookFileURL.lastPathComponent
            ? bookFileURL
            : unnamedRender(of: list, as: format, in: package) ?? freeURL(named: newName, in: folder)
        let staged = stagedFile(beside: bookFileURL, extension: format.fileExtension)
        defer { try? FileManager.default.removeItem(at: staged) }
        let outcome: AudioEditRenderer.Outcome
        if request.stagingSections, renderedIDs.isEmpty, list.original != nil,
           baseURL.pathExtension.lowercased() == destination.pathExtension.lowercased() {
            // Reverting a DAISY track to the same format needs no
            // encoding. Keep even the original MP3 padding and tags.
            try FileManager.default.copyItem(at: baseURL, to: staged)
            outcome = .init(frames: base.frames, copiedSamples: true)
            progress?(1)
        } else {
            outcome = try await AudioEditRenderer.render(
                timeline,
                sources: sources,
                to: staged,
                format: format,
                metadata: request.metadata,
                ffmpeg: request.ffmpeg,
                progress: progress
            )
        }

        // 3. The rendered file, read back.
        let written = try await AudioEditBase.load(staged, name: request.audioFile)
        let writtenSeconds = Double(written.frames) / written.sampleRate
        // An MP3 the LAME built in writes carries the gapless numbers, so it
        // measures as long as its sound; one ffmpeg writes measures longer
        // by LAME's delay and padding, which is allowed for.
        let excess = writtenSeconds - timeline.duration
        let allowed = format == .mp3 ? FFmpeg.mp3Excess(sampleRate: written.sampleRate) : 0
        guard excess >= -Self.lengthTolerance, excess <= allowed + Self.lengthTolerance else {
            throw AudioEditError.renderFailed(
                "the rendered file lasts \(writtenSeconds) seconds, not \(timeline.duration)" // l10n: no (a technical reason for the debug log (AudioEditError.renderFailed); the listener hears its fixed sentence)
            )
        }

        // 4. In the book file's place, noted first (B260), once it is on the
        // disk (B174).
        let newPath = AudioEditPackage.path(of: destination, in: package) ?? request.audioFile
        let rendered = AudioEditedFile(path: newPath, checksum: try FileDigest.sha256(of: staged))
        try AudioEditHistoryStore.replaceAudio(of: request.audioFile, inPackage: package, bookFile: request.bookFile) { list in
            try requireUnchanged()
            list.beginSave(putting: rendered, holding: renderedIDs, over: checksum, moving: request.move, at: now)
        } by: {
            guard request.mayReplace() else { throw AudioEditError.bookIsOpen }
            do {
                try SavedFile.flushAllToDisk(at: staged)
                try request.checkCancellation()
                try SavedFile.moveReplacing(staged, destination)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw AudioEditError.renderFailed(error.logSummary)
            }
        }
        return Result(
            audioFile: newPath,
            replacedFile: newPath == request.audioFile ? list.replacedFile : request.audioFile,
            duration: writtenSeconds,
            rendered: true,
            appliedEditCount: renderedIDs.count,
            checksum: rendered.checksum,
            chapterLoss: outcome.chapterLoss, sectionClock: timeline.sectionClock
        )
    }

    /// What follows the UUID in the hidden name of the file that a render writes.
    private static let stagedMark = ".editing."

    /// Where a render writes a file of the type `fileExtension` for the audio file at `url`: beside it, under a new
    /// hidden name. A stop of TextMouth leaves it there (`removeLeftovers(beside:inPackage:writtenBefore:)`).
    static func stagedFile(beside url: URL, extension fileExtension: String) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)\(stagedMark)\(fileExtension)")
    }

    /// Deletes the files, last written before `limit`, that renders were writing beside the audio files `audioFiles` of
    /// the package at `package` when TextMouth was stopped (B175). Each can be as large as the book. Every other file
    /// stays, and nothing is downloaded.
    ///
    /// Call it under the history store's lock, for a book that nothing uses. A render notes its use of the book before
    /// it takes that lock, and writes only after it.
    /// - Returns: How many were deleted.
    static func removeLeftovers(beside audioFiles: [String], inPackage package: URL, writtenBefore limit: Date) -> Int {
        let folders = Set(audioFiles.compactMap { AudioEditPackage.url(of: $0, in: package)?.deletingLastPathComponent() })
        // A book's own file can have such a name, imported from what a stop left.
        let own = Set(audioFiles.map { ($0 as NSString).lastPathComponent })
        return DatalessFiles.withoutDownloading {
            var removed = 0
            for folder in folders {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                // Only the very names `run` gives: a dot and a UUID, 37 characters, then the mark.
                for name in names where StoreBackup.isHalfWritten(name) && name.dropFirst(37).hasPrefix(stagedMark) && !own.contains(name) {
                    let file = folder.appendingPathComponent(name)
                    guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                          values.isRegularFile == true, let written = values.contentModificationDate, written < limit else { continue }
                    if (try? FileManager.default.removeItem(at: file)) != nil { removed += 1 }
                }
            }
            return removed
        }
    }

    /// Follows a track of the book `bookID`, a book of several, renamed by a
    /// render from `old` to `new` (paths inside the package), in the
    /// manifest of the book's audio folder `folder`, which is at
    /// `folderInPackage` inside the package, wherever the reader finds it,
    /// inside the folder's one folder too (`AudioManifestLocation`): its
    /// tracks, its order, its chapter titles, and its sections' clips, each
    /// naming the track as the manifest spells it. So an edited Ogg track,
    /// which renders to .m4a, keeps its place, its title, and its group
    /// (FR17, board finding #2457). The manifest is changed as JSON and
    /// written through the one write of a manifest (`BookManifestFile`),
    /// which tells an Edit Manifest session of the book. A folder without a
    /// manifest, or one not naming the track, is left as it is.
    static func renameTrack(_ old: String, to new: String, inManifestOf folder: URL, folderInPackage: String, bookID: UUID? = nil) throws {
        let prefix = folderInPackage + "/"
        guard old.hasPrefix(prefix), new.hasPrefix(prefix), let location = AudioManifestLocation.find(in: folder) else { return }
        let oldName = location.name(ofTrackAt: String(old.dropFirst(prefix.count)))
        let newName = location.name(ofTrackAt: String(new.dropFirst(prefix.count)))
        try BookManifestFile.change(manifestAt: location, of: bookID) { object in
            BookManifestFile.renameTrack(oldName, to: newName, in: &object)
        }
    }

    /// How far a rendered file's length may differ from the edits' length
    /// and still be taken: 20 milliseconds, more than AAC's padding at the
    /// lowest rate audiobooks use, and far less than any edit.
    static let lengthTolerance: TimeInterval = 0.02

    /// The file in `format` that a save of `list`, stopped before the book's
    /// record named it, left in the package at `package`: the next render
    /// takes its place, so that it doesn't stay beside the book for good, or
    /// in a book of several tracks as one more. Nil when there is none, or
    /// another file has its name.
    private static func unnamedRender(of list: AudioEditList, as format: AudioRenderFormat, in package: URL) -> URL? {
        guard let left = list.unfinishedSave?.after, left.path != list.audioFile,
              (left.path as NSString).pathExtension == format.fileExtension,
              AudioEditPackage.checksum(of: left.path, in: package) == left.checksum else { return nil }
        return AudioEditPackage.url(of: left.path, in: package)
    }

    /// `name` in `folder`, or, when a file has that name already, the first
    /// of "<stem> 2.<ext>", "<stem> 3.<ext>", … that is free.
    private static func freeURL(named name: String, in folder: URL) -> URL {
        let file = name as NSString
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(file.deletingPathExtension) \(number).\(file.pathExtension)")
            number += 1
        }
        return candidate
    }
}
