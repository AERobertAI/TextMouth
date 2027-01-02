import XCTest
import os
@testable import TextMouth

/// A folder edit started from the library's sheets moves its books'
/// packages and rewrites their records off the main actor (PERF14), as
/// storage work that holds imports and extractions back, and publishes the
/// library once that is done. The library can change meanwhile, and keeps
/// every such change.
final class LibraryTransitionOffMainTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox!
    /// Folders this test created in the test root's library, removed after
    /// it with every package inside.
    private var createdFolders: [String] = []

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        createdFolders = []
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when capturing failed in set-up.
        // Restoring flushes pending saves, so none lands in a removed folder.
        sandbox?.restore()
        for folder in createdFolders {
            try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folder))
        }
    }

    // MARK: - Off the Main Thread

    /// Every package move and record write of a folder rename runs off the
    /// main thread, and the library holds the new rows afterwards.
    @MainActor
    func testAFolderRenameMovesItsPackagesOffTheMainThread() async throws {
        let (model, folder) = try makeShelf(bookCount: 3)
        let calls = DiskCallLog()
        let disk = LibraryTransitionDisk(
            moveItem: { source, destination in
                calls.note()
                try FileManager.default.moveItem(at: source, to: destination)
            },
            writeRecord: { book in
                calls.note()
                try book.saveBookInfoThrowing()
            }
        )
        let renamed = uniqueFolder("Renamed")
        var proposed = model.library
        try proposed.renameFolderThrowing(id: folder.id, to: renamed, equivalence: .library)

        try await model.performLibraryTransition(
            proposed,
            affectedBookIDs: model.bookIDsChangingFolder(in: proposed),
            disk: disk
        )

        XCTAssertEqual(calls.count, 6, "three moves and three record writes")
        XCTAssertEqual(calls.onMainThread, 0, "a package moved or a record was written on the main thread")
        XCTAssertEqual(Set(model.library.books.map(\.folderPath)), [renamed])
        for book in model.library.books {
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
            XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.folderPath, renamed)
        }
    }

    // MARK: - Changes Made Meanwhile

    /// A reader's checkpoint made while the packages move is kept: the row
    /// holds the new place and the new position, and the record at the new
    /// place holds the position too.
    @MainActor
    func testACheckpointMadeWhileThePackagesMoveIsKept() async throws {
        let (model, folder) = try makeShelf(bookCount: 2)
        let reading = try XCTUnwrap(model.library.books.first)
        let destination = uniqueFolder("Destination")
        let checkpointMade = DiskCallLog()
        let disk = LibraryTransitionDisk(
            moveItem: { source, destination in
                // The first move happens while a reader saves its position.
                if checkpointMade.count == 0 {
                    checkpointMade.note()
                    guard !Thread.isMainThread else { return XCTFail("Package move ran on the main thread") }
                    DispatchQueue.main.sync {
                        MainActor.assumeIsolated {
                            model.persistReadingPosition(
                                bookID: reading.id,
                                position: ReadingPosition(chapterIndex: 0, characterOffset: 42)
                            )
                        }
                    }
                }
                try FileManager.default.moveItem(at: source, to: destination)
            },
            writeRecord: { try $0.saveBookInfoThrowing() }
        )
        var proposed = model.library
        for index in proposed.books.indices {
            proposed.books[index].folderPath = destination
        }
        _ = folder

        try await model.performLibraryTransition(
            proposed,
            affectedBookIDs: Set(proposed.books.map(\.id)),
            disk: disk
        )
        LibraryPersistenceService.flushPendingSave()

        let row = try XCTUnwrap(model.bookByID(reading.id))
        XCTAssertEqual(row.folderPath, destination)
        XCTAssertEqual(row.readingPosition?.characterOffset, 42, "the checkpoint made meanwhile was lost")
        XCTAssertTrue(FileManager.default.fileExists(atPath: row.filePath))
        XCTAssertEqual(try BookInfo.load(from: row.tmbDirectory).state.readingPosition?.characterOffset, 42)
        XCTAssertEqual(try BookInfo.load(from: row.tmbDirectory).metadata.folderPath, destination)
    }

    /// A book's file can get another name from the very work its move waits
    /// for: a password, a conversion or an edit of its audio. The row, and
    /// the record after it, took the name the move had planned with, of a
    /// file that was gone, and the book could not be opened again.
    @MainActor
    func testABookKeepsTheFileItGotWhileItsMoveWaited() async throws {
        let (model, _) = try makeShelf(bookCount: 1)
        let book = try XCTUnwrap(model.library.books.first)
        let destination = uniqueFolder("Destination")
        let finish = DispatchSemaphore(value: 0)
        await beginMove(of: book, toFolder: destination, in: model, waitingFor: finish)

        let file = book.tmbDirectory.appendingPathComponent("sealed.md")
        try FileManager.default.moveItem(at: book.bookFileURL, to: file)
        model.updateBook(id: book.id) { $0.filePath = file.path }
        finish.signal()
        let deadline = Date().addingTimeInterval(10)
        while model.bookByID(book.id)?.folderPath != destination, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        LibraryPersistenceService.flushPendingSave()

        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(row.folderPath, destination, "the book never moved")
        XCTAssertEqual(row.filePath, row.tmbDirectory.appendingPathComponent("sealed.md").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: row.filePath), "the row names a file that is gone")
        let record = try BookInfo.load(from: row.tmbDirectory).metadata
        XCTAssertEqual(record.originalFileName, "sealed.md")
        XCTAssertEqual(record.folderPath, destination)
    }

    /// A book whose deletion is confirmed while its package moves stays, and
    /// the report says why: its row still names the old place, where a
    /// deletion would find nothing, and the package left at the new place
    /// would bring the book back at the next launch. Once the move is over,
    /// the same deletion finds the package.
    @MainActor
    func testABookIsNotDeletedWhileItsPackageMoves() async throws {
        let (model, folder) = try makeShelf(bookCount: 1)
        let book = try XCTUnwrap(model.library.books.first)
        let busy = StorageBusyError(reason: .movingBooksBetweenFolders).localizedDescription
        let attempts = DiskCallLog()
        let disk = LibraryTransitionDisk(
            moveItem: { try FileManager.default.moveItem(at: $0, to: $1) },
            writeRecord: { moved in
                // Fail safely if the worker ever regresses to the main queue.
                guard !Thread.isMainThread else { return XCTFail("Record write ran on the main thread") }
                // The package is at its new place, and the row still names the old one.
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        let outcome = model.removeBooksAndDeleteReturningOutcome([book]) { _ in
                            XCTFail("a package on the move was deleted")
                        }
                        XCTAssertTrue(outcome.failureMessage?.hasSuffix("\(book.title): \(busy)") ?? false, "\(outcome)")
                    }
                }
                attempts.note()
                try moved.saveBookInfoThrowing()
            }
        )
        var proposed = model.library
        try proposed.renameFolderThrowing(id: folder.id, to: uniqueFolder("Renamed"), equivalence: .library)

        try await model.performLibraryTransition(proposed, affectedBookIDs: [book.id], disk: disk)

        XCTAssertEqual(attempts.count, 1, "the deletion was tried during the move")
        let row = try XCTUnwrap(model.bookByID(book.id), "the book stays")
        let removal = model.removeBooksAndDeleteReturningOutcome([row]) { try FileManager.default.removeItem(at: $0.tmbDirectory) }
        XCTAssertTrue(removal.succeeded, "\(removal)")
        XCTAssertNil(model.bookByID(book.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: row.tmbDirectory.path))
    }

    /// A refusal leaves the reader open. The other button in the Mac
    /// question must not retire the book by its old path either. A stale
    /// move notification on its own cannot prevent a later removal.
    @MainActor
    func testBothRemovalChoicesLeaveAMovingBookOpen() throws {
        let (model, _) = try makeShelf(bookCount: 1)
        let book = try XCTUnwrap(model.library.books.first)
        var closed: [UUID] = []
        model.readerCloser = { closed.append($0) }
        model.bookUpdates.packagesWillMove([book.id])
        defer { model.bookUpdates.packagesDidMove([book.id]) }
        do {
            let hold = try StorageBoundary.shared.holdWork(for: .movingBooksBetweenFolders)
            defer { hold.release() }
            let result = model.removeBooksAndDeleteReturningOutcome([book])
            XCTAssertFalse(result.succeeded)
            XCTAssertTrue(closed.isEmpty)
            model.removeBooksFromLibraryOnly([book])
            XCTAssertNotNil(model.bookByID(book.id))
            XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.bookID, book.id)
        }
        model.removeBooksFromLibraryOnly([book])
        XCTAssertNil(model.bookByID(book.id))
    }

    /// A failed move is put back off the main thread: every package is where
    /// it was, the library is unchanged, and the edit says why.
    @MainActor
    func testAFailedMoveIsPutBackAndChangesNothing() async throws {
        let (model, folder) = try makeShelf(bookCount: 3)
        let before = model.library.books
        let moves = DiskCallLog()
        let disk = LibraryTransitionDisk(
            moveItem: { source, destination in
                // The third move fails, after two packages moved; moving
                // those two back works.
                moves.note()
                if moves.count == 3 {
                    throw CocoaError(.fileWriteOutOfSpace)
                }
                try FileManager.default.moveItem(at: source, to: destination)
            },
            writeRecord: { try $0.saveBookInfoThrowing() }
        )
        var proposed = model.library
        try proposed.renameFolderThrowing(id: folder.id, to: uniqueFolder("Never Made"), equivalence: .library)

        do {
            try await model.performLibraryTransition(
                proposed,
                affectedBookIDs: model.bookIDsChangingFolder(in: proposed),
                disk: disk
            )
            XCTFail("the move did not fail")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteOutOfSpace)
        }

        XCTAssertEqual(model.library.books, before)
        for book in before {
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath), "\(book.title) is not back")
        }
    }

    /// A book whose package is gone, as a restored phone may have lost it, goes along with its renamed folder by its row
    /// alone (B173): nothing is made for it, and the other books move. While the folder's disk is only away, nothing changes.
    @MainActor
    func testABookWithoutItsPackageGoesAlongWithItsFolder() async throws {
        let (model, folder) = try makeShelf(bookCount: 2)
        let before = model.library
        let directory = TextMouthPaths.libraryDir.appendingPathComponent(folder.fullPath)
        let name = uniqueFolder("Renamed"), away = uniqueFolder("Not Connected")
        var proposed = before
        try proposed.renameFolderThrowing(id: folder.id, to: name, equivalence: .library)
        let moving = model.bookIDsChangingFolder(in: proposed)

        // The folder's disk is away: a link that leads nowhere, until its books are back.
        let kept = TextMouthPaths.libraryDir.appendingPathComponent(uniqueFolder("Kept"))
        try FileManager.default.moveItem(at: directory, to: kept)
        try FileManager.default.createSymbolicLink(at: directory, withDestinationURL: TextMouthPaths.libraryDir.appendingPathComponent(away))
        do {
            try await model.performLibraryTransition(proposed, affectedBookIDs: moving)
            XCTFail("a book out of reach was taken for one that is gone")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileNoSuchFile)
        }
        XCTAssertEqual(model.library, before)
        try FileManager.default.removeItem(at: directory)
        try FileManager.default.moveItem(at: kept, to: directory)

        try FileManager.default.removeItem(at: before.books[0].tmbDirectory)
        try await model.performLibraryTransition(proposed, affectedBookIDs: moving)
        let (lost, whole) = (model.library.books[0], model.library.books[1])
        XCTAssertEqual([lost.folderPath, whole.folderPath], [name, name])
        XCTAssertFalse(FileManager.default.fileExists(atPath: lost.tmbDirectory.path), "something was made for the lost book")
        XCTAssertTrue(FileManager.default.fileExists(atPath: whole.filePath))
    }

    /// While another operation holds the library's storage work, a folder
    /// edit is refused, saying what that operation is doing (#673): a
    /// data-directory move, Rebuild Directory, or another folder edit. It
    /// changes nothing.
    @MainActor
    func testAFolderEditIsRefusedWhileStorageIsHeldElsewhere() async throws {
        let (model, folder) = try makeShelf(bookCount: 1)
        let before = model.library.books
        let refusals: [(StorageHoldReason, String)] = [
            (.movingDataDirectory, "TextMouth is already moving its data directory. Try again once that move is done."),
            (.rebuildingDirectory, "TextMouth is rebuilding its data directory. Try again when that finishes."),
            (.movingBooksBetweenFolders, "TextMouth is moving books between folders. Try again when that finishes."),
        ]

        for (reason, refusal) in refusals {
            let hold = try StorageBoundary.shared.holdWork(for: reason)
            let outcome = await model.renameFolderReturningOutcome(folder, to: uniqueFolder("Held"))
            hold.release()

            XCTAssertEqual(outcome.failureMessage, "Could not rename folder: \(refusal)", "held for \(reason)")
            XCTAssertEqual(model.library.books, before, "held for \(reason)")
        }
    }

    /// An empty folder has no packages to move, so renaming it holds no
    /// storage work and waits for none: it is renamed at once even while
    /// another operation holds the library's storage work.
    @MainActor
    func testAnEmptyFolderIsRenamedAtOnceEvenWhileStorageIsHeld() async throws {
        let (model, folder) = try makeShelf(bookCount: 0)
        let renamed = uniqueFolder("Renamed Empty")
        let hold = try StorageBoundary.shared.holdWork(for: .movingDataDirectory)
        defer { hold.release() }

        let outcome = await model.renameFolderReturningOutcome(folder, to: renamed)

        XCTAssertEqual(outcome, .success(nil))
        XCTAssertEqual(model.library.folders.map(\.fullPath), [renamed])
        XCTAssertTrue(FileManager.default.fileExists(atPath: TextMouthPaths.libraryDir.appendingPathComponent(renamed).path))
    }

    /// The library published after a transition is the proposed one when
    /// nothing changed meanwhile; otherwise it is the library as it is now,
    /// with the transition's changes made to it: the moved books' places,
    /// and the folders and sort settings the transition added, changed, or
    /// removed. Every other change made meanwhile stays.
    @MainActor
    func testThePublishedLibraryKeepsChangesMadeMeanwhile() throws {
        let shelf = BookFolder(name: "Shelf")
        let other = BookFolder(name: "Other")
        let moving = Book(title: "Moving", format: .txt, filePath: "/old/Shelf/m.tmb/m.txt", md5Hash: "m", folderPath: "Shelf", tmbDirectoryName: "m.tmb")
        let staying = Book(title: "Staying", format: .txt, filePath: "/old/Other/s.tmb/s.txt", md5Hash: "s", folderPath: "Other", tmbDirectoryName: "s.tmb")
        let original = Library(
            books: [moving, staying],
            folders: [shelf, other],
            folderSortSettings: ["Shelf": .defaultSort, "Other": .defaultSort]
        )
        var renamedShelf = shelf
        renamedShelf.name = "Stacks"
        var moved = moving
        moved.fileLocation = Book.FileLocation(folderPath: "Stacks", filePath: "/old/Stacks/m.tmb/m.txt", tmbDirectoryName: "m.tmb")
        let proposed = Library(
            books: [moved, staying],
            folders: [renamedShelf, other],
            folderSortSettings: ["Stacks": .defaultSort, "Other": .defaultSort]
        )
        let plan = LibraryTransitionPlan(
            original: original,
            proposed: proposed,
            moves: [LibraryTransitionMove(
                original: moving,
                updated: moved,
                source: URL(fileURLWithPath: "/old/Shelf/m.tmb"),
                destination: URL(fileURLWithPath: "/old/Stacks/m.tmb"),
                needsDiskMove: true
            )],
            changedFolders: [renamedShelf]
        )

        XCTAssertEqual(LibraryViewModel.library(after: plan, current: original).books, proposed.books)

        var current = original
        current.books[0].readingPosition = ReadingPosition(chapterIndex: 2, characterOffset: 9)
        current.books.append(Book(title: "Added", format: .txt, filePath: "/old/a.txt", md5Hash: "a"))
        current.folders.append(BookFolder(name: "Created Meanwhile"))
        let manual = FolderSortSetting(sortField: .manual, sortAscending: true)
        current.folderSortSettings["Other"] = manual

        let published = LibraryViewModel.library(after: plan, current: current)

        let publishedMoving = try XCTUnwrap(published.books.first { $0.id == moving.id })
        XCTAssertEqual(publishedMoving.fileLocation, moved.fileLocation)
        XCTAssertEqual(publishedMoving.readingPosition?.characterOffset, 9)
        XCTAssertEqual(published.books.map(\.title), ["Moving", "Staying", "Added"])
        XCTAssertEqual(published.folders.map(\.fullPath), ["Stacks", "Other", "Created Meanwhile"])
        XCTAssertEqual(published.folderSortSettings, ["Stacks": .defaultSort, "Other": manual])
    }

    /// A change made meanwhile to a part of the library a folder edit leaves
    /// alone, a book added to the Reading List in another window or a feed
    /// item's row put on the feed shelf, stays once the edit publishes, with
    /// the edit's own move made too. The proposed library holds those parts
    /// as the plan found them, so it is published whole only when nothing at
    /// all changed meanwhile.
    @MainActor
    func testThePublishedLibraryKeepsAReadingListOrFeedShelfChangeMadeMeanwhile() throws {
        let shelf = BookFolder(name: "Shelf")
        let moving = Book(title: "Moving", format: .txt, filePath: "/old/m.tmb/m.txt", md5Hash: "m", tmbDirectoryName: "m.tmb")
        let listed = Book(title: "Listed", format: .txt, filePath: "/old/l.tmb/l.txt", md5Hash: "l", tmbDirectoryName: "l.tmb")
        let original = Library(books: [moving, listed], folders: [shelf])
        var moved = moving
        moved.fileLocation = Book.FileLocation(folderPath: "Shelf", filePath: "/old/Shelf/m.tmb/m.txt", tmbDirectoryName: "m.tmb")
        let proposed = Library(books: [moved, listed], folders: [shelf])
        let plan = LibraryTransitionPlan(
            original: original,
            proposed: proposed,
            moves: [LibraryTransitionMove(
                original: moving,
                updated: moved,
                source: URL(fileURLWithPath: "/old/m.tmb"),
                destination: URL(fileURLWithPath: "/old/Shelf/m.tmb"),
                needsDiskMove: true
            )],
            changedFolders: []
        )
        var item = Book(title: "Harbour Log", format: .txt, filePath: "/old/feed/h.tmb/h.txt", md5Hash: "h", tmbDirectoryName: "h.tmb")
        item.feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:harbour-log")

        XCTAssertEqual(LibraryViewModel.library(after: plan, current: original), proposed, "nothing changed, yet the proposed library was not published whole")

        var listedMeanwhile = original
        listedMeanwhile.readingList.append([listed.id])
        let afterListing = LibraryViewModel.library(after: plan, current: listedMeanwhile)
        XCTAssertEqual(afterListing.readingList.bookIDs, [listed.id], "the book added to the Reading List meanwhile was dropped")
        XCTAssertEqual(afterListing.books, proposed.books, "the edit's move was not made")

        var shelvedMeanwhile = original
        shelvedMeanwhile.feedShelf.put(item)
        let afterShelving = LibraryViewModel.library(after: plan, current: shelvedMeanwhile)
        XCTAssertEqual(afterShelving.feedShelf.rows.map(\.id), [item.id], "the feed item's row put on the shelf meanwhile was dropped")
        XCTAssertEqual(afterShelving.books, proposed.books, "the edit's move was not made")
    }

    // MARK: - A Move Cut Off

    /// The app is held from before the first package moves until the index
    /// on disk names every package's new place, not for half a second less:
    /// iOS can suspend an app that left the screen at any moment after the
    /// hold ends, and end it without a word.
    @MainActor
    func testTheAppIsHeldUntilTheSavedIndexNamesTheNewPlaces() async throws {
        let (model, folder) = try makeShelf(bookCount: 2)
        let renamed = uniqueFolder("Held")
        var events: [String] = []
        model.beginHold = { _ in
            let places = model.library.books.filter { FileManager.default.fileExists(atPath: $0.filePath) }
            events.append("held with \(places.count) books in \(folder.name)")
            return {
                let saved = LibraryPersistenceService.load().library?.books.map(\.folderPath) ?? []
                events.append("ended with \(saved.filter { $0 == renamed }.count) books saved in their new folder")
            }
        }
        var proposed = model.library
        try proposed.renameFolderThrowing(id: folder.id, to: renamed, equivalence: .library)

        try await model.performLibraryTransition(proposed, affectedBookIDs: model.bookIDsChangingFolder(in: proposed))

        XCTAssertEqual(events, ["held with 2 books in \(folder.name)", "ended with 2 books saved in their new folder"])
    }

    /// A folder edit cut off once its packages had moved and before the index
    /// was saved, by a crash or by iOS ending the app, loses no book: the
    /// next launch finds each one in the folder its package is in now, lists
    /// that folder, and gives it to a record the edit had yet to rewrite. It
    /// is the folder it was, not a second one (B381).
    @MainActor
    func testALaunchFindsTheBooksOfAMoveThatWasCutOff() throws {
        let (model, folder) = try makeShelf(bookCount: 2)
        let saved = model.library
        let destination = uniqueFolder("Cut Off")
        try TextMouthPaths.ensureLibrarySubfolder(destination)
        for (number, book) in saved.books.enumerated() {
            var moved = book
            moved.folderPath = destination
            try FileManager.default.moveItem(at: book.tmbDirectory, to: moved.tmbDirectory)
            // The app ended between the first record and the second.
            if number == 0 { try moved.saveBookInfoThrowing() }
        }

        let relaunched = LibraryViewModel(initializeServices: false)
        relaunched.library = saved
        relaunched.migrateOldBooksIfNeeded()

        for book in saved.books {
            let row = try XCTUnwrap(relaunched.bookByID(book.id))
            XCTAssertEqual(row.folderPath, destination, book.title)
            XCTAssertTrue(FileManager.default.fileExists(atPath: row.filePath), book.title)
            XCTAssertEqual(try BookInfo.load(from: row.tmbDirectory).metadata.folderPath, destination, book.title)
        }
        XCTAssertEqual(relaunched.library.folders.map(\.fullPath), [destination])
        XCTAssertEqual(relaunched.library.folders.map(\.id), [folder.id])
    }

    /// A folder renamed while library.json couldn't be saved is listed once at the next launch, under its new name, and a
    /// sync has nothing to send but that name: a move of every book would bring back one deleted on another device. In the
    /// Finder a folder can be renamed too, but books moved out of one that stays leave it as it is (B381).
    @MainActor
    func testAFolderRenamedBeforeAQuitIsListedOnce() async throws {
        let (model, folder) = try makeShelf(bookCount: 2)
        let renamed = uniqueFolder("Renamed"), inFinder = uniqueFolder("In Finder"), another = uniqueFolder("Another")
        /// What the next launch makes of `library`, whose index stayed as it is.
        func launch(_ library: Library) -> Library {
            var library = library
            FileImportService.adoptOrphanedTMBPackages(library: &library)
            FileImportService.adoptLibraryFolders(library: &library, includingFoldersOnDisk: false)
            return library
        }
        let saved = model.library
        let outcome = await model.renameFolderReturningOutcome(folder, to: renamed)
        XCTAssertEqual(outcome, .success(nil))
        LibraryPersistenceService._discardPendingIndexSaveForTesting()
        let next = launch(saved)
        XCTAssertEqual(next.folders, model.library.folders)
        XCTAssertEqual(next.books.map(\.folderPath), [renamed, renamed])
        let changes = SyncMerge.changes(from: .of(saved, contents: [:]), to: .of(next, contents: [:]), atLaunch: true)
        XCTAssertEqual(Set(changes.keys), [.folder(folder.id, .name)])

        let place = { (name: String) in TextMouthPaths.libraryDir.appendingPathComponent(name, isDirectory: true) }
        try FileManager.default.moveItem(at: place(renamed), to: place(inFinder))
        let followed = launch(next)
        XCTAssertEqual(followed.folders.map(\.fullPath), [inFinder])
        XCTAssertEqual(followed.folders.map(\.id), [folder.id])

        try TextMouthPaths.ensureLibrarySubfolder(another)
        for book in followed.books {
            try FileManager.default.moveItem(at: book.tmbDirectory, to: place(another).appendingPathComponent(book.tmbDirectoryName))
        }
        let apart = launch(followed)
        XCTAssertEqual(apart.folders.map(\.fullPath), [inFinder, another])
        XCTAssertEqual(apart.folders.first?.id, folder.id)
    }

    /// A checkpoint can be ahead of the index when another Mac moves
    /// the package. Launch must take that place before clearing the journal.
    @MainActor
    func testLaunchTakesTheCheckpointFromARecoveredPackage() throws {
        let (model, _) = try makeShelf(bookCount: 1)
        let book = try XCTUnwrap(model.library.books.first)
        var reading = book
        reading.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 7)
        try reading.saveBookInfoThrowing()
        LibraryPersistenceService.saveReadingCheckpoint(Library(books: [reading]), of: book.id)
        LibraryPersistenceService._discardPendingIndexSaveForTesting()
        XCTAssertTrue(LibraryPersistenceService.booksWithCheckpointsAhead().contains(book.id))
        reading.folderPath = uniqueFolder("Checkpoint")
        try TextMouthPaths.ensureLibrarySubfolder(reading.folderPath)
        try FileManager.default.moveItem(at: book.tmbDirectory, to: reading.tmbDirectory)

        model.migrateOldBooksIfNeeded()

        XCTAssertEqual(model.bookByID(book.id)?.readingPosition?.characterOffset, 7)
    }

    /// Rebuild Directory also follows moved packages while the app is
    /// running. Both levels must be listed before the next launch.
    @MainActor
    func testRebuildListsAMovedBooksFolderAndItsParent() throws {
        let (model, _) = try makeShelf(bookCount: 1)
        let original = try XCTUnwrap(model.library.books.first)
        let parent = uniqueFolder("Rebuilt")
        var moved = original
        moved.folderPath = parent + "/Interviews"
        try TextMouthPaths.ensureLibrarySubfolder(moved.folderPath)
        try FileManager.default.moveItem(at: original.tmbDirectory, to: moved.tmbDirectory)
        var library = model.library

        try FileImportService.rebuildDirectoryStructure(library: &library)

        XCTAssertEqual(library.books.first?.folderPath, moved.folderPath)
        let paths = Set(library.folders.map(\.fullPath))
        XCTAssertTrue(paths.contains(parent))
        XCTAssertTrue(paths.contains(moved.folderPath))
    }

    /// A stale copy at the library top must not be moved into the
    /// missing folder before adoption sees the newer package elsewhere.
    @MainActor
    func testLaunchComparesARootCopyWithTheMovedBook() throws {
        let (model, _) = try makeShelf(bookCount: 1)
        let original = try XCTUnwrap(model.library.books.first)
        var copy = original
        copy.folderPath = ""
        let root = copy.tmbDirectory
        try FileManager.default.copyItem(at: original.tmbDirectory, to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 100)],
            ofItemAtPath: TextMouthPaths.bookInfoPath(in: root).path
        )
        var moved = original
        moved.folderPath = uniqueFolder("Moved")
        try TextMouthPaths.ensureLibrarySubfolder(moved.folderPath)
        try FileManager.default.moveItem(at: original.tmbDirectory, to: moved.tmbDirectory)

        model.migrateOldBooksIfNeeded()

        XCTAssertEqual(model.bookByID(original.id)?.folderPath, moved.folderPath)
        XCTAssertEqual(try BookInfo.load(from: root).metadata.folderPath, original.folderPath, "The older copy was rewritten")
        XCTAssertEqual(try BookInfo.load(from: moved.tmbDirectory).metadata.folderPath, moved.folderPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.tmbDirectory.path))
    }

    /// The same two folders are walked twice, with opposite record times.
    /// The newer record wins each time, and the other copy is left alone.
    @MainActor
    func testAMissingPackageFollowsTheMostRecentlySavedCopy() throws {
        let (model, _) = try makeShelf(bookCount: 1)
        let original = try XCTUnwrap(model.library.books.first)
        let first = uniqueFolder("First")
        let second = uniqueFolder("Second")
        for folder in [first, second] {
            try TextMouthPaths.ensureLibrarySubfolder(folder)
            var copy = original
            copy.folderPath = folder
            try FileManager.default.copyItem(at: original.tmbDirectory, to: copy.tmbDirectory)
        }
        try FileManager.default.removeItem(at: original.tmbDirectory)
        for newest in [first, second] {
            for folder in [first, second] {
                var copy = original
                copy.folderPath = folder
                let record = TextMouthPaths.bookInfoPath(in: copy.tmbDirectory)
                let time = Date(timeIntervalSince1970: folder == newest ? 200 : 100)
                try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: record.path)
            }
            var library = model.library
            FileImportService.adoptOrphanedTMBPackages(library: &library)
            XCTAssertEqual(library.books.first?.folderPath, newest)
        }
    }

    /// An inaccessible old folder cannot prove the original package gone.
    /// A file blocking lookup gives ENOTDIR even to a privileged runner.
    @MainActor
    func testAFailedLookupDoesNotHandABookToAFinderCopy() throws {
        let (model, _) = try makeShelf(bookCount: 1)
        var blocked = try XCTUnwrap(model.library.books.first)
        blocked.folderPath = uniqueFolder("Blocked")
        try Data().write(to: TextMouthPaths.libraryDir.appendingPathComponent(blocked.folderPath))
        var library = Library(books: [blocked])
        FileImportService.adoptOrphanedTMBPackages(library: &library)
        XCTAssertEqual(library.books.first?.folderPath, blocked.folderPath)
    }

    /// A library folder can be a link to another disk. While that disk isn't
    /// connected its books are away, not gone, so an older copy elsewhere in
    /// the library never takes one over: nothing would give it back later.
    ///
    /// The repair walks the whole of the hosted tests' library folder, so it
    /// adopts any package another test left at the top. The book is followed
    /// by its ID, which no other package holds, so only its own row counts.
    @MainActor
    func testACopyNeverTakesOverABookOnADiskThatIsAway() throws {
        let (model, _) = try makeShelf(bookCount: 1)
        let copy = try XCTUnwrap(model.library.books.first)
        var away = copy
        away.folderPath = uniqueFolder("External")
        let link = TextMouthPaths.libraryDir.appendingPathComponent(away.folderPath)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: TextMouthPaths.libraryDir.appendingPathComponent(uniqueFolder("NotConnected")))
        defer { try? FileManager.default.removeItem(at: link) }
        var library = Library(books: [away])
        /// The folder the library names for the book, in each row that holds it.
        func foldersOfTheBook() -> [String] {
            library.books.filter { $0.id == copy.id }.map(\.folderPath)
        }

        FileImportService.adoptOrphanedTMBPackages(library: &library)
        XCTAssertEqual(foldersOfTheBook(), [away.folderPath])

        // Without the link the book is gone from there, and the copy is it.
        try FileManager.default.removeItem(at: link)
        FileImportService.adoptOrphanedTMBPackages(library: &library)
        XCTAssertEqual(foldersOfTheBook(), [copy.folderPath])
    }

    /// Only a transition that moves many packages, and so can take a while,
    /// says when it is done; a small one finishes before anyone could wonder.
    @MainActor
    func testOnlyALongTransitionAnnouncesItsEnd() {
        XCTAssertNil(LibraryTransitionWording.completion(movingPackagesOf: 0))
        XCTAssertNil(LibraryTransitionWording.completion(movingPackagesOf: LibraryTransitionWording.announcedPackageCount - 1))
        XCTAssertEqual(LibraryTransitionWording.completion(movingPackagesOf: 25), "Done. Moved 25 books.")
    }

    // MARK: - Fixtures

    /// A folder of this test's own holding `bookCount` packaged books, and a
    /// library model listing them.
    @MainActor
    private func makeShelf(bookCount: Int) throws -> (LibraryViewModel, BookFolder) {
        let name = uniqueFolder("Shelf")
        try TextMouthPaths.ensureLibrarySubfolder(name)
        let books = try (0..<bookCount).map { number -> Book in
            let packageName = "OffMain-\(number)-\(UUID().uuidString).tmb"
            let package = TextMouthPaths.tmbPath(folderPath: name, tmbName: packageName)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            let source = package.appendingPathComponent("book.md")
            try "# Book \(number)\n\nWords.".write(to: source, atomically: true, encoding: .utf8)
            let book = Book(
                title: "Shelved \(number)",
                format: .markdown,
                filePath: source.path,
                md5Hash: UUID().uuidString,
                folderPath: name,
                tmbDirectoryName: packageName
            )
            try book.saveBookInfoThrowing()
            return book
        }
        let folder = BookFolder(name: name)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: books, folders: [folder])
        return (model, folder)
    }

    /// A library folder name no other test uses, removed when this test ends.
    @MainActor
    private func uniqueFolder(_ prefix: String) -> String {
        let name = "\(prefix) \(UUID().uuidString.prefix(8))"
        createdFolders.append(name)
        return name
    }
}

/// The calls a test's disk operations noted, and how many of them ran on
/// the main thread. Its state lives in an OSAllocatedUnfairLock, since the
/// operations run on whatever thread the transition gives them.
private final class DiskCallLog: Sendable {
    /// How many calls were noted, and how many on the main thread.
    private let state = OSAllocatedUnfairLock(initialState: (count: 0, onMainThread: 0))

    /// Notes a call made on the current thread.
    func note() {
        let isMain = Thread.isMainThread
        state.withLock {
            $0.count += 1
            if isMain { $0.onMainThread += 1 }
        }
    }

    /// How many calls were noted.
    var count: Int {
        state.withLock { $0.count }
    }

    /// How many of them ran on the main thread.
    var onMainThread: Int {
        state.withLock { $0.onMainThread }
    }
}
