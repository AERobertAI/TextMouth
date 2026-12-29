import SwiftUI
import TextMouthBase

/// Help displays the exact shell command as a keyboard-operable menu
/// item. Escape just closes the menu. Only selecting the line copies it.
struct TMouthMenu: Commands {
    /// Refresh the submenu title on a live language change, like View.
    @ObservedObject private var language = InterfaceLanguage.observer

    var body: some Commands {
        CommandGroup(after: .help) {
            if let url = Bundle.main.executableURL, let command = Self.installationLine(for: url) {
                Menu(TMouthWording.install) {
                    Button(command) { Self.copy(command, to: .general) }
                }
            }
        }
    }

    /// Quote the path for zsh or bash, ending the quotes and reopening
    /// them around each literal apostrophe. A control character could
    /// conceal part of the command or submit it on paste, so show no
    /// command for that path. Never force a link or link into a directory.
    static func installationLine(for executable: URL) -> String? {
        let path = executable.path
        // Foundation counts script and emoji joiners as control characters.
        let hidden = CharacterSet.controlCharacters.subtracting(CharacterSet(charactersIn: "\u{200c}\u{200d}"))
        guard executable.isFileURL, path.hasPrefix("/"), TMouth.field(path) == path,
              path.rangeOfCharacter(from: hidden) == nil else { return nil }
        // Even an apostrophe with a combining mark ends a shell quote.
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''", options: .literal) + "'"
        let bin = "/usr/local/bin"
        return "test ! -d \(bin)/tmouth && /usr/bin/sudo /bin/mkdir -p \(bin) && /usr/bin/sudo /bin/ln -s \(quoted) \(bin)/tmouth" // l10n: no (shell syntax)
    }

    /// The listener decides whether to paste and run it. The app itself
    /// never requests administrator privileges or launches a shell.
    static func copy(_ command: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let copied = pasteboard.setString(command, forType: .string)
        VoiceOverAnnouncer.announce(copied ? TMouthWording.copied : TMouthWording.copyFailed)
    }
}

extension TMouthWording {
    static var install: String {
        // Translators: Help submenu to copy one shell command. Keep tmouth.
        InterfaceText.line("tmouth.install", "Copy tmouth Installation Command for Terminal")
    }

    static var copied: String {
        // Translators: VoiceOver after copying the install command.
        InterfaceText.line("tmouth.copied", "Command copied to the clipboard.")
    }

    static var copyFailed: String {
        // Translators: VoiceOver after a failed copy.
        InterfaceText.line("tmouth.copyFailed", "The command could not be copied.")
    }
}
