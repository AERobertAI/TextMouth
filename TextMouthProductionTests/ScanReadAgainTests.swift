import PDFKit
import XCTest
@testable import TextMouth
import TextMouthBase
@testable import TextMouthParsers

/// A scan whose text an older reading made (FU98): as it opens, the listener
/// is asked once whether to read its pages again. The reading goes on beside
/// the text, which can be played, moved in, and edited meanwhile, and leaves
/// nothing behind when it is stopped.
@MainActor
final class ScanReadAgainTests: ScanReadingTestCase {
    /// The stamp of a scan read before letters that touch were (B56).
    private static let older = "1.0.0"
    /// A better reading: every page has the words it had, and more.
    private static let improved = ["Notice of works at the harbour", words[1] + " morning", words[2], words[3] + " in summer"]

    /// A scan with the text of the older reading, open in a silent reader of its own library.
    private func openScan(stamped stamp: String = older) async throws -> (model: LibraryViewModel, reader: ReaderViewModel, book: Book) {
        let book = try makeScan(stamped: stamp)
        XCTAssertEqual(book.pageReaderVersion, stamp)
        let model = makeModel(with: [book])
        let reader = openReader(on: book, in: model)
        await waitForReaderToLoadYielding(reader)
        return (model, reader, book)
    }

    /// Waits until `reader` asks, and returns what.
    private func question(of reader: ReaderViewModel) async -> ScanQuestion? {
        let deadline = Date().addingTimeInterval(10)
        while reader.scanQuestion == nil, Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        return reader.scanQuestion
    }

    // MARK: The Question

    /// The same stamp was used for more than one recognizer. Even the same
    /// reading can come back with less text, so an improvement is only possible.
    func testReadingAgainOffersTheChanceOfMoreText() {
        let message = ScanReadingWording.message(of: .readAgain, bookTitle: "Timetable")
        XCTAssertEqual(message, "TextMouth will look for missed text on the scanned pages of “Timetable”. "
            + "You can press Play at once. Closing the book stops the check without changing the text.")
    }

    /// The launch leaves such a scan alone. Its reader asks as it opens; left
    /// as it is, the book keeps its text and places, and isn't asked about again.
    func testAScanAnOlderReadingMadeIsAskedAboutOnce() async throws {
        let (model, reader, book) = try await openScan()
        XCTAssertFalse(PageReaderVersions.isDueForPages(book))
        let before = try text(of: book)
        recognize(Self.improved) { _ in XCTFail("nothing is read before the listener says so") }

        let asked = await question(of: reader)
        XCTAssertEqual(asked, .readAgain)
        await reader.leaveScan().value

        XCTAssertEqual(try text(of: book), before)
        for saved in [try XCTUnwrap(model.bookByID(book.id)), try recordedBook(like: book)] {
            XCTAssertEqual(saved.pageReaderVersion, PageReaderVersions.current(for: .pdf))
            try assertPlacesFollowTheirWords(in: saved)
        }
        let again = await model.scanQuestion(about: book.id)
        XCTAssertNil(again)
    }

    /// A note of an earlier failure stays in the record of a scan left as it is.
    func testLeavingAScanKeepsTheNoteOfAFailure() async throws {
        let (model, reader, book) = try await openScan(stamped: Self.older + "+failed")
        let asked = await question(of: reader)
        XCTAssertEqual(asked, .readAgain)
        await reader.leaveScan().value
        let current = try XCTUnwrap(PageReaderVersions.current(for: .pdf))
        XCTAssertEqual(try recordedBook(like: book).pageReaderVersion, current + "+failed")
        let again = await model.scanQuestion(about: book.id)
        XCTAssertNil(again)
    }

    /// A PDF whose pages have their own text is never asked about, nor looked at again.
    func testAPDFWithItsOwnTextIsNeverAskedAbout() async throws {
        let pdf = try PDFFixtures.makePDF(for: self, pages: 4, named: "Letter \(UUID().uuidString.prefix(8)).pdf") { context, index in
            // The last page alone is a scan.
            guard index < 3 else { return }
            PDFFixtures.drawText("The crane is painted every spring", size: 12, at: CGPoint(x: 72, y: 700), in: context)
        }
        recognize(["", "", "", "A photograph"])
        var book = try FileImportService.importFileWithReport(from: pdf).book
        let folder = book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        book.pageReaderVersion = Self.older
        try book.saveBookInfoThrowing(contentIndex: try XCTUnwrap(book.storedBookInfo()?.contentIndex))
        let before = try text(of: book)
        let model = makeModel(with: [try recordedBook(like: book)])

        let asked = await model.scanQuestion(about: book.id)

        XCTAssertNil(asked)
        XCTAssertEqual(try text(of: book), before)
        XCTAssertEqual(try recordedBook(like: book).pageReaderVersion, PageReaderVersions.current(for: .pdf))
    }

    /// Nothing is asked, and nothing recorded, where the text is one the
    /// listener edited, or isn't on this device.
    func testAnEditedScanAndOneInTheCloudAreNotAskedAbout() async throws {
        let edited = try makeScan(stamped: Self.older)
        let cache = MarkdownCacheService.cacheURL(for: edited)
        let own = Data((markdown(Self.words) + "\n\nA line of my own.").utf8)
        try own.write(to: cache, options: .atomic)
        let away = try makeScan("Quay", stamped: Self.older)
        cloud.markDataless(away.bookFileURL)
        let model = makeModel(with: [edited, away])

        for book in [edited, away] {
            let asked = await model.scanQuestion(about: book.id, access: cloud.access)
            XCTAssertNil(asked, book.title)
            XCTAssertEqual(try recordedBook(like: book).pageReaderVersion, Self.older, book.title)
        }
        XCTAssertEqual(contents(of: cache), own)
    }

    // MARK: Reading Again

    /// While the pages are read the package is as it was, a quit has nothing
    /// to wait for, the device stays awake, and the book can be moved in; the
    /// new text then takes the places as they are by that time.
    func testReadingAgainKeepsTheTextUntilTheEndAndThePlacesOfThatMoment() async throws {
        let (model, reader, book) = try await openScan()
        _ = await question(of: reader)
        let lastPage = expectation(description: "the last page is being read")
        let goOn = DispatchSemaphore(value: 0)
        let recognizer = recognize(Self.improved) { page in
            guard page == 4 else { return }
            lastPage.fulfill()
            _ = goOn.wait(timeout: .now() + 20)
        }

        var holds: [String] = []
        model.beginHold = { name in
            holds.append(name)
            return { holds.removeAll { $0 == name } }
        }

        let reading = reader.readScanAgain()
        await fulfillment(of: [lastPage], timeout: 20)

        XCTAssertEqual(try text(of: book), markdown(Self.words))
        XCTAssertFalse(model.textRereads.quitWork().isRunning())
        XCTAssertNil(model.readingAgainRefusal(of: book.id), "the book can be used")
        XCTAssertEqual(holds, ["Reading a scan again"])
        // The listener has gone on to the third page, and marks a place there.
        let shown = try XCTUnwrap(reader.content)
        reader.navigateTo(chapterIndex: 0, characterOffset: try offset(of: "beside", in: shown))
        XCTAssertNotNil(reader.addBookmarkAtCurrentPosition())
        goOn.signal()
        await reading.value

        XCTAssertEqual(holds, [], "the device was still held")
        XCTAssertEqual(recognizer.requests.map(\.pageNumber), [1, 2, 3, 4])
        XCTAssertEqual(try text(of: book), markdown(Self.improved))
        let content = try XCTUnwrap(reader.content)
        XCTAssertEqual(reader.currentCharacterOffset, try offset(of: "beside", in: content))
        LibraryPersistenceService.flushPendingSave()
        for saved in [try XCTUnwrap(model.bookByID(book.id)), try recordedBook(like: book)] {
            XCTAssertEqual(
                Set(saved.bookmarks.map(\.characterOffset)),
                Set(try ["Monday", "beside", "crane"].map { try offset(of: $0, in: content) })
            )
            XCTAssertEqual(saved.pageReaderVersion, PageReaderVersions.current(for: .pdf))
        }
        XCTAssertEqual(reader.lastAnnouncement, "“\(book.title)” was read again.")
        let again = await model.scanQuestion(about: book.id)
        XCTAssertNil(again)
    }

    /// The reading stops with the book: no page more is read, the text, its
    /// record, and the package's files are as they were, nothing is said, and
    /// the next opening asks again.
    func testClosingTheBookStopsTheReading() async throws {
        let (model, reader, book) = try await openScan()
        _ = await question(of: reader)
        let files = try FileManager.default.subpathsOfDirectory(atPath: book.tmbDirectory.path).sorted()
        let secondPage = expectation(description: "the second page is being read")
        let goOn = DispatchSemaphore(value: 0)
        let recognizer = recognize(Self.improved) { page in
            guard page == 2 else { return }
            secondPage.fulfill()
            _ = goOn.wait(timeout: .now() + 20)
        }

        let reading = reader.readScanAgain()
        await fulfillment(of: [secondPage], timeout: 20)
        reader.close()
        goOn.signal()
        await reading.value

        XCTAssertEqual(recognizer.requests.map(\.pageNumber), [1, 2])
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: book.tmbDirectory.path).sorted(), files)
        XCTAssertEqual(try text(of: book), markdown(Self.words))
        XCTAssertEqual(try recordedBook(like: book).pageReaderVersion, Self.older)
        XCTAssertNil(HeldTextReadings.reading(of: book.id))
        XCTAssertNil(reader.lastAnnouncement)
        let again = await model.scanQuestion(about: book.id)
        XCTAssertEqual(again, .readAgain)
    }

    /// Recognition that stops working is no reading: the book is as it was,
    /// the listener hears so, and is asked again.
    func testAReadingThatRecognitionStoppedLeavesTheBook() async throws {
        let (model, reader, book) = try await openScan()
        _ = await question(of: reader)
        recognize([nil, nil, nil, nil])

        await reader.readScanAgain().value

        XCTAssertEqual(try text(of: book), markdown(Self.words))
        XCTAssertTrue(reader.lastAnnouncement?.hasPrefix("TextMouth couldn't read “\(book.title)” again, so it left the book as it was") == true, reader.lastAnnouncement ?? "nothing")
        try assertPlacesFollowTheirWords(in: try recordedBook(like: book))
        let again = await model.scanQuestion(about: book.id)
        XCTAssertEqual(again, .readAgain)
    }

    /// A book whose file is another by the time the listener answers isn't
    /// read, nor recorded as one that keeps its text: the next launch has to
    /// read the new file. What is said holds no error's number.
    func testABookWhoseFileWasReplacedIsLeftForTheNextLaunch() async throws {
        let (model, reader, book) = try await openScan()
        _ = await question(of: reader)
        let file = try XCTUnwrap(contents(of: book.bookFileURL))
        try (file + Data("\n% Another edition.\n".utf8)).write(to: book.bookFileURL, options: .atomic)
        recognize(Self.improved)

        await reader.readScanAgain().value
        XCTAssertEqual(reader.lastAnnouncement, "TextMouth couldn't read “\(book.title)” again, so it left the book as it was.")
        await reader.leaveScan().value

        let saved = try recordedBook(like: book)
        XCTAssertEqual(saved.pageReaderVersion, Self.older)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([saved], access: .live).map(\.id), [book.id])
        let again = await model.scanQuestion(about: book.id)
        XCTAssertNil(again, "nothing is asked about a text that is no longer the file's")
    }

    // MARK: Pages With Less Text

    /// Nothing is asked, and no reading is left behind, when the text was
    /// edited, or the book taken out of the library, while its pages were read.
    func testPoorerPagesOfAnotherTextOrOfNoBookAreNotAskedAbout() async throws {
        let edited = try makeScan(stamped: Self.older), gone = try makeScan("Quay", stamped: Self.older)
        let model = makeModel(with: [edited, gone])
        let cache = MarkdownCacheService.cacheURL(for: edited)
        let own = Data((markdown(Self.words) + "\n\nA line of my own.").utf8)
        recognize(Self.poorer) { page in
            if page == 4 { try? own.write(to: cache, options: .atomic) }
        }

        let ofEdited = await model.readScanAgain(edited.id)

        XCTAssertEqual(ofEdited, .ended("TextMouth couldn't read “\(edited.title)” again, so it left the book as it was."))
        XCTAssertEqual(contents(of: cache), own)

        let lastPage = expectation(description: "the last page is being read")
        let goOn = DispatchSemaphore(value: 0)
        recognize(Self.poorer) { page in
            guard page == 4 else { return }
            lastPage.fulfill()
            _ = goOn.wait(timeout: .now() + 20)
        }
        async let ofGone = model.readScanAgain(gone.id)
        await fulfillment(of: [lastPage], timeout: 20)
        model.removeDeletedBook(gone)
        goOn.signal()
        let ending = await ofGone

        XCTAssertEqual(ending, .stopped)
        for book in [edited, gone] { XCTAssertNil(HeldTextReadings.reading(of: book.id), book.title) }
    }

    /// Poorer pages are asked about in the reader, with nothing changed until
    /// then. Change Nothing is an answer to the first question too.
    func testPoorerPagesAreAskedAboutInTheReader() async throws {
        for (choice, pages) in [(HeldTextReading.Text.betterPages, Self.better), (.whole, Self.poorer), (nil, Self.words)] {
            let (model, reader, book) = try await openScan()
            _ = await question(of: reader)
            reader.scanQuestion = nil
            recognize(Self.poorer)

            await reader.readScanAgain().value

            XCTAssertEqual(try text(of: book), markdown(Self.words))
            let asked = PoorerPagesQuestion(scans: [.init(bookID: book.id, title: book.title, pagesWithLess: 2, home: .shared)])
            XCTAssertEqual(reader.scanQuestion, .lessText(asked))
            await reader.settle(asked, with: choice).value

            XCTAssertEqual(try text(of: book), markdown(pages))
            XCTAssertEqual(reader.lastAnnouncement, choice == nil ? nil : "1 book now has the new text.")
            try assertPlacesFollowTheirWords(in: try recordedBook(like: book), expectsMonday: choice != .whole)
            let again = await model.scanQuestion(about: book.id)
            XCTAssertNil(again)
        }
    }

    /// A question that comes up in a window behind another is told of, since VoiceOver doesn't read it there.
    func testAQuestionBehindAnotherWindowIsToldOf() async throws {
        let (_, reader, book) = try await openScan()
        _ = await question(of: reader)
        let window = OffscreenTestWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        reader.hostWindow = window
        recognize(Self.poorer)

        await reader.readScanAgain().value

        XCTAssertEqual(reader.scanQuestion, .lessText(PoorerPagesQuestion(scans: [.init(bookID: book.id, title: book.title, pagesWithLess: 2, home: .shared)])))
        XCTAssertEqual(
            reader.lastAnnouncement,
            "A question about pages with less text is open in “\(book.title)”."
        )
    }

    /// Pages that Redo Text Extraction left to the listener, who had closed
    /// Settings, are asked about as the book opens.
    func testAReaderAsksAboutThePagesOfAnEarlierRedo() async throws {
        let book = try makeScan()
        recognize(Self.poorer)
        _ = await makeModel(with: [book]).redoAllTextExtractionReturningOutcome()

        let reader = openReader(on: book, in: makeModel(with: [try recordedBook(like: book)]))
        let asked = await question(of: reader)

        XCTAssertEqual(asked, .lessText(PoorerPagesQuestion(scans: [.init(bookID: book.id, title: book.title, pagesWithLess: 2, home: .shared)])))
        XCTAssertTrue(
            ScanReadingWording.message(of: try XCTUnwrap(asked), bookTitle: book.title)
                .hasPrefix("2 pages of “\(book.title)” came back with less text than before. Nothing has changed yet.")
        )
    }
}
