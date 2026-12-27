import XCTest
import UniformTypeIdentifiers
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The spreadsheet samples of `TestData/format-samples` (written by
/// `Scripts/make-sheet-samples.py` and the research of October 17), read by
/// the readers and imported end to end, as Open Book imports them (FMT35,
/// FMT36, FMT15): what a listener hears of each, its headings, its names,
/// its refusals word for word, and a workbook with a password.
final class SheetSampleImportTests: XCTestCase {

    // MARK: - Helpers

    /// The lines of the sample at `path` as its reader writes them.
    private func lines(ofSample path: String) throws -> [String] {
        let url = try copyOfFormatSample(path)
        guard BookFormat.detect(from: url) == .csv else { return try sheetLines(of: url) }
        let text = try TextFileDecoder.readText(at: url, format: .csv)
        return try delimitedLines(text, fileExtension: url.pathExtension)
    }

    /// What a listener hears of an imported book: every line of its text.
    private func heardLines(of book: Book) throws -> [String] {
        try openedContent(of: book).chapters.flatMap { $0.text.components(separatedBy: "\n") }.filter { !$0.isEmpty }
    }

    /// The book the sample at `path` imports as, read in English.
    private func imported(_ path: String) throws -> Book {
        try inEnglish { try importedForTest(copyOfFormatSample(path)).book }
    }

    /// The ledger workbook's lines, but for the one whose date has a time,
    /// whose joining words are the system's.
    private let ledgerLines = [
        "# Ledger",
        "Quarterly ledger of the Harbour Lending Library",
        "Date, Entry, Amount, Share, Shelf",
        "March 5, 2024, Rope, 40 metres, € 1,234.50, 12.50%, 00042",
        "Saturday, March 9, 2024, Binding thread, € 3.20, , Line one Line two",
        "# Checks & times",
        "Entry, Checked, Opened",
        "Reading room, true, 9:00 AM",
        "Map drawer, false, 26:15:00",
        "Reading room total, 3, #DIV/0!",
    ]

    /// Checks the ledger workbook's lines: the row with a date and a time
    /// by its halves, and every other line word for word.
    private func assertLedger(_ lines: [String], _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let timed = lines.filter { $0.contains("Lamp oil") }
        XCTAssertEqual(timed.count, 1, "\(what): \(lines)", file: file, line: line)
        if let row = timed.first {
            XCTAssertTrue(row.hasPrefix("March 7, 2024"), "\(what): \(row)", file: file, line: line)
            XCTAssertTrue(row.hasSuffix("1:30 PM, Lamp oil, -€ 18.00, 50.00%, 00007"), "\(what): \(row)", file: file, line: line)
            XCTAssertFalse(row.contains("RAMPU"), "the phonetic guide is not read", file: file, line: line)
        }
        XCTAssertEqual(lines.filter { !$0.contains("Lamp oil") }, ledgerLines, what, file: file, line: line)
    }

    // MARK: - What the readers make of the samples

    /// The first Excel sample: two sheets, shared and inline strings,
    /// booleans, a cached formula value, and gaps.
    func testTheInventoryWorkbook() throws {
        XCTAssertEqual(try lines(ofSample: "xlsx/inventory.xlsx"), [
            "# Supplies", "Item, Count, Needs a refill", "Pens, 12, true", "Notebooks, 30, false", "Total, 42",
            "# Café menu", "Café, Pens", "Café, , 3.5",
        ])
    }

    /// The ledger workbook, and its macro-enabled and template forms, which
    /// read the same: nothing of a hidden sheet, row, or column, of an empty
    /// sheet, or of the macro part is read.
    func testTheLedgerWorkbookInItsThreeForms() throws {
        for sample in ["xlsx/ledger.xlsx", "xlsm/ledger.xlsm", "xltx/ledger.xltx"] {
            let read = try lines(ofSample: sample)
            assertLedger(read, sample)
            let all = read.joined(separator: "\n")
            for hidden in ["A secret", "Not for the listener", "Internal code", "Hidden notes", "Sheet4", "never opened"] {
                XCTAssertFalse(all.contains(hidden), "\(sample) reads \"\(hidden)\"")
            }
        }
    }

    /// A workbook that counts its dates from 1904.
    func testTheWorkbookThatCountsFrom1904() throws {
        XCTAssertEqual(try lines(ofSample: "xlsx/dates1904.xlsx"), ["# Tides", "High tide, March 5, 2024"])
    }

    /// The OpenDocument samples, and the flat form, which reads the same.
    func testTheOpenDocumentSpreadsheets() throws {
        XCTAssertEqual(try lines(ofSample: "ods/inventory.ods"), [
            "# Supplies", "Item, Count", "Pens, 12", "Notebooks", "Notebooks", "# Café menu", "Café, Tea",
        ])
        for sample in ["ods/ledger.ods", "fods/ledger.fods"] {
            let read = try lines(ofSample: sample)
            let timed = read.filter { $0.contains("Lamp oil") }
            XCTAssertEqual(timed.count, 1, "\(sample): \(read)")
            XCTAssertTrue(timed.first?.hasPrefix("March 7, 2024") == true, "\(sample): \(timed)")
            XCTAssertTrue(timed.first?.hasSuffix("1:30 PM, Lamp oil, -18, 50%") == true, "\(sample): \(timed)")
            XCTAssertEqual(read.filter { !$0.contains("Lamp oil") }, [
                "# Ledger",
                "Quarterly ledger of the Harbour Lending Library",
                "Date, Entry, Amount, Share",
                "March 5, 2024, Rope, 40 metres, 1.234,50 €, 12,5 %",
                "Binding thread", "Binding thread",
                "09:00, true, 26:15:30",
                "# Café menu", "Tea, 2.50",
            ], sample)
            let all = read.joined(separator: "\n")
            for hidden in ["A secret", "Not for the listener", "Internal code", "Hidden notes", "Ask the chandler"] {
                XCTAssertFalse(all.contains(hidden), "\(sample) reads \"\(hidden)\"")
            }
        }
    }

    /// The delimited samples: commas with quoted fields, tabs, semicolons
    /// behind a byte-order mark, pipes named by a sep= line, and Windows-1252.
    func testTheDelimitedSamples() throws {
        let books = [
            "Title, Author, Year, Notes",
            "Ferries, Tides and Timetables, Odile Banerjee, 2019, Plain note",
            "The Salt Ledger, Ruairi Okonkwo-Lund, 2021, Two lines: the second is here",
        ]
        XCTAssertEqual(try lines(ofSample: "csv/books.csv"), books + ["Café Encyclopædia, Íñigo Sørensen, , She said \"stop\" twice"])
        XCTAssertEqual(try lines(ofSample: "tsv/books.tsv"), books + ["Café Encyclopædia, Íñigo Sørensen, , She said \"stop\" twice, then tabbed"])
        XCTAssertEqual(try lines(ofSample: "csv/semicolons.csv"), [
            "Artikel, Menge, Preis, Notiz", "Tau, 40, 12,50, Hanf; gedreht", "Lampenöl, 3, 7,25", "Zwirn, 12, 0,80, Zwei Zeilen: die zweite",
        ])
        XCTAssertEqual(try lines(ofSample: "csv/pipes.csv"), [
            "Shelf, Title, Copies", "A1, Ferries, Tides and Timetables, 2", "B4, The pipe | in quotes, 1",
        ])
        XCTAssertEqual(try lines(ofSample: "csv/latin1.csv"), [
            "Titre, Auteur, Année", "Le Phare éteint, Maëlle Kervella, 1987", "Où vont les marées, Søren Quéméneur, 2004",
        ])
    }

    // MARK: - The import, end to end

    /// An Excel workbook imports as a spreadsheet book under its own title
    /// and author, a heading for each sheet, and its rows as the listener
    /// hears them.
    func testAnExcelWorkbookImportsAsABook() throws {
        let book = try imported("xlsx/ledger.xlsx")
        XCTAssertEqual(book.format, .spreadsheet)
        XCTAssertEqual(book.title, "Harbour Library Ledger")
        XCTAssertEqual(book.author, "Odile Banerjee")
        XCTAssertEqual(book.pageReaderVersion, try XCTUnwrap(PageReaderVersions.current(for: .spreadsheet)))
        let content = try openedContent(of: book)
        XCTAssertEqual(headingLines(of: content), ["1: Ledger", "1: Checks & times"])
        let heard = try heardLines(of: book)
        assertLedger(heard.map { ["Ledger", "Checks & times"].contains($0) ? "# " + $0 : $0 }, "the imported ledger")
    }

    /// Every other kind imports the same way, under its file's name when it
    /// names no title.
    func testEachKindImportsAsABook() throws {
        let cases: [(sample: String, format: BookFormat, title: String, author: String, headings: [String], hears: String)] = [
            ("xlsx/inventory.xlsx", .spreadsheet, "inventory", Book.unknownAuthor, ["1: Supplies", "1: Café menu"], "Pens, 12, true"),
            ("xlsm/ledger.xlsm", .spreadsheet, "Harbour Library Ledger", "Odile Banerjee", ["1: Ledger", "1: Checks & times"], "Reading room, true, 9:00 AM"),
            ("xltx/ledger.xltx", .spreadsheet, "Harbour Library Ledger", "Odile Banerjee", ["1: Ledger", "1: Checks & times"], "Map drawer, false, 26:15:00"),
            ("ods/ledger.ods", .spreadsheet, "Harbour Library Ledger", "Odile Banerjee", ["1: Ledger", "1: Café menu"], "March 5, 2024, Rope, 40 metres, 1.234,50 €, 12,5 %"),
            ("fods/ledger.fods", .spreadsheet, "Harbour Library Ledger", "Odile Banerjee", ["1: Ledger", "1: Café menu"], "Tea, 2.50"),
            ("csv/books.csv", .csv, "books", Book.unknownAuthor, [], "The Salt Ledger, Ruairi Okonkwo-Lund, 2021, Two lines: the second is here"),
            ("tsv/books.tsv", .csv, "books", Book.unknownAuthor, [], "Title, Author, Year, Notes"),
            ("csv/semicolons.csv", .csv, "semicolons", Book.unknownAuthor, [], "Tau, 40, 12,50, Hanf; gedreht"),
            ("csv/latin1.csv", .csv, "latin1", Book.unknownAuthor, [], "Le Phare éteint, Maëlle Kervella, 1987"),
        ]
        for row in cases {
            let book = try imported(row.sample)
            XCTAssertEqual(book.format, row.format, row.sample)
            XCTAssertEqual(book.title, row.title, row.sample)
            XCTAssertEqual(book.author, row.author, row.sample)
            XCTAssertEqual(headingLines(of: try openedContent(of: book)), row.headings, row.sample)
            let heard = try heardLines(of: book)
            XCTAssertTrue(heard.contains(row.hears), "\(row.sample) should read \"\(row.hears)\", among \(heard)")
        }
    }

    /// The bytes say what a spreadsheet is, not its name: an OpenDocument
    /// spreadsheet named .xlsx, and a workbook named .ods, are still read.
    func testAWorkbookUnderTheOthersNameIsRead() throws {
        let asExcel = try copyOfFormatSample("ods/inventory.ods", named: "inventory.xlsx")
        XCTAssertEqual(try sheetLines(of: asExcel).first, "# Supplies")
        let asOpenDocument = try copyOfFormatSample("xlsx/dates1904.xlsx", named: "dates.ods")
        XCTAssertEqual(try sheetLines(of: asOpenDocument), ["# Tides", "High tide, March 5, 2024"])
        let flatAsPackage = try copyOfFormatSample("fods/ledger.fods", named: "ledger.ods")
        XCTAssertEqual(try sheetLines(of: flatAsPackage).first, "# Ledger")
    }

    // MARK: - Formats and types

    /// Each extension is its format's, and neither format makes an archive
    /// of audio tracks a batch of books.
    func testExtensionsAndWhatAnArchiveMakesOfThem() {
        for fileExtension in ["xlsx", "xlsm", "xltx", "xltm", "ods", "ots", "fods", "XLSX"] {
            XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Users/reader/book.\(fileExtension)")), .spreadsheet, fileExtension)
        }
        for fileExtension in ["csv", "tsv", "CSV"] {
            XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Users/reader/book.\(fileExtension)")), .csv, fileExtension)
        }
        for format in [BookFormat.spreadsheet, .csv] {
            XCTAssertTrue(format.isBookAmongOtherFiles, "\(format) among a ZIP's books is a book")
            XCTAssertFalse(format.isBookBesideTracks, "\(format) beside tracks leaves the archive one audiobook")
            // A workbook has no pages, but a version since its numbers have every digit (FU16).
            XCTAssertEqual(PageReaderVersions.current(for: format) != nil, format == .spreadsheet, "\(format)")
            XCTAssertFalse(format.isAudio)
        }
        XCTAssertTrue(BookFormat.csv.usesTextFileDecoder, "a delimited text records its encoding")
        XCTAssertFalse(BookFormat.spreadsheet.usesTextFileDecoder)
        XCTAssertEqual(BookFormat.spreadsheet.rawValue, "spreadsheet")
        XCTAssertEqual(BookFormat.csv.rawValue, "csv")
        XCTAssertEqual(inEnglish { BookFormat.spreadsheet.displayName }, "Spreadsheet")
        XCTAssertEqual(BookFormat.csv.displayName, "CSV")
    }

    /// Open Book offers every spreadsheet type.
    func testOpenBookOffersTheTypes() {
        let offered = Set(FileImportService.supportedTypes.map(\.identifier))
        for identifier in [
            "org.openxmlformats.spreadsheetml.sheet", "org.openxmlformats.spreadsheetml.sheet.macroenabled",
            "org.openxmlformats.spreadsheetml.template", "org.openxmlformats.spreadsheetml.template.macroenabled",
            "org.oasis-open.opendocument.spreadsheet", "org.oasis-open.opendocument.spreadsheet-template",
            "com.textmouth.fods", "public.comma-separated-values-text", "public.tab-separated-values-text",
        ] {
            XCTAssertTrue(offered.contains(identifier), "Open Book does not offer \(identifier)")
        }
    }

    // MARK: - Refusals

    /// Every refusal is what the listener hears: the import's own words,
    /// the file's name, the step, then the reason.
    func testRefusalsReadWordForWord() throws {
        let unreadable = "Reading its text failed: This file could not be read as a spreadsheet. It may be damaged, or another kind of file."
        let noText = "Reading its text failed: This file has no text to read."
        let blankWorkbook = xlsxParts(sheets: [XLSXTestSheet(name: "Blank", rows: "<row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>   </t></is></c></row>")])
        let cases: [(url: URL, sentence: String)] = [
            (try makeSheetFile(named: "random.xlsx", Data((0..<2_000).map { UInt8(truncatingIfNeeded: $0 &* 131 &+ 7) })), unreadable),
            (try makeSheetFile(named: "page.ods", Data("<html><body>Not a spreadsheet</body></html>".utf8)), unreadable),
            (try makeSheetPackage(named: "other.xlsx", parts: ["readme.txt": "A ZIP of something else"]), unreadable),
            (try makeSheetFile(named: "empty.xlsx", Data()), noText),
            (try makeSheetPackage(named: "blank.xlsx", parts: blankWorkbook), noText),
            (try makeSheetFile(named: "blank.csv", Data(" , ,\n\n,\n".utf8)), noText),
        ]
        for row in cases {
            let name = row.url.lastPathComponent
            XCTAssertThrowsError(try inEnglish { try FileImportService.importFileWithReport(from: row.url) }, name) { error in
                XCTAssertEqual(error.localizedDescription, "Could not import “\(name)”. \(row.sentence)", name)
            }
        }
    }

    // MARK: - A workbook with a password

    /// A workbook protected by a password is found by the detector, refused
    /// in words that say so while it is locked, and read from memory once
    /// unlocked, as a Word document is.
    func testAProtectedWorkbookUnlocksAndReads() throws {
        let plain = try Data(contentsOf: copyOfFormatSample("xlsx/inventory.xlsx"))
        let made = TestOfficeEncryptor.agile(package: plain, password: "secret", hash: "SHA512", spinCount: 100, padInfoTo: 4200, padPackageTo: 4200)
        let url = try makeSheetFile(
            named: "Locked.xlsx",
            TestCompoundFileWriter.file(streams: [("EncryptionInfo", Data(made.info)), ("EncryptedPackage", Data(made.package))])
        )
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .spreadsheet), .officeOpenXML)
        XCTAssertThrowsError(try sheetLines(of: url)) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }
        XCTAssertNil(try SpreadsheetReader.readMetadata(from: url).title)
        try UnlockedSources.unlock(fileAt: url, format: .spreadsheet, password: Secret("secret"))
        defer { UnlockedSources.release(url) }
        XCTAssertEqual(try sheetLines(of: url).prefix(3), ["# Supplies", "Item, Count, Needs a refill", "Pens, 12, true"])
    }
}
