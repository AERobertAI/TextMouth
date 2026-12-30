import Foundation
import os
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

// MARK: - A Re-read Is Whole or Not at All (FR33's review)

/// What a re-read from Book Settings keeps of a book just before it
/// replaces the book's text: content.md and contentIndex.json as they were,
/// their bytes and their times, in a folder of this device's own
/// (`MachineLocalPaths.rereadJournals`), until the book's record holds the
/// new reading.
///
/// A re-read writes three files in turn: content.md, contentIndex.json, and
/// bookInfo.json, the record, which takes the choice (the encoding, the
/// braille code, the braille file characters) with the new text's
/// fingerprint. A failure in between is put back by the re-read itself
/// (`PackageFileBeforeInstall.putBack`). A stop is not: iOS may end an app
/// that left the screen, and a Mac can lose power, with the new text written
/// and the record still describing the old one. The next launch would take
/// that text for an edit the listener made, and keep it beside a record that
/// names the old choice.
///
/// So the journal is written before content.md is replaced and removed once
/// the record is, or once the re-read has put everything back. A launch that
/// finds one (`leftovers(in:)`) asks the book's record which side of the
/// commit the stop fell on. Only an uncommitted write of our own is
/// undone. An editor may have saved another text since the stop.
struct RereadJournal: Sendable {
    /// The name of the record inside a journal's folder. It is written last,
    /// so a folder without it was never finished, and nothing had been
    /// replaced yet when it was left.
    static let recordFileName = "reread.json"

    /// The folder names of the journals this run of TextMouth began and has
    /// not finished: re-reads under way, which `leftovers(in:)` neither
    /// lists nor removes, so a recovery that runs while a book is read again
    /// (as when another library opens) never puts that book back under it.
    private static let inUse = OSAllocatedUnfairLock(initialState: Set<String>())

    /// What a journal keeps of a book besides the two files' bytes.
    struct Record: Codable, Equatable, Sendable {
        /// The book.
        var bookID: UUID
        /// The book's title, by which the debug log's line names it.
        var title: String
        /// When the journal was begun: a copy of the book's old text that a
        /// rebuild kept for its places at or after this (`PlaceSnapshot`)
        /// belongs to the re-read, and goes when the text is put back.
        var takenAt: Date
        /// content.md as it was.
        var text: PackageFileBeforeInstall.Aside
        /// contentIndex.json as it was.
        var index: PackageFileBeforeInstall.Aside
        /// Digest of the intended content.md. Keep the original batch key on
        /// disk. Older single-book journals have no digest.
        var batchDigest: String?
        /// Replace Existing keeps the book's ID. The original's checksum
        /// distinguishes the two books even when their text is identical.
        /// Absent in journals begun before this check.
        var sourceDigest: String?
    }

    /// The journal's own folder in the journals folder, named
    /// "<book ID> <UUID>" so that no two re-reads share one.
    let folder: URL
    /// What the journal keeps of the book besides its files.
    let record: Record

    /// Identify an index our write left behind before the record refused it.
    /// A sync or a second reader may have already indexed a different text,
    /// even one with the size and date of the file we wrote.
    func writtenIndexStamp(at url: URL, for stamp: FileStamp?) -> FileStamp? {
        struct Index: Decodable {
            let textCacheFingerprint: TextCacheFingerprint
        }
        guard let stamp, let digest = record.batchDigest else { return nil }
        return PackageFileBeforeInstall.checkWrite(at: url) { bytes in
            guard let index = try? JSONDecoder().decode(Index.self, from: bytes) else { return false }
            let cache = index.textCacheFingerprint.cache
            return cache.stamp == stamp && cache.digest == digest
        }.confirmedStamp
    }

    // MARK: Beginning and Finishing

    /// Why a re-read did not begin: what the book held could not be kept, so
    /// nothing of it is replaced.
    struct NotBegun: Error {}

    /// Keeps `text` and `index`, `book`'s content.md and contentIndex.json as
    /// a re-read found them, in a new folder of its own in `folder` (made,
    /// with `folder`, as needed), and writes the record last. A failure
    /// removes the new folder before it throws. Every writer supplies the
    /// digest of the bytes it is about to install.
    static func begin(
        for book: Book,
        text: PackageFileBeforeInstall,
        index: PackageFileBeforeInstall,
        batchDigest: String,
        in folder: URL = MachineLocalPaths.rereadJournals
    ) throws -> RereadJournal {
        let name = "\(book.id.uuidString) \(UUID().uuidString)"
        let journalFolder = book.home.localFolder(folder).appendingPathComponent(name, isDirectory: true)
        let fileManager = FileManager.default
        // In use before its folder exists, so a listing meanwhile leaves the half-made journal alone.
        inUse.withLock { _ = $0.insert(name) }
        do {
            try fileManager.createDirectory(at: journalFolder, withIntermediateDirectories: true)
            let record = Record(
                bookID: book.id, title: book.title, takenAt: Date(),
                text: try text.keepAside(in: journalFolder), index: try index.keepAside(in: journalFolder),
                batchDigest: batchDigest, sourceDigest: book.md5Hash
            )
            try SavedFile.write(JSONEncoder().encode(record), to: recordURL(in: journalFolder))
            return RereadJournal(folder: journalFolder, record: record)
        } catch {
            try? fileManager.removeItem(at: journalFolder)
            inUse.withLock { _ = $0.remove(name) }
            throw error
        }
    }

    /// Removes the journal's folder, which this run then no longer uses: the
    /// book's record holds the new reading, or everything was put back. A
    /// folder already gone is no error.
    func finish() {
        try? FileManager.default.removeItem(at: folder)
        Self.inUse.withLock { _ = $0.remove(folder.lastPathComponent) }
    }

    // MARK: Finding

    /// Where the record is kept in a journal folder `folder`.
    private static func recordURL(in folder: URL) -> URL {
        folder.appendingPathComponent(recordFileName, isDirectory: false)
    }

    /// Every finished journal in `folder` that no re-read of this run is
    /// still using (`inUse`), newest first by `record.takenAt` (ties by
    /// folder name): of two for one book, undoing the older first would put
    /// its text back over an edit saved between them. A folder whose record
    /// is certainly missing was left before anything of its book was
    /// replaced, and is removed. One whose record is there but cannot be
    /// read now stays for a later launch: it may hold the only copy of the
    /// text a stopped re-read replaced (B253). A missing `folder` holds no
    /// journals, and files in it that are not folders are left alone.
    static func leftovers(in folder: URL = MachineLocalPaths.rereadJournals) -> [RereadJournal] {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: []
        ) else { return [] }
        let busy = inUse.withLock { $0 }
        var finished: [RereadJournal] = []
        for entry in entries {
            guard FolderContents.isFolder(entry), !busy.contains(entry.lastPathComponent) else { continue }
            // Named from `folder` rather than taken as listed, which may spell the path differently (/private/var for /var).
            let journalFolder = folder.appendingPathComponent(entry.lastPathComponent, isDirectory: true)
            if let data = try? Data(contentsOf: recordURL(in: journalFolder)),
               let record = try? JSONDecoder().decode(Record.self, from: data) {
                finished.append(RereadJournal(folder: journalFolder, record: record))
            } else if MaintenanceFileAccess.live.isGone(recordURL(in: journalFolder)) {
                try? fileManager.removeItem(at: journalFolder)
            } else {
                DiagnosticLog.event(.storage, "\(logTag): a journal's record can't be read now, so the journal stays")
            }
        }
        return finished.sortedStably {
            $0.record.takenAt != $1.record.takenAt
                ? $0.record.takenAt > $1.record.takenAt
                : $0.folder.lastPathComponent < $1.folder.lastPathComponent
        }
    }

    // MARK: Recovering

    /// What a launch made of a journal a stop left (`recover(_:access:)`).
    enum Recovery: Equatable, Sendable {
        /// The record describes content.md, or the text may be a later save.
        /// Any distinct earlier text needed for recovery was kept beside it.
        case whole
        /// The text and its index were put back as they were before the
        /// re-read, and the journal went.
        case putBack
        /// The journal stays for a later launch because a file could not
        /// be read, kept or put back.
        case left
    }

    /// How the debug log's lines of a journal begin.
    static let logTag = "REREAD_JOURNAL" // l10n: no (a debug-log tag)

    /// Settles this journal, which a stop left, for `book`, the row of its
    /// book with its paths in the data directory in use now.
    ///
    /// A matching record settles the journal. Otherwise undo only the
    /// journaled write, or restore missing text. With a different text or
    /// no digest to identify our write, preserve both versions and leave
    /// the places for the usual edit recovery. A failed copy must leave
    /// the journal intact for another launch.
    @MainActor
    func recover(_ book: Book, access: MaintenanceFileAccess) -> Recovery {
        do {
            try access.requireOnThisMac(book, reading: [.textCache, .record])
        } catch {
            return .left
        }
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let recordURL = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
        let indexURL = TextMouthPaths.contentIndexPath(in: book.tmbDirectory)
        // A sync can finish the very write this journal was about to
        // undo, delivering only its index or its record during a long read.
        let savedRecord = ContentFileIdentity(of: recordURL)
        let savedIndex = ContentFileIdentity(of: indexURL)
        let savedText = ContentFileIdentity(of: cacheURL)
        // A batch may be creating a book's first record. A record that
        // exists but cannot be read may already describe a committed write.
        let info = try? access.read(recordURL) { try BookInfo.load(from: book.tmbDirectory) }
        guard info != nil || access.presence(of: recordURL) == .absent else { return .left }
        // This library may have taken a different book at the same path
        // while the app was away. Leave both its files and the journal alone.
        guard book.id == record.bookID, record.sourceDigest == nil || record.sourceDigest == book.md5Hash else { return .left }
        if let info, info.metadata.bookID != book.id || info.metadata.md5Hash != book.md5Hash { return .left }
        /// A save can keep both the length and the date. Also distinguish
        /// a missing file from a name that we could not read.
        func unchanged(_ url: URL, since identity: ContentFileIdentity?) -> Bool {
            guard let identity else { return access.isGone(url) }
            return PackageFileBeforeInstall.regularFileStamp(url) != nil && ContentFileIdentity(of: url) == identity
        }
        let current = try? access.hasher.digestOfFile(cacheURL)
        guard unchanged(cacheURL, since: savedText), unchanged(recordURL, since: savedRecord) else { return .left }
        if let current, current == info?.state.textCacheFingerprint?.cache.digest {
            finish()
            return .whole
        }
        // A refused read is not evidence that the text is missing.
        guard current != nil || access.presence(of: cacheURL) == .absent else { return .left }
        do {
            let text = try PackageFileBeforeInstall(cacheURL, from: record.text, in: folder)
            if let current, current != record.batchDigest {
                // A stop before the write can leave the earlier text itself.
                // Edit Text also reuses a copy already made before the re-read.
                if let earlier = text.keptBytes, access.hasher.digestOfData(earlier) != current {
                    guard let copy = BookTextEditSessions.keepCopy(of: cacheURL, bytes: earlier) else { return .left }
                    DiagnosticLog.event(
                        .storage, "\(Self.logTag): \(book.diagnosticTitle): left the current text in place, earlier text kept as \(copy.lastPathComponent)"
                    )
                    VoiceOverAnnouncer.announce(SentenceWording.labelled(book.title, KeptCopyWording.kept))
                }
                finish()
                return .whole
            }
            // Restore the index first. Until the text matches the record the
            // next launch can still tell a stop here needs another attempt.
            let index = try PackageFileBeforeInstall(indexURL, from: record.index, in: folder)
            guard unchanged(indexURL, since: savedIndex), unchanged(recordURL, since: savedRecord),
                  unchanged(cacheURL, since: savedText) else { return .left }
            try index.putBackWhateverIsThere()
            // An editor may have saved even while the index was being restored.
            guard unchanged(recordURL, since: savedRecord), unchanged(cacheURL, since: savedText) else { return .left }
            try text.putBackWhateverIsThere()
        } catch {
            let failure = error as NSError
            DiagnosticLog.event(
                .storage, "\(Self.logTag): \(book.feedLink?.logTag ?? record.title): not put back, error \(failure.code) in \(failure.domain)"
            )
            return .left
        }
        let copies = PlaceSnapshot.leftovers(in: book.home.localFolder(MachineLocalPaths.placeSnapshots))
        for copy in copies where copy.record.bookID == record.bookID && copy.record.takenAt >= record.takenAt {
            copy.discard()
        }
        book.home.readingTexts().remove(bookID: record.bookID)
        finish()
        DiagnosticLog.event(
            .storage, "\(Self.logTag): \(book.feedLink?.logTag ?? record.title): a re-read was stopped before its record was written; the text is as it was before it"
        )
        return .putBack
    }

    // MARK: Test Seams

    /// Where a test may stop a re-read, as the system stops an app.
    enum Stage: Sendable {
        /// content.md holds the new reading; the record holds the old one.
        case textWritten
        /// The record holds the new reading; the journal is still there.
        case committed
    }

    /// What a stopped re-read throws: nothing after it runs, neither the
    /// commit, nor the putting back, nor the journal's end.
    struct Stopped: Error {}

    /// Says whether a re-read stops at a stage; nil in the app. A test sets
    /// it to stand for the app being ended half-way through a re-read.
    private static let stop = OSAllocatedUnfairLock<(@Sendable (Stage) -> Bool)?>(initialState: nil)

    /// Sets, or with nil clears, what says whether a re-read stops at a
    /// stage. For tests only.
    static func stopForTesting(_ decide: (@Sendable (Stage) -> Bool)?) {
        stop.withLock { $0 = decide }
    }

    /// Whether a test stops the re-read at `stage`; never in the app.
    static func stops(at stage: Stage) -> Bool {
        stop.withLock { $0 }?(stage) ?? false
    }

    /// Forgets which journals this run is still using, as an ended app does:
    /// each becomes a leftover that `leftovers(in:)` lists. Tests call it
    /// after a stopped re-read, to stand for the next launch.
    static func forgetJournalsInUse() {
        inUse.withLock { $0.removeAll() }
    }
}

// MARK: - At Launch

extension LibraryViewModel {
    /// Settles the re-reads a stop left half-way (`RereadJournal`), before
    /// any other launch pass, or any reader, looks at a book's text: each
    /// book keeps a later save or has its interrupted write undone. It runs on
    /// the calling thread, the main actor's at launch, since it must end
    /// before anything else reads the book; with no journal, as at nearly
    /// every launch, it only lists one folder of this device's own. A
    /// journal of a book this library does not hold is left for the library
    /// that does.
    /// - Parameter access: How the books' files are reached (FR02); nothing
    ///   is downloaded.
    /// - Returns: What was made of each journal settled, for tests.
    @discardableResult
    func settleStoppedRereads(access: MaintenanceFileAccess = .live) -> [RereadJournal.Recovery] {
        let journals = RereadJournal.leftovers(in: home.localFolder(MachineLocalPaths.rereadJournals))
        guard !journals.isEmpty else { return [] }
        let rows = library.books.firstByID
        let boundary = StorageBoundary.shared
        return journals.compactMap { journal in
            guard let row = rows[journal.record.bookID] else { return nil }
            return boundary.perform(.textExtraction) { _ in
                journal.recover(boundary.rebasedToCurrent(row), access: access)
            }
        }
    }
}
