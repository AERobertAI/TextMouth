import Foundation
import TextMouthBase

/// What TextMouth shows and says about a temporary book (FR131): one that was opened without being added to the library and
/// is gone when it is closed. In one place, so the window, VoiceOver and the tests word it alike.
///
/// Localized (FR35): each text is computed, read from the String Catalog in the interface's language whenever it is asked for.
enum TemporaryBookWording {
    /// What the title of a temporary book's reader window begins with, in place of "Book": "Temporary Book: <title> by
    /// <author>" (`BookReaderWindowView.windowTitle(for:readFromReadingList:)`). The title is the first thing VoiceOver reads
    /// as the window opens, so the listener hears at once that the book won't stay.
    static var windowTitlePrefix: String {
        // Translators: Reader window title prefix (instead of "Book") for a book that was opened without adding it to the library and is deleted when closed.
        InterfaceText.line("temporaryBook.windowTitlePrefix", "Temporary Book")
    }

    // MARK: - The question before a book goes

    /// What the question asks as a temporary book is closed or TextMouth quits, with the book's title.
    static func closeQuestion(title: String) -> String {
        // Translators: Alert title when a temporary book (opened without adding it to the library) is closed. %@: book title.
        InterfaceText.line("temporaryBook.closeQuestion", "Delete the temporary book “\(title)”?")
    }

    /// What the question explains: that the book isn't in the library, and, when the listener `changed` something in it,
    /// that the changes go with it. A whole sentence for each case, so every language words each in its own way.
    static func closeMessage(changed: Bool) -> String {
        if changed {
            // Translators: Alert text when a temporary book with the listener's changes (bookmarks, notes, edits, settings) is closed.
            return InterfaceText.line("temporaryBook.closeMessage.changed", "It is not in the library. Deleting it also deletes what you changed in it.")
        }
        // Translators: Alert text when an unchanged temporary book is closed.
        return InterfaceText.line("temporaryBook.closeMessage.unchanged", "It is not in the library.")
    }

    /// What VoiceOver says once a temporary book is a book of the library.
    static var saved: String {
        // Translators: VoiceOver announcement after a temporary book was added to the library.
        InterfaceText.line("temporaryBook.saved", "Saved to the library.")
    }

    /// The button, and the command, that makes a temporary book a book of the library.
    static var saveToLibrary: String {
        // Translators: Button and menu command that adds an open temporary book to the library.
        InterfaceText.line("temporaryBook.saveToLibrary", "Save to Library")
    }
}
