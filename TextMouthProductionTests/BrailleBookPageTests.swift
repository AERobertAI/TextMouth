import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A braille book's pages (PG12): each braille page of a BRF or a PEF is a
/// page marker in the book's content.md where its first word is read,
/// labelled by its braille page number read as print, and the reading text
/// is the same, word for word, with pages and without. A marker stands
/// between block lines, never inside one: a page that begins inside a
/// paragraph splits the paragraph's Markdown into lines of one paragraph, and
/// one that begins inside a heading stands before it.
///
/// The Markdown is put together first from print made up here, with no
/// helper (`BrailleBookReader.PagedTranslation`), then read from the samples
/// and from long books laid out by TextMouth's own braille writer with every
/// bundled table, through liblouis in the helper.
final class BrailleBookPageTests: XCTestCase {

    /// The Grade 1 UEB table, which the samples are written in.
    private let grade1 = "en-ueb-g1.ctb"

    // MARK: - Helpers

    /// `ascii` as Unicode braille cells, a space becoming the blank cell.
    private func cells(_ ascii: String) -> String {
        String(String.UnicodeScalarView(ascii.utf8.compactMap { byte in
            byte == 0x20 ? BrailleCells.blank : BrailleCells.cell(forASCII: byte)
        }))
    }

    /// A page labelled `label` that begins at cell `cell` of block `block`.
    private func start(_ label: String, block: Int, cell: Int = 0) -> BrailleBookReader.PageStart {
        BrailleBookReader.PageStart(marker: MarkdownPageMarker(label: label, ordinal: 1), blockIndex: block, cellOffset: cell)
    }

    /// `texts` as print with no emphasis, as the helper would answer.
    private func printed(_ texts: [String]) -> [EmphasizedText] {
        texts.map { EmphasizedText($0) }
    }

    /// The UTF-16 offset in `text` where `words` first begin.
    private func offset(of words: String, in text: String) throws -> Int {
        let range = try XCTUnwrap(text.range(of: words), "\"\(words)\" is not in the text")
        return text.utf16Offset(of: range.lowerBound)
    }

    /// The chapter `markdown` reads as, with its markers read, as the cache
    /// reads content.md.
    private func chapter(_ markdown: String) throws -> Chapter {
        try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
    }

    /// Asserts that `withPages` reads exactly as `withoutPages` does, in its
    /// text and its headings, and that no marker begins a line holding words
    /// (CommonMark would read such a line as raw HTML, its words lost).
    private func assertSameReading(
        _ withPages: String, _ withoutPages: String, _ context: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let paged = try chapter(withPages)
        let plain = try chapter(withoutPages)
        XCTAssertEqual(paged.text, plain.text, "reading text; \(context)", file: file, line: line)
        XCTAssertEqual(paged.headings, plain.headings, "headings; \(context)", file: file, line: line)
        for markdownLine in withPages.components(separatedBy: "\n") where markdownLine.contains("<!--") {
            let isMarkerAlone = MarkdownPageMarker.decode(markdownLine) != nil
                || MarkdownMarker.leading(of: markdownLine)?.rest.isEmpty == true
            XCTAssertTrue(isMarkerAlone || !markdownLine.hasPrefix("<!--"), "a marker begins \"\(markdownLine)\"; \(context)",
                          file: file, line: line)
        }
    }

    // MARK: - Putting the Markdown Together

    /// A page that begins inside a paragraph splits its Markdown into two
    /// lines of one paragraph, the marker after the first line's words;
    /// pages that begin a block stand before it, and a page after the last
    /// block at the end. The helper is sent the blocks whole, then the
    /// paragraph's two pieces, and the reading text is as without pages.
    func testAPageInsideAParagraphSplitsItsLineAndChangesNoWord() throws {
        let blocks: [BrailleBlock] = [
            .heading(level: 1, text: cells("H")), .paragraph(text: cells("A B C D")), .paragraph(text: cells("E")),
        ]
        let translation = BrailleBookReader.PagedTranslation(
            blocks: blocks, starts: [start("1", block: 0), start("2", block: 1, cell: 4), start("3", block: 3)]
        )
        XCTAssertEqual(translation.texts.map(\.text), [cells("H"), cells("A B C D"), cells("E"), cells("A B"), cells("C D")])

        let print = printed(["Title", "one two three four", "five", "one two", "three four"])
        let markdown = try XCTUnwrap(translation.markdown(from: print))
        XCTAssertEqual(markdown, "<!-- page: 1 -->\n\n# Title\n\none two<!-- page: 2 -->\nthree four\n\nfive\n\n<!-- page: 3 -->\n\n")

        let plain = try XCTUnwrap(BrailleBookReader.PagedTranslation(blocks: blocks, starts: []).markdown(from: print))
        XCTAssertEqual(plain, "# Title\n\none two three four\n\nfive")
        try assertSameReading(markdown, plain)
        let paged = try chapter(markdown)
        XCTAssertEqual(paged.pages.map(\.label), ["1", "2", "3"])
        XCTAssertEqual(paged.pages.map(\.characterOffset),
                       [0, try offset(of: "three four", in: paged.text), paged.text.utf16.count])
    }

    /// Without pages the helper is sent the blocks alone, and the Markdown is
    /// the blocks' lines apart by blank lines, as the reader wrote it before
    /// pages: a block with no print is left out, and none is nil.
    func testWithoutPagesTheMarkdownIsTheBlocksAlone() throws {
        let blocks: [BrailleBlock] = [.paragraph(text: cells("A")), .paragraph(text: cells("B")), .heading(level: 2, text: cells("C"))]
        let translation = BrailleBookReader.PagedTranslation(blocks: blocks, starts: [])
        XCTAssertEqual(translation.texts.map(\.text), blocks.map(\.text))
        XCTAssertEqual(translation.markdown(from: printed(["one", "  ", "Three"])), "one\n\n## Three")
        XCTAssertNil(translation.markdown(from: printed(["", " ", "\n"])))
    }

    /// A paragraph over three pages is cut twice, into three lines, and
    /// pages at one place (a page with no text, then the next) are markers
    /// side by side, in order.
    func testAParagraphCutTwiceAndTwoPagesAtOnePlace() throws {
        let blocks: [BrailleBlock] = [.paragraph(text: cells("A B C D E"))]
        let starts = [start("1", block: 0), start("2", block: 0, cell: 4), start("3", block: 0, cell: 8), start("4", block: 0, cell: 8)]
        let translation = BrailleBookReader.PagedTranslation(blocks: blocks, starts: starts)
        XCTAssertEqual(translation.texts.map(\.text), [cells("A B C D E"), cells("A B"), cells("C D"), cells("E")])
        let print = printed(["a b c d e", "a b", "c d", "e"])
        let markdown = try XCTUnwrap(translation.markdown(from: print))
        XCTAssertEqual(markdown, "<!-- page: 1 -->\n\na b<!-- page: 2 -->\nc d<!-- page: 3 --><!-- page: 4 -->\ne")
        try assertSameReading(markdown, "a b c d e")
        XCTAssertEqual(try chapter(markdown).pages.map(\.characterOffset), [0, 4, 8, 8])
    }

    /// Each line of a split paragraph is its own literal with its own
    /// emphasis: an italic passage over the page is two italic stretches, so
    /// no delimiter is left unpaired, and nothing is read aloud.
    func testEmphasisOverAPageIsKeptOnBothLines() throws {
        let blocks: [BrailleBlock] = [.paragraph(text: cells("A B C D"))]
        let translation = BrailleBookReader.PagedTranslation(blocks: blocks, starts: [start("7", block: 0, cell: 4)])
        let whole = "one two three four"
        let italic = whole.unicodeScalars.indices.map { index -> BrailleEmphasis in
            let offset = whole.unicodeScalars.distance(from: whole.unicodeScalars.startIndex, to: index)
            return (4..<13).contains(offset) ? .italic : []
        }
        let print = [try XCTUnwrap(EmphasizedText(whole, emphasis: italic))] + printed(["one two", "three four"])
        let markdown = try XCTUnwrap(translation.markdown(from: print))
        XCTAssertEqual(markdown, "one *two*<!-- page: 7 -->\n*three* four")
        try assertSameReading(markdown, "one *two three* four")
    }

    // MARK: Lists (DR08)

    /// A list's items are bullets, each level inside the item above it, and
    /// read word for word as the paragraphs they were. A page that begins
    /// inside an item splits its line as a paragraph's, and one that begins
    /// at an item of a list already begun stands in the item, so that no page
    /// ends the list; only before the first item, and after the last, is
    /// one a block of its own.
    func testAListsItemsAreNestedAndPagesInsideThemDontEndTheList() throws {
        let kinds: [(Int, String)] = [(1, "A"), (1, "B C"), (2, "D"), (3, "E F"), (1, "G")]
        let blocks = kinds.map { BrailleBlock.listItem(depth: $0.0, text: cells($0.1)) } + [.paragraph(text: cells("H"))]
        let starts = [start("1", block: 0), start("2", block: 1, cell: 2), start("3", block: 2), start("4", block: 2),
                      start("5", block: 3, cell: 2), start("6", block: 5)]
        let translation = BrailleBookReader.PagedTranslation(blocks: blocks, starts: starts)
        XCTAssertEqual(translation.texts.map(\.text), ["A", "B C", "D", "E F", "G", "H", "B", "C", "E", "F"].map(cells))
        let print = printed(["one", "two three", "four", "1. five", "six", "after", "two", "three", "1.", "five"])
        let markdown = try XCTUnwrap(translation.markdown(from: print))
        XCTAssertEqual(markdown, """
        <!-- page: 1 -->

        - one

        - two<!-- page: 2 -->
          three

          - <!-- page: 3 -->
            <!-- page: 4 -->
            four

            - 1\\.<!-- page: 5 -->
              five

        - six

        <!-- page: 6 -->

        after
        """)
        try assertSameReading(markdown, ["one", "two three", "four", "1\\. five", "six", "after"].joined(separator: "\n\n"))
        let text = try chapter(markdown).text
        XCTAssertEqual(try chapter(markdown).pages.map(\.characterOffset),
                       try ["one", "three", "four", "four", "five", "after"].map { try offset(of: $0, in: text) })
        // The structure the reader window shows: a list of three items, a list of one in the second, and one in that.
        var depth = 0, items: [Int] = []
        func visit(_ node: MarkdownNode) {
            if node.kind == .list { depth += 1 }
            if node.kind == .listItem { items.append(depth) }
            node.children.forEach(visit)
            if node.kind == .list { depth -= 1 }
        }
        MarkdownTree.read(markdown, visit)
        XCTAssertEqual(items, [1, 1, 2, 3, 1])
    }

    /// An item stands at most one level under the item written above it, so
    /// that its line is never a code block: here the first item is two deep,
    /// one has no print, and one follows a paragraph. An item's own bullet
    /// is left out for the Markdown's, and a page inside the item still
    /// begins at its word.
    func testAnItemWithNoItemAboveItIsNotIndentedAndItsBulletIsNotReadTwice() throws {
        let blocks: [BrailleBlock] = [
            .listItem(depth: 2, text: cells("A")), .listItem(depth: 4, text: cells("B")), .paragraph(text: cells("C")),
            .listItem(depth: 1, text: cells("D")), .listItem(depth: 2, text: cells("E")), .paragraph(text: cells("F")),
            .listItem(depth: 3, text: cells("_4 G H")),
        ]
        let translation = BrailleBookReader.PagedTranslation(blocks: blocks, starts: [start("1", block: 6, cell: 5)])
        let print = printed(["one", "two", "text", "", "three", "more", "\u{2022} four five", "\u{2022} four", "five"])
        XCTAssertEqual(translation.markdown(from: print),
                       "- one\n\n  - two\n\ntext\n\n- three\n\nmore\n\n- four<!-- page: 1 -->\n  five")
    }

    /// A page that begins inside a heading stands before it, since a heading
    /// is one line; a block with no print keeps its pages' markers where its
    /// line would have stood.
    func testAPageInsideAHeadingOrABlockWithNoPrintStandsBeforeIt() throws {
        let blocks: [BrailleBlock] = [
            .heading(level: 2, text: cells("A B")), .paragraph(text: cells("C")), .paragraph(text: cells("D")),
        ]
        let starts = [start("1", block: 0), start("2", block: 0, cell: 2), start("3", block: 1)]
        let translation = BrailleBookReader.PagedTranslation(blocks: blocks, starts: starts)
        // A heading is never cut, so the helper is sent the blocks alone.
        XCTAssertEqual(translation.texts.count, 3)
        let markdown = try XCTUnwrap(translation.markdown(from: printed(["Part One", "", "after"])))
        XCTAssertEqual(markdown, "<!-- page: 1 -->\n\n<!-- page: 2 -->\n\n## Part One\n\n<!-- page: 3 -->\n\nafter")
        try assertSameReading(markdown, "## Part One\n\nafter")
    }

    /// Where a piece's print differs from the whole's, the cut is found from
    /// the end; found neither way, the page begins at the block's start,
    /// before its first word, rather than after it.
    func testAPageWhosePiecesReadOtherwiseBeginsNoLaterThanItShould() throws {
        let blocks: [BrailleBlock] = [.paragraph(text: cells("A B C D"))]
        let translation = BrailleBookReader.PagedTranslation(blocks: blocks, starts: [start("1", block: 0), start("2", block: 0, cell: 4)])
        // The first piece reads otherwise (its capitals lost), the second as
        // the whole's end: the cut is found from the end, and the lines are
        // the whole's print.
        let fromTheEnd = try XCTUnwrap(translation.markdown(from: printed(["ONE TWO three four", "one two", "three four"])))
        XCTAssertEqual(fromTheEnd, "<!-- page: 1 -->\n\nONE TWO<!-- page: 2 -->\nthree four")
        // Neither piece reads as the whole: page 2 begins with page 1.
        let neither = try XCTUnwrap(translation.markdown(from: printed(["one two three four", "uno dos", "tres cuatro"])))
        XCTAssertEqual(neither, "<!-- page: 1 -->\n\n<!-- page: 2 -->\n\none two three four")
        try assertSameReading(neither, "one two three four")
    }

    // MARK: - Finding a Page in the Print

    /// The scalars of `text`.
    private func scalars(_ text: String) -> [Unicode.Scalar] { Array(text.unicodeScalars) }

    /// Each cut is the one space after its piece's print, found from the
    /// start; a piece that reads otherwise is found from the end; a cut found
    /// neither way is nil; and the space must be one space between words.
    func testCutsAreFoundFromTheStartThenFromTheEnd() {
        let whole = scalars("a b c d e f")
        func places(_ pieces: [String]) -> [Int?] {
            BrailleBookReader.places(ofCutsIn: whole, pieces: pieces.map(scalars))
        }
        XCTAssertEqual(places(["a b", "c d", "e f"]), [3, 7])
        XCTAssertEqual(places(["a b c d e f"]), [])
        XCTAssertEqual(places([]), [])
        // The middle piece reads otherwise: the first cut from the start, the
        // second from the end.
        XCTAssertEqual(places(["a b", "C D", "e f"]), [3, 7])
        // The first reads otherwise: both from the end.
        XCTAssertEqual(places(["A B", "c d", "e f"]), [3, 7])
        // Two pieces in the middle read otherwise: the cut between them is
        // found neither way.
        XCTAssertEqual(places(["a", "B", "C", "d e f"]), [1, nil, 5])
        // Pieces that read as nothing, or as more than the whole.
        XCTAssertEqual(places(["", "a b c d e f"]), [nil])
        XCTAssertEqual(places(["a b c d e f g", "h"]), [nil])
        // Two spaces, or a no-break space, where the page begins.
        XCTAssertEqual(BrailleBookReader.places(ofCutsIn: scalars("a  b"), pieces: [scalars("a"), scalars("b")]), [nil])
        XCTAssertEqual(BrailleBookReader.places(ofCutsIn: scalars("a\u{00A0}b"), pieces: [scalars("a"), scalars("b")]), [nil])
    }

    // MARK: - The Samples

    /// The Grade 1 sample, BRF and PEF alike, has two pages: page 1 at the
    /// book's start and page 2 inside the paragraph it goes on, at "taken".
    /// Without pages its content.md is the one the reader wrote before them.
    func testTheGrade1SamplesPagesAreMarkedWhereTheyBegin() throws {
        for path in ["brf/pride-and-prejudice-ch1-grade1.brf", "pef/pride-and-prejudice-ch1-grade1.pef"] {
            let url = try copyOfFormatSample(path)
            let withoutPages = try BrailleBookReader.markdown(of: url, table: grade1)
            let withPages = try BrailleBookReader.markdown(of: url, table: grade1, includesPages: true)
            XCTAssertTrue(withoutPages.contains(" who has taken it"), path)
            XCTAssertFalse(withoutPages.contains("<!--"), path)
            XCTAssertEqual(
                withPages,
                "<!-- page: 1 -->\n\n"
                    + withoutPages.replacingOccurrences(of: " who has taken it", with: " who has<!-- page: 2 -->\ntaken it"),
                path
            )
            try assertSameReading(withPages, withoutPages, path)
            let paged = try chapter(withPages)
            XCTAssertEqual(paged.pages.map(\.label), ["1", "2"], path)
            XCTAssertEqual(paged.pages.map(\.characterOffset), [0, try offset(of: "taken it?", in: paged.text)], path)
        }
    }

    /// The Grade 2 sample's one page begins at its start; a BRL has no pages.
    func testAOnePageBookHasPageOneAndABRLHasNone() throws {
        let grade2 = try copyOfFormatSample("brf/grade2-short.brf")
        let plain = try BrailleBookReader.markdown(of: grade2, table: "en-ueb-g2.ctb")
        XCTAssertEqual(try BrailleBookReader.markdown(of: grade2, table: "en-ueb-g2.ctb", includesPages: true), "<!-- page: 1 -->\n\n" + plain)

        let brl = try copyOfFormatSample("brl/pride-and-prejudice-ch1-grade1.brl")
        XCTAssertEqual(
            try BrailleBookReader.markdown(of: brl, table: grade1, includesPages: true),
            try BrailleBookReader.markdown(of: brl, table: grade1)
        )
    }

    /// A row of braille ASCII `text` with `number` at the right margin of a
    /// 40-cell line, as a BRF writes a page number.
    private func numberedRow(_ text: String, _ number: String) -> String {
        text + String(repeating: " ", count: max(40 - text.count - number.count, 3)) + number
    }

    /// A page is a braille page, never a print page (question 2 of the
    /// October 21 questions): a Grade 1 BRF whose pages also carry print
    /// page numbers at the top right, and a print page change line in the
    /// middle of a paragraph, is labelled by its braille page numbers, 1 and
    /// 2, with page 2 at its first row's first word, inside the paragraph
    /// that goes on over it; no print page number is read as text.
    func testPagesAreBraillePagesWhatEverPrintPagesTheyHold() throws {
        let pageOne = [
            numberedRow("  ,THE FIRST BOAT LEAVES AT SIX1", "#C"),
            "AND THE SECOND WAITS FOR THE MAIL",
            String(repeating: "-", count: 36) + "#D",
            "TRAIN BEFORE IT CROSSES TO THE",
            numberedRow("", "#A"),
        ]
        let pageTwo = [
            numberedRow("ISLAND4", "#D"),
            "",
            "  ,IN WINTER THE EVENING CROSSING IS",
            "CANCELLED4",
            numberedRow("", "#B"),
        ]
        let url = try makeSandboxDirectory("BraillePrintPages").appendingPathComponent("print-pages.brf")
        let file = pageOne.joined(separator: "\r\n") + "\r\n\u{0C}" + pageTwo.joined(separator: "\r\n") + "\r\n"
        try Data(file.utf8).write(to: url)

        let withPages = try BrailleBookReader.markdown(of: url, table: grade1, includesPages: true)
        try assertSameReading(withPages, try BrailleBookReader.markdown(of: url, table: grade1))
        let paged = try chapter(withPages)
        XCTAssertEqual(
            paged.text,
            "The first boat leaves at six, and the second waits for the mail train before it crosses to the island."
                + "\n\nIn winter the evening crossing is cancelled."
        )
        XCTAssertEqual(paged.pages.map(\.label), ["1", "2"])
        // The line for page 4 in the middle of page 1 is not a third
        // destination. Both the block and inline page keep their top label.
        XCTAssertEqual(paged.pages.map(\.printLabel), ["3", "4"])
        XCTAssertEqual(paged.pages.map(\.characterOffset), [0, try offset(of: "island.", in: paged.text)])
    }

    /// A print name belongs to the preceding marker alone. Edits joining
    /// the next words to it keep them, and a page ending a chapter takes
    /// both names to the next chapter's first word (FR68).
    func testPrintNamesFollowPagesWithoutChangingAnyWordsOrPlaces() throws {
        let first = try chapter("<!-- page: p1 -->\n\nFirst.\n\n<!-- page: 1 --><!-- print page: 47 -->")
        let second = try chapter("Next.<!-- page: 2 --><!-- print page: a47 --> More.")
        let content = DocumentContent(title: "Log", author: "", chapters: [first, second])
        let printPages = try XCTUnwrap(content.printPages)
        XCTAssertEqual(first.text, "First.")
        XCTAssertEqual(second.text, "Next. More.")
        XCTAssertEqual(content.pages.breaks.map(\.label), ["p1", "1", "2"])
        XCTAssertEqual(printPages.breaks.map(\.label), ["p1", "47", "a47"])
        XCTAssertEqual(printPages.total, 47)
        XCTAssertEqual(printPages.breaks.map(\.chapterIndex), [0, 1, 1])
        XCTAssertEqual(printPages.breaks.map(\.characterOffset), [0, 0, 6])
        XCTAssertEqual(printPages.breaks.map(\.characterOffset), content.pages.breaks.map(\.characterOffset))

        let joined = try chapter("<!-- page: 9 --><!-- print page: 51 -->Kept.")
        XCTAssertEqual(joined.text, "Kept.")
        XCTAssertEqual(joined.pages.first?.printLabel, "51")
        let plain = try chapter("<!-- page: 9 -->\n\nKept.")
        XCTAssertNil(DocumentContent(title: "Log", author: "", chapters: [plain]).printPages)
    }

    // MARK: - Pages a Reader Can Name (review, October 24)

    /// A BRF in a folder of this test's own: `leading`, then each of `pages`'
    /// rows of braille ASCII with CR LF after each row, a form feed between
    /// pages, and `ending` after the last page's rows.
    private func brfFile(_ pages: [[String]], leading: String = "", ending: String = "\r\n") throws -> URL {
        let url = try makeSandboxDirectory("BraillePageLabels").appendingPathComponent("book.brf")
        let body = pages.map { $0.joined(separator: "\r\n") }.joined(separator: "\r\n\u{0C}")
        try Data((leading + body + ending).utf8).write(to: url)
        return url
    }

    /// The labels of the pages the reader writes for the Grade 1 braille book
    /// at `url`, and the book's "of N".
    private func pageLabels(of url: URL) throws -> (labels: [String], total: Int) {
        let paged = try chapter(try BrailleBookReader.markdown(of: url, table: grade1, includesPages: true))
        return (paged.pages.map(\.label), BookPages(breaks: paged.pages).total)
    }

    /// A final form feed and line end leave an empty page in the file, with
    /// neither text nor a number: no page a reader can name, so it gets no
    /// marker, and a book of two pages says "of 2", never "of 3".
    func testAnEmptyPageAFinalFormFeedLeavesIsNoPage() throws {
        let url = try brfFile([["  ,ONE4", numberedRow("", "#A")], ["  ,TWO4", numberedRow("", "#B")]], ending: "\r\n\u{0C}\r\n")
        XCTAssertEqual(try pageLabels(of: url).labels, ["1", "2"])
        XCTAssertEqual(try pageLabels(of: url).total, 2)
    }

    /// A preliminary page p1 before pages 1 and 2: the labels are the three
    /// numbers, and the empty page after them adds no "4".
    func testAPreliminaryPageKeepsItsLabelAndTheTotalCountsTheBody() throws {
        let url = try brfFile([
            ["  ,TITLE4", numberedRow("", "P#A")], ["  ,ONE4", numberedRow("", "#A")], ["  ,TWO4", numberedRow("", "#B")],
        ], ending: "\r\n\u{0C}\r\n")
        XCTAssertEqual(try pageLabels(of: url).labels, ["p1", "1", "2"])
        XCTAssertEqual(try pageLabels(of: url).total, 2)
    }

    /// A two-sided PEF whose backs are blank, unnumbered: only its two
    /// numbered fronts are pages.
    func testTheBlankBacksOfATwoSidedPEFAreNoPages() throws {
        let numberRow = { (number: String) in self.cells(self.numberedRow("", number)) }
        let blank = ["", ""]
        let pef = try BrailleFileWriter.pef(
            pages: [[cells("  ,ONE4"), numberRow("#A")], blank, [cells("  ,TWO4"), numberRow("#B")], blank],
            metadata: PEFMetadata(title: "Two Sided", author: "", language: "en", identifier: "urn:uuid:two-sided", date: "2026-10-24"),
            format: BraillePageFormat()
        )
        let url = try makeSandboxDirectory("BraillePageLabels").appendingPathComponent("two-sided.pef")
        try pef.write(to: url)
        XCTAssertEqual(try pageLabels(of: url).labels, ["1", "2"])
        XCTAssertEqual(try pageLabels(of: url).total, 2)
    }

    /// A form feed before the first page leaves an empty page there, which
    /// is no page: the pages are 1 and 2, not 1, 1, and 2.
    func testAnEmptyPageALeadingFormFeedLeavesIsNoPage() throws {
        let url = try brfFile([["  ,ONE4", numberedRow("", "#A")], ["  ,TWO4", numberedRow("", "#B")]], leading: "\u{0C}")
        XCTAssertEqual(try pageLabels(of: url).labels, ["1", "2"])
    }

    /// Pages with text and no number are named by their place among the
    /// pages that are named, so the empty pages a leading and a final form
    /// feed leave neither take a number nor push the others' up: 1 and 2, of 2.
    func testUnnumberedPagesCountOnlyThePagesTheBookHas() throws {
        let url = try brfFile([["  ,ONE4"], ["  ,TWO4"]], leading: "\u{0C}", ending: "\r\n\u{0C}\r\n")
        XCTAssertEqual(try pageLabels(of: url).labels, ["1", "2"])
        XCTAssertEqual(try pageLabels(of: url).total, 2)
    }

    /// A page with no text that has a number is a page: a blank page an
    /// embosser counts and the book numbers, at the place of the next page
    /// with text.
    func testANumberedBlankPageIsAPage() throws {
        let url = try brfFile([["  ,ONE4", numberedRow("", "#A")], [numberedRow("", "#B")], ["  ,THREE4", numberedRow("", "#C")]])
        XCTAssertEqual(try pageLabels(of: url).labels, ["1", "2", "3"])
    }

    // MARK: - A BRF That Marks No Pages (review, October 24)

    /// A BRF with no form feed is cut into pages of 25 rows only so that its
    /// layout can be read, and those are no pages an embosser counts: one
    /// without braille page numbers gets no page markers at all.
    func testABRFWithNoFormFeedOrPageNumbersHasNoPages() throws {
        let rows = ["  ,A LONG PARAGRAPH"] + Array(repeating: "THAT GOES ON AND ON", count: 59)
        let url = try makeSandboxDirectory("BraillePageLabels").appendingPathComponent("unpaged.brf")
        try Data((rows.joined(separator: "\r\n") + "\r\n").utf8).write(to: url)
        let withPages = try BrailleBookReader.markdown(of: url, table: grade1, includesPages: true)
        XCTAssertEqual(withPages, try BrailleBookReader.markdown(of: url, table: grade1))
        XCTAssertFalse(withPages.contains("<!--"))
    }

    /// A BRF with no form feed laid out in pages of 25 lines, each ending in
    /// its braille page number, marks its pages by those numbers: the cut
    /// every 25 rows is its own layout, and its pages are 1 and 2.
    func testABRFWithNoFormFeedButPageNumbersEvery25LinesHasThosePages() throws {
        let page = { (first: String, number: String) in
            ["  ," + first] + Array(repeating: "WORDS ON THE PAGE", count: 23) + [self.numberedRow("", number)]
        }
        let url = try makeSandboxDirectory("BraillePageLabels").appendingPathComponent("numbered.brf")
        try Data(((page("ONE", "#A") + page("TWO", "#B")).joined(separator: "\r\n") + "\r\n").utf8).write(to: url)
        XCTAssertEqual(try pageLabels(of: url).labels, ["1", "2"])
    }

    /// A BRF whose one form feed stands at its start, or at its end, marks no
    /// page with it: it reads exactly as the same file without it, cut every
    /// 25 lines, and the braille page numbers that end those pieces make it
    /// six pages, 1 to 6, none of whose numbers is read aloud. Counted, that
    /// form feed made the six-page file one page labelled "6", with the
    /// numbers of pages 1 to 5 left in its text.
    func testABRFWhoseOnlyFormFeedIsAtItsStartOrEndHasItsNumberedPages() throws {
        let page = { (first: String, number: String) in
            ["  ," + first] + Array(repeating: "WORDS ON THE PAGE", count: 23) + [self.numberedRow("", number)]
        }
        let numbered = [("ONE", "#A"), ("TWO", "#B"), ("THREE", "#C"), ("FOUR", "#D"), ("FIVE", "#E"), ("SIX", "#F")]
        let body = numbered.flatMap { page($0.0, $0.1) }.joined(separator: "\r\n") + "\r\n"
        let folder = try makeSandboxDirectory("BraillePageLabels")
        let unmarked = folder.appendingPathComponent("six-pages.brf")
        try Data(body.utf8).write(to: unmarked)
        let expected = try BrailleBookReader.markdown(of: unmarked, table: grade1, includesPages: true)
        XCTAssertEqual(try pageLabels(of: unmarked).labels, ["1", "2", "3", "4", "5", "6"])

        for (name, file) in [("start", "\u{0C}" + body), ("end", body + "\u{0C}"), ("end-then-line-end", body + "\u{0C}\r\n")] {
            let url = folder.appendingPathComponent("six-pages-\(name).brf")
            try Data(file.utf8).write(to: url)
            let markdown = try BrailleBookReader.markdown(of: url, table: grade1, includesPages: true)
            XCTAssertEqual(markdown, expected, "a form feed at the \(name)")
            let paged = try chapter(markdown)
            XCTAssertEqual(paged.pages.map(\.label), ["1", "2", "3", "4", "5", "6"], "a form feed at the \(name)")
            XCTAssertFalse(paged.text.contains { $0.isNumber }, "a page number is read aloud, with a form feed at the \(name)")
        }
    }

    /// A BRF with no form feed laid out at 27 lines: the cut every 25 rows
    /// misses its page numbers, which mark no page, so it gets no pages.
    func testABRFWithNoFormFeedLaidOutAt27LinesHasNoPages() throws {
        let page = { (number: String) in
            ["  ,A PAGE"] + Array(repeating: "WORDS ON THE PAGE", count: 25) + [self.numberedRow("", number)]
        }
        let url = try makeSandboxDirectory("BraillePageLabels").appendingPathComponent("27-lines.brf")
        try Data(((page("#A") + page("#B") + page("#C")).joined(separator: "\r\n") + "\r\n").utf8).write(to: url)
        XCTAssertFalse(try BrailleBookReader.markdown(of: url, table: grade1, includesPages: true).contains("<!--"))
    }

    // MARK: - Many Pages, in Linear Time (review, October 24)

    /// Thirty thousand pages that begin at one place inside a paragraph, as
    /// a hostile file of form feeds makes them, are written in linear time:
    /// one marker after another, never a scan of the line for each.
    func testManyPagesAtOnePlaceAreWrittenInLinearTime() throws {
        let count = 30_000
        let starts = [start("1", block: 0)] + (2...count).map { start(String($0), block: 0, cell: 2) }
        let translation = BrailleBookReader.PagedTranslation(blocks: [.paragraph(text: cells("A B"))], starts: starts)
        let (markdown, elapsed) = try ThreadCPUClock.measure {
            try XCTUnwrap(translation.markdown(from: printed(["a b", "a", "b"])))
        }
        XCTAssertLessThan(elapsed, 10, "writing \(count) markers took too long")
        XCTAssertEqual(markdown.components(separatedBy: "<!-- page: ").count - 1, count)
        let paged = try chapter(markdown)
        XCTAssertEqual(paged.text, "a b")
        XCTAssertEqual(paged.pages.count, count)
        XCTAssertEqual(Set(paged.pages.dropFirst().map(\.characterOffset)), [2])
    }

    /// A paragraph that a hundred thousand pages begin inside, one page a
    /// word, is placed in linear time too: each page finds its cut at once.
    func testAParagraphCutAtEveryWordIsPlacedInLinearTime() throws {
        let words = 100_000
        let braille = Array(repeating: cells("A"), count: words).joined(separator: String(BrailleCells.blank))
        let starts = (0..<words).map { start(String($0 + 1), block: 0, cell: 2 * $0) }
        let translation = BrailleBookReader.PagedTranslation(blocks: [.paragraph(text: braille)], starts: starts)
        XCTAssertEqual(translation.texts.count, 1 + words)
        let whole = Array(repeating: "a", count: words).joined(separator: " ")
        let (markdown, elapsed) = try ThreadCPUClock.measure {
            try XCTUnwrap(translation.markdown(from: printed([whole] + Array(repeating: "a", count: words))))
        }
        XCTAssertLessThan(elapsed, 20, "placing \(words) pages took too long")
        XCTAssertEqual(markdown.components(separatedBy: "<!-- page: ").count - 1, words)
    }

    // MARK: - Passages Over a Page, Read by liblouis (review, October 24)

    /// Each of `paragraphs`, braille with a blank cell between words, read
    /// back by liblouis itself with `table`, with a page beginning at each
    /// word whose index `pageWords` names: the reading with pages, and the
    /// reading without them.
    private func readBack(
        _ paragraphs: [(braille: String, pageWords: [Int])], table: String
    ) throws -> (withPages: String, withoutPages: String) {
        var starts: [BrailleBookReader.PageStart] = []
        for (index, paragraph) in paragraphs.enumerated() {
            let words = paragraph.braille.components(separatedBy: String(BrailleCells.blank))
            for word in paragraph.pageWords where words.indices.contains(word) {
                let cell = words[..<word].reduce(0) { $0 + $1.unicodeScalars.count + 1 }
                starts.append(start(String(starts.count + 1), block: index, cell: cell))
            }
        }
        let blocks = paragraphs.map { BrailleBlock.paragraph(text: $0.braille) }
        let translation = BrailleBookReader.PagedTranslation(blocks: blocks, starts: starts, code: .unified)
        let folder = try makeSandboxDirectory("BraillePassages")
        let printed = try BrailleTranslator.translate(translation.texts, table: table, direction: .brailleToPrint, workingIn: folder)
        let withPages = try XCTUnwrap(translation.markdown(from: printed))
        let withoutPages = try XCTUnwrap(BrailleBookReader.PagedTranslation(blocks: blocks, starts: []).markdown(from: printed))
        return (withPages, withoutPages)
    }

    /// UEB's passages, read back by the helper, with pages beginning inside
    /// them: a capitals passage, a grade 1 passage, and a numeric passage, each
    /// cut where its opening sign is left behind. A piece without that sign
    /// reads otherwise than the whole, "five" and "do every" for "FIVE" and "d
    /// e", and its page began a page early; with it every page is found at its
    /// first word. The reading text is the whole paragraph's.
    func testPagesInsideUEBPassagesAreFoundAtTheirFirstWords() throws {
        let contracted = try readBack([
            (braille: "⠐⠕⠀⠞⠺⠕⠀⠠⠠⠠⠹⠗⠑⠑⠀⠋⠳⠗⠀⠋⠊⠧⠑⠀⠎⠊⠭⠀⠎⠑⠧⠢⠠⠄⠀⠑⠊⠣⠞⠀⠝⠔⠑", pageWords: [0, 4, 5, 7]),
            (braille: "⠐⠕⠀⠰⠰⠰⠃⠀⠉⠀⠙⠀⠑⠀⠋⠰⠄⠀⠝⠔⠑", pageWords: [3, 5]),
        ], table: "en-ueb-g2.ctb")
        let uncontracted = try readBack([(braille: "⠕⠝⠑⠀⠼⠼⠁⠃⠀⠉⠙⠀⠑⠋⠼⠄⠀⠝⠊⠝⠑", pageWords: [0, 2, 3])], table: grade1)

        for (reading, words) in [(contracted, ["one", "FIVE", "SIX", "eight", "d", "f"]), (uncontracted, ["one", "34", "56"])] {
            try assertSameReading(reading.withPages, reading.withoutPages)
            let paged = try chapter(reading.withPages)
            XCTAssertEqual(paged.pages.count, words.count, paged.text)
            // Each page at its first word: the next place, after the page
            // before, where that word begins.
            var from = paged.text.startIndex
            for (page, word) in zip(paged.pages, words) {
                let found = try XCTUnwrap(paged.text.range(of: word, range: from..<paged.text.endIndex), "\(word) in \(paged.text)")
                XCTAssertEqual(page.characterOffset, paged.text.utf16Offset(of: found.lowerBound), "\(word) in \(paged.text)")
                from = found.upperBound
            }
        }
        XCTAssertEqual(try chapter(contracted.withoutPages).text, "one two THREE FOUR FIVE SIX SEVEN eight nine\n\none b c d e f nine")
        XCTAssertEqual(try chapter(uncontracted.withoutPages).text, "one 12 34 56 nine")
    }

    /// A piece begins with the signs of the passages open there, in their order, and with none after they end, after a
    /// sign that is only shown, or in another code, whose cells they are not.
    func testAPieceBeginsWithTheSignsOfItsPassages() {
        /// The pieces of `braille` in `code`, cut at each word from the word `first` on.
        func pieces(_ braille: String, _ code: EnglishBrailleCode?, from first: Int = 1) -> [String] {
            let words = braille.components(separatedBy: String(BrailleCells.blank))
            let offsets = words.indices.dropFirst(first).map { index in words[..<index].reduce(0) { $0 + $1.unicodeScalars.count + 1 } }
            let starts = offsets.enumerated().map { start(String($0.offset + 1), block: 0, cell: $0.element) }
            return BrailleBookReader.PagedTranslation(blocks: [.paragraph(text: braille)], starts: starts, code: code).texts.dropFirst().map(\.text)
        }
        let nested = "⠠⠠⠠⠁⠀⠰⠰⠰⠃⠀⠉⠰⠄⠀⠙⠠⠄⠀⠑"
        XCTAssertEqual(pieces(nested, .unified), ["⠠⠠⠠⠁", "⠠⠠⠠⠰⠰⠰⠃", "⠠⠠⠠⠰⠰⠰⠉⠰⠄", "⠠⠠⠠⠙⠠⠄", "⠑"])
        XCTAssertEqual(pieces("⠠⠠⠠⠀⠼⠼⠀⠁⠀⠃", .unified, from: 2), ["⠠⠠⠠⠀⠼⠼", "⠁", "⠃"])
        // A sign given twice ends once.
        XCTAssertEqual(pieces("⠠⠠⠠⠁⠀⠠⠠⠠⠃⠠⠄⠀⠉", .unified), ["⠠⠠⠠⠁", "⠠⠠⠠⠠⠠⠠⠃⠠⠄", "⠉"])
        for code in [EnglishBrailleCode.american, nil] {
            XCTAssertEqual(pieces(nested, code), ["⠠⠠⠠⠁", "⠰⠰⠰⠃", "⠉⠰⠄", "⠙⠠⠄", "⠑"])
        }
    }

    // MARK: - Every Bundled Table

    /// A long book, the sample chapter's paragraphs joined three by three and
    /// read four times, under a heading: long enough that pages begin inside
    /// paragraphs with every table.
    private func longBook() throws -> [BrailleBlock] {
        let text = String(decoding: try Data(contentsOf: copyOfFormatSample("brf/pride-and-prejudice-ch1.txt")), as: UTF8.self)
        let paragraphs = text.replacingOccurrences(of: "_", with: "")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .dropFirst(2)  // the title and the chapter's heading
        let joined = stride(from: paragraphs.startIndex, to: paragraphs.endIndex, by: 3).map { first in
            paragraphs[first..<min(first + 3, paragraphs.endIndex)].joined(separator: " ")
        }
        return [.heading(level: 1, text: "Chapter One")] + Array(repeating: joined, count: 4).joined().map { .paragraph(text: $0) }
    }

    /// The four English tables, EBAE and UEB, uncontracted and contracted,
    /// which the Mac's pack holds alone and the iPhone's pack holds among the rest.
    private func englishTables() -> [String] {
        let english: Set = ["en-us-g1.ctb", "en_US.tbl", "en-ueb-g1.ctb", "en-ueb-g2.ctb"]
        let tables = BrailleTableCatalog.bundled.map(\.id).filter(english.contains)
        XCTAssertEqual(tables.count, 4, "\(BrailleTableCatalog.bundled.map(\.id))")
        return tables
    }

    /// A numbered list, and one with no marks, written by TextMouth's own
    /// braille writer read back as the lists they were, with the lists inside
    /// them, in every table (DR08). The numbered items end in periods, and
    /// the paragraphs before and after stay paragraphs.
    func testListsReadBackAsTheListsTheyWere() throws {
        let blocks: [BrailleBlock] = [
            .heading(level: 1, text: "Stores"), .paragraph(text: "We counted these:"),
            .listItem(depth: 1, text: "1. Boats."),
            .listItem(depth: 1, text: "2. Nets, which the harbour office lent us for the whole of the summer, and some rope."),
            .listItem(depth: 2, text: "one with a hole"), .listItem(depth: 3, text: "a big hole"),
            .listItem(depth: 2, text: "nine without"),
            .listItem(depth: 1, text: "3. Lamps."), .paragraph(text: "That was all."),
            .listItem(depth: 1, text: "a long table for the hall that nobody could find a room for in the old house by the sea"),
            .listItem(depth: 2, text: "its legs"), .listItem(depth: 1, text: "chairs"), .listItem(depth: 1, text: "a clock"),
        ]
        for table in englishTables() {
            let folder = try makeSandboxDirectory("BrailleLists")
            let pages = try BrailleDocumentWriter.pages(of: blocks, options: BrailleExportOptions(table: table), workingIn: folder)
            let url = folder.appendingPathComponent("lists.brf")
            try BrailleFileWriter.brf(pages: pages, lineEnd: .crlf).write(to: url)
            // Without the backslashes that keep a number from being the Markdown's own.
            let markdown = try BrailleBookReader.markdown(of: url, table: table).replacingOccurrences(of: "\\", with: "")
            XCTAssertEqual(markdown, """
            # Stores

            We counted these:

            - 1. Boats.

            - 2. Nets, which the harbour office lent us for the whole of the summer, and some rope.

              - one with a hole

                - a big hole

              - nine without

            - 3. Lamps.

            That was all.

            - a long table for the hall that nobody could find a room for in the old house by the sea

              - its legs

            - chairs

            - a clock
            """, table)
        }
    }

    /// With every bundled table (EBAE and UEB, uncontracted and contracted),
    /// a long book written by TextMouth's own braille writer reads with its
    /// pages exactly as without them, has one page for each of its pages,
    /// numbered as the writer numbered them, and each page begins at the
    /// first word of its first row: the word that row's first braille word
    /// reads as alone. A translation cut at a page reads as the whole.
    func testEveryBundledTableFindsEachPageAtItsFirstRowsFirstWord() throws {
        let blocks = try longBook()
        for table in englishTables() {
            let folder = try makeSandboxDirectory("BrailleBookPages")
            let pages = try BrailleDocumentWriter.pages(of: blocks, options: BrailleExportOptions(table: table), workingIn: folder)
            let url = folder.appendingPathComponent("long.brf")
            try BrailleFileWriter.brf(pages: pages, lineEnd: .crlf).write(to: url)

            let withoutPages = try BrailleBookReader.markdown(of: url, table: table)
            let withPages = try BrailleBookReader.markdown(of: url, table: table, includesPages: true)
            try assertSameReading(withPages, withoutPages, table)
            let paged = try chapter(withPages)
            XCTAssertEqual(paged.pages.map(\.label), (1...pages.count).map(String.init), table)

            // The test is worth its while only if pages begin inside paragraphs.
            let structure = BraillePageAnalyzer.structure(of: try BrailleFileReader.read(url, as: .brf))
            XCTAssertTrue(structure.pages.contains { $0.firstCellOffset > 0 }, "\(table): no page begins inside a paragraph")
            // Where the writer began each page, never what the analyzer made
            // of it: the first braille word of each page's first row with
            // cells, as the layout wrote it, read alone.
            let firstWords = pages.map { rows -> String in
                let row = rows.first { $0.unicodeScalars.contains { $0 != BrailleCells.blank } } ?? ""
                let cells = row.unicodeScalars.drop { $0 == BrailleCells.blank }
                return String(String.UnicodeScalarView(cells.prefix { $0 != BrailleCells.blank }))
            }
            let printedWords = try BrailleTranslator.translate(firstWords, table: table, direction: .brailleToPrint, workingIn: folder)
            XCTAssertEqual(printedWords.count, paged.pages.count, table)
            for (index, (page, word)) in zip(paged.pages, printedWords).enumerated() {
                let expected = word.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                let at = paged.text[paged.text.index(atUTF16Offset: page.characterOffset)...]
                let found = at.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                XCTAssertEqual(found, expected, "\(table): page \(index + 1)")
            }
        }
    }
}
