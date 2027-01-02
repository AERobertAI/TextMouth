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
}
