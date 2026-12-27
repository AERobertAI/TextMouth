import CoreGraphics
import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// What the reader of pictures of pages makes of what text recognition finds
/// (FMT34), with a scripted recognizer in Vision's place: the pages and
/// chapters it writes, a transparent page read again on black, pages that
/// cannot be read, the refusal it gives when nothing can be, Cancel between
/// pages, and the pages it reports read.
final class PageImageReaderTests: XCTestCase {
    private typealias Script = ScriptedPageRecognizer

    // MARK: - Fixtures

    /// A picture file of `pages` plain white pages named `name`: a TIFF of
    /// several, or a PNG of one.
    private func pictureFile(pages: Int = 1, named name: String? = nil, transparent: Bool = false) throws -> URL {
        let page = try PageImageFixtures.picture(width: 120, height: 90, ground: transparent ? nil : CGColor(gray: 1, alpha: 1))
        let type: UTType = pages > 1 ? .tiff : .png
        let data = try PageImageFixtures.encoded(Array(repeating: page, count: pages), as: type)
        return try PageImageFixtures.write(data, named: name ?? (pages > 1 ? "letter.tiff" : "letter.png"), for: self)
    }

    /// `url` read as a picture file's pages with `recognizer`.
    private func read(_ url: URL, with recognizer: (any PageImageTextRecognizer)?) throws -> PageImageReader.Extraction {
        try PageImageReader.extract(PageImageFilePages(url: url), includesPages: true, recognizer: recognizer)
    }

    // MARK: - One Picture

    /// A picture's text is one page of the book, read on white once.
    func testAPictureIsOnePage() throws {
        let script = Script([.lines(PageImageFixtures.paragraph(["Harbour Office", "12 Quay Road"]))])

        let extraction = try read(try pictureFile(), with: script)

        XCTAssertEqual(extraction.markdown, "<!-- page: 1 -->\n\nHarbour Office\n12 Quay Road")
        XCTAssertTrue(extraction.report.isComplete)
        XCTAssertEqual(script.pictures, [Script.Asked(width: 120, height: 90, cornerGray: 255)])
    }

    /// A transparent picture in which nothing is found on white is read
    /// again on black, where light print shows.
    func testATransparentPictureIsReadAgainOnBlack() throws {
        let script = Script([.lines([]), .lines(PageImageFixtures.paragraph(["Ferry leaves at noon"]))])

        let extraction = try read(try pictureFile(transparent: true), with: script)

        XCTAssertEqual(script.pictures.map(\.cornerGray), [255, 0])
        XCTAssertEqual(extraction.markdown, "<!-- page: 1 -->\n\nFerry leaves at noon")
    }

    /// An opaque HEIC, which ImageIO decodes with an alpha channel (measured
    /// on macOS 26: premultiplied alpha), is judged by what it says of
    /// itself: with nothing found on white, it is not read again on black.
    func testAnOpaqueHEICIsReadOnce() async throws {
        let heic = try copyOfFormatSample("heic/page-one.heic")
        let script = Script([.lines([])])

        // Decoding the HEIC can block even with a scripted recognizer.
        // Run on XCTest's worker as a queued import would (FU43).
        XCTAssertEqual(pthread_main_np(), 0, "The HEIC would be decoded on the main thread")
        XCTAssertThrowsError(try read(heic, with: script))

        XCTAssertEqual(script.pictures.count, 1, "an opaque HEIC is not read again on black")
    }

    /// An opaque picture in which nothing is found is not read again, and
    /// imports nothing, saying so.
    func testAPictureWithoutTextIsRefused() throws {
        let script = Script([.lines([])])

        XCTAssertThrowsError(try read(try pictureFile(), with: script)) { error in
            XCTAssertEqual(error as? PageImageError, .noText(.picture, pageCount: 1))
            XCTAssertEqual(error.localizedDescription, "No text was found in this picture.")
        }
        XCTAssertEqual(script.pictures.count, 1)
    }

    /// A picture text recognition fails on is refused with the reason, as a
    /// PDF's is.
    func testAPictureRecognitionFailsOnIsRefusedWithTheReason() throws {
        let script = Script([.failure(PDFTextRecognitionError.failed("text recognition failed: the model gave up"))])

        XCTAssertThrowsError(try read(try pictureFile(), with: script)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "No text could be read from this picture: OCR could not run (text recognition failed: the model gave up)."
            )
        }
    }

    /// Without text recognition nothing can be read, and the sentence says
    /// why.
    func testWithoutTextRecognitionNothingIsRead() throws {
        XCTAssertThrowsError(try read(try pictureFile(), with: nil)) { error in
            XCTAssertEqual(
                error as? PageImageError,
                .recognitionUnavailable(.picture, reason: PageImageReader.recognitionNotAvailable)
            )
        }
    }

    // MARK: - Several Pages

    /// Each page with text of a TIFF is a chapter; a page without text keeps
    /// its marker, and is no failure.
    func testEachPageWithTextIsAChapter() throws {
        let script = Script([
            .lines(PageImageFixtures.paragraph(["Notice of works"])), .lines([]), .lines(PageImageFixtures.paragraph(["Signed, the harbour master"])),
        ])

        let extraction = try read(try pictureFile(pages: 3), with: script)

        XCTAssertEqual(
            extraction.markdown,
            "<!-- chapter: Page 1 -->\n<!-- page: 1 -->\n\nNotice of works\n\n<!-- page: 2 -->\n\n"
                + "<!-- chapter: Page 3 -->\n<!-- page: 3 -->\n\nSigned, the harbour master"
        )
        XCTAssertTrue(extraction.report.isComplete)
        XCTAssertEqual(extraction.report.pdf?.pagesWhereOCRFoundNothing, [2])
        XCTAssertEqual(script.pictures.count, 3)
    }

    /// A page text recognition fails on is left out and named, while the
    /// others are read, and the report keeps the original.
    func testAPageThatFailsIsNamedAndTheOthersRead() throws {
        let script = Script([
            .lines(PageImageFixtures.paragraph(["Notice of works"])),
            .failure(PDFTextRecognitionError.failed("text recognition failed: the model gave up")),
            .lines(PageImageFixtures.paragraph(["Signed"])),
        ])

        let extraction = try read(try pictureFile(pages: 3), with: script)

        XCTAssertFalse(extraction.report.isComplete)
        XCTAssertEqual(
            extraction.report.message,
            "Text recognition could not read 1 of 3 pages: page 2 (text recognition failed: the model gave up)."
        )
        XCTAssertTrue(extraction.markdown.contains("<!-- page: 2 -->"), extraction.markdown)
        XCTAssertTrue(extraction.markdown.hasSuffix("Signed"), extraction.markdown)
    }

    /// When every page fails, nothing is imported, and the sentence names
    /// the pages and why.
    func testABookWhosePagesAllFailIsRefusedNamingThem() throws {
        let failure = PDFTextRecognitionError.failed("text recognition failed: the model gave up")
        let script = Script([.failure(failure), .failure(failure)])

        XCTAssertThrowsError(try read(try pictureFile(pages: 2), with: script)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "Text recognition could not read any of the 2 pages: pages 1 and 2 (text recognition failed: the model gave up)."
            )
        }
    }

    /// Once text recognition proves unavailable, no later page asks it, and
    /// the book is refused with the reason.
    func testRecognitionUnavailableStopsAsking() throws {
        let script = Script([.failure(PDFTextRecognitionError.unavailable("text recognition failed: no model"))])

        XCTAssertThrowsError(try read(try pictureFile(pages: 3), with: script)) { error in
            XCTAssertEqual(
                error as? PageImageError, .recognitionUnavailable(.picture, reason: "text recognition failed: no model")
            )
        }
        XCTAssertEqual(script.pictures.count, 1)
    }

    /// Several pages without text are refused, counting them.
    func testSeveralPagesWithoutTextAreRefused() throws {
        XCTAssertThrowsError(try read(try pictureFile(pages: 2), with: Script([]))) { error in
            XCTAssertEqual(error.localizedDescription, "No text was found on any of the 2 pages of this picture.")
        }
    }

    /// What a book's first page tells of its script is known when the next is
    /// read, and the next book is read without it (B224).
    func testABooksScriptIsKnownFromItsFirstPage() throws {
        let url = try pictureFile(pages: 3)
        let recognizer = ScriptLearningRecognizer()
        for _ in 1...2 { _ = try read(url, with: recognizer) }
        XCTAssertEqual(recognizer.knewTheScript, [false, true, true, false, true, true])
    }

    // MARK: - A Book That Is Read Again

    /// A page that text recognition fails on this time, or finds clearly less
    /// on, keeps the text it has in the book's content.md (B56), and the
    /// others take the new reading. Nothing is missing, so no sentence warns,
    /// and only the log names those pages. A page a few letters short keeps
    /// its text too, without a word.
    func testAPageReadWorseThanBeforeKeepsItsText() throws {
        let url = try pictureFile(pages: 4)
        let earlier = try read(url, with: Script([
            ["Notice"], ["The ferry timetable changes", "on Monday, the third of May."], ["Tickets are sold", "on the quay."], ["The end"],
        ].map { .lines(PageImageFixtures.paragraph($0)) }))
        let failure = PDFTextRecognitionError.failed("the model gave up")
        /// The book read again, whose content.md is `earlier`.
        func reread(_ answers: [Script.Answer], keeping markdown: String) throws -> PageImageReader.Extraction {
            try PageImageReader.extract(PageImageFilePages(url: url), includesPages: true, recognizer: Script(answers), keeping: markdown)
        }

        let again = try reread([
            .lines(PageImageFixtures.paragraph(["Notice of works"])), .lines(PageImageFixtures.paragraph(["on Monday, the third of May."])),
            .failure(failure), .lines(PageImageFixtures.paragraph(["The"])),
        ], keeping: earlier.markdown)

        XCTAssertEqual(again.markdown, earlier.markdown.replacingOccurrences(of: "Notice", with: "Notice of works"))
        // This reading's own text of every page stands beside it (B225).
        XCTAssertEqual(again.wholeMarkdown, try read(url, with: Script([
            .lines(PageImageFixtures.paragraph(["Notice of works"])), .lines(PageImageFixtures.paragraph(["on Monday, the third of May."])),
            .failure(failure), .lines(PageImageFixtures.paragraph(["The"])),
        ])).markdown)
        XCTAssertEqual(again.report.pdf?.pagesWithLessText, [2, 4])
        XCTAssertEqual(again.report.pdf?.leavesTextsToChoose, false, "recognition failed on the third page")
        XCTAssertTrue(again.report.isComplete, again.report.message)
        XCTAssertEqual(again.report.pdf?.pagesKeepingEarlierText, [2, 3])
        XCTAssertEqual(
            again.report.logMessage,
            "2 of 4 pages keep the text they had: page 2 (it was read with 24 letters fewer); page 3 (the model gave up)."
        )

        // The content.md of a book of other pages says nothing of these.
        let other = try reread([.lines(PageImageFixtures.paragraph(["Notice"])), .failure(failure)], keeping: "<!-- page: 1 -->\n\nThe ferry timetable")
        XCTAssertFalse(other.markdown.contains("ferry"), other.markdown)
        XCTAssertEqual(other.report.pdf?.pagesWhereOCRCouldNotRun, [2])
        // A book none of whose pages reads now is refused as ever, for its next launch.
        XCTAssertThrowsError(try reread([failure, failure, failure, failure].map { .failure($0) }, keeping: earlier.markdown)) { error in
            XCTAssertFalse(ReaderRefusal.isLasting(error), "\(error)")
        }
    }

    // MARK: - Progress and Cancel

    /// The import reading the book hears the pages read, from none to all.
    func testThePagesReadAreReported() throws {
        var reports: [String] = []
        let script = Script([.lines(PageImageFixtures.paragraph(["One"])), .lines(PageImageFixtures.paragraph(["Two"])), .lines([])])

        _ = try ImportPageProgress.reporting(to: { done, total in reports.append("\(done)/\(total)") }) {
            try read(try pictureFile(pages: 3), with: script)
        }

        XCTAssertEqual(reports, ["0/3", "1/3", "2/3", "3/3"])
    }

    /// Cancel stops the reading before the next page, as an import's Cancel
    /// stops TextMouth's own readers, and before the first when it came
    /// first.
    func testCancelStopsBeforeTheNextPage() throws {
        let url = try pictureFile(pages: 3)
        let script = Script([.lines(PageImageFixtures.paragraph(["One"])), .lines(PageImageFixtures.paragraph(["Two"]))])
        let cancellation = ImportCancellation()

        XCTAssertThrowsError(
            try ImportCancellation.$current.withValue(cancellation) {
                try ImportPageProgress.reporting(to: { done, _ in if done == 1 { cancellation.cancel() } }) {
                    try read(url, with: script)
                }
            }
        ) { error in
            XCTAssertTrue(error is ImportCancelled, "\(error)")
        }
        XCTAssertEqual(script.pictures.count, 1, "the page after the cancel was not read")

        let early = Script([.lines(PageImageFixtures.paragraph(["One"]))])
        let cancelled = ImportCancellation()
        cancelled.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancelled) { try read(url, with: early) }) { error in
            XCTAssertTrue(error is ImportCancelled, "\(error)")
        }
        XCTAssertEqual(early.pictures.count, 0)
    }

    /// A Cancel heard between two readings of one page, before its lost lines
    /// are read again, stops the book as well: the page is no failure.
    func testCancelWithinAPageStopsTheBook() throws {
        let script = Script([.lines(PageImageFixtures.paragraph(["One"])), .failure(ImportCancelled())])

        XCTAssertThrowsError(try read(try pictureFile(pages: 3), with: script)) { error in
            XCTAssertTrue(error is ImportCancelled, "\(error)")
        }
        XCTAssertEqual(script.pictures.count, 2, "the page after the cancel was not read")
    }

    /// Without pages, the same pages write the same text and chapters, and
    /// no marker.
    func testWithoutPagesNoMarkerIsWritten() throws {
        let script = Script([.lines(PageImageFixtures.paragraph(["Notice of works"])), .lines([])])

        let extraction = try PageImageReader.extract(
            PageImageFilePages(url: try pictureFile(pages: 2)), includesPages: false, recognizer: script
        )

        XCTAssertEqual(extraction.markdown, "<!-- chapter: Page 1 -->\nNotice of works")
    }
}
