import SwiftSoup
import XCTest
@testable import TextMouthParsers

/// What is said before the cells of an HTML table (FR25): which of its rows
/// name the columns, and which of its cells follow a name.
final class HTMLTableNamesTests: XCTestCase {

    /// A chapter read from HTML, with content.md as the reading wrote it.
    private struct Reading {
        let markdown: String
        let chapter: Chapter
    }

    /// The HTML `body` as a book of it reads, its tables read as `reading` says.
    private func read(_ body: String, _ reading: TableReading = .columnNames) throws -> Reading {
        let extraction = TableExtraction(reading: reading)
        let markdown = try TableExtraction.$current.withValue(extraction) {
            extraction.marked(try HTMLToMarkdownConverter.convert("<html><body>\(body)</body></html>"), mayContainPipeTables: false)
        }
        let content = try ContentMarkdown.parseMultiChapterMarkdownRefusing(markdown, bookTitle: "", bookAuthor: "")
        return Reading(markdown: markdown, chapter: try XCTUnwrap(content.chapters.first))
    }

    /// The paragraphs that `body` reads as with its columns' names. The same
    /// words without the names must be what it reads as with commas, and the
    /// direct reader must say the same.
    private func rows(_ body: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        let read = try read(body).chapter
        let text = NSMutableString(string: read.text)
        for name in read.columnNames.reversed() {
            text.deleteCharacters(in: NSRange(name))
        }
        XCTAssertEqual(text as String, try self.read(body, .commas).chapter.text, "without the names", file: file, line: line)
        let direct = try TableExtraction.$current.withValue(TableExtraction(reading: .columnNames)) {
            try HTMLParser.parse(html: "<html><body>\(body)</body></html>")
        }
        XCTAssertEqual(direct.chapters.first?.text, read.text, "read directly", file: file, line: line)
        return read.text.components(separatedBy: "\n\n")
    }

    // MARK: - Which Rows Name the Columns

    /// The rows of a `thead` do, whatever cells they are made of, and so does a
    /// first row of `th` cells, also with an empty cell over the rows' names.
    func testAHeaderNamesTheCellsBelowIt() throws {
        let body = "<tr><td>Ada</td><td>1851</td></tr>"
        for header in [
            "<thead><tr><td>Name</td><td>Year</td></tr></thead><tbody>\(body)</tbody>",
            "<thead><tr><th>Name</th><th>Year</th></tr></thead>\(body)",
            "<tr><th>Name</th><th scope='col'>Year</th></tr>\(body)",
            "<TR><TH>Name:</TH><TH><b>Year</b><!-- A.D. --></TH></TR>\(body)",
        ] {
            XCTAssertEqual(try rows("<table>\(header)</table>").last, "Name: Ada, Year: 1851", header)
        }
        XCTAssertEqual(
            try rows("""
            <table><tr><td>&nbsp;</td><th>Oars</th><th>Sails</th></tr>
            <tr><th scope="row">Tern</th><td>4</td><td>1</td></tr></table>
            """),
            ["Oars, Sails", "Tern, Oars: 4, Sails: 1"]
        )
    }

    /// Without a declared header, or with one that only lays out a page, a
    /// table reads as it does with commas, and its book says so.
    func testATableWithoutAHeaderHasNoNames() throws {
        for table in [
            "<tr><td><b>Name</b></td><td><b>Year</b></td></tr><tr><td>Ada</td><td>1851</td></tr>",
            // Cells that name their rows.
            "<tr><th>Name</th><td>Ada</td></tr><tr><th>Year</th><td>1851</td></tr>",
            "<tr><th scope='row'>Name</th><th scope='rowgroup'>Ada</th></tr><tr><td>Year</td><td>1851</td></tr>",
            // One column, and a header without words.
            "<thead><tr><th>Name</th></tr></thead><tr><td>Ada</td></tr>",
            "<thead><tr><th></th><th>&nbsp;</th></tr></thead><tr><td>Ada</td><td>1851</td></tr>",
            // Totals, below rows that no header came before.
            "<tr><td>4</td><td>5</td></tr><tr><th>4</th><th>5</th></tr><tr><td>6</td><td>7</td></tr>",
        ] {
            let read = try read("<table>\(table)</table>")
            XCTAssertEqual(read.chapter.columnNames, [], table)
            XCTAssertEqual(read.markdown, try self.read("<table>\(table)</table>", .commas).markdown, table)
        }
        let layout = "<table role='presentation'><tr><th>Name</th><th>Year</th></tr><tr><td>Ada</td><td>1851</td></tr></table>"
        XCTAssertEqual(try rows(layout), ["Name, Year", "Ada, 1851"])
    }

    /// A title over the table names nothing, nor does a heading over some of
    /// its rows, which reads as it is while the names go on.
    func testTitlesAndHeadingsOverRowsNameNothing() throws {
        XCTAssertEqual(
            try rows("""
            <table><tr><th colspan="2">Boats of 1910</th></tr><tr><th>Boat</th><th>Oars</th></tr>
            <tr><th colspan="2">North</th></tr><tr><td>Tern</td><td>4</td></tr>
            <tr><th colspan="2">South</th></tr><tr><td>Gull</td><td>6</td></tr></table>
            """),
            ["Boats of 1910", "Boat, Oars", "North", "Boat: Tern, Oars: 4", "South", "Boat: Gull, Oars: 6"]
        )
    }

    /// Two header rows are said from the top down, each cell over the columns
    /// it spans, and a cell takes the names of the columns it stands in.
    func testHeaderCellsThatSpanColumnsAndRows() throws {
        XCTAssertEqual(
            try rows("""
            <table><thead><tr><th rowspan="2">Town</th><th colspan="2">Ferries</th></tr><tr><th>1910</th><th>1920</th></tr></thead>
            <tr><td rowspan="2">Ely</td><td>4</td><td>5</td></tr><tr><td>6</td><td>7</td></tr>
            <tr><td>Wells</td><td colspan="2">none</td></tr></table>
            """),
            [
                "Town, Ferries", "1910, 1920", "Town: Ely, Ferries 1910: 4, Ferries 1920: 5",
                "Ferries 1910: 6, Ferries 1920: 7", "Town: Wells, Ferries: none",
            ]
        )
    }

    /// Rows of `th` cells further down: the header said again, and a row of
    /// totals, leave the names as they are; two names or more are new ones.
    func testHeaderCellsFurtherDown() throws {
        let start = "<table><tr><th>Boat</th><th>Oars</th></tr><tr><td>Tern</td><td>4</td></tr>"
        XCTAssertEqual(
            try rows(start + "<tr><th>Boat</th><th>Oars</th></tr><tr><td>Gull</td><td>6</td></tr><tr><th>Total</th><th>10</th></tr></table>"),
            ["Boat, Oars", "Boat: Tern, Oars: 4", "Boat, Oars", "Boat: Gull, Oars: 6", "Boat: Total, Oars: 10"]
        )
        XCTAssertEqual(
            try rows(start + "<tr><th>Crew</th><th>Born</th></tr><tr><td>Ada</td><td>1851</td></tr></table>"),
            ["Boat, Oars", "Boat: Tern, Oars: 4", "Crew, Born", "Crew: Ada, Born: 1851"]
        )
        // What a `thead` says holds for the whole table.
        XCTAssertEqual(
            try rows("""
            <table><thead><tr><th>Boat</th><th>Oars</th></tr></thead><tbody><tr><th>Tern</th><th>four</th></tr></tbody>
            <tfoot><tr><th>All</th><th>4</th></tr></tfoot></table>
            """),
            ["Boat, Oars", "Boat: Tern, Oars: four", "Boat: All, Oars: 4"]
        )
    }

    // MARK: - Which Cells Follow a Name

    /// A cell without words says nothing, and a hidden one is none at all.
    func testCellsWithoutWords() throws {
        XCTAssertEqual(
            try rows("""
            <table><tr><th>Boat</th><th hidden>Key</th><th>Oars</th><th>Sails</th></tr>
            <tr><td></td><td hidden>x</td><td>4</td><td>&nbsp;</td></tr></table>
            """),
            ["Boat, Oars, Sails", "Oars: 4"]
        )
    }

    /// A cell of blocks stands apart from its row, without a name. A table in
    /// one has names of its own, and the outer table's go on after it.
    func testCellsThatStandApart() throws {
        XCTAssertEqual(
            try rows("<table><tr><th>Boat</th><th>Crew</th><th>Oars</th></tr>"
                + "<tr><td>Tern</td><td><ul><li>Ada</li><li>Ben</li></ul></td><td>4</td></tr></table>"),
            ["Boat, Crew, Oars", "Boat: Tern", "Ada", "Ben", "Oars: 4"]
        )
        XCTAssertEqual(
            try rows("<table><tr><th>Boat</th><th>Crew</th><th>Oars</th></tr><tr><td>Tern</td>"
                + "<td><table><tr><th>Name</th><th>Born</th></tr><tr><td>Ada</td><td>1851</td></tr></table></td><td>4</td></tr></table>"),
            ["Boat, Crew, Oars", "Boat: Tern", "Name, Born", "Name: Ada, Born: 1851", "Oars: 4"]
        )
    }

    /// A page that begins in a cell begins at its name, and its number is no
    /// part of a name.
    func testPagesInCells() throws {
        let page = { (number: Int) in "<span epub:type='pagebreak' id='p\(number)' title='\(number)'>\(number)</span>" }
        let read = try read("<table><tr><th>\(page(3))Boat</th><th>Oars</th></tr><tr><td>Tern</td><td>\(page(4))4</td></tr></table>").chapter
        XCTAssertEqual(read.text, "Boat, Oars\n\nBoat: Tern, Oars: 4")
        XCTAssertEqual(read.pages.map(\.characterOffset), [0, (read.text as NSString).range(of: "Oars: ").location])
    }

    /// A picture without a description above its caption reads as nothing, and
    /// the name goes right before the caption, in the row's first cell too.
    func testANameFollowsAPictureAboveItsCaption() throws {
        let cell = "<td><p><img src='a.png'/></p><p>A tern</p></td>"
        for (table, last) in [
            ("<tr><th>Photo</th><th>Oars</th></tr><tr>\(cell)<td>4</td></tr>", "Photo: A tern, Oars: 4"),
            ("<tr><th>Oars</th><th>Photo</th></tr><tr><td>4</td>\(cell)</tr>", "Oars: 4, Photo: A tern"),
        ] {
            let read = try read("<table>\(table)</table>")
            XCTAssertTrue(read.chapter.text.contains(last), read.chapter.text)
            XCTAssertTrue(read.markdown.contains("](a.png)"), read.markdown)
            XCTAssertEqual(ColumnNameMark.removed(from: read.markdown).components(separatedBy: "Photo\\: ").joined()
                .components(separatedBy: "Oars\\: ").joined().replacingOccurrences(of: ContentMarkdown.TableLines.markedNames.text, with: ""),
                try self.read("<table>\(table)</table>", .commas).markdown
                    .replacingOccurrences(of: ContentMarkdown.TableLines.commas.text, with: ""))
        }
    }

    /// Names whose room in the text is spent are not said, and their table
    /// reads as with commas.
    func testNamesTakeNoMoreRoomThanADocument() throws {
        let table = "<table><tr><th>Boat</th><th>Oars</th></tr><tr><td>Tern</td><td>4</td></tr></table>"
        // Two names of six bytes, each with its mark: room for one table.
        let room = Int64(2 * ("Boat: ".utf8.count + ColumnNameMark.usualLength))
        try DocumentByteLimit.$current.withValue(room) {
            XCTAssertEqual(try rows(table + table), ["Boat, Oars", "Boat: Tern, Oars: 4", "Boat, Oars", "Tern, 4"])
        }
    }
}
