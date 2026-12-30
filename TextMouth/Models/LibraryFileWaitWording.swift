import Foundation
import TextMouthBase
import TextMouthParsers

/// The words of the Library Not Available screen when one of a cloud
/// library's two small files, its index or its identity file, did not
/// arrive beside the other while TextMouth waited for it (risk 5 of
/// LOCAL-FIRST-LIBRARY-RESEARCH-2026-11-13.md,
/// `DataDirectoryUnavailability.libraryFileNotArrived`): the reason, the
/// button that opens the library without the file, and the question that
/// button asks first. TextMouth never opens such a library as a fresh start
/// or gives it a new identity on its own; these words put the choice to the
/// listener. The screen, VoiceOver, a braille display, and the tests read
/// them from here.
enum LibraryFileWaitWording {
    /// The screen's reason, which VoiceOver announces after the heading:
    /// which file is here, which did not come from `provider`, what to check
    /// while it may still come, and the way to open the library without it.
    static func explanation(of file: LibraryFileAwaited, in provider: CloudProvider?) -> String {
        let service = DataDirectoryUnavailability.service(provider)
        // The file that is here, and the one that did not arrive, as one sentence.
        let arrival: String
        switch file {
        case .index:
            // Translators: Library-open error, first sentence. %1$@: index file name (keep as written). %2$@: cloud service or "the cloud".
            arrival = InterfaceText.line("libraryFileWait.explanation.index", "The library's identity file is on this Mac, but its index, \(file.fileName), hasn't arrived from \(service).")
        case .identity, .identityNotKnown:
            // Translators: Library-open error, first sentence. %1$@: identity file name (keep as written). %2$@: cloud service or "the cloud".
            arrival = InterfaceText.line("libraryFileWait.explanation.identity", "The library's index is on this Mac, but its identity file, \(file.fileName), hasn't arrived from \(service).")
        }
        var sentences = [
            arrival,
            // Translators: Library-open error, second sentence. "It": missing file named before.
            InterfaceText.line("libraryFileWait.explanation.waited", "TextMouth waited for it."),
        ]
        // A Mac that knows no identity has none to restore, which it says.
        if file == .identityNotKnown {
            // Translators: Library-open error: Mac has no record of library identity.
            sentences.append(InterfaceText.line("libraryFileWait.explanation.identityRestore", "This Mac doesn't know the library's identity, so it can't restore it."))
        }
        sentences.append(DataDirectoryUnavailability.whatToCheck(provider))
        // Translators: Library-open error, last sentence. %@: open-anyway button name (without ellipsis). "It": missing file.
        sentences.append(InterfaceText.line("libraryFileWait.explanation.choose", "If it is gone, choose \(openName(for: file))."))
        return SentenceWording.joined(sentences)
    }

    /// The screen's button that opens the library without `file`, after
    /// asking (`confirmationTitle(for:)`). Its title ends in an ellipsis,
    /// since it asks first.
    static func openTitle(for file: LibraryFileAwaited) -> String {
        switch file {
        case .index:
            // Translators: Button opening library without index file after confirmation. Keep ellipsis.
            return InterfaceText.line("libraryFileWait.openTitle.index", "Open Without the Index…")
        case .identity:
            // Translators: Button restoring library identity file after confirmation. Keep ellipsis.
            return InterfaceText.line("libraryFileWait.openTitle.identity", "Restore Its Identity…")
        case .identityNotKnown:
            // Translators: Button creating new library identity file after confirmation. Keep ellipsis.
            return InterfaceText.line("libraryFileWait.openTitle.identityNotKnown", "Give It a New Identity…")
        }
    }

    /// The button's name in a sentence: its title without the ellipsis.
    static func openName(for file: LibraryFileAwaited) -> String {
        openTitle(for: file).replacingOccurrences(of: "…", with: "")
    }

    /// What the button does, as VoiceOver's hint.
    static func openHint(for file: LibraryFileAwaited) -> String {
        switch file {
        case .index:
            // Translators: VoiceOver hint of button opening library without index file.
            return InterfaceText.line("libraryFileWait.openHint.index", "Asks first, then makes a new library index from the books in this folder and opens the library.")
        case .identity:
            // Translators: VoiceOver hint of button restoring library identity file.
            return InterfaceText.line("libraryFileWait.openHint.identity", "Asks first, then writes the identity this Mac knows for the library and opens it.")
        case .identityNotKnown:
            // Translators: VoiceOver hint of button creating new library identity file.
            return InterfaceText.line("libraryFileWait.openHint.identityNotKnown", "Asks first, then gives the library a new identity and opens it.")
        }
    }

    /// The question the button asks first.
    static func confirmationTitle(for file: LibraryFileAwaited) -> String {
        switch file {
        case .index:
            // Translators: Confirmation dialog title: open library without index file.
            return InterfaceText.line("libraryFileWait.confirmationTitle.index", "Open the library without its index?")
        case .identity:
            // Translators: Confirmation dialog title: restore library identity file.
            return InterfaceText.line("libraryFileWait.confirmationTitle.identity", "Restore the library's identity?")
        case .identityNotKnown:
            // Translators: Confirmation dialog title: give library a new identity file.
            return InterfaceText.line("libraryFileWait.identityNotKnown", "Give the library a new identity?")
        }
    }

    /// What the question explains: what opening does, and what becomes of
    /// the file should it arrive from `provider` later.
    static func confirmationMessage(for file: LibraryFileAwaited, in provider: CloudProvider?) -> String {
        let service = DataDirectoryUnavailability.service(provider)
        switch file {
        case .index:
            return SentenceWording.joined([
                // Translators: Open-without-index confirmation, first sentence.
                InterfaceText.line("libraryFileWait.confirmationMessage.index.makes", "TextMouth makes a new library index from the books in this folder."),
                // Translators: Open-without-index confirmation, second sentence. "It": the new index.
                InterfaceText.line("libraryFileWait.confirmation.index.listening", "The reading list, the folders' sorts and listening options, and any book whose files aren't in this folder yet won't be in it."),
                // Translators: Open-without-index confirmation, last sentence. %1$@: index file name (keep as written). %2$@, %3$@: cloud service or "the cloud".
                InterfaceText.line("libraryFileWait.confirmation.index.arrives", "If \(file.fileName) arrives from \(service) later, \(service) may keep two copies of it."),
            ])
        case .identity:
            return SentenceWording.joined([
                // Translators: Restore-identity confirmation, first sentence. %@: identity file name (keep as written).
                InterfaceText.line("libraryFileWait.confirmation.identity.writes", "TextMouth writes \(file.fileName) with the identity this Mac knows for the library, and opens it."),
                // Translators: Restore-identity confirmation, last sentence. %@: cloud service name or "the cloud".
                InterfaceText.line("libraryFileWait.confirmation.identity.arrives", "If the file arrives from \(service) later, it names the same library."),
            ])
        case .identityNotKnown:
            return SentenceWording.joined([
                // Translators: New-identity confirmation, first sentence. %@: identity file name (keep as written).
                InterfaceText.line("libraryFileWait.identityNotKnown.writes", "TextMouth writes \(file.fileName) with a new identity for the library, and opens it."),
                // Translators: New-identity confirmation, last sentence. %1$@: identity file name (keep as written). %2$@, %3$@: cloud service or "the cloud".
                InterfaceText.line("libraryFileWait.identityNotKnown.disagree", "If the library's own \(file.fileName) arrives from \(service) later, \(service) may keep two copies of it, and this Mac and the other would disagree about which library this is."),
            ])
        }
    }

    /// The question's button that opens the library.
    static func confirmTitle(for file: LibraryFileAwaited) -> String {
        switch file {
        case .index:
            // Translators: Confirm button: creates new library index and opens library.
            return InterfaceText.line("libraryFileWait.confirmTitle.index", "Make a New Index")
        case .identity:
            // Translators: Confirm button: restores library identity file and opens library.
            return InterfaceText.line("libraryFileWait.confirmTitle.identity", "Restore and Open")
        case .identityNotKnown:
            // Translators: Confirm button: creates new library identity file and opens library.
            return InterfaceText.line("libraryFileWait.confirmTitle.identityNotKnown", "Give a New Identity")
        }
    }
}
