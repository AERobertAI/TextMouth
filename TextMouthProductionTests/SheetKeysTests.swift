import AppKit
import SwiftUI
import XCTest
@testable import TextMouth

/// What the keys do while a sheet covers a reader's book. Those that play the book or move in it wait, and Space is for the
/// button VoiceOver is on (B229): the user pressed Space on the Sleep Timer's "10 minutes" several times, and the book played
/// with no timer set. Headings has a key of its own (FR119). The windows are never shown, and nothing here reaches a VoiceOver
/// that runs.
@MainActor
final class SheetKeysTests: XCTestCase {
    /// Whether VoiceOver runs, as the tests found it.
    private let savedVoiceOverRuns = VoiceOverLanding.voiceOverRuns

    override func setUp() async throws {
        VoiceOverLanding.voiceOverRuns = { true }
    }

    override func tearDown() async throws {
        VoiceOverLanding.voiceOverRuns = savedVoiceOverRuns
    }

    // MARK: - A Window of Another Process

    /// The window Share… opens shows another process's view, whose text fields are not ours to see: a letter typed there
    /// starts and stops nothing (B209), whether that view has the keyboard or is the window's content. A reader keeps its
    /// keys whatever it shows, until such a view has the keyboard, and so does a sheet of ours with one deep inside it.
    func testAnotherProcesssViewKeepsItsKeys() throws {
        let saved = KeyboardShortcutManager.otherProcessViewClassName
        defer { KeyboardShortcutManager.otherProcessViewClassName = saved }
        KeyboardShortcutManager.otherProcessViewClassName = NSStringFromClass(StandInRemoteView.self)
        let (manager, posted) = makeManager("remote")
        let press = try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "k"))
        let remote = StandInRemoteView()
        let field = NSView()
        remote.addSubview(field)

        // The content of a sheet, and a view beneath it.
        for content in [remote, NSView()] {
            let sheet = makeShortcutSheet(on: makeShortcutWindow(.reader))
            sheet.contentView = content
            if content !== remote { content.addSubview(remote) }
            XCTAssertTrue(KeyboardShortcutManager.isPanelOrAlert(sheet))
            XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: sheet, firstResponder: field))
        }

        // In a reader, right under its content, it takes the keys only while the keyboard is in it.
        let reader = makeShortcutWindow(.reader)
        let content = NSView()
        reader.contentView = content
        content.addSubview(remote)
        XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: reader, firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.togglePlayback.rawValue])
        XCTAssertTrue(reader.makeFirstResponder(remote))
        XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: reader, firstResponder: remote))
        XCTAssertEqual(posted.names.count, 1)

        // Deep inside a sheet of ours it takes nothing.
        let sheet = makeShortcutSheet(on: makeShortcutWindow(.reader))
        var deep = NSView()
        sheet.contentView = deep
        for _ in 0..<3 {
            let child = NSView()
            deep.addSubview(child)
            deep = child
        }
        deep.addSubview(StandInRemoteView())
        XCTAssertFalse(KeyboardShortcutManager.isPanelOrAlert(sheet))
    }

    /// An Open panel is drawn by a process of its own, the one such view a test can show: the class that is looked for is
    /// macOS's, and the view is found where a window has it. Fails if Apple renames the class or puts the view deeper, naming
    /// what the panel holds.
    func testAnOpenPanelShowsAnotherProcesssView() throws {
        try TestMachine.skipUnlessGitHubRunner("It shows an Open panel")
        let panel = NSOpenPanel()
        panel.begin { _ in }
        defer { panel.cancel(nil) }
        let isFound = waitUntil(timeout: 20) { KeyboardShortcutManager.showsAnotherProcessView(panel) }

        /// The classes of `view` and the views in it, each set in by its depth.
        func classes(of view: NSView, depth: Int = 0) -> [String] {
            [String(repeating: " ", count: depth) + NSStringFromClass(type(of: view))]
                + view.subviews.flatMap { classes(of: $0, depth: depth + 1) }
        }
        XCTAssertNotNil(NSClassFromString(KeyboardShortcutManager.otherProcessViewClassName), "macOS has no such class")
        XCTAssertTrue(isFound, "the panel holds:\n" + (panel.contentView.map { classes(of: $0) } ?? []).joined(separator: "\n"))
    }

    /// The formatted text is a web view, whose page another process draws, and yet it is no such view: with the keyboard in a
    /// page that has loaded, the reader's keys act.
    func testTheFormattedTextLeavesTheReaderItsKeys() async throws {
        let page = FormattedTextPage(rules: nil)
        defer { page.takeDown() }
        let hasLoaded = await page.load("<p>One paragraph of the book.</p>")
        XCTAssertTrue(hasLoaded, "the page never loaded")
        XCTAssertTrue(page.window.makeFirstResponder(page.webView))
        XCTAssertFalse(KeyboardShortcutManager.showsAnotherProcessView(page.window), "in a window that isn't known for a reader's")

        page.window.identifier = NSUserInterfaceItemIdentifier("book-reader-AppWindow-1")
        let (manager, posted) = makeManager("formatted")
        for key in ["space", "k", "j", "l", "w"] {
            let press = try ShortcutKeyPresses.keyPress(of: KeyBinding(key: key))
            XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: page.window, firstResponder: page.window.firstResponder), key)
        }
        let actions: [ShortcutAction] = [.togglePlayback, .togglePlayback, .skipBackward, .skipForward, .whereAmI]
        XCTAssertEqual(posted.names, actions.map(\.rawValue))
    }

    // MARK: - The Keys That Wait

    /// The actions that play the open book, move in it, or show another in its place.
    private static let onTheOpenBook: Set<ShortcutAction> = [
        .togglePlayback, .releaseMediaControls, .skipForward, .skipBackward,
        .cycleForwardNavigationUnit, .cycleBackwardNavigationUnit,
        .goBack, .goForward, .nextHeading, .previousHeading, .goToPage, .goToSpokenPassage,
        .nextInReadingList, .previousInReadingList, .nextInFolder, .previousInFolder,
        .nextBookmark, .previousBookmark, .switchBookContent, .moveBetweenContentAndControls,
    ]

    /// Each key of theirs, one the user chose among them, acts in the reader, and does nothing in a sheet over it, in Headings,
    /// in Settings, or in the Record window.
    func testTheKeysOfTheOpenBookWaitBehindASheet() throws {
        XCTAssertEqual(Set(ShortcutAction.allCases.filter(\.needsTheOpenBook)), Self.onTheOpenBook)
        let (manager, posted) = makeManager("waiting")
        // Another key for Play / Pause, and one for each action without a key.
        var spare = "123456789".makeIterator()
        for action in ShortcutAction.allCases where action.needsTheOpenBook {
            guard action == .togglePlayback || manager.bindingsFor(action).isEmpty else { continue }
            manager.updateBindings(for: action, to: [KeyBinding(key: String(try XCTUnwrap(spare.next())), option: true)])
        }
        let reader = makeShortcutWindow(.reader)
        let without = [ShortcutWindowKind.readerSheet, .headings, .other, .recording].map { makeShortcutWindow($0) }
        var expected: [String] = []

        for action in Self.onTheOpenBook {
            for binding in manager.bindingsFor(action) {
                let press = try ShortcutKeyPresses.keyPress(of: binding.stroke)
                for window in without {
                    XCTAssertFalse(
                        manager.handleKeyEvent(press, keyWindow: window, firstResponder: nil), "\(action.rawValue) took \(binding.configText)"
                    )
                }
                XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: reader, firstResponder: nil), "\(action.rawValue) lost \(binding.configText)")
                expected.append(action.rawValue)
                XCTAssertEqual(posted.names, expected)
            }
        }
    }

    /// The other keys of a reader work in a sheet over it as before: the speed, a bookmark, what TextMouth says, and the keys
    /// that open the sheets and close them again.
    func testTheOtherKeysOfAReaderWorkInASheet() throws {
        let (manager, posted) = makeManager("working")
        let actions: [ShortcutAction] = [
            .increaseSpeed, .decreaseSpeed, .addBookmark, .whereAmI, .speakInfo, .goToLibrary,
            .showBookmarkList, .showHeadingList, .showSleepTimer,
        ]
        for kind in [ShortcutWindowKind.readerSheet, .headings] {
            let window = makeShortcutWindow(kind)
            for action in actions {
                let press = try ShortcutKeyPresses.keyPress(of: XCTUnwrap(manager.bindingsFor(action).first, action.rawValue))
                XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: window, firstResponder: nil), "\(action.rawValue) in \(kind)")
            }
        }
        XCTAssertEqual(posted.names, (actions + actions).map(\.rawValue))
    }

    // MARK: - Another Panel's Key

    /// A reader's window shows one sheet at a time: another panel's key opens that panel in place of the one that shows, and a
    /// panel's own key closes it. Until December 29, 2026 the second waited, unseen and unsaid, for the first to be closed. Book
    /// Settings, Export and Move to Library… may hold what isn't finished, so no key opens a panel while one of them shows.
    func testAnotherPanelsKeyTakesTheSheetsPlace() {
        let lists: [WritableKeyPath<ReaderPanels, Bool>] = [\.headings, \.bookmarks, \.sleepTimer, \.search]
        /// Which of the lists show, by their places in `lists`.
        func shown(_ panels: ReaderPanels) -> [Int] {
            lists.indices.filter { panels[keyPath: lists[$0]] }
        }
        for first in lists.indices {
            for second in lists.indices {
                var panels = ReaderPanels()
                panels.toggle(lists[first])
                XCTAssertEqual(shown(panels), [first])
                panels.toggle(lists[second])
                XCTAssertEqual(shown(panels), first == second ? [] : [second])
            }
            var open = ReaderPanels()
            open.toggle(lists[first])
            var (exporting, moving, inSettings) = (open, open, open)
            exporting.export = BookExportModel(books: [])
            moving.moveToLibrary = MoveToLibraryRequest(books: [])
            inSettings.toggle(\.bookSettings)
            XCTAssertTrue(inSettings.bookSettings)
            for var held in [exporting, moving, inSettings] {
                XCTAssertEqual(shown(held), [], "The list stayed under the sheet")
                held.toggle(lists[first])
                XCTAssertEqual(shown(held), [], "A list waits behind the sheet")
            }
        }
    }

    /// A dialog, such as Export's or Transcribe Audio's, takes a list's place too. While Book Settings or another dialog shows
    /// there is no room for it, and nothing waits (FU145).
    func testADialogTakesAListsPlaceButNoOtherDialogs() {
        for list in [\.headings, \.bookmarks, \.sleepTimer, \.search] as [WritableKeyPath<ReaderPanels, Bool>] {
            var panels = ReaderPanels()
            panels.toggle(list)
            XCTAssertTrue(panels.makeRoomForDialog())
            XCTAssertFalse(panels.isShowingAny, "The list stayed over the reader")
        }
        var (exporting, moving, inSettings) = (ReaderPanels(), ReaderPanels(), ReaderPanels())
        exporting.export = BookExportModel(books: [])
        moving.moveToLibrary = MoveToLibraryRequest(books: [])
        inSettings.bookSettings = true
        for var held in [exporting, moving, inSettings] {
            XCTAssertFalse(held.makeRoomForDialog())
            XCTAssertTrue(held.isShowingAny, "What isn't finished was closed")
        }
    }

    /// With no room for a dialog, Export… and the Book menu's transcription commands open nothing and say why. Until 0.6.21
    /// each said nothing, and its dialog came up unasked once the other had closed (FU145). No window is shown.
    func testADialogWithNoRoomSaysSo() throws {
        let reader = makeLongBookReader(parts: 1)
        defer { reader.close() }
        let transcription = TranscriptionPresenter()
        let export = Binding<BookExportModel?>(get: { nil }, set: { _ in XCTFail("Export… waits unseen") })
        let commands = ReaderBookCommandsSupport(
            viewModel: reader, exportModel: export, transcription: transcription, makesRoom: { false }
        )
        try withHostedView(Text("Reader").modifier(commands), until: { $0.window != nil }) { hosting in
            // The commands go to this window alone, never to one of the app that runs the tests.
            let window = try XCTUnwrap(hosting.window)
            reader.hostWindow = window
            for name in [
                .exportBooks, .transcribeBookAudio, .attachBookTranscript, .cleanUpBookTranscript, .deleteBookTranscript,
            ] as [Notification.Name] {
                let said = recordingAnnouncementsAsHeard { heard in
                    // Sent again until it is answered, since the view may only just have come up.
                    _ = waitUntil(timeout: 10) {
                        if heard.announcements.isEmpty { Self.send(name, to: window) }
                        return !heard.announcements.isEmpty
                    }
                }
                XCTAssertEqual(said.announcements.map(\.message), ["Close this first."], name.rawValue)
            }
            XCTAssertFalse(waitUntil(timeout: 0.5) { transcription.isShowingAny }, "A dialog waits unseen")
        }
    }

    /// What Export… met once the page had given its selection, and what was over the reader by then.
    private final class LateExport {
        var isCovered = true
        var opened = 0
    }

    /// Formatted text gives Export… its selection a moment after the command. Whatever the listener has opened by then, a list
    /// or a dialog, stays as it is, and Export says why it doesn't come; with nothing over the reader it opens (B446). No
    /// window is shown.
    func testExportLeavesWhatOpenedBeforeTheSelectionArrived() async throws {
        let reader = makeLongBookReader(parts: 1)
        let page = FormattedTextHost(chapters: reader.content?.chapters ?? [])
        let settings = reader.settingsViewModel
        let before = settings.bookContentMode
        defer {
            settings.bookContentMode = before
            page.takeDown()
            reader.close()
        }
        settings.bookContentMode = .formatted
        reader.formattedText = page.coordinator
        let isShown = await page.load(ReaderSpokenPlace(chapterIndex: 0, offset: 0))
        XCTAssertTrue(isShown)
        let export = LateExport()
        let commands = ReaderBookCommandsSupport(
            viewModel: reader,
            exportModel: Binding(get: { nil }, set: { if $0 != nil { export.opened += 1 } }),
            transcription: TranscriptionPresenter(), isCovered: { export.isCovered }
        )
        let window = SilentTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 450, height: 600), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "Reader"
        let hosting = NSHostingView(rootView: Text("Reader").modifier(commands))
        window.contentView = hosting
        defer { window.close() }
        reader.hostWindow = window

        let said = await recordingAnnouncementsAsHeardWhileAwaiting { heard in
            // Sent again until it is answered, since the view may only just have come up.
            _ = await page.wait(10) {
                hosting.layoutSubtreeIfNeeded()
                if heard.announcements.isEmpty { Self.send(.exportBooks, to: window) }
                return !heard.announcements.isEmpty
            }
            // The answers to what was sent again come too.
            try? await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertEqual(Set(said.announcements.map(\.message)), ["Close this first."])
        XCTAssertEqual(export.opened, 0, "Export opened over what is newer")

        export.isCovered = false
        Self.send(.exportBooks, to: window)
        let hasOpened = await page.wait(10) { export.opened == 1 }
        XCTAssertTrue(hasOpened, "Export never opened")
    }

    /// Sends a menu's command to the reader in `window`, as its key would.
    private static func send(_ command: Notification.Name, to window: NSWindow) {
        NotificationCenter.default.post(name: command, object: nil, userInfo: ["sourceWindow": window])
    }

    /// What a reader's window shows its panels over, and where their keys and the Book menu's commands arrive.
    private struct PanelHost: View {
        let reader: ReaderViewModel
        @State private var panels = ReaderPanels()
        @ObservedObject var transcription: TranscriptionPresenter

        var body: some View {
            Color.clear.frame(width: 700, height: 700)
                .modifier(ReaderBookCommandsSupport(
                    viewModel: reader, exportModel: $panels.export, transcription: transcription,
                    makesRoom: { !transcription.isShowingAny && panels.makeRoomForDialog() },
                    isCovered: { transcription.isShowingAny || panels.isShowingAny }
                ))
                .modifier(ReaderPanelSheets(viewModel: reader, panels: $panels))
                .modifier(ReaderPanelCommands(viewModel: reader, panels: $panels, isCovered: { transcription.isShowingAny }))
        }
    }

    /// On screen, the key of each panel, pressed in the sheet of another, puts that panel in its place, by the sheet's own title;
    /// pressed again it closes the panel, and nothing else comes up. `FormattedTextTreeMacUITests` does it in the app itself.
    func testASecondPanelsKeyShowsItInPlaceOfTheFirst() throws {
        try TestMachine.skipUnlessGitHubRunner("It shows sheets")
        let reader = makeLongBookReader(parts: 1)
        defer { reader.close() }
        let keys = KeyboardShortcutManager(userDefaults: makeSandboxedPreferences("sheet-keys-panels"), installsEventMonitor: false)
        let transcription = TranscriptionPresenter()
        let host = PanelHost(reader: reader, transcription: transcription)
        try withHostedView(host, size: NSSize(width: 700, height: 700), until: { _ in true }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            window.identifier = NSUserInterfaceItemIdentifier("book-reader-AppWindow-1")
            window.orderFrontRegardless()
            reader.hostWindow = window
            /// Presses the key of `action` where a listener's would arrive: in the sheet, once one shows.
            @MainActor func press(_ action: ShortcutAction) throws {
                let key = try ShortcutKeyPresses.keyPress(of: XCTUnwrap(keys.bindingsFor(action).first, action.rawValue))
                XCTAssertTrue(keys.handleKeyEvent(key, keyWindow: window.attachedSheet ?? window, firstResponder: nil), action.rawValue)
            }
            /// Whether the sheet that shows has `title`.
            @MainActor func shows(_ title: String?) -> Bool {
                guard let title, let sheet = window.attachedSheet?.contentView else { return false }
                return clientElements(in: sheet).contains {
                    ["AXHeading", "AXStaticText"].contains($0.role) && $0.spokenTexts.contains(title)
                }
            }
            /// The title of the sheet that shows, one of the panels'; nil with none.
            @MainActor func title() -> String? {
                [HeadingNavigatorView.sheetTitle, BookmarkPanelView.title, SleepTimerView.title].first { shows($0) }
            }
            for (action, panel) in [
                (.showHeadingList, HeadingNavigatorView.sheetTitle), (.showBookmarkList, BookmarkPanelView.title),
                (.showSleepTimer, SleepTimerView.title), (.showHeadingList, HeadingNavigatorView.sheetTitle),
            ] as [(ShortcutAction, String)] {
                try press(action)
                XCTAssertTrue(waitUntil(timeout: 10) { title() == panel }, "\(panel) never came up; the sheet is \(title() ?? "none")")
            }
            try press(.showHeadingList)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "Headings stayed")
            XCTAssertFalse(waitUntil(timeout: 1) { window.attachedSheet != nil }, "A sheet came up by itself")

            // Transcribe Audio… takes a list's place as well: for a text book its sheet says why it can't (FU145).
            try press(.showBookmarkList)
            XCTAssertTrue(waitUntil(timeout: 10) { title() == BookmarkPanelView.title }, "Bookmarks never came up")
            Self.send(.transcribeBookAudio, to: window)
            XCTAssertTrue(waitUntil(timeout: 10) { shows(transcription.sheet?.heading) }, "Transcribe Audio… never came up")
            transcription.sheet = nil
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "The dialog stayed")
            XCTAssertFalse(waitUntil(timeout: 1) { window.attachedSheet != nil }, "Bookmarks came back")
        }
    }

    // MARK: - Space

    /// In a sheet Space presses the button VoiceOver is on, once however long it is held, whatever Play / Pause's keys are. On
    /// anything else it does nothing. Where VoiceOver isn't on anything in the sheet, where a field has the keyboard, and in an
    /// alert, it goes on to the control with the keyboard; and in the reader it plays.
    func testSpaceInASheetIsForTheButtonVoiceOverIsOn() throws {
        let (manager, posted) = makeManager("space")
        let window = makeShortcutWindow(.reader)
        let sheet = makeShortcutSheet(on: window)
        let button = CountingButton(in: sheet), beneath = CountingButton(in: window)
        let words = NSTextField(labelWithString: "New Timer")
        sheet.contentView?.addSubview(words)
        /// Presses Space in `keyWindow`; returns whether TextMouth took it.
        func space(in keyWindow: NSWindow, from responder: NSResponder? = nil, isRepeat: Bool = false) throws -> Bool {
            let press = try ShortcutKeyPresses.keyDown(keyCode: 49, characters: " ", modifiers: [], isRepeat: isRepeat)
            return manager.handleKeyEvent(press, keyWindow: keyWindow, firstResponder: responder)
        }

        XCTAssertFalse(try space(in: sheet), "VoiceOver is nowhere in the sheet yet")
        VoiceOverLanding.shared.voiceOverLanded(on: button)
        XCTAssertTrue(try space(in: sheet))
        XCTAssertTrue(try space(in: sheet, isRepeat: true))
        XCTAssertEqual(button.presses, 1)
        XCTAssertFalse(try space(in: sheet, from: NSTextView()), "The field lost its space")
        let report = NSTextView()
        report.isEditable = false
        XCTAssertTrue(try space(in: sheet, from: report), "Text that is only read kept the key")
        XCTAssertEqual(button.presses, 2)
        XCTAssertFalse(try space(in: makeShortcutAlert(over: window)), "The alert lost its Space")
        manager.updateBindings(for: .togglePlayback, to: [KeyBinding(key: "p")])
        XCTAssertTrue(try space(in: sheet))
        XCTAssertEqual(button.presses, 3)

        VoiceOverLanding.shared.voiceOverLanded(on: words)
        XCTAssertTrue(try space(in: sheet))
        VoiceOverLanding.shared.voiceOverLanded(on: beneath)
        XCTAssertFalse(try space(in: sheet), "VoiceOver is in the window beneath")
        VoiceOverLanding.shared.voiceOverLanded(on: button)
        VoiceOverLanding.voiceOverRuns = { false }
        XCTAssertFalse(try space(in: sheet), "VoiceOver is off")
        XCTAssertEqual([button.presses, beneath.presses], [3, 0])
        XCTAssertEqual(posted.names, [])

        VoiceOverLanding.voiceOverRuns = { true }
        manager.resetToDefault(.togglePlayback)
        VoiceOverLanding.shared.voiceOverLanded(on: beneath)
        XCTAssertTrue(try space(in: window))
        XCTAssertEqual(posted.names, [ShortcutAction.togglePlayback.rawValue])
        XCTAssertEqual(beneath.presses, 0)
    }

    /// As a book opens, a key that a shortcut takes, such as Space to play, leaves VoiceOver on its way to Play. Any other ends the
    /// way, since the listener has begun: a letter, a key that moves in the window, one for a menu, and any while the Shortcuts tab
    /// records. `VoiceOverLanding` hears of them all from the shortcuts' monitor alone.
    func testOnlyAKeyThatNoShortcutTakesEndsVoiceOversWayToPlay() throws {
        let savedFront = VoiceOverLanding.isFront, savedMover = VoiceOverLanding.keyboardMover
        defer {
            VoiceOverLanding.isFront = savedFront
            VoiceOverLanding.keyboardMover = savedMover
        }
        VoiceOverLanding.isFront = { _ in true }
        let (manager, posted) = makeManager("way-to-play")
        let recorder = NSObject()
        let keys: [(key: KeyBinding, isRecording: Bool, isShortcut: Bool)] = [
            (.space, false, true), (KeyBinding(key: "z"), false, false), (KeyBinding(key: "tab"), false, false),
            (KeyBinding(key: "escape"), false, false), (KeyBinding(key: "w", command: true), false, false), (.space, true, false),
        ]
        for (key, isRecording, isShortcut) in keys {
            if isRecording { manager.recordingStarted(by: recorder) }
            let window = makeShortcutWindow(.reader)
            let play = NSButton(), toolbar = NSButton()
            play.setAccessibilityIdentifier(voiceOverFocusID)
            let content = NSView()
            content.addSubview(play)
            content.addSubview(toolbar)
            window.contentView = content
            defer { window.contentView = nil }
            var led = 0
            VoiceOverLanding.keyboardMover = { _, _ in led += 1 }
            VoiceOverLanding.shared.markedElementAppeared(in: window, windowRemembers: true)
            XCTAssertEqual(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: key), before: nil, in: window), isShortcut, key.key)
            VoiceOverLanding.shared.voiceOverLanded(on: toolbar)
            XCTAssertEqual(led, isShortcut ? 1 : 0, "How often the keyboard went to Play after \(key.key), recording: \(isRecording)")
            VoiceOverLanding.shared.voiceOverLanded(on: play)
        }
        XCTAssertEqual(posted.names, [ShortcutAction.togglePlayback.rawValue])
    }

    /// On the way from the book's text to Play, which the listener asked for by Control-Tab, no key ends it but one that takes the
    /// keyboard elsewhere, as Tab may: a click does.
    func testAKeyThatDoesNothingLeavesTheWayFromTheTextToPlay() throws {
        let savedFront = VoiceOverLanding.isFront, savedMover = VoiceOverLanding.keyboardMover
        defer {
            VoiceOverLanding.isFront = savedFront
            VoiceOverLanding.keyboardMover = savedMover
        }
        VoiceOverLanding.isFront = { _ in true }
        let (manager, posted) = makeManager("out-of-the-text")
        for (key, movesKeyboard) in [(KeyBinding.space, false), (KeyBinding(key: "escape"), false), (KeyBinding(key: "tab"), true)] {
            let window = makeShortcutWindow(.reader)
            let play = NSButton(), toolbar = NSButton()
            play.setAccessibilityIdentifier(voiceOverFocusID)
            let content = NSView()
            content.addSubview(play)
            content.addSubview(toolbar)
            window.contentView = content
            defer { window.contentView = nil }
            var led = 0
            VoiceOverLanding.keyboardMover = { _, _ in led += 1 }
            VoiceOverLanding.shared.markedElementAppeared(in: window, windowRemembers: true)
            VoiceOverLanding.shared.voiceOverLanded(on: play)
            XCTAssertTrue(VoiceOverLanding.shared.moveToMarkedElement(in: window, leavesText: true))
            _ = manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: key), before: nil, in: window)
            if movesKeyboard { XCTAssertTrue(window.makeFirstResponder(toolbar)) }
            XCTAssertEqual(led, 0, "The keyboard did not wait after \(key.key)")
            XCTAssertEqual(waitUntil(timeout: VoiceOverLanding.keyboardDelay + 0.5) { led == 1 }, !movesKeyboard, key.key)
            VoiceOverLanding.shared.voiceOverLanded(on: play)
        }
        XCTAssertEqual(posted.names, [ShortcutAction.togglePlayback.rawValue])
    }

    /// Space on the button VoiceOver came to first in a sheet ends its way to the marked one: it isn't asked there a second time,
    /// away from the button in hand. The marked one is no view, as SwiftUI's are, so that it doesn't wait for the keyboard.
    func testSpaceOnASheetsButtonEndsVoiceOversWayToAnother() throws {
        let savedFront = VoiceOverLanding.isFront, savedMover = VoiceOverLanding.mover
        defer {
            VoiceOverLanding.isFront = savedFront
            VoiceOverLanding.mover = savedMover
        }
        VoiceOverLanding.isFront = { _ in true }
        var asked = 0
        VoiceOverLanding.mover = { _, _ in asked += 1 }
        let (manager, posted) = makeManager("way-in-a-sheet")
        for isPressed in [false, true] {
            let sheet = makeShortcutSheet(on: makeShortcutWindow(.reader))
            let button = CountingButton(in: sheet), marked = NSAccessibilityElement()
            marked.setAccessibilityIdentifier(voiceOverFocusID)
            marked.setAccessibilityParent(sheet.contentView)
            sheet.contentView?.setAccessibilityChildren([marked])
            asked = 0
            VoiceOverLanding.shared.markedElementAppeared(in: sheet)
            VoiceOverLanding.shared.voiceOverLanded(on: button)
            XCTAssertEqual(asked, 1, "VoiceOver wasn't asked to the marked button")
            if isPressed {
                XCTAssertTrue(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: .space), before: nil, in: sheet))
            }
            let isAskedAgain = waitUntil(timeout: VoiceOverArrival.macRetryDelay + 0.5) { asked == 2 }
            XCTAssertEqual(isAskedAgain, !isPressed, "Space was pressed: \(isPressed)")
            XCTAssertEqual(button.presses, isPressed ? 1 : 0)
        }
        XCTAssertEqual(posted.names, [])
    }

    /// The user's own case: Space on "10 minutes" sets that timer, and the reader hears nothing of the key.
    func testSpaceSetsTheTimerVoiceOverIsOn() throws {
        let (manager, posted) = makeManager("timer")
        let reader = makeLongBookReader(parts: 1)
        defer { reader.close() }
        let timer = reader.sleepTimerService
        defer { timer.stop() }
        let sheet = makeShortcutSheet(on: makeShortcutWindow(.reader))
        let hosting = host(SleepTimerView(viewModel: reader, sleepTimerService: timer, onClose: {}, autoClose: false), in: sheet)
        defer { sheet.contentView = nil }

        // The first choice, where VoiceOver lands as the sheet opens.
        XCTAssertTrue(waitUntil(timeout: 10) { !clientElements(in: hosting).isEmpty && VoiceOverLanding.markedElement(in: sheet) != nil })
        let tenMinutes = try XCTUnwrap(VoiceOverLanding.markedElement(in: sheet) as? NSObject)
        VoiceOverLanding.shared.voiceOverLanded(on: tenMinutes)
        XCTAssertNil(timer.duration)
        XCTAssertTrue(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: .space), keyWindow: sheet, firstResponder: nil))
        XCTAssertTrue(waitUntil(timeout: 10) { timer.duration == .minutes(10) }, "Space set \(String(describing: timer.duration))")
        XCTAssertEqual(posted.names, [])
    }

    /// A panel drawn in the reader's window, such as Go to Percent, has Space for its own buttons too. Beside it the book is in
    /// front, and Space plays it.
    func testSpaceOnAPanelInTheWindowPressesThePanelsButton() throws {
        let (manager, posted) = makeManager("panel")
        let reader = makeLongBookReader(parts: 1)
        defer { reader.close() }
        let window = makeShortcutWindow(.reader)
        var cancelled = 0, beside = 0
        let hosting = host(VStack {
            JumpToPercentPanel(viewModel: reader, onJump: { _ in }, onCancel: { cancelled += 1 })
            Button("Beside the panel") { beside += 1 }
        }, in: window)
        defer { window.contentView = nil }
        /// Presses Space with VoiceOver on the button `name`; returns whether TextMouth took it.
        @MainActor func space(on name: String) throws -> Bool {
            XCTAssertTrue(waitUntil(timeout: 10) { !clientElements(in: hosting).isEmpty && self.appElement(called: name, under: hosting) != nil }, name)
            VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(appElement(called: name, under: hosting)))
            return manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: .space), keyWindow: window, firstResponder: nil)
        }

        XCTAssertTrue(try space(on: CommonWording.cancel))
        XCTAssertTrue(waitUntil(timeout: 10) { cancelled == 1 }, "Space didn't press Cancel")
        XCTAssertEqual(posted.names, [])
        XCTAssertTrue(try space(on: "Beside the panel"))
        XCTAssertEqual(posted.names, [ShortcutAction.togglePlayback.rawValue])
        XCTAssertEqual([cancelled, beside], [1, 0])
    }

    // MARK: - Headings' Own Key

    /// Control-C, Current Heading's key (FR120).
    private static let controlC = KeyBinding(key: "c", control: true)

    /// Control-C is Current Heading's in Headings alone (FR119, FR120): no other window takes it, the audio editor included,
    /// where C, Shift-C and Command-C are the editor's.
    func testControlCWorksInHeadingsAlone() throws {
        let (manager, posted) = makeManager("current-heading")
        XCTAssertEqual(manager.bindingsFor(.goToCurrentHeading), [Self.controlC])
        let press = try ShortcutKeyPresses.keyPress(of: Self.controlC)
        XCTAssertEqual(press.characters, "\u{3}", "the keyboard gives Control-C as a control character")
        for kind in ShortcutWindowKind.allCases {
            let isTaken = manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(kind), firstResponder: nil)
            XCTAssertEqual(isTaken, kind == .headings, "\(kind)")
        }
        // A long book's list, or a button of the sheet, has the keyboard.
        let headings = makeShortcutWindow(.headings)
        for responder in [NSTableView(), NSButton()] {
            XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: headings, firstResponder: responder), "\(type(of: responder))")
        }
        XCTAssertEqual(posted.names, Array(repeating: ShortcutAction.goToCurrentHeading.rawValue, count: 3))
    }

    /// In Headings, VoiceOver's Quick Nav has the letters (FR120): C alone is free there, and no action of that list alone has a
    /// letter alone by default. The keypad's Enter, whose character is Control-C's, stays the sheet's own.
    func testHeadingsLeavesTheLettersToQuickNav() throws {
        let (manager, posted) = makeManager("quick-nav")
        let headings = makeShortcutWindow(.headings)
        let presses = [
            try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "c")),
            try ShortcutKeyPresses.keyDown(keyCode: 76, characters: "\u{3}", modifiers: [.numericPad]),
        ]
        for press in presses {
            XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: headings, firstResponder: nil), "key code \(press.keyCode)")
        }
        XCTAssertEqual(posted.names, [])
        for action in ShortcutAction.allCases where action.defaultScope == .headings {
            XCTAssertFalse(manager.bindingsFor(action).contains(where: \.isLetterAlone), action.rawValue)
        }
    }

    /// Control-C reaches a listener who never chose a key for Current Heading, whose config.json still names 0.6.11's C. One who
    /// did, C itself included, keeps it, and C goes on working (FR120).
    func testTheMoveToControlCLeavesAChosenKeyAlone() throws {
        let from0611 = ShortcutEdits().adopting([.goToCurrentHeading: "default in the headings list: c"]).edits
        XCTAssertEqual(from0611, ShortcutEdits())
        XCTAssertEqual(
            from0611.listings(defaults: ShortcutAction.defaultBindings)[.goToCurrentHeading], "default in the headings list: control+c"
        )

        let ownC = KeyBinding(key: "c")
        let (manager, posted) = makeManager("own-c", edits: ShortcutEdits([.goToCurrentHeading: [ownC]]))
        let headings = makeShortcutWindow(.headings)
        XCTAssertEqual(manager.bindingsFor(.goToCurrentHeading), [ownC])
        XCTAssertFalse(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: Self.controlC), keyWindow: headings, firstResponder: nil))
        XCTAssertTrue(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: ownC), keyWindow: headings, firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.goToCurrentHeading.rawValue])
    }

    /// A listener who took the key away from Current Heading isn't given another (FR120).
    func testTheMoveToControlCGivesNoKeyBackThatWasRemoved() throws {
        let (manager, posted) = makeManager("removed", edits: ShortcutEdits([.goToCurrentHeading: []]))
        let headings = makeShortcutWindow(.headings)
        for key in [KeyBinding(key: "c"), Self.controlC] {
            XCTAssertFalse(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: key), keyWindow: headings, firstResponder: nil), key.configText)
        }
        XCTAssertEqual(posted.names, [])
        XCTAssertEqual(row(of: .goToCurrentHeading, in: manager), "Current Heading: No shortcut. Works in the headings list. Edited.")
    }

    /// Current Heading had no key in 0.6.11 where the listener had given C to an action that works in Headings too. That action
    /// keeps C, and Current Heading has a key again (FR120).
    func testAnActionThatHadTakenCKeepsItAndCurrentHeadingHasControlC() throws {
        let ownC = KeyBinding(key: "c")
        let (manager, posted) = makeManager("c-elsewhere", edits: ShortcutEdits([.whereAmI: [ownC]]))
        let headings = makeShortcutWindow(.headings)
        for key in [ownC, Self.controlC] {
            XCTAssertTrue(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: key), keyWindow: headings, firstResponder: nil), key.configText)
        }
        XCTAssertEqual(posted.names, [ShortcutAction.whereAmI, .goToCurrentHeading].map(\.rawValue))
        XCTAssertEqual(row(of: .goToCurrentHeading, in: manager), "Current Heading: Control + C. Works in the headings list.")
    }

    /// A listener who gave Control-C to another action keeps it there (FR120). Where that action works in Headings too, Current
    /// Heading goes without a key, and its row in Settings says which action has it. Where it doesn't, each has its own.
    func testAControlCChosenForAnotherActionStaysThere() throws {
        let press = try ShortcutKeyPresses.keyPress(of: Self.controlC)
        let (manager, posted) = makeManager("own-control-c", edits: ShortcutEdits([.whereAmI: [Self.controlC]]))
        let headings = makeShortcutWindow(.headings)
        XCTAssertEqual(manager.bindingsFor(.whereAmI), [Self.controlC])
        XCTAssertEqual(manager.bindingsFor(.goToCurrentHeading), [])
        XCTAssertEqual(
            row(of: .goToCurrentHeading, in: manager),
            "Current Heading: No shortcut. Works in the headings list. Where Am I? has its default, Control + C."
        )
        XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: headings, firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.whereAmI.rawValue])

        // Play / Pause waits while a sheet covers the book, so its Control-C and Headings' never meet.
        let (playing, heard) = makeManager("playing-control-c", edits: ShortcutEdits([.togglePlayback: [Self.controlC]]))
        XCTAssertTrue(playing.handleKeyEvent(press, keyWindow: makeShortcutWindow(.reader), firstResponder: nil))
        XCTAssertTrue(playing.handleKeyEvent(press, keyWindow: headings, firstResponder: nil))
        XCTAssertEqual(heard.names, [ShortcutAction.togglePlayback, .goToCurrentHeading].map(\.rawValue))
    }

    /// The Headings sheet is told from a reader's other sheets, its button names the key, and the key brings VoiceOver to the
    /// heading being read, where the book has got to since the sheet opened.
    func testControlCFindsTheHeadingBeingRead() throws {
        // The sheet listens where the app posts.
        let manager = KeyboardShortcutManager(userDefaults: makeSandboxedPreferences("sheet-keys-posting"), installsEventMonitor: false)
        let window = makeShortcutWindow(.reader)
        let sheet = makeShortcutSheet(on: window)
        let reader = makeLongBookReader(parts: 2, openAt: 3)
        defer { reader.close() }
        reader.hostWindow = window
        let hosting = host(HeadingNavigatorView(viewModel: reader), in: sheet)
        defer { sheet.contentView = nil }
        XCTAssertTrue(waitUntil(timeout: 10) { KeyboardShortcutManager.windowKind(ofKeyWindow: sheet) == .headings })
        XCTAssertTrue(waitUntil(timeout: 10) { clientControls(in: hosting).contains { $0.label == HeadingNavigatorView.currentHeadingTitle } })
        let button = clientControls(in: hosting).first { $0.label == HeadingNavigatorView.currentHeadingTitle }
        XCTAssertEqual(button?.accessibilityHelp(), "Finds the heading being read in this list. Shortcut: Control + C.")

        // A missing heading should fail this test and leave the host running (Q86).
        let heading = try XCTUnwrap(reader.headings.dropFirst(150).first, "Page 50 of part 2 is missing")
        reader.navigateToHeading(heading)
        XCTAssertTrue(waitUntil(timeout: 10) { reader.currentChapterIndex == 1 })
        // The sheet hears of the book's place a turn later.
        settle(hosting, seconds: 0.3)
        let press = try ShortcutKeyPresses.keyPress(of: Self.controlC)
        XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: sheet, firstResponder: nil))
        let isBroughtThere = waitUntil(timeout: 10) {
            // A window that is never shown lays nothing out by itself.
            hosting.layoutSubtreeIfNeeded()
            return self.markedLabel(in: sheet)?.hasPrefix("Page 50 of part 2") == true
        }
        XCTAssertTrue(isBroughtThere, "VoiceOver goes to \(markedLabel(in: sheet) ?? "nothing")")
    }

    // MARK: - VoiceOver's Way Back

    /// Bookmarks and Search in Book see VoiceOver back to where it stood as they close, also when a bookmark was pressed, as Headings does.
    /// From a text, which can't have the keyboard, macOS alone brings it to the control beside (FU102).
    func testBookmarksAndSearchSeeVoiceOverBack() throws {
        try checkReturns(afterPage: false)
    }

    /// Bring a previous reader's page to VoiceOver immediately before the four cases (Q84).
    func testBookmarksAndSearchSeeVoiceOverBackAfterAPage() throws {
        try checkReturns(afterPage: true)
    }

    /// Force one earlier state at a time, independently of the order of the other tests.
    private func checkReturns(afterPage: Bool) throws {
        let (front, mover, now) = (VoiceOverLanding.isFront, VoiceOverLanding.mover, VoiceOverLanding.now)
        defer { (VoiceOverLanding.isFront, VoiceOverLanding.mover, VoiceOverLanding.now) = (front, mover, now) }
        VoiceOverLanding.isFront = { _ in true }
        var sent: [ObjectIdentifier] = []
        VoiceOverLanding.mover = { target, _ in sent.append(ObjectIdentifier(target as AnyObject)) }

        let reader = makeLongBookReader(parts: 2, bookmarks: 5), empty = makeLongBookReader(parts: 2)
        defer { [reader, empty].forEach { $0.close() } }
        let search = BookSearchView(
            chapterTexts: ["The ferry left at noon."], chapterTitles: ["Crossings"], headings: [], bookTitle: "Ferry Timetables",
            totalCharacterCount: 23, totalWordCount: 5, currentWPM: 200, announce: { _ in }, onNavigate: { _, _ in }
        )
        let fourth = try XCTUnwrap(reader.bookmarks.dropFirst(3).first)
        let cases = [
            ("Bookmarks", AnyView(BookmarkPanelView(viewModel: reader)), nil), ("no bookmarks", AnyView(BookmarkPanelView(viewModel: empty)), nil),
            ("Search in Book", AnyView(search), nil), ("a pressed bookmark", AnyView(BookmarkPanelView(viewModel: reader)), fourth),
        ] as [(String, AnyView, Bookmark?)]

        let landing = VoiceOverLanding.shared
        let previous = makeShortcutWindow(.reader)
        landing.start()
        if afterPage {
            // Freeze the interval in which AppKit can name any element for a paragraph.
            VoiceOverLanding.now = { 0 }
            landing.voiceOverComes(into: try XCTUnwrap(previous.contentView))
        }
        // Offscreen windows never exchange the keys. Give the landing observer the same
        // end of the previous page's claim on landings that it sees on screen (B287).
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: previous)

        for (name, view, pressed) in cases {
            let window = makeShortcutWindow(.reader), sheet = makeShortcutSheet(on: window)
            let speed = NSTextField(labelWithString: "200 words per minute"), beside = CountingButton(in: window)
            window.contentView?.addSubview(speed)
            landing.voiceOverLanded(on: speed)
            XCTAssertTrue(landing.element(in: window) === speed, "\(name) missed the speed label")
            landing.sheetBegins(over: window)
            // Give the sheet an earlier arrival that requests no return. The real
            // panel registers its own return on the next turn, as it counts its mark.
            if !afterPage { landing.markedElementAppeared(in: sheet) }
            let before = landing.arrivalCount(of: sheet)
            let hosting = host(view, in: sheet)
            defer { sheet.contentView = nil }
            XCTAssertTrue(waitUntil(timeout: 10) { landing.arrivalCount(of: sheet) > before }, "\(name) never opened")
            // Until VoiceOver has been in the sheet, it counts as still on the speed's text, and nothing is to be asked.
            landing.voiceOverLanded(on: hosting)
            XCTAssertTrue(landing.element(in: sheet) === hosting, "\(name) missed the sheet")

            if let pressed {
                let label = BookmarkPanelView(viewModel: reader).bookmarkRow(for: pressed).bookmarkAccessibilityLabel
                /// The bookmark's group, once the list has it.
                @MainActor func group() -> ClientControl? {
                    clientElements(in: hosting).first { $0.role == "AXGroup" && $0.accessibilityLabel() == label }
                }
                XCTAssertTrue(waitUntil(timeout: 10) { group() != nil }, name)
                XCTAssertEqual(group()?.perform(kAXPressAction), true, name)
                XCTAssertTrue(waitUntil(timeout: 10) { reader.currentCharacterOffset == pressed.characterOffset }, name)
            }
            sent = []
            landing.sheetEnded(over: window)
            landing.voiceOverLanded(on: beside)
            XCTAssertEqual(sent, [ObjectIdentifier(speed)], name)
        }
    }

    // MARK: - Helpers

    /// A shortcut manager with the default keys, or with those a listener changed in `edits`, and what it posts.
    private func makeManager(
        _ label: String, edits: ShortcutEdits = ShortcutEdits()
    ) -> (manager: KeyboardShortcutManager, posted: PostedShortcutActions) {
        let center = NotificationCenter()
        let store = makeSandboxedPreferences("sheet-keys-\(label)")
        if edits != ShortcutEdits() { KeyboardShortcutManager.editsPreference.write(edits, to: store) }
        return (KeyboardShortcutManager(userDefaults: store, installsEventMonitor: false, notificationCenter: center), PostedShortcutActions(on: center))
    }

    /// What VoiceOver says of `action`'s row in the Shortcuts tab.
    private func row(of action: ShortcutAction, in manager: KeyboardShortcutManager) -> String {
        ShortcutsSettingsWording.rowLabel(
            for: action, keys: manager.bindingsFor(action), isEdited: manager.isEdited(action),
            defaultsHeldElsewhere: manager.defaultKeysHeldElsewhere(for: action), worksIn: manager.scope(of: action)
        )
    }

    /// Shows `view` in `sheet`, which is never on the screen.
    private func host(_ view: some View, in sheet: NSWindow) -> NSView {
        let hosting = NSHostingView(rootView: view.frame(width: 550, height: 500))
        sheet.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        return hosting
    }

    /// The name of the element in `sheet` that VoiceOver is brought to.
    private func markedLabel(in sheet: NSWindow) -> String? {
        (VoiceOverLanding.markedElement(in: sheet) as AnyObject?)?.accessibilityLabel?()
    }
}

/// An AppKit button in a window of a test's own, which counts its presses.
private final class CountingButton: NSButton {
    /// How often it was pressed.
    private(set) var presses = 0

    /// A button in `window`.
    init(in window: NSWindow) {
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        title = "10 minutes"
        target = self
        action = #selector(press)
        window.contentView?.addSubview(self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    @objc private func press() { presses += 1 }
}

/// Stands for AppKit's view of another process, which a test cannot make. Not private: a release build keeps no record of a
/// private class that nothing looks for, and then its name finds no class.
final class StandInRemoteView: NSView {
    override var acceptsFirstResponder: Bool { true }
}
