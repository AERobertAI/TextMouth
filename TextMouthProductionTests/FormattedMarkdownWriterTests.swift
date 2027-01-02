import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The book's structure in Formatted Text (FR78's phase 3): the reading
/// walk's observer, which must leave the reading text alone; the structure
/// read again from content.md and checked against the reader's chapter; and
/// `FormattedMarkdownWriter`, whose lists, tables, emphasis, code, and
/// quotations hold exactly the reading text at their blocks' offsets.
///
/// The markup is checked as text, with no web view; the last tests load it
/// through the coordinator in a hosted `WKWebView`, as
/// `FormattedTextScriptTests` does, with made-up chapters. No reader is
/// made, and nothing speaks.
@MainActor
final class FormattedMarkdownWriterTests: XCTestCase {
    private typealias Fixtures = FormattedTextFixtures

    // MARK: - Helpers

    /// A chapter of `markdown` as the reader holds it, and its document
    /// with its structure, whole or in `range`; the document keeps the
    /// invariant, or the test fails.
    private func written(
        _ markdown: String,
        range: Range<Int>? = nil,
        pages: [PageBreak]? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> (chapter: Chapter, page: FormattedChapter) {
        let parsed = try XCTUnwrap(
            try ContentMarkdown.chapterWithStructure(in: markdown, at: 0, bookTitle: "Book"), file: file, line: line
        )
        var chapter = parsed.chapter
        if let pages { chapter.pages = pages }
        let page = try XCTUnwrap(
            FormattedMarkdownWriter.write(
                chapter, structure: parsed.structure, range: range, labels: Fixtures.labels, styleSheet: ""
            ),
            "the structure does not fit its own chapter", file: file, line: line
        )
        Fixtures.assertInvariant(page, of: chapter.text, "the written chapter", file: file, line: line)
        return (chapter, page)
    }

    /// The document's body: what stands between its `body` tags.
    private func body(_ page: FormattedChapter) -> String {
        guard let start = page.html.range(of: "<body>"), let end = page.html.range(of: "</body>") else { return "" }
        return String(page.html[start.upperBound..<end.lowerBound])
    }

    /// Block `number`'s element as the writers write it: `tag` with the
    /// block's id, `extra` attributes after its direction, and `inner`.
    private func block(_ number: Int, _ inner: String, _ tag: String = "p", extra: String = "") -> String {
        "<\(tag) id=\"b\(number)\" tabindex=\"-1\" dir=\"auto\"\(extra)>\(inner)</\(tag)>"
    }

    /// Each block's reading text, by its offsets.
    private func texts(_ written: (chapter: Chapter, page: FormattedChapter)) -> [String] {
        written.page.blocks.map { Fixtures.pageText(written.chapter.text, $0.range) }
    }

    /// The page break of the chapter's page `index`, labelled `label`, as
    /// the writers write it for a book that names no language.
    private func pageBreak(_ index: Int, _ label: String) -> String {
        "<span id=\"pg\(index)\" role=\"doc-pagebreak\" aria-roledescription=\"page break\" aria-label=\"Page \(label)\">"
            + "<span aria-hidden=\"true\">\(label)</span></span>"
    }

    /// What a parse without an observer and one with an observer must
    /// share: everything of the chapter.
    private func assertSameChapter(_ one: Chapter, _ other: Chapter, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(one.title, other.title, context, file: file, line: line)
        XCTAssertTrue(Fixtures.sameUnits(one.text, other.text), "\(context): the reading text changed", file: file, line: line)
        XCTAssertEqual(one.headings, other.headings, context, file: file, line: line)
        XCTAssertEqual(one.pages, other.pages, context, file: file, line: line)
        XCTAssertEqual(one.pictures, other.pictures, context, file: file, line: line)
    }

    // MARK: - The Observer Changes Nothing

    /// Every chapter of every text book in TestData reads the same with the
    /// observer as without: its text, headings, pages, and pictures. And
    /// its structure fits the reader's chapter, whole and in a window, with
    /// the invariant kept. A book whose walk gives another text fails here.
    func testEveryTestDataChapterReadsTheSameAndKeepsItsReadingText() throws {
        var chapters = 0
        var emphasized = 0
        for fixture in try TextPipelineFixtures.booksInTestData() {
            let book = try TextPipelineFixtures.imported(fixture.url, for: self)
            guard !book.format.isAudio else { continue }
            let url = book.tmbDirectory.appendingPathComponent("content.md")
            let markdown = try MarkdownCacheService.cacheText(from: Data(contentsOf: url), at: url, tables: book.tableReading)
            let content = MarkdownCacheService.parseMultiChapterMarkdown(markdown, bookTitle: book.title, bookAuthor: "")
            let sections = MarkdownCacheService.splitChapters(markdown)
            for (index, chapter) in content.chapters.enumerated() {
                chapters += 1
                let context = "\(fixture.name) chapter \(index)"

                // The same Markdown through both entry points: the file's
                // section for this chapter, or the whole of a file without
                // chapter markers.
                guard sections.isEmpty || sections.indices.contains(index) else {
                    XCTFail("\(context): the file has no such section")
                    continue
                }
                let source = sections.isEmpty ? markdown : sections[index].content
                let plain = try? MarkdownDocParser.parseChapter(markdown: source, includeNavigationHeadings: true)
                let observed = try? MarkdownDocParser.parseChapterWithStructure(markdown: source, includeNavigationHeadings: true)
                XCTAssertEqual(plain == nil, observed == nil, "\(context): one parse refused what the other read")
                if let plain, let observed {
                    assertSameChapter(plain, observed.chapter, context)
                }

                // The structure, checked against the reader's own chapter.
                let outcome = FormattedChapterStructure.outcome(
                    inContentMarkdown: markdown, chapterIndex: index, readingText: chapter.text, bookTitle: book.title
                )
                guard case .structure(let structure) = outcome else {
                    // Only a chapter the reader refused has none.
                    XCTAssertEqual(outcome, .refused, "\(context): the walk does not give the reader's text")
                    XCTAssertNil(plain, "\(context): a chapter the reader read has no structure")
                    continue
                }
                guard let whole = FormattedMarkdownWriter.write(
                    chapter, structure: structure, labels: Fixtures.labels, styleSheet: ""
                ) else {
                    XCTFail("\(context): the structure does not fit the chapter")
                    continue
                }
                Fixtures.assertInvariant(whole, of: chapter.text, context)
                emphasized += whole.html.components(separatedBy: "<em>").count - 1
                let length = chapter.text.utf16Length
                let window = VisibleTextWindowPolicy.bounds(in: chapter.text, around: length / 2, maximumLength: 2_000)
                guard let part = FormattedMarkdownWriter.write(
                    chapter, structure: structure, range: window, labels: Fixtures.labels, styleSheet: ""
                ) else {
                    XCTFail("\(context): the structure does not fit the window \(window)")
                    continue
                }
                XCTAssertEqual(part.range, window, context)
                Fixtures.assertInvariant(part, of: chapter.text, "\(context) window \(window)")
            }
        }
        XCTAssertGreaterThan(chapters, 20, "TestData's text books were not read")
        XCTAssertGreaterThan(emphasized, 0, "No book of TestData showed any emphasis: the structure was not written")
    }

    // MARK: - One Page at a Time (FR95)

    /// The pages of a book together hold its reading text, each character
    /// once: in the text of every document in TestData's corpus, of each
    /// format, with the pages it has, and with made-up ones that begin at any
    /// word, so that they cut paragraphs, lists, tables, and quotations. The
    /// three longest are left out, whose check takes a minute of its own.
    func testThePagesOfEveryDocumentTogetherHoldItsReadingText() throws {
        var paged = 0
        var shown = 0
        for document in try MarkdownWalkCorpusTests.documents() where document.markdown.utf8.count < 100_000 {
            var content = MarkdownCacheService.parseMultiChapterMarkdown(document.markdown, bookTitle: "Book", bookAuthor: "")
            if !content.pages.isEmpty {
                paged += 1
                shown += assertPagesHoldTheText(of: content, markdown: document.markdown, document.name)
            }
            // About a dozen pages to a chapter, none at a paragraph's start on purpose.
            for index in content.chapters.indices {
                let text = content.chapters[index].text
                let step = max(text.utf16Length / 12, 40)
                content.chapters[index].pages = stride(from: step / 2, to: text.utf16Length, by: step).map {
                    PageBreak(label: "\($0)", characterOffset: PageBreak.firstWordStart(in: text, at: $0))
                }
            }
            let remade = DocumentContent(title: content.title, author: content.author, chapters: content.chapters, contentIndex: content.contentIndex)
            shown += assertPagesHoldTheText(of: remade, markdown: document.markdown, "\(document.name), made-up pages")
        }
        XCTAssertGreaterThan(paged, 40, "too few documents of TestData have pages of their own")
        XCTAssertGreaterThan(shown, 500, "too few pages were shown")
    }

    /// Goes through `content`, read from `markdown`, by Next page from each
    /// chapter's start, and back by Previous page from its end: either way
    /// the pages follow one another from end to end. Each holds the
    /// invariant, plain and with the chapter's structure, and each page break
    /// of the chapter is announced once.
    /// - Returns: How many pages it went through.
    private func assertPagesHoldTheText(of content: DocumentContent, markdown: String, _ name: String) -> Int {
        typealias Policy = FormattedTextFollowPolicy
        let pages = content.pages
        var count = 0
        for (index, chapter) in content.chapters.enumerated() {
            let context = "\(name), chapter \(index)"
            let length = chapter.text.utf16Length
            /// The pages, in the text's order, that a part button goes
            /// through from the chapter's start or end.
            func walk(_ direction: Policy.PartDirection) -> [Range<Int>] {
                let start = direction == .next ? 0 : length
                var walked = [Policy.window(in: chapter.text, around: start, chapterIndex: index, pages: pages)]
                while walked.count <= pages.count + 1, let next = Policy.part(
                    direction, of: chapter.text, from: walked[walked.count - 1], chapterIndex: index, pages: pages
                ) { walked.append(next) }
                if direction == .previous { walked.reverse() }
                XCTAssertEqual(
                    walked.map(\.lowerBound) + [length], [0] + walked.map(\.upperBound),
                    "\(context), \(direction): text left out, or shown twice"
                )
                return walked
            }
            let windows = walk(.next)
            _ = walk(.previous)

            var structure: MarkdownStructure?
            if case .structure(let found) = FormattedChapterStructure.outcome(
                inContentMarkdown: markdown, chapterIndex: index, readingText: chapter.text, bookTitle: "Book"
            ) { structure = found }
            var announced = 0
            for window in windows {
                var part = chapter
                part.pages = Policy.breaks(of: pages, inChapter: index, writtenIn: window, ofLength: length)
                let plain = FormattedChapterWriter.write(part, range: window, labels: Fixtures.labels, styleSheet: "")
                Fixtures.assertInvariant(plain, of: chapter.text, "\(context), page \(window)")
                announced += plain.html.components(separatedBy: "doc-pagebreak").count - 1
                guard let structure else { continue }
                guard let formatted = FormattedMarkdownWriter.write(
                    part, structure: structure, range: window, labels: Fixtures.labels, styleSheet: ""
                ) else {
                    XCTFail("\(context): the structure does not fit the page \(window)")
                    continue
                }
                Fixtures.assertInvariant(formatted, of: chapter.text, "\(context), page \(window) with its structure")
            }
            XCTAssertEqual(announced, pages.breaks.filter { $0.chapterIndex == index }.count, "\(context): a page's number is missing, or twice")
            count += windows.count
        }
        return count
    }

    /// Made-up Markdown with every structure reads the same with the
    /// observer as without, markers and a marker-led line among it.
    func testTheObserverLeavesMadeUpMarkdownAsItWas() throws {
        let markdown = """
        # A *Heading*

        Text with `code`, **strong**, a [link](https://example.com), and a hard\\
        break. ![A picture](p.png)

        <!-- page: 3 -->

        > A quotation
        > > inside another.

        1. One
        2. Two
           - [x] Done
           - [ ] Open

        | A | B |
        | --- | --- |
        | 1 |  |

        ```
        code <here>
        ```

        <!-- page: 4 -->Words after a marker, *emphasized*.

        <div>raw</div>
        """
        let plain = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        let observed = try MarkdownDocParser.parseChapterWithStructure(markdown: markdown, includeNavigationHeadings: true)
        assertSameChapter(plain, observed.chapter, "made-up Markdown")
        XCTAssertEqual(plain.pages.map(\.label), ["3", "4"])

        // And the structure fits it, the words after the marker among it.
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(
            observed.chapter, structure: observed.structure, labels: Fixtures.labels, styleSheet: ""
        ))
        Fixtures.assertInvariant(page, of: observed.chapter.text, "made-up Markdown")
        XCTAssertTrue(page.html.contains("Words after a marker, <em>emphasized</em>."), page.html)
        XCTAssertFalse(page.html.contains("raw"), "raw HTML is shown")
    }

    // MARK: - Each Structure's Markup

    /// A list is a `ul` or an `ol` of `li`, nested as the Markdown nests
    /// them, and each item's paragraph is a block.
    func testListsAndNestedLists() throws {
        let made = try written("""
        Intro.

        - One
        - Two
          1. Deep *first*
          2. Deep second
        - Three
        """)
        XCTAssertEqual(made.chapter.text, "Intro.\n\nOne\n\nTwo\n\nDeep first\n\nDeep second\n\nThree")
        XCTAssertEqual(texts(made), ["Intro.", "One", "Two", "Deep first", "Deep second", "Three"])
        XCTAssertEqual(
            body(made.page),
            block(0, "Intro.")
                + "<ul><li>" + block(1, "One") + "</li><li>" + block(2, "Two")
                + "<ol><li>" + block(3, "Deep <em>first</em>") + "</li><li>" + block(4, "Deep second") + "</li></ol>"
                + "</li><li>" + block(5, "Three") + "</li></ul>"
        )
        XCTAssertTrue(made.page.blocks.allSatisfy { $0.kind == .paragraph })
    }

    /// Keep the label in the list, outside the words read aloud. The
    /// descending parts belong together, but the next alphabetic list
    /// stands apart even when it starts above one.
    func testLettersAndRomanNumeralsBelongToTheListAlone() throws {
        let source = #"<ol type="I" reversed><li>Tea</li><li>Coffee</li></ol><ol type="a" start="3"><li>Milk</li></ol>"#
        let markdown = try HTMLToMarkdownConverter.convert(source)
        let whole = try written(markdown)
        XCTAssertEqual(whole.chapter.text, "Tea\n\nCoffee\n\nMilk", markdown)
        XCTAssertEqual(body(whole.page), "<ol type=\"I\"><li value=\"2\">" + block(0, "Tea")
            + "</li><li value=\"1\">" + block(1, "Coffee") + "</li></ol><ol type=\"a\"><li value=\"3\">"
            + block(2, "Milk") + "</li></ol>", markdown)
    }

    /// A numbered list that starts elsewhere says its first number, and a
    /// window that cuts a list writes the items it holds with their own
    /// numbers; a block cut by the window holds only its part.
    func testANumberedListKeepsItsNumbersInAWindow() throws {
        let markdown = """
        3. Three
        4. Four
        5. Five
        """
        let whole = try written(markdown)
        XCTAssertEqual(whole.chapter.text, "Three\n\nFour\n\nFive")
        XCTAssertEqual(
            body(whole.page),
            "<ol><li value=\"3\">" + block(0, "Three") + "</li><li>" + block(1, "Four") + "</li><li>"
                + block(2, "Five") + "</li></ol>"
        )

        // From "Four" on: the first item is left out, and still counted.
        let part = try written(markdown, range: 7..<17)
        XCTAssertEqual(part.page.blocks.map(\.range), [7..<11, 13..<17])
        XCTAssertTrue(
            body(part.page).contains("<ol><li value=\"4\">" + block(0, "Four") + "</li><li>" + block(1, "Five") + "</li></ol>"),
            body(part.page)
        )
        XCTAssertTrue(body(part.page).hasPrefix("<button id=\"tm-previous-part\""), body(part.page))

        // From inside "Four": the block is its part in the window.
        let cut = try written(markdown, range: 9..<17)
        XCTAssertEqual(cut.page.blocks.map(\.range), [9..<11, 13..<17])
        XCTAssertTrue(body(cut.page).contains("<li value=\"4\">" + block(0, "ur") + "</li>"), body(cut.page))

        // A list from 1 says no number.
        let plain = try written("1. First\n2. Second")
        XCTAssertEqual(body(plain.page), "<ol><li>" + block(0, "First") + "</li><li>" + block(1, "Second") + "</li></ol>")
    }

    /// The parts of a list whose numbers run backwards or jump are one list,
    /// in a window too; a list that begins anew at 1 is a list of its own
    /// (`NumberedListParts`).
    func testAListsPartsAreOneList() throws {
        let countdown = "3. C\n\n2) B\n\n1. A"
        XCTAssertEqual(
            body(try written(countdown).page),
            "<ol><li value=\"3\">" + block(0, "C") + "</li><li value=\"2\">" + block(1, "B") + "</li><li value=\"1\">"
                + block(2, "A") + "</li></ol>"
        )
        let part = body(try written(countdown, range: 3..<7).page)
        XCTAssertTrue(part.contains("<ol><li value=\"2\">" + block(0, "B") + "</li><li value=\"1\">" + block(1, "A") + "</li></ol>"), part)

        XCTAssertEqual(
            body(try written("- X\n\n  1. A\n  2. B\n\n  9) C\n  10) D\n- Y").page),
            "<ul><li>" + block(0, "X") + "<ol><li>" + block(1, "A") + "</li><li>" + block(2, "B") + "</li><li value=\"9\">"
                + block(3, "C") + "</li><li>" + block(4, "D") + "</li></ol></li><li>" + block(5, "Y") + "</li></ul>"
        )
        XCTAssertEqual(
            body(try written("1. A\n2. B\n\n1) C\n\n- D").page),
            "<ol><li>" + block(0, "A") + "</li><li>" + block(1, "B") + "</li></ol><ol><li>" + block(2, "C") + "</li></ol><ul><li>"
                + block(3, "D") + "</li></ul>"
        )
    }

    /// An item with nothing to show, which CommonMark allows (`2.` alone),
    /// is left out as its empty text is, and the item after it still says
    /// its own number: the page would otherwise number it, and every item
    /// after it, one short.
    func testAnItemWithNothingToShowKeepsTheNumbersAfterIt() throws {
        let made = try written("1. One\n2.\n3. Three\n4. Four")
        XCTAssertEqual(made.chapter.text, "One\n\nThree\n\nFour")
        XCTAssertEqual(
            body(made.page),
            "<ol><li>" + block(0, "One") + "</li><li value=\"3\">" + block(1, "Three") + "</li><li>"
                + block(2, "Four") + "</li></ol>"
        )
    }

    /// A task's box is a checkbox nobody can change, with no name: VoiceOver
    /// says its state, then the task's words once, as their paragraph, and
    /// the page adds no word of its own.
    func testATaskListHasItsBoxes() throws {
        let made = try written("""
        - [x] Done thing
        - [ ] Open thing
        """)
        XCTAssertEqual(made.chapter.text, "Done thing\n\nOpen thing")
        XCTAssertEqual(
            body(made.page),
            "<ul><li><input type=\"checkbox\" disabled checked>" + block(0, "Done thing")
                + "</li><li><input type=\"checkbox\" disabled>" + block(1, "Open thing") + "</li></ul>"
        )
    }

    /// A table is a `table` whose header row's cells are `th` that head
    /// their columns; each cell with words is a block, an empty cell is
    /// written empty and is none, and the space the reading text has
    /// between two cells stands between two blocks.
    func testATableWithHeaderCellsAndEmptyCells() throws {
        let made = try written("""
        | Name | Port |
        | --- | --- |
        | Ada |  |
        |  | 22 |
        """)
        XCTAssertEqual(made.chapter.text, "Name Port\n\nAda\n\n22")
        XCTAssertEqual(texts(made), ["Name", "Port", "Ada", "22"])
        XCTAssertEqual(
            made.page.blocks.map(\.kind),
            [.cell(isHeader: true), .cell(isHeader: true), .cell(isHeader: false), .cell(isHeader: false)]
        )
        XCTAssertEqual(
            body(made.page),
            "<table><thead><tr>" + block(0, "Name", "th", extra: " scope=\"col\"")
                + block(1, "Port", "th", extra: " scope=\"col\"") + "</tr></thead><tbody><tr>"
                + block(2, "Ada", "td") + "<td></td></tr><tr><td></td>" + block(3, "22", "td")
                + "</tr></tbody></table>"
        )

        // A window of the body's last row alone: the row before it is left
        // out with everything of it, and the columns keep their names.
        let part = try written("""
        | Name | Port |
        | --- | --- |
        | Ada |  |
        |  | 22 |
        """, range: 16..<18)
        XCTAssertTrue(
            body(part.page).contains(
                "<table>" + columnNames("Name", "Port") + "<tbody><tr><td></td>" + block(0, "22", "td") + "</tr></tbody></table>"
            ),
            body(part.page)
        )
    }

    /// The header row that a part of a table repeats: cells that head their
    /// columns, and are no blocks.
    private func columnNames(_ names: String...) -> String {
        "<thead><tr>" + names.map { "<th dir=\"auto\" scope=\"col\">\($0)</th>" }.joined() + "</tr></thead>"
    }

    /// A part that begins inside a table has its header row all the same
    /// (FU45), so that VoiceOver still says the columns' names. Its words are
    /// no blocks: the map, which the speech follows, is as without them.
    func testAPartThatCutsATableRepeatsTheColumnsNames() throws {
        let rows = "\n| --- | --- |\n| Ada | 7 |\n| Bo | 22 |"
        let table = "| Name | Fish & chips |" + rows
        let text = try written(table).chapter.text
        XCTAssertEqual(text, "Name Fish & chips\n\nAda 7\n\nBo 22")
        let end = text.utf16Length
        let lastRow = "<tbody><tr>" + block(0, "Bo", "td") + block(1, "22", "td") + "</tr></tbody></table>"

        let last = try written(table, range: (end - 5)..<end)
        XCTAssertEqual(texts(last), ["Bo", "22"])
        XCTAssertTrue(body(last.page).contains("<table>" + columnNames("Name", "Fish &amp; chips") + lastRow), body(last.page))

        // A part that begins at the second name has the first one too, and
        // one that ends there has both.
        let second = try written(table, range: 5..<end)
        XCTAssertEqual(texts(second).first, "Fish & chips")
        XCTAssertTrue(
            body(second.page).contains(
                "<th dir=\"auto\" scope=\"col\">Name</th>" + block(0, "Fish &amp; chips", "th", extra: " scope=\"col\"") + "</tr></thead>"
            ),
            body(second.page)
        )
        let first = try written(table, range: 0..<4)
        XCTAssertEqual(texts(first), ["Name"])
        XCTAssertTrue(body(first.page).contains("<th dir=\"auto\" scope=\"col\">Fish &amp; chips</th></tr></thead></table>"), body(first.page))

        // A header row without words stays out, also after a table that has one.
        let unnamed = "\n\nThen\n\n|  |  |" + rows
        let two = try written(table + unnamed)
        let length = two.chapter.text.utf16Length
        let other = try written(table + unnamed, range: (length - 5)..<length)
        XCTAssertTrue(body(other.page).contains("<table>" + lastRow), body(other.page))
        XCTAssertFalse(body(other.page).contains("<thead>"), body(other.page))
    }

    /// A table read with commas (B26), as a book added since reads its
    /// pipe tables, is written as the same table: the comma and space
    /// between two cells stand between their blocks, as the one space of a
    /// book read before does, so no cell shows the comma, and the document
    /// keeps the invariant.
    func testATableReadWithCommasShowsNoCommaInItsCells() throws {
        let table = """
        | Name | Port |
        | --- | --- |
        | Ada |  |
        |  | 22 |
        | Bo | 7 |
        """
        let spaces = try written(table)
        let commas = try written(ContentMarkdown.tableMarker + table)
        XCTAssertEqual(commas.chapter.text, "Name, Port\n\nAda\n\n22\n\nBo, 7")
        XCTAssertEqual(texts(commas), ["Name", "Port", "Ada", "22", "Bo", "7"])
        XCTAssertEqual(commas.page.blocks.map(\.kind), spaces.page.blocks.map(\.kind))
        XCTAssertEqual(body(commas.page), body(spaces.page))
    }

    /// A table whose text says each cell's column before it (FR25) is
    /// written as the same page as one that reads the cells alone: the names
    /// stand in the header row, whose cells VoiceOver says by itself, so in
    /// the cells they would be heard twice. Each cell knows where its name
    /// begins, and a place in the name is the cell's.
    func testATableThatSaysItsColumnsIsTheSamePage() throws {
        let table = """
        | Name | Port |
        | --- | --- |
        | Ada |  |
        |  | 22 |
        | Bo | 7 |
        """
        let alone = try written(ContentMarkdown.tableMarker + table)
        let named = try written(ContentMarkdown.TableLines.headerNames.text + table)
        XCTAssertEqual(named.chapter.text, "Name, Port\n\nName: Ada\n\nPort: 22\n\nName: Bo, Port: 7")
        XCTAssertEqual(texts(named), texts(alone))
        XCTAssertEqual(body(named.page), body(alone.page))
        let names = named.chapter.columnNames
        XCTAssertEqual(names.count, 4)
        XCTAssertEqual(named.page.blocks.dropFirst(2).map { $0.spokenStart..<$0.range.lowerBound }, names)
        for (index, name) in names.enumerated() {
            XCTAssertEqual(named.page.blockIndex(at: name.lowerBound), index + 2)
            XCTAssertEqual(named.page.blockIndex(at: name.upperBound - 1), index + 2)
        }

        // A page that begins with the last row's first name.
        let part = try written(ContentMarkdown.TableLines.headerNames.text + table, range: names[2].lowerBound..<named.chapter.text.utf16Length)
        XCTAssertEqual(texts(part), ["Bo", "7"])
        XCTAssertEqual(part.page.blocks.map(\.spokenStart), names[2...].map(\.lowerBound))

        // Where a row is a paragraph, as in an EPUB's table on TextMouth's own
        // page, there is no header row, and the paragraph has the names.
        let row = try written(ContentMarkdown.TableLines.markedNames.text + "Name\\: <!-- table column name ends: 6 -->Ada, 7")
        XCTAssertEqual(row.chapter.columnNames, [0..<6])
        XCTAssertEqual(texts(row), ["Name: Ada, 7"])
        XCTAssertEqual(row.page.blocks.map(\.spokenStart), [0])
    }

    /// A cell that takes two columns says so, and the cell its span covers
    /// is not written.
    func testACellThatSpansTwoColumns() throws {
        let made = try written("""
        | A | B |
        | --- | --- |
        | Wide ||
        """)
        XCTAssertEqual(texts(made), ["A", "B", "Wide"])
        XCTAssertTrue(
            body(made.page).hasSuffix("<tbody><tr>" + block(2, "Wide", "td", extra: " colspan=\"2\"") + "</tr></tbody></table>"),
            body(made.page)
        )
    }

    /// A page that begins inside a merged cell (`^`), and the body under a header's cell that takes its first row too, begin
    /// with an empty cell in its place: the words beside it stood in its column, under another's name (FU146).
    func testAMergedCellThatBeganBeforeThePageKeepsItsColumn() throws {
        let table = "| Day | Hour | Room |\n| --- | --- | --- |\n| Monday | 9 | 1 |\n| ^ | 10 | 2 |\n| ^ | 11 | 3 |\n| Friday | 12 | 4 |"
        let whole = try written(table)
        XCTAssertTrue(body(whole.page).contains("<tr>" + block(3, "Monday", "td", extra: " rowspan=\"3\"")), body(whole.page))
        XCTAssertTrue(body(whole.page).contains("<tr>" + block(6, "10", "td") + block(7, "2", "td") + "</tr>"), body(whole.page))
        let text = whole.chapter.text
        let start = try XCTUnwrap(text.range(of: "10")).lowerBound.utf16Offset(in: text)
        let part = try written(table, range: start..<text.utf16Length)
        XCTAssertEqual(texts(part), ["10", "2", "11", "3", "Friday", "12", "4"])
        XCTAssertTrue(
            body(part.page).contains(
                "<tbody><tr><td></td>" + block(0, "10", "td") + block(1, "2", "td") + "</tr><tr><td></td>" + block(2, "11", "td")
                    + block(3, "3", "td") + "</tr><tr>" + block(4, "Friday", "td")
            ),
            body(part.page)
        )
        let named = try written("| Day | Hour |\n| --- | --- |\n| ^ | 9 |\n| Wide ||\n| ^ ||\n| A | B |")
        XCTAssertTrue(body(named.page).contains("<tbody><tr><td></td>" + block(2, "9", "td") + "</tr>"), body(named.page))
    }

    /// Emphasis, strong emphasis, struck-through text, and code inside a
    /// line are elements inside their block, and so is a web link, with
    /// its address (FR78's phase 4; `FormattedTextLinkTests` has the rest).
    func testEmphasisCodeAndLinksInsideALine() throws {
        let made = try written(
            "Plain *em* **strong** ~~gone~~ and `code` with a [link](https://example.com/a) here."
        )
        XCTAssertEqual(made.chapter.text, "Plain em strong gone and code with a link here.")
        XCTAssertEqual(
            body(made.page),
            block(0, "Plain <em>em</em> <strong>strong</strong> <del>gone</del> and <code>code</code> with a "
                + "<a href=\"https://example.com/a\">link</a> here.")
        )
    }

    /// A raised footnote number and a page break sit between the words.
    /// The map and the block text must still agree on the book's own digits.
    func testFootnoteAndPageNumbersStandOutsideTheReadingText() throws {
        let made = try written(
            "Item 12[^n] is in room 3.\n\n[^n]: Use door 4.",
            pages: [PageBreak(label: "2", characterOffset: "Item 12 is in ".utf16.count)]
        )
        XCTAssertTrue(made.page.html.contains("<sup aria-hidden=\"true\">1</sup>"))
        XCTAssertTrue(made.page.html.contains(pageBreak(0, "2")))
        XCTAssertEqual(texts(made), ["Item 12 is in room 3.", "Use door 4."])
    }

    /// Code on lines of its own is a `pre` holding a `code`, with its line
    /// feeds and spaces kept and its markup escaped.
    func testACodeBlockKeepsItsLines() throws {
        let made = try written("""
        Before.

        ```
        let a = b < c && d
          indented
        ```

        After.
        """)
        XCTAssertEqual(texts(made), ["Before.", "let a = b < c && d\n  indented\n", "After."])
        XCTAssertEqual(made.page.blocks.map(\.kind), [.paragraph, .code, .paragraph])
        XCTAssertEqual(
            body(made.page),
            block(0, "Before.")
                + block(1, "<code>let a = b &lt; c &amp;&amp; d\n  indented\n</code>", "pre")
                + block(2, "After.")
        )
    }

    /// A quotation is a `blockquote`, one inside another where the Markdown
    /// has it so; a window with none of its words leaves it out.
    func testQuotations() throws {
        let markdown = """
        > Quoted line
        > continues.
        >
        > > Inner.

        Out.
        """
        let made = try written(markdown)
        XCTAssertEqual(made.chapter.text, "Quoted line continues.\n\nInner.\n\nOut.")
        XCTAssertEqual(
            body(made.page),
            "<blockquote>" + block(0, "Quoted line continues.") + "<blockquote>" + block(1, "Inner.")
                + "</blockquote></blockquote>" + block(2, "Out.")
        )

        let length = made.chapter.text.utf16Length
        let part = try written(markdown, range: (length - 4)..<length)
        XCTAssertFalse(body(part.page).contains("blockquote"), body(part.page))
        XCTAssertTrue(body(part.page).hasSuffix(block(0, "Out.")), body(part.page))
    }

    /// Headings keep their levels and their emphasis, a hard break stays a
    /// line feed of its block, a picture alone in a paragraph is a
    /// `figure`, and a picture among words is its words.
    func testHeadingsBreaksAndPictures() throws {
        let made = try written("""
        # Top

        ## Sub *part*

        Line one\\
        Line two

        ![A boat at dusk](boat.png)

        See ![a boat](b.png) here.
        """)
        XCTAssertEqual(made.chapter.text, "Top\n\nSub part\n\nLine one\nLine two\n\nA boat at dusk\n\nSee a boat here.")
        XCTAssertEqual(
            made.page.blocks.map(\.kind),
            [.heading(level: 1), .heading(level: 2), .paragraph, .picture, .paragraph]
        )
        XCTAssertEqual(
            body(made.page),
            block(0, "Top", "h1") + block(1, "Sub <em>part</em>", "h2") + block(2, "Line one\nLine two")
                + "<figure id=\"b3\" tabindex=\"-1\"><figcaption dir=\"auto\">A boat at dusk</figcaption></figure>"
                + block(4, "See a boat here.")
        )
    }

    /// A paragraph that a heading of the reader's chapter names, whole, is
    /// that heading, as in the plain writer: a contents entry may name a
    /// paragraph. One whose words differ stays a paragraph.
    func testAParagraphTheChapterNamesAsAHeadingIsOne() throws {
        let parsed = try XCTUnwrap(try ContentMarkdown.chapterWithStructure(in: "Part One\n\nBody text.", at: 0, bookTitle: "Book"))
        var chapter = parsed.chapter
        chapter.headings = [
            Heading(level: 2, text: "Part One", characterOffset: 0),
            Heading(level: 3, text: "Not these words", characterOffset: 10),
        ]
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(
            chapter, structure: parsed.structure, labels: Fixtures.labels, styleSheet: ""
        ))
        XCTAssertEqual(body(page), block(0, "Part One", "h2") + block(1, "Body text."))
    }

    /// Raw HTML stays out, a block and a span alike, with the words
    /// between a span's tags kept, as the reading text has them; a page
    /// marker, TextMouth's own, is read and becomes a page break.
    func testRawHTMLStaysOutAndMarkersAreRead() throws {
        let made = try written("""
        First.

        <!-- page: 7 -->

        Second <b>bold</b> words.

        <script>alert(1)</script>
        """)
        XCTAssertEqual(made.chapter.text, "First.\n\nSecond bold words.")
        XCTAssertEqual(body(made.page), block(0, "First.") + pageBreak(0, "7") + block(1, "Second bold words."))
    }

    /// A page break before a block stands before it at the top of the
    /// document and at the start of the block inside a list, whose parts
    /// may hold nothing between them; one inside a block cuts its text,
    /// inside emphasis too.
    func testPageBreaksAtTheTopAndInsideAList() throws {
        let markdown = """
        Top.

        - One
        - Two *three* four
        """
        // "Top.\n\nOne\n\nTwo three four": pages at "Top.", "One", "Two",
        // and inside "three".
        let made = try written(markdown, pages: [
            PageBreak(label: "1", characterOffset: 0),
            PageBreak(label: "2", characterOffset: 6),
            PageBreak(label: "3", characterOffset: 11),
            PageBreak(label: "4", characterOffset: 17),
        ])
        XCTAssertEqual(made.chapter.text, "Top.\n\nOne\n\nTwo three four")
        XCTAssertEqual(
            body(made.page),
            pageBreak(0, "1") + block(0, "Top.")
                + "<ul><li>" + block(1, pageBreak(1, "2") + "One") + "</li><li>"
                + block(2, pageBreak(2, "3") + "Two <em>th" + pageBreak(3, "4") + "ree</em> four") + "</li></ul>"
        )
    }

    // MARK: - Depth

    /// A hundred quotations, one inside another, are written, by passes
    /// that never call themselves; past the reader's limit the chapter is
    /// refused, as the reader refuses it, and has no structure.
    func testDepthUpToTheLimitAndPastIt() throws {
        let deep = String(repeating: "> ", count: 100) + "deep"
        let made = try written(deep)
        XCTAssertEqual(made.chapter.text, "deep")
        XCTAssertEqual(body(made.page).components(separatedBy: "<blockquote>").count - 1, 100)
        XCTAssertEqual(body(made.page).components(separatedBy: "</blockquote>").count - 1, 100)

        let tooDeep = String(repeating: "> ", count: 200) + "deep"
        XCTAssertThrowsError(try ContentMarkdown.chapterWithStructure(in: tooDeep, at: 0, bookTitle: "Book"))
        let kept = MarkdownCacheService.parseMultiChapterMarkdown(tooDeep, bookTitle: "Book", bookAuthor: "")
        let keptChapter = try XCTUnwrap(kept.chapters.first)
        XCTAssertEqual(
            FormattedChapterStructure.outcome(
                inContentMarkdown: tooDeep, chapterIndex: 0, readingText: keptChapter.text, bookTitle: "Book"
            ),
            .refused
        )
    }

    // MARK: - A Structure That Does Not Fit

    /// A structure that does not fit its chapter writes nothing, so the
    /// caller shows the chapter plain: text outside every block, an element
    /// left open, runs out of order or past the chapter's end, and a block
    /// inside a block. Text between two runs of a block, which no run
    /// names, is written with the block.
    func testAStructureThatDoesNotFitWritesNothing() {
        let chapter = Chapter(title: "T", text: "abc def")
        /// The document of `events` for the chapter, or nil.
        func write(_ events: [MarkdownStructure.Event]) -> FormattedChapter? {
            FormattedMarkdownWriter.write(
                chapter, structure: MarkdownStructure(events: events), labels: Fixtures.labels, styleSheet: ""
            )
        }
        XCTAssertNil(write([.text(0..<3)]), "text outside every block")
        XCTAssertNil(write([.open(.blockQuote), .text(0..<3), .close]), "text in a quotation, outside a block")
        XCTAssertNil(write([.open(.paragraph), .text(0..<3)]), "an element left open")
        XCTAssertNil(write([.open(.paragraph), .text(0..<3), .close, .close]), "an end with no element")
        XCTAssertNil(write([.open(.paragraph), .text(4..<7), .text(0..<3), .close]), "runs out of order")
        XCTAssertNil(write([.open(.paragraph), .text(0..<99), .close]), "a run past the chapter's end")
        XCTAssertNil(write([.open(.paragraph), .open(.paragraph), .text(0..<3), .close, .close]), "a block in a block")

        let gap = write([.open(.paragraph), .text(0..<3), .text(4..<7), .close])
        XCTAssertEqual(gap?.blocks.map(\.range), [0..<7])
        if let gap { Fixtures.assertInvariant(gap, of: chapter.text, "a gap between two runs") }

        // No events at all: an empty chapter's structure, which fits.
        XCTAssertEqual(write([])?.blocks.count, 0)
    }

    // MARK: - Reading the Structure from content.md

    /// The structure is used only when its walk gives the reader's text:
    /// another text, or a chapter the file does not have, is a mismatch.
    /// A file of several chapters gives each chapter's own.
    func testTheStructureIsCheckedAgainstTheReadersText() throws {
        let one = "Hello *there*."
        guard case .structure = FormattedChapterStructure.outcome(
            inContentMarkdown: one, chapterIndex: 0, readingText: "Hello there.", bookTitle: "Book"
        ) else {
            return XCTFail("the walk's own text is not taken")
        }
        XCTAssertEqual(
            FormattedChapterStructure.outcome(inContentMarkdown: one, chapterIndex: 0, readingText: "Hello there!", bookTitle: "Book"),
            .mismatch(walked: 12, expected: 12)
        )
        XCTAssertEqual(
            FormattedChapterStructure.outcome(inContentMarkdown: one, chapterIndex: 3, readingText: "Hello there.", bookTitle: "Book"),
            .mismatch(walked: -1, expected: 12)
        )

        let book = "<!-- chapter: One -->\nAlpha.\n\n<!-- chapter: Two -->\n- Beta\n- Gamma\n"
        let content = MarkdownCacheService.parseMultiChapterMarkdown(book, bookTitle: "Book", bookAuthor: "")
        XCTAssertEqual(content.chapters.map(\.text), ["Alpha.", "Beta\n\nGamma"])
        let second = try XCTUnwrap(content.chapters.last)
        let outcome = FormattedChapterStructure.outcome(
            inContentMarkdown: book, chapterIndex: 1, readingText: second.text, bookTitle: "Book"
        )
        guard case .structure(let structure) = outcome else { return XCTFail("the second chapter has no structure") }
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(
            second, structure: structure, labels: Fixtures.labels, styleSheet: ""
        ))
        XCTAssertEqual(body(page), "<ul><li>" + block(0, "Beta") + "</li><li>" + block(1, "Gamma") + "</li></ul>")
    }

    /// A content.md of a list of two items, "One" and "Two", in a folder of
    /// its own that the test removes at its end, as a book's source.
    private func listSource() throws -> FormattedChapterStructure.Source {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("FormattedMarkdownWriterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("content.md")
        try Data("- One\n- Two\n".utf8).write(to: url)
        return FormattedChapterStructure.Source(contentURL: url, bookTitle: "Book")
    }

    /// The reading text of `listSource()`'s chapter.
    private static let listText = "One\n\nTwo"

    /// The read from a file: a content.md gives its chapter's structure; a
    /// missing file, and a file whose text is not the reader's, give none.
    func testTheStructureIsReadFromTheFile() throws {
        let source = try listSource()

        let structure = FormattedChapterStructure.read(from: source, chapterIndex: 0, readingText: Self.listText)
        XCTAssertEqual(structure?.events.first, .open(.list(ordered: false, start: 0)))
        XCTAssertNil(FormattedChapterStructure.read(from: source, chapterIndex: 0, readingText: "One\n\nToo"))
        let missing = FormattedChapterStructure.Source(
            contentURL: source.contentURL.deletingLastPathComponent().appendingPathComponent("none.md"), bookTitle: "Book"
        )
        XCTAssertNil(FormattedChapterStructure.read(from: missing, chapterIndex: 0, readingText: Self.listText))
    }

    /// A read whose task is cancelled, as a newer page cancels the one it
    /// replaces, gives no structure: cancelled before it starts, and while
    /// it reads.
    func testACancelledReadGivesNothing() async throws {
        let source = try listSource()

        // The test's actor runs the task only when the test waits for it,
        // which is after the cancel.
        let load = Task { await FormattedChapterStructure.load(from: source, chapterIndex: 0, readingText: Self.listText) }
        load.cancel()
        let loaded = await load.value
        XCTAssertNil(loaded, "a cancelled load read the file")

        // A task that cancels itself, then reads.
        let text = Self.listText
        let read = Task.detached { () -> MarkdownStructure? in
            withUnsafeCurrentTask { $0?.cancel() }
            return FormattedChapterStructure.read(from: source, chapterIndex: 0, readingText: text)
        }
        let readValue = await read.value
        XCTAssertNil(readValue, "a cancelled read went on to the parse")
    }

    /// A book with a password, which has no content.md, an audiobook, and
    /// a book without a package give no source: by rule their chapters are
    /// shown from the reading text alone, and nothing is read or logged.
    func testABookWithAPasswordGivesNoSource() throws {
        var plain = Book(title: "Open", format: .markdown, filePath: "/Users/reader/Open.md", md5Hash: "hash-\(UUID().uuidString)")
        XCTAssertNil(FormattedChapterStructure.Source(plain), "a book without a package")
        plain.tmbDirectoryName = "Open-package"
        XCTAssertNotNil(FormattedChapterStructure.Source(plain))

        var audio = Book(title: "Sound", format: .audio, filePath: "/Users/reader/Sound.mp3", md5Hash: "hash-\(UUID().uuidString)")
        audio.tmbDirectoryName = "Sound-package"
        XCTAssertNil(FormattedChapterStructure.Source(audio), "an audiobook")

        // An EPUB whose package document is encrypted has a password.
        let made = try makeTemporaryZip(prefix: "FormattedProtected", orderedEntries: [
            TestZIPEntry("mimetype", Data("application/epub+zip".utf8)),
            TestZIPEntry("OEBPS/content.opf", Data("<package/>".utf8)),
        ])
        addTeardownBlock { try? FileManager.default.removeItem(at: made) }
        try markEncrypted(["OEBPS/content.opf"], in: made)
        var locked = Book(title: "Locked", format: .epub, filePath: made.path, md5Hash: "hash-\(UUID().uuidString)")
        locked.tmbDirectoryName = "Locked-package"
        XCTAssertTrue(locked.isPasswordProtected)
        XCTAssertNil(FormattedChapterStructure.Source(locked), "a book with a password")
    }

    // MARK: - Through the Coordinator, in a Web View

    /// A chapter of `markdown` as the reader holds it, with its structure.
    private func chapter(_ markdown: String) throws -> (chapter: Chapter, structure: MarkdownStructure) {
        try XCTUnwrap(try ContentMarkdown.chapterWithStructure(in: markdown, at: 0, bookTitle: "Book"))
    }

    /// A list, a table, code, and a quotation, for the hosted tests.
    private static let structured = """
    Intro words.

    - One *item*
    - Two

    | Name | Port |
    | --- | --- |
    | Ada | 22 |

    ```
    code here
    ```

    > Quoted.
    """

    /// The coordinator reads the chapter's structure once, off the main
    /// actor's turn, and only then writes the page: until then it holds no
    /// document. WebKit's parse of the page gives each block its element
    /// and the reading text at its offsets, and the page follows speech
    /// into a table's cell.
    func testTheCoordinatorShowsAChaptersStructure() async throws {
        let made = try chapter(Self.structured)
        let host = FormattedTextHost(chapters: [made.chapter])
        defer { host.takeDown() }
        var asked: [Int] = []
        host.coordinator.reader?.structure = { index, _ in
            asked.append(index)
            return made.structure
        }
        let before = host.settled.count
        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: 0))
        XCTAssertNil(host.coordinator.chapter, "the page was written before its structure was read")
        let loaded = await host.wait { host.settled.count > before }
        XCTAssertTrue(loaded, "No formatted page settled: WebKit did not load in this test host")
        guard loaded, host.coordinator.problem != .cannotShow else {
            return XCTFail("No formatted page could be shown")
        }

        XCTAssertEqual(host.settled, [true])
        XCTAssertNil(host.coordinator.problem)
        XCTAssertEqual(asked, [0])
        let written = try XCTUnwrap(host.coordinator.chapter)
        let state = await host.coordinator.scriptState(full: true)
        XCTAssertEqual(state["tags"] as? [String], ["p", "p", "p", "th", "th", "td", "td", "pre", "p"])
        XCTAssertEqual(
            state["texts"] as? [String],
            written.blocks.map { Fixtures.pageText(made.chapter.text, $0.range) }
        )
        XCTAssertEqual(state["starts"] as? [Int], written.blocks.map(\.range.lowerBound))
        XCTAssertEqual(state["live"] as? Int, 0)

        // The structure is in the page as its own elements.
        let counts = try await host.coordinator.webView.callAsyncJavaScript(
            "return ['ul li', 'table thead th[scope=col]', 'table tbody td', 'pre code', 'blockquote p', 'li em']"
                + ".map((selector) => document.querySelectorAll(selector).length)",
            arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
        ) as? [Int]
        XCTAssertEqual(counts, [2, 2, 2, 1, 1, 1])

        // Speech in the table's last cell: that cell is the current block.
        let cell = try XCTUnwrap(written.blocks.lastIndex { $0.kind == .cell(isHeader: false) })
        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: written.blocks[cell].range.lowerBound))
        let current = await host.coordinator.currentBlocks(becoming: ["b\(cell)"])
        XCTAssertEqual(current, ["b\(cell)"])
    }

    /// A newer page cancels the structure read of the page it replaces, so
    /// that chapters passed over quickly leave no read of a long book
    /// running behind the one shown; the newer page is written from its
    /// own read.
    func testANewerPageCancelsTheStructureReadItReplaces() async throws {
        let made = try chapter(Self.structured)
        let host = FormattedTextHost(chapters: [made.chapter, made.chapter])
        defer { host.takeDown() }
        var started: [Int] = []
        var cancelled: [Int] = []
        // Chapter 0's read waits until it is cancelled, or until the test
        // ends, so that a read nothing cancels never outlives the test.
        let ended = MainActorFlag()
        defer { ended.isSet = true }
        host.coordinator.reader?.structure = { index, _ in
            started.append(index)
            while index == 0, !ended.isSet {
                if Task.isCancelled {
                    cancelled.append(index)
                    return nil
                }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            return made.structure
        }
        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: 0))
        let reading = await host.wait { started == [0] }
        XCTAssertTrue(reading, "chapter 0's structure was never read: no page loaded in this test host")
        guard reading else { return }

        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 1, offset: 0))
        let stopped = await host.wait { cancelled == [0] }
        XCTAssertTrue(stopped, "the newer page left the read of the page it replaced running")
        let settled = await host.wait { !host.settled.isEmpty }
        XCTAssertTrue(settled, "chapter 1's page did not settle")
        XCTAssertEqual(host.settled, [true])
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1)
        XCTAssertEqual(started, [0, 1])
    }

    /// While a chapter's structure is read, the page it replaces stays in
    /// the view, and VoiceOver may move in it: those moves are not taken
    /// for the new page, whose blocks number another text, so Play from
    /// VoiceOver's place never plays a paragraph the person did not visit.
    func testTheReplacedPagesFocusIsNotTakenWhileTheStructureIsRead() async throws {
        let made = try chapter(Self.structured)
        let host = FormattedTextHost(chapters: [made.chapter, made.chapter])
        defer { host.takeDown() }
        // Chapter 1's read waits until the test lets it end.
        let mayEnd = MainActorFlag()
        defer { mayEnd.isSet = true }
        host.coordinator.reader?.structure = { index, _ in
            while index == 1, !mayEnd.isSet { try? await Task.sleep(nanoseconds: 5_000_000) }
            return made.structure
        }
        guard await host.load(ReaderSpokenPlace(chapterIndex: 0, offset: 0)) else { return }
        let before = host.settled.count
        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 1, offset: 0))
        XCTAssertNil(host.coordinator.chapter, "chapter 1's page was written before its structure was read")

        // VoiceOver moves to chapter 0's third paragraph, still in the view.
        _ = try? await host.coordinator.webView.callAsyncJavaScript(
            "return textmouth.focusBlock(2)", arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
        )
        let state = await host.coordinator.scriptState()
        XCTAssertEqual(state["active"] as? String, "b2", "the replaced page took no focus")
        XCTAssertNil(host.coordinator.focusedBlock, "a paragraph of the replaced page was taken for the new one")

        mayEnd.isSet = true
        let settled = await host.wait { host.settled.count > before }
        XCTAssertTrue(settled, "chapter 1's page did not settle")
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1)
        XCTAssertNil(host.coordinator.focusedBlock)
    }

    /// A structure that does not fit the chapter is a bug: the chapter is
    /// shown from its reading text alone, and still follows.
    func testAStructureThatDoesNotFitShowsTheChapterPlain() async throws {
        let made = try chapter(Self.structured)
        let host = FormattedTextHost(chapters: [made.chapter])
        defer { host.takeDown() }
        host.coordinator.reader?.structure = { _, _ in MarkdownStructure(events: [.text(0..<3)]) }
        guard await host.load(ReaderSpokenPlace(chapterIndex: 0, offset: 0)) else { return }

        XCTAssertEqual(host.settled, [true])
        XCTAssertNil(host.coordinator.problem)
        let state = await host.coordinator.scriptState(full: true)
        let tags = try XCTUnwrap(state["tags"] as? [String])
        XCTAssertFalse(tags.isEmpty)
        XCTAssertTrue(tags.allSatisfy { $0 == "p" }, "\(tags)")
    }

    /// A reader that gives no structures (a book with a password) has its
    /// page written at once, as before phase 3, and so has a chapter whose
    /// structure reads as none.
    func testAReaderWithoutStructuresWritesThePageAtOnce() async throws {
        let made = try chapter(Self.structured)
        let host = FormattedTextHost(chapters: [made.chapter])
        defer { host.takeDown() }
        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: 0))
        let plain = try XCTUnwrap(host.coordinator.chapter, "the page was not written at once")
        XCTAssertTrue(plain.blocks.allSatisfy { $0.kind == .paragraph })
        _ = await host.wait { !host.settled.isEmpty }
        XCTAssertEqual(host.settled, [true])
    }
}

/// A flag a test shares, by reference, with the structure read it hands the
/// coordinator, so that the test can let that read end. The read is a
/// main-actor closure, and so Sendable: a local `var` it captured, which the
/// test set afterwards, drew Swift's "mutated after capture by sendable
/// closure" warning, and make check's gate allows no Swift warning.
@MainActor
private final class MainActorFlag {
    /// Whether the flag is set; it starts unset.
    var isSet = false
}
