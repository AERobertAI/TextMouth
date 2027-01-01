import SwiftUI
import UIKit
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The phone's text fields grow with the text size, and the one thing the
/// accessibility audit objects to is SwiftUI's, not the app's (A11Y-GOTO).
///
/// Apple's audit flags each SwiftUI `TextField` "Dynamic Type font sizes are
/// partially unsupported. User will not be able to change the font size of this
/// UITextField". It checks UIKit's `adjustsFontForContentSizeCategory`, which
/// SwiftUI leaves off on the UITextField it draws, though the text grows (an
/// Apple DTS engineer, developer.apple.com/forums/thread/828525, June 2026).
/// The audit's finding is therefore accepted (`Accepted.swiftUITextField` in
/// `TextMouthUITestCase`), and these tests keep the acceptance honest:
///
/// - each of the real Go To, Search, Sleep Timer, and Edit Details sheets,
///   and the Search Library screen, is hosted in a window, and the font of
///   each of its text inputs must have a text style and grow at the largest
///   text size (a fixed font would not);
/// - a canary says SwiftUI's switch is still off. If a later iOS turns it on,
///   the canary fails, and the accepted findings can go.
///
/// The same hosting shows what an episode's or article's Book Settings leaves
/// out (FU62): it has no Edit Details…, which a book of the listener's own has,
/// and draws no text input and no switch.
///
/// Nothing here plays, types, or speaks. The sheets are the real ones, over a
/// reader of a text book held in memory.
@MainActor
final class PhoneTextFieldScalingTests: XCTestCase {

    // MARK: - Fixtures

    /// The largest size iOS offers.
    private let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge

    /// The least a scaling font must grow from the default size to `largest`:
    /// iOS's body font goes from 17 to 53 points, 3.1 times; the bound is well
    /// below that and well above 1 (a font that does not scale).
    private let leastGrowth: CGFloat = 2

    /// The windows a test opened, so each closes at the end of the test.
    private var windows: [UIWindow] = []

    /// Closes every window the test opened.
    override func tearDown() async throws {
        for window in windows { window.isHidden = true }
        windows.removeAll()
        try await super.tearDown()
    }

    /// Shows `view` in a phone-wide window of the app's scene (the bundle is
    /// hosted in the app, which always has one), and waits for SwiftUI to make
    /// its UIKit views. A form makes the views of the rows its window shows
    /// only, so a test that counts a row near a long form's end gives a
    /// `height` taller than a phone's 844 points. The wait ends with
    /// `isShown`, for a test that waits for something to be there.
    private func host(
        _ view: some View, height: CGFloat = 844, until isShown: (UIView) -> Bool = { _ in false }
    ) throws -> UIHostingController<AnyView> {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "The test host has no window scene"
        )
        let controller = UIHostingController(rootView: AnyView(view))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: height)
        window.rootViewController = controller
        window.isHidden = false
        windows.append(window)
        settle(controller.view, passes: 4, of: 0.15) { isShown(controller.view) }
        return controller
    }

    /// Recovery has long file names and a loss warning. The real sheet
    /// must scroll vertically at the largest size without inheriting the
    /// Mac window's fixed width or pushing any choice off the right edge.
    func testIndexRecoveryScrollsAtTheLargestSize() throws {
        let index = TextMouthPaths.libraryIndexFile
        let failure = LibraryIndexReadFailure(
            indexURL: index, quarantineURL: index.appendingPathExtension("unreadable-20260921T141320Z"),
            error: CocoaError(.fileReadCorruptFile), byteCount: 0
        )
        let sheet = LibraryIndexRecoverySheet(
            recovery: LibraryIndexRecovery(
                failure: failure, lastAttempt: .stillUnreadable(reason: failure.reason),
                arrangementNotKept: [.readingList, .sortSettings]
            ),
            onTryAgain: {}, onRebuild: {}, onContinue: {}
        )
        XCTAssertNil(sheet.onQuit)
        let controller = try host(sheet.dynamicTypeSize(.accessibility5))
        let scroll = try XCTUnwrap(views(in: controller.view) { $0 is UIScrollView }.first as? UIScrollView)
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height)
        XCTAssertLessThanOrEqual(scroll.contentSize.width, scroll.bounds.width + 1)
        XCTAssertLessThanOrEqual(scroll.bounds.width, controller.view.bounds.width + 1)
    }

    /// Every UITextField and UITextView under `root`.
    private func textInputs(in root: UIView) -> [UIView] {
        views(in: root) { $0 is UITextField || $0 is UITextView }
    }

    /// Every switch under `root`: SwiftUI draws a `Toggle` in a form as a
    /// UISwitch.
    private func switches(in root: UIView) -> [UIView] {
        views(in: root) { $0 is UISwitch }
    }

    /// The font of a UITextField or UITextView, or nil.
    private func font(of input: UIView) -> UIFont? {
        (input as? UITextField)?.font ?? (input as? UITextView)?.font
    }

    /// Whether `input`'s font is at least `leastGrowth` times the `before` points it had.
    private func hasGrown(_ input: UIView, from before: CGFloat) -> Bool {
        before > 0 && (font(of: input)?.pointSize ?? 0) >= before * leastGrowth
    }

    /// Whether a UITextField or UITextView adjusts its font for the text size.
    private func adjusts(_ input: UIView) -> Bool {
        (input as? UITextField)?.adjustsFontForContentSizeCategory
            ?? (input as? UITextView)?.adjustsFontForContentSizeCategory
            ?? false
    }

    /// Whether `font` was vended with a text style, which is what makes it
    /// scale: a text style's font carries a descriptor attribute that begins
    /// "UICTFontTextStyle" ("UICTFontTextStyleBody", seen in a GitHub run's
    /// log), and a fixed one has none, or a plain usage such as
    /// "CTFontRegularUsage".
    private func hasTextStyle(_ font: UIFont) -> Bool {
        guard let usage = font.fontDescriptor.object(forKey: .textStyle) as? String else { return false }
        return usage.hasPrefix("UICTFontTextStyle")
    }

    /// A book of one chapter held in memory.
    private func makeBook() -> Book {
        Book(
            title: "Weather Notes",
            format: .txt,
            filePath: "/tmp/\(UUID().uuidString)-weather-notes.txt",
            md5Hash: UUID().uuidString
        )
    }

    /// A stopped reader of a text book held in memory: nothing plays and
    /// nothing is read from disk.
    private func makeReader() -> ReaderViewModel {
        let book = makeBook()
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: SettingsViewModel(initializeServices: false)
        )
        let chapter = Chapter(
            title: "Morning",
            text: "Clouds came early. The wind rose at noon.",
            headings: [Heading(level: 1, text: "Morning", chapterIndex: 0, characterOffset: 0)]
        )
        reader.content = DocumentContent(title: book.title, author: book.author, chapters: [chapter])
        reader.isLoading = false
        return reader
    }

    /// Checks that each of `expected` text inputs of the sheet named `sheet`,
    /// hosted from `make`, has a font made from a text style and that the font
    /// grows at least `leastGrowth` times when the text size changes under the
    /// open sheet. Every shortfall of every input is reported at once.
    private func assertEveryInputGrows<Sheet: View>(_ sheet: String, expected: Int, height: CGFloat = 844, make: () -> Sheet) throws {
        let controller = try host(make(), height: height)
        let inputs = textInputs(in: controller.view)
        XCTAssertEqual(inputs.count, expected, "\(sheet) has \(inputs.count) text inputs, expected \(expected)")

        var misses: [String] = []
        var smallSizes: [CGFloat] = []
        for (index, input) in inputs.enumerated() {
            let kind = String(describing: type(of: input))
            if let font = font(of: input) {
                smallSizes.append(font.pointSize)
                if !hasTextStyle(font) { misses.append("input \(index) (\(kind)) has a font with no text style: \(font)") }
            } else {
                misses.append("input \(index) (\(kind)) has no font")
                smallSizes.append(0)
            }
        }

        // The text size changes under the same window, as the Larger Text
        // setting would change it.
        controller.traitOverrides.preferredContentSizeCategory = largest
        settle(controller.view, passes: 4, of: 0.15) {
            let current = textInputs(in: controller.view)
            return current.count == smallSizes.count && zip(current, smallSizes).allSatisfy { hasGrown($0, from: $1) }
        }
        let grown = textInputs(in: controller.view)
        XCTAssertEqual(grown.count, inputs.count, "\(sheet) changed its text inputs when the text size changed")
        for (index, input) in grown.enumerated() where index < smallSizes.count {
            let before = smallSizes[index]
            if !hasGrown(input, from: before) {
                let after = font(of: input)?.pointSize ?? 0
                misses.append("input \(index) went from \(before) to \(after) points at the largest size, less than \(leastGrowth) times")
            }
        }
        XCTAssertEqual(misses, [], "\(sheet): \(misses.joined(separator: "; "))")
    }

    // MARK: - The Phone's Sheets

    /// A straight quote groups the colons in a time. Autocorrection and
    /// smart quotes are separate keyboard settings. Check the real field
    /// even on a phone whose owner has smart punctuation off (B132).
    func testTheChainFieldKeepsStraightQuotesAndScales() throws {
        let chain = "afade=t=out:st='0:01:30':d=2"
        let draft = AudioFilterPresetDraft(id: UUID(), name: "Ending", chain: chain, isNew: false)
        let controller = try host(PhoneFilterPresetEditor(draft: draft) { _ in nil })
        let field = try XCTUnwrap(textInputs(in: controller.view).compactMap { $0 as? UITextField }.first { $0.text == chain })
        XCTAssertEqual(field.smartQuotesType, .no)
        XCTAssertEqual(field.accessibilityLabel, AudioFilterPresetsWording.chainLabel)
        XCTAssertEqual(field.accessibilityHint, AudioFilterPresetsWording.chainHint)
        let before = try XCTUnwrap(field.font).pointSize
        controller.traitOverrides.preferredContentSizeCategory = largest
        settle(controller.view, passes: 4, of: 0.15) { self.hasGrown(field, from: before) }
        XCTAssertTrue(hasGrown(field, from: before))
    }

    /// The Go To sheet's Percent and Time fields (a book of no pages has no
    /// Page field): the fields of A11Y-GOTO.
    func testTheGoToSheetsFieldsGrowWithTheTextSize() throws {
        let reader = makeReader()
        try assertEveryInputGrows("The Go To sheet", expected: 2) {
            PhoneGoToSheet(reader: reader, farewell: PhoneSheetFarewell(), noteJumped: {})
        }
    }

    /// The Search in Book sheet's one field.
    func testTheSearchSheetsFieldGrowsWithTheTextSize() throws {
        let reader = makeReader()
        try assertEveryInputGrows("The Search in Book sheet", expected: 1) {
            PhoneSearchSheet(reader: reader, farewell: PhoneSheetFarewell(), noteJumped: {})
        }
    }

    /// The Sleep Timer sheet's custom minutes field.
    func testTheSleepTimerSheetsFieldGrowsWithTheTextSize() throws {
        let reader = makeReader()
        try assertEveryInputGrows("The Sleep Timer sheet", expected: 1) {
            PhoneSleepTimerSheet(reader: reader, farewell: PhoneSheetFarewell(), playBook: {})
        }
    }

    /// The Search Library screen's one field (DR01's check: its audit's
    /// findings on the field are accepted in `LibrarySearchUITests`), over a
    /// model with no book to search, which says nothing aloud.
    func testTheSearchLibraryScreensFieldGrowsWithTheTextSize() throws {
        let model = LibrarySearchModel(books: { [] }, announce: { _ in })
        // The screen's leaving, which hiding its window may not tell SwiftUI.
        defer { model.screenClosed() }
        try assertEveryInputGrows("The Search Library screen", expected: 1) {
            NavigationStack { PhoneLibrarySearchView(model: model, rowLeft: .constant(nil)) }
        }
    }

    /// A book without optional credits has title, author, series and
    /// number, publisher, publication date, description, language and ISBN.
    private let basicFields = 9

    /// Include every kind of credit and both positions of a byline. Give
    /// the form room to create even its bottom rows at the largest size.
    func testEditDetailsFieldsGrowWithTheTextSize() throws {
        var book = makeBook()
        book.author = "Jo Duval"
        var named = NamedDetails(narrators: ["E. Soto", "J. Lee"], authors: [book.author, "H. Ortiz"])
        named.subjects = ["Reference"]
        named.setContributors([.init("B. Webb", role: "trl"), .init("J. Das", role: "edt"), .init("N. Patel", role: "ill")])
        book.details = BookDetails(named)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        // One coauthor, two narrators, translator, subject, editor, contributor and role.
        try assertEveryInputGrows("Edit Details", expected: basicFields + 8, height: 5_000) {
            PhoneBookDetailsEditor(book: book, library: library, info: .simple)
        }
    }

    /// An audiobook's Edit Details has the narrator's line too (FR114),
    /// beside its title, artist, series, number, album, genre, and year, and
    /// an EPUB's only when its file names a narrator.
    func testOnlyAnAudiobookOrANarratedBookHasANarratorsLine() throws {
        var audiobook = makeBook()
        audiobook.format = .audio
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [audiobook])
        let recording = try host(PhoneBookDetailsEditor(
            book: audiobook, library: library, info: .audio(AudioMetadata(title: "Night trams"), isCloudOnly: false)
        ), height: 2_000)
        XCTAssertEqual(textInputs(in: recording.view).count, basicFields + 4, "An audiobook adds narrator, album, genre and year")

        let books = ownBookAndFeedArticle()
        guard case .epub(var metadata, let isCloudOnly) = books.info else { return XCTFail("The fixture is an EPUB") }
        let text = try host(PhoneBookDetailsEditor(book: books.own, library: books.library, info: books.info), height: 2_000)
        XCTAssertEqual(textInputs(in: text.view).count, basicFields, "The fields of an EPUB that names no narrator")
        metadata.details.narrator = "Ute Halvorsen"
        let narrated = try host(PhoneBookDetailsEditor(
            book: books.own, library: books.library, info: .epub(metadata, isCloudOnly: isCloudOnly)
        ), height: 2_000)
        XCTAssertEqual(textInputs(in: narrated.view).count, basicFields + 1, "The fields of an EPUB that names one")
    }

    /// A reader can read an EPUB's own details after Edit Details… has opened
    /// over it, which Book Settings then draws again: the editor keeps the
    /// fields it opened with, and so what was typed in them.
    func testDetailsReadMeanwhileDoNotReplaceTheFields() throws {
        /// What is known of the book's file.
        @MainActor final class Known: ObservableObject {
            @Published var info = LibraryBookInfo.simple
        }
        /// The editor, as Book Settings draws it for what is known now.
        struct Redrawn: View {
            @ObservedObject var known: Known
            let book: Book
            let library: LibraryViewModel
            var body: some View { PhoneBookDetailsEditor(book: book, library: library, info: known.info) }
        }
        let books = ownBookAndFeedArticle()
        let known = Known()
        let editor = try host(Redrawn(known: known, book: books.own, library: books.library), height: 2_000)
        XCTAssertEqual(textInputs(in: editor.view).count, basicFields, "The fields while the file isn't read")

        // The two forms now share publication fields. Distinguish the
        // later reading by its two narrators and the write-back switch.
        guard case .epub(var metadata, _) = books.info else { return XCTFail("The fixture is an EPUB") }
        metadata.details.setNarrators(["E. Soto", "J. Lee"])
        known.info = .epub(metadata, isCloudOnly: false)
        settle(editor.view, passes: 4, of: 0.15)
        XCTAssertEqual(textInputs(in: editor.view).count, basicFields, "Other fields took the place of those typed in")
        XCTAssertTrue(switches(in: editor.view).isEmpty)
    }

    /// What the FU62 tests host: an EPUB of the listener's own, the same EPUB
    /// as an article in its feed, a library holding the first, and the EPUB's
    /// metadata as the Library reads it.
    private func ownBookAndFeedArticle() -> (own: Book, article: Book, library: LibraryViewModel, info: LibraryBookInfo) {
        let metadata = EPUBMetadata(
            title: "Night trams", author: "Wren Oduya", publisher: "", publicationDate: "",
            isbn: "", language: "en", identifier: "", epubVersion: "3.0"
        )
        let own = Book(title: "Night trams", format: .epub, filePath: "/tmp/\(UUID().uuidString)-trams.epub", md5Hash: UUID().uuidString)
        var article = own
        article.feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:story-1")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [own])
        return (own: own, article: article, library: library, info: LibraryBookInfo.epub(metadata, isCloudOnly: false))
    }

    /// Book Settings of `book`, as the Library opens it.
    private func settingsSheet(of book: Book, in library: LibraryViewModel, info: LibraryBookInfo) -> BookSettingsSheet {
        BookSettingsSheet(BookSettingsModel(
            book: book, library: library, settings: SettingsViewModel(initializeServices: false), info: info
        ))
    }

    /// The details of an article saved from a feed as an EPUB are only to read
    /// (FU62): its Book Settings draws no text input and no switch, and has no
    /// Edit Details…, whose editor of the same EPUB of the listener's own draws
    /// both, the switch being "Also write to the library's copy of the EPUB
    /// file" near its end; so the counts of zero are the sheet's and not the
    /// helpers' blindness. All are hosted in a window more than twice a phone's
    /// height, so that their rows are all drawn.
    func testAFeedArticlesDetailsAreOnlyToRead() throws {
        let books = ownBookAndFeedArticle()
        let tall: CGFloat = 2_000

        let editor = try host(PhoneBookDetailsEditor(book: books.own, library: books.library, info: books.info), height: tall) {
            !switches(in: $0).isEmpty
        }
        XCTAssertGreaterThan(textInputs(in: editor.view).count, 0, "The editor has no text input to count")
        XCTAssertGreaterThan(switches(in: editor.view).count, 0, "The editor draws no switch to count")

        for book in [books.own, books.article] {
            let sheet = try host(settingsSheet(of: book, in: books.library, info: books.info), height: tall)
            XCTAssertEqual(textInputs(in: sheet.view).count, 0, "Book Settings has a field to type in")
            XCTAssertEqual(switches(in: sheet.view).count, 0, "Book Settings offers a switch")
        }
        let rows = { (book: Book) in BookSettingsLayout(of: book, info: books.info).sections.flatMap(\.rows) }
        XCTAssertTrue(rows(books.own).contains(.editDetails))
        XCTAssertFalse(rows(books.article).contains(.editDetails))
    }

    // MARK: - The Canary

    /// SwiftUI's own UIKit text inputs still have the switch off. A GitHub run
    /// (November 16, 2026, iOS 26.0.1) found `adjustsFontForContentSizeCategory`
    /// false, in the body text style, on a bare field, one with `selection:`, a
    /// number-pad field, and a multi-line one (a UITextView): the cause of the
    /// audit's finding. When a later iOS turns it on, this fails: the finding
    /// is gone from the audit, and `Accepted.swiftUITextField` and its uses can
    /// go with it.
    func testSwiftUIStillLeavesTheDynamicTypeSwitchOff() throws {
        struct Plain: View {
            @State var text = "47.0"
            @State var selection: TextSelection?
            var body: some View {
                Form {
                    TextField("", text: $text, selection: $selection).keyboardType(.numbersAndPunctuation)
                    TextField("", text: $text).keyboardType(.numberPad)
                    TextField("", text: $text, axis: .vertical).lineLimit(1...6)
                }
            }
        }
        let inputs = textInputs(in: try host(Plain()).view)
        XCTAssertEqual(inputs.count, 3, "The plain form has \(inputs.count) text inputs, expected 3")
        let switchedOn = inputs.enumerated().filter { adjusts($0.element) }.map { "input \($0.offset)" }
        XCTAssertEqual(
            switchedOn, [],
            "SwiftUI now turns adjustsFontForContentSizeCategory on for \(switchedOn.joined(separator: ", ")): the audit's finding should be gone, so remove Accepted.swiftUITextField, its uses, and this canary"
        )
    }
}
