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

/// The view that takes the key. AppKit offers every key pressed in a window
/// to each of the window's views as a key equivalent before the focused
/// view sees it, so the key works wherever focus is, as a button's shortcut
/// does, and before a focused text view can take it.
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
    /// Asks `question` in an alert over this view's window. Cancel comes
    /// first, and Return and Escape both press it; `answer` has no key, runs
    /// `action`, and shows that it gives something up unless `isDestructive`
    /// is false. SwiftUI's own alert gives a button one key, so there a
    /// Cancel with Return leaves Escape nothing to press. `message` says more
    /// under the question, and `onCancel` runs when Cancel is pressed.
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
    /// What it says under the question; empty for nothing.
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
    /// The window the view is in, once it is known. The window holds the
    /// view, so the view holds it weakly.
    @State private var window: () -> NSWindow? = { nil }

    func body(content: Content) -> some View {
        content
            .background(WindowAccessor(onWindowFound: { found in window = { [weak found] in found } }))
            .onChange(of: isPresented) { _, asks in
                if asks { ask() }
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
            if response == .alertSecondButtonReturn { action() } else { onCancel() }
        }
    }
}
