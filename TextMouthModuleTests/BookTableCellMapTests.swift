import XCTest
@testable import TextMouthParsers

/// The way from a book's text with its tables' column names (FR25) to the
/// same text without them, and back: the text says itself where its names
/// stand, so every place keeps its character in its own cell.
final class BookTableCellMapTests: XCTestCase {

    // MARK: - The Book

    /// A chapter with a table, a heading, and a table again, whose cells
    /// `cell` writes, by the table, the row and the column.
    private func markup(_ cell: (_ table: Int, _ row: Int, _ column: Int) -> String) -> String {
        let tables = (1...2).map { table in
            let rows = (1...12).map { row in
                "<tr>" + (0..<4).map { "<td>\(row % 4 == 0 && $0 == 1 ? "" : cell(table, row, $0))</td>" }.joined() + "</tr>"
            }
            return "<table><tr><th>Item</th><th>Finish</th><th></th><th>Amount</th></tr>\(rows.joined())</table>"
        }
        return "<h2>Shed</h2><p>What is there.</p>\(tables[0])<h2>Loft</h2>\(tables[1])<p>Counted in May.</p>"
    }

    /// The HTML `body` as its book's content.md reads, its tables read as
    /// `reading` says.
    private func content(_ body: String, _ reading: TableReading) throws -> DocumentContent {
        let extraction = TableExtraction(reading: reading)
        let markdown = try TableExtraction.$current.withValue(extraction) {
            extraction.marked(try HTMLToMarkdownConverter.convert("<html><body>\(body)</body></html>"), mayContainPipeTables: false)
        }
        return try ContentMarkdown.parseMultiChapterMarkdownRefusing(markdown, bookTitle: "Goods", bookAuthor: "")
    }

    /// `body` read both ways, and the maps between the two texts.
    private struct Both {
        let alone: DocumentContent, named: DocumentContent
        let toNames: TableCellMap, toCells: TableCellMap

        /// Where every place of the one text stands in the other.
        func places(toNames: Bool) throws -> [Int] {
            let from = toNames ? alone : named, map = toNames ? self.toNames : toCells
            return try (0...XCTUnwrap(from.chapters.first).text.utf16.count).map { map.offset($0, inChapter: 0) }
        }
    }

    private func both(_ body: String, file: StaticString = #filePath, line: UInt = #line) throws -> Both {
        let alone = try content(body, .commas), named = try content(body, .columnNames)
        return Both(
            alone: alone, named: named,
            toNames: try XCTUnwrap(TableCellMap(toNamesIn: named), "no way to the names", file: file, line: line),
            toCells: try XCTUnwrap(TableCellMap(to: alone, fromNamesIn: named), "no way back", file: file, line: line)
        )
    }

    // MARK: - The Texts

    /// Each map finds places in what the new text would have been the other
    /// way, letter for letter and heading for heading, and a text without its
    /// names brings the map to itself.
    func testTheFormerTextIsTheOtherReading() throws {
        let texts = try both(markup { "t\($0)r\($1 + 100)c\($2)" })
        let without = try XCTUnwrap(TableCellMap.withoutNames(in: texts.named))
        let bare = try XCTUnwrap(without.tableCells)
        for (found, expected) in [
            (texts.toNames.former, texts.alone), (texts.toCells.former, texts.named), (without, texts.alone), (bare.former, texts.named),
        ] {
            XCTAssertEqual(found.chapters.map(\.text), expected.chapters.map(\.text))
            XCTAssertEqual(found.allHeadings.map(\.id), expected.allHeadings.map(\.id))
            XCTAssertFalse(found.saysColumnNames, "a map's text still tells its names apart")
        }
        for offset in 0...(texts.named.chapters.first?.text.utf16.count ?? 0) {
            XCTAssertEqual(bare.offset(offset, inChapter: 0), texts.toCells.offset(offset, inChapter: 0), "\(offset)")
        }
    }

    /// A text without names has no map, and neither have two texts that
    /// differ in more than their names, as when one of them was edited.
    func testTextsWithoutAMap() throws {
        let body = markup { _, _, column in "cell \(column)" }
        let alone = try content(body, .commas), named = try content(body, .columnNames)
        XCTAssertNil(TableCellMap(toNamesIn: alone))
        XCTAssertNil(TableCellMap.withoutNames(in: alone))
        XCTAssertNil(TableCellMap(to: alone, fromNamesIn: alone))
        for edited in [
            body.replacingOccurrences(of: "in May", with: "in June"), body.replacingOccurrences(of: "<h2>Loft</h2>", with: "<p>Loft</p>"),
        ] {
            XCTAssertNil(TableCellMap(to: try content(edited, .commas), fromNamesIn: named), edited)
        }
        // The same words to a reader, but written with fewer characters.
        let composed = DocumentContent(title: "", author: "", chapters: [Chapter(title: "", text: "Caf\u{00E9}, Rope")])
        let decomposed = DocumentContent(
            title: "", author: "", chapters: [Chapter(title: "", text: "Cafe\u{0301}, Item: Rope", columnNames: [7..<13])]
        )
        XCTAssertEqual(TableCellMap.withoutNames(in: decomposed)?.chapters.map(\.text), composed.chapters.map(\.text))
        XCTAssertNil(TableCellMap(to: composed, fromNamesIn: decomposed), "texts of other lengths were taken for one")
    }

    // MARK: - The Places

    /// Every place in a cell goes to the same character of that cell, both
    /// ways, and to the same offsets when all cells say one word, where no
    /// words could tell the rows apart.
    func testEveryPlaceStaysInItsOwnCell() throws {
        let telling = try both(markup { "t\($0)r\($1 + 100)c\($2)" }), alike = try both(markup { _, _, _ in "allalike" })
        let alone = try XCTUnwrap(telling.alone.chapters.first).text as NSString
        let named = try XCTUnwrap(telling.named.chapters.first).text as NSString
        let toNames = try telling.places(toNames: true), toCells = try telling.places(toNames: false)
        var cells = 0
        for table in 1...2 {
            for row in 1...12 {
                for (column, name) in ["Item: ", "Finish: ", "", "Amount: "].enumerated() {
                    let word = "t\(table)r\(row + 100)c\(column)"
                    let from = alone.range(of: word), to = named.range(of: word)
                    guard from.location != NSNotFound else { continue }
                    cells += 1
                    for unit in 1...from.length {
                        XCTAssertEqual(toNames[from.location + unit], to.location + unit, "\(word), \(unit) in")
                        XCTAssertEqual(toCells[to.location + unit], from.location + unit, "\(word), \(unit) in, back")
                    }
                    // Its start, where its column's name begins; from within the name too.
                    XCTAssertEqual(toNames[from.location], to.location - name.utf16.count, word)
                    for unit in 0...name.utf16.count { XCTAssertEqual(toCells[to.location - unit], from.location, "\(word), \(unit) before") }
                }
            }
        }
        XCTAssertEqual(cells, 90, "the tables don't hold the cells this test is about")
        XCTAssertEqual(toNames, try alike.places(toNames: true))
        XCTAssertEqual(toCells, try alike.places(toNames: false))
        for places in [toNames, toCells] { XCTAssertEqual(places, places.sorted(), "two places changed their order") }
        XCTAssertEqual(toNames.last, named.length)
        XCTAssertEqual(toCells.last, alone.length)
    }

    /// Paragraphs, headings and the rows of names stay at their characters.
    func testWhatHasNoNameStaysAtItsCharacter() throws {
        let texts = try both(markup { _, _, _ in "allalike" })
        let alone = try XCTUnwrap(texts.alone.chapters.first).text as NSString
        let named = try XCTUnwrap(texts.named.chapters.first).text as NSString
        for words in ["Shed", "What is there.", "Item, Finish, Amount", "Loft", "Counted in May."] {
            let from = alone.range(of: words), to = named.range(of: words)
            for unit in 0...from.length {
                XCTAssertEqual(texts.toNames.offset(from.location + unit, inChapter: 0), to.location + unit, words)
                XCTAssertEqual(texts.toCells.offset(to.location + unit, inChapter: 0), from.location + unit, words)
            }
        }
        for (from, to) in zip(texts.alone.allHeadings, texts.named.allHeadings) {
            XCTAssertEqual(texts.toNames.heading(withFormerID: from.id, among: texts.named.allHeadings)?.id, to.id)
            XCTAssertEqual(texts.toCells.heading(withFormerID: to.id, among: texts.alone.allHeadings)?.id, from.id)
        }
        XCTAssertEqual(texts.toNames.offset(7, inChapter: 3), 7, "a chapter that isn't there has no cells")
    }

    /// A chapter's text loses white space at its ends, zero-width spaces too,
    /// which a name before a first cell keeps.
    func testAFirstCellThatBeginsWithAnInvisibleSpace() throws {
        let named = DocumentContent(
            title: "", author: "",
            chapters: [Chapter(title: "", text: "Item: \u{200B}Rope, Amount: 9", columnNames: [0..<6, 13..<21])]
        )
        let map = try XCTUnwrap(TableCellMap(toNamesIn: named))
        XCTAssertEqual(map.former.chapters.map(\.text), ["Rope, 9"])
        // The start at the first name, "o" at its character, "9" at its name, and the end.
        XCTAssertEqual([0, 1, 6, 7].map { map.offset($0, inChapter: 0) }, [0, 8, 13, 22])
    }
}
