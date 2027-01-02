import XCTest
@testable import TextMouth

/// The ways a library index fixture can be damaged (TODO S01).
enum LibraryIndexDamage {
    /// Cut off before its books, as a crash or a full disk can leave a file: nothing in it can be read.
    case truncated
    /// Cut off among its books, the far longest part of a real one: what stands before them can be read (FU132).
    case cutAmongItsBooks
    /// Well-formed JSON in a layout this version cannot read, as a newer
    /// TextMouth could write: its books is an object, not an array. (A book
    /// in a format this version does not know no longer makes an index
    /// unreadable: its row is kept unshown, V03.)
    case unreadableLayout
    /// Intact JSON that cannot be read: its permissions are mode 000.
    case unreadable
}

/// Stages library index fixtures in the hosted test root for one test and
/// puts everything back afterwards.
///
/// The hosted app's own library model uses that same root, so both index
/// locations must end each test exactly as they began. `capture()` flushes
/// pending saves and records both files; `restore()` gives read permission
/// back, resumes index writes, removes the copies preserved during the test,
/// and restores the original bytes (or removes files that did not exist).
struct LibraryIndexSandbox {
    /// `library.json` in the isolated data root.
    let indexURL: URL
    /// The legacy Application Support index, isolated by `TextMouthPaths`.
    let legacyURL: URL
    /// The reading checkpoint journal beside the index (PERF15), which a
    /// test that stands for a crash leaves behind.
    let checkpointJournalURL: URL
    private let originalIndex: Data?
    private let originalLegacy: Data?
    private let originalCheckpointJournal: Data?
    private let legacyDirectoryExisted: Bool
    private let copiesBefore: Set<URL>

    /// Records the current state. Pending saves are flushed first, so a
    /// debounced write from earlier work cannot land in the middle of a test.
    static func capture() throws -> LibraryIndexSandbox {
        LibraryPersistenceService.flushPendingSave()
        try TextMouthPaths.ensureDirectoryStructure()
        let indexURL = TextMouthPaths.libraryIndexFile
        let legacyURL = try XCTUnwrap(TextMouthPaths.oldLibraryFile)
        let checkpointJournalURL = TextMouthPaths.readingCheckpointsFile
        return LibraryIndexSandbox(
            indexURL: indexURL,
            legacyURL: legacyURL,
            checkpointJournalURL: checkpointJournalURL,
            originalIndex: try? Data(contentsOf: indexURL),
            originalLegacy: try? Data(contentsOf: legacyURL),
            originalCheckpointJournal: try? Data(contentsOf: checkpointJournalURL),
            legacyDirectoryExisted: FileManager.default.fileExists(
                atPath: legacyURL.deletingLastPathComponent().path
            ),
            copiesBefore: Set(Self.preservedCopies(of: [indexURL, legacyURL]))
        )
    }

    /// Puts both index locations back as `capture()` found them and ends any
    /// write suspension the test caused.
    func restore() {
        let copies = Self.preservedCopies(of: [indexURL, legacyURL])
        for url in [indexURL, legacyURL] + copies {
            Self.makeReadable(url)
        }
        LibraryPersistenceService.resumeIndexWrites()
        // A snapshot the test left pending is written now, so it cannot land
        // after the original bytes are put back.
        LibraryPersistenceService.flushPendingSave()
        for copy in copies where !copiesBefore.contains(copy) {
            try? FileManager.default.removeItem(at: copy)
        }
        Self.put(originalIndex, at: indexURL)
        Self.put(originalLegacy, at: legacyURL)
        Self.put(originalCheckpointJournal, at: checkpointJournalURL)
        if !legacyDirectoryExisted {
            try? FileManager.default.removeItem(at: legacyURL.deletingLastPathComponent())
        }
    }

    /// Writes `library`'s index damaged by `damage` at `url` and returns the
    /// bytes on disk (for `.unreadable`, the bytes behind the permission).
    @discardableResult
    func stage(
        _ damage: LibraryIndexDamage,
        of library: Library = LibraryIndexSandbox.sampleLibrary(),
        at url: URL
    ) throws -> Data {
        let bytes = try Self.damagedBytes(damage, of: library)
        try place(bytes, at: url)
        if damage == .unreadable {
            XCTAssertEqual(chmod(url.path, 0o000), 0)
            XCTAssertThrowsError(try Data(contentsOf: url), "the fixture must really be unreadable")
        }
        return bytes
    }

    /// Writes `library` as a valid index at `url` and returns its bytes.
    @discardableResult
    func stageValid(_ library: Library, at url: URL) throws -> Data {
        let bytes = try Self.encoded(library)
        try place(bytes, at: url)
        return bytes
    }

    /// Writes `bytes` at `url`, creating its folder and replacing any earlier
    /// file. The legacy index is read only when the current one is absent, so
    /// placing a legacy fixture also removes the current index.
    private func place(_ bytes: Data, at url: URL) throws {
        if url != indexURL {
            try? FileManager.default.removeItem(at: indexURL)
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try bytes.write(to: url, options: .atomic)
    }

    // MARK: - Fixtures

    /// A library whose folders, sort settings, manual order, and reading state
    /// live only in the index: exactly what an unreadable index used to lose.
    static func sampleLibrary() -> Library {
        let shelf = "Recovery Shelf \(UUID().uuidString.prefix(8))"
        let reading = Book(
            title: "Index Recovery Fixture",
            author: "Test Fixture",
            format: .txt,
            filePath: "/nonexistent/index-recovery/reading.txt",
            md5Hash: "index-recovery-\(UUID().uuidString)",
            folderPath: shelf,
            readingPosition: ReadingPosition(chapterIndex: 2, characterOffset: 140),
            bookmarks: [Bookmark(number: 1, chapterIndex: 1, characterOffset: 12, label: "Kept")],
            tmbDirectoryName: "IndexRecoveryReading-\(UUID().uuidString).tmb",
            manualSortOrder: 1
        )
        let unread = Book(
            title: "Second Index Recovery Fixture",
            author: "Test Fixture",
            format: .markdown,
            filePath: "/nonexistent/index-recovery/unread.md",
            md5Hash: "index-recovery-\(UUID().uuidString)",
            folderPath: shelf,
            tmbDirectoryName: "IndexRecoveryUnread-\(UUID().uuidString).tmb",
            manualSortOrder: 0
        )
        return Library(
            books: [reading, unread],
            folders: [BookFolder(name: shelf)],
            folderSortSettings: [
                shelf: FolderSortSetting(sortField: .manual, sortAscending: true),
                "__recent__": .recentDefault
            ]
        )
    }

    /// `library` encoded exactly as `LibraryPersistenceService` writes it,
    /// with the number of the index it last read or wrote (B120), so another
    /// writer's index can have the same length.
    static func encoded(_ library: Library) throws -> Data {
        let index = try LibraryPersistenceService.encodedIndex(library)
        return LibraryPersistenceService.indexNumber(in: TextMouthPaths.root).map { Library.IndexNumber.added($0, to: index) } ?? index
    }

    /// The bytes of `library`'s index damaged by `damage`. An unreadable
    /// fixture keeps intact JSON; `stage` removes its read permission.
    static func damagedBytes(
        _ damage: LibraryIndexDamage,
        of library: Library = LibraryIndexSandbox.sampleLibrary()
    ) throws -> Data {
        let intact = try encoded(library)
        switch damage {
        case .truncated:
            return intact.prefix(try booksPlace(in: intact).lowerBound / 2)
        case .cutAmongItsBooks:
            return intact.prefix((try booksPlace(in: intact).upperBound + intact.count) / 2)
        case .unreadableLayout:
            var index = try XCTUnwrap(JSONSerialization.jsonObject(with: intact) as? [String: Any])
            // An object where the array of books was.
            index["books"] = ["format": "mobi"]
            return try JSONSerialization.data(withJSONObject: index, options: [.prettyPrinted])
        case .unreadable:
            return intact
        }
    }

    /// Where the books of `index` begin: the comma before them through their opening bracket.
    private static func booksPlace(in index: Data) throws -> Range<Data.Index> {
        try XCTUnwrap(index.range(of: Data(",\"books\":[".utf8)))
    }

    /// `index`, as `encodedIndex(_:)` gives it, with its books where every version before 0.6.22 wrote them: first, by the
    /// alphabet (FU132).
    static func booksFirst(in index: Data) throws -> Data {
        let comma = try booksPlace(in: index).lowerBound
        let books = index.suffix(from: comma).dropFirst().dropLast()
        let rest = index.prefix(upTo: comma).dropFirst()
        return Data("{".utf8) + books + Data(",".utf8) + rest + Data("}".utf8)
    }

    /// JSON reserialized with sorted keys, so two encodings of the same index
    /// compare equal whatever order their dictionaries were written in.
    static func canonicalJSON(_ data: Data) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: data)
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    // MARK: - File Helpers

    /// The copies preserved beside any of `indexes`.
    static func preservedCopies(of indexes: [URL]) -> [URL] {
        indexes.flatMap { LibraryIndexQuarantine.existingCopies(of: $0) }
    }

    /// Gives an unreadable fixture its read permission back. Hard-linked
    /// copies share the permission, so they become readable too.
    static func makeReadable(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            chmod(url.path, 0o644)
        }
    }

    /// The inode number of the item at `url`, read without opening it. An
    /// atomic replacement gives a file a new inode, so an unchanged inode shows
    /// that nothing was written over it.
    static func inode(of url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber).uint64Value
    }

    /// Writes `data` at `url`, or removes `url` when `data` is nil.
    private static func put(_ data: Data?, at url: URL) {
        if let data {
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

extension XCTestCase {
    /// Waits past the ordinary half-second debounce of library.json and a
    /// book's record. The five-minute checkpoint save must stay pending.
    ///
    /// First let both queues schedule their saves. Allow the original extra
    /// 0.3 seconds for the timers to submit their work. A timer on the main
    /// queue at exactly 0.5 cannot order delivery on either writer's queue.
    /// Wait out any write in progress before examining the files.
    func waitPastLibrarySaveDebounce() {
        LibraryPersistenceService.betweenWrites {}
        let elapsed = expectation(description: "Library save debounce interval elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { elapsed.fulfill() }
        wait(for: [elapsed], timeout: 20)
        LibraryPersistenceService.betweenWrites {}
    }

    /// Runs `edit`, a library edit that awaits its packages' moves off the
    /// main actor (PERF14), and returns its outcome once it is done, the
    /// main run loop turning meanwhile, so a synchronous test, such as one
    /// that waits for a reader the same way, can make the edit in one step.
    @MainActor
    func outcome(
        of edit: @escaping @MainActor () async -> OperationOutcome,
        timeout: TimeInterval = 30
    ) -> OperationOutcome {
        let box = OutcomeBox()
        let finished = expectation(description: "The library edit finished")
        Task { @MainActor in
            box.outcome = await edit()
            finished.fulfill()
        }
        wait(for: [finished], timeout: timeout)
        return box.outcome ?? .failure("The library edit did not finish within \(Int(timeout)) seconds.")
    }
}

/// Where `outcome(of:timeout:)` keeps an edit's outcome until the test reads
/// it. Main-actor isolated: the edit and the test both run there.
@MainActor
private final class OutcomeBox {
    /// The edit's outcome, once it is done.
    var outcome: OperationOutcome?
}

extension Library {
    /// A reader for tests: the sort setting saved for a key (folder path or
    /// category key), falling back to the provided default or the global
    /// default. The app itself reads `folderSortSettings` through its own
    /// location-aware paths, so only tests ask for a key this directly.
    func sortSetting(for key: String, default fallback: FolderSortSetting = .defaultSort) -> FolderSortSetting {
        folderSortSettings[key] ?? fallback
    }
}

// MARK: - The Listener's Home

// The app has to say whose book it means, so that the compiler finds a caller
// that forgot. Nearly every test has only the listener's own books.

extension Book {
    /// The listener's book that `record` describes.
    init(record: BookInfo, filePath: String, folderPath: String, tmbDirectoryName: String) {
        self.init(record: record, filePath: filePath, folderPath: folderPath, tmbDirectoryName: tmbDirectoryName, home: .shared)
    }
}

extension HeldTextReadings {
    /// Where the listener's own book has its reading.
    static func file(of bookID: UUID) -> URL { file(of: bookID, home: .shared) }

    /// Keeps a reading of the listener's own book.
    static func keep(_ reading: HeldTextReading) throws { try keep(reading, home: .shared) }

    /// The reading of the listener's own book that waits.
    static func reading(of bookID: UUID) -> HeldTextReading? { reading(of: bookID, home: .shared) }

    /// Forgets the reading of the listener's own book.
    static func remove(_ bookID: UUID) { remove(bookID, home: .shared) }
}

extension AudioEditScratch {
    /// The scratch folder of the listener's own book.
    static func folder(for bookID: UUID) throws -> URL { try folder(for: bookID, home: .shared) }

    /// Removes the scratch folder of the listener's own book.
    static func remove(for bookID: UUID) { remove(for: bookID, home: .shared) }
}
