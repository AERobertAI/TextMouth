import AppKit
import ApplicationServices
import SwiftUI
import XCTest
@testable import TextMouth

// MARK: - Hosted views

/// The attributes VoiceOver reads from one control in a hosted view, read as
/// VoiceOver reads them: through the accessibility server
/// (`clientElements(in:)`), which finds SwiftUI's own controls from macOS 27 on
/// and AppKit's before. SwiftUI stores `accessibilityValue` text in
/// AXValueDescription, which VoiceOver speaks instead of a slider's or
/// stepper's raw number.
struct AccessibleControl {
    /// The element as the accessibility server names it, which answers a test's
    /// reads and presses as VoiceOver's do (`ClientControl`).
    let element: ClientControl
    let role: NSAccessibility.Role
    let label: String
    /// The control's accessibility title, which VoiceOver reads beside its label: a hidden title that repeats the
    /// label reads twice ("Adjust minutes, Adjust minutes"), so a test can require it empty.
    let title: String
    let valueDescription: String
    let hint: String
}

extension XCTestCase {
    /// Host `view` in an offscreen window that is never shown, lay it out
    /// until `isReady` accepts the hosting view, and pass the hosting view to
    /// `body` while the window is still alive.
    ///
    /// SwiftUI creates platform views during layout; polling for a ready
    /// state means a slow first render cannot let a test pass vacuously.
    ///
    /// A root view whose width outgrows the width it is offered, as a macOS
    /// form in the columns style does, crashes the test host: the hosting
    /// view sets the window's smallest and largest sizes from its content's,
    /// so the window chases the view until AppKit raises "more Update
    /// Constraints in Window passes than there are views in the window",
    /// and the user sees a crash dialog (twice on October 10, 2026). Give
    /// such a view a fixed frame of the window's size before hosting it,
    /// `view.frame(width: size.width, height: size.height)`, or measure it
    /// with `NSHostingController(rootView:).sizeThatFits(in:)` and no
    /// window, as `SettingsTabFitTests` does.
    @MainActor
    func withHostedView<Content: View>(
        _ view: Content,
        size: NSSize = NSSize(width: 450, height: 600),
        until isReady: (NSView) -> Bool,
        _ body: (NSView) throws -> Void
    ) rethrows {
        let (window, hostingView) = hostingWindow(for: view, size: size)
        defer { window.close() }

        _ = waitUntil(timeout: 5) {
            hostingView.layoutSubtreeIfNeeded()
            return isReady(hostingView)
        }
        try body(hostingView)
    }

    /// `withHostedView` for an async test's body: the same window, waited
    /// on by suspending the body between layouts rather than by turning the
    /// run loop. The body is one of the main queue's own jobs, and a turn of
    /// the run loop inside such a job never runs that queue (TL33), so a
    /// view's work on the main actor, such as its `.task`, waits until the
    /// body suspends: Feed Settings' formatted description, which a `.task`
    /// writes, was never written in the run-loop wait's 5 seconds
    /// (December 9, 2026).
    @MainActor
    func withHostedView<Content: View>(
        _ view: Content,
        size: NSSize = NSSize(width: 450, height: 600),
        awaiting isReady: (NSView) -> Bool,
        _ body: (NSView) throws -> Void
    ) async rethrows {
        let (window, hostingView) = hostingWindow(for: view, size: size)
        defer { window.close() }

        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            hostingView.layoutSubtreeIfNeeded()
            if isReady(hostingView) { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        try body(hostingView)
    }

    /// The offscreen window `withHostedView` hosts `view` in, `size` big,
    /// never shown, with its hosting view.
    @MainActor
    private func hostingWindow<Content: View>(for view: Content, size: NSSize) -> (NSWindow, NSView) {
        let hostingView = NSHostingView(rootView: view)
        let window = SilentTestWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        // Tests own this window; AppKit must not release it again on close.
        window.isReleasedWhenClosed = false
        // The app's VoiceOver focus requests take an untitled window for a
        // sheet, and bring a sheet forward and make it key before moving
        // VoiceOver. A title keeps a hosted view that requests focus (and
        // finds its target, as it does while VoiceOver runs) from putting
        // this window on screen: a titled window that is not key is left
        // alone.
        window.title = "Hosted test view"
        window.contentView = hostingView
        return (window, hostingView)
    }

    /// Host `view` offscreen, wait for its controls to appear to an
    /// accessibility client, and pass their accessibility attributes to
    /// `body` while the window is still alive.
    ///
    /// The controls are read through the accessibility server, as VoiceOver
    /// reads them (`clientElements(in:)`): SwiftUI's own pickers, checkboxes,
    /// radio buttons, sliders, and buttons from macOS 27 on, and AppKit's
    /// before, so every macOS gives the same list and no test skips for want
    /// of an in-process exposure (TL33).
    @MainActor
    func withHostedControls<Content: View>(
        _ view: Content,
        _ body: ([AccessibleControl]) throws -> Void
    ) throws {
        try withHostedView(view, until: { !accessibleControls(in: $0).isEmpty }) { hostingView in
            try body(accessibleControls(in: hostingView))
        }
    }

    /// Every view of type `T` inside `view`, depth first in subview order:
    /// the AppKit controls, and other platform views, SwiftUI drew.
    @MainActor
    func descendants<T: NSView>(of view: NSView, as type: T.Type) -> [T] {
        var found: [T] = []
        for subview in view.subviews {
            if let match = subview as? T {
                found.append(match)
            }
            found += descendants(of: subview, as: type)
        }
        return found
    }

    /// Spin the main run loop until `condition` holds or `timeout` passes,
    /// letting SwiftUI apply asynchronous view updates. Returns the outcome.
    /// The time is counted by the turns the app had (`WaitingTime`).
    @MainActor
    func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
        var time = WaitingTime(timeout)
        while !condition() {
            guard !time.isOver else { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            time.countPass()
        }
        return true
    }

    /// Returns once the main queue has run every block queued on it so far.
    /// The services under test handle the synthesizer's and the player's
    /// callbacks on the main queue, so a block queued after a callback runs
    /// only once that callback has been handled. Fails the test, at the
    /// caller's `file` and `line`, if the queue is not reached in time.
    @MainActor
    func handleQueuedCallbacks(file: StaticString = #filePath, line: UInt = #line) {
        var handled = false
        DispatchQueue.main.async { handled = true }
        XCTAssertTrue(waitUntil(timeout: 5) { handled }, "The main queue never ran", file: file, line: line)
    }

    /// Every element of the window that holds `root` (an `NSView`) whose
    /// label is `label`, groups included, as an accessibility client finds
    /// them (`clientElements(in:)`): SwiftUI's own texts, buttons, and rows
    /// are built for a client's requests only, never for an in-process read.
    @MainActor
    func accessibilityElements(labelled label: String, in root: Any) -> [ClientControl] {
        guard let view = root as? NSView else { return [] }
        return clientElements(in: view).filter { $0.accessibilityLabel() == label }
    }

    /// Every element of the window that holds `root` (an `NSView`) whose
    /// identifier is `identifier`, such as the one a VoiceOver focus request
    /// looks for, as an accessibility client finds them.
    @MainActor
    func accessibilityElements(identified identifier: String, in root: Any) -> [ClientControl] {
        guard let view = root as? NSView else { return [] }
        return clientElements(in: view).filter { $0.accessibilityIdentifier() == identifier }
    }

    /// The first element at or under `root` that `isWanted` accepts, as the app itself holds it and VoiceOver's landings hand it over. SwiftUI
    /// has made its elements only once a client has asked for them (`clientElements(in:)`).
    @MainActor
    func appElement(under root: NSObject, where isWanted: (AnyObject) -> Bool) -> NSObject? {
        if isWanted(root) { return root }
        for case let child as NSObject in (root as AnyObject).accessibilityChildren?() ?? [] {
            if let found = appElement(under: child, where: isWanted) { return found }
        }
        return nil
    }

    /// The first of the app's own elements at or under `root` that VoiceOver calls `name`.
    @MainActor
    func appElement(called name: String, under root: NSObject) -> NSObject? {
        appElement(under: root) { appName(of: $0) == name }
    }

    /// What VoiceOver calls the app's own `element`; nil without a name. SwiftUI gives most elements a label, but a menu a title and a text
    /// its words as its value, and those two can be styled text. Styled text read as a `String` equals no other, so it is asked for by hand.
    @MainActor
    func appName(of element: AnyObject) -> String? {
        guard let object = element as? NSObject else { return nil }
        for getter in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].map(NSSelectorFromString) {
            let given = object.responds(to: getter) ? object.perform(getter)?.takeUnretainedValue() : nil
            if let words = (given as? NSAttributedString)?.string ?? given as? String, !words.isEmpty { return words }
        }
        return nil
    }

    /// Presses the button of `hostingView`'s window called `name` as
    /// VoiceOver does, through accessibility. What follows can differ from a
    /// click's (`NSButton.performClick`): a field that the press draws loses
    /// the keyboard it asks for in `onAppear`, `task` or `onChange`, which a
    /// click never showed (B251).
    ///
    /// A button whose action looks for one of SwiftUI's elements, as to bring
    /// VoiceOver there, works and is answered with no (macOS 27): `saysYes` is
    /// false for it, and the test tells by what follows that it has worked.
    @MainActor
    func pressButton(
        named name: String, in hostingView: NSView, saysYes: Bool = true, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let named = accessibilityElements(labelled: name, in: hostingView).first { $0.accessibilityRole() == .button }
        let button = try XCTUnwrap(named, "No button is called \(name)", file: file, line: line)
        let answer = button.accessibilityPerformPress()
        if saysYes { XCTAssertTrue(answer, "\(name) can't be pressed", file: file, line: line) }
    }

    /// Offer `key` to the window hosting `hostingView` as a key equivalent,
    /// as AppKit does with a key pressed in a window, so that the button
    /// with that keyboard shortcut can take it. Returns whether anything
    /// did; some macOS releases hand an offscreen window none.
    @MainActor
    func pressKeyEquivalent(_ key: KeyEquivalent, in hostingView: NSView) -> Bool {
        guard let window = hostingView.window, let event = keyDown(key, in: window) else { return false }
        return window.performKeyEquivalent(with: event)
    }

    /// A key-down event for `key` in `window`, with the Shift key when
    /// `isShifted`, as the keyboard sends it; nil for a key the tests never
    /// press.
    @MainActor
    func keyDown(_ key: KeyEquivalent, in window: NSWindow, isShifted: Bool = false) -> NSEvent? {
        keyEvent(.keyDown, for: key, in: window, isShifted: isShifted)
    }

    /// The key-up event that ends a press of `key` in `window`, as the
    /// keyboard sends it when the key is let go; nil for a key the tests
    /// never press. A control that acts when its key is let go, as
    /// SwiftUI's own buttons do on Space from macOS 27 on (TL33), needs it
    /// after the key-down.
    @MainActor
    func keyUp(_ key: KeyEquivalent, in window: NSWindow) -> NSEvent? {
        keyEvent(.keyUp, for: key, in: window)
    }

    /// A key event of `type` (key-down or key-up) for `key` in `window`, as
    /// the keyboard sends it; nil for a key the tests never press.
    @MainActor
    private func keyEvent(
        _ type: NSEvent.EventType, for key: KeyEquivalent, in window: NSWindow, isShifted: Bool = false
    ) -> NSEvent? {
        // Virtual key codes of the keys the tests press.
        let keyCodes: [Character: UInt16] = [
            KeyEquivalent.return.character: 36,
            KeyEquivalent.escape.character: 53,
            KeyEquivalent.space.character: 49,
            KeyEquivalent.tab.character: 48,
            KeyEquivalent.upArrow.character: 126,
            KeyEquivalent.downArrow.character: 125,
            KeyEquivalent.home.character: 115,
            KeyEquivalent.pageUp.character: 116,
            KeyEquivalent.end.character: 119,
            KeyEquivalent.pageDown.character: 121,
        ]
        guard let keyCode = keyCodes[key.character] else { return nil }
        // Shift-Tab has a character of its own.
        let characters = key == .tab && isShifted ? "\u{19}" : String(key.character)
        // The keyboard flags the arrows and the paging keys as function keys, and the arrows as on the numeric pad too.
        var flags: NSEvent.ModifierFlags = switch key {
        case .upArrow, .downArrow: [.function, .numericPad]
        case .home, .end, .pageUp, .pageDown: .function
        default: []
        }
        if isShifted { flags.insert(.shift) }
        return NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )
    }

    /// Presses `key` in `hostingView`'s window: offered to the window as a
    /// key equivalent first, which a button with that shortcut takes, and
    /// otherwise sent on to the control with keyboard focus. Returns whether
    /// a key equivalent took it; some macOS releases hand an offscreen window
    /// none. The keyboard goes the other way round where a text field has the
    /// focus, and what Escape does there only
    /// `pressKeyAsInASheet(_:in:)` shows.
    @MainActor
    func pressKey(_ key: KeyEquivalent, in hostingView: NSView) -> Bool {
        guard let window = hostingView.window, let event = keyDown(key, in: window) else { return false }
        if window.performKeyEquivalent(with: event) { return true }
        window.sendEvent(event)
        return false
    }

    /// The app's shortcuts with the keys they have by default, which nobody
    /// hears: for keys that a test hands to them first, as their event
    /// monitor does with a listener's. `label` names their preferences.
    @MainActor
    func quietShortcuts(_ label: String) -> KeyboardShortcutManager {
        KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences(label), installsEventMonitor: false, notificationCenter: NotificationCenter()
        )
    }

    /// Presses `key` in `hostingView`'s window as the keyboard does in a
    /// SwiftUI sheet: the control with the focus has it first, and the
    /// buttons with that shortcut only what it leaves them. Returns whether
    /// the sheet still stands. From a text field Escape closes the whole
    /// sheet, and no button is asked, unless the view sees to it (B256).
    /// With `shortcuts` (`quietShortcuts(_:)`) the key passes them first, as a
    /// listener's does. A key pressed in the turn of the run loop that gave a
    /// field the keyboard needs that.
    @MainActor
    func pressKeyAsInASheet(
        _ key: KeyEquivalent, in hostingView: NSView, passing shortcuts: KeyboardShortcutManager? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> Bool {
        let window = try XCTUnwrap(hostingView.window as? SilentTestWindow, "No window hosts the view", file: file, line: line)
        window.closesOnCancel = true
        let cancels = window.cancelsTaken
        let event = try queuedKeyDown(key, in: window, file: file, line: line)
        let isTaken = shortcuts?.handleKeyEvent(event, before: nil, in: window) == true
        XCTAssertFalse(isTaken, "A shortcut took the key", file: file, line: line)
        window.sendEvent(event)
        return window.cancelsTaken == cancels
    }

    /// A key-down for `key` in `window` out of the application's own queue,
    /// as the keyboard's come. That makes it the current event, which a text
    /// field hands to the default button at Return.
    @MainActor
    func queuedKeyDown(
        _ key: KeyEquivalent, in window: NSWindow, file: StaticString = #filePath, line: UInt = #line
    ) throws -> NSEvent {
        let event = try XCTUnwrap(keyDown(key, in: window), "No key-down for \(key.character)", file: file, line: line)
        NSApp.postEvent(event, atStart: true)
        let next = NSApp.nextEvent(matching: .keyDown, until: Date().addingTimeInterval(1), inMode: .default, dequeue: true)
        return try XCTUnwrap(next, "The key never came out of the queue", file: file, line: line)
    }

    /// Presses Return in `hostingView`'s window (`pressKey(_:in:)`). Returns
    /// whether a key equivalent took it.
    @MainActor
    func pressReturnKey(in hostingView: NSView) -> Bool {
        pressKey(.return, in: hostingView)
    }

    /// Checks that `question`, which `alertWithSafeKeys` asks over
    /// `hostingView`'s window each time `ask` runs, does what `isDone` looks
    /// for only when `answer` is clicked: Escape and Return both close it with
    /// nothing done. It runs on a GitHub runner only, since the alert opens on
    /// screen.
    @MainActor
    func assertOnlyTheAnswerActs(
        _ answer: String, to question: String, over hostingView: NSView, isDone: () -> Bool, ask: () throws -> Void
    ) throws {
        try TestMachine.skipUnlessGitHubRunner("The question's alert opens on screen")
        let window = try XCTUnwrap(hostingView.window)
        window.orderFrontRegardless()
        /// Asks once the view has taken the last answer, and returns what the
        /// alert shows.
        @MainActor func alertAfterAsking() throws -> NSView {
            settleHostedView(hostingView)
            try ask()
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "No alert asked: \(question)")
            let alert = try XCTUnwrap(window.attachedSheet?.contentView)
            let words = descendants(of: alert, as: NSTextField.self).map(\.stringValue)
            XCTAssertTrue(words.contains(question), "The alert says \(words)")
            return alert
        }

        for (name, key) in [("Escape", KeyEquivalent.escape), ("Return", KeyEquivalent.return)] {
            let alert = try alertAfterAsking()
            let keys = descendants(of: alert, as: NSButton.self).map { "\($0.title) \($0.keyEquivalent.debugDescription)" }
            _ = pressKey(key, in: alert)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "\(name) left the question up: \(keys)")
            XCTAssertFalse(isDone(), "\(name) pressed \(answer): \(keys)")
        }
        let button = descendants(of: try alertAfterAsking(), as: NSButton.self).first { $0.title == answer }
        try XCTUnwrap(button, "The question has no \(answer)").performClick(nil)
        XCTAssertTrue(waitUntil(timeout: 10, isDone), "\(answer) did nothing")
    }

    /// Gives `field` keyboard focus and makes `text` its whole text,
    /// through the window's field editor as the keyboard does, so the
    /// field's binding follows; empty `text` clears the field. Skips where
    /// an offscreen window gives the field no focus.
    @MainActor
    func typeReplacingText(_ text: String, in field: NSTextField, of hostingView: NSView) throws {
        guard let window = hostingView.window, window.makeFirstResponder(field),
              let editor = window.firstResponder as? NSTextView else {
            throw XCTSkip("This macOS gives an offscreen window's field no keyboard focus")
        }
        editor.selectAll(nil)
        if text.isEmpty {
            editor.delete(nil)
        } else {
            editor.insertText(text, replacementRange: editor.selectedRange())
        }
        settleHostedView(hostingView)
    }

    /// Lets SwiftUI apply its pending updates, as after typing or a press.
    @MainActor
    func settleHostedView(_ hostingView: NSView) {
        _ = waitUntil(timeout: 0.25) {
            hostingView.layoutSubtreeIfNeeded()
            return false
        }
    }

    /// The text fields AppKit drew below `root` that take typing.
    @MainActor
    func editableTextFields(in root: NSView) -> [NSTextField] {
        descendants(of: root, as: NSTextField.self).filter(\.isEditable)
    }

    /// Whether `field` has the keyboard in `window`: the window's first
    /// responder is the field editor editing it, as after a click in it.
    @MainActor
    func isEditing(_ field: NSTextField, in window: NSWindow) -> Bool {
        guard let editor = window.firstResponder as? NSTextView else { return false }
        return (editor.delegate as AnyObject?) === field
    }

    // MARK: The Folder Picker's New Folder Fields

    /// The new folder's name field, drawn while the folder picker's New
    /// Folder fields are shown (`LibraryFolderPicker`), in the Move sheet
    /// and the feed sheets alike.
    @MainActor
    func newFolderNameFields(in root: NSView) -> [NSTextField] {
        editableTextFields(in: root).filter { $0.placeholderString == "Folder name" }
    }

    /// Gives the new folder's name field keyboard focus and makes `name`
    /// its text, through the window's field editor as the keyboard does,
    /// so the picker's binding follows; an empty `name` clears the field.
    /// Skips where an offscreen window gives the field no focus.
    @MainActor
    func typeNewFolderName(_ name: String, in hostingView: NSView) throws {
        let field = try XCTUnwrap(newFolderNameFields(in: hostingView).first, "the name field was not drawn")
        try typeReplacingText(name, in: field, of: hostingView)
    }

    /// The AppKit view among `views` that `control` is, where the accessibility
    /// server places the control: the first whose place on the screen holds
    /// the control's centre; nil where none does. For a test that must type
    /// into, or read the state of, the AppKit text field a control stands for.
    @MainActor
    func appKitView<Candidate: NSView>(of control: ClientControl, among views: [Candidate]) -> Candidate? {
        let place = control.frame
        guard place.width > 0, place.height > 0, let mainScreen = NSScreen.screens.first else { return nil }
        // The server's place has its origin at the top left of the main
        // screen, y growing downward; AppKit's, at its bottom left, upward.
        let centre = CGPoint(x: place.midX, y: mainScreen.frame.maxY - place.midY)
        return views.first { view in
            guard let window = view.window else { return false }
            return window.convertToScreen(view.convert(view.bounds, to: nil)).contains(centre)
        }
    }

    /// The labels of the elements carrying the identifier a VoiceOver focus
    /// request looks for (`voiceOverFocusID`) in the window that holds
    /// `hostingView`: the one VoiceOver starts on. Waits up to 2 seconds for
    /// the accessibility server to list one.
    @MainActor
    func voiceOverFocusTargetLabels(in hostingView: NSView) -> [String] {
        _ = waitUntil(timeout: 2) {
            hostingView.layoutSubtreeIfNeeded()
            return !self.accessibilityElements(identified: voiceOverFocusID, in: hostingView).isEmpty
        }
        return accessibilityElements(identified: voiceOverFocusID, in: hostingView).map { $0.accessibilityLabel() ?? "" }
    }

    /// One line per element of the window that holds `view`, for a failure's
    /// message: its role, subrole, label, description, title, value, hint, and
    /// identifier, as an accessibility client reads them.
    @MainActor
    func clientDump(in view: NSView, limit: Int = 80) -> String {
        clientElements(in: view).prefix(limit).map { element in
            "\(element.role)/\(element.subrole) label=\(element.label.debugDescription) "
                + "desc=\(element.text(kAXDescriptionAttribute).debugDescription) value=\(element.value.debugDescription) "
                + "help=\(element.text(kAXHelpAttribute).debugDescription) id=\(element.accessibilityIdentifier())"
        }.joined(separator: "\n")
    }

    /// Every control VoiceOver can land on at or below `element`, as
    /// `accessibleControls(in:)` lists a window's.
    @MainActor
    func accessibleControls(below element: ClientControl) -> [AccessibleControl] {
        element.accessibilityDescendants().compactMap { AccessibleControl(client: $0) }
    }

    /// Every control VoiceOver can land on in the window that holds `root`
    /// (an `NSView`), depth first in the order the accessibility server gives
    /// them: every element but plain groups, the window itself, and the
    /// window's own title-bar buttons. None for a `root` that is not a view
    /// in a window.
    @MainActor
    func accessibleControls(in root: Any) -> [AccessibleControl] {
        guard let view = root as? NSView else { return [] }
        let elements = clientElements(in: view)
        // A static text that titles a control (the words drawn beside a
        // picker, a switch, or a slider) is that control's name, spoken with
        // it, not a control of its own: `ClientControl.label` already reads it.
        // One that titles another text, as a row's "Format" titles its value,
        // stays: a text's spoken words are its value
        // (`ClientControl.accessibilityLabel()`), which leaves the title out.
        let titles = elements
            .filter { $0.role != "AXStaticText" && $0.role != "AXHeading" }
            .compactMap { $0.attribute(kAXTitleUIElementAttribute) }
            .filter { CFGetTypeID($0) == AXUIElementGetTypeID() }
        return elements
            .filter { element in
                guard element.role == "AXStaticText" || element.role == "AXHeading" else { return true }
                return !titles.contains { CFEqual($0, element.element) }
            }
            .compactMap { AccessibleControl(client: $0) }
    }

    /// The control labelled `label` among `controls`; fails the test,
    /// listing the labels there are, when there is none. Words drawn beside a
    /// control, a static text or a heading saying the same, never stand in
    /// for it, so a control missing or left without its name still fails.
    func control(labelled label: String, in controls: [AccessibleControl]) throws -> AccessibleControl {
        try XCTUnwrap(
            controls.first { $0.label == label && $0.role != .staticText && $0.role.rawValue != "AXHeading" },
            "no control is labelled \(label): \(controls.map { "\($0.role.rawValue) \($0.label)" })"
        )
    }
}

// MARK: - A lone stepper

/// One stepper in a form, drawn as the settings panes draw theirs, which
/// AppKit draws as an `NSStepper`: labelled `label`, or, given nil,
/// deliberately left without a label.
struct LoneStepper: View {
    /// The stepper's accessibility label; nil leaves it without one.
    let label: String?

    var body: some View {
        Form {
            // A stepper's title does not become the AppKit stepper's
            // accessibility label, which stays empty, so the settings panes
            // give each stepper an accessibility label of its own; forgetting
            // that label is how a stepper comes to have none.
            let stepper = Stepper(value: .constant(1), in: 0...2) { EmptyView() }
            if let label {
                stepper.accessibilityLabel(label)
            } else {
                stepper
            }
        }
    }
}

// MARK: - Controls SwiftUI draws itself

/// Whether SwiftUI draws its pickers, checkboxes, radio buttons, and sliders
/// with AppKit controls in a hosted window, as a test whose subject is such
/// an AppKit control itself (`descendants(of:as:)` of `NSPopUpButton`,
/// `NSButton`, or `NSSlider`) needs it to.
///
/// macOS 26 does: a picker is an `NSPopUpButton`, a checkbox or a radio
/// button an untitled `NSButton`, a slider an `NSSlider`. macOS 27 does not,
/// for an app built with its SDK: SwiftUI draws those controls itself,
/// leaving only a focus ring view where each one is, and keeps AppKit
/// controls for its switches, steppers, and text fields and for the buttons
/// in a list's rows (measured on November 30, 2026, on macOS 27.2.1 with
/// Xcode 27.2, and in GitHub's suite on macOS 27.0.1, TL33). VoiceOver still
/// reaches every one of them, and so do the tests: they find, read, and
/// press them as an accessibility client does, on every macOS
/// (`clientControls(in:)`, `ClientPopUp`, `ClientButton`, `ClientSlider`).
/// Only a test whose subject is the AppKit control itself is skipped where
/// there is none, with one message. The answer is measured once per run on
/// a probe of its own, never on the view under test, so wherever SwiftUI
/// draws AppKit controls, such a test runs and a missing control still
/// fails it.
@MainActor
enum SwiftUIControlDrawing {
    /// The one message every test skipped for want of AppKit controls gives.
    nonisolated static let drawnByItselfMessage =
        "This macOS draws SwiftUI's pop-up buttons, checkboxes, radio buttons, and sliders itself, with no AppKit control for a test to find as a view (TL33)"

    /// This run's answer, true where SwiftUI draws AppKit controls: nil
    /// until first asked, then the measured one, unless `assuming(_:_:)` has
    /// put another in its place for a while.
    fileprivate static var verdict: Bool?

    /// Run `body` as though this run's answer were `drawsAppKitControls`,
    /// then put back the answer it had, measured or not yet, even when
    /// `body` throws: for the tests of the skip itself, which must see both
    /// answers on every Mac.
    static func assuming(_ drawsAppKitControls: Bool, _ body: () throws -> Void) rethrows {
        let saved = verdict
        verdict = drawsAppKitControls
        defer { verdict = saved }
        try body()
    }
}

/// The measurement's probe: a menu picker and a checkbox in a grouped form,
/// as the settings tabs and sheets draw theirs, in a frame of the hosting
/// window's size, so the window never follows the form's width.
private struct ControlDrawingProbe: View {
    /// The picker's choice.
    @State private var choice = 0
    /// The checkbox's state.
    @State private var isOn = false

    var body: some View {
        Form {
            Picker("Control drawing probe", selection: $choice) {
                Text("One").tag(0)
                Text("Two").tag(1)
            }
            Toggle("Control drawing probe", isOn: $isOn)
                .toggleStyle(.checkbox)
        }
        .formStyle(.grouped)
        .frame(width: 450, height: 600)
    }
}

extension XCTestCase {
    /// Whether SwiftUI draws its pickers, checkboxes, radio buttons, and
    /// sliders as AppKit controls in this run (see `SwiftUIControlDrawing`).
    /// The first call measures it: it hosts `ControlDrawingProbe`, as
    /// `withHostedView` hosts a view under test, and waits, as that waits out
    /// a slow first render, for a pop-up button and a checkbox among the
    /// views AppKit drew, or for the same two among what an accessibility
    /// client finds: once those are there with no AppKit view behind them,
    /// SwiftUI has drawn them itself, and waiting longer brings none (it took
    /// the whole five seconds of every run on macOS 27). A wrong answer
    /// fails `testSwiftUIDrawsItsOwnControlsFromMacOS27On`. Later calls
    /// return that answer.
    @MainActor
    func swiftUIDrawsAppKitControls() -> Bool {
        if let verdict = SwiftUIControlDrawing.verdict {
            return verdict
        }
        var drawn = false
        withHostedView(
            ControlDrawingProbe(),
            until: { self.drawsAppKitPopUpAndCheckbox(in: $0) || self.clientFindsPopUpAndCheckbox(in: $0) }
        ) { hostingView in
            // AppKit's views come with what a client finds; a moment more for one that comes just after.
            if !drawsAppKitPopUpAndCheckbox(in: hostingView) { settleHostedView(hostingView) }
            drawn = drawsAppKitPopUpAndCheckbox(in: hostingView)
            if !drawn {
                // Say once, in the run's log, why the tests that find these
                // controls as views are skipped.
                print(
                    "SWIFTUI_DRAWS_ITS_OWN_CONTROLS: a hosted picker and checkbox drew no NSPopUpButton and no "
                        + "checkbox NSButton; tests that find those controls as AppKit views are skipped"
                )
            }
        }
        SwiftUIControlDrawing.verdict = drawn
        return drawn
    }

    /// Skip the running test, with the one message saying why, unless
    /// SwiftUI draws its pickers, checkboxes, radio buttons, and sliders as
    /// AppKit controls in this run. Every test that finds one of those as a
    /// view calls this before it hosts anything.
    @MainActor
    func skipUnlessSwiftUIDrawsAppKitControls() throws {
        guard swiftUIDrawsAppKitControls() else {
            throw XCTSkip(SwiftUIControlDrawing.drawnByItselfMessage)
        }
    }

    /// Whether `hostingView` holds both an AppKit pop-up button and an
    /// AppKit checkbox (an untitled button, its words drawn beside it), as
    /// the probe's form does wherever SwiftUI draws AppKit controls.
    @MainActor
    private func drawsAppKitPopUpAndCheckbox(in hostingView: NSView) -> Bool {
        !descendants(of: hostingView, as: NSPopUpButton.self).isEmpty
            && descendants(of: hostingView, as: NSButton.self).contains { !($0 is NSPopUpButton) && $0.title.isEmpty }
    }

    /// Whether an accessibility client finds both of the probe's controls in
    /// `hostingView`'s window, whoever drew them: the form is drawn.
    @MainActor
    private func clientFindsPopUpAndCheckbox(in hostingView: NSView) -> Bool {
        Set(clientControls(in: hostingView).map(\.role)).isSuperset(of: ["AXPopUpButton", "AXCheckBox"])
    }
}

// MARK: - Hosted controls as an accessibility client finds them

/// One element of a hosted window as an accessibility client such as
/// VoiceOver finds it: through the accessibility server, the one way to
/// reach the controls SwiftUI draws itself from macOS 27 on
/// (`SwiftUIControlDrawing`), which no in-process read finds. Each property
/// asks the element afresh, so a value read after a change is the new one.
///
/// A process may ask the server about its own windows without Accessibility
/// permission: a probe that macOS did not trust (`AXIsProcessTrusted()`
/// false) read its own hosted pop-up button and checkbox, and pressed them
/// (November 30, 2026, macOS 27.2.1, TL33). Every request is made on the main
/// thread: AppKit answers a process's requests about its own windows on the
/// thread that makes them, and SwiftUI's controls must be asked there (a
/// press asked on another thread stops at SwiftUI's main-thread check,
/// which ends the test host).
@MainActor
struct ClientControl {
    /// The element, as the accessibility server names it.
    let element: AXUIElement

    /// The element's role, such as "AXPopUpButton".
    var role: String { text(kAXRoleAttribute) }
    /// The element's subrole, such as "AXSwitch"; empty when it has none.
    var subrole: String { text(kAXSubroleAttribute) }
    /// How VoiceOver names the role, such as "pop up button" or "switch".
    var roleDescription: String { text(kAXRoleDescriptionAttribute) }

    /// The name VoiceOver speaks: the element's description (an
    /// accessibility label), else its title, else the text of the element
    /// that titles it (the label SwiftUI draws beside a picker, switch, or
    /// slider), else, while an empty text field shows it, its placeholder;
    /// empty when it has none. A filled field speaks no placeholder (REV13),
    /// so a field named by its placeholder alone has no name once it holds
    /// text, and a label check of it fails.
    var label: String {
        for attribute in [kAXDescriptionAttribute, kAXTitleAttribute] {
            let found = text(attribute)
            if !found.isEmpty { return found }
        }
        if let title = attribute(kAXTitleUIElementAttribute), CFGetTypeID(title) == AXUIElementGetTypeID() {
            // The type was checked above, so the cast cannot fail.
            let titleElement = ClientControl(element: unsafeDowncast(title, to: AXUIElement.self))
            for attribute in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                let found = titleElement.text(attribute)
                if !found.isEmpty { return found }
            }
        }
        return value.isEmpty ? text(kAXPlaceholderValueAttribute) : ""
    }

    /// The element's value as text, such as a pop-up's chosen item or a
    /// checkbox's 0 or 1; empty when it has none.
    var value: String { text(kAXValueAttribute) }

    /// Whether the element is available, as VoiceOver says "dimmed" when it
    /// is not.
    var isEnabled: Bool { (attribute(kAXEnabledAttribute) as? Bool) ?? false }

    /// Where the element lies on the screen, its origin at the top left and
    /// y growing downward, as the server gives it; empty when it gives none.
    var frame: CGRect {
        var origin = CGPoint.zero
        var size = CGSize.zero
        if let position = attribute(kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID() {
            // The type was checked above, so the cast cannot fail.
            AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin)
        }
        if let extent = attribute(kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID() {
            AXValueGetValue(unsafeDowncast(extent, to: AXValue.self), .cgSize, &size)
        }
        return CGRect(origin: origin, size: size)
    }

    /// The element as a failure names it.
    var summary: String { "\(roleDescription) '\(label)' = '\(value)'" }

    /// Asks the element to perform `action`, such as `kAXPressAction`, as
    /// VoiceOver asks it; returns whether the server says it did.
    @discardableResult
    func perform(_ action: String) -> Bool {
        AXUIElementPerformAction(element, action as CFString) == .success
    }

    /// Sets `attribute` to `value`, as VoiceOver sets a slider's value;
    /// returns whether the server says it did.
    @discardableResult
    func set(_ attribute: String, to value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success
    }

    /// `attribute` as a number, or nil when it is none.
    func number(_ attribute: String) -> Double? {
        (self.attribute(attribute) as? NSNumber)?.doubleValue
    }

    /// `attribute` as text: a string as it is, anything else as it prints;
    /// empty when the element has none.
    func text(_ attribute: String) -> String {
        guard let value = self.attribute(attribute) else { return "" }
        if let text = value as? String { return text }
        return "\(value)"
    }

    /// `attribute` as the server gives it, or nil when the element has none
    /// or the request failed.
    func attribute(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }
}

/// A pop-up button as an accessibility client finds it: SwiftUI's own from
/// macOS 27 on, an `NSPopUpButton` before. It answers what the tests asked of
/// an `NSPopUpButton`, through the server: its chosen item, its items, and a
/// choice among them, which open its menu as VoiceOver opens it.
@MainActor
struct ClientPopUp {
    /// The pop-up button's element.
    let control: ClientControl
    /// The window it was found in, whose scroll views bring it into view
    /// before a press (`scrollIntoView()`).
    weak var window: NSWindow?

    /// The name VoiceOver speaks for it.
    var label: String { control.label }
    /// Whether it is available.
    var isEnabled: Bool { control.isEnabled }
    /// Where it lies on the screen (`ClientControl.frame`).
    var frame: CGRect { control.frame }
    /// The title of the chosen item, its value; nil when none is chosen.
    var titleOfSelectedItem: String? {
        let chosen = control.value
        return chosen.isEmpty ? nil : chosen
    }

    /// The titles of the items its menu lists, separators and hidden items
    /// left out, read by opening the menu as VoiceOver does and closing it
    /// untouched (`withOpenMenu(_:)`); empty where no menu opened.
    var itemTitles: [String] {
        withOpenMenu { menu in ClientMenus.listedItems(of: menu).map(\.title) } ?? []
    }

    /// Its menu, through which a test chooses an item as before
    /// (`ClientPopUpMenu.performActionForItem(at:)`).
    var menu: ClientPopUpMenu? { ClientPopUpMenu(popUp: self) }

    /// Opens the pop-up's menu as VoiceOver does, with a press
    /// (`kAXPressAction`), hands the open menu to `body` while AppKit tracks
    /// it, then closes it, and returns what `body` returned.
    ///
    /// SwiftUI opens the menu after the press returns, from a block of the
    /// run loop, and `body` runs from a timer of the run loop, which fires
    /// while AppKit tracks a menu wherever the press was made: in a
    /// synchronous test and in an async test's body alike (`ClientMenuSession`,
    /// TL33). A menu left open is closed after 5 seconds. Returns nil where
    /// no menu opened, or none was read, within 5 seconds, and anywhere but
    /// on a GitHub runner, where a menu would open on the user's screen
    /// (`skipUnlessMenusMayOpen()`).
    func withOpenMenu<Result>(_ body: @escaping (NSMenu) -> Result) -> Result? {
        guard TestMachine.isGitHubRunner else { return nil }
        var result: Result?
        let session = ClientMenuSession { menu in result = body(menu) }
        NotificationCenter.default.addObserver(
            session,
            selector: #selector(ClientMenuSession.menuBeganTracking(_:)),
            name: NSMenu.didBeginTrackingNotification,
            object: nil
        )
        defer {
            NotificationCenter.default.removeObserver(session)
            session.end()
        }
        // Brought into view first, as VoiceOver brings the control it moves
        // to: a scroll view scrolls to it.
        control.perform("AXScrollToVisible")
        scrollIntoView()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let pressed = control.perform(kAXPressAction)
        let deadline = Date().addingTimeInterval(5)
        while !session.isDone, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        if !session.isDone {
            // Say in the run's log which pop-up's menu went unread, whether a
            // menu opened at all, and where the pop-up lay in its window, for
            // whoever reads the failure.
            print(
                "CLIENT_MENU_UNREAD: '\(label)' enabled \(isEnabled), pressed \(pressed), "
                    + "a menu opened \(session.hasOpened), at \(frame) in a window at \(windowFrame)"
            )
        }
        return session.isDone ? result : nil
    }

    /// Scrolls each scroll view of the pop-up's window that holds it until
    /// it shows, as AppKit's own `scrollToVisible(_:)` does, for a scroll
    /// view that does not answer the server's request to.
    private func scrollIntoView() {
        guard let window, let content = window.contentView, let mainScreen = NSScreen.screens.first else { return }
        let place = frame
        guard place.width > 0, place.height > 0 else { return }
        // The server's place has its origin at the top left of the main
        // screen, y growing downward; AppKit's, at its bottom left, upward.
        let onScreen = NSRect(x: place.minX, y: mainScreen.frame.maxY - place.maxY, width: place.width, height: place.height)
        let inWindow = window.convertFromScreen(onScreen)
        for scrollView in Self.scrollViews(in: content) {
            guard let document = scrollView.documentView else { continue }
            let inDocument = document.convert(inWindow, from: nil)
            if document.bounds.intersects(inDocument) {
                document.scrollToVisible(inDocument)
            }
        }
    }

    /// Every scroll view in `view`, `view` itself included, depth first.
    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        let own: [NSScrollView] = (view as? NSScrollView).map { [$0] } ?? []
        return own + view.subviews.flatMap { scrollViews(in: $0) }
    }

    /// Where the pop-up's window lies on the screen, as the server gives it;
    /// empty when it gives none.
    private var windowFrame: CGRect {
        guard let window = control.attribute(kAXWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() else { return .zero }
        // The type was checked above, so the cast cannot fail.
        return ClientControl(element: unsafeDowncast(window, to: AXUIElement.self)).frame
    }
}

/// A pop-up button's menu as a test reaches it through `ClientPopUp.menu`.
@MainActor
struct ClientPopUpMenu {
    /// The pop-up button whose menu it is.
    let popUp: ClientPopUp

    /// How many items the menu lists (`ClientPopUp.itemTitles`).
    var numberOfItems: Int { popUp.itemTitles.count }

    /// Chooses the item at `index` of those the menu lists, as VoiceOver's
    /// choice in the open menu does: the menu is opened, the item's action
    /// performed, and the menu closed. An index past the items chooses
    /// nothing.
    func performActionForItem(at index: Int) {
        _ = popUp.withOpenMenu { menu in
            let listed = ClientMenus.listedItems(of: menu)
            guard listed.indices.contains(index), let place = menu.items.firstIndex(of: listed[index]) else { return }
            menu.performActionForItem(at: place)
        }
    }
}

/// What the tests read of an open menu.
@MainActor
enum ClientMenus {
    /// The items `menu` lists: not separators, not hidden.
    static func listedItems(of menu: NSMenu) -> [NSMenuItem] {
        menu.items.filter { !$0.isSeparatorItem && !$0.isHidden }
    }
}

/// One opening of a pop-up's menu by an accessibility client's press: it
/// waits for AppKit to begin tracking a menu, then, from a timer of the run
/// loop, once the menu is up, hands it to its work and closes it.
///
/// The work runs from a timer of the run loop's common modes, which fires
/// while AppKit tracks a menu wherever the press was made, as VoiceOver's
/// requests are answered from the run loop while a menu is open. It never
/// runs from the main queue: a turn of the run loop inside one of the main
/// queue's own jobs never runs that queue, and an async test's body is such
/// a job, so a menu opened there went unread and closed after 5 seconds,
/// and nine pop-ups seemed to open no menu (TL33).
@MainActor
final class ClientMenuSession: NSObject {
    /// The work to do with the open menu, dropped once done or ended.
    private var work: ((NSMenu) -> Void)?
    /// The menu AppKit began tracking, once it has.
    private var menu: NSMenu?
    /// The timer that closes a menu left open.
    private var timer: Timer?
    /// Whether the work is done and the menu closed.
    private(set) var isDone = false

    /// Whether AppKit began tracking a menu, read or not.
    var hasOpened: Bool { menu != nil }

    /// A session that does `work` with the menu it sees open.
    init(work: @escaping (NSMenu) -> Void) {
        self.work = work
    }

    /// AppKit began tracking a menu: the first one is the pop-up's. The work
    /// runs at once from the run loop, and a menu kept open for any reason
    /// is closed after 5 seconds, so no test waits on it.
    @objc func menuBeganTracking(_ notification: Notification) {
        guard menu == nil, let opened = notification.object as? NSMenu else { return }
        menu = opened
        schedule(after: 0) { session in session.finish() }
        timer = schedule(after: 5) { session in session.menu?.cancelTracking() }
    }

    /// Ends the session once its caller stops waiting: work not yet done is
    /// dropped, so nothing acts on the menu after the read has returned, a
    /// menu still open is closed, and the closing timer is stopped.
    func end() {
        work = nil
        if !isDone {
            menu?.cancelTracking()
        }
        timer?.invalidate()
    }

    /// Does the work with the open menu, then closes it.
    private func finish() {
        guard let menu, !isDone else { return }
        work?(menu)
        work = nil
        menu.cancelTracking()
        timer?.invalidate()
        isDone = true
    }

    /// Runs `action` with this session from a timer of the main run loop's
    /// common modes after `delay` seconds, unless the session is gone by
    /// then, and returns the timer.
    @discardableResult
    private func schedule(after delay: TimeInterval, _ action: @escaping @MainActor (ClientMenuSession) -> Void) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let session = self else { return }
                action(session)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

/// A checkbox or a radio button as an accessibility client finds it:
/// SwiftUI's own from macOS 27 on, an untitled `NSButton` before. It answers
/// what the tests asked of the `NSButton`, through the server.
@MainActor
struct ClientButton {
    /// The button's element.
    let control: ClientControl

    /// The name VoiceOver speaks for it.
    var label: String { control.label }
    /// Whether it is available.
    var isEnabled: Bool { control.isEnabled }
    /// Where it lies on the screen (`ClientControl.frame`).
    var frame: CGRect { control.frame }
    /// Its state as an `NSButton`'s reads: on for a value of 1, mixed for 2,
    /// off otherwise.
    var state: NSControl.StateValue {
        switch control.value {
        case "1": return .on
        case "2": return .mixed
        default: return .off
        }
    }

    /// Presses it as VoiceOver does (`kAXPressAction`), as a click would.
    func performClick(_ sender: Any?) {
        control.perform(kAXPressAction)
    }
}

/// A slider as an accessibility client finds it: SwiftUI's own from macOS
/// 27 on, an `NSSlider` before. It answers what the tests asked of the
/// `NSSlider`, through the server.
@MainActor
struct ClientSlider {
    /// The slider's element.
    let control: ClientControl

    /// The name VoiceOver speaks for it.
    var label: String { control.label }
    /// Whether it is available.
    var isEnabled: Bool { control.isEnabled }
    /// The least value it takes.
    var minValue: Double { control.number(kAXMinValueAttribute) ?? 0 }
    /// The greatest value it takes.
    var maxValue: Double { control.number(kAXMaxValueAttribute) ?? 0 }
    /// Its value, which setting moves it, as VoiceOver sets it and as a drag
    /// that ends there does.
    var doubleValue: Double {
        get { control.number(kAXValueAttribute) ?? 0 }
        nonmutating set { control.set(kAXValueAttribute, to: NSNumber(value: newValue)) }
    }
}

// MARK: - Reads and presses by the names an in-process element answered to

/// One custom action of an element, such as "Reset to default", as an
/// accessibility client lists it.
@MainActor
struct ClientCustomAction {
    /// The name VoiceOver speaks for the action.
    let name: String
    /// The element that offers the action.
    let control: ClientControl
    /// The action as the server names it, which asks for it to be performed.
    let serverName: String

    /// Performs the action as VoiceOver does; returns whether the server says
    /// it did.
    @discardableResult
    func perform() -> Bool { control.perform(serverName) }
}

/// What the tests that read an element asked of it in-process, answered
/// through the accessibility server as VoiceOver asks it, under the names
/// they asked it by, so a test reads an element the same way whether
/// SwiftUI or AppKit drew it, on every macOS (TL33).
extension ClientControl {
    /// The words VoiceOver speaks for the element: a static text's own words
    /// (SwiftUI puts a Text's accessibility label in its value, and its
    /// `label` only names the title beside it: train 1201-1119 read "Duration:
    /// 1:04:00" as the value of a text labelled "Duration"), otherwise
    /// `label`; nil when it has none.
    func accessibilityLabel() -> String? {
        let spoken = role == "AXStaticText" && !value.isEmpty ? value : label
        return spoken.isEmpty ? nil : spoken
    }

    /// The words of the element's description, title, and value, the
    /// attributes VoiceOver speaks its name and value from, each that has
    /// any. Words found in two of them are heard twice, as a description
    /// repeated as a value is.
    var spokenTexts: [String] {
        [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute].map { text($0) }.filter { !$0.isEmpty }
    }

    /// The element's value as the server gives it: text for a pop-up or a
    /// text field, a number for a checkbox or a slider; nil when it has none.
    func accessibilityValue() -> Any? {
        attribute(kAXValueAttribute)
    }

    /// The words that stand for the value when VoiceOver speaks it, such as
    /// "5 symbols" for a stepper; nil when the element has none.
    func accessibilityValueDescription() -> String? {
        attribute(kAXValueDescriptionAttribute) as? String
    }

    /// The element's identifier, such as the one a VoiceOver focus request
    /// looks for; empty when it has none.
    func accessibilityIdentifier() -> String {
        text(kAXIdentifierAttribute)
    }

    /// The element's hint, which VoiceOver reads after its name; nil when
    /// it has none.
    func accessibilityHelp() -> String? {
        attribute(kAXHelpAttribute) as? String
    }

    /// How many characters the element's text holds; nil when the element
    /// gives no count.
    func accessibilityNumberOfCharacters() -> Int? {
        number(kAXNumberOfCharactersAttribute).map { Int($0) }
    }

    /// The element's role; nil when it has none.
    func accessibilityRole() -> NSAccessibility.Role? {
        let named = role
        return named.isEmpty ? nil : NSAccessibility.Role(rawValue: named)
    }

    /// Whether the element is available (`isEnabled`).
    func isAccessibilityEnabled() -> Bool { isEnabled }

    /// Presses the element as VoiceOver does; returns whether the server says
    /// it did.
    @discardableResult
    func accessibilityPerformPress() -> Bool { perform(kAXPressAction) }

    /// Raises the element's value one step, as VoiceOver's increment does a
    /// stepper's or slider's; returns whether the server says it did.
    @discardableResult
    func accessibilityPerformIncrement() -> Bool { perform(kAXIncrementAction) }

    /// Lowers the element's value one step; returns whether the server says
    /// it did.
    @discardableResult
    func accessibilityPerformDecrement() -> Bool { perform(kAXDecrementAction) }

    /// The elements directly below it, in the order the server gives them.
    func accessibilityChildren() -> [ClientControl] {
        ((attribute(kAXChildrenAttribute) as? [AXUIElement]) ?? []).map { ClientControl(element: $0) }
    }

    /// Every attribute the element has, as text, for a failure's message.
    var attributeDump: String {
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(element, &names) == .success, let listed = names as? [String] else { return "no attributes" }
        return listed.map { "\($0)=\(text($0))" }.joined(separator: "; ")
    }

    /// The element and every element below it, depth first in the order the
    /// server gives them.
    func accessibilityDescendants() -> [ClientControl] {
        [self] + accessibilityChildren().flatMap { $0.accessibilityDescendants() }
    }

    /// The custom actions VoiceOver offers on the element, such as "Reset to
    /// default", in the order the server lists them. The server names each
    /// as "Name:<words>" with the action's target and selector after it; the
    /// standard actions (press, increment, show menu) are left out.
    func accessibilityCustomActions() -> [ClientCustomAction] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success, let listed = names as? [String] else { return [] }
        // In the order the server lists them, which is the order VoiceOver
        // offers them: a test that asserts the app's order fails where the
        // server's differs (train 1201-0456 listed a row's actions reversed).
        return listed.compactMap { action in
            if action.hasPrefix("Name:") {
                let name = String(action.dropFirst("Name:".count).prefix { $0 != "\n" })
                return ClientCustomAction(name: name, control: self, serverName: action)
            }
            return action.hasPrefix("AX") ? nil : ClientCustomAction(name: action, control: self, serverName: action)
        }
    }
}

extension AccessibleControl {
    /// The control for `client` as VoiceOver reads it; nil for a plain
    /// group, the window itself, or one of the window's own title-bar buttons,
    /// which VoiceOver does not land on as part of the view.
    @MainActor
    init?(client: ClientControl) {
        let roleName = client.role
        guard !roleName.isEmpty, roleName != "AXGroup", roleName != "AXWindow",
              !AccessibilityClientRead.titleBarSubroles.contains(client.subrole) else { return nil }
        self.init(
            element: client,
            role: NSAccessibility.Role(rawValue: roleName),
            label: client.accessibilityLabel() ?? "",
            title: client.text(kAXTitleAttribute),
            valueDescription: client.text(kAXValueDescriptionAttribute),
            hint: client.text(kAXHelpAttribute)
        )
    }
}

/// What reading a hosted window as an accessibility client looks for.
enum AccessibilityClientRead {
    /// The roles of the controls VoiceOver lands on and names; a window's
    /// own title-bar buttons are left out by their subroles.
    static let controlRoles: Set<String> = [
        "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXSlider", "AXButton", "AXIncrementor",
        "AXTextField", "AXComboBox", "AXMenuButton",
    ]

    /// The subroles of a window's title-bar buttons, which are the window's
    /// and not the view's.
    static let titleBarSubroles: Set<String> = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"]

    /// The subroles of the parts of a control, which VoiceOver does not land
    /// on as controls of their own: a stepper's arrows and a slider's pages.
    static let partSubroles: Set<String> = ["AXIncrementArrow", "AXDecrementArrow", "AXIncrementPage", "AXDecrementPage"]

    /// The most elements one read visits, and how deep it goes, so a runaway
    /// tree cannot hold a test.
    static let elementLimit = 20_000
    static let depthLimit = 60
}

extension XCTestCase {
    /// Skip the running test, saying why, anywhere but on a GitHub runner:
    /// it opens a pop-up's menu as VoiceOver does (`ClientPopUp.itemTitles`,
    /// `ClientPopUpMenu.performActionForItem(at:)`), and a menu opens on the
    /// screen, where the user would see and hear it.
    @MainActor
    func skipUnlessMenusMayOpen() throws {
        try TestMachine.skipUnlessGitHubRunner("It opens a pop-up's menu as VoiceOver does, which shows on the screen")
    }

    /// Every element of `view`'s window an accessibility client finds, depth
    /// first in the order the server gives them.
    ///
    /// The window need not be on screen: AppKit lists only shown windows to
    /// clients, so the window is listed in their place for the walk, and the
    /// list is given back to AppKit after it (`setAccessibilityWindows(nil)`
    /// gives AppKit its own list again); the elements found go on answering
    /// after that. Nothing is pressed or changed.
    @MainActor
    func clientElements(in view: NSView) -> [ClientControl] {
        guard let window = view.window else { return [] }
        NSApp.setAccessibilityWindows([window])
        defer { NSApp.setAccessibilityWindows(nil) }
        let application = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 2)
        var found: [ClientControl] = []
        // Depth first, children in the order the server gives them, bounded
        // in depth and in elements visited.
        var pending: [(element: AXUIElement, depth: Int)] = clientChildren(of: application, kAXWindowsAttribute)
            .reversed().map { (element: $0, depth: 0) }
        while found.count < AccessibilityClientRead.elementLimit, let next = pending.popLast() {
            found.append(ClientControl(element: next.element))
            guard next.depth < AccessibilityClientRead.depthLimit else { continue }
            // Reversed, so the first child is the next one taken.
            pending += clientChildren(of: next.element, kAXChildrenAttribute).reversed()
                .map { (element: $0, depth: next.depth + 1) }
        }
        return found
    }

    /// The controls VoiceOver lands on and names in `view`'s window
    /// (`AccessibilityClientRead.controlRoles`), in the order the server
    /// gives them, the window's own title-bar buttons and the parts of
    /// controls left out.
    @MainActor
    func clientControls(in view: NSView) -> [ClientControl] {
        clientElements(in: view).filter { control in
            let subrole = control.subrole
            return AccessibilityClientRead.controlRoles.contains(control.role)
                && !AccessibilityClientRead.titleBarSubroles.contains(subrole)
                && !AccessibilityClientRead.partSubroles.contains(subrole)
        }
    }

    /// The names and values in `view`'s window that hold any of `parts`, as an accessibility client finds them: one that is
    /// read twice is there twice.
    @MainActor
    func clientWords(saying parts: [String], in view: NSView) -> [String] {
        clientElements(in: view).flatMap { [$0.label, $0.value] }.filter { words in parts.contains { words.contains($0) } }
    }

    /// The pop-up buttons in `view`'s window, in reading order.
    @MainActor
    func clientPopUps(in view: NSView) -> [ClientPopUp] {
        clientInReadingOrder(clientElements(in: view).filter { $0.role == "AXPopUpButton" })
            .map { ClientPopUp(control: $0, window: view.window) }
    }

    /// The checkboxes in `view`'s window, switches left out, in reading order.
    @MainActor
    func clientCheckboxes(in view: NSView) -> [ClientButton] {
        clientInReadingOrder(clientElements(in: view).filter { $0.role == "AXCheckBox" && $0.subrole != "AXSwitch" })
            .map(ClientButton.init(control:))
    }

    /// The radio buttons in `view`'s window, in reading order.
    @MainActor
    func clientRadioButtons(in view: NSView) -> [ClientButton] {
        clientInReadingOrder(clientElements(in: view).filter { $0.role == "AXRadioButton" }).map(ClientButton.init(control:))
    }

    /// The sliders in `view`'s window, in reading order.
    @MainActor
    func clientSliders(in view: NSView) -> [ClientSlider] {
        clientInReadingOrder(clientElements(in: view).filter { $0.role == "AXSlider" }).map(ClientSlider.init(control:))
    }

    /// `controls` in reading order, as the window shows them: top to bottom,
    /// then left to right, where two share a line.
    @MainActor
    func clientInReadingOrder(_ controls: [ClientControl]) -> [ClientControl] {
        controls.map { (control: $0, frame: $0.frame) }
            .sorted { first, second in
                let (firstRow, secondRow) = (first.frame.midY.rounded(), second.frame.midY.rounded())
                return firstRow != secondRow ? firstRow < secondRow : first.frame.minX < second.frame.minX
            }
            .map(\.control)
    }

    /// The elements `attribute` of `element` lists, or none.
    @MainActor
    private func clientChildren(of element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        (ClientControl(element: element).attribute(attribute) as? [AXUIElement]) ?? []
    }
}

// MARK: - Hosted jump panels

extension XCTestCase {
    /// Hosts `panel` offscreen in a frame of its own fixed size, so the
    /// window never follows its content, waits until its text field holds
    /// `text` (the panel fills it as it opens), and passes that field's
    /// accessibility attributes and every control's to `body`, read as an
    /// accessibility client reads them.
    @MainActor
    func withHostedField<Panel: View>(
        _ panel: Panel,
        holding text: String,
        _ body: (HostedField, [AccessibleControl]) throws -> Void
    ) throws {
        let size = NSSize(width: 640, height: 120)
        try withHostedView(
            panel.frame(width: size.width, height: size.height),
            size: size,
            until: { hostingView in
                self.accessibleControls(in: hostingView).contains {
                    $0.role == .textField && ($0.element.accessibilityValue() as? String) == text
                }
            }
        ) { hostingView in
            let controls = accessibleControls(in: hostingView)
            let control = try XCTUnwrap(
                controls.first { $0.role == .textField },
                "no text field among \(controls.map { "\($0.role.rawValue) \($0.label)" })"
            )
            try body(HostedField(control: control, hostingView: hostingView), controls)
        }
    }

    /// A hosted panel's text field as VoiceOver reads it, with the view
    /// hosting it.
    struct HostedField {
        let control: AccessibleControl
        let hostingView: NSView

        var element: ClientControl { control.element }
        var role: NSAccessibility.Role { control.role }
        var label: String { control.label }
        var hint: String { control.hint }
    }
}

// MARK: - Announcements

/// One VoiceOver announcement captured during a test, with the window its
/// caller asked to post from (nil when the caller named none).
struct RecordedAnnouncement {
    let announcement: VoiceOverAnnouncement
    let window: NSWindow?
}

/// Collects what `VoiceOverAnnouncer` is asked to announce while a test
/// records, so nothing reaches VoiceOver on the machine running the tests.
@MainActor
final class AnnouncementRecorder {
    /// Every announcement so far, oldest first.
    private(set) var recorded: [RecordedAnnouncement] = []

    /// The announcements alone, for comparing messages and priorities.
    var announcements: [VoiceOverAnnouncement] {
        recorded.map(\.announcement)
    }

    fileprivate func record(_ announcement: VoiceOverAnnouncement, window: NSWindow?) {
        recorded.append(RecordedAnnouncement(announcement: announcement, window: window))
    }
}

extension XCTestCase {
    /// Run `body` with VoiceOver announcements recorded instead of posted,
    /// then put the previous poster back, even when `body` throws.
    /// - Returns: The recorder holding everything `body` announced.
    @MainActor
    @discardableResult
    func recordingAnnouncements(_ body: () throws -> Void) rethrows -> AnnouncementRecorder {
        try recordingAnnouncementsAsHeard { _ in try body() }
    }

    /// Run `body` as `recordingAnnouncements(_:)` does, and give it the
    /// recorder, for a body that waits until something is announced rather
    /// than for a time by which it should have been.
    /// - Returns: The recorder holding everything `body` announced.
    @MainActor
    @discardableResult
    func recordingAnnouncementsAsHeard(_ body: (AnnouncementRecorder) throws -> Void) rethrows -> AnnouncementRecorder {
        let (recorder, previousPoster) = startRecordingAnnouncements()
        defer { VoiceOverAnnouncer.poster = previousPoster }
        try body(recorder)
        return recorder
    }

    /// Run `body`, which may suspend, with VoiceOver announcements recorded
    /// instead of posted, as `recordingAnnouncements(_:)` runs a body that
    /// does not, then put the previous poster back, even when `body` throws.
    /// Named apart from it, so a call in an async test that does not await
    /// still means that one.
    /// - Returns: The recorder holding everything announced while `body`
    ///   ran, by `body` and by the work it waited for.
    @MainActor
    @discardableResult
    func recordingAnnouncementsWhileAwaiting(_ body: () async throws -> Void) async rethrows -> AnnouncementRecorder {
        try await recordingAnnouncementsAsHeardWhileAwaiting { _ in try await body() }
    }

    /// Run `body` as `recordingAnnouncementsWhileAwaiting(_:)` does, and give
    /// it the recorder, for a body that waits until something is announced
    /// rather than for a time by which it should have been.
    /// - Returns: The recorder holding everything announced while `body` ran.
    @MainActor
    @discardableResult
    func recordingAnnouncementsAsHeardWhileAwaiting(
        _ body: (AnnouncementRecorder) async throws -> Void
    ) async rethrows -> AnnouncementRecorder {
        let (recorder, previousPoster) = startRecordingAnnouncements()
        defer { VoiceOverAnnouncer.poster = previousPoster }
        try await body(recorder)
        return recorder
    }
}

/// Puts a new recorder in place of VoiceOver's poster, and returns it with
/// the poster it replaced, for the caller to put back.
@MainActor
private func startRecordingAnnouncements() -> (recorder: AnnouncementRecorder, previousPoster: VoiceOverAnnouncer.Poster) {
    let recorder = AnnouncementRecorder()
    let previousPoster = VoiceOverAnnouncer.poster
    VoiceOverAnnouncer.poster = { announcement, window in
        recorder.record(announcement, window: window)
    }
    return (recorder, previousPoster)
}
