import AppKit
import SwiftUI
import XCTest
@testable import TextMouth

// MARK: - Hosted views

/// The attributes VoiceOver reads from one native control in a hosted
/// view. SwiftUI stores `accessibilityValue` text in AXValueDescription,
/// which VoiceOver speaks instead of a slider's or stepper's raw number.
struct AccessibleControl {
    let element: NSAccessibilityProtocol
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
        let hostingView = NSHostingView(rootView: view)
        let window = NSWindow(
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
        defer { window.close() }

        _ = waitUntil(timeout: 5) {
            hostingView.layoutSubtreeIfNeeded()
            return isReady(hostingView)
        }
        try body(hostingView)
    }

    /// Host `view` offscreen, wait for SwiftUI to create its AppKit
    /// controls, and pass their accessibility attributes to `body` while the
    /// window is still alive.
    ///
    /// Only controls AppKit exposes itself appear here: sliders, steppers,
    /// pop-up buttons, and a list's outline. SwiftUI builds the accessibility
    /// elements for its own text, toggles, and buttons lazily, only for a
    /// connected assistive app, so those are verified through the functions
    /// that produce their labels.
    ///
    /// Where this session exposes no accessibility elements for a hosted
    /// window's AppKit controls at all, as on a CI runner, the test is
    /// skipped before `view` is hosted (see `HostedWindowAccessibility`).
    @MainActor
    func withHostedControls<Content: View>(
        _ view: Content,
        _ body: ([AccessibleControl]) throws -> Void
    ) throws {
        try skipUnlessHostedWindowsExposeAccessibility()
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
    @MainActor
    func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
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

    /// Every accessibility element below `root` whose label is `label`,
    /// groups included.
    @MainActor
    func accessibilityElements(labelled label: String, in root: Any) -> [NSAccessibilityProtocol] {
        guard let node = root as? NSAccessibilityProtocol else { return [] }
        let match = node.accessibilityLabel() == label ? [node] : []
        return match + (node.accessibilityChildren() ?? []).flatMap {
            accessibilityElements(labelled: label, in: $0)
        }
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

    /// A key-down event for `key` in `window`, as the keyboard sends it; nil
    /// for a key the tests never press.
    @MainActor
    func keyDown(_ key: KeyEquivalent, in window: NSWindow) -> NSEvent? {
        keyEvent(.keyDown, for: key, in: window)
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
    private func keyEvent(_ type: NSEvent.EventType, for key: KeyEquivalent, in window: NSWindow) -> NSEvent? {
        // Virtual key codes of the keys the tests press.
        let keyCodes: [Character: UInt16] = [
            KeyEquivalent.return.character: 36,
            KeyEquivalent.escape.character: 53,
            KeyEquivalent.space.character: 49,
            KeyEquivalent.upArrow.character: 126,
            KeyEquivalent.downArrow.character: 125,
        ]
        guard let keyCode = keyCodes[key.character] else { return nil }
        let characters = String(key.character)
        // The keyboard flags arrow keys as function keys on the numeric pad.
        let isArrow = key == .upArrow || key == .downArrow
        return NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: isArrow ? [.function, .numericPad] : [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )
    }

    /// Presses `key` in `hostingView`'s window as the app receives a key:
    /// offered to the window as a key equivalent first, which a button with
    /// that shortcut takes, as `NSApplication` offers every key to the key
    /// window before its first responder sees it, and otherwise sent on to
    /// the control with keyboard focus. Returns whether a key equivalent
    /// took it; some macOS releases hand an offscreen window none.
    @MainActor
    func pressKey(_ key: KeyEquivalent, in hostingView: NSView) -> Bool {
        guard let window = hostingView.window, let event = keyDown(key, in: window) else { return false }
        if window.performKeyEquivalent(with: event) { return true }
        window.sendEvent(event)
        return false
    }

    /// Presses Return in `hostingView`'s window as the app receives a key
    /// (`pressKey(_:in:)`). Returns whether a key equivalent took it.
    @MainActor
    func pressReturnKey(in hostingView: NSView) -> Bool {
        pressKey(.return, in: hostingView)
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

    /// Depth-first collection of every accessibility element below `root`
    /// that is not a plain group, i.e. the controls VoiceOver can land on.
    @MainActor
    func accessibleControls(in root: Any) -> [AccessibleControl] {
        guard let node = root as? NSAccessibilityProtocol else { return [] }
        var controls: [AccessibleControl] = []
        if let role = node.accessibilityRole(), role != .group {
            controls.append(AccessibleControl(
                element: node,
                role: role,
                label: node.accessibilityLabel() ?? "",
                title: node.accessibilityTitle() ?? "",
                valueDescription: node.accessibilityValueDescription() ?? "",
                hint: node.accessibilityHelp() ?? ""
            ))
        }
        for child in node.accessibilityChildren() ?? [] {
            controls += accessibleControls(in: child)
        }
        return controls
    }

    /// The control labelled `label` among `controls`; fails the test,
    /// listing the labels there are, when there is none.
    func control(labelled label: String, in controls: [AccessibleControl]) throws -> AccessibleControl {
        try XCTUnwrap(controls.first { $0.label == label }, "no control is labelled \(label): \(controls.map(\.label))")
    }
}

// MARK: - Hosted-window accessibility

/// Whether this session exposes the AppKit controls SwiftUI draws in a
/// hosted window to accessibility, as every check that reads those controls
/// the way VoiceOver does needs it to.
///
/// The development Mac does: a hosting view's accessibility children hold
/// its sliders, steppers, pop-up buttons, and text fields. A GitHub Actions
/// macOS runner draws the same AppKit controls, and the checks that find
/// them as views pass there, but exposes none of them to accessibility, so
/// the checks that read them would fail for want of the capability rather
/// than for a missing control; there they are skipped instead, all with one
/// message. The answer is measured once per run on a probe of its own, never
/// on the view under test, so wherever the capability exists a control
/// missing from the view under test, or left without its label, still fails
/// its test.
@MainActor
enum HostedWindowAccessibility {
    /// The one message every test skipped for want of the capability gives.
    nonisolated static let unavailableMessage =
        "This session exposes no accessibility elements for the AppKit controls in a hosted window"

    /// This run's answer: nil until first asked, then the measured one,
    /// unless `assuming(_:_:)` has put another in its place for a while.
    fileprivate static var verdict: Bool?

    /// Run `body` as though this session's answer were `exposed`, then put
    /// back the answer it had, measured or not yet, even when `body` throws:
    /// for the tests of the skip itself, which must see both answers on
    /// every Mac.
    static func assuming(_ exposed: Bool, _ body: () throws -> Void) rethrows {
        let saved = verdict
        verdict = exposed
        defer { verdict = saved }
        try body()
    }
}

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

extension XCTestCase {
    /// Whether this session exposes the AppKit controls in a hosted window
    /// to accessibility (see `HostedWindowAccessibility`). The first call
    /// measures it: it hosts a labelled `LoneStepper` and waits, as
    /// `withHostedView` waits out a slow first render, for the stepper to
    /// appear among the window's accessibility elements. Later calls return
    /// that answer.
    @MainActor
    func hostedWindowsExposeAccessibility() -> Bool {
        if let verdict = HostedWindowAccessibility.verdict {
            return verdict
        }
        var exposed = false
        withHostedView(LoneStepper(label: "Accessibility probe"), until: { exposesAStepper($0) }) { hostingView in
            exposed = exposesAStepper(hostingView)
            if !exposed {
                // Say once, in the run's log, what the probe found: a stepper
                // drawn but not exposed is the missing capability, while no
                // stepper drawn at all would point at the probe instead.
                let drawn = descendants(of: hostingView, as: NSStepper.self).count
                print(
                    "HOSTED_ACCESSIBILITY_UNAVAILABLE: a hosted window drew \(drawn) AppKit stepper(s) "
                        + "and exposed none to accessibility; tests that read hosted controls are skipped"
                )
            }
        }
        HostedWindowAccessibility.verdict = exposed
        return exposed
    }

    /// Skip the running test, with the one message naming the capability,
    /// unless this session exposes the AppKit controls in a hosted window to
    /// accessibility. Every test that reads hosted controls through
    /// `accessibleControls(in:)` calls this first, through
    /// `withHostedControls` or on its own.
    @MainActor
    func skipUnlessHostedWindowsExposeAccessibility() throws {
        guard hostedWindowsExposeAccessibility() else {
            throw XCTSkip(HostedWindowAccessibility.unavailableMessage)
        }
    }

    /// Whether the accessibility elements below `hostingView` include a
    /// stepper, as they include the probe's wherever the capability exists.
    @MainActor
    private func exposesAStepper(_ hostingView: NSView) -> Bool {
        accessibleControls(in: hostingView).contains { $0.role == .incrementor }
    }
}

// MARK: - SwiftUI's own elements, read in-process

/// Whether SwiftUI exposes the accessibility elements of its own texts and
/// buttons to a test that reads a hosted view in-process, through
/// `accessibilityElements(labelled:in:)` or `accessibleControls(in:)`, as
/// every check that reads them that way needs it to.
///
/// The development Mac does not: SwiftUI builds those elements only for a
/// request that comes from an accessibility client through the
/// accessibility server, as VoiceOver's requests do, and never for an
/// in-process read, whatever switch is tried (measured October 30, 2026).
/// A check that reads them would wait out `withHostedView`'s five seconds
/// and then skip, on every run, so it is skipped up front instead, before
/// anything is hosted, with the one message below. The answer is measured
/// once per run on a probe button of its own, never on a view under test.
/// The button stands for SwiftUI's texts, toggles, and pop-ups as well,
/// none of which an in-process read finds here either; where SwiftUI
/// exposes some of them and not others, each test's own skip still guards
/// what it reads.
@MainActor
enum SwiftUIElementExposure {
    /// The one message every test skipped for want of the exposure gives.
    nonisolated static let unavailableMessage =
        "SwiftUI exposes the accessibility elements of its own texts and buttons only to an accessibility client, never to a test reading them in-process"

    /// The label of the probe button whose element the measurement looks
    /// for.
    nonisolated static let probeLabel = "SwiftUI exposure probe"

    /// This run's answer: nil until first asked, then the measured one,
    /// unless `assuming(_:_:)` has put another in its place for a while.
    fileprivate static var verdict: Bool?

    /// Run `body` as though this run's answer were `exposed`, then put back
    /// the answer it had, measured or not yet, even when `body` throws: for
    /// the tests of the skip itself, which must see both answers on every
    /// Mac.
    static func assuming(_ exposed: Bool, _ body: () throws -> Void) rethrows {
        let saved = verdict
        verdict = exposed
        defer { verdict = saved }
        try body()
    }
}

extension XCTestCase {
    /// Whether SwiftUI exposes its own elements to an in-process read in
    /// this run (see `SwiftUIElementExposure`). The first call measures it:
    /// it hosts a SwiftUI button labelled as the probe, as `withHostedView`
    /// hosts a view under test, and waits at most 2 seconds for an element
    /// with that label among the hosting view's accessibility elements.
    /// Later calls return that answer.
    @MainActor
    func swiftUIExposesItsOwnElements() -> Bool {
        if let verdict = SwiftUIElementExposure.verdict {
            return verdict
        }
        let label = SwiftUIElementExposure.probeLabel
        var exposed = false
        withHostedView(Button(label) {}.accessibilityLabel(label), until: { _ in true }) { hostingView in
            exposed = waitUntil(timeout: 2) {
                hostingView.layoutSubtreeIfNeeded()
                return !self.accessibilityElements(labelled: label, in: hostingView).isEmpty
            }
            if !exposed {
                // Say once, in the run's log, why the tests that read
                // SwiftUI's own elements in-process are skipped.
                print(
                    "SWIFTUI_ELEMENTS_UNEXPOSED: a hosted SwiftUI button was not among the hosting view's "
                        + "accessibility elements within 2 seconds; tests that read SwiftUI's own elements in-process are skipped"
                )
            }
        }
        SwiftUIElementExposure.verdict = exposed
        return exposed
    }

    /// Skip the running test, with the one message saying why, unless
    /// SwiftUI exposes its own elements to an in-process read in this run.
    /// Every test that reads SwiftUI's own texts or buttons in-process calls
    /// this before it hosts anything; a test that first checks what needs no
    /// window, or what AppKit draws, calls it once those checks are made.
    @MainActor
    func skipUnlessSwiftUIExposesItsOwnElements() throws {
        guard swiftUIExposesItsOwnElements() else {
            throw XCTSkip(SwiftUIElementExposure.unavailableMessage)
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
    /// views AppKit drew. Later calls return that answer.
    @MainActor
    func swiftUIDrawsAppKitControls() -> Bool {
        if let verdict = SwiftUIControlDrawing.verdict {
            return verdict
        }
        var drawn = false
        withHostedView(ControlDrawingProbe(), until: { self.drawsAppKitPopUpAndCheckbox(in: $0) }) { hostingView in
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
}

// MARK: - Hosted jump panels

extension XCTestCase {
    /// Hosts `panel` offscreen in a frame of its own fixed size, so the
    /// window never follows its content, waits until its text field holds
    /// `text` (the panel fills it as it opens), and passes that field's
    /// accessibility attributes and every control's to `body`. Skipped where
    /// hosted windows expose no accessibility elements.
    @MainActor
    func withHostedField<Panel: View>(
        _ panel: Panel,
        holding text: String,
        _ body: (HostedField, [AccessibleControl]) throws -> Void
    ) throws {
        try skipUnlessHostedWindowsExposeAccessibility()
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

        var element: NSAccessibilityProtocol { control.element }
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
        let (recorder, previousPoster) = startRecordingAnnouncements()
        defer { VoiceOverAnnouncer.poster = previousPoster }
        try body()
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
        let (recorder, previousPoster) = startRecordingAnnouncements()
        defer { VoiceOverAnnouncer.poster = previousPoster }
        try await body()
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
