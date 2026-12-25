import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A PowerPoint 97-2003 file as a book (FMT57): `LegacyPowerPointSlides`
/// makes the slide model the .pptx reader makes, `SlideDeckReader` takes a
/// compound file for one, and a .ppt, .pps, or .pot imports as a
/// Presentation whose slides are its headings, on the sample
/// `ppt/tide-talk.ppt` (`Scripts/make-legacy-office-samples.py`) and on
/// decks built in code.
final class LegacyPowerPointSlidesTests: XCTestCase {

    // MARK: - Helpers

    private typealias Text = PPTDeckBuilder.Text

    /// A plain paragraph block.
    private func plain(_ text: String, level: Int = 0) -> SlideBlock {
        .paragraph(SlideParagraph(text: text, level: level, list: .none))
    }

    /// A list item block.
    private func item(_ text: String, level: Int = 0) -> SlideBlock {
        .paragraph(SlideParagraph(text: text, level: level, list: .bulleted))
    }

    /// The file `data` written as `name` in a folder of this test's own.
    private func written(_ data: Data, as name: String) throws -> URL {
        let url = try makeSandboxDirectory("LegacyPowerPoint").appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// The deck of the slides `slides`, built in code and read as a slide deck.
    private func deck(of slides: [PPTDeckBuilder.Slide]) throws -> SlideDeck {
        var builder = PPTDeckBuilder()
        builder.slides = slides
        return try LegacyPowerPointSlides.deck(in: builder.file(), budget: SlideReadingBudget())
    }

    // MARK: - The Sample, as a Deck

    func testTheSampleReadsAsTheDeckItsSlidesHold() throws {
        let deck = try SlideDeckReader.deck(at: try copyOfFormatSample("ppt/tide-talk.ppt"))
        XCTAssertEqual(deck.title, "Reading the tide table")
        XCTAssertEqual(deck.author, "Ilse Varga")
        XCTAssertEqual(deck.slides, [
            Slide(
                number: 1, title: "Reading the tide table",
                // A title slide's subtitle has no bullets.
                blocks: [plain("A talk for the harbour board"), plain("Ilse Varga")],
                notes: [plain("Welcome everyone."), plain("Say who paid for the soundings.")]
            ),
            Slide(
                number: 2, title: "What the table says",
                // The title was the last shape and is read first; the footer
                // and the slide number are left out; the second edit's copy
                // of the slide is the one read.
                blocks: [
                    item("Two tides a day"), item("High water", level: 1), item("Low water", level: 1), item("Slack water between them"),
                    plain("Times are local, not Greenwich."),
                    .picture(description: "A harbour wall at low tide, with weed on the steps."),
                ]
            ),
            Slide(number: 3, isHidden: true, title: "A slide the show skips", blocks: [plain("Nobody hears this.")]),
            Slide(
                number: 4, title: "Heights this week — 潮位",
                blocks: [
                    .table(rows: [["Port", "High water in metres"], ["Alder Quay", "4.2"], ["Mole Stairs", "3.1"]]),
                    plain("Später: the spring tides."),
                ],
                notes: [plain("Read the table row by row.")]
            ),
        ])
    }

    func testTheSamplesNamesAreReadWithoutItsSlides() throws {
        let names = try SlideBookReader.readMetadata(from: copyOfFormatSample("ppt/tide-talk.ppt"))
        XCTAssertEqual(names.title, "Reading the tide table")
        XCTAssertEqual(names.author, "Ilse Varga")
    }

    // MARK: - Lists

    func testABodysParagraphsAreListItemsWhenTheyLookLikeAListUnlessTheySayOtherwise() throws {
        var mixed = Text(PPTRawText.bodyType, "Has a bullet\rSays it has none")
        mixed.runs = [(13, 0, nil), (17, 0, false)]
        var boxed = Text(PPTRawText.otherType, "A text box's bullet\rAnd a plain line")
        boxed.runs = [(20, 0, true), (17, 0, nil)]
        var indented = Text(PPTRawText.bodyType, "One indented paragraph")
        indented.runs = [(23, 2, nil)]
        let deck = try deck(of: [PPTDeckBuilder.Slide(shapes: [
            .textbox(Text(PPTRawText.bodyType, "One\rTwo")),
            .textbox(Text(PPTRawText.bodyType, "A lone sentence in a body")),
            .textbox(indented), .textbox(mixed), .textbox(boxed),
            .textbox(Text(PPTRawText.halfBodyType, "Left\rColumn")),
            .textbox(Text(PPTRawText.centerBodyType, "Sub\rTitle")),
        ])])
        XCTAssertEqual(deck.slides.first?.blocks, [
            item("One"), item("Two"),
            plain("A lone sentence in a body"),
            item("One indented paragraph", level: 2),
            item("Has a bullet"), plain("Says it has none"),
            item("A text box's bullet"), plain("And a plain line"),
            item("Left"), item("Column"),
            plain("Sub"), plain("Title"),
        ])
    }

    // MARK: - The Book

    func testTheSampleImportsAsAPresentationWithASlideToAHeading() throws {
        let imported = try importedForTest(try copyOfFormatSample("ppt/tide-talk.ppt"))
        XCTAssertEqual(imported.book.format, .slides)
        XCTAssertEqual(imported.book.title, "Reading the tide table")
        XCTAssertEqual(imported.book.author, "Ilse Varga")

        let content = try openedContent(of: imported.book)
        XCTAssertEqual(headingLines(of: content), [
            "1: Slide 1: Reading the tide table", "1: Slide 2: What the table says", "1: Slide 4: Heights this week — 潮位",
        ], "a hidden slide is no heading")
        let text = allText(of: content)
        // What is read, in the order it is read.
        var searchFrom = text.startIndex
        for words in [
            "A talk for the harbour board", "\(SlideWording.speakerNotes)", "Welcome everyone.",
            "Two tides a day", "High water", "Slack water between them", "Times are local, not Greenwich.",
            "A harbour wall at low tide, with weed on the steps.",
            "Port, High water in metres", "Alder Quay, 4.2", "Mole Stairs, 3.1", "Später: the spring tides.",
            "Read the table row by row.",
        ] {
            guard let found = text.range(of: words, range: searchFrom..<text.endIndex) else {
                XCTFail("\"\(words)\" is missing, or out of order, in: \(text)")
                continue
            }
            searchFrom = found.upperBound
        }
        // What is left out: the hidden slide, the footer, the older edit's slide.
        for words in ["Nobody hears this", "A slide the show skips", "Harbour board, autumn meeting", "An older draft"] {
            XCTAssertFalse(text.contains(words), "\"\(words)\" should not be read")
        }
    }

    func testEveryPowerPoint97ExtensionIsAPresentationWithADocumentType() throws {
        for name in ["talk.ppt", "show.pps", "template.pot", "LOUD.PPT"] {
            XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Users/reader/\(name)")), .slides, name)
        }
        for fileExtension in ["ppt", "pps", "pot"] {
            let type = try XCTUnwrap(documentType(listing: fileExtension), fileExtension)
            XCTAssertEqual(type["CFBundleTypeName"] as? String, "PowerPoint 97-2003 Presentation (PPT)")
            XCTAssertEqual(type["CFBundleTypeRole"] as? String, "Viewer")
            XCTAssertEqual(type["LSHandlerRank"] as? String, "Alternate")
            XCTAssertEqual(
                type["LSItemContentTypes"] as? [String],
                ["com.microsoft.powerpoint.ppt", "com.microsoft.powerpoint.pps", "com.microsoft.powerpoint.pot"]
            )
        }
    }

    // MARK: - Refusals

    func testAPresentationSavedWithAPasswordIsRefusedInThePasswordsWords() throws {
        var builder = PPTDeckBuilder()
        builder.slides = [PPTDeckBuilder.Slide(shapes: [.textbox(Text(PPTRawText.otherType, "Secret"))])]
        builder.hasEncryptedEdit = true
        let url = try written(builder.file(), as: "locked.ppt")
        XCTAssertThrowsError(try SlideDeckReader.deck(at: url)) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }
    }

    func testACompoundFileThatIsNoPresentationIsRefusedAsUnreadable() throws {
        // A Word document's compound file under a presentation's name, and a
        // presentation whose stream is cut short.
        let word = try written(BIFFWorkbookBuilder.file(holding: [1, 2, 3, 4], named: "WordDocument"), as: "word.ppt")
        var builder = PPTDeckBuilder()
        builder.slides = [PPTDeckBuilder.Slide(shapes: [.textbox(Text(PPTRawText.otherType, "Cut"))])]
        let cut = try written(PPTDeckBuilder.file(document: Array(builder.stream().bytes.prefix(40)), currentUser: nil), as: "cut.ppt")
        for url in [word, cut] {
            XCTAssertThrowsError(try SlideDeckReader.deck(at: url), url.lastPathComponent) { error in
                XCTAssertEqual(error as? SlideDeckError, .unreadable, url.lastPathComponent)
            }
            XCTAssertNotNil(try SlideDeckReader.names(at: url), "reading names never fails: the slides' reading gives the refusal")
        }
    }

    func testAPresentationIsHeldToFourTimesTheMostBytesOfADocument() throws {
        // The sample is 6,144 bytes: within four times 2,000, past four times 1,000.
        let url = try copyOfFormatSample("ppt/tide-talk.ppt")
        // (An assertion's `try` makes the closure around it a throwing one.)
        try DocumentByteLimit.$current.withValue(2000) {
            XCTAssertEqual(try SlideDeckReader.deck(at: url).slides.count, 4)
        }
        try DocumentByteLimit.$current.withValue(1000) {
            XCTAssertThrowsError(try SlideDeckReader.deck(at: url)) { error in
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: 4000))
            }
        }
    }

    func testADecksTextIsChargedToTheBudget() throws {
        var builder = PPTDeckBuilder()
        builder.slides = [PPTDeckBuilder.Slide(shapes: [.textbox(Text(PPTRawText.otherType, String(repeating: "tide ", count: 100)))])]
        XCTAssertThrowsError(try LegacyPowerPointSlides.deck(in: builder.file(), budget: SlideReadingBudget(limit: 100))) { error in
            XCTAssertTrue(error is DocumentTooLargeError, "\(error)")
        }
    }
}
