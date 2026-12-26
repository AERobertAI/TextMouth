import XCTest
@testable import TextMouthParsers

/// The reader of comma-separated and tab-separated values (FMT15): finding
/// the delimiter, quoted fields, line endings, and the row limit.
final class DelimitedTextReaderTests: XCTestCase {

    // MARK: - Rows

    /// A row is a paragraph of its cells joined by ", ", the header first,
    /// with no heading: the file is one table.
    func testRowsAreParagraphsWithTheHeaderFirst() throws {
        XCTAssertEqual(
            try delimitedLines("Title,Author,Year\nThe Salt Ledger,Ruairi Okonkwo-Lund,2021\n"),
            ["Title, Author, Year", "The Salt Ledger, Ruairi Okonkwo-Lund, 2021"]
        )
    }

    /// A quoted field holds the delimiter, line breaks, and doubled quotes;
    /// an empty field keeps its place, and the last row needs no line break.
    func testQuotedFields() throws {
        let text = """
            Title,Author,Year,Notes
            "Ferries, Tides and Timetables",Odile Banerjee,2019,Plain note
            The Salt Ledger,Ruairi Okonkwo-Lund,2021,"Two lines:
            the second is here"
            Café Encyclopædia,Íñigo Sørensen,,"She said ""stop"" twice"
            """
        XCTAssertEqual(try delimitedLines(text), [
            "Title, Author, Year, Notes",
            "Ferries, Tides and Timetables, Odile Banerjee, 2019, Plain note",
            "The Salt Ledger, Ruairi Okonkwo-Lund, 2021, Two lines: the second is here",
            "Café Encyclopædia, Íñigo Sørensen, , She said \"stop\" twice",
        ])
    }

    /// What real files do outside the rule: a quote inside an unquoted
    /// field is a character, text after a closing quote stays in its field,
    /// a quote that never closes ends with the file, and empty quotes are an
    /// empty field.
    func testQuotesOutsideTheRule() throws {
        var fields: [[String]] = []
        try DelimitedTextReader.forEachRecord(
            in: "5\" nails,\"a\"b,\"\",\"x\"\"\"\nlast,\"never closed\nstill the field", delimiter: ","
        ) { record in
            fields.append(record)
            return true
        }
        XCTAssertEqual(fields, [["5\" nails", "ab", "", "x\""], ["last", "never closed\nstill the field"]])
    }

    /// Blank lines write nothing, and a file of blank lines is no text.
    func testBlankLinesWriteNothing() throws {
        XCTAssertEqual(try delimitedLines("a,b\n\n\n,,\nc,d\n\n"), ["a, b", "c, d"])
        XCTAssertEqual(try DelimitedTextReader.markdown(text: "\n\n , \n", fileExtension: "csv"), "")
        XCTAssertEqual(try DelimitedTextReader.markdown(text: "", fileExtension: "csv"), "")
    }

    /// A combining mark right after a quote does not hide the quote.
    func testACombiningMarkAfterAQuoteIsStillAfterAQuote() throws {
        XCTAssertEqual(try delimitedLines("a,\"b\"\u{301},c\nd,e,f\n"), ["a, b\u{301}, c", "d, e, f"])
    }

    // MARK: - The delimiter

    /// The delimiter is the candidate that cuts the first records alike.
    func testTheDelimiterIsFoundInTheFirstRecords() {
        let cases: [(text: String, fileExtension: String, expected: Character)] = [
            ("a,b,c\n1,2,3\n", "csv", ","),
            ("a;b;c\n1,5;2,5;3,5\n", "csv", ";"),
            ("a\tb\tc\n1\t2\t3\n", "csv", "\t"),
            ("a|b|c\n1|2|3\n", "csv", "|"),
            ("a\tb\tc\n1, one\t2\t3\n", "tsv", "\t"),
            ("Name;Notes\n\"Rope; hemp\";\"a, b, c\"\n", "csv", ";"),
            ("one column\nonly\n", "csv", ","),
            ("one column\nonly\n", "tsv", "\t"),
            ("one column\nonly\n", "TSV", "\t"),
            ("", "csv", ","),
            // A tie goes to the delimiter the name suggests, then to the comma.
            ("a,b\tc\n", "tsv", "\t"),
            ("a,b\tc\n", "csv", ","),
            ("a;b|c\n", "csv", ";"),
            // The delimiter is the one most records agree on, not the one a
            // single line happens to hold more of.
            ("id;note\n1;a, b, c, d\n2;plain\n3;x\n", "csv", ";"),
        ]
        for row in cases {
            XCTAssertEqual(
                DelimitedTextReader.delimiter(of: row.text, fileExtension: row.fileExtension), row.expected,
                "the delimiter of \(row.text.debugDescription) named .\(row.fileExtension)"
            )
        }
    }

    /// Each delimiter reads its table.
    func testEachDelimiterReadsItsTable() throws {
        XCTAssertEqual(try delimitedLines("Artikel;Preis\nTau;12,50\n"), ["Artikel, Preis", "Tau, 12,50"])
        XCTAssertEqual(try delimitedLines("Title\tYear\nThe Salt Ledger\t2021\n", fileExtension: "tsv"), ["Title, Year", "The Salt Ledger, 2021"])
        XCTAssertEqual(try delimitedLines("Shelf|Title\nA1|Ferries, Tides\n"), ["Shelf, Title", "A1, Ferries, Tides"])
    }

    /// Excel's "sep=" line names the delimiter and is not read aloud.
    func testASepLineNamesTheDelimiter() throws {
        XCTAssertEqual(try delimitedLines("sep=|\nShelf|Title, long\nA1|x\n"), ["Shelf, Title, long", "A1, x"])
        XCTAssertEqual(try delimitedLines("SEP=;\na;b\n"), ["a, b"])
        XCTAssertEqual(try delimitedLines("sep=,"), [])
        // A line that only begins like one is a row.
        XCTAssertEqual(try delimitedLines("sep=;x\na;b\n"), ["sep=, x", "a, b"])
    }

    /// The track list gets cells before the book joins them with commas.
    /// Spaces in a path, an empty column and punctuation in a title survive.
    func testSeparateCellsKeepTheirBoundariesAndFileNames() throws {
        var rows: [[String]] = []
        let writer = SheetBookWriter { sheet, cells in
            XCTAssertEqual(sheet, 1)
            rows.append(cells)
        }
        try DelimitedTextReader.write(
            text: "sep=;\nFile;Order;Title\n\nPart  2.wav;;\"Two, three; four\"\n", fileExtension: "csv", into: writer
        )
        XCTAssertEqual(rows, [["File", "Order", "Title"], ["Part  2.wav", "", "Two, three; four"]])
        XCTAssertFalse(writer.cutShort)
        XCTAssertEqual(try writer.finish(), "")
    }

    /// A cut sheet is never mistaken for a complete track list. The
    /// reader's byte limit still holds across sheets with separate cells.
    func testSeparateCellsReportCutsAndKeepTheByteLimit() throws {
        var limits = SheetLimits()
        limits.rowsPerSheet = 1
        var sheets: [Int] = []
        let writer = SheetBookWriter(limits: limits, byteLimit: 5) { sheet, _ in sheets.append(sheet) }
        writer.beginSheet(named: "First")
        try writer.addRow(["a"])
        try writer.addRow(["b"])
        writer.beginSheet(named: "Second")
        XCTAssertTrue(writer.cutShort)
        try writer.addRow(["c"])
        writer.beginSheet(named: "Third")
        XCTAssertThrowsError(try writer.addRow(["d"])) { error in
            XCTAssertTrue(error is DocumentTooLargeError)
        }
        XCTAssertEqual(sheets, [1, 2])
    }

    /// A worksheet may repeat a space-only stored value many times.
    /// At the row limit a list must stop before expanding even one copy.
    func testSeparateCellsStopAtARepeatedBlankValueAfterTheLimit() throws {
        var limits = SheetLimits()
        limits.rowsPerSheet = 1
        let writer = SheetBookWriter(limits: limits, byteLimit: 2) { _, cells in
            XCTAssertEqual(cells, ["a"])
        }
        writer.beginSheet(named: nil)
        try writer.addRow(["a"])
        // The next row would cost more than the entire allowance. A
        // workbook reader asks whether to repeat it after this first call.
        try writer.addRow(index: 1, cells: [(0, "   ")])
        XCTAssertFalse(writer.wantsMoreRows)
        writer.endSheet()
        XCTAssertTrue(writer.cutShort)
    }

    // MARK: - Limits

    /// A file of more rows than the limit ends with the notice, and the
    /// reading stops there.
    func testAFilePastTheRowLimitEndsWithTheNotice() throws {
        var limits = SheetLimits()
        limits.rowsPerSheet = 2
        limits.columnsPerRow = 2
        limits.charactersPerCell = 4
        let lines = try SheetLimits.$current.withValue(limits) {
            try inEnglish { try delimitedLines("a,b,c\nabcdefgh,2,3\nx,y\nz,w\n") }
        }
        XCTAssertEqual(lines, ["a, b", "abcd, 2", "TextMouth read only the first 2 rows of this sheet."])
    }

    /// A hundred thousand rows are read to the limit without holding them.
    func testAHundredThousandRowsAreCutAtTheLimit() throws {
        var text = "id,name\n"
        for row in 1...100_000 { text += "\(row),Row \(row)\n" }
        let lines = try inEnglish { try delimitedLines(text) }
        XCTAssertEqual(lines.count, SheetLimits.standard.rowsPerSheet + 1)
        XCTAssertEqual(lines.first, "id, name")
        XCTAssertEqual(lines[SheetLimits.standard.rowsPerSheet - 1], "9999, Row 9999")
        XCTAssertEqual(lines.last, "TextMouth read only the first 10,000 rows of this sheet.")
    }

    // MARK: - As a book

    /// The direct reading and the cache read the same words.
    func testTheDirectReadingMatchesTheMarkdown() throws {
        let text = "Title,Year\nThe Salt Ledger,2021\n"
        let content = try DelimitedTextReader.parse(text: text, fileExtension: "csv", title: "books")
        XCTAssertEqual(content.title, "books")
        XCTAssertEqual(content.chapters.count, 1)
        XCTAssertEqual(
            content.chapters.first?.text.components(separatedBy: "\n").filter { !$0.isEmpty },
            ["Title, Year", "The Salt Ledger, 2021"]
        )
        XCTAssertEqual(content.chapters.first?.headings.count, 0, "a table has no headings")
    }

    /// The bytes are decoded as every text book's are: a byte-order mark,
    /// UTF-16, and CRLF line endings.
    func testBytesAreDecodedAsTextBooksAre() throws {
        let table = "Artikel;Menge\r\nLampenöl;3\r\n"
        let encodings: [(name: String, data: Data)] = [
            ("UTF-8 with a mark", Data([0xEF, 0xBB, 0xBF]) + Data(table.utf8)),
            ("UTF-16 little-endian with a mark", Data([0xFF, 0xFE]) + (table.data(using: .utf16LittleEndian) ?? Data())),
            ("UTF-16 big-endian with a mark", Data([0xFE, 0xFF]) + (table.data(using: .utf16BigEndian) ?? Data())),
            ("UTF-8 without a mark", Data(table.utf8)),
        ]
        for encoding in encodings {
            let decoded = try TextFileDecoder.decode(encoding.data, fileName: "stock.csv", format: .csv)
            XCTAssertEqual(
                try delimitedLines(decoded.text), ["Artikel, Menge", "Lampenöl, 3"], encoding.name
            )
        }
    }
}
