import XCTest
@testable import TextMouthParsers

/// What is said before the cells of a document's table (FR25). Word's files
/// of three ages, OpenDocument text and slides, PowerPoint, Pages, Keynote,
/// rich text, DTBook, FictionBook, and Markdown each declare a table's header
/// in a way of their own, and all of them read alike.
final class DocumentTableNamesTests: XCTestCase {
    private typealias Table = TableDocument.Table
    private typealias Cell = TableDocument.Cell

    // MARK: - Reading a Document as the Import Does

    /// The document at `file` as a book of it reads, its tables read as `reading` says.
    private func read(_ file: URL, as kind: TableDocument, _ reading: TableReading) throws -> TableNamesReading {
        try TableNamesReading(reading, mayContainPipeTables: kind == .word || kind == .markdown, isMarkdownFile: kind == .markdown) {
            switch kind {
            case .word: try DOCXParser.extractMarkdown(from: file)
            case .markdown: try String(contentsOf: file, encoding: .utf8)
            case .dtbook: try DAISYParser.extractMarkdown(from: file)
            case .fictionBook: try FictionBookParser.prepareBook(url: file).chapters.map(\.markdown).joined(separator: "\n\n")
            case .powerPoint, .openSlides: try SlideBookReader.extractMarkdown(from: file)
            case .pages, .keynote: try IWorkDocumentReader.extract(from: file, format: kind.format).markdown
            case .wordXML, .oldWord, .openDocument, .richText: try DocumentHTMLReader.extractMarkdown(from: file, bookFormat: kind.format)
            }
        }
    }

    /// The paragraphs that the document at `file` reads as with its columns'
    /// names. The same words without the names must be what it reads as with
    /// commas, and its tables must be the same for an export.
    private func rows(
        _ file: URL, as kind: TableDocument, _ message: String = "", line: UInt = #line
    ) throws -> [String] {
        let message = "\(kind) \(message)"
        let (named, plain) = (try read(file, as: kind, .columnNames), try read(file, as: kind, .commas))
        XCTAssertEqual(named.textWithoutNames, plain.chapter.text, "\(message), without the names", line: line)
        XCTAssertEqual(named.pipeTableLines, plain.pipeTableLines, "\(message), in its tables", line: line)
        return named.rows
    }

    /// The same of a document of `kind` that holds `table`.
    private func rows(_ table: Table, in kind: TableDocument, line: UInt = #line) throws -> [String] {
        try rows(makeTableDocument([.table(table)], as: kind), as: kind, line: line)
    }

    // MARK: - In Every Kind of Document

    /// The declared header names the cells below it. An empty cell says nothing.
    func testADeclaredHeaderNamesTheCellsBelowIt() throws {
        for kind in TableDocument.allCases {
            XCTAssertEqual(
                try rows(Table(rows: [["Boat", "Oars"], ["Tern", "4"], ["", "6"]]), in: kind),
                ["Boat, Oars", "Boat: Tern, Oars: 4", kind.keepsEmptyCells ? ", Oars: 6" : "Oars: 6"], "\(kind)"
            )
        }
    }

    /// A table without a header reads as it did, to the byte, and so does one
    /// that is nothing but a header. Its book says that its tables have commas,
    /// where a book of its kind says so at all.
    func testATableWithoutAHeaderReadsAsItDid() throws {
        for kind in TableDocument.allCases where kind != .markdown {
            for headerRows in kind == .powerPoint ? [0] : [0, 3] {
                let file = try makeTableDocument([.table(Table(rows: [["Boat", "Oars"], ["Tern", "4"], ["", "6"]], headerRows: headerRows))], as: kind)
                let named = try read(file, as: kind, .columnNames)
                XCTAssertEqual(named.markdown, try read(file, as: kind, .commas).markdown, "\(kind), \(headerRows) header rows")
                XCTAssertEqual(ContentMarkdown.TableLines(of: named.markdown), kind.saysItHasCommas ? .commas : nil, "\(kind)")
                XCTAssertEqual(named.rows, ["Boat, Oars", "Tern, 4", kind.keepsEmptyCells ? ", 6" : "6"], "\(kind), \(headerRows) header rows")
            }
        }
    }

    /// A header cell over two columns names both, and a cell over both of them
    /// takes that name. One over the whole table has none.
    func testWideCellsInTheHeaderAndBelowIt() throws {
        let table = Table(rows: [
            [Cell("Boat and crew", width: 2), "Oars"], ["Tern", "Ada", "4"], [Cell("Gull", width: 2), "6"], [Cell("Both", width: 3)],
        ])
        for kind in TableDocument.withSpans {
            XCTAssertEqual(try rows(table, in: kind), [
                "Boat and crew, Oars", "Boat and crew: Tern, Boat and crew: Ada, Oars: 4", "Boat and crew: Gull, Oars: 6", "Both",
            ], "\(kind)")
        }
    }

    /// Two header rows are said from the top down, a wide cell over each of
    /// its columns, and a cell over several columns takes what they share.
    func testTwoHeaderRows() throws {
        let table = Table(rows: [
            ["Town", Cell("Ferries", width: 2)], ["", "1910", "1920"], ["Ely", "4", "5"], ["Wells", Cell("none", width: 2)], [Cell("Both", width: 3)],
        ], headerRows: 2)
        // PowerPoint can declare only one
        for kind in TableDocument.withSpans where kind != .powerPoint {
            XCTAssertEqual(try rows(table, in: kind), [
                "Town, Ferries", "1910, 1920", "Town: Ely, Ferries 1910: 4, Ferries 1920: 5", "Town: Wells, Ferries: none", "Both",
            ], "\(kind)")
        }
        // Their readers don't say how wide a cell is, so nothing tells its column
        for kind in [TableDocument.wordXML, .oldWord] {
            XCTAssertEqual(try rows(table, in: kind), ["Town, Ferries", "1910, 1920", "Ely, 4, 5", "Wells, none", "Both"], "\(kind)")
        }
    }

    /// A cell that reaches down into the next row keeps its column there, so
    /// that the row's other cells follow their own columns' names.
    func testACellThatReachesDownKeepsItsColumn() throws {
        let table = Table(rows: [["Boat", "Oars", "Sails"], [Cell("Tern", reachesDown: true), "4", "1"], [.covered, "6", "2"], ["Gull", "8", "3"]])
        for kind in TableDocument.withSpans {
            XCTAssertEqual(try rows(table, in: kind), [
                "Boat, Oars, Sails", "Boat: Tern, Oars: 4, Sails: 1", "Oars: 6, Sails: 2", "Boat: Gull, Oars: 8, Sails: 3",
            ], "\(kind)")
        }
    }

    /// Where one row parts the first of the header's columns and another row
    /// the second, each cell follows the name that it stands under.
    func testRowsThatPartDifferentColumns() throws {
        let table = Table(rows: [
            [Cell("Boat", width: 2), Cell("Oars", width: 2)], [Cell("Tern", width: 2), "4", "spare"],
            ["Gull", "red", Cell("6", width: 2)], ["Skua", Cell("sunk", width: 2), "2"],
        ])
        for kind in TableDocument.withSpans {
            XCTAssertEqual(try rows(table, in: kind), [
                "Boat, Oars", "Boat: Tern, Oars: 4, Oars: spare", "Boat: Gull, Boat: red, Oars: 6", "Boat: Skua, sunk, Oars: 2",
            ], "\(kind)")
        }
        // The rows of a header may part them differently too
        let parted = Table(rows: [["Boat", Cell("Crew", width: 2)], [Cell("Name", width: 2), "Age"], ["Tern", "Ada", "36"]], headerRows: 2)
        for kind in TableDocument.withSpans where kind != .powerPoint {
            XCTAssertEqual(try rows(parted, in: kind), ["Boat, Crew", "Name, Age", "Boat Name: Tern, Crew Name: Ada, Crew Age: 36"], "\(kind)")
        }
    }

    /// Where the header's other cells reach down beside it, the one cell of its
    /// second row goes on with the first column's name, also in the documents
    /// whose readers take a cell reached from above for an empty one. A title
    /// typed above the header is no part of the name.
    func testOneCellInARowOfTheHeader() throws {
        let tall = Table(rows: [
            ["Boat", Cell("Oars", reachesDown: true), Cell("Sails", reachesDown: true)], ["(home port)", .covered, .covered], ["Tern", "4", "1"],
        ], headerRows: 2)
        let titled = Table(rows: [["Boats of 1910", "", ""], ["Boat", "Oars", "Sails"], ["Tern", "4", "1"]], headerRows: 2)
        for kind in TableDocument.withSpans where kind != .powerPoint {
            XCTAssertEqual(try rows(tall, in: kind), ["Boat, Oars, Sails", "(home port)", "Boat (home port): Tern, Oars: 4, Sails: 1"], "\(kind)")
            XCTAssertEqual(try rows(titled, in: kind), ["Boats of 1910", "Boat, Oars, Sails", "Boat: Tern, Oars: 4, Sails: 1"], "\(kind)")
        }
    }

    /// A border moved in one row makes a column more in the grid of a Word
    /// table, and the row's cells still follow the headings they stand under.
    func testABorderMovedInOneRow() throws {
        let table = Table(rows: [
            ["Boat", Cell("Oars", width: 2), "Sails"], [Cell("Tern", width: 2), "4", "1"], [Cell("Both", width: 3), "2"],
        ])
        for kind in [TableDocument.word, .richText] {
            XCTAssertEqual(try rows(table, in: kind), ["Boat, Oars, Sails", "Boat: Tern, Oars: 4, Sails: 1", "Both, Sails: 2"], "\(kind)")
        }
    }

    /// Pages and Keynote say how many rows are the header, and their reader
    /// doesn't say which cells are merged. So a header's row with words in only
    /// one cell is a title beside a fuller one, and a merged cell names its
    /// first column alone.
    func testAHeaderOfAPagesOrKeynoteTable() throws {
        for kind in [TableDocument.pages, .keynote] {
            XCTAssertEqual(
                try rows(Table(rows: [["Boats of 1910", "", ""], ["Boat", "Crew", "Oars"], ["Tern", "", "4"]], headerRows: 2), in: kind),
                ["Boats of 1910", "Boat, Crew, Oars", "Boat: Tern, , Oars: 4"], "\(kind)"
            )
            XCTAssertEqual(
                try rows(Table(rows: [["Town", "Ferries", ""], ["", "1910", "1920"], ["Ely", "4", "5"]], headerRows: 2), in: kind),
                ["Town, Ferries", ", 1910, 1920", "Town: Ely, Ferries 1910: 4, 1920: 5"], "\(kind)"
            )
            // Eight rows can be a header, and nine are too many to listen to
            let deep = (0...9).map { row in [Cell("a\(row)"), Cell("b\(row)")] }
            XCTAssertEqual(
                try rows(Table(rows: deep, headerRows: 8), in: kind).dropFirst(8).first,
                "a0 a1 a2 a3 a4 a5 a6 a7: a8, b0 b1 b2 b3 b4 b5 b6 b7: b8", "\(kind)"
            )
            XCTAssertEqual(try rows(Table(rows: deep, headerRows: 9), in: kind).last, "a9, b9", "\(kind)")
        }
    }

    /// An OpenDocument slide's table may say that it has a header by the look
    /// of its first row alone, as Impress gives every new table one.
    func testTheLookOfTheFirstRowInAnOpenDocumentDeck() throws {
        let table = TableDocument.openMarkup([.table(Table(rows: [["Boat", "Oars"], ["Tern", "4"]], headerRows: 0))])
        for (look, last) in [("true", "Boat: Tern, Oars: 4"), ("false", "Tern, 4")] {
            let styled = table.replacingOccurrences(of: "<table:table>", with: "<table:table table:use-first-row-styles=\"\(look)\">")
            let deck = try makeODPPackage(content: odpContentXML(odpPage("<draw:frame>\(styled)</draw:frame>")))
            XCTAssertEqual(try rows(deck, as: .openSlides, look), ["Boat, Oars", last])
        }
    }

    /// A DTBook groups its rows as HTML does: a `thead` names the columns,
    /// whatever its cells are, and a `tfoot` before the other rows is no header.
    func testTheHeadAndTheFootOfADTBookTable() throws {
        let rows = "<thead><tr><td>Boat</td><td>Oars</td></tr></thead><tfoot><tr><th>All</th><th>10</th></tr></tfoot>"
            + "<tbody><tr><td>Tern</td><td>4</td></tr></tbody>"
        let book = "<dtbook><book><bodymatter><level1><table>\(rows)</table></level1></bodymatter></book></dtbook>"
        for (reading, expected) in [
            (TableReading.columnNames, ["Boat, Oars", "Boat: All, Oars: 10", "Boat: Tern, Oars: 4"]), (.commas, ["Boat, Oars", "All, 10", "Tern, 4"]),
        ] {
            let read = try TableNamesReading(reading) { try DTBookToMarkdownConverter(data: Data(book.utf8), file: "boats.xml").convert().markdown }
            XCTAssertEqual(read.rows, expected)
        }
    }

    /// The number of a note in a DTBook's header cell is no part of the name.
    func testTheNumberOfANoteInADTBookTable() throws {
        let year = Cell("Year<noteref idref=\"#n1\">1</noteref>")
        XCTAssertEqual(
            try rows(Table(rows: [["Boat", year], ["Tern", "1910<noteref idref=\"#n2\">2</noteref>"]]), in: .dtbook),
            ["Boat, Year1", "Boat: Tern, Year: 19102"]
        )
    }

    /// A table in a cell has a header of its own, and the names of the table
    /// around it go on after it.
    func testATableInACellHasItsOwnNames() throws {
        let crew = Cell("", tables: [Table(rows: [["Name", "Born"], ["Ada", "1851"]])])
        for kind in [TableDocument.word, .openDocument, .richText, .dtbook] {
            XCTAssertEqual(
                try rows(Table(rows: [["Boat", "Crew", "Oars"], ["Tern", crew, "4"], ["Gull", "Ben", "6"]]), in: kind),
                ["Boat, Crew, Oars", "Boat: Tern", "Name, Born", "Name: Ada, Born: 1851", "Oars: 4", "Boat: Gull, Crew: Ben, Oars: 6"], "\(kind)"
            )
        }
    }

    // MARK: - Word's Header Row

    /// Word ticks Header Row in every new table, which may well have no
    /// header. So the tick counts only where the reader of the page sees one:
    /// in the table style's look for the first row, or in bold words there alone.
    func testATickedHeaderRowCountsWhereItShows() throws {
        let styles = """
            <w:styles \(Self.docxNamespaces)><w:style w:type="table" w:styleId="Grid"/>\
            <w:style w:type="table" w:styleId="Ruled"><w:tblStylePr w:type="firstRow"/></w:style>\
            <w:style w:type="table" w:styleId="Based"><w:basedOn w:val="Ruled"/></w:style>\
            <w:style w:type="table" w:styleId="Banded"><w:tblStylePr w:type="lastRow"/></w:style></w:styles>
            """
        let boats: [[Cell]] = [["Boat", "Oars"], ["Tern", "4"]]
        /// What `rows` read as in a table of `style` with `look`, the words in `bold` being bold.
        func read(_ rows: [[Cell]], _ style: String, _ look: String, bold: [String] = [], line: UInt = #line) throws -> [String] {
            var table = TableDocument.wordMarkup(
                Table(rows: rows, headerRows: 0), properties: "<w:tblStyle w:val=\"\(style)\"/><w:tblLook \(look)/>"
            )
            for words in bold { table = table.replacingOccurrences(of: "<w:r><w:t>\(words)<", with: "<w:r><w:rPr><w:b/></w:rPr><w:t>\(words)<") }
            return try self.rows(makeDOCXPackage(document: docxDocumentXML(table), styles: styles), as: .word, "\(style), \(look)", line: line)
        }
        let ticked = "w:val=\"04A0\" w:firstRow=\"1\"", unticked = "w:val=\"0480\" w:firstRow=\"0\""
        let named = ["Boat, Oars", "Boat: Tern, Oars: 4"], plain = ["Boat, Oars", "Tern, 4"]
        XCTAssertEqual(try read(boats, "Ruled", ticked), named)
        XCTAssertEqual(try read(boats, "Based", ticked), named)
        XCTAssertEqual(try read(boats, "Grid", ticked, bold: ["Boat", "Oars"]), named)
        // Word 2007 has the tick as a bit of a number alone
        XCTAssertEqual(try read(boats, "Ruled", "w:val=\"04A0\""), named)

        XCTAssertEqual(try read(boats, "Ruled", unticked), plain)
        XCTAssertEqual(try read(boats, "Ruled", "w:val=\"0480\""), plain)
        XCTAssertEqual(try read(boats, "Grid", unticked, bold: ["Boat", "Oars"]), plain)
        for style in ["Grid", "Banded", "Unknown"] { XCTAssertEqual(try read(boats, style, ticked), plain, style) }
        // A form, whose first column is bold, and a table all in bold
        let form: [[Cell]] = [["Name", "Ada"], ["Date", "12 May"]]
        XCTAssertEqual(try read(form, "Grid", ticked, bold: ["Name", "Date"]), ["Name, Ada", "Date, 12 May"])
        XCTAssertEqual(try read(form, "Grid", ticked, bold: ["Name", "Ada", "Date", "12 May"]), ["Name, Ada", "Date, 12 May"])
    }

    /// A row that says it repeats counts only with every row before it, and
    /// not when it says that it doesn't.
    func testOnlyTheFirstRowsOfAWordTableRepeat() throws {
        let table = TableDocument.wordMarkup(Table(rows: [["Boat", "Oars"], ["Tern", "4"], ["Gull", "6"]], headerRows: 0))
        let ends = table.components(separatedBy: "<w:tr>")
        /// The rows read with `properties` in the row numbered `row`, from 1.
        func read(_ properties: String, in row: Int) throws -> [String] {
            var parts = ends
            parts[row] = "<w:trPr>\(properties)</w:trPr>" + parts[row]
            return try rows(makeDOCXPackage(document: docxDocumentXML(parts.joined(separator: "<w:tr>"))), as: .word, properties)
        }
        XCTAssertEqual(try read("<w:tblHeader/>", in: 1), ["Boat, Oars", "Boat: Tern, Oars: 4", "Boat: Gull, Oars: 6"])
        XCTAssertEqual(try read("<w:tblHeader/>", in: 2), ["Boat, Oars", "Tern, 4", "Gull, 6"])
        XCTAssertEqual(try read("<w:tblHeader w:val=\"0\"/>", in: 1), ["Boat, Oars", "Tern, 4", "Gull, 6"])
    }

    // MARK: - Places in a Cell

    /// A page that begins in a cell of a Word table is written after the table
    /// (PG07), and stays there when the cells have names: in a Markdown table,
    /// and in one whose rows are paragraphs, since another table is in it.
    func testAPageInAWordTableBeginsAfterIt() throws {
        let inner = Cell("", tables: [Table(rows: [["Jib", "Red"]], headerRows: 0)])
        for rows in [[["Boat", "Oars"], ["Tern", "4"]], [["Boat", "Oars"], ["Tern", "4"], ["Gull", inner]]] as [[[Cell]]] {
            let table = TableDocument.wordMarkup(Table(rows: rows)).replacingOccurrences(of: "<w:r><w:t>4<", with: "<w:r><w:br w:type=\"page\"/><w:t>4<")
            let file = try makeDOCXPackage(document: docxDocumentXML(table + docxParagraph(docxRun("Tickets are sold on board."))))
            for reading in [TableReading.commas, .columnNames] {
                let read = try read(file, as: .word, reading).chapter
                XCTAssertEqual(read.columnNames.isEmpty, reading == .commas, read.text)
                XCTAssertEqual(read.pages.map(\.characterOffset), [0, (read.text as NSString).range(of: "Tickets").location], read.text)
            }
        }
    }

    /// A page that begins at a cell's words begins at the cell's name.
    func testAPageInACellBeginsAtItsName() throws {
        let dtbook = TableDocument.dtbook([.table(Table(rows: [["Boat", "Oars"], ["Tern", "4"]]))])
            .replacingOccurrences(of: ">4<", with: "><pagenum id=\"p7\">7</pagenum>4<")
        let read = try TableNamesReading(.columnNames) {
            try DTBookToMarkdownConverter(data: Data(dtbook.utf8), file: "boats.xml").convert().markdown
        }.chapter
        XCTAssertEqual(read.text, "Boat, Oars\n\nBoat: Tern, Oars: 4")
        XCTAssertEqual(read.pages.map(\.characterOffset), [(read.text as NSString).range(of: "Oars: 4").location])
    }
}
