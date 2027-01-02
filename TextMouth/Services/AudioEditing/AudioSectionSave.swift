import Foundation
import TextMouthBase
import TextMouthParsers

/// The recording, its manifest, the transcript and the edit list describe
/// one edition. Do every fallible write on a private copy. Only an atomic
/// exchange on the same volume can publish this kind of save.
final class AudioSectionSave {
    typealias Exchange = @Sendable (URL, URL) -> Int32?
    let stage: ImportStaging
    let previous: BookContentIndex
    private let before: [String: Stamp]
    private let oldText: BookContentTranscriptIndex?
    private var edit: AudioSectionEdit?

    /// Identity and status time include a write that restores the old
    /// modification date, or a new recording under a familiar name.
    private struct Stamp: Equatable {
        let file: FileIdentity
        let changed: Int64
        let size: Int64
    }

    /// Examine hidden items too. A missing download, a link or a special
    /// file cannot safely be copied and then exchanged as part of a book.
    private static func snapshot(_ package: URL) throws -> [String: Stamp] {
        var pending = [(package, "")]
        var result: [String: Stamp] = [:]
        while let (url, path) = pending.popLast() {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw POSIXError(errno: errno) }
            let kind = info.st_mode & S_IFMT
            guard kind == S_IFDIR || kind == S_IFREG else { throw AudioEditError.fileOutsidePackage }
            guard !DatalessFiles.isDataless(url) else { throw AudioEditError.audioInCloud }
            guard info.st_flags & UInt32(UF_IMMUTABLE) == 0 else { throw POSIXError(errno: EPERM) }
            if kind == S_IFDIR {
                let items = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                pending += items.map { ($0, path + "/" + $0.lastPathComponent) }
            }
            // Renaming the package changes the root's status time. Every
            // item inside must still match under its relative name.
            let changed = path.isEmpty ? 0 : FileStamp.nanoseconds(since1970: info.st_ctimespec)
            let stamp = Stamp(file: FileIdentity(info), changed: changed, size: Int64(info.st_size))
            guard result.updateValue(stamp, forKey: path) == nil else { throw AudioEditError.fileChanged }
        }
        return result
    }

    /// Use the existing single-file save unchanged for ordinary tracks.
    /// Read the old layout from the actual recording, including padded ends.
    init?(book: Book, request: AudioEditBookRender.Request) throws {
        guard request.audioFile != request.bookFile else { return nil }
        let folder = request.package.appendingPathComponent(request.bookFile)
        guard try AudioEditorTracks.manifest(in: folder, package: request.package)?.manifest.segments?.isEmpty == false else {
            if request.expectedClock != nil { throw AudioEditError.sectionTiming }
            return nil
        }
        try request.checkCancellation()
        // Only APFS exchanges two folders in one step. Say so now, not once
        // everything is rendered.
        guard SavedFile.canSwapItems(at: request.package) else { throw POSIXError(.ENOTSUP) }
        before = try Self.snapshot(request.package)
        guard !AudioEditSetAside.isArriving(request.package) else { throw AudioEditError.fileChanged }
        let staging = try ImportStaging.makeEmpty(publishingTo: request.package, in: book.home)
        do {
            try DatalessFiles.withoutDownloading { try staging.copyContents(of: request.package) }
            try request.checkCancellation()
            // Inspect the copy itself before following any of its paths.
            // A link or a lost file during the copy also stops the save.
            guard try Self.snapshot(staging.directory).keys == before.keys else { throw AudioEditError.fileChanged }
            let copy = staging.staged(book, file: request.bookFile)
            if let expected = request.expectedManifest {
                guard let location = AudioManifestLocation.find(in: copy.bookFileURL),
                      let data = try? Data(contentsOf: location.url), FingerprintHasher.md5.digestOfData(data) == expected
                else { throw AudioEditError.fileChanged }
            }
            previous = try BookContentAnalysisService.analyzeAudio(book: copy, url: copy.bookFileURL).index
            guard previous.audioLayout == .segmented else { throw AudioEditError.sectionTiming }
            oldText = BookContentAnalysisService.trustedSavedIndex(for: copy, audioBaseURL: nil)?.transcript
            stage = staging
        } catch {
            staging.discard()
            throw error
        }
    }

    /// Once any track rename is in place, project its sections before the
    /// parser measures the new edition. A stopped save already did this.
    func retime(_ render: AudioEditBookRender.Result, in book: Book) throws {
        guard render.leftUnfinished == nil else { return }
        guard let clock = render.sectionClock,
              let track = AudioEditPlaces.Track.changed(from: render.audioFile, to: render.audioFile, in: book.fileInPackage),
              let found = AudioManifest.read(inAudioFolder: book.bookFileURL), let sections = found.manifest.segments,
              case .found(let history, _) = AudioEditHistoryStore.read(fromPackage: stage.directory, bookFile: book.fileInPackage),
              let list = history.list(for: render.audioFile) else { throw AudioEditError.sectionTiming }
        var edit = AudioSectionEdit(previous: list.original?.sections, clock: clock)
        let mapped = try edit.sections(sections, file: found.location.name(ofTrackAt: track.after))
        if mapped != sections { try AudioSectionEdit.write(mapped, at: found.location) }
        self.edit = edit
    }

    /// Verify the old transcript against the live audio before assigning
    /// the new fingerprint. Rebuild the text and its searchable layer. A
    /// transcript of another recording isn't shown, and stays as it is.
    private func retimeText(
        of book: Book, track: AudioEditPlaces.Track, duration: Double, edit: inout AudioSectionEdit,
        index: inout BookContentIndex, route: inout AudioEditPlaces.Sections
    ) throws {
        let found = TranscriptStore.read(from: stage.directory)
        // A later version's words would lose their recording here.
        if case .unsupportedVersion = found { throw AudioEditError.sectionTiming }
        let live = stage.published(book)
        guard case .found(let transcript) = found, case .current = TranscriptTextLoader.audioCheck(
            of: transcript.audioFiles, for: live, audioIndex: previous, isDataless: DatalessFiles.isDataless, hasher: .md5
        ), let file = transcript.files.first(where: { $0.path == track.before }),
           FileFingerprint(of: live.bookFileURL.appendingPathComponent(track.before), hasher: .md5, forTranscript: true)?
               .fitsTranscript(of: file.fingerprint) == true
        else { return }
        guard let fingerprint = FileFingerprint(
            of: book.bookFileURL.appendingPathComponent(track.after), hasher: .md5, forTranscript: true
        ) else { throw AudioEditError.sectionTiming }
        let updated = try edit.transcript(transcript, over: previous, file: track.before, renamed: track.after,
                                          duration: duration, fingerprint: fingerprint)
        let data = try TranscriptStore.write(updated, into: stage.directory)
        index.transcript = try TranscriptTextLoader.writeText(
            of: updated, sourceDigest: FingerprintHasher.md5.digestOfData(data), for: book, over: index,
            replacing: oldText?.textCacheFingerprint.cache.digest, previous: transcript, hasher: .md5
        ).layer
        guard index.transcript?.validationFailure(against: index) == nil else { throw AudioEditError.sectionTiming }
        try route.keepWords(from: transcript, reading: edit.reading, to: updated, over: index)
    }

    /// Complete the recoverable save note and persist the route in the
    /// same package. A power cut after the exchange can only leave the
    /// library row to catch up, never a clip pointing into the wrong file.
    func finish(
        book: Book, render: inout AudioEditBookRender.Result, request: AudioEditBookRender.Request,
        index: inout BookContentIndex
    ) throws {
        if let saved = render.leftUnfinished {
            guard saved.move?.sections != nil else { throw AudioEditError.sectionTiming }
            index.transcript = oldText
            return
        }
        guard var edit, let track = AudioEditPlaces.Track.changed(
            from: request.audioFile, to: render.audioFile, in: request.bookFile
        ), !book.md5Hash.isEmpty else { throw AudioEditError.sectionTiming }
        // A place arriving late names its edition by the book's checksum.
        guard var move = request.move, move.bookHash?.isEmpty == false else { throw AudioEditError.sectionTiming }
        var route = try AudioEditPlaces.Sections(book: book.md5Hash, track: track, previous: previous,
                                                current: index, from: edit.previous?.clock, to: edit.next.clock)
        try retimeText(of: book, track: track, duration: render.duration, edit: &edit, index: &index, route: &route)
        move.sections = route
        let package = stage.directory
        let save = try AudioEditHistoryStore.update(package: package, bookFile: request.bookFile) { history in
            guard var list = history.list(for: render.audioFile) else { throw AudioEditError.sectionTiming }
            try list.keepSections(edit.next, move: move)
            history.setList(list)
            return list.unfinishedSave
        }
        guard let save else { throw AudioEditError.sectionTiming }
        try AudioEditHistoryStore.keepRoute(of: save, in: package, bookFile: request.bookFile, bookHash: book.md5Hash)
        if let replaced = render.replacedFile {
            // Never delete a live name after publication. A new recording
            // could arrive under it as soon as the exchange finishes.
            guard replaced == save.before.path, let expected = save.before.checksum,
                  let old = AudioEditPackage.url(of: replaced, in: package),
                  AudioEditPackage.checksum(of: replaced, in: package) == expected else { throw AudioEditError.fileChanged }
            try FileManager.default.removeItem(at: old)
            if StoreFetch.storedPointer(in: package)?.files.contains(where: { $0.path == replaced }) == true {
                StoreFetch.noteDeleted([replaced], replacedBy: render.audioFile, in: package)
                StoreFetch.forgetUndoneDeletions(in: package)
                guard StoreFetch.storedPointer(in: package)?.deleted?[replaced] == render.audioFile else {
                    throw AudioEditError.fileChanged
                }
            }
        }
        render.sectionMove = move
    }

    /// Keep both directory locks through the exchange. Refuse a race
    /// with sync, a reader or a new take without discarding either writer's work.
    func publish(_ book: Book, index: BookContentIndex, request: AudioEditBookRender.Request, exchange: Exchange) throws {
        // A private home's record is written only into its own package, which the stage is for `book` (FR131).
        try (book.belongsToSharedLibrary ? stage.published(book) : book)
            .saveBookInfoThrowing(contentIndex: index, inPackageAt: stage.directory)
        // Let an open Edit Manifest session recognize our write only
        // after the entire package is in place.
        let sessions = BookManifestEditSessions.shared
        let written = sessions.baseline(of: book.id).flatMap { _ in
            AudioManifestLocation.find(in: book.bookFileURL).flatMap { FileFingerprint(of: $0.url, hasher: .md5) }
        }
        let prepared = try Self.snapshot(stage.directory)
        try SavedFile.flushAllToDisk(at: stage.directory)
        try AudioEditHistoryStore.writing(in: stage.destination, bookFile: request.bookFile) {
            let lock = try AudioEditHistoryStore.lockPackage(stage.directory, bookFile: request.bookFile)
            defer { close(lock) }
            guard try Self.snapshot(stage.destination) == before else { throw AudioEditError.fileChanged }
            // Until the displaced package is verified it must survive
            // even a stop followed by import's abandoned-package cleanup.
            let holding = LibraryIndexQuarantine.copyURL(for: stage.directory, at: Date())
            guard SavedFile.renameWithoutReplacing(stage.directory.path, holding.path) == 0 else {
                throw POSIXError(errno: errno)
            }
            var disposable = prepared
            defer {
                if (try? Self.snapshot(holding)) == disposable {
                    _ = ImportStaging.removeStagedPackage(at: holding)
                } else {
                    DiagnosticLog.event(.storage, "AUDIO_EDITS_SAVED: kept a changed package at \(ImportScratchSpace.loggablePath(holding))")
                }
            }
            guard request.mayReplace() else { throw AudioEditError.bookIsOpen }
            try request.checkCancellation()
            if let failure = exchange(holding, stage.destination) { throw POSIXError(errno: failure) }
            // An outside writer can touch either name. Never discard
            // the old recording unless the intended edit is in place.
            let displaced = try? Self.snapshot(holding)
            let installed = try? Self.snapshot(stage.destination)
            guard displaced == before, installed == prepared else {
                if installed == prepared {
                    _ = SavedFile.swapItems(holding, stage.destination)
                }
                throw AudioEditError.fileChanged
            }
            disposable = before
            if let written { sessions.noteWritten(book.id, written) }
        }
    }
}

extension AudioEditPlaces.Sections {
    /// A move into an unplayed gap could hide words in the reader.
    /// Verify every old address, including those that changed chapter.
    /// Renew the proof of a passage even when another file changed (FR113).
    mutating func keepWords(
        from input: Transcript, reading was: [[TranscriptTextBuilder.PlacedSentence]],
        to updated: Transcript, over current: BookContentIndex
    ) throws {
        let now = TranscriptTextBuilder.placedSentences(of: updated, over: current, bookFileName: "")
        var targets: [TranscriptTextBuilder.SentenceAddress: (chapter: Int, entry: Int)] = [:]
        for (chapter, entries) in now.enumerated() {
            guard current.transcript?.chapter(chapter)?.sentences.count == entries.count else { throw AudioEditError.sectionTiming }
            for (number, item) in entries.enumerated() { targets[item.address] = (chapter, number) }
        }
        let before = TranscriptText.recordingDigest(of: input.audioFiles)
        let after = TranscriptText.recordingDigest(of: updated.audioFiles)
        var mapped: [Int: [Int: Passage]] = [:]
        for (chapter, entries) in was.enumerated() {
            var followsJoin = false
            for (number, item) in entries.enumerated() {
                let words = item.sentence
                // The first recorded words after a passage or cut can share
                // its time, and a cursor can name those words too.
                let atJoin = words.startMilliseconds == words.endMilliseconds
                defer { followsJoin = atJoin }
                guard let target = targets[item.address] else { throw AudioEditError.sectionTiming }
                let next = now[target.chapter][target.entry].sentence
                guard words.text == next.text, words.unrecorded == next.unrecorded else { throw AudioEditError.sectionTiming }
                guard atJoin || followsJoin else { continue }
                let last = max(0, current.chapters[target.chapter].characterCount - 1)
                let cursor = min(last, AudioBookParser.characterOffset(forTime: Transcript.seconds(next.startMilliseconds)))
                let prior = TranscriptText.identity(of: words.text, kind: words.unrecorded, at: words.startMilliseconds, recording: before)
                let digest = TranscriptText.identity(of: next.text, kind: next.unrecorded, at: next.startMilliseconds, recording: after)
                mapped[chapter, default: [:]][number] = Passage(
                    old: prior, new: .init(chapter: target.chapter, cursor: cursor, entry: target.entry, offset: 0, words: digest)
                )
            }
        }
        passages = mapped.isEmpty ? nil : mapped
    }
}
