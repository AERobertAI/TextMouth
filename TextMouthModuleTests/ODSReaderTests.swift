import XCTest
@testable import TextMouthParsers

/// TextMouth's reader of OpenDocument spreadsheets (FMT36), one rule at a
/// time, from small spreadsheets built in code. The samples and the import
/// are in `SheetSampleImportTests`, and hostile files in
/// `SheetHostileReaderTests`.
final class ODSReaderTests: XCTestCase {

    // MARK: - Tables

    /// The table style selects just its own printed master. A package and
    /// a flat document read alike, including a saved date and page number.
    func testThePrintStyleOfAnOpenDocumentSheet() throws {
        let tables = odsTable("April", odsRow(odsCell("Ink")), "table:style-name=\"stock\"")
            + odsTable("May", odsRow(odsCell("Glue")), "table:style-name=\"stock\"")
            + odsTable("June", odsRow(odsCell("Paper")))
        let styles = """
            <style:style style:name="stock" style:family="table" style:master-page-name="Printed"/>
            """
        let masters = """
            <office:master-styles>
              <style:master-page style:name="Unused"><style:header><text:p>Private</text:p></style:header></style:master-page>
              <style:master-page style:name="Printed">
                <style:header>
                  <style:region-left><text:p>Stock</text:p></style:region-left>
                  <style:region-right><text:p><text:date>4 March</text:date></text:p></style:region-right>
                </style:header>
                <style:footer><text:p><text:page-number>12</text:page-number></text:p></style:footer>
              </style:master-page>
            </office:master-styles>
            """
        let package = try makeSheetPackage(named: "Stock.ods", parts: [
            "mimetype": Self.odsMediaType, "content.xml": odsContentXML(tables, styles: styles),
            "styles.xml": "<office:document-styles \(Self.odsNamespaces)>\(masters)</office:document-styles>",
        ])
        let flat = try makeSheetFile(named: "Stock.fods", Data("""
            <office:document \(Self.odsNamespaces) office:mimetype="\(Self.odsMediaType)">
              <office:automatic-styles>\(styles)</office:automatic-styles>\(masters)
              <office:body><office:spreadsheet>\(tables)</office:spreadsheet></office:body>
            </office:document>
            """.utf8))
        for url in [package, flat] {
            XCTAssertEqual(try sheetLines(of: url), ["# April", "Ink", "# May", "Glue", "# June", "Paper"])
            let lines = try MarginReading.$current.withValue(.headersAndFooters) { try sheetLines(of: url) }
            XCTAssertEqual(lines, ["# April", "Header: Stock, 4 March", "Page 12", "Ink", "# May", "Glue", "# June", "Paper"])
        }
    }

    /// Each table is a sheet under its name, in order, without the tables
    /// whose style hides them and the ones with no words.
    func testTablesInOrderWithoutHiddenAndEmptyOnes() throws {
        let styles = """
            <style:style style:name="shown" style:family="table"><style:table-properties table:display="true"/></style:style>\
            <style:style style:name="hidden" style:family="table"><style:table-properties table:display="false"/></style:style>\
            <style:style style:name="hidden" style:family="table-cell"><style:table-properties table:display="true"/></style:style>\
            <style:style style:name="cell" style:family="table-cell"><style:table-properties table:display="false"/></style:style>
            """
        let lines = try odsLines(
            odsTable("Stock &amp; more", odsRow(odsCell("Pens") + odsCell("12", type: "float", "office:value=\"12\"")), "table:style-name=\"shown\"")
                + odsTable("Hidden notes", odsRow(odsCell("secret")), "table:style-name=\"hidden\"")
                + odsTable("Empty", odsRow(odsCell()))
                + odsTable("Named like a cell style", odsRow(odsCell("read")), "table:style-name=\"cell\"")
                + odsTable("Last", odsRow(odsCell("Tea"))),
            styles: styles
        )
        XCTAssertEqual(lines, ["# Stock & more", "Pens, 12", "# Named like a cell style", "read", "# Last", "Tea"])
    }

    // MARK: - Values

    /// A date is read from its stored value, in words; a number, a
    /// percentage, a currency, and a time by the text the sheet
    /// shows, or by the stored value when the file gives no text, with every
    /// digit of a long number (FU16). A boolean is
    /// read by its value, not the word the file shows (FU13).
    func testValuesByTheirType() throws {
        let rows = odsRow(
            odsCell("05/03/24", type: "date", "office:date-value=\"2024-03-05\"")
                + odsCell("07/03/24 13:30", type: "date", "office:date-value=\"2024-03-07T13:30:00\"")
                + odsCell(type: "date", "office:date-value=\"1850-07-04\"")
                + odsCell("shown as typed", type: "date", "office:date-value=\"not a date\"")
        ) + odsRow(
            odsCell("1.234,50 €", type: "currency", "office:value=\"1234.5\" office:currency=\"EUR\"")
                + odsCell(type: "currency", "office:value=\"1234.5\" office:currency=\"EUR\"")
                + odsCell("12,5 %", type: "percentage", "office:value=\"0.125\"")
                + odsCell(type: "percentage", "office:value=\"0.125\"")
                + odsCell(type: "percentage", "office:value=\"0.5\"")
        ) + odsRow(
            odsCell("2.50", type: "float", "office:value=\"2.5\"")
                + odsCell(type: "float", "office:value=\"2.5\"")
                + odsCell(type: "float", "office:value=\"0.30000000000000004\"")
                + odsCell(type: "float", "office:value=\"junk\"")
                + odsCell(type: "float", "office:value=\"-18\"")
                + odsCell(type: "float", "office:value=\"1234567890123456789\"")
        ) + odsRow(
            odsCell("09:00", type: "time", "office:time-value=\"PT09H00M00S\"")
                + odsCell(type: "time", "office:time-value=\"PT26H15M30S\"")
                + odsCell(type: "time", "office:time-value=\"PT9H5M\"")
                + odsCell("WAHR", type: "boolean", "office:boolean-value=\"true\"")
                + odsCell(type: "boolean", "office:boolean-value=\"true\"")
                + odsCell(type: "boolean", "office:boolean-value=\"false\"")
        ) + odsRow(
            odsCell(type: "string", "office:string-value=\"only an attribute\"")
                + odsCell("#DIV/0!", type: "string")
                + odsCell("no type", type: nil)
        )
        let lines = try odsLines(odsTable("Values", rows))
        XCTAssertEqual(lines.count, 6, "\(lines)")
        guard lines.count == 6 else { return }
        XCTAssertEqual(lines[0], "# Values")
        // The words between a date and its time are the system's.
        XCTAssertTrue(lines[1].hasPrefix("March 5, 2024, March 7, 2024"), lines[1])
        XCTAssertTrue(lines[1].hasSuffix("1:30 PM, July 4, 1850, shown as typed"), lines[1])
        XCTAssertEqual(lines[2], "1.234,50 €, 1234.5 EUR, 12,5 %, 12.5%, 50%")
        XCTAssertEqual(lines[3], "2.50, 2.5, 0.3, , -18, 1234567890123456789")
        XCTAssertEqual(lines[4], "09:00, 26:15:30, 9:05, true, true, false")
        XCTAssertEqual(lines[5], "only an attribute, #DIV/0!, no type")
    }

    /// A boolean whose cell has a number format with words of its own is
    /// read by what the sheet shows, whether the cell, its row, or its column
    /// names the style (FU13). A format without words shows only TRUE, in the
    /// language of whoever saved the file.
    func testABooleansOwnFormatIsReadAsShown() throws {
        let styles = """
            <number:boolean-style style:name="N99"><number:boolean/></number:boolean-style>\
            <number:boolean-style style:name="N1"><number:text>Is it so? </number:text><number:boolean/></number:boolean-style>\
            <number:number-style style:name="N2"><number:text>No</number:text>\
            <style:map style:condition="value()=1" style:apply-style-name="N2P0"/></number:number-style>\
            <number:number-style style:name="N3"><style:map style:condition="value()=1" style:apply-style-name="N2P0"/></number:number-style>\
            <number:number-style style:name="N0"><number:number number:min-integer-digits="1"/></number:number-style>\
            <style:style style:name="plain" style:family="table-cell" style:data-style-name="N99"/>\
            <style:style style:name="asked" style:family="table-cell" style:data-style-name="N1"/>\
            <style:style style:name="yes" style:family="table-cell" style:data-style-name="N2"/>\
            <style:style style:name="chosen" style:family="table-cell" style:data-style-name="N3"/>\
            <style:style style:name="general" style:family="table-cell" style:data-style-name="N0"/>\
            <style:style style:name="bold" style:family="table-cell"/>
            """
        /// A true cell that shows `text`, in the cell style `style`.
        func cell(_ text: String?, _ style: String? = nil) -> String {
            odsCell(text, type: "boolean", "office:boolean-value=\"true\"" + (style.map { " table:style-name=\"\($0)\"" } ?? ""))
        }
        let columns = "<table:table-column table:number-columns-repeated=\"2\"/><table:table-column table:default-cell-style-name=\"yes\"/>"
        let rows = odsRow(cell("Is it so? TRUE", "asked") + cell("Yes", "yes") + cell("On", "chosen"))
            + odsRow(cell("WAHR", "plain") + cell("VRAI", "general") + cell("SANT", "bold"))
            + odsRow(cell("PRAVDA") + cell(nil, "yes") + cell("Yes"))
            + odsRow(cell("Yes") + cell("TOSI", "plain"), "table:default-cell-style-name=\"yes\"")
        XCTAssertEqual(
            try odsLines(odsTable("Answers", rows, columns: columns), styles: styles),
            ["# Answers", "Is it so? TRUE, Yes, On", "true, true, true", "true, true, Yes", "Yes, true"]
        )
    }

    /// A boolean whose value is neither true nor false is read by what the
    /// sheet shows, and as an empty cell when it shows nothing.
    func testABooleanWithAnotherValueIsReadAsShown() throws {
        let cells = ["1", "maybe", ""].map { odsCell("shown", type: "boolean", "office:boolean-value=\"\($0)\"") }
            + [odsCell("no value", type: "boolean"), odsCell(type: "boolean", "office:boolean-value=\"maybe\""), odsCell("end")]
        XCTAssertEqual(try odsLines(odsTable("Odd", odsRow(cells.joined()))), ["# Odd", "shown, shown, shown, no value, , end"])
    }

    /// A cell's paragraphs are joined, with its spaces, tabs, and line
    /// breaks as spaces; a comment, a drawing, and a phonetic guide are not
    /// the cell's words.
    func testACellsTextAndWhatIsNotItsText() throws {
        let cell = """
            <table:table-cell office:value-type="string">\
            <office:annotation><dc:creator>Odile</dc:creator><text:p>Ask the chandler</text:p></office:annotation>\
            <text:p>Rope,<text:s text:c="3"/>40<text:tab/>metres<text:line-break/>of <text:span>hemp</text:span>\
            <text:a>linked</text:a></text:p><text:p/><text:p>Second paragraph</text:p>\
            <draw:frame><draw:text-box><text:p>In a drawing</text:p></draw:text-box></draw:frame>\
            <text:p><text:ruby><text:ruby-base>漢字</text:ruby-base><text:ruby-text>kanji</text:ruby-text></text:ruby></text:p>\
            </table:table-cell>
            """
        XCTAssertEqual(
            try odsLines(odsTable("Text", odsRow(cell + odsCell("next")))),
            ["# Text", "Rope, 40 metres of hemplinked Second paragraph 漢字, next"]
        )
    }

    // MARK: - Repeats

    /// A repeated cell stands in each of its columns and a repeated row is
    /// read once for each row; empty repeats only move the count on.
    func testRepeatedCellsAndRows() throws {
        let rows = odsRow(odsCell("a") + odsCell("b", "table:number-columns-repeated=\"3\"") + odsCell(nil, "table:number-columns-repeated=\"2\"") + odsCell("g"))
            + odsRow(odsCell("twice"), "table:number-rows-repeated=\"2\"")
            + odsRow(odsCell(nil, "table:number-columns-repeated=\"1024\""), "table:number-rows-repeated=\"1000\"")
            + odsRow(odsCell(nil, "table:number-columns-repeated=\"3\"") + odsCell("after a gap"))
            + odsRow(odsCell("bad count", "table:number-columns-repeated=\"-4\""), "table:number-rows-repeated=\"zero\"")
        XCTAssertEqual(try odsLines(odsTable("Repeats", rows)), [
            "# Repeats", "a, b, b, b, , , g", "twice", "twice", ", , , after a gap", "bad count",
        ])
    }

    /// A blank run that claims a million rows of sixteen thousand columns
    /// costs nothing, and a repeat with words is cut at the row limit.
    func testAMillionRepeatedRowsAreCapped() throws {
        let blank = odsRow(odsCell(nil, "table:number-columns-repeated=\"16384\""), "table:number-rows-repeated=\"1048576\"")
        let wordy = odsRow(odsCell("again", "table:number-columns-repeated=\"3\""), "table:number-rows-repeated=\"1000000000\"")
        let wide = odsRow(odsCell("wide", "table:number-columns-repeated=\"1000000000\"") + odsCell("past the limit"))
        let (lines, elapsed) = try ThreadCPUClock.measure {
            try odsLines(
                odsTable("Blank", odsRow(odsCell("top")) + blank + odsRow(odsCell("bottom")))
                    + odsTable("Wordy", wordy + odsRow(odsCell("never reached")))
                    + odsTable("After", wide)
            )
        }
        XCTAssertLessThan(elapsed, 60, "the repeats are counted, not expanded")
        let limit = SheetLimits.standard.rowsPerSheet
        XCTAssertEqual(Array(lines.prefix(4)), ["# Blank", "top", "bottom", "# Wordy"])
        XCTAssertEqual(lines.count, 4 + limit + 3)
        guard lines.count == 4 + limit + 3 else { return }
        XCTAssertEqual(lines[4], "again, again, again")
        XCTAssertEqual(lines[4 + limit - 1], "again, again, again")
        // A repeated cell stops at the column limit, and the cell after it is past it.
        let wideRow = Array(repeating: "wide", count: SheetLimits.standard.columnsPerRow).joined(separator: ", ")
        XCTAssertEqual(Array(lines.suffix(3)), ["TextMouth read only the first 10,000 rows of this sheet.", "# After", wideRow])
    }

    /// A row that claims a thousand million repeats costs nothing either when its only words are in a hidden column: none of them
    /// ever reached the row limit, so the reader went round for a minute and a half.
    func testARepeatedRowOfHiddenWordsCostsNothing() throws {
        let hidden = odsRow(odsCell("unseen"), "table:number-rows-repeated=\"1000000000\"")
        let (lines, elapsed) = try ThreadCPUClock.measure {
            try odsLines(odsTable("Hidden", hidden + odsRow(odsCell("x") + odsCell("seen")), columns: "<table:table-column table:visibility=\"collapse\"/>"))
        }
        XCTAssertEqual(lines, ["# Hidden", "seen"])
        XCTAssertLessThan(elapsed, 20, "the hidden rows were counted one by one")
    }

    // MARK: - Hidden and merged

    /// Hidden and filtered rows and columns are not read, whether one or a
    /// repeated run, inside or outside a row group.
    func testHiddenRowsAndColumnsAreNotRead() throws {
        let columns = """
            <table:table-column/><table:table-column table:visibility="collapse" table:number-columns-repeated="2"/>\
            <table:table-column-group><table:table-column/><table:table-column table:visibility="filter"/></table:table-column-group>\
            <table:table-column table:number-columns-repeated="1019"/>
            """
        let rows = odsRow(odsCell("Item") + odsCell("Cost") + odsCell("Margin") + odsCell("Shelf") + odsCell("Code") + odsCell("Note"))
            + odsRow(odsCell("collapsed"), "table:visibility=\"collapse\"")
            + odsRow(odsCell("filtered"), "table:visibility=\"filter\" table:number-rows-repeated=\"3\"")
            + "<table:table-row-group><table:table-header-rows>"
            + odsRow(odsCell("Pens") + odsCell("s") + odsCell("s") + odsCell("B2") + odsCell("s") + odsCell("ok"), "table:visibility=\"visible\"")
            + "</table:table-header-rows>" + odsRow(odsCell("grouped and hidden"), "table:visibility=\"collapse\"") + "</table:table-row-group>"
        XCTAssertEqual(
            try odsLines(odsTable("Hidden", rows, columns: columns)),
            ["# Hidden", "Item, Shelf, Note", "Pens, B2, ok"]
        )
    }

    /// A visible child cannot undo a folded outline. The columns past it
    /// still line up with their cells, and the next group starts afresh.
    func testHiddenGroupsInAPackageAndAFlatSheet() throws {
        let columns = """
            <table:table-column/><table:table-column-group table:display="false">\
            <table:table-column-group table:display="true"><table:table-column table:number-columns-repeated="2"/>\
            </table:table-column-group><table:table-column/></table:table-column-group>\
            <table:table-column-group><table:table-column/></table:table-column-group>
            """
        let cells = odsCell("Canvas") + odsCell("private", #"table:number-columns-repeated="3""#) + odsCell("Metres")
        let rows = """
            <table:table-row-group table:display="true"><table:table-row-group table:display="false">\
            <table:table-row-group><table:table-header-rows>\(odsRow(odsCell("Heading")))\
            </table:table-header-rows></table:table-row-group>\
            \(odsRow(odsCell("Hidden"), #"table:number-rows-repeated="1000000000""#))</table:table-row-group>\
            \(odsRow(cells))</table:table-row-group>
            """
        let content = odsContentXML(odsTable("Cloth", rows, columns: columns) + odsTable("Stock", odsRow(odsCell("A") + odsCell("B"))))
        let flat = content.replacingOccurrences(of: "office:document-content", with: "office:document")
        let package = try makeODSPackage(content: content)
        let file = try makeSheetFile(named: "Stock.fods", Data(flat.utf8))
        for url in [package, file] {
            XCTAssertTrue(SpreadsheetReader.hasHiddenGroups(in: url))
            XCTAssertEqual(try sheetLines(of: url), ["# Cloth", "Canvas, Metres", "# Stock", "A, B"])
        }
    }

    /// A merged range's words are read once: the cells it covers are not
    /// read, though the file repeats the words in them, and they keep their
    /// columns.
    func testCoveredCellsAreNotRead() throws {
        let rows = odsRow(
            odsCell("Title", "table:number-columns-spanned=\"3\" table:number-rows-spanned=\"2\"")
                + "<table:covered-table-cell table:number-columns-repeated=\"2\"><text:p>Title</text:p></table:covered-table-cell>"
                + odsCell("Beside")
        ) + odsRow("<table:covered-table-cell table:number-columns-repeated=\"3\"/>" + odsCell("Below"))
        XCTAssertEqual(try odsLines(odsTable("Merged", rows)), ["# Merged", "Title, , , Beside", ", , , Below"])
    }

    /// A table inside a cell is not read as a sheet, nor are its rows read
    /// as the sheet's.
    func testATableInsideACellIsNotRead() throws {
        let inner = odsTable("Inner", odsRow(odsCell("inside")))
        let rows = odsRow("<table:table-cell office:value-type=\"string\"><text:p>outer</text:p>\(inner)</table:table-cell>" + odsCell("beside"))
            + odsRow(odsCell("next row"))
        XCTAssertEqual(try odsLines(odsTable("Outer", rows)), ["# Outer", "outer, beside", "next row"])
    }

    // MARK: - Flat documents and names

    /// A flat spreadsheet is the same markup in one file, with its names in
    /// its own `office:meta`; a commenter's name is not the author's.
    func testAFlatSpreadsheet() throws {
        let table = odsTable(
            "Flat",
            odsRow("<table:table-cell office:value-type=\"string\"><office:annotation><dc:creator>A commenter</dc:creator>"
                   + "<text:p>note</text:p></office:annotation><text:p>Tea</text:p></table:table-cell>"
                   + odsCell(type: "date", "office:date-value=\"2024-03-05\""))
        )
        let flat = """
            <?xml version="1.0" encoding="UTF-8"?>
            <office:document \(Self.odsNamespaces) office:mimetype="\(Self.odsMediaType)">\
            <office:meta><meta:initial-creator>First Author</meta:initial-creator><dc:title>Flat Ledger</dc:title>\
            <dc:creator>Odile Banerjee</dc:creator></office:meta>\
            <office:body><office:spreadsheet>\(table)</office:spreadsheet></office:body></office:document>
            """
        let url = try makeSheetFile(named: "Flat.fods", Data(flat.utf8))
        XCTAssertEqual(try sheetLines(of: url), ["# Flat", "Tea, March 5, 2024"])
        let named = try SpreadsheetReader.readMetadata(from: url)
        XCTAssertEqual(named.title, "Flat Ledger")
        XCTAssertEqual(named.author, "Odile Banerjee")

        // Without a creator, whoever first made the document is its author.
        let initialOnly = flat.replacingOccurrences(of: "<dc:creator>Odile Banerjee</dc:creator>", with: "")
        XCTAssertEqual(
            try SpreadsheetReader.readMetadata(from: makeSheetFile(named: "Initial.fods", Data(initialOnly.utf8))).author,
            "First Author"
        )
        // A flat text document under a spreadsheet's name is refused.
        let text = flat.replacingOccurrences(of: Self.odsMediaType, with: "application/vnd.oasis.opendocument.text")
        XCTAssertThrowsError(try sheetLines(of: try makeSheetFile(named: "Text.fods", Data(text.utf8)))) { error in
            XCTAssertTrue(error is SheetReadError, "\(error)")
        }
    }

    /// A package's title and author come from its meta.xml, and a package
    /// without one, or with a damaged one, names none and is still read.
    func testAPackagesTitleAndAuthor() throws {
        let content = odsContentXML(odsTable("Only", odsRow(odsCell("words"))))
        let meta = """
            <?xml version="1.0" encoding="UTF-8"?>
            <office:document-meta \(Self.odsNamespaces)><office:meta><dc:title>Harbour Ledger</dc:title>\
            <meta:initial-creator>Ruairi Okonkwo-Lund</meta:initial-creator></office:meta></office:document-meta>
            """
        let named = try SpreadsheetReader.readMetadata(from: makeODSPackage(content: content, meta: meta))
        XCTAssertEqual(named.title, "Harbour Ledger")
        XCTAssertEqual(named.author, "Ruairi Okonkwo-Lund")
        XCTAssertNil(try SpreadsheetReader.readMetadata(from: makeODSPackage(content: content)).title)
        let damaged = try makeODSPackage(content: content, meta: "<office:document-meta")
        XCTAssertNil(try SpreadsheetReader.readMetadata(from: damaged).title)
        XCTAssertEqual(try sheetLines(of: damaged), ["# Only", "words"])
        // A template and a package with no media type are read too.
        XCTAssertEqual(
            try sheetLines(of: makeODSPackage(content: content, mediaType: Self.odsMediaType + "-template")), ["# Only", "words"])
        XCTAssertEqual(try sheetLines(of: makeODSPackage(content: content, mediaType: nil)), ["# Only", "words"])
    }

    /// OpenDocument's durations as a clock reads them.
    func testDurationsAsClockTimes() {
        let cases: [(String, String?)] = [
            ("PT09H00M00S", "9:00"), ("PT26H15M30S", "26:15:30"), ("PT9H5M", "9:05"), ("PT45S", "0:00:45"), ("PT0S", "0:00"),
            ("PT1H0M0,5S", "1:00:01"), ("PT90M", "1:30"), ("P1D", nil), ("PT", nil), ("09:00", nil), ("PTxH", nil), ("PT1H1H", nil),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(ODSContentReader.clockText(ofDuration: text), expected, "the duration \(text)")
        }
    }
}
