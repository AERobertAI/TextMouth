import XCTest
@testable import TextMouth

/// `PhoneLibraryChoices`: what the Library view and Sort sheets offer, which
/// is current, and the Mac's words for each.
@MainActor
final class PhoneLibraryChoicesTests: XCTestCase {
    /// In a folder with subfolders, Sort offers the six fields, the direction,
    /// and Apply Sort to All Subfolders, with the shown field current.
    func testSortInAFolderWithSubfolders() {
        let location = LibraryLocation(category: .folders, folderPath: "Fiction")
        let sort = LibrarySortState(restoring: FolderSortSetting(sortField: .author, sortAscending: true))

        let choices = PhoneLibraryChoices.sortChoices(at: location, sort: sort, hasSubfolders: true)

        XCTAssertEqual(
            choices.map(\.label),
            ["Title", "Author", "Date Added", "Last Opened", "File Size", "Manual Order", "Sort Descending", "Apply Sort to All Subfolders"]
        )
        XCTAssertTrue(choices.allSatisfy(\.isEnabled))
        XCTAssertEqual(PhoneLibraryChoices.currentSortChoice(at: location, sort: sort), .field(.author))
        XCTAssertEqual(PhoneLibraryChoices.sortLabel(at: location, sort: sort), "Sort books by Author, ascending")
    }

    /// In Manual Order the direction is dimmed, with the Mac's hint; a view
    /// other than Folders never offers Apply Sort to All Subfolders.
    func testManualOrderDimsTheDirection() throws {
        let location = LibraryLocation(category: .allItems, folderPath: "")
        let sort = LibrarySortState(restoring: FolderSortSetting(sortField: .manual, sortAscending: true))

        let choices = PhoneLibraryChoices.sortChoices(at: location, sort: sort, hasSubfolders: true)

        let direction = try XCTUnwrap(choices.first { $0.id == .reverseDirection })
        XCTAssertFalse(direction.isEnabled)
        XCTAssertEqual(direction.hint, "Manual order has no direction")
        XCTAssertFalse(choices.contains { $0.id == .applyToSubfolders })
    }

    /// The Reading List offers its one order, current, under the Mac's words.
    func testTheReadingListsOneOrder() {
        let location = LibraryLocation(category: .readingList, folderPath: "")
        let sort = LibrarySortState(restoring: location.defaultSortSetting)

        let choices = PhoneLibraryChoices.sortChoices(at: location, sort: sort, hasSubfolders: false)

        XCTAssertEqual(choices.map(\.label), ["Reading List Order"])
        XCTAssertEqual(PhoneLibraryChoices.currentSortChoice(at: location, sort: sort), .readingListOrder)
        XCTAssertEqual(PhoneLibraryChoices.sortLabel(at: location, sort: sort), "Sort books by Reading List Order")
        XCTAssertEqual(
            PhoneLibraryChoices.choose(.readingListOrder, at: location, in: PhoneLibraryFixture.model(books: [])),
            "Sorted by Reading List Order"
        )
    }

    // MARK: - The Reading List's Options (FR88)

    /// Reading List Options is offered at the Reading List alone, as the Mac
    /// shows its options bar there: in no other view, and in no folder.
    func testTheReadingListsOptionsAreOfferedAtTheReadingListAlone() {
        for category in LibraryCategory.allCases {
            XCTAssertEqual(
                PhoneReadingListOptions.areOffered(at: LibraryLocation(category: category, folderPath: "")),
                category == .readingList,
                "\(category)"
            )
        }
        XCTAssertFalse(PhoneReadingListOptions.areOffered(at: LibraryLocation(category: .folders, folderPath: "Fiction")))
    }

    /// The row says its name, what it does, and, as its value, what a book
    /// opened from the list does when it ends, in the Mac's words for each
    /// choice; a list starts at Play the book below.
    func testTheReadingListsOptionsRowSaysTheChoiceInForce() {
        XCTAssertEqual(PhoneReadingListOptions.title, "Reading List Options")
        XCTAssertEqual(
            PhoneReadingListOptions.hint,
            "Chooses what a book opened from the list does when it ends, and whether finished books are skipped or removed."
        )
        XCTAssertEqual(PhoneReadingListOptions.value(for: ReadingList()), "Play the book below")
        let values: [ReadingList.Continuation: String] = [
            .playBookBelow: "Play the book below", .playBookAbove: "Play the book above", .stop: "Stop",
        ]
        for continuation in ReadingList.Continuation.allCases {
            var list = ReadingList()
            list.continuation = continuation
            XCTAssertEqual(PhoneReadingListOptions.value(for: list), values[continuation], "\(continuation)")
            XCTAssertEqual(PhoneReadingListOptions.value(for: list), continuation.title)
        }
    }

    /// The sheet's words are the Mac's options bar's, but for the one hint
    /// that names a window, which the iPhone has not: its form names the
    /// reader, and the Mac's stays as it was.
    func testTheReadingListsOptionsUseTheMacsWords() {
        XCTAssertEqual(ReadingListWording.continuationLabel, "When a book ends")
        XCTAssertEqual(ReadingListWording.skipFinishedLabel, "Skip finished books")
        XCTAssertEqual(ReadingListWording.removeFinishedLabel, "Remove books when finished")
        XCTAssertEqual(ReadingListWording.removeFinishedHint(isPhone: false), ReadingListWording.removeFinishedHint)
        XCTAssertEqual(
            ReadingListWording.removeFinishedHint(isPhone: true),
            "Takes each finished book off the list when its reader moves on or closes. Books finished before you turn it on stay."
        )
        XCTAssertFalse(ReadingListWording.removeFinishedHint(isPhone: true).contains("window"))
    }

    /// The choices are saved by the library's own setters, which the sheet
    /// calls, each at once and each leaving the others as they were.
    func testEachOfTheReadingListsChoicesIsSavedWithTheList() {
        let model = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Emma")])
        XCTAssertEqual(model.readingList.continuation, .playBookBelow)
        XCTAssertTrue(model.readingList.skipsFinished)
        XCTAssertFalse(model.readingList.removesFinished)

        model.setReadingListRemovesFinished(true)
        XCTAssertTrue(model.readingList.removesFinished)
        model.setReadingListContinuation(.stop)
        XCTAssertEqual(model.readingList.continuation, .stop)
        model.setReadingListSkipsFinished(false)
        XCTAssertFalse(model.readingList.skipsFinished)

        XCTAssertTrue(model.readingList.removesFinished, "another choice undid it")
        XCTAssertEqual(PhoneReadingListOptions.value(for: model.readingList), "Stop")
    }

    /// The sheet offers the views the Mac's pop-up offers: with no feed, no
    /// Feeds view, since a view shown when applicable lists something; the
    /// phone filters none of them out any more (FR53).
    func testWithNoFeedTheSheetOffersWhatTheMacOffers() {
        let model = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Emma")])
        let list = LibraryViewDefinitionList.shipped
        // The library's own engine, which was never started and so holds no feed.
        let center = model.feeds

        let offered = PhoneLibraryChoices.views(in: model, list: list, current: .category(.folders), center: center)

        XCTAssertEqual(offered.map(\.id), model.offeredViews(in: list, current: .category(.folders), center: center).map(\.id))
        XCTAssertFalse(offered.contains { $0.id == .feeds }, "a Feeds view with no feed to list was offered")
        XCTAssertTrue(offered.contains { $0.id == .category(.allItems) })
    }
}
