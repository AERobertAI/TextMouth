import Foundation
import TextMouthBase

/// The words of the reader's ways to show a book's text (FR78): Formatted
/// Text and Plain Text, what VoiceOver calls a page break in formatted text,
/// and the lines shown when formatted text cannot follow the speech or
/// cannot be shown; Show Text As, the Mac's menu and the iPhone's button
/// that choose among Formatted Text, Plain Text, and Hidden; and what the
/// commands say when there is no formatted text to act on. The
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

    // MARK: - Show Text As

    /// The third way to show a book's text, none at all: an item of the
    /// Mac's Show Text As menu, and a value of the iPhone's Show text as
    /// button.
    static var hidden: String {
        // Translators: One of three choices for how the reader shows the book's text: formatted text, plain text, or hidden (no text shown at all). An item of the Mac's Show Text As menu, and the value VoiceOver reads for the iPhone reader's "Show text as" button.
        InterfaceText.line("bookContent.hidden", "Hidden")
    }

    /// The title of the Mac's View > Show Text As submenu.
    static var showTextAsMenu: String {
        // Translators: Title of a submenu in the Mac's View menu. Its three items choose how the reader window shows the book's text: Formatted Text, Plain Text, or Hidden.
        InterfaceText.line("bookContent.showTextAs.menu", "Show Text As")
    }

    /// Formatted Text as the Mac's Show Text As menu titles it.
    static var formattedTextMenuItem: String {
        // Translators: Item of the Mac's Show Text As menu: the reader window shows the book's text with its formatting (headings, paragraphs, page breaks).
        InterfaceText.line("bookContent.menuItem.formattedText", "Formatted Text")
    }

    /// Plain Text as the Mac's Show Text As menu titles it.
    static var plainTextMenuItem: String {
        // Translators: Item of the Mac's Show Text As menu: the reader window shows the book's text as plain text, without formatting.
        InterfaceText.line("bookContent.menuItem.plainText", "Plain Text")
    }

    /// The label of the iPhone reader's button that goes round the three
    /// ways to show the text.
    static var showTextAsLabel: String {
        // Translators: Label of a button on the iPhone's reader screen. VoiceOver reads it followed by its value: "Formatted text", "Plain text", or "Hidden". Each press changes how the book's text is shown to the next of the three.
        InterfaceText.line("bookContent.showTextAs.label", "Show text as")
    }

    /// The hint of the iPhone reader's Show text as button: what it does,
    /// never a gesture.
    static var showTextAsHint: String {
        // Translators: VoiceOver hint of the iPhone reader's "Show text as" button. It says what the button does, without naming a gesture.
        InterfaceText.line("bookContent.showTextAs.hint", "Changes how the book's text is shown: formatted, plain, or hidden.")
    }

    /// `mode`'s title in the Mac's Show Text As menu.
    static func menuTitle(for mode: BookContentMode) -> String {
        switch mode {
        case .formatted: return formattedTextMenuItem
        case .plain: return plainTextMenuItem
        case .hidden: return hidden
        }
    }

    /// `mode`'s name as the iPhone's Show text as button's value, and as
    /// VoiceOver says it after the button changed the choice.
    static func value(for mode: BookContentMode) -> String {
        switch mode {
        case .formatted: return formattedText
        case .plain: return plainText
        case .hidden: return hidden
        }
    }

    // MARK: - What the Commands Say

    /// What Control-Tab says in a reader whose text is hidden: "Book content
    /// is hidden." The text's name is the one VoiceOver reads for it.
    static var contentIsHidden: String {
        let name = ReaderTextArea.accessibilityLabel
        // Translators: Announced by VoiceOver when the command that moves between the book's text and the playback controls is used while the reader shows no text. %@ is the name VoiceOver reads for the book's text, "Book content" in English.
        return InterfaceText.line("bookContent.contentIsHidden", "\(name) is hidden.")
    }

    /// What Go to Spoken Passage says where the reader shows no formatted
    /// text: "Go to Spoken Passage works in formatted text." The command's
    /// name is its own title.
    static var spokenPassageNeedsFormattedText: String {
        let command = ShortcutAction.goToSpokenPassage.title
        // Translators: Announced by VoiceOver when the Go to Spoken Passage command is used while the reader shows plain text or no text. %@ is the command's name, "Go to Spoken Passage" in English.
        return InterfaceText.line("bookContent.spokenPassageNeedsFormattedText", "\(command) works in formatted text.")
    }

    // MARK: - The Switching Key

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
