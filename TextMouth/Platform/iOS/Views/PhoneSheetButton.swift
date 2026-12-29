import SwiftUI
import UIKit

/// Where every sheet puts its buttons, and how it names them: the one place
/// the placement is decided, so changing it back is one line.
///
/// **Why not `.cancellationAction` and `.confirmationAction`.** In the iOS
/// simulator's tests (iPhone 17, iOS 26), Book Settings' and the choice
/// sheet's Cancel were reported missing, where Go To's Cancel, in
/// `.topBarTrailing`, was found. A probe test put every button back in
/// `.cancellationAction` and read the sheet's tree on November 8, 2026 (the
/// probe has since been removed; the history keeps it). **What it showed:** the
/// buttons are there, as ordinary buttons labeled "Cancel" and "Save" (the
/// labels this file gives; the probe did not try them without), with no
/// identifier, drawn as text pills (66 and 51 points wide, 36 tall) and not as
/// an xmark, and not "Close". **What was wrong was their place in the order:**
/// they come *before* the title, in the tree as in the bar ("Cancel, Save,
/// Book Settings"), because those placements are the bar's leading side.
/// The spec's order is the title, then Cancel, then the confirm button, and the
/// tests read a sheet from its title on, so they found no Cancel after it.
/// `.topBarTrailing` puts the title first, as the other sheets already did.
///
/// Every sheet's buttons are trailing, in the order the spec gives after the
/// title: Cancel (or Close, or Done), then the confirming button. Each is
/// given its label outright, so VoiceOver and braille say the spec's word
/// whatever the system draws.
enum PhoneSheetButtonPlacement {
    /// The placement of every sheet button, and of any other button beside
    /// them in the bar (Bookmarks' Add). Changing it back is this one line.
    /// (A computed property: `ToolbarItemPlacement` is not `Sendable`, so a
    /// stored one is not concurrency-safe.)
    static var placement: ToolbarItemPlacement { .topBarTrailing }
}

/// One button of a sheet's bar, in `PhoneSheetButtonPlacement.placement`, its
/// words drawn at full contrast (`PhoneActionButton`) and its label given
/// outright. Used in a `.toolbar` in place of a `ToolbarItem` with a `Button`.
struct PhoneSheetButton: ToolbarContent {
    /// The button's words, and its label unless `label` is given.
    let title: String
    /// What VoiceOver and braille call it, when that is not `title`.
    var label: String?
    /// What VoiceOver says of what it does; none by default.
    var hint = ""
    /// Whether it can be pressed; a button that can't is dimmed.
    var isEnabled = true
    /// What pressing it does.
    let action: @MainActor () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: PhoneSheetButtonPlacement.placement) {
            PhoneActionButton(title: title, action: action)
                .accessibilityLabel(label ?? title)
                .accessibilityHint(hint)
                .disabled(!isEnabled)
        }
    }
}

extension KeyboardShortcut {
    /// SwiftUI's cancelAction can claim Escape independently of the
    /// window. Keep the buttons' Command-Period equivalent and leave
    /// bare Escape to the sheet's one guarded action.
    static var phoneCancelButton: KeyboardShortcut {
        KeyboardShortcut(".", modifiers: .command)
    }
}

extension View {
    /// Give the sheet's own answer to both a scrub and a plain Escape.
    /// A field keeps its focus. Only the window can accept a physical
    /// press, after checking the front screen and VoiceOver modifiers.
    /// A trait for the screen alone, as `.isModal`, goes before this: SwiftUI
    /// gives one added after it to the empty witness too.
    /// Keep one generic implementation for all the sheet bodies. The escape
    /// action still wraps the same content before the key witness is added.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func phoneSheetEscape(save: (@MainActor () -> Void)? = nil, perform action: @escaping @MainActor () -> Void) -> some View {
        accessibilityAction(.escape) { action() }.phoneSheetKeys(escape: action, save: save)
    }

    /// Tells the window that this is a sheet, whose keys are a sheet's, such
    /// as Space for the button VoiceOver is on (FU89). `escape` answers a
    /// plain Escape. Without it Escape does nothing, for a sheet that only an
    /// answer closes. `save` answers Command-Return, also in a field being
    /// typed in, and sees for itself whether anything can be saved now.
    func phoneSheetKeys(escape: (@MainActor () -> Void)? = nil, save: (@MainActor () -> Void)? = nil) -> some View {
        background(PhoneSheetEscape(action: escape, save: save).frame(width: 0, height: 0))
    }
}

/// Holds the view that tells which screen a key's button is on.
@MainActor
final class PhoneButtonPlace {
    weak var view: UIView?
}

/// A reader button whose key belongs to the sheet above it while covered
/// (FU89). SwiftUI can still call the button underneath, as for Save in
/// Book Settings. Put the key on the visible button alone (FR123).
struct PhoneReaderKeyButton: View {
    let title: String
    let shortcut: KeyboardShortcut
    let action: @MainActor () -> Void
    @State private var place = PhoneButtonPlace()

    var body: some View {
        Button(title) {
            guard place.view?.belongsToFrontScreen == true else { return }
            action()
        }
        .keyboardShortcut(shortcut)
        .background(PhoneButtonPlaceReader(place: place))
    }
}

/// Puts an empty view where the button is, for `PhoneButtonPlace`.
struct PhoneButtonPlaceReader: UIViewRepresentable {
    let place: PhoneButtonPlace

    /// The view takes no touch and is no element.
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        place.view = view
        return view
    }

    /// The view shows nothing that could change.
    func updateUIView(_ view: UIView, context: Context) {}
}

/// Tell the window which screen can still answer. An obscured screen
/// may remain mounted until the sheet above it has disappeared.
private struct PhoneSheetEscape: UIViewRepresentable {
    let action: (@MainActor () -> Void)?
    let save: (@MainActor () -> Void)?

    /// A witness has neither a target for touches nor an accessibility element.
    func makeUIView(context: Context) -> PhoneSheetEscapeHost {
        let host = PhoneSheetEscapeHost()
        host.isUserInteractionEnabled = false
        host.isAccessibilityElement = false
        return host
    }

    /// The answer changes while a recording, edit or export is under way.
    func updateUIView(_ host: PhoneSheetEscapeHost, context: Context) {
        host.action = action
        host.save = save
    }
}

/// The app's window holds the witness weakly. SwiftUI owns its lifetime.
final class PhoneSheetEscapeHost: UIView {
    /// Unique even if UIKit reuses the address of a dismissed sheet.
    let escapeID = UUID()
    /// What Escape does.
    var action: (@MainActor () -> Void)?
    /// What Command-Return does.
    var save: (@MainActor () -> Void)?

    /// Forget the shortcut in the old window before moving to another.
    override func willMove(toWindow newWindow: UIWindow?) {
        if window !== newWindow { (window as? MagicTapWindow)?.unregisterSheet(self) }
        super.willMove(toWindow: newWindow)
    }

    /// Bind only while present. Never leave a second action on a dismissed screen.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        (window as? MagicTapWindow)?.registerSheet(self)
    }
}
