import TextMouthBase
import XCTest
@testable import TextMouth

/// While the library index cannot be read, the model shows a provisional
/// library rebuilt from disk, saves nothing to the index, and offers Try
/// Again, Rebuild Library Index, and Quit (TODO S01). Tests stage fixtures in
/// the isolated test root, create real packages there, and restore it all.
final class LibraryIndexRecoveryTests: XCTestCase {
    private var sandbox: LibraryIndexSandbox!
    /// Folder directories created in the test root, removed with their packages.
    private var createdFolders: [URL] = []
    /// The sync's files a test made in the test root (`recordInSync(_:)`).
    private var syncFiles: SyncLocalFiles?

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        createdFolders = []
        syncFiles = nil
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when capturing failed in set-up.
        sandbox?.restore()
        for folder in createdFolders {
            try? FileManager.default.removeItem(at: folder)
        }
        if let syncFiles {
            let preferences = TextMouthRuntime.current.preferences
            SyncPreferences.bookmark.write(nil, to: preferences)
            SyncPreferences.storeID.write(nil, to: preferences)
            try? FileManager.default.removeItem(at: syncFiles.root)
        }
    }

    // MARK: - Startup

    /// At startup an unreadable index puts the model into recovery with a
    /// provisional library rebuilt from disk, empty folders included. The
    /// startup repair and later saves write nothing to the index, while
    /// reading positions are still saved with each book.
    @MainActor
    func testUnreadableIndexStartsRecoveryWithAProvisionalLibrary() throws {
        let shelf = uniqueFolderName("Recovery Shelf")
        let emptyShelf = uniqueFolderName("Empty Shelf")
        let book = try makePackage(title: "Provisional Fixture", inFolder: shelf)
        try makeFolder(emptyShelf)
        let damagedBytes = try sandbox.stage(.truncated, of: indexHolding(book), at: sandbox.indexURL)
        let inode = try LibraryIndexSandbox.inode(of: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)

        model.loadLibraryIndex()

        let recovery = try XCTUnwrap(model.indexRecovery)
        XCTAssertEqual(recovery.failure.indexURL.standardizedFileURL, sandbox.indexURL.standardizedFileURL)
        XCTAssertNotNil(recovery.failure.quarantineURL)
        XCTAssertTrue(model.showIndexRecoveryOptions)
        XCTAssertTrue(LibraryPersistenceService.areIndexWritesSuspended)
        let provisional = try XCTUnwrap(model.library.books.first { $0.id == book.id })
        XCTAssertEqual(provisional.folderPath, shelf)
        XCTAssertTrue(Set(model.library.folders.map(\.fullPath)).isSuperset(of: [shelf, emptyShelf]))

        // Reading continues: the position reaches bookInfo.json, never the index.
        model.persistReadingPosition(bookID: book.id, position: ReadingPosition(characterOffset: 9))
        model.migrateOldBooksIfNeeded()
        model.save()
        waitPastLibrarySaveDebounce()
        LibraryPersistenceService.flushPendingSave()

        let savedInfo = try BookInfo.load(from: provisional.tmbDirectory)
        XCTAssertEqual(savedInfo.state.readingPosition?.characterOffset, 9)
        XCTAssertEqual(try LibraryIndexSandbox.inode(of: sandbox.indexURL), inode)
        XCTAssertEqual(try Data(contentsOf: sandbox.indexURL), damagedBytes)
    }

    // MARK: - Folder Rows at Startup

    /// With library.json gone but the books' packages and folders still on
    /// disk, the startup repair adopts the books and gives every folder a
    /// row, an empty one and a nested one's parent included, so the books
    /// show in the Folders view, and the index it saves keeps them all.
    @MainActor
    func testAStartWithoutTheIndexKeepsEveryFolder() throws {
        try? FileManager.default.removeItem(at: sandbox.indexURL)
        try? FileManager.default.removeItem(at: sandbox.legacyURL)

        try assertTheStartupRepairKeepsEveryFolderOnDisk()
    }

    /// An index holding an empty library records no folder either, so the
    /// startup repair gives every folder on disk a row, as when it is gone.
    @MainActor
    func testAStartWithAnEmptyIndexKeepsEveryFolder() throws {
        try sandbox.stageValid(Library(), at: sandbox.indexURL)

        try assertTheStartupRepairKeepsEveryFolderOnDisk()
    }

    /// An index listing a book whose folder has no row, as a race between an
    /// import or a move into the folder and the folder's rename or deletion
    /// can leave it: the startup repair gives that folder a row, its parent
    /// included, and saves it, while a directory on disk that the index has
    /// no row for, a folder the user deleted, stays out. One line says why,
    /// and a second run adds nothing.
    @MainActor
    func testTheStartupRepairGivesABooksFolderARowButNotADeletedFolder() throws {
        let shelf = uniqueFolderName("Renamed Shelf")
        let inner = "\(shelf)/Inner"
        let deleted = uniqueFolderName("Deleted Shelf")
        // The top folder first, so the one inside it goes with it at tear-down.
        try makeFolder(shelf)
        let book = try makePackage(title: "Raced Fixture", inFolder: inner)
        try makeFolder(deleted)
        try sandbox.stageValid(Library(books: [book]), at: sandbox.indexURL)
        let reason = "for folders books are in that had none"
        let linesBefore = debugLogLines(containing: reason).count
        let model = LibraryViewModel(initializeServices: false)

        model.loadLibraryIndex()
        LibraryPersistenceService.flushPendingSave()

        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        for library in [model.library, written] {
            let paths = Set(library.folders.map(\.fullPath))
            XCTAssertTrue(paths.isSuperset(of: [shelf, inner]), "the book's folder has no row")
            XCTAssertFalse(paths.contains(deleted), "a folder the index has no row for came back")
            XCTAssertEqual(library.books.first { $0.id == book.id }?.folderPath, inner)
        }
        XCTAssertEqual(debugLogLines(containing: reason).count, linesBefore + 1)
        assertASecondRunAddsNothing(to: model)
    }

    // MARK: - Reading Positions Saved While Recovering

    /// A reading position saved while the index can't be read reaches the
    /// book's record, and the checkpoint journal names the book, so the
    /// launch after the user puts the index back takes the newer position
    /// from the record. Without the journal the book would open at the
    /// index's older position, and the reader's next save would write that
    /// over the record's.
    @MainActor
    func testPositionsSavedWhileRecoveringReachTheNextLaunch() throws {
        let book = try makePackage(
            title: "Read While Recovering",
            inFolder: uniqueFolderName("Recovery Shelf"),
            position: ReadingPosition(characterOffset: 1)
        )
        let index = indexHolding(book)
        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertNotNil(model.indexRecovery)
        var progress = ReadingPosition(characterOffset: 30)
        progress.lastUpdated = Date().addingTimeInterval(60)

        model.persistReadingPosition(bookID: book.id, position: progress)
        LibraryPersistenceService.flushPendingSave()

        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).state.readingPosition?.characterOffset, 30)
        XCTAssertTrue(
            LibraryPersistenceService.booksWithCheckpointsAhead().contains(book.id),
            "the checkpoint journal does not name the book"
        )

        // The user puts the good index back and opens TextMouth again, whose
        // new process starts with index writes allowed.
        try sandbox.stageValid(index, at: sandbox.indexURL)
        LibraryPersistenceService.resumeIndexWrites()
        let relaunched = LibraryViewModel(initializeServices: false)
        relaunched.loadLibraryIndex()

        XCTAssertNil(relaunched.indexRecovery)
        XCTAssertEqual(relaunched.bookByID(book.id)?.readingPosition?.characterOffset, 30)
        LibraryPersistenceService.flushPendingSave()
        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(written.books.first { $0.id == book.id }?.readingPosition?.characterOffset, 30)
    }

    /// While the data directory is unavailable (FR02), a reading checkpoint
    /// writes no checkpoint journal into it: not while the index can be
    /// read, nor while an unreadable index is protected, which is then the
    /// hold named first. Once the data directory is back, the protected
    /// index's checkpoints name their books again, which shows the journal
    /// looked for is the one a checkpoint writes.
    @MainActor
    func testCheckpointsWriteNoJournalWhileTheDataDirectoryIsUnavailable() throws {
        let root = try makeCurrentDataDirectory("CheckpointJournalAway")
        let journal = TextMouthPaths.readingCheckpointsFile
        let book = try makePackage(title: "Read While Away", inFolder: uniqueFolderName("Recovery Shelf"))
        DataDirectoryGate.close(root)

        LibraryPersistenceService.saveReadingCheckpoint(Library(books: [book]), of: book.id)
        LibraryPersistenceService.flushPendingSave()

        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path), "a journal was written with the index readable")

        DataDirectoryGate.open(root)
        try LibraryIndexSandbox.damagedBytes(.truncated, of: indexHolding(book)).write(to: TextMouthPaths.libraryIndexFile)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertNotNil(model.indexRecovery)
        DataDirectoryGate.close(root)

        LibraryPersistenceService.saveReadingCheckpoint(model.library, of: book.id)
        LibraryPersistenceService.flushPendingSave()

        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path), "a journal was written with the index protected")

        DataDirectoryGate.open(root)
        LibraryPersistenceService.saveReadingCheckpoint(model.library, of: book.id)

        XCTAssertEqual(LibraryPersistenceService.booksWithCheckpointsAhead(), [book.id])
    }

    // MARK: - Try Again

    /// Try Again after the index is readable again restores it, with its
    /// folder rows, sort settings, and manual order, carries over the reading
    /// progress made meanwhile, and resumes index writes.
    @MainActor
    func testTryAgainAfterRestoringTheIndexLoadsItAndResumesWrites() throws {
        let shelf = uniqueFolderName("Recovery Shelf")
        let book = try makePackage(
            title: "Restored Fixture",
            inFolder: shelf,
            position: ReadingPosition(characterOffset: 1)
        )
        let index = indexHolding(book)
        try sandbox.stage(.unreadable, of: index, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        let copy = try XCTUnwrap(model.indexRecovery?.failure.quarantineURL)
        var progress = ReadingPosition(characterOffset: 30)
        progress.lastUpdated = Date().addingTimeInterval(60)
        model.persistReadingPosition(bookID: book.id, position: progress)

        LibraryIndexSandbox.makeReadable(sandbox.indexURL)
        let outcome = model.retryLibraryIndex()

        XCTAssertEqual(outcome, .restored(bookCount: model.library.books.count))
        XCTAssertNil(model.indexRecovery)
        XCTAssertFalse(model.showIndexRecoveryOptions)
        XCTAssertFalse(LibraryPersistenceService.areIndexWritesSuspended)
        let restored = try XCTUnwrap(model.library.books.first { $0.id == book.id })
        XCTAssertEqual(restored.manualSortOrder, 3)
        XCTAssertEqual(restored.readingPosition?.characterOffset, 30)
        XCTAssertEqual(model.library.folders.first { $0.fullPath == shelf }?.id, index.folders.first?.id)
        XCTAssertEqual(model.library.folderSortSettings[shelf], index.folderSortSettings[shelf])

        LibraryPersistenceService.flushPendingSave()
        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(written.books.first { $0.id == book.id }?.readingPosition?.characterOffset, 30)
        XCTAssertEqual(written.folderSortSettings[shelf], index.folderSortSettings[shelf])
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "the preserved copy stays")
    }

    /// Try Again while the index is still unreadable stays in recovery, says
    /// why, and makes no second copy of the same file.
    @MainActor
    func testTryAgainWhileStillUnreadableStaysInRecovery() throws {
        try sandbox.stage(.unreadableLayout, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()

        let outcome = model.retryLibraryIndex()

        guard case .stillUnreadable(let reason) = outcome else {
            return XCTFail("Expected the index to stay unreadable, got \(outcome)")
        }
        XCTAssertTrue(reason.contains("unexpected form"), reason)
        XCTAssertEqual(model.indexRecovery?.lastAttempt, outcome)
        XCTAssertTrue(LibraryPersistenceService.areIndexWritesSuspended)
        XCTAssertEqual(LibraryIndexQuarantine.existingCopies(of: sandbox.indexURL).count, 1)
    }

    /// Try Again after a legacy index is repaired restores it into the current
    /// location, as the ordinary migration would.
    @MainActor
    func testTryAgainRestoresARepairedLegacyIndex() throws {
        let shelf = uniqueFolderName("Legacy Shelf")
        let book = try makePackage(title: "Legacy Fixture", inFolder: shelf)
        let index = indexHolding(book)
        try sandbox.stage(.truncated, of: index, at: sandbox.legacyURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(
            model.indexRecovery?.failure.indexURL.standardizedFileURL,
            sandbox.legacyURL.standardizedFileURL
        )

        try sandbox.stageValid(index, at: sandbox.legacyURL)
        let outcome = model.retryLibraryIndex()
        LibraryPersistenceService.flushPendingSave()

        XCTAssertEqual(outcome, .restored(bookCount: model.library.books.count))
        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(written.books.first { $0.id == book.id }?.manualSortOrder, 3)
        XCTAssertEqual(written.folderSortSettings[shelf], index.folderSortSettings[shelf])
    }

    /// When the damaged index is gone by the time Try Again runs, nothing is
    /// left to protect, so the provisional library becomes the new index.
    /// An index cut short gave no reading list or sort settings to keep,
    /// and the outcome says so.
    @MainActor
    func testTryAgainAfterTheIndexWasRemovedSavesTheProvisionalLibrary() throws {
        let shelf = uniqueFolderName("Recovery Shelf")
        let book = try makePackage(title: "Provisional Fixture", inFolder: shelf)
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        let copy = try XCTUnwrap(model.indexRecovery?.failure.quarantineURL)
        try FileManager.default.removeItem(at: sandbox.indexURL)

        let outcome = model.retryLibraryIndex()
        LibraryPersistenceService.flushPendingSave()

        XCTAssertEqual(
            outcome,
            .savedProvisionalLibrary(
                bookCount: model.library.books.count,
                preservedCopy: copy,
                notKept: [.readingList, .sortSettings]
            )
        )
        XCTAssertNil(model.indexRecovery)
        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(written.books.first { $0.id == book.id }?.folderPath, shelf)
        XCTAssertTrue(written.folders.contains { $0.fullPath == shelf })
    }

    // MARK: - Rebuild

    /// Rebuild Library Index saves the provisional library, folders
    /// included, keeps the verbatim copy of the old index, and resumes writes.
    @MainActor
    func testRebuildSavesTheProvisionalLibraryAndKeepsTheCopy() throws {
        let shelf = uniqueFolderName("Recovery Shelf")
        let book = try makePackage(title: "Rebuilt Fixture", inFolder: shelf)
        let damagedBytes = try sandbox.stage(.unreadableLayout, of: indexHolding(book), at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        let copy = try XCTUnwrap(model.indexRecovery?.failure.quarantineURL)

        let outcome = model.rebuildLibraryIndex()

        XCTAssertEqual(outcome, .rebuilt(bookCount: model.library.books.count, preservedCopy: copy))
        XCTAssertNil(model.indexRecovery)
        XCTAssertFalse(model.showIndexRecoveryOptions)
        XCTAssertFalse(LibraryPersistenceService.areIndexWritesSuspended)
        XCTAssertEqual(try Data(contentsOf: copy), damagedBytes)
        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(Set(written.books.map(\.id)), Set(model.library.books.map(\.id)))
        XCTAssertTrue(written.folders.contains { $0.fullPath == shelf })

        // Ordinary saves reach the disk again.
        model.updateBook(id: book.id) { $0.manualSortOrder = 7 }
        LibraryPersistenceService.flushPendingSave()
        let resaved = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(resaved.books.first { $0.id == book.id }?.manualSortOrder, 7)
    }

    /// Rebuild Library Index replaces nothing once the index can be read
    /// again, as when the user restored it from a backup while the recovery
    /// options were open: the file keeps its bytes, no copy is made of it,
    /// index writes stay suspended, and the listener is told to choose Try
    /// Again, which then uses the index, folder and manual order and all.
    @MainActor
    func testRebuildLeavesAnIndexThatCanBeReadAgain() throws {
        let shelf = uniqueFolderName("Recovery Shelf")
        let book = try makePackage(title: "Restored Before Rebuild", inFolder: shelf)
        let index = indexHolding(book)
        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        let copies = LibraryIndexQuarantine.existingCopies(of: sandbox.indexURL)
        let restoredBytes = try sandbox.stageValid(index, at: sandbox.indexURL)

        XCTAssertThrowsError(try LibraryPersistenceService.replaceUnreadableIndex(with: model.library)) { error in
            guard case LibraryIndexRecoveryError.indexReadableAgain = error else {
                return XCTFail("Expected the index to be found readable again, got \(error)")
            }
        }
        let outcome = model.rebuildLibraryIndex()

        XCTAssertEqual(
            outcome,
            .rebuildFailed(
                reason: "It can be read again now. Choose Try Again to use it."
            )
        )
        XCTAssertEqual(
            outcome.message,
            "The library index was not rebuilt. It can be read again now. Choose Try Again to use it."
        )
        XCTAssertEqual(model.indexRecovery?.lastAttempt, outcome)
        XCTAssertTrue(LibraryPersistenceService.areIndexWritesSuspended)
        XCTAssertEqual(try Data(contentsOf: sandbox.indexURL), restoredBytes)
        XCTAssertEqual(LibraryIndexQuarantine.existingCopies(of: sandbox.indexURL), copies, "a copy was made")

        let retried = model.retryLibraryIndex()

        XCTAssertEqual(retried, .restored(bookCount: model.library.books.count))
        XCTAssertEqual(model.bookByID(book.id)?.manualSortOrder, 3)
        XCTAssertTrue(model.library.folders.contains { $0.fullPath == shelf })
    }

    /// A legacy index that can be read again is not left unread behind a
    /// rebuilt library.json, which a load would read in its place: Rebuild
    /// Library Index writes no library.json and leaves the legacy index as
    /// it is.
    @MainActor
    func testRebuildLeavesALegacyIndexThatCanBeReadAgain() throws {
        let book = try makePackage(title: "Legacy Restored Before Rebuild", inFolder: uniqueFolderName("Legacy Shelf"))
        let index = indexHolding(book)
        try sandbox.stage(.truncated, of: index, at: sandbox.legacyURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(
            model.indexRecovery?.failure.indexURL.standardizedFileURL,
            sandbox.legacyURL.standardizedFileURL
        )
        let restoredBytes = try sandbox.stageValid(index, at: sandbox.legacyURL)

        let outcome = model.rebuildLibraryIndex()

        XCTAssertEqual(outcome, .rebuildFailed(reason: LibraryIndexRecoveryError.indexReadableAgain.localizedDescription))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.indexURL.path), "a library.json was written")
        XCTAssertEqual(try Data(contentsOf: sandbox.legacyURL), restoredBytes)
        XCTAssertTrue(LibraryPersistenceService.areIndexWritesSuspended)
    }

    // MARK: - Data-Directory Maintenance

    /// Data-directory maintenance waits for recovery to end, because it would
    /// act on or copy the provisional library. Rebuild Directory is refused
    /// with an explanation and changes nothing. Change Location and Reset to
    /// Default share the same guard, which is checked directly: driving them
    /// here could write the test host's real preferences if it ever failed.
    @MainActor
    func testDataDirectoryMaintenanceWaitsForRecoveryToEnd() async throws {
        let damagedBytes = try sandbox.stage(.truncated, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        XCTAssertNoThrow(try model.ensureLibraryIndexIsReadable())
        model.loadLibraryIndex()

        XCTAssertThrowsError(try model.ensureLibraryIndexIsReadable())
        let outcome = await model.rebuildDirectoryReturningOutcome()

        XCTAssertEqual(
            outcome,
            .failure("Failed to rebuild directory: \(LibraryIndexRecoveryError.indexUnreadable.localizedDescription)")
        )
        XCTAssertNotNil(model.indexRecovery)
        XCTAssertFalse(model.isExtracting, "no maintenance may start")
        XCTAssertEqual(try Data(contentsOf: sandbox.indexURL), damagedBytes)
    }

    /// Recovery actions do nothing while the index is readable.
    @MainActor
    func testRecoveryActionsDoNothingOutsideRecovery() {
        let model = LibraryViewModel(initializeServices: false)

        XCTAssertEqual(model.retryLibraryIndex(), .notRecovering)
        XCTAssertEqual(model.rebuildLibraryIndex(), .notRecovering)
        XCTAssertFalse(LibraryPersistenceService.areIndexWritesSuspended)
    }

    // MARK: - Merging and Messages

    /// Try Again keeps the loaded index authoritative but carries newer
    /// reading progress and moved packages over from the provisional library.
    func testMergeCarriesOnlyNewerProgressAndMovedPackages() throws {
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        let later = earlier.addingTimeInterval(3_600)
        let movedID = UUID()
        let aheadID = UUID()
        let loaded = Library(
            books: [
                Book(id: movedID, title: "Moved", format: .txt, filePath: "/old/moved.txt", md5Hash: "m",
                     folderPath: "Old", lastOpened: earlier, readingPosition: position(5, at: earlier),
                     tmbDirectoryName: "Moved.tmb"),
                Book(id: aheadID, title: "Ahead", format: .txt, filePath: "/kept/ahead.txt", md5Hash: "a",
                     readingPosition: position(50, at: later)),
                Book(title: "Untouched", format: .txt, filePath: "/kept/untouched.txt", md5Hash: "u")
            ],
            folders: [BookFolder(name: "Old")]
        )
        let provisional = Library(books: [
            Book(id: movedID, title: "Moved", format: .txt, filePath: "/new/moved.txt", md5Hash: "m",
                 folderPath: "New", lastOpened: later, readingPosition: position(40, at: later),
                 tmbDirectoryName: "Moved.tmb"),
            Book(id: aheadID, title: "Ahead", format: .txt, filePath: "/kept/ahead.txt", md5Hash: "a",
                 readingPosition: position(20, at: earlier))
        ])
        let existingFiles: Set<String> = ["/new/moved.txt", "/kept/ahead.txt", "/kept/untouched.txt"]

        let merged = LibraryViewModel.carryingRecoverySessionState(
            from: provisional,
            into: loaded,
            fileExists: existingFiles.contains
        )

        // The checks below read the merged books by position, so stop here if one is missing.
        _ = try XCTUnwrap(merged.books[safe: 2], "the merged library has fewer than three books")
        XCTAssertEqual(merged.books[0].filePath, "/new/moved.txt")
        XCTAssertEqual(merged.books[0].folderPath, "New")
        XCTAssertEqual(merged.books[0].readingPosition?.characterOffset, 40)
        XCTAssertEqual(merged.books[0].lastOpened, later)
        XCTAssertEqual(merged.books[1].readingPosition?.characterOffset, 50, "an older session position never wins")
        XCTAssertEqual(merged.books[2], loaded.books[2])
        XCTAssertEqual(merged.folders.map(\.id), loaded.folders.map(\.id))
    }

    /// What the listener changed in a book while the temporary library showed is kept once the index is read (B98),
    /// the place moved or not: a bookmark, a skipped heading, the book's own voice. A book read later by the index
    /// keeps the index's, with the later opening.
    func testMergeKeepsWhatTheListenerChangedMeanwhile() throws {
        let before = Date(timeIntervalSince1970: 1_700_000_000)
        let later = before.addingTimeInterval(3_600)
        let recorded = Book(
            title: "Tide Tables", format: .txt, filePath: "/kept/tides.txt", md5Hash: "t",
            readingPosition: position(5, at: before), tmbDirectoryName: "Tides.tmb"
        )
        var changed = recorded
        changed.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 5, label: "High water")]
        changed.skippedHeadingIDs = ["notes"]
        changed.localVoiceID = "com.textmouth.test.voice"
        changed.lastOpened = later
        var readLater = recorded
        readLater.readingPosition = position(50, at: later)

        func merged(_ loaded: Book) throws -> Book {
            try XCTUnwrap(LibraryViewModel.carryingRecoverySessionState(
                from: Library(books: [changed]), into: Library(books: [loaded]), fileExists: { _ in true }
            ).books.first)
        }

        XCTAssertEqual(try merged(recorded).readingState, changed.readingState)
        var expected = readLater
        expected.lastOpened = later
        XCTAssertEqual(try merged(readLater).readingState, expected.readingState)
    }

    /// Outcome sentences name the number of books and the preserved copy.
    func testOutcomeMessagesNameCountsAndThePreservedCopy() {
        let copy = URL(fileURLWithPath: "/tmp/library.json.unreadable-20260921T141320Z")

        XCTAssertEqual(
            LibraryIndexRecoveryOutcome.rebuilt(bookCount: 1, preservedCopy: copy).message,
            "The library index was rebuilt with 1 book. "
                + "The previous index is kept at /tmp/library.json.unreadable-20260921T141320Z."
        )
        XCTAssertEqual(
            LibraryIndexRecoveryOutcome.stillUnreadable(reason: "The file is empty.").message,
            "The library index still could not be read. The file is empty."
        )
        XCTAssertTrue(LibraryIndexRecoveryOutcome.restored(bookCount: 3).message.contains("3 books"))
        XCTAssertFalse(LibraryIndexRecoveryOutcome.rebuilt(bookCount: 2, preservedCopy: nil).message.contains("kept at"))
    }

    /// Saving the provisional library as the new index says which parts of
    /// the arrangement it could not keep, before naming the copy that
    /// keeps them, and says nothing of them when it kept both.
    func testOutcomeMessagesNameWhatCouldNotBeKept() {
        let copy = URL(fileURLWithPath: "/tmp/library.json.unreadable-20260921T141320Z")

        XCTAssertEqual(
            LibraryIndexRecoveryOutcome.rebuilt(bookCount: 12, preservedCopy: copy, notKept: [.readingList, .sortSettings]).message,
            "The library index was rebuilt with 12 books. TextMouth could not read the reading list or the sort "
                + "settings in the previous index. The previous index is kept at \(copy.path)."
        )
        XCTAssertEqual(
            LibraryIndexRecoveryOutcome.rebuilt(bookCount: 1, preservedCopy: nil, notKept: [.sortSettings]).message,
            "The library index was rebuilt with 1 book. TextMouth could not read the sort settings in the previous index."
        )
        XCTAssertEqual(
            LibraryIndexRecoveryOutcome.savedProvisionalLibrary(bookCount: 2, preservedCopy: nil, notKept: [.readingList]).message,
            "The unreadable library index is no longer there, so TextMouth saved the library rebuilt from your books "
                + "as the new index, with 2 books. TextMouth could not read the reading list in the previous index."
        )
        XCTAssertFalse(LibraryIndexRecoveryOutcome.rebuilt(bookCount: 2, preservedCopy: copy).message.contains("could not read"))
    }

    // MARK: - The Reading List and the Sort Settings (FR09)

    /// Rebuild Library Index keeps the reading list, the sort settings, and
    /// the folders' IDs of an index that cannot be read as a whole but still
    /// holds them readably, as one cut off among its books does (FU132): the
    /// library shown while recovering has them, the books adopted from their
    /// records keep their places on the list, and the rebuilt index saves
    /// them, with nothing said to be lost.
    @MainActor
    func testRebuildKeepsTheReadingListAndSortSettingsAnUnreadableIndexStillHolds() throws {
        let shelf = uniqueFolderName("Recovery Shelf")
        let first = try makePackage(title: "First Listed", inFolder: shelf)
        let second = try makePackage(title: "Second Listed", inFolder: shelf)
        var index = indexHolding(first)
        index.books.append(second)
        index.readingList = ReadingList(bookIDs: [second.id, first.id], continuation: .playBookAbove, skipsFinished: false)
        let shelfID = try XCTUnwrap(index.folders.first).id
        for damage in [LibraryIndexDamage.unreadableLayout, .cutAmongItsBooks] {
            try sandbox.stage(damage, of: index, at: sandbox.indexURL)
            let model = LibraryViewModel(initializeServices: false)
            model.loadLibraryIndex()

            XCTAssertEqual(model.indexRecovery?.arrangementNotKept, [], "\(damage)")
            XCTAssertEqual(model.library.readingList, index.readingList, "\(damage)")
            XCTAssertEqual(model.readingListBooks.map(\.id), [second.id, first.id], "\(damage)")
            XCTAssertEqual(model.library.folderSortSettings[shelf], index.folderSortSettings[shelf], "\(damage)")
            XCTAssertEqual(model.feedFolderPath(forFolderID: shelfID), shelf, "\(damage)")

            let outcome = model.rebuildLibraryIndex()

            guard case .rebuilt(_, _, let notKept) = outcome else { return XCTFail("\(damage): \(outcome)") }
            XCTAssertEqual(notKept, [], "\(damage)")
            XCTAssertFalse(outcome.message.contains("could not read"), outcome.message)
            let written = try XCTUnwrap(LibraryPersistenceService.load().library)
            XCTAssertEqual(written.readingList, index.readingList, "\(damage)")
            XCTAssertEqual(written.folderSortSettings[shelf], index.folderSortSettings[shelf], "\(damage)")
            XCTAssertEqual(written.folders.first { $0.fullPath == shelf }?.id, shelfID, "\(damage)")
        }
    }

    /// An index cut off before its books holds nothing that can be read: the
    /// library shown starts with no reading list and no sort settings, and
    /// Rebuild Library Index says it could not read either.
    @MainActor
    func testRebuildSaysWhatItCouldNotReadInAnIndexCutShort() throws {
        let shelf = uniqueFolderName("Recovery Shelf")
        let book = try makePackage(title: "Cut Short", inFolder: shelf)
        var index = indexHolding(book)
        index.readingList = ReadingList(bookIDs: [book.id])
        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()

        XCTAssertEqual(model.indexRecovery?.arrangementNotKept, [.readingList, .sortSettings])
        XCTAssertEqual(model.library.readingList, ReadingList())

        let outcome = model.rebuildLibraryIndex()

        guard case .rebuilt(_, _, let notKept) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(notKept, [.readingList, .sortSettings])
        XCTAssertTrue(
            outcome.message.contains("TextMouth could not read the reading list or the sort settings in the previous index."),
            outcome.message
        )
    }

    /// When the data directory comes back with an index that can't be read,
    /// the library shown keeps this session's reading list and sort
    /// settings, the latest, whatever the unreadable index holds, and
    /// Rebuild Library Index saves them.
    @MainActor
    func testRecoveryAfterTheDataDirectoryReturnedKeepsTheSessionsArrangement() throws {
        let shelf = uniqueFolderName("Recovery Shelf")
        let book = try makePackage(title: "Session Listed", inFolder: shelf)
        let session = ReadingList(bookIDs: [book.id], continuation: .stop, skipsFinished: true)
        let sessionSort = FolderSortSetting(sortField: .author, sortAscending: false)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book], folderSortSettings: [shelf: sessionSort], readingList: session)
        try sandbox.stage(.truncated, of: indexHolding(book), at: sandbox.indexURL)

        model.reloadLibraryAfterDataDirectoryReturned()

        XCTAssertNotNil(model.indexRecovery)
        XCTAssertEqual(model.indexRecovery?.arrangementNotKept, [])
        XCTAssertEqual(model.library.readingList, session)
        XCTAssertEqual(model.library.folderSortSettings[shelf], sessionSort)

        let outcome = model.rebuildLibraryIndex()

        guard case .rebuilt(_, _, let notKept) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(notKept, [])
        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(written.readingList, session)
        XCTAssertEqual(written.folderSortSettings[shelf], sessionSort)
    }

    /// A folder's row holds what the disk can't give back: the ID by which
    /// a feed finds its folder, and the folder's own listening options.
    /// Rebuild Library Index keeps the rows an unreadable index still holds
    /// readably, and, when the data directory came back with an index cut
    /// short, those of this session (B98).
    @MainActor
    func testRebuildKeepsTheFoldersRows() throws {
        let shelf = uniqueFolderName("Feed Shelf")
        var row = BookFolder(name: shelf, dateCreated: Date(timeIntervalSince1970: 1_700_000_000))
        row.listeningOptions = ListeningOptions(continuation: .stop)
        var index = indexHolding(try makePackage(title: "Shelved", inFolder: shelf))
        index.folders = [row]
        let model = LibraryViewModel(initializeServices: false)
        /// Checks that the folder has its own row, and no other, in the
        /// library shown and in the index a rebuild saves.
        func assertARebuildKeepsTheRow(_ place: String) throws {
            XCTAssertNotNil(model.indexRecovery, place)
            XCTAssertEqual(model.library.folders.filter { $0.fullPath == shelf }, [row], place)
            model.rebuildLibraryIndex()
            let written = try XCTUnwrap(LibraryPersistenceService.load().library, place)
            XCTAssertEqual(written.folders.filter { $0.fullPath == shelf }, [row], place)
            XCTAssertEqual(model.feedFolderPath(forFolderID: row.id), shelf, place)
        }

        try sandbox.stage(.unreadableLayout, of: index, at: sandbox.indexURL)
        model.loadLibraryIndex()
        try assertARebuildKeepsTheRow("from the unreadable index")

        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        model.reloadLibraryAfterDataDirectoryReturned()
        try assertARebuildKeepsTheRow("from this session")
    }

    // MARK: - What the Sync Still Knows (B98)

    /// With sync on, Rebuild Library Index of an index cut short saves the
    /// reading list, its options, and the folders' IDs as the sync last
    /// recorded them, so the sync that follows has none of the loss to send
    /// to the listener's other devices, and nothing says the list was lost.
    @MainActor
    func testRebuildTakesTheReadingListAndTheFoldersFromTheSync() async throws {
        let index = try makeSyncedLibrary()
        let files = try await recordInSync(index)
        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)

        model.loadLibraryIndex()

        XCTAssertEqual(model.indexRecovery?.arrangementNotKept, [.sortSettings])
        XCTAssertEqual(model.readingListBooks.map(\.id), index.readingList.bookIDs)

        let outcome = model.rebuildLibraryIndex()

        XCTAssertFalse(outcome.message.contains("reading list"), outcome.message)
        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        assertNothingIsLost(in: written, of: index, recordedIn: files)
    }

    /// A launch with library.json gone makes the library again from the
    /// books on disk too, without asking, and takes the same from the sync.
    @MainActor
    func testALaunchWithoutTheIndexTakesTheReadingListAndTheFoldersFromTheSync() async throws {
        let index = try makeSyncedLibrary()
        let files = try await recordInSync(index)
        try? FileManager.default.removeItem(at: sandbox.indexURL)
        try? FileManager.default.removeItem(at: sandbox.legacyURL)
        let model = LibraryViewModel(initializeServices: false)

        model.loadLibraryIndex()
        LibraryPersistenceService.flushPendingSave()

        XCTAssertNil(model.indexRecovery)
        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        assertNothingIsLost(in: written, of: index, recordedIn: files)
    }

    /// The sync gives the reading list once: what the listener changes on it
    /// while the index can't be read stays when the library is built again,
    /// as after an import, and is what Rebuild Library Index saves.
    @MainActor
    func testTheSyncDoesNotUndoAReadingListChangedWhileRecovering() async throws {
        let index = try makeSyncedLibrary()
        _ = try await recordInSync(index)
        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        let left = try XCTUnwrap(index.readingList.bookIDs.last)

        model.library.readingList = ReadingList(bookIDs: [left])
        model.migrateOldBooksIfNeeded()

        XCTAssertEqual(model.library.readingList.bookIDs, [left])
        XCTAssertEqual(model.indexRecovery?.arrangementNotKept, [.sortSettings])
    }

    /// With sync off, nothing is taken from files an earlier sync left: the
    /// list they hold may be long out of date. They forget it once the
    /// library is saved without it, so that the loss never goes to another
    /// device when sync is turned on again (FU132); an index that kept
    /// everything leaves them as they are.
    @MainActor
    func testFilesOfASyncThatIsOffGiveNothing() async throws {
        let index = try makeSyncedLibrary()
        let files = try await recordInSync(index)
        SyncPreferences.bookmark.write(nil, to: TextMouthRuntime.current.preferences)
        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)

        model.loadLibraryIndex()

        XCTAssertEqual(model.indexRecovery?.arrangementNotKept, [.readingList, .sortSettings])
        XCTAssertEqual(model.library.readingList, ReadingList())

        try sandbox.stage(.cutAmongItsBooks, of: index, at: sandbox.indexURL)
        let whole = LibraryViewModel(initializeServices: false)
        whole.loadLibraryIndex()
        whole.rebuildLibraryIndex()
        XCTAssertTrue(files.loadBaseline().hasLibraryRecord, "forgotten though nothing was lost")
        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        model.retryLibraryIndex()
        XCTAssertTrue(files.loadBaseline().hasLibraryRecord, "forgotten before the library was saved without it")
        model.rebuildLibraryIndex()
        XCTAssertFalse(files.loadBaseline().hasLibraryRecord)
    }

    /// The sync records no feed item, so where the library has any, the
    /// sheet and the outcome say that the list came back without episodes
    /// and articles.
    @MainActor
    func testTheSyncsReadingListSaysItHasNoEpisodes() async throws {
        let index = try makeSyncedLibrary()
        _ = try await recordInSync(index)
        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        // The session held an episode, whose row an unreadable index leaves.
        var episode = SyncTestFixtures.book(title: "Episode")
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "episode")
        model.library.books = [episode]

        model.reloadLibraryAfterDataDirectoryReturned()

        let notKept = try XCTUnwrap(model.indexRecovery?.arrangementNotKept)
        XCTAssertEqual(notKept, [.sortSettings, .listedFeedItems])
        let sentence = "TextMouth restored the books on the reading list from the last sync, but not any episodes or articles."
        for said in [
            LibraryIndexRecoveryText.rebuild(savedCopy: nil, notKept: notKept),
            LibraryIndexRecoveryOutcome.rebuilt(bookCount: 2, preservedCopy: nil, notKept: notKept).message,
        ] {
            XCTAssertTrue(said.contains(sentence), said)
        }
    }

    /// The sync waits while the index can't be read, and is asked to go on
    /// once each time the library is whole again, whichever way that came
    /// about, on the Mac and the iPhone alike.
    @MainActor
    func testTheSyncGoesOnOnceTheLibraryIsWholeAgain() throws {
        let index = indexHolding(try makePackage(title: "Synced Again", inFolder: uniqueFolderName("Again Shelf")))
        let model = LibraryViewModel(initializeServices: false)
        var syncs = 0
        model.syncAfterReadingAgain = { [weak model] in
            XCTAssertEqual(model?.maySyncNow, true)
            syncs += 1
        }

        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        model.loadLibraryIndex()
        model.retryLibraryIndex()
        XCTAssertEqual(syncs, 0, "still unreadable")
        model.rebuildLibraryIndex()
        XCTAssertEqual(syncs, 1, "rebuilt")

        try sandbox.stage(.truncated, of: index, at: sandbox.indexURL)
        model.reloadLibraryAfterDataDirectoryReturned()
        XCTAssertEqual(syncs, 1, "unreadable again")
        try sandbox.stageValid(index, at: sandbox.indexURL)
        model.retryLibraryIndex()
        XCTAssertEqual(syncs, 2, "Try Again read it")

        model.reloadLibraryAfterDataDirectoryReturned()
        XCTAssertEqual(syncs, 3, "the data directory came back with a readable index")
    }

    /// Try Again that still can't read the index keeps what the library
    /// shown could not keep, for Rebuild Library Index to say.
    @MainActor
    func testTryAgainThatStillFailsKeepsWhatCouldNotBeKept() throws {
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()

        _ = model.retryLibraryIndex()

        XCTAssertEqual(model.indexRecovery?.arrangementNotKept, [.readingList, .sortSettings])
    }

    /// The arrangement of an unreadable index is read part by part: a
    /// missing part, or one written as null, loses nothing; a reading list
    /// that is not a list is lost on its own; sort settings keep every
    /// entry that can be read, and the folders every row; and bytes that are
    /// not a JSON object, or no bytes at all, give neither part.
    func testTheArrangementOfAnUnreadableIndexIsReadPartByPart() throws {
        let book = UUID()
        func read(_ json: String) -> SalvagedLibraryArrangement {
            SalvagedLibraryArrangement.read(from: Data(json.utf8))
        }

        let neither = SalvagedLibraryArrangement(readingList: nil, sortSettings: nil, unread: [.readingList, .sortSettings])
        XCTAssertEqual(SalvagedLibraryArrangement.read(from: nil), neither)
        XCTAssertEqual(read("{ \"books\": [ {"), neither)
        XCTAssertEqual(read("[1, 2]"), neither)

        let none = read("{ \"books\": 7 }")
        XCTAssertEqual(none, SalvagedLibraryArrangement(readingList: ReadingList(), sortSettings: [:], unread: []))
        XCTAssertEqual(read("{ \"readingList\": null, \"folderSortSettings\": null }"), none)

        let listLost = read("""
            { "readingList": 5, "folderSortSettings": { "Essays": { "sortField": "Author", "sortAscending": false } } }
            """)
        XCTAssertNil(listLost.readingList)
        XCTAssertEqual(listLost.sortSettings, ["Essays": FolderSortSetting(sortField: .author, sortAscending: false)])
        XCTAssertEqual(listLost.unread, [.readingList])

        let someSorts = read("""
            { "readingList": { "bookIDs": ["\(book.uuidString)"], "continuation": "stop" },
              "folderSortSettings": { "Essays": { "sortField": "Author", "sortAscending": false }, "Broken": { "sortField": 3 } } }
            """)
        XCTAssertEqual(someSorts.readingList, ReadingList(bookIDs: [book], continuation: .stop))
        XCTAssertEqual(someSorts.sortSettings, ["Essays": FolderSortSetting(sortField: .author, sortAscending: false)])
        XCTAssertEqual(someSorts.unread, [.sortSettings])

        let noSorts = read("{ \"folderSortSettings\": [1] }")
        XCTAssertNil(noSorts.sortSettings)
        XCTAssertEqual(noSorts.unread, [.sortSettings])

        let someFolders = read("""
            { "folders": [{ "name": 3 }, null, { "id": "\(book.uuidString)", "name": "Essays", "parentPath": "",
              "dateCreated": "2026-11-17T08:00:00Z" }] }
            """)
        XCTAssertEqual(someFolders.folders.map(\.id), [book])
        XCTAssertFalse(someFolders.hasEveryFolder)
        XCTAssertEqual(someFolders.unread, [])
    }

    /// Wherever library.json is cut off or overwritten, it gives back every folder with its ID, the sort settings, the
    /// Reading List, and a later TextMouth's sections, or nothing, and from its first book on always all of them (FU132).
    /// The whole file holds the library that was saved, whatever the names in it look like.
    func testAnIndexCutOffAnywhereGivesItsWholeArrangementOrNothing() throws {
        let names = ["Atlas", "\"books\":[", ",\"books\":[{", "]}", "a\\", "Bücher 📚", "{\"folders\":[", "Zoo"]
        for seed in 1...60 {
            var random = SyncSeededGenerator(seed: UInt64(seed))
            /// Some of the names, in any order.
            func some() -> [String] { Array(names.shuffled(using: &random).prefix(.random(in: 0...5, using: &random))) }
            var library = Library()
            library.folders = some().map { BookFolder(name: $0, dateCreated: Date(timeIntervalSince1970: 1_700_000_000)) }
            library.books = some().map { Book(title: $0, format: .txt, filePath: "/\($0)", md5Hash: "", folderPath: $0) }
            for name in some() { library.folderSortSettings[name] = FolderSortSetting(sortField: .author, sortAscending: .random(using: &random)) }
            library.readingList = ReadingList(bookIDs: library.books.map(\.id).filter { _ in .random(using: &random) }, continuation: .stop)
            if .random(using: &random) {
                let nested = JSONValue.object(["a": .string("]}"), "books": .array([.null])])
                library.unknownKeys = UnknownKeys(["aLater": .array([nested]), "zLater": nested])
            }
            library.unreadableRows = library.books.isEmpty ? [] : try rowsOfALaterTextMouth(random.next() % 2)

            let file = Library.IndexNumber.added(7, to: try LibraryPersistenceService.encodedIndex(library))
            let whole = try LibraryPersistenceService.decodeIndex(from: file)
            XCTAssertEqual(whole.books.map(\.title), library.books.map(\.title), "seed \(seed)")
            XCTAssertEqual(whole.unreadableRows, library.unreadableRows, "seed \(seed)")
            let arrangement = SalvagedLibraryArrangement.read(from: file)
            XCTAssertEqual(arrangement.folders, library.folders, "seed \(seed)")
            XCTAssertEqual(arrangement.sortSettings, library.folderSortSettings, "seed \(seed)")
            XCTAssertEqual(arrangement.readingList, library.readingList, "seed \(seed)")
            XCTAssertEqual(arrangement.unknownSections, library.unknownKeys, "seed \(seed)")

            guard !library.books.isEmpty else { continue }
            var cut = arrangement
            cut.unreadableRows = nil
            let nothing = SalvagedLibraryArrangement.read(from: nil)
            let firstBook = try XCTUnwrap(file.range(of: Data(",\"books\":[{".utf8))).upperBound - 1
            for end in stride(from: 0, to: file.count, by: .random(in: 1...9, using: &random)) {
                let expected = end < firstBook ? nothing : cut
                XCTAssertEqual(SalvagedLibraryArrangement.read(from: file.prefix(end)), expected, "seed \(seed), cut off at \(end)")
            }
            let overwritten = file.prefix(firstBook) + Data(count: file.count - firstBook)
            XCTAssertEqual(SalvagedLibraryArrangement.read(from: overwritten), cut, "seed \(seed), overwritten")
        }
    }

    /// `count` rows that only a later TextMouth can read.
    private func rowsOfALaterTextMouth(_ count: UInt64) throws -> [UnreadableLibraryRow] {
        let index = Data("{\"books\":[\(Array(repeating: "{\"format\":\"later\"}", count: Int(count)).joined(separator: ","))],\"folders\":[]}".utf8)
        return try LibraryPersistenceService.decodeIndex(from: index).unreadableRows
    }

    /// Each part of the arrangement comes from the session when the session
    /// holds it, and else from the index's bytes; a part neither gives is
    /// named as not kept.
    func testEachPartComesFromTheSessionWhenItHoldsOne() throws {
        let book = UUID()
        let sessionList = ReadingList(bookIDs: [book])
        let sessionSorts = ["Essays": FolderSortSetting(sortField: .author, sortAscending: false)]
        let indexSorts = ["Poems": FolderSortSetting(sortField: .dateAdded, sortAscending: true)]
        let indexBytes = try LibraryIndexSandbox.encoded(Library(folderSortSettings: indexSorts))

        let both = LibraryViewModel.recoveredArrangement(
            session: Library(folderSortSettings: sessionSorts, readingList: sessionList),
            unreadableIndex: indexBytes
        )
        // Encoding a library with no folders writes an empty array. The
        // entire list was read even when it contained no rows.
        XCTAssertEqual(both, .init(readingList: sessionList, sortSettings: sessionSorts, notKept: [], hasEveryFolder: true))

        let listOnly = LibraryViewModel.recoveredArrangement(
            session: Library(readingList: sessionList),
            unreadableIndex: indexBytes
        )
        XCTAssertEqual(listOnly, .init(readingList: sessionList, sortSettings: indexSorts, notKept: [], hasEveryFolder: true))

        let nothing = LibraryViewModel.recoveredArrangement(session: Library(), unreadableIndex: nil)
        XCTAssertEqual(nothing, .init(readingList: ReadingList(), sortSettings: [:], notKept: [.readingList, .sortSettings]))

        let sortsHeld = LibraryViewModel.recoveredArrangement(
            session: Library(folderSortSettings: sessionSorts),
            unreadableIndex: nil
        )
        XCTAssertEqual(sortsHeld, .init(readingList: ReadingList(), sortSettings: sessionSorts, notKept: [.readingList]))
    }

    /// The rows a newer TextMouth wrote (V03) come from the unreadable index
    /// even beside a session that kept some: no session changes one, so what
    /// the newer TextMouth wrote last is the latest. The session's stand in
    /// when the index's list of books can't be read.
    func testTheRowsOfANewerTextMouthComeFromTheIndexFirst() throws {
        let readBefore = UnreadableLibraryRow(json: .object(["title": .string("Read Before")]))
        let addedSince = UnreadableLibraryRow(json: .object(["title": .string("Added Since")]))
        let session = Library(
            folderSortSettings: ["Essays": FolderSortSetting(sortField: .author, sortAscending: false)],
            readingList: ReadingList(bookIDs: [UUID()]),
            unreadableRows: [readBefore]
        )
        func rows(in index: Data?) -> [UnreadableLibraryRow] {
            LibraryViewModel.recoveredArrangement(session: session, unreadableIndex: index).unreadableRows
        }

        XCTAssertEqual(rows(in: try LibraryIndexSandbox.encoded(Library(unreadableRows: [addedSince]))), [addedSince])
        XCTAssertEqual(rows(in: Data("{ \"books\": 7 }".utf8)), [readBefore])
        XCTAssertEqual(rows(in: nil), [readBefore])
    }

    /// The Rebuild Library Index choice says what it keeps and what is
    /// lost, names any part of the arrangement it could not read, and names
    /// the saved copy that keeps the old data.
    func testRebuildDescriptionNamesTheLossAndTheSavedCopy() {
        let copy = URL(fileURLWithPath: "/tmp/library.json.unreadable-20260921T141320Z")

        let described = LibraryIndexRecoveryText.rebuild(savedCopy: copy)

        XCTAssertEqual(
            described,
            "Saves the temporary library as the new index, with the reading list and the sort settings "
                + "TextMouth could read. Folder placement and manual order that were stored only in the "
                + "unreadable index are lost from the library. The saved copy at \(copy.path) keeps the old data."
        )
        XCTAssertTrue(LibraryIndexRecoveryText.rebuild(savedCopy: nil).contains("does not rebuild if it cannot"))
        XCTAssertTrue(
            LibraryIndexRecoveryText.rebuild(savedCopy: copy, notKept: [.readingList]).contains(
                "are lost from the library. TextMouth could not read the reading list in the unreadable index. The saved copy"
            )
        )
        XCTAssertTrue(
            LibraryIndexRecoveryText.rebuild(savedCopy: copy, notKept: [.readingList, .sortSettings]).contains(
                "TextMouth could not read the reading list or the sort settings in the unreadable index."
            )
        )
    }

    /// Storage settings name an unreadable index in words, ahead of the data
    /// directory's own state.
    func testStorageStatusNamesAnUnreadableIndex() {
        XCTAssertEqual(
            StorageSettingsView.statusText(isRecoveringIndex: true, directoryExists: true),
            "Library index unreadable"
        )
        XCTAssertEqual(StorageSettingsView.statusText(isRecoveringIndex: false, directoryExists: true), "Active")
        XCTAssertEqual(StorageSettingsView.statusText(isRecoveringIndex: false, directoryExists: false), "Not Created")
    }

    // MARK: - Fixtures

    /// A folder name unique to this test, so leftovers in the shared test
    /// root cannot collide with it.
    private func uniqueFolderName(_ base: String) -> String {
        "\(base) \(UUID().uuidString.prefix(8))"
    }

    /// Creates a top-level folder directory in the test root's library and
    /// schedules it, with everything inside, for removal.
    private func makeFolder(_ folder: String) throws {
        let directory = TextMouthPaths.libraryDir.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !createdFolders.contains(directory) {
            createdFolders.append(directory)
        }
    }

    /// Creates a real package in `folder`, with a readable book file and a
    /// bookInfo.json, as an import would leave it.
    private func makePackage(
        title: String,
        inFolder folder: String,
        position: ReadingPosition? = nil
    ) throws -> Book {
        try makeFolder(folder)
        let packageName = "IndexRecovery-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: folder, tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let content = package.appendingPathComponent("book.txt")
        try Data("Words kept safe while the index could not be read.".utf8).write(to: content)
        let book = Book(
            title: title,
            author: "Test Fixture",
            format: .txt,
            filePath: content.path,
            md5Hash: "index-recovery-\(UUID().uuidString)",
            folderPath: folder,
            readingPosition: position,
            tmbDirectoryName: packageName
        )
        try book.saveBookInfoThrowing()
        return book
    }

    /// A library with its packages on disk, as a synced device holds it: two
    /// books in a folder, both on a reading list with options of its own.
    private func makeSyncedLibrary() throws -> Library {
        let shelf = uniqueFolderName("Synced Shelf")
        let first = try makePackage(title: "First Synced", inFolder: shelf, position: ReadingPosition(characterOffset: 7))
        let second = try makePackage(title: "Second Synced", inFolder: shelf)
        var library = indexHolding(first)
        library.books.append(second)
        library.readingList = ReadingList(
            bookIDs: [second.id, first.id], continuation: .stop, skipsFinished: false, removesFinished: true
        )
        return library
    }

    /// Sets sync up in the test root and records `library` in it, as the app
    /// does within seconds of a change. Tear-down puts the test root back.
    @MainActor
    private func recordInSync(_ library: Library) async throws -> SyncLocalFiles {
        let storeID = UUID()
        let preferences = TextMouthRuntime.current.preferences
        SyncPreferences.bookmark.write(Data([1]), to: preferences)
        SyncPreferences.storeID.write(storeID, to: preferences)
        let files = SyncLocalFiles(dataDirectory: TextMouthPaths.root, storeID: storeID)
        syncFiles = files
        let engine = try SyncEngine(
            local: files,
            identity: SyncDeviceIdentity(name: "iPhone", platform: "test", appVersion: "0.7.0", installID: "install-phone")
        )
        try await engine.record(library: library)
        return files
    }

    /// Checks that `library`, made again from the books on disk, has the
    /// reading list and the folders of `index`, and that the next sync has
    /// no change to send for anything the sync had recorded in `files`.
    /// Books and folders other tests left on disk are new to it, and don't
    /// count.
    private func assertNothingIsLost(
        in library: Library,
        of index: Library,
        recordedIn files: SyncLocalFiles,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(library.readingList, index.readingList, file: file, line: line)
        XCTAssertTrue(Set(library.folders.map(\.id)).isSuperset(of: index.folders.map(\.id)), file: file, line: line)
        let recorded = files.loadBaseline()
        let changes = SyncMerge.changes(from: recorded, to: SyncProjection.of(library, contents: [:]), atLaunch: true)
        let losses = changes.keys.filter { recorded.values[$0] != nil }.map(\.text)
        XCTAssertEqual(losses, [], "the next sync would send these", file: file, line: line)
    }

    /// Lays out a library on disk, two books in a nested folder, one in a
    /// folder of its own, and an empty folder, then starts a library model
    /// on the index the test left, which holds nothing, and checks that
    /// every folder has a row, in the model and in the index it saved, with
    /// each book in its own folder; that one line says why; and that a
    /// second run adds nothing.
    @MainActor
    private func assertTheStartupRepairKeepsEveryFolderOnDisk(
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let essays = uniqueFolderName("Essays")
        let short = "\(essays)/Short"
        let novels = uniqueFolderName("Novels")
        let empty = uniqueFolderName("Empty")
        // The top folder first, so the one inside it goes with it at tear-down.
        try makeFolder(essays)
        let books = try [
            makePackage(title: "First Short Essay", inFolder: short),
            makePackage(title: "Second Short Essay", inFolder: short),
            makePackage(title: "Novel", inFolder: novels),
        ]
        try makeFolder(empty)
        let reason = "for the folders on disk and the folders books are in, "
            + "since the library began with no books or folders"
        let linesBefore = debugLogLines(containing: reason).count
        let model = LibraryViewModel(initializeServices: false)

        model.loadLibraryIndex()
        LibraryPersistenceService.flushPendingSave()

        XCTAssertNil(model.indexRecovery, file: file, line: line)
        let written = try XCTUnwrap(LibraryPersistenceService.load().library, file: file, line: line)
        for library in [model.library, written] {
            let paths = Set(library.folders.map(\.fullPath))
            XCTAssertTrue(
                paths.isSuperset(of: [essays, short, novels, empty]),
                "a folder on disk has no row",
                file: file,
                line: line
            )
            for book in books {
                let folderPath = library.books.first { $0.id == book.id }?.folderPath
                XCTAssertEqual(folderPath, book.folderPath, book.title, file: file, line: line)
            }
        }
        XCTAssertEqual(debugLogLines(containing: reason).count, linesBefore + 1, file: file, line: line)
        assertASecondRunAddsNothing(to: model, file: file, line: line)
    }

    /// Runs the startup repair on `model` again and checks that it adds no
    /// folder row and logs none added.
    @MainActor
    private func assertASecondRunAddsNothing(
        to model: LibraryViewModel,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let folders = model.library.folders
        let added = "FOLDER_REPAIR: added "
        let linesBefore = debugLogLines(containing: added).count

        model.migrateOldBooksIfNeeded()

        XCTAssertEqual(model.library.folders, folders, "a second run added a folder row", file: file, line: line)
        XCTAssertEqual(debugLogLines(containing: added).count, linesBefore, file: file, line: line)
    }

    /// An index for `book` holding state that only the index keeps: the
    /// folder row, a manual sort setting, and the book's manual position.
    private func indexHolding(_ book: Book) -> Library {
        var indexed = book
        indexed.manualSortOrder = 3
        return Library(
            books: [indexed],
            folders: [BookFolder(name: book.folderPath)],
            folderSortSettings: [book.folderPath: FolderSortSetting(sortField: .manual, sortAscending: false)]
        )
    }

    /// A reading position saved at `date`.
    private func position(_ offset: Int, at date: Date) -> ReadingPosition {
        var position = ReadingPosition(characterOffset: offset)
        position.lastUpdated = date
        return position
    }
}
