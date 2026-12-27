import XCTest
@testable import TextMouthParsers

/// What is said before the cells of a document's table (FR25). Word's files
/// of three ages, OpenDocument text, rich text, and Markdown each declare a
/// table's header in a way of their own, and all of them read alike.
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
            default: try DocumentHTMLReader.extractMarkdown(from: file, bookFormat: kind.format)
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
                ["Boat, Oars", "Boat: Tern, Oars: 4", "Oars: 6"], "\(kind)"
            )
        }
    }

    /// A table without a header reads as it did, to the byte, and so does one
    /// that is nothing but a header. Its book says that its tables have commas.
    func testATableWithoutAHeaderReadsAsItDid() throws {
        for kind in TableDocument.allCases where kind != .markdown {
            for headerRows in [0, 3] {
                let file = try makeTableDocument([.table(Table(rows: [["Boat", "Oars"], ["Tern", "4"], ["", "6"]], headerRows: headerRows))], as: kind)
                let named = try read(file, as: kind, .columnNames)
                XCTAssertEqual(named.markdown, try read(file, as: kind, .commas).markdown, "\(kind), \(headerRows) header rows")
                XCTAssertEqual(named.chapter.text, "Boat, Oars\n\nTern, 4\n\n6", "\(kind), \(headerRows) header rows")
            }
        }
    }

    /// Two header rows are said from the top down, a wide cell over each of
    /// its columns, and a cell over several columns takes what they share.
    func testWideCellsInTheHeaderAndBelowIt() throws {
        let table = Table(rows: [
            ["Town", Cell("Ferries", width: 2)], ["", "1910", "1920"], ["Ely", "4", "5"], ["Wells", Cell("none", width: 2)], [Cell("Both", width: 3)],
        ], headerRows: 2)
        for kind in [TableDocument.word, .openDocument, .richText] {
            XCTAssertEqual(try rows(table, in: kind), [
                "Town, Ferries", "1910, 1920", "Town: Ely, Ferries 1910: 4, Ferries 1920: 5", "Town: Wells, Ferries: none", "Both",
            ], "\(kind)")
        }
        // Their readers don't say how wide a cell is, so nothing tells its column
        for kind in [TableDocument.wordXML, .oldWord] {
            XCTAssertEqual(try rows(table, in: kind), ["Town, Ferries", "1910, 1920", "Ely, 4, 5", "Wells, none", "Both"], "\(kind)")
        }
    }

    /// A table in a cell has a header of its own, and the names of the table
    /// around it go on after it.
    func testATableInACellHasItsOwnNames() throws {
        let crew = Cell("", tables: [Table(rows: [["Name", "Born"], ["Ada", "1851"]])])
        for kind in [TableDocument.word, .openDocument, .richText] {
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

    /// A page that begins at a cell's words begins at its name, in a table
    /// and in one whose rows are paragraphs, since another table is in it.
    func testAPageInACellBeginsAtItsName() throws {
        let inner = Cell("", tables: [Table(rows: [["Jib", "Red"]], headerRows: 0)])
        for (rows, last) in [([["Boat", "Oars"], ["Tern", "4"]], "Oars: 4"), ([["Boat", "Oars"], ["Tern", "4"], ["Gull", inner]], "Oars: 4")] as [([[Cell]], String)] {
            let table = TableDocument.wordMarkup(Table(rows: rows)).replacingOccurrences(of: "<w:r><w:t>4<", with: "<w:r><w:br w:type=\"page\"/><w:t>4<")
            let read = try TableNamesReading(.columnNames, mayContainPipeTables: true) {
                try DOCXParser.extractMarkdown(from: self.makeDOCXPackage(document: self.docxDocumentXML(table)), includesPages: true)
            }.chapter
            let text = read.text as NSString
            XCTAssertEqual(read.pages.map(\.characterOffset).last, text.range(of: last).location, read.text)
        }
    }
}
