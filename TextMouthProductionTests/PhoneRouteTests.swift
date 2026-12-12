import XCTest
@testable import TextMouth

/// `PhoneRoute`: the reader's screen is on the navigation stack at most once,
/// so that Back never lands on the screen it left.
final class PhoneRouteTests: XCTestCase {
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
