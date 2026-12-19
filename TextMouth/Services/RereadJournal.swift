import Foundation
import os
import TextMouthBase
import TextMouthParsers

// MARK: - A Re-read Is Whole or Not at All (FR33's review)

/// What a re-read from Book Information keeps of a book just before it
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
/// commit the stop fell on (`recover(_:access:)`): a record that describes
/// the content.md there is whole, and only the journal goes; otherwise the
/// text and its index are put back as they were, so the book is as it was
/// before the re-read. Either way the book is never left half read again.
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
        /// The text a batch intended to install. Older journals and single-book
        /// encoding changes do not carry this field.
        var batchDigest: String?
    }

    /// The journal's own folder in the journals folder, named
    /// "<book ID> <UUID>" so that no two re-reads share one.
    let folder: URL
    /// What the journal keeps of the book besides its files.
    let record: Record

    // MARK: Beginning and Finishing

    /// Why a re-read did not begin: what the book held could not be kept, so
    /// nothing of it is replaced.
    struct NotBegun: Error {}

    /// Keeps `text` and `index`, `book`'s content.md and contentIndex.json as
    /// a re-read found them, in a new folder of its own in `folder` (made,
    /// with `folder`, as needed), and writes the record last. A failure
    /// removes the new folder before it throws. A batch supplies the digest
    /// of its intended write and reports the original error itself.
    /// - Throws: `NotBegun` when either file could not be kept: it was only
    ///   in the cloud or unreadable, or the journal could not be written.
    static func begin(
        for book: Book,
        text: PackageFileBeforeInstall,
        index: PackageFileBeforeInstall,
        batchDigest: String? = nil,
        in folder: URL = MachineLocalPaths.rereadJournals
    ) throws -> RereadJournal {
        let name = "\(book.id.uuidString) \(UUID().uuidString)"
        let journalFolder = folder.appendingPathComponent(name, isDirectory: true)
        let fileManager = FileManager.default
        // In use before its folder exists, so a listing meanwhile leaves the half-made journal alone.
        inUse.withLock { _ = $0.insert(name) }
        do {
            try fileManager.createDirectory(at: journalFolder, withIntermediateDirectories: true)
            let record = Record(
                bookID: book.id, title: book.title, takenAt: Date(),
                text: try text.keepAside(in: journalFolder), index: try index.keepAside(in: journalFolder),
                batchDigest: batchDigest
            )
            try JSONEncoder().encode(record).write(to: recordURL(in: journalFolder), options: .atomic)
            return RereadJournal(folder: journalFolder, record: record)
        } catch {
            try? fileManager.removeItem(at: journalFolder)
            inUse.withLock { _ = $0.remove(name) }
            // A batch reports the original problem once through TEXT_CACHE_FAILED.
            if batchDigest != nil { throw error }
            // By its domain and code: an error's own words can name a folder by its absolute path.
            let failure = error as NSError
            DiagnosticLog.event(
                .storage, "\(logTag): \(book.title): not begun, error \(failure.code) in \(failure.domain)"
            )
            throw NotBegun()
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
    /// is missing or cannot be read was left before anything of its book was
    /// replaced, and is removed. A missing `folder` holds no journals, and
    /// files in it that are not folders are left alone.
    static func leftovers(in folder: URL = MachineLocalPaths.rereadJournals) -> [RereadJournal] {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: []
        ) else { return [] }
        let busy = inUse.withLock { $0 }
        var finished: [RereadJournal] = []
        for entry in entries {
            guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                  !busy.contains(entry.lastPathComponent) else { continue }
            // Named from `folder` rather than taken as listed, which may spell the path differently (/private/var for /var).
            let journalFolder = folder.appendingPathComponent(entry.lastPathComponent, isDirectory: true)
            if let data = try? Data(contentsOf: recordURL(in: journalFolder)),
               let record = try? JSONDecoder().decode(Record.self, from: data) {
                finished.append(RereadJournal(folder: journalFolder, record: record))
            } else {
                try? fileManager.removeItem(at: journalFolder)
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
        /// The record describes content.md, or a later save superseded
        /// the batch write. Only the journal went.
        case whole
        /// The text and its index were put back as they were before the
        /// re-read, and the journal went.
        case putBack
        /// Nothing was done, and the journal stays for a later launch: the
        /// book's text or record is only in the cloud, or a file could not
        /// be put back.
        case left
    }

    /// How the debug log's lines of a journal begin.
    static let logTag = "REREAD_JOURNAL" // l10n: no (a debug-log tag)

    /// Settles this journal, which a stop left, for `book`, the row of its
    /// book with its paths in the data directory in use now.
    ///
    /// The record decides which side of the commit the stop fell on, since
    /// the record is the last of the three files a re-read writes: when the
    /// fingerprint it keeps of content.md is that of the content.md there,
    /// the book is whole, with the new reading or with nothing replaced, and
    /// only the journal goes. Otherwise content.md holds a reading the
    /// record never took: it and contentIndex.json are put back, bytes and
    /// times, so the record describes them again, as before the re-read.
    /// The copies of the old text a rebuild kept for the book's places since
    /// the journal began go too (`PlaceSnapshot`): the places still stand in
    /// the text put back, and must not be moved to a text that is gone. So
    /// does the reading text this device kept for the book.
    ///
    /// Nothing is downloaded: with the text or the record only in the cloud,
    /// the journal stays. Putting back is safe to do twice, so a stop during
    /// a recovery is finished by the next.
    func recover(_ book: Book, access: MaintenanceFileAccess) -> Recovery {
        do {
            try access.requireOnThisMac(book, reading: [.textCache, .record])
        } catch {
            return .left
        }
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let recorded = (try? BookInfo.load(from: book.tmbDirectory))?.state.textCacheFingerprint?.cache.digest
        let current = try? access.read(cacheURL) { try access.hasher.digestOfFile(cacheURL) }
        if let recorded, recorded == current {
            finish()
            return .whole
        }
        // An editor can save after the app stopped. Only undo the bytes this
        // batch wrote. If we cannot inspect them, keep the journal for later.
        if let intended = record.batchDigest, access.presence(of: cacheURL) == .present {
            guard let current else { return .left }
            if current != intended {
                finish()
                return .whole
            }
        }
        do {
            let indexURL = TextMouthPaths.contentIndexPath(in: book.tmbDirectory)
            try PackageFileBeforeInstall(cacheURL, from: record.text, in: folder).putBackWhateverIsThere()
            try PackageFileBeforeInstall(indexURL, from: record.index, in: folder).putBackWhateverIsThere()
        } catch {
            let failure = error as NSError
            DiagnosticLog.event(
                .storage, "\(Self.logTag): \(record.title): not put back, error \(failure.code) in \(failure.domain)"
            )
            return .left
        }
        for copy in PlaceSnapshot.leftovers() where copy.record.bookID == record.bookID && copy.record.takenAt >= record.takenAt {
            copy.discard()
        }
        ReadingTextCache.shared.remove(bookID: record.bookID)
        finish()
        DiagnosticLog.event(
            .storage, "\(Self.logTag): \(record.title): a re-read was stopped before its record was written; the text is as it was before it"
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
    /// book is whole already, or has its text put back as it was. It runs on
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
        let journals = RereadJournal.leftovers()
        guard !journals.isEmpty else { return [] }
        let rows = Dictionary(library.books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let boundary = StorageBoundary.shared
        return journals.compactMap { journal in
            guard let row = rows[journal.record.bookID] else { return nil }
            return boundary.perform(.textExtraction) { _ in
                journal.recover(boundary.rebasedToCurrent(row), access: access)
            }
        }
    }
}
