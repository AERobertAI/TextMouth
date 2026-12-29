import Foundation

/// What is said before the cells of a DTBook file's tables whose headers name
/// their columns (FR25), by HTML's rule (`MarkupTableNames`).
///
/// The converter writes each cell before it has read the rest of its row, and
/// only the whole row shows whether it is a header. So it reads such a file
/// twice: the first reading notes here what each cell is and says, and the
/// second one says the names.
struct DTBookTableNames {
    /// What is said before each cell that has a name, by the cell's number in
    /// the file.
    private(set) var labels: [Int: String] = [:]
    /// The tables being read, innermost last.
    private var tables: [OpenTable] = []

    /// A table being read.
    private struct OpenTable {
        /// The names of the rows read so far.
        var names = MarkupTableNames()
        /// The cells of the row being read: each one's number in the file, what
        /// its tag says, and its Markdown once it has ended.
        var row: [(number: Int, cell: MarkupTableNames.Cell, markdown: String)] = []
        /// What is said before the table's cells, by their numbers.
        var labels: [Int: String] = [:]
    }

    /// A table begins.
    mutating func beginTable() { tables.append(OpenTable()) }

    /// The file's cell `number` begins, a `th` (`isHeader`) or a `td`. One
    /// outside any table, in damaged markup, has no name.
    mutating func beginCell(_ number: Int, isHeader: Bool, attributes: [String: String]) {
        guard !tables.isEmpty else { return }
        tables[tables.count - 1].row.append((number, MarkupTableNames.Cell(isHeader: isHeader) { attributes[$0] }, ""))
    }

    /// The cell `number` ends, written as `markdown`.
    mutating func endCell(_ number: Int, markdown: String) {
        guard let index = tables.last?.row.lastIndex(where: { $0.number == number }) else { return }
        tables[tables.count - 1].row[index].markdown = markdown
    }

    /// A row ends, one of a `thead` or not.
    mutating func endRow(inHead: Bool) {
        guard var table = tables.popLast() else { return }
        let row = table.row
        let labels = table.names.readRow(row.map(\.cell), inHead: inHead) { Self.words(of: row[$0].markdown) }
        for (cell, label) in zip(row, labels) where !label.isEmpty { table.labels[cell.number] = label }
        table.row = []
        tables.append(table)
    }

    /// A `thead` (`isHead`), a `tbody` or a `tfoot` ends.
    mutating func endGroup(isHead: Bool) {
        guard !tables.isEmpty else { return }
        tables[tables.count - 1].names.endGroup(isHead: isHead)
    }

    /// A table ends. One whose names have no room in the text has none.
    mutating func endTable() {
        guard let table = tables.popLast(), TableExtraction.current?.takesNames(table.labels.values) != false else { return }
        labels.merge(table.labels) { first, _ in first }
    }

    /// What the cell written as `markdown` says.
    private static func words(of markdown: String) -> String {
        (try? MarkdownDocParser.parse(markdown: markdown, title: ""))?.chapters.first?.text ?? ""
    }
}
