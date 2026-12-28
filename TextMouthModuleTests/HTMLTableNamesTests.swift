import SwiftSoup
import XCTest
@testable import TextMouthParsers

/// What is said before the cells of an HTML table (FR25): which of its rows
/// name the columns, and which of its cells follow a name.
final class HTMLTableNamesTests: XCTestCase {

    /// The HTML `body` as a book of it reads, its tables read as `reading` says.
    private func read(_ body: String, _ reading: TableReading = .columnNames) throws -> TableNamesReading {
        try TableNamesReading(reading) { try HTMLToMarkdownConverter.convert("<html><body>\(body)</body></html>") }
    }

    /// The paragraphs that `body` reads as with its columns' names. The same
    /// words without the names must be what it reads as with commas, and the
    /// direct reader, which has always put a space between two blocks where a
    /// book's text has an empty line, must say the same.
    private func rows(_ body: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        let read = try read(body)
        XCTAssertEqual(read.textWithoutNames, try self.read(body, .commas).chapter.text, "without the names", file: file, line: line)
        let direct = try TableExtraction.$current.withValue(TableExtraction(reading: .columnNames)) {
            try HTMLParser.parse(html: "<html><body>\(body)</body></html>")
        }
        XCTAssertEqual(
            direct.chapters.first?.text, read.chapter.text.replacingOccurrences(of: "\n\n", with: " "), "read directly", file: file, line: line)
        return read.rows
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

    /// Such a heading may stand in the first of a row's `th` cells, the others
    /// being empty, also right below the header.
    func testAHeadingInTheFirstOfARowsCells() throws {
        XCTAssertEqual(
            try rows("""
            <table><tr><th>Boat</th><th>Oars</th></tr><tr><th>North</th><th></th></tr><tr><td>Tern</td><td>4</td></tr>
            <tr><th>South</th><th></th></tr><tr><td>Gull</td><td>6</td></tr></table>
            """),
            ["Boat, Oars", "North", "Boat: Tern, Oars: 4", "South", "Boat: Gull, Oars: 6"]
        )
        // It names no column that the header leaves without a name either
        XCTAssertEqual(
            try rows("""
            <table><tr><td></td><th>2019</th><th>2020</th></tr><tr><th>Assets</th><th></th><th></th></tr><tr><td>Cash</td><td>1</td><td>2</td></tr>
            <tr><th>Loans</th><th></th><th></th></tr><tr><td>Bank</td><td>3</td><td>4</td></tr></table>
            """),
            ["2019, 2020", "Assets", "Cash, 2019: 1, 2020: 2", "Loans", "Bank, 2019: 3, 2020: 4"]
        )
        // One that a `thead` declares, or a cell of the header reaches into, is the header's
        XCTAssertEqual(
            try rows("""
            <table><thead><tr><th>Depth</th><th>Salt</th></tr><tr><th>(m)</th><th></th></tr></thead><tr><td>20</td><td>35</td></tr></table>
            """),
            ["Depth, Salt", "(m)", "Depth (m): 20, Salt: 35"]
        )
        XCTAssertEqual(
            try rows("""
            <table><tr><th>Route</th><th rowspan="2">Miles</th><th>Fare</th></tr><tr><th>by sea</th><th></th></tr>
            <tr><td>Ely</td><td>9</td><td>2</td></tr></table>
            """),
            ["Route, Miles, Fare", "by sea", "Route by sea: Ely, Miles: 9, Fare: 2"]
        )
    }

    /// The number of a note is no part of a name, by whatever a book tells it,
    /// nor is the letter that the notes of a table often have. The words of
    /// another link are, and so is a number that is no link.
    func testTheNumberOfANoteIsNoPartOfAName() throws {
        for (mark, name) in [
            ("<a epub:type='noteref' href='#n'>1</a>", "Oars"), ("<a role='doc-noteref' href='notes.html#n'>one</a>", "Oars"),
            ("<sup><a href='#n'>1</a></sup>", "Oars"), ("<a href='#n'><sup>*</sup></a>", "Oars"), ("<a href='notes.html#n'>[12]</a>", "Oars"),
            ("<sup><a href='#n'>a</a></sup>", "Oars"), ("<a href='#n'><sup>b</sup></a>", "Oars"), ("<sup><a href='#n'>[c]</a></sup>", "Oars"),
            ("<sup>2</sup>", "Oars2"), ("<a href='#n'>2</a>", "Oars2"), ("<sup><a href='#n'>nd</a></sup>", "Oarsnd"),
            ("<a href='https://example.org/'>[2]</a>", "Oars[2]"), (" <a href='#n'>(m)</a>", "Oars (m)"),
        ] {
            let last = try XCTUnwrap(rows("<table><tr><th>Boat</th><th>Oars\(mark)</th></tr><tr><td>Tern</td><td>4</td></tr></table>").last)
            XCTAssertEqual(last, "Boat: Tern, \(name): 4", mark)
        }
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
            XCTAssertTrue(read.markdown.contains("](<a.png>)"), read.markdown)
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

    // MARK: - A Talking Book That Points at Single Cells

    /// A package that holds one content file, whatever file is asked for.
    private struct OnePage: DAISYFileProvider {
        let html: String
        func listFiles() -> [String] { ["page.html"] }
        func readFile(at path: String) throws -> Data { Data(html.utf8) }
    }

    /// A table of a talking book, with an id on every part of it.
    private static let talkingTable = """
    <table id="table"><tr id="header"><th id="name">Name</th><th id="life">Life</th></tr>
    <tr id="row"><td id="ada"><span id="ada1">Ada</span></td>
    <td id="years"><span id="years1">Born 1851.</span> <span id="years2">Died 1912.</span></td></tr>
    <tr><td id="empty"></td><td id="list"><ul><li>Unknown</li></ul></td></tr></table>
    """

    /// The paragraphs of a DAISY 2.02 book whose SMIL files point at the parts
    /// `ids` of `talkingTable`, with its columns' names. Without the names they
    /// must be what the book reads as with the switch off.
    private func talkingRows(_ ids: [String], file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        func read(_ reading: TableReading) throws -> TableNamesReading {
            try TableNamesReading(reading) {
                try DAISYParser.extractDAISY202Fragments(
                    from: ids.map { "page.html#" + $0 }, provider: OnePage(html: "<html><body>\(Self.talkingTable)</body></html>"))
            }
        }
        let named = try read(.columnNames)
        XCTAssertEqual(named.textWithoutNames, try read(.commas).chapter.text, "without the names", file: file, line: line)
        return named.rows
    }

    /// A cell that is read on its own is a paragraph, which begins with its
    /// column's name. So does the first sentence of one that is read sentence
    /// by sentence. A header cell, a cell without words and one of blocks have
    /// none, and a row that is read as a whole stays as it is.
    func testCellsOfATalkingBookReadOneByOne() throws {
        XCTAssertEqual(
            try talkingRows(["name", "life", "ada", "years", "empty", "list"]),
            ["Name", "Life", "Name: Ada", "Life: Born 1851. Died 1912.", "Unknown"]
        )
        XCTAssertEqual(try talkingRows(["ada1", "years1", "years2"]), ["Name: Ada", "Life: Born 1851.", "Died 1912."])
        XCTAssertEqual(try talkingRows(["table"]), ["Name, Life", "Name: Ada, Life: Born 1851. Died 1912.", "Unknown"])
        XCTAssertEqual(try talkingRows(["header", "row"]), ["Name Life", "Ada Born 1851. Died 1912."])
    }

    /// Of a table that is read after one of its cells, the cells that are left
    /// say no names, since they no longer stand in their columns. A sentence
    /// that was read before leaves its cell in its place.
    func testWhatIsLeftOfATalkingBooksTable() throws {
        XCTAssertEqual(try talkingRows(["ada", "table"]), ["Name: Ada", "Name, Life", "Born 1851. Died 1912.", "Unknown"])
        XCTAssertEqual(
            try talkingRows(["years1", "table"]), ["Life: Born 1851.", "Name, Life", "Name: Ada, Life: Died 1912.", "Unknown"])
    }
}
