import AppKit
import Combine
import SwiftUI
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The Mac's commands of FR78's phase 1: Control-Tab between Book content
/// and the playback controls, Go to Spoken Passage, and the View menu's Show
/// Text As. Their actions and keys, the rule of each as a plain function,
/// the menu's choice, and, in a hosted web view driven with made-up places,
/// where focus goes. The iPhone's two ways through the shared coordinator
/// are here too, since the Mac's web view runs the same page: VoiceOver's
/// place told by a point, and a paragraph activated by plain clicks. No
/// reader is made, and nothing speaks.
@MainActor
final class FormattedTextCommandsTests: XCTestCase {
    private typealias Fixtures = FormattedTextFixtures

    /// Control-Tab and Control-Shift-Tab.
    private let controlTab = KeyBinding(key: "tab", control: true)
    private let controlShiftTab = KeyBinding(key: "tab", shift: true, control: true)

    /// A place in chapter `chapter`.
    private func place(_ offset: Int, chapter: Int = 0) -> ReaderSpokenPlace {
        ReaderSpokenPlace(chapterIndex: chapter, offset: offset)
    }

    // MARK: - The Actions

    /// Move Between Book Content and Playback Controls: its name, group,
    /// notification, its two keys (Control-Tab and Control-Shift-Tab, which
    /// no system command has), and the reader windows it works in.
    func testTheMovingAction() {
        let action = ShortcutAction.moveBetweenContentAndControls
        XCTAssertEqual(action.rawValue, "Move Between Book Content and Playback Controls")
        XCTAssertEqual(action.title, "Move Between Book Content and Playback Controls")
        XCTAssertEqual(action.category, "Panels")
        XCTAssertEqual(action.notificationName, .moveBetweenContentAndControls)
        XCTAssertEqual(ShortcutAction.defaultBindings[action], [controlTab, controlShiftTab])
        XCTAssertEqual(KeyBinding.contentAndControlsKeys, [controlTab, controlShiftTab])
        XCTAssertEqual(action.defaultScope, .reader)
        XCTAssertFalse(action.isKeyEquivalent)
        XCTAssertNil(controlTab.systemCommand)
        XCTAssertNil(controlShiftTab.systemCommand)
        // No other action's default key is either of them.
        for (other, bindings) in ShortcutAction.defaultBindings where other != action {
            XCTAssertFalse(bindings.contains(controlTab) || bindings.contains(controlShiftTab), other.rawValue)
        }
    }

    /// Go to Spoken Passage: its name, group, notification, and the reader
    /// windows it works in; it has no key until the user gives it one, and
    /// is reached from the Navigate menu.
    func testTheGoToSpokenPassageAction() {
        let action = ShortcutAction.goToSpokenPassage
        XCTAssertEqual(action.rawValue, "Go to Spoken Passage")
        XCTAssertEqual(action.title, "Go to Spoken Passage")
        XCTAssertEqual(action.category, "Navigation")
        XCTAssertEqual(action.notificationName, .goToSpokenPassage)
        XCTAssertEqual(ShortcutAction.defaultBindings[action], [])
        XCTAssertEqual(action.defaultScope, .reader)
        XCTAssertFalse(action.isKeyEquivalent)
    }

    /// The words the commands say, each built on the name it mentions, so a
    /// rename of Book content or of the command touches one place.
    func testTheCommandsWords() {
        XCTAssertEqual(BookContentWording.contentIsHidden, "Book content is hidden.")
        XCTAssertEqual(BookContentWording.contentIsHidden, "\(ReaderTextArea.accessibilityLabel) is hidden.")
        XCTAssertEqual(BookContentWording.spokenPassageNeedsFormattedText, "Go to Spoken Passage works in formatted text.")
        XCTAssertEqual(
            BookContentWording.spokenPassageNeedsFormattedText,
            "\(ShortcutAction.goToSpokenPassage.title) works in formatted text."
        )
        XCTAssertEqual(BookContentWording.hidden, "Hidden")
        XCTAssertEqual(BookContentWording.showTextAsLabel, "Show text as")
        XCTAssertEqual(BookContentWording.value(for: .formatted), "Formatted text")
        XCTAssertEqual(BookContentWording.value(for: .plain), "Plain text")
        XCTAssertEqual(BookContentWording.value(for: .hidden), "Hidden")
    }

    // MARK: - A Sheet Keeps Control-Tab

    /// In a sheet, Control-Tab and Control-Shift-Tab stay AppKit's, which
    /// moves between a dialog's controls with them: both are dialog keys,
    /// which no shortcut takes while a sheet is the key window. In any other
    /// window where the action works, the same presses reach it. Plain Tab
    /// and Shift-Tab are nobody's shortcut and no dialog key.
    func testASheetKeepsControlTab() throws {
        XCTAssertEqual(KeyBinding.dialogKeys.filter { $0.key == "tab" } as Set, [controlTab, controlShiftTab])

        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("formatted-commands-sheet"),
            installsEventMonitor: false,
            notificationCenter: center
        )
        // In every window, so a plain test window stands for the reader's.
        manager.setScope(.app, for: .moveBetweenContentAndControls)
        let posted = PostedShortcutActions(on: center)
        let sheet = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 120),
            styleMask: [.titled, .docModalWindow],
            backing: .buffered,
            defer: true
        )
        sheet.isReleasedWhenClosed = false
        defer { sheet.close() }
        let window = OffscreenTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        XCTAssertTrue(KeyboardShortcutManager.isDialog(sheet))
        let presses = [try ShortcutKeyPresses.keyPress(of: controlTab), try ShortcutKeyPresses.keyPress(of: controlShiftTab)]

        for press in presses {
            XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: sheet, firstResponder: nil), "the sheet lost Control-Tab")
        }
        XCTAssertEqual(posted.names, [])

        for press in presses {
            XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: window, firstResponder: nil))
        }
        let name = ShortcutAction.moveBetweenContentAndControls.rawValue
        XCTAssertEqual(posted.names, [name, name], "Control-Tab and Control-Shift-Tab make the same move")
    }

    // MARK: - Control-Tab's Rule

    /// From the text Control-Tab goes to the controls, and from anywhere
    /// else into the text shown; with the text hidden it only says so.
    func testWhereControlTabGoes() {
        XCTAssertEqual(BookContentMode.formatted.move(focusIsInContent: true), .toControls)
        XCTAssertEqual(BookContentMode.formatted.move(focusIsInContent: false), .intoFormattedText)
        XCTAssertEqual(BookContentMode.plain.move(focusIsInContent: true), .toControls)
        XCTAssertEqual(BookContentMode.plain.move(focusIsInContent: false), .intoPlainText)
        XCTAssertEqual(BookContentMode.hidden.move(focusIsInContent: false), .sayHidden)
        XCTAssertEqual(BookContentMode.hidden.move(focusIsInContent: true), .sayHidden)
    }

    /// Coming into the formatted text, focus goes to the paragraph it was
    /// last on there; when it was on none, to the paragraph being spoken;
    /// and a page loaded since forgets the old page's paragraph.
    func testControlTabComesBackToTheParagraphFocusWasLastOn() async throws {
        let sample = Fixtures.sample()
        let next = Chapter(title: "Two", text: "Another chapter. It has two sentences.\n\nAnd a second paragraph.")
        let host = FormattedTextHost(chapters: [sample.chapter, next])
        defer { host.takeDown() }
        guard await host.load(place(sample.mark("second").lowerBound)) else { return }

        // Focus was on no paragraph yet: the spoken one.
        host.coordinator.focusLastOrSpokenBlock()
        var state = await host.coordinator.scriptState()
        XCTAssertEqual(host.focusRequests, 1)
        XCTAssertEqual(state["active"] as? String, "b8")

        // VoiceOver read on to another paragraph, then left for the controls.
        _ = try? await host.coordinator.webView.callAsyncJavaScript(
            "return textmouth.focusBlock(2)", arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
        )
        state = await host.coordinator.scriptState()
        XCTAssertEqual(host.coordinator.focusedBlock, 2)
        host.coordinator.focusLastOrSpokenBlock()
        state = await host.coordinator.scriptState()
        XCTAssertEqual(host.focusRequests, 2)
        XCTAssertEqual(state["active"] as? String, "b2", "focus did not come back to the paragraph it was last on")

        // The switching key's focus still goes to the spoken paragraph.
        host.coordinator.focusSpokenBlock()
        state = await host.coordinator.scriptState()
        XCTAssertEqual(state["active"] as? String, "b8")

        // A new page: the old page's paragraph is forgotten.
        guard await host.load(place(20, chapter: 1)) else { return }
        XCTAssertNil(host.coordinator.focusedBlock)
        host.coordinator.focusLastOrSpokenBlock()
        state = await host.coordinator.scriptState()
        XCTAssertEqual(state["active"] as? String, "b0")
    }

    /// The page keeps its focus as the listener goes to the controls. Coming
    /// back to the same paragraph, it tells of that focus again, for VoiceOver
    /// to follow, which it doesn't always do (B290). Asked for by a listener
    /// who is in the text, a paragraph that has the focus tells of none:
    /// VoiceOver is on it.
    func testAParagraphTellsOfItsFocusEachTimeTheListenerComesIn() async {
        let host = FormattedTextHost(chapters: [Fixtures.sample().chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        var told = 0
        host.coordinator.pageTookFocus = { told += 1 }

        for (isInText, expected) in [(false, 1), (false, 2), (true, 2)] {
            host.focusIsInView = isInText
            host.coordinator.focusLastOrSpokenBlock()
            let state = await host.coordinator.scriptState()
            XCTAssertEqual(state["active"] as? String, "b0")
            XCTAssertEqual(told, expected, isInText ? "from inside the text" : "from outside the text")
        }

        // VoiceOver's own keys can leave the keyboard in the text.
        host.voiceOverIsElsewhere = true
        host.coordinator.focusLastOrSpokenBlock()
        _ = await host.coordinator.scriptState()
        XCTAssertEqual(told, 3, "from a control, with the keyboard in the text")
    }

    /// Control-Tab moves the window's first responder out of the web view,
    /// toward Play, and back into it. Play is the element marked for
    /// VoiceOver's focus; a plain button stands in for it here.
    ///
    /// On GitHub only: the move tells VoiceOver that the screen changed, and
    /// on the development Mac VoiceOver is on and would be told.
    func testControlTabMovesTheFirstResponderBothWays() throws {
        try TestMachine.skipUnlessGitHubRunner("It posts a screen change to VoiceOver, which runs on the development Mac")
        let host = FormattedTextHost(chapters: [Fixtures.sample().chapter])
        defer { host.takeDown() }
        let webView = host.coordinator.webView
        let play = NSButton(title: "Play", target: nil, action: nil)
        play.setAccessibilityIdentifier(voiceOverFocusID)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 560))
        webView.frame = NSRect(x: 0, y: 60, width: 700, height: 500)
        play.frame = NSRect(x: 300, y: 10, width: 100, height: 40)
        host.window.contentView = content
        content.addSubview(webView)
        content.addSubview(play)

        // Into the text, as the Mac's view gives the web view the keyboard.
        XCTAssertTrue(host.window.makeFirstResponder(webView))
        XCTAssertTrue(FormattedTextView.holdsFocus(webView))

        // To the controls: the web view gives up the keyboard.
        ReaderControlsFocus.place(in: host.window)
        XCTAssertFalse(FormattedTextView.holdsFocus(webView), "the web view kept the keyboard")
        XCTAssertFalse(host.window.firstResponder === webView)

        // And back.
        XCTAssertTrue(host.window.makeFirstResponder(webView))
        XCTAssertTrue(FormattedTextView.holdsFocus(webView))

        // A window with no Play yet (a book still loading) still takes the
        // keyboard from the text, and nothing else happens.
        play.removeFromSuperview()
        ReaderControlsFocus.place(in: host.window)
        XCTAssertFalse(FormattedTextView.holdsFocus(webView))

        // From a plain text, which never has the keyboard, the control that
        // has it keeps it (B249).
        let control = KeyboardTakingView(frame: play.frame)
        content.addSubview(control)
        XCTAssertTrue(host.window.makeFirstResponder(control))
        ReaderControlsFocus.place(in: host.window)
        XCTAssertTrue(host.window.firstResponder === control, "the control lost the keyboard")
    }

    /// The view that holds the keyboard outside the text, which a focus
    /// waiting for a loading page compares on the Mac (B57): none while the
    /// window itself, the text, or a view inside the text (as WebKit's own
    /// inner views are) holds the keyboard, and the holder, named, once a
    /// view outside the text has it.
    func testTheKeyboardHolderIsNamedOnlyOutsideTheText() {
        let window = OffscreenTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let text = KeyboardTakingView(frame: NSRect(x: 0, y: 60, width: 400, height: 240))
        let inner = KeyboardTakingView(frame: NSRect(x: 0, y: 0, width: 400, height: 240))
        let play = KeyboardTakingView(frame: NSRect(x: 150, y: 10, width: 100, height: 40))
        window.contentView = content
        content.addSubview(text)
        text.addSubview(inner)
        content.addSubview(play)

        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertNil(FormattedTextView.keyboardHolder(outside: text), "the window itself holds the keyboard")
        XCTAssertTrue(window.makeFirstResponder(text))
        XCTAssertNil(FormattedTextView.keyboardHolder(outside: text), "the text holds the keyboard")
        XCTAssertTrue(window.makeFirstResponder(inner))
        XCTAssertNil(FormattedTextView.keyboardHolder(outside: text), "a view inside the text holds the keyboard")
        XCTAssertTrue(window.makeFirstResponder(play))
        XCTAssertEqual(FormattedTextView.keyboardHolder(outside: text), ObjectIdentifier(play), "the control was not named")
        XCTAssertNil(FormattedTextView.keyboardHolder(outside: nil), "a holder was named with no text")
    }

    // MARK: - Go to Spoken Passage

    /// Go to Spoken Passage makes the spoken paragraph the page's focused
    /// element, and reports it to the app.
    func testGoToSpokenPassageFocusesTheSpokenParagraph() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(sample.mark("second").lowerBound)) else { return }
        let before = await host.coordinator.scriptState()
        XCTAssertEqual(before["active"] as? String, "")

        host.coordinator.goToSpokenPassage()

        let state = await host.coordinator.scriptState()
        XCTAssertEqual(host.focusRequests, 1)
        XCTAssertEqual(state["active"] as? String, "b8")
        XCTAssertEqual(state["currentBlocks"] as? [String], ["b8"])
        XCTAssertEqual(host.coordinator.focusedBlock, 8)
    }

    /// With focus in the view, speech moving to another chapter leaves the
    /// page alone; Go to Spoken Passage, the person's own command, then
    /// brings the view to the spoken chapter and puts focus on its paragraph.
    func testGoToSpokenPassageBringsTheViewToAnotherChapter() async throws {
        let sample = Fixtures.sample()
        let next = Chapter(title: "Two", text: "Another chapter. It has two sentences.\n\nAnd a second paragraph.")
        let host = FormattedTextHost(chapters: [sample.chapter, next])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        host.focusIsInView = true
        let loads = host.settled.count
        let there = place(next.text.utf16Length - 5, chapter: 1)
        host.coordinator.show(there)
        _ = await host.coordinator.scriptState()
        XCTAssertEqual(host.settled.count, loads, "the view changed chapter under focus")
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 0)

        host.coordinator.goToSpokenPassage()
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1, "the command did not move the view")
        XCTAssertEqual(host.focusRequests, 0, "focus was taken before the page was ready")
        let settled = await host.wait { host.settled.count > loads }
        XCTAssertTrue(settled, "the spoken chapter's page did not settle")
        let state = await host.coordinator.scriptState()
        XCTAssertEqual(host.focusRequests, 1)
        XCTAssertEqual(state["active"] as? String, "b1")
        XCTAssertEqual(state["currentBlocks"] as? [String], ["b1"])
    }

    // MARK: - The iPhone's Ways, in the Shared Coordinator

    /// Sends block `id` of `host`'s page a click of `detail`, and waits for
    /// the page's message to cross from its process.
    private func click(_ id: String, detail: Int, in host: FormattedTextHost) async {
        _ = try? await host.coordinator.webView.callAsyncJavaScript(
            "document.getElementById(id).dispatchEvent(new MouseEvent('click', {bubbles: true, detail: detail}))",
            arguments: ["id": id, "detail": detail], in: nil, contentWorld: FormattedTextLockdown.world
        )
        _ = await host.coordinator.scriptState()
    }

    /// The page tells when its window gets the DOM's `focus`: WebKit sends it
    /// as the page learns that its view has the keyboard, and only from then
    /// on answers VoiceOver's question about the focus (B290). A `focus` of a
    /// paragraph's is not that.
    func testThePageTellsWhenItGetsTheKeyboard() async throws {
        let host = FormattedTextHost(chapters: [Fixtures.sample().chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        var told = 0
        host.coordinator.pageHasKeyboard = { told += 1 }

        _ = try? await host.coordinator.webView.callAsyncJavaScript(
            "return textmouth.focusBlock(2)", arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
        )
        _ = await host.coordinator.scriptState()
        let afterAParagraph = told
        _ = try? await host.coordinator.webView.callAsyncJavaScript(
            "window.dispatchEvent(new Event('focus'))", arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
        )
        _ = await host.coordinator.scriptState()
        // WebKit's own `focus` may come as well, where the test's window is the key window.
        XCTAssertGreaterThan(told, afterAParagraph, "the page didn't tell of its window's focus")
    }

    /// Each focus the page reports is told to `pageTookFocus`, which is how
    /// the iPhone learns where VoiceOver was taken in web content; VoiceOver's
    /// own landing in the text is not, since the iPhone told of it. Nothing
    /// takes keyboard focus for either.
    func testThePagesOwnFocusIsTold() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        var told = 0
        host.coordinator.pageTookFocus = { told += 1 }

        _ = try? await host.coordinator.webView.callAsyncJavaScript(
            "return textmouth.focusBlock(2)", arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
        )
        _ = await host.coordinator.scriptState()
        XCTAssertEqual(told, 1, "the page's focus was not told")
        XCTAssertEqual(host.coordinator.focusedBlock, 2)

        host.coordinator.voiceOverMovedInText()
        _ = await host.coordinator.scriptState()
        XCTAssertEqual(told, 1, "VoiceOver's landing was told as the page's focus")
        XCTAssertEqual(host.focusRequests, 0)
    }

    /// Where VoiceOver presses by a plain click, as on the iPhone, any click
    /// on a paragraph plays from it while the book is paused. Without
    /// VoiceOver only a double tap does: a second click on the same
    /// paragraph within the double tap's time.
    func testPlainClicksActivateAsTheIPhoneNeeds() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        var clock = Date(timeIntervalSinceReferenceDate: 1_000)
        host.coordinator.now = { clock }
        host.coordinator.doubleTapSeconds = FormattedTextFollowPolicy.doubleTapSeconds
        let rtl = place(sample.mark("rtl").lowerBound)
        let heading = place(sample.mark("h2").lowerBound)

        // VoiceOver runs: its press is one click.
        host.coordinator.voiceOverRuns = { true }
        await click("b2", detail: 1, in: host)
        XCTAssertEqual(host.played, [rtl])

        // VoiceOver is off: one tap plays nothing, two soon after each other do.
        host.coordinator.voiceOverRuns = { false }
        clock += 10
        await click("b2", detail: 1, in: host)
        XCTAssertEqual(host.played, [rtl], "a single tap played")
        clock += 0.2
        await click("b2", detail: 1, in: host)
        XCTAssertEqual(host.played, [rtl, rtl])

        // A tap on one paragraph and then another is no double tap, nor are
        // two taps too far apart; a third soon after the second is.
        clock += 10
        await click("b2", detail: 1, in: host)
        clock += 0.1
        await click("b6", detail: 1, in: host)
        clock += 0.8
        await click("b6", detail: 1, in: host)
        XCTAssertEqual(host.played, [rtl, rtl])
        clock += 0.1
        await click("b6", detail: 1, in: host)
        XCTAssertEqual(host.played, [rtl, rtl, heading])

        // Nothing plays over a book that is playing.
        host.isPaused = false
        host.coordinator.voiceOverRuns = { true }
        await click("b2", detail: 1, in: host)
        XCTAssertEqual(host.played.count, 3)
    }

    // MARK: - Show Text As

    /// The View menu's Show Text As lists Formatted Text, Plain Text, and
    /// Hidden, in that order, each titled by `BookContentWording`.
    func testTheMenusThreeItems() {
        XCTAssertEqual(BookContentMode.menuOrder, [.formatted, .plain, .hidden])
        XCTAssertEqual(Set(BookContentMode.menuOrder), Set(BookContentMode.allCases))
        XCTAssertEqual(BookContentMode.menuOrder.map(BookContentWording.menuTitle(for:)), ["Formatted Text", "Plain Text", "Hidden"])
        XCTAssertEqual(BookContentWording.showTextAsMenu, "Show Text As")
    }

    /// The menu's choice reads the choice in force, so the checked item
    /// follows it; choosing an item writes nothing itself but posts the
    /// choice for the key reader, which makes the change and looks after
    /// focus.
    func testTheMenusChoiceReadsTheSettingAndPostsAChange() {
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: false,
            userDefaults: makeSandboxedPreferences("formatted-commands-menu")
        )
        let center = NotificationCenter()
        var chosen: [String] = []
        // Posted, and so heard, on the main thread, within the choice.
        let subscription = center.publisher(for: .showBookContentAs).sink { notification in
            chosen.append(notification.userInfo?[BookContentMode.userInfoKey] as? String ?? "none")
        }
        defer { subscription.cancel() }
        let choice = ViewCommands.choice(in: settings, center: center)

        XCTAssertEqual(choice.wrappedValue, .plain)
        settings.bookContentMode = .formatted
        XCTAssertEqual(choice.wrappedValue, .formatted)

        choice.wrappedValue = .hidden
        XCTAssertEqual(chosen, ["hidden"])
        XCTAssertEqual(settings.bookContentMode, .formatted, "the menu wrote the choice itself")
        XCTAssertEqual(BookContentMode(rawValue: chosen.first ?? ""), .hidden)
    }

    /// The View menu's Show Text By lists Chapter and Page, checks the one the
    /// key reader's book has, and posts a choice for that reader (FR95).
    func testShowTextByReadsTheReadersChoiceAndPostsAChange() {
        XCTAssertEqual(BookContentWording.showTextByMenu, "Show Text By")
        XCTAssertEqual(FormattedTextScope.allCases.map(BookContentWording.name(of:)), ["Chapter", "Page"])
        let center = NotificationCenter()
        var chosen: [String] = []
        // Posted, and so heard, on the main thread, within the choice.
        let subscription = center.publisher(for: .showBookContentBy).sink { notification in
            chosen.append(notification.userInfo?[FormattedTextScope.userInfoKey] as? String ?? "none")
        }
        defer { subscription.cancel() }
        let choice = ViewCommands.scopeChoice(.chapter, center: center)
        XCTAssertEqual(choice.wrappedValue, .chapter)
        choice.wrappedValue = .page
        XCTAssertEqual(chosen, ["page"])
        XCTAssertEqual(choice.wrappedValue, .chapter, "the menu wrote the choice itself")
    }
}

/// A view that takes the keyboard, as a control and the web view do.
private final class KeyboardTakingView: NSView {
    override var acceptsFirstResponder: Bool { true }
}
