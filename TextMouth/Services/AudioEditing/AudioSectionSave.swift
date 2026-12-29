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
        guard !AudioEditSetAside.isArriving(package) else { throw AudioEditError.fileChanged }
        var pending = [package]
        var result: [String: Stamp] = [:]
        while let url = pending.popLast() {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw POSIXError(errno: errno) }
            guard !DatalessFiles.isDataless(url) else { throw AudioEditError.audioInCloud }
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                pending += try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            case S_IFREG: break
            default: throw AudioEditError.fileOutsidePackage
            }
            let stamp = Stamp(file: FileIdentity(info), changed: FileStamp.nanoseconds(since1970: info.st_ctimespec),
                              size: Int64(info.st_size))
            guard result.updateValue(stamp, forKey: url.path) == nil else { throw AudioEditError.fileChanged }
        }
        return result
    }

    /// Use the existing single-file save unchanged for ordinary tracks.
    /// Read the old layout from the actual recording, including padded ends.
    init?(book: Book, request: AudioEditBookRender.Request) throws {
        guard request.audioFile != request.bookFile else { return nil }
        let folder = request.package.appendingPathComponent(request.bookFile)
        guard AudioManifest.read(inAudioFolder: folder)?.manifest.segments?.isEmpty == false else {
            if request.expectedClock != nil { throw AudioEditError.sectionTiming }
            return nil
        }
        try request.checkCancellation()
        before = try Self.snapshot(request.package)
        let staging = try ImportStaging.makeEmpty(publishingTo: request.package)
        do {
            try DatalessFiles.withoutDownloading { try staging.copyContents(of: request.package) }
            try request.checkCancellation()
            var copy = book
            copy.tmbDirectoryName = staging.name
            copy.filePath = staging.directory.appendingPathComponent(request.bookFile).path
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
    /// the new fingerprint. Rebuild the text and its searchable layer.
    private func retimeText(
        of book: Book, track: AudioEditPlaces.Track, duration: Double, edit: inout AudioSectionEdit,
        index: inout BookContentIndex
    ) throws {
        switch TranscriptStore.read(from: stage.directory) {
        case .missing:
            guard oldText == nil, edit.previous?.sentences.isEmpty != false else { throw AudioEditError.sectionTiming }
        case .found(let transcript):
            let live = stage.published(book)
            let old = live.bookFileURL.appendingPathComponent(track.before)
            let new = book.bookFileURL.appendingPathComponent(track.after)
            guard case .current = TranscriptTextLoader.audioCheck(
                of: transcript.audioFiles, for: live, audioIndex: previous, isDataless: DatalessFiles.isDataless, hasher: .md5
            ), let file = transcript.files.first(where: { $0.path == track.before }),
               FileFingerprint(of: old, hasher: .md5, forTranscript: true)?.fitsTranscript(of: file.fingerprint) == true,
               let fingerprint = FileFingerprint(of: new, hasher: .md5, forTranscript: true)
            else { throw AudioEditError.sectionTiming }
            let updated = try edit.transcript(transcript, over: previous, file: track.before, renamed: track.after,
                                              duration: duration, fingerprint: fingerprint)
            let data = try TranscriptStore.write(updated, into: stage.directory)
            index.transcript = try TranscriptTextLoader.writeText(
                of: updated, sourceDigest: FingerprintHasher.md5.digestOfData(data), for: book, over: index,
                replacing: oldText?.textCacheFingerprint.cache.digest, previous: transcript, hasher: .md5
            ).layer
            guard index.transcript?.validationFailure(against: index) == nil else { throw AudioEditError.sectionTiming }
        default: throw AudioEditError.sectionTiming
        }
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
        try retimeText(of: book, track: track, duration: render.duration, edit: &edit, index: &index)
        var move = request.move ?? AudioEditPlaces.Move(of: book, along: .init())
        move.sections = try AudioEditPlaces.Sections(book: book.md5Hash, track: track, previous: previous,
                                                   current: index, from: edit.previous?.clock, to: edit.next.clock)
        let package = stage.directory
        let save = try AudioEditHistoryStore.update(package: package, bookFile: request.bookFile) { history in
            guard var list = history.list(for: render.audioFile) else { throw AudioEditError.sectionTiming }
            try list.keepSections(edit.next, move: move)
            history.setList(list)
            return list.unfinishedSave
        }
        guard let save else { throw AudioEditError.sectionTiming }
        try AudioEditHistoryStore.keepRoute(of: save, in: package, bookFile: request.bookFile, bookHash: book.md5Hash)
        render.sectionMove = move
    }

    /// Keep both directory locks through the exchange. Refuse a race
    /// with sync, a reader or a new take, leaving the live package intact.
    func publish(_ book: Book, index: BookContentIndex, request: AudioEditBookRender.Request, exchange: Exchange) throws {
        try stage.published(book).saveBookInfoThrowing(contentIndex: index, inPackageAt: stage.directory)
        try SavedFile.flushAllToDisk(at: stage.directory)
        try AudioEditHistoryStore.writing(in: stage.destination, bookFile: request.bookFile) {
            let lock = try AudioEditHistoryStore.lockPackage(stage.directory, bookFile: request.bookFile)
            defer { close(lock) }
            guard try Self.snapshot(stage.destination) == before else { throw AudioEditError.fileChanged }
            guard request.mayReplace() else { throw AudioEditError.bookIsOpen }
            try request.checkCancellation()
            if let failure = exchange(stage.directory, stage.destination) { throw POSIXError(errno: failure) }
        }
    }
}
