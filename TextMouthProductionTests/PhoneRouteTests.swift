import XCTest
@testable import TextMouth

/// `PhoneRoute`: the reader's screen is on the navigation stack at most once,
/// so that Back never lands on the screen it left.
final class PhoneRouteTests: XCTestCase {
    /// A folder's screen comes with each of its parents under it (FU28), and the Library's top needs no screen.
    func testShowingAFolderStacksItsParents() {
        XCTAssertEqual(PhoneRoute.showingFolder("Novels"), [.folder(path: "Novels")])
        XCTAssertEqual(
            PhoneRoute.showingFolder("Novels/Sea Stories"),
            [.folder(path: "Novels"), .folder(path: "Novels/Sea Stories")]
        )
        XCTAssertEqual(PhoneRoute.showingFolder(""), [])
    }

    /// From the Library or a folder, the reader's screen is pushed.
    func testTheReadersScreenIsPushed() {
        XCTAssertEqual(PhoneRoute.showingReader(on: []), [.reader])
        XCTAssertEqual(PhoneRoute.showingReader(on: [.folder(path: "Novels")]), [.folder(path: "Novels"), .reader])
    }

    /// A book opened while its screen shows pushes nothing, and whatever was
    /// above the reader's screen goes.
    func testTheReadersScreenIsNeverPushedTwice() {
        XCTAssertEqual(PhoneRoute.showingReader(on: [.reader]), [.reader])
        XCTAssertEqual(
            PhoneRoute.showingReader(on: [.folder(path: "Novels"), .reader, .settings]),
            [.folder(path: "Novels"), .reader]
        )
    }

    /// Leaving the reader's screen takes it off the path with whatever was
    /// pushed over it, so the screen it was opened from is on top; a path
    /// without it is left as it is (FR61).
    func testLeavingTheReadersScreen() {
        XCTAssertEqual(PhoneRoute.leavingReader([.reader]), [])
        XCTAssertEqual(PhoneRoute.leavingReader([.folder(path: "Novels"), .reader]), [.folder(path: "Novels")])
        XCTAssertEqual(PhoneRoute.leavingReader([.folder(path: "Novels"), .reader, .settings]), [.folder(path: "Novels")])
        XCTAssertEqual(PhoneRoute.leavingReader([.folder(path: "Novels"), .settings]), [.folder(path: "Novels"), .settings])
        XCTAssertEqual(PhoneRoute.leavingReader([]), [])
    }

    /// A result of Search Library (DR01) pushes the reader's screen over the
    /// search's, from the Library's top or from a folder, and leaving the
    /// reader returns to the search, whose results are still there.
    func testAResultsReaderIsPushedOverSearchLibraryAndLeavingReturnsToIt() {
        XCTAssertEqual(PhoneRoute.showingReader(on: [.librarySearch]), [.librarySearch, .reader])
        XCTAssertEqual(
            PhoneRoute.showingReader(on: [.folder(path: "Novels"), .librarySearch]),
            [.folder(path: "Novels"), .librarySearch, .reader]
        )
        XCTAssertEqual(PhoneRoute.leavingReader([.librarySearch, .reader]), [.librarySearch])
        XCTAssertFalse(PhoneRoute.showsReader([.librarySearch]))
    }

    /// Back from a new search returns to the book. After choosing a match
    /// there is one results screen under the book, however often we repeat.
    func testSearchFromABookKeepsOneReaderAndOneResultsScreen() {
        let folder: [PhoneRoute] = [.folder(path: "Novels")]
        let reading = folder + [.reader]
        let searching = PhoneRoute.showingLibrarySearch(on: reading)
        XCTAssertEqual(searching, reading + [.librarySearch])
        XCTAssertEqual(Array(searching.dropLast()), reading)
        let result = PhoneRoute.showingReader(on: searching)
        XCTAssertEqual(result, folder + [.librarySearch, .reader])
        XCTAssertEqual(PhoneRoute.showingLibrarySearch(on: result), folder + [.librarySearch])
        XCTAssertEqual(PhoneRoute.showingReader(on: PhoneRoute.showingLibrarySearch(on: result)), result)
        XCTAssertEqual(PhoneRoute.leavingReader(result), folder + [.librarySearch])
    }

    /// Whether a path shows the reader's screen, on top or under another.
    func testWhetherAPathShowsTheReader() {
        XCTAssertFalse(PhoneRoute.showsReader([]))
        XCTAssertFalse(PhoneRoute.showsReader([.folder(path: "Novels"), .settings]))
        XCTAssertTrue(PhoneRoute.showsReader([.reader, .settings]))
    }

    /// Whether a path has Search Library's screen on top, from the Library's
    /// top or a folder: under the reader a result opened, it does not show.
    func testWhetherAPathShowsSearchLibraryOnTop() {
        XCTAssertTrue(PhoneRoute.showsLibrarySearch([.librarySearch]))
        XCTAssertTrue(PhoneRoute.showsLibrarySearch([.folder(path: "Novels"), .librarySearch]))
        XCTAssertFalse(PhoneRoute.showsLibrarySearch([.librarySearch, .reader]), "the reader a result opened is on top")
        XCTAssertFalse(PhoneRoute.showsLibrarySearch([]))
        XCTAssertFalse(PhoneRoute.showsLibrarySearch([.reader]))
    }
}

extension PhoneRouteTests {
    /// A covered folder or root cannot respond to a hardware shortcut.
    func testFolderCommandsBelongToTheTopScreen() {
        let shelf: [PhoneRoute] = [.folder(path: "Shelf")]
        XCTAssertTrue(PhoneRoute.showsLibrary(at: "", on: []))
        XCTAssertFalse(PhoneRoute.showsLibrary(at: "", on: [.settings]))
        XCTAssertFalse(PhoneRoute.showsLibrary(at: "", on: shelf))
        XCTAssertTrue(PhoneRoute.showsLibrary(at: "Shelf", on: shelf))
        XCTAssertFalse(PhoneRoute.showsLibrary(at: "Shelf", on: shelf + [.folder(path: "Shelf/Maps")]))
        XCTAssertFalse(PhoneRoute.showsLibrary(at: "Shelf", on: shelf + [.reader]))
        XCTAssertFalse(PhoneRoute.showsLibrary(at: "Shelf", on: shelf + [.librarySearch]))
    }

    /// A Back menu jump and repeated single pops leave the same deep trail.
    /// A folder opened from search can skip several physical parents.
    @MainActor
    func testForwardRetracesEveryPoppedFolderAndIgnoresOtherScreens() {
        let history = PhoneFolderHistory()
        let first = BookFolder(name: "Shelf")
        let folders = [first, BookFolder(name: "B", parentPath: "Shelf/A"), BookFolder(name: "C", parentPath: "Shelf/A/B")]
        let library = PhoneLibraryFixture.model(books: [], folders: folders)
        history.observeFolders(in: library)
        let path: [PhoneRoute] = [.folder(path: first.fullPath), .folder(path: "Shelf/A/B"), .folder(path: "Shelf/A/B/C")]
        history.followStack(from: [], to: path)
        XCTAssertNil(history.forwardID)
        history.followStack(from: path, to: [.folder(path: first.fullPath)])
        history.followStack(from: [.folder(path: first.fullPath)], to: [])
        let original = history.forwardID
        XCTAssertEqual(original, first.id)
        library.library.folders = []
        XCTAssertNil(history.forwardID)
        library.library.folders = [BookFolder(name: first.name)]
        XCTAssertNil(history.takeForward(original, from: 0), "The same path can be a different folder")
        XCTAssertNil(history.forwardID)
        library.library.folders = folders
        XCTAssertEqual(history.forwardID, first.id)
        history.followStack(from: [], to: [.librarySearch, .reader])
        history.followStack(from: [.librarySearch, .reader], to: [.settings])
        history.followStack(from: [.settings], to: [])
        var stack: [PhoneRoute] = []
        for route in path {
            let step = history.index
            let target = history.forwardID
            XCTAssertEqual(history.takeForward(target, from: step), route)
            XCTAssertNil(history.takeForward(target, from: step), "A repeated press must not take two steps")
            history.followStack(from: stack, to: stack + [route])
            stack.append(route)
        }
        XCTAssertNil(history.goForward())
        XCTAssertFalse(history.isNavigating)
    }

    /// Opening even the same folder by hand starts a new trail, as on Mac.
    func testAVisitAfterBackForgetsTheRestOfTheTrail() {
        let history = PhoneFolderHistory()
        let path: [PhoneRoute] = [.folder(path: "A"), .folder(path: "A/B")]
        history.followStack(from: [], to: path)
        history.followStack(from: path, to: [])
        history.followStack(from: [], to: [.folder(path: "A")])
        XCTAssertNil(history.goForward())
        history.followStack(from: [.folder(path: "A")], to: [.folder(path: "C")])
        XCTAssertEqual(history.history, ["", "C"])
    }
}

extension PhoneRouteTests {
    /// A search result can push the same folder again. Each Back still
    /// pops one screen, including after opening and closing a book.
    @MainActor
    func testRepeatedFolderVisitsHaveSeparateForwardSteps() {
        let folder = BookFolder(name: "Shelf")
        let library = PhoneLibraryFixture.model(books: [], folders: [folder])
        let history = PhoneFolderHistory()
        history.observeFolders(in: library)
        let route = PhoneRoute.folder(path: folder.fullPath)
        let twice = [route, route]
        history.followStack(from: [], to: twice)
        history.followStack(from: twice, to: twice + [.reader])
        history.followStack(from: twice + [.reader], to: twice)
        history.followStack(from: twice, to: [route])
        XCTAssertEqual(history.index, 1)
        history.followStack(from: [route], to: [])
        XCTAssertEqual(history.takeForward(folder.id, from: 0), route)
        history.followStack(from: [], to: [route])
        XCTAssertNil(history.takeForward(folder.id, from: 0))
        XCTAssertEqual(history.takeForward(folder.id, from: 1), route)
        history.followStack(from: [route], to: twice)
        XCTAssertFalse(history.canGoForward)
    }
}

extension PhoneRouteTests {
    /// A delayed arrival must not follow the reader or refer to a
    /// replacement. A renamed or moved destination is no longer offered.
    @MainActor
    func testArrivalEndsWithTheVisitAndForwardNeedsTheOriginalPath() {
        let folder = BookFolder(name: "Shelf")
        let library = PhoneLibraryFixture.model(books: [], folders: [folder])
        let history = PhoneFolderHistory()
        history.observeFolders(in: library)
        let path: [PhoneRoute] = [.folder(path: folder.fullPath)]
        history.followStack(from: [], to: path)
        let arrival = history.arrivalIsCurrent(at: folder.fullPath)
        XCTAssertTrue(arrival())
        history.followStack(from: path, to: path + [.reader])
        XCTAssertFalse(arrival())
        history.followStack(from: path + [.reader], to: path)
        XCTAssertFalse(arrival())
        let returned = history.arrivalIsCurrent(at: folder.fullPath)
        library.library.folders = [BookFolder(name: folder.name)]
        XCTAssertFalse(returned())
        history.followStack(from: path, to: [])
        var changed = folder
        changed.name = "Renamed"
        library.library.folders = [changed]
        XCTAssertNil(history.forwardID)
        changed = folder
        changed.parentPath = "Moved"
        library.library.folders = [changed]
        XCTAssertNil(history.forwardID)
        library.library.folders = [folder]
        XCTAssertEqual(history.forwardID, folder.id)
    }
}
