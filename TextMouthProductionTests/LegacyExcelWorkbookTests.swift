import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The legacy Excel reader's record parsing (`LegacyExcelWorkbook.read`):
/// workbooks built in code with every record the reader acts on, at the
/// edges of the format (strings broken over CONTINUE records, RK numbers,
/// formulas' cached results, both date systems, BIFF5's byte strings), and
/// hostile files, each of which must end with a workbook, `OLEDamage`, or
/// `PasswordProtectedDocument`, never a crash, and never a reading without end.
final class LegacyExcelWorkbookTests: XCTestCase {

    // MARK: - Helpers

    private typealias Value = LegacyExcelWorkbook.Value

    /// The value at `row` and `column` of `sheet`, or nil for an empty cell.
    private func value(in sheet: LegacyExcelWorkbook.Sheet?, row: Int, column: Int) -> Value? {
        sheet?.rows.first { $0.index == row }?.cells.first { $0.column == column }?.value
    }

    /// The sheet of `workbook` at `position`, or nil.
    private func sheet(_ workbook: LegacyExcelWorkbook, _ position: Int) -> LegacyExcelWorkbook.Sheet? {
        workbook.sheets.indices.contains(position) ? workbook.sheets[position] : nil
    }

    /// A workbook with one sheet named "Tides" that holds `cells`, its
    /// merged blocks, and whole records before its end.
    private func builder(
        cells: [(row: Int, column: Int, cell: BIFFWorkbookBuilder.Cell)],
        mergedRanges: [(rows: ClosedRange<Int>, columns: ClosedRange<Int>)] = [], extraRecords: [UInt8] = []
    ) -> BIFFWorkbookBuilder {
        BIFFWorkbookBuilder.oneSheet(cells: cells, mergedRanges: mergedRanges, extraRecords: extraRecords)
    }

    /// Asserts that reading `data` ends with a workbook or one of the
    /// reader's two refusals, and in no more than
    /// `LegacyOfficeTestLimits.mostSecondsForOneRead`: the contract for any file.
    private func assertSurvives(_ data: Data, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let start = Date()
        do { _ = try LegacyExcelWorkbook.read(data) } catch {
            XCTAssertTrue(error is OLEDamage || error is PasswordProtectedDocument, "\(message): \(error)", file: file, line: line)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), LegacyOfficeTestLimits.mostSecondsForOneRead, message, file: file, line: line)
    }

    /// Asserts that reading `data` ends with `OLEDamage`.
    private func assertDamaged(_ data: Data, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try LegacyExcelWorkbook.read(data), message, file: file, line: line) { error in
            XCTAssertTrue(error is OLEDamage, "\(message): \(error)", file: file, line: line)
        }
    }

    // MARK: - Sheets and Cells

    func testAWorkbookReadsItsSheetsInTabOrderWithEveryKindOfCell() throws {
        var builder = BIFFWorkbookBuilder()
        builder.formats = [(164, "yyyy-mm-dd"), (165, "0.0%")]
        builder.cellFormats = [0, 14, 164, 165]
        builder.sheets = [
            BIFFWorkbookBuilder.Sheet(name: "Harbour log", cells: [
                (0, 0, .text("Berth")), (0, 1, .text("Depth")), (0, 3, .text("Checked")),
                (1, 0, .text("Alder Quay")), (1, 1, .number(4.25)), (1, 3, .number(45123, format: 1)),
                (2, 0, .label("Its own string")), (2, 1, .number(0.255, format: 3)), (2, 2, .boolean(true)), (2, 3, .number(45123, format: 2)),
                (3, 0, .error(code: 0x07)), (3, 1, .boolean(false)), (3, 2, .error(code: 0x2A)),
            ]),
            BIFFWorkbookBuilder.Sheet(name: "Ünïcode — 潮", cells: [(5, 2, .text("Später — 潮汐"))]),
        ]
        let workbook = try LegacyExcelWorkbook.read(builder.file())

        XCTAssertEqual(workbook.version, .biff8)
        XCTAssertFalse(workbook.uses1904Dates)
        XCTAssertEqual(workbook.sheets.map(\.name), ["Harbour log", "Ünïcode — 潮"])
        XCTAssertEqual(workbook.formatCode(for: 164), "yyyy-mm-dd")
        XCTAssertEqual(workbook.formatCode(for: 165), "0.0%")
        XCTAssertNil(workbook.formatCode(for: 14), "a built-in format has no code in the file")

        let log = sheet(workbook, 0)
        XCTAssertEqual(log?.rows.map(\.index), [0, 1, 2, 3])
        XCTAssertEqual(log?.rows.first?.cells.map(\.column), [0, 1, 3], "an empty cell keeps its column's place")
        XCTAssertEqual(value(in: log, row: 0, column: 0), .text("Berth"))
        XCTAssertEqual(value(in: log, row: 1, column: 1), .number(4.25, formatID: 0))
        XCTAssertEqual(value(in: log, row: 1, column: 3), .number(45123, formatID: 14), "the cell format names its number format")
        XCTAssertEqual(value(in: log, row: 2, column: 0), .text("Its own string"))
        XCTAssertEqual(value(in: log, row: 2, column: 1), .number(0.255, formatID: 165))
        XCTAssertEqual(value(in: log, row: 2, column: 2), .boolean(true))
        XCTAssertEqual(value(in: log, row: 2, column: 3), .number(45123, formatID: 164))
        XCTAssertEqual(value(in: log, row: 3, column: 0), .error("#DIV/0!"))
        XCTAssertEqual(value(in: log, row: 3, column: 1), .boolean(false))
        XCTAssertEqual(value(in: log, row: 3, column: 2), .error("#N/A"))
        XCTAssertEqual(value(in: sheet(workbook, 1), row: 5, column: 2), .text("Später — 潮汐"))
    }

    func testCellsOutOfOrderAreSortedAndTheLaterOfTwoRecordsForOneCellIsKept() throws {
        let workbook = try LegacyExcelWorkbook.read(builder(cells: [
            (4, 2, .number(3)), (1, 5, .number(2)), (1, 0, .number(1)), (4, 2, .number(9)), (1, 1, .text("")),
        ]).file())
        let only = sheet(workbook, 0)
        XCTAssertEqual(only?.rows.map(\.index), [1, 4])
        XCTAssertEqual(only?.rows.first?.cells.map(\.column), [0, 5], "empty text is an empty cell")
        XCTAssertEqual(value(in: only, row: 4, column: 2), .number(9, formatID: 0))
    }

    func testTheDateSystemIs1904WhenTheWorkbookSaysSo() throws {
        var builder = builder(cells: [(0, 0, .number(35064))])
        builder.uses1904Dates = true
        XCTAssertTrue(try LegacyExcelWorkbook.read(builder.file()).uses1904Dates)
    }

    func testACellFormatTheFileDoesNotHoldReadsAsGeneral() throws {
        let workbook = try LegacyExcelWorkbook.read(builder(cells: [(0, 0, .number(7, format: 900))]).file())
        XCTAssertEqual(value(in: sheet(workbook, 0), row: 0, column: 0), .number(7, formatID: 0))
    }

    // MARK: - Hidden Things, Charts, and Merged Cells

    func testHiddenSheetsRowsAndColumnsAreMarkedAndChartSheetsLeftOut() throws {
        var builder = BIFFWorkbookBuilder()
        builder.sheets = [
            BIFFWorkbookBuilder.Sheet(name: "Shown", cells: [(0, 0, .number(1)), (3, 0, .number(2))], hiddenRows: [3, 9], hiddenColumns: [2...4, 250...256]),
            BIFFWorkbookBuilder.Sheet(name: "Hidden", state: 1, cells: [(0, 0, .number(3))]),
            BIFFWorkbookBuilder.Sheet(name: "A chart", kind: 2, cells: [(0, 0, .number(4))]),
            BIFFWorkbookBuilder.Sheet(name: "Very hidden", state: 2),
        ]
        let workbook = try LegacyExcelWorkbook.read(builder.file())
        XCTAssertEqual(workbook.sheets.map(\.name), ["Shown", "Hidden", "Very hidden"], "a chart sheet holds no cells")
        XCTAssertEqual(workbook.sheets.map(\.isHidden), [false, true, true])
        XCTAssertEqual(sheet(workbook, 0)?.hiddenRows, [3, 9])
        XCTAssertEqual(sheet(workbook, 0)?.hiddenColumns, [2...4, 250...255], "a last column past the sheet's is held to it")
        XCTAssertEqual(value(in: sheet(workbook, 1), row: 0, column: 0), .number(3, formatID: 0), "a hidden sheet's cells are still read")
    }

    func testMergedBlocksAreRead() throws {
        let builder = builder(cells: [(0, 0, .text("Merged heading"))], mergedRanges: [(0...0, 0...2), (4...6, 1...1)])
        let merged = sheet(try LegacyExcelWorkbook.read(builder.file()), 0)?.mergedRanges
        XCTAssertEqual(merged, [
            LegacyExcelWorkbook.MergedRange(rows: 0...0, columns: 0...2), LegacyExcelWorkbook.MergedRange(rows: 4...6, columns: 1...1),
        ])
    }

    func testAnEmbeddedChartsRecordsAreNotTheSheetsCells() throws {
        // A chart on a sheet is a substream inside the sheet's: a BOF, the
        // chart's records (here one that looks like a number cell), an EOF.
        let chartNumber = BIFFWorkbookBuilder.record(BIFFRecordType.number, LegacyOfficeBytes.joined(
            LegacyOfficeBytes.u16(7), LegacyOfficeBytes.u16(7), [0, 0], LegacyOfficeBytes.double(99)
        ))
        let afterChart = BIFFWorkbookBuilder.record(BIFFRecordType.number, LegacyOfficeBytes.joined(
            LegacyOfficeBytes.u16(2), LegacyOfficeBytes.u16(0), [0, 0], LegacyOfficeBytes.double(5)
        ))
        let chart = LegacyOfficeBytes.joined(
            BIFFWorkbookBuilder.beginning(version: .biff8, kind: 0x0020), chartNumber,
            BIFFWorkbookBuilder.record(BIFFRecordType.endOfSubstream), afterChart
        )
        let builder = builder(cells: [(0, 0, .number(1))], extraRecords: chart)
        let only = sheet(try LegacyExcelWorkbook.read(builder.file()), 0)
        XCTAssertEqual(only?.rows.map(\.index), [0, 2], "the sheet goes on after the chart's EOF")
        XCTAssertNil(value(in: only, row: 7, column: 7))
    }

    // MARK: - Numbers

    func testAnRKNumberIsAnIntegerOrTheHighBitsOfADoubleDividedBy100WhenItSays() {
        // Bit 1: an integer in the high 30 bits; bit 0: divided by 100.
        XCTAssertEqual(LegacyExcelWorkbook.rkValue(5 << 2 | 0x02), 5)
        XCTAssertEqual(LegacyExcelWorkbook.rkValue(12345 << 2 | 0x03), 123.45)
        XCTAssertEqual(LegacyExcelWorkbook.rkValue(Int(UInt32(bitPattern: -7 << 2)) | 0x02), -7)
        XCTAssertEqual(LegacyExcelWorkbook.rkValue(Int(UInt32(bitPattern: -250 << 2)) | 0x03), -2.5)
        // The high 32 bits of 1.5 and of 100.0, whose low 34 bits are zero.
        XCTAssertEqual(LegacyExcelWorkbook.rkValue(Int(1.5.bitPattern >> 32)), 1.5)
        XCTAssertEqual(LegacyExcelWorkbook.rkValue(Int(100.0.bitPattern >> 32) | 0x01), 1)
    }

    func testRKAndMULRKCellsReadWithTheirFormats() throws {
        var builder = builder(cells: [
            (0, 0, .rk(raw: 42 << 2 | 0x02, format: 1)),
            (1, 3, .multipleRK(raws: [1 << 2 | 0x02, 250 << 2 | 0x03, Int(0.5.bitPattern >> 32)], format: 1)),
        ])
        builder.cellFormats = [0, 4]
        let only = sheet(try LegacyExcelWorkbook.read(builder.file()), 0)
        XCTAssertEqual(value(in: only, row: 0, column: 0), .number(42, formatID: 4))
        XCTAssertEqual(only?.rows.last?.cells, [
            LegacyExcelWorkbook.Cell(column: 3, value: .number(1, formatID: 4)),
            LegacyExcelWorkbook.Cell(column: 4, value: .number(2.5, formatID: 4)),
            LegacyExcelWorkbook.Cell(column: 5, value: .number(0.5, formatID: 4)),
        ])
    }

    // MARK: - Formulas

    func testAFormulaReadsAsTheValueExcelLastCalculated() throws {
        // A shared formula's record may sit between a formula and its string.
        let sharedFormula = BIFFWorkbookBuilder.record(0x04BC, [UInt8](repeating: 0, count: 10))
        var builder = builder(cells: [
            (0, 0, .formulaNumber(13, format: 1)), (0, 1, .formulaText("High water")), (0, 2, .formulaBoolean(true)),
            (0, 3, .formulaError(code: 0x17)), (0, 4, .formulaEmptyText), (0, 5, .formulaText("After a shared formula", recordsBetween: sharedFormula)),
            (1, 0, .formulaText("Ünïcode result — 潮")),
        ])
        builder.cellFormats = [0, 2]
        let only = sheet(try LegacyExcelWorkbook.read(builder.file()), 0)
        XCTAssertEqual(value(in: only, row: 0, column: 0), .number(13, formatID: 2))
        XCTAssertEqual(value(in: only, row: 0, column: 1), .text("High water"))
        XCTAssertEqual(value(in: only, row: 0, column: 2), .boolean(true))
        XCTAssertEqual(value(in: only, row: 0, column: 3), .error("#REF!"))
        XCTAssertNil(value(in: only, row: 0, column: 4), "a formula whose result is empty text is an empty cell")
        XCTAssertEqual(value(in: only, row: 0, column: 5), .text("After a shared formula"))
        XCTAssertEqual(value(in: only, row: 1, column: 0), .text("Ünïcode result — 潮"))
    }

    func testAStringRecordWithNoFormulaBeforeItIsPassedOver() throws {
        let stray = BIFFWorkbookBuilder.record(BIFFRecordType.string, BIFFWorkbookBuilder().string("Stray", lengthWidth: 2))
        let builder = builder(cells: [(0, 0, .number(1))], extraRecords: stray)
        XCTAssertEqual(sheet(try LegacyExcelWorkbook.read(builder.file()), 0)?.rows.count, 1)
    }

    // MARK: - Shared Strings over CONTINUE Records

    /// The strings every continuation test stores: one-byte and two-byte
    /// text, an empty string, formatting runs, and phonetic data.
    private var continuedStrings: [BIFFWorkbookBuilder.SharedString] {
        [
            BIFFWorkbookBuilder.SharedString(text: "Plain harbour text, long enough to be broken"),
            BIFFWorkbookBuilder.SharedString(text: "Wide — 潮汐表 and then plain letters to the end of it"),
            BIFFWorkbookBuilder.SharedString(text: ""),
            BIFFWorkbookBuilder.SharedString(text: "With formatting runs", runCount: 3),
            BIFFWorkbookBuilder.SharedString(text: "漢字 with phonetic data", phonetic: [UInt8](repeating: 0x41, count: 37)),
            BIFFWorkbookBuilder.SharedString(text: "Runs and phonetic both", runCount: 2, phonetic: [UInt8](repeating: 0x42, count: 9)),
            BIFFWorkbookBuilder.SharedString(text: "The last string"),
        ]
    }

    func testSharedStringsBrokenAtEveryRecordLengthReadWhole() throws {
        // Every limit from 16 to 80 bytes puts the breaks at other places:
        // inside one-byte text, inside two-byte text, between a string's
        // header and its characters, inside runs and phonetic data.
        for narrows in [false, true] {
            for limit in 16...80 {
                var builder = BIFFWorkbookBuilder()
                builder.sharedStrings = continuedStrings
                builder.sharedStringRecordLimit = limit
                builder.narrowsContinuedStrings = narrows
                builder.sheets = [BIFFWorkbookBuilder.Sheet(name: "Strings", cells: continuedStrings.indices.map { ($0, 0, .sharedString(index: $0)) })]
                let only = sheet(try LegacyExcelWorkbook.read(builder.file()), 0)
                for (index, string) in continuedStrings.enumerated() {
                    let expected: Value? = string.text.isEmpty ? nil : .text(string.text)
                    XCTAssertEqual(value(in: only, row: index, column: 0), expected, "limit \(limit), narrows \(narrows), string \(index)")
                }
            }
        }
    }

    func testAStringLongerThanOneRecordReadsWhole() throws {
        // 20,000 two-byte characters need five records of 8,224 bytes.
        let long = String(repeating: "潮汐 tide ", count: 2500)
        let workbook = try LegacyExcelWorkbook.read(builder(cells: [(0, 0, .text(long)), (1, 0, .text("after"))]).file())
        XCTAssertEqual(value(in: sheet(workbook, 0), row: 0, column: 0), .text(long))
        XCTAssertEqual(value(in: sheet(workbook, 0), row: 1, column: 0), .text("after"))
    }

    func testASharedStringNumberPastTheTableIsAnEmptyCell() throws {
        let workbook = try LegacyExcelWorkbook.read(builder(cells: [(0, 0, .text("one")), (0, 1, .sharedString(index: 50))]).file())
        XCTAssertEqual(sheet(workbook, 0)?.rows.first?.cells.map(\.column), [0])
    }

    // MARK: - Excel 5 and 95

    func testABIFF5WorkbookReadsItsByteStringsInTheWorkbooksCodePage() throws {
        var builder = BIFFWorkbookBuilder()
        builder.version = .biff5
        builder.codePage = 1251
        builder.formats = [(164, "0.00%")]
        builder.cellFormats = [0, 164]
        // "Прилив" in Windows-1251, as a LABEL record's bytes.
        let cyrillic: [UInt8] = [0xCF, 0xF0, 0xE8, 0xEB, 0xE8, 0xE2]
        let label = BIFFWorkbookBuilder.record(BIFFRecordType.label, LegacyOfficeBytes.joined(
            LegacyOfficeBytes.u16(2), [0, 0, 0, 0], LegacyOfficeBytes.u16(cyrillic.count), cyrillic
        ))
        builder.sheets = [BIFFWorkbookBuilder.Sheet(name: "Feuille", cells: [
            (0, 0, .label("Plain")), (0, 1, .richLabel("Rich text")), (0, 2, .number(0.5, format: 1)),
            (1, 0, .formulaText("Result")), (1, 1, .rk(raw: 3 << 2 | 0x02)),
        ], extraRecords: label)]
        let workbook = try LegacyExcelWorkbook.read(builder.file())
        XCTAssertEqual(workbook.version, .biff5)
        XCTAssertEqual(workbook.sheets.map(\.name), ["Feuille"])
        XCTAssertEqual(workbook.formatCode(for: 164), "0.00%")
        let only = sheet(workbook, 0)
        XCTAssertEqual(value(in: only, row: 0, column: 0), .text("Plain"))
        XCTAssertEqual(value(in: only, row: 0, column: 1), .text("Rich text"))
        XCTAssertEqual(value(in: only, row: 0, column: 2), .number(0.5, formatID: 164))
        XCTAssertEqual(value(in: only, row: 1, column: 0), .text("Result"))
        XCTAssertEqual(value(in: only, row: 1, column: 1), .number(3, formatID: 0))
        XCTAssertEqual(value(in: only, row: 2, column: 0), .text("Прилив"))
    }

    func testAFileWithBothStreamsIsReadFromTheNewer() throws {
        var older = builder(cells: [(0, 0, .label("From Excel 95"))])
        older.version = .biff5
        let newer = builder(cells: [(0, 0, .text("From Excel 97"))])
        var file = CompoundFileBuilder()
        file.streams = [("Book", older.stream().bytes), ("Workbook", newer.stream().bytes)]
        let workbook = try LegacyExcelWorkbook.read(file.build().data)
        XCTAssertEqual(value(in: sheet(workbook, 0), row: 0, column: 0), .text("From Excel 97"))
    }

    // MARK: - Refusals

    func testAnEncryptedWorkbookIsRefusedAsPasswordProtected() {
        var builder = builder(cells: [(0, 0, .text("secret"))])
        builder.isEncrypted = true
        XCTAssertThrowsError(try LegacyExcelWorkbook.read(builder.file())) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }
    }

    // MARK: - Excel's Own Password

    func testRC4GivesThePublishedKeyStreams() {
        // RFC 6229's first vector for a 40-bit key, and the cipher's oldest example.
        var cipher = RC4(key: [0x01, 0x02, 0x03, 0x04, 0x05])
        XCTAssertEqual(cipher.keyStream(16), [
            0xB2, 0x39, 0x63, 0x05, 0xF0, 0x3D, 0xC0, 0x27, 0xCC, 0xC3, 0x52, 0x4A, 0x0A, 0x11, 0x18, 0xA8,
        ])
        var named = RC4(key: Array("Key".utf8))
        XCTAssertEqual(named.process(Array("Plaintext".utf8)), [0xBB, 0xF3, 0x16, 0xE8, 0xD9, 0x40, 0xAF, 0x0A, 0xD3])
        // The key stream goes on where it stopped, and an empty key makes a cipher that never traps.
        var whole = RC4(key: [0x01, 0x02, 0x03, 0x04, 0x05])
        var parts = RC4(key: [0x01, 0x02, 0x03, 0x04, 0x05])
        XCTAssertEqual(parts.keyStream(5) + parts.keyStream(0) + parts.keyStream(27), whole.keyStream(32))
        var keyless = RC4(key: [])
        XCTAssertEqual(keyless.keyStream(4).count, 4)
    }

    func testExcelsOwnPasswordVerifiesAgainstARealWorkbooksVerifier() {
        // The salt, verifier, and verifier hash Excel wrote into a workbook
        // whose structure is protected and which it opens without asking
        // (Apache POI's test file 50833.xls): made by Excel, not by this code.
        let salt: [UInt8] = [0x2C, 0x85, 0x56, 0x09, 0x6F, 0x59, 0xEF, 0x01, 0x80, 0x27, 0x8B, 0xFC, 0xF2, 0xB8, 0xF9, 0x18]
        let verifier: [UInt8] = [0xF7, 0xBB, 0x5C, 0x8C, 0xC6, 0x36, 0xA2, 0xF1, 0x0B, 0xFC, 0x89, 0x6C, 0xFE, 0x0C, 0x7C, 0xC4]
        let hash: [UInt8] = [0xEB, 0xEF, 0xA6, 0xB9, 0xD5, 0xF6, 0xD1, 0xEF, 0xAC, 0x02, 0x98, 0x5A, 0x4C, 0xED, 0x79, 0xA2]
        XCTAssertEqual(LegacyExcelEncryption.defaultPassword, "VelvetSweatshop")
        XCTAssertTrue(LegacyExcelEncryption.verifies(
            password: LegacyExcelEncryption.defaultPassword, salt: salt, encryptedVerifier: verifier, encryptedVerifierHash: hash
        ))
        for wrong in ["velvetsweatshop", "password", ""] {
            XCTAssertFalse(
                LegacyExcelEncryption.verifies(password: wrong, salt: salt, encryptedVerifier: verifier, encryptedVerifierHash: hash), wrong
            )
        }
        XCTAssertFalse(LegacyExcelEncryption.verifies(
            password: LegacyExcelEncryption.defaultPassword, salt: salt.map { $0 ^ 0x01 }, encryptedVerifier: verifier, encryptedVerifierHash: hash
        ), "another salt")
    }

    /// A workbook of two sheets whose stream is several 1,024-byte blocks
    /// long, with every kind of string and number.
    private func severalBlocksBuilder() -> BIFFWorkbookBuilder {
        var builder = BIFFWorkbookBuilder()
        builder.formats = [(164, "yyyy-mm-dd")]
        builder.cellFormats = [0, 164]
        builder.sharedStrings = continuedStrings
        builder.sharedStringRecordLimit = 300
        var cells: [(row: Int, column: Int, cell: BIFFWorkbookBuilder.Cell)] = (0..<120).map { row in
            (row, 0, BIFFWorkbookBuilder.Cell.text("Row \(row) of a protected workbook — 潮"))
        }
        let last: [(row: Int, column: Int, cell: BIFFWorkbookBuilder.Cell)] = [
            (120, 0, .number(45123, format: 1)), (120, 1, .formulaText("A result")), (121, 0, .sharedString(index: 1)),
        ]
        cells += last
        builder.sheets = [
            BIFFWorkbookBuilder.Sheet(name: "Protected", cells: cells),
            BIFFWorkbookBuilder.Sheet(name: "Second 潮", state: 1, cells: [(0, 0, .label("Its own string")), (0, 1, .rk(raw: 6))]),
        ]
        return builder
    }

    func testAWorkbookEncryptedWithExcelsOwnPasswordReadsAsThePlainOne() throws {
        var builder = severalBlocksBuilder()
        let plain = try LegacyExcelWorkbook.read(builder.file())
        XCTAssertGreaterThan(builder.stream().bytes.count, 4 * 1024, "the stream has blocks with keys of their own")
        builder.rc4Password = LegacyExcelEncryption.defaultPassword
        XCTAssertNotEqual(builder.stream().bytes, severalBlocksBuilder().stream().bytes, "the stream is encrypted")
        let read = try LegacyExcelWorkbook.read(builder.file())
        XCTAssertEqual(read, plain)
        XCTAssertEqual(read.sheets.map(\.name), ["Protected", "Second 潮"])
        XCTAssertEqual(value(in: sheet(read, 0), row: 119, column: 0), .text("Row 119 of a protected workbook — 潮"))
        XCTAssertEqual(value(in: sheet(read, 0), row: 120, column: 1), .text("A result"))
    }

    func testAWorkbookEncryptedWithItsOwnersPasswordOrAnotherSchemeIsRefused() {
        var owners = severalBlocksBuilder()
        owners.rc4Password = "harbour"
        var cryptoAPI = severalBlocksBuilder()
        cryptoAPI.rc4Password = LegacyExcelEncryption.defaultPassword
        cryptoAPI.rc4MajorVersion = 2
        for (name, builder) in [("a password of its owner's", owners), ("the CryptoAPI form of RC4", cryptoAPI)] {
            XCTAssertThrowsError(try LegacyExcelWorkbook.read(builder.file()), name) { error in
                XCTAssertTrue(error is PasswordProtectedDocument, "\(name): \(error)")
            }
        }
    }

    func testAnEncryptedStreamCutShortOrChangedEndsWithAWorkbookOrARefusal() {
        var builder = builder(cells: [(0, 0, .text("Protected")), (1, 0, .number(2)), (2, 0, .formulaText("Result"))])
        builder.rc4Password = LegacyExcelEncryption.defaultPassword
        let stream = builder.stream().bytes
        for length in stride(from: 0, to: stream.count, by: 3) {
            assertSurvives(BIFFWorkbookBuilder.file(holding: Array(stream.prefix(length)), named: "Workbook"), "cut at \(length)")
        }
        for position in stream.indices {
            var damaged = stream
            damaged[position] = ~damaged[position]
            assertSurvives(BIFFWorkbookBuilder.file(holding: damaged, named: "Workbook"), "byte \(position)")
        }
    }

    func testAFileThatIsNoWorkbookIsDamage() {
        assertDamaged(Data("Not a compound file at all".utf8), "plain text")
        assertDamaged(BIFFWorkbookBuilder.file(holding: [1, 2, 3], named: "WordDocument"), "no Workbook stream")
        assertDamaged(BIFFWorkbookBuilder.file(holding: [], named: "Workbook"), "an empty stream")
        assertDamaged(BIFFWorkbookBuilder.file(holding: BIFFWorkbookBuilder.record(BIFFRecordType.number, [0, 0]), named: "Workbook"), "no BOF first")
        // A BOF of a worksheet, not of the globals, and one of a version nobody wrote.
        let stream = builder(cells: []).stream().bytes
        assertDamaged(BIFFWorkbookBuilder.file(holding: Data(stream).patched(at: 6, to: 0x0010, width: 2).map { $0 }, named: "Workbook"), "a worksheet first")
        assertDamaged(BIFFWorkbookBuilder.file(holding: Data(stream).patched(at: 4, to: 0x0300, width: 2).map { $0 }, named: "Workbook"), "BIFF3 in a compound file")
    }

    func testASheetWhoseRecordsAreNotWhereTheGlobalsSayIsDamage() throws {
        let built = builder(cells: [(0, 0, .number(1))]).stream()
        let boundSheet = try XCTUnwrap(built.layout.boundSheetOffsets.first)
        // Past the end of the stream, and at a place that holds no BOF record.
        for offset in [built.bytes.count + 100, 0x7FFF_FFFF, 4] {
            let patched = Data(built.bytes).patched(at: boundSheet + 4, to: offset)
            assertDamaged(BIFFWorkbookBuilder.file(holding: patched.map { $0 }, named: "Workbook"), "sheet at \(offset)")
        }
    }

    // MARK: - Limits

    func testASheetIsReadToTheMostCellsAndMarkedCutShort() throws {
        var builder = BIFFWorkbookBuilder()
        builder.sheets = [
            BIFFWorkbookBuilder.Sheet(name: "First", cells: (0..<4).map { ($0, 0, .number(Double($0))) }),
            BIFFWorkbookBuilder.Sheet(name: "Second", cells: (0..<10).map { ($0, 0, .number(Double($0))) }),
            BIFFWorkbookBuilder.Sheet(name: "Third", cells: [(0, 0, .number(1))]),
        ]
        let workbook = try LegacyExcelWorkbook.read(builder.file(), maximumCells: 6)
        XCTAssertEqual(workbook.sheets.map(\.rows.count), [4, 6, 1], "the limit is each sheet's own")
        XCTAssertEqual(workbook.sheets.map(\.isCutShort), [false, true, false])
        // Under the limit, nothing is cut.
        XCTAssertEqual(try LegacyExcelWorkbook.read(builder.file()).sheets.map(\.isCutShort), [false, false, false])
    }

    func testTwoSheetsThatClaimTheSameRecordsReadThemOnce() throws {
        var builder = BIFFWorkbookBuilder()
        builder.sheets = [
            BIFFWorkbookBuilder.Sheet(name: "Real", cells: [(0, 0, .number(1))]),
            BIFFWorkbookBuilder.Sheet(name: "Echo", cells: [(0, 0, .number(2))]),
        ]
        let built = builder.stream()
        let first = try XCTUnwrap(built.layout.sheetOffsets.first)
        let second = try XCTUnwrap(built.layout.boundSheetOffsets.last)
        let patched = Data(built.bytes).patched(at: second + 4, to: first)
        let workbook = try LegacyExcelWorkbook.read(BIFFWorkbookBuilder.file(holding: patched.map { $0 }, named: "Workbook"))
        XCTAssertEqual(workbook.sheets.map(\.rows.count), [1, 0])
    }

    func testSheetsThatAllRunIntoTheSameCellsDoNotEachReadThemWhole() throws {
        // Forty sheets, each beginning at a BOF record of its own that is
        // followed by a record that jumps over the other sheets' beginnings,
        // so that every sheet goes on into the same 200 cells: read by each
        // sheet, a thousand sheets would cost a thousand times the file.
        let sheetCount = 40
        let cellCount = 200
        var builder = BIFFWorkbookBuilder()
        builder.sheets = (0..<sheetCount).map { BIFFWorkbookBuilder.Sheet(name: "Sheet \($0)") }
        let built = builder.stream()
        let beginning = BIFFWorkbookBuilder.beginning(version: .biff8, kind: 0x0010)
        // A beginning and the 4-byte header of its jump.
        let pairLength = beginning.count + 4
        var added: [UInt8] = []
        for position in 0..<sheetCount {
            added += beginning
            // A record no reader knows, as long as the beginnings after it.
            added += LegacyOfficeBytes.u16(0x0FFF) + LegacyOfficeBytes.u16((sheetCount - 1 - position) * pairLength)
        }
        var cellBytes = 0
        for row in 0..<cellCount {
            let cell = BIFFWorkbookBuilder.record(BIFFRecordType.number, LegacyOfficeBytes.joined(
                LegacyOfficeBytes.u16(row), LegacyOfficeBytes.u16(0), LegacyOfficeBytes.u16(0), LegacyOfficeBytes.double(Double(row))
            ))
            cellBytes += cell.count
            added += cell
        }
        added += BIFFWorkbookBuilder.record(BIFFRecordType.endOfSubstream)
        var stream = Data(built.bytes + added)
        for (position, boundSheet) in built.layout.boundSheetOffsets.enumerated() {
            stream = stream.patched(at: boundSheet + 4, to: built.bytes.count + position * pairLength)
        }

        let workbook = try LegacyExcelWorkbook.read(BIFFWorkbookBuilder.file(holding: stream.map { $0 }, named: "Workbook"))
        XCTAssertEqual(workbook.sheets.count, sheetCount)
        XCTAssertEqual(workbook.sheets.first?.rows.count, cellCount, "the first sheet is read whole")
        // The sheets together walk no more than twice the stream.
        let cellsRead = workbook.sheets.map(\.rows.count).reduce(0, +)
        XCTAssertLessThanOrEqual(cellsRead * (cellBytes / cellCount), 2 * stream.count)
        XCTAssertLessThan(cellsRead, sheetCount * cellCount / 4)
        // The sheets the allowance did not reach are empty, and say they were cut.
        XCTAssertTrue(workbook.sheets.suffix(sheetCount / 2).allSatisfy { $0.rows.isEmpty && $0.isCutShort })
    }

    func testSharedStringsPastTheMostAreNotKeptAndTheirCellsAreEmpty() throws {
        // An empty string is 3 bytes in the file and 16 in memory: a 64 MB
        // file could claim 21 million of them.
        let file = builder(cells: [(0, 0, .text("one")), (0, 1, .text("two")), (0, 2, .text("three"))]).file()
        XCTAssertEqual(
            sheet(try LegacyExcelWorkbook.read(file, maximumSharedStrings: 2), 0)?.rows.first?.cells.map(\.value), [.text("one"), .text("two")]
        )
        XCTAssertEqual(sheet(try LegacyExcelWorkbook.read(file), 0)?.rows.first?.cells.count, 3, "under the limit, every string is kept")
    }

    func testMergedBlocksPastTheSheetWritersLimitAreNotKept() throws {
        // A block is 8 bytes in the file and 32 in memory, and the sheet
        // writer keeps no more than its limit of them.
        // Five blocks of two rows and two columns, one under another.
        var blocks: [(rows: ClosedRange<Int>, columns: ClosedRange<Int>)] = []
        for block in 0..<5 {
            let firstRow = block * 2
            blocks.append((rows: firstRow...firstRow + 1, columns: 0...1))
        }
        let file = builder(cells: [(0, 0, .number(1))], mergedRanges: blocks).file()
        var limits = SheetLimits()
        limits.mergedRanges = 2
        let limited = try SheetLimits.$current.withValue(limits) { try LegacyExcelWorkbook.read(file) }
        XCTAssertEqual(sheet(limited, 0)?.mergedRanges.map(\.rows), [0...1, 2...3])
        XCTAssertEqual(sheet(try LegacyExcelWorkbook.read(file), 0)?.mergedRanges.count, 5)
    }

    func testRunsOfHiddenColumnsPastOneForEachColumnAreNotKept() throws {
        // Three hundred records that hide column D again and again.
        var builder = BIFFWorkbookBuilder()
        builder.sheets = [BIFFWorkbookBuilder.Sheet(name: "Tides", cells: [(0, 0, .number(1))], hiddenColumns: (0..<300).map { _ in 3...3 })]
        let workbook = try LegacyExcelWorkbook.read(builder.file())
        XCTAssertEqual(sheet(workbook, 0)?.hiddenColumns.count, LegacyExcelWorkbook.maximumHiddenColumnRuns)
        XCTAssertEqual(sheet(workbook, 0)?.hiddenColumns.first, 3...3)
    }

    func testASharedStringCountThatClaimsBillionsReadsTheStringsThereAre() throws {
        let built = builder(cells: [(0, 0, .text("one")), (0, 1, .text("two"))]).stream()
        // The SST record follows the one BOUNDSHEET record; its counts are its first eight bytes.
        let boundSheet = try XCTUnwrap(built.layout.boundSheetOffsets.first)
        let stream = BIFFRecordStream(bytes: OLEBytes(built.bytes))
        let sharedStrings = try XCTUnwrap(try stream.record(at: try XCTUnwrap(try stream.record(at: boundSheet)).nextOffset))
        XCTAssertEqual(sharedStrings.type, BIFFRecordType.sharedStrings)
        let patched = Data(built.bytes).patched(at: sharedStrings.dataOffset + 4, to: 0xFFFF_FFFF)
        let workbook = try LegacyExcelWorkbook.read(BIFFWorkbookBuilder.file(holding: patched.map { $0 }, named: "Workbook"))
        XCTAssertEqual(sheet(workbook, 0)?.rows.first?.cells.map(\.value), [.text("one"), .text("two")])
    }

    // MARK: - Hostile Files

    /// A workbook with every record the reader acts on.
    private func everyRecordStream() -> [UInt8] {
        var builder = BIFFWorkbookBuilder()
        builder.formats = [(164, "yyyy-mm-dd")]
        builder.cellFormats = [0, 164]
        builder.codePage = 1200
        builder.sharedStrings = continuedStrings
        builder.sharedStringRecordLimit = 40
        builder.sheets = [
            BIFFWorkbookBuilder.Sheet(name: "One", cells: [
                (0, 0, .text("Text")), (0, 1, .label("Label")), (0, 2, .richLabel("Rich")), (1, 0, .number(1.5, format: 1)),
                (1, 1, .rk(raw: 6)), (1, 2, .multipleRK(raws: [10, 14, 18])), (2, 0, .boolean(true)), (2, 1, .error(code: 7)),
                (3, 0, .formulaNumber(2)), (3, 1, .formulaText("Result — 潮")), (3, 2, .formulaError(code: 0x24)), (4, 0, .sharedString(index: 1)),
            ], hiddenRows: [2], hiddenColumns: [1...1], mergedRanges: [(0...1, 0...1)]),
            BIFFWorkbookBuilder.Sheet(name: "Two", state: 1, cells: [(0, 0, .text("Hidden"))]),
        ]
        return builder.stream().bytes
    }

    func testAStreamCutShortAnywhereEndsWithAWorkbookOrDamage() {
        let stream = everyRecordStream()
        for length in 0..<stream.count {
            assertSurvives(BIFFWorkbookBuilder.file(holding: Array(stream.prefix(length)), named: "Workbook"), "cut at \(length)")
        }
    }

    func testAStreamWithAnyByteChangedEndsWithAWorkbookOrARefusal() {
        let stream = everyRecordStream()
        // Each byte in turn becomes 0xFF, then 0x00, then is flipped: lengths
        // grow past the stream, counts claim what is not there, offsets move.
        for position in stream.indices {
            for change in 0..<3 {
                var damaged = stream
                damaged[position] = change == 0 ? 0xFF : change == 1 ? 0x00 : ~damaged[position]
                assertSurvives(BIFFWorkbookBuilder.file(holding: damaged, named: "Workbook"), "byte \(position), change \(change)")
            }
        }
    }

    func testRecordsWithTheirDataCutToEveryLengthAreSurvived() {
        // Each cell record alone in a sheet, its data cut to every length
        // from nothing to whole: a record too short for its fields is passed over.
        let samples: [BIFFWorkbookBuilder.Cell] = [
            .text("Text"), .label("Label"), .richLabel("Rich"), .number(1), .rk(raw: 6), .multipleRK(raws: [10, 14]),
            .boolean(true), .formulaNumber(2), .formulaText("Result"),
        ]
        for (index, sample) in samples.enumerated() {
            let whole = builder(cells: [(0, 0, sample)])
            let records = whole.stream()
            guard let sheetOffset = records.layout.sheetOffsets.first else { return XCTFail("no sheet") }
            let stream = BIFFRecordStream(bytes: OLEBytes(records.bytes))
            // The cell's record is the one after the sheet's BOF.
            guard let beginning = try? stream.record(at: sheetOffset), let cell = try? stream.record(at: beginning.nextOffset) else {
                return XCTFail("no cell record for sample \(index)")
            }
            for length in 0..<cell.length {
                var cut = Array(records.bytes.prefix(cell.dataOffset - 2)) + LegacyOfficeBytes.u16(length)
                cut += records.bytes[cell.dataOffset..<cell.dataOffset + length]
                cut += records.bytes[cell.nextOffset...]
                assertSurvives(BIFFWorkbookBuilder.file(holding: cut, named: "Workbook"), "sample \(index) cut to \(length)")
            }
        }
    }

    // MARK: - Cancelling

    func testTheReadingAsksWhetherItWasCancelledAndStopsWhenToldTo() {
        struct Stopped: Error {}
        let file = builder(cells: (0..<9000).map { ($0 % 60000, 0, .number(1)) }).file()
        var asks = 0
        XCTAssertNoThrow(try LegacyExcelWorkbook.read(file) { asks += 1 })
        XCTAssertGreaterThanOrEqual(asks, 3, "at the start, and every few thousand records")
        XCTAssertThrowsError(try LegacyExcelWorkbook.read(file) { throw Stopped() }) { error in
            XCTAssertTrue(error is Stopped, "\(error)")
        }
    }
}
