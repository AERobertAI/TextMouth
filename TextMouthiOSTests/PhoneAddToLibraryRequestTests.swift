import XCTest
@testable import TextMouth

/// The request that opens the iPhone's Add to Library sheet (FU64): it is made
/// from the Library's location, and takes from it both where the books go and
/// whether they also join the reading list, by the rule both apps share
/// (`LibraryLocation.addsImportedBooksToReadingList`). Nothing here plays,
/// speaks, or reaches the network.
final class PhoneAddToLibraryRequestTests: XCTestCase {
    /// Made over the Reading List, the request asks for the reading list, and
    /// names the folder the location holds, the one last shown in Folders.
    func testTheReadingListsRequestAsksForTheReadingList() {
        let request = PhoneAddToLibraryRequest(location: LibraryLocation(category: .readingList, folderPath: "Podcasts"))

        XCTAssertTrue(request.addsToReadingList)
        XCTAssertEqual(request.folderPath, "Podcasts")
    }

    /// Made over any other view, it does not, and its folder is the location's.
    func testEveryOtherViewsRequestDoesNotAskForTheReadingList() {
        for category in LibraryCategory.allCases where category != .readingList {
            let request = PhoneAddToLibraryRequest(location: LibraryLocation(category: category, folderPath: "Fiction"))
            XCTAssertFalse(request.addsToReadingList, "\(category.rawValue) asked for the reading list")
            XCTAssertEqual(request.folderPath, "Fiction")
        }
    }

    /// Two requests over the same location are two requests, so the sheet
    /// shows again for the same folder.
    func testEachRequestIsNewEvenOverTheSameLocation() {
        let location = LibraryLocation(category: .folders, folderPath: "")

        XCTAssertNotEqual(PhoneAddToLibraryRequest(location: location), PhoneAddToLibraryRequest(location: location))
    }
}

/// The hub that opens the iPhone's Add from URL sheet over the Library (FU64):
/// it carries the request's folder and its answer about the reading list to
/// the sheet's model, once, after the Add to Library sheet has closed.
@MainActor
final class PhoneAddFromURLHubReadingListTests: XCTestCase {
    /// Lets the main queue run what was put on it before now, where the hub opens the sheet.
    private func drainMainQueue() {
        let drained = expectation(description: "the main queue ran")
        DispatchQueue.main.async { drained.fulfill() } // lint-ok: one block, so fulfilled once
        wait(for: [drained], timeout: 5)
    }

    /// A library with no services running and no book.
    private func emptyLibrary() -> LibraryViewModel {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        return model
    }

    /// The sheet's model holds the folder and the answer the request made,
    /// for either answer, and is not made before it is asked for.
    func testTheSheetTakesTheRequestsFolderAndReadingListAnswer() {
        let library = emptyLibrary()
        for adds in [true, false] {
            let hub = PhoneAddFromURLHub()
            hub.showRequested(in: library)
            drainMainQueue()
            XCTAssertNil(hub.model, "A sheet opened that nobody chose")

            hub.request(folderPath: "Articles", addsToReadingList: adds)
            hub.showRequested(in: library)
            drainMainQueue()
            XCTAssertEqual(hub.model?.folderPath, "Articles")
            XCTAssertEqual(hub.model?.addsToReadingList, adds)
        }
    }
}
