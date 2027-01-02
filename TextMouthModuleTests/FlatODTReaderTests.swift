import XCTest
@testable import TextMouthBase
@testable import TextMouthParsers

/// Flat OpenDocument text (`.fodt`, FMT59) as the package's reader reads it:
/// one XML file that holds what a package keeps in its parts. What the reader
/// makes of the markup itself is tested on packages (`ODTReaderTests`); these
/// tests pin what is a flat document's own: that it reads as its package
/// does, where its names and styles come from, what of its head is never
/// read, that the bytes and not the name tell the two forms apart, and what
/// is refused.
final class FlatODTReaderTests: XCTestCase {

    // MARK: - Helpers

    /// The flat document whose root holds `parts`, in order.
    private func flat(_ parts: String..., declaration: String = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n") -> String {
        """
        \(declaration)<office:document \(Self.odfNamespaces) office:mimetype="application/vnd.oasis.opendocument.text">\
        \(parts.joined())</office:document>
        """
    }

    /// The body of a text document that holds `text`.
    private func body(_ text: String) -> String {
        "<office:body><office:text>\(text)</office:text></office:body>"
    }

    /// A file named `name` that holds `data`, in a folder of its own.
    private func file(_ data: Data, named name: String = "Harbour.fodt") throws -> URL {
        let url = try makeSandboxDirectory("FlatODT").appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// The HTML the reader makes of the flat document `text`.
    private func html(_ text: String) throws -> String {
        try ODTDocumentReader.html(of: file(Data(text.utf8)), includesPages: false)
    }

    /// Asserts that the reader refuses `data` with the sentence for a file it
    /// cannot read, in seconds, whatever the data claims.
    private func assertUnreadable(_ data: Data, _ label: String, file path: StaticString = #filePath, line: UInt = #line) throws {
        let url = try file(data)
        // On another thread, so that a read that hangs fails the test.
        let outcome = finishing(within: 5, label, file: path, line: line) { try ODTDocumentReader.html(of: url, includesPages: true) }
        guard case .failure(let error)? = outcome else {
            return XCTFail("\(label) was read: \(String(describing: outcome))", file: path, line: line)
        }
        XCTAssertEqual(error as? DocumentReadFailure, .unreadable(.odt), "\(label): \(error)", file: path, line: line)
    }

    // MARK: - What Is Read

    /// The rows and columns of a table that nobody sees are left out, each
    /// hidden by itself or in a group hidden as a whole, whatever a group in it
    /// says. What is left reads as the same table written without them: a
    /// merged cell covers the columns that are seen, and the cells after the
    /// hidden ones stay in theirs (B506).
    func testHiddenRowsAndColumnsOfATableAreNotRead() throws {
        /// A cell, a row, and a table, each with attributes `more`.
        func cell(_ words: String, _ more: String = "") -> String { "<table:table-cell \(more)><text:p>\(words)</text:p></table:table-cell>" }
        func row(_ cells: String, _ more: String = "") -> String { "<table:table-row \(more)>\(cells)</table:table-row>" }
        func table(_ parts: String) -> String { "<table:table>\(parts)</table:table>" }
        let covered = "<table:covered-table-cell/>"
        let shut = #"table:display="false""#, collapsed = #"table:visibility="collapse""#
        // The second to the fourth and the sixth of seven columns are hidden.
        let columns = """
            <table:table-column/><table:table-column-group \(shut)><table:table-column-group table:display="true">\
            <table:table-column table:number-columns-repeated="2"/></table:table-column-group><table:table-column/>\
            </table:table-column-group><table:table-column-group><table:table-column/></table:table-column-group>\
            <table:table-column \(collapsed)/><table:table-column/>
            """
        let inner = table("<table:table-column \(collapsed)/><table:table-column/>" + row(cell("Cost") + cell("Selvedge")))
        let hidden = table(
            columns
                + "<table:table-header-rows>"
                + row(cell("Cloth") + cell("private", #"table:number-columns-repeated="3""#) + cell("Length") + cell("Price") + cell("Width"))
                + "</table:table-header-rows>"
                + "<table:table-row-group \(shut)><table:table-row-group table:display=\"true\"><table:table-header-rows>\(row(cell("Grouped")))"
                + "</table:table-header-rows></table:table-row-group>\(row(cell("Grouped too")))</table:table-row-group>"
                + "<table:table-row-group>"
                + row(cell("Canvas", #"table:number-columns-spanned="5""#) + covered + covered + covered + covered + cell("Dear") + cell("Two"))
                + row(cell("Filtered"), #"table:visibility="filter""#) + row(cell("Collapsed"), collapsed)
                + "</table:table-row-group>"
                + row("<table:table-cell>\(inner)</table:table-cell>" + cell("again", #"table:number-columns-repeated="6""#))
        )
        let plain = table(
            "<table:table-header-rows>" + row(cell("Cloth") + cell("Length") + cell("Width")) + "</table:table-header-rows>"
                + row(cell("Canvas", #"table:number-columns-spanned="2""#) + covered + cell("Two"))
                + row("<table:table-cell>\(table(row(cell("Selvedge"))))</table:table-cell>" + cell("again", #"table:number-columns-repeated="2""#))
        )
        let after = "<text:p>After the table.</text:p>"
        let expected = try html(flat(body(plain + after)))
        for word in ["Cloth", "Width", "Canvas", "Two", "Selvedge", "again", "After"] { XCTAssertTrue(expected.contains(word), expected) }
        for url in try [file(Data(flat(body(hidden + after)).utf8)), makeODT(body: hidden + after)] {
            XCTAssertEqual(try ODTDocumentReader.html(of: url, includesPages: false), expected)
            XCTAssertTrue(ODTDocumentReader.hidesTableParts(at: url))
        }
        for url in try [file(Data(flat(body(plain + after)).utf8)), makeODT(body: plain + after)] {
            XCTAssertFalse(ODTDocumentReader.hidesTableParts(at: url), "Nothing there calls for a new reading.")
        }
        // A table with nothing to see leaves no trace.
        XCTAssertEqual(try html(flat(body(table(row(cell("Collapsed"), collapsed)) + after))), try html(flat(body(after))))
    }

    /// Writer can split a link's label into spans. The alternate XLink
    /// prefix and the styles have the same scope in a package and a flat file.
    func testLinkKeepsOneAddressAcrossSpansAndOnlyItsWordsAreRead() throws {
        let styles = """
            <style:style style:name="T1" style:family="text"><style:text-properties fo:font-weight="bold"/></style:style>
            <style:style style:name="H" style:family="text"><style:text-properties text:display="none"/></style:style>
            """
        let words = """
            <text:p xmlns:ref="http://www.w3.org/1999/xlink">See \
            <text:a ref:type="simple" ref:href="https://example.org/a(b)?x=1&amp;y=2">the \
            <text:span text:style-name="H">private </text:span><text:span text:style-name="T1">index</text:span></text:a> \
            or <text:a ref:href="mailto:desk@example.org">write</text:a> today.</text:p>
            """
        let xml = flat("<office:automatic-styles>\(styles)</office:automatic-styles>", body(words))
        for url in try [file(Data(xml.utf8)), makeODT(body: words, automaticStyles: styles)] {
            let text = try DocumentHTMLReader.extractMarkdown(from: url, bookFormat: .odt)
            XCTAssertTrue(text.contains("[the **index**](<https://example.org/a(b)?x=1&y=2>)"), text)
            XCTAssertTrue(text.contains("[write](<mailto:desk@example.org>)"), text)
            XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: text).text, "See the index or write today.")
        }
    }

    /// A page in a linked heading belongs to the heading. The labels of
    /// both the heading and the link contain only the visible words.
    func testPageAndLinkInAHeading() throws {
        let words = """
            <text:p>Introduction</text:p><text:h text:outline-level="2" xmlns:xlink="http://www.w3.org/1999/xlink">\
            Look<text:line-break/><text:soft-page-break/><text:a xlink:href="https://example.org/map">here</text:a></text:h>
            """
        let url = try file(Data(flat(body(words)).utf8))
        let markdown = try DocumentHTMLReader.extractMarkdown(from: url, bookFormat: .odt)
        XCTAssertTrue(markdown.contains("## Look [here](<https://example.org/map>)"), markdown)
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        XCTAssertEqual(chapter.headings.map(\.text), ["Look here"])
        XCTAssertEqual(chapter.pages.map(\.label), ["1", "2"])
        XCTAssertEqual(chapter.pages.last?.characterOffset, chapter.headings.first?.characterOffset)
    }

    /// Missing and unsafe addresses can't make a link, and a hidden label
    /// contributes neither words nor an empty link. A break keeps both labels.
    func testLinkBoundariesAndMissingDestinations() throws {
        let words = """
            <text:p xmlns:xlink="http://www.w3.org/1999/xlink">\
            <text:a>Missing</text:a> <text:a xlink:href="file:///tmp/a">local</text:a> \
            <text:a xlink:href="javascript:alert(1)">script</text:a>\
            <text:a xlink:href="https://example.org/hidden"><text:hidden-text text:is-hidden="true">hidden</text:hidden-text></text:a> \
            <text:a xlink:href="https://example.org/lines">first<text:line-break/>second</text:a> after</text:p>
            """
        let text = try html(flat(body(words)))
        let target = #"<a href="https://example.org/lines">"#
        XCTAssertEqual(odfBodyLines(text), ["<p>Missing local script \(target)first</a><br>\(target)second</a> after</p>"])
    }

    /// Writer uses a paragraph for each part of a cell. On import the
    /// breaks stay inside that cell, as do a link and the start of a page.
    func testWriterTableWithSeveralParagraphsAndALink() throws {
        let words = """
            <table:table xmlns:xlink="http://www.w3.org/1999/xlink"><table:table-header-rows><table:table-row>\
            <table:table-cell><text:p>Desk</text:p></table:table-cell>\
            <table:table-cell><text:p>Hours</text:p></table:table-cell></table:table-row></table:table-header-rows>\
            <table:table-row><table:table-cell><text:p>Notes</text:p><text:p>and<text:line-break/>books</text:p></table:table-cell>\
            <table:table-cell><text:p><text:soft-page-break/><text:a xlink:href="https://example.org/a|b">A | B</text:a></text:p>\
            </table:table-cell></table:table-row><table:table-row><table:table-cell><text:p>Closed</text:p></table:table-cell>\
            </table:table-row></table:table>
            """
        for url in try [file(Data(flat(body(words)).utf8)), makeODT(body: words)] {
            let markdown = try DocumentHTMLReader.extractMarkdown(from: url, bookFormat: .odt)
            XCTAssertTrue(markdown.contains("| Desk | Hours |\n| --- | --- |"), markdown)
            XCTAssertTrue(markdown.contains(#"[A \| B](<https://example.org/a&#124;b>)"#), markdown)
            XCTAssertTrue(markdown.contains("| Closed |  |"), markdown)
            let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true, tables: .commas)
            XCTAssertEqual(chapter.text, "Desk, Hours\n\nNotes and books, A | B\n\nClosed")
            XCTAssertEqual(chapter.pages.map(\.label), ["1", "2"])
            XCTAssertEqual(chapter.pages.last?.characterOffset, (chapter.text as NSString).range(of: "A | B").location)
            let legacy = try MarkdownDocParser.parseChapter(markdown: markdown)
            XCTAssertEqual(legacy.text, "Desk Hours\n\nNotes and books A | B\n\nClosed")
        }
    }

    /// Padding the short rows of a very sparse table would multiply its
    /// size. Keep the reading of all its words in source order instead.
    func testOneWideRowCannotMultiplyAllTheOtherRows() throws {
        let wide = String(repeating: "<table:table-cell/>", count: 100)
        let narrow = "<table:table-row><table:table-cell><text:p>Short</text:p></table:table-cell></table:table-row>"
        let words = """
            <table:table><table:table-row><table:table-cell><text:p>Wide</text:p></table:table-cell>\(wide)</table:table-row>\
            \(String(repeating: narrow, count: 100))</table:table>
            """
        let url = try file(Data(flat(body(words)).utf8))
        let markdown = try DocumentHTMLReader.extractMarkdown(from: url, bookFormat: .odt)
        XCTAssertFalse(markdown.contains("|"), String(markdown.prefix(150)))
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown)
        XCTAssertEqual(chapter.text, "Wide" + String(repeating: "\n\nShort", count: 100))
    }

    /// A Writer list may set the start on the style or on any item.
    /// The header and a second paragraph take no number. The heading
    /// takes one, while still standing in the list of headings.
    func testListStartsRestartsAndContinuesAfterItsOtherParagraphs() throws {
        let styles = """
            <text:list-style style:name="N">\
            <text:list-level-style-number text:level="1" style:num-format="1" text:start-value="5"/>\
            <text:list-level-style-number text:level="2" style:num-format="a" text:start-value="3"/>\
            </text:list-style>
            """
        let words = """
            <text:list text:style-name="N"><text:list-header><text:p>Header</text:p></text:list-header>\
            <text:list-item><text:p>Five</text:p><text:list><text:list-item><text:p>Inside</text:p></text:list-item></text:list>\
            <text:p>More</text:p></text:list-item><text:list-item><text:p>Six</text:p></text:list-item>\
            <text:list-item text:start-value="11"><text:h text:outline-level="2">Heading</text:h></text:list-item>\
            <text:list-item><text:p>Twelve</text:p></text:list-item>\
            <text:list-item text:start-value="0"><text:p>Zero</text:p></text:list-item>\
            <text:list-item><text:p>One</text:p></text:list-item></text:list>\
            <text:list text:style-name="N"><text:list-item><text:p>Five again</text:p></text:list-item></text:list>
            """
        let xml = flat("<office:automatic-styles>\(styles)</office:automatic-styles>", body(words))
        for url in try [file(Data(xml.utf8)), makeODT(body: words, automaticStyles: styles)] {
            let markdown = try DocumentHTMLReader.extractMarkdown(from: url, bookFormat: .odt)
            for item in ["5. Five", "3. Inside", "6. Six", "12. Twelve", "0) Zero", "1) One", "5. Five again"] {
                XCTAssertTrue(markdown.contains(item), markdown)
            }
            let chapter = try MarkdownDocParser.parseChapter(markdown: markdown)
            XCTAssertEqual(chapter.headings.map(\.text), ["Heading"])
            XCTAssertEqual(chapter.text, "Header\n\nFive\n\nInside\n\nMore\n\nSix\n\nHeading\n\nTwelve\n\nZero\n\nOne\n\nFive again")
        }
    }

    /// LibreOffice can resume a list by its XML id, or continue the
    /// preceding one by style. An explicit reference takes precedence.
    func testWriterContinuesTheListItNames() throws {
        let styles = """
            <text:list-style style:name="N"><text:list-level-style-number text:level="1" style:num-format="1"/></text:list-style>\
            <text:list-style style:name="B"><text:list-level-style-bullet text:level="1" text:bullet-char="•"/></text:list-style>
            """
        let words = """
            <text:list text:style-name="N" xml:id="a"><text:list-item text:start-value="8"><text:p>Eight</text:p></text:list-item></text:list>\
            <text:p>Between</text:p>\
            <text:list text:style-name="N" text:continue-numbering="true"><text:list-item><text:p>Nine</text:p></text:list-item></text:list>\
            <text:p>Again</text:p>\
            <text:list text:style-name="N" text:continue-numbering="1" text:continue-list="a">\
            <text:list-item><text:p>From eight</text:p></text:list-item>\
            <text:list-item text:style-override="B"><text:p>Bullet</text:p></text:list-item></text:list>\
            <text:p>Separate</text:p>\
            <text:list text:style-name="N" text:continue-list="missing" text:continue-numbering="true">\
            <text:list-item><text:p>One</text:p></text:list-item></text:list>
            """
        let url = try makeODT(body: words, automaticStyles: styles)
        let markdown = try DocumentHTMLReader.extractMarkdown(from: url, bookFormat: .odt)
        for item in ["8. Eight", "9. Nine", "9. From eight", "- Bullet", "1. One"] {
            XCTAssertTrue(markdown.contains(item), markdown)
        }
    }

    /// The list in a text box and the one in a note both start at one.
    /// Neither changes the list the main text continues by style.
    func testAnIndependentListCannotTakeOverTheMainCount() throws {
        let list = """
            <text:ordered-list text:continue-numbering="true"><text:list-item><text:p>Inside</text:p></text:list-item></text:ordered-list>
            """
        let words = """
            <text:ordered-list><text:list-item text:start-value="6"><text:p>Before</text:p></text:list-item></text:ordered-list>\
            <text:p>Middle<draw:frame><draw:text-box>\(list)</draw:text-box></draw:frame>\
            <text:note><text:note-body>\(list)</text:note-body></text:note></text:p><text:p>Outside</text:p>\
            <text:ordered-list text:continue-numbering="1"><text:list-item><text:p>After</text:p></text:list-item></text:ordered-list>
            """
        let lines = odfBodyLines(try html(flat(body(words))))
        XCTAssertEqual(lines.filter { $0 == "<ol>" }.count, 2, "\(lines)")
        XCTAssertTrue(lines.contains(#"<ol start="7">"#), "\(lines)")
    }

    /// Some producers write each item as a numbered paragraph. List ids
    /// separate their counts and a parent item starts the sublist afresh.
    func testIndividualNumberedParagraphsUseTheirListLevelAndId() throws {
        let styles = """
            <text:list-style style:name="N">\
            <text:list-level-style-number text:level="1" style:num-format="1" text:start-value="8"/>\
            <text:list-level-style-number text:level="2" style:num-format="1" text:start-value="3"/></text:list-style>
            """
        let words = """
            <text:numbered-paragraph text:list-id="A" text:style-name="N"><text:p>Eight</text:p></text:numbered-paragraph>\
            <text:numbered-paragraph text:list-id="A" text:level="2"><text:p>Inner</text:p></text:numbered-paragraph>\
            <text:p>Break</text:p><text:numbered-paragraph text:list-id="B" text:style-name="N" text:start-value="6">\
            <text:p>Six</text:p></text:numbered-paragraph><text:p>Return</text:p>\
            <text:numbered-paragraph text:list-id="A"><text:p>Nine</text:p></text:numbered-paragraph>\
            <text:numbered-paragraph text:list-id="A" text:level="2"><text:p>Again</text:p></text:numbered-paragraph>
            """
        let url = try makeODT(body: words, automaticStyles: styles)
        let markdown = try DocumentHTMLReader.extractMarkdown(from: url, bookFormat: .odt)
        for item in ["8. Eight", "   3. Inner", "6. Six", "9. Nine", "   3. Again"] {
            XCTAssertTrue(markdown.contains(item), markdown)
        }
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown)
        XCTAssertEqual(chapter.text, "Eight\n\nInner\n\nBreak\n\nSix\n\nReturn\n\nNine\n\nAgain")
    }

    /// Even a damaged list cannot put ten digits into a Markdown marker
    /// and have them read as the first word. A bullet ignores a start.
    func testListNumbersFitMarkdownAndLeaveBulletsAlone() throws {
        let words = """
            <text:ordered-list><text:list-item text:start-value="1000000000"><text:p>Large</text:p></text:list-item>\
            <text:list-item><text:p>Next</text:p></text:list-item></text:ordered-list>\
            <text:unordered-list><text:list-item text:start-value="6"><text:p>Bullet</text:p></text:list-item></text:unordered-list>
            """
        let url = try file(Data(flat(body(words)).utf8))
        let markdown = try DocumentHTMLReader.extractMarkdown(from: url, bookFormat: .odt)
        XCTAssertTrue(markdown.contains("999999999. Large"), markdown)
        XCTAssertTrue(markdown.contains("999999999) Next"), markdown)
        XCTAssertTrue(markdown.contains("- Bullet"), markdown)
        XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown).text, "Large\n\nNext\n\nBullet")
    }

    /// The flat sample is the package sample in one file, with what is never
    /// read around it, so both make the same HTML, names and pages included.
    /// It alone has a picture, without a description, which is passed on (FR62).
    func testAFlatDocumentReadsAsItsPackageDoes() throws {
        for includesPages in [false, true] {
            let package = try ODTDocumentReader.html(of: copyOfFormatSample("odt/handwritten.odt"), includesPages: includesPages)
            let flat = try ODTDocumentReader.html(of: copyOfFormatSample("fodt/harbour.fodt"), includesPages: includesPages)
            let texts = flat.components(separatedBy: "<p><img src=\"\"></p>\n")
            XCTAssertEqual(texts.count, 2, flat)
            XCTAssertEqual(texts.joined(), package, "pages: \(includesPages)")
            XCTAssertTrue(flat.contains("<h1>Harbour Notes</h1>"), flat)
        }
    }

    /// A paragraph finds its style among the automatic styles of the file,
    /// and that style's parent among the named ones, which a package keeps in
    /// another part. The master pages between them end neither.
    func testNamedAndAutomaticStylesBothApply() throws {
        let document = flat(
            """
            <office:styles><style:style style:name="Heading_20_2" style:family="paragraph" style:default-outline-level="2"/>\
            <style:style style:name="Strong" style:family="text"><style:text-properties fo:font-weight="bold"/></style:style></office:styles>
            """,
            "<office:master-styles><style:master-page style:name=\"Standard\"><style:header><text:p>Running head</text:p>"
                + "</style:header></style:master-page></office:master-styles>",
            "<office:automatic-styles><style:style style:name=\"P1\" style:family=\"paragraph\" "
                + "style:parent-style-name=\"Heading_20_2\"/></office:automatic-styles>",
            body("<text:p text:style-name=\"P1\">Low Water</text:p><text:p>Bring <text:span text:style-name=\"Strong\">boots</text:span>.</text:p>")
        )
        XCTAssertEqual(odfBodyLines(try html(document)), ["<h2>Low Water</h2>", "<p>Bring <strong>boots</strong>.</p>"])
    }

    /// The title and author are the metadata's, or else the name of who made
    /// the document first; never the name of someone who left a comment, in a
    /// page's header or in the text.
    func testTheNamesAreTheDocumentsOwn() throws {
        let comment = "<office:annotation><dc:creator>A Commenter</dc:creator><text:p>Shorten this</text:p></office:annotation>"
        let header = """
            <office:master-styles><style:master-page style:name="Standard"><style:header><text:p>\(comment)Draft</text:p></style:header>\
            </style:master-page></office:master-styles>
            """
        let text = body("<text:p>\(comment)Words</text:p>")

        let named = try html(flat(
            "<office:meta><meta:initial-creator>First Hand</meta:initial-creator><dc:title>Ropes &amp; Knots</dc:title>"
                + "<dc:creator>Odile Banerjee</dc:creator></office:meta>",
            header, text
        ))
        XCTAssertTrue(named.contains("<title>Ropes &amp; Knots</title>"), named)
        XCTAssertTrue(named.contains("<meta name=\"author\" content=\"Odile Banerjee\">"), named)
        XCTAssertEqual(odfBodyLines(named), ["<p>Words</p>"])

        let first = try html(flat("<office:meta><meta:initial-creator>First Hand</meta:initial-creator></office:meta>", header, text))
        XCTAssertTrue(first.contains("content=\"First Hand\""), first)
        let unnamed = try html(flat(header, text))
        XCTAssertFalse(unnamed.contains("<title>") || unnamed.contains("name=\"author\""), unnamed)
    }

    /// A picture's bytes stand in the text, as base64 a line at a time: they
    /// are never read, and the picture is read as its description, or is a
    /// picture without one.
    func testAnEmbeddedPictureIsItsDescription() throws {
        let bytes = "<draw:image><office:binary-data>iVBORw0KGgo\nAAAANSUhEUg==</office:binary-data><text:p/></draw:image>"
        let document = flat(body(
            "<text:p>Before <draw:frame>\(bytes)<svg:desc>A crane over the quay</svg:desc></draw:frame>after</text:p>"
                + "<text:p><draw:frame>\(bytes)</draw:frame></text:p><text:p>End</text:p>"
        ))
        XCTAssertEqual(odfBodyLines(try html(document)), ["<p>Before after</p>", "<p><img alt=\"A crane over the quay\"></p>", "<p><img src=\"\"></p>", "<p>End</p>"])
    }

    // MARK: - Which Form a File Is

    /// The first bytes tell a flat document from a package, so either is read
    /// under the other's name, and in UTF-16 or behind a byte-order mark.
    func testTheBytesDecideAndNotTheName() throws {
        let document = flat(body("<text:p>Words of the café</text:p>"))
        let lines = ["<p>Words of the café</p>"]
        XCTAssertEqual(odfBodyLines(try ODTDocumentReader.html(of: file(Data(document.utf8), named: "Flat.odt"), includesPages: false)), lines)

        let package = try makeODT(body: "<text:p>Words of the café</text:p>")
        let renamed = try file(Data(contentsOf: package), named: "Package.fodt")
        XCTAssertEqual(odfBodyLines(try ODTDocumentReader.html(of: renamed, includesPages: false)), lines)

        let bare = flat(body("<text:p>Words of the café</text:p>"), declaration: "\n ")
        let sixteen = flat(body("<text:p>Words of the café</text:p>"), declaration: "<?xml version=\"1.0\" encoding=\"UTF-16\"?>")
        for (label, data) in [
            ("a byte-order mark", Data([0xEF, 0xBB, 0xBF]) + Data(document.utf8)),
            ("no declaration", Data(bare.utf8)),
            ("UTF-16, little-endian", Data([0xFF, 0xFE]) + (try XCTUnwrap(sixteen.data(using: .utf16LittleEndian)))),
            ("UTF-16, big-endian", Data([0xFE, 0xFF]) + (try XCTUnwrap(sixteen.data(using: .utf16BigEndian)))),
        ] {
            XCTAssertEqual(odfBodyLines(try ODTDocumentReader.html(of: file(data), includesPages: false)), lines, label)
        }
    }

    // MARK: - What Is Refused

    /// A file under the name that holds no text document is refused as one
    /// that cannot be read, and an empty one as having no text.
    func testAnotherKindOfFileIsRefused() throws {
        let words = "<text:p>Words</text:p>"
        for (label, text) in [
            ("a flat spreadsheet", flat("<office:body><office:spreadsheet><table:table/></office:spreadsheet></office:body>")),
            ("a flat presentation", flat("<office:body><office:presentation><draw:page>\(words)</draw:page></office:presentation></office:body>")),
            ("a document with no body", flat("<office:meta><dc:title>Alone</dc:title></office:meta>")),
            ("other XML", "<?xml version=\"1.0\"?><rss version=\"2.0\"><channel><title>News</title></channel></rss>"),
            ("plain text", "Just some words, no markup."),
            ("a tag's beginning", "<"),
            ("white space", " \n\t "),
        ] {
            try assertUnreadable(Data(text.utf8), label)
        }
        XCTAssertThrowsError(try ODTDocumentReader.html(of: file(Data()), includesPages: true)) { error in
            guard case .noTextToRead? = error as? FileImportError else { return XCTFail("\(error)") }
        }
    }

    /// A document cut off anywhere, or with something after its end, is
    /// refused: half a book is never read as if it were whole.
    func testADocumentCutOffAnywhereIsRefused() throws {
        let whole = Data(try flatSampleText().utf8)
        let end = try XCTUnwrap(whole.range(of: Data("</office:document>".utf8), options: .backwards)).upperBound
        for length in stride(from: 1, to: end, by: 97) {
            try assertUnreadable(whole.prefix(length), "cut at \(length)")
        }
        try assertUnreadable(whole + Data("<more/>".utf8), "markup after the end")
    }

    /// The text of the flat sample.
    private func flatSampleText() throws -> String {
        try String(contentsOf: formatSampleURL("fodt/harbour.fodt"), encoding: .utf8)
    }

    /// The limits of the package's XML hold: no document type declaration,
    /// so no entities of the file's own, no undeclared entity, and no nesting
    /// past the cap, in the text or in the head.
    func testEntitiesAndDeepNestingAreRefused() throws {
        let laughs = """
            <?xml version="1.0"?><!DOCTYPE office:document [<!ENTITY lol "lol"><!ENTITY lol2 "&lol;&lol;&lol;&lol;&lol;">\
            <!ENTITY lol3 "&lol2;&lol2;&lol2;&lol2;&lol2;">]>
            """
        try assertUnreadable(Data(flat(body("<text:p>&lol3;</text:p>"), declaration: laughs).utf8), "entity expansion")
        try assertUnreadable(Data(flat(body("<text:p>&external;</text:p>")).utf8), "an undeclared entity")
        for name in ["text:span", "office:meta"] {
            let deep = String(repeating: "<\(name)>", count: 50_000) + "words" + String(repeating: "</\(name)>", count: 50_000)
            try assertUnreadable(Data(flat(name == "text:span" ? body("<text:p>\(deep)</text:p>") : deep + body("<text:p>w</text:p>")).utf8), name)
        }
    }

    /// A file past the byte limit is refused by its size, before it is
    /// parsed.
    func testADocumentPastTheLimitIsRefused() throws {
        let url = try file(Data(flat(body("<text:p>" + String(repeating: "word ", count: 10_000) + "</text:p>")).utf8))
        try DocumentByteLimit.$current.withValue(20_000) {
            XCTAssertThrowsError(try ODTDocumentReader.html(of: url, includesPages: true)) {
                XCTAssertEqual($0 as? DocumentTooLargeError, DocumentTooLargeError(limit: 20_000))
            }
        }
    }

    /// Bytes flipped in the sample give a document or a refusal the reader
    /// names, every time, with a fixed seed.
    func testFlippedBytesNeverTrap() throws {
        let whole = Data(try flatSampleText().utf8)
        var generator = SeededGenerator(state: 20_261_221)
        for round in 0..<120 {
            var damaged = whole
            for _ in 0..<(1 + round % 8) {
                damaged[Int.random(in: 0..<damaged.count, using: &generator)] = UInt8.random(in: 0...255, using: &generator)
            }
            let url = try file(damaged)
            guard case .failure(let error)? = finishing(within: 5, "round \(round)", { try ODTDocumentReader.html(of: url, includesPages: true) })
            else { continue }
            XCTAssertTrue(error is DocumentReadFailure || error is FileImportError, "round \(round): \(error)")
        }
    }
}
