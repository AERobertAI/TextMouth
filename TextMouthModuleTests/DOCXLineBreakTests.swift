import XCTest
@testable import TextMouthParsers

// MARK: - Line Breaks in Word Documents

/// A line break inside a paragraph (`w:br`, Shift-Return in Word, and `w:cr`)
/// stays one, as `<br>` does in an EPUB: the lines of a verse or an address
/// are lines. As the plain line feed it was before, it would read as the end
/// of a wrapped line: as a space, and between Chinese or Japanese words as
/// nothing at all (B159).
final class DOCXLineBreakTests: XCTestCase {

    // MARK: - Helpers

    /// Lines of ten characters and more, which only a line break of their own
    /// keeps apart, and English ones.
    private static let chinese = ["渡船在黄昏时离开了东边的码头，", "船夫一路上没有回头看过一次，", "岸上的灯一盏接着一盏亮起来。"]
    private static let japanese = ["東京都港区海岸二丁目十四番地三号", "みなと渡船株式会社第二営業所御中", "乗船券窓口のみなさまへ申し上げます"]
    private static let english = ["The ferry is late again,", "the lamps are lit along the quay,", "and nobody has gone home."]

    /// A run of `lines`, with `mark` between them.
    private func run(_ lines: [String], mark: String = "<w:br/>", properties: String = "") -> String {
        docxRun(lines.joined(separator: "</w:t>\(mark)<w:t xml:space=\"preserve\">"), properties)
    }

    /// `markdown` as it is read.
    private func reading(_ markdown: String) throws -> Chapter {
        try MarkdownDocParser.parseChapter(markdown: markdown)
    }

    /// What is read of a document whose body is `body`, imported with its pages.
    private func text(ofBody body: String) throws -> String {
        try reading(docxMarkdown(body: body, includesPages: true)).text
    }

    // MARK: - Lines

    /// Each kind of line break is one, in every language, and a document read
    /// without its content.md reads the same.
    func testTheLinesOfAParagraphStayLines() throws {
        for lines in [Self.chinese, Self.japanese, Self.english] {
            for mark in ["<w:br/>", "<w:br w:type=\"textWrapping\"/>", "<w:br w:type=\"textWrapping\" w:clear=\"all\"/>", "<w:cr/>"] {
                let body = docxParagraph(run(lines, mark: mark)) + docxParagraph(docxRun("终"))
                let expected = lines.joined(separator: "\n") + "\n\n终"
                XCTAssertEqual(try text(ofBody: body), expected, mark)
                let direct = try DOCXParser.parse(url: makeDOCXPackage(document: docxDocumentXML(body)))
                XCTAssertEqual(direct.chapters.map(\.text), [expected], mark)
            }
        }
    }

    /// A column that ends, or a page, ends no line: the sentence goes on, in
    /// Chinese without a space.
    func testAColumnOrAPageEndsNoLine() throws {
        for type in ["column", "page"] {
            let mark = "<w:br w:type=\"\(type)\"/>"
            XCTAssertEqual(try text(ofBody: docxParagraph(run(Self.english, mark: mark))), Self.english.joined(separator: " "), type)
        }
        let columns = docxParagraph(run(Self.chinese, mark: "<w:br w:type=\"column\"/>"))
        XCTAssertEqual(try text(ofBody: columns), Self.chinese.joined())
    }

    /// Two line breaks part the paragraph, as they did, and one at either end
    /// of a paragraph adds nothing.
    func testTwoLineBreaksPartTheParagraphAndOneAtItsEdgeAddsNothing() throws {
        let (first, second) = (Self.chinese[0], Self.chinese[1])
        XCTAssertEqual(try text(ofBody: docxParagraph(run([first, "", second]))), "\(first)\n\n\(second)")
        XCTAssertEqual(try text(ofBody: docxParagraph(run(["", first, ""])) + docxParagraph(docxRun(second))), "\(first)\n\n\(second)")
    }

    // MARK: - Around the Lines

    /// Bold and italic lines are read without a mark, whether the break is
    /// inside the run, at its end, or in a run of its own.
    func testABreakInsideAStyle() throws {
        for lines in [Self.chinese, Self.english] {
            let expected = lines.joined(separator: "\n")
            let (bold, italic, lineBreak) = ("<w:b/>", "<w:i/>", "<w:r><w:rPr><w:b/></w:rPr><w:br/></w:r>")
            for runs in [
                run(lines, properties: bold),
                run([lines[0], ""], properties: bold) + run([lines[1], ""], properties: italic) + docxRun(lines[2]),
                lines.map { docxRun($0, bold) }.joined(separator: lineBreak),
            ] {
                XCTAssertEqual(try text(ofBody: docxParagraph(runs)), expected, runs)
            }
        }
    }

    /// A link of two lines is one link, and its lines are lines.
    func testABreakInsideALink() throws {
        let link = "<w:hyperlink r:id=\"rId7\">\(run(Self.chinese))</w:hyperlink>"
        let docx = try makeDOCXPackage(document: docxDocumentXML(docxParagraph(link)), otherParts: [
            DOCXParser.Part.documentRelationships: """
                <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId7" \
                Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="https://example.org/" \
                TargetMode="External"/></Relationships>
                """,
        ])
        let markdown = try DOCXParser.extractMarkdown(from: docx)
        XCTAssertTrue(markdown.contains("](https://example.org/)"), markdown)
        XCTAssertEqual(try reading(markdown).text, Self.chinese.joined(separator: "\n"))
    }

    /// A list item's lines are lines of the item, and the next item is one.
    func testABreakInAListItem() throws {
        let numbering = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:numbering \(Self.docxNamespaces)>
            <w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:numFmt w:val="bullet"/></w:lvl></w:abstractNum>
            <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
            </w:numbering>
            """
        func item(_ runs: String) -> String {
            "<w:p><w:pPr><w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/></w:numPr></w:pPr>\(runs)</w:p>"
        }
        let items = { (lines: [String]) in try self.reading(self.docxMarkdown(
            body: item(self.run(lines)) + item(self.docxRun("End")), numbering: numbering, includesPages: true)).text }
        // Without a break the items read as they do with one, but for its line.
        let expected = try items(["Rope"]).replacingOccurrences(of: "Rope", with: Self.chinese.joined(separator: "\n"))
        XCTAssertEqual(try items(Self.chinese), expected)
    }

    /// The first line break ends a heading, as it did; what follows is its
    /// paragraph, whose own lines are lines.
    func testABreakInAHeadingEndsIt() throws {
        let styles = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:styles \(Self.docxNamespaces)>
            <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:pPr><w:outlineLvl w:val="0"/></w:pPr></w:style>
            </w:styles>
            """
        let body = docxParagraph(run(["第二章"] + Self.chinese), style: "Heading1")
        let chapter = try reading(docxMarkdown(body: body, styles: styles, includesPages: true))
        XCTAssertEqual(chapter.headings.map(\.text), ["第二章"])
        XCTAssertEqual(chapter.text, "第二章\n\n" + Self.chinese.joined(separator: "\n"))
    }

    /// A table's row is one line of Markdown, so a break in a cell is a space
    /// there, and no pipe is read.
    func testABreakInATablesCellIsASpace() throws {
        let cell = { (runs: String) in "<w:tc>\(self.docxParagraph(runs))</w:tc>" }
        let row = "<w:tr>\(cell(run(Self.chinese)))\(cell(run(Self.english)))</w:tr>"
        let read = try text(ofBody: "<w:tbl>\(row)\(row)</w:tbl>")
        XCTAssertTrue(read.contains(Self.chinese.joined(separator: " ")), read)
        XCTAssertTrue(read.contains(Self.english.joined(separator: " ")), read)
        XCTAssertFalse(read.contains("|"), read)
    }

    /// Notes and text boxes, which are read apart from the body, keep their
    /// lines too. A page break in a note, whose pages are not read, only keeps
    /// two words apart.
    func testBreaksInANoteAndATextBox() throws {
        let box = "<w:r><w:pict><v:shape><v:textbox><w:txbxContent>\(docxParagraph(run(Self.japanese)))</w:txbxContent></v:textbox></v:shape></w:pict></w:r>"
        let body = docxParagraph(docxRun("Harbour") + "<w:r><w:footnoteReference w:id=\"1\"/></w:r>") + docxParagraph(box)
        let paragraphs = docxParagraph("<w:r><w:footnoteRef/></w:r>" + run(Self.chinese))
            + docxParagraph(run(Self.english, mark: "<w:br w:type=\"page\"/>"))
        let notes = docxNotesXML(root: "footnotes", "<w:footnote w:id=\"1\">\(paragraphs)</w:footnote>")
        let read = try reading(docxMarkdown(body: body, footnotes: notes, includesPages: true)).text
        XCTAssertTrue(read.contains(Self.japanese.joined(separator: "\n")), read)
        XCTAssertTrue(read.contains(Self.chinese.joined(separator: "\n")), read)
        XCTAssertTrue(read.contains(Self.english.joined(separator: " ")), read)
    }

    /// A page that begins after a line break, by a page break or by Word's own
    /// note of its layout, begins at its line, which stays one.
    func testAPageAfterALineBreakBeginsAtItsLine() throws {
        for page in ["<w:br w:type=\"page\"/>", "<w:lastRenderedPageBreak/>"] {
            let runs = run([Self.chinese[0], ""]) + "<w:r>\(page)</w:r>" + docxRun(Self.chinese[1])
            let markdown = try docxMarkdown(body: docxParagraph(runs), includesPages: true)
            let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
            XCTAssertEqual(chapter.text, "\(Self.chinese[0])\n\(Self.chinese[1])", page)
            XCTAssertEqual(chapter.pages.map(\.label), ["1", "2"], page)
            XCTAssertEqual(chapter.pages.map(\.characterOffset), [0, Self.chinese[0].utf16.count + 1], page)
        }
    }

    // MARK: - The Form Before Pages

    /// Without pages the Markdown is what it was, byte for byte, since stored
    /// texts are compared with it; a caller that reads it can keep the breaks.
    func testWithoutPagesALineBreakIsWrittenAsItWas() throws {
        let docx = try makeDOCXPackage(document: docxDocumentXML(docxParagraph(run(Self.chinese))))
        XCTAssertEqual(try DOCXParser.extractMarkdown(from: docx, includesPages: false), Self.chinese.joined(separator: "\n"))
        XCTAssertEqual(
            try DOCXParser.extractMarkdown(from: docx, includesPages: false, keepsLineBreaks: true),
            Self.chinese.joined(separator: "  \n")
        )
    }
}
