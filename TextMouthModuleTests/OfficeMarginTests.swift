import XCTest
@testable import TextMouthParsers

// MARK: - What a Listener Hears

extension XCTestCase {
    /// The paragraphs a listener hears of `html`, a document as one of the
    /// office readers writes it, one string each.
    func officeHeard(_ html: String) throws -> [String] {
        let markdown = try HTMLToMarkdownConverter.convert(html, includesPages: false)
        return try MarkdownDocParser.parseChapter(markdown: markdown).text.components(separatedBy: "\n").filter { !$0.isEmpty }
    }
}

// MARK: - OpenDocument Text

/// The OpenDocument reader reads the headers and footers of a document's
/// master pages (DR16) and its comments (DR15) only when it is asked to, in a
/// package and in a flat document alike. When it is not asked, its HTML is
/// that of the same document without them, to the byte.
final class OpenDocumentMarginTests: XCTestCase {

    // MARK: - Fixtures

    /// A master page named `name` that holds `content`.
    private func master(_ name: String, next: String? = nil, _ content: String) -> String {
        "<style:master-page style:name=\"\(name)\"\(next.map { " style:next-style-name=\"\($0)\"" } ?? "")>\(content)</style:master-page>"
    }

    /// A header or footer element whose one paragraph is `text`.
    private func margin(_ element: String, _ text: String, _ attributes: String = "") -> String {
        "<style:\(element)\(attributes)><text:p>\(text)</text:p></style:\(element)>"
    }

    /// A paragraph style that begins a page of the master page `name`.
    private func pageStyle(_ style: String, master name: String) -> String {
        "<style:style style:name=\"\(style)\" style:family=\"paragraph\" style:master-page-name=\"\(name)\"/>"
    }

    /// A paragraph holding `text`, in `style`.
    private func paragraph(_ text: String, style: String? = nil) -> String {
        "<text:p\(style.map { " text:style-name=\"\($0)\"" } ?? "")>\(text)</text:p>"
    }

    /// A comment on the words before it.
    private func comment(_ text: String, by author: String? = "Oda Brandt") -> String {
        """
        <office:annotation>\(author.map { "<dc:creator>\($0)</dc:creator>" } ?? "")<dc:date>2026-05-03T10:00:00</dc:date>\
        <meta:creator-initials>OB</meta:creator-initials>\(paragraph(text))</office:annotation>
        """
    }

    /// The HTML of the document with `body` and `masters`, read as `reading`:
    /// that of the package, after checking that the flat document's is the same.
    private func html(
        _ body: String, masters: String = "", styles: String = "", namedStyles: String = "",
        as reading: MarginReading, includesPages: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> String {
        let masterStyles = "<office:master-styles>\(masters)</office:master-styles>"
        let package = try makeODT(
            content: odfContent(body: body, automaticStyles: styles),
            styles: odfStyles(namedStyles).replacingOccurrences(of: "</office:document-styles>", with: "\(masterStyles)</office:document-styles>")
        )
        let flat = try makeSandboxDirectory("FlatMargins").appendingPathComponent("Harbour.fodt")
        try Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <office:document \(Self.odfNamespaces) office:mimetype="application/vnd.oasis.opendocument.text">\
            <office:styles>\(namedStyles)</office:styles>\
            <office:automatic-styles>\(styles)</office:automatic-styles>\(masterStyles)\
            <office:body><office:text>\(body)</office:text></office:body></office:document>
            """.utf8).write(to: flat)
        return try MarginReading.$current.withValue(reading) {
            let read = try ODTDocumentReader.html(of: package, includesPages: includesPages)
            XCTAssertEqual(try ODTDocumentReader.html(of: flat, includesPages: includesPages), read, "the flat document", file: file, line: line)
            return read
        }
    }

    // MARK: - Not asked

    /// With neither asked for, the HTML is that of the same text with no
    /// header, footer, or comment at all, to the byte.
    func testNothingIsReadUnlessAsked() throws {
        let masters = master("Standard", margin("header", "Harbour Report") + margin("footer", "Draft"))
        let text = { (remark: String) in self.paragraph("First\(remark)") + self.paragraph("Second") }
        for includesPages in [false, true] {
            XCTAssertEqual(
                try html(text(comment("Check")), masters: masters, as: .neither, includesPages: includesPages),
                try html(text(""), as: .neither, includesPages: includesPages)
            )
        }
    }

    // MARK: - Headers and footers

    /// Hidden material on a master page must stay as private as hidden
    /// body text. A hidden-paragraph field hides earlier words too.
    func testTheHiddenWordsOfAnOpenDocumentHeaderStayHidden() throws {
        let styles = """
            <style:style style:family="text" style:name="omit">
              <style:text-properties text:display="none"/>
            </style:style>
            <style:style style:family="text" style:name="child" style:parent-style-name="omit"/>
            """
        let header = """
            <style:header>
              <text:p>Visits<text:span text:style-name="child"> on Saturday</text:span></text:p>
              <text:p>Names<text:hidden-paragraph text:is-hidden="true"/> and addresses</text:p>
              <text:section text:display="none"><text:p>Phone list</text:p></text:section>
              <text:p><text:variable-set text:display="none">Internal</text:variable-set>June</text:p>
            </style:header>
            """
        let text = try html(paragraph("Appointments"), masters: master("Standard", header), namedStyles: styles, as: .headersAndFooters)
        XCTAssertEqual(try officeHeard(text), ["Header: Visits, June", "Appointments"])
    }

    /// The headers and footers of the master page the text begins with, and of
    /// the one that follows it, are read before the first words; a paragraph
    /// that changes the master page reads what is new there.
    func testAHeaderIsReadWhereItFirstAppliesOrChanges() throws {
        let masters = master("Appendix", margin("header", "Moorings") + margin("footer", "Port Authority"))
            + master("Cover", next: "Standard", margin("footer", "Draft"))
            + master("Standard", margin("header", "Tides") + margin("footer", "Port Authority"))
        let styles = pageStyle("P1", master: "Cover") + pageStyle("P2", master: "Appendix") + pageStyle("P3", master: "Standard")
        let body = paragraph("One", style: "P1") + paragraph("Two") + paragraph("Three", style: "P2") + paragraph("Four", style: "P3")
        XCTAssertEqual(try officeHeard(html(body, masters: masters, styles: styles, as: .headersAndFooters)), [
            "Footer: Draft", "Header: Tides", "Footer: Port Authority", "One", "Two", "Header: Moorings", "Three", "Header: Tides", "Four",
        ])
    }

    /// A document that names no master page has the one called Standard, or
    /// the first; the headers of the first and the left pages are read with
    /// the ordinary one, and one switched off is not.
    func testTheHeadersOfADocumentThatNamesNoMasterPage() throws {
        let content = margin("header", "The usual") + margin("header-left", "The left") + margin("header-first", "The first")
            + margin("footer", "Gone", " style:display=\"false\"")
        for name in ["Standard", "Converted1"] {
            XCTAssertEqual(
                try officeHeard(html(paragraph("Words"), masters: master(name, content), as: .headersAndFooters)),
                ["Header: The first", "Header: The usual", "Header: The left", "Words"]
            )
        }
    }

    /// The parts of a line, the page's number, the chapter's name, which is
    /// another on every page, and what is no word of the header.
    func testTheLineOfAHeader() throws {
        let line = """
            <text:span>Harbour</text:span>
              Report<text:tab/><text:date>3 May 2026</text:date><text:tab/><text:chapter>Chapter 9</text:chapter><text:line-break/>\
            Page<text:s/><text:page-number>7</text:page-number> of <text:page-count>12</text:page-count>\(comment("Check"))\
            <draw:frame><draw:text-box><text:p>Boxed</text:p></draw:text-box></draw:frame>\
            <draw:frame><draw:image/><svg:title>Logo</svg:title></draw:frame>
            """
        let masters = master("Standard", margin("header", line) + margin("footer", "- <text:page-number>7</text:page-number> -"))
        XCTAssertEqual(
            try officeHeard(html(paragraph("Words"), masters: masters, as: .headersAndFooters)),
            ["Header: Boxed, Harbour Report, 3 May 2026, Page 7 of 12", "Words"]
        )
        XCTAssertEqual(
            try officeHeard(html(paragraph("Words"), masters: masters, as: .headersAndFooters, includesPages: true)),
            ["Header: Boxed, Harbour Report, 3 May 2026, Page 1 of 12", "Words"]
        )
        let only = master("Standard", margin("footer", "- <text:page-number>7</text:page-number> -"))
        XCTAssertEqual(try officeHeard(html(paragraph("Words"), masters: only, as: .neither)), ["Words"])
        XCTAssertEqual(try officeHeard(html(paragraph("Words"), masters: only, as: .headersAndFooters)), ["Page 7", "Words"])
        XCTAssertEqual(try officeHeard(html(paragraph("Words"), masters: only, as: .headersAndFooters, includesPages: true)), ["Page 1", "Words"])
    }

    /// A header stands on the page its section begins, after that page's
    /// marker, and before a table; it adds no page, and is no heading by its
    /// size nor weighs in the guess at headings.
    func testAHeaderStandsOnThePageItsSectionBegins() throws {
        let masters = master("Standard", margin("header", "Tides")) + master("Appendix", margin("header", "Moorings"))
        let styles = pageStyle("P2", master: "Appendix")
            + "<style:style style:name=\"T\" style:family=\"table\" style:master-page-name=\"Standard\"/>"
        let table = "<table:table table:style-name=\"T\"><table:table-row><table:table-cell>\(paragraph("Vik"))</table:table-cell></table:table-row></table:table>"
        let body = paragraph("One") + paragraph("Two", style: "P2") + table
        let lines = try odfBodyLines(html(body, masters: masters, styles: styles, as: .headersAndFooters, includesPages: true))
        let page = { (number: Int) in "<span role=\"doc-pagebreak\" aria-label=\"\(number)\"></span>" }
        // (The first page's marker stands before every paragraph.)
        XCTAssertEqual(Array(lines.prefix(4)), ["\(page(1))<p>Header: Tides</p>", "<p>One</p>", "<p>\(page(2))Header: Moorings</p>", "<p>Two</p>"])
        XCTAssertEqual(lines.dropFirst(4).first, "<p>\(page(3))Header: Tides</p>")
        let plain = try odfBodyLines(html(body, masters: masters, styles: styles, as: .neither, includesPages: true))
        XCTAssertEqual(lines.joined().components(separatedBy: "doc-pagebreak").count, plain.joined().components(separatedBy: "doc-pagebreak").count)
    }

    // MARK: - Comments

    /// Comments follow the notes in the text's order, each after the name of
    /// who wrote it, said once; one on hidden words is not read.
    func testCommentsFollowTheNotes() throws {
        let note = "<text:note><text:note-citation>1</text:note-citation><text:note-body>\(paragraph("A note\(comment("On the note", by: nil))"))</text:note-body></text:note>"
        let hidden = "<style:style style:name=\"H\" style:family=\"text\"><style:text-properties text:display=\"none\"/></style:style>"
        let first = """
            <office:annotation office:name="1"><dc:creator>Oda
              Brandt</dc:creator>\(paragraph("Is this so?"))<text:list><text:list-item>\(paragraph("I doubt it."))</text:list-item></text:list></office:annotation>
            """
        let body = paragraph("Words\(first)\(note)<text:span text:style-name=\"H\">secret\(comment("Hidden"))</text:span> go on<office:annotation-end office:name=\"1\"/>")
            + paragraph("End\(comment(""))")
        XCTAssertEqual(try officeHeard(html(body, styles: hidden, as: .comments)), [
            "Words go on", "End", "A note", "Comment by Oda Brandt: Is this so?", "I doubt it.", "Comment: On the note",
        ])
        XCTAssertEqual(try officeHeard(html(body, styles: hidden, as: .headersAndFooters)), ["Words go on", "End", "A note"])
    }

    /// Who wrote a comment in the head of a flat document is not the
    /// document's author, whether or not headers are read.
    func testACommentInAHeaderNamesNoAuthor() throws {
        let masters = master("Standard", margin("header", "Tides\(comment("Check"))"))
        for reading in MarginReading.allCases {
            XCTAssertFalse(try html(paragraph("Words"), masters: masters, as: reading).contains("Oda"))
        }
    }
}

// MARK: - Word 2003 XML

/// The same two for Word 2003 XML documents, whose headers and footers live in
/// the properties at a section's end, and whose comments stand in the text.
final class WordMLMarginTests: XCTestCase {

    // MARK: - Fixtures

    /// The namespaces a Word 2003 XML document declares.
    private let namespaces = """
        xmlns:w="http://schemas.microsoft.com/office/word/2003/wordml" \
        xmlns:wx="http://schemas.microsoft.com/office/word/2003/auxHint" \
        xmlns:aml="http://schemas.microsoft.com/aml/2001/core"
        """

    /// A run of `text`, with `properties`.
    private func run(_ text: String, _ properties: String = "") -> String {
        "<w:r><w:rPr>\(properties)</w:rPr><w:t>\(text)</w:t></w:r>"
    }

    /// A paragraph holding `content`.
    private func paragraph(_ content: String) -> String { "<w:p>\(content)</w:p>" }

    /// The paragraph that ends a section whose properties are `properties`.
    private func endOfSection(_ text: String, _ properties: String) -> String {
        "<w:p><w:pPr><w:sectPr>\(properties)</w:sectPr></w:pPr>\(run(text))</w:p>"
    }

    /// A header or footer whose one paragraph holds `content`.
    private func margin(_ element: String, _ content: String, type: String = "odd") -> String {
        "<w:\(element) w:type=\"\(type)\">\(paragraph(content))</w:\(element)>"
    }

    /// The runs of a field with `code` that last showed `result`.
    private func field(_ code: String, _ result: String) -> String {
        """
        <w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText> \(code) </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r>\(run(result))<w:r><w:fldChar w:fldCharType="end"/></w:r>
        """
    }

    /// A comment as Word writes one, inside a run.
    private func comment(_ content: String, by author: String = "Oda Brandt", _ properties: String = "") -> String {
        """
        <w:r><w:rPr>\(properties)</w:rPr><aml:annotation aml:id="1" aml:author="\(author)" aml:createdate="2026-05-03T10:00:00Z" w:type="Word.Comment" w:initials="OB">\
        <aml:content>\(content)</aml:content></aml:annotation></w:r>
        """
    }

    /// The HTML of the document whose body is `body`, read as `reading`.
    private func html(_ body: String, head: String = "", as reading: MarginReading, includesPages: Bool = false) throws -> String {
        let text = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:wordDocument \(namespaces) xml:space=\"preserve\">"
            + "\(head)<w:body>\(body)</w:body></w:wordDocument>"
        return try MarginReading.$current.withValue(reading) {
            try WordMLDocumentReader.html(from: Data(text.utf8), includesPages: includesPages)
        }
    }

    // MARK: - Not asked

    /// With neither asked for, the HTML is that of the same text with no
    /// header, footer, or comment at all, to the byte.
    func testNothingIsReadUnlessAsked() throws {
        let text = { (properties: String, remark: String) in
            self.paragraph(self.run("First") + remark) + self.endOfSection("Second", properties) + self.paragraph(self.run("Third"))
        }
        let full = text(margin("hdr", run("Harbour Report")) + margin("ftr", run("Draft")), comment(paragraph(run("Check"))))
        for includesPages in [false, true] {
            XCTAssertEqual(
                try html(full, as: .neither, includesPages: includesPages), try html(text("", ""), as: .neither, includesPages: includesPages)
            )
        }
    }

    // MARK: - Headers and footers

    /// A split instruction, an outer hidden result and an excessive
    /// nesting of field controls all end at the matching end control.
    func testTheFieldStackRecoversAfterNestedHiddenAndOverlongInstructions() {
        var fields = WordMarginFields()
        fields.begin()
        fields.addCode("  sty")
        fields.addCode("leRef " + String(repeating: "unused ", count: 10_000))
        XCTAssertEqual(fields.show(), "")
        XCTAssertTrue(fields.leavesWordsOut)
        XCTAssertEqual(fields.beginSimple(code: "PAGE"), "")
        XCTAssertEqual(fields.end(), "")
        XCTAssertTrue(fields.leavesWordsOut)
        XCTAssertEqual(fields.end(), "")
        XCTAssertFalse(fields.leavesWordsOut)

        // Sibling controls can open more fields than the XML depth
        // allows. Skip only the excess, and return to ordinary words.
        for _ in 0..<500 { _ = fields.beginSimple(code: "DATE") }
        XCTAssertTrue(fields.leavesWordsOut)
        for _ in 0..<500 { _ = fields.end() }
        XCTAssertFalse(fields.leavesWordsOut)
        fields.begin()
        fields.addCode(" p")
        fields.addCode("Age\\* MERGEFORMAT")
        XCTAssertEqual(fields.show(), MarginText.pageNumberStart)
        XCTAssertEqual(fields.end(), MarginText.pageNumberEnd)
    }

    /// A single long XML text event or a stream of paragraphs is bounded
    /// before splitting into words. Blank paragraphs cost no stored lines.
    func testOnePrintedMarginCannotStoreTheWholeFile() {
        var lines = MarginLines()
        for _ in 0..<100 {
            lines.beginParagraph()
            lines.endParagraph()
        }
        lines.beginParagraph()
        lines.addWords(String(repeating: "a", count: 100_000))
        lines.endParagraph()
        lines.beginParagraph()
        lines.addWords("Not in this header")
        lines.endParagraph()
        XCTAssertEqual(lines.lines.count, 1)
        XCTAssertEqual(lines.lines.first?.utf8.count, 65_536)
    }

    /// A header is read where it first applies or changes; a section that has
    /// none of its own has those of the section before.
    func testAHeaderIsReadWhereItFirstAppliesOrChanges() throws {
        let body = endOfSection("One", margin("hdr", run("Tides")) + margin("ftr", run("Port Authority"))) + endOfSection("Two", "")
            + endOfSection("Three", margin("hdr", run("Moorings"))) + paragraph(run("Four"))
            + "<w:sectPr>\(margin("hdr", run("Tides")))</w:sectPr>"
        XCTAssertEqual(try officeHeard(html(body, as: .headersAndFooters)), [
            "Header: Tides", "Footer: Port Authority", "One", "Two", "Header: Moorings", "Three", "Header: Tides", "Four",
        ])
    }

    /// The first page's header counts only with a title page, and the even
    /// pages' only where the document says they have their own.
    func testTheHeadersOfTheFirstAndTheEvenPages() throws {
        let headers = ["first", "odd", "even"].map { margin("hdr", run("The \($0)"), type: $0) }.joined()
        let body = { (title: String) in self.paragraph(self.run("Words")) + "<w:sectPr>\(headers)\(title)</w:sectPr>" }
        XCTAssertEqual(try officeHeard(html(body(""), as: .headersAndFooters)), ["Header: The odd", "Words"])
        XCTAssertEqual(
            try officeHeard(html(body("<w:titlePg/>"), head: "<w:docPr><w:evenAndOddHeaders/></w:docPr>", as: .headersAndFooters)),
            ["Header: The first", "Header: The odd", "Header: The even", "Words"]
        )
    }

    /// The parts of a line, its fields, its hidden and deleted words, and its
    /// page's number: the page's own where the book has pages.
    func testTheLineOfAHeader() throws {
        let deletion = "<aml:annotation w:type=\"Word.Deletion\"><aml:content><w:r><w:delText>gone</w:delText></w:r></aml:content></aml:annotation>"
        let header = margin("hdr", run("Harbour ") + run("secret", "<w:vanish/>") + deletion + run("Report") + "<w:r><w:tab/></w:r>"
            + field("STYLEREF \"Heading 1\"", "Chapter 9") + "<w:r><w:tab/></w:r>" + run("page ") + field("PAGE", "7"))
        let footer = margin("ftr", "<w:fldSimple w:instr=\" PAGE \">\(run("7"))</w:fldSimple>")
        let body = paragraph(run("One")) + "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>" + endOfSection("Two", "")
            + paragraph(run("Three")) + "<w:sectPr>\(header)\(footer)</w:sectPr>"
        XCTAssertEqual(try officeHeard(html(body, as: .headersAndFooters)), ["One", "Two", "Header: Harbour Report, page 7", "Three"])
        let paged = try html("<wx:sect>\(body.replacingOccurrences(of: "Two</w:t></w:r></w:p>", with: "Two</w:t></w:r></w:p></wx:sect><wx:sect>"))</wx:sect>", as: .headersAndFooters, includesPages: true)
        XCTAssertEqual(try officeHeard(paged), ["One", "Two", "Header: Harbour Report, page 3", "Three"])
        let only = paragraph(run("Words")) + "<w:sectPr>\(footer)</w:sectPr>"
        XCTAssertEqual(try officeHeard(html(only, as: .neither)), ["Words"])
        XCTAssertEqual(try officeHeard(html(only, as: .headersAndFooters)), ["Page 7", "Words"])
        XCTAssertEqual(try officeHeard(html(only, as: .headersAndFooters, includesPages: true)), ["Page 1", "Words"])
    }

    // MARK: - Comments

    /// Comments follow the text, each after the name of who wrote it; one on
    /// hidden words, or with no words, is not read.
    func testCommentsFollowTheText() throws {
        let body = paragraph(
            run("Words") + comment(paragraph(run("Is this so?")) + paragraph(run("I doubt it."))) + run(" go on")
                + comment(paragraph(run("Hidden")), "<w:vanish/>") + comment(paragraph("")) + comment(paragraph(run("Unsigned")), by: "")
        ) + paragraph(run("End"))
        XCTAssertEqual(try officeHeard(html(body, as: .comments)), [
            "Words go on", "End", "Comment by Oda Brandt: Is this so?", "I doubt it.", "Comment: Unsigned",
        ])
        XCTAssertEqual(try officeHeard(html(body, as: .headersAndFooters)), ["Words go on", "End"])
    }

    /// An insertion beside the comments is the text's, and ends nothing.
    func testAnInsertionIsNoComment() throws {
        let insertion = "<aml:annotation w:type=\"Word.Insertion\"><aml:content>\(run(" and more"))</aml:content></aml:annotation>"
        let body = paragraph(run("Words") + comment(paragraph(run("Check") + insertion)) + insertion) + paragraph(run("End"))
        XCTAssertEqual(try officeHeard(html(body, as: .comments)), ["Words and more", "End", "Comment by Oda Brandt: Check and more"])
    }
}
