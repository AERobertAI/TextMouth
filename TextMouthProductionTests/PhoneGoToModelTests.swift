import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// `PhoneGoToModel`: the phone's Go To sheet's fields, words, focus, and
/// what taking a field does, by the spec's "The Go To sheet" and the Mac's
/// rule for its jump panels.
@MainActor
final class PhoneGoToModelTests: XCTestCase {
    /// A book of three pages, numbered i, ii, and 1.
    private let threePages = BookPages(breaks: [
        PageBreak(label: "i", characterOffset: 0),
        PageBreak(label: "ii", characterOffset: 100),
        PageBreak(label: "1", characterOffset: 200),
    ])

    /// A model for a text book read at 500 words a minute, with `pages`.
    private func textBook(pages: BookPages) -> PhoneGoToModel {
        PhoneGoToModel(
            isAudioBook: false,
            pages: pages,
            timeCount: .words(perMinute: 500),
            startingTexts: [.page: "ii", .percent: "47.0", .time: "12:04"]
        )
    }

    /// A model for an audiobook, which has no pages.
    private var audiobook: PhoneGoToModel {
        PhoneGoToModel(isAudioBook: true, pages: .none, timeCount: .recording, startingTexts: [.time: "1:02:03"])
    }

    // MARK: Fields and focus

    /// A stopped reader with a private configuration and media coordinator.
    /// Its content comes from the test. There is no source file to reread.
    private func makeReader() -> ReaderViewModel {
        let store = makeSandboxedPreferences("print-page-names")
        let settings = SettingsViewModel(initializeServices: false, userDefaults: store)
        let library = LibraryViewModel(initializeServices: false)
        var book = Book(title: "Log", format: .braille, filePath: "/Users/reader/Log.brf", md5Hash: UUID().uuidString)
        book.readingPosition = ReadingPosition(characterOffset: 7)
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 12, label: "Third", anchor: nil)]
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library, settingsViewModel: settings,
            notificationCenter: NotificationCenter(), nowPlaying: NowPlayingService(installsSystemIntegrations: false)
        )
        reader.silenceSpeechForTesting()
        return reader
    }

    /// The shared reader and the phone's Go To sheet change only the names.
    func testBraillePageNamesChangeWithoutMovingAPlaceOrBookmark() throws {
        let reader = makeReader()
        defer { reader.close() }
        let settings = reader.settingsViewModel
        let book = reader.book
        XCTAssertEqual(book.readingPosition?.characterOffset, 7)
        XCTAssertEqual(book.bookmarks.first?.characterOffset, 12)
        let chapter = try MarkdownDocParser.parseChapter(
            markdown: "<!-- page: p1 -->\n\nOne.<!-- page: 1 --><!-- print page: 47 --> Two.<!-- page: 2 --><!-- print page: a47 --> Three.",
            includeNavigationHeadings: true
        )
        reader.content = DocumentContent(title: book.title, author: "", chapters: [chapter])
        reader.isLoading = false
        reader.currentCharacterOffset = 7
        XCTAssertFalse(settings.usesPrintPageNumbers)
        XCTAssertEqual(reader.whereAmIPageLabel, "Page 1 of 2")

        settings.usesPrintPageNumbers = true
        XCTAssertEqual(reader.currentCharacterOffset, 7)
        XCTAssertEqual(reader.book.readingPosition, book.readingPosition)
        XCTAssertEqual(reader.book.bookmarks, book.bookmarks)
        XCTAssertEqual(reader.whereAmIPageLabel, "Page 47 of 47")
        XCTAssertTrue(reader.buildBriefWhereAmI().contains("Page 47 of 47"))
        XCTAssertEqual(PhoneBookSearchSource(reader: reader).pages.breaks.map(\.label), ["p1", "47", "a47"])
        var sheet = PhoneGoToModel(reader: reader)
        XCTAssertEqual(sheet.startingText(of: .page), "47")
        reader.nextPage()
        XCTAssertEqual(reader.lastAnnouncement, "Page a47")
        XCTAssertEqual(reader.currentCharacterOffset, 10)
        XCTAssertEqual(sheet.take("47", from: .page, in: reader), .jumped)
        XCTAssertEqual(reader.currentCharacterOffset, 5)
        XCTAssertEqual(reader.lastAnnouncement, "Jumped to page 47.")

        settings.usesPrintPageNumbers = false
        XCTAssertEqual(reader.goToPageStartingText, "1")
        XCTAssertEqual(reader.currentCharacterOffset, 5)
        XCTAssertEqual(reader.book.bookmarks, book.bookmarks)
        // A page comment in another format cannot opt that book in.
        reader.book.format = .txt
        settings.usesPrintPageNumbers = true
        XCTAssertEqual(reader.goToPageStartingText, "1")
    }

    /// Page is offered only in a book of more than one page.
    func testPageIsOfferedOnlyForSeveralPages() {
        XCTAssertEqual(textBook(pages: threePages).fields, [.page, .percent, .time])
        XCTAssertEqual(textBook(pages: BookPages(breaks: [PageBreak(label: "1", characterOffset: 0)])).fields, [.percent, .time])
        XCTAssertEqual(textBook(pages: .none).fields, [.percent, .time])
    }

    /// Focus lands on Page, else Percent; in an audiobook, on the time.
    func testFocusLandsOnPageOrTheTimeOfAnAudiobook() {
        XCTAssertEqual(textBook(pages: threePages).initialFocus, .page)
        XCTAssertEqual(textBook(pages: .none).initialFocus, .percent)
        XCTAssertEqual(audiobook.initialFocus, .time)
    }

    /// Each field has the Mac's label and hint.
    func testTheFieldsSayWhatTheMacsPanelsSay() {
        let model = textBook(pages: threePages)

        XCTAssertEqual(model.label(of: .page), "Page")
        XCTAssertEqual(model.label(of: .percent), "Percent through the book")
        XCTAssertEqual(model.label(of: .time), "Time at 500 words a minute")
        XCTAssertEqual(audiobook.label(of: .time), "Time in the recording")
        XCTAssertEqual(model.hint(of: .page), ReaderPageWording.fieldHint(for: threePages))
        XCTAssertEqual(model.hint(of: .percent), "Type a percent from 0 to 100, such as 47.5.")
        XCTAssertEqual(model.hint(of: .time), "Type a time, such as 12:04.3, 1:02:03, or 75.5.")
    }

    /// Each Jump button names its field, in the spec's words.
    func testEachJumpButtonNamesItsField() {
        XCTAssertEqual(PhoneGoToField.allCases.map(\.jumpLabel), ["Jump to page", "Jump to percent", "Jump to time"])
        XCTAssertEqual(PhoneGoToModel.title, "Go To")
    }

    /// Each field starts at the place being read.
    func testEachFieldStartsAtThePlace() {
        let model = textBook(pages: threePages)

        XCTAssertEqual(model.startingText(of: .page), "ii")
        XCTAssertEqual(model.startingText(of: .percent), "47.0")
        XCTAssertEqual(audiobook.startingText(of: .percent), "")
    }

    // MARK: Taking a field

    /// A percent submitted before the place is known must take effect once,
    /// after loading, including either end of the book (B452).
    func testJumpWaitsForThisBookAndKeepsReturn() throws {
        let reader = makeReader()
        defer { reader.close() }
        let chapter = Chapter(title: "Counts", text: String(repeating: "abc ", count: 25))
        let content = DocumentContent(title: reader.book.title, author: "", chapters: [chapter])
        // The last place in these 100 UTF-16 units is 99 on both platforms.
        for (text, target) in [("50", 50), ("٥٠٪", 50), ("0", 0), ("100", 99)] {
            reader.isLoading = true
            reader.content = nil
            var sheet = PhoneGoToModel(reader: reader)
            XCTAssertNil(sheet.take(text, from: .percent, in: reader), text)
            XCTAssertEqual(sheet.waitingField(in: reader), .percent)
            reader.content = content
            reader.currentCharacterOffset = 7
            reader.isLoading = false
            let field = try XCTUnwrap(sheet.waitingField(in: reader))
            XCTAssertEqual(sheet.take(text, from: field, in: reader), .jumped, text)
            XCTAssertNil(sheet.waitingField(in: reader))
            XCTAssertEqual(reader.currentCharacterOffset, target, text)
            reader.returnToSavedPosition()
            XCTAssertEqual(reader.currentCharacterOffset, 7, text)
        }
    }

    /// When the sheet had no place to fill in, leaving the field empty
    /// is an input error. Typing zero still asks for the book's start.
    func testBlankFieldsFromBeforeTheLoadStayOpenForCorrection() {
        let reader = makeReader()
        defer { reader.close() }
        reader.isLoading = true
        var sheet = PhoneGoToModel(reader: reader)
        XCTAssertNil(sheet.take("", from: .percent, in: reader))
        reader.content = DocumentContent(
            title: reader.book.title, author: "", chapters: [Chapter(title: "Counts", text: "One two three four.")]
        )
        reader.currentCharacterOffset = 7
        reader.isLoading = false
        XCTAssertEqual(sheet.take("", from: .percent, in: reader), .refused(JumpInputValidator.emptyPercent))
        XCTAssertNil(sheet.waitingField(in: reader))
        XCTAssertEqual(sheet.take("  ", from: .time, in: reader), .refused(TimeEntry.howToType))
        XCTAssertNotNil(sheet.refusalText(of: .time))
        XCTAssertEqual(reader.currentCharacterOffset, 7)
        sheet.noteEdited(.time)
        XCTAssertEqual(sheet.take("0:00", from: .time, in: reader), .jumped)
        XCTAssertEqual(reader.currentCharacterOffset, 0)
        reader.returnToSavedPosition()
        XCTAssertEqual(reader.currentCharacterOffset, 7)
    }

    /// An edit, a different book or Cancel must not move either reader.
    /// A load failure stays in the sheet and cannot claim a jump.
    func testLoadingJumpCanBeWithdrawnAndDoesNotSurviveFailure() {
        let reader = makeReader(), other = makeReader()
        defer {
            reader.close()
            other.close()
        }
        reader.isLoading = true
        var sheet = PhoneGoToModel(reader: reader)
        XCTAssertNil(sheet.take("50", from: .percent, in: reader))
        XCTAssertNil(sheet.waitingField(in: other))
        sheet.noteEdited(.percent)
        XCTAssertNil(sheet.waitingField(in: reader))
        XCTAssertNil(sheet.take("1:00", from: .time, in: reader))
        XCTAssertEqual(sheet.waitingField(in: reader), .time)
        sheet.cancelJump()
        XCTAssertNil(sheet.waitingField(in: reader))

        XCTAssertNil(sheet.take("50", from: .percent, in: reader))
        reader.errorMessage = "The file has moved."
        reader.isLoading = false
        XCTAssertEqual(sheet.take("50", from: .percent, in: reader), .refused("The file has moved."))
        XCTAssertEqual(sheet.refusalText(of: .percent), "Error: The file has moved.")
        XCTAssertNil(sheet.waitingField(in: reader))
    }

    /// Alternate edits, replacements, cancelled jumps and successful or
    /// failed loads. Only the last outstanding submission may move the
    /// restored place, and a second load notification must do nothing.
    func testOnlyTheOutstandingJumpMovesARestoredPlace() {
        let reader = makeReader()
        defer { reader.close() }
        let chapter = Chapter(title: "Counts", text: String(repeating: "abc ", count: 25))
        let content = DocumentContent(title: reader.book.title, author: "", chapters: [chapter])
        var random = SeededGenerator(state: 452)
        for round in 0..<32 {
            reader.isLoading = true
            reader.content = nil
            reader.errorMessage = nil
            var sheet = PhoneGoToModel(reader: reader)
            var field = ""
            var expected: Int?
            for _ in 0..<Int.random(in: 1...8, using: &random) {
                switch Int.random(in: 0...3, using: &random) {
                case 0:
                    sheet.noteEdited(.percent)
                    field = "92"
                    expected = nil
                case 1:
                    sheet.cancelJump()
                    expected = nil
                default:
                    let percent = Int.random(in: 0...100, using: &random)
                    field = String(percent)
                    XCTAssertNil(sheet.take(field, from: .percent, in: reader))
                    expected = min(percent, 99)
                }
            }
            let failed = Bool.random(using: &random)
            if failed { reader.errorMessage = "Load failed." } else { reader.content = content }
            reader.currentCharacterOffset = 7
            reader.isLoading = false
            if let pending = sheet.waitingField(in: reader) {
                let result = sheet.take(field, from: pending, in: reader)
                XCTAssertEqual(result, failed ? .refused("Load failed.") : .jumped, "Round \(round)")
            }
            XCTAssertEqual(reader.currentCharacterOffset, failed ? 7 : expected ?? 7, "Round \(round)")
            XCTAssertNil(sheet.waitingField(in: reader), "Round \(round)")
        }
    }

    /// A field left at its starting value closes without moving: the jump
    /// isn't asked for.
    func testAnUnchangedFieldClosesWithoutMoving() {
        var model = textBook(pages: threePages)
        var submitted: [String] = []

        let outcome = model.take(" 47.0 ", from: .percent) { text in
            submitted.append(text)
            return nil
        }

        XCTAssertEqual(outcome, .unchanged)
        XCTAssertEqual(submitted, [])
    }

    /// The label of the page being read is an answer like any other, and
    /// goes to that page's start (B291).
    func testThePagesOwnLabelIsAnAnswer() {
        var model = textBook(pages: threePages)
        var submitted: [String] = []

        let outcome = model.take("ii", from: .page) { text in
            submitted.append(text)
            return nil
        }

        XCTAssertEqual(outcome, .jumped)
        XCTAssertEqual(submitted, ["ii"])
    }

    /// A refusal stays under its field, in the Mac's words, until the field
    /// is edited.
    func testARefusalStaysUntilTheFieldIsEdited() {
        var model = textBook(pages: threePages)
        let problem = "There is no page 400 in this book. Its pages run from i to 1."

        let outcome = model.take("400", from: .page) { _ in problem }

        XCTAssertEqual(outcome, .refused(problem))
        XCTAssertEqual(model.refusalText(of: .page), "Error: \(problem)")
        XCTAssertNil(model.refusalText(of: .percent))

        model.noteEdited(.page)
        XCTAssertNil(model.refusalText(of: .page))
    }

    /// One refusal shows at a time: taking another field forgets the first.
    func testTakingAnotherFieldForgetsTheFirstRefusal() {
        var model = textBook(pages: threePages)

        _ = model.take("400", from: .page) { _ in "No such page." }
        let outcome = model.take("50", from: .percent) { _ in nil }

        XCTAssertEqual(outcome, .jumped)
        XCTAssertNil(model.refusalText(of: .page))
        XCTAssertNil(model.refusalText(of: .percent))
    }
}

/// `PhoneGoToVocabulary`: each word is the Mac's jump panel's, read from its
/// own source.
final class PhoneGoToVocabularyTests: XCTestCase {
    /// Every inline word is in `JumpFieldPanel` as the phone has it.
    func testEveryWordIsTheMacsJumpPanels() throws {
        let macView = try String(
            contentsOf: AppSourceFile.folder.appendingPathComponent("Views/Reader/ReaderJumpPanels.swift"),
            encoding: .utf8
        )

        XCTAssertEqual(PhoneGoToVocabulary.jump, JumpInputValidator.jumpTitle)
        XCTAssertTrue(macView.contains("Button(JumpInputValidator.jumpTitle, action: take)"))
        let phone = try String(
            contentsOf: AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Reader/PhoneGoToSheet.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(phone.contains("PhoneSheetButton(title: CommonWording.cancel)"))
        XCTAssertTrue(macView.contains("Button(CommonWording.cancel, action: onCancel)"))
        XCTAssertEqual(PhoneGoToVocabulary.refusal("Enter a percent."), JumpInputValidator.errorSpoken("Enter a percent."))
        XCTAssertTrue(macView.contains(".accessibilityLabel(JumpInputValidator.errorSpoken(errorMessage))"))
        XCTAssertEqual(PhoneGoToVocabulary.refusal("Enter a percent."), "Error: Enter a percent.")
    }
}
