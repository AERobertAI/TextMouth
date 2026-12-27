import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// `FormattedChapterWriter` (FR78): the chapter's reading text written as a
/// document whose blocks hold exactly the reading text at their offsets.
///
/// The invariant is checked on the markup itself, with no web view
/// (`FormattedTextFixtures.blockTexts`): `FormattedTextScriptTests` checks
/// the same document once WebKit has parsed it.
@MainActor
final class FormattedChapterWriterTests: XCTestCase {
    private typealias Fixtures = FormattedTextFixtures

    // MARK: - The Invariant

    /// The invariant every written chapter keeps (`FormattedTextFixtures.assertInvariant`).
    private func assertInvariant(
        _ written: FormattedChapter,
        of text: String,
        _ context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        Fixtures.assertInvariant(written, of: text, context, file: file, line: line)
    }

    /// Every chapter of every text book in TestData holds the invariant,
    /// whole and in a window cut from its middle.
    func testEveryChapterOfEveryTestDataBookKeepsItsReadingText() throws {
        var chapters = 0
        for fixture in try TextPipelineFixtures.booksInTestData() {
            let book = try TextPipelineFixtures.imported(fixture.url, for: self)
            guard !book.format.isAudio else { continue }
            let url = book.tmbDirectory.appendingPathComponent("content.md")
            let markdown = try MarkdownCacheService.cacheText(from: Data(contentsOf: url), at: url, tables: book.tableReading)
            let content = MarkdownCacheService.parseMultiChapterMarkdown(markdown, bookTitle: book.title, bookAuthor: "")
            for (index, chapter) in content.chapters.enumerated() {
                chapters += 1
                let context = "\(fixture.name) chapter \(index)"
                let whole = FormattedChapterWriter.write(chapter, labels: Fixtures.labels, styleSheet: "")
                assertInvariant(whole, of: chapter.text, context)
                let length = chapter.text.utf16Length
                // The reader's own cut of a window, as the formatted text asks for one.
                let window = VisibleTextWindowPolicy.bounds(in: chapter.text, around: length / 2, maximumLength: 2_000)
                let part = FormattedChapterWriter.write(chapter, range: window, labels: Fixtures.labels, styleSheet: "")
                XCTAssertEqual(part.range, window, context)
                assertInvariant(part, of: chapter.text, "\(context) window \(window)")
            }
        }
        XCTAssertGreaterThan(chapters, 20, "TestData's text books were not read")
    }

    // MARK: - Blocks

    /// The sample's blocks: a heading alone, a paragraph that keeps its
    /// single line feed, carriage returns, and NUL; right-to-left words; a
    /// picture's caption cut from the line after it; a heading cut from
    /// between two lines; and a heading whose offset holds other words left
    /// a paragraph.
    func testTheSampleIsCutIntoItsBlocks() {
        let sample = Fixtures.sample()
        let written = FormattedChapterWriter.write(sample.chapter, labels: Fixtures.labels, styleSheet: "")
        assertInvariant(written, of: sample.chapter.text, "sample")

        let p1 = sample.mark("p1").lowerBound..<sample.mark("emoji").upperBound
        let afterPicture = sample.mark("afterPicture").lowerBound..<sample.mark("this").upperBound
        let last = sample.mark("last").lowerBound..<sample.mark("second").upperBound
        XCTAssertEqual(written.blocks, [
            FormattedBlock(kind: .heading(level: 1), range: sample.mark("h1")),
            FormattedBlock(kind: .paragraph, range: p1),
            FormattedBlock(kind: .paragraph, range: sample.mark("rtl")),
            FormattedBlock(kind: .picture, range: sample.mark("picture")),
            FormattedBlock(kind: .paragraph, range: afterPicture),
            FormattedBlock(kind: .paragraph, range: sample.mark("intro")),
            FormattedBlock(kind: .heading(level: 2), range: sample.mark("h2")),
            FormattedBlock(kind: .paragraph, range: sample.mark("body")),
            FormattedBlock(kind: .paragraph, range: last),
        ])
        XCTAssertEqual(written.range, 0..<sample.chapter.text.utf16Length)
    }

    /// The markup: each block's element with its id and `tabindex`, no white
    /// space between tags, the three markup characters escaped, a carriage
    /// return as a reference, and NUL as U+FFFD.
    func testTheMarkupOfEachKindOfBlock() {
        let sample = Fixtures.sample()
        let html = FormattedChapterWriter.write(sample.chapter, labels: Fixtures.labels, styleSheet: "p{}").html

        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html><html aria-label=\"Book content\"><head><meta charset=\"utf-8\">"), html)
        XCTAssertTrue(html.contains("<title>Chapter &lt;One&gt; &amp; more</title><style>p{}</style></head><body>"), html)
        XCTAssertTrue(html.contains("<body><h1 id=\"b0\" tabindex=\"-1\" dir=\"auto\">Chapter One</h1><p id=\"b1\" tabindex=\"-1\" dir=\"auto\">First paragraph with a line\nfeed inside"), html)
        XCTAssertTrue(html.contains("an ampersand &amp; a &lt;b&gt;tag&lt;/b&gt;, a CR&#13; here, CRLF&#13;\n there, a NUL\u{FFFD} here. "), html)
        XCTAssertTrue(html.contains("<figure id=\"b3\" tabindex=\"-1\"><figcaption dir=\"auto\">A picture of a boat.</figcaption></figure><p id=\"b4\""), html)
        XCTAssertTrue(html.contains("</p><h2 id=\"b6\" tabindex=\"-1\" dir=\"auto\">Section Two</h2><p id=\"b7\" tabindex=\"-1\" dir=\"auto\">Body after the heading.</p>"), html)
        XCTAssertTrue(html.hasSuffix("Second sentence here.</p></body></html>"), html)
        XCTAssertFalse(html.contains("> <"), "white space between tags would shift the map")
        XCTAssertFalse(html.contains(">\n<"), "white space between tags would shift the map")
        // The page's own script could never run, and the writer writes none.
        XCTAssertFalse(html.contains("<script"))
    }

    /// A page that begins inside a block is a labelled break inside it, at
    /// its offset; one that begins at a block's first character stands
    /// before the block. Each holds its number for the eye, hidden from
    /// assistive technology.
    func testPageBreaksInsideAndBetweenBlocks() {
        let sample = Fixtures.sample()
        let html = FormattedChapterWriter.write(sample.chapter, labels: Fixtures.labels, styleSheet: "").html
        let inside = "<span id=\"pg0\" role=\"doc-pagebreak\" aria-roledescription=\"page break\" aria-label=\"Page 12\">"
            + "<span aria-hidden=\"true\">12</span></span>"
        let between = "<span id=\"pg1\" role=\"doc-pagebreak\" aria-roledescription=\"page break\" aria-label=\"Page xiii\">"
            + "<span aria-hidden=\"true\">xiii</span></span>"

        XCTAssertTrue(html.contains("A page break stands before \(inside)THIS word and goes on.</p>"), html)
        XCTAssertTrue(html.contains("</p>\(between)<p id=\"b8\" tabindex=\"-1\" dir=\"auto\">Last paragraph. "), html)
    }

    /// Pages at the text's very start and end, two at one place, and one in
    /// the blank lines between two blocks all stand between blocks, in order.
    func testPageBreaksAtTheEdgesAndInBlankLines() {
        var chapter = Chapter(title: "Pages", text: "One.\n\nTwo.")
        chapter.pages = [
            PageBreak(label: "a", characterOffset: 0),
            PageBreak(label: "b", characterOffset: 5),
            PageBreak(label: "c", characterOffset: 6),
            PageBreak(label: "d", characterOffset: 6),
            PageBreak(label: "e", characterOffset: 10),
        ]
        let written = FormattedChapterWriter.write(chapter, labels: Fixtures.labels, styleSheet: "")
        assertInvariant(written, of: chapter.text, "pages")
        let order = written.html.components(separatedBy: "id=\"").dropFirst().compactMap { $0.components(separatedBy: "\"").first }
        XCTAssertEqual(order, ["pg0", "b0", "pg1", "pg2", "pg3", "b1", "pg4"])
    }

    /// A label and a title that spell markup are escaped where they stand.
    func testAPageLabelThatSpellsMarkupIsEscaped() {
        var chapter = Chapter(title: "</title><script>", text: "Words here.")
        chapter.pages = [PageBreak(label: "\"<1>&", characterOffset: 6)]
        let html = FormattedChapterWriter.write(chapter, labels: Fixtures.labels, styleSheet: "").html
        XCTAssertTrue(html.contains("<title>&lt;/title&gt;&lt;script&gt;</title>"), html)
        XCTAssertTrue(html.contains("aria-label=\"Page &quot;&lt;1&gt;&amp;\"><span aria-hidden=\"true\">\"&lt;1&gt;&amp;</span></span>here."), html)
    }

    /// Three line feeds part two blocks as two do; a block of white space
    /// and marks that show nothing alone is left out; and an empty chapter
    /// has no blocks and a body with nothing in it.
    func testBlankLinesAndEmptyChapters() {
        let text = "\n\nOne.\n\n\nTwo.\n\n \t\n\nThree.\n\n"
        let written = FormattedChapterWriter.write(Chapter(text: text), labels: Fixtures.labels, styleSheet: "")
        assertInvariant(written, of: text, "blank lines")
        XCTAssertEqual(written.blocks.map(\.range), [2..<6, 9..<13, 19..<25])

        // Windows line ends, and a line holding only a space, are blank lines too;
        // a single line feed with spaces after it is not.
        let windows = "One.\r\n\r\nTwo.\n \nThree.\n  Four."
        let parted = FormattedChapterWriter.write(Chapter(text: windows), labels: Fixtures.labels, styleSheet: "")
        assertInvariant(parted, of: windows, "Windows line ends")
        XCTAssertEqual(parted.blocks.map(\.range), [0..<5, 8..<12, 15..<29])

        // A block of marks that show nothing is left out too: em spaces and a
        // right-to-left mark, a spacer line of a Hebrew or Arabic book. (The
        // writer knew only some spaces, and wrote a block VoiceOver read as
        // empty.)
        let spacer = "One.\n\n\u{2003}\u{200F}\u{2003}\n\nTwo."
        let spaced = FormattedChapterWriter.write(Chapter(text: spacer), labels: Fixtures.labels, styleSheet: "")
        assertInvariant(spaced, of: spacer, "a spacer line")
        XCTAssertEqual(spaced.blocks.map(\.range), [0..<4, 11..<15])

        for empty in ["", "\n\n\n", " \n\n "] {
            let nothing = FormattedChapterWriter.write(Chapter(text: empty), labels: Fixtures.labels, styleSheet: "")
            XCTAssertEqual(nothing.blocks, [], "\(empty.utf16Length) units")
            XCTAssertTrue(nothing.html.hasSuffix("<body></body></html>"), nothing.html)
            XCTAssertNil(nothing.blockIndex(at: 0))
        }
    }

    /// A heading is a block only where the text at its offset is its own
    /// text on lines of its own: one inside a line, and one whose text
    /// differs, stay in their paragraphs; its level is kept inside 1 to 6.
    func testHeadingsThatDoAndDoNotMatch() {
        let text = "Deep\n\nInside a line Mid goes on.\n\nOther words"
        var chapter = Chapter(text: text)
        chapter.headings = [
            Heading(level: 9, text: "Deep", characterOffset: 0),
            Heading(level: 2, text: "Mid", characterOffset: 20),
            Heading(level: 2, text: "Something else", characterOffset: 34),
            Heading(level: 2, text: "Past the end", characterOffset: 40),
        ]
        let written = FormattedChapterWriter.write(chapter, labels: Fixtures.labels, styleSheet: "")
        assertInvariant(written, of: text, "headings")
        XCTAssertEqual(written.blocks.map(\.kind), [.heading(level: 6), .paragraph, .paragraph])
        XCTAssertTrue(written.html.contains("<h6 id=\"b0\""), written.html)
    }

    // MARK: - The Window and the Map

    /// A window writes only the blocks inside it, at their chapter offsets,
    /// and a range past the text is clamped to it.
    func testAWindowWritesOnlyItsBlocksAtTheirChapterOffsets() {
        let sample = Fixtures.sample()
        let text = sample.chapter.text
        let window = sample.mark("picture").lowerBound..<sample.mark("body").upperBound
        let written = FormattedChapterWriter.write(sample.chapter, range: window, labels: Fixtures.labels, styleSheet: "")
        assertInvariant(written, of: text, "window")
        XCTAssertEqual(written.range, window)
        XCTAssertEqual(written.blocks.first, FormattedBlock(kind: .picture, range: sample.mark("picture")))
        XCTAssertEqual(written.blocks.last, FormattedBlock(kind: .paragraph, range: sample.mark("body")))
        XCTAssertFalse(written.html.contains("Chapter One</h1>"))
        XCTAssertTrue(written.html.contains("id=\"pg0\""))
        XCTAssertFalse(written.html.contains("id=\"pg1\""), "a page outside the window has no break")

        let clamped = FormattedChapterWriter.write(sample.chapter, range: -5..<(text.utf16Length + 100), labels: Fixtures.labels, styleSheet: "")
        XCTAssertEqual(clamped.range, 0..<text.utf16Length)
        let past = FormattedChapterWriter.write(sample.chapter, range: (text.utf16Length + 10)..<(text.utf16Length + 20), labels: Fixtures.labels, styleSheet: "")
        XCTAssertEqual(past.range, text.utf16Length..<text.utf16Length)
        XCTAssertEqual(past.blocks, [])
    }

    /// The script's map is each block's start and length, flat, and
    /// `blockIndex(at:)` finds an offset's block: its own, the one before a
    /// gap, and the first for an offset before them all.
    func testTheMapAndTheBlockOfAnOffset() {
        let written = FormattedChapterWriter.write(Chapter(text: "\n\nOne.\n\nTwo.\n\nThree."), labels: Fixtures.labels, styleSheet: "")
        XCTAssertEqual(written.scriptMap, [2, 4, 8, 4, 14, 6])
        XCTAssertEqual([0, 2, 5, 6, 7, 8, 13, 14, 19, 500].map { written.blockIndex(at: $0) }, [0, 0, 0, 0, 0, 1, 1, 2, 2, 2])
    }

    /// The document's words that are not the book's follow the interface
    /// language: the app's labels are the wording enums' own lines, and
    /// they are in the interface language's tag.
    func testTheAppsLabelsAreTheWordingsOwn() {
        let labels = FormattedChapterWriter.Labels.current
        XCTAssertEqual(labels.contentName, ReaderTextArea.accessibilityLabel)
        XCTAssertEqual(labels.pageBreak, BookContentWording.pageBreak)
        XCTAssertEqual(labels.pageName("12"), ReaderPageWording.arrived(at: "12"))
        XCTAssertEqual(labels.previousPart, BookContentWording.previousPart)
        XCTAssertEqual(labels.nextPart, BookContentWording.nextPart)
        XCTAssertEqual(BookContentWording.previousPart, "Previous part")
        XCTAssertEqual(BookContentWording.nextPart, "Next part")
        XCTAssertEqual(labels.language, InterfaceLanguage.current.language)
        InterfaceLanguage.$scopedLanguage.withValue("es") {
            XCTAssertEqual(FormattedChapterWriter.Labels.current.language, "es")
        }
    }

    // MARK: - Previous Part and Next Part

    /// A window that does not begin its chapter starts with a Previous part
    /// button, and one that does not end it ends with a Next part button:
    /// plain buttons outside every block, so the map is as before. A chapter
    /// written whole has neither. The buttons' words are the app's: they
    /// are escaped, and declare the interface language when the book names
    /// its own.
    func testAWindowHasThePartButtonsItsEdgesNeed() {
        let sample = Fixtures.sample()
        let text = sample.chapter.text
        let length = text.utf16Length
        let middle = sample.mark("picture").lowerBound..<sample.mark("body").upperBound
        let previous = "<button id=\"tm-previous-part\" type=\"button\">Previous part</button>"
        let next = "<button id=\"tm-next-part\" type=\"button\">Next part</button>"
        XCTAssertEqual(FormattedTextScript.previousPartID, "tm-previous-part")
        XCTAssertEqual(FormattedTextScript.nextPartID, "tm-next-part")
        func write(_ range: Range<Int>?, language: String? = nil, labels: FormattedChapterWriter.Labels = Fixtures.labels) -> FormattedChapter {
            FormattedChapterWriter.write(sample.chapter, range: range, language: language, labels: labels, styleSheet: "")
        }

        let whole = write(nil).html
        XCTAssertFalse(whole.contains("<button"), "a chapter written whole has a part button")

        let both = write(middle)
        assertInvariant(both, of: text, "a middle window")
        XCTAssertTrue(both.html.contains("</head><body>" + previous + "<figure id=\"b0\""), both.html)
        XCTAssertTrue(both.html.hasSuffix(next + "</body></html>"), both.html)
        XCTAssertEqual(both.blocks.first, FormattedBlock(kind: .picture, range: sample.mark("picture")), "a button became a block")
        XCTAssertEqual(both.blocks.last, FormattedBlock(kind: .paragraph, range: sample.mark("body")), "a button became a block")

        let first = write(0..<middle.upperBound).html
        XCTAssertFalse(first.contains(previous), "the chapter's first window has Previous part")
        XCTAssertTrue(first.hasSuffix(next + "</body></html>"))

        let last = write(middle.lowerBound..<length).html
        XCTAssertTrue(last.contains("<body>" + previous))
        XCTAssertFalse(last.contains(next), "the chapter's last window has Next part")

        // The app's words, in the interface language, beside the book's.
        let named = write(middle, language: "fr").html
        XCTAssertTrue(named.contains("<button id=\"tm-previous-part\" type=\"button\" lang=\"en\">Previous part</button>"), named)
        XCTAssertTrue(named.contains("<button id=\"tm-next-part\" type=\"button\" lang=\"en\">Next part</button>"), named)

        // Words that spell markup are escaped.
        var labels = Fixtures.labels
        labels.previousPart = "<Before> & more"
        let escaped = write(middle, labels: labels)
        XCTAssertTrue(escaped.html.contains("type=\"button\">&lt;Before&gt; &amp; more</button>"), escaped.html)
        assertInvariant(escaped, of: text, "a window whose button spells markup")
    }

    /// One page at a time (FR95), the buttons are named for pages, and stand
    /// at the chapter's own ends too while another chapter lies beyond. With
    /// the breaks the follow policy gives a page, its own stands before its
    /// first word, in the middle of a paragraph as well, and the next page's
    /// is not on it; at the chapter's end, one with nothing after it still is.
    /// A part of a long chapter is written with every break of the chapter
    /// from its start to its end, as it always was.
    func testAPageHasItsOwnBreakAndButtonsThatGoOnIntoOtherChapters() {
        var chapter = Chapter(title: "Pages", text: "One two.\n\nThree four.")
        chapter.pages = [
            PageBreak(label: "1", characterOffset: 0),
            PageBreak(label: "2", characterOffset: 4),
            PageBreak(label: "3", characterOffset: 10),
            PageBreak(label: "4", characterOffset: 21),
        ]
        var labels = Fixtures.labels
        labels.previousPart = "Previous page"
        labels.nextPart = "Next page"
        labels.goesOnBefore = true
        let pages = BookPages(breaks: chapter.pages)
        /// The breaks a window writes, and which buttons it has.
        func write(_ window: Range<Int>, asPage: Bool = true) -> (breaks: [String], previous: Bool, next: Bool) {
            var chapter = chapter
            if asPage {
                chapter.pages = FormattedTextFollowPolicy.breaks(
                    of: pages, inChapter: 0, writtenIn: window, ofLength: chapter.text.utf16Length
                )
            }
            let written = FormattedChapterWriter.write(chapter, range: window, labels: labels, styleSheet: "")
            assertInvariant(written, of: chapter.text, "page \(window)")
            return (
                (0..<4).map { "pg\($0)" }.filter { written.html.contains("id=\"\($0)\"") },
                written.html.contains(">Previous page</button>"),
                written.html.contains(">Next page</button>")
            )
        }
        let first = write(0..<4)
        XCTAssertEqual(first.breaks, ["pg0"], "the next page's break is on this page")
        XCTAssertTrue(first.previous, "nothing goes to the chapter before")
        XCTAssertTrue(first.next)
        XCTAssertEqual(write(4..<10).breaks, ["pg1"])
        XCTAssertEqual(write(4..<10, asPage: false).breaks, ["pg1", "pg2"], "a part of a chapter lost the break at its end")
        XCTAssertEqual(
            FormattedTextFollowPolicy.breaks(of: pages, inChapter: 1, writtenIn: 0..<21, ofLength: 21), [],
            "another chapter's pages are on this one's"
        )
        let last = write(10..<21)
        XCTAssertEqual(last.breaks, ["pg2", "pg3"])
        XCTAssertTrue(last.previous)
        XCTAssertFalse(last.next, "a book's last page has Next page")
        labels.goesOnAfter = true
        XCTAssertTrue(write(10..<21).next, "nothing goes to the chapter after")
    }

    // MARK: - Language

    /// A book that names its language has it on every paragraph and
    /// heading, so VoiceOver reads them in that language's voice, and the
    /// interface language on its page breaks, the app's words, between
    /// blocks and inside them. A picture's words, which may be the
    /// computer's, the document element, and the title claim none. (Phase 0
    /// declared no language anywhere, so VoiceOver read a French book in
    /// the voice of whatever language VoiceOver itself speaks.)
    func testABookThatNamesItsLanguageDeclaresItOnItsOwnWords() {
        let sample = Fixtures.sample()
        let written = FormattedChapterWriter.write(sample.chapter, language: "fr-CA", labels: Fixtures.labels, styleSheet: "")
        let html = written.html
        assertInvariant(written, of: sample.chapter.text, "with a language")

        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html><html aria-label=\"Book content\"><head>"), html)
        XCTAssertTrue(html.contains("<title>Chapter &lt;One&gt; &amp; more</title><style></style></head><body><h1 id=\"b0\" tabindex=\"-1\" lang=\"fr-CA\" dir=\"auto\">Chapter One</h1><p id=\"b1\" tabindex=\"-1\" lang=\"fr-CA\" dir=\"auto\">First"), html)
        XCTAssertTrue(html.contains("<h2 id=\"b6\" tabindex=\"-1\" lang=\"fr-CA\" dir=\"auto\">Section Two</h2>"), html)
        XCTAssertTrue(html.contains("<figure id=\"b3\" tabindex=\"-1\"><figcaption dir=\"auto\">A picture of a boat.</figcaption></figure>"), html)
        XCTAssertTrue(html.contains("A page break stands before <span id=\"pg0\" lang=\"en\" role=\"doc-pagebreak\""), html)
        XCTAssertTrue(html.contains("</p><span id=\"pg1\" lang=\"en\" role=\"doc-pagebreak\""), html)
        let paragraphs = html.components(separatedBy: "<p ").count - 1
        let headings = html.components(separatedBy: "<h1 ").count + html.components(separatedBy: "<h2 ").count - 2
        XCTAssertEqual(html.components(separatedBy: " lang=\"fr-CA\"").count - 1, paragraphs + headings)
        XCTAssertEqual(html.components(separatedBy: " lang=\"en\"").count - 1, sample.chapter.pages.count)

        // A book that names none: nothing claims a language, as before.
        let unnamed = FormattedChapterWriter.write(sample.chapter, labels: Fixtures.labels, styleSheet: "").html
        XCTAssertFalse(unnamed.contains("lang="), unnamed)
    }
}
