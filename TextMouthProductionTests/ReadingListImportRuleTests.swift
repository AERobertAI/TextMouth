import XCTest
@testable import TextMouth

/// The one rule of which books join the reading list as they are added
/// (FR09, FU64), which the Mac's Library window and the iPhone's Library
/// screen both ask of the view they show: a book added while the Reading
/// List is shown joins its end, a book added anywhere else does not, and a
/// book the import skips as a duplicate joins nothing.
///
/// The rule itself is pure. The books are made through the iPhone's New from
/// Text… hub into `createBookFromText`, the path New from Text… takes on both
/// apps, in a library folder of its own,
/// with the library index put back afterwards as `PhoneNewFromTextImportTests`
/// does; the files the Files picker and Add from URL… hand over end in the
/// same `addImportedBooksToReadingList`, which `ImportDecisionFlowTests`
/// covers for them. One file serves the Mac's hosted bundle and the iPhone's
/// unit bundle. Nothing here plays, speaks aloud, or reaches the network.
final class ReadingListImportRuleTests: XCTestCase {
    /// The library index of the test root, put back after each test.
    private var sandbox: LibraryIndexSandbox!
    /// The library folder this test's books go in.
    private var folderPath: String!

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        folderPath = "Reading List Adds \(UUID().uuidString.prefix(8))"
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
        if let folderPath {
            try? FileManager.default.removeItem(
                at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
            )
        }
    }

    // MARK: - Fixtures

    /// How long a text's import may take before its test fails, in seconds.
    private static let patience: TimeInterval = 20

    /// A library with no services running and no book.
    @MainActor
    private func emptyLibrary() -> LibraryViewModel {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        return model
    }

    /// Makes a book of `text` titled `title` in the test's folder, as the
    /// iPhone's New from Text… does while `location` is shown: the location's
    /// own rule says whether the book joins the reading list, the hub carries
    /// the answer from the screen's opening to the book's making, and the
    /// Mac's path makes the book.
    @MainActor
    private func addText(_ text: String, titled title: String, at location: LibraryLocation, to library: LibraryViewModel) {
        let hub = PhoneNewFromTextHub()
        hub.request(folderPath: folderPath, addsToReadingList: location.addsImportedBooksToReadingList)
        hub.showRequested()
        waitForMainQueueTurn()
        guard let screen = hub.model else { return XCTFail("The screen never opened") }
        screen.title = title
        screen.text = text
        hub.add(screen)
        XCTAssertTrue(hub.screenClosed(in: library), "The closed screen set no book going")
    }

    // MARK: - The Rule

    /// Of the views, only the Reading List adds what it is shown to the
    /// reading list: not Folders, All Items, Unopened, Recently Opened, nor
    /// Feeds, and not a view the listener made.
    func testOnlyTheReadingListAddsToTheReadingList() {
        for category in LibraryCategory.allCases {
            let location = LibraryLocation(category: category, folderPath: "Notes")
            XCTAssertEqual(
                location.addsImportedBooksToReadingList, category == .readingList,
                "\(category.rawValue) gave the wrong answer"
            )
        }
        let feeds = LibraryViewDefinition.shipped(.feeds)
        XCTAssertNotNil(feeds, "The Feeds view is shipped")
        XCTAssertEqual(feeds?.addsImportedBooksToReadingList, false)
        let custom = LibraryViewDefinition(
            id: .custom(UUID()), name: "Short Reads", visibility: .always, filter: LibraryViewFilter(lists: [.books])
        )
        XCTAssertFalse(custom.addsImportedBooksToReadingList)
        XCTAssertFalse(LibraryLocation(view: custom, folderPath: "").addsImportedBooksToReadingList)
    }

    /// The location and its view agree, so the Mac's views, which hold a
    /// view, and the iPhone's rows, which hold a location, cannot differ.
    func testALocationAnswersAsItsViewDoes() {
        for category in LibraryCategory.allCases {
            let view = LibraryViewDefinition.shipped(category)
            XCTAssertEqual(
                LibraryLocation(view: view, folderPath: "").addsImportedBooksToReadingList,
                view.addsImportedBooksToReadingList
            )
        }
    }

    // MARK: - The Books

    /// A book added while the Reading List is shown is on the list, at its
    /// end, after the book that was there; one added elsewhere is not.
    @MainActor
    func testABookAddedAtTheReadingListJoinsItAndOneAddedElsewhereDoesNot() throws {
        let library = emptyLibrary()
        let atList = LibraryLocation(category: .readingList, folderPath: "")
        let inFolders = LibraryLocation(category: .folders, folderPath: folderPath)

        addText("Tide tables for the north shore.", titled: "North Tides", at: atList, to: library)
        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 1 }, "The first book was never added")
        addText("Knots, and what each one is for.", titled: "Knot Notes", at: inFolders, to: library)
        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 2 }, "The second book was never added")
        addText("Charts of the shallows.", titled: "Shoal Charts", at: atList, to: library)
        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 3 }, "The third book was never added")

        XCTAssertEqual(library.readingListBooks.map(\.title), ["North Tides", "Shoal Charts"])
        XCTAssertFalse(library.readingListBooks.contains { $0.title == "Knot Notes" })
    }

    /// A book skipped as a duplicate joins nothing: the copy the question
    /// discards is not on the list, and the book already there stays once.
    @MainActor
    func testADuplicateSkippedAtTheReadingListJoinsNothing() throws {
        let library = emptyLibrary()
        let atList = LibraryLocation(category: .readingList, folderPath: "")
        let text = "The same words, added twice."

        addText(text, titled: "First Copy", at: atList, to: library)
        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 1 }, "The first book was never added")
        let first = try XCTUnwrap(library.library.books.first)
        addText(text, titled: "Second Copy", at: atList, to: library)
        XCTAssertTrue(eventually(within: Self.patience) { !library.importDecisions.isEmpty }, "No duplicate question was asked")
        XCTAssertEqual(library.readingList.bookIDs, [first.id], "The copy joined before its question was answered")

        // Cancel discards the new copy: no second book, and nothing joins.
        library.answerImportDecision(try XCTUnwrap(library.importDecisions.current).id, with: .cancel)
        waitForMainQueueTurn()

        XCTAssertEqual(library.library.books.count, 1)
        XCTAssertEqual(library.readingList.bookIDs, [first.id])
    }
}
