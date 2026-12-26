import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Pictures with no description in the cells of a table read with commas
/// (B26, B171). Such a picture reads as nothing, so a cell holding only it is
/// no cell of its row and adds no comma. It keeps its place in content.md all
/// the same, as a paragraph of its own after the row: that is where Describe
/// Pictures writes its description (`PictureMarkdown.weaving`), and the only
/// place the description can be heard from. Rows had left it out.
final class TableCellPictureTests: XCTestCase {
    /// A paragraph of a table whose pictures are described.
    private enum Paragraph {
        /// The words of a row, or of a block in one of its cells.
        case words(String)
        /// The description of the picture with this source.
        case picture(String)
    }

    /// Tables with pictures, and the paragraphs each is read as once every
    /// picture is described. Without the pictures, those paragraphs are what
    /// it is read as before.
    private static let tables: [(rows: String, paragraphs: [Paragraph])] = [
        // The layout table of B171: a picture above its caption.
        ("<tr><td><img src=\"a.png\"/></td></tr><tr><td>Figure 1</td></tr>", [.picture("a.png"), .words("Figure 1")]),
        // Alone in the first, a middle, and the last cell of a row.
        ("<tr><td><img src=\"a.png\"/></td><td>Ferry</td><td>Daily</td></tr>", [.words("Ferry, Daily"), .picture("a.png")]),
        ("<tr><td>Ferry</td><td><img src=\"a.png\"/></td><td>Daily</td></tr>", [.words("Ferry, Daily"), .picture("a.png")]),
        ("<tr><td>Ferry</td><td>Daily</td><td><img src=\"a.png\"/></td></tr><tr><td>Closed</td></tr>",
         [.words("Ferry, Daily"), .picture("a.png"), .words("Closed")]),
        // Several in one cell and across cells keep their order, each apart.
        ("<tr><td><img src=\"a.png\"/><img src=\"b.png\"/></td><td>Ferry</td><td><p><img src=\"c.png\"/></p></td></tr>",
         [.words("Ferry"), .picture("a.png"), .picture("b.png"), .picture("c.png")]),
        // A blank alternative text describes nothing, and an authored one is the cell's words.
        ("<tr><td>Ferry</td><td><img src=\"a.png\" alt=\"&#160;\"/></td><td><img src=\"b.png\" alt=\"Daily\"/></td></tr>",
         [.words("Ferry, Daily"), .picture("a.png")]),
        // In a link, and in a paragraph below the cell's words.
        ("<tr><td>Ferry</td><td><a href=\"large.xhtml\"><img src=\"a.png\"/></a></td><td>Daily</td></tr>",
         [.words("Ferry, Daily"), .picture("a.png")]),
        ("<tr><td><p>Ferry</p><p><img src=\"a.png\"/></p></td><td>Daily</td></tr>", [.words("Ferry, Daily"), .picture("a.png")]),
        // In a table inside a cell, which stands apart, and in a row right inside a cell, which is part of it.
        ("<tr><td>Ferry</td><td><table><tr><td><img src=\"a.png\"/></td></tr></table></td><td>Daily</td></tr>",
         [.words("Ferry"), .picture("a.png"), .words("Daily")]),
        ("<tr><td>Ferry</td><td><tr><td>Fee</td><td><img src=\"a.png\"/></td></tr></td><td>Daily</td></tr>",
         [.words("Ferry, Fee, Daily"), .picture("a.png")]),
        // Above its caption, in a cell after another's words (B195), alone or with one more.
        ("<tr><td>Ferry</td><td><p><img src=\"a.png\"/></p><p>Berth 2</p></td><td>Daily</td></tr>",
         [.words("Ferry, Berth 2, Daily"), .picture("a.png")]),
        ("<tr><td>Ferry</td><td><p><img src=\"a.png\"/></p><p><img src=\"b.png\"/></p><p>Berth 2</p><p><img src=\"c.png\"/></p></td></tr>",
         [.words("Ferry, Berth 2"), .picture("a.png"), .picture("b.png"), .picture("c.png")]),
        // Before a cell that stands apart, however much it holds.
        ("<tr><td><img src=\"a.png\"/></td><td>Ferry</td><td><ul><li>Boots</li><li>Rope</li></ul></td><td>Daily</td></tr>",
         [.words("Ferry"), .picture("a.png"), .words("Boots"), .words("Rope"), .words("Daily")]),
    ]

    /// Every picture of an HTML table stays in the text. Until it is
    /// described the table reads as before, as the direct reading does; then
    /// its description is a paragraph after its row, noted as the computer's.
    func testAPictureAloneInACellIsAParagraphAfterItsRow() throws {
        for (rows, paragraphs) in Self.tables {
            // As XHTML, whose parser keeps a row that stands in a cell.
            let html = "<?xml version=\"1.0\"?><html><body><table>\(rows)</table></body></html>"
            let markdown = try commaMarkdown(html)

            try assertReading(of: markdown, is: paragraphs, context: rows)

            assertSameHTMLReading(cached: try chapter(markdown), direct: try commaDirectReading(html), context: rows)
        }
    }

    /// A DAISY 3 book's tables keep their pictures the same way.
    func testADTBooksPictureIsAParagraphAfterItsRowToo() throws {
        for (rows, paragraphs) in Self.tables {
            // A DTBook has its own name for a list.
            let body = rows.replacingOccurrences(of: "<ul>", with: "<list type=\"ul\">").replacingOccurrences(of: "</ul>", with: "</list>")
            let markdown = try commaDTBookMarkdown("<table>\(body)</table>")

            try assertReading(of: markdown, is: paragraphs, context: rows)
        }
    }

    /// Below a cell's words, a DTBook's picture leaves its row whole in a
    /// link too, and its address may hold a space.
    func testADTBooksLinkedPictureBelowACellsWordsLeavesItsRowWhole() throws {
        let markdown = try commaDTBookMarkdown(
            "<table><tr><td><p>Ferry</p><p><a href=\"large plan.xml\"><img src=\"eye splice.png\"/></a></p></td><td>Daily</td></tr></table>"
        )

        XCTAssertEqual(markdown, "Ferry, Daily\n\n[![](<eye splice.png>)](<large plan.xml>)")
        try assertReading(of: markdown, is: [.words("Ferry, Daily"), .picture("eye splice.png")], context: markdown)
    }

    /// A stored text tells whether a row in it ended at a picture above its
    /// caption, as rows did until B195, so that only such a book is read again
    /// (`PageReaderVersions.changeToldByText(of:)`), whether the computer has
    /// described the picture by now or not. No table read now does.
    func testAStoredTextTellsWhetherARowEndsAtAPicture() throws {
        let page = "<!-- page: 7 -->"
        for broken in [
            "Ferry, ![](<a.png>)\n\nBerth 2, Daily", "# Tides\n\nFerry, Daily, [![](<a, b.png>)](<large.xhtml>)\n\nBerth 2",
            "Ferry, ![](<a.png>)![](<b.png>)\n\nBerth 2", "Ferry, \(page)![](<a.png>)\n\nBerth 2", "Ferry, ![](<a.png>)  \nBerth 2",
        ] {
            XCTAssertTrue(TableRowMarkdown.hasRowEndingAtPicture(in: broken), broken)
            XCTAssertTrue(TableRowMarkdown.hasRowEndingAtPicture(in: described(broken)), described(broken))
            XCTAssertNotEqual(described(broken), broken)
            XCTAssertEqual(PictureMarkdown.unweaving(described(broken)), broken)
        }
        for whole in [
            "", "Ferry, Berth 2, Daily\n\n![](<a.png>)", "Ferry, ![Pier](<a.png>)\n\nBerth 2", "Ferry, ![](<a.png>) Berth 2",
            "The ferry ![](<a.png>)\n\nBerth 2", "![](<a.png>) At dusk,\n\nthe lamps", "Ferry, \(page)\n\nBerth 2",
        ] {
            XCTAssertFalse(TableRowMarkdown.hasRowEndingAtPicture(in: whole), whole)
            XCTAssertFalse(TableRowMarkdown.hasRowEndingAtPicture(in: described(whole)), described(whole))
        }
        for (rows, _) in Self.tables {
            XCTAssertFalse(TableRowMarkdown.hasRowEndingAtPicture(in: try commaMarkdown("<table>\(rows)</table>")), rows)
        }
    }

    /// A marker damaged by hand can swallow the next picture, and a picture's source can spell a marker. Each trapped, and a
    /// listener's text can hold either.
    func testADamagedMarkerIsReadAsFarAsItGoes() throws {
        try TestMachine.skipUnlessGitHubRunner("A picture inside what was passed over trapped the host")
        let open = MarkdownPictureMarker.prefix + "none"
        XCTAssertEqual(PictureMarkdown.unweaving("![a](<x>)\(open) ![b](<y>)\(open)>"), "![](<x>))\(open)>")
        XCTAssertTrue(TableRowMarkdown.hasRowEndingAtPicture(in: "a, ![](<\\<!-- page: 5 -->)"))
    }

    /// A picture that a link holds alone keeps its link, as one outside a
    /// table does.
    func testAPictureInALinkKeepsItsLink() throws {
        let markdown = try commaMarkdown(
            "<table><tr><td>Ferry</td><td><a href=\"large.xhtml\"><img src=\"a.png\"></a></td></tr></table>"
        )

        XCTAssertEqual(markdown, "Ferry\n\n[![](<a.png>)](<large.xhtml>)")
    }

    // MARK: - Pages

    /// A page that begins before a picture in the row's last cell begins at
    /// the picture's description, and one that begins after it, at the words
    /// that follow the row.
    func testAPageBesideAPictureKeepsItsSide() throws {
        let page = "<span epub:type=\"pagebreak\" title=\"7\"></span>"
        for (cell, words) in [(page + "<img src=\"a.png\">", line("a.png")), ("<img src=\"a.png\">" + page, "Closed")] {
            let markdown = try commaMarkdown("<table><tr><td>Ferry</td><td>\(cell)</td></tr><tr><td>Closed</td></tr></table>")

            let chapter = try chapter(described(markdown))

            XCTAssertEqual(chapter.text, "Ferry\n\n\(line("a.png"))\n\nClosed", cell)
            XCTAssertEqual(chapter.pages.map(\.label), ["7"], cell)
            XCTAssertEqual(chapter.pages.map(\.characterOffset), [(chapter.text as NSString).range(of: words).location], cell)
        }
    }

    /// A page in a paragraph of its own after a cell's words begins at the
    /// next cell's words, and leaves the row one paragraph. The comma before
    /// that cell used to begin a paragraph (", Daily").
    func testAPageBelowACellsWordsLeavesItsRowWhole() throws {
        let markdown = try commaMarkdown(
            "<table><tr><td><p>Ferry</p><div epub:type=\"pagebreak\" title=\"7\"></div></td><td>Daily</td></tr></table>"
        )

        let chapter = try chapter(markdown)

        XCTAssertEqual(chapter.text, "Ferry, Daily", markdown)
        XCTAssertEqual(chapter.pages.map(\.label), ["7"])
        XCTAssertEqual(chapter.pages.map(\.characterOffset), [(chapter.text as NSString).range(of: "Daily").location])
    }

    /// Pages that begin below a cell's words and in the next, empty cell are
    /// both kept. Their markers used to share a line that held nothing else,
    /// which the Markdown reader passed over whole.
    func testPagesOfNeighbouringCellsAreBothKept() throws {
        let markdown = try commaMarkdown(
            "<table><tr><td><p>Ferry</p><div epub:type=\"pagebreak\" title=\"7\"></div></td>"
                + "<td><span epub:type=\"pagebreak\" title=\"8\"></span></td></tr><tr><td>Closed</td></tr></table>"
        )

        let chapter = try chapter(markdown)

        XCTAssertEqual(chapter.text, "Ferry\n\nClosed", markdown)
        XCTAssertEqual(chapter.pages.map(\.label), ["7", "8"], markdown)
    }

    // MARK: - Finding Them

    /// The pictures with no description in a piece of Markdown, each with the
    /// link that holds nothing else, and without the blank words of a blank
    /// alternative text. Code holds none, and an authored one is not among them.
    func testPicturesWithNoDescriptionAreFoundWithTheirLinks() {
        let blank = "![\u{A0}](<c.png>)"
        let markdown = "Quay ![](<a.png>), [![](<b.png>)](<b.xhtml>), [\(blank) and words](<c.xhtml>), ![Pier](<d.png>), `![](<e.png>)`"

        let found = PictureMarkdown.undescribed(in: markdown)

        XCTAssertEqual(found.map(\.markdown), ["![](<a.png>)", "[![](<b.png>)](<b.xhtml>)", "![](<c.png>)"])
        let bytes = Array(markdown.utf8)
        XCTAssertEqual(
            found.map { String(decoding: bytes[$0.range], as: UTF8.self) }, ["![](<a.png>)", "[![](<b.png>)](<b.xhtml>)", blank]
        )
    }

    // MARK: - Helpers

    /// Asserts that `markdown` reads as the words of `paragraphs` while no
    /// picture is described, and as all of `paragraphs` once each one is,
    /// with every description noted as the computer's.
    private func assertReading(
        of markdown: String, is paragraphs: [Paragraph], context: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        var before: [String] = []
        var after: [String] = []
        var descriptions: [String] = []
        for paragraph in paragraphs {
            switch paragraph {
            case .words(let words):
                before.append(words)
                after.append(words)
            case .picture(let source):
                after.append(self.line(source))
                descriptions.append(self.line(source))
            }
        }

        let undescribed = try chapter(markdown)
        XCTAssertEqual(undescribed.text, before.joined(separator: "\n\n"), "\(context): \(markdown)", file: file, line: line)

        let described = try chapter(described(markdown))
        XCTAssertEqual(described.text, after.joined(separator: "\n\n"), "\(context): \(markdown)", file: file, line: line)
        let text = described.text as NSString
        let heard = described.pictures.filter { $0.source == .machine }.map {
            text.substring(with: NSRange(location: $0.characterOffset, length: $0.length))
        }
        XCTAssertEqual(heard, descriptions, context, file: file, line: line)
    }

    /// The words the picture with `source` is read as once it is described.
    private func line(_ source: String) -> String {
        "Image, described by the computer: \(source)"
    }

    /// `markdown` with a description of the computer's written at each
    /// picture that has none, as a book's text is written after Describe
    /// Pictures.
    private func described(_ markdown: String) -> String {
        PictureMarkdown.weaving(markdown) { source in
            PictureDescription(
                digest: String(repeating: "a", count: 64), text: line(source), createdAt: Date(timeIntervalSince1970: 0)
            )
        }
    }

    /// The chapter `markdown` is read as, as a book's text is.
    private func chapter(_ markdown: String) throws -> Chapter {
        try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)
    }

    /// The Markdown of `html` as an import since B26 writes it, its tables
    /// read with commas.
    private func commaMarkdown(_ html: String) throws -> String {
        try TableExtraction.$current.withValue(TableExtraction()) {
            try HTMLToMarkdownConverter.convert(html)
        }
    }

    /// The Markdown of a DAISY 3 book whose one section holds `body`, its
    /// tables read with commas.
    private func commaDTBookMarkdown(_ body: String) throws -> String {
        let dtbook = "<dtbook xmlns=\"http://www.daisy.org/z3986/2005/dtbook/\"><book><bodymatter><level1>\(body)</level1></bodymatter></book></dtbook>"
        return try TableExtraction.$current.withValue(TableExtraction()) {
            try DTBookToMarkdownConverter(data: Data(dtbook.utf8), file: "book.xml").convert().markdown
        }
    }

    /// The direct reading of `html`, its tables read with commas.
    private func commaDirectReading(_ html: String) throws -> Chapter {
        try TableExtraction.$current.withValue(TableExtraction()) {
            try XCTUnwrap(HTMLParser.parse(html: html).chapters.first)
        }
    }
}
