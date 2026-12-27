import Combine
import SwiftUI
import XCTest
@testable import TextMouth

/// What the library's removals say they did matches what they did to the
/// files, in the mode the Trash preference chooses (TODO A08). Removals that
/// must fail are refused by the deletion guard before anything on disk is
/// touched, so no test here ever sends a file to the real Trash.
@MainActor
final class RemovalOutcomeTests: XCTestCase {
    // MARK: - Preferences

    /// The model reads both removal preferences from config.json's fields.
    func testModelReadsTheRemovalPreferences() {
        withRemovalPreferences(confirmsFirst: false, movesToTrash: true) {
            XCTAssertEqual(
                LibraryViewModel(initializeServices: false).removalPreferences,
                RemovalPreferences(confirmsFirst: false, movesToTrash: true)
            )
        }
    }

    /// The shared preferences model, which the library's views, its Remove
    /// Book dialog, and the menu bar word removal from, publishes when a
    /// removal preference changes and stays quiet when another setting does.
    func testSharedModelPublishesOnlyRemovalPreferenceChanges() {
        let service = ConfigService.shared
        let model = RemovalPreferencesModel.shared
        let savedBookID = service.config.lastOpenedBookID
        let savedTrash = service.config.moveToTrashInsteadOfDeleting
        defer {
            service.config.lastOpenedBookID = savedBookID
            service.config.moveToTrashInsteadOfDeleting = savedTrash
        }
        var published: [RemovalPreferences] = []
        let subscription = model.$preferences.dropFirst().sink { published.append($0) }
        defer { subscription.cancel() }

        service.config.lastOpenedBookID = UUID().uuidString
        XCTAssertTrue(published.isEmpty, "another setting publishes nothing")

        service.config.moveToTrashInsteadOfDeleting.toggle()
        XCTAssertEqual(published, [RemovalPreferences(service.config)])
        XCTAssertEqual(model.preferences, RemovalPreferences(service.config))
    }

    // MARK: - Delete Everything

    /// Delete Everything names what stayed in the library in the words of
    /// the mode in force: not moved to the Trash, or not deleted.
    func testDeleteEverythingFailureSpeaksInTheModeInForce() {
        for movesToTrash in [true, false] {
            withRemovalPreferences(confirmsFirst: true, movesToTrash: movesToTrash) {
                let folder = BookFolder(name: "Shelf-\(UUID().uuidString)")
                let book = unpackagedBook("Loose Pages", in: folder.fullPath)
                let model = LibraryViewModel(initializeServices: false)
                model.library = Library(books: [book], folders: [folder])

                model.removeFolderAndEverything(folder)

                let heading = movesToTrash
                    ? "This item could not be moved to the Trash and remains in the library:"
                    : "This item could not be deleted and remains in the library:"
                XCTAssertTrue(model.showError)
                XCTAssertEqual(model.errorMessage, heading + "\nLoose Pages: " + deletionRefusal(of: book))
                XCTAssertEqual(model.library.books.map(\.id), [book.id], "the book stays")
                XCTAssertEqual(model.library.folders.map(\.id), [folder.id], "so does its folder")
            }
        }
    }

    /// A folder can hold what no row names: a book that Remove from Library
    /// left there, or a file from Finder. The question counts none of it, so
    /// it goes to the Trash even where books are deleted for good. A folder
    /// that holds only empty folders, and what Finder keeps of their looks,
    /// just goes, and one that isn't on the disk is no failure (B253).
    func testDeleteEverythingMovesWhatNoRowNamesToTheTrash() throws {
        try withRemovalPreferences(confirmsFirst: true, movesToTrash: false) {
            for (isThere, holdsSomething) in [(true, true), (true, false), (false, false)] {
                let folder = BookFolder(name: "Shelf-\(UUID().uuidString)")
                let place = TextMouthPaths.libraryDir.appendingPathComponent(folder.fullPath, isDirectory: true)
                addTeardownBlock { try? FileManager.default.removeItem(at: place) }
                if isThere {
                    try FileManager.default.createDirectory(
                        at: place.appendingPathComponent("Inner/Innermost"), withIntermediateDirectories: true
                    )
                    for folder in ["", "Inner"] {
                        try Data("Finder's".utf8).write(to: place.appendingPathComponent(folder).appendingPathComponent(".DS_Store"))
                    }
                }
                if holdsSomething { try Data("The listener's own".utf8).write(to: place.appendingPathComponent("Notes.txt")) }
                let model = LibraryViewModel(initializeServices: false)
                model.library = Library(folders: [folder])
                var trashed: [String] = []

                // This Trash moves nothing, so what it is given is still there.
                model.removeFolderAndEverything(folder) { trashed.append($0.lastPathComponent) }

                XCTAssertEqual(trashed, holdsSomething ? [folder.name] : [])
                XCTAssertEqual(FileManager.default.fileExists(atPath: place.path), holdsSomething)
                XCTAssertFalse(model.showError, model.errorMessage ?? "")
                XCTAssertTrue(model.library.folders.isEmpty)
            }
        }
    }

    /// While books move between folders, as a sync moves them, the folder may
    /// be taking in packages whose rows still name another one. Delete
    /// Everything waits, rather than delete books its question never counted.
    func testDeleteEverythingIsRefusedWhileBooksMoveBetweenFolders() throws {
        try withRemovalPreferences(confirmsFirst: true, movesToTrash: false) {
            let folder = BookFolder(name: "Shelf-\(UUID().uuidString)")
            let book = unpackagedBook("Loose Pages", in: folder.fullPath)
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library(books: [book], folders: [folder])
            let hold = try StorageBoundary.shared.holdWork(for: .movingBooksBetweenFolders)
            defer { hold.release() }

            model.removeFolderAndEverything(folder)

            XCTAssertEqual(model.errorMessage, StorageBusyError(reason: .movingBooksBetweenFolders).localizedDescription)
            XCTAssertEqual(model.library.books.map(\.id), [book.id])
            XCTAssertEqual(model.library.folders.map(\.id), [folder.id])
        }
    }

    // MARK: - Remove & Delete

    /// A question offering the Trash cannot authorize permanent deletion
    /// once the preference changes. No package is needed for this refusal.
    func testTrashAnswerCannotDeletePermanently() {
        withRemovalPreferences(confirmsFirst: true, movesToTrash: false) {
            let book = unpackagedBook("Edition")
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library(books: [book])
            model.readerCloser = { _ in XCTFail("Closed the book before checking the Trash preference") }
            model.confirmRemoval(of: [book], mode: .moveToTrash, syncWhenAsked: false, syncIsOn: { false }) { _ in
                XCTFail("Reported a deleted download")
            }
            XCTAssertEqual(model.errorMessage, RemovalText.libraryChanged)
            XCTAssertEqual(model.library.books, [book])
        }
    }

    /// Replace Existing carries the ID and date added and can even have
    /// the same checksum. No answer about the old package applies to it.
    func testEarlierRemovalCannotTakeAReplacementPackage() async {
        var original = unpackagedBook("Dispatch")
        original.tmbDirectoryName = "First.tmb"
        var replacement = original
        replacement.tmbDirectoryName = "Second.tmb"
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [replacement])
        model.readerCloser = { _ in XCTFail("Closed the replacement") }
        model.unsavedEditsReview = { ids in
            XCTAssertTrue(ids.isEmpty)
            return nil
        }

        let ready = await model.readyForRemoval([original])
        XCTAssertTrue(ready)
        let result = model.removeBooksAndDeleteReturningOutcome([original]) { _ in XCTFail("Deleted the replacement") }
        XCTAssertTrue(result.failureMessage?.contains(RemovalText.libraryChanged) == true)
        XCTAssertEqual(model.library.books, [replacement])
    }

    /// A feed download uses its own shelf. Deleting a batch of downloads
    /// by sync must not index every book's package once per episode.
    func testDownloadRemovalSkipsLibraryPackageLookup() {
        var book = unpackagedBook("Volume")
        book.tmbDirectoryName = "Volume.tmb"
        var download = unpackagedBook("Dispatch")
        download.feedLink = FeedBookLink(feedID: UUID(), itemID: "dispatch")
        let library = Library(books: [book, book.withID(UUID())])
        XCTAssertNil(RemovalPackages(library, removing: [download]).key(book))
        XCTAssertTrue(RemovalPackages(library, removing: [book, download]).wasShared(book))
    }

    /// Move to Library keeps the ID. An earlier offer to delete a download cannot authorize removing
    /// the library book, even if the confirmation was still open in another window.
    func testRemovingADownloadCannotRemoveTheBookItBecame() {
        let book = unpackagedBook("Dispatch")
        var download = book
        download.feedLink = FeedBookLink(feedID: UUID(), itemID: "dispatch")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        let outcome = model.removeBooksAndDeleteReturningOutcome([download]) { _ in XCTFail("Deleted the library book") }
        XCTAssertTrue(outcome.failureMessage?.contains(RemovalText.libraryChanged) == true)
        XCTAssertEqual(model.library.books, [book])
    }

    /// An out-of-date offer to delete a download must not ask to discard the library book's edits.
    func testStaleDownloadDoesNotReviewTheNewBooksEdits() async {
        let book = unpackagedBook("Dispatch")
        var download = book
        download.feedLink = FeedBookLink(feedID: UUID(), itemID: "dispatch")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        model.unsavedEditsReview = { ids in
            guard ids.contains(book.id) else { return nil }
            return { XCTFail("Asked to discard the library book's edits"); return false }
        }
        let ready = await model.readyForRemoval([download])
        XCTAssertTrue(ready, "The removal itself explains why the book stayed")
    }

    /// A move while Remove waits changes the package to check as well as the package to delete.
    func testRemovalChecksOwnershipOfThePackageAtItsCurrentPath() {
        var owner = unpackagedBook("Atlas")
        owner.tmbDirectoryName = "Atlas.tmb"
        var sharing = unpackagedBook("Second entry")
        sharing.filePath = owner.filePath
        sharing.tmbDirectoryName = owner.tmbDirectoryName
        var earlier = sharing
        earlier.folderPath = "Before"
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [owner, sharing])
        var closed: [UUID] = []
        model.readerCloser = { closed.append($0) }
        model.playingBookID = { sharing.id }
        XCTAssertEqual(
            model.deletionMessage("Remove?", deleting: [earlier]),
            "Remove? The reading position and bookmarks of “Second entry” will be deleted. "
                + "The files will stay because another book in your library uses them. “Second entry” stops playing and closes."
        )
        let outcome = model.removeBooksAndDeleteReturningOutcome([earlier]) { _ in XCTFail("Deleted the shared package") }
        XCTAssertTrue(outcome.succeeded, outcome.message ?? "")
        XCTAssertTrue(outcome.message?.contains(RemovalText.filesAreShared) == true, "The report says that the files stayed")
        XCTAssertEqual(closed, [sharing.id])
        XCTAssertEqual(model.library.books.map(\.id), [owner.id])
    }

    /// Remove & Delete reports what it did in the words of the mode in
    /// force, and raises no alert of its own.
    func testRemoveAndDeleteReportsTheModesCompletion() {
        for movesToTrash in [true, false] {
            withRemovalPreferences(confirmsFirst: true, movesToTrash: movesToTrash) {
                let books = [unpackagedBook("Atlas"), unpackagedBook("Bestiary")]
                let model = LibraryViewModel(initializeServices: false)
                model.library = Library(books: books)
                var deleted: [UUID] = []

                let outcome = model.removeBooksAndDeleteReturningOutcome(books) { deleted.append($0.id) }

                XCTAssertEqual(
                    outcome,
                    .success(movesToTrash ? "Moved 2 books to the Trash." : "Deleted 2 books permanently.")
                )
                XCTAssertEqual(deleted, books.map(\.id))
                XCTAssertTrue(model.library.books.isEmpty)
                XCTAssertFalse(model.showError)
            }
        }
    }

    /// When some books stay, the report says what was removed and then which
    /// books stayed and why. The plain form, which the library's Remove &
    /// Delete uses, shows the same words through the library's alert.
    func testRemoveAndDeleteReportsTheBooksThatStayed() {
        withRemovalPreferences(confirmsFirst: true, movesToTrash: true) {
            let removable = unpackagedBook("Kept Out")
            let stuck = unpackagedBook("Stuck")
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library(books: [removable, stuck])
            let refusingStuck: (Book) throws -> Void = { book in
                if book.id == stuck.id { throw DeletionRefused() }
            }

            let outcome = model.removeBooksAndDeleteReturningOutcome([removable, stuck], deletePackage: refusingStuck)

            let stayed = "This book could not be moved to the Trash and remains in the library:\n"
                + "Stuck: The volume is read-only."
            XCTAssertEqual(outcome, .failure("Moved “Kept Out” to the Trash.\n\n" + stayed))
            XCTAssertEqual(model.library.books.map(\.id), [stuck.id])
            XCTAssertFalse(model.showError)

            model.performRemoveBooks([stuck], deleteTMB: true, deletePackage: refusingStuck)

            XCTAssertTrue(model.showError)
            XCTAssertEqual(model.errorMessage, stayed)
        }
    }

    /// With the Trash preference off, Remove & Delete deletes a real package
    /// permanently through the library's Trash-aware deletion path, and says
    /// so. (With it on, that path would use the real Trash, so it is not
    /// driven; the wording tests cover what it says.)
    func testRemoveAndDeleteDeletesARealPackagePermanentlyWhenTrashIsOff() throws {
        try withRemovalPreferences(confirmsFirst: true, movesToTrash: false) {
            let book = try makePackagedBook("Ephemeral Notes")
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library(books: [book])

            let outcome = model.removeBooksAndDeleteReturningOutcome([book])

            XCTAssertEqual(outcome, .success("Deleted “Ephemeral Notes” permanently."))
            XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
            XCTAssertTrue(model.library.books.isEmpty)
        }
    }

    /// When two files become one while the prompt is open, only the
    /// final book could come back with it. Ask again before losing places.
    func testSeparateBooksCannotSilentlyBecomeOneTrashItem() throws {
        let first = try makePackagedBook("Instructions")
        let second = try makePackagedBook("Corrections")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [first, second])
        let asked = model.removalSharing([first, second])
        XCTAssertTrue(asked.local.isEmpty)
        model.library = Library(books: [first, first.withID(second.id)])
        XCTAssertFalse(asked.stillHolds(for: [first, second], in: model))
    }

    /// The ordinary sync warning would promise to delete every selection
    /// everywhere. Only the separately packaged book sends a receipt.
    func testMixedRemovalNamesOnlyTheBookThatSyncDeletes() throws {
        let owner = try makePackagedBook("Letters")
        let shared = owner.withID(UUID())
        let separate = try makePackagedBook("Agenda")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [owner, shared, separate])
        let message = model.deletionMessage("Remove?", deleting: [shared, separate], syncIsOn: true)
        XCTAssertTrue(message.contains("Only this device removes “Letters”. Sync may bring it back."))
        XCTAssertTrue(message.contains("Sync also removes “Agenda” from your other devices."))
        XCTAssertFalse(message.contains("what you remove here is also deleted"))
    }

    /// A link can be the package itself, or a folder above it. In either
    /// direction a removal must leave the real directory to the survivor.
    func testRemovingTheRealPackageKeepsItForAnAlias() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let folder = BookFolder(name: "Recordings-\(UUID())")
        let book = try makePackagedBook("Concert", folderPath: folder.fullPath)
        let directory = book.tmbDirectory.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let link = directory.appendingPathComponent("Other.tmb")
        let alias = TextMouthPaths.libraryDir.appendingPathComponent("Alias-\(UUID())")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: book.tmbDirectory)
        defer { try? FileManager.default.removeItem(at: link) }
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
        defer { try? FileManager.default.removeItem(at: alias) }
        let model = LibraryViewModel(initializeServices: false)
        for place in [link, alias.appendingPathComponent(book.tmbDirectoryName)] {
            var survivor = book.withID(UUID())
            survivor.folderPath = place.deletingLastPathComponent().lastPathComponent
            survivor.tmbDirectoryName = place.lastPathComponent
            survivor.filePath = place.appendingPathComponent("book.txt").path
            model.library = Library(books: [book.withID(UUID()), survivor])
            let going = try XCTUnwrap(model.library.books.first)
            XCTAssertTrue(model.allFilesStay(removing: [going]))
            let result = model.removeBooksAndDeleteReturningOutcome([going]) { _ in XCTFail("Took the real package") }
            XCTAssertTrue(result.succeeded)
            XCTAssertEqual(model.library.books.map(\.id), [survivor.id])
            XCTAssertTrue(FileManager.default.fileExists(atPath: survivor.filePath))
        }
        // A folder sweep must not undo the book-level protection.
        model.library.folders = [folder]
        model.removeFolderAndEverything(folder) { _ in XCTFail("Trashed the alias target") }
        XCTAssertTrue(model.showError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))

        // A newer app's unreadable row can be the only remaining owner.
        // The folder walk compares names and cannot see through its link.
        let kept = UnreadableLibraryRow(json: .object([
            "folderPath": .string(alias.lastPathComponent),
            "tmbDirectoryName": .string(book.tmbDirectoryName)
        ]))
        model.library = Library(books: [book], folders: [folder], unreadableRows: [kept])
        model.removeFolderAndEverything(folder) { _ in XCTFail("Trashed an unreadable row's files") }
        XCTAssertNil(model.bookByID(book.id))
        XCTAssertEqual(model.library.folders.map(\.id), [folder.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
    }

    /// Older or damaged rows can name directories the current UI won't
    /// create. Their files still need protection, even inside a package.
    func testLegacySpellingAndNestedPackageProtectTheContainingDirectory() throws {
        let book = try makePackagedBook("Draft")
        for (folder, name) in [("", book.tmbDirectoryName + "/"), (book.tmbDirectoryName, "Inside.tmb")] {
            var survivor = book.withID(UUID())
            survivor.folderPath = folder
            survivor.tmbDirectoryName = name
            survivor.filePath = survivor.tmbDirectory.appendingPathComponent("book.txt").path
            try FileManager.default.createDirectory(at: survivor.tmbDirectory, withIntermediateDirectories: true)
            let model = LibraryViewModel(initializeServices: false)
            let going = book.withID(UUID())
            model.library = Library(books: [going, survivor])
            XCTAssertTrue(model.allFilesStay(removing: [going]))
            let outcome = model.removeBooksAndDeleteReturningOutcome([going]) { _ in XCTFail("Deleted a live package") }
            XCTAssertTrue(outcome.succeeded)
            XCTAssertEqual(model.library.books.map(\.id), [survivor.id])
        }
    }

    /// Two rows can name one package, where the launch's repair couldn't
    /// separate them. Deleting either book took the other's only file with
    /// it (B253), and then neither could be deleted at all (B322). The book
    /// goes, by hand or by sync, and the files stay until the last of the
    /// two goes, as with a folder's Delete Everything. The question and the
    /// report say so. Two books with no package share nothing.
    func testTheLastBookOfASharedPackageTakesItsFiles() throws {
        try withRemovalPreferences(confirmsFirst: true, movesToTrash: false) {
            let folder = BookFolder(name: "Shelf-\(UUID().uuidString)")
            let place = TextMouthPaths.libraryDir.appendingPathComponent(folder.fullPath, isDirectory: true)
            addTeardownBlock { try? FileManager.default.removeItem(at: place) }
            let owner = try makePackagedBook("Atlas", folderPath: folder.fullPath)
            var sharer = Book(title: "Atlas, Volume 2", format: .txt, filePath: owner.filePath, md5Hash: "another", folderPath: folder.fullPath)
            sharer.tmbDirectoryName = owner.tmbDirectoryName
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library(books: [owner, sharer], folders: [folder])
            let reason = "Another book in your library uses the same files, so they were not deleted."

            let question = RemovalChoiceWording(books: [sharer], movesToTrash: true, filesStay: model.allFilesStay(removing: [sharer]))
            XCTAssertFalse(question.offersDeletion, "Move to Trash would move nothing")
            XCTAssertEqual(question.message(syncIsOn: false), "“Atlas, Volume 2” will be removed from the library.")
            XCTAssertFalse(model.allFilesStay(removing: [owner, sharer]), "The last of them takes the files")

            for fromSync in [false, true] {
                let going = sharer.withID(UUID())
                model.library = Library(books: [owner, going], folders: [folder])
                XCTAssertEqual(
                    model.removeBooksAndDeleteReturningOutcome([going], fromSync: fromSync),
                    .success("Removed “Atlas, Volume 2” from the library. " + reason)
                )
                XCTAssertEqual(model.library.books.map(\.id), [owner.id])
                XCTAssertTrue(FileManager.default.fileExists(atPath: owner.filePath), "the only file of both is gone")
                XCTAssertEqual(try BookInfo.load(from: owner.tmbDirectory).metadata.bookID, owner.id)
            }

            model.library = Library(books: [owner, sharer.withID(UUID())], folders: [folder])
            model.removeFolderAndEverything(folder)
            XCTAssertNil(model.errorMessage)
            XCTAssertEqual(model.library.books, [])
            XCTAssertEqual(model.library.folders, [])
            XCTAssertFalse(FileManager.default.fileExists(atPath: owner.filePath), "nobody has the files that stayed")

            model.library = Library(books: [unpackagedBook("Loose"), unpackagedBook("Leaves")])
            XCTAssertTrue(RemovalPackages(model.library).sharedKeys.isEmpty)
        }
    }

    /// Of several books that stay in a shared package, the one added first
    /// gets its record, wherever its row is, and of two added within one
    /// second the one with the lower ID: a relaunch and other devices know
    /// no more of the date. The sync gives the package's pointer to the
    /// same one, on every device (B328).
    func testTheBookAddedFirstTakesASharedPackagesRecord() throws {
        let going = try makePackagedBook("Atlas")
        let ids = [UUID(), UUID()].sorted { $0.uuidString < $1.uuidString }
        /// A book that uses the same package, added `seconds` after 1970.
        func sharer(_ id: UUID, addedAt seconds: TimeInterval) -> Book {
            var book = going.withID(id)
            book.dateAdded = Date(timeIntervalSince1970: seconds)
            return book
        }
        for (dates, heir) in [([2_000, 1_000], ids[0]), ([2_000.1, 2_000.9], ids[0]), ([1_000, 2_000], ids[1])] as [([TimeInterval], UUID)] {
            let model = LibraryViewModel(initializeServices: false)
            let rows = [sharer(ids[1], addedAt: dates[0]), sharer(ids[0], addedAt: dates[1])]
            // The last removal gave the record to one of them.
            try going.saveBookInfoThrowing()
            model.library = Library(books: [going] + rows)
            XCTAssertTrue(model.removeBooksAndDeleteReturningOutcome([going]) { _ in XCTFail("Took the files of both") }.succeeded)
            XCTAssertEqual(try BookInfo.load(from: going.tmbDirectory).metadata.bookID, heir)
        }
    }

    // MARK: - Duplicate Finder

    /// With "Confirm before removing a book" on, the Duplicate Finder asks
    /// first, in the words of the deleting mode, and removes nothing until
    /// the user confirms; with it off, it removes at once.
    func testDuplicateFinderAsksFirstWhenThePreferenceIsOn() throws {
        let books = [unpackagedBook("Atlas"), unpackagedBook("Atlas, Second Copy")]

        XCTAssertEqual(
            DuplicateRemoval.firstStep(
                removing: books,
                preferences: RemovalPreferences(confirmsFirst: true, movesToTrash: true)
            ),
            .confirm(RemovalWording(.moveToTrash, books: books))
        )
        let permanent = DuplicateRemoval.firstStep(
            removing: books,
            preferences: RemovalPreferences(confirmsFirst: true, movesToTrash: false)
        )
        guard case .confirm(let wording) = permanent else {
            return XCTFail("Expected a confirmation, got \(permanent)")
        }
        XCTAssertEqual(wording.confirmationTitle, "Delete 2 Books Permanently?")
        XCTAssertEqual(wording.buttonTitle, "Delete 2 Books Permanently")
        XCTAssertEqual(
            DuplicateRemoval.firstStep(
                removing: books,
                preferences: RemovalPreferences(confirmsFirst: false, movesToTrash: true)
            ),
            .removeNow
        )
    }

    /// The Duplicate Finder removes through the library's Trash-aware path:
    /// with the Trash preference off, a real package is deleted permanently
    /// and the outcome says so, in place, with no library alert. Books that
    /// are no longer in the library are skipped.
    func testDuplicateFinderRemovesThroughTheTrashAwarePath() throws {
        try withRemovalPreferences(confirmsFirst: true, movesToTrash: false) {
            let book = try makePackagedBook("Twice Imported")
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library(books: [book])

            XCTAssertEqual(DuplicateRemoval.remove([UUID()], from: model), .success(nil))
            let outcome = DuplicateRemoval.remove([book.id], from: model)

            XCTAssertEqual(outcome, .success("Deleted “Twice Imported” permanently."))
            XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
            XCTAssertTrue(model.library.books.isEmpty)
            XCTAssertFalse(model.showError)
        }
    }

    /// Confirming only the second copy cannot replace the first copy's
    /// place, merge its bookmarks or leave a dead Reading List entry.
    func testDuplicateRemovalLeavesTheOtherCopysPlacesAlone() throws {
        try withRemovalPreferences(confirmsFirst: true, movesToTrash: false) {
            var kept = try makePackagedBook("Edition")
            var removed = try makePackagedBook("Edition")
            removed.md5Hash = kept.md5Hash
            kept.readingPosition = ReadingPosition(characterOffset: 2)
            kept.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 4)]
            removed.readingPosition = ReadingPosition(characterOffset: 8)
            removed.bookmarks = [Bookmark(number: 2, chapterIndex: 0, characterOffset: 9)]
            try kept.saveBookInfoThrowing()
            try removed.saveBookInfoThrowing()
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library(books: [kept, removed], readingList: ReadingList(bookIDs: [removed.id, kept.id]))
            let groups = DuplicateFinderEngine.findDuplicates(books: model.booksForDuplicateScan, filters: [.md5Hash], isbnCache: [:])
            let selected = DuplicateRemoval.stillShown([removed.id], in: groups)
            XCTAssertTrue(DuplicateRemoval.remove(selected, from: model).succeeded)
            XCTAssertEqual(model.library.books.map(\.id), [kept.id])
            XCTAssertEqual(model.library.readingList.bookIDs, [kept.id])
            XCTAssertEqual(model.bookByID(kept.id)?.readingPosition?.characterOffset, 2)
            XCTAssertEqual(model.bookByID(kept.id)?.bookmarks, kept.bookmarks)
            XCTAssertTrue(FileManager.default.fileExists(atPath: kept.bookFileURL.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: removed.tmbDirectory.path))
        }
    }

    /// The finder's whole path, as the Mac's sheet and the iPhone's drive
    /// it: a scan, every copy selected, the question, its Cancel, and the
    /// removal. Nothing goes before the answer, the question knows that no
    /// copy stays, and what was done is said by the screen.
    func testTheFinderAsksBeforeEveryCopyGoes() throws {
        try withRemovalPreferences(confirmsFirst: true, movesToTrash: false) {
            let copies = try identicalBooks(2, titled: "Edition")
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: copies)
            var said: [String] = []
            let finder = DuplicateFinderModel(library: library) { said.append($0) }

            let heard = scan(with: finder)
            XCTAssertEqual(heard.announcements.map(\.message), ["1 duplicate group found"])
            finder.selectedForRemoval = Set(copies.map(\.id))
            finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
            let pending = try XCTUnwrap(finder.pendingRemoval)
            XCTAssertEqual(pending.emptied.map(\.matchKey), ["Edition"])
            XCTAssertEqual(pending.wording.count, 2)

            finder.dropPendingRemoval()
            XCTAssertNil(finder.pendingRemoval)
            XCTAssertEqual(library.library.books.count, 2, "nothing goes before the answer")
            XCTAssertEqual(finder.selectedForRemoval, Set(copies.map(\.id)), "a Cancel keeps the selection")

            finder.confirm(pending)
            XCTAssertEqual(said, ["Deleted 2 books permanently."])
            XCTAssertEqual(finder.removalOutcome, .success("Deleted 2 books permanently."))
            XCTAssertTrue(library.library.books.isEmpty)
            XCTAssertTrue(finder.hasScanned)
            XCTAssertTrue(finder.scanResults.isEmpty)
            XCTAssertTrue(finder.selectedForRemoval.isEmpty)
        }
    }

    /// Another device can remove a copy while the finder is open. The next
    /// scan no longer lists the pair, and the copy that is left, the last,
    /// isn't selected any more where no row shows it.
    func testAScanForgetsALastCopySelectedOnAnOlderList() throws {
        let copies = try identicalBooks(2, titled: "Edition")
        let gone = try XCTUnwrap(copies.first)
        let last = try XCTUnwrap(copies.last)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: copies + [unpackagedBook("Another")])
        let finder = DuplicateFinderModel(library: library)
        scan(with: finder)
        finder.selectedForRemoval = [last.id]
        library.library.removeBook(id: gone.id)
        XCTAssertEqual(finder.selectedBooks.map(\.id), [last.id], "until a scan, the selection is as it was")

        scan(with: finder)
        XCTAssertTrue(finder.selectedForRemoval.isEmpty)
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        XCTAssertNil(finder.pendingRemoval, "nothing is left to ask about")
        XCTAssertEqual(library.library.books.count, 2)
    }

    /// A sync can also take the copy that was to stay while the question is
    /// open, and the answer was given for another list then: the last copy
    /// stays, with its files, and the listener hears why.
    func testTheLastCopyStaysWhenTheOtherGoesDuringTheQuestion() throws {
        let copies = try identicalBooks(2, titled: "Edition")
        let gone = try XCTUnwrap(copies.first)
        let last = try XCTUnwrap(copies.last)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: copies)
        var said: [String] = []
        let finder = DuplicateFinderModel(library: library) { said.append($0) }
        scan(with: finder)
        finder.selectedForRemoval = [last.id]
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        let pending = try XCTUnwrap(finder.pendingRemoval)
        XCTAssertTrue(pending.emptied.isEmpty, "the question names no group left empty")

        library.library.removeBook(id: gone.id)
        finder.confirm(pending)

        XCTAssertEqual(library.library.books.map(\.id), [last.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: last.tmbDirectory.path), "its files stay")
        XCTAssertEqual(said, ["The library changed. Check your selection and try again."])
        XCTAssertEqual(finder.removalOutcome?.succeeded, false)
        XCTAssertTrue(finder.selectedForRemoval.isEmpty, "no row lists it any more")
    }

    /// With no question asked, the list is all that the listener went by. It
    /// still shows a copy that a sync took since the scan, so the last copy
    /// doesn't go for it. Every copy selected in the list still goes.
    func testTheLastCopyStaysWithNoQuestionAskedUnlessTheListenerSelectedAll() throws {
        for selectsAll in [false, true] {
            let copies = try identicalBooks(2, titled: "Edition")
            let gone = try XCTUnwrap(copies.first)
            let last = try XCTUnwrap(copies.last)
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: copies)
            var said: [String] = []
            let finder = DuplicateFinderModel(library: library) { said.append($0) }
            scan(with: finder)
            finder.selectedForRemoval = selectsAll ? [gone.id, last.id] : [last.id]
            library.library.removeBook(id: gone.id)

            withRemovalPreferences(confirmsFirst: false, movesToTrash: false) {
                finder.requestRemoval(preferences: library.removalPreferences)
            }

            XCTAssertNil(finder.pendingRemoval, "nothing is asked")
            XCTAssertEqual(library.library.books.map(\.id), selectsAll ? [] : [last.id])
            XCTAssertEqual(FileManager.default.fileExists(atPath: last.tmbDirectory.path), !selectsAll)
            XCTAssertEqual(said, [
                selectsAll ? "Deleted “Edition” permanently." : "The library changed. Check your selection and try again.",
            ])
        }
    }

    /// With confirmation off, a title alone can't justify deleting the only file. A third, intact copy is enough.
    func testATitleMatchWithAMissingPackageDoesNotCostTheOnlyFile() throws {
        try withRemovalPreferences(confirmsFirst: false, movesToTrash: false) {
            let copies = try identicalBooks(3, titled: "Edition")
            let selected = try XCTUnwrap(copies.first), other = try XCTUnwrap(copies.last)
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: copies)
            let finder = DuplicateFinderModel(library: library, sayOutcome: { _ in })
            finder.setFilter(.md5Hash, isOn: false)
            finder.setFilter(.title, isOn: true)
            scan(with: finder)
            try FileManager.default.removeItem(at: other.tmbDirectory)
            finder.selectedForRemoval = Set(copies.dropLast().map(\.id))
            finder.requestRemoval(preferences: library.removalPreferences)

            XCTAssertEqual(finder.removalOutcome?.succeeded, false)
            XCTAssertEqual(library.library.books, copies)
            XCTAssertTrue(FileManager.default.fileExists(atPath: selected.filePath))

            finder.selectedForRemoval = [selected.id]
            finder.requestRemoval(preferences: library.removalPreferences)
            XCTAssertEqual(finder.removalOutcome?.succeeded, true)
            XCTAssertEqual(library.library.books.map(\.id), copies.dropFirst().map(\.id))
        }
    }

    /// A sync can also put another edition in the copy that was to stay,
    /// whose row keeps its ID (B127). The copy selected is then the only one
    /// of its edition, so it stays, with a question open or with none asked.
    /// The new scan no longer lists the pair.
    func testTheLastCopyStaysWhenTheOtherBecomesAnotherEdition() throws {
        for confirmsFirst in [true, false] {
            let copies = try identicalBooks(2, titled: "Edition")
            var other = try XCTUnwrap(copies.first)
            let selected = try XCTUnwrap(copies.last)
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: copies)
            var said: [String] = []
            let finder = DuplicateFinderModel(library: library) { said.append($0) }
            scan(with: finder)
            finder.selectedForRemoval = [selected.id]
            let preferences = RemovalPreferences(confirmsFirst: confirmsFirst, movesToTrash: false)
            if confirmsFirst { finder.requestRemoval(preferences: preferences) }

            other.md5Hash = "another edition"
            library.library = Library(books: [other, selected])
            if confirmsFirst {
                finder.confirm(try XCTUnwrap(finder.pendingRemoval))
            } else {
                finder.requestRemoval(preferences: preferences)
            }

            XCTAssertEqual(library.library.books.map(\.id), copies.map(\.id))
            XCTAssertTrue(FileManager.default.fileExists(atPath: selected.tmbDirectory.path), "its files stay")
            XCTAssertEqual(said, ["The library changed. Check your selection and try again."])
            XCTAssertTrue(finder.scanResults.isEmpty)
            XCTAssertTrue(finder.selectedForRemoval.isEmpty)
        }
    }

    /// A scan by ISBN reads files first, so it can end while the question
    /// about the list before it is open. A book that the new scan lists in no
    /// group is no copy of anything, and stays.
    func testABookStaysThatANewScanNoLongerLists() throws {
        let copies = try identicalBooks(2, titled: "Edition")
        var other = try XCTUnwrap(copies.first)
        let selected = try XCTUnwrap(copies.last)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: copies)
        var said: [String] = []
        let finder = DuplicateFinderModel(library: library) { said.append($0) }
        scan(with: finder)
        finder.selectedForRemoval = [selected.id]
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)

        other.md5Hash = "another edition"
        library.library = Library(books: [other, selected])
        scan(with: finder)
        XCTAssertTrue(finder.scanResults.isEmpty)
        finder.confirm(try XCTUnwrap(finder.pendingRemoval))

        XCTAssertEqual(library.library.books.map(\.id), copies.map(\.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: selected.tmbDirectory.path), "its files stay")
        XCTAssertEqual(said, ["The library changed. Check your selection and try again."])
    }

    /// The question says that the other devices lose the books too only while
    /// sync is on, so an answer to it stands only for the sync it named.
    func testNothingGoesOnceSyncChangedDuringTheQuestion() throws {
        for wasOn in [false, true] {
            let copies = try identicalBooks(2, titled: "Edition")
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: copies)
            var said: [String] = []
            var syncIsOn = wasOn
            let finder = DuplicateFinderModel(library: library, sayOutcome: { said.append($0) }, syncIsOn: { syncIsOn })
            scan(with: finder)
            finder.selectedForRemoval = [try XCTUnwrap(copies.last).id]
            finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
            let pending = try XCTUnwrap(finder.pendingRemoval)
            XCTAssertEqual(pending.question.contains("deleted on your other devices"), wasOn, pending.question)

            syncIsOn.toggle()
            finder.confirm(pending)

            XCTAssertEqual(library.library.books.map(\.id), copies.map(\.id))
            XCTAssertEqual(said, ["The library changed. Check your selection and try again."])
            XCTAssertEqual(finder.selectedForRemoval.count, 1, "the selection stays, to be asked about again")
        }
    }

    /// The Mac's finder can outlive a change in Settings. An answer to
    /// Move to Trash must never delete the selected package permanently.
    func testTheFinderKeepsTheCopyIfTheTrashIsTurnedOff() throws {
        keepDeletionsOutOfTheTrash()
        let copies = try identicalBooks(2, titled: "Edition")
        let checked = try XCTUnwrap(copies.last)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: copies)
        let finder = DuplicateFinderModel(library: library, sayOutcome: { _ in })
        scan(with: finder)
        finder.selectedForRemoval = [checked.id]
        finder.requestRemoval(preferences: RemovalPreferences(confirmsFirst: true, movesToTrash: true))

        finder.confirm(try XCTUnwrap(finder.pendingRemoval))

        XCTAssertEqual(finder.removalOutcome, .failure(RemovalText.libraryChanged))
        XCTAssertEqual(library.library.books, copies)
        XCTAssertTrue(FileManager.default.fileExists(atPath: checked.filePath))
    }

    /// The answer is still only for this device while the editor asks about
    /// saving. Turning sync on there must not take copies on other devices.
    func testTheFinderChecksSyncAgainAfterReviewingEdits() async throws {
        keepDeletionsOutOfTheTrash()
        let copies = try identicalBooks(2, titled: "Edition")
        let checked = try XCTUnwrap(copies.last)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: copies)
        var sync = false
        var said: [String] = []
        let finder = DuplicateFinderModel(library: library, sayOutcome: { said.append($0) }, syncIsOn: { sync })
        _ = await recordingAnnouncementsWhileAwaiting {
            finder.performScan()
            let finished = await eventually(timeout: 10) { !finder.isScanning }
            XCTAssertTrue(finished)
        }
        finder.selectedForRemoval = [checked.id]
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        let question = try XCTUnwrap(finder.pendingRemoval)
        library.unsavedEditsReview = { _ in
            { sync = true; return true }
        }

        finder.confirm(question)

        let finished = await eventually(timeout: 10) { finder.removalOutcome != nil }
        XCTAssertTrue(finished)
        XCTAssertTrue(sync)
        XCTAssertEqual(said, [RemovalText.libraryChanged])
        XCTAssertEqual(library.library.books, copies)
        XCTAssertTrue(FileManager.default.fileExists(atPath: checked.filePath))
    }

    /// On the iPhone, which closes the readers of the books it deletes, the
    /// question says last that a book checked stops playing (B192), and
    /// nothing of the copy that stays.
    func testTheFindersQuestionSaysThatACheckedBookStopsPlaying() throws {
        let copies = try identicalBooks(2, titled: "Edition")
        let checked = try XCTUnwrap(copies.first)
        let staying = try XCTUnwrap(copies.last)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: copies)
        let finder = DuplicateFinderModel(library: library)
        scan(with: finder)
        finder.selectedForRemoval = [checked.id]
        /// The question while the book `playing` plays.
        func question(playing: UUID?) throws -> String {
            library.playingBookID = { playing }
            finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
            return try XCTUnwrap(finder.pendingRemoval).question
        }

        let silent = try question(playing: nil)
        XCTAssertEqual(try question(playing: staying.id), silent)
        XCTAssertEqual(try question(playing: checked.id), "\(silent) “Edition” stops playing and closes.")
    }

    /// Find Duplicate Books stops the conversion of a book's audio before
    /// the book goes (FU81).
    func testTheFinderStopsAConversionBeforeItsBookGoes() async throws {
        let copies = try identicalBooks(2, titled: "Edition")
        let checked = try XCTUnwrap(copies.last)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: copies)
        let finder = DuplicateFinderModel(library: library, sayOutcome: { _ in })
        var wasListed: Bool?
        await startConversionUntilCancelled(of: checked, in: library) { wasListed = library.bookByID(checked.id) != nil }
        defer { _ = library.oggConversion.cancel(checked.id) }

        // Scan while the conversion is pending. The synchronous scan helper
        // would block the main actor task that completes the comparison.
        _ = await recordingAnnouncementsWhileAwaiting {
            finder.performScan()
            let finished = await eventually(timeout: 10) { !finder.isScanning }
            XCTAssertTrue(finished, "the scan never ended")
        }
        XCTAssertTrue(library.oggConversion.isConverting(checked.id))
        finder.selectedForRemoval = [checked.id]
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        let question = try XCTUnwrap(finder.pendingRemoval)
        XCTAssertTrue(question.question.hasSuffix(" The conversion of its audio stops."), question.question)
        // The book goes a moment later, in the mode that is in force then.
        keepDeletionsOutOfTheTrash()
        finder.confirm(question)

        let isGone = await eventually(timeout: 10) { library.bookByID(checked.id) == nil }
        XCTAssertTrue(isGone, finder.removalOutcome?.message ?? "nothing was said")
        XCTAssertEqual(wasListed, true, "The book went before its conversion had ended")
    }

    /// The Mac says what a removal did, or why it did nothing, a moment after
    /// the answer. Said at once, the closing question cuts it off (REV11 F6).
    func testTheOutcomeIsSaidOnceTheQuestionHasClosed() throws {
        let copies = try identicalBooks(2, titled: "Edition")
        let checked = try XCTUnwrap(copies.last)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: copies)
        let finder = DuplicateFinderModel(library: library)
        scan(with: finder)
        finder.selectedForRemoval = [checked.id]
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        let pending = try XCTUnwrap(finder.pendingRemoval)
        library.library.removeBook(id: try XCTUnwrap(copies.first).id)

        // Keep the same recorder until the answer arrives. Changing it
        // retires the answer so another test cannot hear it (B319).
        var said: [String] = []
        let previous = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in said.append(announcement.message) }
        defer { VoiceOverAnnouncer.poster = previous }

        finder.confirm(pending)
        XCTAssertEqual(said, [], "Closing the question would cut off this answer")
        XCTAssertTrue(waitUntil(timeout: 5) { !said.isEmpty }, "the reason was never said")
        XCTAssertEqual(said, [RemovalText.libraryChanged])
        XCTAssertEqual(finder.removalOutcome?.message, RemovalText.libraryChanged)
        XCTAssertEqual(library.library.books.map(\.id), [checked.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: checked.bookFileURL.path))
    }

    /// A book that couldn't be deleted keeps its check, to be tried again,
    /// as long as the new scan still lists it. Other criteria start over:
    /// what they match hasn't been looked at.
    func testABookThatStayedKeepsItsCheckUntilTheCriteriaChange() throws {
        try withRemovalPreferences(confirmsFirst: true, movesToTrash: false) {
            var books = try identicalBooks(2, titled: "Edition")
            var stuck = unpackagedBook("Edition")
            stuck.md5Hash = try XCTUnwrap(books.first).md5Hash
            try FileManager.default.copyItem(at: try XCTUnwrap(books.first).bookFileURL, to: stuck.bookFileURL)
            let stuckFile = stuck.bookFileURL
            addTeardownBlock { try? FileManager.default.removeItem(at: stuckFile) }
            books.append(stuck)
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: books)
            var said: [String] = []
            let finder = DuplicateFinderModel(library: library) { said.append($0) }
            let removable = try XCTUnwrap(books.first)
            scan(with: finder)
            finder.selectedForRemoval = [removable.id, stuck.id]

            finder.requestRemoval(preferences: RemovalPreferences(confirmsFirst: false, movesToTrash: false))

            XCTAssertEqual(library.library.books.map(\.id), books.dropFirst().map(\.id))
            XCTAssertEqual(finder.selectedForRemoval, [stuck.id])
            XCTAssertEqual(finder.scanResults.count, 1)
            XCTAssertEqual(finder.removalOutcome?.succeeded, false)
            XCTAssertEqual(said, [finder.removalOutcome?.message].compactMap { $0 })
            XCTAssertTrue(said.first?.contains("Edition: " + deletionRefusal(of: stuck)) ?? false, "\(said)")

            finder.setFilter(.title, isOn: true)
            XCTAssertEqual(finder.activeFilters, [.md5Hash, .title])
            XCTAssertFalse(finder.hasScanned)
            XCTAssertTrue(finder.scanResults.isEmpty)
            XCTAssertTrue(finder.selectedForRemoval.isEmpty)
            finder.setFilter(.title, isOn: false)
            finder.setFilter(.md5Hash, isOn: false)
            XCTAssertFalse(finder.canScan, "nothing to scan by")
        }
    }

    // MARK: - The Files Themselves (B254)

    /// A row can hold the checksum of a file that its book no longer has, from a sync or a reload of an older version.
    /// Identical File then listed the book beside one that has that file, and removing that one, the only copy, was
    /// offered as removing a duplicate. The files are compared now, and the wrong row gets its own file's checksum.
    func testTwoFilesWithOneChecksumInTheirRowsAreNoCopies() throws {
        let books = try identicalBooks(2, titled: "Edition")
        let wrong = try XCTUnwrap(books.first), right = try XCTUnwrap(books.last)
        try Data("Another edition altogether".utf8).write(to: wrong.bookFileURL)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: books)
        let finder = DuplicateFinderModel(library: library)

        XCTAssertEqual(scan(with: finder).announcements.map(\.message), ["No duplicates found with the selected criteria"])

        XCTAssertTrue(finder.scanResults.isEmpty)
        XCTAssertEqual(library.bookByID(right.id)?.md5Hash, right.md5Hash)
        XCTAssertEqual(library.bookByID(wrong.id)?.md5Hash, try FileImportService.md5Hash(of: wrong.bookFileURL))
    }

    /// A row that gets its own checksum in the scan can turn out to be a copy of another book, which the same scan lists.
    func testACopyHiddenByAWrongChecksumIsFoundInTheSameScan() throws {
        var books = try identicalBooks(3, titled: "Edition")
        for book in books.dropFirst() { try Data("Another edition altogether".utf8).write(to: book.bookFileURL) }
        // The last row has its own file's checksum, the middle one the first's.
        var last = try XCTUnwrap(books.popLast())
        last.md5Hash = try FileImportService.md5Hash(of: last.bookFileURL)
        books.append(last)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: books)
        let finder = DuplicateFinderModel(library: library)

        XCTAssertEqual(scan(with: finder).announcements.map(\.message), ["1 duplicate group found"])

        XCTAssertEqual(finder.scanResults.map { Set($0.books.map(\.id)) }, [Set(books.dropFirst().map(\.id))])
    }

    /// The copy that was to stay gets another file after the scan, with nothing in its row to show it, as an update that a
    /// quit cut short leaves it. The copy selected is the last of its file, and stays.
    func testTheLastCopyStaysWhenTheOthersFileChangedOnTheDisk() throws {
        try withRemovalPreferences(confirmsFirst: true, movesToTrash: false) {
            let copies = try identicalBooks(2, titled: "Edition")
            let other = try XCTUnwrap(copies.first), selected = try XCTUnwrap(copies.last)
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: copies)
            var said: [String] = []
            let finder = DuplicateFinderModel(library: library) { said.append($0) }
            scan(with: finder)
            finder.selectedForRemoval = [selected.id]
            finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)

            try Data("Another edition altogether".utf8).write(to: other.bookFileURL)
            finder.confirm(try XCTUnwrap(finder.pendingRemoval))

            XCTAssertEqual(library.library.books.map(\.id), copies.map(\.id))
            XCTAssertTrue(FileManager.default.fileExists(atPath: selected.bookFileURL.path), "its file stays")
            XCTAssertEqual(said, ["The library changed. Check your selection and try again."])
            XCTAssertTrue(finder.scanResults.isEmpty, "the list still shows them as copies")
        }
    }

    /// Comparing long audiobooks takes a while. After a second the scan button stops it, and VoiceOver says what is going
    /// on. A stopped scan finds nothing, and the next one starts over.
    func testALongComparisonIsSaidAndCanBeStopped() throws {
        let books = try identicalBooks(2, titled: "Edition")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: books)
        /// Reads until it is told to stop, for twenty seconds at most.
        let finder = DuplicateFinderModel(library: library, readFiles: { _, check in
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline {
                try check()
                Thread.sleep(forTimeInterval: 0.01)
            }
            return .unreadable
        })
        XCTAssertEqual(DuplicateFinderWording.scanButtonTitle(finder), "Scan for Duplicates")

        let heard = try recordingAnnouncements {
            finder.pressScanButton()
            XCTAssertTrue(finder.isScanning)
            // The books of an older list, whatever is selected there, don't go by it now.
            finder.selectedForRemoval = Set(books.map(\.id))
            XCTAssertFalse(finder.canRemove)
            finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
            XCTAssertNil(finder.pendingRemoval)
            finder.pressScanButton()
            XCTAssertTrue(finder.isScanning, "a second press at once stopped the scan")
            XCTAssertTrue(waitUntil(timeout: 10) { finder.canStopComparing }, "the comparison was never told of")
            XCTAssertEqual(DuplicateFinderWording.scanButtonTitle(finder), "Stop Comparing")
            // VoiceOver can still stop a long scan, but cannot change its criteria.
            try withHostedControls(DuplicateFinderView(libraryViewModel: library, finder: finder)) { controls in
                for filter in DuplicateFilter.allCases {
                    XCTAssertEqual(controls.first { $0.label == filter.title }?.element.isEnabled, false, filter.title)
                }
                XCTAssertEqual(controls.first { $0.label == "Stop Comparing" }?.element.isEnabled, true)
            }
            finder.pressScanButton()
        }

        XCTAssertEqual(
            heard.announcements.map(\.message), ["Comparing files...", "Comparing stopped. Nothing was changed."]
        )
        XCTAssertFalse(finder.isScanning)
        XCTAssertFalse(finder.hasScanned)
        XCTAssertTrue(finder.canScan)
    }

    /// With no criterion, Scan stays present and dimmed. Once the scan
    /// finishes the removal button does the same until a book is checked.
    func testDuplicateButtonsStayInReachWhileDimmed() throws {
        let books = try identicalBooks(2, titled: "Index")
        let first = try XCTUnwrap(books.first)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: books)
        let finder = DuplicateFinderModel(library: library)
        finder.setFilter(.md5Hash, isOn: false)
        let sheet = DuplicateFinderView(libraryViewModel: library, finder: finder)
        let mode = RemovalPreferences(ConfigService.shared.config).deletionMode
        let empty = RemovalWording(mode, count: 0).selectionAccessibilityLabel
        let selected = RemovalWording(mode, count: 1).selectionAccessibilityLabel
        withHostedView(sheet, until: { !self.clientCheckboxes(in: $0).isEmpty }) { view in
            /// A missing button is distinct from a disabled one.
            @MainActor
            func enabled(_ name: String) -> Bool? {
                accessibleControls(in: view).first { $0.role == .button && $0.label == name }?.element.isEnabled
            }
            XCTAssertEqual(enabled("Scan for Duplicates"), false)
            for filter in DuplicateFilter.allCases {
                XCTAssertEqual(clientCheckboxes(in: view).first { $0.label == filter.title }?.isEnabled, true, filter.title)
            }
            finder.setFilter(.title, isOn: true)
            scan(with: finder)
            XCTAssertTrue(waitUntil { enabled(empty) == false })
            XCTAssertEqual(enabled("Scan for Duplicates"), true)
            finder.selectedForRemoval = [first.id]
            XCTAssertTrue(waitUntil { enabled(selected) == true })
        }
    }

    /// VoiceOver hears each removal button say exactly what it does: the
    /// Duplicate Finder's and the library edit bar's, as an accessibility
    /// client finds them; the labels are covered by the wording tests too.
    func testRemovalButtonLabelsReachAccessibility() throws {
        let buttons = VStack {
            DuplicateRemovalButton(wording: RemovalWording(.moveToTrash, count: 2), action: {})
            EditModeBar(
                selectedCount: 2,
                totalCount: 5,
                removalPreferences: RemovalPreferences(confirmsFirst: false, movesToTrash: false),
                onSelectAll: {},
                onDeselectAll: {},
                onMove: {},
                onRemove: {}
            )
        }

        try withHostedControls(buttons) { controls in
            let labels = controls.filter { $0.role == .button }.map(\.label)
            XCTAssertTrue(labels.contains("Move 2 selected books to the Trash"), "\(labels)")
            XCTAssertTrue(labels.contains("Delete 2 books permanently"), "\(labels)")
        }
    }

    // MARK: - Menu Bar

    /// The menu bar the running app draws titles its Remove command by the
    /// removal preferences, and retitles it when they change. Skipped when
    /// this run's menu bar has no Library menu with that command.
    func testMenuBarRemoveCommandFollowsThePreferences() throws {
        let combinations = [true, false].flatMap { confirmsFirst in
            [true, false].map { RemovalPreferences(confirmsFirst: confirmsFirst, movesToTrash: $0) }
        }
        let possibleTitles = Set(combinations.map { LibraryRemoveCommandWording.menuBarTitle(preferences: $0) })

        /// The Remove command's title in the Library menu, read afresh each
        /// time, after asking the menu to bring its items up to date as it
        /// does before it opens.
        func removeCommandTitle() -> String? {
            guard let libraryMenu = NSApp.mainMenu?.items.first(where: { $0.title == "Library" })?.submenu else {
                return nil
            }
            libraryMenu.delegate?.menuNeedsUpdate?(libraryMenu)
            return libraryMenu.items.first { possibleTitles.contains($0.title) }?.title
        }
        guard removeCommandTitle() != nil else {
            throw XCTSkip("This run's menu bar has no Library menu with a Remove command")
        }

        for preferences in combinations {
            withRemovalPreferences(confirmsFirst: preferences.confirmsFirst, movesToTrash: preferences.movesToTrash) {
                let expected = LibraryRemoveCommandWording.menuBarTitle(preferences: preferences)
                XCTAssertTrue(
                    waitUntil(timeout: 3) { removeCommandTitle() == expected },
                    "Expected “\(expected)”; the menu shows “\(removeCommandTitle() ?? "nothing")”"
                )
            }
        }
    }

    // MARK: - Fixtures

    /// Runs `body` with the two removal preferences set as given, then puts
    /// back the values it found.
    private func withRemovalPreferences(
        confirmsFirst: Bool,
        movesToTrash: Bool,
        _ body: () throws -> Void
    ) rethrows {
        let service = ConfigService.shared
        let previous = RemovalPreferences(service.config)
        service.config.confirmBeforeDelete = confirmsFirst
        service.config.moveToTrashInsteadOfDeleting = movesToTrash
        defer {
            service.config.confirmBeforeDelete = previous.confirmsFirst
            service.config.moveToTrashInsteadOfDeleting = previous.movesToTrash
        }
        try body()
    }

    /// A book with no package name, which the deletion guard refuses before
    /// anything on disk is touched.
    private func unpackagedBook(_ title: String, in folderPath: String = "") -> Book {
        Book(
            title: title,
            format: .txt,
            filePath: "/tmp/\(UUID().uuidString).txt",
            md5Hash: UUID().uuidString,
            folderPath: folderPath,
            tmbDirectoryName: ""
        )
    }

    /// `count` managed books named `title` whose files are one and the same,
    /// which the finder's Identical File criterion groups.
    private func identicalBooks(_ count: Int, titled title: String) throws -> [Book] {
        try (0..<count).map { _ in
            var book = try makePackagedBook(title)
            book.md5Hash = try FileImportService.md5Hash(of: book.bookFileURL)
            return book
        }
    }

    /// Scans with `finder` until it has compared the files, and returns what
    /// was said.
    @discardableResult
    private func scan(with finder: DuplicateFinderModel) -> AnnouncementRecorder {
        recordingAnnouncements {
            finder.performScan()
            XCTAssertTrue(waitUntil(timeout: 10) { !finder.isScanning }, "the scan never ended")
        }
    }

    /// The reason the deletion guard gives for refusing `book`.
    private func deletionRefusal(of book: Book) -> String {
        do {
            _ = try FileImportService.managedPackageURLForDeletion(book)
        } catch {
            return error.localizedDescription
        }
        XCTFail("The deletion guard accepted \(book.title), which has no package name")
        return ""
    }
}

/// A deletion failure with a fixed reason, so messages compare word for word.
private struct DeletionRefused: LocalizedError {
    var errorDescription: String? { "The volume is read-only." }
}
