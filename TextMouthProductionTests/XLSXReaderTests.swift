import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// TextMouth's reader of Excel workbooks (FMT35), one rule at a time, from
/// small workbooks built in code. The samples and the import are in
/// `SheetSampleImportTests`, and hostile files in `SheetHostileReaderTests`.
final class XLSXReaderTests: XCTestCase {

    // MARK: - Sheets

    /// The printed words follow the sheet's name, even without a merged
    /// range to make the layout reader look past the rows. The first sheet
    /// with words gets them, never the empty or hidden ones before it.
    func testPrintHeadersAndFootersFollowTheDocumentSwitch() throws {
        let rows = "<row>\(xlsxText("A1", "Boxes"))</row>"
        let settings = """
            <pageSetup useFirstPageNumber="1" firstPageNumber="7"/>
            <headerFooter differentFirst="true">
              <oddHeader>&amp;L&amp;"Arial,Bold"&amp;12Orders &amp;&amp; returns&amp;R23 April</oddHeader>
              <firstHeader>&amp;CDispatch desk</firstHeader>
              <evenHeader>Inactive even header</evenHeader>
              <oddFooter>&amp;L&amp;KFF0000Call ahead&amp;R&amp;P</oddFooter>
              <firstFooter>&amp;D&amp;T&amp;F&amp;Z&amp;N</firstFooter>
            </headerFooter>
            """
        let sheets = [
            XLSXTestSheet(name: "Empty", rows: "", after: settings),
            XLSXTestSheet(name: "Hidden", rows: rows, after: settings, state: "hidden"),
            XLSXTestSheet(name: "May", rows: rows, after: settings),
            XLSXTestSheet(name: "June", rows: rows, after: settings),
            XLSXTestSheet(name: "July", rows: rows, after: """
                <headerFooter differentOddEven="1">
                  <oddHeader>&amp;A inventory</oddHeader><evenFooter>Check the seals</evenFooter>
                  <firstFooter>Inactive first footer</firstFooter>
                </headerFooter>
                """),
        ]
        XCTAssertEqual(try xlsxLines(sheets: sheets), ["# May", "Boxes", "# June", "Boxes", "# July", "Boxes"])
        let reading = try MarginReading.$current.withValue(.headersAndFooters) { try xlsxLines(sheets: sheets) }
        XCTAssertEqual(reading, [
            "# May", "Header: Dispatch desk", "Header: Orders & returns, 23 April", "Footer: Call ahead", "Page 7", "Boxes",
            "# June", "Boxes", "# July", "Header: July inventory", "Footer: Check the seals", "Boxes",
        ])
    }

    /// Honor the printed page offset in both directions. When the
    /// printer decides the page, leave no stray offset behind.
    func testPrintedPageAdjustmentsNeedASavedStart() throws {
        let rows = "<row>\(xlsxText("A1", "Crates"))</row>"
        let margins = "<headerFooter><oddFooter>&amp;P+3</oddFooter></headerFooter>"
        let sheets = [
            XLSXTestSheet(name: "Automatic", rows: rows, after: margins),
            XLSXTestSheet(name: "Plus", rows: rows, after: """
                <pageSetup useFirstPageNumber="1" firstPageNumber="7"/>\(margins)
                """),
            XLSXTestSheet(name: "Minus", rows: rows, after: """
                <pageSetup useFirstPageNumber="true" firstPageNumber="70000"/>
                <headerFooter><oddHeader>&amp;P-1</oddHeader></headerFooter>
                """),
            XLSXTestSheet(name: "Overflow", rows: rows, after: """
                <pageSetup useFirstPageNumber="1" firstPageNumber="3"/>
                <headerFooter><oddFooter>&amp;P+9223372036854775807</oddFooter></headerFooter>
                """),
        ]
        let reading = try MarginReading.$current.withValue(.headersAndFooters) { try xlsxLines(sheets: sheets) }
        XCTAssertEqual(reading, [
            "# Automatic", "Crates", "# Plus", "Page 10", "Crates", "# Minus", "Page 69999", "Crates", "# Overflow", "Crates",
        ])
    }

    /// The sheets are read in the workbook's order, each under its name,
    /// without the hidden and very hidden ones and the ones with no words.
    func testSheetsInOrderWithoutHiddenAndEmptyOnes() throws {
        let lines = try xlsxLines(sheets: [
            XLSXTestSheet(name: "Second & last", rows: "<row r=\"1\">\(xlsxText("A1", "two"))</row>"),
            XLSXTestSheet(name: "Hidden", rows: "<row r=\"1\">\(xlsxText("A1", "secret"))</row>", state: "hidden"),
            XLSXTestSheet(name: "Very hidden", rows: "<row r=\"1\">\(xlsxText("A1", "secret"))</row>", state: "veryHidden"),
            XLSXTestSheet(name: "Empty", rows: ""),
            XLSXTestSheet(name: "First", rows: "<row r=\"1\">\(xlsxText("A1", "one"))</row>", state: "visible"),
        ])
        XCTAssertEqual(lines, ["# Second & last", "two", "# First", "one"])
    }

    /// A sheet is found through its relationship, not by its part's name or
    /// its place in the package: an absolute target, a target with `..`, and
    /// a part outside `xl/worksheets` are all followed, and a chart sheet or
    /// a relationship that leads outside the package is passed over.
    func testSheetsAreFoundThroughTheirRelationships() throws {
        let main = Self.xlsxMain
        let relationships = Self.xlsxRelationships
        /// A sheet part holding one inline string.
        func sheet(_ text: String) -> String {
            "<worksheet xmlns=\"\(main)\"><sheetData><row r=\"1\">\(xlsxText("A1", text))</row></sheetData></worksheet>"
        }
        let parts: [String: String] = [
            "_rels/.rels": """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
                <Relationship Id="rId1" Type="\(relationships)/officeDocument" Target="/book/main.xml"/></Relationships>
                """,
            "book/main.xml": """
                <workbook xmlns="\(main)" xmlns:r="\(relationships)"><sheets>\
                <sheet name="Absolute" sheetId="1" r:id="a"/><sheet name="Chart" sheetId="2" r:id="b"/>\
                <sheet name="Climbing" sheetId="3" r:id="c"/><sheet name="Outside" sheetId="4" r:id="d"/>\
                <sheet name="Escaping" sheetId="5" r:id="e"/><sheet name="Missing" sheetId="6" r:id="f"/>\
                <sheet name="Unnamed relationship" sheetId="7" r:id="none"/><sheet name="Encoded" sheetId="8" r:id="g"/>\
                </sheets></workbook>
                """,
            "book/_rels/main.xml.rels": """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
                <Relationship Id="a" Type="\(relationships)/worksheet" Target="/elsewhere/first.xml"/>\
                <Relationship Id="b" Type="\(relationships)/chartsheet" Target="charts/chart1.xml"/>\
                <Relationship Id="c" Type="\(relationships)/worksheet" Target="../other/./second.xml"/>\
                <Relationship Id="d" Type="\(relationships)/worksheet" Target="https://example.invalid/sheet.xml" TargetMode="External"/>\
                <Relationship Id="e" Type="\(relationships)/worksheet" Target="../../outside.xml"/>\
                <Relationship Id="f" Type="\(relationships)/worksheet" Target="gone.xml"/>\
                <Relationship Id="g" Type="\(relationships)/worksheet" Target="my%20sheet.xml"/>\
                </Relationships>
                """,
            "elsewhere/first.xml": sheet("found by an absolute target"),
            "book/charts/chart1.xml": sheet("a chart sheet's part"),
            "other/second.xml": sheet("found by climbing"),
            "outside.xml": sheet("never read"),
            "book/my sheet.xml": sheet("found by a percent-encoded name"),
        ]
        XCTAssertEqual(try sheetLines(of: makeSheetPackage(named: "Odd.xlsx", parts: parts)), [
            "# Absolute", "found by an absolute target", "# Climbing", "found by climbing",
            "# Encoded", "found by a percent-encoded name",
        ])
    }

    /// Keep surviving rows on Add. Only a visible worksheet's missing
    /// file or reference counts as a loss. A chart has no rows to supply.
    func testMissingWorksheetIsReportedOnlyForVisibleData() throws {
        let rows = "<row>\(xlsxText("A1", "Cloth"))</row>"
        let first = XLSXTestSheet(name: "Front", rows: rows)
        let second = XLSXTestSheet(name: "Back", rows: rows)
        let path = "xl/worksheets/sheet2.xml"
        let relationships = "xl/_rels/workbook.xml.rels"
        var parts = xlsxParts(sheets: [first, second])
        parts[path] = nil
        /// Read the same two tabs after one change to their parts.
        func read(_ files: [String: String]) throws -> ExtractionReport {
            let url = try makeSheetPackage(named: "Cover.xlsx", parts: files)
            let result = try SpreadsheetReader.extract(from: url)
            XCTAssertEqual(result.markdown, "# Front\n\nCloth")
            return result.report
        }
        let missing = try read(parts)
        XCTAssertFalse(missing.isComplete)
        XCTAssertTrue(missing.message.contains(path), missing.message)
        var empty = parts
        empty[path] = "<worksheet xmlns=\"\(Self.xlsxMain)\"><sheetData/></worksheet>"
        XCTAssertTrue(try read(empty).isComplete)
        empty[path] = "<other/>"
        XCTAssertFalse(try read(empty).isComplete)
        var broken = parts
        broken[relationships] = parts[relationships]?.replacingOccurrences(of: "rId2", with: "lost")
        XCTAssertTrue(try read(broken).message.contains(relationships))
        var chart = parts
        chart[relationships] = parts[relationships]?.replacingOccurrences(
            of: "/worksheet\" Target=\"worksheets/sheet2", with: "/chartsheet\" Target=\"worksheets/sheet2"
        )
        XCTAssertTrue(try read(chart).isComplete)
        for state in ["hidden", "veryHidden"] {
            var hidden = xlsxParts(sheets: [first, XLSXTestSheet(name: "Back", rows: rows, state: state)])
            hidden[path] = nil
            XCTAssertTrue(try read(hidden).isComplete)
        }
    }

    /// A lost string is a loss only if its cell would be spoken.
    func testMissingSharedStringInAVisibleCellIsReported() throws {
        let rows = "<row>\(xlsxText("A1", "Cloth"))" + #"<c r="B1" t="s"><v>7</v></c></row>"#
        for hidden in [false, true] {
            let columns = hidden ? #"<cols><col min="2" max="2" hidden="1"/></cols>"# : ""
            let sheet = XLSXTestSheet(name: "Front", rows: rows, before: columns)
            let url = try makeSheetPackage(named: "Parts.xlsx", parts: xlsxParts(sheets: [sheet]))
            let result = try SpreadsheetReader.extract(from: url)
            XCTAssertEqual(result.report.isComplete, hidden)
            XCTAssertEqual(result.markdown, "# Front\n\nCloth")
        }
    }

    /// A workbook with no package relationships is read from its usual path.
    func testAWorkbookWithoutPackageRelationshipsIsReadFromItsUsualPath() throws {
        var parts = xlsxParts(sheets: [XLSXTestSheet(name: "Only", rows: "<row r=\"1\">\(xlsxText("A1", "words"))</row>")])
        parts["_rels/.rels"] = nil
        XCTAssertEqual(try sheetLines(of: makeSheetPackage(named: "Bare.xlsx", parts: parts)), ["# Only", "words"])
    }

    // MARK: - Cells

    /// Every kind of cell is read: shared strings (rich text runs joined, the
    /// phonetic guide left out), inline strings, booleans, errors, and
    /// formulas by their cached values, never by their own text.
    func testEveryKindOfCell() throws {
        let shared = """
            <si><t>Item</t></si><si><r><t xml:space="preserve">Rope, </t></r><r><rPr><b/></rPr><t>40 metres</t></r></si>\
            <si><t>Lamp oil</t><rPh sb="0" eb="4"><t>RAMPU</t></rPh><phoneticPr fontId="1"/></si>\
            <si><t>Line one_x000D_\nLine two</t></si><si><t>under_score and _x41_ stays</t></si><si><t/></si>
            """
        let rows = """
            <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c></row>\
            <row r="2"><c r="A2" t="s"><v>3</v></c><c r="B2" t="s"><v>4</v></c><c r="C2" t="s"><v>5</v></c><c r="D2" t="s"><v>99</v></c></row>\
            <row r="3"><c r="A3" t="inlineStr"><is><r><t>Map </t></r><r><t>drawer</t></r><rPh><t>skipped</t></rPh></is></c>\
            <c r="B3" t="b"><v>1</v></c><c r="C3" t="b"><v>0</v></c><c r="D3" t="e"><v>#DIV/0!</v></c></row>\
            <row r="4"><c r="A4" t="str"><f>A1&amp;" total"</f><v>Item total</v></c><c r="B4"><f>SUM(B2:B3)</f><v>42</v></c>\
            <c r="C4"><f>1/3</f><v>0.33333333333333331</v></c><c r="D4"><f>NOW()</f></c><c r="E4" t="n"><v>1.5E3</v></c></row>
            """
        XCTAssertEqual(try xlsxLines(sheets: [XLSXTestSheet(name: "Cells", rows: rows)], sharedStrings: shared), [
            "# Cells",
            "Item, Rope, 40 metres, Lamp oil",
            "Line one Line two, under_score and _x41_ stays",
            "Map drawer, true, false, #DIV/0!",
            "Item total, 42, 0.3333333333, , 1500",
        ])
    }

    /// A boolean written out as another program writes it is read as the
    /// value it is, and one without a value as an empty cell (FU13).
    func testABooleanWrittenOutIsReadByItsValue() throws {
        let cells = [("A1", "true"), ("B1", "false"), ("C1", " TRUE "), ("D1", "")].map { "<c r=\"\($0)\" t=\"b\"><v>\($1)</v></c>" }
        let rows = "<row r=\"1\">\(cells.joined())<c r=\"E1\" t=\"b\"/>\(xlsxText("F1", "end"))</row>"
        XCTAssertEqual(try xlsxLines(sheets: [XLSXTestSheet(name: "Ticks", rows: rows)]), ["# Ticks", "true, false, true, , , end"])
    }

    /// A long number has every digit the file writes, whether or not a
    /// `Double` keeps them all and whatever its format, and a typed decimal
    /// is not cut, though Excel writes it with seventeen digits (FU16).
    func testLongNumbersKeepEveryDigit() throws {
        let cells = [("A1", "15551234567", 0), ("B1", "4111111111111111", 0), ("C1", "9007199254740993", 1), ("D1", "1234567890123456789", 0),
                     ("E1", "51.477892123399997", 0)]
        let row = cells.map { xlsxNumber($0.0, $0.1, style: $0.2) }.joined()
        let lines = try xlsxLines(
            sheets: [XLSXTestSheet(name: "Orders", rows: "<row r=\"1\">\(row)</row>")], styles: xlsxStyles([.builtIn(0), .builtIn(1)])
        )
        XCTAssertEqual(lines, ["# Orders", "15551234567, 4111111111111111, 9007199254740993, 1234567890123456789, 51.4778921234"])
    }

    /// Numbers are read by the number format of their cell's style, so a
    /// date serial is a date, in the workbook's 1900 or 1904 system.
    func testNumbersAreReadByTheirStylesFormat() throws {
        let styles = xlsxStyles([
            .builtIn(0), .builtIn(14), .builtIn(10), .custom("[$€-407]\\ #,##0.00"), .custom("00000"),
            .builtIn(20), .custom("dddd\\,\\ d\\ mmmm\\ yyyy"), .builtIn(46), .builtIn(4),
        ])
        let rows = """
            <row r="1">\(xlsxNumber("A1", "45356", style: 1))\(xlsxNumber("B1", "0.125", style: 2))\
            \(xlsxNumber("C1", "1234.5", style: 3))\(xlsxNumber("D1", "42", style: 4))</row>\
            <row r="2">\(xlsxNumber("A2", "0.375", style: 5))\(xlsxNumber("B2", "45360", style: 6))\
            \(xlsxNumber("C2", "1.09375", style: 7))\(xlsxNumber("D2", "-1234.5", style: 8))</row>\
            <row r="3">\(xlsxNumber("A3", "45356"))\(xlsxNumber("B3", "45356", style: 0))\(xlsxNumber("C3", "45356", style: 77))</row>
            """
        XCTAssertEqual(try xlsxLines(sheets: [XLSXTestSheet(name: "Formats", rows: rows)], styles: styles), [
            "# Formats",
            "March 5, 2024, 12.50%, € 1,234.50, 00042",
            "9:00 AM, Saturday, March 9, 2024, 26:15:00, -1,234.50",
            "45356, 45356, 45356",
        ])
    }

    /// The cell styles are the ones in `cellXfs`: the named styles they are
    /// based on (`cellStyleXfs`) are not counted with them.
    func testOnlyCellStylesAreCounted() throws {
        // xlsxStyles writes two named styles (a percentage and a date)
        // before the cell styles: style 0 must still be the first of the
        // cell styles.
        let styles = xlsxStyles([.builtIn(2), .builtIn(14)])
        let rows = "<row r=\"1\">\(xlsxNumber("A1", "3", style: 0))\(xlsxNumber("B1", "45356", style: 1))</row>"
        XCTAssertEqual(
            try xlsxLines(sheets: [XLSXTestSheet(name: "S", rows: rows)], styles: styles),
            ["# S", "3.00, March 5, 2024"]
        )
    }

    /// A conditional format's number format (a `numFmt` inside `dxfs`) is
    /// no definition of the workbook's: one that reuses a cell format's id
    /// for another code leaves the cells' own formats as they are.
    func testAConditionalFormatsNumberFormatIsNoDefinition() throws {
        // xlsxStyles gives the custom format of style 0 the id 200, and
        // style 1 is the built-in date 14.
        let conditional = """
            <dxfs count="2"><dxf><numFmt numFmtId="200" formatCode="yyyy/mm/dd"/></dxf>\
            <dxf><numFmt numFmtId="14" formatCode="0.000"/></dxf></dxfs></styleSheet>
            """
        let styles = xlsxStyles([.custom("0.0\" kg\""), .builtIn(14)]).replacingOccurrences(of: "</styleSheet>", with: conditional)
        XCTAssertTrue(styles.contains("<dxfs"))
        let rows = "<row r=\"1\">\(xlsxNumber("A1", "12", style: 0))\(xlsxNumber("B1", "45356", style: 1))</row>"
        XCTAssertEqual(
            try xlsxLines(sheets: [XLSXTestSheet(name: "S", rows: rows)], styles: styles),
            ["# S", "12.0 kg, March 5, 2024"]
        )
    }

    /// A workbook that counts from 1904 reads its serials 1,462 days later.
    func testThe1904DateSystem() throws {
        let styles = xlsxStyles([.builtIn(14)])
        let rows = "<row r=\"1\">\(xlsxNumber("A1", "43894", style: 0))</row>"
        for (properties, expected) in [("date1904=\"1\"", "March 5, 2024"), ("date1904=\"true\"", "March 5, 2024"),
                                       ("date1904=\"0\"", "March 4, 2020"), ("", "March 4, 2020")] {
            XCTAssertEqual(
                try xlsxLines(sheets: [XLSXTestSheet(name: "D", rows: rows)], styles: styles, workbookProperties: properties),
                ["# D", expected], "workbookPr \(properties)"
            )
        }
    }

    /// A strict workbook's ISO 8601 date cell is read as a date.
    func testAnISODateCell() throws {
        let rows = """
            <row r="1"><c r="A1" t="d"><v>2024-03-05</v></c><c r="B1" t="d"><v>2024-03-05T00:00:00Z</v></c>\
            <c r="C1" t="d"><v>not a date</v></c></row>
            """
        XCTAssertEqual(
            try xlsxLines(sheets: [XLSXTestSheet(name: "ISO", rows: rows)]),
            ["# ISO", "March 5, 2024, March 5, 2024, not a date"]
        )
    }

    // MARK: - Rows and columns

    /// Cells are placed by their references: gaps keep their places, a cell
    /// or a row without a reference follows the one before it, and rows that
    /// are skipped or empty write nothing.
    func testCellsArePlacedByTheirReferences() throws {
        let rows = """
            <row r="2">\(xlsxText("C2", "third"))\(xlsxText("A2", "first"))</row>\
            <row r="5"><c t="inlineStr"><is><t>no</t></is></c><c t="inlineStr"><is><t>references</t></is></c></row>\
            <row><c t="inlineStr"><is><t>the next row</t></is></c></row>\
            <row r="9"/><row r="10"><c r="A10"/><c r="B10"><v></v></c></row>\
            <row r="11">\(xlsxText("$B$11", "absolute"))</row>
            """
        XCTAssertEqual(try xlsxLines(sheets: [XLSXTestSheet(name: "Places", rows: rows)]), [
            "# Places", "first, , third", "no, references", "the next row", ", absolute",
        ])
    }

    /// Hidden rows and hidden columns are not read.
    func testHiddenRowsAndColumnsAreNotRead() throws {
        let rows = """
            <row r="1">\(xlsxText("A1", "Item"))\(xlsxText("B1", "Cost"))\(xlsxText("C1", "Margin"))\(xlsxText("D1", "Shelf"))\(xlsxText("E1", "Code"))</row>\
            <row r="2" hidden="1">\(xlsxText("A2", "Hidden row"))</row>\
            <row r="3" hidden="true">\(xlsxText("A3", "Also hidden"))</row>\
            <row r="4" hidden="0">\(xlsxText("A4", "Pens"))\(xlsxText("B4", "secret"))\(xlsxText("C4", "secret"))\(xlsxText("D4", "B2"))\(xlsxText("E4", "secret"))</row>
            """
        let columns = "<cols><col min=\"2\" max=\"3\" hidden=\"1\"/><col min=\"4\" max=\"4\" width=\"9\"/><col min=\"5\" max=\"16384\" hidden=\"true\"/></cols>"
        XCTAssertEqual(
            try xlsxLines(sheets: [XLSXTestSheet(name: "Hidden", rows: rows, before: columns)]),
            ["# Hidden", "Item, Shelf", "Pens, B2"]
        )
    }

    /// A merged range's words are read once, though the file repeats them in
    /// the cells the range covers.
    func testMergedCellsAreReadOnce() throws {
        let rows = """
            <row r="1">\(xlsxText("A1", "Title"))\(xlsxText("B1", "Title"))\(xlsxText("C1", "Title"))\(xlsxText("D1", "Beside"))</row>\
            <row r="2">\(xlsxText("A2", "Title"))\(xlsxText("D2", "Below"))</row>\
            <row r="3">\(xlsxText("A3", "Tall"))\(xlsxText("B3", "x"))</row><row r="4">\(xlsxText("A4", "Tall"))\(xlsxText("B4", "y"))</row>
            """
        let merges = "<mergeCells count=\"3\"><mergeCell ref=\"A1:C2\"/><mergeCell ref=\"A3:A4\"/><mergeCell ref=\"junk\"/></mergeCells>"
        XCTAssertEqual(
            try xlsxLines(sheets: [XLSXTestSheet(name: "Merged", rows: rows, after: merges)]),
            ["# Merged", "Title, , , Beside", ", , , Below", "Tall, x", ", y"]
        )
    }

    // MARK: - Namespaces

    /// The strict namespaces, and a prefix on every element, read the same:
    /// names are matched by namespace, not by how a producer spells them.
    func testStrictAndPrefixedNamespaces() throws {
        let strictMain = "http://purl.oclc.org/ooxml/spreadsheetml/main"
        let strictRelationships = "http://purl.oclc.org/ooxml/officeDocument/relationships"
        let parts: [String: String] = [
            "_rels/.rels": """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
                <Relationship Id="rId1" Type="\(strictRelationships)/officeDocument" Target="xl/workbook.xml"/></Relationships>
                """,
            "xl/workbook.xml": """
                <x:workbook xmlns:x="\(strictMain)" xmlns:rel="\(strictRelationships)"><x:workbookPr date1904="1"/>\
                <x:sheets><x:sheet name="Strict" sheetId="1" rel:id="rId1"/></x:sheets></x:workbook>
                """,
            "xl/_rels/workbook.xml.rels": """
                <pr:Relationships xmlns:pr="http://schemas.openxmlformats.org/package/2006/relationships">\
                <pr:Relationship Id="rId1" Type="\(strictRelationships)/worksheet" Target="worksheets/sheet1.xml"/>\
                <pr:Relationship Id="rId2" Type="\(strictRelationships)/sharedStrings" Target="sharedStrings.xml"/>\
                <pr:Relationship Id="rId3" Type="\(strictRelationships)/styles" Target="styles.xml"/></pr:Relationships>
                """,
            "xl/sharedStrings.xml": "<s:sst xmlns:s=\"\(strictMain)\"><s:si><s:t>shared</s:t></s:si></s:sst>",
            "xl/styles.xml": "<styleSheet xmlns=\"\(strictMain)\"><cellXfs><xf numFmtId=\"14\"/></cellXfs></styleSheet>",
            "xl/worksheets/sheet1.xml": """
                <ws:worksheet xmlns:ws="\(strictMain)" xmlns:other="urn:example:other"><ws:sheetData><ws:row r="1">\
                <ws:c r="A1" t="s"><ws:v>0</ws:v></ws:c><ws:c r="B1" s="0"><ws:v>43894</ws:v></ws:c>\
                <other:c r="C1" t="inlineStr"><other:is><other:t>not a cell</other:t></other:is></other:c>\
                </ws:row></ws:sheetData></ws:worksheet>
                """,
        ]
        XCTAssertEqual(
            try sheetLines(of: makeSheetPackage(named: "Strict.xlsx", parts: parts)),
            ["# Strict", "shared, March 5, 2024"]
        )
    }

    // MARK: - Large sheets

    /// A sheet of a hundred thousand rows is read a row at a time and cut at
    /// the row limit, with the notice, and the sheet after it is still read.
    func testAHundredThousandRowsAreCutAtTheLimit() throws {
        var rows = ""
        rows.reserveCapacity(6_000_000)
        for row in 1...100_000 {
            rows += "<row r=\"\(row)\"><c r=\"A\(row)\"><v>\(row)</v></c><c r=\"B\(row)\" t=\"inlineStr\"><is><t>Row \(row)</t></is></c></row>"
        }
        let lines = try xlsxLines(sheets: [
            XLSXTestSheet(name: "Long", rows: rows, after: "<mergeCells><mergeCell ref=\"A1:A2\"/></mergeCells>"),
            XLSXTestSheet(name: "After", rows: "<row r=\"1\">\(xlsxText("A1", "still read"))</row>"),
        ])
        let limit = SheetLimits.standard.rowsPerSheet
        XCTAssertEqual(lines.count, limit + 4, "a heading, \(limit) rows, the notice, a heading, and a row")
        XCTAssertEqual(Array(lines.prefix(3)), ["# Long", "1, Row 1", ", Row 2"])
        XCTAssertEqual(lines[limit], "\(limit), Row \(limit)")
        XCTAssertEqual(Array(lines.suffix(3)), ["TextMouth read only the first 10,000 rows of this sheet.", "# After", "still read"])
    }

    /// Smaller limits bound a test without a large file: rows, columns, and
    /// sheets past them are not read.
    func testTheLimitsInForceAreTheReaders() throws {
        var limits = SheetLimits()
        limits.rowsPerSheet = 2
        limits.columnsPerRow = 2
        limits.sheets = 2
        let rows = (1...5).map { row in
            "<row r=\"\(row)\">\(xlsxText("A\(row)", "a\(row)"))\(xlsxText("B\(row)", "b\(row)"))\(xlsxText("C\(row)", "c\(row)"))</row>"
        }.joined()
        let lines = try SheetLimits.$current.withValue(limits) {
            try xlsxLines(sheets: [
                XLSXTestSheet(name: "One", rows: rows), XLSXTestSheet(name: "Two", rows: rows), XLSXTestSheet(name: "Three", rows: rows),
            ])
        }
        let notice = "TextMouth read only the first 2 rows of this sheet."
        XCTAssertEqual(lines, ["# One", "a1, b1", "a2, b2", notice, "# Two", "a1, b1", "a2, b2", notice])
    }

    // MARK: - Names and the direct reading

    /// The title and author are the core properties', and a workbook without
    /// them names none.
    func testTitleAndAuthorComeFromTheCoreProperties() throws {
        var parts = xlsxParts(sheets: [XLSXTestSheet(name: "Only", rows: "<row r=\"1\">\(xlsxText("A1", "words"))</row>")])
        let bare = try makeSheetPackage(named: "Bare.xlsx", parts: parts)
        XCTAssertNil(try SpreadsheetReader.readMetadata(from: bare).title)
        XCTAssertNil(try SpreadsheetReader.readMetadata(from: bare).author)
        parts["docProps/core.xml"] = """
            <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
            xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Harbour Ledger</dc:title><dc:creator>Odile Banerjee</dc:creator>\
            </cp:coreProperties>
            """
        let named = try makeSheetPackage(named: "Named.xlsx", parts: parts)
        XCTAssertEqual(try SpreadsheetReader.readMetadata(from: named).title, "Harbour Ledger")
        XCTAssertEqual(try SpreadsheetReader.readMetadata(from: named).author, "Odile Banerjee")

        // The direct reading has the same words under the same names.
        let content = try inEnglish { try SpreadsheetReader.parse(url: named) }
        XCTAssertEqual(content.title, "Harbour Ledger")
        XCTAssertEqual(content.author, "Odile Banerjee")
        XCTAssertEqual(content.chapters.first?.headings.map(\.text), ["Only"])
        let unnamed = try SpreadsheetReader.parse(url: bare)
        XCTAssertEqual(unnamed.title, "Bare")
        XCTAssertEqual(unnamed.author, Book.unknownAuthor)

        // Damaged properties lose the names and nothing else.
        parts["docProps/core.xml"] = "<cp:coreProperties"
        let damaged = try makeSheetPackage(named: "Damaged.xlsx", parts: parts)
        XCTAssertNil(try SpreadsheetReader.readMetadata(from: damaged).title)
        XCTAssertEqual(try sheetLines(of: damaged), ["# Only", "words"])
    }
}
