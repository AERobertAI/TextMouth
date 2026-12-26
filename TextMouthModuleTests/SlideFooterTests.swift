import XCTest
@testable import TextMouthParsers

/// The header, the footer, and the date of a presentation's slides (DR16), as
/// each of the three slide readers finds them: read only when they are asked
/// for, after the text of the slide where they first apply or have changed,
/// and the choice of hearing slide numbers in the headings.
final class SlideFooterTests: XCTestCase {

    // MARK: - Fixtures

    /// The HTML body of the deck in the file at `url`, read as `reading`, one
    /// string for each block. (Not through `readDeck(at:)`, which reads on
    /// another thread, where no reading is asked for.)
    private func lines(of url: URL, as reading: MarginReading) throws -> [String] {
        try MarginReading.$current.withValue(reading) {
            odfBodyLines(SlideBookWriter.html(of: try SlideDeckReader.deck(at: url), includesPages: false))
        }
    }

    /// Asserts that the deck at `url` reads as `expected` with headers and
    /// footers, and as the same without them when they are not asked for.
    private func assertReads(
        _ url: URL, _ expected: [String], file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertEqual(try lines(of: url, as: .headersAndFooters), expected, file: file, line: line)
        for reading in [MarginReading.neither, .comments] {
            XCTAssertEqual(
                try lines(of: url, as: reading), expected.filter { !$0.contains("Header: ") && !$0.contains("Footer: ") }, file: file, line: line
            )
        }
    }

    // MARK: - PowerPoint

    /// Omitting automatic numbers leaves both the page labels and every
    /// author's word, even a number typed at the start of a title.
    func testSlideNumbersAreIndependentOfTitlesAndPageLabels() {
        let deck = SlideDeck(slides: [
            Slide(number: 4, title: "4 Ways to Moor"), Slide(number: 5, isHidden: true), Slide(number: 6)
        ])
        let numbered = SlideBookWriter.html(of: deck, includesPages: true)
        let plain = MarginReading.$current.withValue(.skipSlideNumbers) {
            SlideBookWriter.html(of: deck, includesPages: true)
        }
        XCTAssertTrue(numbered.contains("Slide 4: 4 Ways to Moor"))
        XCTAssertTrue(numbered.contains("Slide 6"))
        XCTAssertEqual(
            plain, numbered.replacingOccurrences(of: "Slide 4: ", with: "").replacingOccurrences(of: "Slide 6", with: "Untitled slide")
        )
        XCTAssertTrue(plain.contains("aria-label=\"4\""))
        XCTAssertTrue(plain.contains("aria-label=\"6\""))
        XCTAssertFalse(plain.contains("aria-label=\"5\""))
    }

    /// Keynote writes the same headings through the same writer, from a
    /// package or a single file. Slide 3 of this deck is hidden.
    func testKeynoteCanSkipSlideNumbers() throws {
        for path in ["keynote/tide-table-talk.key", "keynote/tide-table-talk-package.key"] {
            let url = try copyOfFormatSample(path)
            // Markdown writes the colon after a slide's number as "\\:".
            func words() throws -> String {
                try IWorkDocumentReader.extract(from: url, format: .iworkKeynote).markdown.replacingOccurrences(of: "\\:", with: ":")
            }
            let numbered = try words()
            let plain = try MarginReading.$current.withValue(.skipSlideNumbers) { try words() }
            XCTAssertTrue(numbered.contains("Slide 1: Reading a Tide Table"), path)
            XCTAssertTrue(numbered.contains("Slide 4: Questions"), path)
            XCTAssertTrue(plain.contains("Untitled slide"), path)
            XCTAssertEqual(plain, numbered.replacingOccurrences(of: "Slide 1: ", with: "")
                .replacingOccurrences(of: "Slide 2", with: "Untitled slide")
                .replacingOccurrences(of: "Slide 4: ", with: ""), path)
        }
    }

    /// The footer precedes the date in the file. The date comes first
    /// when read, whichever order PowerPoint saved the boxes in.
    private func pptxFooter(date: String, _ footer: String) -> String {
        pptxShape("<a:p><a:r><a:t>\(footer)</a:t></a:r></a:p>", placeholder: "type=\"ftr\" idx=\"11\"")
            + pptxShape("<a:p><a:fld id=\"{1}\" type=\"datetime1\"><a:t>\(date)</a:t></a:fld></a:p>", placeholder: "type=\"dt\" idx=\"10\"")
            + pptxShape("<a:p><a:fld id=\"{2}\" type=\"slidenum\"><a:t>7</a:t></a:fld></a:p>", placeholder: "type=\"sldNum\" idx=\"12\"")
    }

    /// The footer is read once, after the first slide's text, and again where
    /// it changes; a slide without one is no change, and a hidden slide's is
    /// not read. It stands before the speaker's notes.
    func testAPowerPointFooter() throws {
        let slide = { (title: String, footer: String) in
            self.pptxSlideXML(self.pptxTitle(title) + footer + self.pptxShape(self.pptxParagraph("About \(title)")))
        }
        let usual = pptxFooter(date: "3 May 2026", "Harbour Report")
        let slides = [
            slide("Tides", usual), slide("Depths", ""), slide("Berths", usual),
            pptxSlideXML(pptxTitle("Hidden") + pptxFooter(date: "", "Secret"), attributes: " show=\"0\""),
            slide("Moorings", pptxFooter(date: "3 May 2026", "Draft & more".replacingOccurrences(of: "&", with: "&amp;"))),
        ]
        let deck = try makePPTXPackage(slides: slides, notes: [1: pptxNotesXML(pptxParagraph("Speak slowly"))])
        try assertReads(deck, [
            "<h1>Slide 1: Tides</h1>", "<p>About Tides</p>", "<p>Footer: 3 May 2026, Harbour Report</p>", "<p>Speaker notes:</p>",
            "<p>Speak slowly</p>", "<h1>Slide 2: Depths</h1>", "<p>About Depths</p>", "<h1>Slide 3: Berths</h1>", "<p>About Berths</p>",
            "<h1>Slide 5: Moorings</h1>", "<p>About Moorings</p>", "<p>Footer: 3 May 2026, Draft &amp; more</p>",
        ])
    }

    /// The number of the slide in a footer's own words is the number of the
    /// slide it is read on, and two footers that differ in it alone are one.
    func testTheNumberInAPowerPointFooter() throws {
        let slides = (1...2).map { number in
            pptxSlideXML(pptxShape(
                "<a:p><a:r><a:t>Tides, slide </a:t></a:r><a:fld id=\"{1}\" type=\"slidenum\"><a:t>\(number + 4)</a:t></a:fld></a:p>",
                placeholder: "type=\"ftr\""
            ))
        }
        let url = try makePPTXPackage(slides: slides)
        try assertReads(url, ["<h1>Slide 1</h1>", "<p>Footer: Tides, slide 1</p>", "<h1>Slide 2</h1>"])
        XCTAssertEqual(try lines(of: url, as: .headersWithoutNumbers), [
            "<h1>Untitled slide</h1>", "<p>Footer: Tides, slide</p>", "<h1>Untitled slide</h1>"
        ])
    }

    /// A slide number in a header uses the slide's number in the show.
    /// A number field in ordinary text still contributes no placeholder.
    func testNumberInAPowerPointHeader() throws {
        let field = "<a:fld id=\"{3}\" type=\"slidenum\"><a:t>8</a:t></a:fld>"
        let header = pptxShape("<a:p><a:r><a:t>Port </a:t></a:r>" + field + "</a:p>", placeholder: "type=\"hdr\"")
        let body = pptxShape("<a:p><a:r><a:t>Depths</a:t></a:r>" + field + "</a:p>")
        let url = try makePPTXPackage(slides: [pptxSlideXML(header + body)])
        try assertReads(url, ["<h1>Slide 1</h1>", "<p>Depths</p>", "<p>Header: Port 1</p>"])
        XCTAssertEqual(try lines(of: url, as: .headersWithoutNumbers), [
            "<h1>Untitled slide</h1>", "<p>Depths</p>", "<p>Header: Port</p>"
        ])
    }

    // MARK: - OpenDocument

    /// The frames of a footer, a date, and a header on the slide itself.
    func testTheFramesOfAnOpenDocumentSlide() throws {
        let frames = odpFrame("<text:p>Port</text:p>", class: "header")
            + odpFrame("<text:p>Report, slide <text:page-number>&lt;number&gt;</text:page-number></text:p>", class: "footer")
            + odpFrame("<text:p>3 May 2026</text:p>", class: "date-time")
            + odpFrame("<text:p>7</text:p>", class: "page-number")
        let pages = odpPage(odpFrame("<text:p>Tides</text:p>", class: "title") + frames) + odpPage(odpFrame("<text:p>Depths</text:p>") + frames)
        let url = try makeODPPackage(content: odpContentXML(pages))
        try assertReads(url, [
            "<h1>Slide 1: Tides</h1>", "<p>Header: Port</p>", "<p>Footer: 3 May 2026, Report, slide 1</p>", "<h1>Slide 2</h1>", "<p>Depths</p>",
        ])
        XCTAssertEqual(try lines(of: url, as: .skipSlideNumbers), ["<h1>Tides</h1>", "<h1>Untitled slide</h1>", "<p>Depths</p>"])
    }

    /// The footer and the date a slide takes from the presentation's
    /// declarations, where its style shows them.
    func testTheDeclarationsOfAnOpenDocumentPresentation() throws {
        let declarations = """
            <presentation:footer-decl presentation:name="ftr1">Harbour
              Report</presentation:footer-decl><presentation:date-time-decl presentation:name="dtd1" \
            presentation:source="fixed">3 May 2026</presentation:date-time-decl><presentation:date-time-decl presentation:name="dtd2" \
            presentation:source="current-date"/>
            """
        let style = { (name: String, date: Bool, footer: Bool) in
            "<style:style style:name=\"\(name)\" style:family=\"drawing-page\"><style:drawing-page-properties "
                + "presentation:display-date-time=\"\(date)\" presentation:display-footer=\"\(footer)\"/></style:style>"
        }
        let page = { (text: String, style: String, date: String) in
            "<draw:page draw:style-name=\"\(style)\" presentation:use-footer-name=\"ftr1\" presentation:use-date-time-name=\"\(date)\">"
                + "\(self.odpFrame("<text:p>\(text)</text:p>"))</draw:page>"
        }
        let pages = page("One", "none", "dtd1") + page("Two", "both", "dtd1") + page("Three", "both", "dtd2") + page("Four", "footer", "dtd1")
        let content = odpContentXML(declarations + pages, styles: style("none", false, false) + style("both", true, true) + style("footer", false, true))
        try assertReads(try makeODPPackage(content: content), [
            "<h1>Slide 1</h1>", "<p>One</p>", "<h1>Slide 2</h1>", "<p>Two</p>", "<p>Footer: 3 May 2026, Harbour Report</p>",
            "<h1>Slide 3</h1>", "<p>Three</p>", "<p>Footer: Harbour Report</p>", "<h1>Slide 4</h1>", "<p>Four</p>",
        ])
    }

    /// A page may name a header while hiding it. The first slide that
    /// actually shows it reads it, and the next does not repeat it.
    func testADeclaredOpenDocumentHeader() throws {
        let declaration = "<presentation:header-decl presentation:name=\"h\">Harbour</presentation:header-decl>"
        let styles = ["false", "true"].map { shown in
            "<style:style style:name=\"s\(shown)\" style:family=\"drawing-page\">"
                + "<style:drawing-page-properties presentation:display-header=\"\(shown)\"/></style:style>"
        }.joined()
        let pages = ["false", "true", "true"].map { shown in
            "<draw:page draw:style-name=\"s\(shown)\" presentation:use-header-name=\"h\"/>"
        }.joined()
        let url = try makeODPPackage(content: odpContentXML(declaration + pages, styles: styles))
        try assertReads(url, [
            "<h1>Slide 1</h1>", "<h1>Slide 2</h1>", "<p>Header: Harbour</p>", "<h1>Slide 3</h1>"
        ])
    }

    /// The XML holds one short declaration. Keeping a copy in the model
    /// for each of fifty slides takes far more than the same allowance.
    func testRepeatedDeclarationsCountTowardTheDeckLimit() throws {
        let words = String(repeating: "Report ", count: 500)
        let declaration = "<presentation:footer-decl presentation:name=\"a\">\(words)</presentation:footer-decl>"
        let styles = "<style:style style:name=\"s\" style:family=\"drawing-page\">"
            + "<style:drawing-page-properties presentation:display-footer=\"true\"/></style:style>"
        let page = "<draw:page draw:style-name=\"s\" presentation:use-footer-name=\"a\"/>"
        let url = try makeODPPackage(content: odpContentXML(declaration + String(repeating: page, count: 50), styles: styles))
        try DocumentByteLimit.$current.withValue(30_000) {
            let normal = try lines(of: url, as: .neither)
            XCTAssertEqual(normal.count, 50)
            XCTAssertThrowsError(try lines(of: url, as: .headersAndFooters)) { error in
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: 30_000))
            }
        }
    }

    // MARK: - PowerPoint 97-2003

    /// Every slide has the document's footer but one that says its own, and
    /// only what the flags show is read; a date the program computes is in no
    /// file.
    func testTheFooterOfAnOldPowerPointFile() throws {
        typealias Slide = PPTDeckBuilder.Slide
        let words = { (text: String) in [PPTDeckBuilder.Shape.textbox(.init(PPTRawText.otherType, text))] }
        var builder = PPTDeckBuilder()
        builder.usualFooter = .init(date: "3 May 2026", words: "Harbour Report")
        builder.slides = [
            Slide(shapes: words("One")), Slide(shapes: words("Two"), footer: .init(date: "Gone", words: "Gone", showsDate: false, showsWords: false)),
            Slide(shapes: words("Three")), Slide(shapes: words("Four"), footer: .init(date: "4 May 2026", words: "Moorings", datesItself: true)),
        ]
        let url = try makeSandboxDirectory("SlideFooter").appendingPathComponent("Harbour.ppt")
        try builder.file().write(to: url)
        let unnumbered = try lines(of: url, as: .skipSlideNumbers)
        XCTAssertEqual(unnumbered, ["One", "Two", "Three", "Four"].flatMap { ["<h1>Untitled slide</h1>", "<p>\($0)</p>"] })
        try assertReads(url, [
            "<h1>Slide 1</h1>", "<p>One</p>", "<p>Footer: 3 May 2026, Harbour Report</p>", "<h1>Slide 2</h1>", "<p>Two</p>",
            "<h1>Slide 3</h1>", "<p>Three</p>", "<h1>Slide 4</h1>", "<p>Four</p>", "<p>Footer: Moorings</p>",
        ])
    }

    // MARK: - The samples

    /// The sample presentations read as they always did unless headers and
    /// footers are asked for, and then differ in those lines alone.
    func testTheSamplesDifferInTheirFootersAlone() throws {
        for path in ["pptx/harbour.pptx", "pptx/tides.pptx", "odp/harbour.odp", "odp/tides.odp", "ppt/tide-talk.ppt"] {
            let sample = try copyOfFormatSample(path)
            let usual = try lines(of: sample, as: .neither)
            let full = try lines(of: sample, as: .both)
            XCTAssertEqual(full.filter { !$0.hasPrefix("<p>Footer: ") && !$0.hasPrefix("<p>Header: ") }, usual, path)
        }
    }
}
