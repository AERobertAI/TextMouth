import XCTest
@testable import TextMouth
@testable import TextMouthSearch

/// Which books a search of Search Library reads (DR02, DR03): the whole
/// library, one folder with its subfolders, or one view, with or without the
/// feeds' downloaded items.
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

    /// A downloaded item of the feed `feedID`, titled `title`.
    private func makeFeedItem(_ title: String, feedID: UUID) -> Book {
        var item = makeBook(title)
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
        var missing = makeFeedItem("Not Downloaded", feedID: feedID)
        missing.tmbDirectoryName = ""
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
