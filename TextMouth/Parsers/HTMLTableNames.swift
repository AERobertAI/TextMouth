import Foundation
import SwiftSoup
import TextMouthBase

/// What is said before the cells of one HTML table whose header names its
/// columns (FR25), for both readers of HTML: the Markdown converter and the
/// direct one (`HTMLReadingText`).
///
/// Only what the markup declares is a header:
/// - The rows of a `thead`, whatever cells they are made of.
/// - Without one that names a column, a row of `th` cells, which may have
///   empty `td` cells before them, as over a column of row names. Such rows
///   that follow one another are one header.
///
/// It names the columns of all rows below it, in their columns by HTML's rule
/// (`TableGrid`). Not every row of `th` cells further down is another header:
/// - One that says something in only one cell is a heading over the rows below
///   it, and one that repeats the header says it again. Both read as they
///   are, and the names go on after them.
/// - One in which two cells or more hold letters is a header of its own, unless
///   a `thead` gave the names.
/// - Any other is a row like the rest, as the totals are.
///
/// A header's row of one cell alone is the table's title. A table that only
/// lays out a page (`role="presentation"`) has no names, and a table inside a
/// cell has its own.
struct HTMLTableNames {
    /// What is said before a cell: its column's name, a colon, and a space.
    /// Only the cells that have one are in it.
    private(set) var labels: [ObjectIdentifier: String] = [:]

    /// Which elements of the document are read.
    private let flow: PublicationSemantics.ReadingFlow
    /// The columns that the cells of the row being read stand in.
    private var grid = TableGrid()
    /// The rows of the header being read; empty between headers.
    private var header: [[TableColumnNames.HeaderCell]] = []
    /// The names in force for the row being read; nil before any.
    private var names: TableColumnNames?
    /// What each row of the header that gave them says, cell by cell.
    private var headerWords: Set<[String]> = []
    /// Whether a `thead` gave them.
    private var isFromHead = false
    /// Whether a row that is no header has been read.
    private var hasReadRow = false

    /// The names of `table`, an element of a document with the rules `flow`.
    init(of table: Element, flow: PublicationSemantics.ReadingFlow) {
        self.flow = flow
        let role = ((try? table.attr("role")) ?? "").lowercased()
        guard role != "presentation", role != "none" else { return }
        for child in read(table, ["thead", "tbody", "tfoot", "tr"]) {
            if child.tagName().lowercased() == "tr" {
                readRow(child, inHead: false)
            } else {
                let isHead = child.tagName().lowercased() == "thead"
                for row in read(child, ["tr"]) { readRow(row, inHead: isHead) }
                endHeader(inHead: isHead)
                grid.endGroup()
            }
        }
        if TableExtraction.current?.takesNames(labels.values) == false { labels = [:] }
    }

    /// The children of `element` with one of `tags` that are read.
    private func read(_ element: Element, _ tags: Set<String>) -> [Element] {
        element.children().array().filter { tags.contains($0.tagName().lowercased()) && !flow.excludes($0) }
    }

    /// Takes `row` for one of a header, or gives its cells the names in force.
    private mutating func readRow(_ row: Element, inHead: Bool) {
        grid.beginRow()
        let isWhole = !grid.isReachedFromAbove
        let cells = read(row, ["td", "th"]).map { cell in
            (element: cell, columns: grid.place(columns: Self.span("colspan", of: cell), rows: Self.span("rowspan", of: cell)))
        }
        guard !cells.isEmpty else { return }
        if inHead || isOfHeaderCells(cells.map(\.element)) {
            // A title, or a heading over the rows below it.
            if cells.count == 1, isWhole { return }
            let words = cells.map { self.words(of: $0.element) }
            if inHead || !header.isEmpty || (names == nil && !hasReadRow) || beginsHeader(words) {
                header.append(zip(words, cells).map { TableColumnNames.HeaderCell($0, over: $1.columns) })
                return
            }
            if headerWords.contains(words) || words.count(where: { !$0.isEmpty }) < 2 { return }
        }
        endHeader(inHead: false)
        hasReadRow = true
        guard let names else { return }
        for cell in cells {
            let label = names.label(over: cell.columns)
            if !label.isEmpty { labels[ObjectIdentifier(cell.element)] = label }
        }
    }

    /// Whether a row of `cells` is made as a header's are: of `th` cells that
    /// don't say they name their row, after empty ones at most.
    private func isOfHeaderCells(_ cells: [Element]) -> Bool {
        guard let first = cells.firstIndex(where: { $0.tagName().lowercased() == "th" }) else { return false }
        return cells[first...].allSatisfy { cell in
            cell.tagName().lowercased() == "th" && !((try? cell.attr("scope")) ?? "").lowercased().hasPrefix("row")
        } && cells[..<first].allSatisfy { words(of: $0).isEmpty }
    }

    /// Whether a row of `th` cells that say `words`, further down, begins a header.
    private func beginsHeader(_ words: [String]) -> Bool {
        !isFromHead && !headerWords.contains(words)
            && words.count(where: { $0.unicodeScalars.contains(where: \.properties.isAlphabetic) }) > 1
    }

    /// Ends the header being read, if one is, whose names are in force from
    /// here on: a table's first with a name in it, or a later one with two.
    private mutating func endHeader(inHead: Bool) {
        guard !header.isEmpty else { return }
        let read = TableColumnNames(header: header)
        if read.count > (names == nil ? 0 : 1) {
            names = read
            headerWords = Set(header.map { $0.map(\.words) })
            isFromHead = inHead
        }
        header = []
    }

    /// The words of the header cell `cell`, without the numbers of pages that
    /// begin in it.
    private func words(of cell: Element) -> String {
        /// The elements inside `element` that begin a page.
        func pageBreaks(in element: Element) -> [Element] {
            element.children().array().flatMap { flow.isPageBreak($0) ? [$0] : pageBreaks(in: $0) }
        }
        return HTMLReadingText.label(of: cell, leavingOut: flow.mayHoldPageBreaks ? pageBreaks(in: cell) : [])
    }

    /// How many columns or rows `cell` spans, by its attribute `name`: 1
    /// unless it says a number.
    private static func span(_ name: String, of cell: Element) -> Int {
        guard let value = try? cell.attr(name), !value.isEmpty else { return 1 }
        return Int(value.trimmingCharacters(in: .whitespaces).prefix { $0.isASCII && $0.isNumber }) ?? 1
    }
}
