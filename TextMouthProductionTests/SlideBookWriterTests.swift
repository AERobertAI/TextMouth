import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// What a listener hears of a slide deck (FMT33, FMT36): the book
/// `SlideBookWriter` makes of the slide model, whichever reader filled it.
/// The HTML is compared whole, since it is the contract with the converter
/// every own reader's HTML goes through, and then the Markdown and the
/// parsed book are asked for what a listener meets: headings, pages, and
/// words.
final class SlideBookWriterTests: XCTestCase {

    // MARK: - Helpers

    /// What is between `<body>` and `</body>` in `html`.
    private func body(of html: String) throws -> String {
        let start = try XCTUnwrap(html.range(of: "<body>\n"))
        let end = try XCTUnwrap(html.range(of: "</body>"))
        return String(html[start.upperBound..<end.lowerBound])
    }

    /// The span that begins the page labelled `label`.
    private func page(_ label: Int) -> String {
        "<span role=\"doc-pagebreak\" aria-label=\"\(label)\"></span>"
    }

    /// A deck of three slides: a hidden first slide, a titled second with a
    /// list, a table, a picture, and notes, and an untitled third.
    private var deck: SlideDeck {
        SlideDeck(title: "Harbour Pilot Briefing", author: "A. Sample", slides: [
            Slide(number: 1, isHidden: true, title: "Old Schedule", blocks: [slideParagraph("Never read")]),
            Slide(
                number: 2,
                title: "Tide\u{0B}Windows",
                blocks: [
                    slideParagraph("High water at 06:40", list: .bulleted),
                    slideParagraph("Slack lasts twenty minutes", level: 1, list: .bulleted),
                    slideParagraph("Low water at 12:55", list: .bulleted),
                    slideParagraph("  Check the gauge\n before leaving.  "),
                    slideParagraph(" \n "),
                    .table(rows: [["Berth", "Depth", "Crane"], ["Twelve", "8 metres", ""], ["", " ", ""]]),
                    .picture(description: "Chart of the channel"),
                    .picture(description: "  "),
                ],
                notes: [slideParagraph("Remind the crew that the gauge reads in metres.")]
            ),
            Slide(number: 3, blocks: [
                slideParagraph("Radio channel", list: .numbered), slideParagraph("Pilot ladder side", list: .numbered),
            ]),
        ])
    }

    // MARK: - The HTML

    /// The whole document of the deck: each shown slide a heading and a page
    /// labelled with its number in the deck, its text in order, a table a row
    /// at a time, a picture by its description, the notes after their line.
    func testADeckIsWrittenSlideBySlide() throws {
        let html = SlideBookWriter.html(of: deck, includesPages: true)
        XCTAssertTrue(html.contains("<title>Harbour Pilot Briefing</title>"))
        XCTAssertTrue(html.contains("<meta name=\"author\" content=\"A. Sample\">"))
        XCTAssertEqual(
            try body(of: html),
            // The first shown slide is the deck's second: its page is 2.
            [page(2) + "<h1>Slide 2: Tide Windows</h1>\n",
                "<ul>\n<li>High water at 06:40<ul>\n<li>Slack lasts twenty minutes</li>\n</ul>\n</li>\n",
                "<li>Low water at 12:55</li>\n</ul>\n",
                "<p>Check the gauge before leaving.</p>\n",
                "<p>Berth, Depth, Crane</p>\n<p>Twelve, 8 metres</p>\n",
                "<p>Chart of the channel</p>\n",
                "<p>Speaker notes:</p>\n<p>Remind the crew that the gauge reads in metres.</p>\n",
                "<h1>" + page(3) + "Slide 3</h1>\n",
                "<ol>\n<li>Radio channel</li>\n<li>Pilot ladder side</li>\n</ol>\n",
            ].joined()
        )
    }

    /// Without pages the same words are written, and no page.
    func testWithoutPagesNoPageIsWritten() throws {
        let html = SlideBookWriter.html(of: deck, includesPages: false)
        XCTAssertFalse(html.contains("doc-pagebreak"))
        XCTAssertTrue(html.contains("<h1>Slide 2: Tide Windows</h1>\n"))
        XCTAssertTrue(html.contains("<h1>Slide 3</h1>\n"))
    }

    /// A hidden slide gives no heading, no page, and none of its words.
    func testAHiddenSlideIsLeftOut() throws {
        let html = SlideBookWriter.html(of: deck, includesPages: true)
        XCTAssertFalse(html.contains("Old Schedule"))
        XCTAssertFalse(html.contains("Never read"))
        XCTAssertFalse(html.contains(page(1)))
    }

    /// A deck with no slide to read, an empty one or one whose slides are
    /// all hidden, writes an empty body, which the import refuses as a book
    /// with no text.
    func testADeckWithNoShownSlideHasAnEmptyBody() throws {
        XCTAssertEqual(try body(of: SlideBookWriter.html(of: SlideDeck(), includesPages: true)), "")
        let hidden = SlideDeck(slides: [Slide(number: 1, isHidden: true, title: "Hidden")])
        XCTAssertEqual(try body(of: SlideBookWriter.html(of: hidden, includesPages: true)), "")
    }

    /// Every word is escaped: a title or a cell that holds markup is read as
    /// its characters, and can open no element.
    func testWordsThatLookLikeMarkupAreEscaped() throws {
        let deck = SlideDeck(title: "A <b> & B", slides: [
            Slide(number: 1, title: "Fish & <Chips>", blocks: [
                slideParagraph("<script>alert(1)</script>"),
                .table(rows: [["a<b", "c&d"]]),
                .picture(description: "\"quoted\" <img>"),
            ]),
        ])
        let html = SlideBookWriter.html(of: deck, includesPages: true)
        XCTAssertTrue(html.contains("<title>A &lt;b&gt; &amp; B</title>"))
        XCTAssertEqual(
            try body(of: html),
            [page(1) + "<h1>Slide 1: Fish &amp; &lt;Chips&gt;</h1>\n",
                "<p>&lt;script&gt;alert(1)&lt;/script&gt;</p>\n",
                "<p>a&lt;b, c&amp;d</p>\n",
                "<p>\"quoted\" &lt;img&gt;</p>\n",
            ].joined()
        )
    }

    /// The note Office adds to alternative text it wrote by itself is not
    /// read after every picture; the description before it is.
    func testOfficesOwnNoteOnADescriptionIsLeftOut() throws {
        let deck = SlideDeck(slides: [
            Slide(number: 1, title: "Pictures", blocks: [
                .picture(description: "A tug beside a quay\n\nDescription automatically generated"),
                .picture(description: "Chart, bar chart Description automatically generated with medium confidence"),
                .picture(description: "description automatically generated"),
                .picture(description: "A description its author wrote"),
            ]),
        ])
        XCTAssertEqual(
            try body(of: SlideBookWriter.html(of: deck, includesPages: false)),
            "<h1>Slide 1: Pictures</h1>\n<p>A tug beside a quay</p>\n<p>Chart, bar chart</p>\n<p>A description its author wrote</p>\n"
        )
        XCTAssertEqual(SlideBookWriter.withoutMachineNote("Generated by hand"), "Generated by hand")
    }

    /// The note Microsoft 365 has added since 2024 to alternative text it
    /// wrote by itself is left out as the older one is, and whichever note
    /// comes first ends the description.
    func testOfficesNewerNoteOnADescriptionIsLeftOut() {
        XCTAssertEqual(
            SlideBookWriter.withoutMachineNote("A crane over a quay AI-generated content may be incorrect."),
            "A crane over a quay"
        )
        XCTAssertEqual(SlideBookWriter.withoutMachineNote("ai-generated content may be incorrect."), "")
        XCTAssertEqual(
            SlideBookWriter.withoutMachineNote(
                "A tug AI-generated content may be incorrect. Description automatically generated"
            ),
            "A tug"
        )
        XCTAssertEqual(SlideBookWriter.withoutMachineNote("A talk on AI-generated content"), "A talk on AI-generated content")
    }

    /// A cell's paragraphs are joined a space apart, in place, and nothing
    /// is added where no cell is open. Both readers join theirs here.
    func testACellsParagraphsAreJoinedInPlace() {
        var cell: String? = ""
        SlideBookWriter.add("Two", toCell: &cell)
        XCTAssertEqual(cell, "Two")
        SlideBookWriter.add("lines", toCell: &cell)
        XCTAssertEqual(cell, "Two lines")
        var none: String?
        SlideBookWriter.add("Loose", toCell: &none)
        XCTAssertNil(none)
        // 200,000 paragraphs took 1.6 seconds as a new string each, and take
        // a thirtieth of a second in place; the limit only catches a return
        // to minutes.
        let joined = finishing(within: 20, "200,000 paragraphs of one cell") { () -> Int in
            var long: String? = ""
            for _ in 0..<200_000 { SlideBookWriter.add("x", toCell: &long) }
            return long?.utf8.count ?? 0
        }
        XCTAssertEqual(try? joined?.get(), 399_999)
    }

    /// A slide with notes and no text of its own still reads its notes
    /// after their line, and a slide whose notes hold no words has no line.
    func testTheNotesLineIsWrittenOnlyBeforeNotesWithWords() throws {
        let deck = SlideDeck(slides: [
            Slide(number: 1, title: "One", notes: [slideParagraph("Say hello.")]),
            Slide(number: 2, title: "Two", notes: [slideParagraph("   "), .picture(description: "")]),
        ])
        XCTAssertEqual(
            try body(of: SlideBookWriter.html(of: deck, includesPages: false)),
            "<h1>Slide 1: One</h1>\n<p>Speaker notes:</p>\n<p>Say hello.</p>\n<h1>Slide 2: Two</h1>\n"
        )
    }

    /// A deck with more slides than a book may have pages is written without
    /// pages, every slide still a heading.
    func testADeckWithMoreSlidesThanPagesIsWrittenWithoutPages() {
        let count = TextutilPageBreaks.maximumPages + 1
        let deck = SlideDeck(slides: (1...count).map { Slide(number: $0) })
        let html = SlideBookWriter.html(of: deck, includesPages: true)
        XCTAssertFalse(html.contains("doc-pagebreak"))
        XCTAssertTrue(html.contains("<h1>Slide \(count)</h1>"))
    }

    // MARK: - The Book

    /// The Markdown the converter makes of the deck: a heading for each
    /// shown slide, a page marker labelled with the slide's number, and the
    /// list items as list items.
    func testTheMarkdownHoldsHeadingsPagesAndLists() throws {
        let markdown = try HTMLToMarkdownConverter.convert(SlideBookWriter.html(of: deck, includesPages: true))
        XCTAssertTrue(markdown.contains("# Slide 2\\: Tide Windows") || markdown.contains("# Slide 2: Tide Windows"), markdown)
        XCTAssertTrue(markdown.contains("# Slide 3"), markdown)
        XCTAssertTrue(markdown.contains(MarkdownPageMarker.prefix + "2"), markdown)
        XCTAssertTrue(markdown.contains(MarkdownPageMarker.prefix + "3"), markdown)
        XCTAssertFalse(markdown.contains(MarkdownPageMarker.prefix + "1"), markdown)
        // The converter writes punctuation as Markdown literals (a backslash
        // before a colon or a comma), which no listener hears.
        let words = markdown.replacingOccurrences(of: "\\", with: "")
        XCTAssertTrue(words.contains("- High water at 06:40"), markdown)
        XCTAssertTrue(words.contains("Berth, Depth, Crane"), markdown)
        XCTAssertTrue(words.contains("Speaker notes:"), markdown)
    }

    /// The book the parser makes of that Markdown: one chapter heading for
    /// each shown slide, in order, and every word a listener should hear.
    func testTheBookHasAHeadingForEachShownSlide() throws {
        let markdown = try HTMLToMarkdownConverter.convert(SlideBookWriter.html(of: deck, includesPages: true))
        let content = try MarkdownDocParser.parse(markdown: markdown, title: "Deck")
        XCTAssertEqual(headingLines(of: content), ["1: Slide 2: Tide Windows", "1: Slide 3"])
        let text = allText(of: content)
        for words in [
            "High water at 06:40", "Slack lasts twenty minutes", "Check the gauge before leaving.",
            "Twelve, 8 metres", "Chart of the channel", "Speaker notes:", "Remind the crew", "Pilot ladder side",
        ] {
            XCTAssertTrue(text.contains(words), "the book lacks “\(words)”")
        }
        XCTAssertFalse(text.contains("Never read"))
    }

    // MARK: - The Heading's Number

    /// A titled slide says its number before its title, and one without a
    /// title is "Slide N" (FR63).
    func testAHeadingSaysTheSlidesNumber() {
        XCTAssertEqual(SlideWording.heading(number: 4, title: "Tide Windows"), "Slide 4: Tide Windows")
        XCTAssertEqual(SlideWording.heading(number: 4, title: ""), "Slide 4")
        XCTAssertEqual(SlideWording.heading(number: 0, title: "Welcome"), "Slide 0: Welcome")
    }

    /// A title that already begins with its slide's number is not given it again.
    func testATitleThatBeginsWithItsNumberIsNotNumberedTwice() {
        for title in ["Slide 4", "SLIDE 4: Moorings", "Slide 4 - Moorings", "4", "4. Moorings", "4) Moorings", "4: Moorings", "4 – Moorings", "4、係留"] {
            XCTAssertEqual(SlideWording.heading(number: 4, title: title), title)
        }
    }

    /// A title that only starts with the same figure, or names another
    /// slide, is a title like any other.
    func testATitleThatOnlyStartsWithTheFigureIsNumbered() {
        for title in ["4 Ways to Moor", "4:30 Briefing", "4.5 Metres of Water", "40. Moorings", "Slide 40", "5. Moorings", "Slide 5"] {
            XCTAssertEqual(SlideWording.heading(number: 4, title: title), "Slide 4: " + title)
        }
    }

    /// A book imported before FR63 has the bare titles. When its text is
    /// read again the places and the skipped heading follow their words.
    func testPlacesFollowTheirWordsWhenHeadingsGainTheirNumbers() throws {
        let newMarkdown = try HTMLToMarkdownConverter.convert(SlideBookWriter.html(of: deck, includesPages: true))
        let oldMarkdown = try HTMLToMarkdownConverter.convert(
            SlideBookWriter.html(of: deck, includesPages: true).replacingOccurrences(of: "Slide 2: ", with: "")
        )
        let old = try MarkdownDocParser.parse(markdown: oldMarkdown, title: "Deck")
        let new = try MarkdownDocParser.parse(markdown: newMarkdown, title: "Deck")
        let oldTexts = old.chapters.map(\.text)
        let newTexts = new.chapters.map(\.text)
        /// Where `phrase` begins in one of `texts`.
        func place(of phrase: String, in texts: [String]) throws -> TextPlace {
            let chapter = try XCTUnwrap(texts.firstIndex { $0.contains(phrase) }, phrase)
            return try Phrase.place(of: phrase, inChapter: chapter, of: texts)
        }
        let reading = try place(of: "Slack lasts", in: oldTexts)
        let marked = try place(of: "Radio channel", in: oldTexts)
        let heading = try XCTUnwrap(old.allHeadings.first { $0.text == "Tide Windows" })
        let places = PlaceRelocator.Places(
            position: ReadingPosition(
                chapterIndex: reading.chapter, characterOffset: reading.offset,
                anchor: try SavedPlace.anchor(at: reading, in: oldTexts)
            ),
            bookmarks: [Bookmark(
                number: 1, chapterIndex: marked.chapter, characterOffset: marked.offset,
                anchor: try SavedPlace.anchor(at: marked, in: oldTexts)
            )],
            skippedHeadings: [try SavedPlace.skip(of: heading, in: oldTexts)]
        )
        let moved = PlaceRelocator.relocate(places, from: { old }, to: new).places
        let position = try XCTUnwrap(moved.position)
        XCTAssertEqual(TextPlace(chapter: position.chapterIndex, offset: position.characterOffset), try place(of: "Slack lasts", in: newTexts))
        let bookmark = try XCTUnwrap(moved.bookmarks.first)
        XCTAssertEqual(TextPlace(chapter: bookmark.chapterIndex, offset: bookmark.characterOffset), try place(of: "Radio channel", in: newTexts))
        XCTAssertEqual(moved.skippedHeadings.map(\.label), ["Slide 2: Tide Windows"])
        XCTAssertEqual(moved.waitingSkippedHeadings, [])
    }

    // MARK: - Names

    /// The titles PowerPoint writes by itself name no deck, so a deck that
    /// has only one of them is listed by its file's name.
    func testPowerPointsOwnTitlesNameNoDeck() {
        XCTAssertEqual(SlideBookReader.names(title: "PowerPoint Presentation", author: " Ada  Quill ").title, "")
        XCTAssertEqual(SlideBookReader.names(title: "PowerPoint Presentation", author: " Ada  Quill ").author, "Ada Quill")
        XCTAssertEqual(SlideBookReader.names(title: "Slide 1", author: "").title, "")
        XCTAssertEqual(SlideBookReader.names(title: " Tide\nTables ", author: "").title, "Tide Tables")
        XCTAssertEqual(SlideBookReader.names(title: "Slide rules", author: "").title, "Slide rules")
    }
}
