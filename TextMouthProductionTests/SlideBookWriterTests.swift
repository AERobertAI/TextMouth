import XCTest
@testable import TextMouth
@testable import TextMouthBase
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
                "<p><img alt=\"Chart of the channel\"></p>\n",
                "<p>Speaker notes:</p>\n<p>Remind the crew that the gauge reads in metres.</p>\n",
                "<h1>" + page(3) + "Slide 3</h1>\n",
                "<ol>\n<li>Radio channel</li>\n<li>Pilot ladder side</li>\n</ol>\n",
            ].joined()
        )
    }

    /// A reader's own numbers reach the book: a list that starts past 1,
    /// counts on around a nested one, and begins again after another, with
    /// the numbers shown and never part of the words (FU17).
    func testAReadersNumbersAreTheBooksNumbers() throws {
        let numbered = SlideDeck(slides: [Slide(number: 1, blocks: [
            slideParagraph("Five", list: .numbered, number: 5),
            slideParagraph("Under", level: 1, list: .numbered, number: 1),
            slideParagraph("Six", list: .numbered, number: 6),
            // Another text box counts anew, and so does the one after it.
            slideParagraph("One", list: .numbered, number: 1),
            slideParagraph("Two", list: .numbered, number: 2),
            slideParagraph("Nine", list: .numbered, number: 9),
        ])])
        let html = SlideBookWriter.html(of: numbered, includesPages: false)
        XCTAssertEqual(
            try body(of: html),
            "<h1>Slide 1</h1>\n<ol start=\"5\">\n<li>Five<ol>\n<li>Under</li>\n</ol>\n</li>\n<li>Six</li>\n</ol>\n"
                + "<ol>\n<li>One</li>\n<li>Two</li>\n</ol>\n"
                + "<ol start=\"9\">\n<li>Nine</li>\n</ol>\n"
        )
        let markdown = try HTMLToMarkdownConverter.convert(html)
        for marker in ["5. Five", "6. Six", "1) One", "2) Two", "9. Nine"] {
            XCTAssertTrue(markdown.contains(marker), "\(marker) in \(markdown)")
        }
        // The formatted view shows each list's own start, and no number is a word.
        let words = try MarkdownDocParser.parse(markdown: markdown, title: "Deck").chapters.map(\.text).joined(separator: " ")
        for word in ["Five", "Under", "Six", "One", "Two", "Nine"] { XCTAssertTrue(words.contains(word), words) }
        XCTAssertFalse(words.contains("5.") || words.contains("1)") || words.contains("9."), words)
    }

    /// A list within an item sounds the same wherever its numbers start.
    func testAListThatStartsPastOneIsReadAsAnyOther() throws {
        /// The words of a slide whose inner list starts at `start`.
        func words(startingAt start: Int) throws -> [String] {
            let blocks = [
                slideParagraph("Before sailing"), slideParagraph("Check", list: .numbered, number: 1),
                slideParagraph("the ladder", level: 1, list: .numbered, number: start),
                slideParagraph("the lamp", level: 1, list: .numbered, number: start + 1), slideParagraph("Cast off", list: .numbered, number: 2),
            ]
            let html = SlideBookWriter.html(of: SlideDeck(slides: [Slide(number: 1, blocks: blocks)]), includesPages: false)
            return try MarkdownDocParser.parse(markdown: HTMLToMarkdownConverter.convert(html), title: "Deck").chapters.map(\.text)
        }
        XCTAssertEqual(try words(startingAt: 5), try words(startingAt: 1))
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
                "<p><img alt=\"&quot;quoted&quot; &lt;img&gt;\"></p>\n",
            ].joined()
        )
    }

    /// The Pictures setting applies to a slide's picture (B257).
    func testThePicturesSettingAppliesToADescription() throws {
        let deck = SlideDeck(slides: [
            Slide(number: 1, title: "Quay", blocks: [.picture(description: "A crane")]),
        ])
        try assertPicturesSettingApplies(to: SlideBookWriter.html(of: deck, includesPages: false), words: "A crane")
    }

    /// A picture without a description is written with its file and no
    /// alternative text, so the book says once that it is there; one that three
    /// slides show is an ornament (FR62).
    func testAPictureWithoutADescriptionSaysSoButNotALogo() throws {
        let logo = SlideBlock.undescribedPicture(in: "ppt/media/logo.png")
        let deck = SlideDeck(slides: [
            Slide(number: 1, title: "Quay", blocks: [logo, .undescribedPicture(in: "ppt/media/quay.png")]),
            Slide(number: 2, title: "Mole", blocks: [logo, .undescribedPicture(in: ""), .undescribedPicture(in: "")]),
            Slide(number: 3, title: "Pier", blocks: [slideParagraph("The end."), logo]),
        ])
        let html = SlideBookWriter.html(of: deck, includesPages: true)
        XCTAssertTrue(html.contains("<p><img src=\"ppt/media/quay.png\"></p>"), html)
        let noted = PictureMarkdown.notingUndescribed(try HTMLToMarkdownConverter.convert(html)) { "\($0) undescribed." }.markdown
        let chapter = try MarkdownDocParser.parseChapter(markdown: noted, title: "", includeNavigationHeadings: true)
        XCTAssertEqual(
            chapter.text.components(separatedBy: "\n").filter { !$0.isEmpty },
            ["Slide 1: Quay", "1 undescribed.", "Slide 2: Mole", "2 undescribed.", "Slide 3: Pier", "The end."]
        )
    }

    /// The note Office adds to alternative text it wrote by itself is not
    /// read after every picture; the description before it is. The name of the
    /// picture's file, which Office wrote before, is no description.
    func testOfficesOwnNoteOnADescriptionIsLeftOut() throws {
        let deck = SlideDeck(slides: [
            Slide(number: 1, title: "Pictures", blocks: [
                .picture(description: "A tug beside a quay\n\nDescription automatically generated"),
                .picture(description: "Chart, bar chart Description automatically generated with medium confidence"),
                .picture(description: "description automatically generated"),
                .picture(description: "quay-2009.jpg"),
                .picture(description: "A description its author wrote"),
            ]),
        ])
        XCTAssertEqual(
            try body(of: SlideBookWriter.html(of: deck, includesPages: false)),
            "<h1>Slide 1: Pictures</h1>\n" + ["A tug beside a quay", "Chart, bar chart", "A description its author wrote"]
                .map { "<p><img alt=\"\($0)\"></p>\n" }.joined()
        )
        XCTAssertEqual(SlideBookWriter.withoutMachineNote("Generated by hand"), "Generated by hand")
    }

    /// Office's language may differ from the book's and the listener's.
    /// A phrase inside an author's sentence must not cut the words short.
    func testOfficeNotesInOtherLanguagesEndOnlyTheirOwnDescriptions() throws {
        let notes = [
            "Automatisch generierte Beschreibung", "Descripción generada automáticamente con confianza media",
            "Mô tả được tạo tự động", "自動的に生成された説明", "描述自動生成", "تم إنشاء الوصف تلقائيا",
            "Opis wygenerowany automatycznie", "Descrição gerada automaticamente", "설명이 자동으로 생성됨",
        ]
        for note in notes {
            XCTAssertEqual(PictureMarkdown.words(description: "Tug\n\n" + note + "."), "Tug", note)
            XCTAssertEqual(PictureMarkdown.words(description: note, title: "Harbor"), "Harbor", note)
            for authored in ["Sign: \(note) in small print", "Test" + note] {
                XCTAssertEqual(PictureMarkdown.words(description: authored), authored)
            }
        }
        XCTAssertEqual(PictureMarkdown.words(description: "港。自动生成的描述。"), "港。")
        let deck = SlideDeck(slides: [
            Slide(number: 1, title: "Port", blocks: [.picture(description: "Un quai Description générée automatiquement")]),
        ])
        XCTAssertEqual(try body(of: SlideBookWriter.html(of: deck, includesPages: false)),
                       "<h1>Slide 1: Port</h1>\n<p><img alt=\"Un quai\"></p>\n")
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
        XCTAssertEqual(SlideWording.heading(number: 4, title: "4"), "Slide 4")
        XCTAssertEqual(SlideWording.heading(number: 0, title: "Welcome"), "Slide 0: Welcome")
    }

    /// A title that already begins with its slide's number is not given it again.
    func testATitleThatBeginsWithItsNumberIsNotNumberedTwice() {
        for title in ["Slide 4", "SLIDE 4: Moorings", "Slide 4 - Moorings", "4.", "4. Moorings", "4) Moorings", "4: Moorings", "4 – Moorings", "4、係留"] {
            XCTAssertEqual(SlideWording.heading(number: 4, title: title), title)
        }
    }

    /// A title that only starts with the same figure, or names another
    /// slide, is a title like any other.
    func testATitleThatOnlyStartsWithTheFigureIsNumbered() {
        for title in [
            "4 Ways to Moor", "4:30 Briefing", "4.5 Metres of Water", "4 - 6 June", "4–6 June", "4 – 6 June",
            "40. Moorings", "Slide 40", "5. Moorings", "Slide 5", "2026 Results",
        ] {
            XCTAssertEqual(SlideWording.heading(number: 4, title: title), "Slide 4: " + title)
        }
    }

    /// The heading is in the interface's language, and a title that begins
    /// with its number in that language or in English is not given it again.
    func testAHeadingIsInTheInterfacesLanguage() {
        InterfaceLanguage.$scopedLanguage.withValue("es") {
            XCTAssertEqual(SlideWording.heading(number: 4, title: "Mareas"), "Diapositiva 4: Mareas")
            for title in ["Diapositiva 4: Mareas", "Slide 4"] {
                XCTAssertEqual(SlideWording.heading(number: 4, title: title), title)
            }
        }
    }

    /// `deck` as a book imported before FR63, whose titled slides are headed
    /// by the bare title, and as the book it is read again as.
    private func booksBeforeAndAfterNumbers(_ deck: SlideDeck) throws -> (old: DocumentContent, new: DocumentContent) {
        /// The book the parser makes of `html`.
        func book(_ html: String) throws -> DocumentContent {
            try MarkdownDocParser.parse(markdown: HTMLToMarkdownConverter.convert(html), title: "Deck")
        }
        let html = SlideBookWriter.html(of: deck, includesPages: true)
        // A heading's page marker stands before its number.
        let bare = html.replacingOccurrences(of: "Slide [0-9]+: (?=[^<]*</h1>)", with: "", options: .regularExpression)
        XCTAssertNotEqual(bare, html, "no heading gained its number")
        return (try book(bare), try book(html))
    }

    /// Where a bookmark on the `occurrence`-th `phrase` (from 0) of `old`, a
    /// deck's one chapter, goes when `new` takes its place.
    private func moved(_ phrase: String, occurrence: Int = 0, from old: DocumentContent, to new: DocumentContent) throws -> TextPlace {
        let texts = old.chapters.map(\.text)
        let place = try Phrase.place(of: phrase, inChapter: 0, of: texts, occurrence: occurrence)
        let bookmark = Bookmark(
            number: 1, chapterIndex: place.chapter, characterOffset: place.offset, anchor: try SavedPlace.anchor(at: place, in: texts)
        )
        let bookmarks = PlaceRelocator.relocate(PlaceRelocator.Places(bookmarks: [bookmark]), from: { old }, to: new).places.bookmarks
        let kept = try XCTUnwrap(bookmarks.first, "the bookmark on “\(phrase)” is gone")
        return TextPlace(chapter: kept.chapterIndex, offset: kept.characterOffset)
    }

    /// A book imported before FR63 has the bare titles. When its text is read
    /// again, its reading position, bookmarks, and skipped headings follow
    /// their words.
    func testPlacesFollowTheirWordsWhenHeadingsGainTheirNumbers() throws {
        let (old, new) = try booksBeforeAndAfterNumbers(deck)
        let oldTexts = old.chapters.map(\.text)
        let newTexts = new.chapters.map(\.text)
        let reading = try Phrase.place(of: "Slack lasts", inChapter: 0, of: oldTexts)
        let heading = try XCTUnwrap(old.allHeadings.first { $0.text == "Tide Windows" })
        let places = PlaceRelocator.Places(
            position: ReadingPosition(
                chapterIndex: reading.chapter, characterOffset: reading.offset, anchor: try SavedPlace.anchor(at: reading, in: oldTexts)
            ),
            skippedHeadings: [try SavedPlace.skip(of: heading, in: oldTexts)]
        )
        let moved = PlaceRelocator.relocate(places, from: { old }, to: new).places
        let position = try XCTUnwrap(moved.position)
        XCTAssertEqual(
            TextPlace(chapter: position.chapterIndex, offset: position.characterOffset),
            try Phrase.place(of: "Slack lasts", inChapter: 0, of: newTexts)
        )
        XCTAssertEqual(moved.skippedHeadings.map(\.label), ["Slide 2: Tide Windows"])
        XCTAssertEqual(moved.waitingSkippedHeadings, [])
        XCTAssertEqual(try self.moved("Radio channel", from: old, to: new), try Phrase.place(of: "Radio channel", inChapter: 0, of: newTexts))
    }

    /// So do bookmarks in the titles themselves, in a deck that names three
    /// slides alike and says a title again on its slide, and the skip of the
    /// second of the slides named alike stays on that slide.
    func testPlacesInTitlesNamedAlikeStayOnTheirSlides() throws {
        let deck = SlideDeck(slides: [
            Slide(number: 1, title: "Moorings", blocks: [slideParagraph("Moorings"), slideParagraph("Lines are doubled before dusk.")]),
            Slide(number: 2, blocks: [slideParagraph("Radio check at noon.")]),
            Slide(
                number: 3, title: "Moorings", blocks: [slideParagraph("Fenders hang on both sides.")],
                notes: [slideParagraph("Ask who has the boathook.")]
            ),
            Slide(number: 4, title: "4. Ropes", blocks: [slideParagraph("Coil them clockwise.")]),
            Slide(number: 5, title: "Moorings", blocks: [slideParagraph("The harbour master signs here.")]),
        ])
        let (old, new) = try booksBeforeAndAfterNumbers(deck)
        XCTAssertEqual(
            headingLines(of: new),
            ["1: Slide 1: Moorings", "1: Slide 2", "1: Slide 3: Moorings", "1: 4. Ropes", "1: Slide 5: Moorings"]
        )
        XCTAssertEqual(headingLines(of: old), ["1: Moorings", "1: Slide 2", "1: Moorings", "1: 4. Ropes", "1: Moorings"])
        let newTexts = new.chapters.map(\.text)
        // “Moorings” is slide 1's title and first words, then the titles of
        // slides 3 and 5.
        for (phrase, occurrence) in [
            ("Moorings", 0), ("Moorings", 1), ("Lines are", 0), ("Slide 2", 0), ("Radio", 0), ("Moorings", 2),
            ("Fenders", 0), ("Ask who", 0), ("4. Ropes", 0), ("Moorings", 3), ("The harbour master", 0),
        ] {
            XCTAssertEqual(
                try moved(phrase, occurrence: occurrence, from: old, to: new),
                try Phrase.place(of: phrase, inChapter: 0, of: newTexts, occurrence: occurrence),
                "“\(phrase)” (\(occurrence))"
            )
        }
        let second = try XCTUnwrap(old.allHeadings.filter { $0.text == "Moorings" }.dropFirst().first)
        let skip = PlaceRelocator.Places(skippedHeadings: [try SavedPlace.skip(of: second, in: old.chapters.map(\.text))])
        let skipped = PlaceRelocator.relocate(skip, from: { old }, to: new).places
        XCTAssertEqual(skipped.skippedHeadings.map(\.label), ["Slide 3: Moorings"])
        XCTAssertEqual(skipped.waitingSkippedHeadings, [])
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

// MARK: - The Pictures Setting

/// Here and not with the OpenDocument helpers, which the iPhone's tests
/// compile without the app's own types.
extension XCTestCase {
    /// Asserts each choice of the Pictures setting on the book made of `html`,
    /// whose one picture is read as `words`, its author's: read with every
    /// description and with the author's alone, silent with "Not at all".
    func assertPicturesSettingApplies(to html: String, words: String) throws {
        let markdown = try HTMLToMarkdownConverter.convert(html, includesPages: false)
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)
        let text = chapter.text as NSString
        for reading in PictureReading.allCases {
            let silent = PictureLineFilter.silentRanges(of: chapter.pictures, under: reading)
                .map { text.substring(with: NSRange(location: $0.lowerBound, length: $0.count)) }
            XCTAssertEqual(silent, reading == .none ? [words] : [], reading.rawValue)
        }
    }
}
