import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// How sheets become a book (FMT35, FMT36, FMT15): a heading for each sheet,
/// a paragraph for each row with its cells joined by a comma and a space,
/// and the limits a huge sheet is cut at.
final class SheetBookWriterTests: XCTestCase {

    /// The lines of what `fill` writes: headings begin with "# ".
    private func lines(
        limits: SheetLimits = .standard, namesColumns: Bool = false, _ fill: (SheetBookWriter) throws -> Void
    ) throws -> [String] {
        let writer = SheetBookWriter(limits: limits, namesColumns: namesColumns)
        try fill(writer)
        return try inEnglish { Self.sheetLines(ofMarkdown: try writer.finish()) }
    }

    // MARK: - Rows

    /// A row is a paragraph of its cells joined by ", ", the header row
    /// first, under its sheet's heading.
    func testASheetIsAHeadingAndAParagraphForEachRow() throws {
        let written = try lines { writer in
            writer.beginSheet(named: "Supplies")
            try writer.addRow(["Item", "Count", "Needs a refill"])
            try writer.addRow(["Pens", "12", "true"])
            writer.endSheet()
            writer.beginSheet(named: "Café menu")
            try writer.addRow(["Tea", "2.50"])
        }
        XCTAssertEqual(written, ["# Supplies", "Item, Count, Needs a refill", "Pens, 12, true", "# Café menu", "Tea, 2.50"])
    }

    /// What a listener hears is the rows as sentences, never a Markdown
    /// table, whose cells the reading text joins by a space alone.
    func testAListenerHearsTheCommasBetweenCells() throws {
        let writer = SheetBookWriter()
        writer.beginSheet(named: "Supplies")
        try writer.addRow(["Item", "Count"])
        try writer.addRow(["Pens", "12"])
        let markdown = try writer.finish()
        XCTAssertEqual(try sheetReadingLines(ofMarkdown: markdown), ["Supplies", "Item, Count", "Pens, 12"])
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown)
        XCTAssertEqual(chapter.headings.map(\.text), ["Supplies"], "the sheet's name is the heading")
        XCTAssertEqual(chapter.headings.map(\.level), [1])
    }

    /// Empty cells that end a row, empty rows, and sheets with no words are
    /// dropped; an empty cell between two others keeps its place.
    func testEmptyCellsRowsAndSheets() throws {
        let written = try lines { writer in
            writer.beginSheet(named: "Empty")
            try writer.addRow(["", " ", "\n"])
            writer.beginSheet(named: "Stock")
            try writer.addRow([])
            try writer.addRow(["Pens", "", "12", "", ""])
            try writer.addRow(["", "", ""])
            try writer.addRow(["", "Ink"])
            writer.beginSheet(named: "Also empty")
        }
        XCTAssertEqual(written, ["# Stock", "Pens, , 12", ", Ink"])
    }

    /// A file that is one table (delimited text) has no heading, and an
    /// empty name writes none.
    func testATableWithoutANameHasNoHeading() throws {
        let written = try lines { writer in
            writer.beginSheet(named: nil)
            try writer.addRow(["a", "b"])
            writer.beginSheet(named: "  ")
            try writer.addRow(["c"])
        }
        XCTAssertEqual(written, ["a, b", "c"])
    }

    /// A cell is one line: its line breaks, tabs, and runs of spaces are one
    /// space, and control characters are dropped.
    func testACellIsOneLine() throws {
        XCTAssertEqual(SheetBookWriter.singleLine("  Two lines:\r\nthe\tsecond \u{0B} here\u{00A0}"), "Two lines: the second here")
        XCTAssertEqual(SheetBookWriter.singleLine("\u{01}\u{02}"), "")
        XCTAssertEqual(SheetBookWriter.singleLine("e\u{301}"), "e\u{301}", "a combining mark stays on its letter")
        let written = try lines { writer in
            writer.beginSheet(named: "Notes\nand more")
            try writer.addRow(["Line one\nLine two", "x"])
        }
        XCTAssertEqual(written, ["# Notes and more", "Line one Line two, x"])
    }

    /// Every character of a cell is a character of the book: Markdown's
    /// marks are written as literals, at the start of a row too.
    func testMarkdownInACellIsLiteral() throws {
        let cells = ["# Not a heading", "*not bold*", "a | b", "<b>tag</b>", "1. one", "- dash", "[link](x)", "> quote", "back\\slash"]
        let writer = SheetBookWriter()
        writer.beginSheet(named: "#1 *Sheet*")
        for cell in cells { try writer.addRow([cell, "`code`"]) }
        let markdown = try writer.finish()
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown)
        XCTAssertEqual(chapter.headings.map(\.text), ["#1 *Sheet*"], "only the sheet's name is a heading")
        XCTAssertEqual(
            try sheetReadingLines(ofMarkdown: markdown),
            ["#1 *Sheet*"] + cells.map { $0 + ", `code`" }
        )
    }

    // MARK: - Columns

    /// Cells given by column fill their places, in any order; a cell in a
    /// hidden column is left out, and the columns after it close up.
    func testCellsByColumnAndHiddenColumns() throws {
        let written = try lines { writer in
            writer.beginSheet(named: "Sparse")
            try writer.addRow(index: 0, cells: [(3, "D"), (0, "A")])
            try writer.addRow(index: 1, cells: [(1, "first"), (1, "last")])
            try writer.addRow(index: 2, cells: [(-1, "before the sheet")])
            writer.beginSheet(named: "Hidden", hiddenColumns: IndexSet([1, 3]))
            try writer.addRow(index: 0, cells: [(0, "Item"), (1, "Secret"), (2, "Count"), (3, "Code"), (4, "Shelf")])
            try writer.addRow(index: 1, cells: [(1, "only a secret")])
            try writer.addRow(index: 2, cells: [(0, "Pens"), (4, "B2")])
        }
        XCTAssertEqual(written, ["# Sparse", "A, , , D", ", last", "# Hidden", "Item, Count, Shelf", "Pens, , B2"])
    }

    /// A merged range's words are read once, where its first cell is.
    func testMergedRangesAreReadOnce() throws {
        var merges = SheetMergedRanges()
        merges.add(firstRow: 0, firstColumn: 0, lastRow: 1, lastColumn: 2)
        let written = try lines { writer in
            writer.beginSheet(named: "Merged", merges: merges)
            try writer.addRow(index: 0, cells: [(0, "Title"), (1, "Title"), (2, "Title"), (3, "Beside")])
            try writer.addRow(index: 1, cells: [(0, "Title"), (1, "Title"), (3, "Below")])
            try writer.addRow(index: 2, cells: [(0, "Free"), (1, "Free")])
        }
        XCTAssertEqual(written, ["# Merged", "Title, , , Beside", ", , , Below", "Free, Free"])
    }

    /// With column names on, each cell after the header row follows its
    /// column's name, and an empty cell says nothing (question 15's setting,
    /// which nothing turns on yet).
    func testNamingColumnsReadsEachCellAfterItsColumnsName() throws {
        let written = try lines(namesColumns: true) { writer in
            writer.beginSheet(named: "Books")
            try writer.addRow(["Title", "Author", "Year"])
            try writer.addRow(["The Salt Ledger", "Ruairi Okonkwo-Lund", "2021"])
            try writer.addRow(["Café Encyclopædia", "", "1998", "extra"])
            writer.beginSheet(named: "Other")
            try writer.addRow(["A", "B"])
            try writer.addRow(["1", "2"])
        }
        XCTAssertEqual(written, [
            "# Books", "Title, Author, Year",
            "Title: The Salt Ledger, Author: Ruairi Okonkwo-Lund, Year: 2021",
            "Title: Café Encyclopædia, Year: 1998, extra",
            "# Other", "A, B", "A: 1, B: 2",
        ])
    }

    // MARK: - Limits

    /// A sheet past the row limit ends there with a sentence that says so,
    /// and the next sheet is read from its first row.
    func testASheetPastTheRowLimitEndsWithANotice() throws {
        var limits = SheetLimits()
        limits.rowsPerSheet = 3
        let writer = SheetBookWriter(limits: limits)
        writer.beginSheet(named: "Long")
        for row in 1...3 {
            try writer.addRow(["Row \(row)"])
            XCTAssertTrue(writer.wantsMoreRows, "row \(row) is within the limit")
        }
        try writer.addRow([""])
        XCTAssertTrue(writer.wantsMoreRows, "an empty row is no row past the limit")
        try writer.addRow(["Row 4"])
        XCTAssertFalse(writer.wantsMoreRows, "the fourth row is past the limit")
        try writer.addRow(["Row 5"])
        writer.beginSheet(named: "Short")
        XCTAssertTrue(writer.wantsMoreRows)
        try writer.addRow(["Only"])
        let written = try inEnglish { Self.sheetLines(ofMarkdown: try writer.finish()) }
        XCTAssertEqual(written, [
            "# Long", "Row 1", "Row 2", "Row 3", "TextMouth read only the first 3 rows of this sheet.",
            "# Short", "Only",
        ])
    }

    /// The standard limit is 10,000 rows, said with its thousands grouped.
    func testTheStandardRowLimitAndItsSentence() {
        XCTAssertEqual(SheetLimits.standard.rowsPerSheet, 10_000)
        XCTAssertEqual(
            inEnglish { SheetBookWording.rowLimitNotice(rows: 10_000) },
            "TextMouth read only the first 10,000 rows of this sheet."
        )
    }

    /// Cells past the column limit, characters past the cell limit, and
    /// sheets past the sheet limit are dropped.
    func testColumnCellAndSheetLimits() throws {
        var limits = SheetLimits()
        limits.columnsPerRow = 3
        limits.charactersPerCell = 5
        limits.sheets = 2
        let writer = SheetBookWriter(limits: limits)
        writer.beginSheet(named: "One")
        try writer.addRow(["a", "b", "c", "d", "e"])
        try writer.addRow(index: 1, cells: [(0, "abcdefgh"), (2, "c"), (3, "d"), (1_000_000_000, "far")])
        XCTAssertTrue(writer.wantsMoreSheets)
        writer.beginSheet(named: "Two")
        try writer.addRow(["x"])
        XCTAssertFalse(writer.wantsMoreSheets, "two sheets are the limit")
        XCTAssertEqual(Self.sheetLines(ofMarkdown: try writer.finish()), ["# One", "a, b, c", "abcde, , c", "# Two", "x"])
    }

    /// A book past the byte limit is refused, not written without end.
    func testTextPastTheByteLimitIsRefused() throws {
        let writer = SheetBookWriter(byteLimit: 64)
        writer.beginSheet(named: "Big")
        try writer.addRow([String(repeating: "a", count: 40)])
        XCTAssertThrowsError(try writer.addRow([String(repeating: "b", count: 40)])) { error in
            XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: 64))
        }
    }

    /// The refusal of a file that is no spreadsheet says so in two sentences.
    func testTheRefusalsSentence() {
        XCTAssertEqual(
            inEnglish { SheetReadError().errorDescription },
            "This file could not be read as a spreadsheet. It may be damaged, or another kind of file."
        )
        XCTAssertEqual(
            SheetReadError().logDescription,
            "This file could not be read as a spreadsheet. It may be damaged, or another kind of file."
        )
    }
}
