import XCTest
@testable import TextMouth

/// Exercise the iPhone's actual list and command inputs on both platforms.
@MainActor
final class PhoneLibraryEditTests: XCTestCase {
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
        XCTAssertEqual(rows.editBar?.listed, [])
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
        XCTAssertEqual(rows.currentSelection(matching: [replaced])?.first?.md5Hash, "different")
        rows.endEditing()
        XCTAssertNil(rows.currentSelection(matching: [replaced]))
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
            for state in [BookCloudState.inCloud, .downloading(progress), .downloadFailed("offline"), .waitingForSync] {
                XCTAssertEqual(refusal(state), LibraryCloudWording.notDownloaded(titles: [book.title]))
            }
            XCTAssertNil(refusal(nil))
            XCTAssertNil(refusal(.local))
            XCTAssertNil(refusal(.downloaded, transcribing: UUID(), exporting: [UUID()]))
            XCTAssertEqual(refusal(nil, transcribing: book.id), TranscriptionError.busy(book.title).localizedDescription)
            XCTAssertEqual(refusal(nil, exporting: [book.id]), TextEncodingWording.exportingRefusal(bookTitle: book.title))
        }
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
        XCTAssertEqual(feed.question.deleteButtonTitle, "Delete Download")
        XCTAssertEqual(feed.message, FeedDownloadRemovalWording(.deletePermanently, items: [episode]).confirmationMessage)
        let own = PhoneLibraryRemoval(books: [book, other], syncIsOn: false)
        XCTAssertEqual(own.question.title, "Remove 2 Books?")
        XCTAssertEqual(own.question.deleteButtonTitle, PhoneRowWording.removalDeleteButton)
        XCTAssertTrue(own.message.contains("deleted permanently"), own.message)
        XCTAssertTrue(own.message.contains(PhoneRowWording.removalReach(count: 2, syncIsOn: false)), own.message)
        let mixed = PhoneLibraryRemoval(books: [book, other, episode], syncIsOn: true)
        XCTAssertEqual(mixed.question.title, "Remove 3 Books?")
        XCTAssertTrue(mixed.message.contains(PhoneRowWording.removalReach(count: 2, syncIsOn: true)), mixed.message)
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
