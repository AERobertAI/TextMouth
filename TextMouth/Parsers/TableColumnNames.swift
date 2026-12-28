import Foundation
import TextMouthBase

// MARK: - The Names of a Table's Columns

/// The names that a table's header gives its columns (FR25), which a reading
/// that names the columns says before each cell, as in "Year: 1851".
///
/// Each kind of book says in its own way which rows are a header, and which
/// columns a cell stands in. What is then said before a cell is decided here,
/// for all of them:
/// - The header cells that stand over all of a cell's columns name it, from
///   the top down. Under a "Population" that spans "2010" and "2020", a cell
///   reads "Population 2010: 64", and one across both reads "Population: 80".
/// - A header cell across the whole header names no column: it is the table's
///   title, or its only column, which needs no telling apart. Nor do the first
///   rows with words in their first cell alone, above one that names that
///   column and more: a title typed there.
/// - A header cell without words names nothing. Nor is a name said that is
///   longer than `maximumLength`, or any of a header deeper than `maximumRows`.
///
/// A spreadsheet's first row of cells names its columns by a rule of its own
/// (`SheetRowLines`), and shares only the words around a name (`label(of:)`).
package struct TableColumnNames: Sendable {
    /// One cell of a header.
    package struct HeaderCell: Sendable {
        /// What it says.
        package let words: String
        /// The columns it stands over.
        package let columns: Range<Int>

        /// A header cell that says `words` over `columns`.
        package init(_ words: String, over columns: Range<Int>) {
            self.words = words
            self.columns = columns
        }
    }

    /// The longest name that is said before a cell, in UTF-16 units. A longer
    /// one is a text, which nobody wants to hear before every cell.
    package static let maximumLength = 200
    /// The most that is said before a cell: such a name, a colon, and a space.
    package static let maximumLabelLength = maximumLength + ": ".utf16Length
    /// The most rows a header has. A deeper one is no header to listen to.
    package static let maximumRows = 8

    /// For each column, the header cells that name it, from the top down.
    private let headers: [[HeaderCell]]
    /// The name of a cell that stands in one column, by its column.
    private let names: [String]

    /// The names that `rows` give, the rows of a header from the top down,
    /// each with the cells that begin in it: one that spans rows counts once.
    package init(header rows: [[HeaderCell]]) {
        let width = rows.joined().lazy.map(\.columns.upperBound).max() ?? 0
        var headers = Array(repeating: [HeaderCell](), count: rows.count > Self.maximumRows ? 0 : width)
        for cell in (headers.isEmpty ? [] : Self.withoutTitles(rows)).joined() where cell.columns.count < width {
            // Cut where it is too long to be said, or every wide cell of the
            // table would pay for a long text over its columns.
            let scalars = cell.words.whitespaceCollapsed.unicodeScalars.prefix(Self.maximumLength + 1)
            let words = String(String.UnicodeScalarView(scalars))
            guard !words.isEmpty else { continue }
            for column in cell.columns where headers[column].last?.words != words {
                headers[column].append(HeaderCell(words, over: cell.columns))
            }
        }
        self.headers = headers
        names = headers.map(Self.name(of:))
    }

    /// The `rows` of a header without the titles typed into the first cell of
    /// its first ones. Such a row further down is part of the names: the cells
    /// beside its words may be those above, reaching down, which the readers of
    /// Word, rich text and OpenDocument take for empty ones.
    private static func withoutTitles(_ rows: [[HeaderCell]]) -> ArraySlice<[HeaderCell]> {
        /// The cells of `row` that say something.
        func saying(_ row: [HeaderCell]) -> [HeaderCell] { row.filter { !$0.words.whitespaceCollapsed.isEmpty } }
        let below = rows.drop(while: { saying($0).allSatisfy { $0.columns == 0..<1 } })
        let isBelowTitles = below.contains { let said = saying($0); return said.count > 1 && said[0].columns.lowerBound == 0 }
        return isBelowTitles ? below : rows[...]
    }

    /// How many columns have a name.
    package var count: Int { names.lazy.filter { !$0.isEmpty }.count }

    /// The name of a cell that stands in `columns`. Empty when nothing names
    /// them, as past the header's end.
    package func name(over columns: Range<Int>) -> String {
        guard !columns.isEmpty, columns.upperBound <= headers.count else { return "" }
        if columns.count == 1 { return names[columns.lowerBound] }
        return Self.name(of: headers[columns.lowerBound].filter { $0.columns.upperBound >= columns.upperBound })
    }

    /// What is said before a cell that stands in `columns`: its name, a colon,
    /// and a space, or nothing.
    package func label(over columns: Range<Int>) -> String { Self.label(of: name(over: columns)) }

    /// The name that `cells` give, from the top down; empty when it is too long.
    private static func name(of cells: [HeaderCell]) -> String {
        let name = cells.map(\.words).joined(separator: " ")
        return name.utf16Length <= maximumLength ? name : ""
    }

    /// What is said before a cell in the column named `name`: the name, a
    /// colon, and a space, without the colon for a name that ends in one or
    /// is a question, as a survey's are; nothing for an unnamed column.
    package static func label(of name: String) -> String {
        if name.isEmpty { return "" }
        return name + (name.hasSuffix(":") || name.hasSuffix("?") ? " " : ": ")
    }
}

// MARK: - The Names of a Table Read a Row at a Time

/// Says the names of a table whose rows are read one at a time and never all
/// kept, as a Pages or a Keynote table's are (FR25). Its file says how many of
/// the first rows are the header, and nothing here of merged cells. So a
/// header's row of which one cell alone says something is taken for a title,
/// or for the name of some columns that aren't known, and names nothing where
/// another row of the header does.
struct HeaderRowNames {
    /// The extraction that the names are for.
    private let extraction: TableExtraction
    /// How many of the table's first rows are its header.
    private let headerRows: Int
    /// The rows of the header read so far.
    private var header: [[TableColumnNames.HeaderCell]] = []
    /// The names that they give, once a row after them has been read.
    private var names: TableColumnNames?

    /// The names of a table with `headerRows` header rows. Nil where no
    /// columns are named, and for a table without a header.
    init?(headerRows: Int) {
        guard headerRows > 0, let extraction = TableExtraction.current, extraction.namesColumns else { return nil }
        self.extraction = extraction
        self.headerRows = headerRows
    }

    /// What is said before each of `cells`, the words of the table's row
    /// `index`; nil for a row that says no name, as the header's own.
    mutating func labels(ofRow index: Int, cells: [String]) -> [String]? {
        guard index >= headerRows else {
            // One row past the most is enough to know that it is no header.
            if header.count <= TableColumnNames.maximumRows {
                header.append(cells.enumerated().map { TableColumnNames.HeaderCell($1, over: $0..<$0 + 1) })
            }
            return nil
        }
        let names = names ?? TableColumnNames(header: namingRows)
        self.names = names
        let labels = cells.enumerated().map { $1.isEmpty ? "" : names.label(over: $0..<$0 + 1) }
        let said = labels.filter { !$0.isEmpty }
        return !said.isEmpty && extraction.takesNames(said) ? labels : nil
    }

    /// The header's rows that name columns: those that say something in two
    /// cells or more, or the last one if none does. One too deep stays whole,
    /// and so names none.
    private var namingRows: [[TableColumnNames.HeaderCell]] {
        guard header.count <= TableColumnNames.maximumRows else { return header }
        let rows = header.filter { row in row.count(where: { !$0.words.isEmpty }) > 1 }
        return rows.isEmpty ? header.suffix(1) : rows
    }
}

// MARK: - The Columns a Cell Stands In

/// Gives each cell of a table the columns it stands in, as its rows are read
/// from the top down, when a cell may span several columns and rows: a cell
/// begins in the first column that no cell before it in its row, and none
/// reaching down from a row above, stands in. That is HTML's rule, and Word's
/// and OpenDocument's tables say the same of theirs.
package struct TableGrid {
    /// The most columns a table has here: the most that HTML lets one cell
    /// span. A cell past them stands in none, so that a hostile table can't
    /// make the grid huge.
    package static let maximumColumns = 1_000

    /// The row being read.
    private var row = -1
    /// Where the row's next cell is looked for.
    private var column = 0
    /// For each column, the first row that no cell from above reaches down to.
    private var free: [Int] = []
    /// The first row that no cell from above reaches down to in any column.
    private var end = 0

    /// A grid before its first row.
    package init() {}

    /// Begins the next row.
    package mutating func beginRow() {
        row += 1
        column = 0
    }

    /// Ends a group of rows, which no cell reaches out of.
    package mutating func endGroup() { (free, end) = ([], 0) }

    /// How many columns or rows an attribute of a cell says that it covers: 1
    /// unless it says a number.
    static func span(_ attribute: String?) -> Int {
        (attribute?.trimmingCharacters(in: .whitespaces).prefix { $0.isASCII && $0.isNumber }).flatMap { Int($0) } ?? 1
    }

    /// Whether a cell of a row above reaches down into this row; asked before
    /// the row's own cells are placed.
    package var isReachedFromAbove: Bool { end > row }

    /// The columns of the row's next cell, which spans `columns` columns, and
    /// `rows` rows from this one on: 0 rows, as in HTML, for the rest of the
    /// row's group. Empty when the grid has no column left.
    package mutating func place(columns: Int = 1, rows: Int = 1) -> Range<Int> {
        while column < free.count, free[column] > row { column += 1 }
        // Held to the limit before it is added, since a file may claim any number.
        let after = min(column + min(max(columns, 1), Self.maximumColumns), Self.maximumColumns)
        let place = min(column, after)..<after
        if rows != 1 {
            if free.count < after { free += Array(repeating: 0, count: after - free.count) }
            let next = rows < 1 ? Int.max : row + min(rows, Int.max - row)
            for covered in place { free[covered] = max(free[covered], next) }
            end = max(end, next)
        }
        column = after
        return place
    }
}

/// Where a document says at which borders each row's cells begin and end, as
/// Word and rich text do.
extension TableColumnNames {
    /// The columns of a header that the cells of a table's rows stand in, if
    /// only in part. Where one row parts the first of two columns and another
    /// row the second, only the borders tell which heading a cell is under.
    /// - Parameters:
    ///   - rows: The borders of each row's cells, one more than it has cells.
    ///   - headerRows: How many of the first rows are the header. Its columns
    ///     lie between its borders, and a cell before them stands in none.
    ///   - slack: How far apart two borders may be that are one.
    static func columns(of rows: [[Int]], headerRows: Int, slack: Int) -> [[Range<Int>]] {
        let borders = Set(rows.prefix(headerRows).joined()).sorted()
        /// How many of them are at `place` or before it.
        func count(upTo place: Int) -> Int {
            var low = 0, high = borders.count
            while low < high {
                let middle = (low + high) / 2
                if borders[middle] <= place { low = middle + 1 } else { high = middle }
            }
            return low
        }
        var columns = rows.map { row in
            zip(row, row.dropFirst()).map { start, end in
                let first = count(upTo: start + slack) - 1, after = count(upTo: end - slack - 1)
                return first >= 0 && first < after ? first..<after : 0..<0
            }
        }
        // Where no row has more cells than the header's last, a border that
        // stands elsewhere in a row was moved there, and parts no column: each
        // of the row's cells is still under the heading of its place.
        if let last = columns.prefix(headerRows).last, columns.allSatisfy({ $0.count <= last.count }) {
            for index in columns.indices.dropFirst(headerRows)
            where columns[index].count == last.count && zip(columns[index], last).allSatisfy({ $0.overlaps($1) }) {
                columns[index] = last
            }
        }
        return columns
    }
}
