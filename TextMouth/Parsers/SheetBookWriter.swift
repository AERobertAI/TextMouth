import Foundation
import TextMouthBase

// MARK: - Wording

/// The words a spreadsheet's book and its refusals say.
package enum SheetBookWording {
    /// The sentence that ends a sheet cut at the row limit, read aloud as
    /// the sheet's last paragraph: the listener hears that the sheet goes on,
    /// rather than taking the last row read for the last row there is.
    package static func rowLimitNotice(rows: Int) -> String {
        // Translators: Notice appended to a long spreadsheet book after the last row read. %lld: rows read (such as 10,000).
        InterfaceText.line("sheetBookWording.rowLimitNotice", "TextMouth read only the first \(number: rows) rows of this sheet.")
    }

    /// A boolean cell that is TRUE, or a checkbox that is ticked: the one
    /// word every spreadsheet and table reader says for it (FU13).
    package static var trueValue: String {
        // Translators: Spoken for a TRUE cell or ticked checkbox in a spreadsheet or table.
        InterfaceText.line("sheetBookWording.trueValue", "true")
    }

    /// A boolean cell that is FALSE, or a checkbox that is not ticked.
    package static var falseValue: String {
        // Translators: Spoken for a FALSE cell or unticked checkbox in a spreadsheet or table.
        InterfaceText.line("sheetBookWording.falseValue", "false")
    }

    /// The first sentence of the refusal of a workbook that cannot be read.
    package static var unreadable: String {
        // Translators: First sentence of spreadsheet import error (Excel or OpenDocument); cause sentence follows.
        InterfaceText.line("sheetBookWording.unreadable", "This file could not be read as a spreadsheet.")
    }
}

// MARK: - The Refusal

/// A spreadsheet TextMouth cannot read: not a workbook at all, or one whose
/// parts are damaged. Its sentence never names the file, which the import's
/// failure does (`ImportFailure`).
package struct SheetReadError: LocalizedError, LogDescribing, Equatable {
    package var errorDescription: String? {
        SentenceWording.joined([SheetBookWording.unreadable, DocumentReadFailure.damagedOrAnotherKind])
    }

    /// The failure in English for the debug log (FR34).
    package var logDescription: String {
        "This file could not be read as a spreadsheet. It may be damaged, or another kind of file." // l10n: no (debug log)
    }
}

// MARK: - From Sheets to a Book

/// Writes the sheets of a workbook as a book's Markdown, the one way every
/// spreadsheet reader does (FMT35, FMT36, FMT15, and the user's answer to
/// question 15 of the research of October 17, 2026):
/// - each sheet is a heading of level 1, its name; a sheet with no words is
///   left out, heading and all, and a file with no sheets of its own
///   (delimited text) has no heading;
/// - each row is one paragraph, its cells joined by ", ", the header row
///   first as the sheet has it, or, for a book that records it, each cell
///   after its column's name (`SheetRowLines`, FR58);
/// - an empty cell between two others keeps its place ("Pens, , 12"), but
///   says nothing where the columns are named; the empty cells that end a
///   row are dropped, and a row with no words writes nothing, so the empty
///   rows and columns that end a sheet are dropped too;
/// - a cell in a hidden column, and a cell a merged range covers, are not
///   read: a merged range's words are read once, where its first cell is;
/// - a cell's line breaks and runs of spaces are one space, since a row is
///   one line;
/// - a sheet of more rows than `SheetLimits.rowsPerSheet` ends there with a
///   sentence that says so (`SheetBookWording.rowLimitNotice`).
///
/// Every word is written as a Markdown literal (`MarkdownLiteral`), so a
/// cell's `*`, `#`, or `|` is a character and never markup, and the rows
/// are paragraphs, not a Markdown table, whose cells the reading text joins
/// by a space alone.
///
/// A reader calls `beginSheet`, then `addRow` for each row in the sheet's
/// order while `wantsMoreRows`, then `endSheet`, for each sheet it reads
/// (skipping hidden sheets and hidden rows itself), and `finish` for the
/// Markdown. The rows are never held: each is written as it comes.
package final class SheetBookWriter {
    /// What stands between two cells of a row.
    package static let cellSeparator = ", "

    /// The limits rows, cells, and sheets are held to.
    private let limits: SheetLimits
    /// The most bytes of Markdown written, the limit of any document's text.
    private let byteLimit: Int64
    /// A track list needs the visible cells before a row becomes a line of
    /// text. A doubled space in a file name and a comma in a title matter.
    private let receiveRow: ((_ sheet: Int, _ cells: [String]) throws -> Void)?
    /// A book can read a damaged row as far as it goes. Using it to
    /// reorder tracks or match a file name would be a guess.
    var requiresCompleteRows: Bool { receiveRow != nil }
    /// What a tolerant book reading could not recover. A track list still
    /// refuses a damaged workbook before it can change the playing order.
    var report = ExtractionReport()
    /// The bytes of cells sent in place of Markdown, under the same limit.
    private var bytesSent: Int64 = 0
    /// A reader of rows must be able to decline a list that lost rows
    /// or columns on any sheet.
    private(set) var cutShort = false

    /// The Markdown so far.
    private var markdown = ""
    /// How many sheets were begun.
    private var sheetCount = 0
    /// The open sheet's name, written as its heading with its first row;
    /// nil once written, or for a sheet without a heading.
    private var pendingHeading: String?
    /// The print margins of visible sheets, heard once where they change.
    /// Wait for a row before counting them as heard, as for the heading.
    private var printMargins = MarginTracker()
    /// Whether a sheet is open.
    private var isInSheet = false
    /// The open sheet's hidden columns, counted from 0.
    private var hiddenColumns = IndexSet()
    /// The open sheet's merged ranges.
    private var merges = SheetMergedRanges()
    /// How many rows of the open sheet were written.
    private var rowsWritten = 0
    /// Whether the open sheet had a row past the limit.
    private var isCut = false
    /// The open sheet's rows as lines.
    private var rowLines = SheetRowLines()

    /// A writer held to `limits` and `byteLimit`. With `receiveRow`, give
    /// the caller each visible row and its sheet number (from 1) instead
    /// of writing Markdown. No sheet's rows are held here.
    package init(
        limits: SheetLimits = .current, byteLimit: Int64 = DocumentByteLimit.current,
        receiveRow: ((_ sheet: Int, _ cells: [String]) throws -> Void)? = nil
    ) {
        self.limits = limits
        self.byteLimit = byteLimit
        self.receiveRow = receiveRow
    }

    // MARK: Sheets

    /// Whether another sheet may be begun: false past `SheetLimits.sheets`,
    /// when a reader stops reading the workbook.
    package var wantsMoreSheets: Bool { sheetCount < limits.sheets }

    /// Begins a sheet named `name`, which becomes its heading; nil for a
    /// file that is one unnamed table. `hiddenColumns` (counted from 0) and
    /// the cells `merges` covers are left out of every row.
    package func beginSheet(
        named name: String?, hiddenColumns: IndexSet = IndexSet(), merges: SheetMergedRanges = SheetMergedRanges(),
        margins: [MarginText] = []
    ) {
        endSheet()
        sheetCount += 1
        isInSheet = true
        pendingHeading = name.map(Self.singleLine).flatMap { $0.isEmpty ? nil : $0 }
        printMargins.begin(margins)
        self.hiddenColumns = hiddenColumns
        self.merges = merges
        rowsWritten = 0
        isCut = false
        rowLines = SheetRowLines()
    }

    /// Whether the open sheet takes more rows: false once a row came past
    /// the limit, when a reader may stop reading the sheet (the notice is
    /// written by `endSheet`). A reader that cannot stop may go on calling
    /// `addRow`, which then writes nothing.
    package var wantsMoreRows: Bool { isInSheet && !isCut }

    /// Ends the open sheet, with the notice of a sheet that was cut: at the
    /// limit on rows, or by its reader, at a limit of the reader's own, after
    /// the `readerCutAfter` rows it gave (nil for a sheet it read whole). The
    /// notice is no row, so it never follows a column's name.
    package func endSheet(readerCutAfter rowsGiven: Int? = nil) {
        guard isInSheet else { return }
        isInSheet = false
        guard let rows = isCut ? rowsWritten : rowsGiven else { return }
        cutShort = true
        guard receiveRow == nil else { return }
        writePendingHeading()
        appendParagraph(MarkdownLiteral.escaped(SheetBookWording.rowLimitNotice(rows: rows)))
    }

    /// The book's Markdown: every sheet written so far.
    /// - Throws: `DocumentTooLargeError` when the text passed the byte limit.
    package func finish() throws -> String {
        endSheet()
        try checkSize()
        return markdown
    }

    // MARK: Rows

    /// Check the column limit where the reader can still skip the cell.
    /// Record a cut here too. Otherwise a list could silently lose its
    /// order column before the writer sees the row.
    func takesColumn(_ index: Int) -> Bool {
        guard index < limits.columnsPerRow else {
            cutShort = true
            return false
        }
        return index >= 0
    }

    /// A broken reference in a cell whose text would be left out anyway
    /// did not cost the book any words.
    func readsCell(row: Int, column: Int) -> Bool {
        !hiddenColumns.contains(column) && !merges.covers(row: row, column: column)
    }

    /// Adds the row at `index` (counted from 0, for the merged ranges) of
    /// the open sheet, whose cells are `cells`: each a column, counted from
    /// 0, and its text. The cells may come in any order and skip columns;
    /// a column given twice keeps its last text for speech but makes a
    /// track list ambiguous.
    /// - Throws: `DocumentTooLargeError` when the text passes the byte
    ///   limit, and `ImportCancelled` when the import was cancelled.
    package func addRow(index: Int, cells: [(column: Int, text: String)]) throws {
        guard wantsMoreRows else { return }
        var row: [String] = []
        for cell in cells where takesColumn(cell.column) {
            guard !cell.text.isEmpty, readsCell(row: index, column: cell.column) else { continue }
            if cell.column >= row.count {
                row.append(contentsOf: repeatElement("", count: cell.column - row.count + 1))
            } else if requiresCompleteRows, !row[cell.column].isEmpty {
                throw SheetReadError()
            }
            row[cell.column] = cell.text
        }
        // Hidden columns are taken out after the cells are placed, so the
        // columns that are read stay in their order.
        if !hiddenColumns.isEmpty {
            row = row.enumerated().filter { !hiddenColumns.contains($0.offset) }.map(\.element)
        }
        try write(row)
    }

    /// Adds a row of the open sheet whose cells, from its first column on,
    /// are `texts`: for a reader whose sheets have no hidden columns and no
    /// merged ranges of their own to leave out (delimited text). The texts
    /// past `SheetLimits.columnsPerRow` are left out here, the writer's own
    /// limit, whatever the caller already dropped.
    /// - Throws: As `addRow(index:cells:)`.
    package func addRow(_ texts: [String]) throws {
        guard wantsMoreRows else { return }
        if texts.count > limits.columnsPerRow { cutShort = true }
        try write(Array(texts.prefix(limits.columnsPerRow)))
    }

    /// Write one paragraph or pass on the separate cells. Skip empty rows
    /// in either case, counting only the rows that actually reached the reader.
    private func write(_ texts: [String]) throws {
        try ImportCancellation.throwIfCancelled()
        // Do not expand the row past a track list's limit. Even a stored
        // value of just spaces can repeat a billion times in OpenDocument.
        // A book still looks for another spoken row before adding a notice.
        if requiresCompleteRows, rowsWritten >= limits.rowsPerSheet {
            isCut = texts.contains { !$0.isEmpty }
            return
        }
        var cells = try texts.map { text in
            guard requiresCompleteRows else {
                return Self.singleLine(String(text.prefix(limits.charactersPerCell)))
            }
            // Charge repeated cells before making any copies, even those
            // that contain only spaces. Decline a clipped file name or title.
            bytesSent += Int64(text.utf8.count) + 1
            guard bytesSent <= byteLimit else { throw DocumentTooLargeError(limit: byteLimit) }
            guard text.prefix(limits.charactersPerCell).endIndex == text.endIndex else { throw SheetReadError() }
            // The list knows which column holds a path. Even its leading
            // spaces may be part of the name of a different recording.
            return text.nonBlank ?? ""
        }
        while cells.last?.isEmpty == true { cells.removeLast() }
        guard !cells.isEmpty else { return }
        guard rowsWritten < limits.rowsPerSheet else {
            isCut = true
            return
        }
        if let receiveRow {
            try receiveRow(sheetCount, cells)
        } else {
            writePendingHeading()
            appendParagraph(MarkdownLiteral.escaped(rowLines.line(of: cells)))
            try checkSize()
        }
        rowsWritten += 1
    }

    /// A sheet's heading and any printed words come before its rows.
    /// Neither supplies column names or counts towards the row limit.
    private func writePendingHeading() {
        if let heading = pendingHeading {
            appendParagraph("# " + MarkdownLiteral.escaped(heading))
            pendingHeading = nil
        }
        if printMargins.isWaiting {
            for line in printMargins.take(page: nil) { appendParagraph(MarkdownLiteral.escaped(line)) }
        }
    }

    /// Adds `paragraph`, already Markdown, after a blank line.
    private func appendParagraph(_ paragraph: String) {
        if !markdown.isEmpty { markdown += "\n\n" }
        markdown += paragraph
    }

    /// Refuses a book whose text passed the byte limit.
    private func checkSize() throws {
        guard Int64(markdown.utf8.count) <= byteLimit else { throw DocumentTooLargeError(limit: byteLimit) }
    }

    /// `text` as one line: every run of white space, line breaks, and
    /// control characters is one space, and none begins or ends it.
    package static func singleLine(_ text: String) -> String {
        var line = ""
        var needsSpace = false
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace || scalar.properties.generalCategory == .control {
                needsSpace = !line.isEmpty
            } else {
                if needsSpace { line.unicodeScalars.append(" ") }
                needsSpace = false
                line.unicodeScalars.append(scalar)
            }
        }
        return line
    }
}
