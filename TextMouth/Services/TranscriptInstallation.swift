import Foundation
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

/// What saving a transcript into its book did (`TranscriptStore.install`).
struct TranscriptInstallation: Sendable {
    /// The book's audio index, now carrying the transcript text's layer, as
    /// the book's record holds it.
    let index: BookContentIndex
    /// The transcript text, as a reader opening the book now shows it.
    let text: TranscriptText
    /// The book as its record holds it now, or nil when the record could
    /// not take the index, as when it is only in the cloud; the next open
    /// of the book then writes the index from transcript.json.
    let recordedBook: Book?
}

extension TranscriptStore {
    /// Saves `transcript` as `book`'s transcript and makes it the book's text
    /// (FR05): transcript.json, content.md written from it, and the book's
    /// audio index carrying the text's layer, saved through the book's record
    /// (`LibraryPersistenceService.saveContentAnalysis`), which also notes
    /// the transcript in bookInfo.json. A transcript the book had is replaced,
    /// with its text, and the reading text this Mac kept for the book is
    /// dropped. The book's reading position, bookmarks, and settings are
    /// left as they are: they count time, which a transcript does not
    /// change.
    ///
    /// The text content.md holds is kept beside it before it goes when it is
    /// not what the transcript the package held wrote (`writeText`'s
    /// `previous`).
    ///
    /// When either transcript.json or content.md is only in the cloud,
    /// neither file is downloaded or replaced. When content.md
    /// holds text that must be kept first and no copy can be made
    /// (`TranscriptTextLoader.writeText`), `TranscriptTextError.textNotKept`
    /// is thrown.
    ///
    /// An install that fails leaves the transcript and its text as they
    /// were: a step that fails once transcript.json is written puts back
    /// each file the install wrote, byte for byte and with its dates (see
    /// `PackageFileBeforeInstall`), so the book's record, which an install
    /// that fails never changes, and the baseline a paused Edit Text session
    /// takes again both still describe them.
    ///
    /// The Transcribe Audio sheet looks at content.md and transcript.json
    /// before a transcription begins (`TranscriptionSheetModel.isBookInCloud`)
    /// and offers none while either is only in the cloud; the check here is
    /// the last guard, for a file that went to the cloud while the audio was
    /// transcribed.
    ///
    /// Runs as storage work (`StorageBoundary`), which a data-directory move
    /// waits for, and blocks while it reads and writes; call it off the main
    /// thread. Pass the book as the library holds it now: a transcription
    /// takes minutes, and the book may have moved meanwhile.
    /// - Parameter reviewed: A listener's command may replace only this
    ///   revision. For a first transcript pass .missing. Other writers have
    ///   their own checks, such as a podcast's keepingExisting below.
    /// - Parameter fillsEmptyPlace: Whether a book that has no transcript any
    ///   more takes this one. A conversion's only follows the one the book
    ///   has, so what the listener deleted meanwhile stays deleted (B509).
    /// - Parameter keepingExisting: Keeps a transcript the book has already:
    ///   when its package holds a transcript.json, on this Mac or only in
    ///   iCloud (`hasTranscript(of:)`, a look that never downloads), nothing
    ///   is read or written, and `OutsideTranscriptError.alreadyTranscribed`
    ///   is thrown. The podcast fetch (FMT25) passes true, so a transcript
    ///   the listener has, one they made or changed, is never replaced;
    ///   only the podcast's own, untouched, gives way to the one fetched
    ///   (`FeedEpisodeExtras.attach(_:to:)`). The look is made inside the storage
    ///   work, at the book's package as it is now, before anything is read,
    ///   so no data-directory move comes between it and the install's write.
    ///   The install checks the actual bytes it replaces too, since a
    ///   transcript could be saved even while the audio files are checked.
    /// - Parameter givingWayToAnUntouchedPodcastTranscript: With
    ///   `keepingExisting`, a transcript that is the podcast's own and that
    ///   the listener has neither edited nor cleaned up
    ///   (`holdsUntouchedPodcastTranscript(in:)`) is not kept but replaced
    ///   (FMT25). It is looked at in the same storage work as the transcript
    ///   being there at all, so an edit saved while the caller measured the
    ///   audio, seconds before, makes the transcript the listener's, and it
    ///   is kept.
    /// - Parameter saveIndex: Saves the book's audio index, with the text's
    ///   layer, through the book's record, returning the book as the record
    ///   holds it then (`LibraryPersistenceService.saveContentAnalysis`);
    ///   tests pass one that fails.
    /// - Throws: `TranscriptionError.notAnAudiobook`, `.audioChanged` when a
    ///   file of the book is no longer the one transcribed,
    ///   `OutsideTranscriptError.alreadyTranscribed` when the book has a
    ///   transcript to keep, `.changedMeanwhile` when it is not the `reviewed`
    ///   one any more, `TranscriptTextError.transcriptOnlyInCloud`, `.textOnlyInCloud` or
    ///   `.textNotKept`, and the error that kept a file from being written.
    @discardableResult
    static func install(
        _ transcript: Transcript,
        for book: Book,
        reviewed: Revision? = nil,
        fillsEmptyPlace: Bool = true,
        keepingExisting: Bool = false,
        givingWayToAnUntouchedPodcastTranscript: Bool = false,
        hasher: FingerprintHasher = .md5,
        isDataless: @escaping (URL) -> Bool = DatalessFiles.isDataless,
        keepCopy: @escaping (URL, Data?) -> URL? = BookTextEditSessions.keepCopy(of:bytes:),
        saveIndex: @escaping (Book, BookContentIndex) throws -> Book? = {
            try LibraryPersistenceService.saveContentAnalysis(for: $0, index: $1, cacheFormatVersion: nil)
        }
    ) throws -> TranscriptInstallation {
        guard book.format.isAudio else { throw TranscriptionError.notAnAudiobook }
        if let reason = transcript.validationFailure() {
            throw TranscriptionError.recognitionFailed("the transcript is not usable: \(reason)")  // l10n: no (a reason inside a translated sentence, English by question 3; also in the log)
        }
        let boundary = StorageBoundary.shared
        return try boundary.perform(.textExtraction) { _ in
            let book = boundary.rebasedToCurrent(book)
            guard FileManager.default.fileExists(atPath: book.tmbDirectory.path) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: book.tmbDirectory.lastPathComponent])
            }
            // A transcript the book has, kept when asked, before anything
            // is read or written: unless it is the podcast's own, untouched,
            // when asked to give way to that, as it stands now.
            if keepingExisting, hasTranscript(of: book),
               !(givingWayToAnUntouchedPodcastTranscript && holdsUntouchedPodcastTranscript(in: book.tmbDirectory)) {
                throw OutsideTranscriptError.alreadyTranscribed
            }
            var audioIndex = try BookContentAnalysisService.load(book: book).index
            // The text the book's transcript wrote last: other text in
            // content.md, which the user saved, is kept before it goes.
            let writtenDigest = audioIndex.transcript?.textCacheFingerprint.cache.digest
            audioIndex.transcript = nil
            switch TranscriptTextLoader.audioCheck(
                of: transcript.audioFiles,
                for: book,
                audioIndex: audioIndex,
                isDataless: isDataless,
                hasher: hasher
            ) {
            case .changed(let reason):
                throw TranscriptionError.audioChanged(reason)
            case .current:
                break
            }
            // A transcription can take hours after the sheet's first check.
            // Leave both files in place if either has gone to the cloud.
            let transcriptURL = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
            guard !isDataless(transcriptURL) else { throw TranscriptTextError.transcriptOnlyInCloud }
            try TranscriptTextLoader.requireTextOnThisMac(
                at: TextMouthPaths.contentMarkdownPath(in: book.tmbDirectory),
                isDataless: isDataless
            )
            // A second install or an edit can have landed after the first
            // check. Decide from exactly the bytes we are about to replace
            // and could put back. Never let a feed replace a listener's edit.
            let transcriptBefore = PackageFileBeforeInstall(transcriptURL)
            let earlier = transcriptBefore.keptFile
            // installText below checks these same bytes during the exchange.
            try reviewed?.requireUnchanged(earlier?.bytes)
            guard fillsEmptyPlace || earlier != nil else { throw OutsideTranscriptError.changedMeanwhile }
            if keepingExisting, let earlier,
               !(givingWayToAnUntouchedPodcastTranscript
                 && holdsUntouchedPodcastTranscript(in: book.tmbDirectory, using: { _ in earlier.bytes })) {
                throw OutsideTranscriptError.alreadyTranscribed
            }
            // An unchanged content.md written by the old transcript needs
            // no kept copy. Decode the same snapshot for that comparison.
            let previous: Transcript?
            switch read(from: book.tmbDirectory, using: { url in
                if let earlier { return earlier.bytes }
                return try SavedFile.readWithoutDownloading(url)
            }) {
            case .found(let found): previous = found
            case .inCloud: throw TranscriptTextError.transcriptOnlyInCloud
            case .missing, .unsupportedVersion, .unusable: previous = nil
            }
            guard transcriptBefore.isKept else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: transcriptURL.lastPathComponent])
            }
            // transcript.json is written first, since the text's layer
            // fingerprints it as the text's source (`writeText`), so a later
            // step can fail with the new transcript in place: writing the
            // text, keeping a copy of the text it replaces, or saving the
            // index. Putting back what the install wrote keeps this order,
            // which is simpler than writing transcript.json last, as that
            // would mean fingerprinting it before it exists (transcripts
            // review, item 3). The text then still agrees with its
            // transcript, and a session's next save is never laid over a
            // transcript this install left behind.
            // Size and date alone cannot distinguish a competing save.
            // Remember only files we actually wrote, with their digests.
            var transcriptWritten: String?
            var textWritten: (before: PackageFileBeforeInstall, digest: String)?
            do {
                let bytes = try encoded(transcript)
                guard try installText(bytes, replacing: earlier, for: book, at: transcriptURL) != nil else {
                    if keepingExisting || reviewed != nil { throw Revision(earlier?.bytes).refusal }
                    throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: transcriptURL.lastPathComponent])
                }
                let sourceDigest = hasher.digestOfData(bytes)
                transcriptWritten = sourceDigest
                let written = try TranscriptTextLoader.writeText(
                    of: transcript,
                    sourceDigest: sourceDigest,
                    for: book,
                    over: audioIndex,
                    replacing: writtenDigest,
                    previous: previous,
                    hasher: hasher,
                    isDataless: isDataless,
                    keepCopy: keepCopy
                )
                if let before = written.replaced {
                    textWritten = (before, written.layer.textCacheFingerprint.cache.digest)
                }
                // A transcription again replaces the text whatever its bytes,
                // so the reading text kept for the old one goes too.
                book.home.readingTexts().remove(bookID: book.id)
                var index = audioIndex
                index.transcript = written.layer
                let recorded = try saveIndex(book, index)
                return TranscriptInstallation(index: index, text: written.text, recordedBook: recorded)
            } catch {
                if let transcriptWritten {
                    transcriptBefore.putBack(overDigest: transcriptWritten, of: book, logTag: logTag, hasher: hasher)
                }
                if let textWritten {
                    textWritten.before.putBack(overDigest: textWritten.digest, of: book, logTag: logTag, hasher: hasher)
                }
                throw error
            }
        }
    }
}

// MARK: - Whether a Book Has a Transcript

extension TranscriptStore {
    /// Whether `book`'s package holds a transcript, transcript.json, on this
    /// Mac or only in iCloud: a look at the package's folder, never a read,
    /// so nothing is downloaded, and whether the transcript can be read is
    /// not known from it. An install that keeps a transcript the book has
    /// looks with it (`install`'s `keepingExisting`), and so does an import
    /// deciding whether to offer to transcribe its book
    /// (`TranscriptionOffers`).
    static func hasTranscript(of book: Book) -> Bool {
        FileManager.default.fileExists(atPath: TextMouthPaths.transcriptPath(in: book.tmbDirectory).path)
    }

    /// What transcript.json says of where its transcript came from and of
    /// whether the listener has touched it, decoded without its sentences.
    struct Provenance: Decodable, Equatable {
        /// The transcript's layout version.
        let version: Int
        /// Where the transcript came from, when recognition did not make it.
        let source: TranscriptSource?
        /// Whether the listener edited it or cleaned it up.
        let isTouched: Bool

        private enum CodingKeys: String, CodingKey {
            case version, source, editedAt, cleanedUp
        }

        /// Reads the fields above, and no others. Whether the listener
        /// touched the transcript is whether either field is there at all,
        /// whatever it holds: transcript.json leaves each out until then.
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            version = try fields.decode(Int.self, forKey: .version)
            source = try fields.decodeIfPresent(TranscriptSource.self, forKey: .source)
            isTouched = fields.contains(.editedAt) || fields.contains(.cleanedUp)
        }

        /// Whether the transcript is of the layout this TextMouth writes,
        /// whose fields it can vouch for.
        var isOfThisLayout: Bool {
            version == Transcript.currentVersion
        }
    }

    /// Whether the transcript in the package at `package` is a podcast's
    /// own, fetched with its episode (FMT25), that the listener has neither
    /// edited nor cleaned up: one nothing of the listener's would be lost
    /// with. Read without downloading anything. Any doubt answers false, so
    /// the transcript is taken for the listener's: no transcript, one only
    /// in the cloud, one that cannot be read, one of another layout, and one
    /// of an origin this TextMouth does not know. It is only a read: a file
    /// that cannot be used is left where it is, as a read for the reader
    /// would not leave it.
    ///
    /// The main thread asks this before a removal, for an unopened episode
    /// holding nothing else of the listener's. A long transcript runs to
    /// megabytes, so its sentences are never decoded for the question
    /// (`Provenance`).
    static func holdsUntouchedPodcastTranscript(
        in package: URL,
        using reader: SavedFile.Reader = SavedFile.readWithoutDownloading
    ) -> Bool {
        guard let provenance = provenance(in: package, using: reader) else { return false }
        return provenance.isOfThisLayout && provenance.source?.knownOrigin == .podcast && !provenance.isTouched
    }

    /// Where the transcript in the package at `package` came from, and
    /// whether the listener touched it (`Provenance`), read without its
    /// sentences and without downloading anything; nil for no transcript,
    /// one only in the cloud, and one that cannot be read. A file that
    /// cannot be used is left where it is.
    static func provenance(
        in package: URL,
        using reader: SavedFile.Reader = SavedFile.readWithoutDownloading
    ) -> Provenance? {
        guard case .contents(let bytes) = SavedFile.read(TextMouthPaths.transcriptPath(in: package), using: reader) else {
            return nil
        }
        return try? JSONDecoder().decode(Provenance.self, from: bytes)
    }
}

// MARK: - Putting Back What a Failed Install Wrote

/// A file of a book's package as an install found it before writing over it
/// (`TranscriptStore.install`), or a re-read in another encoding
/// (`LibraryViewModel.readTextAgain`, encodingchoice), kept so that a step
/// failing afterwards can put it back exactly: its bytes, and its access and
/// modification times, since the book's record and an Edit Text session's
/// baseline know the file by its size and modification time; or that there
/// was no file. Nothing is downloaded to keep it, so a file only in the
/// cloud, or one that can't be read, is not kept.
struct PackageFileBeforeInstall {
    /// What the file was before the install.
    private enum State {
        /// There was no file.
        case missing
        /// The file's bytes, its stamp, and its access and modification
        /// times, as stat(2) gave them.
        case kept(Data, stamp: FileStamp, times: [timespec])
        /// The file was only in the cloud, or could not be read.
        case unkept

        /// Keep the times from before the read, including the access time.
        static func snapshot(_ bytes: Data, status: stat) -> State {
            .kept(bytes, stamp: stamp(of: status), times: [status.st_atimespec, status.st_mtimespec])
        }
    }

    /// Where the file is.
    let url: URL
    private let state: State

    /// A stamp from the same examination that established the file's type.
    private static func stamp(of status: stat) -> FileStamp {
        FileStamp(
            byteCount: Int64(status.st_size),
            modificationTimeNanoseconds: FileStamp.nanoseconds(since1970: status.st_mtimespec)
        )
    }

    /// An exchange or rollback acts on the name itself. A link that has
    /// taken its place can point to identical bytes and still isn't ours.
    static func regularFileStamp(_ url: URL) -> FileStamp? {
        var status = stat()
        guard lstat(url.path, &status) == 0, status.st_mode & S_IFMT == S_IFREG else { return nil }
        return stamp(of: status)
    }

    /// The file at `url` as it is now: examined first, then read with
    /// dataless files left in the cloud.
    init(_ url: URL) {
        self.url = url
        var status = stat()
        let examined = url.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            return stat(path, &status) == 0
        }
        switch SavedFile.read(url, using: SavedFile.readWithoutDownloading) {
        case .missing:
            state = .missing
        case .contents(let bytes) where examined:
            state = .snapshot(bytes, status: status)
        case .contents, .inCloud, .unreadable:
            state = .unkept
        }
    }

    /// Only a free name or a regular file we can read may be replaced by
    /// transcript text. A read follows a link, but an exchange moves it.
    /// This snapshot serves both the exchange and a possible rollback.
    init(checkingTextAt url: URL) throws {
        self.url = url
        var status = stat()
        guard lstat(url.path, &status) == 0 else {
            guard errno == ENOENT else { throw TranscriptTextError.textNotKept }
            state = .missing
            return
        }
        guard status.st_mode & S_IFMT == S_IFREG else { throw TranscriptTextError.textNotKept }
        switch SavedFile.read(url, using: SavedFile.readWithoutDownloading) {
        case .contents(let bytes): state = .snapshot(bytes, status: status)
        case .inCloud: throw TranscriptTextError.textOnlyInCloud
        case .missing, .unreadable: throw TranscriptTextError.textNotKept
        }
    }

    /// Puts back each of `files` that the install wrote, each given with the
    /// stamp its write left (nil when the install never wrote it), after an
    /// install of `book` failed. A file whose stamp is no longer the one its
    /// write left was written since by someone else, such as the user's
    /// editor saving content.md, and is left as it is, as is one the write
    /// left exactly as it was. When a file the install replaced was not
    /// kept, because it was only in the cloud or could not be read, none is
    /// put back: the new transcript then stays with any text written from
    /// it, and the next open of the book writes the text from transcript.json
    /// if none was. A file that cannot be put back is named in the debug log,
    /// in a line beginning with `logTag` that says `work` failed.
    static func putBack(
        _ files: [(file: PackageFileBeforeInstall, written: FileStamp?)],
        of book: Book,
        after work: String = "the install",  // l10n: no (written to the debug log)
        logTag: String = TranscriptStore.logTag
    ) {
        let replaced = files.filter { $0.file.stillHolds($0.written) }.map(\.file)
        guard replaced.allSatisfy(\.isKept) else { return }
        for file in replaced { file.restoreOrLog(for: book, after: work, logTag: logTag) }
    }

    /// Report a failed recovery by domain and code. The system's own
    /// words can name the package's folder by its absolute path.
    private func restoreOrLog(for book: Book, after work: String, logTag: String) {
        do {
            try restore()
        } catch {
            let failure = error as NSError
            DiagnosticLog.event(
                .storage,
                "\(logTag): \(book.diagnosticTitle): \(url.lastPathComponent) could not be put back "
                    + "after \(work) failed: error \(failure.code) in \(failure.domain)"
            )
        }
    }

    /// Read a possible write of ours. Only confirm its stamp if the bytes
    /// match and the same regular file survived the comparison. A sync can
    /// restore both length and date while we read or hash a long file.
    /// The bytes alone can still tell us whether to keep an earlier copy.
    static func checkWrite(at url: URL, matching matches: (Data) -> Bool) -> (bytes: Data?, confirmedStamp: FileStamp?) {
        guard let stamp = regularFileStamp(url), let identity = ContentFileIdentity(of: url),
              let bytes = try? SavedFile.readWithoutDownloading(url) else { return (nil, nil) }
        guard matches(bytes), ContentFileIdentity(of: url) == identity,
              regularFileStamp(url) == stamp else { return (bytes, nil) }
        return (bytes, stamp)
    }

    /// Undo only the bytes this operation installed (B124). A coarse
    /// timestamp can survive a rewrite, so compare the actual bytes with
    /// the old ones too. Keep the earlier version beside a later save.
    func putBack(overDigest written: String?, of book: Book, logTag: String, hasher: FingerprintHasher = .md5) {
        let current = Self.checkWrite(at: url) { hasher.digestOfData($0) == written }
        if let stamp = current.confirmedStamp {
            if let earlier = keptFile, earlier.stamp == stamp, earlier.bytes == current.bytes { return }
            restoreOrLog(for: book, after: "the update", logTag: logTag) // l10n: no (debug log)
            return
        }
        guard let earlier = keptBytes, earlier != current.bytes else { return }
        guard let copy = BookTextEditSessions.keepCopy(of: url, bytes: earlier) else {
            DiagnosticLog.event(.storage, "\(logTag): \(book.diagnosticTitle): could not keep the earlier \(url.lastPathComponent)")
            return
        }
        DiagnosticLog.event(.storage, "\(logTag): \(book.diagnosticTitle): earlier text kept as \(copy.lastPathComponent)")
        Task { @MainActor [title = book.title, name = url.lastPathComponent] in
            // For a record or index the earlier text belongs to that file.
            let label = PackageFileNames.isKeptMetadataCopy(copy.lastPathComponent)
                ? SentenceWording.commaJoined([title, name]) : title
            VoiceOverAnnouncer.announce(SentenceWording.labelled(label, KeptCopyWording.kept))
        }
    }

    /// Whether the install replaced this file and the file still holds that
    /// write: `written` is the stamp the write left, it is not the stamp
    /// the file had before, and the file has it now.
    private func stillHolds(_ written: FileStamp?) -> Bool {
        guard let written else { return false }
        if case .kept(_, let stamp, _) = state, stamp == written { return false }
        return Self.regularFileStamp(url) == written
    }

    /// Whether the file's state before the install is known, so it can be
    /// put back.
    var isKept: Bool {
        if case .unkept = state { return false }
        return true
    }

    /// The bytes and the stamp they had when read, for a checked exchange.
    var keptFile: (bytes: Data, stamp: FileStamp)? {
        if case .kept(let bytes, let stamp, _) = state { return (bytes, stamp) }
        return nil
    }

    /// The bytes the file had, nil when there was none or they were not kept.
    var keptBytes: Data? { keptFile?.bytes }

    /// Puts the file back as it was: removes a file there was none of, or
    /// writes its bytes back and then its times.
    /// - Throws: Why the file could not be removed, written, or dated.
    private func restore() throws {
        switch state {
        case .missing:
            try FileManager.default.removeItem(at: url)
            StoreFetch.noteDeleted([url.lastPathComponent], in: url.deletingLastPathComponent())
        case .kept(let bytes, _, let times):
            try SavedFile.write(bytes, to: url)
            let dated = url.withUnsafeFileSystemRepresentation { path -> Bool in
                guard let path else { return false }
                return utimensat(AT_FDCWD, path, times, 0) == 0
            }
            guard dated else { throw POSIXError(errno: errno) }
        case .unkept:
            break
        }
    }

    // MARK: Kept Through a Stop (FR33's review)

    /// What a file kept aside on disk records of itself, beside its bytes
    /// (`keepAside(in:)`): enough to make the same `PackageFileBeforeInstall`
    /// again in a later run of the app (`init(_:from:in:)`), when the work
    /// that kept it was stopped before it could put the file back or finish.
    struct Aside: Codable, Equatable, Sendable {
        /// The file's name in its package, and the name of the copy of its
        /// bytes in the folder it was kept in.
        var name: String
        /// Whether there was a file; when false, no bytes were kept.
        var hadFile: Bool
        /// The file's access time, in nanoseconds since 1970.
        var accessTime: Int64
        /// The file's modification time, in nanoseconds since 1970.
        var modificationTime: Int64
    }

    /// Why a file could not be kept aside: it was only in the cloud, or it
    /// could not be read, so what it held is not known.
    struct NotKept: Error {}

    /// Writes what this file was to `folder`, which exists: its bytes under
    /// its own name, when there was a file, and returns what says the rest.
    /// - Throws: `NotKept` for a file whose state is not known; why the
    ///   bytes could not be written.
    func keepAside(in folder: URL) throws -> Aside {
        let name = url.lastPathComponent
        switch state {
        case .missing:
            return Aside(name: name, hadFile: false, accessTime: 0, modificationTime: 0)
        case .kept(let bytes, _, let times):
            try SavedFile.write(bytes, to: folder.appendingPathComponent(name, isDirectory: false))
            return Aside(
                name: name,
                hadFile: true,
                accessTime: times.first.map(FileStamp.nanoseconds(since1970:)) ?? 0,
                modificationTime: times.last.map(FileStamp.nanoseconds(since1970:)) ?? 0
            )
        case .unkept:
            throw NotKept()
        }
    }

    /// The file at `url` as `aside` and the bytes beside it in `folder` say
    /// it was (`keepAside(in:)`), whatever is at `url` now.
    /// - Throws: Why the kept bytes could not be read.
    init(_ url: URL, from aside: Aside, in folder: URL) throws {
        self.url = url
        guard aside.hadFile else {
            state = .missing
            return
        }
        let bytes = try Data(contentsOf: folder.appendingPathComponent(aside.name, isDirectory: false))
        state = .kept(
            bytes,
            stamp: FileStamp(byteCount: Int64(bytes.count), modificationTimeNanoseconds: aside.modificationTime),
            times: [Self.time(nanoseconds: aside.accessTime), Self.time(nanoseconds: aside.modificationTime)]
        )
    }

    /// `nanoseconds` since 1970 as stat(2) and utimensat(2) say a time, the
    /// inverse of `FileStamp.nanoseconds(since1970:)`.
    private static func time(nanoseconds: Int64) -> timespec {
        var seconds = nanoseconds / 1_000_000_000
        var fraction = nanoseconds % 1_000_000_000
        // Floored, so a time before 1970 keeps a fraction counted from 0 up, as a timespec must.
        if fraction < 0 {
            seconds -= 1
            fraction += 1_000_000_000
        }
        return timespec(tv_sec: Int(seconds), tv_nsec: Int(fraction))
    }

    /// Whether the file at `url` is now as it was: there is none where there
    /// was none, or it has the bytes kept and their size and modification
    /// time. Read without downloading; a file that cannot be read, or whose
    /// state before is not known, is not as it was.
    var isAsItWas: Bool {
        switch (state, SavedFile.read(url, using: SavedFile.readWithoutDownloading)) {
        case (.missing, .missing):
            return true
        case (.kept(let bytes, let stamp, _), .contents(let now)):
            return now == bytes && FileStamp(of: url) == stamp
        default:
            return false
        }
    }

    /// Puts the file back as it was, whatever is there now, as a launch does
    /// for work a stop cut short (`RereadJournal`). A file that is already
    /// as it was is left alone, so putting back twice is harmless.
    /// - Throws: Why the file could not be removed, written, or dated.
    func putBackWhateverIsThere() throws {
        guard !isAsItWas else { return }
        try restore()
    }
}
