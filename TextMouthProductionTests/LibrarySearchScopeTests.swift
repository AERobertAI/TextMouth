import os
import XCTest
@testable import TextMouth
@testable import TextMouthParsers
@testable import TextMouthSearch

/// Which books a search of Search Library reads (DR02, DR03): the whole
/// library, one folder with its subfolders, or one view, with or without the
/// feeds' downloaded items.
@MainActor
final class LibrarySearchScopeTests: XCTestCase {
    // MARK: Fixtures

    /// A library row titled `title` in `folder`, with a package unless
    /// `package` is false.
    private func makeBook(_ title: String, folder: String = "", package: Bool = true) -> Book {
        var book = Book(
            title: title, author: "Some Author", format: .txt, filePath: "\(title).txt", md5Hash: "hash-\(title)",
            tmbDirectoryName: package ? "\(title).tmb" : ""
        )
        book.folderPath = folder
        return book
    }

    /// An item of the feed `feedID`, titled `title`, downloaded (with a
    /// package) unless `package` is false.
    private func makeFeedItem(_ title: String, feedID: UUID, package: Bool = true) -> Book {
        var item = makeBook(title, package: package)
        item.feedLink = FeedBookLink(feedID: feedID, itemID: "guid:\(title)")
        return item
    }

    /// The titles `request` chooses in `library`.
    private func titles(_ library: Library, _ request: LibrarySearchRequest) -> [String] {
        LibrarySearchSelection.books(in: library, request: request).map(\.title)
    }

    // MARK: The Whole Library

    /// With nothing chosen, the search reads every book of the library's
    /// own and no feed item: what it has always read.
    func testTheWholeLibraryWithoutFeedsIsTheFirstChoice() {
        let feedID = UUID()
        let library = Library(books: [
            makeBook("Walnut", folder: "Trees"), makeFeedItem("Episode", feedID: feedID), makeBook("Birch"),
            makeBook("Bare", package: false),
        ])
        XCTAssertEqual(LibrarySearchRequest.wholeLibrary, LibrarySearchRequest())
        XCTAssertNil(LibrarySearchRequest().place)
        XCTAssertFalse(LibrarySearchRequest().includesFeeds)
        XCTAssertEqual(titles(library, .wholeLibrary), ["Birch", "Walnut"])
        XCTAssertEqual(
            LibrarySearchModel.searchableBooks(in: library),
            LibrarySearchSelection.books(in: library, request: .wholeLibrary),
            "The background preparation prepares the whole library without feeds"
        )
    }

    // MARK: A Folder

    /// A folder is searched with its subfolders, and a folder whose name
    /// only starts the same is left out.
    func testAFolderIsSearchedWithItsSubfolders() {
        let library = Library(books: [
            makeBook("Top"), makeBook("Oak", folder: "Trees"), makeBook("Pine", folder: "Trees/Conifers"),
            makeBook("Other", folder: "Trees Old"),
        ])
        let place = LibrarySearchPlace(kind: .folder(path: "Trees"), name: "Trees")
        XCTAssertEqual(titles(library, LibrarySearchRequest(place: place)), ["Oak", "Pine"])
    }

    /// A folder deleted or emptied while it is chosen finds no book, and
    /// never falls back to books outside it.
    func testAFolderThatIsGoneHoldsNoBook() {
        let library = Library(books: [makeBook("Top"), makeBook("Oak", folder: "Trees")])
        let place = LibrarySearchPlace(kind: .folder(path: "Gone"), name: "Gone")
        XCTAssertEqual(titles(library, LibrarySearchRequest(place: place)), [])
    }

    /// A feed's items are in the folder their feed is in, and only when
    /// feeds are included.
    func testAFoldersFeedItemsAreSearchedOnlyWhenFeedsAreIncluded() {
        let inside = UUID()
        let outside = UUID()
        let library = Library(books: [
            makeBook("Oak", folder: "Trees"), makeFeedItem("Inside Episode", feedID: inside),
            makeFeedItem("Outside Episode", feedID: outside),
        ])
        let place = LibrarySearchPlace(kind: .folder(path: "Trees"), name: "Trees")
        var request = LibrarySearchRequest(place: place)
        request.feedFolderPaths = [inside: "Trees/Shows", outside: "News"]
        XCTAssertEqual(titles(library, request), ["Oak"])
        request.includesFeeds = true
        XCTAssertEqual(titles(library, request), ["Inside Episode", "Oak"])
    }

    // MARK: A View

    /// A view is searched as the rows it lists, wherever their folders are.
    func testAViewIsSearchedAsTheRowsItLists() {
        let oak = makeBook("Oak", folder: "Trees")
        let birch = makeBook("Birch")
        let library = Library(books: [oak, birch, makeBook("Pine")])
        let place = LibrarySearchPlace(kind: .view(listed: [oak.id, birch.id]), name: "Unopened")
        XCTAssertEqual(titles(library, LibrarySearchRequest(place: place)), ["Birch", "Oak"])
    }

    /// A feed item a view lists is still left out until feeds are included.
    func testAViewsFeedItemsWaitForIncludeFeeds() {
        let feedID = UUID()
        let episode = makeFeedItem("Episode", feedID: feedID)
        let oak = makeBook("Oak")
        let library = Library(books: [oak, episode])
        let place = LibrarySearchPlace(kind: .view(listed: [oak.id, episode.id]), name: "Recently Opened")
        XCTAssertEqual(titles(library, LibrarySearchRequest(place: place)), ["Oak"])
        XCTAssertEqual(titles(library, LibrarySearchRequest(place: place, includesFeeds: true)), ["Episode", "Oak"])
    }

    // MARK: Feeds

    /// Including feeds adds the downloaded items, each naming its feed; a
    /// book of the library's own names none, and an item never downloaded
    /// (no package) is not searched.
    func testIncludedFeedItemsNameTheirFeed() {
        let feedID = UUID()
        let missing = makeFeedItem("Not Downloaded", feedID: feedID, package: false)
        let library = Library(books: [makeBook("Oak"), makeFeedItem("Episode", feedID: feedID), missing])
        var request = LibrarySearchRequest(includesFeeds: true)
        request.feedTitles = [feedID: "Orchard Radio"]
        let books = LibrarySearchSelection.books(in: library, request: request)
        XCTAssertEqual(books.map(\.title), ["Episode", "Oak"])
        XCTAssertEqual(books.map(\.feedTitle), ["Orchard Radio", nil])
    }

    // MARK: The Place the Library Shows

    /// The top of Folders is the whole library, so it is no place to narrow
    /// to; a folder below it is, under its own name.
    func testTheShownFolderIsAPlaceExceptAtTheTop() {
        let top = LibraryLocation(category: .folders, folderPath: "")
        XCTAssertNil(LibrarySearchPlace.shown(at: top, listed: { [] }))
        let nested = LibraryLocation(category: .folders, folderPath: "Trees/Conifers")
        XCTAssertEqual(
            LibrarySearchPlace.shown(at: nested, listed: { [] }),
            LibrarySearchPlace(kind: .folder(path: "Trees/Conifers"), name: "Conifers")
        )
    }

    /// A view is a place holding the rows it lists now, under its name; the
    /// Feeds view, which lists feeds and nothing to read, is none.
    func testTheShownViewIsAPlaceUnlessItListsOnlyFeeds() throws {
        let oak = makeBook("Oak")
        let unopened = LibraryLocation(category: .unopened, folderPath: "Trees")
        XCTAssertEqual(
            LibrarySearchPlace.shown(at: unopened, listed: { [oak] }),
            LibrarySearchPlace(kind: .view(listed: [oak.id]), name: unopened.view.name)
        )
        let feedsView = try XCTUnwrap(LibraryViewDefinition.shipped(.feeds))
        XCTAssertNil(LibrarySearchPlace.shown(at: LibraryLocation(view: feedsView, folderPath: ""), listed: { [oak] }))
    }
}

// MARK: - The Model

/// What the model asks its app for, as tests record it, and the place the
/// made-up Library shows, which a test changes between searches.
@MainActor
private final class FakeLibrary {
    /// The place the Library shows now.
    var place: LibrarySearchPlace?
    /// How many times the model asked for the place.
    private(set) var placeReads = 0
    /// The books every request is answered with.
    var books: [LibrarySearchBook]
    /// Every request the model made, in order.
    private(set) var requests: [LibrarySearchRequest] = []
    /// The ID of every row a search could read, which a sweep keeps.
    var searchableIDs: Set<UUID> = []

    init(place: LibrarySearchPlace? = nil, books: [LibrarySearchBook]) {
        self.place = place
        self.books = books
    }

    /// The source a model reads this library through.
    var source: LibrarySearchSource {
        LibrarySearchSource(
            shownPlace: {
                self.placeReads += 1
                return self.place
            },
            books: { request in
                self.requests.append(request)
                return self.books
            },
            searchableIDs: { self.searchableIDs },
            choice: { self.place }
        )
    }
}

/// What a model announced, in order.
@MainActor
private final class SaidLog {
    var lines: [String] = []

    /// Made anywhere, as `ScopeOpenLog` is.
    nonisolated init() {}
}

/// The books a model opened, in order.
@MainActor
private final class ScopeOpenLog {
    var ids: [UUID] = []

    /// Made anywhere, since a test case's own properties are set before it
    /// is on the main actor.
    nonisolated init() {}
}

/// The sweeps a model asked for, recorded from the search queue.
private final class SweepRecord: Sendable {
    private let kept = OSAllocatedUnfairLock<[Set<UUID>]>(initialState: [])

    /// Records a sweep keeping `ids`.
    func add(_ ids: Set<UUID>) {
        kept.withLock { $0.append(ids) }
    }

    /// Every sweep so far, in order.
    var all: [Set<UUID>] {
        kept.withLock { $0 }
    }
}

/// How Search Library's model searches a place and feeds (DR02, DR03): what
/// it asks its app for, and what its status and its rows say.
@MainActor
final class LibrarySearchScopeModelTests: XCTestCase {
    /// A made-up book to search; nothing reads its path.
    private func makeSearchBook(_ title: String, feed: String? = nil) -> LibrarySearchBook {
        var book = LibrarySearchBook(
            id: UUID(), title: title, author: "",
            contentURL: URL(fileURLWithPath: "/nonexistent/LibrarySearchScopeTests/\(title)/content.md"),
            packageURL: nil, isAudiobook: false
        )
        book.feedTitle = feed
        return book
    }

    /// A model over `library` whose searches find nothing and end at once,
    /// announcing into `said`.
    private func makeModel(
        _ library: FakeLibrary,
        sweeps: SweepRecord = SweepRecord(),
        said: @escaping @MainActor (String) -> Void = { _ in }
    ) -> LibrarySearchModel {
        LibrarySearchModel(
            source: library.source,
            runner: { _, _, books, _, _, _ in
                var tally = LibrarySearchTally()
                tally.booksGiven = books.count
                tally.booksSearched = books.count
                return .finished(tally)
            },
            sweep: { sweeps.add($0) },
            opener: { [opened] row, _, _ in opened.ids.append(row.book.id) },
            debounceInterval: .milliseconds(5),
            announce: said
        )
    }

    /// Waits for the search under way, if any, to end.
    private func waitForSearch(_ model: LibrarySearchModel) async {
        await model.searchTask?.value
    }

    /// The books the models of this test opened.
    private let opened = ScopeOpenLog()

    /// The row of a made-up match in `book`.
    private func makeRow(in book: LibrarySearchBook) -> LibrarySearchMatchRow {
        let match = BookSearchResult(
            chapterIndex: 0, characterOffset: 0, matchedText: "needle", contextSnippet: "a needle", globalOffset: 0
        )
        return LibrarySearchMatchRow(book: book, match: match, ordinal: 1)
    }

    /// A result of a feed's item opens while the item is a row any search
    /// could read, even with Include feeds switched off since; once its
    /// feed is deleted it is said to be gone, and nothing opens.
    func testAFeedItemsResultOpensUntilTheItemIsGone() {
        let episode = makeSearchBook("Episode 12", feed: "Orchard Radio")
        let library = FakeLibrary(books: [])
        library.searchableIDs = [episode.id]
        let said = SaidLog()
        let model = makeModel(library) { said.lines.append($0) }
        model.open(makeRow(in: episode))
        XCTAssertEqual(opened.ids, [episode.id])
        XCTAssertEqual(said.lines, [])

        library.searchableIDs = []
        model.open(makeRow(in: episode))
        XCTAssertEqual(opened.ids, [episode.id], "A deleted feed's item was opened")
        XCTAssertEqual(said.lines, [LibrarySearchWording.bookGone(title: episode.spokenTitle)])
    }

    private let trees = LibrarySearchPlace(kind: .folder(path: "Trees"), name: "Trees")

    /// Until the listener chooses, a search reads the whole library without
    /// feeds, even while the Library shows a folder, and its status says
    /// what it always has.
    func testNothingIsNarrowedUntilTheListenerChooses() async {
        let library = FakeLibrary(place: trees, books: [makeSearchBook("Oak")])
        let model = makeModel(library)
        XCTAssertEqual(model.scope, .wholeLibrary)
        XCTAssertFalse(model.includesFeeds)
        // Opening and returning to the Mac window must not evaluate a
        // view's filter just to display the second menu item.
        model.refreshShownPlace()
        model.refreshShownPlace()
        XCTAssertEqual(model.shownPlace, trees)
        XCTAssertEqual(library.placeReads, 0)
        model.query = "needle"
        await waitForSearch(model)
        XCTAssertEqual(library.requests, [LibrarySearchRequest()])
        XCTAssertEqual(library.placeReads, 0, "A plain search listed the Library's place, which costs it time")
        XCTAssertEqual(model.status.text, LibrarySearchWording.found(matches: 0, books: 0, isLowerBound: false))
    }

    /// Before and during a scoped search, neither the field nor the
    /// status line promises a whole-library search.
    func testTheFieldAndStatusNameTheChosenScope() async {
        let model = makeModel(FakeLibrary(place: trees, books: [makeSearchBook("Oak")]))
        model.refreshShownPlace()
        XCTAssertEqual(model.fieldPrompt, LibrarySearchWording.fieldPrompt)
        XCTAssertEqual(model.fieldHint, LibrarySearchWording.fieldHint)
        XCTAssertEqual(model.statusLine, LibrarySearchWording.idle)
        model.scope = .shownPlace
        XCTAssertEqual(model.fieldPrompt, BookSearchWording.fieldLabel)
        XCTAssertEqual(model.fieldHint, LibrarySearchWording.folderChoice("Trees"))
        XCTAssertEqual(model.statusLine, "Type text to find in Trees.")
        model.query = "needle"
        XCTAssertEqual(model.statusLine, LibrarySearchWording.inPlace("Trees", model.status.text))
        await waitForSearch(model)
        XCTAssertEqual(model.statusLine, model.status.text)
    }

    /// Choosing the Library's place searches again, kept to that place, and
    /// the status, which is announced, begins with the place's name.
    func testChoosingThePlaceSearchesItAndSaysItsName() async {
        let library = FakeLibrary(place: trees, books: [makeSearchBook("Oak")])
        let said = SaidLog()
        let model = makeModel(library) { said.lines.append($0) }
        model.query = "needle"
        await waitForSearch(model)
        model.scope = .shownPlace
        await waitForSearch(model)
        XCTAssertEqual(library.requests.last, LibrarySearchRequest(place: trees))
        let expected = LibrarySearchWording.inPlace(
            "Trees", LibrarySearchWording.found(matches: 0, books: 0, isLowerBound: false)
        )
        XCTAssertEqual(model.status.text, expected)
        XCTAssertEqual(said.lines.last, expected)
        XCTAssertTrue(expected.hasPrefix("In Trees: "), "Actual: \(expected)")
    }

    /// Coming back to the same view keeps the results, though the view
    /// lists other rows by now, as Unopened and Recently Opened do once a
    /// result's book was opened: no new search runs, so the row the listener
    /// left is still there. A view of another name is another place.
    func testReturningToTheSameViewWithOtherRowsKeepsTheResults() async {
        let oak = makeSearchBook("Oak")
        let library = FakeLibrary(
            place: LibrarySearchPlace(kind: .view(listed: [oak.id]), name: "Unopened"), books: [oak]
        )
        let model = makeModel(library)
        model.scope = .shownPlace
        model.query = "needle"
        await waitForSearch(model)
        let searches = library.requests.count
        let status = model.status

        library.place = LibrarySearchPlace(kind: .view(listed: []), name: "Unopened")
        model.refreshShownPlace()
        await waitForSearch(model)
        XCTAssertEqual(library.requests.count, searches, "The same view was searched again on return")
        XCTAssertEqual(model.status, status)

        library.place = LibrarySearchPlace(kind: .view(listed: []), name: "Read Later")
        model.refreshShownPlace()
        await waitForSearch(model)
        XCTAssertEqual(library.requests.count, searches + 1)
        XCTAssertEqual(library.requests.last?.place?.name, "Read Later")
    }

    /// The same place is the same folder, or a view of the same name
    /// whatever it lists; a folder and a view of one name are two places.
    func testAPlaceIsTheSameWhateverItsViewLists() {
        let unopened = LibrarySearchPlace(kind: .view(listed: [UUID()]), name: "Unopened")
        XCTAssertTrue(unopened.isTheSamePlace(as: LibrarySearchPlace(kind: .view(listed: []), name: "Unopened")))
        XCTAssertFalse(unopened.isTheSamePlace(as: LibrarySearchPlace(kind: .view(listed: []), name: "Recently Opened")))
        XCTAssertFalse(unopened.isTheSamePlace(as: LibrarySearchPlace(kind: .folder(path: "Unopened"), name: "Unopened")))
        XCTAssertTrue(trees.isTheSamePlace(as: trees))
        XCTAssertFalse(trees.isTheSamePlace(as: LibrarySearchPlace(kind: .folder(path: "Shelf/Trees"), name: "Trees")))
    }

    /// Returning to a narrowed search after a rename, deletion or view
    /// change reruns it without an edit to the field. Only the newest
    /// location and switch value survive the typing pause.
    func testReturningToAChangedPlaceReplacesPendingSearch() async {
        let library = FakeLibrary(place: trees, books: [makeSearchBook("Oak")])
        let said = SaidLog()
        let model = makeModel(library) { said.lines.append($0) }
        model.scope = .shownPlace
        model.query = "needle"
        await waitForSearch(model)
        library.place = LibrarySearchPlace(kind: .folder(path: "Talks"), name: "Talks")
        model.refreshShownPlace()
        await waitForSearch(model)
        XCTAssertEqual(library.requests.last?.place, library.place)
        model.includesFeeds = true
        library.place = nil
        library.books = []
        model.refreshShownPlace()
        await waitForSearch(model)
        XCTAssertEqual(library.requests.last, LibrarySearchRequest(includesFeeds: true))
        XCTAssertEqual(said.lines.count, 3)
        XCTAssertEqual(said.lines.last, LibrarySearchWording.placeUnavailable + " " + LibrarySearchWording.noBooks)
    }

    /// A place renamed while it is chosen is searched under its new name.
    func testARenamedPlaceIsSearchedUnderItsNewName() async {
        let library = FakeLibrary(place: trees, books: [makeSearchBook("Oak")])
        let model = makeModel(library)
        model.scope = .shownPlace
        model.query = "needle"
        await waitForSearch(model)
        let renamed = LibrarySearchPlace(kind: .folder(path: "Forest"), name: "Forest")
        library.place = renamed
        model.searchAgain()
        await waitForSearch(model)
        XCTAssertEqual(library.requests.last?.place, renamed)
        XCTAssertEqual(model.shownPlace, renamed)
        XCTAssertTrue(model.status.text.hasPrefix("In Forest: "), "Actual: \(model.status.text)")
    }

    /// When the Library no longer shows a place to keep to, the search reads
    /// the whole library and its status says so first.
    func testAPlaceThatIsGoneSearchesTheWholeLibraryAndSaysSo() async {
        let library = FakeLibrary(place: nil, books: [makeSearchBook("Oak")])
        let model = makeModel(library)
        model.scope = .shownPlace
        model.query = "needle"
        await waitForSearch(model)
        XCTAssertEqual(library.requests.last, LibrarySearchRequest())
        XCTAssertTrue(
            model.status.text.hasPrefix(LibrarySearchWording.placeUnavailable + " "), "Actual: \(model.status.text)"
        )
    }

    /// A place with no book to search says so by its name, and that is
    /// announced.
    func testAnEmptyPlaceSaysItHoldsNoBookToSearch() async {
        let library = FakeLibrary(place: trees, books: [])
        let said = SaidLog()
        let model = makeModel(library) { said.lines.append($0) }
        model.scope = .shownPlace
        model.query = "needle"
        await waitForSearch(model)
        XCTAssertEqual(model.status.text, LibrarySearchWording.noBooksInPlace("Trees"))
        XCTAssertEqual(said.lines, [LibrarySearchWording.noBooksInPlace("Trees")])
    }

    /// A search kept to a place sweeps nothing: the other books' search
    /// texts stay prepared for the next search of the whole library.
    func testASearchOfAPlaceSweepsNoSearchText() async {
        let library = FakeLibrary(place: trees, books: [makeSearchBook("Oak")])
        let sweeps = SweepRecord()
        let model = makeModel(library, sweeps: sweeps)
        model.scope = .shownPlace
        model.query = "needle"
        await waitForSearch(model)
        XCTAssertEqual(model.status.text.hasPrefix("In Trees: "), true)
        // The sweep would follow the outcome on the search queue at once.
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(sweeps.all, [])
    }

    /// A search of the whole library sweeps, keeping every row any search
    /// could read, feeds' items too, though this search left feeds out.
    func testASearchOfTheWholeLibraryKeepsEverySearchableRowsText() async {
        let oak = makeSearchBook("Oak")
        let library = FakeLibrary(place: trees, books: [oak])
        let episodeID = UUID()
        library.searchableIDs = [oak.id, episodeID]
        let sweeps = SweepRecord()
        let model = makeModel(library, sweeps: sweeps)
        model.query = "needle"
        await waitForSearch(model)
        let deadline = Date().addingTimeInterval(5)
        while sweeps.all.isEmpty, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(sweeps.all, [[oak.id, episodeID]])
    }

    /// Include feeds searches again, asking for the feeds' items.
    func testIncludingFeedsSearchesAgainWithFeeds() async {
        let library = FakeLibrary(books: [makeSearchBook("Oak")])
        let model = makeModel(library)
        model.query = "needle"
        await waitForSearch(model)
        model.includesFeeds = true
        await waitForSearch(model)
        XCTAssertEqual(library.requests.map(\.includesFeeds), [false, true])
    }

    /// A feed item's results name its feed; a book's own say its title alone.
    func testAFeedItemsResultsNameItsFeed() {
        let episode = makeSearchBook("Episode 12", feed: "Orchard Radio")
        XCTAssertEqual(episode.spokenTitle, LibrarySearchWording.titleFromFeed("Episode 12", feed: "Orchard Radio"))
        XCTAssertEqual(episode.spokenTitle, "Episode 12, from Orchard Radio")
        XCTAssertEqual(makeSearchBook("Oak").spokenTitle, "Oak")
        let group = LibrarySearchGroup(
            LibrarySearchBookResult(book: episode, order: 0, matchCount: 1, countReachedLimit: false, matches: [])
        )
        XCTAssertTrue(group.heading.hasPrefix("Episode 12, from Orchard Radio"), "Actual: \(group.heading)")
    }

    /// A match with a time says it in Search in Book's words, after its
    /// place and before its book (DR04); one without a time says what it
    /// always has.
    func testATimedMatchSaysItsTimeAsSearchInBookDoes() {
        let oak = makeSearchBook("Oak")
        var match = BookSearchResult(
            chapterIndex: 2, characterOffset: 0, matchedText: "needle", contextSnippet: "a needle", globalOffset: 0
        )
        match.locationTitle = "Chapter 3"
        let untimed = LibrarySearchMatchRow(book: oak, match: match, ordinal: 1)
        XCTAssertEqual(untimed.spokenLabel, "a needle, Chapter 3, in Oak")
        match.time = 3_825
        let timed = LibrarySearchMatchRow(book: oak, match: match, ordinal: 1)
        // The time in Search in Book's own spoken form ("1 hour, 3 minutes,
        // 45 seconds" where the interface's plural forms are loaded).
        XCTAssertEqual(
            timed.spokenLabel, "a needle, Chapter 3, at \(TimeFormatting.spoken(3_825)), in Oak",
            "Actual: \(timed.spokenLabel)"
        )
        XCTAssertNotEqual(timed.spokenLabel, untimed.spokenLabel)
    }

    /// The "Search in" choices name the folder or view the Library shows.
    func testTheChoicesNameThePlaceShown() {
        let view = LibrarySearchPlace(kind: .view(listed: []), name: "Unopened")
        XCTAssertEqual(LibrarySearchScope.wholeLibrary.title(showing: trees), "Whole library")
        XCTAssertEqual(LibrarySearchScope.shownPlace.title(showing: trees), "Folder Trees and its subfolders")
        XCTAssertEqual(LibrarySearchScope.shownPlace.title(showing: view), "View Unopened")
        XCTAssertEqual(LibrarySearchScope.shownPlace.title(showing: nil), LibrarySearchWording.shownPlaceChoice)
    }
}
