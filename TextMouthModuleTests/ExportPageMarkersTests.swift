import XCTest
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// The pages of the book in its exports (PG15): what the walk keeps for each writer, the markup HTML gives a page, and the
/// blocks braille is made from, with the pages that begin before each.
final class ExportPageMarkersTests: XCTestCase {
    /// A book of four pages: one begins it, one begins between two paragraphs, one inside a paragraph, and one, with a
    /// picture's page before it, at a list.
    private static let book = """
        <!-- page: iv -->

        # Harbours

        First paragraph.

        <!-- page: 1 -->

        Second para<!-- page: 2 -->graph goes on here.

        <!-- page: 3 -->

        <!-- page: 4 -->

        1. One
        2. Two <!-- page: 5 -->and more
        """

    /// `markdown` as a writer with `options` gets it.
    private func document(_ markdown: String, _ options: ExportWalkOptions = .pages, title: String = "Harbours") throws -> ExportDocument {
        try ExportDocumentWalker.document(fromMarkdown: markdown, book: ExportBookDetails(title: title), options: options)
    }

    /// The braille blocks of `document`, one line each: the pages before it in brackets, "+" for one that goes on with the
    /// block before, its kind, and its text without the spaces at its ends, which the layout drops.
    private func lines(_ document: ExportDocument, includesPages: Bool = true) -> [String] {
        BrailleExportBlocks.printBlocks(of: document, includesPages: includesPages).map { block in
            let kind = switch block.block {
            case .heading(let level, _): "H\(level)"
            case .paragraph: "P"
            case .listItem(let depth, _): "L\(depth)"
            }
            return block.pagesBefore.map { "[\($0)] " }.joined() + (block.isContinuation ? "+" : "") + kind + " "
                + block.block.text.trimmingCharacters(in: .whitespaces)
        }
    }

    // MARK: - The Walk

    /// HTML asks for the pages and nothing else; Word, OpenDocument, and RTF ask for none, so a page's number never stands in
    /// their text.
    func testWhatEachWriterKeeps() throws {
        XCTAssertEqual(HTMLExportWriter().walkOptions, .pages)
        XCTAssertFalse(ExportWalkOptions.pages.keepsNavigationTargets || ExportWalkOptions.pages.keepsChapters || ExportWalkOptions.pages.keepsPictures)
        XCTAssertEqual(DOCXExportWriter().walkOptions, .plain)
        XCTAssertEqual(WordDocExportWriter().walkOptions, .plain)
        XCTAssertEqual(ODTExportWriter().walkOptions, .plain)
        XCTAssertEqual(RTFExportWriter().walkOptions, .plain)
        XCTAssertEqual(ExportBlock.pageBreaks(in: try document(Self.book).blocks).map(\.label), ["iv", "1", "2", "3", "4", "5"])
        XCTAssertEqual(ExportBlock.pageBreaks(in: try document(Self.book, .plain).blocks), [])
    }

    // MARK: - HTML

    /// Each page is an empty element with the role `doc-pagebreak`, named by its label, with an id of its own, where the page
    /// begins; it is XML, and the words are those of a page without them.
    func testHTMLMarksEachPageWhereItBegins() throws {
        let page = try HTMLExportWriter.page(of: document(Self.book))
        let parsed = try XMLDocument(xmlString: page)
        let breaks = try parsed.nodes(forXPath: "//*[@role='doc-pagebreak']").compactMap { $0 as? XMLElement }
        XCTAssertEqual(breaks.compactMap { $0.attribute(forName: "aria-label")?.stringValue }, ["iv", "1", "2", "3", "4", "5"])
        XCTAssertEqual(Set(breaks.compactMap { $0.attribute(forName: "id")?.stringValue }).count, 6)
        XCTAssertTrue(breaks.allSatisfy { $0.stringValue == "" })
        XCTAssertFalse(page.contains("epub:"), "EPUB's own attribute has no place in a web page")
        XCTAssertTrue(page.contains("Second para<span role=\"doc-pagebreak\""), page)

        let plain = try XMLDocument(xmlString: HTMLExportWriter.page(of: document(Self.book, .plain)))
        /// The words of the page, apart by one space.
        func words(_ page: XMLDocument) -> [Substring] { (page.rootElement()?.stringValue ?? "").split(whereSeparator: \.isWhitespace) }
        XCTAssertEqual(words(parsed), words(plain))
    }

    /// TextMouth's own import of the web page has every page again, each at the words it stood at.
    func testHTMLImportReadsThePagesBack() throws {
        let page = try HTMLExportWriter.page(of: document(Self.book))
        let markdown = try HTMLToMarkdownConverter.convert(page, stripDuplicateNavigation: true)
        XCTAssertEqual(lines(try document(markdown)), lines(try document(Self.book)), markdown)
    }

    // MARK: - Braille

    /// Each block has the pages that begin before its text; one that begins inside a word begins after it, where the block is
    /// parted; and a page that begins the book begins with its title.
    func testBrailleBlocksHaveThePagesBeforeThem() throws {
        XCTAssertEqual(lines(try document(Self.book)), [
            "[iv] H1 Harbours", "P First paragraph.", "[1] P Second paragraph", "[2] +P goes on here.",
            "[3] [4] L1 1. One", "L1 2. Two", "[5] +L1 and more",
        ])
        // The title of a book whose text has none stands on the page the book begins with.
        XCTAssertEqual(
            lines(try document("<!-- page: iv -->\n\nText.\n\n<!-- page: v -->\n\nMore.", title: "Tide Tables")),
            ["[iv] H1 Tide Tables", "P Text.", "[v] P More."]
        )
    }

    /// Without the pages the blocks are the ones a book with no page markers makes.
    func testBrailleBlocksWithoutPages() throws {
        let plain = lines(try document(Self.book, .plain))
        XCTAssertEqual(plain, ["H1 Harbours", "P First paragraph.", "P Second paragraph goes on here.", "L1 1. One", "L1 2. Two and more"])
        XCTAssertEqual(lines(try document(Self.book), includesPages: false), plain)
    }

    /// A page that begins in a table's cell parts the row there, and one that begins inside Chinese text, whose words have no
    /// spaces between them, parts it where it stands.
    func testPagesInATableAndInChineseText() throws {
        XCTAssertEqual(
            lines(try document("<!-- page: 6 -->\n\n| A | B |\n| --- | --- |\n| one | two <!-- page: 7 -->three |\n| four | five |", title: "")),
            ["[6] P A; B", "P one; two", "[7] +P three", "P four; five"]
        )
        XCTAssertEqual(
            lines(try document("<!-- page: 6 -->\n\n\u{6F6E}\u{6C50}<!-- page: 7 -->\u{8868}\u{683C}", title: "")),
            ["[6] P \u{6F6E}\u{6C50}", "[7] +P \u{8868}\u{683C}"]
        )
    }

    /// An item that begins with a heading has its number on a line alone, and the page before the item stands before that.
    func testAPageBeforeAnItemWhoseNumberStandsAlone() throws {
        XCTAssertEqual(
            lines(try document("<!-- page: 8 -->\n\nText.\n\n<!-- page: 9 -->\n\n1. # Inside\n\n   After", title: "")),
            ["[8] P Text.", "[9] L1 1.", "H1 Inside", "L1 After"]
        )
    }

    /// The only page start of a book, which a Word document without page breaks begins with, is no page number to show, and
    /// parts no paragraph.
    func testABookWithOnePageHasNoPagesInBraille() throws {
        XCTAssertEqual(lines(try document("<!-- page: 1 -->\n\nText.\n\nMore.", title: "Tide Tables")), ["H1 Tide Tables", "P Text.", "P More."])
        XCTAssertEqual(lines(try document("One <!-- page: 2 -->two.", title: "")), ["P One two."])
    }
}
