import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// An Excel 97-2003 workbook as a book's text (FMT57): `LegacyExcelSheets`
/// feeds the values `LegacyExcelWorkbookReader` reads to the writer and the
/// number formats every spreadsheet reader uses, on the samples
/// `xls/harbour-log.xls` and `xls/excel95-ledger.xls`
/// (`Scripts/make-legacy-office-samples.py`) and on workbooks built in code.
///
/// A number's words are the shared formatter's (`SheetCellFormatter`, whose
/// own tests pin them); these tests pin that each number reaches it with
/// the format code and the date system its workbook gives it.
final class LegacyExcelSheetsTests: XCTestCase {

    // MARK: - Helpers

    /// The Markdown the writer makes of sheets given as a name and rows of
    /// cells: a heading, then a paragraph for each row.
    private func expectedMarkdown(_ sheets: [(name: String, rows: [[String]])]) -> String {
        sheets.flatMap { sheet in
            ["# " + MarkdownLiteral.escaped(sheet.name)]
                + sheet.rows.map { MarkdownLiteral.escaped($0.joined(separator: SheetBookWriter.cellSeparator)) }
        }.joined(separator: "\n\n")
    }

    /// The bytes of the sample at `path`.
    private func sample(_ path: String) throws -> Data {
        try Data(contentsOf: try formatSampleURL(path))
    }

    /// A workbook with one sheet named "Tides" that holds `cells` and its merged blocks.
    private func builder(
        cells: [(row: Int, column: Int, cell: BIFFWorkbookBuilder.Cell)],
        mergedRanges: [(rows: ClosedRange<Int>, columns: ClosedRange<Int>)] = []
    ) -> BIFFWorkbookBuilder {
        BIFFWorkbookBuilder.oneSheet(cells: cells, mergedRanges: mergedRanges)
    }

    // MARK: - The Samples

    /// Both old Excel layouts carry printed words. A custom view must
    /// not replace them, and neither record should alter a cell.
    func testPrintMarginsInBothExcelLayouts() throws {
        for version in [LegacyExcelWorkbook.Version.biff5, .biff8] {
            var report = BIFFWorkbookBuilder()
            report.version = version
            report.codePage = 1252
            let width = version == .biff8 ? 2 : 1
            let header = report.string("&LBookings && enquiries&R18 May", lengthWidth: width)
            let covered = report.string("Private", lengthWidth: width)
            let footer = report.string("&CCafé&R&P", lengthWidth: width)
            let settings = LegacyOfficeBytes.joined([0, 0, 0, 0], [8, 0], [0, 0, 0, 0], [0x80, 0])
            let records = LegacyOfficeBytes.joined(
                BIFFWorkbookBuilder.record(0x0014, header), BIFFWorkbookBuilder.record(0x0015, footer),
                BIFFWorkbookBuilder.record(0x00A1, settings), BIFFWorkbookBuilder.record(0x01AA),
                BIFFWorkbookBuilder.record(0x0014, covered), BIFFWorkbookBuilder.record(0x01AB)
            )
            report.sheets = [.init(name: "Visits", cells: [(0, 0, .label("Seats"))], extraRecords: records)]
            let file = report.file()
            XCTAssertEqual(try LegacyExcelSheets.markdown(of: file), expectedMarkdown([("Visits", [["Seats"]])]))
            let marked = try MarginReading.$current.withValue(.headersAndFooters) { try LegacyExcelSheets.markdown(of: file) }
            XCTAssertEqual(marked, expectedMarkdown([("Visits", [
                ["Header: Bookings & enquiries, 18 May"], ["Footer: Café"], ["Page 8"], ["Seats"],
            ])]))
        }
    }

    /// HeaderFooter's four length fields describe only the strings with
    /// text. The first header comes before the ordinary and even ones.
    func testFirstAndEvenPrintMarginsInExcel97() throws {
        var report = BIFFWorkbookBuilder()
        let extra = LegacyOfficeBytes.joined(
            [0x9C, 0x08], [UInt8](repeating: 0, count: 26), [3, 0], [4, 0, 0, 0, 5, 0, 0, 0],
            report.string("Even", lengthWidth: 2), report.string("First", lengthWidth: 2)
        )
        let records = BIFFWorkbookBuilder.record(0x0014, report.string("Odd", lengthWidth: 2))
            + BIFFWorkbookBuilder.record(0x089C, extra)
        report.sheets = [.init(name: "Seats", cells: [(0, 0, .label("Row one"))], extraRecords: records)]
        let marked = try MarginReading.$current.withValue(.headersAndFooters) { try LegacyExcelSheets.markdown(of: report.file()) }
        XCTAssertEqual(marked, expectedMarkdown([("Seats", [
            ["Header: First"], ["Header: Odd"], ["Header: Even"], ["Row one"],
        ])]))
    }

    func testTheSampleReadsASheetToAHeadingAndARowToAParagraph() throws {
        let formatter = SheetCellFormatter(epoch: .year1900)
        let shortDate = SheetNumberFormats.builtInCode(14)
        let percent = SheetNumberFormats.builtInCode(10)
        let decimals = SheetNumberFormats.builtInCode(2)
        let longNote = (1...300).map { "Berth \($0) was sounded at low water and found clear of weed and silt." }.joined(separator: " ")
        let july16 = formatter.text(of: 45123, formatCode: shortDate)

        // Each row is typed on its own line, so the compiler has one small list to solve at a time.
        // A merged heading is read once, as a row of one cell.
        let heading: [String] = ["Harbour log, autumn soundings"]
        // The hidden column, the keeper's code, is left out of every row.
        let names: [String] = ["Berth", "Depth in metres", "Sounded on", "Checked", "Share of quay", "Remarks"]
        let alder: [String] = [
            "Alder Quay", formatter.text(of: 4.25, formatCode: decimals), july16, "true",
            formatter.text(of: 0.255, formatCode: percent), "Weed on the lower steps",
        ]
        // A date by a format the file defines; the row ends at its last cell with words.
        let mole: [String] = [
            "Mole Stairs", formatter.text(of: 3.1, formatCode: decimals), formatter.text(of: 45200, formatCode: "dddd, mmmm d, yyyy"),
            "false", formatter.text(of: 0.5, formatCode: percent),
        ]
        // The hidden row 5 is not read. An empty cell keeps its place.
        let oldSlip: [String] = [
            "Old Slip", formatter.text(of: 6, formatCode: decimals), formatter.text(of: 45291, formatCode: shortDate), "#DIV/0!", "", longNote,
        ]
        // Formulas, by the values Excel last calculated.
        let total: [String] = ["Total", formatter.text(of: 13.35, formatCode: decimals), "", "true", "#N/A", "Deepest: Old Slip"]
        let next: [String] = [formatter.text(of: 0.5625, formatCode: SheetNumberFormats.builtInCode(18)), "next sounding"]
        let log: [[String]] = [heading, names, alder, mole, oldSlip, total, next]
        // The hidden sheet "Scratch" is not read.
        let tides: [[String]] = [
            ["Port", "High water", "潮位"],
            ["Später Hafen", formatter.general(1234567.891), formatter.general(-7)],
        ]
        XCTAssertEqual(
            try LegacyExcelSheets.markdown(of: try sample("xls/harbour-log.xls")),
            expectedMarkdown([("Harbour log", log), ("Tides 潮", tides)])
        )
        // A date is read as a date, never as its count of days.
        XCTAssertTrue(july16.contains("2023") || july16.contains("23"), july16)
        XCTAssertFalse(july16.contains("45123"), july16)
    }

    func testTheExcel95SampleReadsItsByteStringsAndItsOwnFormat() throws {
        let formatter = SheetCellFormatter(epoch: .year1900)
        let pounds = "\"£\"#,##0.00"
        XCTAssertEqual(try LegacyExcelSheets.markdown(of: try sample("xls/excel95-ledger.xls")), expectedMarkdown([
            ("Ledger", [
                ["Café ledger"],
                ["Item", "Price", "Paid"],
                ["Crème brûlée", formatter.text(of: 6.5, formatCode: pounds), "true"],
                ["Smörgås", formatter.text(of: 12.5, formatCode: pounds), "owed — £12.50"],
            ]),
        ]))
    }

    func testTheSamplesNamesAreItsSummaryInformations() throws {
        let names = LegacyOfficeNames.names(in: try sample("xls/harbour-log.xls"))
        XCTAssertEqual(names.title, "Harbour log")
        XCTAssertEqual(names.author, "Ilse Varga")
        // A workbook without the stream, and a file that is no compound file, name nothing.
        XCTAssertEqual(LegacyOfficeNames.names(in: try sample("xls/excel95-ledger.xls")).title, "")
        XCTAssertEqual(LegacyOfficeNames.names(in: Data("plain".utf8)).author, "")
    }

    // MARK: - The Book

    func testTheSampleImportsAsASpreadsheetWithASheetToAHeading() throws {
        let imported = try importedForTest(try copyOfFormatSample("xls/harbour-log.xls"))
        XCTAssertEqual(imported.book.format, .spreadsheet)
        XCTAssertEqual(imported.book.title, "Harbour log")
        XCTAssertEqual(imported.book.author, "Ilse Varga")

        let content = try openedContent(of: imported.book)
        XCTAssertEqual(headingLines(of: content), ["1: Harbour log", "1: Tides 潮"], "a hidden sheet is no heading")
        let text = allText(of: content)
        // What is read, in the order it is read.
        var searchFrom = text.startIndex
        for words in [
            "Harbour log, autumn soundings", "Berth, Depth in metres, Sounded on, Checked, Share of quay, Remarks",
            "Alder Quay, ", "Weed on the lower steps", "Mole Stairs, ", "Old Slip, ", "#DIV/0!, , Berth 1 was sounded",
            "Deepest: Old Slip", "next sounding", "Port, High water, 潮位", "Später Hafen, ",
        ] {
            guard let found = text.range(of: words, range: searchFrom..<text.endIndex) else {
                XCTFail("\"\(words)\" is missing, or out of order, in: \(text.prefix(1500))")
                continue
            }
            searchFrom = found.upperBound
        }
        // What is left out: the hidden row, the hidden column, the hidden sheet, and a date's count of days.
        for words in ["Scratch row", "K-17", "Keeper's code", "A hidden sheet's words", "45123"] {
            XCTAssertFalse(text.contains(words), "\"\(words)\" should not be read")
        }
    }

    func testAWorkbookThatNamesNoTitleIsListedByItsFilesName() throws {
        let imported = try importedForTest(try copyOfFormatSample("xls/excel95-ledger.xls"))
        XCTAssertEqual(imported.book.format, .spreadsheet)
        XCTAssertEqual(imported.book.title, "excel95-ledger")
        XCTAssertEqual(headingLines(of: try openedContent(of: imported.book)), ["1: Ledger"])
    }

    func testEveryExcel97ExtensionIsASpreadsheetWithADocumentType() throws {
        for name in ["log.xls", "template.xlt", "LOUD.XLS"] {
            XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Users/reader/\(name)")), .spreadsheet, name)
        }
        for fileExtension in ["xls", "xlt"] {
            let type = try XCTUnwrap(documentType(listing: fileExtension), fileExtension)
            XCTAssertEqual(type["CFBundleTypeName"] as? String, "Excel 97-2003 Workbook (XLS)")
            XCTAssertEqual(type["CFBundleTypeRole"] as? String, "Viewer")
            XCTAssertEqual(type["LSHandlerRank"] as? String, "Alternate")
            XCTAssertEqual(type["LSItemContentTypes"] as? [String], ["com.microsoft.excel.xls", "com.microsoft.excel.xlt"])
        }
    }

    func testTheSpreadsheetReaderRefusesALockedOrUnreadableCompoundFileInItsOwnWords() throws {
        var locked = builder(cells: [(0, 0, .text("secret"))])
        locked.isEncrypted = true
        let folder = try makeSandboxDirectory("LegacyExcel")
        let lockedURL = folder.appendingPathComponent("locked.xls")
        try locked.file().write(to: lockedURL)
        XCTAssertThrowsError(try SpreadsheetReader.extractMarkdown(from: lockedURL)) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }
        // A Word document's compound file under a workbook's name.
        let wordURL = folder.appendingPathComponent("word.xls")
        try BIFFWorkbookBuilder.file(holding: [1, 2, 3, 4], named: "WordDocument").write(to: wordURL)
        XCTAssertThrowsError(try SpreadsheetReader.extractMarkdown(from: wordURL)) { error in
            XCTAssertTrue(error is SheetReadError, "\(error)")
        }
        let names = try SpreadsheetReader.readMetadata(from: wordURL)
        XCTAssertNil(names.title, "reading names never fails")
        XCTAssertNil(names.author)
    }

    // MARK: - Dates

    func testADateIsCountedFromTheWorkbooksOwnFirstDay() throws {
        var builder = builder(cells: [(0, 0, .number(35064, format: 1))])
        builder.cellFormats = [0, 14]
        let code = SheetNumberFormats.builtInCode(14)
        let from1900 = SheetCellFormatter(epoch: .year1900).text(of: 35064, formatCode: code)
        let from1904 = SheetCellFormatter(epoch: .year1904).text(of: 35064, formatCode: code)
        XCTAssertNotEqual(from1900, from1904, "the same count of days is another day in the other system")

        XCTAssertEqual(try LegacyExcelSheets.markdown(of: builder.file()), expectedMarkdown([("Tides", [[from1900]])]))
        builder.uses1904Dates = true
        XCTAssertEqual(try LegacyExcelSheets.markdown(of: builder.file()), expectedMarkdown([("Tides", [[from1904]])]))
    }

    // MARK: - What Is Left Out

    func testHiddenSheetsRowsAndColumnsAreLeftOutAndEmptySheetsHaveNoHeading() throws {
        var builder = BIFFWorkbookBuilder()
        builder.sheets = [
            BIFFWorkbookBuilder.Sheet(
                name: "Shown", cells: [(0, 0, .text("a")), (0, 1, .text("hidden column")), (0, 2, .text("c")), (1, 0, .text("hidden row")), (2, 0, .text("d"))],
                hiddenRows: [1], hiddenColumns: [1...1]
            ),
            BIFFWorkbookBuilder.Sheet(name: "Hidden", state: 1, cells: [(0, 0, .text("hidden sheet"))]),
            BIFFWorkbookBuilder.Sheet(name: "Empty"),
            BIFFWorkbookBuilder.Sheet(name: "Very hidden", state: 2, cells: [(0, 0, .text("very hidden sheet"))]),
            BIFFWorkbookBuilder.Sheet(name: "Last", cells: [(4, 3, .text("z"))]),
        ]
        XCTAssertEqual(try LegacyExcelSheets.markdown(of: builder.file()), expectedMarkdown([
            ("Shown", [["a", "c"], ["d"]]),
            ("Last", [["", "", "", "z"]]),
        ]))
    }

    func testACoveredCellOfAMergedBlockIsNotReadAgain() throws {
        // Excel keeps a merged block's value in its first cell; a file from
        // another program may repeat it in the cells the block covers.
        let builder = builder(
            cells: [(0, 0, .text("Heading")), (0, 1, .text("Heading")), (1, 0, .text("Heading")), (1, 2, .text("beside"))],
            mergedRanges: [(0...1, 0...1)]
        )
        XCTAssertEqual(try LegacyExcelSheets.markdown(of: builder.file()), expectedMarkdown([("Tides", [["Heading"], ["", "", "beside"]])]))
    }

    // MARK: - Limits

    func testASheetCutAtTheReadersLimitEndsWithTheSentenceThatSaysSo() throws {
        let file = builder(cells: (0..<10).map { ($0, 0, .text("row \($0 + 1)")) }).file()
        var rows: [[String]] = (1...6).map { ["row \($0)"] }
        rows.append([SheetBookWording.rowLimitNotice(rows: 6)])
        XCTAssertEqual(try LegacyExcelSheets.markdown(of: file, maximumCells: 6), expectedMarkdown([("Tides", rows)]))
    }

    func testASheetPastTheWritersRowLimitEndsWithTheWritersOwnSentenceOnce() throws {
        let file = builder(cells: (0..<10).map { ($0, 0, .text("row \($0 + 1)")) }).file()
        var limits = SheetLimits.standard
        limits.rowsPerSheet = 4
        var rows: [[String]] = (1...4).map { ["row \($0)"] }
        rows.append([SheetBookWording.rowLimitNotice(rows: 4)])
        let expected = expectedMarkdown([("Tides", rows)])
        // The writer's limit comes first, and then the reader's adds nothing.
        // (An assertion's `try` makes the closure around it a throwing one.)
        try SheetLimits.$current.withValue(limits) {
            XCTAssertEqual(try LegacyExcelSheets.markdown(of: file, maximumCells: 8), expected)
        }
    }

    // MARK: - Refusals

    func testAWorkbookSavedWithAPasswordIsRefusedInThePasswordsWords() {
        var builder = builder(cells: [(0, 0, .text("secret"))])
        builder.isEncrypted = true
        XCTAssertThrowsError(try LegacyExcelSheets.markdown(of: builder.file())) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }
    }

    func testTheProtectedSampleIsDecryptedAndRead() throws {
        // The sample is encrypted by the script's own RC4 and MD5, not by
        // the app's, and macOS's own importer reads its text too.
        let formatter = SheetCellFormatter(epoch: .year1900)
        let keepers = ["Ilse Varga", "Tomasz Wrona", "Odile Ferrand", "Später — 潮"]
        var rows = [["Watch", "Keeper", "Hours"]]
        for row in 1...40 {
            rows.append(["Watch \(row) at the harbour mouth light", keepers[row % keepers.count], formatter.general(Double(row) * 0.25)])
        }
        rows.append(["Hours in all", "", formatter.general(205)])
        XCTAssertEqual(try LegacyExcelSheets.markdown(of: try sample("xls/protected-rota.xls")), expectedMarkdown([("Rota", rows)]))
    }

    func testAWorkbookExcelEncryptedWithItsOwnPasswordIsReadLikeAnyOther() throws {
        // A workbook whose structure is protected is encrypted with a
        // password Excel never asks for: to its reader it is not locked.
        var builder = builder(cells: [(0, 0, .text("Berth")), (0, 1, .text("Depth")), (1, 0, .text("Alder Quay")), (1, 1, .number(4.25))])
        let plain = try LegacyExcelSheets.markdown(of: builder.file())
        builder.rc4Password = LegacyExcelEncryption.defaultPassword
        XCTAssertEqual(try LegacyExcelSheets.markdown(of: builder.file()), plain)
        XCTAssertEqual(plain, expectedMarkdown([("Tides", [["Berth", "Depth"], ["Alder Quay", SheetCellFormatter().general(4.25)]])]))

        // With a password of its owner's it is refused in the password's words.
        builder.rc4Password = "harbour"
        XCTAssertThrowsError(try LegacyExcelSheets.markdown(of: builder.file())) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }
    }

    func testAFileThatIsNoWorkbookIsRefusedAsNoSpreadsheet() throws {
        let cut = Array(builder(cells: [(0, 0, .text("cut"))]).stream().bytes.prefix(30))
        for (name, data) in [
            ("a Word document's compound file", BIFFWorkbookBuilder.file(holding: [1, 2, 3, 4], named: "WordDocument")),
            ("a workbook cut inside its first records", BIFFWorkbookBuilder.file(holding: cut, named: "Workbook")),
            ("plain text", Data("Berth,Depth\nAlder Quay,4.2\n".utf8)),
        ] {
            XCTAssertThrowsError(try LegacyExcelSheets.markdown(of: data), name) { error in
                XCTAssertTrue(error is SheetReadError, "\(name): \(error)")
            }
        }
    }
}
