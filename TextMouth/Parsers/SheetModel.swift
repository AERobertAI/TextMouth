import Foundation

// MARK: - The Sheet Model

// What every spreadsheet reader shares (FMT35, FMT36, FMT15): Excel
// workbooks, OpenDocument spreadsheets, delimited text, and the Excel
// 97-2003 reader that fills the same model. A reader turns its file's cells
// into `SheetCell` values, has `SheetCellFormatter` write each as a person
// would read it, and hands the rows to `SheetBookWriter`, which writes the
// book. No reader holds a sheet whole: a row is written as soon as it is
// read.

/// One cell of a sheet, as its file stores it.
package enum SheetCell: Equatable, Sendable {
    /// A cell that holds nothing.
    case empty
    /// Words: a string, a shared string, or a formula's cached string.
    case text(String)
    /// A number with the number format that shows it, in Excel's own
    /// notation (`SheetNumberFormats`): a count, a price, a percentage, or a
    /// date or time kept as a serial number. `exactly` is the same number
    /// digit for digit, where the file writes more digits than a `Double`
    /// keeps (`SheetCellFormatter.exactWhole`).
    case number(Double, exactly: Decimal? = nil, formatCode: String)
    /// True or false.
    case boolean(Bool)
    /// An error value as the sheet shows it, such as `#DIV/0!`.
    case error(String)
}

/// The day a workbook counts its dates from.
package enum SheetEpoch: Equatable, Sendable {
    /// Serial 1 is January 1, 1900, and serial 60 is a February 29, 1900
    /// that never was (Lotus 1-2-3's leap-year mistake, which Excel keeps):
    /// every Excel workbook unless it says otherwise.
    case year1900
    /// Serial 0 is January 1, 1904: workbooks from the first Excel for the
    /// Mac, and any that set `date1904`.
    case year1904

    /// The 1904 system for a workbook that says it uses it, else 1900.
    package init(uses1904: Bool) {
        self = uses1904 ? .year1904 : .year1900
    }
}

// MARK: - Limits

/// The most a sheet reader reads. A spreadsheet is untrusted, and a small
/// file can claim a million rows (OpenDocument's repeat counts, FMT36).
package struct SheetLimits: Equatable, Sendable {
    /// The most rows of one sheet that are written. A sheet with more is cut
    /// there, with a sentence that says so (`SheetBookWording.rowLimitNotice`).
    package var rowsPerSheet = 10_000
    /// The most cells of one row that are written; the cells after them are
    /// dropped. Excel's own limit is 16,384 columns.
    package var columnsPerRow = 1_000
    /// The most sheets of one workbook that are written.
    package var sheets = 1_000
    /// The most characters of one cell that are written. Excel's own limit
    /// is 32,767.
    package var charactersPerCell = 32_767
    /// The most merged ranges of one sheet that are kept.
    package var mergedRanges = 50_000

    /// The limits every reader uses.
    package static let standard = SheetLimits()

    /// The limits in force: `standard`, unless a test binds smaller ones
    /// with `SheetLimits.$current.withValue(_:operation:)`, as
    /// `DocumentByteLimit.$current` is bound.
    @TaskLocal package static var current = standard
}

// MARK: - Merged Cells

/// The merged ranges of one sheet. A merged range shows one value, kept in
/// its first cell (the top one of the leftmost column); a file may repeat
/// the value in the cells the range covers, and a listener must hear it
/// once. Rows and columns count from 0.
package struct SheetMergedRanges: Equatable, Sendable {
    /// One range, ends included.
    private struct Range: Equatable, Sendable {
        let firstRow: Int
        let firstColumn: Int
        let lastRow: Int
        let lastColumn: Int
    }

    /// The ranges, sorted by first row once a cell has been asked about.
    private var ranges: [Range] = []
    /// Whether `ranges` is sorted.
    private var isSorted = true
    /// The row the window below was made for.
    private var windowRow = -1
    /// How many of `ranges` begin at or above `windowRow`.
    private var windowEnd = 0
    /// The ranges that reach `windowRow`: never more than the columns a row
    /// is read to (`SheetLimits.columnsPerRow`). Merged ranges do not
    /// overlap, so no more than that many can reach one row among the
    /// columns that are read; a file that claims more (fifty thousand ranges
    /// laid over one another) has the rest passed over, where each cell of
    /// each row was once compared with every one of them.
    private var window: [Range] = []
    /// The columns of `windowRow` that the ranges of `window` cover without
    /// its being their first cell: what `covers` answers from, made once for
    /// each row.
    private var coveredColumns = IndexSet()

    /// How many ranges were added.
    package var count: Int { ranges.count }

    /// Adds the range from (`firstRow`, `firstColumn`) to (`lastRow`,
    /// `lastColumn`), ends included, in any order of its corners. A range of
    /// one cell merges nothing and is not kept, and neither is a range past
    /// `SheetLimits.current.mergedRanges`.
    package mutating func add(firstRow: Int, firstColumn: Int, lastRow: Int, lastColumn: Int) {
        let range = Range(
            firstRow: min(firstRow, lastRow), firstColumn: min(firstColumn, lastColumn),
            lastRow: max(firstRow, lastRow), lastColumn: max(firstColumn, lastColumn)
        )
        guard range.firstRow >= 0, range.firstColumn >= 0,
              range.firstRow != range.lastRow || range.firstColumn != range.lastColumn,
              ranges.count < SheetLimits.current.mergedRanges else { return }
        ranges.append(range)
        isSorted = false
        windowRow = -1
    }

    /// Whether the cell at (`row`, `column`) is covered by a merged range
    /// without being its first cell: such a cell is read as empty.
    ///
    /// Rows are asked about in rising order by every reader, so the ranges
    /// that reach a row are found by moving a window down the sorted list:
    /// the time a sheet takes grows with its cells and its ranges, not with
    /// their product. A row asked about out of order starts the window again.
    package mutating func covers(row: Int, column: Int) -> Bool {
        guard !ranges.isEmpty else { return false }
        moveWindow(to: row)
        return coveredColumns.contains(column)
    }

    /// Makes `window` the ranges that reach `row`, and `coveredColumns` the
    /// columns they cover there.
    private mutating func moveWindow(to row: Int) {
        guard row != windowRow else { return }
        // A range that begins past the last column read covers no cell that
        // is read, and takes no place in the window.
        let columnLimit = SheetLimits.current.columnsPerRow
        if !isSorted {
            ranges.sortStably { $0.firstRow < $1.firstRow }
            isSorted = true
        }
        if row < windowRow || windowRow < 0 {
            // Out of order, or the first ask: start from the top.
            windowEnd = 0
            window = []
        }
        windowRow = row
        window.removeAll { $0.lastRow < row }
        while windowEnd < ranges.count, ranges[windowEnd].firstRow <= row {
            let range = ranges[windowEnd]
            if range.lastRow >= row, range.firstColumn < columnLimit, window.count < columnLimit {
                window.append(range)
            }
            windowEnd += 1
        }
        // Each range covers its columns of this row, but for its own first
        // cell, which holds its words.
        coveredColumns = IndexSet()
        for range in window {
            let first = row == range.firstRow ? range.firstColumn + 1 : range.firstColumn
            if first <= range.lastColumn { coveredColumns.insert(integersIn: first...range.lastColumn) }
        }
    }
}

// MARK: - Cell References

/// Reads the cell references of Excel's A1 notation: `B7`, `$AA$10`, and
/// the ranges `A1:C3`.
package enum SheetCellReference {
    /// The row and column of the reference `text`, counted from 0, or nil
    /// when it is no reference: letters for the column, then digits for the
    /// row, with a `$` allowed before each.
    package static func position(of text: Substring) -> (row: Int, column: Int)? {
        var column = 0
        var row = 0
        var letters = 0
        var digits = 0
        for unit in text.utf8 {
            switch unit {
            case UInt8(ascii: "$"):
                continue
            case UInt8(ascii: "A")...UInt8(ascii: "Z") where digits == 0,
                 UInt8(ascii: "a")...UInt8(ascii: "z") where digits == 0:
                // Base 26 with no zero: A is 1, Z is 26, AA is 27.
                column = column * 26 + Int((unit | 0x20) - UInt8(ascii: "a")) + 1
                letters += 1
            case UInt8(ascii: "0")...UInt8(ascii: "9") where letters > 0:
                row = row * 10 + Int(unit - UInt8(ascii: "0"))
                digits += 1
            default:
                return nil
            }
            // XFD is Excel's last column and 1,048,576 its last row: a
            // reference far past them is no reference, and never overflows.
            guard letters <= 4, digits <= 8 else { return nil }
        }
        guard letters > 0, digits > 0, row > 0 else { return nil }
        return (row - 1, column - 1)
    }

    /// The corners of the range `text` (`A1:C3`), counted from 0; a single
    /// reference is a range of one cell. Nil when it is no range.
    package static func range(of text: String) -> (first: (row: Int, column: Int), last: (row: Int, column: Int))? {
        let ends = text.split(separator: ":", omittingEmptySubsequences: false)
        guard ends.count <= 2, let start = ends.first, let first = position(of: start) else { return nil }
        guard ends.count == 2 else { return (first, first) }
        guard let last = position(of: ends[1]) else { return nil }
        return (first, last)
    }
}

// MARK: - ISO 8601 Dates

/// A date, a time, or both, as a workbook writes one in ISO 8601 (a strict
/// Excel workbook's date cell, and OpenDocument's `office:date-value`):
/// `2024-03-05`, `2024-03-05T13:30:00`, or `13:30:00`. It is a wall clock's
/// reading in no time zone, so a zone the text names is not applied.
package struct SheetISODate: Equatable {
    /// The reading, held in Greenwich time as `SheetCellFormatter` writes it.
    package let date: Date
    /// The parts the text has: the date when it gives one, and the time when
    /// it gives one that is not midnight, with seconds when they are not zero.
    package let parts: SheetNumberFormat.DateParts

    /// Reads `text`; nil when it is no such date.
    package init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let halves = trimmed.split(separator: "T", maxSplits: 1, omittingEmptySubsequences: false)
        var components = DateComponents()
        var parts = SheetNumberFormat.DateParts()

        // The date, when the text begins with one: four digits of year.
        var timeText: Substring? = halves.count == 2 ? halves[1] : nil
        let dateFields = halves[0].split(separator: "-", omittingEmptySubsequences: false)
        if dateFields.count == 3, dateFields[0].count == 4,
           let year = Int(dateFields[0]), let month = Int(dateFields[1]), let day = Int(dateFields[2]),
           (1...12).contains(month), (1...31).contains(day) {
            components.year = year
            components.month = month
            components.day = day
            parts.year = true
            parts.month = true
            parts.day = true
        } else if halves.count == 1 {
            // No date: the whole text may be a time.
            timeText = halves[0]
            components.year = 2001
            components.month = 1
            components.day = 1
        } else {
            return nil
        }

        if let timeText {
            // The time without a zone ("Z", "+01:00") and without fractions.
            let clock = timeText.prefix { $0.isNumber || $0 == ":" }
            let fields = clock.split(separator: ":", omittingEmptySubsequences: false)
            guard fields.count >= 2, fields.count <= 3,
                  let hour = Int(fields[0]), let minute = Int(fields[1]),
                  (0...24).contains(hour), (0...59).contains(minute) else { return nil }
            let second = fields.count == 3 ? Int(fields[2]) ?? 0 : 0
            guard (0...60).contains(second) else { return nil }
            components.hour = hour
            components.minute = minute
            components.second = second
            if hour != 0 || minute != 0 || second != 0 || !parts.showsDate {
                parts.hour = true
                parts.minute = true
                parts.second = second != 0
            }
        }
        // The formatter's own Greenwich calendar, made once, not per cell.
        guard let date = SheetCellFormatter.calendar.date(from: components) else { return nil }
        self.date = date
        self.parts = parts
    }
}
