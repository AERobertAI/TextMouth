// Phase 0 stand-in: the Mac's SilentKeyEquivalent takes a hardware key (such as Escape) anywhere in its window and runs an action; iOS draws nothing and answers no key yet.
import SwiftUI

/// A key that runs `action` when pressed. On the Mac it listens to the
/// keyboard in its whole window. On iOS it has the same shape, so the sheets
/// that put it in a `.background` compile, but it takes no key, takes no
/// space, and is no element to VoiceOver.
struct SilentKeyEquivalent: View {
    /// The key (ignored on iOS for now).
    let key: KeyEquivalent
    /// What pressing it does (never run on iOS for now).
    let action: () -> Void

    /// Draws nothing: an empty, zero-size view hidden from VoiceOver.
    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }
}

extension View {
    /// On the Mac, keeps `keys` from the shortcuts in this view's window. On
    /// iOS each screen lists the commands its keys may run
    /// (`PhoneShortcuts`), so there is nothing to keep.
    func keepsWindowKeys(_ keys: Set<KeyBinding>) -> some View { self }

    /// On the Mac, Escape in this view's text fields presses the button that
    /// has it. On iOS the window gives it to the front sheet's own answer
    /// (`phoneSheetEscape(perform:)`), so there is nothing to do.
    func escapeInFieldsPressesCancel() -> some View { self }
}
