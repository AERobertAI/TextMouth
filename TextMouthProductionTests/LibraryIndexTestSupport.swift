import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The ways a library index fixture can be damaged (TODO S01).
enum LibraryIndexDamage {
    /// Cut off halfway, as a crash or a full disk can leave a file.
    case truncated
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

    /// `library` encoded exactly as `LibraryPersistenceService` writes it.
    static func encoded(_ library: Library) throws -> Data {
        try LibraryPersistenceService.encodedIndex(library)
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
            return intact.prefix(intact.count / 2)
        case .unreadableLayout:
            var index = try XCTUnwrap(JSONSerialization.jsonObject(with: intact) as? [String: Any])
            // An object where the array of books was.
            index["books"] = ["format": "mobi"]
            return try JSONSerialization.data(withJSONObject: index, options: [.prettyPrinted])
        case .unreadable:
            return intact
        }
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

/// Empties, as each test ends, the library all hosted tests of a process
/// share (B85).
///
/// Every library model a test makes saves into that one library, even a
/// model made without its services, and a reader saves its place as it
/// closes. So most tests that open a reader left their book in the index,
/// with a file that never was or is long gone. The next library a test
/// started found the book there, could not move it into a package, and began
/// with an alert about it, and whatever that test itself had to show waited
/// behind the alert. Which book it met hung on the order the tests ran in.
/// Emptied as each test ends, the library is to every test what it is to one
/// that runs alone.
///
/// A class whose tests share an index therefore stages it before each of
/// them, in `setUp()`, never once for all of them. The Mac's test bundle
/// registers the observer (`TextMouthTestBundle`).
///
/// `@unchecked Sendable`: XCTest reports to observers on the main thread,
/// where `sawBundleStart` alone is set.
final class SharedLibraryReset: NSObject, XCTestObservation, @unchecked Sendable {
    /// The observer the principal class registers.
    static let shared = SharedLibraryReset()

    /// Whether XCTest reported the start of the bundle to this observer,
    /// which proves the principal class registered it.
    private(set) var sawBundleStart = false

    func testBundleWillStart(_ testBundle: Bundle) {
        sawBundleStart = true
    }

    /// Whether the library in `root` may be emptied: the process of `runtime`
    /// hosts tests, and `root` lies in that process's own sandbox. Anywhere
    /// else it could be a listener's library, whose list of books an empty
    /// one would replace. The sandbox holds in every hosted process
    /// (`TextMouthRuntime.current`); this makes sure of it before each write.
    static func mayEmptyLibrary(in root: URL, of runtime: TextMouthRuntime) -> Bool {
        let home = runtime.homeDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let folder = root.resolvingSymlinksInPath().standardizedFileURL.path
        return runtime.isHostedTest && folder.hasPrefix(home + "/")
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        guard Self.mayEmptyLibrary(in: TextMouthPaths.root, of: .current) else { return }
        // A test of an index that cannot be read may leave its writes held.
        LibraryPersistenceService.resumeIndexWrites()
        // In place of a save still waiting, which would land during the next
        // test. Written as the app writes it, so that the service's memory of
        // the file's bytes stays right; an index that holds no books already
        // is not written again.
        LibraryPersistenceService.saveAndWait(Library())
    }
}

extension XCTestCase {
    /// Gives a debounced library save (0.5 seconds) time to fire, so a test can
    /// show that a save which must not happen really did not happen.
    func waitPastLibrarySaveDebounce() {
        let elapsed = expectation(description: "Library save debounce interval elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { elapsed.fulfill() }
        wait(for: [elapsed], timeout: 5)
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
