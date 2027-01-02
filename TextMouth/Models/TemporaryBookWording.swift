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

    /// What the question explains: that the book isn't in the library, and what goes with it: what the listener `changed`
    /// in it, and the work that TextMouth is still `atWork` on. Whole sentences for each case, so every language words each
    /// in its own way.
    static func closeMessage(changed: Bool, atWork: Bool) -> String {
        switch (changed, atWork) {
        case (true, true):
            // Translators: Alert text when a temporary book that the listener changed is closed while TextMouth transcribes it, describes its pictures or the like.
            return InterfaceText.line("temporaryBook.closeMessage.changedAtWork", "It is not in the library, and TextMouth is still working on it. Deleting it stops that work and deletes what you changed in it.")
        case (false, true):
            // Translators: Alert text when a temporary book is closed while TextMouth transcribes it, describes its pictures or the like.
            return InterfaceText.line("temporaryBook.closeMessage.atWork", "It is not in the library, and TextMouth is still working on it. Deleting it stops that work.")
        case (true, false):
            // Translators: Alert text when a temporary book with the listener's changes (bookmarks, notes, edits, settings) is closed.
            return InterfaceText.line("temporaryBook.closeMessage.changed", "It is not in the library. Deleting it also deletes what you changed in it.")
        case (false, false):
            // Translators: Alert text when an unchanged temporary book is closed.
            return InterfaceText.line("temporaryBook.closeMessage.unchanged", "It is not in the library.")
        }
    }

    // MARK: - Reload from Web

    /// Why Reload from Web left a temporary book as it was: its new copy comes compressed, which only an import into the
    /// library unpacks.
    static var reloadNeedsLibrary: String {
        // Translators: Reason after "… stays as it was.", when a book that is open without being in the library can't be reloaded from its web address.
        InterfaceText.line("temporaryBook.reloadNeedsLibrary", "Save the book to the library first, then reload it there.")
    }

    // MARK: - Save to Library

    /// What VoiceOver says when a save takes a while (`LibraryViewModel.saveTemporaryBook(_:sessions:)`).
    static var saving: String {
        // Translators: VoiceOver announcement while a temporary book is being added to the library, when that takes some seconds.
        InterfaceText.line("temporaryBook.saving", "Saving to the library. This can take a moment.")
    }

    /// The title of the alert that says why a temporary book was not saved, with the book's title.
    static func notSaved(title: String) -> String {
        // Translators: Alert title when adding a temporary book to the library failed; the reason follows. %@: book title.
        InterfaceText.line("temporaryBook.notSaved", "“\(title)” was not saved to the library.")
    }

    /// Why a book was not saved that changed each time it was copied, as the alert's text under `notSaved(title:)`.
    static var changedWhileSaving: String {
        // Translators: Alert text under "… was not saved to the library": its files changed each time TextMouth copied them.
        InterfaceText.line("temporaryBook.changedWhileSaving", "The book was still changing while it was copied. Try again in a moment.")
    }

    /// What the question says when the library has a copy of the same file, with the titles of both books. Its title is the
    /// library's own question's, and so is the name of its button.
    static func keepBothQuestion(title: String, existing: String) -> String {
        let keepBoth = ImportDecisionChoiceWording.keepBoth.title
        // Translators: Question when a temporary book is saved to the library. %1$@: its title. %2$@: title of the library's book from the same file. %3$@: Keep Both button.
        return InterfaceText.line("temporaryBook.keepBothQuestion", "“\(title)” matches “\(existing)”, already in your library. Choose \(keepBoth) to save it as a separate book.")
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
