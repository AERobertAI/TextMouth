import XCTest
@testable import TextMouthParsers

/// The legacy PowerPoint reader's record parsing (`LegacyPowerPointDeck.read`):
/// presentations built in code with every record the reader acts on (the
/// edits and their persist directories, the slide list, placeholders' and
/// text boxes' texts, tables, pictures' descriptions, notes pages), and
/// hostile files, each of which must end with a deck, `OLEDamage`, or
/// `PasswordProtectedDocument`, never a crash, and never a reading without end.
final class LegacyPowerPointDeckTests: XCTestCase {

    // MARK: - Helpers

    private typealias Text = PPTDeckBuilder.Text
    private typealias Element = LegacyPowerPointDeck.Element
    private typealias Paragraph = LegacyPowerPointDeck.Paragraph

    /// A deck of `slides`.
    private func builder(_ slides: [PPTDeckBuilder.Slide]) -> PPTDeckBuilder {
        var builder = PPTDeckBuilder()
        builder.slides = slides
        return builder
    }

    /// A slide with a title and a body in the document's list, each shown by a placeholder.
    private func outlineSlide(title: String, body: String) -> PPTDeckBuilder.Slide {
        PPTDeckBuilder.Slide(
            listTexts: [Text(PPTRawText.titleType, title), Text(PPTRawText.bodyType, body)],
            shapes: [.listText(index: 0), .listText(index: 1)]
        )
    }

    /// The slide of `deck` at `position`, or nil.
    private func slide(_ deck: LegacyPowerPointDeck, _ position: Int) -> LegacyPowerPointDeck.Slide? {
        deck.slides.indices.contains(position) ? deck.slides[position] : nil
    }

    /// The words of every text element of `slide`, a paragraph each.
    private func words(of slide: LegacyPowerPointDeck.Slide?) -> [String] {
        (slide?.elements ?? []).flatMap { element -> [String] in
            if case .text(kind: _, paragraphs: let paragraphs) = element { return paragraphs.map(\.text) }
            return []
        }
    }

    /// Asserts that reading `data` ends with a deck or one of the reader's
    /// two refusals, and in no more than
    /// `LegacyOfficeTestLimits.mostSecondsForOneRead`: the contract for any file.
    private func assertSurvives(_ data: Data, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let start = Date()
        do { _ = try LegacyPowerPointDeck.read(data) } catch {
            XCTAssertTrue(error is OLEDamage || error is PasswordProtectedDocument, "\(message): \(error)", file: file, line: line)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), LegacyOfficeTestLimits.mostSecondsForOneRead, message, file: file, line: line)
    }

    /// Asserts that reading `data` ends with `OLEDamage`.
    private func assertDamaged(_ data: Data, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try LegacyPowerPointDeck.read(data), message, file: file, line: line) { error in
            XCTAssertTrue(error is OLEDamage, "\(message): \(error)", file: file, line: line)
        }
    }

    // MARK: - Slides, Titles, and Text

    func testADeckReadsItsSlidesInTheOrderOfTheShowWithTitlesAndBodies() throws {
        var wide = outlineSlide(title: "Ünïcode — 潮汐", body: "Später\r漢字")
        wide.listTexts = wide.listTexts.map { text in
            var text = text
            text.isWide = true
            return text
        }
        let deck = try LegacyPowerPointDeck.read(builder([
            outlineSlide(title: "Reading the tide table", body: "High water\rLow water\rSlack"),
            wide,
            PPTDeckBuilder.Slide(shapes: [.textbox(Text(PPTRawText.otherType, "Only a text box"))]),
        ]).file())

        XCTAssertEqual(deck.slides.map(\.number), [1, 2, 3])
        XCTAssertEqual(deck.slides.map(\.title), ["Reading the tide table", "Ünïcode — 潮汐", nil])
        XCTAssertEqual(deck.slides.map(\.isHidden), [false, false, false])
        XCTAssertEqual(slide(deck, 0)?.elements, [
            .text(kind: .body, paragraphs: [Paragraph(text: "High water"), Paragraph(text: "Low water"), Paragraph(text: "Slack")]),
        ])
        XCTAssertEqual(words(of: slide(deck, 1)), ["Später", "漢字"])
        XCTAssertEqual(slide(deck, 2)?.elements, [.text(kind: .other, paragraphs: [Paragraph(text: "Only a text box")])])
    }

    /// The number the DocumentAtom says the deck begins at is the first
    /// slide's, as in the .pptx reader, so the same deck saved either way
    /// has the same slide numbers; one PowerPoint doesn't allow counts from 1.
    func testADeckMayBeginAtAnotherNumber() throws {
        for (stored, numbers) in [(5, [5, 6]), (0, [0, 1]), (60_000, [1, 2])] {
            var built = builder([outlineSlide(title: "One", body: "a"), outlineSlide(title: "Two", body: "b")])
            built.firstSlideNumber = stored
            XCTAssertEqual(try LegacyPowerPointDeck.read(built.file()).slides.map(\.number), numbers, "\(stored)")
        }
    }

    func testTheTitleIsReadFirstWhereverTheAuthorsOrderHasItAndEveryTitleKindCounts() throws {
        let deck = try LegacyPowerPointDeck.read(builder([
            // The title was made last, so it is the last shape.
            PPTDeckBuilder.Slide(
                listTexts: [Text(PPTRawText.bodyType, "Body first"), Text(PPTRawText.titleType, "Title\u{0B}on two lines")],
                shapes: [.textbox(Text(PPTRawText.otherType, "A callout")), .listText(index: 0), .listText(index: 1)]
            ),
            PPTDeckBuilder.Slide(listTexts: [Text(PPTRawText.centerTitleType, "A centred title"), Text(PPTRawText.centerBodyType, "A subtitle")], shapes: [.listText(index: 0), .listText(index: 1)]),
            // Two titles: the first is the slide's, the second stays in place.
            PPTDeckBuilder.Slide(shapes: [.textbox(Text(PPTRawText.titleType, "First")), .textbox(Text(PPTRawText.titleType, "Second"))]),
        ]).file())
        XCTAssertEqual(slide(deck, 0)?.title, "Title on two lines", "a line break in a title reads as a space")
        XCTAssertEqual(words(of: slide(deck, 0)), ["A callout", "Body first"])
        XCTAssertEqual(slide(deck, 1)?.title, "A centred title")
        XCTAssertEqual(slide(deck, 1)?.elements, [.text(kind: .centerBody, paragraphs: [Paragraph(text: "A subtitle")])])
        XCTAssertEqual(slide(deck, 2)?.title, "First")
        XCTAssertEqual(slide(deck, 2)?.elements, [.text(kind: .title, paragraphs: [Paragraph(text: "Second")])])
    }

    func testAHiddenSlideIsMarkedAndKeepsItsNumber() throws {
        var hidden = outlineSlide(title: "Hidden", body: "Not shown")
        hidden.isHidden = true
        let deck = try LegacyPowerPointDeck.read(builder([outlineSlide(title: "One", body: "1"), hidden, outlineSlide(title: "Three", body: "3")]).file())
        XCTAssertEqual(deck.slides.map(\.isHidden), [false, true, false])
        XCTAssertEqual(deck.slides.map(\.number), [1, 2, 3])
    }

    func testParagraphsDropEmptyLinesFieldsAndControlCharacters() throws {
        var text = Text(PPTRawText.otherType, "First\r\r  \rPage *\u{0B}of the deck\rTab\there\u{01}\u{7F}\r")
        text.fieldPositions = [15]
        let deck = try LegacyPowerPointDeck.read(builder([PPTDeckBuilder.Slide(shapes: [.textbox(text)])]).file())
        XCTAssertEqual(words(of: slide(deck, 0)), ["First", "Page of the deck", "Tab here"])
    }

    func testParagraphsTakeTheirLevelAndBulletFromTheStyleRuns() throws {
        var body = Text(PPTRawText.bodyType, "Top\rNested\rDeeper\rNo bullet\rUnstyled")
        // "Top\r" is 4 characters, "Nested\r" 7, "Deeper\r" 7, "No bullet\r" 10; the last has no run.
        body.runs = [(4, 0, true), (7, 1, nil), (7, 9, true), (10, 0, false)]
        let deck = try LegacyPowerPointDeck.read(builder([PPTDeckBuilder.Slide(listTexts: [body], shapes: [.listText(index: 0)])]).file())
        XCTAssertEqual(slide(deck, 0)?.elements, [.text(kind: .body, paragraphs: [
            Paragraph(text: "Top", level: 0, hasBullet: true), Paragraph(text: "Nested", level: 1, hasBullet: nil),
            Paragraph(text: "Deeper", level: 4, hasBullet: true), Paragraph(text: "No bullet", level: 0, hasBullet: false),
            Paragraph(text: "Unstyled", level: 0, hasBullet: nil),
        ])], "a level past 4 is held to 4, and a paragraph past the runs has no style")
    }

    // MARK: - Furniture, Tables, Pictures, and Groups

    func testTheDateFooterAndSlideNumberPlaceholdersAreNotRead() throws {
        let deck = try LegacyPowerPointDeck.read(builder([PPTDeckBuilder.Slide(shapes: [
            .textbox(Text(PPTRawText.otherType, "28 November 2026"), placeholder: 0x07),
            .textbox(Text(PPTRawText.otherType, "*"), placeholder: 0x08),
            .textbox(Text(PPTRawText.otherType, "Harbour board"), placeholder: 0x09),
            .textbox(Text(PPTRawText.otherType, "A header"), placeholder: 0x0A),
            .textbox(Text(PPTRawText.bodyType, "The body"), placeholder: 0x0E),
        ])]).file())
        XCTAssertEqual(words(of: slide(deck, 0)), ["The body"])
    }

    func testATableReadsAsRowsFromTheTopEachFromTheLeft() throws {
        // The cells are written out of order; their places say where they are.
        let deck = try LegacyPowerPointDeck.read(builder([PPTDeckBuilder.Slide(shapes: [
            .textbox(Text(PPTRawText.otherType, "Before")),
            .table(cells: [
                (200, 60, "4.2"), (0, 0, "Berth"), (200, 0, "Depth"), (0, 60, "Alder\rQuay"), (0, 120, "Mole"), (200, 120, ""),
                (0, 180, ""), (200, 180, "No berth name"), (0, 240, ""), (200, 240, ""),
            ], borderLines: 3),
            .textbox(Text(PPTRawText.otherType, "After")),
        ])]).file())
        XCTAssertEqual(slide(deck, 0)?.elements, [
            .text(kind: .other, paragraphs: [Paragraph(text: "Before")]),
            // An empty cell keeps its place before a cell with words, and is
            // dropped at a row's end; a row with no words is dropped; the
            // lines between the cells, shapes without a text box, are no cells.
            .table(rows: [["Berth", "Depth"], ["Alder Quay", "4.2"], ["Mole"], ["", "No berth name"]]),
            .text(kind: .other, paragraphs: [Paragraph(text: "After")]),
        ])
    }

    /// A picture without a description is there as such, by its number in the
    /// file (FR62); a drawn shape without one is silent.
    func testAShapeWithoutWordsIsReadByItsDescription() throws {
        let deck = try LegacyPowerPointDeck.read(builder([PPTDeckBuilder.Slide(shapes: [
            .described("A harbour wall  at low tide,\nwith weed on the steps."),
            .described(nil),
            .described("   "),
            .described("A drawn arrow from the quay to the mole", isPicture: false),
            .described(nil, isPicture: false),
        ])]).file())
        let undescribed = LegacyPowerPointDeck.Element.picture(description: PictureMarkdown.words(description: nil, picture: "blip1"))
        XCTAssertEqual(slide(deck, 0)?.elements, [
            .picture(description: "A harbour wall at low tide, with weed on the steps."), undescribed, undescribed,
            .picture(description: "A drawn arrow from the quay to the mole"),
        ])
    }

    /// What a group's own shape says holds for the pictures in it.
    func testADescribedGroupsPicturesAreSilent() throws {
        let deck = try LegacyPowerPointDeck.read(builder([PPTDeckBuilder.Slide(shapes: [
            .group([.described(nil), .described("The crane"), .textbox(Text(PPTRawText.otherType, "North"))], description: "Two quays"),
            .group([.described(nil)]),
        ])]).file())
        XCTAssertEqual(slide(deck, 0)?.elements, [
            .picture(description: "Two quays"), .picture(description: "The crane"),
            .text(kind: .other, paragraphs: [Paragraph(text: "North")]),
            .picture(description: PictureMarkdown.words(description: nil, picture: "blip1")),
        ])
    }

    func testAShapeItsAuthorHidIsNotRead() throws {
        let deck = try LegacyPowerPointDeck.read(builder([PPTDeckBuilder.Slide(shapes: [
            .textbox(Text(PPTRawText.otherType, "Shown")),
            .textbox(Text(PPTRawText.otherType, "Hidden by its author"), isHidden: true),
        ])]).file())
        XCTAssertEqual(words(of: slide(deck, 0)), ["Shown"])
    }

    func testGroupsAreReadInPlaceAndOnlyToAFixedDepth() throws {
        let deck = try LegacyPowerPointDeck.read(builder([PPTDeckBuilder.Slide(shapes: [
            .textbox(Text(PPTRawText.otherType, "One")),
            .group([.textbox(Text(PPTRawText.otherType, "Two")), .group([.textbox(Text(PPTRawText.otherType, "Three"))])]),
            .textbox(Text(PPTRawText.otherType, "Four")),
        ])]).file())
        XCTAssertEqual(words(of: slide(deck, 0)), ["One", "Two", "Three", "Four"])

        // A text 40 groups deep is past the depth followed; the one beside it is read.
        var nested: PPTDeckBuilder.Shape = .textbox(Text(PPTRawText.otherType, "Too deep"))
        for _ in 0..<40 { nested = .group([nested]) }
        let deep = try LegacyPowerPointDeck.read(builder([PPTDeckBuilder.Slide(shapes: [nested, .textbox(Text(PPTRawText.otherType, "Shallow"))])]).file())
        XCTAssertEqual(words(of: slide(deep, 0)), ["Shallow"])
    }

    // MARK: - Notes

    func testNotesAreTheNotesTextsOfTheSlidesNotesPage() throws {
        var first = outlineSlide(title: "With notes", body: "Body")
        first.notesShapes = [
            .textbox(Text(PPTRawText.otherType, "*"), placeholder: 0x08),
            .textbox(Text(PPTRawText.notesType, "Say this first.\rThen pause.")),
            .textbox(Text(PPTRawText.otherType, "A text box on the notes page")),
            .textbox(Text(PPTRawText.notesType, "A second notes text.")),
        ]
        var third = outlineSlide(title: "Also notes", body: "Body")
        third.notesShapes = [.textbox(Text(PPTRawText.notesType, "Third slide's note."))]
        let deck = try LegacyPowerPointDeck.read(builder([first, outlineSlide(title: "No notes", body: "Body"), third]).file())
        XCTAssertEqual(slide(deck, 0)?.notes.map(\.text), ["Say this first.", "Then pause.", "A second notes text."])
        XCTAssertEqual(slide(deck, 1)?.notes, [])
        XCTAssertEqual(slide(deck, 2)?.notes.map(\.text), ["Third slide's note."])
    }

    // MARK: - Edits and the Persist Directory

    func testTheNewestEditsCopyOfASlideIsTheOneRead() throws {
        var builder = builder([
            outlineSlide(title: "Kept from the first save", body: "Unchanged"),
            outlineSlide(title: "Changed", body: "The new words"),
        ])
        builder.slidesOnlyInOlderEdit = [0]
        builder.staleSlides = [1: PPTDeckBuilder.Slide(shapes: [.textbox(Text(PPTRawText.otherType, "The old words"))])]
        let deck = try LegacyPowerPointDeck.read(builder.file())
        XCTAssertEqual(deck.slides.map(\.title), ["Kept from the first save", "Changed"])
        XCTAssertEqual(words(of: slide(deck, 0)), ["Unchanged"], "a slide only the older edit lists is found through it")
        XCTAssertEqual(words(of: slide(deck, 1)), ["The new words"])
    }

    func testWithoutACurrentUserStreamTheLastEditInTheDocumentIsUsed() throws {
        var builder = builder([outlineSlide(title: "No Current User", body: "Still read")])
        builder.hasCurrentUser = false
        XCTAssertEqual(try LegacyPowerPointDeck.read(builder.file()).slides.map(\.title), ["No Current User"])

        // The same when the Current User stream's offset holds no edit.
        builder.hasCurrentUser = true
        let built = builder.stream()
        let file = PPTDeckBuilder.file(document: built.bytes, currentUser: builder.currentUser(editOffset: 3))
        XCTAssertEqual(try LegacyPowerPointDeck.read(file).slides.map(\.title), ["No Current User"])
    }

    func testASlideWithoutItsOwnRecordReadsTheListsTexts() throws {
        var slide = outlineSlide(title: "From the list", body: "Outline text")
        slide.hasRecord = false
        let deck = try LegacyPowerPointDeck.read(builder([slide]).file())
        XCTAssertEqual(deck.slides.map(\.title), ["From the list"])
        XCTAssertEqual(words(of: self.slide(deck, 0)), ["Outline text"])
    }

    func testAListTextIsReadOnceHoweverManyShapesPointAtIt() throws {
        let deck = try LegacyPowerPointDeck.read(builder([PPTDeckBuilder.Slide(
            listTexts: [Text(PPTRawText.bodyType, "Once")],
            shapes: [.listText(index: 0), .listText(index: 0), .listText(index: 0), .listText(index: 9)]
        )]).file())
        XCTAssertEqual(words(of: slide(deck, 0)), ["Once"])
    }

    // MARK: - Refusals

    func testAnEncryptedPresentationIsRefusedAsPasswordProtected() {
        var byToken = builder([outlineSlide(title: "Secret", body: "Words")])
        byToken.hasEncryptedToken = true
        var byEdit = builder([outlineSlide(title: "Secret", body: "Words")])
        byEdit.hasEncryptedEdit = true
        for (name, file) in [("the Current User token", byToken.file()), ("the edit's encryption field", byEdit.file())] {
            XCTAssertThrowsError(try LegacyPowerPointDeck.read(file), name) { error in
                XCTAssertTrue(error is PasswordProtectedDocument, "\(name): \(error)")
            }
        }
    }

    func testAFileThatIsNoPresentationIsDamage() throws {
        assertDamaged(Data("Not a compound file at all".utf8), "plain text")
        assertDamaged(BIFFWorkbookBuilder.file(holding: [1, 2, 3], named: "Workbook"), "no PowerPoint Document stream")
        assertDamaged(PPTDeckBuilder.file(document: [], currentUser: nil), "an empty stream")
        assertDamaged(PPTDeckBuilder.file(document: PPTDeckBuilder.record(PPTRecordType.documentAtom, [0, 0]), currentUser: nil), "no edit")

        // The directory gives the document a place that holds another record.
        let built = builder([outlineSlide(title: "A", body: "a")]).stream()
        let directory = PPTRecordStream(bytes: OLEBytes(built.bytes)).record(at: built.layout.directoryOffset, ofType: PPTRecordType.persistDirectoryAtom)
        let lastEntry = try XCTUnwrap(directory).nextOffset - 4
        let patched = Data(built.bytes).patched(at: lastEntry, to: built.layout.directoryOffset)
        assertDamaged(PPTDeckBuilder.file(document: patched.map { $0 }, currentUser: nil), "the document's offset holds a directory")
    }

    func testAnEditThatNamesItselfAsTheEditBeforeEndsTheChain() throws {
        let built = builder([outlineSlide(title: "Looping edits", body: "Read once")]).stream()
        // The edit's fourth field is the offset of the edit before it.
        let patched = Data(built.bytes).patched(at: built.layout.editOffset + 8 + 8, to: built.layout.editOffset)
        let deck = try LegacyPowerPointDeck.read(PPTDeckBuilder.file(document: patched.map { $0 }, currentUser: nil))
        XCTAssertEqual(deck.slides.map(\.title), ["Looping edits"])
    }

    // MARK: - Hostile Files

    /// A deck with every record the reader acts on.
    private func everyRecordDeck() -> PPTDeckBuilder {
        var body = Text(PPTRawText.bodyType, "Top\rNested — 潮", isWide: true)
        body.runs = [(4, 0, true), (11, 2, false)]
        var numbered = Text(PPTRawText.otherType, "Page *")
        numbered.fieldPositions = [5]
        var first = PPTDeckBuilder.Slide(
            listTexts: [Text(PPTRawText.titleType, "Title"), body],
            shapes: [
                .listText(index: 1, placeholder: 0x0E), .listText(index: 0, placeholder: 0x0D), .textbox(numbered, placeholder: 0x08),
                .group([.textbox(Text(PPTRawText.otherType, "Grouped")), .described("A described picture")]),
                .table(cells: [(0, 0, "A"), (100, 0, "B"), (0, 50, "C")]),
            ]
        )
        first.notesShapes = [.textbox(Text(PPTRawText.notesType, "A note."))]
        var second = outlineSlide(title: "Hidden", body: "Second")
        second.isHidden = true
        var builder = builder([first, second, outlineSlide(title: "Third", body: "Older edit")])
        builder.slidesOnlyInOlderEdit = [2]
        builder.staleSlides = [1: outlineSlide(title: "Stale", body: "Stale")]
        return builder
    }

    func testAStreamCutShortAnywhereEndsWithADeckOrDamage() {
        let builder = everyRecordDeck()
        let built = builder.stream()
        let currentUser = builder.currentUser(editOffset: built.layout.editOffset)
        for length in 0..<built.bytes.count {
            let cut = Array(built.bytes.prefix(length))
            assertSurvives(PPTDeckBuilder.file(document: cut, currentUser: currentUser), "cut at \(length), with Current User")
            // Every eighth length without the Current User stream too: the last edit is then searched for.
            if length % 8 == 0 { assertSurvives(PPTDeckBuilder.file(document: cut, currentUser: nil), "cut at \(length)") }
        }
    }

    func testAStreamWithAnyByteChangedEndsWithADeckOrARefusal() {
        let builder = everyRecordDeck()
        let built = builder.stream()
        let currentUser = builder.currentUser(editOffset: built.layout.editOffset)
        // Each byte in turn becomes 0xFF, then 0x00, then is flipped: lengths
        // grow past their containers, offsets and indexes point elsewhere.
        for position in built.bytes.indices {
            for change in 0..<3 {
                var damaged = built.bytes
                damaged[position] = change == 0 ? 0xFF : change == 1 ? 0x00 : ~damaged[position]
                assertSurvives(PPTDeckBuilder.file(document: damaged, currentUser: currentUser), "byte \(position), change \(change)")
            }
        }
    }

    func testACurrentUserStreamWithAnyByteChangedIsSurvived() {
        let builder = everyRecordDeck()
        let built = builder.stream()
        let currentUser = builder.currentUser(editOffset: built.layout.editOffset)
        for position in currentUser.indices {
            var damaged = currentUser
            damaged[position] = ~damaged[position]
            assertSurvives(PPTDeckBuilder.file(document: built.bytes, currentUser: damaged), "byte \(position)")
        }
        for length in 0..<currentUser.count {
            assertSurvives(PPTDeckBuilder.file(document: built.bytes, currentUser: Array(currentUser.prefix(length))), "cut at \(length)")
        }
    }

    /// A presentation whose slide list holds `count` entries that all name
    /// one slide's record, which holds a text box that says "Read once".
    private func fileWithEntriesNamingOneSlide(count: Int) throws -> Data {
        let built = builder([PPTDeckBuilder.Slide(shapes: [.textbox(Text(PPTRawText.otherType, "Read once"))])]).stream()
        let stream = PPTRecordStream(bytes: OLEBytes(built.bytes))
        let document = try XCTUnwrap(stream.record(at: built.layout.documentOffset, ofType: PPTRecordType.document))
        let children = stream.records(in: document.dataRange)
        let list = try XCTUnwrap(children.first { $0.type == PPTRecordType.slideListWithText })
        let entry = Array(built.bytes[list.dataRange])
        let manyEntries = PPTDeckBuilder.container(PPTRecordType.slideListWithText, [UInt8]((0..<count).flatMap { _ in entry }))
        let atom = try XCTUnwrap(children.first { $0.type == PPTRecordType.documentAtom })
        let newDocument = PPTDeckBuilder.container(
            PPTRecordType.document, Array(built.bytes[atom.dataOffset - PPTRecordStream.headerLength..<atom.nextOffset]) + manyEntries
        )
        // The new document record goes at the end, with a directory and an edit that name it.
        var bytes = built.bytes
        let documentOffset = bytes.count
        bytes += newDocument
        let directoryOffset = bytes.count
        bytes += PPTDeckBuilder.record(
            PPTRecordType.persistDirectoryAtom, LegacyOfficeBytes.joined(LegacyOfficeBytes.u32(1 | 1 << 20), LegacyOfficeBytes.u32(documentOffset))
        )
        // The edit: the version, the edit before it, its directory, the document's identifier, the next free one, the view.
        let editData = LegacyOfficeBytes.joined(
            LegacyOfficeBytes.u32(0), [0, 0, 0, 3], LegacyOfficeBytes.u32(built.layout.editOffset), LegacyOfficeBytes.u32(directoryOffset),
            LegacyOfficeBytes.u32(1), LegacyOfficeBytes.u32(1000), [0, 0, 0, 0]
        )
        bytes += PPTDeckBuilder.record(PPTRecordType.userEditAtom, editData)
        return PPTDeckBuilder.file(document: bytes, currentUser: nil)
    }

    func testManySlideEntriesThatNameOneSlideReadItsRecordOnce() throws {
        // The first entry reads the record; the others have only their own
        // list texts, which here are none.
        let deck = try LegacyPowerPointDeck.read(try fileWithEntriesNamingOneSlide(count: 500))
        XCTAssertEqual(deck.slides.count, 500)
        XCTAssertEqual(deck.slides.filter { !$0.elements.isEmpty }.count, 1)
        XCTAssertEqual(words(of: slide(deck, 0)), ["Read once"])
    }

    func testAPresentationWithMoreSlidesThanAnyReaderTakesIsRefused() throws {
        let file = try fileWithEntriesNamingOneSlide(count: SlideDeckLimits.maximumSlides + 1)
        XCTAssertThrowsError(try LegacyPowerPointDeck.read(file)) { error in
            XCTAssertEqual(error as? SlideDeckError, .tooManySlides)
        }
        XCTAssertEqual(try LegacyPowerPointDeck.read(try fileWithEntriesNamingOneSlide(count: SlideDeckLimits.maximumSlides)).slides.count,
                       SlideDeckLimits.maximumSlides)
    }

    // MARK: - Records Inside One Another

    /// A presentation of `count` slides whose records lie inside one
    /// another: each is a header of its own, then a record with no meaning
    /// that reaches over the headers after it, so that every slide's next
    /// record is the one drawing they share, which says `words`.
    private func fileOfSlidesThatShareOneDrawing(count: Int, words: String) -> Data {
        let drawing = PPTDeckBuilder.drawing([.textbox(Text(PPTRawText.otherType, words))])
        // A slide's header and its jump are 8 bytes each.
        let headersLength = count * 16
        var bytes: [UInt8] = []
        for position in 0..<count {
            let afterHeader = position * 16 + 8
            // The slide's record runs to the drawing's end; its first child
            // runs to the drawing's start.
            bytes += LegacyOfficeBytes.joined(
                LegacyOfficeBytes.u16(0x000F), LegacyOfficeBytes.u16(PPTRecordType.slide),
                LegacyOfficeBytes.u32(headersLength + drawing.count - afterHeader)
            )
            bytes += LegacyOfficeBytes.joined(
                LegacyOfficeBytes.u16(0), LegacyOfficeBytes.u16(0x0001), LegacyOfficeBytes.u32(headersLength - afterHeader - 8)
            )
        }
        bytes += drawing

        // The document record: a slide list with an entry for each slide.
        var slideList: [UInt8] = []
        for position in 0..<count {
            slideList += PPTDeckBuilder.record(PPTRecordType.slidePersistAtom, LegacyOfficeBytes.joined(
                LegacyOfficeBytes.u32(2 + position), LegacyOfficeBytes.u32(0), LegacyOfficeBytes.u32(0),
                LegacyOfficeBytes.u32(0x100 + position), LegacyOfficeBytes.u32(0)
            ))
        }
        let documentOffset = bytes.count
        bytes += PPTDeckBuilder.container(PPTRecordType.document, PPTDeckBuilder.container(PPTRecordType.slideListWithText, slideList))

        // The directory: identifier 1 is the document, and the slides follow.
        let directoryOffset = bytes.count
        var directory = LegacyOfficeBytes.u32(1 | (count + 1) << 20) + LegacyOfficeBytes.u32(documentOffset)
        for position in 0..<count { directory += LegacyOfficeBytes.u32(position * 16) }
        bytes += PPTDeckBuilder.record(PPTRecordType.persistDirectoryAtom, directory)
        bytes += PPTDeckBuilder.record(PPTRecordType.userEditAtom, Self.editData(directoryOffset: directoryOffset, previousEditOffset: 0))
        return PPTDeckBuilder.file(document: bytes, currentUser: nil)
    }

    /// The data of an edit record: the last slide, the version, the edit
    /// before it, its directory, the document's identifier (1), the next
    /// free identifier, and the view.
    private static func editData(directoryOffset: Int, previousEditOffset: Int) -> [UInt8] {
        LegacyOfficeBytes.joined(
            LegacyOfficeBytes.u32(0), [0, 0, 0, 3], LegacyOfficeBytes.u32(previousEditOffset), LegacyOfficeBytes.u32(directoryOffset),
            LegacyOfficeBytes.u32(1), LegacyOfficeBytes.u32(1000), [0, 0, 0, 0]
        )
    }

    func testSlidesWhoseRecordsLieInsideOneAnotherDoNotEachReadTheSameShapes() throws {
        // Fifty slides, one drawing of 4,000 characters: read by every
        // slide, a small file would make a book fifty times its size (and
        // ten thousand slides one ten thousand times). The first slide's
        // record takes nearly the whole stream, so no other is read.
        let words = String(repeating: "Heard once. ", count: 333) + "Done"
        let deck = try LegacyPowerPointDeck.read(fileOfSlidesThatShareOneDrawing(count: 50, words: words))
        XCTAssertEqual(deck.slides.count, 50)
        XCTAssertEqual(deck.slides.filter { !$0.elements.isEmpty }.map(\.number), [1])
        XCTAssertEqual(self.words(of: slide(deck, 0)), [words])
    }

    /// A presentation of one slide that says "Kept", whose oldest edit
    /// alone says where the slide is. Between that edit and the newest lie
    /// `repeats` edits that all name one directory of 4,000 bytes that says
    /// nothing, more than half the stream.
    private func fileWithEditsThatNameOneLongDirectory(repeats: Int) -> Data {
        var bytes = PPTDeckBuilder.slideRecord(
            PPTDeckBuilder.Slide(shapes: [.textbox(Text(PPTRawText.otherType, "Kept"))]), notesIdentifier: 0
        )
        let documentOffset = bytes.count
        let entry = PPTDeckBuilder.record(PPTRecordType.slidePersistAtom, LegacyOfficeBytes.joined(
            LegacyOfficeBytes.u32(2), LegacyOfficeBytes.u32(0), LegacyOfficeBytes.u32(0), LegacyOfficeBytes.u32(0x100), LegacyOfficeBytes.u32(0)
        ))
        bytes += PPTDeckBuilder.container(PPTRecordType.document, PPTDeckBuilder.container(PPTRecordType.slideListWithText, entry))

        /// Appends a directory with `data` and an edit that names it and
        /// the edit at `previousEditOffset`; returns the edit's offset.
        func appendEdit(directory data: [UInt8]?, at knownDirectoryOffset: Int? = nil, previousEditOffset: Int) -> Int {
            var directoryOffset = knownDirectoryOffset ?? bytes.count
            if let data {
                directoryOffset = bytes.count
                bytes += PPTDeckBuilder.record(PPTRecordType.persistDirectoryAtom, data)
            }
            let editOffset = bytes.count
            bytes += PPTDeckBuilder.record(
                PPTRecordType.userEditAtom, Self.editData(directoryOffset: directoryOffset, previousEditOffset: previousEditOffset)
            )
            return editOffset
        }

        // The oldest edit: the slide (identifier 2) is at the stream's start.
        var editOffset = appendEdit(directory: LegacyOfficeBytes.u32(2 | 1 << 20) + LegacyOfficeBytes.u32(0), previousEditOffset: 0)
        // The long directory: a thousand entries that each list no offset.
        let longDirectoryOffset = bytes.count
        bytes += PPTDeckBuilder.record(PPTRecordType.persistDirectoryAtom, [UInt8](repeating: 0, count: 4000))
        for _ in 0..<repeats {
            editOffset = appendEdit(directory: nil, at: longDirectoryOffset, previousEditOffset: editOffset)
        }
        // The newest edit: the document (identifier 1).
        _ = appendEdit(directory: LegacyOfficeBytes.u32(1 | 1 << 20) + LegacyOfficeBytes.u32(documentOffset), previousEditOffset: editOffset)
        return PPTDeckBuilder.file(document: bytes, currentUser: nil)
    }

    func testEditsThatNameOneDirectoryAgainAndAgainEndTheChainOfEdits() throws {
        // One edit names the long directory: the chain is followed to the
        // oldest edit, which says where the slide is.
        let once = try LegacyPowerPointDeck.read(fileWithEditsThatNameOneLongDirectory(repeats: 1))
        XCTAssertEqual(once.slides.map { words(of: $0) }, [["Kept"]])
        // Two edits name it: read twice it is longer than the stream, as no
        // real file's directories are, so the chain ends there and the
        // oldest edit is never reached. (A hundred thousand such edits over
        // a directory of megabytes would otherwise be read for hours.)
        let twice = try LegacyPowerPointDeck.read(fileWithEditsThatNameOneLongDirectory(repeats: 2))
        XCTAssertEqual(twice.slides.map { words(of: $0) }, [[]])
    }

    // MARK: - Memory

    /// Whether `value` is an array of records.
    private func isArrayOfRecords<Value>(_ value: Value) -> Bool { value is [PPTRecord] }

    func testAContainersRecordsAreWalkedAndNeverGatheredInAList() throws {
        // A record with no data is 8 bytes in the file and 40 in a list, so
        // a list of a 256 MB stream's records could pass a gigabyte.
        let bytes = PPTDeckBuilder.record(0x0001) + PPTDeckBuilder.record(0x0002, [7, 7]) + PPTDeckBuilder.record(0x0003)
        let stream = PPTRecordStream(bytes: OLEBytes(bytes))
        let records = stream.records(in: 0..<bytes.count)
        XCTAssertFalse(isArrayOfRecords(records), "the records are read one at a time")
        XCTAssertEqual(records.map(\.type), [1, 2, 3])
        XCTAssertEqual(records.map(\.type), [1, 2, 3], "a second walk starts again")
        XCTAssertEqual(records.first?.type, 1)
        XCTAssertNil(stream.records(in: 0..<4).first, "no room for a header")
        // A record that runs past the range ends the walk before it.
        XCTAssertEqual(stream.records(in: 0..<bytes.count - 1).map(\.type), [1, 2])
    }

    func testASlidesListTextsPastTheMostAreNotRead() throws {
        // More text headers than any slide has: those past the most are
        // dropped, so a list of empty headers cannot grow without end.
        let count = PPTTextRecords.maximumTexts + 100
        let slide = PPTDeckBuilder.Slide(
            listTexts: (0..<count).map { Text(PPTRawText.otherType, "Text \($0)") },
            shapes: [.listText(index: 3), .listText(index: PPTTextRecords.maximumTexts - 1), .listText(index: PPTTextRecords.maximumTexts + 50)]
        )
        let deck = try LegacyPowerPointDeck.read(builder([slide]).file())
        XCTAssertEqual(words(of: self.slide(deck, 0)), ["Text 3", "Text \(PPTTextRecords.maximumTexts - 1)"])
    }

    func testAFieldsPositionPastItsTextIsNotKept() throws {
        // A field record names one character of its text; positions past
        // the text's end would only fill memory.
        var text = Text(PPTRawText.otherType, "Page x")
        text.fieldPositions = [5, 6, 500, 0x7FFF_FFFF]
        let bytes = PPTDeckBuilder.textRecords(text)
        let stream = PPTRecordStream(bytes: OLEBytes(bytes))
        let texts = PPTTextRecords.texts(in: stream.records(in: 0..<bytes.count), of: stream)
        XCTAssertEqual(texts.map(\.fieldPositions), [[5]])
        XCTAssertEqual(texts.first.map { PPTTextRecords.paragraphs(of: $0, in: stream).map(\.text) }, ["Page"])
    }

    // MARK: - Cancelling

    func testTheReadingAsksWhetherItWasCancelledAndStopsWhenToldTo() {
        struct Stopped: Error {}
        let file = builder((0..<5).map { outlineSlide(title: "Slide \($0)", body: "Body") }).file()
        var asks = 0
        XCTAssertNoThrow(try LegacyPowerPointDeck.read(file) { asks += 1 })
        XCTAssertEqual(asks, 6, "at the start, and before each slide")
        XCTAssertThrowsError(try LegacyPowerPointDeck.read(file) { throw Stopped() }) { error in
            XCTAssertTrue(error is Stopped, "\(error)")
        }
    }
}
