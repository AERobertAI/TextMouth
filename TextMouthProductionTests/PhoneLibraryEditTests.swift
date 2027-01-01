import XCTest
import TextMouthBase
@testable import TextMouth
@testable import TextMouthParsers

/// Exercise the iPhone's actual list and command inputs on both platforms.
@MainActor
final class PhoneLibraryEditTests: XCTestCase {
    /// An edit that couldn't be saved points to the banner once and
    /// promises Retry only if at least one of the buttons is present.
    func testFailedEditsPointToTheLibraryOnThePhone() {
        let row = PersistenceBannerRow(subsystem: .libraryIndex, text: "Not saved.", canRetry: false)
        let retry = PersistenceBannerRow(subsystem: .bookRecord, text: "Try again.", canRetry: true)
        XCTAssertEqual(PersistenceBannerRow.announcement(for: [row], isPhone: true),
                       "Not saved. Details are at the top of the Library.")
        XCTAssertEqual(PersistenceBannerRow.announcement(for: [row, retry], isPhone: true),
                       "Not saved. Try again. Retry is at the top of the Library.")
        #if os(iOS)
        XCTAssertEqual(retry.announcement, "Try again. Retry is at the top of the Library.")
        #else
        XCTAssertEqual(retry.announcement, "Try again. Retry is at the top of the Library window.")
        #endif
    }

    /// A folder can disappear after the rename sheet opens. The phone
    /// explains that without sending the user to another window.
    func testRenamingAFolderThatDisappeared() async throws {
        let library = PhoneLibraryFixture.model(books: [])
        let result = await library.renameFolderReturningOutcome(BookFolder(name: "Travel"), to: "Trips")
        let message = try XCTUnwrap(result.failureMessage)
        #if os(iOS)
        XCTAssertTrue(message.contains("This folder is no longer in the library."))
        XCTAssertFalse(message.contains("window"))
        #else
        XCTAssertTrue(message.contains("in another window."))
        #endif
        XCTAssertTrue(library.library.folders.isEmpty)
    }

    /// Only a book can start checked. Taps select and deselect, and the
    /// first escape consumes Edit Mode without clearing a folder's search.
    func testEntryTapsAndEscape() throws {
        let folder = BookFolder(name: "Travel")
        let book = PhoneLibraryFixture.book("Venice", in: folder.fullPath)
        let library = PhoneLibraryFixture.model(books: [book], folders: [folder])
        let location = LibraryLocation(category: .folders, folderPath: folder.fullPath)
        let rows = PhoneLibraryFixture.rows(of: library, at: location)
        rows.search(for: "Ven")
        XCTAssertFalse(rows.toggleCheck(book.id))
        rows.toggleEditing(selecting: folder.id)
        XCTAssertNil(rows.editBar)
        rows.toggleEditing(selecting: book.id)
        XCTAssertEqual(rows.editBar?.count, "Edit mode, 1 of 1 book selected")
        XCTAssertEqual(rows.editBar?.counted("Book Actions"), "Book Actions, 1 of 1 selected")
        XCTAssertTrue(rows.toggleCheck(book.id))
        XCTAssertEqual(rows.editSelection, [])
        XCTAssertTrue(rows.toggleCheck(book.id))
        XCTAssertEqual(rows.editSelection, [book.id])
        XCTAssertTrue(rows.endEditing())
        XCTAssertNil(rows.editBar)
        XCTAssertEqual(rows.searchText, "Ven")
        XCTAssertEqual(rows.location, location)
        XCTAssertFalse(rows.endEditing())
    }

    /// A sort refresh keeps checks. Narrowing search drops hidden books for
    /// good, and changing view clears even a book the new view also lists.
    func testSelectAllSortSearchAndViewChanges() throws {
        let a = PhoneLibraryFixture.book("Almanac")
        let b = PhoneLibraryFixture.book("Venice")
        let folder = BookFolder(name: "Travel")
        let library = PhoneLibraryFixture.model(books: [b, a], folders: [folder])
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.toggleEditing()
        let bar = try XCTUnwrap(rows.editBar)
        XCTAssertEqual(bar.count, "Edit mode, 0 of 2 books selected")
        XCTAssertEqual(bar.selectAllLabel, "Select all 2 books")
        XCTAssertEqual(bar.moveHint, "No books are selected.")
        rows.selectAll(bar)
        XCTAssertEqual(rows.editBar?.selected.map(\.id), [a.id, b.id])
        library.library.folderSortSettings[""] = FolderSortSetting(sortField: .title, sortAscending: false)
        rows.show(rows.location)
        XCTAssertEqual(rows.editBar?.selected.map(\.id), [b.id, a.id])
        XCTAssertEqual(rows.editBar?.selectAllLabel, "Deselect all books")
        rows.selectAll(try XCTUnwrap(rows.editBar))
        XCTAssertEqual(rows.editSelection, [])
        rows.selectAll(bar)
        rows.search(for: "Venice")
        rows.search(for: "")
        XCTAssertEqual(rows.editSelection, [b.id])
        rows.show(LibraryLocation(category: .allItems, folderPath: ""))
        XCTAssertEqual(rows.editSelection, [])
        rows.search(for: "no such book")
        XCTAssertEqual(rows.editBar?.listedBooks, [])
        XCTAssertEqual(rows.editBar?.deselects, false)
    }

    /// A reading list with books selected in reverse order still acts in
    /// list order. Its empty selection suggests Remove, except in search.
    func testReadingListUsesTheDisplayedOrderAndMembership() throws {
        let a = PhoneLibraryFixture.book("Atlas")
        let b = PhoneLibraryFixture.book("Venice")
        let c = PhoneLibraryFixture.book("Songs")
        let library = PhoneLibraryFixture.model(books: [a, b, c], readingList: [b.id, a.id])
        let rows = PhoneLibraryFixture.rows(of: library, at: LibraryLocation(category: .readingList, folderPath: ""))
        XCTAssertNil(rows.editBar)
        rows.toggleEditing()
        XCTAssertEqual(rows.editBar?.readingList.first?.kind, .remove)
        XCTAssertTrue(rows.toggleCheck(a.id))
        XCTAssertTrue(rows.toggleCheck(b.id))
        XCTAssertEqual(rows.editBar?.selected.map(\.id), [b.id, a.id])
        rows.search(for: "Halvorsen")
        rows.selectAll(try XCTUnwrap(rows.editBar))
        let commands = try XCTUnwrap(rows.editBar?.readingList)
        XCTAssertEqual(commands.map(\.kind), [.add, .remove])
        XCTAssertEqual(commands.map { $0.books.map(\.id) }, [[c.id], [a.id, b.id]])
        rows.selectAll(try XCTUnwrap(rows.editBar))
        XCTAssertEqual(rows.editBar?.readingList.first?.kind, .add)
    }
}

extension PhoneLibraryEditTests {
    /// Don't rely on the main queue having delivered a library publication
    /// by the time the listener answers a question. Don't substitute a new row.
    func testSyncDuringAQuestionInvalidatesTheSelection() throws {
        var a = PhoneLibraryFixture.book("Atlas")
        let b = PhoneLibraryFixture.book("Venice")
        let library = PhoneLibraryFixture.model(books: [a, b])
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.toggleEditing(selecting: a.id)
        XCTAssertEqual(rows.currentSelection(matching: [a])?.map(\.id), [a.id])
        let original = a
        a.folderPath = "Travel"
        library.library.books = [a, b]
        XCTAssertNil(rows.currentSelection(matching: [original]))
        XCTAssertEqual(rows.editSelection, [])
        library.library.books = [original, b]
        rows.rebuild()
        XCTAssertEqual(rows.editSelection, [])
        XCTAssertTrue(rows.toggleCheck(original.id))
        library.library.books = [b]
        XCTAssertNil(rows.currentSelection(matching: [original]))
        XCTAssertEqual(rows.editSelection, [])
        rows.toggleEditing(selecting: b.id)
        XCTAssertNil(rows.currentSelection(matching: [original]))
        var replaced = b
        replaced.md5Hash = "different"
        library.library.books = [replaced]
        XCTAssertNil(rows.currentSelection(matching: [b]))
        // A same-ID replacement before the menu opens also needs a new
        // check, even when every visible word stayed the same.
        XCTAssertEqual(rows.editSelection, [])
        XCTAssertNil(rows.currentSelection(matching: [replaced]))
        XCTAssertTrue(rows.toggleCheck(b.id))
        XCTAssertEqual(rows.currentSelection(matching: [replaced])?.first?.md5Hash, "different")
        rows.endEditing()
        XCTAssertNil(rows.currentSelection(matching: [replaced]))
    }

    /// A delayed Select All cannot include a new import or a replacement
    /// of a listed book. It can still check an unchanged row.
    func testSelectAllCannotCheckAnIncomingBook() throws {
        var a = PhoneLibraryFixture.book("Atlas")
        let b = PhoneLibraryFixture.book("Reports")
        let library = PhoneLibraryFixture.model(books: [a, b])
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.toggleEditing()
        let before = try XCTUnwrap(rows.editBar)
        a.md5Hash = "replacement"
        library.library.books = [a, b, PhoneLibraryFixture.book("New")]
        rows.rebuild()
        rows.selectAll(before)
        XCTAssertEqual(rows.editSelection, [b.id])
    }

    /// A single-row command has the same scope as a selection of that row.
    /// Even without a wait, a changed question must prevent the removal.
    func testOneRowChecksOnlyThatBookAndStillNeedsCurrentConsent() {
        let busy = PhoneLibraryFixture.book("Notes")
        let chosen = PhoneLibraryFixture.book("Reports")
        let books = [busy, chosen]
        let one = CollectionOfOne(chosen)
        let missing = LibraryCloudWording.notDownloaded(titles: [chosen.title])
        var checked: [UUID] = []
        /// Record the order as well as the reason for refusing the move.
        func cloud(_ id: UUID) -> BookCloudState? {
            checked.append(id)
            return .inCloud
        }
        XCTAssertEqual(PhoneLibraryEdit.fileRefusal(
            for: books.dropFirst(), moving: true, transcribing: busy.id, exporting: [], cloud: cloud
        ), missing)
        XCTAssertEqual(PhoneLibraryEdit.fileRefusal(
            for: one, moving: true, transcribing: busy.id, exporting: [], cloud: cloud
        ), missing)
        XCTAssertEqual(checked, [chosen.id, chosen.id])

        let library = PhoneLibraryFixture.model(books: books)
        var checks = 0
        library.whenReadyForRemoval(of: one, checking: {
            checks += 1
            return false
        }) { XCTFail("A stale request must never remove the row") }
        XCTAssertEqual(checks, 1)
    }

    /// One busy or unavailable book stops a file command before it touches
    /// any package. Reading-list membership doesn't depend on a download.
    func testFileCommandsWaitForDownloadsTranscriptionAndExport() {
        let book = PhoneLibraryFixture.audiobook("Atlas")
        let other = PhoneLibraryFixture.book("Venice")
        let books = [other, book]
        let progress = BookDownloadProgress(completedFiles: 0, totalFiles: 2, completedBytes: 0, totalBytes: 10)
        for moving in [false, true] {
            /// Only the second book is busy, to catch checking the first alone.
            func refusal(_ state: BookCloudState?, transcribing: UUID? = nil, exporting: Set<UUID> = []) -> String? {
                PhoneLibraryEdit.fileRefusal(for: books, moving: moving, transcribing: transcribing, exporting: exporting) {
                    $0 == book.id ? state : nil
                }
            }
            let missing = LibraryCloudWording.notDownloaded(titles: [book.title])
            XCTAssertEqual(refusal(.downloading(progress)), missing)
            for state in [BookCloudState.inCloud, .downloadFailed("offline"), .waitingForSync] {
                XCTAssertEqual(refusal(state), moving ? missing : nil)
            }
            XCTAssertNil(refusal(nil))
            XCTAssertNil(refusal(.local))
            XCTAssertNil(refusal(.downloaded, transcribing: UUID(), exporting: [UUID()]))
            XCTAssertEqual(refusal(nil, transcribing: book.id), TranscriptionError.busy(book.title).localizedDescription)
            XCTAssertEqual(refusal(nil, exporting: [book.id]), TextEncodingWording.exportingRefusal(bookTitle: book.title))
        }
    }

    /// The iPhone offers one action. On the Mac, only the button that
    /// deletes files closes the episode or cancels its conversion (FU93).
    func testMixedWarningNamesTheButtonThatStopsTheDownload() {
        var episode = PhoneLibraryFixture.audiobook("Discussion")
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "discussion")
        let books = [PhoneLibraryFixture.book("Venice"), episode]
        let library = PhoneLibraryFixture.model(books: books)
        library.openBookIDs = Set(books.map(\.id))
        library.playingBookID = { [id = episode.id] in id }
        let choice = RemovalChoiceWording(books: books, movesToTrash: true)
        /// Ask again after the playing episode starts waiting for conversion.
        func warning() -> String {
            library.deletionMessage(choice.title, deleting: books, downloadsWith: choice.deleteButtonTitle)
        }
        XCTAssertEqual(warning(), choice.title + " 1 open book closes. With Move to Trash, “Discussion” stops playing and closes.")

        library.oggConversion.enqueue(bookID: episode.id) { .cancelled }
        defer { _ = library.oggConversion.cancel(episode.id) }
        let effects = "1 open download closes; audio conversion stops for 1 download."
        XCTAssertEqual(warning(), choice.title + " 1 open book closes. With Move to Trash, " + effects)
        XCTAssertEqual(library.deletionMessage(choice.title, deleting: books), choice.title + " 1 open book closes; " + effects)
    }

    /// The download-only question never promises to remove a library book.
    /// A mixed question must explain both kinds and the scope of sync.
    func testDownloadAndOrdinaryRemovalQuestions() {
        var episode = PhoneLibraryFixture.audiobook("Discussion")
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "discussion")
        let book = PhoneLibraryFixture.book("Venice")
        let other = PhoneLibraryFixture.book("Atlas")
        let feed = PhoneLibraryRemoval(books: [episode], syncIsOn: true)
        XCTAssertEqual(feed.question.title, "Delete Download?")
        XCTAssertEqual(feed.buttonTitle, "Delete Download")
        XCTAssertEqual(PhoneRowWording.removalButton(for: episode), feed.buttonTitle)
        let library = PhoneLibraryFixture.model(books: [])
        XCTAssertEqual(PhoneLibraryAlert.removal(episode).message(syncIsOn: true, in: library), feed.message)
        XCTAssertEqual(feed.message, FeedDownloadRemovalWording(.deletePermanently, items: [episode]).confirmationMessage)
        let own = PhoneLibraryRemoval(books: [book, other], syncIsOn: false)
        XCTAssertEqual(own.question.title, "Remove 2 Books?")
        XCTAssertEqual(own.buttonTitle, "Remove")
        XCTAssertTrue(own.message.contains(RecentlyDeletedWording.warning(.month)), own.message)
        XCTAssertTrue(own.message.contains(PhoneRowWording.removalReach(syncIsOn: false)), own.message)
        let mixed = PhoneLibraryRemoval(books: [book, other, episode], syncIsOn: true)
        XCTAssertEqual(PhoneLibraryAlert.selection(mixed).title, "Remove 2 Books? Delete Download?")
        var another = PhoneLibraryFixture.audiobook("Debate")
        another.feedLink = FeedBookLink(feedID: UUID(), itemID: "debate")
        XCTAssertEqual(PhoneLibraryRemoval.mixedTitle(for: [episode, book, another]), "Remove Book? Delete 2 Downloads?")
        // The warning about open readers must keep the same two counts.
        let selection = [episode, book, another]
        let reading = PhoneLibraryFixture.model(books: selection)
        reading.openBookIDs = Set(selection.map(\.id))
        let warning = reading.deletionMessage(RemovalChoiceWording(books: selection, movesToTrash: false).title, deleting: selection)
        XCTAssertTrue(warning.hasSuffix("1 open book closes; 2 open downloads close."), warning)
        // The feed asks with its dictionary values. Removing the same downloads
        // from the library should name exactly the same readers that will close.
        let downloads = ["discussion": episode, "debate": another]
        let question = RemovalChoiceWording(books: [episode, another], movesToTrash: false).title
        let fromFeed = reading.deletionMessage(question, deleting: downloads.values)
        XCTAssertTrue(fromFeed.hasSuffix("2 open downloads close."), fromFeed)
        XCTAssertEqual(fromFeed, reading.deletionMessage(question, deleting: [episode, another]))
        // The download on another device stays, so only the books are said to go there.
        let reach = "Sync is on, so books you remove here are also deleted on your other devices."
        XCTAssertTrue(mixed.message.contains(reach), mixed.message)
        XCTAssertFalse(mixed.message.contains(PhoneRowWording.removalReach(syncIsOn: true)), mixed.message)
        let unsynced = PhoneLibraryRemoval(books: mixed.books, syncIsOn: false)
        XCTAssertTrue(unsynced.message.contains(PhoneRowWording.removalReach(syncIsOn: false)), unsynced.message)
        XCTAssertFalse(unsynced.message.contains("Sync is on"), unsynced.message)
        XCTAssertTrue(mixed.message.contains(feed.message), mixed.message)
        XCTAssertTrue(mixed.message.contains("2 books"), mixed.message)
        let bar = PhoneLibraryEdit(books: [episode], checked: [episode.id], inList: [], atReadingList: false)
        XCTAssertEqual(bar.removal.menuTitle, "Delete Download…")
        XCTAssertEqual(
            PhoneLibraryEdit.fileRefusal(for: [episode], moving: true, transcribing: nil, exporting: []) { _ in nil },
            LibraryTransitionWording.feedItemsLeft(titles: [episode.title])
        )
        XCTAssertNil(PhoneLibraryEdit.fileRefusal(for: mixed.books, moving: true, transcribing: episode.id, exporting: []) { _ in nil })
    }
}

extension PhoneLibraryEditTests {
    /// A changed Reading List must never increase the scope of Remove
    /// from Reading List. Only books still listed keep their checks.
    func testListCommandRechecksMembershipAndPrunesChecks() throws {
        let a = PhoneLibraryFixture.book("Atlas")
        let b = PhoneLibraryFixture.book("Venice")
        let library = PhoneLibraryFixture.model(books: [a, b], readingList: [a.id])
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.toggleEditing()
        rows.selectAll(try XCTUnwrap(rows.editBar))
        let removeOne = try XCTUnwrap(rows.editBar?.readingList.first { $0.kind == .remove })
        library.library.readingList = ReadingList(bookIDs: [a.id, b.id])
        XCTAssertFalse(rows.changeReadingList(removeOne) { _ in XCTFail("Removed more than the menu named") })
        rows.show(LibraryLocation(category: .readingList, folderPath: ""))
        rows.toggleEditing(selecting: a.id)
        XCTAssertTrue(rows.changeReadingList(removeOne) { command in
            XCTAssertEqual(command.books.map(\.id), [a.id])
            library.library.readingList = ReadingList(bookIDs: [b.id])
        })
        XCTAssertEqual(rows.editSelection, [])
        XCTAssertEqual(rows.listedBookIDs, [b.id])
        XCTAssertNotNil(library.bookByID(a.id))
    }

    /// A rollback keeps checks, a retry uses current rows, and a successful
    /// move clears checks even if All Items still shows those books.
    func testMoveRetryAndStaleSheet() async throws {
        let a = PhoneLibraryFixture.book("Atlas")
        let b = PhoneLibraryFixture.book("Venice")
        let library = PhoneLibraryFixture.model(
            books: [a, b], folders: [BookFolder(name: "Full"), BookFolder(name: "Travel")]
        )
        let rows = PhoneLibraryFixture.rows(of: library, at: LibraryLocation(category: .allItems, folderPath: ""))
        rows.toggleEditing()
        rows.selectAll(try XCTUnwrap(rows.editBar))
        let books = try XCTUnwrap(rows.editBar?.selected)
        var operations = PhoneFolderOperations.calling(library)
        operations.moveBooks = { current, destination in
            XCTAssertEqual(current.map(\.id), [a.id, b.id])
            return destination == "Full" ? .failure("No space") : .success(nil)
        }
        let checked = rows.checkingMoves(operations)
        let missing = await checked.moveBooks(books, "Gone")
        XCTAssertEqual(missing, .failure(MoveToLibraryError.folderMissing.localizedDescription))
        XCTAssertEqual(rows.editSelection, [a.id, b.id])
        let failed = await checked.moveBooks(books, "Full")
        XCTAssertEqual(failed, .failure("No space"))
        XCTAssertEqual(rows.editSelection, [a.id, b.id])
        let moved = await checked.moveBooks(books, "Travel")
        XCTAssertEqual(moved, .success("Done. Moved 2 books."))
        XCTAssertEqual(rows.editSelection, [])
        rows.selectAll(try XCTUnwrap(rows.editBar))
        library.library.books = [b]
        let refused = await checked.moveBooks(books, "Travel")
        XCTAssertEqual(refused, .failure(PhoneLibraryEditWording.changed))
        XCTAssertEqual(rows.editSelection, [b.id])
    }

    /// A call, a search and an imported book's reader all return to the
    /// same list. Recheck the survivors and refuse the interrupted alert.
    func testInterruptionKeepsChecksButCancelsConsent() throws {
        let a = PhoneLibraryFixture.book("Atlas")
        let b = PhoneLibraryFixture.book("Reports")
        let library = PhoneLibraryFixture.model(books: [a, b])
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.toggleEditing()
        rows.selectAll(try XCTUnwrap(rows.editBar))
        let request = rows.removalQuestion(for: [a, b], syncIsOn: false)
        rows.interruptEditing()
        XCTAssertEqual(rows.editSelection, [a.id, b.id])
        let result = rows.removeConfirmed(request, syncIsOn: false) { _ in
            XCTFail("Accepted a question from before the interruption")
            return .success(nil)
        }
        XCTAssertFalse(result.succeeded)
        rows.interruptEditing(from: [], to: [.librarySearch, .reader])
        library.library.books = [b, PhoneLibraryFixture.book("Import")]
        rows.interruptEditing(from: [.librarySearch, .reader], to: [])
        rows.rebuild()
        XCTAssertEqual(rows.editSelection, [b.id])
        rows.interruptEditing(from: [], to: [.folder(path: "Travel")])
        XCTAssertNil(rows.editSelection)
    }

    /// Two quick activations must not retry a failed deletion. Even a
    /// newly opened question for the same book has its own authorization.
    func testTotalFailureNeedsAnotherQuestion() {
        let book = PhoneLibraryFixture.book("Atlas")
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: [book]))
        rows.toggleEditing(selecting: book.id)
        let first = rows.removalQuestion(for: [book], syncIsOn: false)
        var attempts = 0
        /// Simulate a failure that leaves the entire selection intact.
        func answer(_ request: PhoneLibraryRemoval) {
            _ = rows.removeConfirmed(request, syncIsOn: false) { _ in
                attempts += 1
                return .failure("Busy")
            }
        }
        answer(first)
        answer(first)
        let next = rows.removalQuestion(for: [book], syncIsOn: false)
        answer(first)
        XCTAssertEqual(attempts, 1)
        answer(next)
        XCTAssertEqual(attempts, 2)
    }

    /// A partial removal reports exactly what the model returned and keeps
    /// the survivor checked. A change to sync or to the visible rows must
    /// block even the reader close, as must replaying an answered question.
    func testConfirmationReachAndPartialRemoval() throws {
        let a = PhoneLibraryFixture.book("Atlas")
        let b = PhoneLibraryFixture.book("Venice")
        let c = PhoneLibraryFixture.book("Songs")
        let library = PhoneLibraryFixture.model(books: [a, b, c])
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.toggleEditing(selecting: a.id)
        XCTAssertTrue(rows.toggleCheck(b.id))
        let first = rows.removalQuestion(for: [a, b], syncIsOn: false)
        // Asked before any conversion stops for the removal, and as often as need be: only the removal answers it.
        XCTAssertFalse(rows.stillAsks(first, syncIsOn: true))
        XCTAssertTrue(rows.stillAsks(first, syncIsOn: false))
        XCTAssertTrue(rows.stillAsks(first, syncIsOn: false))
        XCTAssertTrue(rows.toggleCheck(b.id))
        XCTAssertFalse(rows.stillAsks(first, syncIsOn: false), "The selection changed")
        XCTAssertTrue(rows.toggleCheck(b.id))
        let changed = rows.removeConfirmed(first, syncIsOn: true) { _ in
            XCTFail("Deleted after sync changed")
            return .success(nil)
        }
        XCTAssertFalse(changed.succeeded)
        XCTAssertFalse(rows.stillAsks(first, syncIsOn: false), "It was answered")
        let request = rows.removalQuestion(for: [a, b], syncIsOn: false)
        let report = OperationOutcome.failure("Deleted Atlas. Couldn't delete Venice.")
        let result = rows.removeConfirmed(request, syncIsOn: false) { current in
            XCTAssertEqual(current.map(\.id), [a.id, b.id])
            library.library.books = [b, c]
            return report
        }
        XCTAssertEqual(result, report)
        XCTAssertEqual(rows.editSelection, [b.id])
        let replay = rows.removeConfirmed(request, syncIsOn: false) { _ in
            XCTFail("Replayed a stale question")
            return .success(nil)
        }
        XCTAssertFalse(replay.succeeded)
        let retry = rows.removalQuestion(for: [b], syncIsOn: false)
        let done = rows.removeConfirmed(retry, syncIsOn: false) { _ in
            library.library.books = [c]
            return .success("Deleted Venice.")
        }
        XCTAssertTrue(done.succeeded)
        XCTAssertNil(rows.editBar)
        XCTAssertEqual(rows.listedBookIDs, [c.id])
    }
}

extension PhoneLibraryEditTests {
    /// A folder or feed can contain unchecked books. No single-row
    /// destructive shortcut may bypass the counted question.
    func testEditModeReservesDeletionForBookActions() {
        let folder = PhoneRowValue(
            id: .folder(UUID()), label: "Reports", title: "Reports", detail: nil,
            commands: PhoneLibraryOffer.folderCommands(offersDelete: true)
        )
        XCTAssertTrue(PhoneLibraryOffer.actions(on: folder, editing: false).contains { $0.action == .deleteFolder })
        XCTAssertEqual(PhoneLibraryOffer.actions(on: folder, editing: true), PhoneLibraryOffer.speakInfoCommands)
        for command in [PhoneLibraryOffer.Action.feed(.deleteFeed), .feedItem(.deleteDownload),
                        .feedItem(.deleteItem), .remove, .deleteFolder, .select] {
            XCTAssertFalse(command.availableWhileEditing)
        }
        XCTAssertTrue(PhoneLibraryOffer.Action.spokenInfoFromMenu(.full).availableWhileEditing)
    }

    /// The same commands drive the Actions rotor and the context menu. An
    /// edit check must not coexist with a destructive single-row shortcut.
    func testSelectAndTheCheckedRowsActions() throws {
        let book = PhoneLibraryFixture.book("Census")
        let commands = PhoneLibraryOffer.bookCommands(
            for: book, isInReadingList: false,
            moves: LibraryManualMoves(canMoveUp: true, canMoveDown: true),
            removal: RemovalPreferences(confirmsFirst: false, movesToTrash: false)
        )
        let row = PhoneRowValue(id: .book(book.id), label: book.title, title: book.title, detail: nil, commands: commands)
        let ordinary = PhoneLibraryOffer.actions(on: row, editing: false)
        XCTAssertEqual(ordinary.map(\.action), [
            .bookInfo, .select, .addToReadingList, .moveToFolder, .export, .setPassword,
            .moveUp, .moveDown, .remove, .spokenInfo(.brief), .spokenInfo(.full),
        ])
        XCTAssertEqual(ordinary.first { $0.action == .select }?.title, "Select")
        let bar = PhoneLibraryEdit(books: [book], checked: [book.id], inList: [], atReadingList: false)
        let editing = PhoneLibraryOffer.actions(on: row, editing: true, selectionCount: bar.count)
        XCTAssertEqual(editing.map(\.action), [.selectionCount, .bookInfo, .spokenInfo(.brief), .spokenInfo(.full)])
        XCTAssertEqual(editing.first?.title, "Edit mode, 1 of 1 book selected")
        XCTAssertTrue(bar.removal.preferences.confirmsFirst)
        XCTAssertEqual(bar.removal.preferences.deletionMode, .deletePermanently)
        let request = PhoneLibraryRemoval(books: bar.selected, syncIsOn: true)
        let alert = PhoneLibraryAlert.selection(request)
        XCTAssertEqual(alert.title, "Remove Book?")
        XCTAssertEqual(alert.message(syncIsOn: false, in: PhoneLibraryFixture.model(books: [book])), request.message)
        XCTAssertTrue(request.message.contains("Census"))
    }
}

extension PhoneLibraryEditTests {
    /// The phone queues one report after the menu settles, and says it
    /// again when VoiceOver's return to the Library cuts it off.
    func testMenuResultWaitsAndIsSaidAgainWhenCutOff() {
        let schedule = PhoneAnnouncer.schedule
        let results = VoiceOverAnnouncer.results
        defer {
            PhoneAnnouncer.schedule = schedule
            VoiceOverAnnouncer.results = results
        }
        var delays: [TimeInterval] = []
        PhoneAnnouncer.schedule = { delay, work in
            delays.append(delay)
            work()
        }
        var finish: (@MainActor (Bool) -> Void)?
        VoiceOverAnnouncer.results = AnnouncementResults(
            reports: { true }, playing: { false },
            wait: { _, done in finish = done; return true },
            settle: { $0() }
        )
        let reports = VoiceOverAnnouncer.collectingAnnouncements {
            PhoneLibraryEdit.announceResult("Report")
            finish?(false)
            finish?(true)
        }
        XCTAssertEqual(delays, [VoiceOverAnnouncer.afterSheetDelay])
        XCTAssertEqual(reports, Array(repeating: VoiceOverAnnouncement(message: "Report", priority: .low), count: 2))
    }

    /// VoiceOver is on nothing from a menu's closing until it lands, and its
    /// landing cuts off words already begun (B232). At times it lands a
    /// second time half a second later, and drops what waits to be said. So
    /// an answer waits until it stands still, over a playing book too, but
    /// not for ever where VoiceOver lands on nothing.
    func testAMenuResultWaitsUntilVoiceOverHasLanded() {
        let (schedule, results, place) = (PhoneAnnouncer.schedule, VoiceOverAnnouncer.results, VoiceOverAnnouncer.place)
        let lookLater = VoiceOverAnnouncer.lookLater
        defer {
            PhoneAnnouncer.schedule = schedule
            VoiceOverAnnouncer.lookLater = lookLater
            VoiceOverAnnouncer.results = results
            VoiceOverAnnouncer.place = place
        }
        let ways: [(name: String, say: () -> Void)] = [
            ("queued", { PhoneLibraryEdit.announceResult("Report") }),
            ("over a playing book", { PhoneAnnouncer.say("Report", after: VoiceOverAnnouncer.afterSheetDelay) }),
        ]
        let (button, heading) = (NSObject(), NSObject())
        for (name, say) in ways {
            // When VoiceOver lands, and when it goes on to a second element, in seconds after the menu closed.
            for (lands, goesOn, said) in [
                (0.3, TimeInterval.infinity, 0.6), (0.9, .infinity, 1.6), (0.9, 1.4, 2.1), (1.5, .infinity, 2.1), (.infinity, .infinity, 3.6),
            ] {
                var (time, waiting) = (0.0, [@MainActor () -> Void]())
                PhoneAnnouncer.schedule = { delay, work in
                    waiting.append {
                        time += delay
                        work()
                    }
                }
                // The first wait and the looks after it run on one clock.
                VoiceOverAnnouncer.lookLater = PhoneAnnouncer.schedule
                VoiceOverAnnouncer.place = {
                    time < lands ? .nowhere : .element(ObjectIdentifier(time < goesOn ? button : heading))
                }
                VoiceOverAnnouncer.results = AnnouncementResults(
                    reports: { true }, playing: { false }, wait: { _, done in done(true); return true }, settle: { $0() }
                )
                let reports = VoiceOverAnnouncer.collectingAnnouncements {
                    say()
                    // The last wait to end is the one that says it.
                    while !waiting.isEmpty { waiting.removeFirst()() }
                }
                XCTAssertEqual(reports.map(\.message), ["Report"], "\(name), landing after \(lands) and \(goesOn)")
                XCTAssertEqual(time, said, accuracy: 0.001, "\(name), landing after \(lands) and \(goesOn)")
            }
        }
    }

    /// Let the menu say the result after dismissal. Exercise refusals so
    /// neither command writes an index or starts a cloud download.
    func testBothListCommandsHandTheMenuTheirOwnReport() {
        let listed = PhoneLibraryFixture.book("Atlas")
        let other = PhoneLibraryFixture.book("Venice")
        let library = PhoneLibraryFixture.model(books: [listed, other], readingList: [listed.id])
        var reports: [String] = []
        library.addToReadingList([listed], announcingFrom: nil) { words, _ in reports.append(words) }
        library.removeFromReadingList([other], announcingFrom: nil) { words, _ in reports.append(words) }
        XCTAssertEqual(reports, [
            ReadingListWording.addRefusal(selected: [listed.title]),
            ReadingListWording.removeRefusal(selected: [other.title]),
        ])
    }
}

extension PhoneLibraryEditTests {
    /// An open episode goes with the books checked beside it, since its
    /// reader closes first (B184). Moving ordinary books leaves the download
    /// selected and reports it. A later conversion needs a fresh question.
    func testMixedMoveAndDownloadInUse() async throws {
        var episode = PhoneLibraryFixture.audiobook("Discussion")
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "discussion")
        let own = PhoneLibraryFixture.book("Atlas")
        let library = PhoneLibraryFixture.model(books: [own, episode], folders: [BookFolder(name: "Travel")], readingList: [episode.id, own.id])
        let jobs = TranscribedBooks()
        let rows = PhoneLibraryFixture.rows(
            of: library, at: LibraryLocation(category: .readingList, folderPath: ""), transcribedBooks: jobs
        )
        rows.toggleEditing()
        rows.selectAll(try XCTUnwrap(rows.editBar))
        let books = try XCTUnwrap(rows.editBar?.selected)
        XCTAssertEqual(books.map(\.id), [episode.id, own.id])
        XCTAssertEqual(rows.editBar?.moveLabel, "Move 1 book to folder")
        XCTAssertEqual(rows.editBar?.moveHint, LibraryTransitionWording.feedItemsLeft(titles: [episode.title]))
        library.openBookIDs = [episode.id, own.id]
        defer { library.openBookIDs = [] }
        let request = rows.removalQuestion(for: books, syncIsOn: false)
        var removed: [UUID] = []
        // A failure leaves the checks for the move below.
        let outcome = rows.removeConfirmed(request, syncIsOn: false) { chosen in
            removed = chosen.map(\.id)
            return .failure("stayed")
        }
        XCTAssertEqual(removed, books.map(\.id), outcome.failureMessage ?? "")
        jobs.setTranscribing(own.id)
        XCTAssertNotNil(rows.fileRefusal(for: books, moving: true))
        jobs.setTranscribing(nil)
        var operations = PhoneFolderOperations.calling(library)
        operations.moveBooks = { current, _ in
            .success(LibraryTransitionWording.feedItemsLeft(titles: current.filter(\.isFeedItem).map(\.title)))
        }
        let moved = await rows.checkingMoves(operations).moveBooks(books, "Travel")
        let left = try XCTUnwrap(LibraryTransitionWording.feedItemsLeft(titles: [episode.title]))
        XCTAssertEqual(moved, .success("Done. Moved 1 book. " + left))
        XCTAssertEqual(rows.editSelection, [episode.id])
        let download = episode
        episode.feedLink = nil
        library.library.books = [own, episode]
        XCTAssertNil(rows.currentSelection(matching: [download]))
    }
}

extension PhoneLibraryEditTests {
    /// Only a successful Forward push changes folders, ending Edit Mode
    /// and invalidating any outstanding removal just like opening a row.
    func testForwardClearsChecksAndConsentOnlyWhenItNavigates() throws {
        let folder = BookFolder(name: "Shelf")
        let book = PhoneLibraryFixture.book("Index")
        let library = PhoneLibraryFixture.model(books: [book], folders: [folder])
        let rows = PhoneLibraryFixture.rows(of: library)
        let history = PhoneFolderHistory()
        history.observeFolders(in: library)
        let stack: [PhoneRoute] = [.folder(path: folder.fullPath)]
        history.followStack(from: [], to: stack)
        history.followStack(from: stack, to: [])
        rows.toggleEditing(selecting: book.id)
        let question = rows.removalQuestion(for: [book], syncIsOn: false)
        XCTAssertNil(history.takeForward(UUID(), from: 0))
        XCTAssertEqual(rows.editSelection, [book.id])
        let route = try XCTUnwrap(history.takeForward(folder.id, from: 0))
        rows.interruptEditing(from: [], to: [route])
        XCTAssertNil(rows.editSelection)
        XCTAssertNil(rows.pendingRemovalID)
        XCTAssertFalse(rows.removeConfirmed(question, syncIsOn: false) { _ in
            XCTFail("A question survived Forward")
            return .success(nil)
        }.succeeded)
    }
}

extension PhoneLibraryEditTests {
    /// The move button, sheet and work label all count the same ordinary
    /// books. A new folder with the chosen path requires a fresh choice.
    func testMixedMoveRefusesReplacementFolderAndCountsOnlyMovableBooks() async {
        var episode = PhoneLibraryFixture.audiobook("Discussion")
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "discussion")
        let book = PhoneLibraryFixture.book("Atlas")
        let folder = BookFolder(name: "Shelf")
        let library = PhoneLibraryFixture.model(books: [book, episode], folders: [folder])
        var calls = 0
        var operations = PhoneFolderOperations.calling(library)
        operations.moveBooks = { _, _ in
            calls += 1
            return .success(nil)
        }
        let sheet = PhoneFolderSheetModel(
            task: .moveBooks([book, episode]), library: library, operations: operations,
            announce: { _ in }, announceAfterClosing: { _ in }
        )
        XCTAssertEqual(sheet.title, "Move \"Atlas\"")
        XCTAssertEqual(sheet.workLabel, "Moving 1 book...")
        let offered = sheet.destinationFolders
        library.library.folders = [BookFolder(name: folder.name)]
        sheet.chooseDestination(folder.fullPath, offeredIn: offered)
        let stale = await sheet.confirm()
        XCTAssertNil(stale)
        XCTAssertEqual(calls, 0)
        sheet.chooseDestination(folder.fullPath, offeredIn: sheet.destinationFolders)
        let fresh = await sheet.confirm()
        XCTAssertEqual(fresh, .movedBooks(ids: [book.id], path: folder.fullPath))
        XCTAssertEqual(calls, 1)
    }

    /// Even if the replacement has since been selected, an old Reading
    /// List command cannot be replayed against a different book.
    func testRecheckingAReplacementDoesNotAuthorizeAnOldMenu() throws {
        var book = PhoneLibraryFixture.book("Atlas")
        let library = PhoneLibraryFixture.model(books: [book])
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.toggleEditing(selecting: book.id)
        let stale = try XCTUnwrap(rows.editBar?.readingList.first { $0.kind == .add })
        book.md5Hash = "replacement"
        library.library.books = [book]
        rows.rebuild()
        rows.toggleEditing(selecting: book.id)
        XCTAssertFalse(rows.changeReadingList(stale) { _ in XCTFail("Applied a stale command") })
        let fresh = try XCTUnwrap(rows.editBar?.readingList.first { $0.kind == .add })
        XCTAssertTrue(rows.changeReadingList(fresh) { _ in })
    }
}

// MARK: - Recently Deleted on disk (FR103)

extension PhoneLibraryEditTests {
    /// A real package holding the book's text at `file`, nested unless a test asks otherwise, and a complete library row.
    private func removalFixture(
        current: Bool = false, file: String = "Text/book.txt", withTranscript: Bool = true
    ) throws -> (RecentlyDeleted, Book, BookFolder) {
        let root = try current ? makeCurrentDataDirectory("phone-removal") : makeSandboxDirectory("recently-deleted")
        let store = RecentlyDeleted(root: root)
        let folder = BookFolder(name: "Travel")
        var book = PhoneLibraryFixture.book("Venice", in: folder.name, percent: 28)
        // A launch reads this date from bookInfo.json, which keeps whole
        // seconds. Compare the full bookmark, including its stored date.
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 28, label: "Note",
                                   dateCreated: Date(timeIntervalSince1970: 1_700_000_000))]
        book.localWPM = 275
        book.tmbDirectoryName = "Venice.tmb"
        let package = book.packageDirectory(inDataDirectory: store.root)
        let source = package.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        book.filePath = source.path
        try Data("Edited text".utf8).write(to: source)
        if withTranscript {
            try Data("Transcript".utf8).write(to: package.appendingPathComponent("transcript.txt"))
        }
        return (store, book, folder)
    }

    /// The package and marker a launch finds after a duplicate question
    /// went unanswered, under the test's temporary library.
    private func unansweredFixture() throws -> (RecentlyDeleted, Book, BookFolder) {
        let (store, copy, folder) = try removalFixture(current: true, file: "book.txt")
        try copy.bookInfo(replacing: nil, contentIndex: nil).save(to: copy.tmbDirectory)
        try DuplicateQuestionMarker.write(into: copy.tmbDirectory)
        return (store, copy, folder)
    }

    /// The phone has no Finder Trash. A duplicate nobody agreed to discard
    /// must survive even the shortest retention setting, and Recover must
    /// restore the new package without changing the original row.
    func testRecoverUnansweredDuplicateAfterRelaunch() throws {
        let (store, copy, folder) = try unansweredFixture()
        let original = PhoneLibraryFixture.book(copy.title, in: folder.name)
        let host = PhoneLibraryFixture.model(books: [original], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        let later = Date().addingTimeInterval(2 * 86_400)
        let neverTrash: (URL) throws -> Void = { _ in XCTFail("An iPhone tried to use the Trash") }

        XCTAssertEqual(host.adoptOrphanedPackages(trashItem: neverTrash), 0)
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertTrue(DuplicateQuestionMarker.isHeld(by: copy.tmbDirectory))
        XCTAssertEqual(host.adoptOrphanedPackages(trashItem: neverTrash, now: later), 0)
        XCTAssertEqual(host.library.books, [original])
        XCTAssertEqual(host.errorTitle, "Recently Deleted")
        let message = try XCTUnwrap(host.errorMessage)
        XCTAssertTrue(message.contains("“Venice”"))
        XCTAssertTrue(message.contains("Recover"))
        XCTAssertFalse(message.contains("Trash"))

        let entry = try XCTUnwrap(store.entries().first)
        let record = try XCTUnwrap(entry.record)
        XCTAssertNil(record.deadline)
        XCTAssertEqual(record.book.id, copy.id)
        XCTAssertFalse(entry.pending)
        XCTAssertEqual(host.recoverBooks([entry]), ["Recovered “Venice” in Travel."])
        XCTAssertEqual(host.library.books.first, original)
        XCTAssertEqual(host.bookByID(copy.id)?.bookmarks, copy.bookmarks)
        XCTAssertFalse(DuplicateQuestionMarker.isHeld(by: copy.tmbDirectory))
        XCTAssertEqual(try Data(contentsOf: copy.bookFileURL), Data("Edited text".utf8))
        XCTAssertTrue(try store.entries().isEmpty)
    }

    /// A refusal before the rename must leave the marker and book in
    /// place for another launch, without falling back to the Trash.
    func testUnansweredDuplicateStaysWhenRecentlyDeletedIsBlocked() throws {
        let (store, copy, folder) = try unansweredFixture()
        let blocker = URL(fileURLWithPath: store.directory.path, isDirectory: false)
        try Data().write(to: blocker, options: .withoutOverwriting)
        let host = PhoneLibraryFixture.model(books: [], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        let later = Date().addingTimeInterval(2 * 86_400)
        XCTAssertEqual(host.adoptOrphanedPackages(trashItem: { _ in XCTFail("Used Trash") }, now: later), 0)
        XCTAssertTrue(host.library.books.isEmpty)
        XCTAssertEqual(host.errorTitle, "Recently Deleted")
        XCTAssertTrue(DuplicateQuestionMarker.isHeld(by: copy.tmbDirectory))
        XCTAssertEqual(try Data(contentsOf: copy.bookFileURL), Data("Edited text".utf8))
    }

    /// The launch shelves feed items before checking for duplicates.
    /// Leave a copy with an occupied ID in place until it can be recovered.
    func testUnansweredDuplicateWaitsForAShelvedOwner() throws {
        let (store, copy, folder) = try unansweredFixture()
        var episode = copy
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "discussion")
        let host = PhoneLibraryFixture.model(books: [])
        host.library = Library(folders: [folder], feedShelf: FeedShelf(rows: [episode]))
        host.recentlyDeleted = RecentlyDeletedBooks()
        let later = Date().addingTimeInterval(2 * 86_400)
        XCTAssertEqual(host.adoptOrphanedPackages(trashItem: { _ in XCTFail("Used Trash") }, now: later), 0)
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertTrue(DuplicateQuestionMarker.isHeld(by: copy.tmbDirectory))
        XCTAssertEqual(try Data(contentsOf: copy.bookFileURL), Data("Edited text".utf8))
        XCTAssertEqual(host.library.feedShelf.rows, [episode])
    }

    /// A directory with the marker's name belongs to the book. Recover
    /// must put the book and its contents back before the deadline.
    func testRecoverNeverErasesADirectoryNamedLikeTheQuestionMarker() throws {
        let (store, copy, folder) = try removalFixture()
        let marker = DuplicateQuestionMarker.url(in: copy.packageDirectory(inDataDirectory: store.root))
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
        let note = Data("Keep".utf8)
        try note.write(to: marker.appendingPathComponent("note"))
        let id = try store.put(copy, folderID: folder.id, retention: .week)
        try store.commit(id)
        var library = Library(books: [], folders: [folder])
        XCTAssertEqual(try store.recover(id, into: &library), copy)
        XCTAssertEqual(library.books, [copy])
        XCTAssertEqual(try Data(contentsOf: marker.appendingPathComponent("note")), note)
    }

    /// A nonempty file with the marker's name belongs to the package.
    /// Neither a launch nor a recovery may take it away.
    func testClearingAQuestionNeverErasesAnotherFile() throws {
        let package = try makeSandboxDirectory("MarkerName")
        let marker = DuplicateQuestionMarker.url(in: package)
        let contents = Data("Keep this note".utf8)
        try contents.write(to: marker)
        let pending = UnansweredDuplicates()
        pending.record(package)
        XCTAssertTrue(pending.packages.isEmpty)
        XCTAssertThrowsError(try DuplicateQuestionMarker.remove(from: package))
        XCTAssertEqual(try Data(contentsOf: marker), contents)
    }

    /// Even a link to an empty file is not the marker TextMouth writes.
    func testALinkCannotActAsADuplicateMarker() throws {
        let package = try makeSandboxDirectory("MarkerLink")
        let file = package.appendingPathComponent("empty.txt")
        try Data().write(to: file)
        let marker = DuplicateQuestionMarker.url(in: package)
        try FileManager.default.createSymbolicLink(at: marker, withDestinationURL: file)
        XCTAssertFalse(DuplicateQuestionMarker.isHeld(by: package))
        XCTAssertThrowsError(try DuplicateQuestionMarker.remove(from: package))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: marker.path), file.path)
    }

    /// If the phone stopped after the rename, reconciliation must still
    /// leave a copy that Recover can put back without a duplicate marker.
    func testInterruptedUnansweredDuplicateRecovery() throws {
        let (store, copy, folder) = try removalFixture()
        let package = copy.packageDirectory(inDataDirectory: store.root)
        try DuplicateQuestionMarker.write(into: package)
        let id = try store.put(copy, folderID: folder.id, retention: .indefinitely)
        var library = Library(books: [], folders: [folder])
        try store.reconcile(&library)?()
        XCTAssertEqual(try store.recover(id, into: &library), copy)
        XCTAssertFalse(DuplicateQuestionMarker.isHeld(by: package))
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent("transcript.txt")), Data("Transcript".utf8))
    }

    /// A stop on either side of the rename has opposite answers. Losing
    /// the index save must leave enough to repeat the same decision.
    func testStoppedRemovalAndRecoveryKeepTheWholePackage() throws {
        let (store, book, folder) = try removalFixture()
        let old = book.packageDirectory(inDataDirectory: store.root)
        let index = Library(books: [book], folders: [folder])
        let id = try store.put(book, folderID: folder.id, retention: .month)
        let moved = store.folder(id).appendingPathComponent(book.tmbDirectoryName)
        try FileManager.default.moveItem(at: moved, to: old)
        var reopened = index
        XCTAssertNil(try store.reconcile(&reopened))
        XCTAssertEqual(reopened, index)
        XCTAssertTrue(try store.entries().isEmpty)

        let next = try store.put(book, folderID: folder.id, retention: .month)
        XCTAssertNotNil(try store.reconcile(&reopened))
        XCTAssertTrue(reopened.books.isEmpty)
        reopened = index
        try store.reconcile(&reopened)?()
        XCTAssertTrue(reopened.books.isEmpty)
        let entry = try XCTUnwrap(store.entries().first)
        XCTAssertEqual(entry.record?.book, book)
        XCTAssertGreaterThan(entry.bytes, 20)
        let beforeReturn = reopened
        XCTAssertEqual(try store.recover(next, into: &reopened), book)
        reopened = beforeReturn
        XCTAssertNotNil(try store.reconcile(&reopened))
        XCTAssertEqual(reopened.books, [book])
        reopened = beforeReturn
        try store.reconcile(&reopened)?()
        XCTAssertEqual(reopened.books, [book])
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: book.filePath)), Data("Edited text".utf8))
        XCTAssertEqual(try Data(contentsOf: old.appendingPathComponent("transcript.txt")), Data("Transcript".utf8))
    }

    /// A removal names its package until the index has let the book go, a damaged receipt included. Once committed
    /// it doesn't, or a book that came back by sync could never get a lost package again (B173).
    func testOnlyAPendingRemovalNamesItsPackage() throws {
        let (store, book, folder) = try removalFixture()
        XCTAssertEqual(try store.packagesBeingRemoved(), [])
        let id = try store.put(book, folderID: folder.id, retention: .month)
        XCTAssertEqual(try store.packagesBeingRemoved(), [book.tmbDirectoryName])
        let receipt = store.folder(id).appendingPathComponent("removing.json")
        let whole = try Data(contentsOf: receipt)
        try Data("{".utf8).write(to: receipt)
        XCTAssertEqual(try store.packagesBeingRemoved(), [book.tmbDirectoryName])
        try whole.write(to: receipt)
        try store.commit(id)
        XCTAssertEqual(try store.packagesBeingRemoved(), [])

        // A store that can't be listed is no store without removals.
        let broken = RecentlyDeleted(root: try makeSandboxDirectory("recently-deleted-broken"))
        try Data().write(to: broken.directory)
        XCTAssertThrowsError(try broken.packagesBeingRemoved())
    }

    /// A returned ID protects both copies. A new folder using the old
    /// name doesn't inherit the book. An occupied target never gets replaced.
    func testRecoveryKeepsArrivalsAndHandlesMissingFolder() throws {
        let (store, book, folder) = try removalFixture()
        let id = try store.put(book, folderID: folder.id, retention: .week)
        try store.commit(id)
        var index = Library(books: [book], folders: [BookFolder(name: folder.name)])
        try store.reconcile(&index)?()
        XCTAssertNil(try store.recover(id, into: &index))
        XCTAssertEqual(index.books, [book])
        XCTAssertEqual(try store.entries().first?.record?.book, book)
        index.books = []
        var target = book
        target.folderPath = ""
        let occupied = target.packageDirectory(inDataDirectory: store.root)
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.recover(id, into: &index))
        XCTAssertTrue(index.books.isEmpty)
        try store.reconcile(&index)?()
        XCTAssertTrue(index.books.isEmpty, "The package never left Recently Deleted")
        try FileManager.default.removeItem(at: occupied)
        let restored = try XCTUnwrap(store.recover(id, into: &index))
        XCTAssertEqual(restored.folderPath, "")
        XCTAssertEqual(restored.filePath, occupied.appendingPathComponent("Text/book.txt").path)
        try store.reconcile(&index)?()
        XCTAssertEqual(index.books, [restored])
    }

    /// No disk space and a refused rename must both leave the file in
    /// place. A placeholder needs no local text and retains its pointer.
    func testFailedRemovalAndCloudOnlyRecovery() throws {
        let (store, book, folder) = try removalFixture()
        let file = URL(fileURLWithPath: book.filePath)
        XCTAssertThrowsError(try store.put(book, folderID: folder.id, retention: .week) { _, _ in
            throw POSIXError(.ENOSPC)
        })
        XCTAssertThrowsError(try store.put(book, folderID: folder.id, retention: .week) { data, url in
            try data.write(to: url)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent().appendingPathComponent(book.tmbDirectoryName),
                withIntermediateDirectories: false
            )
        })
        XCTAssertEqual(try Data(contentsOf: file), Data("Edited text".utf8))
        let occupied = try XCTUnwrap(store.entries().first)
        XCTAssertNil(occupied.record)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: store.folder(occupied.id).appendingPathComponent(book.tmbDirectoryName).path
        ))
        try store.erase(occupied.id)
        try FileManager.default.removeItem(at: file)
        let package = book.packageDirectory(inDataDirectory: store.root)
        let pointer = StorePointer(formatVersion: SyncFormats.currentVersion, storeID: UUID(),
                                   bookID: book.id, manifest: "manifest", uploaded: nil, files: [])
        try StoreFetch.write(pointer, in: package)
        let id = try store.put(book, folderID: folder.id, retention: .week)
        try store.commit(id)
        var index = Library(folders: [folder])
        XCTAssertEqual(try store.recover(id, into: &index), book)
        XCTAssertEqual(StoreFetch.pointer(in: package)?.storeID, pointer.storeID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// The saved date is an instant even across the international date
    /// line. A clock set back doesn't age the book, or add days to its label.
    func testRemovalDeadlinesAndDamagedReceipt() throws {
        let (store, book, folder) = try removalFixture()
        let parser = ISO8601DateFormatter()
        let start = try XCTUnwrap(parser.date(from: "2026-03-04T12:00:00+12:00"))
        let end = try XCTUnwrap(parser.date(from: "2026-03-10T14:00:00-10:00"))
        let id = try store.put(book, folderID: folder.id, retention: .week, now: start)
        try store.commit(id)
        let record = try XCTUnwrap(store.entries().first?.record)
        XCTAssertEqual(record.deadline, end)
        XCTAssertEqual(record.daysLeft(at: start.addingTimeInterval(-90_000)), 7)
        XCTAssertEqual(record.daysLeft(at: end.addingTimeInterval(-1)), 1)
        XCTAssertNil(BookRetention.indefinitely.deadline(from: start))
        XCTAssertEqual(BookRetention.quarter.deadline(from: start), start.addingTimeInterval(90 * 86_400))
        try store.erase(id, expiredAt: end.addingTimeInterval(-1))
        XCTAssertEqual(try store.entries().count, 1)
        try Data([0]).write(to: store.folder(id).appendingPathComponent("entry.json"))
        var index = Library()
        try store.reconcile(&index)?()
        XCTAssertThrowsError(try store.erase(id, expiredAt: end))
        let damaged = try XCTUnwrap(store.entries().first)
        XCTAssertNil(damaged.record)
        XCTAssertGreaterThan(damaged.bytes, 1)
        try store.erase(id)
        XCTAssertTrue(try store.entries().isEmpty)
    }

    /// A stopped recursive deletion must never offer a half-book as intact.
    func testEraseInterruptedBeforeAndAfterRemovingFiles() throws {
        let (store, book, _) = try removalFixture()
        let id = try store.put(book, folderID: nil, retention: .month)
        try store.commit(id)
        let entry = store.folder(id)
        try FileManager.default.moveItem(at: entry.appendingPathComponent("entry.json"),
                                         to: entry.appendingPathComponent("deleting.json"))
        var index = Library()
        try store.reconcile(&index)?()
        XCTAssertNil(try XCTUnwrap(store.entries().first).record)
        XCTAssertThrowsError(try store.recover(id, into: &index))
        try FileManager.default.removeItem(at: entry.appendingPathComponent(book.tmbDirectoryName))
        try store.reconcile(&index)?()
        XCTAssertNil(try XCTUnwrap(store.entries().first).record)
        try store.erase(id)
        XCTAssertTrue(try store.entries().isEmpty)
    }

    /// A folder from a CD, or a locked share, was as read-only in the
    /// library, and nothing in such a folder could be deleted (B340).
    func testABookInAReadOnlyFolderIsErased() throws {
        let (store, book, _) = try removalFixture()
        let id = try store.put(book, folderID: nil, retention: .month)
        try store.commit(id)
        let text = store.folder(id).appendingPathComponent(book.tmbDirectoryName).appendingPathComponent("Text", isDirectory: true)
        XCTAssertEqual(chmod(text.path, 0o555), 0)
        // Or the test's own folder would stay behind where this fails.
        addTeardownBlock { _ = chmod(text.path, 0o755) }

        try store.erase(id)

        XCTAssertTrue(try store.entries().isEmpty)
    }
}

extension PhoneLibraryEditTests {
    /// Exercise the host, including the live reader guard. Do not count a
    /// removal as applied while the last place could still change.
    func testSyncedRemovalWaitsForReaderThenKeepsPackageAndNotes() async throws {
        let (store, book, folder) = try removalFixture(current: true)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder], readingList: [book.id])
        host.recentlyDeleted = RecentlyDeletedBooks()
        let key = SyncKey.book(book.id, .presence)
        let changes = SyncTestFixtures.registers([SyncTestFixtures.entry(key, .null, wall: 8)])
        let incoming = SyncMerge.apply(changes, to: host.library, voices: nil)
        host.audioEditActivity.setOpenInReader(book.id, true)
        let held = await host.applySync(incoming, from: host.library)
        XCTAssertFalse(held.contains(key))
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertEqual(host.library.books, [book])
        host.audioEditActivity.setOpenInReader(book.id, false)
        let applied = await host.applySync(incoming, from: host.library)
        XCTAssertTrue(applied.contains(key))
        XCTAssertTrue(host.library.books.isEmpty)
        XCTAssertTrue(host.library.readingList.bookIDs.isEmpty)
        let entry = try XCTUnwrap(store.entries().first)
        XCTAssertEqual(entry.record?.book.bookmarks, book.bookmarks)
        XCTAssertEqual(host.recoverBooks([entry]), ["Recovered “Venice” in Travel."])
        XCTAssertEqual(host.library.books, [book])
        XCTAssertTrue(try store.entries().isEmpty)
    }

    /// A folder removal has a separate loop. Save the last place made
    /// during close and fall back to Library when the folder goes away.
    func testDeleteEverythingRetainsLastPlaceAndReportsDestination() throws {
        let (store, book, folder) = try removalFixture(current: true)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        host.readerCloser = { [weak host] id in
            host?.library.updateReadingPosition(bookID: id, position: ReadingPosition(characterOffset: 53))
        }
        host.removeFolderAndEverything(folder)
        XCTAssertTrue(host.library.folders.isEmpty)
        XCTAssertTrue(host.library.books.isEmpty)
        let entry = try XCTUnwrap(store.entries().first)
        XCTAssertEqual(entry.record?.book.readingPosition?.characterOffset, 53)
        XCTAssertEqual(host.recoverBooks([entry]), ["Recovered “Venice” in Library."])
        XCTAssertEqual(host.library.books.first?.folderPath, "")
        XCTAssertEqual(host.library.books.first?.localWPM, 275)
    }

    /// The phone and Mac remove independently. Regardless of which sends
    /// its removal first, a later recovery must reach the Mac with its ID.
    func testRecoverAfterTwoRemovalsInEitherOrder() async throws {
        for phoneFirst in [false, true] {
            // At the top of its package, as every book of one file is: a download names the row by what is there.
            let (store, book, _) = try removalFixture(file: "book.txt")
            let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("sync-recovery"))
            // Use real blobs, then remove every local content file. A
            // successful row merge alone cannot prove the book survived.
            let storeID = UUID()
            let package = book.packageDirectory(inDataDirectory: store.root)
            let backup = StoreBackup(folder: world.folder, storeID: storeID, staging: world.mac.files.stagingFolder)
            let copy = try backup.back(up: package, bookID: book.id)
            let content = SyncTestFixtures.content(of: book, manifest: copy.manifestName)
            let full = Library(books: [book])
            try await world.mac.engine.record(library: full)
            try await world.mac.engine.recordContent(content, for: book.id)
            _ = try await world.sync(world.mac.engine, holding: full)
            let phone = try await world.sync(world.phone.engine, holding: Library()).library
            XCTAssertEqual(phone.books.first?.id, book.id)
            try FileManager.default.removeItem(at: package)
            let placeholder = try SyncPlaceholder.makePackage(
                for: SyncNewBook(book: book, content: content), storeID: storeID,
                libraryDirectory: package.deletingLastPathComponent().deletingLastPathComponent()
            )
            let id = try store.put(placeholder, folderID: nil, retention: .month)
            try store.commit(id)
            let first = phoneFirst ? world.phone.engine : world.mac.engine
            let second = phoneFirst ? world.mac.engine : world.phone.engine
            _ = try await world.sync(first, holding: Library())
            _ = try await world.sync(second, holding: Library())
            _ = try await world.sync(first, holding: Library())
            let entry = try XCTUnwrap(store.entries().first)
            XCTAssertEqual(RecentlyDeletedWording.availability(entry), "In Cloud")
            var restored = Library()
            let row = try XCTUnwrap(store.recover(id, into: &restored))
            let target = row.packageDirectory(inDataDirectory: store.root)
            let fetch = StoreFetch(folder: world.folder, storeID: storeID, staging: world.phone.files.stagingFolder)
            let contentPath = try await fetch.fetch(package: target)
            XCTAssertEqual(contentPath, "book.txt")
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("book.txt")), Data("Edited text".utf8))
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("transcript.txt")), Data("Transcript".utf8))
            _ = try await world.sync(world.phone.engine, holding: restored)
            let returned = try await world.sync(world.mac.engine, holding: Library()).library
            XCTAssertEqual(returned.books.map(\.id), [book.id])
            XCTAssertEqual(returned.books.first?.bookmarks.first?.label, "Note")
        }
    }

    /// No expiry while browsing and no repeat sweep after a clock rollback.
    func testExpiryTurnAndIndefiniteBooks() async throws {
        let bin = RecentlyDeletedBooks()
        let now = Date()
        let first = UUID()
        let second = UUID()
        bin.openLists = [first, second]
        bin.openLists.remove(first)
        XCTAssertFalse(bin.maySweep(at: now))
        bin.openLists.remove(second)
        XCTAssertTrue(bin.maySweep(at: now))
        XCTAssertFalse(bin.maySweep(at: now.addingTimeInterval(-1)))
        XCTAssertFalse(bin.maySweep(at: now.addingTimeInterval(86_399)))
        XCTAssertTrue(bin.maySweep(at: now.addingTimeInterval(86_400)))
        let (store, book, folder) = try removalFixture()
        let id = try store.put(book, folderID: folder.id, retention: .indefinitely)
        try store.commit(id)
        try store.erase(id, expiredAt: .distantFuture)
        // Use the same background scan as the Library and Settings.
        let rows = try await OffMainWork.runThrowing { try store.entries() }
        XCTAssertEqual(rows.map(\.id), [id])
        var index = Library(folders: [folder])
        _ = try store.recover(id, into: &index)
        try store.finish(id)
        let next = try store.put(book, folderID: folder.id, retention: .week, now: now)
        try store.commit(next)
        let due = now.addingTimeInterval(7 * 86_400)
        try store.erase(next, expiredAt: due)
        XCTAssertEqual(try store.entries().count, 1, "The first look past the date only notes it")
        try store.erase(next, expiredAt: due.addingTimeInterval(7 * 86_400))
        XCTAssertTrue(try store.entries().isEmpty)
    }
}

extension PhoneLibraryEditTests {
    /// A receipt alone goes by the choice at its removal. Check the
    /// spoken order and count, including the indefinite choice and damage.
    func testRecentlyDeletedRowsAndPreference() throws {
        let defaults = makeSandboxedPreferences("removed-books")
        XCTAssertEqual(BookRetention.read(defaults), .month)
        let choices = PhoneSettingsModel.retentionChoices
        XCTAssertEqual(choices.map(\.id), [.week, .month, .quarter, .indefinitely])
        XCTAssertEqual(choices.map(\.label), ["7 days", "30 days", "90 days", "Until I Delete Them"])
        let (store, book, folder) = try removalFixture()
        let now = Date()
        let id = try store.put(book, folderID: folder.id, retention: BookRetention.read(defaults), now: now)
        try store.commit(id)
        // The row writes the enum's raw value through AppStorage. None
        // of these changes should move the existing removal's deadline.
        for choice in choices {
            defaults.set(choice.id.rawValue, forKey: BookRetention.key)
            XCTAssertEqual(BookRetention.read(defaults), choice.id)
        }
        let entry = try XCTUnwrap(store.entries().first)
        let day = now.addingTimeInterval(29 * 86_400)
        XCTAssertEqual(RecentlyDeletedWording.row(entry, at: day),
                       "Venice, Odile Halvorsen, 1 day left, \(StorageWording.size(entry.bytes))")
        XCTAssertEqual(RecentlyDeletedWording.eraseWarning([entry]), "“Venice”\nYou can't undo this.")
        XCTAssertTrue(PhoneRowWording.removalMessage(syncIsOn: true, retention: .indefinitely)
            .contains("until you recover or permanently delete them"))
        let damaged = RecentlyDeleted.Entry(id: UUID(), record: nil, bytes: 10)
        XCTAssertTrue(RecentlyDeletedWording.row(damaged, at: now).hasPrefix("Damaged Book, "))
        XCTAssertEqual(RecentlyDeletedWording.eraseWarning([entry, damaged]), "2 books\nYou can't undo this.")
    }

    /// Recover restores the book's own route to its drafts. Permanent
    /// deletion removes only the book. Share and Discard act on one draft
    /// at a time, even with no book receipts left on the next launch.
    func testErasedBooksLeaveTheirDraftsRecoverableInRecentlyDeleted() async throws {
        let (store, book, folder) = try removalFixture(current: true)
        let library = PhoneLibraryFixture.model(books: [book], folders: [folder])
        let directory = try makeSandboxDirectory("Removed book drafts")
        let drafts = PhoneFileEditorDrafts(folder: { directory })
        let bin = RecentlyDeletedBooks()
        bin.bookDrafts = RemovedBookDrafts(store: drafts)
        library.recentlyDeleted = bin
        let text = PhoneFileEditorDocument.Kind.bookText(book.id)
        let manifest = PhoneFileEditorDocument.Kind.manifest(book.id)
        drafts.keep("A change of plan.", openedDigest: "a", for: text)
        drafts.keep("Earlier tracks", openedDigest: "b", for: manifest)
        drafts.keep("Other changes", openedDigest: "c", for: .interfaceText)

        library.removeBooksAndDelete([book])
        let listed = await eventually(timeout: 5) { bin.entries.first?.record?.book.id == book.id }
        XCTAssertTrue(listed)
        XCTAssertTrue(bin.drafts(in: library).isEmpty)
        _ = library.recoverBooks(bin.entries)
        XCTAssertNotNil(library.bookByID(book.id))
        let retained = await drafts.draft(for: text)
        XCTAssertEqual(retained, PhoneFileEditorDraft(text: "A change of plan.", openedDigest: "a"))
        library.removeBooksAndDelete([try XCTUnwrap(library.bookByID(book.id))])
        _ = await library.eraseConfirmed(try store.entries())
        XCTAssertTrue(try store.entries().isEmpty)

        let fresh = RecentlyDeletedBooks()
        fresh.bookDrafts = RemovedBookDrafts(store: drafts)
        library.recentlyDeleted = fresh
        fresh.refresh()
        let appeared = await eventually(timeout: 5) { fresh.drafts(in: library).count == 2 }
        XCTAssertTrue(appeared)
        let row = try XCTUnwrap(fresh.drafts(in: library).first { $0.file.kind == text })
        XCTAssertTrue(row.label.contains("A change of plan."))
        let shares = KeptCopyShares(temporary: try makeSandboxDirectory("Recovered draft copy"))
        let model = fresh.recovery(of: row, in: library, announce: { _ in }, finished: {})
        let shared = await model.shareDraft(using: shares)
        let file = try XCTUnwrap(shared)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "A change of plan.")
        shares.finish(file)
        await model.cancel(text: "")
        let unchanged = await drafts.draft(for: text)
        XCTAssertEqual(unchanged, retained)

        // A synced return between choosing the row and confirming the
        // question takes the draft out of this sheet's hands.
        let again = fresh.recovery(of: row, in: library, announce: { _ in }, finished: {})
        library.library.books = [book]
        XCTAssertTrue(fresh.drafts(in: library).isEmpty)
        await again.discard()
        let protected = await drafts.draft(for: text)
        XCTAssertEqual(protected, retained)
        await again.cancel(text: "")
        library.library.books = []
        let discard = fresh.recovery(of: row, in: library, announce: { _ in }, finished: {})
        await discard.discard()
        let gone = await drafts.hasDraft(for: text)
        let other = await drafts.draft(for: manifest)
        XCTAssertFalse(gone)
        XCTAssertEqual(other?.text, "Earlier tracks")
    }

    /// A library rebuilt from disk can leave out a live book, and so can
    /// receipts that can't be read. Its draft must not be offered as an
    /// erased book's, nor discarded from a screen opened before.
    func testDraftsWaitUntilTheLibraryAndTheReceiptsCanBeRead() async throws {
        _ = try makeCurrentDataDirectory("unreadable receipts")
        let directory = try makeSandboxDirectory("Draft of a live book")
        let drafts = PhoneFileEditorDrafts(folder: { directory })
        let kind = PhoneFileEditorDocument.Kind.bookText(UUID())
        drafts.keepNow("Still on my shelf", openedDigest: "a", for: kind)
        let library = PhoneLibraryFixture.model(books: [])
        let bin = RecentlyDeletedBooks()
        bin.bookDrafts = RemovedBookDrafts(store: drafts)
        bin.refresh()
        let listed = await eventually { bin.drafts(in: library).count == 1 }
        XCTAssertTrue(listed)
        let row = try XCTUnwrap(bin.drafts(in: library).first)
        let screen = bin.recovery(of: row, in: library, announce: { _ in }, finished: {})

        library.indexRecovery = LibraryIndexRecovery(failure: LibraryIndexReadFailure(
            indexURL: TextMouthPaths.libraryIndexFile, quarantineURL: nil,
            error: CocoaError(.fileReadCorruptFile), byteCount: 0
        ))
        XCTAssertTrue(bin.drafts(in: library).isEmpty)
        let copy = await screen.shareDraft()
        XCTAssertNil(copy)
        await screen.discard()
        let kept = await drafts.draft(for: kind)
        XCTAssertEqual(kept?.text, "Still on my shelf")
        library.indexRecovery = nil
        XCTAssertEqual(bin.drafts(in: library), [row])

        // A file where the receipts' folder belongs, and then none again.
        let blocker = URL(fileURLWithPath: bin.store.directory.path, isDirectory: false)
        try Data().write(to: blocker, options: .withoutOverwriting)
        bin.refresh()
        let reported = await eventually { bin.problem != nil }
        XCTAssertTrue(reported)
        XCTAssertTrue(bin.drafts(in: library).isEmpty)
        try FileManager.default.removeItem(at: blocker)
        bin.refresh()
        let back = await eventually { bin.drafts(in: library) == [row] }
        XCTAssertTrue(back)
    }

    /// Listing Recently Deleted on a fresh install neither creates the
    /// drafts folder nor reports a storage problem.
    func testMissingEditorDraftsFolderIsAnEmptySnapshot() async throws {
        let directory = try makeSandboxDirectory("Before first edit").appendingPathComponent("Editor Drafts")
        let snapshot = RemovedBookDrafts(store: PhoneFileEditorDrafts(folder: { directory }))
        let bin = RecentlyDeletedBooks()
        bin.bookDrafts = try await snapshot.refreshed(excluding: [])
        XCTAssertTrue(bin.drafts(in: PhoneLibraryFixture.model(books: [])).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    /// Mix recoveries, new edits, stale confirmations and relaunches. The
    /// model retains only the last edit of each type, under its own ID.
    func testBookDraftListTracksOnlyTheConfirmedVersion() async throws {
        let folder = try makeSandboxDirectory("Draft listing")
        let books = (0..<4).map { _ in UUID() }
        var drafts = PhoneFileEditorDrafts(folder: { folder })
        let link = drafts.textURL(for: .bookText(UUID()))
        let target = drafts.textURL(for: .cleanupRules)
        drafts.keepNow("Rules", openedDigest: "rules", for: .cleanupRules)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        try Data().write(to: folder.appendingPathComponent("manifest-invalid.txt"))
        var recoverable: Set<UUID> = []
        var expected: [String: (id: UUID, text: String)] = [:]
        var random = SeededGenerator(state: 440)
        for step in 0..<72 {
            let id = try XCTUnwrap(books.randomElement(using: &random))
            let kind: PhoneFileEditorDocument.Kind = Bool.random(using: &random) ? .manifest(id) : .bookText(id)
            let name = PhoneFileEditorDrafts.fileName(for: kind)
            let selection = try await drafts.bookDrafts(excluding: recoverable)
            let offered = selection.first { $0.id == name }
            switch random.next() % 6 {
            case 0:
                recoverable.insert(id)
            case 1:
                recoverable.remove(id)
            case 2:
                if let offered {
                    try await drafts.discard(offered.file)
                    expected[name] = nil
                }
            case 3:
                drafts = PhoneFileEditorDrafts(folder: { folder })
            default:
                let text = "Page \(step)"
                drafts.keep(text, openedDigest: "previous", for: kind)
                expected[name] = (id, text)
                if let offered {
                    do {
                        try await drafts.discard(offered.file)
                        XCTFail("Step \(step) discarded a replacement")
                    } catch CocoaError.fileReadNoSuchFile {}
                }
            }
            let rows = try await drafts.bookDrafts(excluding: recoverable)
            let visible = expected.filter { !recoverable.contains($0.value.id) }
            XCTAssertEqual(Set(rows.map(\.id)), Set(visible.keys), "Step \(step)")
            for row in rows { XCTAssertEqual(row.sample, visible[row.id]?.text, "Step \(step)") }
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "Rules")
    }

    /// Delete All confirms the copies in view, not a moving target. Even
    /// with confirmation disabled for Remove, no other command erases them.
    func testPermanentDeleteAppliesOnlyToConfirmedEntries() async throws {
        let (store, book, folder) = try removalFixture(current: true)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
        let bin = RecentlyDeletedBooks()
        host.recentlyDeleted = bin
        let removed = DuplicateRemoval.remove([book.id], from: host)
        XCTAssertTrue(removed.succeeded)
        XCTAssertEqual(removed.message, "Moved “Venice” to Recently Deleted.")
        let asked = try store.entries()
        var another = PhoneLibraryFixture.book("Maps")
        another.tmbDirectoryName = "Maps.tmb"
        another.filePath = another.tmbDirectory.appendingPathComponent("text.txt").path
        try FileManager.default.createDirectory(at: another.tmbDirectory, withIntermediateDirectories: false)
        try Data("map".utf8).write(to: another.bookFileURL)
        host.library.books.append(another)
        host.removeBooksAndDelete([another])
        XCTAssertEqual(try store.entries().count, 2)
        bin.removeCopy = { disk, id, date in
            XCTAssertFalse(Thread.isMainThread)
            try disk.erase(id, expiredAt: date)
        }
        let answer = await host.eraseConfirmed(asked)
        XCTAssertEqual(answer, ["Deleted “Venice” permanently."])
        let left = try store.entries()
        XCTAssertEqual(left.map(\.record?.book.id), [another.id])
        XCTAssertEqual(host.recoverBooks(left), ["Recovered “Maps” in Library."])
        XCTAssertEqual(host.library.books.first?.id, another.id)
    }
}

extension PhoneLibraryEditTests {
    /// Finishing a pending rename must not save the stale index before
    /// PERF15 has read a different book's newer checkpoint.
    func testLaunchFinishesRemovalWithoutLosingAnotherBooksCheckpoint() throws {
        let (store, book, folder) = try removalFixture(current: true)
        var reading = PhoneLibraryFixture.book("Naples")
        reading.tmbDirectoryName = "Naples.tmb"
        let source = reading.tmbDirectory.appendingPathComponent("text.txt")
        reading.filePath = source.path
        try FileManager.default.createDirectory(at: reading.tmbDirectory, withIntermediateDirectories: false)
        try Data("a page of text".utf8).write(to: source)
        let index = Library(books: [book, reading], folders: [folder])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(index))
        reading.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 7)
        try reading.saveBookInfoThrowing()
        LibraryPersistenceService.saveReadingCheckpoint(Library(books: [book, reading]), of: reading.id)
        LibraryPersistenceService._discardPendingIndexSaveForTesting()
        XCTAssertTrue(LibraryPersistenceService.booksWithCheckpointsAhead().contains(reading.id))
        _ = try store.put(book, folderID: folder.id, retention: .week)

        let relaunched = PhoneLibraryFixture.model(books: [])
        relaunched.recentlyDeleted = RecentlyDeletedBooks()
        relaunched.loadLibraryIndex()
        XCTAssertNil(relaunched.bookByID(book.id))
        XCTAssertEqual(relaunched.bookByID(reading.id)?.readingPosition?.characterOffset, 7)
        XCTAssertEqual(try store.entries().first?.record?.book.id, book.id)
        guard case .loaded(let saved) = LibraryPersistenceService.load() else { return XCTFail("Missing index") }
        XCTAssertEqual(saved.books.first?.readingPosition?.characterOffset, 7)
        XCTAssertEqual(saved.books.count, 1)
    }
}

extension PhoneLibraryEditTests {
    /// A busy second book must not go with the folder. The first book
    /// stays recoverable and follows the old folder's ID through a rename.
    func testPartialFolderRemovalKeepsBusyBookAndFolder() throws {
        let (store, book, folder) = try removalFixture(current: true)
        var busy = PhoneLibraryFixture.book("Notes", in: folder.name)
        busy.tmbDirectoryName = "notes.tmb"
        busy.filePath = busy.tmbDirectory.appendingPathComponent("notes.txt").path
        try FileManager.default.createDirectory(at: busy.tmbDirectory, withIntermediateDirectories: false)
        let host = PhoneLibraryFixture.model(books: [book, busy], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        host.audioEditActivity.beginUse(of: busy.id)
        defer { host.audioEditActivity.endUse(of: busy.id) }
        host.removeFolderAndEverything(folder)
        XCTAssertTrue(host.errorMessage?.contains(RecentlyDeletedWording.busy) == true)
        XCTAssertEqual(host.library.books, [busy])
        XCTAssertEqual(host.library.folders, [folder])
        XCTAssertTrue(FileManager.default.fileExists(atPath: busy.tmbDirectory.path))
        let entry = try XCTUnwrap(store.entries().first)
        XCTAssertEqual(entry.record?.book.id, book.id)
        let renamed = BookFolder(id: folder.id, name: "Trips")
        var index = Library(folders: [renamed])
        let recovered = try XCTUnwrap(store.recover(entry.id, into: &index))
        XCTAssertEqual(recovered.folderPath, "Trips")
        XCTAssertTrue(FileManager.default.fileExists(atPath: recovered.filePath))
    }

    /// A refusal joins a book's title and the reason as the listener's language does (FU145), not with the English colon.
    func testARefusalJoinsItsTitleAsTheLanguageDoes() {
        let book = PhoneLibraryFixture.book("Notes")
        let host = PhoneLibraryFixture.model(books: [book])
        host.audioEditorIsAtWork = { _ in true }
        for (language, colon) in [("en", ": "), ("fr", "\u{a0}: "), ("ja", "：")] {
            InterfaceLanguage.$scopedLanguage.withValue(language) {
                let refusal = "Notes" + colon + RecentlyDeletedWording.busy
                XCTAssertEqual(host.workRefusal(of: book), refusal, language)
                let failure = LibraryEditFailure(message: RecentlyDeletedWording.busy)
                XCTAssertEqual(OperationOutcome.failure("Notes", failure).message, refusal, language)
            }
        }
    }
}

extension PhoneLibraryEditTests {
    /// The removal's own last look keeps a book that a conversion works on,
    /// one begun after the listener's removal had stopped the others (B88,
    /// FU81): it would write into a book that is gone.
    func testABookBeingConvertedIsNotRemoved() throws {
        let (_, book, folder) = try removalFixture(current: true)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        var closed: [UUID] = []
        host.readerCloser = { closed.append($0) }
        host.oggConversion.begin(bookID: book.id, title: book.title, tracks: 1)
        host.removeBooksAndDelete([book])
        XCTAssertEqual(host.library.books, [book])
        XCTAssertTrue(host.errorMessage?.contains(ReaderOggWording.beingConverted) == true, host.errorMessage ?? "no refusal")

        host.oggConversion.end(bookID: book.id)
        closed = []
        host.removeBooksAndDelete([book])
        XCTAssertEqual(host.library.books, [])
        XCTAssertEqual(closed, [book.id])
    }
}

extension PhoneLibraryEditTests {
    /// Neither failed index write turns the move receipt into a damaged
    /// book that Delete All could destroy. Retry without relaunching.
    func testPendingRemovalAndReturnSurviveFailedIndexSaves() async throws {
        let (store, book, folder) = try removalFixture(current: true)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
        let bin = RecentlyDeletedBooks()
        host.recentlyDeleted = bin
        bin.saveIndex = { _ in false }
        host.removeBooksAndDelete([book])
        let entry = try XCTUnwrap(store.entries().first)
        XCTAssertEqual(entry.record?.book, book)
        XCTAssertTrue(entry.pending)
        XCTAssertThrowsError(try store.erase(entry.id))
        let answer = await host.eraseConfirmed([entry])
        XCTAssertEqual(answer, [MoveToLibraryError.libraryUnavailable.localizedDescription])
        XCTAssertEqual(try store.entries().first?.record?.book, book)
        // The removal now saves, but the return does not.
        bin.saveIndex = { $0.books.isEmpty }
        XCTAssertEqual(host.recoverBooks([entry]), ["Recovered “Venice” in Travel."])
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertThrowsError(try store.erase(entry.id))
        var relaunched = Library(folders: [folder])
        try store.reconcile(&relaunched)?()
        XCTAssertEqual(relaunched.books, [book])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder(entry.id).path))
    }
}

extension PhoneLibraryEditTests {
    /// The same title in two packages. Only the first has a local file to begin with.
    private func duplicateRemovalFixture(
        syncing: Bool, saying sayOutcome: @escaping (String) -> Void = { _ in }
    ) throws -> (RecentlyDeleted, Book, Book, LibraryViewModel, DuplicateFinderModel) {
        let (store, book, folder) = try removalFixture(current: true, file: "book.txt", withTranscript: false)
        var other = book.withID(UUID())
        other.tmbDirectoryName = "Other.tmb"
        other.filePath = other.tmbDirectory.appendingPathComponent("book.txt").path
        try FileManager.default.createDirectory(at: other.tmbDirectory, withIntermediateDirectories: true)
        let host = PhoneLibraryFixture.model(books: [book, other], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        let finder = DuplicateFinderModel(library: host, sayOutcome: sayOutcome, syncIsOn: { syncing })
        finder.setFilter(.md5Hash, isOn: false)
        finder.setFilter(.title, isOn: true)
        finder.performScan()
        finder.selectedForRemoval = [book.id]
        return (store, book, other, host, finder)
    }

    /// A link into the package being removed would dangle afterwards.
    /// Its target's size cannot prove the other row has a copy of its own.
    func testDuplicateFinderCannotKeepOnlyALinkToTheBookBeingRemoved() throws {
        let (store, book, other, host, finder) = try duplicateRemovalFixture(syncing: false)
        try FileManager.default.createSymbolicLink(at: other.bookFileURL, withDestinationURL: book.bookFileURL)
        XCTAssertEqual(try Data(contentsOf: other.bookFileURL), Data("Edited text".utf8))

        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        finder.confirm(try XCTUnwrap(finder.pendingRemoval))

        XCTAssertEqual(finder.removalOutcome, .failure(DuplicateFinderWording.noFilesToKeep(in: "Venice")))
        XCTAssertEqual(host.library.books.map(\.id), [book.id, other.id])
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), Data("Edited text".utf8))
    }

    /// An incomplete recording is no substitute for a whole copy. Its
    /// remaining track still matters when the other row lost everything.
    func testDuplicateFinderKeepsTheOnlyRemainingTrack() throws {
        let (store, book, other, host, finder) = try duplicateRemovalFixture(syncing: false)
        var recording = book
        recording.format = .audio
        let tracks = book.tmbDirectory.appendingPathComponent("Tracks")
        try FileManager.default.createDirectory(at: tracks, withIntermediateDirectories: true)
        let first = tracks.appendingPathComponent("01.mp3")
        try FileManager.default.moveItem(at: book.bookFileURL, to: first)
        try Data(#"{"order":["01.mp3","02.mp3"]}"#.utf8).write(to: tracks.appendingPathComponent(AudioManifest.fileName))
        recording.filePath = tracks.path
        host.library.books = [recording, other]
        finder.performScan()
        finder.selectedForRemoval = [recording.id]
        XCTAssertFalse(BookFileReading.hasContent(recording))
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        finder.confirm(try XCTUnwrap(finder.pendingRemoval))
        XCTAssertEqual(finder.removalOutcome, .failure(DuplicateFinderWording.noFilesToKeep(in: "Venice")))
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertEqual(try Data(contentsOf: first), Data("Edited text".utf8))
    }

    /// A loose book's row names its package file. Losing that file
    /// leaves the tracks or braille volumes beside it on the disk.
    func testDuplicateFinderKeepsTheVolumeAfterThePackageFileDisappears() throws {
        let (store, book, other, host, finder) = try duplicateRemovalFixture(syncing: false)
        var loose = book
        loose.format = .braille
        loose.filePath = book.tmbDirectory.appendingPathComponent("Book.bopf").path
        let folder = book.tmbDirectory.appendingPathComponent("Volumes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let volume = folder.appendingPathComponent("First.brf")
        try FileManager.default.moveItem(at: book.bookFileURL, to: volume)
        host.library.books = [loose, other]
        finder.performScan()
        finder.selectedForRemoval = [loose.id]
        XCTAssertFalse(BookFileReading.hasContent(loose))
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        finder.confirm(try XCTUnwrap(finder.pendingRemoval))
        XCTAssertEqual(finder.removalOutcome, .failure(DuplicateFinderWording.noFilesToKeep(in: "Venice")))
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertEqual(try Data(contentsOf: volume), Data("Edited text".utf8))
    }

    /// A missing original may still have the listener's own edited words.
    func testDuplicateFinderKeepsTheEditedTextAfterTheSourceDisappears() throws {
        let (store, book, other, host, finder) = try duplicateRemovalFixture(syncing: false)
        var edited = book
        let text = TextMouthPaths.contentMarkdownPath(in: book.tmbDirectory)
        try FileManager.default.moveItem(at: book.bookFileURL, to: text)
        XCTAssertTrue(MaintenanceFileAccess.live.mayLoseLocalContent(of: book), "An edit can precede its record")
        edited.editedText = EditedText(cacheDigest: FingerprintHasher.md5.digestOfData(Data("Edited text".utf8)), takenAt: Date())
        host.library.books = [edited, other]
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        finder.confirm(try XCTUnwrap(finder.pendingRemoval))
        XCTAssertEqual(finder.removalOutcome, .failure(DuplicateFinderWording.noFilesToKeep(in: "Venice")))
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertEqual(try Data(contentsOf: text), Data("Edited text".utf8))
    }

    /// No copy loses a file if both are already gone. A listener may still tidy up the list.
    func testDuplicateFinderCanRemoveARowWhenNeitherCopyHasFiles() throws {
        let (store, book, other, host, finder) = try duplicateRemovalFixture(syncing: false)
        try book.saveBookInfoThrowing()
        try FileManager.default.removeItem(at: book.bookFileURL)
        XCTAssertFalse(MaintenanceFileAccess.live.mayLoseLocalContent(of: book), "A library record alone is not a book")
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        finder.confirm(try XCTUnwrap(finder.pendingRemoval))
        XCTAssertEqual(host.library.books.map(\.id), [other.id])
        XCTAssertEqual(try store.entries().first?.record?.book.id, book.id)
    }

    /// Two copies added on another device can be pruned without downloading either one.
    func testDuplicateFinderCanRemoveOneOfTwoDownloadsStillToCome() throws {
        try checkKeepingDownload(removingDownload: true)
    }

    /// Keeping a copy the listener can download is enough, even when the one going is here.
    func testDuplicateFinderCanKeepADownloadInsteadOfALocalFile() throws {
        try checkKeepingDownload(removingDownload: false)
    }

    /// An interrupted replacement can leave a pointer to the former
    /// book. That download would not restore the file the row now names.
    func testDuplicateFinderCannotKeepAnotherBooksDownload() throws {
        let (store, book, other, host, finder) = try duplicateRemovalFixture(syncing: true)
        let pointer = StorePointer(formatVersion: SyncFormats.currentVersion, storeID: UUID(),
                                   bookID: book.id, manifest: "old", uploaded: nil, files: [])
        try StoreFetch.write(pointer, in: other.tmbDirectory)
        XCTAssertNotNil(MaintenanceFileAccess.live.fileInCloud(of: other, reading: .content))
        // A different row can supply the same files only when the rows
        // actually own one package and its pointer belongs to this store.
        var owner = book
        owner.tmbDirectoryName = other.tmbDirectoryName
        let shared = Library(books: [owner, other])
        XCTAssertTrue(BookFileReading.hasContent(other, syncIsOn: true, storeID: pointer.storeID, in: shared))
        XCTAssertFalse(BookFileReading.hasContent(other, syncIsOn: true, storeID: UUID(), in: shared))
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        finder.confirm(try XCTUnwrap(finder.pendingRemoval))

        XCTAssertEqual(finder.removalOutcome, .failure(DuplicateFinderWording.noFilesToKeep(in: "Venice")))
        XCTAssertEqual(host.library.books.map(\.id), [book.id, other.id])
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), Data("Edited text".utf8))
    }

    /// The survivor loses its pointer while the question is open, then gets it back as at a sync (B173).
    /// The first answer must keep the only available copy. The second may remove it, without fetching a file.
    private func checkKeepingDownload(removingDownload: Bool) throws {
        let (store, book, other, host, finder) = try duplicateRemovalFixture(syncing: true)
        let storeID = UUID()
        /// A sync placeholder lists no files until the first download.
        func leaveInCloud(_ row: Book) throws {
            let pointer = StorePointer(formatVersion: SyncFormats.currentVersion, storeID: storeID,
                                       bookID: row.id, manifest: "manifest", uploaded: nil, files: [])
            try StoreFetch.write(pointer, in: row.tmbDirectory)
        }
        if removingDownload {
            try FileManager.default.removeItem(at: book.bookFileURL)
            try leaveInCloud(book)
        }
        try leaveInCloud(other)
        XCTAssertFalse(BookFileReading.hasContent(other, syncIsOn: false), "The old pointer alone cannot bring a file with sync off")
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        let question = try XCTUnwrap(finder.pendingRemoval)
        finder.dropPendingRemoval()
        try FileManager.default.removeItem(at: other.tmbDirectory.appendingPathComponent(StorePointer.fileName))
        finder.confirm(question)
        XCTAssertEqual(finder.removalOutcome, .failure(DuplicateFinderWording.noFilesToKeep(in: "Venice")))
        XCTAssertEqual(host.library.books.map(\.id), [book.id, other.id])
        XCTAssertTrue(try store.entries().isEmpty)

        try leaveInCloud(other)
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        finder.confirm(try XCTUnwrap(finder.pendingRemoval))
        XCTAssertEqual(host.library.books.map(\.id), [other.id])
        XCTAssertEqual(try store.entries().first?.record?.book.id, book.id)
        XCTAssertEqual(StoreFetch.pointer(in: other.tmbDirectory)?.bookID, other.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.filePath))
    }

    /// A title can still match a row whose file is gone. Keep the working copy, even if the file disappears
    /// after the question opens. Selecting the empty row instead removes only that row.
    func testDuplicateFinderCannotLeaveOnlyAMissingFile() throws {
        var said: [String] = []
        let (store, book, other, host, finder) = try duplicateRemovalFixture(syncing: false) { said.append($0) }
        try FileManager.default.copyItem(at: book.bookFileURL, to: other.bookFileURL)
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        let question = try XCTUnwrap(finder.pendingRemoval)
        finder.dropPendingRemoval()
        try FileManager.default.removeItem(at: other.bookFileURL)

        finder.confirm(question)

        XCTAssertEqual(said, ["Nothing was removed. In the group “Venice”, keep a copy whose files are here or can be downloaded."])
        XCTAssertEqual(host.library.books.count, 2)
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), Data("Edited text".utf8))
        XCTAssertEqual(host.bookByID(book.id)?.bookmarks, book.bookmarks)

        finder.selectedForRemoval = [other.id]
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
        finder.confirm(try XCTUnwrap(finder.pendingRemoval))
        XCTAssertEqual(host.library.books.map(\.id), [book.id])
        XCTAssertEqual(try store.entries().first?.record?.book.id, other.id)
    }

    /// A missing package loses no more data. Its row and notes return
    /// after an interrupted removal and the listener hears what is missing.
    func testRemoveAndRecoverRowWhosePackageWasAlreadyMissing() throws {
        let (store, book, folder) = try removalFixture(current: true)
        try FileManager.default.removeItem(at: book.tmbDirectory)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        var previous = host.library
        let id = try store.put(book, folderID: folder.id, retention: .month)
        try store.reconcile(&previous)?()
        XCTAssertTrue(previous.books.isEmpty)
        host.library = previous
        let entry = try XCTUnwrap(store.entries().first)
        XCTAssertEqual(entry.id, id)
        XCTAssertTrue(entry.missingFile)
        XCTAssertTrue(RecentlyDeletedWording.row(entry, at: Date()).contains(RecentlyDeletedWording.missing))
        XCTAssertEqual(host.recoverBooks([entry]), ["Recovered “Venice” in Travel. The book file was already missing."])
        XCTAssertEqual(host.bookByID(book.id)?.bookmarks, book.bookmarks)
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.filePath))
    }

    /// After a restore the row of a book without its package names its
    /// file where the app's folder was before. The row goes all the same,
    /// by hand or since another device removed the book (B173), and can be
    /// recovered. It once stayed for good, and could not be opened either.
    func testARestoredRowWithoutItsPackageCanBeRemoved() throws {
        for fromSync in [false, true] {
            let (store, whole, folder) = try removalFixture(current: true)
            try FileManager.default.removeItem(at: whole.tmbDirectory)
            var book = whole
            book.filePath = "/Users/reader/An Earlier Folder/Library/Travel/Venice.tmb/Text/book.txt"
            let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
            host.recentlyDeleted = RecentlyDeletedBooks()
            let outcome = host.removeBooksAndDeleteReturningOutcome([book], fromSync: fromSync)
            XCTAssertTrue(outcome.succeeded, outcome.message ?? "")
            XCTAssertTrue(host.library.books.isEmpty)
            let entry = try XCTUnwrap(store.entries().first)
            XCTAssertEqual(host.recoverBooks([entry]), ["Recovered “Venice” in Travel. The book file was already missing."])
            XCTAssertEqual(host.bookByID(book.id)?.bookmarks, book.bookmarks)
        }
    }
}

extension PhoneLibraryEditTests {
    /// A sync can remove the other owner while the single-book alert is
    /// open. The answer cannot authorize moving the package or syncing it.
    func testSharedPhoneQuestionRefusesWhenTheOtherBookGoes() throws {
        let (_, book, folder) = try removalFixture(current: true)
        let other = book.withID(UUID())
        let host = PhoneLibraryFixture.model(books: [book, other], folders: [folder])
        let sharing = host.removalSharing([book])
        host.library.removeBook(id: other.id)
        var changed = false
        host.whenReadyForPhoneRemoval(
            of: book, sharing: sharing, syncWhenAsked: true, syncIsOn: { true }, changed: { changed = true }
        ) { XCTFail("Moved the sole copy") }
        XCTAssertTrue(changed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
    }

    /// Only the last owner can return with the package. A crash just after
    /// its move must not bring the first two back as rows with no files.
    func testRemovingThreeOwnersCheckpointsBeforeMovingAndRecoversOne() throws {
        let (store, last, folder) = try removalFixture(current: true)
        let first = last.withID(UUID()), second = last.withID(UUID())
        let host = PhoneLibraryFixture.model(books: [first, second, last], folders: [folder])
        let bin = RecentlyDeletedBooks()
        host.recentlyDeleted = bin
        var checkpoint: Library?
        bin.saveIndex = { index in
            guard !index.books.isEmpty else { return false } // Quit before the final save.
            XCTAssertTrue(FileManager.default.fileExists(atPath: last.filePath))
            checkpoint = index
            return true
        }
        let outcome = host.removeBooksAndDeleteReturningOutcome([first, second, last])
        XCTAssertTrue(outcome.succeeded)
        XCTAssertFalse(try XCTUnwrap(outcome.message).contains(RemovalText.filesAreShared))
        var restarted = try XCTUnwrap(checkpoint)
        XCTAssertEqual(restarted.books.map(\.id), [last.id])
        let finish = try store.reconcile(&restarted)
        XCTAssertTrue(restarted.books.isEmpty)
        try finish?()
        let entry = try XCTUnwrap(store.entries().first)
        XCTAssertEqual(try store.recover(entry.id, into: &restarted)?.id, last.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: last.filePath))
    }

    /// A full disk leaves the last row together with its file.
    func testSharedPackageStaysWhenEarlierRemovalsCannotBeSaved() throws {
        let (store, book, folder) = try removalFixture(current: true)
        let other = book.withID(UUID())
        let host = PhoneLibraryFixture.model(books: [book, other], folders: [folder])
        let bin = RecentlyDeletedBooks()
        host.recentlyDeleted = bin
        bin.saveIndex = { _ in false }
        XCTAssertFalse(host.removeBooksAndDeleteReturningOutcome([other, book]).succeeded)
        XCTAssertEqual(host.library.books.map(\.id), [book.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
        XCTAssertTrue(try store.entries().isEmpty)
    }

    /// Two books can share one package, and the iPhone could delete neither,
    /// by hand or by sync (B322). The first goes without the files, so not
    /// to Recently Deleted, and the question says so. The last goes there
    /// with them.
    func testOneOfTwoBooksOfAPackageGoesWithoutItsFiles() throws {
        for fromSync in [false, true] {
            let (store, book, folder) = try removalFixture(current: true)
            var other = book.withID(UUID())
            other.title = "Venice by Night"
            let host = PhoneLibraryFixture.model(books: [book, other], folders: [folder])
            host.recentlyDeleted = RecentlyDeletedBooks()
            XCTAssertEqual(
                PhoneLibraryAlert.removal(other).message(syncIsOn: false, in: host),
                "“Venice by Night” will be removed from the library. " + PhoneRowWording.removalReach(syncIsOn: false)
                    + " The reading position and bookmarks of “Venice by Night” will be deleted."
                    + " The files will stay because another book in your library uses them."
            )
            let both = PhoneLibraryRemoval(books: [book, other], syncIsOn: false)
            let together = PhoneLibraryAlert.selection(both).message(syncIsOn: false, in: host)
            XCTAssertTrue(together.contains(RemovalText.losesPlaces(book.title)))
            XCTAssertTrue(together.contains(RecentlyDeletedWording.warning(RecentlyDeletedBooks.retention)))
            let synced = PhoneLibraryAlert.removal(other).message(syncIsOn: true, in: host)
            XCTAssertTrue(synced.contains("Only this device removes “Venice by Night”. Sync may bring it back."))
            XCTAssertFalse(synced.contains("deleted on your other devices"))
            XCTAssertFalse(synced.contains("Recently Deleted"))

            XCTAssertEqual(
                host.removeBooksAndDeleteReturningOutcome([other], fromSync: fromSync),
                .success("Removed “Venice by Night” from the library. " + RemovalText.filesAreShared)
            )
            XCTAssertEqual(host.library.books.map(\.id), [book.id])
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
            XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.bookID, book.id)
            XCTAssertTrue(try store.entries().isEmpty)

            XCTAssertTrue(host.removeBooksAndDeleteReturningOutcome([book], fromSync: fromSync).succeeded)
            XCTAssertFalse(FileManager.default.fileExists(atPath: book.filePath))
            XCTAssertEqual(try store.entries().map { $0.record?.book.id }, [book.id])
        }
    }
}

extension PhoneLibraryEditTests {
    /// Duplicates and single removals use the same last check after
    /// closing a reader. A refusal names the action that can clear it.
    func testRemovalExplainsAnOpenBookAndStorageFailures() throws {
        let (store, book, folder) = try removalFixture(current: true)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        host.audioEditActivity.setOpenInReader(book.id, true)
        defer { host.audioEditActivity.setOpenInReader(book.id, false) }
        let refusal = DuplicateRemoval.remove([book.id], from: host)
        XCTAssertFalse(refusal.succeeded)
        XCTAssertTrue(refusal.message?.contains("open in a reader") == true, "\(refusal)")
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertEqual(RecentlyDeletedWording.problem(POSIXError(.ENOSPC)), ImportFailure.outOfSpaceDescription)
        XCTAssertTrue(RecentlyDeletedWording.problem(POSIXError(.ENOTEMPTY)).contains("Recently Deleted"))
    }
}

extension PhoneLibraryEditTests {
    /// No second owner for a feed ID or a missing package, even if the
    /// folder contains no conflicting directory at the time of recovery.
    func testRecoveryWaitsForMergeAndRespectsOtherOwners() throws {
        let (store, book, folder) = try removalFixture(current: true)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
        let bin = RecentlyDeletedBooks()
        host.recentlyDeleted = bin
        host.removeBooksAndDelete([book])
        let entries = try store.entries()
        let entry = try XCTUnwrap(entries.first)
        bin.applyingSync = true
        XCTAssertTrue(host.recoverBooks(entries).contains(RecentlyDeletedWording.syncing))
        bin.applyingSync = false
        var episode = book
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "discussion")
        var shelved = Library(feedShelf: FeedShelf(rows: [episode]))
        XCTAssertNil(try store.recover(entry.id, into: &shelved))
        var owner = PhoneLibraryFixture.book("Other", in: folder.name)
        owner.tmbDirectoryName = book.tmbDirectoryName
        var index = Library(books: [owner], folders: [folder])
        XCTAssertThrowsError(try store.recover(entry.id, into: &index))
        XCTAssertEqual(try store.entries().first?.record?.book.id, book.id)
    }
}

extension PhoneLibraryEditTests {
    /// An unindexed package is not one of the books the confirmation
    /// named. It may be the only surviving copy of an interrupted import.
    func testDeleteEverythingDoesNotUnlinkAnUnlistedPackage() throws {
        let (store, book, folder) = try removalFixture(current: true)
        let other = book.tmbDirectory.deletingLastPathComponent().appendingPathComponent("Import.tmb")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        let file = other.appendingPathComponent("book.txt")
        try Data("original".utf8).write(to: file)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        host.removeFolderAndEverything(folder)
        XCTAssertEqual(try Data(contentsOf: file), Data("original".utf8))
        XCTAssertEqual(host.library.folders, [folder])
        XCTAssertTrue(host.showError)
        XCTAssertEqual(try store.entries().first?.record?.book.id, book.id)
    }
}

extension PhoneLibraryEditTests {
    /// Moving the package must not dismiss a failed record write.
    func testUnsavedRecordHoldsRemovalUntilRetrySucceeds() throws {
        let (store, book, folder) = try removalFixture(current: true)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        let center = PersistenceFailureCenter.shared
        center.recordFailure(.bookRecord(bookID: book.id, title: book.title),
                             path: book.filePath, error: CocoaError(.fileWriteOutOfSpace))
        defer { center.withdraw(.book(book.id)) }
        XCTAssertFalse(host.removeBooksAndDeleteReturningOutcome([book]).succeeded)
        XCTAssertTrue(center.unsavedFailures().contains { $0.key == .book(book.id) })
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertEqual(host.library.books, [book])
        center.recordSuccess(.book(book.id))
        XCTAssertTrue(host.removeBooksAndDeleteReturningOutcome([book]).succeeded)
        XCTAssertEqual(try store.entries().first?.record?.book, book)
    }
}

extension PhoneLibraryEditTests {
    /// A large sync needs one durable index at the rename boundary.
    func testSyncCommitsPhoneRemovalsInOneBatch() async throws {
        let (store, book, folder) = try removalFixture(current: true)
        var other = PhoneLibraryFixture.book("Travel Notes", in: folder.name)
        other.tmbDirectoryName = "Notes.tmb"
        other.filePath = other.tmbDirectory.appendingPathComponent("notes.txt").path
        try FileManager.default.createDirectory(at: other.tmbDirectory, withIntermediateDirectories: false)
        let host = PhoneLibraryFixture.model(books: [book, other], folders: [folder])
        let bin = RecentlyDeletedBooks()
        host.recentlyDeleted = bin
        var counts: [Int] = []
        bin.saveIndex = { index in
            counts.append(index.books.count)
            return LibraryPersistenceService.saveAndWait(index)
        }
        let keys = [book, other].map { SyncKey.book($0.id, .presence) }
        let changes = SyncTestFixtures.registers(keys.map { SyncTestFixtures.entry($0, .null, wall: 8) })
        let incoming = SyncMerge.apply(changes, to: host.library, voices: nil)
        let applied = await host.applySync(incoming, from: host.library)
        XCTAssertTrue(keys.allSatisfy { applied.contains($0) })
        XCTAssertEqual(counts, [0])
        XCTAssertEqual(try store.entries().count, 2)
    }
}

extension PhoneLibraryEditTests {
    /// A second command sees a sole owner in memory. If the first command
    /// failed to save, a restart would still see two. A receipt for the
    /// second can settle only its own row.
    func testDeleteFolderWaitsForTheEarlierOwnersIndexWrite() throws {
        let (store, book, folder) = try removalFixture(current: true)
        var other = PhoneLibraryFixture.book("Another edition", in: folder.name)
        other.tmbDirectoryName = book.tmbDirectoryName
        other.filePath = book.filePath
        let host = PhoneLibraryFixture.model(books: [book, other], folders: [folder])
        let bin = RecentlyDeletedBooks()
        host.recentlyDeleted = bin
        // Both the handover write and the retry in Delete Folder fail.
        let center = PersistenceFailureCenter.shared
        defer { center.withdraw(.libraryIndex) }
        bin.saveIndex = { _ in
            center.recordFailure(.libraryIndex, path: TextMouthPaths.libraryIndexFile.path, error: CocoaError(.fileWriteOutOfSpace))
            return false
        }
        XCTAssertTrue(host.removeBooksAndDeleteReturningOutcome([book]).succeeded)
        XCTAssertEqual(host.library.books, [other])
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertTrue(center.unsavedFailures().contains { $0.key == .libraryIndex })
        host.removeFolderAndEverything(folder)
        XCTAssertEqual(host.library.books, [other])
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))

        bin.saveIndex = LibraryPersistenceService.saveAndWait
        host.removeFolderAndEverything(folder)
        XCTAssertTrue(host.library.books.isEmpty)
        XCTAssertEqual(try store.entries().map { $0.record?.book.id }, [other.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.filePath))
    }
}

extension PhoneLibraryEditTests {
    /// A sync removal or a reimport can land with the question open.
    func testSingleRemovalOnlyAcceptsTheBookThatWasNamed() {
        let book = PhoneLibraryFixture.book("Guide")
        let host = PhoneLibraryFixture.model(books: [book])
        var current = book
        current.readingPosition = ReadingPosition(characterOffset: 12)
        host.library.books = [current]
        XCTAssertEqual(host.confirmedPhoneBook(book), current)
        current.md5Hash = "replacement"
        host.library.books = [current]
        XCTAssertNil(host.confirmedPhoneBook(book))
        host.library.books = []
        XCTAssertNil(host.confirmedPhoneBook(book))
    }
}

// MARK: - No step loses a removed book (FR103's loss check)

extension PhoneLibraryEditTests {
    /// The app ends halfway through writing that a book is on its way back.
    /// The whole copy must still be a book that can be recovered, not a
    /// damaged one that can only be erased.
    func testReceiptCutShortLeavesTheBookRecoverable() throws {
        let (store, book, folder) = try removalFixture()
        let id = try store.put(book, folderID: folder.id, retention: .month)
        try store.commit(id)
        var index = Library(folders: [folder])
        var batch = RecentlyDeleted.Recovery(index)
        XCTAssertThrowsError(try store.recover(id, in: &batch) { data, url in
            try data.prefix(data.count / 2).write(to: url)
            throw CancellationError()
        })
        try store.reconcile(&index)?()
        XCTAssertEqual(try store.entries().map(\.record?.book), [book])
        XCTAssertEqual(try store.recover(id, into: &index), book)
        try store.finish(id)
        XCTAssertTrue(try store.entries().isEmpty)
    }

    /// The date is a year ahead for a day, as after someone sets it by hand
    /// or restores an old backup. Every deadline is past at that one look,
    /// which must erase nothing, nor shorten what is left once it is right.
    func testOneLookAtAWrongClockErasesNothing() throws {
        let (store, book, folder) = try removalFixture()
        let now = Date()
        let week: TimeInterval = 7 * 86_400
        let id = try store.put(book, folderID: folder.id, retention: .week, now: now)
        try store.commit(id)
        func daysLeft(at date: Date) throws -> Int? { try store.entries().first?.record?.daysLeft(at: date) }

        let ahead = now.addingTimeInterval(365 * 86_400)
        try store.erase(id, expiredAt: ahead)
        XCTAssertEqual(try daysLeft(at: ahead), 7, "The list says when it would go")
        try store.erase(id, expiredAt: ahead.addingTimeInterval(86_400))
        XCTAssertEqual(try daysLeft(at: now), 7, "The clock is right again")

        // The wrong date must not count as the first look, either.
        let due = now.addingTimeInterval(week)
        try store.erase(id, expiredAt: due)
        XCTAssertEqual(try daysLeft(at: due), 7)
        try store.erase(id, expiredAt: due.addingTimeInterval(week - 1))
        XCTAssertEqual(try store.entries().map(\.record?.book), [book])
        try store.erase(id, expiredAt: due.addingTimeInterval(week))
        XCTAssertTrue(try store.entries().isEmpty)
    }

    /// Choosing Until I Delete Them says that books stay in Recently Deleted
    /// until they are recovered or deleted. That holds for those already
    /// there. A shorter choice takes no time from them, and what a sweep
    /// noted under it doesn't count once the longer one is over.
    func testLongerChoiceHoldsForBooksAlreadyRemoved() throws {
        let (store, book, folder) = try removalFixture()
        let now = Date()
        let id = try store.put(book, folderID: folder.id, retention: .month, now: now)
        try store.commit(id)
        func daysLeft(_ choice: BookRetention) throws -> Int? {
            try RecentlyDeleted(root: store.root, keeping: choice).entries().first?.record?.daysLeft(at: now)
        }
        XCTAssertEqual(try daysLeft(.week), 30)
        XCTAssertEqual(try daysLeft(.quarter), 90)
        XCTAssertNil(try daysLeft(.indefinitely))
        try store.erase(id, expiredAt: now.addingTimeInterval(31 * 86_400))
        for day in [40.0, 400, 4_000] {
            try RecentlyDeleted(root: store.root, keeping: .indefinitely)
                .erase(id, expiredAt: now.addingTimeInterval(day * 86_400))
        }
        try RecentlyDeleted(root: store.root, keeping: .quarter).erase(id, expiredAt: now.addingTimeInterval(91 * 86_400))
        XCTAssertEqual(try store.entries().map(\.record?.book), [book])
    }

    /// Another device changes the title, a note and the place after the
    /// iPhone removed the book and before either heard of the other. The
    /// copy that lay in Recently Deleted is the older one. Recovering it
    /// brings the book back everywhere, and must not undo what was written
    /// meanwhile.
    func testRecoveredBookKeepsWhatAnotherDeviceWroteMeanwhile() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("sync-recovered-later"))
        var book = SyncTestFixtures.book(title: "Harbor Dues")
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 28, label: "Note")]
        var onMac = Library(books: [book])
        try await world.mac.engine.record(library: onMac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id)
        _ = try await world.sync(world.mac.engine, holding: onMac)
        let removed = try await world.sync(world.phone.engine, holding: Library()).library
        XCTAssertEqual(removed.books.map(\.title), ["Harbor Dues"])

        try await world.phone.engine.record(library: Library())
        onMac.edit(book.id) { row in
            row.title = "Harbor Dues, Revised"
            for place in row.bookmarks.indices { row.bookmarks[place].label = "The longer note" }
            row.readingPosition = ReadingPosition(characterOffset: 900)
        }
        try await world.mac.engine.record(library: onMac)
        // Recovered after the Mac wrote, so the old copy is the later record.
        let recovered = try await world.phone.engine.record(library: removed)
        XCTAssertTrue(recovered.returnsBooks)

        _ = try await world.mac.engine.exchange(in: world.folder)
        let phone = try await world.sync(world.phone.engine, holding: removed).library
        let mac = try await world.sync(world.mac.engine, holding: onMac).library
        for library in [phone, mac] {
            XCTAssertEqual(library.books.map(\.title), ["Harbor Dues, Revised"])
            XCTAssertEqual(library.books.first?.bookmarks.map(\.label), ["The longer note"])
            XCTAssertEqual(library.books.first?.readingPosition?.characterOffset, 900)
        }
    }

    /// A later change on another device keeps a book that the iPhone removed.
    /// It must come back with its note and the text edited here. Put back as
    /// a placeholder, it would have left them in a copy that Recover refuses
    /// while its ID is in the library, and that then expires.
    func testBookPutBackBySyncComesWithItsOwnFiles() async throws {
        let (store, book, folder) = try removalFixture(current: true)
        let host = PhoneLibraryFixture.model(books: [book], folders: [folder])
        host.recentlyDeleted = RecentlyDeletedBooks()
        host.removeBooksAndDelete([book])
        XCTAssertEqual(try store.entries().count, 1)
        let content = SyncValueCoding.json(SyncTestFixtures.content(of: book))
        let winners = SyncTestFixtures.registers([
            SyncTestFixtures.entry(.book(book.id, .content), content, wall: 1, device: "b"),
            SyncTestFixtures.entry(.book(book.id, .presence), .null, wall: 8),
            SyncTestFixtures.entry(.book(book.id, .title), .string("Venice, Revised"), wall: 9, device: "b"),
        ])
        let first = SyncMerge.apply(winners, to: host.library, voices: nil)
        XCTAssertEqual(first.addedBookIDs, [book.id])
        let came = await host.returnRemovedBooks(first.addedBookIDs)
        XCTAssertTrue(came)
        XCTAssertTrue(try store.entries().isEmpty)

        let merge = SyncMerge.apply(winners, to: host.library, voices: nil)
        XCTAssertTrue(merge.addedBookIDs.isEmpty)
        _ = await host.applySync(merge, from: host.library)
        let row = try XCTUnwrap(host.bookByID(book.id))
        XCTAssertEqual(row.title, "Venice, Revised")
        XCTAssertEqual(row.folderPath, folder.name)
        XCTAssertEqual(row.bookmarks.map(\.label), ["Note"])
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: row.filePath)), Data("Edited text".utf8))
        let unknown = await host.returnRemovedBooks([UUID()])
        XCTAssertFalse(unknown)
    }

    /// A book put back without its files and removed again leaves two
    /// copies. The one with the text comes back, though it is the older.
    func testMergeTakesTheCopyThatHoldsTheFiles() throws {
        let (store, book, folder) = try removalFixture()
        let now = Date()
        let whole = try store.put(book, folderID: folder.id, retention: .month, now: now)
        try store.commit(whole)
        let row = try store.put(book, folderID: folder.id, retention: .month, now: now.addingTimeInterval(60))
        try store.commit(row)
        XCTAssertEqual(try store.copies(of: [book.id, UUID()]).map(\.id), [whole])
        XCTAssertTrue(try store.copies(of: [UUID()]).isEmpty)
    }
}

extension PhoneLibraryEditTests {
    /// Count every checked book, a feed item and one in the cloud among
    /// them: the sheet says what isn't downloaded (B187). Only an empty
    /// selection has no Export.
    func testExportCountsFeedItemsAndKeepsListOrder() throws {
        var item = PhoneLibraryFixture.book("Dispatch")
        item.feedLink = FeedBookLink(feedID: UUID(), itemID: "dispatch")
        let own = PhoneLibraryFixture.book("Atlas")
        let library = PhoneLibraryFixture.model(books: [own, item], readingList: [item.id, own.id])
        let rows = PhoneLibraryFixture.rows(of: library, at: LibraryLocation(category: .readingList, folderPath: ""))
        rows.toggleEditing()
        let states = BookCloudStates.shared
        let syncWasOn = states.syncIsOn
        states.setSyncIsOn(true)
        states.record(.inCloud, for: own.id)
        addTeardownBlock { @MainActor in
            states.setSyncIsOn(syncWasOn)
            states.reset()
        }
        XCTAssertNotNil(rows.editBar)
        XCTAssertNil(rows.editBar?.exportTitle)
        XCTAssertTrue(rows.toggleCheck(own.id))
        XCTAssertEqual(rows.editBar?.exportTitle, "Export…")
        XCTAssertTrue(rows.toggleCheck(item.id))
        let bar = try XCTUnwrap(rows.editBar)
        XCTAssertEqual(bar.exportTitle, "Export 2 Books…")
        XCTAssertEqual(try rows.checkedFiles(bar.selected).get().map(\.id), [item.id, own.id])
        library.library.books = [item]
        XCTAssertThrowsError(try rows.checkedFiles(bar.selected).get())
        XCTAssertEqual(rows.editSelection, [item.id])
    }

    /// The same sheet can export again. Replacing a checked book under
    /// the same ID must stop that retry before even one new file is saved.
    func testCheckedExportWritesOneFolderPerBookAndRechecksOnRetry() async throws {
        let source = try makeSandboxDirectory("Edit export inputs")
        let folder = try makeSandboxDirectory("Edit export outputs")
        let books = try ["Atlas", "Venice"].map { title in
            var book = PhoneLibraryFixture.book(title)
            book.filePath = source.appendingPathComponent(title + ".txt").path
            try Data(title.utf8).write(to: book.bookFileURL)
            return book
        }
        let library = PhoneLibraryFixture.model(books: books)
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.toggleEditing()
        rows.selectAll(try XCTUnwrap(rows.editBar))
        let named = try rows.checkedFiles(books).get()
        let model = BookExportModel(
            books: named, library: library, destination: folder, offering: PhoneExportOffer.kinds,
            checkSelection: rows.checkedFiles(_:)
        )
        XCTAssertEqual(model.title, "Export 2 Books")
        await model.load()
        let poster = VoiceOverAnnouncer.poster
        defer { VoiceOverAnnouncer.poster = poster }
        var reports: [String] = []
        VoiceOverAnnouncer.poster = { announcement, _ in reports.append(announcement.message) }
        let first = await model.export()
        XCTAssertEqual(first?.exported.count, 2)
        for book in books {
            let saved = folder.appendingPathComponent(book.title).appendingPathComponent(book.bookFileURL.lastPathComponent)
            XCTAssertEqual(try Data(contentsOf: saved), Data(book.title.utf8))
        }
        XCTAssertEqual(rows.editSelection, Set(books.map(\.id)))
        let success = try XCTUnwrap(model.finishedWords)
        XCTAssertEqual(reports, [success])

        let unchanged = try XCTUnwrap(books.first)
        var replacement = try XCTUnwrap(books.last)
        replacement.md5Hash = "replacement"
        library.library.books = [unchanged, replacement]
        let retry = await model.export()
        XCTAssertNil(retry)
        XCTAssertNil(model.finishedWords)
        XCTAssertEqual(model.summary, PhoneLibraryEditWording.changed)
        XCTAssertEqual(reports, [success, PhoneLibraryEditWording.changed])
        XCTAssertEqual(rows.editSelection, [unchanged.id])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["Atlas", "Venice"])
    }
}

extension PhoneLibraryEditTests {
    /// Count each command's own books, even among downloads under way,
    /// an episode, and books whose files have yet to arrive.
    func testSyncedEditCommandsInMacOrderWithSeparateCounts() {
        let away = PhoneLibraryFixture.book("Tax tables")
        let failed = PhoneLibraryFixture.book("Register")
        let whole = PhoneLibraryFixture.book("Almanac")
        let busy = PhoneLibraryFixture.book("Gazette")
        let waiting = PhoneLibraryFixture.book("Reports")
        var episode = PhoneLibraryFixture.audiobook("Interview")
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "interview")
        let books = [away, busy, whole, waiting, episode, failed]
        let states = BookCloudStates()
        states.record(.inCloud, for: away.id)
        states.record(.downloadFailed("offline"), for: failed.id)
        states.record(.downloading(.notStarted), for: busy.id)
        states.record(.waitingForSync, for: waiting.id)
        let kept = KeptBooks(file: nil)
        kept.setSyncedBooks([busy.id, failed.id])
        let library = PhoneLibraryFixture.model(books: books)
        let commands = LibraryCloudCommands(states: states, kept: kept)
        XCTAssertTrue(commands.syncedSelectionCommands(for: books, in: library).isEmpty)
        states.setSyncIsOn(true)
        XCTAssertTrue(commands.syncedSelectionCommands(for: [], in: library).isEmpty)
        let offered = commands.syncedSelectionCommands(for: books, in: library)
        XCTAssertEqual(offered.map(\.title), [
            "Download 2 Books", "Remove Download of 1 Book",
            "Keep 4 Books on All Devices", "Stop Keeping 2 Books on All Devices",
        ])
        XCTAssertEqual(offered.map { $0.books.map(\.id) }, [
            [away.id, failed.id], [whole.id], [away.id, whole.id, waiting.id, episode.id], [busy.id, failed.id],
        ])
        // An open book has it only where the command closes the reader itself, as on the iPhone (B192).
        library.audioEditActivity.setOpenInReader(whole.id, true)
        defer { library.audioEditActivity.setOpenInReader(whole.id, false) }
        XCTAssertFalse(commands.syncedSelectionCommands(for: books, in: library).contains { $0.kind == .removeDownload })
        library.closesReaders = true
        XCTAssertTrue(commands.syncedSelectionCommands(for: books, in: library).contains { $0.kind == .removeDownload })
    }

    /// A menu cannot follow a moving target. Swap both the keep and
    /// download subsets without changing their sizes or the checks.
    func testSyncCommandsRejectChangedSubsetsAndStaleChecks() throws {
        let a = PhoneLibraryFixture.book("Atlas")
        let b = PhoneLibraryFixture.book("Venice")
        let library = PhoneLibraryFixture.model(books: [a, b])
        let states = BookCloudStates()
        states.setSyncIsOn(true)
        let kept = KeptBooks(file: nil)
        library.cloudCommands = LibraryCloudCommands(states: states, kept: kept)
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.toggleEditing()
        rows.selectAll(try XCTUnwrap(rows.editBar))
        let selected = try XCTUnwrap(rows.editBar?.selected)
        states.record(.inCloud, for: a.id)
        kept.setSyncedBooks([a.id])
        let menu = library.cloudCommands.syncedSelectionCommands(for: selected, in: library)
        XCTAssertEqual(menu.count, 4)
        for command in menu {
            XCTAssertEqual(rows.checkedCloudCommand(command, for: selected, in: library), command)
        }
        states.record(.downloaded, for: a.id)
        states.record(.inCloud, for: b.id)
        kept.setSyncedBooks([b.id])
        for command in menu {
            XCTAssertNil(rows.checkedCloudCommand(command, for: selected, in: library), command.title)
        }
        let current = library.cloudCommands.syncedSelectionCommands(for: selected, in: library)
        let download = try XCTUnwrap(current.first { $0.kind == .download })
        states.setSyncIsOn(false)
        XCTAssertNil(rows.checkedCloudCommand(download, for: selected, in: library))
        states.setSyncIsOn(true)
        XCTAssertEqual(rows.editSelection, [a.id, b.id])
        library.library.books = [b]
        XCTAssertNil(rows.checkedCloudCommand(download, for: selected, in: library), "Even a nontarget check disappeared")
        XCTAssertEqual(rows.editSelection, [b.id])
    }

    /// Run the actual batch against two sandbox packages. Only the one
    /// with a proven copy may lose its contents. The alert says both
    /// outcomes, so there must be no separate completion announcement.
    func testEditRemovalProvesEachCopyAndReportsOnce() async throws {
        let (store, backed, folder) = try removalFixture(current: true)
        var onlyHere = PhoneLibraryFixture.book("Atlas", in: folder.name)
        onlyHere.tmbDirectoryName = "Atlas.tmb"
        let local = onlyHere.packageDirectory(inDataDirectory: store.root)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        onlyHere.filePath = local.appendingPathComponent("book.txt").path
        let original = Data("Only copy".utf8)
        try original.write(to: onlyHere.bookFileURL)
        let backedUp = try BackedUpBooks(
            self, label: "Edit", packages: [backed.id: backed.packageDirectory(inDataDirectory: store.root)]
        )
        let library = PhoneLibraryFixture.model(books: [onlyHere, backed], folders: [folder])
        library.cloudCommands = backedUp.commands
        let rows = PhoneLibraryFixture.rows(of: library, at: LibraryLocation(category: .folders, folderPath: folder.fullPath))
        rows.toggleEditing()
        rows.selectAll(try XCTUnwrap(rows.editBar))
        let books = try XCTUnwrap(rows.editBar?.selected)
        let offered = library.cloudCommands.syncedSelectionCommands(for: books, in: library)
        let removal = try XCTUnwrap(offered.first { $0.kind == .removeDownload })
        XCTAssertEqual(removal.title, "Remove Downloads of 2 Books")
        let command = try XCTUnwrap(rows.checkedCloudCommand(removal, for: books, in: library))
        let poster = VoiceOverAnnouncer.poster
        defer { VoiceOverAnnouncer.poster = poster }
        var reports: [String] = []
        VoiceOverAnnouncer.poster = { announcement, _ in reports.append(announcement.message) }
        let refused = await library.cloudCommands.perform(command, in: library, from: nil)
        rows.rebuild()
        XCTAssertEqual(try Data(contentsOf: onlyHere.bookFileURL), original)
        XCTAssertFalse(backedUp.freed.isHeld(onlyHere))
        XCTAssertTrue(backedUp.freed.isHeld(backed))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backed.filePath))
        XCTAssertEqual(backedUp.states.state(of: backed.id), .inCloud)
        XCTAssertEqual(rows.editSelection, [onlyHere.id, backed.id])
        XCTAssertEqual(refused?.message, LibraryCloudWording.removalFinished(
            removed: [backed.title], refused: [(onlyHere.title, BookCloudError.syncRemoval(.notBackedUp).explanation(in: .iCloudDrive))],
            provider: .iCloudDrive
        ))
        XCTAssertTrue(reports.allSatisfy { $0 == SyncWording.checkingTheCopy }, "\(reports)")
    }
}
