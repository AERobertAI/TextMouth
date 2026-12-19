import XCTest
@testable import TextMouth

/// The request that opens the iPhone's Add to Library sheet (FU64): it is made
/// from the Library's location, and takes from it both where the books go and
/// whether they also join the reading list, by the rule both apps share
/// (`LibraryLocation.addsImportedBooksToReadingList`). Nothing here plays,
/// speaks, or reaches the network.
final class PhoneAddToLibraryRequestTests: XCTestCase {
    /// Made over the Reading List, the request asks for the reading list, and
    /// keeps the location's folder. The phone opens this view at the root.
    func testTheReadingListsRequestAsksForTheReadingList() {
        let request = PhoneAddToLibraryRequest(location: LibraryLocation(category: .readingList, folderPath: ""))

        XCTAssertTrue(request.addsToReadingList)
        XCTAssertEqual(request.folderPath, "")
    }

    /// Made over any other view, it does not, and its folder is the location's.
    func testEveryOtherViewsRequestDoesNotAskForTheReadingList() {
        for category in LibraryCategory.allCases where category != .readingList {
            let request = PhoneAddToLibraryRequest(location: LibraryLocation(category: category, folderPath: "Fiction"))
            XCTAssertFalse(request.addsToReadingList, "\(category.rawValue) asked for the reading list")
            XCTAssertEqual(request.folderPath, "Fiction")
        }
    }

    /// Stand in for Files with a copy of a real text package outside the
    /// library. Remove the source package before the picker hands it back.
    @MainActor
    private func makePackage(in sources: URL) throws -> URL {
        let book = try FileImportService.importText(
            "Fitting a replacement hinge.", title: "Hinges", author: "", fileName: "Hinges.txt"
        ).book
        defer { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        let copy = sources.appendingPathComponent("Hinges.tmb", isDirectory: true)
        try FileManager.default.copyItem(at: book.tmbDirectory, to: copy)
        return copy
    }

    /// Wait for the serial import queue, including a package the library
    /// already has, for which no book, progress report or question is
    /// published.
    @MainActor
    private func deliver(_ copies: [URL], to model: LibraryViewModel, at category: LibraryCategory) {
        let request = PhoneAddToLibraryRequest(location: LibraryLocation(category: category, folderPath: ""))
        PhoneImportCopier.importWithoutOpening(copies, into: model, for: request)
        waitForQueuedImports(in: model)
    }

    /// Exercise both branches after copying, without the system picker.
    /// A package picked again after it left the list joins neither the
    /// library nor the list, and the library's alert says the book is there:
    /// after "Importing Hinges" nothing was said at all (B85).
    @MainActor
    func testPickerAddsFilesPackagesAndFoldersOnlyAtTheReadingList() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        defer {
            sandbox.restore()
            for book in model.library.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        useAfterImportingBehavior(.keepOriginal)
        let opened = OpenedBooks(recordingFor: model)
        let sources = try makeSandboxDirectory("picker")
        let package = try makePackage(in: sources)
        let file = sources.appendingPathComponent("Tools.txt")
        try Data("Use a number two screwdriver.".utf8).write(to: file)
        let folder = try DAISYPackageFixtures.writeFolder(DAISYPackageFixtures.navigationBook, named: "Notes", in: sources)
        let other = sources.appendingPathComponent("Parts.txt")
        try Data("Two countersunk screws.".utf8).write(to: other)

        let start = VoiceOverAnnouncer.recordedAnnouncements.count
        deliver([other], to: model, at: .allItems)
        XCTAssertTrue(model.readingList.bookIDs.isEmpty)
        deliver([package, file], to: model, at: .readingList)
        deliver([folder], to: model, at: .readingList)
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        XCTAssertEqual(model.library.books.count, 4)
        let titles = ["Hinges", "Tools", "Notes on Rope Splicing"]
        XCTAssertEqual(model.readingListBooks.map(\.title), titles)
        XCTAssertTrue(model.readingListBooks.allSatisfy { $0.folderPath.isEmpty })

        let first = try XCTUnwrap(model.readingListBooks.first)
        model.removeFromReadingList([first.id])
        deliver([package], to: model, at: .readingList)
        XCTAssertEqual(model.library.books.count, 4)
        XCTAssertEqual(model.readingListBooks.map(\.title), Array(titles.dropFirst()))
        XCTAssertTrue(model.showError, "A package the library already has was skipped in silence")
        XCTAssertEqual(model.errorTitle, "Already in Library")
        XCTAssertEqual(model.errorMessage, "“Hinges” is already in your library.")
        model.showError = false
        // Once the alert has closed, the next shows at once.
        waitForWordsAfterAnswers()

        // A readable file with no text fails during import, after copying.
        let blank = sources.appendingPathComponent("Blank.txt")
        try Data("   ".utf8).write(to: blank)
        deliver([blank], to: model, at: .readingList)
        XCTAssertTrue(model.showError, "The empty document was not refused")
        XCTAssertEqual(model.library.books.count, 4)
        XCTAssertEqual(model.readingListBooks.map(\.title), Array(titles.dropFirst()))
        XCTAssertTrue(opened.ids.isEmpty)
        // Default iOS priority would interrupt the import's own message.
        let additions = VoiceOverAnnouncer.recordedAnnouncements.dropFirst(start).filter { $0.message.contains("reading list") }
        XCTAssertEqual(additions, titles.map {
            VoiceOverAnnouncement(message: "Added to reading list: \($0). The book is in Library Root.", priority: .low)
        })
    }

    /// Nothing starts while the picker and the sheet are closing, which would
    /// cut words off, and "Importing Tools" is asked for before anything
    /// does, waiting for VoiceOver's own speech: an import that ends at once
    /// is heard to begin, then to end (B85).
    @MainActor
    func testAPickedImportIsSaidFirstAndStartsOnceTheSheetHasClosed() {
        let previous = VoiceOverAnnouncer.poster
        defer { VoiceOverAnnouncer.poster = previous }
        var events: [String] = []
        VoiceOverAnnouncer.poster = { announcement, _ in
            events.append("\(announcement.message) at \(announcement.priority == .low ? "low" : "another") priority")
        }
        let started = expectation(description: "the import started")
        started.assertForOverFulfill = false

        // A first request cancelled while the picker closes must be
        // silent and never start. Its cancellation must spare the next.
        let queue = SerialImportQueue()
        let skipped = URL(fileURLWithPath: "/Users/reader/Skipped.txt")
        PhoneImportCopier.afterPicking([skipped], batch: queue.currentCancellation) {
            events.append("started the cancelled copy")
        }
        queue.cancelEnqueued()
        let tools = URL(fileURLWithPath: "/Users/reader/Tools.txt")
        PhoneImportCopier.afterPicking([tools], batch: queue.currentCancellation) {
            events.append("started")
            started.fulfill()
        }

        XCTAssertEqual(events, [], "The import began while the sheet was closing")
        wait(for: [started], timeout: 30)
        XCTAssertEqual(events, ["Importing Tools at low priority", "started"])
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
