import SwiftUI
import XCTest
import TextMouthBase
@testable import TextMouth
@testable import TextMouthParsers

/// Book Settings on the Mac (FR112), hosted and read as VoiceOver does: what
/// stands where, that everything counts at once, and where VoiceOver is asked
/// to go as it opens and closes. Escape and the Edit Details… it opens are in
/// `SheetEscapeTests`, with the other sheets on the screen.
@MainActor
final class BookSettingsSheetTests: XCTestCase {
    /// The size the sheet gives itself.
    private static let size = NSSize(width: 480, height: 600)

    /// The names of what VoiceOver was asked to go to, in order.
    private var asked: [String] = []

    /// A text book whose encoding was guessed, so that every heading has a row.
    private func textBook() -> Book {
        Book(
            title: "Canal Survey", author: "Ines Varga", format: .txt, filePath: "/nowhere/Canal Survey.txt", md5Hash: "book-settings-sheet",
            textEncoding: "windows-1251"
        )
    }

    /// Hosts `sheet` until it has drawn Done.
    private func host(_ sheet: some View, _ body: (NSView) throws -> Void) throws {
        try withHostedView(sheet, size: Self.size, until: { !self.accessibilityElements(labelled: "Done", in: $0).isEmpty }, body)
    }

    /// Fails unless VoiceOver meets `words` in this order, whatever stands
    /// between them.
    private func assertRead(_ words: [String], in hosting: NSView, file: StaticString = #filePath, line: UInt = #line) {
        var rest = clientElements(in: hosting).flatMap(\.spokenTexts)[...]
        for word in words {
            guard let place = rest.firstIndex(of: word) else {
                return XCTFail("\(word) is missing or out of its place: \(clientDump(in: hosting))", file: file, line: line)
            }
            rest = rest[rest.index(after: place)...]
        }
    }

    // MARK: - What Stands Where

    /// A text book's sheet from the top down: the voice first, then what the
    /// book is, what its kind of file has, and the file, with Done last.
    func testATextBooksSheetFromTheTopDown() throws {
        let book = textBook()
        try host(try bookSettingsSheet(of: book)) { hosting in
            assertRead([
                "Book Settings",
                "Voice and Speed", ReaderViewWording.languageFilterLabel, ReaderViewWording.selectVoiceLabel, ReaderViewWording.previewLabel,
                "Speed", "Pitch", ReaderViewWording.endOfBookLabel,
                BookSettingsWording.saveLabel(isAudioBook: false), BookSettingsWording.resetLabel(isAudioBook: false),
                "Details", "Title, Canal Survey", "Author, Ines Varga", "Edit Details…",
                book.format.displayName, TextEncodingWording.bookInfoLabel,
                "File", SentenceWording.commaJoined(["Format", book.format.displayName]),
                "Done",
            ], in: hosting)
            XCTAssertTrue(accessibilityElements(labelled: "Cancel", in: hosting).isEmpty, "Everything counts at once, so there is no Cancel")
            XCTAssertTrue(editableTextFields(in: hosting).isEmpty, "A field stands in Book Settings itself")
        }
    }

    /// An audiobook's begins with its own speed and pitch, and has no voice.
    func testAnAudiobooksSheetFromTheTopDown() throws {
        let book = Book(title: "Breakwater Soundings", format: .audio, filePath: "/nowhere/Breakwater.m4b", md5Hash: "book-settings-audio")
        let info = LibraryBookInfo.audio(AudioMetadata(title: book.title, album: "Tides", fileFormat: "M4B"), isCloudOnly: false)
        try host(try bookSettingsSheet(of: book, info: info)) { hosting in
            assertRead([
                "Book Settings", "Audio", "Audio speed", "Audio pitch", ReaderViewWording.endOfBookLabel,
                BookSettingsWording.saveLabel(isAudioBook: true),
                "Details", "Title, Breakwater Soundings", "Album, Tides", "Edit Details…", "File", "Format, M4B", "Done",
            ], in: hosting)
            XCTAssertTrue(accessibilityElements(labelled: ReaderViewWording.selectVoiceLabel, in: hosting).isEmpty)
        }
    }

    /// The reset stands dimmed while the book has nothing of its own, so that
    /// no control comes or goes as a slider moves, and a moved slider is kept
    /// at once.
    func testAMovedSliderIsKeptAtOnceAndBringsNoControl() throws {
        let book = textBook()
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let model = try bookSettings(of: book, in: library)
        try host(BookSettingsSheet(model)) { hosting in
            /// The names of the sheet's controls, in order.
            @MainActor func names() -> [String] { clientControls(in: hosting).map(\.label) }
            /// Whether the reset can be pressed.
            @MainActor func resets() -> Bool? {
                clientControls(in: hosting).first { $0.label == BookSettingsWording.resetLabel(isAudioBook: false) }?.isEnabled
            }
            let before = names()
            XCTAssertEqual(resets(), false)
            let speed = try XCTUnwrap(clientSliders(in: hosting).first { $0.label == "Speed" }, clientDump(in: hosting))
            speed.doubleValue = 350
            XCTAssertTrue(waitUntil(timeout: 10) { library.bookByID(book.id)?.localWPM == 350 }, "The speed wasn't kept")
            XCTAssertTrue(waitUntil(timeout: 10) { resets() == true }, "Reset stayed dimmed")
            XCTAssertEqual(names(), before)
        }
    }

    // MARK: - VoiceOver's Way In and Out

    /// VoiceOver is brought to the voice, or to an audiobook's speed, wherever
    /// the sheet is opened from.
    func testTheVoiceOrAnAudiobooksSpeedIsWhereVoiceOverLands() throws {
        let world = try makeIntegrationWorld("Book Settings Landing")
        for (format, name) in [(BookFormat.txt, ReaderViewWording.selectVoiceLabel), (.audio, "Audio speed")] {
            let book = Book(title: "Canal Survey", format: format, filePath: "/nowhere/\(UUID().uuidString)", md5Hash: UUID().uuidString)
            world.library.library = Library(books: [book])
            let reader = world.openReader(for: book)
            let ways: [(name: String, sheet: AnyView)] = [
                ("the Library", AnyView(try bookSettingsSheet(of: book, in: world.library, settings: world.settings))),
                ("the reader", AnyView(ReaderBookSettingsSheet(viewModel: reader))),
            ]
            for way in ways {
                try host(way.sheet) { hosting in
                    let window = try XCTUnwrap(hosting.window)
                    XCTAssertTrue(waitUntil(timeout: 10) { VoiceOverLanding.markedElement(in: window) != nil }, "No mark, from \(way.name)")
                    let marked = accessibilityElements(identified: voiceOverFocusID, in: hosting).map(\.label)
                    XCTAssertEqual(marked, [name], "from \(way.name)")
                }
            }
            reader.close()
        }
    }

    /// A button that opens Book Settings, as a book's row and the reader's
    /// button do.
    private struct Opener: View {
        static let name = "Settings of this book"
        let model: BookSettingsModel
        @State private var isOpen = false

        var body: some View {
            VStack {
                Button(Self.name) { isOpen = true }
                Button("Another button") {}
            }
            .frame(width: 600, height: 700)
            .sheet(isPresented: $isOpen) { BookSettingsSheet(model) }
        }
    }

    /// A prior arrival can outlive a return. Wait for both the sheet's
    /// request and its parent's registration, even if AppKit reuses the
    /// sheet and the mark was already counted when the test found it (Q87).
    func testAnEarlierArrivalDoesNotRegisterASheetReturn() {
        let runs = VoiceOverLanding.voiceOverRuns
        defer { VoiceOverLanding.voiceOverRuns = runs }
        VoiceOverLanding.voiceOverRuns = { false }
        let landing = VoiceOverLanding.shared
        let window = makeShortcutWindow(.reader)
        let sheet = makeShortcutSheet(on: window)
        let other = makeShortcutSheet(on: window)

        landing.sheetBegins(over: window)
        landing.markedElementAppeared(in: sheet)
        let count = landing.arrivalCount(of: sheet)
        XCTAssertGreaterThan(count, 0)
        XCTAssertFalse(landing.hasRegisteredReturn(afterSheet: sheet))
        landing.voiceOverReturns(afterSheet: sheet)
        XCTAssertTrue(landing.hasRegisteredReturn(afterSheet: sheet))
        XCTAssertFalse(landing.hasRegisteredReturn(afterSheet: other))
        landing.sheetEnded(over: window)

        // The sheet still asks for a return. The parent needs to learn
        // of this presentation before closing can send VoiceOver back.
        landing.sheetBegins(over: window)
        XCTAssertFalse(landing.hasRegisteredReturn(afterSheet: sheet))
        landing.noteSheet(sheet, over: window)
        XCTAssertTrue(landing.hasRegisteredReturn(afterSheet: sheet))
        XCTAssertEqual(landing.arrivalCount(of: sheet), count)
        landing.sheetEnded(over: window)
    }

    /// As the sheet closes, VoiceOver is asked back to the button it was opened
    /// from, if it comes back elsewhere. A recorder stands in for what moves
    /// VoiceOver.
    func testVoiceOverGoesBackToWhereTheSheetWasOpened() throws {
        try TestMachine.skipUnlessGitHubRunner("The sheet opens on screen")
        let saved = (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover, VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront)
        defer { (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover, VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront) = saved }
        let record: VoiceOverLanding.Mover = { [weak self] target, _ in
            self?.asked.append(self?.appName(of: target as AnyObject) ?? "no name")
        }
        (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover) = (record, record)
        VoiceOverLanding.voiceOverRuns = { true }
        VoiceOverLanding.isFront = { _ in true }
        VoiceOverLanding.shared.start()

        /// VoiceOver lands on what `view` calls `name`.
        func land(on name: String, in view: NSView) throws {
            XCTAssertFalse(accessibilityElements(labelled: name, in: view).isEmpty, name)
            let element = appElement(called: name, under: view)
            VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(element, name))
        }
        let opener = Opener(model: try bookSettings(of: textBook()))
        try withHostedView(opener, size: NSSize(width: 600, height: 700), until: {
            !self.accessibilityElements(labelled: Opener.name, in: $0).isEmpty
        }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            window.orderFrontRegardless()
            try land(on: Opener.name, in: hosting)
            try pressButton(named: Opener.name, in: hosting)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "Book Settings never opened")
            let sheet = try XCTUnwrap(window.attachedSheet)
            let content = try XCTUnwrap(sheet.contentView)
            // The mark can appear a turn before the return is registered.
            XCTAssertTrue(waitUntil(timeout: 10) {
                !self.accessibilityElements(labelled: "Done", in: content).isEmpty && VoiceOverLanding.markedElement(in: sheet) != nil
            }, "The voice has no mark")
            XCTAssertTrue(waitUntil(timeout: 10) { VoiceOverLanding.shared.hasRegisteredReturn(afterSheet: sheet) },
                          "Book Settings never registered a return to the opener")
            VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(VoiceOverLanding.markedElement(in: sheet) as? NSObject))
            asked = []

            try pressButton(named: "Done", in: content)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "Done left Book Settings open")
            try land(on: "Another button", in: hosting)
            XCTAssertEqual(asked, [Opener.name])
        }
    }
}
