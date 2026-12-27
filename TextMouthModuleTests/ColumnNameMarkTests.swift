import XCTest
@testable import TextMouthParsers

/// How content.md keeps the names of a table's columns (FR25), and how its
/// reading says them: from a mark in a cell, from a row's own words, or from
/// the header row of a Markdown file.
final class ColumnNameMarkTests: XCTestCase {

    /// The mark of a cell in the column `name`, and the one after a name of
    /// `length` units, as content.md holds them.
    private func mark(_ name: String) -> String { ColumnNameMark.name(name).markdown }
    private func end(_ length: Int) -> String { ColumnNameMark.end(length: length).markdown }

    /// `markdown` as a chapter whose tables read as `tables` says.
    private func chapter(_ markdown: String, _ tables: ContentMarkdown.TableLines?) throws -> Chapter {
        try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true, tables: tables)
    }

    /// The names that `chapter` says it says, cut out of its text.
    private func names(_ chapter: Chapter) -> [String] {
        chapter.columnNames.map { (chapter.text as NSString).substring(with: NSRange($0)) }
    }

    // MARK: - The Marks

    /// A mark is read back as it was written, whatever its name holds, and
    /// never holds what would end a cell, a line, or a comment.
    func testMarksComeBackAsTheyWereWritten() {
        let names = ["Name", "A|B", "100 %", "%7C", "<b>", "a--b", "--> x", "\u{301}x", "日本", "🧵 1", "`c` \\", String(repeating: "é", count: 200)]
        for mark in names.map(ColumnNameMark.name) + [1, 6, TableColumnNames.maximumLabelLength].map(ColumnNameMark.end) {
            XCTAssertEqual(ColumnNameMark(mark.markdown), mark)
            XCTAssertFalse(mark.markdown.contains { $0 == "|" || $0.isNewline }, mark.markdown)
            XCTAssertEqual(mark.markdown.components(separatedBy: "--").count, 3, "a comment ends only at its end: \(mark.markdown)")
        }
    }

    /// Nothing else is a mark, not even one TextMouth would never write.
    func testNothingElseIsAMark() {
        for comment in [
            "", "<!-- -->", "<!-- page: 3 -->", "<!-- table column: -->", "<!-- table column name ends: 0 -->",
            "<!-- table column name ends: 203 -->", "<!-- table column name ends: six -->", "<!-- table column: a%0Ab -->",
            "<!-- table column: Name", "x<!-- table column: Name -->", mark(String(repeating: "e", count: 201)),
        ] {
            XCTAssertNil(ColumnNameMark(comment), comment)
        }
    }

    /// The marks leave a text without a trace, and any other comment stays.
    func testMarksAreRemoved() {
        let text = "a\n\n| \(mark("Köln|Bonn"))1 | <!-- table column: --> |\n\nYear\\: \(end(6))1851 <!-- page: 3 -->"
        XCTAssertTrue(ColumnNameMark.isIn(text))
        XCTAssertEqual(ColumnNameMark.removed(from: text), "a\n\n| 1 | <!-- table column: --> |\n\nYear\\: 1851 <!-- page: 3 -->")
        XCTAssertFalse(ColumnNameMark.isIn("Year\\: 1851 <!-- page: 3 -->"))
    }

    // MARK: - Cells With a Mark

    /// A table with a mark in every cell, two of them without words.
    private var marked: String {
        """
        | Name | Year | Note |
        | --- | --- | --- |
        | \(mark("Name"))Ada | \(mark("Year"))**18**51 | \(mark("Note")) |
        | \(mark("Name")) | \(mark("Year"))1852 | \(mark("Note"))calm |

        After.
        """
    }

    /// Each cell reads after its name, and one without words says neither.
    func testACellReadsAfterItsName() throws {
        let read = try chapter(marked, .markedNames)
        XCTAssertEqual(read.text, "Name, Year, Note\n\nName: Ada, Year: 1851\n\nYear: 1852, Note: calm\n\nAfter.")
        XCTAssertEqual(names(read), ["Name: ", "Year: ", "Year: ", "Note: "])
        // A reader that asks for no pages or headings counts the same words.
        XCTAssertEqual(try MarkdownDocParser.parse(markdown: marked, tables: .markedNames).chapters.first?.text, read.text)
    }

    /// In a text that doesn't say it has names, a mark is only a comment.
    func testMarksCountOnlyWhereTheTextSaysSo() throws {
        let rows = "Name, Year, Note\n\nAda, 1851\n\n1852, calm\n\nAfter."
        for tables in [ContentMarkdown.TableLines.commas, .headerNames] {
            let read = try chapter("\(end(6))\n\n" + marked, tables)
            XCTAssertEqual(read.text, tables == .commas ? rows : "Name, Year, Note\n\nName: Ada, Year: 1851\n\nYear: 1852, Note: calm\n\nAfter.")
        }
        XCTAssertEqual(try chapter(marked, .commas).columnNames, [])
        XCTAssertEqual(try chapter(marked, nil).text, rows.replacingOccurrences(of: ", ", with: " "))
        // At a line's start, where a mark would keep the rest of its line.
        XCTAssertEqual(try chapter("\(end(6))Ada\n\nAfter.", .commas).text, "After.")
        XCTAssertEqual(try chapter("\(end(6))Ada\n\nAfter.", .markedNames).text, "Ada\n\nAfter.")
    }

    /// A page that begins at a cell begins at its name, whichever of the two
    /// marks comes first, and whichever cell held the page's mark.
    func testAPageBeginsAtTheName() throws {
        let page = "<!-- page: 3 -->"
        for cells in ["Ada | \(page)\(mark("Year"))1851", "Ada | \(mark("Year"))\(page)1851", "Ada\(page) | \(mark("Year"))1851"] {
            let read = try chapter("| Name | Year |\n| --- | --- |\n| \(cells) |", .markedNames)
            XCTAssertEqual(read.text, "Name, Year\n\nAda, Year: 1851", cells)
            XCTAssertEqual(read.pages.map(\.characterOffset), [(read.text as NSString).range(of: "Year:").location], cells)
        }
    }

    /// A picture's words are its own: they begin after the name.
    func testAPictureBeginsAfterTheName() throws {
        let read = try chapter("| Who | Photo |\n| --- | --- |\n| Ada | \(mark("Photo"))![A gray dog](dog.png) |", .markedNames)
        XCTAssertEqual(read.text, "Who, Photo\n\nAda, Photo: A gray dog")
        XCTAssertEqual(read.pictures.map(\.characterOffset), [(read.text as NSString).range(of: "A gray").location])
        XCTAssertEqual(read.pictures.map(\.length), ["A gray dog".utf16.count])
    }

    // MARK: - Names in a Row's Own Words

    /// The mark after a name tells where it stands, counted as places are.
    func testARowsOwnWordsHoldTheNames() throws {
        let read = try chapter("  Before.\n\nGröße\\: \(end(7))4, 🧵\\: \(end(4))red, plain", .markedNames)
        XCTAssertEqual(read.text, "Before.\n\nGröße: 4, 🧵: red, plain")
        XCTAssertEqual(names(read), ["Größe: ", "🧵: "])
    }

    /// Words changed or deleted by hand leave their mark without a name, and
    /// no row loses a word for it.
    func testAnEditedNameIsNoName() throws {
        for (row, text, left) in [
            ("\(end(6))Ada, Year\\: \(end(6))1851", "Ada, Year: 1851", ["Year: "]),
            ("Nom\\: \(end(6))Ada, An\\: \(end(6))1851", "Nom: Ada, An: 1851", []),
            ("Name\\:\(end(6))Ada", "Name:Ada", []),
            ("Name\\: \(end(6))\(end(6))Ada", "Name: Ada", ["Name: "]),
            ("in\n\nName\\: \(end(9))Ada", "in\n\nName: Ada", []),
        ] {
            let read = try chapter(row, .markedNames)
            XCTAssertEqual(read.text, text)
            XCTAssertEqual(names(read), left, row)
        }
    }

    // MARK: - A Markdown File's Own Header Rows

    /// The header row names the cells under it, by its words alone, and each
    /// table by its own.
    func testAMarkdownFilesHeaderNamesItsCells() throws {
        let read = try chapter("""
        | **Name** | [Born](https://example.org) in? | |
        | --- | --- | --- |
        | Ada | 1815 | London |
        | | 1852 | |

        | Boat | Oars |
        | --- | --- |
        | Tern | 4 |
        """, .headerNames)
        XCTAssertEqual(read.text, """
        Name, Born in?

        Name: Ada, Born in? 1815, London

        Born in? 1852

        Boat, Oars

        Boat: Tern, Oars: 4
        """)
        XCTAssertEqual(names(read), ["Name: ", "Born in? ", "Born in? ", "Boat: ", "Oars: "])
    }

    /// A header cell over two columns names both, and a cell over two columns
    /// says only what stands over both.
    func testCellsThatSpanColumns() throws {
        let read = try chapter("""
        | Town | Ferries ||
        | --- | --- | --- |
        | Ely | 4 | 5 |
        | Wells | none ||
        | closed ||  6 |
        """, .headerNames)
        XCTAssertEqual(read.text, """
        Town, Ferries

        Town: Ely, Ferries: 4, Ferries: 5

        Town: Wells, Ferries: none

        closed, Ferries: 6
        """)
    }

    /// A header with a name for only one of its two columns still names it.
    func testAColumnWithoutANameStandsBesideOneWithIt() throws {
        XCTAssertEqual(try chapter("| Town | |\n| --- | --- |\n| Ely | 4 |", .headerNames).text, "Town\n\nTown: Ely, 4")
    }

    /// A table of one column, and one whose header says nothing, read as
    /// they do without names.
    func testTablesWithoutNamesToSay() throws {
        for table in ["| Towns |\n| --- |\n| Ely |", "| | |\n| --- | --- |\n| Ely | 4 |"] {
            let read = try chapter(table, .headerNames)
            XCTAssertEqual(read.text, try chapter(table, .commas).text)
            XCTAssertEqual(read.columnNames, [])
        }
    }

    // MARK: - The Lines a Text Begins With

    /// Each kind of lines is known by its text, records its reading, and is
    /// taken off whole. An older app knows all of them for commas.
    func testTheLinesSayHowTablesRead() {
        for lines in ContentMarkdown.TableLines.allCases {
            let text = lines.text + "Words."
            XCTAssertTrue(text.hasPrefix(ContentMarkdown.tableMarker))
            XCTAssertEqual(ContentMarkdown.TableLines(of: text), lines)
            XCTAssertEqual(TableReading.recorded(in: text), lines == .commas ? .commas : .columnNames)
            XCTAssertEqual(ContentMarkdown.withoutTableMarker(text), "Words.")
        }
        XCTAssertNil(ContentMarkdown.TableLines(of: "Words."))
        XCTAssertNil(TableReading.recorded(in: "Words."))
    }

    /// A text that lost its lines reads as its book records, and one that has
    /// them is believed over the book.
    func testLostLinesComeBackFromTheBooksRecord() throws {
        let url = URL(fileURLWithPath: "/Users/reader/content.md")
        let own = "| Name | Year |\n| --- | --- |\n| Ada | 1851 |"
        let named = "| Name | Year |\n| --- | --- |\n| \(mark("Name"))Ada | 1851 |"
        func text(_ markdown: String, _ tables: TableReading?) throws -> String {
            try ContentMarkdown.cacheText(from: Data(markdown.utf8), at: url, tables: tables)
        }
        XCTAssertEqual(try text(own, nil), own)
        XCTAssertEqual(try text(own, .commas), ContentMarkdown.TableLines.commas.text + own)
        XCTAssertEqual(try text(own, .columnNames), ContentMarkdown.TableLines.headerNames.text + own)
        XCTAssertEqual(try text(named, .columnNames), ContentMarkdown.TableLines.markedNames.text + named)
        for lines in ContentMarkdown.TableLines.allCases {
            for tables in [nil, .commas, .columnNames] as [TableReading?] {
                XCTAssertEqual(try text(lines.text + own, tables), lines.text + own)
            }
        }
    }

    /// An extraction that names columns says so only in a text that has a name.
    func testATextSaysItHasNamesOnlyWhenItDoes() {
        let own = "| Name | Year |\n| --- | --- |\n| Ada | 1851 |"
        let extraction = TableExtraction(reading: .columnNames)
        let commas = ContentMarkdown.TableLines.commas.text
        for (text, lines) in [(own, ContentMarkdown.TableLines.headerNames.text), ("a | b", commas), ("no bar", ""), (commas + own, "")] {
            XCTAssertEqual(extraction.marked(text, mayContainPipeTables: true, isMarkdownFile: true), lines + text)
        }
        // A comment in the file that spells a mark names nothing.
        let comment = "a | b \(mark("Name"))"
        XCTAssertEqual(extraction.marked(comment, mayContainPipeTables: true, isMarkdownFile: true), commas + comment)
        XCTAssertEqual(extraction.marked(own, mayContainPipeTables: true), commas + own)
        let named = "| \(mark("Name"))Ada |"
        XCTAssertEqual(extraction.marked(named, mayContainPipeTables: true), ContentMarkdown.TableLines.markedNames.text + named)
        XCTAssertEqual(TableExtraction().marked(named, mayContainPipeTables: true), commas + named)
    }
}
