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
    /// VoiceOver says it after the button, or the Mac's switching key,
    /// changed the choice.
    static func value(for mode: BookContentMode) -> String {
        switch mode {
        case .formatted: return formattedText
        case .plain: return plainText
        case .hidden: return hidden
        }
    }

    // MARK: - Show Text By

    /// The title of the Mac's View > Show Text By submenu.
    static var showTextByMenu: String {
        // Translators: Title of a submenu in the Mac's View menu, after "Show Text As". Its two items choose how much of the book's formatted text the reader window shows at once: Chapter or Page.
        InterfaceText.line("bookContent.showTextBy.menu", "Show Text By")
    }

    /// The label of the iPhone reader's button that changes how much of the
    /// formatted text shows at once.
    static var showTextByLabel: String {
        // Translators: Label of a button on the iPhone's reader screen, after "Show text as". VoiceOver reads it followed by its value: "Chapter" or "Page". Each press changes how much of the book's formatted text is shown at once.
        InterfaceText.line("bookContent.showTextBy.label", "Show text by")
    }

    /// The hint of the iPhone reader's Show text by button.
    static var showTextByHint: String {
        // Translators: VoiceOver hint of the iPhone reader's "Show text by" button. It says what the button does, without naming a gesture. "Formatted text" is the book's text shown with its formatting.
        InterfaceText.line("bookContent.showTextBy.hint", "Changes how much of this book's formatted text is shown at once: a chapter or a page.")
    }

    /// `scope`'s name: an item of the Mac's Show Text By menu, the iPhone's
    /// Show text by button's value, and what VoiceOver says after a press
    /// of the button.
    static func name(of scope: FormattedTextScope) -> String {
        switch scope {
        case .chapter:
            // Translators: One of two choices for how much of a book's formatted text is shown at once: a whole chapter. An item of the Mac's Show Text By menu, and the value VoiceOver reads for the iPhone reader's "Show text by" button.
            return InterfaceText.line("bookContent.showTextBy.chapter", "Chapter")
        case .page:
            // Translators: One of two choices for how much of a book's formatted text is shown at once: one page, as the book numbers its pages. An item of the Mac's Show Text By menu, and the value VoiceOver reads for the iPhone reader's "Show text by" button.
            return InterfaceText.line("bookContent.showTextBy.page", "Page")
        }
    }

    /// The button before the page shown, with one page at a time: it shows
    /// the page before.
    static var previousPage: String {
        // Translators: Button at the top of the book's formatted text while one page of the book is shown at a time. It shows the page before; the book goes on being read aloud where it was.
        InterfaceText.line("bookContent.previousPage", "Previous page")
    }

    /// The button after the page shown, with one page at a time: it shows
    /// the page after.
    static var nextPage: String {
        // Translators: Button at the bottom of the book's formatted text while one page of the book is shown at a time. It shows the page after; the book goes on being read aloud where it was.
        InterfaceText.line("bookContent.nextPage", "Next page")
    }

    // MARK: - Long Chapters

    /// The button before the part shown of a chapter too long to show at
    /// once: it shows the part before.
    static var previousPart: String {
        // Translators: Button at the top of the book's formatted text, in a chapter too long to show at once. It shows the part of the chapter that comes before the part shown.
        InterfaceText.line("bookContent.previousPart", "Previous part")
    }

    /// The button after the part shown of a chapter too long to show at
    /// once: it shows the part after.
    static var nextPart: String {
        // Translators: Button at the bottom of the book's formatted text, in a chapter too long to show at once. It shows the part of the chapter that comes after the part shown.
        InterfaceText.line("bookContent.nextPart", "Next part")
    }

    // MARK: - Settings

    /// The header of the settings of formatted text: a section of the Mac's
    /// Playback tab.
    static var settingsSection: String {
        // Translators: Header of a section of the Mac's Playback settings. Its settings are about the book's text shown with its formatting (headings, paragraphs, page breaks).
        InterfaceText.line("bookContent.settings.section", "Formatted Text")
    }

    /// The setting that paints the word being spoken.
    static var highlightEachWordTitle: String {
        // Translators: Title of a setting. When on, the book's formatted text marks the word being spoken as well as the sentence it is in.
        InterfaceText.line("bookContent.settings.highlightEachWord", "Highlight each word")
    }

    /// What Highlight each word does.
    static var highlightEachWordHint: String {
        // Translators: Hint of the "Highlight each word" setting. "Formatted text" is the book's text shown with its formatting.
        InterfaceText.line("bookContent.settings.highlightEachWord.hint", "In formatted text, marks the word being spoken as well as its sentence.")
    }

    /// The setting that moves VoiceOver with the speech.
    static var moveVoiceOverTitle: String {
        // Translators: Title of a setting. When on, VoiceOver's cursor, while it is in the book's text, moves to each paragraph as the book reads it aloud. VoiceOver is Apple's screen reader; keep its name.
        InterfaceText.line("bookContent.settings.moveVoiceOver", "Move VoiceOver to the spoken paragraph")
    }

    /// What Move VoiceOver to the spoken paragraph does.
    static var moveVoiceOverHint: String {
        SentenceWording.joined([
            // Translators: First sentence of the hint of the "Move VoiceOver to the spoken paragraph" setting. VoiceOver is Apple's screen reader; keep its name.
            InterfaceText.line("bookContent.settings.moveVoiceOverHint.moves", "While VoiceOver is in the book's text, moves it on with the speech."),
            // Translators: Last sentence of the hint of the "Move VoiceOver to the spoken paragraph" setting. "It" is VoiceOver.
            InterfaceText.line("bookContent.settings.moveVoiceOverHint.stays", "Once VoiceOver leaves the text, it stays where you put it."),
        ])
    }

    /// The setting that has Play start from VoiceOver's paragraph.
    static var playFromVoiceOverTitle: String {
        // Translators: Title of a setting. When on, pressing Play while VoiceOver's cursor is in the book's formatted text starts reading from the paragraph VoiceOver is on. VoiceOver is Apple's screen reader; keep its name.
        InterfaceText.line("bookContent.settings.playFromVoiceOver", "Play from VoiceOver's place")
    }

    /// What Play from VoiceOver's place does on the Mac, where Play is asked
    /// for by a key.
    static var playFromVoiceOverHint: String {
        let command = ShortcutAction.togglePlayback.title
        // Translators: Hint of the "Play from VoiceOver's place" setting on the Mac. %@ is the name of the command that plays or pauses the book, "Play / Pause" in English. "Formatted text" is the book's text shown with its formatting. VoiceOver is Apple's screen reader; keep its name.
        return InterfaceText.line("bookContent.settings.playFromVoiceOver.hint", "While the book is paused and VoiceOver is in formatted text, the \(command) command plays from VoiceOver's paragraph.")
    }

    /// What Play from VoiceOver's place does on the iPhone, where Play is
    /// asked for by VoiceOver's two-finger double tap.
    static var playFromVoiceOverPhoneHint: String {
        // Translators: Hint of the "Play from VoiceOver's place" setting on the iPhone. The two-finger double tap is VoiceOver's gesture that plays or pauses. "Formatted text" is the book's text shown with its formatting. VoiceOver is Apple's screen reader; keep its name.
        InterfaceText.line("bookContent.settings.playFromVoiceOver.phoneHint", "While the book is paused and VoiceOver is in formatted text, a two-finger double tap plays from VoiceOver's paragraph.")
    }

    /// The setting that has a web link ask before it opens (FR78's phase 4).
    static var askBeforeOpeningLinksTitle: String {
        // Translators: Title of a setting. When on, pressing a web link in a book's formatted text, or in a feed's description, first asks whether to open it in the web browser.
        InterfaceText.line("bookContent.settings.askBeforeOpeningLinks", "Ask before opening web links")
    }

    /// What Ask before opening web links does.
    static var askBeforeOpeningLinksHint: String {
        // Translators: Hint of the "Ask before opening web links" setting. "Formatted text" is the book's text shown with its formatting; a feed's description is the text a podcast or news feed gives about itself or about an episode.
        InterfaceText.line("bookContent.settings.askBeforeOpeningLinks.hint", "A web link in formatted text or in a feed's description asks before it opens your browser or mail app.")
    }

    /// The setting that shows a book's own document in the book's own
    /// style (FR78's phase 5).
    static var useBookStyleTitle: String {
        // Translators: Title of a setting. When on, a book's formatted text is shown with the fonts, colors, and layout its publisher gave it; when off, in TextMouth's plain style.
        InterfaceText.line("bookContent.settings.useBookStyle", "Use the book's style")
    }

    /// What Use the book's style does.
    static var useBookStyleHint: String {
        // Translators: Hint of the "Use the book's style" setting. "Formatted text" is the book's text shown with its formatting. The setting changes only how the text looks, never what is read aloud.
        InterfaceText.line("bookContent.settings.useBookStyle.hint", "Formatted text shows an EPUB, HTML, DAISY, or web archive book in its publisher's fonts, colors, and layout. What is read aloud stays the same.")
    }

    // MARK: - A Book's Own Document

    /// What VoiceOver calls a picture that has no description of its own:
    /// "Picture", never the picture's file name.
    static var pictureName: String {
        // Translators: What VoiceOver says for a picture in a book that has no description of its own.
        InterfaceText.line("bookContent.picture", "Picture")
    }

    /// What VoiceOver calls a footnote's link, from the link's own text,
    /// usually the note's number: "Footnote 3".
    static func footnoteLink(_ text: String) -> String {
        // Translators: What VoiceOver says for a link in a book's text that goes to a footnote. %@ is the link's own text, usually the footnote's number, such as "3".
        InterfaceText.line("bookContent.footnoteLink", "Footnote \(text)")
    }

    // MARK: - Web Links

    /// The question asked before a web link opens the browser: "Open
    /// example.com in your browser?"
    static func openWebLinkQuestion(host: String) -> String {
        // Translators: Title of an alert, asked when a web link is pressed in a book's text. %@ is the web site's host name, such as "example.com". The alert's buttons are "Cancel" and "Open".
        InterfaceText.line("bookContent.link.openQuestion", "Open \(host) in your browser?")
    }

    /// The question asked before a mail link opens the mail app: "Write to
    /// someone@example.com in your mail app?"
    static func openMailLinkQuestion(address: String) -> String {
        // Translators: Title of an alert, asked when an email link is pressed in a book's text. %@ is the email address the link writes to, such as "someone@example.com". The alert's buttons are "Cancel" and "Open".
        InterfaceText.line("bookContent.link.mailQuestion", "Write to \(address) in your mail app?")
    }

    /// The button that opens the link the question is about.
    static var openLinkTitle: String {
        // Translators: Button of the alert that asks whether to open a web link in the browser, or an email link in the mail app. It opens the link.
        InterfaceText.line("bookContent.link.open", "Open")
    }

    // MARK: - Links within the Book

    /// What VoiceOver says when a link pressed in the book's own page leads
    /// to a place the book's text doesn't have (B351).
    static var linkLeadsNowhere: String {
        // Translators: Announced by VoiceOver when a link pressed in a book's text, such as a footnote's number or an entry of the contents page, points to a place that the book doesn't have, so nothing happens.
        InterfaceText.line("bookContent.link.leadsNowhere", "This link's destination isn't in the book's text.")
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
}
