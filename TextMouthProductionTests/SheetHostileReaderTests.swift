import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The spreadsheet readers against files made to hurt (FMT35, FMT36,
/// FMT15): a spreadsheet is untrusted, and every one of these must end in a
/// book or in a clean refusal, never in a trap, a hang, or a full memory.
final class SheetHostileReaderTests: XCTestCase {

    // MARK: - Helpers

    /// A workbook of one sheet whose part is `sheet`, with `sharedStrings`
    /// and `workbook` replaced when given.
    private func workbook(sheet: String? = nil, sharedStrings: String? = nil, workbook: String? = nil) throws -> URL {
        var parts = xlsxParts(
            sheets: [XLSXTestSheet(name: "Sheet", rows: "<row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row>")],
            sharedStrings: "<si><t>words</t></si>"
        )
        if let sheet { parts["xl/worksheets/sheet1.xml"] = sheet }
        if let sharedStrings { parts["xl/sharedStrings.xml"] = sharedStrings }
        if let workbook { parts["xl/workbook.xml"] = workbook }
        return try makeSheetPackage(named: "Hostile.xlsx", parts: parts)
    }

    /// Checks that reading the file at `url` is refused as no spreadsheet.
    private func assertUnreadable(_ url: URL, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try sheetLines(of: url), what, file: file, line: line) { error in
            XCTAssertTrue(error is SheetReadError, "\(what): \(error)", file: file, line: line)
        }
    }

    /// A random number generator that gives the same numbers at every run.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        /// The next number of a SplitMix64 sequence.
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: - Files that are no spreadsheet

    /// A file that is no spreadsheet at all is refused in words, whatever
    /// its name says, and an empty one has no text to read.
    func testFilesThatAreNoSpreadsheet() throws {
        assertUnreadable(try makeSheetFile(named: "Text.xlsx", Data("Just some words, not a workbook.".utf8)), "plain text")
        assertUnreadable(try makeSheetFile(named: "Bytes.ods", Data((0..<4_096).map { UInt8($0 % 251) })), "arbitrary bytes")
        assertUnreadable(try makeSheetFile(named: "Zip.xlsx", Data([0x50, 0x4B, 0x03, 0x04, 0, 0, 0, 0])), "a ZIP signature and nothing else")
        assertUnreadable(try makeSheetFile(named: "Old.xls.xlsx", Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] + [UInt8](repeating: 0, count: 600))), "a compound file that holds no encrypted package")
        assertUnreadable(try makeSheetPackage(named: "Other.xlsx", parts: ["readme.txt": "A ZIP of something else"]), "a ZIP without a workbook")
        assertUnreadable(try makeSheetFile(named: "Page.fods", Data("<html><body><table><tr><td>x</td></tr></table></body></html>".utf8)), "an HTML page")
        XCTAssertThrowsError(try sheetLines(of: try makeSheetFile(named: "Empty.xlsx", Data()))) { error in
            guard case FileImportError.noTextToRead = error else { return XCTFail("an empty file should have no text to read, not \(error)") }
        }
        assertUnreadable(try makeSheetFile(named: "Other.fods", Data("<?xml version=\"1.0\"?><root><row>x</row></root>".utf8)), "other XML")
        assertUnreadable(try makeODSPackage(content: "<office:document-styles \(Self.odsNamespaces)/>"), "content.xml with another root")
        // A spreadsheet with no table is one with no words.
        XCTAssertEqual(try sheetLines(of: try makeODSPackage(content: odsContentXML(""))), [])
    }

    /// Another kind of OpenDocument document under a spreadsheet's name is
    /// refused: a text document's tables are not sheets.
    func testAnotherKindOfOpenDocumentIsRefused() throws {
        let content = odsContentXML(odsTable("A table", odsRow(odsCell("in a text document"))))
        for mediaType in ["application/vnd.oasis.opendocument.text", "application/vnd.oasis.opendocument.presentation"] {
            assertUnreadable(try makeODSPackage(content: content, mediaType: mediaType), mediaType)
        }
    }

    // MARK: - Damaged parts

    /// A workbook whose workbook part, sheet, or shared strings break off or
    /// are not XML is refused whole: half a sheet is not passed off as a
    /// whole one.
    func testDamagedPartsRefuseTheWorkbook() throws {
        let main = Self.xlsxMain
        assertUnreadable(try workbook(sheet: "<worksheet xmlns=\"\(main)\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row><row r=\"2\"><c"), "a sheet cut off")
        assertUnreadable(try workbook(sheet: "not xml at all"), "a sheet that is not XML")
        assertUnreadable(try workbook(sheet: ""), "an empty sheet part")
        assertUnreadable(try workbook(sharedStrings: "<sst xmlns=\"\(main)\"><si><t>words</t></si>"), "shared strings cut off")
        assertUnreadable(try workbook(workbook: "<workbook xmlns=\"\(main)\"><sheets><sheet name=\"Sheet\""), "a workbook part cut off")
        assertUnreadable(try workbook(sheet: "<worksheet xmlns=\"\(main)\"><sheetData><row><c><v>&undeclared;</v></c></row></sheetData></worksheet>"), "an undeclared entity")
        assertUnreadable(try makeODSPackage(content: "<office:document-content \(Self.odsNamespaces)><office:body><office:spreadsheet><table:table"), "content cut off")
        assertUnreadable(try makeSheetPackage(named: "NoContent.ods", parts: ["mimetype": Self.odsMediaType, "meta.xml": "<a/>"]), "no content.xml")
    }

    /// A document type declaration, where entities that expand without end
    /// are declared, is refused in every part before any parser reads it.
    func testADocumentTypeDeclarationIsRefusedInEveryPart() throws {
        let main = Self.xlsxMain
        let bomb = """
            <?xml version="1.0"?>
            <!DOCTYPE lolz [<!ENTITY a "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;">\
            <!ENTITY c "&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;"><!ENTITY d "&c;&c;&c;&c;&c;&c;&c;&c;&c;&c;&c;&c;&c;&c;&c;&c;">\
            <!ENTITY e "&d;&d;&d;&d;&d;&d;&d;&d;&d;&d;&d;&d;&d;&d;&d;&d;"><!ENTITY f "&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;">]>
            """
        let external = "<?xml version=\"1.0\"?>\n<!DOCTYPE x [<!ENTITY secret SYSTEM \"file:///etc/passwd\">]>\n"
        for (name, prolog) in [("an entity bomb", bomb), ("an external entity", external)] {
            assertUnreadable(try workbook(sheet: prolog + "<worksheet xmlns=\"\(main)\"><sheetData><row><c t=\"inlineStr\"><is><t>&f;&secret;</t></is></c></row></sheetData></worksheet>"), "\(name) in a sheet")
            assertUnreadable(try workbook(sharedStrings: prolog + "<sst xmlns=\"\(main)\"><si><t>&f;&secret;</t></si></sst>"), "\(name) in the shared strings")
            assertUnreadable(try workbook(workbook: prolog + "<workbook xmlns=\"\(main)\"><sheets/></workbook>"), "\(name) in the workbook part")
            let content = prolog + "<office:document-content \(Self.odsNamespaces)><office:body><office:spreadsheet>"
                + odsTable("T", odsRow(odsCell("&f;&secret;"))) + "</office:spreadsheet></office:body></office:document-content>"
            assertUnreadable(try makeODSPackage(content: content), "\(name) in content.xml")
            assertUnreadable(try makeSheetFile(named: "Flat.fods", Data(content.utf8)), "\(name) in a flat spreadsheet")
        }
    }

    /// Markup nested past the readers' limit is refused, and a start tag
    /// with thousands of attributes, which costs the parser its square.
    func testDeepNestingAndHugeTagsAreRefused() throws {
        let main = Self.xlsxMain
        let deep = String(repeating: "<x>", count: 5_000) + String(repeating: "</x>", count: 5_000)
        assertUnreadable(try workbook(sheet: "<worksheet xmlns=\"\(main)\"><sheetData>\(deep)</sheetData></worksheet>"), "a deep sheet")
        assertUnreadable(try makeODSPackage(content: odsContentXML(odsTable("T", odsRow("<table:table-cell>\(deep)</table:table-cell>")))), "deep content")
        let attributes = (0..<5_000).map { " a\($0)=\"1\"" }.joined()
        assertUnreadable(try workbook(sheet: "<worksheet xmlns=\"\(main)\"><sheetData><row\(attributes)/></sheetData></worksheet>"), "a tag of 5,000 attributes")
    }

    // MARK: - Sizes

    /// A part past the byte limit, and a text past it, are refused in the
    /// words of a document that is too large.
    func testPartsAndTextPastTheByteLimitAreRefused() throws {
        let rows = (1...400).map { "<row r=\"\($0)\">\(xlsxText("A\($0)", String(repeating: "word ", count: 20)))</row>" }.joined()
        let url = try makeSheetPackage(named: "Big.xlsx", parts: xlsxParts(sheets: [XLSXTestSheet(name: "Big", rows: rows)]))
        XCTAssertEqual(try sheetLines(of: url).count, 401, "within the standard limit the workbook is read")
        // The sheet's part is about 60,000 bytes: past a limit of 20,000.
        try DocumentByteLimit.$current.withValue(20_000) {
            XCTAssertThrowsError(try sheetLines(of: url)) { error in
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: 20_000))
            }
        }
        // A delimited text whose rows together pass the limit.
        try DocumentByteLimit.$current.withValue(1_000) {
            let text = (1...200).map { "row \($0),some words" }.joined(separator: "\n")
            XCTAssertThrowsError(try DelimitedTextReader.markdown(text: text, fileExtension: "csv")) { error in
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: 1_000))
            }
        }
        // A file larger than the limit is refused before it is opened.
        try DocumentByteLimit.$current.withValue(100) {
            XCTAssertThrowsError(try sheetLines(of: url)) { error in
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: 100))
            }
        }
    }

    /// Counts that claim the impossible cost nothing: a column definition of
    /// a thousand million columns, references far past the sheet, a million
    /// merged ranges, and shared string indexes that name no string.
    func testImpossibleCountsCostNothing() throws {
        let merges = "<mergeCells>" + (0..<60_000).map { "<mergeCell ref=\"A\($0 * 2 + 10):B\($0 * 2 + 11)\"/>" }.joined() + "</mergeCells>"
        let rows = """
            <row r="1">\(xlsxText("A1", "first"))<c r="ZZZZZZZZZZ1" t="inlineStr"><is><t>far right</t></is></c>\
            <c r="XFD1" t="inlineStr"><is><t>last column</t></is></c><c r="B1" t="s"><v>4000000000</v></c>\
            <c r="C1" t="s"><v>-1</v></c><c r="D1" s="4000000000"><v>7</v></c></row>\
            <row r="99999999999999999999">\(xlsxText("A1", "a row number too large to read"))</row>\
            <row r="-5">\(xlsxText("A1", "a negative row"))</row><row r="-9223372036854775808"/><row r="0"/>
            """
        let columns = "<cols><col min=\"1000000000\" max=\"2000000000\" hidden=\"1\"/><col min=\"0\" max=\"-3\" hidden=\"1\"/><col min=\"7\" max=\"2\" hidden=\"1\"/></cols>"
        let (lines, elapsed) = try ThreadCPUClock.measure {
            try xlsxLines(sheets: [XLSXTestSheet(name: "Odd", rows: rows, before: columns, after: merges)])
        }
        XCTAssertLessThan(elapsed, 60)
        // A cell whose reference is none follows the cell before it.
        XCTAssertEqual(lines, ["# Odd", "first, far right, , 7", "a row number too large to read", "a negative row"])
    }

    /// An OpenDocument spreadsheet saved with a password has a plain ZIP
    /// whose parts are encrypted, as its manifest says: it is refused as
    /// locked, in the words a locked text document gets, and not as damaged.
    func testAnOpenDocumentSpreadsheetWithAPasswordIsRefusedAsLocked() throws {
        let manifest = """
            <?xml version="1.0" encoding="UTF-8"?>
            <manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0">\
            <manifest:file-entry manifest:full-path="/" manifest:media-type="\(Self.odsMediaType)"/>\
            <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml" manifest:size="512">\
            <manifest:encryption-data manifest:checksum-type="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0#sha256-1k" \
            manifest:checksum="AAAA"><manifest:algorithm manifest:algorithm-name="http://www.w3.org/2001/04/xmlenc#aes256-cbc" \
            manifest:initialisation-vector="AAAA"/></manifest:encryption-data></manifest:file-entry></manifest:manifest>
            """
        let url = try makeSheetPackage(named: "Locked.ods", bytes: [
            "mimetype": Data(Self.odsMediaType.utf8),
            "META-INF/manifest.xml": Data(manifest.utf8),
            // What an encrypted part holds: bytes that are no XML.
            "content.xml": Data((0..<512).map { UInt8(($0 * 37 + 11) % 256) }),
        ])
        XCTAssertThrowsError(try sheetLines(of: url)) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }
        // Its names are not read, and reading them does not fail.
        XCTAssertNil(try SpreadsheetReader.readMetadata(from: url).title)
        // The same package without the encryption data is only damaged.
        let damaged = try makeSheetPackage(named: "Damaged.ods", bytes: [
            "mimetype": Data(Self.odsMediaType.utf8),
            "content.xml": Data((0..<512).map { UInt8(($0 * 37 + 11) % 256) }),
        ])
        assertUnreadable(damaged, "content that is no XML, in a package that names no encryption")
    }

    /// The largest row number an Int holds, then rows with no number of
    /// their own, each of which follows the row before it: the count of rows
    /// never passes the reader's last row, where it once overflowed and
    /// trapped at the second such row. Every row is still read, in order.
    func testRowsAfterTheLargestRowNumberNeverOverflow() throws {
        let rows = """
            <row r="1">\(xlsxText("A1", "first"))</row>\
            <row r="\(Int.max)">\(xlsxText("A1", "the largest number"))</row>\
            <row>\(xlsxText("A1", "one after"))</row><row>\(xlsxText("A1", "two after"))</row>\
            <row>\(xlsxText("A1", "three after"))</row>\
            <row r="\(Int.max - 1)">\(xlsxText("A1", "one less"))</row><row>\(xlsxText("A1", "and on"))</row>\
            <row>\(xlsxText("A1", "and on again"))</row>
            """
        XCTAssertEqual(
            try xlsxLines(sheets: [XLSXTestSheet(name: "Far", rows: rows)]),
            ["# Far", "first", "the largest number", "one after", "two after", "three after", "one less", "and on", "and on again"]
        )
    }

    // MARK: - Fuzzing

    /// Bytes changed, removed, and repeated in a sheet, in shared strings,
    /// in an OpenDocument content part, and in a delimited text give a book
    /// or a clean error every time, with a fixed seed.
    func testDamagedBytesNeverTrap() throws {
        var generator = SeededGenerator(state: 20_261_128)
        let main = Self.xlsxMain
        let sheet = """
            <worksheet xmlns="\(main)"><cols><col min="2" max="2" hidden="1"/></cols><sheetData>\
            <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" s="1"><v>45356.5</v></c><c r="C1" t="b"><v>1</v></c></row>\
            <row r="2" hidden="1"><c r="A2" t="inlineStr"><is><r><t>rich</t></r></is></c><c r="B2" t="e"><v>#N/A</v></c></row>\
            <row r="3"><c r="A3" t="str"><f>A1</f><v>cached</v></c><c r="C3" s="2"><v>-12.5</v></c></row>\
            </sheetData><mergeCells><mergeCell ref="A1:B2"/></mergeCells></worksheet>
            """
        let strings = "<sst xmlns=\"\(main)\"><si><t>words</t></si><si><r><t>rich</t></r><rPh><t>guide</t></rPh></si></sst>"
        let styles = xlsxStyles([.builtIn(0), .custom("yyyy\\-mm\\-dd\\ hh:mm:ss"), .custom("[Red]#,##0.00_);(#,##0.00);\"zero\";@")])
        let content = odsContentXML(
            odsTable("T", odsRow(odsCell("a", "table:number-columns-repeated=\"3\"") + odsCell("1", type: "date", "office:date-value=\"2024-03-05T10:00:00\""), "table:number-rows-repeated=\"2\"")
                     + odsRow(odsCell(type: "percentage", "office:value=\"0.5\"") + "<table:covered-table-cell/>"), columns: "<table:table-column table:visibility=\"collapse\"/>"),
            styles: "<style:style style:name=\"h\" style:family=\"table\"><style:table-properties table:display=\"false\"/></style:style>"
        )
        let delimited = "sep=;\nName;\"Quoted; field\";3\n\"Two\nlines\";\"a \"\"quote\"\"\";\n"

        /// `text` with a few of its bytes changed, removed, or repeated.
        func damaged(_ text: String, round: Int) -> Data {
            var bytes = Array(text.utf8)
            for _ in 0...(round % 5) where !bytes.isEmpty {
                let at = Int.random(in: 0..<bytes.count, using: &generator)
                switch round % 3 {
                case 0: bytes[at] = UInt8.random(in: 0...255, using: &generator)
                case 1: bytes.removeSubrange(at..<min(bytes.count, at + Int.random(in: 1...40, using: &generator)))
                default:
                    let repeated = Array(bytes[at..<min(bytes.count, at + Int.random(in: 1...40, using: &generator))])
                    bytes.insert(contentsOf: repeated, at: at)
                }
            }
            return Data(bytes)
        }

        var read = 0
        for round in 0..<90 {
            var parts = xlsxParts(sheets: [XLSXTestSheet(name: "S", rows: "")], sharedStrings: "", styles: styles)
                .mapValues { Data($0.utf8) }
            parts["xl/worksheets/sheet1.xml"] = round % 2 == 0 ? damaged(sheet, round: round) : Data(sheet.utf8)
            parts["xl/sharedStrings.xml"] = round % 2 == 1 ? damaged(strings, round: round) : Data(strings.utf8)
            if round % 7 == 0 { parts["xl/styles.xml"] = damaged(styles, round: round) }
            if (try? sheetLines(of: makeSheetPackage(named: "Fuzzed.xlsx", bytes: parts))) != nil { read += 1 }
            if (try? sheetLines(of: makeSheetPackage(named: "Fuzzed.ods", bytes: ["content.xml": damaged(content, round: round)]))) != nil { read += 1 }
            if (try? sheetLines(of: makeSheetFile(named: "Fuzzed.fods", damaged(content, round: round)))) != nil { read += 1 }
            let text = String(decoding: damaged(delimited, round: round), as: UTF8.self)
            XCTAssertNoThrow(try DelimitedTextReader.markdown(text: text, fileExtension: "csv"), "delimited text is always some table (round \(round))")
        }
        // The undamaged files are read, so the loop above damages real input.
        XCTAssertGreaterThan(read, 0, "some damaged files still read")
        var whole = xlsxParts(sheets: [XLSXTestSheet(name: "S", rows: "")], sharedStrings: "", styles: styles)
        whole["xl/worksheets/sheet1.xml"] = sheet
        whole["xl/sharedStrings.xml"] = strings
        XCTAssertEqual(try sheetLines(of: makeSheetPackage(named: "Whole.xlsx", parts: whole)).first, "# S")
        XCTAssertEqual(try sheetLines(of: makeODSPackage(content: content, mediaType: nil)).first, "# T")
    }
}
