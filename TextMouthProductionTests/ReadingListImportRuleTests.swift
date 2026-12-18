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

    /// Keep the index and each test's books separate from other tests.
    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        folderPath = "Reading List Adds \(UUID().uuidString.prefix(8))"
    }

    /// Restore the index and remove only the folder made for this test.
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

    /// Keep only the list's announcements. Import progress can also speak.
    @MainActor
    private func listMessages(since start: Int) -> [String] {
        VoiceOverAnnouncer.recordedAnnouncements.dropFirst(start).map(\.message).filter { $0.contains("reading list") }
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

    /// A call omitting the list argument can still compile and import a
    /// book. Check the private SwiftUI actions that the model tests cannot
    /// drive without presenting system panels. Ignore wrapping and spacing.
    func testLibraryActionsPassTheShownViewToEachImport() throws {
        let routes = [
            ("Views/ContentView.swift", [
                "addingToReadingList: shownView.addsImportedBooksToReadingList",
                "let addsToReadingList = shownView.addsImportedBooksToReadingList",
                "addingToReadingList: addsToReadingList"
            ]),
            ("Views/Library/LibraryView.swift", [
                "addingToReadingList: location.addsImportedBooksToReadingList",
                "addsToReadingList: location.addsImportedBooksToReadingList"
            ]),
            ("Views/Library/AddFromURLSheet.swift", [
                "folderPath: folderPath, addsToReadingList: addsToReadingList"
            ]),
            ("Platform/iOS/Views/Library/PhoneLibraryView.swift", [
                "showAddToLibrary(at: rows.location)"
            ]),
            ("Platform/iOS/Services/PhoneImportCopier.swift", [
                "addToLibraryFolder = PhoneAddToLibraryRequest(location: location)",
                "destination: .library(request)",
                "importWithoutOpening(copies, into: library, for: request)"
            ])
        ]
        for (path, arguments) in routes {
            let source = try String(contentsOf: AppSourceFile.folder.appendingPathComponent(path), encoding: .utf8)
            let compact = source.filter { !$0.isWhitespace }
            for argument in arguments {
                XCTAssertTrue(compact.contains(argument.filter { !$0.isWhitespace }), "\(path) lost \(argument)")
            }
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

        let start = VoiceOverAnnouncer.recordedAnnouncements.count
        addText("Tide tables for the north shore.", titled: "North Tides", at: atList, to: library)
        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 1 }, "The first book was never added")
        addText("Knots, and what each one is for.", titled: "Knot Notes", at: inFolders, to: library)
        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 2 }, "The second book was never added")
        addText("Charts of the shallows.", titled: "Shoal Charts", at: atList, to: library)
        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 3 }, "The third book was never added")

        XCTAssertEqual(library.readingListBooks.map(\.title), ["North Tides", "Shoal Charts"])
        let folder = try XCTUnwrap(folderPath)
        XCTAssertEqual(listMessages(since: start), [
            "Added to reading list: North Tides. The book is in \(folder).",
            "Added to reading list: Shoal Charts. The book is in \(folder)."
        ])
    }

    /// Cancelling a duplicate must not add even the original. With an
    /// already listed original, the list would hide that mistake.
    @MainActor
    func testADuplicateSkippedAtTheReadingListJoinsNothing() throws {
        keepDeletionsOutOfTheTrash()
        let library = emptyLibrary()
        let atList = LibraryLocation(category: .readingList, folderPath: "")
        let text = "The same words, added twice."

        addText(text, titled: "First Copy", at: LibraryLocation(category: .folders, folderPath: folderPath), to: library)
        XCTAssertTrue(eventually(within: Self.patience) { library.library.books.count == 1 }, "The first book was never added")
        let first = try XCTUnwrap(library.library.books.first)
        let start = VoiceOverAnnouncer.recordedAnnouncements.count
        addText(text, titled: "Second Copy", at: atList, to: library)
        XCTAssertTrue(eventually(within: Self.patience) { !library.importDecisions.isEmpty }, "No duplicate question was asked")
        let decision = try XCTUnwrap(library.importDecisions.current)
        XCTAssertEqual(decision.duplicate?.existing.id, first.id)
        XCTAssertTrue(decision.request.addsToReadingList, "The question lost the import's destination")
        XCTAssertTrue(library.readingList.bookIDs.isEmpty, "A book joined before the question was answered")

        XCTAssertNil(library.answerImportDecision(decision.id, with: .cancel).failureMessage)
        waitForMainQueueTurn()

        XCTAssertTrue(library.importDecisions.isEmpty)
        XCTAssertEqual(library.library.books.map(\.id), [first.id])
        XCTAssertTrue(library.readingList.bookIDs.isEmpty)
        XCTAssertEqual(listMessages(since: start), [])
    }
}
