import Foundation
import TextMouthBase
import TextMouthParsers

/// Every word of the Add to Library button and sheet (FR20): the button's
/// title, label, and hint, the sheet's heading, and each choice's one-line
/// summary. The wording is pinned by tests, and the choices' titles come from
/// their shortcut actions (`AddToLibraryChoice.title`), not from here.
enum AddToLibraryWording {
    /// The sheet's heading (with the header trait) and its navigation title.
    static var sheetTitle: String {
        // Translators: New Book from Text button; Library toolbar button, VoiceOver label, and sheet title. Title case.
        InterfaceText.line("common.addToLibrary", "Add to Library")
    }

    /// The toolbar button's title.
    static var buttonTitle: String {
        // Translators: New Book from Text button; Library toolbar button, VoiceOver label, and sheet title. Title case.
        InterfaceText.line("common.addToLibrary", "Add to Library")
    }

    /// The toolbar button's accessibility label.
    static var buttonLabel: String {
        // Translators: New Book from Text button; Library toolbar button, VoiceOver label, and sheet title. Title case.
        InterfaceText.line("common.addToLibrary", "Add to Library")
    }

    /// The toolbar button's accessibility hint: what its sheet offers.
    static var buttonHint: String {
        // Translators: VoiceOver hint of Add to Library button. Lists its six choices in order.
        InterfaceText.line("addToLibrary.buttonHint", "Opens a sheet to open a book, import a folder, make a book from text, record audio, add a feed, or add from a web address")
    }

    /// What `choice` does, in one line: shown under its button and given as
    /// the button's hint. Open Book and Add Feed reuse the constants their
    /// old toolbar buttons used, so those words have one home.
    static func summary(_ choice: AddToLibraryChoice) -> String {
        switch choice {
        case .openBook: return LibraryView.importBookHint
        // Translators: Summary and VoiceOver hint of Import Folder in Add to Library.
        case .importFolder: return InterfaceText.line("addToLibrary.summary.importFolder", "Imports a folder holding an unpacked book, such as an EPUB or a DAISY book, or audio tracks as one book.")
        // Translators: Summary and VoiceOver hint of New from Text in Add to Library.
        case .newFromText: return InterfaceText.line("addToLibrary.summary.newFromText", "Makes a book from text you paste or type.")
        // Translators: Summary and VoiceOver hint of Record in Add to Library.
        case .newRecording: return InterfaceText.line("addToLibrary.summary.newRecording", "Records from a microphone into a new audiobook.")
        case .addFeed: return FeedWording.addFeedButtonHint
        case .addFromURL: return AddFromURLWording.summary
        }
    }

    /// The hint of a dimmed choice, one whose menu command does not work in
    /// the window the sheet is in: its summary, then why it does nothing.
    static func unavailableHint(_ choice: AddToLibraryChoice) -> String {
        // Translators: Second hint sentence for a dimmed Add to Library choice, after its summary.
        let reason = InterfaceText.line("addToLibrary.unavailableHint", "Not available in this window.")
        return SentenceWording.joined([summary(choice), reason])
    }

    /// The button's spoken label: the choice's title, then, when a key is in
    /// force for it, a comma and the key in words, as in "Open Book…, Command
    /// + O". `key` is nil for a choice with no key.
    static func label(_ choice: AddToLibraryChoice, key: String?) -> String {
        guard let key else { return choice.title }
        return SentenceWording.commaJoined([choice.title, key])
    }
}
