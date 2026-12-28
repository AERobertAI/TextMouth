import Foundation
import SwiftSoup
import TextMouthBase

/// What is said before the cells of one table that is written in markup, as
/// HTML writes it and DTBook after it, whose header names its columns (FR25).
/// Its rows are read from the top down.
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
///   are, and the names go on after them. Right below the header, a heading is
///   one that says something in its first cell alone, and that no cell of the
///   header reaches into.
/// - One in which two cells or more hold letters is a header of its own, unless
///   a `thead` gave the names.
/// - Any other is a row like the rest, as the totals are.
///
/// A header's row of one cell alone is the table's title.
struct MarkupTableNames {
    /// A cell of a row, as its tag describes it.
    struct Cell {
        /// Whether it is a `th`, and whether that says it names its row.
        let isHeader, namesRow: Bool
        /// How many columns and rows it spans.
        let columns, rows: Int

        /// The cell of a `th` or a `td`, whose attributes `attribute` gives.
        init(isHeader: Bool, attribute: (String) -> String?) {
            self.isHeader = isHeader
            namesRow = isHeader && (attribute("scope") ?? "").lowercased().hasPrefix("row")
            columns = TableGrid.span(attribute("colspan"))
            rows = TableGrid.span(attribute("rowspan"))
        }
    }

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

    /// Reads the next row, made of `cells`, and returns what is said before
    /// each of them; nothing for a row that says no name.
    /// - Parameters:
    ///   - inHead: Whether the row is in a `thead`.
    ///   - words: What a cell of the row says, by its place in `cells`. Only a
    ///     row that may be a header is asked for them.
    mutating func readRow(_ cells: [Cell], inHead: Bool, words: (Int) -> String) -> [String] {
        grid.beginRow()
        let isWhole = !grid.isReachedFromAbove
        let columns = cells.map { grid.place(columns: $0.columns, rows: $0.rows) }
        guard !cells.isEmpty else { return [] }
        if inHead || isOfHeaderCells(cells, words: words) {
            // A title, or a heading over the rows below it.
            if cells.count == 1, isWhole { return [] }
            let said = cells.indices.map(words)
            if !inHead, isWhole, !said[0].isEmpty, said.dropFirst().allSatisfy(\.isEmpty),
               header.joined().contains(where: { $0.columns.lowerBound > 0 && !$0.words.isEmpty }) {
                // A heading right below the header, whose names are in force from here on
                endHeader(inHead: false)
                return []
            }
            if inHead || !header.isEmpty || (names == nil && !hasReadRow) || beginsHeader(said) {
                header.append(zip(said, columns).map { TableColumnNames.HeaderCell($0, over: $1) })
                return []
            }
            if headerWords.contains(said) || said.count(where: { !$0.isEmpty }) < 2 { return [] }
        }
        endHeader(inHead: false)
        hasReadRow = true
        guard let names else { return [] }
        return columns.map { names.label(over: $0) }
    }

    /// Ends a `thead` (`isHead`), a `tbody` or a `tfoot`, which no cell reaches out of.
    mutating func endGroup(isHead: Bool) {
        endHeader(inHead: isHead)
        grid.endGroup()
    }

    /// Whether a row of `cells` is made as a header's are: of `th` cells that
    /// don't say they name their row, after empty ones at most.
    private func isOfHeaderCells(_ cells: [Cell], words: (Int) -> String) -> Bool {
        guard let first = cells.firstIndex(where: \.isHeader) else { return false }
        return cells[first...].allSatisfy { $0.isHeader && !$0.namesRow } && (0..<first).allSatisfy { words($0).isEmpty }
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
}

/// What is said before the cells of one HTML table (`MarkupTableNames`), for
/// both readers of HTML: the Markdown converter and the direct one
/// (`HTMLReadingText`). A table that only lays out a page
/// (`role="presentation"`) has no names, and a table inside a cell has its own.
struct HTMLTableNames {
    /// What is said before a cell: its column's name, a colon, and a space.
    /// Only the cells that have one are in it.
    private(set) var labels: [ObjectIdentifier: String] = [:]

    /// Which elements of the document are read.
    private let flow: PublicationSemantics.ReadingFlow
    /// The names of the rows read so far.
    private var names = MarkupTableNames()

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
                names.endGroup(isHead: isHead)
            }
        }
        if TableExtraction.current?.takesNames(labels.values) == false { labels = [:] }
    }

    /// The children of `element` with one of `tags` that are read.
    private func read(_ element: Element, _ tags: Set<String>) -> [Element] {
        element.children().array().filter { tags.contains($0.tagName().lowercased()) && !flow.excludes($0) }
    }

    /// Notes what is said before the cells of `row`, the table's next.
    private mutating func readRow(_ row: Element, inHead: Bool) {
        let cells = read(row, ["td", "th"])
        let labels = names.readRow(
            cells.map { cell in MarkupTableNames.Cell(isHeader: cell.tagName().lowercased() == "th") { try? cell.attr($0) } },
            inHead: inHead, words: { [flow] in Self.words(of: cells[$0], flow: flow) }
        )
        for (cell, label) in zip(cells, labels) where !label.isEmpty { self.labels[ObjectIdentifier(cell)] = label }
    }

    /// The words of the header cell `cell`, without the numbers of pages that
    /// begin in it and of notes: "Year", of a row that reads "Boat, Year1".
    private static func words(of cell: Element, flow: PublicationSemantics.ReadingFlow) -> String {
        /// The elements inside `element` that hold such a number.
        func numbers(in element: Element) -> [Element] {
            element.children().array().flatMap { flow.isPageBreak($0) || flow.isNoteLink($0) ? [$0] : numbers(in: $0) }
        }
        return HTMLReadingText.label(of: cell, leavingOut: numbers(in: cell))
    }
}
