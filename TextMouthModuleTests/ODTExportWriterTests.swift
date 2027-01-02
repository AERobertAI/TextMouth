import XCTest
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// The OpenDocument text writer (FMT29): that its file is a valid package, that its headings are real ones with their
/// outline levels, and that what a listener gets of the book is all there when TextMouth's own reader reads the file back.
final class ODTExportWriterTests: XCTestCase {
    private typealias Support = WordProcessorExportTestSupport

    /// The writer, dating its files with a fixed date.
    private let writer = ODTExportWriter(modified: { WordProcessorExportTestSupport.date })

    // MARK: - The Package

    /// OpenDocument 1.2 part 3, §3.3. Look at the first local ZIP header,
    /// since a deflated entry can have the same size as the original.
    func testTheFileStartsWithAnUncompressedMediaTypeWithoutExtraFields() throws {
        let bytes = try Support.withFile(of: Support.document("Text."), by: writer) { try Data(contentsOf: $0) }
        XCTAssertEqual(Array(bytes.prefix(4)), [0x50, 0x4B, 3, 4])
        XCTAssertEqual(Array(bytes.dropFirst(8).prefix(2)), [0, 0], "compression method")
        XCTAssertEqual(Array(bytes.dropFirst(26).prefix(4)), [8, 0, 0, 0], "name and extra field lengths")
        XCTAssertTrue(bytes.dropFirst(30).starts(with: "mimetypeapplication/vnd.oasis.opendocument.text".utf8))
    }

    /// The manifest names each part and its media type, and every XML part parses.
    func testThePackageIsWholeAndEveryPartIsXML() throws {
        let parts = try Support.parts(of: Support.document(Support.everything), by: writer)
        XCTAssertEqual(parts.map(\.path), ["mimetype", "META-INF/manifest.xml", "meta.xml", "styles.xml", "content.xml"])
        let kind = try XCTUnwrap(parts.first)
        XCTAssertEqual(kind.text, "application/vnd.oasis.opendocument.text")
        for part in parts.dropFirst() {
            XCTAssertNoThrow(try XMLDocument(xmlString: part.text), part.path)
        }
        let xml = try XCTUnwrap(parts.first { $0.path == "META-INF/manifest.xml" }?.text)
        let manifest = try XMLDocument(xmlString: xml)
        let entry = "//*[local-name()='file-entry']"
        XCTAssertEqual(try manifest.nodes(forXPath: entry).count, 4)
        for path in ["/", "content.xml", "styles.xml", "meta.xml"] {
            let type = entry + "[@*[local-name()='full-path']='\(path)']/@*[local-name()='media-type']"
            XCTAssertEqual(try manifest.nodes(forXPath: type).compactMap(\.stringValue), [path == "/" ? kind.text : "text/xml"], path)
        }
    }

    /// The title, the author, and the language are in the metadata, and the language, its country apart, is the text's as
    /// well. A book that names neither author nor language says nothing of them.
    func testMetadataHoldsTitleAuthorAndLanguage() throws {
        var full = try Support.document("Text.", title: "Tea & \"Toast\"", author: "O. Brennick", language: "fr-CA")
        full.book.named.subjects = ["Food, history", "Trade"]
        full.book.named.bookDescription = "Food & drink."
        let metadata = try Support.part("meta.xml", of: full, by: writer)
        for expected in [
            "<dc:subject>Food, history; Trade</dc:subject>", "<dc:description>Food &amp; drink.</dc:description>",
            "<dc:title>Tea &amp; \"Toast\"</dc:title>", "<dc:creator>O. Brennick</dc:creator>", "<dc:language>fr-CA</dc:language>",
            "<dc:date>2026-05-28T20:26:40Z</dc:date>",
        ] {
            XCTAssertTrue(metadata.contains(expected), "\(expected) in \(metadata)")
        }
        let styles = try Support.part("styles.xml", of: full, by: writer)
        XCTAssertTrue(styles.contains("fo:language=\"fr\" fo:country=\"CA\""))
        XCTAssertFalse(styles.contains("style:rfc-language-tag"))

        let bare = try Support.document("Text.", author: nil, language: nil)
        let bareMetadata = try Support.part("meta.xml", of: bare, by: writer)
        XCTAssertFalse(bareMetadata.contains("dc:creator") || bareMetadata.contains("dc:language"), bareMetadata)
        XCTAssertFalse(try Support.part("styles.xml", of: bare, by: writer).contains("fo:language"))
    }

    /// The metadata keeps the full BCP 47 tag. Only a script and country
    /// before any extension belong in the text style that chooses a voice.
    func testLanguageExtensionsDoNotChooseACountryOrScript() throws {
        for tag in ["en-u-ca-gregory", "en-x-Arab-US"] {
            let book = try Support.document("Words.", language: tag)
            let style = try Support.part("styles.xml", of: book, by: writer)
            XCTAssertTrue(style.contains("fo:language=\"en\" style:rfc-language-tag=\"\(tag)\""), tag)
            XCTAssertFalse(style.contains("fo:script=") || style.contains("fo:country="), tag)
            XCTAssertTrue(try Support.part("meta.xml", of: book, by: writer).contains("<dc:language>\(tag)</dc:language>"))
        }
        let book = try Support.document("Words.", language: "zh-Hant-TW-u-ca-gregory")
        let style = try Support.part("styles.xml", of: book, by: writer)
        XCTAssertTrue(style.contains("fo:language=\"zh\" fo:script=\"Hant\" fo:country=\"TW\""))
        XCTAssertTrue(style.contains("style:rfc-language-tag-asian=\"zh-Hant-TW-u-ca-gregory\""))

        let plain = try Support.part("styles.xml", of: Support.document("Text.", language: "en"), by: writer)
        XCTAssertFalse(plain.contains("fo:country=") || plain.contains("style:rfc-language-tag"))
    }

    // MARK: - Headings

    /// Each heading is a heading of the format with its level, in the style word processors give that level.
    func testHeadingsHaveTheirOutlineLevels() throws {
        let markdown = (1...6).map { String(repeating: "#", count: $0) + " Level \($0)\n\nText \($0)." }.joined(separator: "\n\n")
        let document = try Support.document(markdown)
        let text = try XMLDocument(xmlString: Support.part("content.xml", of: document, by: writer))
        let styles = try Support.part("styles.xml", of: document, by: writer)
        for level in 1...6 {
            let headings = try text.nodes(forXPath: "//*[local-name()='h'][@*[local-name()='outline-level']='\(level)']")
            XCTAssertTrue(headings.compactMap(\.stringValue).contains("Level \(level)"), "level \(level)")
            XCTAssertTrue(styles.contains("style:name=\"Heading_20_\(level)\" style:display-name=\"Heading \(level)\""), "level \(level)")
        }
    }

    /// Every style the text names is one the file declares: a name with no style is no error to a word processor, which
    /// then shows a heading or a list as plain text without a word.
    func testEveryStyleOfTheTextIsDeclared() throws {
        let nested = "> 1. Quoted\n>\n>    | A |\n>    | --- |\n>    | b |\n>\n>    After.\n> 2. Next\n\n" + Support.everything
        for language in ["en", nil] {
            let document = try Support.document(nested + "\n\n\u{05D9}\u{05D5}\u{05DD}", language: language)
            let content = try XMLDocument(xmlString: Support.part("content.xml", of: document, by: writer))
            let styles = try XMLDocument(xmlString: Support.part("styles.xml", of: document, by: writer))
            let declaration = "//*[local-name()='style' or local-name()='list-style']/@*[name()='style:name']"
            let declared = Set(try (content.nodes(forXPath: declaration) + styles.nodes(forXPath: declaration)).compactMap(\.stringValue))
            let used = Set(try content.nodes(forXPath: "//@*[local-name()='style-name' or local-name()='parent-style-name']").compactMap(\.stringValue))
            XCTAssertFalse(used.isEmpty)
            XCTAssertEqual(used.subtracting(declared), [], "language \(language ?? "none")")
        }
    }

    // MARK: - Reading It Back

    /// The book reads back with the same headings, paragraphs, lists and
    /// table rows. Export can find the cells again without guessing at spaces.
    func testEverythingReadsBack() throws {
        let document = try Support.document(Support.everything)
        XCTAssertEqual(try outlineReadBack(from: document), Support.outline(of: document))
    }

    /// The styles and the link's address survive a trip through the package.
    func testStylesReadBack() throws {
        let markdown = try readBack(from: Support.document(Support.everything))
        XCTAssertTrue(markdown.contains("*emphasis*"), markdown)
        XCTAssertTrue(markdown.contains("**strong words**"), markdown)
        XCTAssertTrue(markdown.contains("[a link](<https://example.com/tides?a=1&b=2>)"), markdown)
    }

    /// Check the file as well as its reading, including a span both strong
    /// and emphasized and the distinction between header and body rows.
    func testLinksStylesAndTableRowsAreInTheFile() throws {
        let content = try XMLDocument(xmlString: Support.part("content.xml", of: Support.document(Support.everything), by: writer))
        /// The text of each node at `path`.
        func texts(_ path: String) throws -> [String] { try content.nodes(forXPath: path).compactMap(\.stringValue) }
        XCTAssertEqual(try texts("//*[local-name()='a']/@*[local-name()='href']"), ["https://example.com/tides?a=1&b=2"])
        XCTAssertEqual(try texts("//*[local-name()='a']"), ["a link"])
        let style = "//*[local-name()='style'][*[@*[name()='fo:font-weight'] and @*[name()='fo:font-style']]]/@*[name()='style:name']"
        let both = try XCTUnwrap(texts(style).first)
        XCTAssertEqual(try texts("//*[local-name()='span'][@*[local-name()='style-name']='\(both)']"), ["both"])
        XCTAssertEqual(try texts("//*[local-name()='table-header-rows']//*[local-name()='p']"), ["Rope", "Length"])
        XCTAssertEqual(try texts("//*[local-name()='table']/*[local-name()='table-row']//*[local-name()='p']"), ["Hawser", "40 < 50", "Line", "12"])
    }

    /// An item that begins with a heading has its number on the heading; no empty item stands before it.
    func testAnItemsNumberStandsOnItsHeading() throws {
        let document = try Support.document("1. ## Inside\n\n   After.\n2. Two", title: "")
        let content = try XMLDocument(xmlString: Support.part("content.xml", of: document, by: writer))
        let first = try content.nodes(forXPath: "//*[local-name()='list-item']/*[1]")
        XCTAssertEqual(first.map { $0.localName }, ["h", "p"])
        XCTAssertEqual(first.map { $0.stringValue }, ["Inside", "Two"])
    }

    /// Roman and decimal lists at the same margin need different styles.
    func testRomanNumeralsHaveTheirOwnListStyle() throws {
        let document = try Support.document("3. <!--list:I-->\n   First\n\nText\n\n1. Second")
        let xml = try Support.part("content.xml", of: document, by: writer)
        for type in ["I", "1"] { XCTAssertTrue(xml.contains("style:num-format=\"\(type)\""), xml) }
    }

    /// A list that begins at 5 says so at its first item, and one whose numbers run on from 1 says nothing.
    func testNumbersOfLists() throws {
        let document = try Support.document("5. Five\n6. Six")
        let five = try Support.part("content.xml", of: document, by: writer)
        XCTAssertEqual(five.components(separatedBy: "text:start-value=").count - 1, 1, five)
        XCTAssertTrue(five.contains("<text:list-item text:start-value=\"5\">"), five)
        XCTAssertFalse(try Support.part("content.xml", of: Support.document("1. One\n2. Two"), by: writer).contains("start-value"))
        XCTAssertEqual(try outlineReadBack(from: document), Support.outline(of: document))
    }

    /// A list's item can't hold a table in this format, so the list ends before the table and goes on after it: the text
    /// after the table has no number, and the next item has its own.
    func testATableInsideAListItem() throws {
        let document = try Support.document("1. One\n\n   | A |\n   | --- |\n   | b |\n\n   After.\n2. Two")
        let text = try Support.part("content.xml", of: document, by: writer)
        XCTAssertTrue(try XMLDocument(xmlString: text).nodes(forXPath: "//*[local-name()='list']//*[local-name()='table']").isEmpty, text)
        XCTAssertTrue(text.contains("<text:list-item text:start-value=\"2\">"), text)
        let words = try XMLDocument(xmlString: text).nodes(forXPath: "//*[local-name()='p']").compactMap(\.stringValue)
        XCTAssertEqual(words, ["One", "A", "b", "After.", "Two"])
        XCTAssertEqual(try outlineReadBack(from: document), Support.outline(of: document))
    }

    // MARK: - Hard Text

    /// A character XML forbids is left out, and what is around it stays.
    func testForbiddenCharactersAreLeftOut() throws {
        let document = ExportDocument(
            book: ExportBookDetails(title: "T"),
            blocks: [.paragraph([ExportRun("a\u{01}b\u{FFFF}c < d & \"e\" ]]>")])]
        )
        let text = try XMLDocument(xmlString: Support.part("content.xml", of: document, by: writer))
        XCTAssertEqual(try text.nodes(forXPath: "//*[local-name()='p']").compactMap(\.stringValue), ["abc < d & \"e\" ]]>"])
    }

    /// The format reads several spaces as one and drops those a paragraph begins with, so each space after another is an
    /// element of its own, also where two runs meet; so are a line break and a tab.
    func testSpacesLineBreaksAndTabs() throws {
        let document = ExportDocument(
            book: ExportBookDetails(title: "T"),
            blocks: [.paragraph([ExportRun("  One "), ExportRun(" two", isStrong: true), ExportRun("\nfour\tfive")])]
        )
        let text = try Support.part("content.xml", of: document, by: writer)
        XCTAssertTrue(text.contains("><text:s text:c=\"2\"/>One <text:span"), text)
        XCTAssertTrue(text.contains("><text:s/>two</text:span><text:line-break/>four<text:tab/>five</text:p>"), text)
    }

    /// One table and one ordered list, split only in the byte stream
    /// handed to the ZIP. The header and numbering stay in the document.
    func testLongListAndTableReachTheZIPInPieces() throws {
        let document = Support.longListAndTable
        Support.checkPieces(ODTBody(document))
        let text = try Support.part("content.xml", of: document, by: writer)
        XCTAssertTrue(text.contains("<text:list-item text:start-value=\"17\">"))
        XCTAssertEqual(text.components(separatedBy: "<table:table-header-rows>").count - 1, 1)
        XCTAssertEqual(text.components(separatedBy: "<table:table-row>").count - 1, 512)
        XCTAssertEqual(text.components(separatedBy: "<text:list-item").count - 1, 512)
        XCTAssertTrue(text.contains("Entry 512 "))
        XCTAssertTrue(text.contains("Row 512 "))
    }

    /// The two spaces that span a piece boundary are still two spaces.
    /// Every indentation, tab and line break survives the block of code.
    func testLongQuotationStreamsWithoutLosingWhitespace() throws {
        let document = Support.longQuotation
        Support.checkPieces(ODTBody(document))
        let text = try Support.part("content.xml", of: document, by: writer)
        XCTAssertEqual(text.components(separatedBy: "Unique title").count - 1, 1)
        XCTAssertEqual(text.components(separatedBy: "<text:p ").count - 1, 2)
        XCTAssertTrue(text.contains(Support.longParagraph.replacingOccurrences(of: "  ", with: " <text:s/>")))
        let line = "<text:s text:c=\"2\"/>a<text:tab/>b<text:line-break/>"
        XCTAssertEqual(text.components(separatedBy: line).count - 1, 4_096)
    }

    /// The text of a book in a language written from right to left runs so; a book that names no language has a paragraph
    /// of such letters marked by itself.
    func testRightToLeftText() throws {
        let hebrew = try Support.document("\u{05D9}\u{05D5}\u{05DD}", language: "he")
        XCTAssertTrue(try Support.part("styles.xml", of: hebrew, by: writer).contains("style:writing-mode=\"rl-tb\""))
        XCTAssertTrue(try Support.part("styles.xml", of: hebrew, by: writer).contains("style:language-complex=\"he\""))

        let mixed = try Support.document("English first.\n\n\u{05D9}\u{05D5}\u{05DD} \u{05D8}\u{05D5}\u{05D1}", language: nil)
        let text = try Support.part("content.xml", of: mixed, by: writer)
        XCTAssertEqual(text.components(separatedBy: "style:writing-mode=\"rl-tb\"").count - 1, 1, text)
    }

    /// A book with no text, and a chapter with a heading and nothing under it, are whole files all the same.
    func testEmptyBookAndEmptyChapter() throws {
        let empty = ExportDocument(book: ExportBookDetails(title: ""), blocks: [])
        XCTAssertNoThrow(try Support.part("content.xml", of: empty, by: writer))
        let chapters = try Support.document("# One\n\n# Two\n\nText.")
        XCTAssertEqual(try outlineReadBack(from: chapters), Support.outline(of: chapters))
    }

    // MARK: - Helpers

    /// The Markdown TextMouth's own reader makes of the file written of `document`.
    private func readBack(from document: ExportDocument) throws -> String {
        try Support.withFile(of: document, by: writer) { try DocumentHTMLReader.extract(from: $0, bookFormat: .odt).markdown }
    }

    /// What a listener gets of the file written of `document`.
    private func outlineReadBack(from document: ExportDocument) throws -> [String] {
        Support.outline(of: try Support.document(readBack(from: document), title: "").blocks)
    }
}
