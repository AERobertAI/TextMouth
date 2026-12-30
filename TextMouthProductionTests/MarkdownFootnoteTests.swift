import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// FMT66. A Markdown mark is silent, as in a Word document. The paragraph
/// at the other end is the author's, including its emphasis and further lines.
final class MarkdownFootnoteTests: XCTestCase {
    /// Read the same source as a new import, a book in the library and the
    /// page of Formatted Text. An observer must never change the words.
    private func reading(_ source: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let direct = try MarkdownDocParser.parseChapter(markdown: source)
        let saved = ContentMarkdown.parseMultiChapterMarkdown(source, bookTitle: "Notes", bookAuthor: "")
        let page = try XCTUnwrap(ContentMarkdown.chapterWithStructure(in: source, at: 0, bookTitle: "Notes"))
        XCTAssertEqual(saved.chapters.first?.text, direct.text, file: file, line: line)
        XCTAssertEqual(page.chapter.text, direct.text, file: file, line: line)
        return direct.text
    }

    /// The two lines the iPhone tree read with brackets, and the single
    /// word CommonMark would otherwise swallow as a link destination.
    func testSpokenTextOmitsBothMarksButNeverTheWords() throws {
        XCTAssertEqual(try reading("A line with a note.[^1]\n\n[^1]: The note's own words."),
                       "A line with a note.\n\nThe note’s own words.")
        XCTAssertEqual(try reading("Read![^a]\n[^a]: Again"), "Read!\n\nAgain")
        XCTAssertEqual(try reading("Before[^a], after.\n\n[^a]: *First* line\n    and **second**.\n\n    Third line."),
                       "Before, after.\n\nFirst line and second.\n\nThird line.")
    }

    /// The reader, the heading list and the export agree on the same
    /// wrapped line even with a mark either side of the break.
    func testNotesLeaveWrappedWordsTogether() throws {
        for (first, last) in [("售票窗口每天上午八点", "开始营业"), ("切符を購入するためには", "窓口までお越しください")] {
            let words = first + last
            for breakWithMark in ["[^a]\n", "\n[^a]"] {
                let source = first + breakWithMark + last + "\n===\n\n[^a]: Times vary."
                let read = try MarkdownDocParser.parseChapter(markdown: source)
                XCTAssertEqual(read.text, words + "\n\nTimes vary.")
                XCTAssertEqual(read.headings.first?.text, words)
                let exported = try ExportDocumentWalker.document(fromMarkdown: source, book: ExportBookDetails(title: "Tickets"))
                let markdown = try MarkdownExportWriter.markdown(of: exported)
                XCTAssertTrue(markdown.contains(words), markdown)
            }
        }
    }

    /// A definition can come first. Labels, even digits, don't dictate
    /// numbers. A second mark goes to the same words, which appear once.
    func testOrderOfTheFileAndRepeatedMarks() throws {
        let text = "[^9]: First on paper.\n\nOne[^smith] and two[^9] and one again[^smith].\n\n[^smith]: Later."
        XCTAssertEqual(try reading(text), "First on paper.\n\nOne and two and one again.\n\nLater.")
        let heading = try MarkdownDocParser.parseChapter(markdown: "# Tickets[^name]\n\n[^name]: On sale.")
        XCTAssertEqual(heading.headings.first?.text, "Tickets")
        XCTAssertEqual(heading.title, "Tickets")
    }

    /// Never hide a stray definition, even one whose body is a single word.
    /// The first definition wins. The second stays readable as written.
    func testStrayDuplicateAndUnfinishedNotes() throws {
        XCTAssertEqual(try reading("Alone[^missing] and [^"), "Alone[^missing] and [^")
        XCTAssertEqual(try reading("In front.\n\n[^loose]: Only"), "In front.\n\n[^loose]: Only")
        XCTAssertEqual(try reading("Line.[^n]\n\n[^n]: One.\n\n[^n]: Two."),
                       "Line.\n\nOne.\n\n[^n]: Two.")
        XCTAssertEqual(try reading("No body[^n].\n\n[^n]:"), "No body[^n].\n\n[^n]:")
    }

    /// A second definition at a paragraph's normal indentation cannot
    /// supply the missing words of the first one. Only a real note counts.
    @MainActor
    func testAnEmptyDefinitionBeforeAnotherNote() throws {
        let source = "Here[^a] and here[^b].\r\n\r\n[^a]:\r\n  [^b]: The other note."
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        XCTAssertEqual(read.chapter.text, "Here[^a] and here.\n\n[^a]:\n\nThe other note.")
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure))
        XCTAssertEqual(page.notes.keys.sorted(), [1])
        XCTAssertTrue(page.html.contains("id=\"fn1\""), page.html)
        XCTAssertEqual(try reading("Here[^n].\n\n[^n]:\n\tOn the next line."), "Here.\n\nOn the next line.")
    }

    /// Keep the short indents the reader accepted after a colon, including
    /// a soft wrap. Labels are names even when they would overflow an Int.
    @MainActor
    func testShortIndentsAndUnicodeNames() throws {
        let digits = String(repeating: "9", count: 40)
        let source = "📕[^CAFÉ] Suite[^\(digits)].\r\r[^cafe\u{301}]:\r  résumé\r  en français\r[^\(digits)]:\r 次"
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        XCTAssertEqual(read.chapter.text, "📕 Suite.\n\nrésumé en français\n\n次")
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure))
        XCTAssertEqual(page.notes[1]?.offset, "📕 Suite.\n\n".utf16.count)
        XCTAssertEqual(page.notes[2]?.offset, "📕 Suite.\n\nrésumé en français\n\n".utf16.count)
    }

    /// A note ends before the next unindented block. It must neither
    /// swallow a reference definition nor renumber the author's own list.
    @MainActor
    func testTheBlocksFollowingANoteKeepTheirLinksAndNumbers() throws {
        let source = "Read [more] here[^n].\n\n[^n]: Tickets\n[more]: https://example.org"
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        XCTAssertEqual(read.chapter.text, "Read more here.\n\nTickets")
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure))
        XCTAssertTrue(page.html.contains("href=\"https://example.org"), page.html)
        let book = ExportBookDetails(title: "Tickets")
        let linked = try ExportDocumentWalker.document(fromMarkdown: source, book: book)
        XCTAssertTrue(try HTMLExportWriter.page(of: linked).contains("href=\"https://example.org"))

        // Escaping a loose definition must leave the next reference
        // definition at the start of its own paragraph too.
        for loose in ["[^unused]: Page", "[^empty]:"] {
            let source = "Read [guide].\n\n\(loose)\n  [guide]: https://example.org"
            let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
            XCTAssertEqual(read.chapter.text, "Read guide.\n\n\(loose)")
            let page = try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure))
            XCTAssertTrue(page.html.contains("href=\"https://example.org"), page.html)
            let export = try ExportDocumentWalker.document(fromMarkdown: source, book: book)
            XCTAssertTrue(try HTMLExportWriter.page(of: export).contains("href=\"https://example.org"))
        }

        let list = "See[^n].\n\n[^n]: Receipt enclosed.\n\n1. Name.\n2. Date."
        let written = try ExportDocumentWalker.document(fromMarkdown: list, book: book)
        let numbers = written.blocks.flatMap { block -> [Int] in
            guard case .list(let items) = block else { return [] }
            return items.numbers
        }
        XCTAssertEqual(numbers, [1, 1, 2])
    }

    /// The writing of the assigned number takes no space away from a
    /// continuation. A hundredth note has exactly the same grammar as one.
    @MainActor
    func testLongNoteNumbersDoNotTurnIndentedProseIntoCode() throws {
        let marks = (1...100).map { "[^n\($0)]" }.joined()
        let bodies = (1...100).map { "[^n\($0)]: Entry \($0).\n\n    **Tuesday.**" }.joined(separator: "\n\n")
        let source = "Dates\(marks)\n\n\(bodies)"
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        XCTAssertFalse(read.chapter.text.contains("*"), read.chapter.text)
        XCTAssertEqual(read.chapter.text.components(separatedBy: "Tuesday.").count, 101)
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure))
        XCTAssertEqual(page.notes.count, 100)
        XCTAssertTrue(page.html.contains("id=\"fn100\""))
        XCTAssertFalse(page.html.contains("<pre"))
        let written = try ExportDocumentWalker.document(fromMarkdown: source, book: ExportBookDetails(title: "Dates"))
        guard case .list(let notes)? = written.blocks.last else { return XCTFail("The note lost its second paragraph") }
        XCTAssertEqual(notes.numbers, Array(1...100))
        XCTAssertEqual(notes.items.last?.blocks.count, 2)
    }

    /// Consecutive definitions can jump back to one, then count on from
    /// another number. The writer keeps those jumps in a single list.
    func testExportKeepsEachRestartAmongNoteDefinitions() throws {
        let source = """
        One[^a] two[^b] three[^c] four[^d] five[^e].

        [^c]: Third.
        [^d]: Fourth.
        [^b]: Second.
        [^a]: First.
        [^e]: Fifth.
        """
        let export = try ExportDocumentWalker.document(fromMarkdown: source, book: ExportBookDetails(title: "Register"))
        guard case .list(let notes)? = export.blocks.last else { return XCTFail("Missing notes") }
        XCTAssertEqual(notes.numbers, [3, 4, 2, 1, 5])
        XCTAssertEqual(notes.items.map(\.plainText), ["Third.", "Fourth.", "Second.", "First.", "Fifth."])
    }

    /// Indentation belongs to the footnote. The fence starts a real code
    /// block there, and the paragraph below it contains a real reference.
    @MainActor
    func testAContinuedNoteDistinguishesExamplesFromReferences() throws {
        let source = """
        See[^n].

        [^n]: A sample.
            ~~~
            In code[^n]
            ~~~

            See also[^second] and [this example[^n]](https://example.org).

        [^second]: Details.
        """
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        XCTAssertEqual(read.chapter.text.split(whereSeparator: \.isNewline).map(String.init),
                       ["See.", "A sample.", "In code[^n]", "See also and this example[^n].", "Details."])
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure))
        XCTAssertEqual(page.notes.keys.sorted(), [1, 2])
        XCTAssertEqual(page.html.components(separatedBy: "data-tm-note=").count, 3, page.html)
        let export = try ExportDocumentWalker.document(fromMarkdown: source, book: ExportBookDetails(title: "Sample"))
        let written = try MarkdownExportWriter.markdown(of: export)
        XCTAssertTrue(written.contains("In code[^n]"), written)
        XCTAssertFalse(written.contains("tmfn"), written)
        XCTAssertTrue(written.contains("2. Details."), written)
    }

    /// A reference can first become prose inside a note. Its own note can
    /// hold another, and a fence there must still protect its example. An
    /// unreferenced definition cannot turn an indented sample into a link.
    @MainActor
    func testFollowingNotesIntoTheirContinuationsLeavesCodeAlone() throws {
        let source = """
        Here[^a].

        [^a]: First.

            Also[^b].

        [^b]: Second.
            ~~~
            example[^a]
            ~~~

            Then[^c].

        [^c]: Third.

            Back[^a].

        [^unused]: Loose.

            sample[^a]
        """
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        XCTAssertEqual(read.chapter.text.split(whereSeparator: \.isNewline).map(String.init),
                       ["Here.", "First.", "Also.", "Second.", "example[^a]", "Then.", "Third.", "Back.", "[^unused]: Loose.", "sample[^a]"])
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure))
        XCTAssertEqual(page.notes.keys.sorted(), [1, 2, 3])
        XCTAssertEqual(page.html.components(separatedBy: "data-tm-note=").count, 5, page.html)
        XCTAssertFalse(page.html.contains("tmfn"), page.html)
        let export = try ExportDocumentWalker.document(fromMarkdown: source, book: ExportBookDetails(title: "Chained notes"))
        let written = try MarkdownExportWriter.markdown(of: export)
        XCTAssertTrue(written.contains("example[^a]"), written)
        XCTAssertTrue(written.contains("sample[^a]"), written)
        XCTAssertFalse(written.contains("tmfn"), written)
    }

    /// Both fenced and indented code, escaped brackets, and link or
    /// picture text stay literal even when the label also has a real use.
    func testOnlyProseMakesAMark() throws {
        let source = #"""
        Real[^n]. \[^n] `[^n]` [inside [^n]](https://example.org) ![alt [^n]](photo.png)

        ~~~
        [^n]: Code
        ~~~

            [^n]

        [^n]: Prose
        """#
        let lines = try reading(source).split(whereSeparator: \.isNewline).map(String.init)
        XCTAssertEqual(lines, ["Real. [^n] [^n] inside [^n] alt [^n]", "[^n]: Code", "[^n]", "Prose"])
    }

    /// The app reads the rest of a page marker's line as Markdown. Only
    /// its prose carries a note even though cmark first sees an HTML block.
    @MainActor
    func testAMarkOnThePageMarkersOwnLine() throws {
        let source = "<!-- page: 3 -->Read[^n] or `[^n]`.\n\n[^n]: Details."
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source, includeNavigationHeadings: true)
        XCTAssertEqual(read.chapter.text, "Read or [^n].\n\nDetails.")
        XCTAssertEqual(read.chapter.pages.map(\.label), ["3"])
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure))
        XCTAssertEqual(page.html.components(separatedBy: "data-tm-note=").count, 2, page.html)
        let export = try ExportDocumentWalker.document(fromMarkdown: source, book: ExportBookDetails(title: "Passes"))
        let written = try MarkdownExportWriter.markdown(of: export)
        XCTAssertTrue(written.contains("1. Details."), written)
    }

    /// An inline HTML anchor and code span enclose ordinary cmark text
    /// nodes. Neither they nor the label of a reference link make marks.
    func testInlineHTMLAndReferenceLinksKeepTheirLiteralMarks() throws {
        let source = """
        Read <A href="https://example.org">here[^n]</A> or <code>there[^n]</code>. [Also[^n]][guide]

        A missing <code>end[^n]

        Real[^n].

        [guide]: https://example.org
        [^n]: The note.
        """
        let parsed = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        XCTAssertEqual(parsed.chapter.text, "Read here[^n] or there[^n]. Also[^n]\n\nA missing end[^n]\n\nReal.\n\nThe note.")
        let marks = parsed.structure.events.filter { if case .note(_, _, false) = $0 { return true }; return false }
        XCTAssertEqual(marks.count, 1)
    }

    /// The empty link used for a mark must not complete a shortcut
    /// reference and leave its temporary destination among the words.
    @MainActor
    func testAMarkDirectlyAfterAReferenceLink() throws {
        let source = "Read [guide][^n].\n\n[guide]: https://example.org\n[^n]: Start here."
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        XCTAssertEqual(read.chapter.text, "Read guide.\n\nStart here.")
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure))
        XCTAssertTrue(page.html.contains("href=\"https://example.org"), page.html)
        XCTAssertTrue(page.html.contains("data-tm-note=\"1\""), page.html)
        XCTAssertFalse(page.html.contains("tmfn"), page.html)
    }

    /// Number in order of reference. The visible digits are outside the
    /// text map, which counts the emoji in UTF-16 and counts no mark.
    @MainActor
    func testSpokenNamesNumbersAndPageCuts() throws {
        let source = "📖 Read[^smith] now[^9] again[^smith].\n\n[^9]: Nine.\n[^smith]: Smith."
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        let text = "📖 Read now again.\n\nNine.\n\nSmith."
        XCTAssertEqual(read.chapter.text, text)
        let cut = "📖 Read".utf16.count
        let smith = (text as NSString).range(of: "Smith.").location
        /// The writer still plans destinations outside this window.
        func page(_ window: Range<Int>? = nil) throws -> FormattedChapter {
            try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure, range: window))
        }
        let all = try page()
        let one = BookContentWording.footnoteLink("1")
        let two = BookContentWording.footnoteLink("2")
        XCTAssertEqual(all.html.components(separatedBy: "aria-label=\"\(one)\"").count, 3, all.html)
        XCTAssertTrue(all.html.contains("aria-label=\"\(two)\""), all.html)
        XCTAssertTrue(all.html.contains("<li value=\"2\" id=\"fn2\">"), all.html)
        XCTAssertTrue(all.html.contains("id=\"fn1\""), all.html)
        XCTAssertEqual(all.blocks.map(\.range.count), ["📖 Read now again.", "Nine.", "Smith."].map { $0.utf16.count })
        let first = try page(0..<cut)
        XCTAssertTrue(first.html.contains("data-tm-note=\"1\""), first.html)
        XCTAssertEqual(first.notes[1], MarkdownStructure.Note(offset: smith))
        XCTAssertFalse(first.html.contains("id=\"fn1\""), first.html)
        let rest = try page(cut..<text.utf16.count)
        XCTAssertEqual(rest.html.components(separatedBy: "aria-label=\"\(one)\"").count, 2, rest.html)
    }

    /// A mark may be a paragraph by itself. Its number is never a word in
    /// the chapter. An ordinary link, escaped mark and code never get targets.
    @MainActor
    func testAMarkByItselfAndMarksThatStayLiteral() throws {
        let source = "[^a]\n\n[See [^a]](https://example.org) `[^a]` \\[^a]\n\n[^a]: Alone."
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(read.chapter, structure: read.structure))
        XCTAssertEqual(page.html.components(separatedBy: "data-tm-note=").count, 2, page.html)
        XCTAssertEqual(page.html.components(separatedBy: "[^a]").count, 4, page.html)
        XCTAssertTrue(page.html.contains("href=\"https://example.org"), page.html)
        XCTAssertEqual(page.blocks.count, 2)
    }

    /// No page turn is needed when the note follows on the same page.
    /// Focus goes to the words of the note and back to the second mark.
    @MainActor
    func testGoBackReturnsToTheExactMarkOnTheSamePage() async throws {
        let source = "First[^s] and second[^s].\n\n[^s]: Stamp the ticket."
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        try await checkLinkReturn(in: [read], to: 0, nextPageAt: nil)
    }

    /// WebKit must accept the real speech map. The second mark opens the
    /// note on the next page, then Go Back returns to that exact link.
    /// The reader never gets a request to play or to open a browser.
    @MainActor
    func testGoBackReturnsToTheExactMarkAcrossPages() async throws {
        let source = "First[^s] and second[^s].\n\n[^s]: Stamp the ticket."
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        try await checkLinkReturn(in: [read], to: 0, nextPageAt: "First and second.\n\n".utf16.count)
    }

    /// Chapter lines in a Markdown file do not restart its numbering or
    /// leave a note unreachable. Go Back must change chapters too.
    @MainActor
    func testAReferenceAndItsNoteCanBeInDifferentChapters() async throws {
        let source = """
        <!-- chapter: Tickets -->
        First[^s] and second[^s].

        <!-- chapter: Fares -->
        [^s]: Stamp the ticket.

        Next fare[^price].

        [^price]: Two pounds.
        """
        let book = ContentMarkdown.parseMultiChapterMarkdown(source, bookTitle: "Fares", bookAuthor: "")
        XCTAssertEqual(book.chapters.map(\.text), ["First and second.", "Stamp the ticket.\n\nNext fare.\n\nTwo pounds."])
        let readings = try book.chapters.indices.map { index in
            try XCTUnwrap(ContentMarkdown.chapterWithStructure(in: source, at: index, bookTitle: "Fares"))
        }
        XCTAssertEqual(readings.map { $0.chapter.text }, book.chapters.map(\.text))
        let first = try XCTUnwrap(readings.first)
        XCTAssertEqual(first.structure.otherNotes[1], MarkdownStructure.Note(chapter: 1, offset: 0))
        let end = try XCTUnwrap(readings.last)
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(end.chapter, structure: end.structure))
        XCTAssertTrue(page.html.contains("aria-label=\"\(BookContentWording.footnoteLink("2"))\""), page.html)
        let export = try ExportDocumentWalker.document(fromMarkdown: source, book: ExportBookDetails(title: "Fares"))
        let words = try MarkdownExportWriter.markdown(of: export)
        XCTAssertFalse(words.contains("[^"), words)
        XCTAssertTrue(words.contains("Stamp the ticket."), words)
        XCTAssertTrue(words.contains("2. Two pounds."), words)
        try await checkLinkReturn(in: readings, to: 1, nextPageAt: 0)
    }

    /// A chapter too long to show at once shows the part around speech. A
    /// note on that part takes the focus there, and Go Back after one on
    /// another part shows the very part the mark was pressed in: a part cut
    /// around the mark began earlier, and the focus went to an earlier mark.
    @MainActor
    func testGoBackReturnsToTheExactMarkInALongChapter() async throws {
        // A thousand units to a paragraph, a mark in every twentieth, and one
        // note among the paragraphs.
        var parts = (0..<260).map { index in
            String(repeating: "word ", count: 199) + (index % 20 == 10 ? "word[^\(index)]." : "word.")
        }
        parts.insert("[^130]: A note close by.", at: 135)
        parts += stride(from: 10, to: 260, by: 20).filter { $0 != 130 }.map { "[^\($0)]: Note \($0)." }
        let read = try MarkdownDocParser.parseChapterWithStructure(markdown: parts.joined(separator: "\n\n"))
        let (coordinator, takeDown) = textView(of: [read])
        defer { takeDown() }
        coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: 130_000))
        let ready = await eventually(timeout: 30) { coordinator.isReady || coordinator.problem != nil }
        guard ready, coordinator.problem == nil else { return XCTFail("WebKit did not accept the chapter map") }
        let part = try XCTUnwrap(coordinator.shown?.window)
        XCTAssertGreaterThan(part.lowerBound, 20_000, "the first mark is on the part shown, so nothing is tested")

        // The marks are numbered in their order: paragraph 50 has the third,
        // and paragraph 130 the seventh.
        for (number, isCloseBy) in [(7, true), (3, false)] {
            _ = try await coordinator.webView.callAsyncJavaScript(
                "const mark = document.querySelector(`a[data-tm-note='${number}']`); mark.focus(); mark.click();",
                arguments: ["number": number], in: nil, contentWorld: FormattedTextLockdown.world
            )
            let left = await eventually(timeout: 30) {
                coordinator.linkReturn != nil && coordinator.isReady && coordinator.focusedBlock != nil && !coordinator.linkHasFocus
            }
            XCTAssertTrue(left, "note \(number) did not take the focus")
            XCTAssertEqual(coordinator.shown?.window == part, isCloseBy, "note \(number)")

            XCTAssertTrue(coordinator.returnToLink())
            let back = await eventually(timeout: 30) { coordinator.isReady && coordinator.linkHasFocus }
            XCTAssertTrue(back, "Go Back from note \(number) reached no link")
            let focused = try await coordinator.webView.callAsyncJavaScript(
                "return document.activeElement.getAttribute('data-tm-note')",
                arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
            )
            XCTAssertEqual(focused as? String, String(number), "Go Back went to another mark")
            XCTAssertEqual(coordinator.shown?.window, part)
        }
    }

    /// The formatted text of `readings`, with `pages` one at a time, for a
    /// reader that must play nothing and open nothing, and what takes it down.
    @MainActor
    private func textView(
        of readings: [(chapter: Chapter, structure: MarkdownStructure)], pages: BookPages? = nil
    ) -> (coordinator: FormattedTextCoordinator, takeDown: () -> Void) {
        #if os(macOS)
        let host = FormattedTextHost(chapters: readings.map { $0.chapter })
        let coordinator = host.coordinator
        let takeDown = { host.takeDown() }
        #else
        let coordinator = FormattedTextCoordinator()
        coordinator.webView.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        let takeDown = { coordinator.webView.stopLoading() }
        #endif
        coordinator.reader = FormattedTextCoordinator.Reader(
            chapter: { index in readings.indices.contains(index) ? readings[index].chapter : nil }, isPaused: { true },
            play: { _ in XCTFail("A note started speech") }, pages: { pages },
            structure: { index, _ in readings.indices.contains(index) ? readings[index].structure : nil }
        )
        coordinator.links.open = { _ in XCTFail("A note left the book") }
        return (coordinator, takeDown)
    }

    /// Follow the second of two marks and return to the exact link that
    /// was pressed. A page change keeps speech where it was.
    @MainActor
    private func checkLinkReturn(
        in readings: [(chapter: Chapter, structure: MarkdownStructure)], to destination: Int, nextPageAt target: Int?
    ) async throws {
        let pages = target.map { start in
            BookPages(breaks: [
                PageBreak(label: "1", chapterIndex: 0, characterOffset: 0),
                PageBreak(label: "2", chapterIndex: destination, characterOffset: start),
            ])
        }
        let (coordinator, takeDown) = textView(of: readings, pages: pages)
        defer { takeDown() }
        coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: 0))
        let ready = await eventually(timeout: 30) { coordinator.isReady || coordinator.problem != nil }
        guard ready, coordinator.problem == nil else { return XCTFail("WebKit did not accept the chapter map") }
        // Exporting the selected sentence must give the words in the
        // speech map, with no digit against either word before a mark.
        let selected = try await coordinator.webView.callAsyncJavaScript("""
            const selection = window.getSelection();
            selection.selectAllChildren(document.getElementById('b0'));
            const words = textmouth.selectedWords();
            selection.removeAllRanges();
            return words.trim();
            """, arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world)
        XCTAssertEqual(selected as? String, "First and second.")
        let link = try await coordinator.webView.callAsyncJavaScript("""
            const marks = document.querySelectorAll('a[data-tm-note]');
            const mark = marks[1];
            if (!mark) { return 'missing'; }
            mark.focus();
            mark.click();
            return mark.getAttribute('aria-label');
            """, arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world)
        XCTAssertEqual(link as? String, BookContentWording.footnoteLink("1"))
        let reached = await eventually(timeout: 30) {
            coordinator.shown?.chapterIndex == destination && coordinator.shown?.window.lowerBound == (target ?? 0)
                && coordinator.isReady && coordinator.focusedBlock == (target == nil ? 1 : 0)
        }
        XCTAssertTrue(reached, "The note did not take focus")
        XCTAssertNil(coordinator.linkQuestion)
        XCTAssertEqual(coordinator.linkReturn?.link, 1)
        XCTAssertTrue(coordinator.returnToLink())
        let back = await eventually(timeout: 30) {
            coordinator.shown?.chapterIndex == 0 && coordinator.shown?.window.lowerBound == 0
                && coordinator.isReady && coordinator.linkHasFocus
        }
        XCTAssertTrue(back)
        let focused = try await coordinator.webView.callAsyncJavaScript(
            "return document.activeElement === document.querySelectorAll('a[data-tm-note]')[1]",
            arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
        )
        XCTAssertEqual(focused as? Bool, true)
        XCTAssertNil(coordinator.linkReturn)
    }

    /// These writers have no note part. Each must retain a note and its
    /// continuation once, where written, between the two body paragraphs.
    func testFourExportsKeepTheWordsInPlace() throws {
        let source = "Tickets[^a].\n\n[^a]: **Booking** closes\n    at noon.\n\nReceipts."
        let book = ExportBookDetails(title: "Notes")
        let document = try ExportDocumentWalker.document(fromMarkdown: source, book: book)
        let markdown = try MarkdownExportWriter.markdown(of: document)
        let html = try HTMLExportWriter.page(of: document)
        XCTAssertTrue(markdown.contains("1. **Booking**"), markdown)
        XCTAssertTrue(html.contains("<ol"), html)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let epub = folder.appendingPathComponent("notes.epub")
        let word = folder.appendingPathComponent("notes.docx")
        let structured = try ExportDocumentWalker.document(fromMarkdown: source, book: book, options: .bookStructure)
        try EPUBExportWriter().write(structured, options: NoTextExportOptions(), to: epub, cancellation: BookExportCancellation())
        try DOCXExportWriter().write(document, options: NoTextExportOptions(), to: word, cancellation: BookExportCancellation())
        let epubText = try EPUBParser.parse(url: epub).chapters.map(\.text).joined(separator: "\n")
        let wordText = try DOCXParser.parse(url: word).chapters.map(\.text).joined(separator: "\n")
        for output in [markdown, html, epubText, wordText] {
            XCTAssertFalse(output.contains("[^"), output)
            XCTAssertFalse(output.contains("tmfn"), output)
            XCTAssertEqual(output.components(separatedBy: "Booking").count, 2, output)
            var rest = output[...]
            for word in ["Tickets", "Booking", "closes", "at noon", "Receipts"] {
                let match = try XCTUnwrap(rest.range(of: word), "Missing or misplaced \(word) in \(output)")
                rest = rest[match.upperBound...]
            }
        }
    }
}
