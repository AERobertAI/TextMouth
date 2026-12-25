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
    /// and is tried once more. Redo Text Extraction leaves all of it as it is
    /// and names the book, until every page reads as well as before (B225).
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
        let refused = await library.redoAllTextExtractionReturningOutcome()
        XCTAssertEqual(refused, LibraryViewModel.textReextractionOutcome(skippedInCloud: 0, unread: [book.title]))
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), text("Notice of works", timetable))

        recognize("Notice of the works", "\(timetable), the third of May")
        let redone = await library.redoAllTextExtractionReturningOutcome()
        XCTAssertEqual(redone, LibraryViewModel.textReextractionOutcome(skippedInCloud: 0))
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), text("Notice of the works", "\(timetable), the third of May"))
        XCTAssertEqual(library.bookByID(book.id)?.pageReaderVersion, PageReaderVersions.current(for: .pdf))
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
