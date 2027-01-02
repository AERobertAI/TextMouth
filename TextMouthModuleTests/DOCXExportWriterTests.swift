import XCTest
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// The Word (.docx) writer (FMT29): that its file is a valid package, that its headings are real ones at their outline
/// levels, and that what a listener gets of the book is all there when TextMouth's own reader reads the file back.
final class DOCXExportWriterTests: XCTestCase {
    private typealias Support = WordProcessorExportTestSupport

    /// The writer, dating its files with a fixed date.
    private let writer = DOCXExportWriter(modified: { WordProcessorExportTestSupport.date })

    // MARK: - The Package

    /// The parts are all there, in order, each XML that a parser accepts; each has a content type; and every
    /// relationship points at a part that is there. Word refuses a file that fails any of these.
    func testThePackageIsWholeAndEveryPartIsXML() throws {
        let parts = try Support.parts(of: Support.document(Support.everything), by: writer)
        XCTAssertEqual(parts.map(\.path), [
            "[Content_Types].xml", "_rels/.rels", "docProps/core.xml", "word/styles.xml", "word/settings.xml",
            "word/document.xml", "word/numbering.xml", "word/_rels/document.xml.rels",
        ])
        for part in parts {
            XCTAssertNoThrow(try XMLDocument(xmlString: part.text), part.path)
        }

        let types = try XMLDocument(xmlString: XCTUnwrap(parts.first).text)
        let word = "application/vnd.openxmlformats-officedocument.wordprocessingml"
        let package = "application/vnd.openxmlformats-package"
        let expected = [
            "/word/document.xml": "\(word).document.main+xml", "/word/styles.xml": "\(word).styles+xml",
            "/word/settings.xml": "\(word).settings+xml", "/word/numbering.xml": "\(word).numbering+xml",
            "/docProps/core.xml": "\(package).core-properties+xml",
        ]
        let override = "//*[local-name()='Override']"
        XCTAssertEqual(try types.nodes(forXPath: override).count, expected.count)
        for (path, type) in expected {
            let actual = try types.nodes(forXPath: override + "[@PartName='\(path)']/@ContentType")
            XCTAssertEqual(actual.compactMap(\.stringValue), [type], path)
        }
        let relationships = "//*[local-name()='Default'][@Extension='rels']/@ContentType"
        XCTAssertEqual(try types.nodes(forXPath: relationships).compactMap(\.stringValue), ["\(package).relationships+xml"])

        let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let core = "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties"
        let targets = [
            "_rels/.rels": ["word/document.xml": "\(office)/officeDocument", "docProps/core.xml": core],
            "word/_rels/document.xml.rels": ["styles.xml": "\(office)/styles", "settings.xml": "\(office)/settings", "numbering.xml": "\(office)/numbering"],
        ]
        for (path, links) in targets {
            let text = try XCTUnwrap(parts.first { $0.path == path }?.text)
            let xml = try XMLDocument(xmlString: text)
            let link = "//*[local-name()='Relationship']"
            let ids = try xml.nodes(forXPath: link + "/@Id").compactMap(\.stringValue)
            XCTAssertEqual(Set(ids).count, try xml.nodes(forXPath: link).count, "Missing or repeated relationship ID in \(path)")
            XCTAssertEqual(try xml.nodes(forXPath: link + "[not(@TargetMode)]").count, links.count)
            for (target, type) in links {
                let actual = try xml.nodes(forXPath: link + "[not(@TargetMode) and @Target='\(target)']/@Type")
                XCTAssertEqual(actual.compactMap(\.stringValue), [type], "\(path) to \(target)")
            }
        }
    }

    /// The title, the author, and the language are in the document's properties, and the language is the text's as well,
    /// which a screen reader takes its voice from. A book that names neither author nor language says nothing of them.
    func testPropertiesHoldTitleAuthorAndLanguage() throws {
        var full = try Support.document("Text.", title: "Tea & \"Toast\"", author: "O. Brennick", language: "fr-CA")
        full.book.named.subjects = ["Food, history", "Trade"]
        full.book.named.bookDescription = "Food & drink."
        let properties = try Support.part("docProps/core.xml", of: full, by: writer)
        XCTAssertTrue(properties.contains("<dc:subject>Food, history; Trade</dc:subject>"), properties)
        XCTAssertTrue(properties.contains("<dc:description>Food &amp; drink.</dc:description>"), properties)
        XCTAssertTrue(properties.contains("<dc:title>Tea &amp; \"Toast\"</dc:title>"), properties)
        XCTAssertTrue(properties.contains("<dc:creator>O. Brennick</dc:creator>"), properties)
        XCTAssertTrue(properties.contains("<dc:language>fr-CA</dc:language>"), properties)
        XCTAssertTrue(properties.contains("<dcterms:modified xsi:type=\"dcterms:W3CDTF\">2026-05-28T20:26:40Z</dcterms:modified>"), properties)
        XCTAssertTrue(try Support.part("word/styles.xml", of: full, by: writer).contains("<w:lang w:val=\"fr-CA\"/>"))

        let bare = try Support.document("Text.", author: nil, language: nil)
        let bareProperties = try Support.part("docProps/core.xml", of: bare, by: writer)
        XCTAssertFalse(bareProperties.contains("dc:creator") || bareProperties.contains("dc:language"), bareProperties)
        XCTAssertFalse(try Support.part("word/styles.xml", of: bare, by: writer).contains("w:lang"))
    }

    // MARK: - Headings

    /// Each level's style has the name Word knows its own by and its outline level, which is what a screen reader's
    /// heading keys and Word's navigation pane go by, and each heading of the text has its level's style.
    func testHeadingsHaveTheirStylesAndOutlineLevels() throws {
        let markdown = (1...6).map { String(repeating: "#", count: $0) + " Level \($0)\n\nText \($0)." }.joined(separator: "\n\n")
        let document = try Support.document(markdown)
        let styles = try XMLDocument(xmlString: Support.part("word/styles.xml", of: document, by: writer))
        let text = try XMLDocument(xmlString: Support.part("word/document.xml", of: document, by: writer))
        for level in 1...6 {
            let style = "//*[local-name()='style'][@*[local-name()='styleId']='Heading\(level)']"
            XCTAssertEqual(try styles.nodes(forXPath: style + "/*[local-name()='name']/@*").first?.stringValue, "heading \(level)")
            XCTAssertEqual(try styles.nodes(forXPath: style + "//*[local-name()='outlineLvl']/@*").first?.stringValue, "\(level - 1)")
            let headings = try text.nodes(forXPath: "//*[local-name()='p'][*[local-name()='pPr']/*[local-name()='pStyle']/@*='Heading\(level)']")
            XCTAssertTrue(headings.compactMap(\.stringValue).contains("Level \(level)"), "level \(level)")
        }
    }

    // MARK: - Reading It Back

    /// TextMouth's own reader gets the same headings, paragraphs, list items with their numbers, and table rows from the
    /// file as the book has.
    func testEverythingReadsBack() throws {
        let document = try Support.document(Support.everything)
        XCTAssertEqual(try outlineReadBack(from: document), Support.outline(of: document))
    }

    /// The styles of words read back too: emphasis, strong words, and a link with its address.
    func testStylesAndLinksReadBack() throws {
        let markdown = try readBack(from: Support.document(Support.everything))
        XCTAssertTrue(markdown.contains("*emphasis*"), markdown)
        XCTAssertTrue(markdown.contains("**strong words**"), markdown)
        XCTAssertTrue(markdown.contains("(https://example.com/tides?a=1&b=2)"), markdown)
    }

    /// Numbers that don't begin at 1, count backwards, or jump are the document's own numbering, begun again where the
    /// book does, and read back as the numbers they were, in lists with nothing between them too.
    func testNumbersOfListsReadBack() throws {
        for markdown in Support.numberedLists {
            let document = try Support.document(markdown)
            XCTAssertEqual(try outlineReadBack(from: document), Support.outline(of: document))
        }
    }

    /// Word's numbering definition, not a word in the paragraph, holds the letters.
    func testLetteredListHasItsOwnNumberingDefinition() throws {
        let document = try Support.document("3. <!--list:a-->\n   First")
        let numbering = try Support.part("word/numbering.xml", of: document, by: writer)
        XCTAssertTrue(numbering.contains(#"<w:numFmt w:val="lowerLetter"/>"#), numbering)
        XCTAssertTrue(numbering.contains(#"<w:startOverride w:val="3"/>"#), numbering)
    }

    /// An item that begins with a heading has its number on the heading, which stays one; no empty item stands before it.
    func testAnItemsNumberStandsOnItsHeading() throws {
        let document = try Support.document("1. ## Inside\n\n   After.\n2. Two", title: "")
        let text = try XMLDocument(xmlString: Support.part("word/document.xml", of: document, by: writer))
        let numbered = try text.nodes(forXPath: "//*[local-name()='p'][*/*[local-name()='numPr']]")
        XCTAssertEqual(numbered.map { $0.stringValue }, ["Inside", "Two"])
        XCTAssertEqual(try numbered.first?.nodes(forXPath: "*/*[local-name()='pStyle']/@*").first?.stringValue, "Heading2")
        XCTAssertTrue(try outlineReadBack(from: document).contains { $0.hasPrefix("H2 ") && $0.hasSuffix("Inside") })
    }

    // MARK: - Hard Text

    /// The numbering, header and all the entries survive the cuts between
    /// items and rows, including the last row before the closing paragraph.
    func testLongListAndTableReachTheZIPInPieces() throws {
        let document = Support.longListAndTable
        Support.checkPieces(DOCXBody(document))
        let parts = try Support.parts(of: document, by: writer)
        let numbering = try XCTUnwrap(parts.first { $0.path == "word/numbering.xml" }?.text)
        XCTAssertTrue(numbering.contains("<w:startOverride w:val=\"17\"/>"))
        let text = try XCTUnwrap(parts.first { $0.path == "word/document.xml" }?.text)
        XCTAssertNoThrow(try XMLDocument(xmlString: text))
        XCTAssertEqual(text.components(separatedBy: "<w:tblHeader/>").count - 1, 1)
        XCTAssertEqual(text.components(separatedBy: "<w:tr>").count - 1, 512)
        XCTAssertEqual(text.components(separatedBy: "<w:numPr>").count - 1, 512)
        XCTAssertTrue(text.contains("Entry 512 "))
        XCTAssertTrue(text.contains("Row 512 "))
    }

    /// Paragraphs stay intact and the direction follows the words when
    /// the ZIP consumes a long quotation in several pieces.
    func testLongQuotationStreamsWithoutSplittingParagraphs() throws {
        let document = Support.longQuotation
        Support.checkPieces(DOCXBody(document))
        let text = try Support.part("word/document.xml", of: document, by: writer)
        let xml = try XMLDocument(xmlString: text)
        let paragraphs = try xml.nodes(forXPath: "//*[local-name()='p']")
        XCTAssertEqual(paragraphs.count, 3)
        XCTAssertEqual(paragraphs.first?.stringValue, "Unique title")
        // The words come from the markup itself: Foundation's XMLDocument drops a run that is only a space, whatever its options.
        let runs = text.components(separatedBy: "</w:p>")[1].components(separatedBy: "<w:t xml:space=\"preserve\">").dropFirst()
        XCTAssertEqual(runs.compactMap { $0.components(separatedBy: "</w:t>").first }.joined(), Support.longParagraph)
        XCTAssertTrue(text.contains("<w:rtl/>"))
        XCTAssertEqual(text.components(separatedBy: "<w:br/>").count - 1, 4_096)
        XCTAssertEqual(text.components(separatedBy: "<w:tab/>").count - 1, 4_096)
    }

    /// A character XML forbids is left out, and what is around it stays; the characters XML reserves are escaped.
    func testForbiddenCharactersAreLeftOut() throws {
        let document = ExportDocument(
            book: ExportBookDetails(title: "T"),
            blocks: [.paragraph([ExportRun("a\u{01}b\u{FFFF}c < d & \"e\" ]]>")])]
        )
        let text = try XMLDocument(xmlString: Support.part("word/document.xml", of: document, by: writer))
        XCTAssertTrue(try XCTUnwrap(text.rootElement()?.stringValue).contains("abc < d & \"e\" ]]>"))
    }

    /// Spaces at a run's ends and between two runs are kept, and a line break and a tab are Word's own.
    func testSpacesLineBreaksAndTabs() throws {
        let document = ExportDocument(
            book: ExportBookDetails(title: "T"),
            blocks: [.paragraph([ExportRun("One "), ExportRun("two", isStrong: true), ExportRun(" three\nfour\tfive")])]
        )
        let text = try Support.part("word/document.xml", of: document, by: writer)
        XCTAssertTrue(text.contains("<w:t xml:space=\"preserve\">One </w:t>"), text)
        XCTAssertTrue(text.contains("<w:t xml:space=\"preserve\"> three</w:t><w:br/><w:t xml:space=\"preserve\">four</w:t><w:tab/>"), text)
    }

    /// The paragraphs of a book in a language written from right to left are marked so, and so are its words; a book that
    /// names no language has each paragraph marked by its own letters.
    func testRightToLeftText() throws {
        let hebrew = try Support.part("word/document.xml", of: Support.document("# \u{05E9}\u{05DC}\u{05D5}\u{05DD}\n\n\u{05D9}\u{05D5}\u{05DD}", language: "he"), by: writer)
        XCTAssertEqual(hebrew.components(separatedBy: "<w:bidi/>").count - 1, 2, "the heading and the paragraph")
        XCTAssertTrue(hebrew.contains("<w:rtl/>"), hebrew)

        let mixed = try Support.document("English first.\n\n\u{05D9}\u{05D5}\u{05DD} \u{05D8}\u{05D5}\u{05D1}", language: nil)
        let text = try Support.part("word/document.xml", of: mixed, by: writer)
        XCTAssertEqual(text.components(separatedBy: "<w:bidi/>").count - 1, 1, text)
    }

    /// In a paragraph that goes one way, only the words that go the other are set apart: Word's mark is for right-to-left
    /// letters alone. A space or a number between two words that go one way goes with them, in runs of their own too.
    func testOnlyRightToLeftWordsAreMarkedSo() throws {
        /// The words of `markdown`'s runs in a book in `language`, "<" before those set from right to left.
        func runs(_ markdown: String, _ language: String) throws -> [String] {
            let text = try Support.part("word/document.xml", of: Support.document(markdown, title: "", language: language), by: writer)
            return try XMLDocument(xmlString: text).nodes(forXPath: "//*[local-name()='r']").map { run in
                (try run.nodes(forXPath: "*/*[local-name()='rtl']").isEmpty ? "" : "<") + (run.stringValue ?? "")
            }
        }
        let peace = "\u{05E9}\u{05DC}\u{05D5}\u{05DD}", world = "\u{05E2}\u{05D5}\u{05DC}\u{05DD}"
        XCTAssertEqual(try runs("Say \(peace) 5 *\(world)*, 7 times.", "en"), ["Say ", "<\(peace) 5 ", "<\(world)", ", 7 times."])
        XCTAssertEqual(try runs("\(peace) cafe\u{0301}, 7.", "he"), ["<\(peace) ", "cafe\u{0301}", "<, 7."])
        XCTAssertEqual(try runs("Only English, 7.", "en"), ["Only English, 7."])
    }

    /// A book with no text, and a chapter with a heading and nothing under it, are documents Word opens: the text holds
    /// a paragraph.
    func testEmptyBookAndEmptyChapter() throws {
        let empty = ExportDocument(book: ExportBookDetails(title: ""), blocks: [])
        let text = try Support.part("word/document.xml", of: empty, by: writer)
        XCTAssertTrue(text.contains("<w:p></w:p>"), text)

        let chapters = try Support.document("# One\n\n# Two\n\nText.")
        XCTAssertEqual(try outlineReadBack(from: chapters), Support.outline(of: chapters))
    }

    // MARK: - Tables and Links

    /// A table's header row is marked as one, two tables that meet stay apart, a table at the end is followed by the
    /// paragraph Word asks for, and one with more columns than Word accepts is a paragraph for each row.
    func testTables() throws {
        let small = ExportBlock.table(ExportTable(rows: [["A", "B"], ["1"]], hasHeaderRow: true))
        let two = ExportDocument(book: ExportBookDetails(title: "T"), blocks: [small, small])
        let text = try Support.part("word/document.xml", of: two, by: writer)
        XCTAssertEqual(text.components(separatedBy: "<w:tblHeader/>").count - 1, 2)
        XCTAssertEqual(text.components(separatedBy: "</w:tbl>\n<w:p></w:p>").count - 1, 2, "a paragraph after each table")
        XCTAssertEqual(text.components(separatedBy: "<w:tc>").count - 1, 8, "a short row has its empty cells")

        let wide = ExportTable(rows: [(1...64).map(String.init)], hasHeaderRow: false)
        let rows = try Support.part("word/document.xml", of: ExportDocument(book: ExportBookDetails(title: "T"), blocks: [.table(wide)]), by: writer)
        XCTAssertFalse(rows.contains("<w:tbl>"))
        XCTAssertTrue(rows.contains(">63</w:t><w:tab/><w:t xml:space=\"preserve\">64</w:t>"), rows)
    }

    /// Each address is one relationship however often it is linked to, and the words of a link whose address is longer than
    /// Office's limit for other addresses are plain text.
    func testLinks() throws {
        let long = "https://example.com/" + String(repeating: "a", count: 3_000)
        let document = ExportDocument(book: ExportBookDetails(title: "T"), blocks: [.paragraph([
            ExportRun("one", link: "https://example.com/a?b=1&c=2"), ExportRun(" and "),
            ExportRun("two", link: "https://example.com/a?b=1&c=2"), ExportRun(" and "), ExportRun("three", link: long),
        ])])
        let text = try Support.part("word/document.xml", of: document, by: writer)
        XCTAssertEqual(text.components(separatedBy: "<w:hyperlink r:id=\"link1\"").count - 1, 2, text)
        XCTAssertEqual(text.components(separatedBy: "<w:hyperlink").count - 1, 2, text)
        XCTAssertTrue(text.contains(">three</w:t>"), text)
        let relationships = try Support.part("word/_rels/document.xml.rels", of: document, by: writer)
        XCTAssertEqual(relationships.components(separatedBy: "TargetMode=\"External\"").count - 1, 1)
        XCTAssertTrue(relationships.contains("Target=\"https://example.com/a?b=1&amp;c=2\""), relationships)
    }

    // MARK: - Helpers

    /// The Markdown TextMouth's own reader makes of the file written of `document`.
    private func readBack(from document: ExportDocument) throws -> String {
        try Support.withFile(of: document, by: writer) { try DOCXParser.extractMarkdown(from: $0) }
    }

    /// What a listener gets of the file written of `document`.
    private func outlineReadBack(from document: ExportDocument) throws -> [String] {
        Support.outline(of: try Support.document(readBack(from: document), title: "").blocks)
    }
}
