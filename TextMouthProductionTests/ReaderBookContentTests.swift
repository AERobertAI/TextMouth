import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The book's text in a reader window (`ReaderBookContent`, FR78): the
/// switching command shows the other text in the same place and says which,
/// and an audiobook's text stays plain; the View menu's choice shows the
/// text that way and says nothing; and Control-Tab and Go to Spoken Passage
/// say why when there is no text for them to act on.
///
/// These tests make a real reader, which never plays. Until hosted tests
/// that make one are silenced for certain (B53), they run on GitHub only.
@MainActor
final class ReaderBookContentTests: XCTestCase {
    /// A reader of a loaded two-chapter book of `format`, on `settings`,
    /// hearing only a notification center of its own. With `file`, it is the
    /// book of that file, whose chapters are `chapters`.
    private func makeReader(
        format: BookFormat,
        settings: SettingsViewModel,
        file: URL? = nil,
        chapters: [Chapter]? = nil
    ) -> ReaderViewModel {
        let book = Book(
            title: "Book Content",
            format: format,
            filePath: file?.path ?? "/tmp/\(UUID().uuidString)-book-content.txt",
            md5Hash: UUID().uuidString,
            tmbDirectoryName: file == nil ? "" : "Book Content.tmb"
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: settings,
            notificationCenter: NotificationCenter()
        )
        reader.content = DocumentContent(title: book.title, author: book.author, chapters: chapters ?? [
            Chapter(title: "One", text: "First chapter. It has two sentences.\n\nAnd a second paragraph."),
            Chapter(title: "Two", text: "Second chapter."),
        ])
        reader.isLoading = false
        // As the app does once a book has loaded: until then the plain text shows no words.
        reader.refreshPlaybackUI()
        return reader
    }

    /// Settings of the test's own, on a sandboxed store.
    private func makeSettings() -> SettingsViewModel {
        SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: false,
            userDefaults: makeSandboxedPreferences("reader-book-content")
        )
    }

    /// The words announced since `count` announcements had been made.
    private func announced(since count: Int) -> [String] {
        VoiceOverAnnouncer.recordedAnnouncements.dropFirst(count).map(\.message)
    }

    /// Whether `view`'s window holds the formatted text's web view.
    private func showsWebView(_ view: NSView) -> Bool {
        !descendants(of: view, as: WKWebView.self).isEmpty
    }

    /// The command shows Formatted Text from Plain Text and from Hidden, and
    /// Plain Text from Formatted Text, each time in the text's own place and
    /// with its name announced.
    func testTheSwitchingCommandShowsTheOtherTextAndSaysWhich() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let settings = makeSettings()
        let reader = makeReader(format: .txt, settings: settings)
        let hosted = hostOffscreen(ReaderBookContent(viewModel: reader).frame(width: 700, height: 500), size: NSSize(width: 700, height: 500))
        defer { takeDown(hosted.window) }
        settle(hosted.hostingView, seconds: 0.2)
        XCTAssertEqual(settings.bookContentMode, .plain)
        XCTAssertFalse(showsWebView(hosted.hostingView))

        var said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .switchBookContent, object: nil)
        settle(hosted.hostingView, seconds: 0.5)
        XCTAssertEqual(settings.bookContentMode, .formatted)
        XCTAssertEqual(announced(since: said), ["Formatted text"])
        XCTAssertTrue(showsWebView(hosted.hostingView), "the formatted text is not in the window")
        XCTAssertNotNil(reader.formattedText, "the reader does not know its formatted text")

        said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .switchBookContent, object: nil)
        settle(hosted.hostingView, seconds: 0.5)
        XCTAssertEqual(settings.bookContentMode, .plain)
        XCTAssertEqual(announced(since: said), ["Plain text"])
        XCTAssertFalse(showsWebView(hosted.hostingView), "the formatted text stayed in the window")

        settings.bookContentMode = .hidden
        settle(hosted.hostingView, seconds: 0.2)
        said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .switchBookContent, object: nil)
        settle(hosted.hostingView, seconds: 0.5)
        XCTAssertEqual(settings.bookContentMode, .formatted)
        XCTAssertEqual(announced(since: said), ["Formatted text"])
    }

    /// Posts the View menu's choice of `mode`, as Show Text As does.
    private func choose(_ mode: BookContentMode) {
        NotificationCenter.default.post(
            name: .showBookContentAs, object: nil, userInfo: [BookContentMode.userInfoKey: mode.rawValue]
        )
    }

    /// View > Show Text As shows the text the way chosen, in the text's own
    /// place, and says nothing, since VoiceOver reads the menu's item; a
    /// choice with no way named, or of the way in force, changes nothing.
    func testTheMenusChoiceShowsTheTextThatWayAndSaysNothing() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let settings = makeSettings()
        let reader = makeReader(format: .txt, settings: settings)
        let hosted = hostOffscreen(ReaderBookContent(viewModel: reader).frame(width: 700, height: 500), size: NSSize(width: 700, height: 500))
        defer { takeDown(hosted.window) }
        settle(hosted.hostingView, seconds: 0.2)
        let said = VoiceOverAnnouncer.recordedAnnouncements.count

        choose(.formatted)
        settle(hosted.hostingView, seconds: 0.5)
        XCTAssertEqual(settings.bookContentMode, .formatted)
        XCTAssertTrue(showsWebView(hosted.hostingView), "the formatted text is not in the window")

        choose(.hidden)
        settle(hosted.hostingView, seconds: 0.3)
        XCTAssertEqual(settings.bookContentMode, .hidden)
        XCTAssertFalse(showsWebView(hosted.hostingView), "the formatted text stayed in the window")

        NotificationCenter.default.post(name: .showBookContentAs, object: nil)
        choose(.hidden)
        settle(hosted.hostingView, seconds: 0.2)
        XCTAssertEqual(settings.bookContentMode, .hidden)

        choose(.plain)
        settle(hosted.hostingView, seconds: 0.3)
        XCTAssertEqual(settings.bookContentMode, .plain)
        XCTAssertEqual(announced(since: said), [], "the menu's choice was announced")
    }

    /// Control-Tab with the text hidden says "Book content is hidden.", and
    /// Go to Spoken Passage says where it works in plain text and with no
    /// text, and nothing where it works, in formatted text.
    func testTheFocusCommandsSayWhyWhenThereIsNoTextForThem() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let settings = makeSettings()
        let reader = makeReader(format: .txt, settings: settings)
        let hosted = hostOffscreen(ReaderBookContent(viewModel: reader).frame(width: 700, height: 500), size: NSSize(width: 700, height: 500))
        defer { takeDown(hosted.window) }
        settle(hosted.hostingView, seconds: 0.2)

        var said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .goToSpokenPassage, object: nil)
        settle(hosted.hostingView, seconds: 0.2)
        XCTAssertEqual(announced(since: said), ["Go to Spoken Passage works in formatted text."])

        settings.bookContentMode = .hidden
        settle(hosted.hostingView, seconds: 0.2)
        said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .moveBetweenContentAndControls, object: nil)
        NotificationCenter.default.post(name: .goToSpokenPassage, object: nil)
        settle(hosted.hostingView, seconds: 0.2)
        XCTAssertEqual(announced(since: said), ["Book content is hidden.", "Go to Spoken Passage works in formatted text."])
        XCTAssertEqual(settings.bookContentMode, .hidden, "a focus command changed how the text is shown")

        settings.bookContentMode = .formatted
        settle(hosted.hostingView, seconds: 0.5)
        said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .goToSpokenPassage, object: nil)
        settle(hosted.hostingView, seconds: 0.3)
        XCTAssertEqual(announced(since: said), [], "Go to Spoken Passage said it could not work in formatted text")
        XCTAssertNotNil(reader.formattedText)
    }

    /// The text of a reader on `mode`, with a Play of the test's own under it, hosted off screen as if VoiceOver ran and the window were in
    /// front, once SwiftUI has made its elements. What brings VoiceOver to an element only counts in `led` then. A Play that can't have the keyboard
    /// stands for one that has it: VoiceOver is asked for it.
    private func hostWithPlay(
        _ mode: BookContentMode, playTakesKeyboard: Bool = true
    ) throws -> (reader: ReaderViewModel, window: NSWindow, view: NSView) {
        let settings = makeSettings()
        settings.bookContentMode = mode
        let reader = makeReader(format: .txt, settings: settings)
        let view = VStack {
            ReaderBookContent(viewModel: reader)
            Button("Play") {}.disabled(!playTakesKeyboard).accessibilityIdentifier(voiceOverFocusID)
        }
        let hosted = hostOffscreen(view.frame(width: 700, height: 500), size: NSSize(width: 700, height: 500))
        reader.hostWindow = hosted.window
        try XCTUnwrap(hosted.window as? OffscreenTestWindow).saysItIsKey = true
        XCTAssertTrue(wait(in: hosted.hostingView) {
            // SwiftUI makes its elements at a client's question.
            !clientElements(in: hosted.hostingView).isEmpty && VoiceOverLanding.markedElement(in: hosted.window) != nil
        }, "Play is not in the window")

        let (runs, front, mover) = (VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront, VoiceOverLanding.keyboardMover)
        addTeardownBlock { @MainActor in
            VoiceOverLanding.voiceOverRuns = runs
            VoiceOverLanding.isFront = front
            VoiceOverLanding.keyboardMover = mover
        }
        VoiceOverLanding.voiceOverRuns = { true }
        VoiceOverLanding.isFront = { _ in true }
        led = 0
        VoiceOverLanding.keyboardMover = { [weak self] _, _ in self?.led += 1 }
        return (reader, hosted.window, hosted.hostingView)
    }

    /// The element of the plain text's words in `view`, on which VoiceOver lands, once SwiftUI has made it; without it, the test says
    /// what is there instead.
    private func plainTextWords(in view: NSView) throws -> NSObject {
        var words: NSObject?
        _ = wait(in: view) {
            // SwiftUI makes its elements at a client's question.
            _ = clientElements(in: view)
            words = appElement(under: view) { $0.accessibilityRole?() == .staticText }
            return words != nil
        }
        let there = clientElements(in: view).map(\.role).joined(separator: ", ")
        return try XCTUnwrap(words, "The text has no element. A client finds: \(there)")
    }

    /// How many times the keyboard was to lead VoiceOver to Play since `hostWithPlay(_:)`.
    private var led = 0
    /// The time that a page's landings are judged by, where a test sets it.
    private var time: TimeInterval = 0

    /// Posts the command `name` from `window`, as its keys and the menu do, for the text way `mode` if it takes one.
    private func command(_ name: Notification.Name, _ mode: BookContentMode? = nil, from window: NSWindow) {
        NotificationCenter.default.post(
            name: name, object: nil,
            userInfo: ["sourceWindow": window].merging(mode.map { [BookContentMode.userInfoKey: $0.rawValue] } ?? [:]) { $1 }
        )
    }

    /// Control-Tab into the text while VoiceOver is still on its way to Play,
    /// as in a book that has just opened: the keyboard no longer goes to
    /// Play, which would take VoiceOver out of the text again (B241).
    func testControlTabIntoTheTextEndsVoiceOversWayToPlay() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        for mode in [BookContentMode.plain, .formatted] {
            for isPressed in [true, false] {
                let hosted = try hostWithPlay(mode)
                defer { takeDown(hosted.window) }
                VoiceOverLanding.shared.markedElementAppeared(in: hosted.window, windowRemembers: true)
                if isPressed {
                    command(.moveBetweenContentAndControls, from: hosted.window)
                    settle(hosted.view, seconds: 0.1)
                }
                VoiceOverLanding.shared.voiceOverLanded(on: hosted.view)
                XCTAssertEqual(led, isPressed ? 0 : 1, "\(mode), Control-Tab pressed: \(isPressed)")
            }
        }
    }

    /// VoiceOver lands on the plain text's words, inside the scroll area. From there Control-Tab leads to Play, and so does hiding the text by
    /// the menu, and a switch to Formatted Text takes VoiceOver along into that. From Play the same three leave VoiceOver out of it (B249).
    func testVoiceOverOnThePlainTextIsInTheText() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        for isInTheText in [true, false] {
            for (name, mode) in [(.moveBetweenContentAndControls, nil), (.showBookContentAs, .hidden), (.showBookContentAs, .formatted)]
                as [(Notification.Name, BookContentMode?)] {
                let hosted = try hostWithPlay(.plain), what = "\(name.rawValue) \(mode?.rawValue ?? ""), VoiceOver in the text: \(isInTheText)"
                defer { takeDown(hosted.window) }
                VoiceOverLanding.shared.markedElementAppeared(in: hosted.window, windowRemembers: true)
                let play = try XCTUnwrap(VoiceOverLanding.markedElement(in: hosted.window) as? NSObject)
                let words = try plainTextWords(in: hosted.view)
                VoiceOverLanding.shared.voiceOverLanded(on: play)
                if isInTheText { VoiceOverLanding.shared.voiceOverLanded(on: words) }
                led = 0

                command(name, mode, from: hosted.window)
                settle(hosted.view, seconds: VoiceOverLanding.keyboardDelay + 0.3)
                XCTAssertEqual(led, isInTheText && mode != .formatted ? 1 : 0, what)
                if mode == .formatted {
                    let text = try XCTUnwrap(hosted.reader.formattedText, what)
                    // The focus waits for the page, and is given in the turn in which that is ready.
                    XCTAssertTrue(wait(in: hosted.view) { text.isReady || text.problem != nil }, "The page never came: \(what)")
                    XCTAssertEqual(text.focusIsInView(), isInTheText, what)
                }
            }
        }
    }

    /// A skip takes VoiceOver along only while it is in the formatted text (FR95): not from a control that its own keys took it to, with the
    /// keyboard still in the text. As VoiceOver lands in the page, AppKit names another element of the app: a title-bar button, mostly of the
    /// Library's window, or a window's whole content. None of them says that VoiceOver has left the page.
    func testVoiceOverOnAControlIsNotInTheFormattedText() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let hosted = try hostWithPlay(.formatted)
        defer { takeDown(hosted.window) }
        XCTAssertTrue(wait(in: hosted.view) { hosted.reader.formattedText?.webView.window != nil }, "The text is not in the window")
        let text = try XCTUnwrap(hosted.reader.formattedText)
        let play = try XCTUnwrap(VoiceOverLanding.markedElement(in: hosted.window) as? NSObject)
        // The Library's window, which the app makes before a book's.
        let library = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        library.isReleasedWhenClosed = false
        defer { library.close() }
        let libraryClose = try XCTUnwrap(library.standardWindowButton(.closeButton)?.cell)
        XCTAssertTrue(hosted.window.makeFirstResponder(text.webView))

        for (element, isInText, what) in [
            (text.webView, true, "the page"), (play, false, "Play"), (libraryClose, true, "the Library's close button"), (play, false, "Play again"),
            (hosted.view, true, "the content that holds the page"), (play, false, "Play, a third time"),
            (try XCTUnwrap(library.contentView), true, "the Library's content"),
        ] as [(NSObject, Bool, String)] {
            VoiceOverLanding.shared.voiceOverLanded(on: element)
            XCTAssertTrue(text.focusIsInView(), "the keyboard is in the text all along")
            XCTAssertEqual(text.holdsListener, isInText, what)
        }

        // Where the page has just taken the focus, or was given it, a landing is in the page, whatever AppKit names (B287).
        let now = VoiceOverLanding.now
        defer { VoiceOverLanding.now = now }
        // An hour from now, by a clock that only this test moves: nothing of what came before is still waited for.
        time = now() + 3600
        VoiceOverLanding.now = { [weak self] in self?.time ?? 0 }
        for (what, comesIntoText) in [
            ("the page's focus", text.pageTookFocus), ("the app's own way in", text.takeKeyboardFocus),
            ("the keyboard, by WebKit", { hosted.window.makeFirstResponder(nil); hosted.window.makeFirstResponder(text.webView) }),
        ] {
            comesIntoText()
            VoiceOverLanding.shared.voiceOverLanded(on: play)
            XCTAssertTrue(text.holdsListener, what)
            time += VoiceOverPageLandings.patience
            VoiceOverLanding.shared.voiceOverLanded(on: play)
            XCTAssertFalse(text.holdsListener, "Play, after \(what)")
        }
    }

    /// VoiceOver is brought to the plain text by one request of the app's own, which names the text's area: by Control-Tab from Play, and as a
    /// switch takes it along from Formatted Text. SwiftUI's focus state had it say "1 updated item" (B243).
    func testVoiceOverIsAskedOnceForThePlainText() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let mover = VoiceOverLanding.mover
        defer { VoiceOverLanding.mover = mover }
        for isSwitched in [false, true] {
            let hosted = try hostWithPlay(isSwitched ? .formatted : .plain)
            defer { takeDown(hosted.window) }
            // From Play into the text. A formatted text whose page still loads owes VoiceOver its focus, and so has it.
            var asked: [String] = []
            VoiceOverLanding.mover = { target, _ in asked.append((target as AnyObject).accessibilityIdentifier?() ?? "no identifier") }
            command(.moveBetweenContentAndControls, from: hosted.window)
            if isSwitched {
                XCTAssertEqual(asked, [], "Formatted Text takes the keyboard")
                command(.showBookContentAs, .plain, from: hosted.window)
            }
            settle(hosted.view, seconds: 0.5)
            XCTAssertEqual(asked, [ReaderTextArea.accessibilityID], isSwitched ? "Switched from Formatted Text" : "Control-Tab")
        }
    }

    /// Control-Tab from the plain text hides that text from VoiceOver, which would stay on it, and from every client. Pressed again at once, it asks for
    /// the text, which is there. So it is once VoiceOver has landed on Play, without a landing, and after a switch to Formatted Text and back. A
    /// second reader's text is there all along (B249).
    func testThePlainTextIsHiddenOnlyOnTheWayToPlay() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        /// Whether `view` has the plain text among its elements.
        func hasText(_ view: NSView) -> Bool {
            appElement(under: view) { $0.accessibilityIdentifier?() == ReaderTextArea.accessibilityID } != nil
        }
        let second = try hostWithPlay(.plain, playTakesKeyboard: false)
        defer { takeDown(second.window) }
        for way in ["again", "Play", "time", "switch"] {
            let hosted = try hostWithPlay(.plain, playTakesKeyboard: false)
            defer { takeDown(hosted.window) }
            let play = try XCTUnwrap(VoiceOverLanding.markedElement(in: hosted.window) as? NSObject)
            VoiceOverLanding.shared.voiceOverLanded(on: play)
            VoiceOverLanding.shared.voiceOverLanded(on: try plainTextWords(in: hosted.view))
            XCTAssertTrue(hasText(hosted.view), way)
            command(.moveBetweenContentAndControls, from: hosted.window)
            XCTAssertTrue(wait(in: hosted.view) { !hasText(hosted.view) }, "The text was never hidden: \(way)")
            XCTAssertTrue(hasText(second.view), "The other reader's text was hidden: \(way)")

            switch way {
            case "again":
                let mover = VoiceOverLanding.mover
                defer { VoiceOverLanding.mover = mover }
                var asked: [String] = []
                VoiceOverLanding.mover = { target, _ in asked.append((target as AnyObject).accessibilityIdentifier?() ?? "no identifier") }
                command(.moveBetweenContentAndControls, from: hosted.window)
                XCTAssertEqual(asked, [ReaderTextArea.accessibilityID], "The text could not be asked for at once")
            case "Play":
                VoiceOverLanding.shared.voiceOverLanded(on: play)
            case "switch":
                command(.showBookContentAs, .formatted, from: hosted.window)
                settle(hosted.view, seconds: 0.1)
                command(.showBookContentAs, .plain, from: hosted.window)
            default:
                break
            }
            XCTAssertTrue(wait(VoiceOverLanding.longestHiding + 1, in: hosted.view) { hasText(hosted.view) }, "The text stayed hidden: \(way)")
        }
    }

    /// Runs the main run loop, up to `seconds` (scaled for the machine),
    /// until `condition` holds; returns whether it came to hold.
    private func wait(_ seconds: TimeInterval = 20, in view: NSView, until condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(TestMachine.allowed(seconds))
        while !condition() {
            if Date() > end { return false }
            settle(view, seconds: 0.05)
        }
        return true
    }

    /// Play from VoiceOver's place, through the reader: with the setting on,
    /// the book paused, and VoiceOver on a paragraph of the formatted text
    /// other than the spoken one, the reader's Play / Pause from the key
    /// plays from that paragraph; with the setting off, or while Where Am I?
    /// has the book in hand, it is left to Play / Pause. The play itself is
    /// caught, so the reader never speaks.
    func testPlayFromVoiceOversPlaceGoesThroughTheReader() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let settings = makeSettings()
        settings.bookContentMode = .formatted
        let reader = makeReader(format: .txt, settings: settings)
        let hosted = hostOffscreen(ReaderBookContent(viewModel: reader).frame(width: 700, height: 500), size: NSSize(width: 700, height: 500))
        defer { takeDown(hosted.window) }
        XCTAssertTrue(
            wait(in: hosted.hostingView) { reader.formattedText?.isReady == true },
            "the formatted text never became ready"
        )
        let coordinator = try XCTUnwrap(reader.formattedText)

        // The play is caught here, and VoiceOver is said to be in the text.
        var played: [ReaderSpokenPlace] = []
        coordinator.reader?.play = { played.append($0) }
        coordinator.focusIsInView = { true }
        // VoiceOver goes to the second paragraph; speech is in the first.
        coordinator.webView.callAsyncJavaScript(
            "return textmouth.focusBlock(1)", arguments: [:], in: nil, in: FormattedTextLockdown.world
        ) { _ in }
        XCTAssertTrue(wait(in: hosted.hostingView) { coordinator.focusedBlock == 1 }, "the page never reported VoiceOver's move")

        XCTAssertFalse(reader.playFromVoiceOverPlace(), "the setting is off")
        settings.playsFromVoiceOverPlace = true
        reader.isWhereAmISpeaking = true
        XCTAssertFalse(reader.playFromVoiceOverPlace(), "Where Am I? has the book in hand: Play / Pause ends the announcement")
        reader.isWhereAmISpeaking = false
        XCTAssertEqual(played, [])

        reader.togglePlayPauseFromVoiceOverPlace()
        let secondParagraph = "First chapter. It has two sentences.\n\n".utf16.count
        XCTAssertEqual(played, [ReaderSpokenPlace(chapterIndex: 0, offset: secondParagraph)])
        XCTAssertFalse(reader.isPlaybackUnderWay, "the reader itself played")
    }

    // MARK: - The Paragraph Marked as Current (B58)

    /// A reader of the two-chapter book with its text shown as formatted
    /// text, hosted off screen, once its page is ready: the window, which
    /// the caller takes down, and the page's coordinator, nil when the page
    /// never became ready within 20 seconds (scaled for the machine).
    ///
    /// An async test's body runs as a job of the main actor, where a
    /// run-loop wait, as the synchronous tests above have, never lets the
    /// main queue run (B22), and the page's readiness comes through it: on
    /// GitHub such a wait ran out (run 48932039809). This one sleeps between
    /// looks, laying the view out at each as `settle` does.
    ///
    /// `make` makes the reader on the settings it is given, and may wait for
    /// it; a plain text book's unless the test gives its own.
    private func hostFormattedReader(
        _ make: (@MainActor (SettingsViewModel) async -> ReaderViewModel)? = nil
    ) async -> (reader: ReaderViewModel, window: NSWindow, coordinator: FormattedTextCoordinator?) {
        let settings = makeSettings()
        settings.bookContentMode = .formatted
        let reader = await make?(settings) ?? makeReader(format: .txt, settings: settings)
        let hosted = hostOffscreen(ReaderBookContent(viewModel: reader).frame(width: 700, height: 500), size: NSSize(width: 700, height: 500))
        let ready = await eventually(timeout: TestMachine.allowed(20)) {
            hosted.hostingView.layoutSubtreeIfNeeded()
            return reader.formattedText?.isReady == true
        }
        return (reader, hosted.window, ready ? reader.formattedText : nil)
    }

    /// The reader's own pause and play reach the paragraph marked as the
    /// current one (B58), by the refresh the reader sends at each change of
    /// its play state, the one news of a pause a paused book's page gets: a
    /// stopped book has its paragraph marked; playing, none; paused, the
    /// paragraph again; played again, none; stopped, the paragraph again.
    /// Speech is marked as under way, and as paused, on the speech service
    /// without the synthesizer, as `ReaderRefreshTests` marks it, so
    /// nothing is heard.
    func testTheReadersPauseAndPlayMarkAndUnmarkTheParagraph() async throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let hosted = await hostFormattedReader()
        defer { takeDown(hosted.window) }
        let reader = hosted.reader
        let coordinator = try XCTUnwrap(hosted.coordinator, "the formatted text never became ready")
        // Whatever the test leaves, the reader shows nothing playing.
        defer {
            reader.speechService.isSpeaking = false
            reader.speechService.isPaused = false
        }

        let steps: [(isSpeaking: Bool, isPaused: Bool, marked: [String], state: String)] = [
            (false, false, ["b0"], "stopped"),
            (true, false, [], "playing"),
            (true, true, ["b0"], "paused"),
            (true, false, [], "played again"),
            (false, false, ["b0"], "stopped again"),
        ]
        for step in steps {
            reader.speechService.isSpeaking = step.isSpeaking
            reader.speechService.isPaused = step.isPaused
            XCTAssertEqual(reader.isPlaybackUnderWay, step.isSpeaking && !step.isPaused, "the stand-in for \(step.state) speech")
            let marked = await coordinator.currentBlocks(becoming: step.marked)
            XCTAssertEqual(marked, step.marked, "the paragraph marked as the current one while the book is \(step.state)")
        }
    }

    /// The reader's own state reaches the paragraph marked as the current
    /// one (B58): a book at rest has its paragraph marked; Where Am I?
    /// holding a book it paused as it played takes the mark away, though
    /// the reader sends no new place; and the announcement ending with the
    /// book left paused, as Play / Pause leaves it, puts the mark back. The
    /// reader never plays: Where Am I?'s state is set by hand.
    func testWhereAmIsHoldOfThePausedBookReachesTheMark() async throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let hosted = await hostFormattedReader()
        defer { takeDown(hosted.window) }
        let reader = hosted.reader
        let coordinator = try XCTUnwrap(hosted.coordinator, "the formatted text never became ready")

        var marked = await coordinator.currentBlocks(becoming: ["b0"])
        XCTAssertEqual(marked, ["b0"], "a book at rest has no paragraph marked")
        // Where Am I? paused the book as it played: the book counts as playing.
        reader.wasPlayingBeforeWhereAmI = true
        reader.isWhereAmISpeaking = true
        marked = await coordinator.currentBlocks(becoming: [])
        XCTAssertEqual(marked, [], "the paragraph stayed marked while Where Am I? held the book it paused")
        // The announcement ends, and the book is left paused, as Play / Pause
        // leaves it (`endWhereAmIWithoutResuming()`).
        reader.wasPlayingBeforeWhereAmI = false
        reader.isWhereAmISpeaking = false
        marked = await coordinator.currentBlocks(becoming: ["b0"])
        XCTAssertEqual(marked, ["b0"], "the book left paused by Where Am I? was not marked")
        XCTAssertFalse(reader.isPlaybackUnderWay, "the reader itself played")
    }

    /// A book read from its saved text shows a chapter as TextMouth writes
    /// it, its own pages being in the file (FR115). When the file comes, the
    /// page shown stays, with VoiceOver's place in it, and the next chapter
    /// shows the book's own page.
    func testTheBooksOwnPagesWaitForItsFile() async throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let epub = try FormattedOwnBookFixtures.makeEPUB(in: makeSandboxDirectory("OwnPagesWait"))
        let chapters = try EPUBParser.prepareBook(url: epub).chapters.map(\.chapter)
        let hosted = await hostFormattedReader { settings in
            let reader = self.makeReader(format: .epub, settings: settings, file: epub, chapters: chapters)
            // The reader reads the book by itself, its file being here after all, and a load that finds every file takes the
            // note away: so the note comes after that load.
            let hasRead = await self.eventually(timeout: TestMachine.allowed(20)) { reader.hasOpened }
            XCTAssertTrue(hasRead, "the reader never read its book")
            reader.missingFiles = .undownloadedFile
            return reader
        }
        defer { takeDown(hosted.window) }
        let reader = hosted.reader
        let coordinator = try XCTUnwrap(hosted.coordinator, "the formatted text never became ready")
        XCTAssertNil(coordinator.ownPage, "a page was read from a file that isn't here")
        XCTAssertEqual(
            reader.savedTextNote,
            "This book's file isn't on this Mac and couldn't be downloaded. TextMouth is reading the text it saved. "
                + "Pictures show only when the file is here."
        )

        var loads = 0
        coordinator.onSettled = { _ in loads += 1 }
        reader.missingFiles = nil
        XCTAssertTrue(coordinator.isReady, "the page went as the file came")
        reader.navigateTo(chapterIndex: 1, characterOffset: 0)
        let showsOwnPage = await eventually(timeout: TestMachine.allowed(20)) {
            coordinator.isReady && coordinator.ownPage?.path == "OEBPS/ch2.xhtml"
        }

        XCTAssertTrue(showsOwnPage, "the next chapter's page: \(String(describing: coordinator.ownPage))")
        XCTAssertEqual(loads, 1, "the page shown was loaded again as the file came")
    }

    /// An audiobook shows the plain text area whatever the choice, and the
    /// command leaves the choice alone and says the text is plain.
    func testAnAudiobookStaysPlainAndTheCommandSaysSo() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let settings = makeSettings()
        settings.bookContentMode = .formatted
        let reader = makeReader(format: .audio, settings: settings)
        let hosted = hostOffscreen(ReaderBookContent(viewModel: reader).frame(width: 700, height: 500), size: NSSize(width: 700, height: 500))
        defer { takeDown(hosted.window) }
        settle(hosted.hostingView, seconds: 0.3)
        XCTAssertFalse(showsWebView(hosted.hostingView), "an audiobook shows formatted text")

        let said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .switchBookContent, object: nil)
        settle(hosted.hostingView, seconds: 0.3)
        XCTAssertEqual(settings.bookContentMode, .formatted, "the command changed the choice from an audiobook")
        XCTAssertEqual(announced(since: said), ["Plain text"])
        XCTAssertFalse(showsWebView(hosted.hostingView))
    }
}
