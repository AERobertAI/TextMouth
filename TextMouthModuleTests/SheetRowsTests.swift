import XCTest
@testable import TextMouthParsers

private extension SheetRow {
    /// Where a place in one of the row's lines stands in the other, by the
    /// row's own cells, as if each line were a whole text.
    func offset(_ offset: Int, toNames: Bool) -> Int { cells(alone: 0, named: 0).offset(offset, toNames: toNames) }
}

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

    // MARK: - A Whole Text Both Ways

    /// A workbook's text in each of its readings, and the map to each from
    /// the other.
    private struct Workbook {
        /// The text read as each reading says, and the map to it.
        private var texts: [TableReading: (content: DocumentContent, cells: TableCellMap)] = [:]

        /// Reads what `fill` writes both ways, as a rebuild that changes its
        /// book's reading does.
        init(limits: SheetLimits = .standard, _ fill: (SheetBookWriter) throws -> Void) throws {
            for reading in TableReading.allCases {
                let extraction = TableExtraction(reading: reading, keepingSheetRows: true)
                let markdown = try TableExtraction.$current.withValue(extraction) {
                    let writer = SheetBookWriter(limits: limits)
                    try fill(writer)
                    return try writer.finish()
                }
                let content = ContentMarkdown.parseMultiChapterMarkdown(markdown, bookTitle: "Stock", bookAuthor: "")
                texts[reading] = (content, try XCTUnwrap(extraction.tableCells(in: content)))
            }
        }

        /// The text read as `reading` says.
        func text(_ reading: TableReading) throws -> String { try XCTUnwrap(content(reading).chapters.first).text }

        /// The content read as `reading` says.
        func content(_ reading: TableReading) throws -> DocumentContent { try XCTUnwrap(texts[reading]).content }

        /// The text the map to the one read as `reading` says came from.
        func former(of reading: TableReading) throws -> DocumentContent { try XCTUnwrap(texts[reading]).cells.former }

        /// Where every offset of the other text goes in the one read as
        /// `reading` says, its end included.
        func places(to reading: TableReading) throws -> [Int] {
            let cells = try XCTUnwrap(texts[reading]).cells
            let other = try text(reading == .commas ? .columnNames : .commas)
            return (0...other.utf16.count).map { cells.offset($0, inChapter: 0) }
        }
    }

    /// Two sheets, each with a title above its names, gaps, and rows past its
    /// last name, whose cells `cell` gives, always as long for the same place.
    private func stock(_ cell: @escaping (_ sheet: Int, _ row: Int, _ column: Int) -> String) throws -> Workbook {
        try Workbook { writer in
            for sheet in 1...2 {
                writer.beginSheet(named: "Shed \(sheet)")
                try writer.addRow(["Counted on Tuesday"])
                try writer.addRow(["Item", "", "Count", "Ready?"])
                for row in 1...40 {
                    let gap = row.isMultiple(of: 3) ? 1 : row.isMultiple(of: 5) ? 0 : 9
                    try writer.addRow((0..<(row.isMultiple(of: 7) ? 5 : 4)).map { $0 == gap ? "" : cell(sheet, row, $0) })
                }
            }
        }
    }

    /// The text a map comes from is, letter for letter and heading for
    /// heading, what the file reads as the other way: the text its book had.
    func testTheFormerTextIsTheOtherReading() throws {
        let workbook = try stock { "s\($0)r\($1 + 100)c\($2)" }
        for (reading, other) in [(TableReading.commas, TableReading.columnNames), (.columnNames, .commas)] {
            let former = try workbook.former(of: reading), expected = try workbook.content(other)
            XCTAssertEqual(former.chapters.map(\.text), expected.chapters.map(\.text))
            XCTAssertEqual(former.allHeadings.map(\.text), ["Shed 1", "Shed 2"])
            XCTAssertEqual(former.allHeadings.map(\.id), expected.allHeadings.map(\.id))
        }
        XCTAssertNotEqual(try workbook.text(.commas), try workbook.text(.columnNames))
    }

    /// Every place in a cell goes to the same character of that cell in the
    /// other reading, both ways, and to the same offsets when every cell of
    /// both sheets says one word, where no words could tell the rows apart.
    func testEveryPlaceStaysInItsOwnCell() throws {
        let telling = try stock { "s\($0)r\($1 + 100)c\($2)" }
        let alike = try stock { _, _, _ in "allalike" }
        let alone = try telling.text(.commas) as NSString
        let named = try telling.text(.columnNames) as NSString
        let toNames = try telling.places(to: .columnNames), toCells = try telling.places(to: .commas)
        var cells = 0
        for sheet in 1...2 {
            for row in 1...40 {
                for column in 0..<5 {
                    let word = "s\(sheet)r\(row + 100)c\(column)"
                    let from = alone.range(of: word), to = named.range(of: word)
                    guard from.location != NSNotFound else { continue }
                    cells += 1
                    // Inside the cell, and just after it.
                    for unit in 1...from.length {
                        XCTAssertEqual(toNames[from.location + unit], to.location + unit, "\(word), \(unit) in")
                        XCTAssertEqual(toCells[to.location + unit], from.location + unit, "\(word), \(unit) in, back")
                    }
                    // Its start, where its column's name begins.
                    let name = ["Item: ", "", "Count: ", "Ready? ", ""][column]
                    XCTAssertEqual(toNames[from.location], to.location - name.utf16.count, word)
                    XCTAssertEqual(toCells[to.location - name.utf16.count], from.location, word)
                }
            }
        }
        XCTAssertEqual(cells, 292, "the sheets don't hold the cells this test is about")
        XCTAssertEqual(toNames, try alike.places(to: .columnNames))
        XCTAssertEqual(toCells, try alike.places(to: .commas))
    }

    /// Titles, names, headings, the notice of a cut sheet, and the ends of
    /// the text stay at their characters, and no two places change order.
    func testEverythingThatIsNoNamedRowStaysAtItsCharacter() throws {
        var limits = SheetLimits()
        limits.rowsPerSheet = 3
        let workbook = try inEnglish {
            try Workbook(limits: limits) { writer in
                for sheet in ["Linen", "Linen, Amount"] {
                    writer.beginSheet(named: sheet)
                    try writer.addRow(["Linen", "Amount"])
                    for _ in 1...4 { try writer.addRow(["Linen", "Amount"]) }
                }
            }
        }
        XCTAssertEqual(try workbook.text(.columnNames).components(separatedBy: "\n\n"), [
            "Linen", "Linen, Amount", "Linen: Linen, Amount: Amount", "Linen: Linen, Amount: Amount",
            "TextMouth read only the first 3 rows of this sheet.",
            "Linen, Amount", "Linen, Amount", "Linen: Linen, Amount: Amount", "Linen: Linen, Amount: Amount",
            "TextMouth read only the first 3 rows of this sheet.",
        ])
        for (reading, other) in [(TableReading.commas, TableReading.columnNames), (.columnNames, .commas)] {
            let from = try workbook.text(other), to = try workbook.text(reading)
            let places = try workbook.places(to: reading)
            XCTAssertEqual(places, places.sorted(), "to \(reading)")
            XCTAssertEqual(places.last, to.utf16.count, "to \(reading)")
            // The lines that read alike, by where each begins in both texts.
            var starts = (from: 0, to: 0)
            for (line, otherLine) in zip(from.components(separatedBy: "\n"), to.components(separatedBy: "\n")) {
                if line == otherLine {
                    for unit in 0...line.utf16.count { XCTAssertEqual(places[starts.from + unit], starts.to + unit, line) }
                }
                starts = (starts.from + line.utf16.count + 1, starts.to + otherLine.utf16.count + 1)
            }
        }
    }

    /// A file of one row, or of one column, reads alike both ways, so its
    /// map moves nothing.
    func testATableWithoutNamesToSayMovesNothing() throws {
        for rows in [[["Linen", "40"]], [["Linen"], ["Felt"], ["Cotton"]]] {
            let workbook = try Workbook { writer in
                writer.beginSheet(named: nil)
                for row in rows { try writer.addRow(row) }
            }
            let text = try workbook.text(.commas)
            XCTAssertEqual(try workbook.text(.columnNames), text)
            XCTAssertEqual(try workbook.places(to: .columnNames), Array(0...text.utf16.count))
        }
    }

    /// Text beyond ASCII is counted as saved places count it, and what
    /// Markdown would read as its own is still the row's.
    func testMarksAndMarkdownInCells() throws {
        let workbook = try Workbook { writer in
            writer.beginSheet(named: nil)
            try writer.addRow(["# Señal", "1. Größe", "*🧵*"])
            try writer.addRow(["- 🪡 e\u{301}", "<b>&amp;</b>", "[x](y)"])
            try writer.addRow(["> \u{feff}naïve", "| a | b |", "`c` \\"])
        }
        XCTAssertEqual(try workbook.text(.columnNames).components(separatedBy: "\n\n"), [
            "# Señal, 1. Größe, *🧵*",
            "# Señal: - 🪡 e\u{301}, 1. Größe: <b>&amp;</b>, *🧵*: [x](y)",
            "# Señal: > \u{feff}naïve, 1. Größe: | a | b |, *🧵*: `c` \\",
        ])
        let alone = try workbook.text(.commas) as NSString, named = try workbook.text(.columnNames) as NSString
        let places = try workbook.places(to: .columnNames)
        for words in ["e\u{301}", "amp", "](y", "naïve", " b |", "` \\"] {
            let from = alone.range(of: words, options: .literal).location
            XCTAssertEqual(places[from], named.range(of: words, options: .literal).location, words)
        }
    }

    /// A zero-width space that ends the last cell, which a text's trimmed end
    /// loses, keeps no map from being made.
    func testAnInvisibleSpaceAtTheEndOfTheText() throws {
        let workbook = try Workbook { writer in
            writer.beginSheet(named: nil)
            for row in [["Item", "Count"], ["Pens\u{200b}", "12"], ["Ink", "3\u{200b}"]] { try writer.addRow(row) }
        }
        XCTAssertEqual(try workbook.former(of: .columnNames).chapters.map(\.text), [try workbook.text(.commas)])
        XCTAssertEqual(try workbook.places(to: .columnNames).last, try workbook.text(.columnNames).utf16.count)
    }

    /// A row of zero-width spaces alone is lost where a text begins or ends,
    /// and is a line of its own anywhere else, never the empty line before a
    /// row. It keeps no map from being made, and moves no other row's places.
    func testRowsOfInvisibleSpacesAlone() throws {
        let unseen = ["\u{200b}"]
        let workbook = try Workbook { writer in
            writer.beginSheet(named: nil)
            for row in [unseen, unseen, ["Item", "Count"], unseen, ["Pens", "12"], unseen, unseen, ["Ink", "3"], unseen, unseen] {
                try writer.addRow(row)
            }
        }
        for (reading, other) in [(TableReading.commas, TableReading.columnNames), (.columnNames, .commas)] {
            let from = try workbook.text(other) as NSString, to = try workbook.text(reading) as NSString
            let places = try workbook.places(to: reading)
            for word in ["Count", "Pens", "12", "Ink", "3"] {
                XCTAssertEqual(places[from.range(of: word).location + 1], to.range(of: word).location + 1, "\(word), to \(reading)")
            }
        }
        XCTAssertEqual(try workbook.former(of: .columnNames).chapters.map(\.text), [try workbook.text(.commas)])
    }

    /// Text that doesn't hold a row its reading kept gives no map, rather
    /// than one that is a row out from there on.
    func testATextWithoutOneOfItsRowsHasNoMap() throws {
        let extraction = TableExtraction(reading: .columnNames, keepingSheetRows: true)
        TableExtraction.$current.withValue(extraction) {
            var lines = SheetRowLines()
            for row in [["Item", "Count"], ["Pens", "12"], ["Ink", "3"]] { _ = lines.line(of: row) }
        }
        for lines in [
            ["Item, Count", "Item: Pens, Count: 12"],
            ["Item, Count", "Item: Ink, Count: 3"],
            ["Item, Count", "Item: Pens, Count: 12.", "Item: Ink, Count: 3"],
        ] {
            let content = DocumentContent(
                title: "Stock", author: "", chapters: [Chapter(title: "Stock", text: lines.joined(separator: "\n\n"))]
            )
            XCTAssertThrowsError(try extraction.tableCells(in: content), "\(lines)") { XCTAssertEqual($0 as? TableCellMap.Refusal, .rowMissing) }
        }
    }
}
