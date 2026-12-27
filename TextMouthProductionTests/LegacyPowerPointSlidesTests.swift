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

    /// The paragraphs of a deck of one slide holding `shapes`, over `masters`
    /// and the document's styles.
    private func blocks(
        _ shapes: [PPTDeckBuilder.Shape], masters: [PPTDeckBuilder.Master], document: [PPTDeckBuilder.MasterStyle] = [],
        on master: Int = 0
    ) throws -> [SlideBlock]? {
        var builder = PPTDeckBuilder()
        var slide = PPTDeckBuilder.Slide(shapes: shapes)
        slide.master = master
        builder.slides = [slide]
        builder.masters = masters
        builder.documentStyles = document
        return try LegacyPowerPointSlides.deck(in: builder.file(), budget: SlideReadingBudget()).slides.first?.blocks
    }

    /// A text box of the kind `type` holding `words`, whose runs, each its
    /// characters, level, and bullet, say what `runs` give.
    private func box(_ type: Int, _ words: String, runs: [(Int, Int, Bool?)] = []) -> PPTDeckBuilder.Shape {
        var text = Text(type, words)
        text.runs = runs.map { (count: $0.0, level: $0.1, hasBullet: $0.2) }
        return .textbox(text)
    }

    /// A main master whose body levels say `levels`.
    private func bodyMaster(_ levels: [Bool?]) -> PPTDeckBuilder.Master {
        PPTDeckBuilder.Master(styles: [PPTDeckBuilder.MasterStyle(type: PPTRawText.bodyType, levels: levels)])
    }

    /// The same masks as the PowerPoint files numbers.ppt and numbers2.ppt
    /// in Apache POI's test data. The first list starts at six, the next
    /// uses the default scheme. A damaged style must never eat the words.
    func testAutomaticNumbersOnTextBoxesAndPlaceholders() throws {
        var text = Text(PPTRawText.bodyType, "First\rNext")
        text.runs = [(11, 0, true)]
        text.styles9 = [0, 0, 0, 3, 1, 0, 3, 0, 6, 0] + [UInt8](repeating: 0, count: 8)
        let six = SlideBlock.paragraph(SlideParagraph(text: "First", list: .numbered, number: 6))
        let seven = SlideBlock.paragraph(SlideParagraph(text: "Next", list: .numbered, number: 7))
        let other = Text(PPTRawText.otherType, "Aside")
        let outline = PPTDeckBuilder.Slide(listTexts: [other, text], shapes: [.listText(index: 0), .listText(index: 1)])
        let slides = try deck(of: [outline, .init(shapes: [.textbox(text)])]).slides
        XCTAssertEqual(slides.map(\.blocks), [[plain("Aside"), six, seven], [six, seven]])
        text.styles9 = Array(text.styles9.dropLast())
        XCTAssertEqual(try blocks([.textbox(text)], masters: []), [item("First"), item("Next")])
        text.styles9 = [0, 0, 0, 2, 1, 0] + [UInt8](repeating: 0, count: 8)
        text.runs = [(6, 0, false), (5, 0, true)]
        XCTAssertEqual(try blocks([.textbox(text)], masters: []), [
            plain("First"), .paragraph(SlideParagraph(text: "Next", list: .numbered, number: 1)),
        ])
    }

    /// Paragraph boundaries, character formatting and numbering can all
    /// change at different points. The first group also has a picture field.
    func testNumberingFollowsGroupsOfCharacterRuns() throws {
        var text = Text(PPTRawText.bodyType, "One\rTwo\rDot\rSix")
        text.runs = [(16, 0, true)]
        text.groups = [(2, 0), (6, 0), (4, 1), (4, 2)]
        let empty = [UInt8](repeating: 0, count: 8)
        text.styles9 = [0, 0, 128, 3, 255, 255, 1, 0, 3, 0, 1, 0] + empty
        text.styles9 += [UInt8](repeating: 0, count: 12)
        text.styles9 += [0, 0, 0, 3, 1, 0, 3, 0, 6, 0] + empty
        XCTAssertEqual(try blocks([.textbox(text)], masters: []), [
            .paragraph(SlideParagraph(text: "One", list: .numbered, number: 1)),
            .paragraph(SlideParagraph(text: "Two", list: .numbered, number: 2)), item("Dot"),
            .paragraph(SlideParagraph(text: "Six", list: .numbered, number: 6)),
        ])
    }

    /// A line is a list item as its master says, however many lines there
    /// are and however they are indented, and its own run wins.
    func testABulletIsTheFilesNotAGuess() throws {
        let body = PPTRawText.bodyType
        XCTAssertEqual(try blocks([box(body, "Sole")], masters: [bodyMaster([true])]), [item("Sole")])
        XCTAssertEqual(try blocks([box(body, "One\rTwo")], masters: [bodyMaster([false])]), [plain("One"), plain("Two")])
        XCTAssertEqual(try blocks([box(body, "One\rTwo")], masters: []), [plain("One"), plain("Two")])
        let nested = box(body, "Top\rUnder", runs: [(4, 0, nil), (6, 1, nil)])
        XCTAssertEqual(try blocks([nested], masters: [bodyMaster([true, nil])]), [item("Top"), item("Under", level: 1)])
        XCTAssertEqual(try blocks([nested], masters: [bodyMaster([true, false])]), [item("Top"), plain("Under", level: 1)])
        let mixed = box(body, "Yes\rNo", runs: [(4, 0, nil), (3, 0, false)])
        XCTAssertEqual(try blocks([mixed], masters: [bodyMaster([true])]), [item("Yes"), plain("No")])
    }

    /// The other bodies take from the body what their own styles leave
    /// unsaid, a text box takes the document's, and the document fills what a
    /// master leaves.
    func testEachKindOfTextTakesItsOwnStyles() throws {
        let subtitle = PPTDeckBuilder.Master(styles: [
            PPTDeckBuilder.MasterStyle(type: PPTRawText.bodyType, levels: [true]),
            PPTDeckBuilder.MasterStyle(type: PPTRawText.centerBodyType, levels: [false]),
        ])
        XCTAssertEqual(
            try blocks([box(PPTRawText.halfBodyType, "Half"), box(PPTRawText.centerBodyType, "Sub")], masters: [subtitle]),
            [item("Half"), plain("Sub")]
        )
        // A subtitle whose own style says nothing of bullets, or that has none, has the body's.
        let silent = PPTDeckBuilder.Master(styles: [
            PPTDeckBuilder.MasterStyle(type: PPTRawText.bodyType, levels: [true]),
            PPTDeckBuilder.MasterStyle(type: PPTRawText.centerBodyType, levels: [nil]),
        ])
        for master in [silent, bodyMaster([true])] {
            XCTAssertEqual(try blocks([box(PPTRawText.centerBodyType, "Sub")], masters: [master]), [item("Sub")])
        }
        let boxStyle = PPTDeckBuilder.MasterStyle(type: PPTRawText.otherType, levels: [true])
        XCTAssertEqual(
            try blocks([box(PPTRawText.otherType, "Boxed")], masters: [bodyMaster([false])], document: [boxStyle]), [item("Boxed")]
        )
        let bodyStyle = PPTDeckBuilder.MasterStyle(type: PPTRawText.bodyType, levels: [true])
        XCTAssertEqual(
            try blocks([box(PPTRawText.bodyType, "Filled")], masters: [bodyMaster([nil])], document: [bodyStyle]), [item("Filled")]
        )
    }

    /// A slide follows its own master, through a title master to the main
    /// one, and masters that name themselves or each other, or one the file
    /// lacks, end the search.
    func testASlideTakesItsOwnMaster() throws {
        let body = [box(PPTRawText.bodyType, "Line")]
        let masters = [bodyMaster([false]), PPTDeckBuilder.Master(follows: 2), bodyMaster([true])]
        XCTAssertEqual(try blocks(body, masters: masters, on: 1), [item("Line")])
        XCTAssertEqual(try blocks(body, masters: masters, on: 2), [item("Line")])
        XCTAssertEqual(try blocks(body, masters: masters), [plain("Line")])
        for circle in [[0], [1, 0], [1, 2, 0], [9]] {
            let masters = circle.map { PPTDeckBuilder.Master(follows: $0) }
            XCTAssertEqual(try blocks(body, masters: masters), [plain("Line")], "\(circle)")
            let bodyStyle = PPTDeckBuilder.MasterStyle(type: PPTRawText.bodyType, levels: [true])
            XCTAssertEqual(try blocks(body, masters: masters, document: [bodyStyle]), [item("Line")], "\(circle), the document's")
        }
    }

    /// Two slides that reach one main master, one by way of a title master,
    /// both take its bullets.
    func testSlidesShareAMainMaster() throws {
        var builder = PPTDeckBuilder()
        var first = PPTDeckBuilder.Slide(shapes: [box(PPTRawText.bodyType, "First")])
        var second = PPTDeckBuilder.Slide(shapes: [box(PPTRawText.bodyType, "Second")])
        first.master = 1
        second.master = 0
        builder.slides = [first, second]
        builder.masters = [bodyMaster([true]), PPTDeckBuilder.Master(follows: 0)]
        let slides = try LegacyPowerPointSlides.deck(in: builder.file(), budget: SlideReadingBudget()).slides
        XCTAssertEqual(slides.map(\.blocks), [[item("First")], [item("Second")]])
    }

    /// A master style that ends before it should, or counts more levels than
    /// it holds, gives what it held and traps nothing.
    func testADamagedMasterStyleIsReadAsFarAsItFits() {
        let whole = PPTDeckBuilder.masterStyle(PPTDeckBuilder.MasterStyle(type: PPTRawText.bodyType, levels: [true, false]))
        let data = OLEBytes(Data(whole.dropFirst(PPTRecordStream.headerLength)))
        for length in 0...data.count {
            let bullets = PPTTextRecords.masterBullets(in: 0..<length, type: PPTRawText.bodyType, of: data)
            XCTAssertTrue(bullets.isEmpty || bullets[0] == true, "\(length): \(bullets)")
        }
        XCTAssertEqual(PPTTextRecords.masterBullets(in: 0..<data.count, type: PPTRawText.bodyType, of: data), [0: true, 1: false])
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
