import Foundation
import TextMouthBase

// MARK: - One Row, Both Ways It Reads

/// One row of a spreadsheet, which reads two ways (FR58): as its cells alone
/// ("Pens, , 12"), and with each cell after its column's name ("Item: Pens,
/// Count: 12"). A book's saved places are counted in characters, so a book
/// that goes from one reading to the other carries each place across by its
/// cell (`SheetCellMap`), which `offset(_:toNames:)` does for one row.
package struct SheetRow: Sendable {
    /// The cells, each one line; the empty ones that end the row left out.
    private let texts: [String]
    /// The words before each column's cells, "Count: "; nil for a row that
    /// reads alike both ways: the columns' names, and a title above them.
    private let labels: [String]?

    /// The row of the cells `texts`, in a table whose columns' cells follow
    /// `labels` (`SheetRowLines`), nil while its names have not come.
    init(_ texts: [String], labels: [String]?) {
        self.texts = texts
        self.labels = labels
    }

    /// Whether the row reads alike both ways, so that no place in it moves.
    var readsAlike: Bool { labels == nil }

    /// The row read as its cells alone; an empty cell between two others
    /// keeps its place.
    var alone: String { texts.joined(separator: SheetBookWriter.cellSeparator) }

    /// The row read with its columns' names; an empty cell says nothing.
    var named: String {
        guard labels != nil else { return alone }
        return texts.enumerated().compactMap { column, text in text.isEmpty ? nil : label(ofColumn: column) + text }
            .joined(separator: SheetBookWriter.cellSeparator)
    }

    /// The words before the cells of `column`; none past the last name.
    private func label(ofColumn column: Int) -> String {
        guard let labels, labels.indices.contains(column) else { return "" }
        return labels[column]
    }

    /// Where the place `offset` UTF-16 units into one of the row's lines
    /// stands in the other: into the line with names when `toNames`, else
    /// into the cells alone. A place inside a cell's words stays at the same
    /// character. A cell's start goes to the start of its column's name, and
    /// a place in a name goes back to its cell's start, so nothing unheard is
    /// ever passed over. A place in what stands between two cells stays
    /// between them, or goes to the next cell that says something, and a
    /// place past the row keeps its distance from the row's end.
    func offset(_ offset: Int, toNames: Bool) -> Int {
        guard !readsAlike else { return offset }
        let gap = SheetBookWriter.cellSeparator.utf16Length
        // Where the next cell begins in each line, and where the last one
        // that said something ended: in the line the place is in, and in the
        // line it goes to.
        var alone = 0
        var named = 0
        var ended = (from: 0, to: 0)
        for (column, text) in texts.enumerated() {
            let length = text.utf16Length
            if length > 0 {
                let words = named + label(ofColumn: column).utf16Length
                let cell = toNames ? (from: alone, to: named) : (from: named, to: alone)
                let spoken = toNames ? (from: alone, to: words) : (from: words, to: alone)
                if offset < cell.from { return min(ended.to + offset - ended.from, cell.to) }
                if offset <= spoken.from { return cell.to }
                if offset <= spoken.from + length { return spoken.to + offset - spoken.from }
                ended = (spoken.from + length, spoken.to + length)
                named = words + length + gap
            }
            alone += length + gap
        }
        return ended.to + offset - ended.from
    }
}

// MARK: - A Table's Rows as Lines

/// Writes the rows of one table of a spreadsheet as lines of text, the one
/// way every spreadsheet reader does (`SheetBookWriter`, and the reader of
/// Numbers documents): each row's cells joined by ", ", or, in an extraction
/// that names the columns (`TableReading.columnNames`, FR58), each cell
/// after its column's name, as in "Amount: 40 metres".
///
/// The columns' names are the first row in which two cells or more say
/// something. That row is read as its cells alone, and so is a row before
/// it: a title above the table names no column, and a table of one column
/// has no names to say.
package struct SheetRowLines {
    /// The extraction the rows are read in; nil for one that asks nothing of
    /// a table, which reads the cells alone.
    private let extraction = TableExtraction.current
    /// The words before each column's cells; nil until the names have come.
    private var labels: [String]?

    /// The lines of a table that has not begun.
    package init() {}

    /// The line of the table's next row, whose cells are `cells`: each one
    /// line, the empty cells that end the row left out.
    package mutating func line(of cells: [String]) -> String {
        guard let extraction, extraction.readsSheetsByColumn else {
            return cells.joined(separator: SheetBookWriter.cellSeparator)
        }
        let row = SheetRow(cells, labels: labels)
        if labels == nil, cells.lazy.filter({ !$0.isEmpty }).count > 1 {
            labels = cells.map(Self.label(of:))
        }
        return extraction.line(of: row)
    }

    /// The words said before a cell in the column named `name`: the name, a
    /// colon, and a space, without the colon for a name that ends in one or
    /// is a question, as a survey's are; none for an unnamed column.
    private static func label(of name: String) -> String {
        if name.isEmpty { return "" }
        return name + (name.hasSuffix(":") || name.hasSuffix("?") ? " " : ": ")
    }
}
