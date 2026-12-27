import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A PDF whose pictures OCR could not read is imported the way an EPUB
/// missing chapters is (TODO T09): the book is added with all the text that
/// could be read, the reader is warned once with the pages and why, the
/// original file is kept whatever the "After Importing a Book" preference
/// says, and every cache generation logs the pages as one
/// `PDF_INCOMPLETE_CONTENT` line. A ZIP batch lists such a PDF as a book
/// with pages that could not be read, not as one missing chapters.
///
/// Vision works on the Macs these tests run on, so each test chooses how
/// PDF extraction reads pictures (`PDFFixtures.withDefaultRecognizer`):
/// with no recognizer, OCR is unavailable, as it would be where Vision
/// cannot run.
final class PDFImportReportTests: XCTestCase {

    // MARK: - Importing

    /// An import returns the PDF's page report, and the warning to give: the
    /// report's sentence, then that the original file was kept. The book
    /// holds the embedded text that could be read.
    func testImportReportsThePagesOCRCouldNotRead() throws {
        let pdf = try PDFFixtures.captionedPicture(for: self)

        let imported = try PDFFixtures.withDefaultRecognizer(nil) { try importWithReport(pdf) }

        XCTAssertTrue(imported.keepsOriginal)
        XCTAssertEqual(imported.report.pdf?.pagesWhereOCRCouldNotRun, [1])
        XCTAssertEqual(imported.warning, Self.unreadPictureWarning)
        XCTAssertEqual(
            try String(contentsOf: MarkdownCacheService.cacheURL(for: imported.book), encoding: .utf8),
            "<!-- page: 1 -->\n\n\(PDFFixtures.caption)"
        )
    }

    /// A PDF read in full has nothing to warn about and leaves the original
    /// to the preference, and its report still says how its pages were read.
    func testCompletePDFImportHasNoWarning() throws {
        let pdf = try PDFFixtures.captionedPicture(for: self)

        let imported = try PDFFixtures.withDefaultRecognizer(ScriptedTextRecognizer.findingNothing()) {
            try importWithReport(pdf)
        }

        XCTAssertFalse(imported.keepsOriginal)
        XCTAssertNil(imported.warning)
        XCTAssertEqual(
            imported.report.pdf?.summary,
            "Its only page has embedded text only. OCR found no text on page 1."
        )
    }

    // MARK: - Completing an Import in the Library

    /// End to end: the book is added with its embedded text, the warning is
    /// given once, the original stays although the preference says to
    /// delete it, nothing more is asked, and the import is logged once.
    @MainActor
    func testIncompletePDFImportWarnsOnceAddsTheBookAndKeepsTheOriginal() throws {
        let title = Self.uniqueTitle()
        let pdf = try PDFFixtures.captionedPicture(for: self, named: "\(title).pdf")

        try withImportDeleteBehavior(.deleteAfterImport) {
            let imported = try PDFFixtures.withDefaultRecognizer(nil) { try importWithReport(pdf) }
            let library = Self.emptyLibrary()

            library.completeSingleImportedBook(imported, originalURL: pdf)

            XCTAssertEqual(library.library.books.map(\.title), [title])
            XCTAssertTrue(FileManager.default.fileExists(atPath: pdf.path))
            XCTAssertTrue(library.showError)
            XCTAssertEqual(library.errorMessage, Self.unreadPictureWarning)
            XCTAssertTrue(library.importDecisions.isEmpty)
            let lines = debugLogLines(containing: "PDF_INCOMPLETE_CONTENT: \(title): ")
            XCTAssertEqual(lines.count, 1, "\(lines)")
            XCTAssertTrue(
                lines.first?.hasSuffix("PDF_INCOMPLETE_CONTENT: \(title): \(Self.unreadPictureProblem)") == true,
                "\(lines)"
            )
        }
    }

    // MARK: - ZIP Batches

    /// A batch's summary lists PDFs whose pictures OCR could not read as
    /// books with pages that could not be read, after the books missing
    /// chapters, each with its report's sentence.
    func testZIPSummaryListsPDFsWithUnreadPagesApartFromBooksMissingChapters() {
        let twoOfNine = "OCR could not run on 2 of 9 pages, so text found only in their images is missing: "
            + "pages 4 and 5 (text recognition is not available)."
        let result = ZipImportResult(
            books: [
                Book(title: "Partial", format: .epub, filePath: "/tmp/partial.epub", md5Hash: "a"),
                Book(title: "Plates", format: .pdf, filePath: "/tmp/plates.pdf", md5Hash: "b"),
                Book(title: "Charts", format: .pdf, filePath: "/tmp/charts.pdf", md5Hash: "c")
            ],
            failures: [],
            incompleteBooks: [
                ZipImportFailure(fileName: "partial.epub", message: "1 of 3 chapters could not be read."),
                ZipImportFailure(fileName: "plates.pdf", message: Self.unreadPictureProblem, missing: .pages),
                ZipImportFailure(fileName: "charts.pdf", message: twoOfNine, missing: .pages)
            ]
        )

        XCTAssertTrue(result.keepsOriginal)
        XCTAssertEqual(
            result.failureSummary,
            "Imported 3 books, but 1 book is missing chapters:\npartial.epub: 1 of 3 chapters could not be read.\n"
                + "2 books have pages that could not be read:\nplates.pdf: \(Self.unreadPictureProblem)\n"
                + "charts.pdf: \(twoOfNine)\nThe original file was kept."
        )
    }

    /// End to end: a batch with a PDF whose picture OCR could not read adds
    /// every book, lists that PDF's file and pages, and keeps the archive
    /// although the preference says to delete it.
    @MainActor
    func testZIPBatchListsThePDFWithUnreadPagesAndKeepsTheArchive() throws {
        let notes = try PDFFixtures.makePDF(for: self, named: "notes.pdf") { context, _ in
            PDFFixtures.drawText("Tide tables are posted beside the ramp.", size: 12, at: CGPoint(x: 72, y: 700), in: context)
        }
        let plates = try PDFFixtures.captionedPicture(for: self, named: "plates.pdf")
        let archive = plates.deletingLastPathComponent().appendingPathComponent("batch.zip")
        try Data("stands in for the ZIP the books came from".utf8).write(to: archive)

        let result = PDFFixtures.withDefaultRecognizer(nil) {
            FileImportService.importSupportedFiles([notes, plates], toFolder: "")
        }
        for package in result.books.map(\.tmbDirectory) {
            addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        }

        XCTAssertEqual(result.books.count, 2)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(
            result.incompleteBooks,
            [ZipImportFailure(fileName: "plates.pdf", message: Self.unreadPictureProblem, missing: .pages)]
        )
        withImportDeleteBehavior(.deleteAfterImport) {
            let library = Self.emptyLibrary()

            library.completeZIPImport(result, originalURL: archive, folderPath: "")

            XCTAssertEqual(library.library.books.count, 2)
            XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
            XCTAssertTrue(library.showError)
            XCTAssertEqual(
                library.errorMessage,
                "Imported 2 books, but 1 book has pages that could not be read:\n"
                    + "plates.pdf: \(Self.unreadPictureProblem)\nThe original file was kept."
            )
        }
    }

    // MARK: - Cache Rebuilds

    /// A rebuild of a PDF whose pictures OCR can no longer read still
    /// succeeds, carries the page report, and logs the pages once per
    /// generation rather than alerting; a generation that read everything
    /// logs nothing.
    func testCacheRebuildLogsThePagesOCRCouldNotRead() throws {
        let title = Self.uniqueTitle()
        let pdf = try PDFFixtures.captionedPicture(for: self, named: "\(title).pdf")
        var book = try PDFFixtures.withDefaultRecognizer(ScriptedTextRecognizer.findingNothing()) {
            try importWithReport(pdf).book
        }
        XCTAssertEqual(debugLogLines(containing: "PDF_INCOMPLETE_CONTENT: \(title): "), [])

        let rebuiltIndex = PDFFixtures.withDefaultRecognizer(nil) {
            MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book)
        }
        let generated = try PDFFixtures.withDefaultRecognizer(nil) {
            try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: book))
        }

        XCTAssertNotNil(rebuiltIndex)
        XCTAssertEqual(book.cacheFormatVersion, MarkdownCacheService.currentCacheVersion)
        XCTAssertEqual(generated.report.pdf?.pagesWhereOCRCouldNotRun, [1])
        let lines = debugLogLines(containing: "PDF_INCOMPLETE_CONTENT: \(title): ")
        XCTAssertEqual(lines.count, 2, "\(lines)")
        XCTAssertTrue(
            lines.allSatisfy { $0.hasSuffix("PDF_INCOMPLETE_CONTENT: \(title): \(Self.unreadPictureProblem)") },
            "\(lines)"
        )
    }

    /// A scan of which a page is read clearly worse this time keeps that page's
    /// words when a rebuild reads it again, takes the new text of the other,
    /// and is tried once more, without a question. Redo Text Extraction leaves
    /// all of it as it is and asks about it (`HeldTextReadingTests`), until
    /// every page reads as well as before (B225).
    @MainActor
    func testAScanReadWorseThanBeforeKeepsItsWords() async throws {
        let previous = PDFTextParser.defaultRecognizer
        defer { PDFTextParser.defaultRecognizer = previous }
        /// Has the scan's two pages read as `first` and `second` from now on.
        func recognize(_ first: String, _ second: String) {
            PDFTextParser.defaultRecognizer = ScriptedTextRecognizer { request in
                [PDFFixtures.line(request.pageNumber == 1 ? first : second, at: request.region)]
            }
        }
        let title = Self.uniqueTitle(), timetable = "The ferry timetable changes on Monday"
        let pdf = try PDFFixtures.makePDF(for: self, pages: 2, named: "\(title).pdf") { _, _ in }
        recognize("Notice", timetable)
        var book = try importWithReport(pdf).book
        let cache = MarkdownCacheService.cacheURL(for: book)
        /// The book's text with the first page reading `first`, the second `second`.
        func text(_ first: String, _ second: String) -> String { "<!-- page: 1 -->\n\n\(first)\n\n<!-- page: 2 -->\n\n\(second)" }
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), text("Notice", timetable))

        recognize("Notice of works", "The ferry")
        let index = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        try book.saveBookInfoThrowing(contentIndex: index)
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), text("Notice of works", timetable))
        XCTAssertNil(HeldTextReadings.reading(of: book.id))
        XCTAssertTrue(PageReaderVersions.notesFailure(book.pageReaderVersion), book.pageReaderVersion ?? "no stamp")
        // The next launch reads the book again without comparing the texts first, which would read every page twice more.
        XCTAssertTrue(PageReaderVersions.isDueForPages(book))
        PDFTextParser.defaultRecognizer = ScriptedTextRecognizer { _ in
            XCTFail("a page was read to compare the texts")
            return []
        }
        XCTAssertEqual(try LibraryViewModel.pageUpgradeCheck(of: book, access: .live), .readAgain)

        let library = Self.emptyLibrary()
        library.library = Library(books: [book])
        recognize("Notice of the works", "The ferry")
        let poorer = await library.redoAllTextExtractionReturningOutcome()
        XCTAssertEqual(poorer, .success(nil))
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), text("Notice of works", timetable))
        let question = await library.poorerPagesQuestion()
        XCTAssertEqual(question?.scans.map(\.title), [book.title])

        recognize("Notice of the works", "\(timetable), the third of May")
        let redone = await library.redoAllTextExtractionReturningOutcome()
        XCTAssertEqual(redone, LibraryViewModel.textReextractionOutcome(skippedInCloud: 0))
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), text("Notice of the works", "\(timetable), the third of May"))
        XCTAssertEqual(library.bookByID(book.id)?.pageReaderVersion, PageReaderVersions.current(for: .pdf))
    }

    // MARK: - Recognition That Stops (B252)

    /// The system's error when a program's compiled recognition models are
    /// gone, as it printed for a test program whose own cache was emptied.
    private struct LostModels: Error, CustomStringConvertible {
        var description: String {
            "e5rtError(\"e5rt_execution_stream_operation_create_precompiled_compute_operation_with_options call failed\", 13)"
        }
    }

    /// That failure is told apart from one of a single page, and from a page
    /// without text.
    func testLostModelsAreToldFromAFailedPage() {
        XCTAssertEqual(
            VisionTextRecognition.recognitionError(for: LostModels()), .stopped("text recognition stopped")
        )
        XCTAssertFalse(PDFTextRecognitionError.isStop(VisionTextRecognition.recognitionError(for: CocoaError(.fileReadUnknown))))
    }

    /// What helps comes first, in the device's own terms. Little room is told
    /// only when there is, and as what it may be, not as the cause.
    func testAStopSaysWhatHelpsAndNoCauseForCertain() {
        let mac = "Text recognition has stopped working. Quit TextMouth and open it again."
        let phone = "Text recognition has stopped working. Close TextMouth in the App Switcher and open it again."
        let space = " This can happen when there is little free space, so freeing some may help."
        for (free, isPhone, words) in [
            (7_000_000_000, false, mac + space), (50_000_000_000, false, mac), (nil, false, mac),
            (1_000_000_000, true, phone + space), (7_000_000_000, true, phone),
        ] as [(Int64?, Bool, String)] {
            XCTAssertEqual(TextRecognitionStop(freeBytes: free, isPhone: isPhone).message(isPhone: isPhone), words)
        }
    }

    /// A scan whose recognition stops on its second page is added with the page
    /// read, and says what helps and, in its reader, that pages are missing.
    /// Each launch reads it again: one on which recognition stops later gains
    /// the pages it read, and one on which it stops earlier loses none.
    @MainActor
    func testAScanWhoseRecognitionStopsIsFinishedAtALaterLaunch() async throws {
        let previous = PDFTextParser.defaultRecognizer
        defer { PDFTextParser.defaultRecognizer = previous }
        let stopping = Self.stopping(afterPage: 1)
        PDFTextParser.defaultRecognizer = stopping
        let title = Self.uniqueTitle()
        let pdf = try PDFFixtures.makePDF(for: self, pages: 6, named: "\(title).pdf") { _, _ in }

        let imported = try importWithReport(pdf)

        XCTAssertEqual(stopping.requests.map(\.pageNumber), [1, 2, 3, 4], "no page is asked after three in a row failed")
        XCTAssertEqual(imported.report.pdf?.pagesWhereOCRCouldNotRun, [2, 3, 4, 5, 6])
        let warning = try XCTUnwrap(imported.warning)
        XCTAssertTrue(warning.hasPrefix("Text recognition has stopped working."), warning)
        XCTAssertTrue(warning.contains("TextMouth reads those pages the next time it starts."), warning)
        var book = imported.book
        XCTAssertTrue(PageReaderVersions.isDueForPages(book), book.pageReaderVersion ?? "no stamp")
        XCTAssertEqual(try ReaderViewModel.readContent(of: book).missingFiles, .pageTexts)
        let cache = MarkdownCacheService.cacheURL(for: book)
        /// How many of the pages the book's text has.
        func pagesRead() throws -> Int {
            let text = try String(contentsOf: cache, encoding: .utf8)
            return (1...6).count { text.contains("Page \($0) of the notice") }
        }
        XCTAssertEqual(try pagesRead(), 1)

        // Stopped again at the next two launches: no page is lost, the book
        // stays due, and the listener is told.
        let library = Self.emptyLibrary()
        library.library = Library(books: [book])
        let message = TextRecognitionStop.now().message
        for stop in [3, 1] {
            PDFTextParser.defaultRecognizer = Self.stopping(afterPage: stop)
            let heard = VoiceOverAnnouncer.recordedAnnouncements.count
            await withCheckedContinuation { continuation in
                library.extractMissingContentCaches { continuation.resume() }
            }
            XCTAssertEqual(try pagesRead(), 3, "stopped after page \(stop)")
            XCTAssertTrue(PageReaderVersions.isDueForPages(try XCTUnwrap(library.bookByID(book.id))))
            XCTAssertEqual(
                VoiceOverAnnouncer.recordedAnnouncements.dropFirst(heard).map(\.message).filter { $0 == message }, [message]
            )
        }
        let partial = try String(contentsOf: cache, encoding: .utf8)

        // Redo Text Extraction says the same, and changes nothing.
        let redone = await library.redoAllTextExtractionReturningOutcome()
        XCTAssertEqual(redone, LibraryViewModel.textReextractionOutcome(
            skippedInCloud: 0, unread: [book.title], recognitionStop: .now()
        ))
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), partial)

        // Read in full once recognition works again.
        PDFTextParser.defaultRecognizer = ScriptedTextRecognizer { request in
            [PDFFixtures.line("Page \(request.pageNumber) of the notice", at: request.region)]
        }
        book = try XCTUnwrap(library.bookByID(book.id))
        _ = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        XCTAssertEqual(try pagesRead(), 6)
        XCTAssertEqual(book.pageReaderVersion, PageReaderVersions.current(for: .pdf))
        XCTAssertNil(try ReaderViewModel.readContent(of: book).missingFiles)
    }

    /// One page that fails so while a later one is read may be the page's own
    /// fault: the others are read, and the book is read once more, not at
    /// every launch forever.
    func testOnePageThatAlwaysFailsHoldsUpNoBook() throws {
        let previous = PDFTextParser.defaultRecognizer
        defer { PDFTextParser.defaultRecognizer = previous }
        PDFTextParser.defaultRecognizer = ScriptedTextRecognizer { request in
            guard request.pageNumber != 2 else { throw PDFTextRecognitionError.stopped("text recognition stopped") }
            return [PDFFixtures.line("Page \(request.pageNumber) of the notice", at: request.region)]
        }
        let pdf = try PDFFixtures.makePDF(for: self, pages: 4, named: "\(Self.uniqueTitle()).pdf") { _, _ in }

        let imported = try importWithReport(pdf)

        XCTAssertEqual(imported.report.pdf?.pagesWhereOCRCouldNotRun, [2])
        let warning = try XCTUnwrap(imported.warning)
        XCTAssertTrue(warning.contains("page 2"), warning)
        XCTAssertFalse(warning.contains("Quit TextMouth"), "recognition works again: \(warning)")
        var book = imported.book
        XCTAssertTrue(PageReaderVersions.isDueForPages(book), book.pageReaderVersion ?? "no stamp")
        _ = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        XCTAssertFalse(PageReaderVersions.isDueForPages(book), book.pageReaderVersion ?? "no stamp")
        XCTAssertEqual(try ReaderViewModel.readContent(of: book).missingFiles, .pagesNeedRedo, "Page 2 is still missing after the retry")
        XCTAssertTrue(try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8).contains("Page 4 of the notice"))
    }

    /// Page two is still empty when the retry fails for a different reason.
    /// Only a complete reading can retire the warning.
    func testARetryWithAPageErrorAfterAStopKeepsTheWarning() throws {
        let previous = PDFTextParser.defaultRecognizer
        defer { PDFTextParser.defaultRecognizer = previous }
        let pdf = try PDFFixtures.makePDF(for: self, pages: 2, named: "\(Self.uniqueTitle()).pdf") { _, _ in }
        PDFTextParser.defaultRecognizer = Self.stopping(afterPage: 1)
        var book = try importWithReport(pdf).book
        XCTAssertEqual(MissingBookFiles.pageNote(for: book), .pageTexts)

        PDFTextParser.defaultRecognizer = ScriptedTextRecognizer { request in
            guard request.pageNumber != 2 else { throw PDFTextRecognitionError.failed("page error") }
            return [PDFFixtures.line("Page 1 of the notice", at: request.region)]
        }
        _ = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        XCTAssertFalse(PageReaderVersions.isDueForPages(book))
        XCTAssertEqual(try ReaderViewModel.readContent(of: book).missingFiles, .pagesNeedRedo)

        PDFTextParser.defaultRecognizer = Self.stopping(afterPage: 2)
        _ = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        XCTAssertNil(try ReaderViewModel.readContent(of: book).missingFiles)
    }

    /// Recognition that stops is no fault of the book's, so it never ends the
    /// trying, and a scan none of whose pages could be read is not added.
    func testRecognitionThatStopsNeverEndsTheTrying() throws {
        let previous = PDFTextParser.defaultRecognizer
        defer { PDFTextParser.defaultRecognizer = previous }
        let pdf = try PDFFixtures.makePDF(for: self, pages: 2, named: "\(Self.uniqueTitle()).pdf") { _, _ in }
        PDFTextParser.defaultRecognizer = Self.stopping(afterPage: 1)
        var book = try importWithReport(pdf).book
        let stamp = book.pageReaderVersion
        try FileManager.default.removeItem(at: MarkdownCacheService.cacheURL(for: book))
        PDFTextParser.defaultRecognizer = Self.stopping(afterPage: 1)

        _ = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))

        XCTAssertEqual(book.pageReaderVersion, stamp)
        PDFTextParser.defaultRecognizer = Self.stopping(afterPage: 0)
        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: pdf)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Quit TextMouth and open it again."), error.localizedDescription)
        }
    }

    /// A document of iWork '09 whose pages text recognition stopped on (B252)
    /// is not added in part: no later launch reads such a book again.
    func testAnOldDocumentIsNotAddedWhenRecognitionStops() throws {
        let previous = PDFTextParser.defaultRecognizer
        defer { PDFTextParser.defaultRecognizer = previous }
        PDFTextParser.defaultRecognizer = Self.stopping(afterPage: 1)
        let preview = try PDFFixtures.makePDF(for: self, pages: 2, named: "Preview.pdf") { _, _ in }
        let document = try makeIWorkFile(named: "old.pages", entries: [
            TestZIPEntry("index.xml", Data("<sl:document/>".utf8)), TestZIPEntry("QuickLook/Preview.pdf", try Data(contentsOf: preview)),
        ])

        XCTAssertThrowsError(try IWorkDocumentReader.extract(from: document, format: .iworkPages)) { error in
            XCTAssertTrue(error is TextRecognitionStopped, "\(error)")
        }
    }

    /// A recognizer that reads the pages up to `page`, then loses its models.
    private static func stopping(afterPage page: Int) -> ScriptedTextRecognizer {
        ScriptedTextRecognizer { request in
            guard request.pageNumber <= page else { throw PDFTextRecognitionError.stopped("text recognition stopped") }
            return [PDFFixtures.line("Page \(request.pageNumber) of the notice", at: request.region)]
        }
    }

    // MARK: - Helpers

    /// What OCR being unavailable leaves missing from the one-page PDF with
    /// a captioned picture.
    private static let unreadPictureProblem =
        "OCR could not run on the PDF's only page, so text found only in its images is missing: "
            + "page 1 (text recognition is not available)."

    /// The warning an import of that PDF gives.
    private static let unreadPictureWarning = "\(unreadPictureProblem) The original file was kept."

    /// A title no other test uses, so this test's log lines can be found.
    private static func uniqueTitle() -> String {
        "Harbour Plates \(UUID().uuidString.prefix(8))"
    }

    /// Import `source` through the production path into the hosted tests'
    /// isolated library, removing its package when the test ends.
    private func importWithReport(_ source: URL) throws -> ImportedBook {
        let imported = try FileImportService.importFileWithReport(from: source)
        let package = imported.book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        return imported
    }

    /// A library model with no books that starts no disk maintenance, so only
    /// the import under test can raise an alert.
    @MainActor
    private static func emptyLibrary() -> LibraryViewModel {
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        return library
    }

    /// Run `body` with the "After Importing a Book" preference set to
    /// `behavior`, restoring the previous preference afterwards.
    @MainActor
    private func withImportDeleteBehavior(_ behavior: ImportDeleteBehavior, _ body: () throws -> Void) rethrows {
        let config = ConfigService.shared
        let previous = config.config.importDeleteBehavior
        config.config.importDeleteBehavior = behavior
        defer { config.config.importDeleteBehavior = previous }
        try body()
    }
}
