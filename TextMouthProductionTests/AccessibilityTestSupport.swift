import AppKit
import ApplicationServices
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
    /// that is not a plain group, i.e. the controls VoiceOver can land on,
    /// read in-process; none where this session exposes no accessibility
    /// elements for a hosted window's AppKit controls
    /// (`HostedWindowAccessibility`), even after a read as an accessibility
    /// client has made AppKit expose them, so a test reads the same thing
    /// whichever tests ran before it in the process.
    @MainActor
    func accessibleControls(in root: Any) -> [AccessibleControl] {
        guard hostedWindowsExposeAccessibility() else { return [] }
        return inProcessControls(in: root)
    }

    /// `accessibleControls(in:)` whatever this session's answer, for the
    /// measurement of that answer.
    @MainActor
    fileprivate func inProcessControls(in root: Any) -> [AccessibleControl] {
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
            controls += inProcessControls(in: child)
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
/// its test. It is measured before the process's first read as an
/// accessibility client (`clientElements(in:)`): from that read on, AppKit
/// exposes a hosted window's AppKit controls in-process on a runner too
/// (TL33), and an answer that changed with the order of the tests would
/// make them flaky.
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
        inProcessControls(in: hostingView).contains { $0.role == .incrementor }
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
    /// slider), else a text field's placeholder; empty when it has none.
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
        return text(kAXPlaceholderValueAttribute)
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

    /// Whether work queued on the main queue runs while the caller turns the
    /// run loop: it does in a synchronous test, in a hosted part an async
    /// test hands to the run loop (`fromTheRunLoop(_:)`), and in the app; it
    /// never does in an async test's body (TL33). A block is queued, and the
    /// run loop turned until it has run or `timeout` seconds pass.
    static func mainQueueRunsWhileTurning(within timeout: TimeInterval = 0.25) -> Bool {
        var ran = false
        DispatchQueue.main.async { ran = true }
        let deadline = Date().addingTimeInterval(timeout)
        while !ran, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        return ran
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
private final class ClientMenuSession: NSObject {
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
        // The session's in-process answer is measured before its first read
        // as a client, which changes it (`HostedWindowAccessibility`).
        _ = hostedWindowsExposeAccessibility()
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

// MARK: - Hosted parts handed to the run loop

/// One hand-off of a hosted part from an async test's body to the main run
/// loop (`fromTheRunLoop(_:)`): the part runs from a block of the run loop,
/// and the test goes on with its outcome once it has run, or, should the run
/// loop never run the block, after a limit, with an error saying so.
/// Whichever comes first takes the suspended test, so it goes on once.
@MainActor
private final class RunLoopHandoff<Value: Sendable> {
    /// The suspended test, until the block starts or the limit passes.
    private var continuation: CheckedContinuation<Value, Error>?

    /// A hand-off that lets `continuation`'s test go on.
    init(_ continuation: CheckedContinuation<Value, Error>) {
        self.continuation = continuation
    }

    /// Runs `body` and lets the test go on with what it returned or threw,
    /// unless the limit already has.
    func run(_ body: @MainActor () throws -> Value) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: Result { try body() })
    }

    /// Lets the test go on with `RunLoopHandoffTimeout`, unless the block
    /// has started.
    func giveUp(after limit: TimeInterval) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(throwing: RunLoopHandoffTimeout(seconds: limit))
    }
}

/// The main run loop did not run a hosted part handed to it in time.
struct RunLoopHandoffTimeout: Error, CustomStringConvertible {
    /// How long the hand-off waited.
    let seconds: TimeInterval

    var description: String {
        "The main run loop did not run the hosted part handed to it within \(Int(seconds)) seconds"
    }
}

extension XCTestCase {
    /// Runs `body`, a hosted part of an async test, from a block of the main
    /// run loop, and returns what it returned, or throws what it threw, once
    /// it has run.
    ///
    /// XCTest runs an async test's body on the main actor, as jobs of the
    /// main queue, and Core Foundation runs the main queue only from a turn
    /// of the run loop that is not itself inside one of its jobs. So turning
    /// the run loop in the body (`waitUntil`, `withHostedView`) runs timers,
    /// sources, and run-loop blocks, but never the main queue: work queued
    /// there waits until the body suspends (TL33). In a block of the run loop
    /// the main queue runs while it turns, as it does in a synchronous test
    /// and in the app, which meets VoiceOver's requests from its run loop,
    /// never inside a job of the main queue.
    ///
    /// The block runs at the run loop's next turn: the test's own jobs are
    /// the main queue's, so XCTest turns the run loop in a common mode, the
    /// only kind in which Core Foundation runs the main queue, and the block
    /// is queued for every common mode. Should it not run within 30 seconds,
    /// the test goes on with `RunLoopHandoffTimeout`, so the wait has a limit.
    @MainActor
    @discardableResult
    func fromTheRunLoop<Value: Sendable>(_ body: @escaping @MainActor () throws -> Value) async throws -> Value {
        let limit: TimeInterval = 30
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, Error>) in
            let handoff = RunLoopHandoff(continuation)
            let mainLoop = CFRunLoopGetMain()
            CFRunLoopPerformBlock(mainLoop, CFRunLoopMode.commonModes.rawValue) {
                MainActor.assumeIsolated { handoff.run(body) }
            }
            CFRunLoopWakeUp(mainLoop)
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) {
                MainActor.assumeIsolated { handoff.giveUp(after: limit) }
            }
        }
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
