import Foundation
import TextMouthBase

/// The words of the reader's ways to show a book's text (FR78): Formatted
/// Text and Plain Text, what VoiceOver calls a page break in formatted text,
/// and the lines shown when formatted text cannot follow the speech or
/// cannot be shown. The
/// switching command's title is `ShortcutAction.switchBookContent.title`, and
/// the text's own name stays `ReaderTextArea.accessibilityLabel`, "Book
/// content", so a rename of any of them touches one place.
enum BookContentWording {
    /// What VoiceOver says after the switching key shows the formatted text.
    static var formattedText: String {
        // Translators: Announced by VoiceOver after the reader switches to showing the book's text with its formatting (headings, paragraphs, page breaks) in place of plain text.
        InterfaceText.line("bookContent.formattedText", "Formatted text")
    }

    /// What VoiceOver says after the switching key shows the plain text.
    static var plainText: String {
        // Translators: Announced by VoiceOver after the reader switches back to showing the book's text as plain text, without formatting.
        InterfaceText.line("bookContent.plainText", "Plain text")
    }

    /// What VoiceOver calls a page break in formatted text, after the page's
    /// name: "Page 12, page break".
    static var pageBreak: String {
        // Translators: What VoiceOver calls the mark where a new printed page begins in the book's formatted text. It is read after the page's name, as in "Page 12, page break", so it is not capitalized in English.
        InterfaceText.line("bookContent.pageBreak", "page break")
    }

    /// The line shown, and read, under formatted text whose highlight has
    /// stopped following the speech because the text shown did not match the
    /// reading text.
    static var cannotFollow: String {
        // Translators: Message shown below the book's formatted text when the highlight of the spoken sentence can't be shown in the current chapter because of a problem. The book goes on playing.
        InterfaceText.line("bookContent.cannotFollow", "Formatted text can't follow the speech in this chapter.")
    }

    /// The line shown, and read, under the formatted text's area when no
    /// page could be loaded into it.
    static var cannotShow: String {
        // Translators: Message shown below the area for the book's formatted text when that text could not be loaded because of a problem. The book can still be read and shown as plain text.
        InterfaceText.line("bookContent.cannotShow", "Formatted text can't be shown.")
    }

    /// The announcement after a switch to `mode`: the name of the text now
    /// shown, or nil for Hidden, which the switching key never chooses.
    static func announcement(for mode: BookContentMode) -> String? {
        switch mode {
        case .formatted: return formattedText
        case .plain: return plainText
        case .hidden: return nil
        }
    }
}
