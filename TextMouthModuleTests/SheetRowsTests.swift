import XCTest
@testable import TextMouthParsers

/// One row of a spreadsheet read both ways (FR58): its cells alone, and each
/// after its column's name, with every place of one found in the other.
final class SheetRowsTests: XCTestCase {

    /// A row with an empty cell between two others, one after its last named
    /// column, and words that repeat, so that only its cells tell places apart.
    private let row = SheetRow(["", "12", "", "", "12", "x"], labels: ["Item: ", "Count: ", "Left: ", "Unit: ", "", ""])

    // MARK: - The Two Lines

    /// Each line says the cells as its reading does.
    func testTheTwoLines() {
        XCTAssertEqual(row.alone, ", 12, , , 12, x")
        XCTAssertEqual(row.named, "Count: 12, 12, x")
        let names = SheetRow(["Item", "", "Count"], labels: nil)
        XCTAssertEqual(names.alone, "Item, , Count")
        XCTAssertEqual(names.named, names.alone, "a row before the names have come reads alike both ways")
    }

    // MARK: - Places

    /// The offset in one line of the text `mark` after the first `skipping`
    /// of them.
    private func offset(of mark: String, in line: String, skipping: Int = 0) throws -> Int {
        var from = line.startIndex
        for _ in 0..<skipping { from = try XCTUnwrap(line.range(of: mark, range: from..<line.endIndex)).upperBound }
        return line.utf16.distance(from: line.startIndex, to: try XCTUnwrap(line.range(of: mark, range: from..<line.endIndex)).lowerBound)
    }

    /// A cell's start goes to its column's name, so the name is heard; a
    /// place in a name comes back to the cell's start.
    func testACellsStartIsItsColumnsName() throws {
        let row = SheetRow(["Linen", "40 metres"], labels: ["Material: ", "Amount: "])
        XCTAssertEqual(row.offset(0, toNames: true), 0)
        XCTAssertEqual(row.offset(try offset(of: "40", in: row.alone), toNames: true), try offset(of: "Amount", in: row.named))
        for place in try offset(of: "Amount", in: row.named)...offset(of: "40", in: row.named) {
            XCTAssertEqual(row.offset(place, toNames: false), try offset(of: "40", in: row.alone), "from \(place)")
        }
    }

    /// A place inside a cell stays at its character, the second of two equal
    /// cells in the second.
    func testAPlaceInsideACellStaysAtItsCharacter() throws {
        for (skipped, cell) in [(0, "first"), (1, "second")] {
            let alone = try offset(of: "12", in: row.alone, skipping: skipped) + 1
            let named = try offset(of: "12", in: row.named, skipping: skipped) + 1
            XCTAssertEqual(row.offset(alone, toNames: true), named, "the \(cell) cell, to the names")
            XCTAssertEqual(row.offset(named, toNames: false), alone, "the \(cell) cell, back")
        }
    }

    /// Places between two cells, and before the first that says something,
    /// never go back past what was heard, nor over a word that wasn't.
    func testPlacesBetweenCellsStayBetweenThem() throws {
        // The two units before the first cell with words.
        XCTAssertEqual(row.offset(0, toNames: true), 0)
        XCTAssertEqual(row.offset(1, toNames: true), 0)
        // From the end of the first "12" to the start of the second.
        let end = try offset(of: "12", in: row.alone) + 2
        let next = try offset(of: "12", in: row.alone, skipping: 1)
        let namedNext = try offset(of: "12", in: row.named, skipping: 1)
        XCTAssertEqual((end...next).map { row.offset($0, toNames: true) }, [9, 10, 11, 11, 11, 11, 11])
        XCTAssertEqual(namedNext, 11)
        XCTAssertEqual((9...11).map { row.offset($0, toNames: false) }, [end, end + 1, next])
    }

    /// Both ways, over every offset: places keep their order, an end stays an
    /// end, and a place that has gone to the names and back is where it was,
    /// or, from an empty cell, at the next cell's start.
    func testEveryOffsetKeepsItsOrderAndComesBack() {
        for toNames in [true, false] {
            let (from, to) = toNames ? (row.alone, row.named) : (row.named, row.alone)
            let places = (0...from.utf16.count).map { row.offset($0, toNames: toNames) }
            XCTAssertEqual(places, places.sorted(), "to names: \(toNames)")
            XCTAssertEqual(places.last, to.utf16.count, "to names: \(toNames)")
        }
        let back = (0...row.alone.utf16.count).map { row.offset(row.offset($0, toNames: true), toNames: false) }
        XCTAssertEqual(back, [2, 2, 2, 3, 4, 5, 10, 10, 10, 10, 10, 11, 12, 13, 14, 15])
    }

    /// A row that reads alike both ways moves nothing.
    func testTheRowOfNamesMovesNothing() {
        let names = SheetRow(["Item", "", "Count"], labels: nil)
        XCTAssertEqual((0...names.alone.utf16.count).map { names.offset($0, toNames: true) }, Array(0...names.alone.utf16.count))
        XCTAssertEqual((0...names.alone.utf16.count).map { names.offset($0, toNames: false) }, Array(0...names.alone.utf16.count))
    }

    // MARK: - Rows Kept

    /// An extraction asked to keep a sheet's rows keeps each in both its
    /// readings, whichever of them it reads; one that isn't keeps none.
    func testAnExtractionKeepsItsRowsWhenAsked() throws {
        for reading in TableReading.allCases {
            let keeping = TableExtraction(reading: reading, keepingSheetRows: true)
            let lines = TableExtraction.$current.withValue(keeping) {
                var lines = SheetRowLines()
                return [["Material", "Amount"], ["Linen", "40 metres"]].map { lines.line(of: $0) }
            }
            let kept = try XCTUnwrap(keeping.sheetRows)
            XCTAssertEqual(kept.map(\.alone), ["Material, Amount", "Linen, 40 metres"])
            XCTAssertEqual(kept.map(\.named), ["Material, Amount", "Material: Linen, Amount: 40 metres"])
            XCTAssertEqual(lines, kept.map { reading == .columnNames ? $0.named : $0.alone })
        }
        let plain = TableExtraction(reading: .columnNames)
        TableExtraction.$current.withValue(plain) {
            var lines = SheetRowLines()
            _ = lines.line(of: ["a", "b"])
        }
        XCTAssertNil(plain.sheetRows)
    }
}
