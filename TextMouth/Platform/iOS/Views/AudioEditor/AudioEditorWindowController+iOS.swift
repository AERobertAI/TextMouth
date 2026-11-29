// On the Mac, AudioEditorWindowController owns the audio editor's windows, one
// per book, and holds a quit while edits are unsaved. The iPhone's editor is
// one screen, opened and closed by `PhoneAudioEditorHub` (FR53, phase E1), and
// an iPhone app is never asked to quit. This type keeps the Mac's name and the
// members shared code uses (AppDelegate and KeyboardShortcutManager), and holds
// nothing.
import Foundation

/// The iPhone's counterpart of the Mac's audio editor window controller, for shared code.
@MainActor
final class AudioEditorWindowController {
    /// The one controller, as on the Mac.
    static let shared = AudioEditorWindowController()

    /// The identifier shared code compares a window's identifier with, the
    /// Mac's text; no iOS window carries it.
    nonisolated static let windowIdentifier = "audio-editor"

    /// Whether a quit must wait for unsaved edits. iOS never asks the app to
    /// quit, and every edit is in the book's history as it is made, so
    /// nothing is held.
    func holdQuit(then quit: @escaping @MainActor @Sendable () -> Void) -> Bool {
        false
    }
}
