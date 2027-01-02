import AppKit
import SwiftUI

/// A key that does what a button's key equivalent does, with no second
/// button (FR03): `key`, pressed with no modifier anywhere in the window,
/// runs `action`. A SwiftUI button carries one shortcut, so a sheet's
/// Close or Done that already has Return answers Escape through this.
/// The view takes no space, draws nothing, and is no
/// element to VoiceOver.
struct SilentKeyEquivalent: NSViewRepresentable {
    /// The key.
    let key: KeyEquivalent
    /// What pressing it does.
    let action: () -> Void

    /// Builds the view that takes the key.
    func makeNSView(context: Context) -> SilentKeyEquivalentView {
        let view = SilentKeyEquivalentView(frame: .zero)
        view.key = key
        view.action = action
        view.setAccessibilityElement(false)
        return view
    }

    /// Keeps the view's key and action current.
    func updateNSView(_ view: SilentKeyEquivalentView, context: Context) {
        view.key = key
        view.action = action
    }

    /// No space at all, wherever the view is placed.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SilentKeyEquivalentView, context: Context) -> CGSize? {
        .zero
    }
}

/// The view that takes the key, as a button's shortcut does: AppKit offers a
/// plain key to the window's views as a key equivalent once the focused view
/// has left it. A text field keeps its Escape from them, this view included
/// (`View.escapeInFieldsPressesCancel()`).
final class SilentKeyEquivalentView: NSView {
    /// The key, Escape until set.
    var key: KeyEquivalent = .escape
    /// What pressing it does; nothing until set.
    var action: () -> Void = {}

    /// Runs the action, and takes the key, when it is pressed with no modifier.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.isEmpty, event.charactersIgnoringModifiers == String(key.character) else {
            return super.performKeyEquivalent(with: event)
        }
        action()
        return true
    }
}

/// A separate utility window has a title-bar close button instead of
/// Cancel in its content. Ask its own window to close through SwiftUI so
/// the window delegate still gets to ask about work in progress.
struct WindowCloseKey: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SilentKeyEquivalent(key: .escape, action: { dismiss() })
            .keepsWindowKeys([KeyBinding(key: "escape")])
    }
}

// MARK: - Escape in Text Fields

extension View {
    /// Escape in one of this view's text fields presses the button of the
    /// window that has Escape, as Return there presses the default button
    /// (B256). A field makes a command to cancel of the key, and SwiftUI's
    /// sheet answers that by closing itself, before any button is asked. So
    /// a sheet needs this wherever its Cancel does something else than close
    /// it: it leaves an editor inside the sheet, asks a question first, or
    /// stops work. Where such a button is dimmed, the key does nothing. A
    /// field in a list's row needs it on the row: the list would take the
    /// command, and only end the typing. An ordinary window needs it for
    /// every field: there nothing answers the command.
    ///
    /// With the keyboard on a button or in a list the key goes to the button
    /// by itself. What an input method is composing keeps its Escape, of
    /// which the field makes no command.
    func escapeInFieldsPressesCancel() -> some View {
        modifier(FieldEscape())
    }

    /// Keeps `window` at the window this view is in, once it is known. The
    /// window holds the view, so the view holds it weakly.
    fileprivate func keepingWindow(in window: Binding<() -> NSWindow?>) -> some View {
        background(WindowAccessor(onWindowFound: { found in window.wrappedValue = { [weak found] in found } }))
    }
}

/// `View.escapeInFieldsPressesCancel()`: takes the command to cancel from
/// this view's fields, and offers the window's buttons an Escape for it.
private struct FieldEscape: ViewModifier {
    /// The window the view is in, once it is known.
    @State private var window: () -> NSWindow? = { nil }

    func body(content: Content) -> some View {
        content
            .keepingWindow(in: $window)
            .onExitCommand { pressCancel() }
    }

    /// Presses the button of the window that has Escape.
    private func pressCancel() {
        let escape = String(KeyEquivalent.escape.character)
        guard let window = window(), let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: escape, charactersIgnoringModifiers: escape,
            isARepeat: false, keyCode: 53 // Escape, on every keyboard
        ) else { return }
        _ = window.performKeyEquivalent(with: event)
    }
}

// MARK: - The Keys a Window Keeps

extension View {
    /// Keeps `keys` for the window this view is in, while it is there: no
    /// shortcut takes them in that window, the listener's own included, so
    /// they reach the button or view that answers them (B143). A sheet or an
    /// alert keeps its buttons' keys without this
    /// (`KeyboardShortcutManager.isDialog(_:)`); a view that offers such
    /// buttons in an ordinary window says so here. With VoiceOver on one of
    /// that view's buttons, Space presses it, as in a sheet (B229).
    func keepsWindowKeys(_ keys: Set<KeyBinding>) -> some View {
        background(KeptWindowKeys(keys: keys))
    }
}

/// `View.keepsWindowKeys(_:)`'s mark in the window: behind the view and as
/// large as it, it draws nothing and is no element to VoiceOver.
private struct KeptWindowKeys: NSViewRepresentable {
    /// The keys the window keeps.
    let keys: Set<KeyBinding>

    /// Builds the view that marks the window.
    func makeNSView(context: Context) -> KeptWindowKeysView {
        let view = KeptWindowKeysView(frame: .zero)
        view.keys = keys
        view.setAccessibilityElement(false)
        return view
    }

    /// Keeps the view's keys current.
    func updateNSView(_ view: KeptWindowKeysView, context: Context) {
        view.keys = keys
    }

    /// As large as the view it is behind, which tells what is on that view
    /// (`KeptWindowKeysView.surrounds(_:in:)`).
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: KeptWindowKeysView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

/// The view that marks its window as keeping `keys`, which the shortcut
/// manager reads at each key press (`KeyboardShortcutManager.keysKept(by:)`).
final class KeptWindowKeysView: NSView {
    /// Every one of these views in a window, held weakly.
    private static let placed = NSHashTable<KeptWindowKeysView>.weakObjects()

    /// The keys its window keeps.
    var keys: Set<KeyBinding> = []

    /// The keys the views in `window` keep for it; none for no window.
    static func keys(in window: NSWindow?) -> Set<KeyBinding> {
        guard let window else { return [] }
        return placed.allObjects.filter { $0.window === window }.reduce(into: []) { $0.formUnion($1.keys) }
    }

    /// Whether `element`, one of `window`'s that VoiceOver is on, is on a panel
    /// that keeps keys for its buttons: its middle lies over one of these views.
    static func surrounds(_ element: AnyObject, in window: NSWindow) -> Bool {
        guard let frame = element.accessibilityFrame?() else { return false }
        let middle = NSPoint(x: frame.midX, y: frame.midY)
        return placed.allObjects.contains { view in
            view.window === window && window.convertToScreen(view.convert(view.bounds, to: nil)).contains(middle)
        }
    }

    /// The pointer goes past it to what is drawn there.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Counts from the moment the view is in a window until it leaves.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { Self.placed.remove(self) } else { Self.placed.add(self) }
    }
}

extension NSAlert {
    /// Shows the alert and returns the button pressed: as a sheet on
    /// `window`, or as a dialog of its own where that can show no sheet.
    /// The run loop runs that dialog, not a block of the main queue, which
    /// would stop that queue, and a book that plays, until the answer.
    func run(on window: NSWindow?) async -> NSApplication.ModalResponse {
        await withCheckedContinuation { continuation in
            if let window, window.isVisible, window.attachedSheet == nil {
                beginSheetModal(for: window) { continuation.resume(returning: $0) }
            } else {
                RunLoop.main.perform(inModes: [.common]) {
                    MainActor.assumeIsolated { continuation.resume(returning: self.runModal()) }
                }
            }
        }
    }

    /// Add the safe response last. If more buttons follow the safe one,
    /// finish the alert with reserveEscape(for:) instead.
    @discardableResult
    func addEscapeButton(withTitle title: String) -> NSButton {
        let button = addButton(withTitle: title)
        reserveEscape(for: button)
        return button
    }

    /// Set the alert's Escape key once all buttons are present. A required
    /// choice with no safe dismissal passes nil.
    func reserveEscape(for button: NSButton?) {
        let escapeKey = String(KeyEquivalent.escape.character)
        let first = buttons.first
        // AppKit assigns Escape by title. A listener can call Discard
        // “Cancel” in Interface Text, even when Cancel itself has another
        // name. Keep the default's Return and any modified shortcuts.
        for other in buttons where other !== button && other.keyEquivalent == escapeKey
            && other.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift]).isEmpty {
            other.keyEquivalent = other === first ? "\r" : ""
        }
        guard let button else { return }
        if button === first {
            // Even this title could be “Cancel”.
            button.keyEquivalent = "\r"
            button.keyEquivalentModifierMask = []
            // Use the alert's accessory slot so the default button keeps
            // its native key and VoiceOver still finds just one control.
            let escape = SilentKeyEquivalentView(frame: .zero)
            escape.setAccessibilityElement(false)
            escape.action = { [weak button] in button?.performClick(nil) }
            if let accessoryView {
                accessoryView.addSubview(escape)
            } else {
                accessoryView = escape
            }
        } else {
            button.keyEquivalent = escapeKey
            button.keyEquivalentModifierMask = []
        }
    }
}

// MARK: - A Question Whose Cancel Has Both Keys

extension View {
    /// Asks `question`, explained by `message`, in an alert over this view's window. Cancel comes
    /// first, and Return and Escape both press it; `answer` has no key, runs
    /// `action`, and shows that it gives something up unless `isDestructive`
    /// is false. SwiftUI's own alert gives a button one key, so there a
    /// Cancel with Return leaves Escape nothing to press. `onCancel` runs once
    /// Cancel is pressed.
    func alertWithSafeKeys(
        _ question: String,
        message: String = "",
        isPresented: Binding<Bool>,
        cancel: String,
        answer: String,
        isDestructive: Bool = true,
        onCancel: @escaping () -> Void = {},
        action: @escaping () -> Void
    ) -> some View {
        modifier(SafeKeysAlert(
            question: question, message: message, isPresented: isPresented, cancel: cancel, answer: answer,
            isDestructive: isDestructive, onCancel: onCancel, action: action
        ))
    }
}

/// `alertWithSafeKeys`'s alert: AppKit's, a sheet on the window its view is in.
private struct SafeKeysAlert: ViewModifier {
    /// What the alert asks.
    let question: String
    /// What it says under the question.
    let message: String
    /// Whether it is to be asked; false again once it is answered.
    @Binding var isPresented: Bool
    /// The title of the button both keys press.
    let cancel: String
    /// The title of the button no key presses.
    let answer: String
    /// Whether `answer` gives something up.
    let isDestructive: Bool
    /// What `cancel` does besides closing the alert.
    let onCancel: () -> Void
    /// What `answer` does.
    let action: () -> Void
    /// The window the view is in, once it is known.
    @State private var window: () -> NSWindow? = { nil }
    /// How many questions have been answered, which numbers the next. A key
    /// pressed as one closes can ask the next before SwiftUI has looked at
    /// `isPresented` again: it sees no change there, and Cancel did nothing
    /// from then on (B256).
    @State private var answers = 0

    func body(content: Content) -> some View {
        content
            .keepingWindow(in: $window)
            .onChange(of: isPresented ? answers : nil) { _, number in
                if number != nil { ask() }
            }
    }

    /// Shows the alert, and runs `action` or `onCancel` once a button has closed it.
    private func ask() {
        // A question that can't be asked yet can be asked again.
        guard let window = window() else { return isPresented = false }
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = message
        let safe = alert.addButton(withTitle: cancel)
        alert.addButton(withTitle: answer).hasDestructiveAction = isDestructive
        alert.reserveEscape(for: safe)
        alert.beginSheetModal(for: window) { response in
            isPresented = false
            answers += 1
            if response == .alertSecondButtonReturn { action() } else { onCancel() }
        }
    }
}
