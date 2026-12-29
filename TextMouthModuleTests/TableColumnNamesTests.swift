import XCTest
@testable import TextMouthParsers

/// What is said before a table's cell, from the header cells over it (FR25),
/// and the columns a cell stands in when others span columns and rows.
final class TableColumnNamesTests: XCTestCase {

    /// The names of a header whose rows hold these cells: each its words, and
    /// how many columns it spans, one after another from the first column.
    private func names(_ rows: [(String, Int)]...) -> TableColumnNames {
        TableColumnNames(header: rows.map { row in
            var column = 0
            return row.map { words, span in
                defer { column += span }
                return .init(words, over: column..<column + span)
            }
        })
    }

    /// What `names` says before a cell in each of the first `count` columns.
    private func labels(_ names: TableColumnNames, _ count: Int) -> [String] {
        (0..<count).map { names.label(over: $0..<$0 + 1) }
    }

    // MARK: - Names

    /// Each column's name has a colon and a space, unless it ends in a colon
    /// or asks a question. An unnamed column, and one past the header, has none.
    func testEachColumnHasItsName() {
        let names = names([("Name", 1), ("Born in:", 1), ("Alive?", 1), ("  ", 1), ("Notes\n of\tthe clerk", 1)])
        XCTAssertEqual(labels(names, 6), ["Name: ", "Born in: ", "Alive? ", "", "Notes of the clerk: ", ""])
        XCTAssertEqual(names.count, 4)
        XCTAssertEqual(names.label(over: 2..<2), "", "a cell past the last column a grid has")
    }

    /// A header cell over two columns names each of them.
    func testAHeaderOverTwoColumnsNamesBoth() {
        let names = names([("Town", 1), ("Ferries", 2)])
        XCTAssertEqual(labels(names, 3), ["Town: ", "Ferries: ", "Ferries: "])
    }

    /// Two header rows are said from the top down, and a cell over several
    /// columns says only what stands over all of them.
    func testTwoHeaderRows() {
        let names = TableColumnNames(header: [
            // "Town" spans both rows, so the second has no cell for it.
            [.init("Town", over: 0..<1), .init("Population", over: 1..<3)],
            [.init("2010", over: 1..<2), .init("2020", over: 2..<3)],
        ])
        XCTAssertEqual(labels(names, 3), ["Town: ", "Population 2010: ", "Population 2020: "])
        XCTAssertEqual(names.label(over: 1..<3), "Population: ")
        XCTAssertEqual(names.label(over: 0..<2), "", "nothing stands over both the town and a year")
        XCTAssertEqual(names.label(over: 2..<4), "", "a cell that goes on past the header")
    }

    /// The same word in both rows, as where a table repeats it for want of a
    /// cell that spans them, is said once.
    func testAWordRepeatedBelowItselfIsSaidOnce() {
        XCTAssertEqual(labels(names([("Town", 1), ("Year", 1)], [("Town", 1), ("Built", 1)]), 2), ["Town: ", "Year Built: "])
    }

    /// A header cell over the whole header is a title, and one column alone
    /// needs no name.
    func testATitleAndASingleColumnNameNothing() {
        XCTAssertEqual(labels(names([("Ferries of 1910", 2)], [("Town", 1), ("Boats", 1)]), 2), ["Town: ", "Boats: "])
        let single = names([("Towns", 1)])
        XCTAssertEqual(single.label(over: 0..<1), "")
        XCTAssertEqual(single.count, 0)
        XCTAssertEqual(TableColumnNames(header: []).label(over: 0..<1), "")
    }

    /// A title typed into the first cell of a row above the header is no part of
    /// the name of that column. A word there is, where the column has no other
    /// name, and so is a unit below the names, in any column.
    func testWordsInTheFirstCellAloneAboveTheHeaderAreATitle() {
        let title = [("Ferries of 1910", 1), ("", 1), (" ", 1)], header = [("Boat", 1), ("Length", 1), ("Town", 1)]
        XCTAssertEqual(labels(names(title, header), 3), ["Boat: ", "Length: ", "Town: "])
        XCTAssertEqual(labels(names(title, [("", 3)], title, header), 3), ["Boat: ", "Length: ", "Town: "])
        XCTAssertEqual(labels(names(header, [("(name)", 1), ("", 1), ("", 1)]), 3), ["Boat (name): ", "Length: ", "Town: "])
        XCTAssertEqual(labels(names([("Boat", 1), ("", 2)], [("", 1), ("Length", 1), ("Town", 1)]), 3), ["Boat: ", "Length: ", "Town: "])
        XCTAssertEqual(labels(names(header, [("", 1), ("(m)", 1), ("", 1)]), 3), ["Boat: ", "Length (m): ", "Town: "])
        XCTAssertEqual(labels(names(title), 1), ["Ferries of 1910: "])
    }

    /// A text over a column, and a header as deep as a table, are no names.
    func testAVeryLongNameIsNone() {
        let longest = String(repeating: "a", count: TableColumnNames.maximumLength)
        XCTAssertEqual(labels(names([(longest, 1), (longest + "a", 1)]), 2), [longest + ": ", ""])
        let row = [TableColumnNames.HeaderCell("Town", over: 0..<1), .init("Boats", over: 1..<2)]
        let rows = Array(repeating: row, count: TableColumnNames.maximumRows)
        XCTAssertEqual(TableColumnNames(header: rows).count, 2)
        XCTAssertEqual(TableColumnNames(header: rows + [row]).count, 0)
    }

    // MARK: - Columns

    /// The columns of the cells of `rows`, each given by how many columns and
    /// rows it spans.
    private func places(_ rows: [[(Int, Int)]]) -> [[Range<Int>]] {
        var grid = TableGrid()
        return rows.map { row in
            grid.beginRow()
            return row.map { grid.place(columns: $0, rows: $1) }
        }
    }

    /// A cell begins after the ones before it, and after those that reach
    /// down from the rows above.
    func testCellsMakeWayForThoseThatSpan() {
        XCTAssertEqual(places([
            [(1, 2), (2, 1), (1, 3)],
            [(1, 1), (1, 1)],
            [(2, 1), (1, 1), (1, 1)],
            [(1, 1), (1, 1), (1, 1), (1, 1)],
        ]), [
            [0..<1, 1..<3, 3..<4],
            [1..<2, 2..<3],
            // The last cell stands past the one still reaching down.
            [0..<2, 2..<3, 4..<5],
            [0..<1, 1..<2, 2..<3, 3..<4],
        ])
    }

    /// A cell of 0 rows reaches to its group's end, and none reaches further.
    func testNoCellReachesOutOfItsGroup() {
        var grid = TableGrid()
        grid.beginRow()
        XCTAssertEqual(grid.place(rows: 0), 0..<1)
        XCTAssertEqual(grid.place(rows: 9), 1..<2)
        for _ in 0..<3 {
            grid.beginRow()
            XCTAssertEqual(grid.place(), 2..<3)
        }
        grid.endGroup()
        grid.beginRow()
        XCTAssertEqual(grid.place(), 0..<1)
    }

    /// Spans that no table has are held to what a grid can hold.
    func testSpansOutOfAnyMeasure() {
        XCTAssertEqual(places([[(0, 1), (-4, -1), (Int.max, Int.max), (1, 1)], [(1, 1)]]), [
            [0..<1, 1..<2, 2..<TableGrid.maximumColumns, TableGrid.maximumColumns..<TableGrid.maximumColumns],
            // The second cell takes the rest of its group's rows, and the third every row there is.
            [0..<1],
        ])
    }
}
