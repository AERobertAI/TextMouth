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
        // Translators: VoiceOver announcement when switching to formatted text.
        InterfaceText.line("bookContent.formattedText", "Formatted text")
    }

    /// What VoiceOver says after the switching key shows the plain text.
    static var plainText: String {
        // Translators: VoiceOver announcement when switching to plain text.
        InterfaceText.line("bookContent.plainText", "Plain text")
    }

    /// What VoiceOver calls a page break in formatted text, after the page's
    /// name: "Page 12, page break".
    static var pageBreak: String {
        // Translators: VoiceOver mark after page name ("Page 12, page break"). Lowercase.
        InterfaceText.line("bookContent.pageBreak", "page break")
    }

    /// The line shown, and read, under formatted text whose highlight has
    /// stopped following the speech because the text shown did not match the
    /// reading text.
    static var cannotFollow: String {
        // Translators: Notice below formatted text when spoken highlight fails (playback continues).
        InterfaceText.line("bookContent.cannotFollow", "Formatted text can't follow the speech in this chapter.")
    }

    /// The line shown, and read, under the formatted text's area when no
    /// page could be loaded into it.
    static var cannotShow: String {
        // Translators: Notice below formatted text area when loading fails (plain text still works).
        InterfaceText.line("bookContent.cannotShow", "Formatted text can't be shown.")
    }

    // MARK: - Show Text As

    /// The third way to show a book's text, none at all: an item of the
    /// Mac's Show Text As menu, and a value of the iPhone's Show text as
    /// button.
    static var hidden: String {
        // Translators: Mac Show Text As item and iPhone Show text as value (no text shown).
        InterfaceText.line("bookContent.hidden", "Hidden")
    }

    /// The title of the Mac's View > Show Text As submenu.
    static var showTextAsMenu: String {
        // Translators: Mac View submenu title (items: Formatted Text, Plain Text, Hidden).
        InterfaceText.line("bookContent.showTextAs.menu", "Show Text As")
    }

    /// Formatted Text as the Mac's Show Text As menu titles it.
    static var formattedTextMenuItem: String {
        // Translators: Mac Show Text As menu item: book text with formatting.
        InterfaceText.line("bookContent.menuItem.formattedText", "Formatted Text")
    }

    /// Plain Text as the Mac's Show Text As menu titles it.
    static var plainTextMenuItem: String {
        // Translators: Mac Show Text As menu item: book text without formatting.
        InterfaceText.line("bookContent.menuItem.plainText", "Plain Text")
    }

    /// The label of the iPhone reader's button that goes round the three
    /// ways to show the text.
    static var showTextAsLabel: String {
        // Translators: iPhone reader button label; VoiceOver appends Formatted text, Plain text, or Hidden.
        InterfaceText.line("bookContent.showTextAs.label", "Show text as")
    }

    /// The hint of the iPhone reader's Show text as button: what it does,
    /// never a gesture.
    static var showTextAsHint: String {
        // Translators: VoiceOver hint of iPhone "Show text as" button (name no gesture).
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
        // Translators: Mac View submenu title (after Show Text As; items: Chapter, Page).
        InterfaceText.line("bookContent.showTextBy.menu", "Show Text By")
    }

    /// The label of the iPhone reader's button that changes how much of the
    /// formatted text shows at once.
    static var showTextByLabel: String {
        // Translators: iPhone reader button label (after Show text as); VoiceOver appends Chapter or Page.
        InterfaceText.line("bookContent.showTextBy.label", "Show text by")
    }

    /// The hint of the iPhone reader's Show text by button.
    static var showTextByHint: String {
        // Translators: VoiceOver hint of iPhone "Show text by" button (name no gesture).
        InterfaceText.line("bookContent.showTextBy.hint", "Changes how much of this book's formatted text is shown at once: a chapter or a page.")
    }

    /// `scope`'s name: an item of the Mac's Show Text By menu, the iPhone's
    /// Show text by button's value, and what VoiceOver says after a press
    /// of the button.
    static func name(of scope: FormattedTextScope) -> String {
        switch scope {
        case .chapter:
            // Translators: Mac Show Text By item and iPhone Show text by value (whole chapter).
            return InterfaceText.line("bookContent.showTextBy.chapter", "Chapter")
        case .page:
            // Translators: Mac Show Text By item and iPhone Show text by value (one book page).
            return InterfaceText.line("bookContent.showTextBy.page", "Page")
        }
    }

    /// The button before the page shown, with one page at a time: it shows
    /// the page before.
    static var previousPage: String {
        // Translators: Button above single-page formatted text (turns page; playback stays).
        InterfaceText.line("bookContent.previousPage", "Previous page")
    }

    /// The button after the page shown, with one page at a time: it shows
    /// the page after.
    static var nextPage: String {
        // Translators: Button below single-page formatted text (turns page; playback stays).
        InterfaceText.line("bookContent.nextPage", "Next page")
    }

    // MARK: - Long Chapters

    /// The button before the part shown of a chapter too long to show at
    /// once: it shows the part before.
    static var previousPart: String {
        // Translators: Button above long-chapter formatted text: previous part of chapter.
        InterfaceText.line("bookContent.previousPart", "Previous part")
    }

    /// The button after the part shown of a chapter too long to show at
    /// once: it shows the part after.
    static var nextPart: String {
        // Translators: Button below long-chapter formatted text: next part of chapter.
        InterfaceText.line("bookContent.nextPart", "Next part")
    }

    // MARK: - Settings

    /// The header of the settings of formatted text: a section of the Mac's
    /// Playback tab.
    static var settingsSection: String {
        // Translators: Mac Playback settings section heading (formatted book text).
        InterfaceText.line("bookContent.settings.section", "Formatted Text")
    }

    /// The setting that paints the word being spoken.
    static var highlightEachWordTitle: String {
        // Translators: Setting title: highlight spoken word and sentence in formatted text.
        InterfaceText.line("bookContent.settings.highlightEachWord", "Highlight each word")
    }

    /// What Highlight each word does.
    static var highlightEachWordHint: String {
        // Translators: Setting hint. "Formatted text": book text with formatting.
        InterfaceText.line("bookContent.settings.highlightEachWord.hint", "In formatted text, marks the word being spoken as well as its sentence.")
    }

    /// The setting that moves VoiceOver with the speech.
    static var moveVoiceOverTitle: String {
        // Translators: Setting title: follow speech with VoiceOver cursor. Keep "VoiceOver".
        InterfaceText.line("bookContent.settings.moveVoiceOver", "Move VoiceOver to the spoken paragraph")
    }

    /// What Move VoiceOver to the spoken paragraph does.
    static var moveVoiceOverHint: String {
        SentenceWording.joined([
            // Translators: Setting hint, first sentence. Keep "VoiceOver".
            InterfaceText.line("bookContent.settings.moveVoiceOverHint.moves", "While VoiceOver is in the book's text, moves it on with the speech."),
            // Translators: Setting hint, last sentence. "It": VoiceOver.
            InterfaceText.line("bookContent.settings.moveVoiceOverHint.stays", "Once VoiceOver leaves the text, it stays where you put it."),
        ])
    }

    /// The setting that has Play start from VoiceOver's paragraph.
    static var playFromVoiceOverTitle: String {
        // Translators: Setting title: start playback at VoiceOver paragraph. Keep "VoiceOver".
        InterfaceText.line("bookContent.settings.playFromVoiceOver", "Play from VoiceOver's place")
    }

    /// What Play from VoiceOver's place does on the Mac, where Play is asked
    /// for by a key.
    static var playFromVoiceOverHint: String {
        let command = ShortcutAction.togglePlayback.title
        // Translators: Mac setting hint. %@: play command ("Play / Pause"). Keep "VoiceOver".
        return InterfaceText.line("bookContent.settings.playFromVoiceOver.hint", "While the book is paused and VoiceOver is in formatted text, the \(command) command plays from VoiceOver's paragraph.")
    }

    /// What Play from VoiceOver's place does on the iPhone, where Play is
    /// asked for by VoiceOver's two-finger double tap.
    static var playFromVoiceOverPhoneHint: String {
        // Translators: iPhone setting hint (two-finger double tap plays or pauses). Keep "VoiceOver".
        InterfaceText.line("bookContent.settings.playFromVoiceOver.phoneHint", "While the book is paused and VoiceOver is in formatted text, a two-finger double tap plays from VoiceOver's paragraph.")
    }

    /// The setting that has a web link ask before it opens (FR78's phase 4).
    static var askBeforeOpeningLinksTitle: String {
        // Translators: Setting title: confirm web links in formatted text or feed descriptions.
        InterfaceText.line("bookContent.settings.askBeforeOpeningLinks", "Ask before opening web links")
    }

    /// What Ask before opening web links does.
    static var askBeforeOpeningLinksHint: String {
        // Translators: Setting hint. "Formatted text": styled book text; feed: podcast or news.
        InterfaceText.line("bookContent.settings.askBeforeOpeningLinks.hint", "A web link in formatted text or in a feed's description asks before it opens your browser or mail app.")
    }

    /// The setting that shows a book's own document in the book's own
    /// style (FR78's phase 5).
    static var useBookStyleTitle: String {
        // Translators: Setting title: use publisher fonts, colors, and layout.
        InterfaceText.line("bookContent.settings.useBookStyle", "Use the book's style")
    }

    /// What Use the book's style does.
    static var useBookStyleHint: String {
        // Translators: Setting hint. "Formatted text": styled book text (visual only).
        InterfaceText.line("bookContent.settings.useBookStyle.hint", "Formatted text shows an EPUB, HTML, DAISY, or web archive book in its publisher's fonts, colors, and layout. What is read aloud stays the same.")
    }

    // MARK: - A Book's Own Document

    /// What VoiceOver calls a picture that has no description of its own:
    /// "Picture", never the picture's file name.
    static var pictureName: String {
        // Translators: VoiceOver label for an undescribed picture in a book.
        InterfaceText.line("bookContent.picture", "Picture")
    }

    /// What VoiceOver calls a footnote's link, from the link's own text,
    /// usually the note's number: "Footnote 3".
    static func footnoteLink(_ text: String) -> String {
        // Translators: VoiceOver label for a footnote link. %@: link text (usually number, "3").
        InterfaceText.line("bookContent.footnoteLink", "Footnote \(text)")
    }

    // MARK: - Web Links

    /// The question asked before a web link opens the browser: "Open
    /// example.com in your browser?"
    static func openWebLinkQuestion(host: String) -> String {
        // Translators: Alert title for web link (buttons: Cancel, Open). %@: host name ("example.com").
        InterfaceText.line("bookContent.link.openQuestion", "Open \(host) in your browser?")
    }

    /// The question asked before a mail link opens the mail app: "Write to
    /// someone@example.com in your mail app?"
    static func openMailLinkQuestion(address: String) -> String {
        // Translators: Alert title for email link (buttons: Cancel, Open). %@: email address.
        InterfaceText.line("bookContent.link.mailQuestion", "Write to \(address) in your mail app?")
    }

    /// The button that opens the link the question is about.
    static var openLinkTitle: String {
        // Translators: Alert button that opens a web or email link from book text.
        InterfaceText.line("bookContent.link.open", "Open")
    }

    // MARK: - Links within the Book

    /// What VoiceOver says when a link pressed in the book's own page leads
    /// to a place the book's text doesn't have (B351).
    static var linkLeadsNowhere: String {
        // Translators: VoiceOver announcement when an internal book link has no target.
        InterfaceText.line("bookContent.link.leadsNowhere", "This link's destination isn't in the book's text.")
    }

    // MARK: - What the Commands Say

    /// What Control-Tab says in a reader whose text is hidden: "Book content
    /// is hidden." The text's name is the one VoiceOver reads for it.
    static var contentIsHidden: String {
        let name = ReaderTextArea.accessibilityLabel
        // Translators: VoiceOver announcement when text is hidden. %@: text area name ("Book content").
        return InterfaceText.line("bookContent.contentIsHidden", "\(name) is hidden.")
    }

    /// What Go to Spoken Passage says where the reader shows no formatted
    /// text: "Go to Spoken Passage works in formatted text." The command's
    /// name is its own title.
    static var spokenPassageNeedsFormattedText: String {
        let command = ShortcutAction.goToSpokenPassage.title
        // Translators: VoiceOver error in plain or hidden text. %@: command ("Go to Spoken Passage").
        return InterfaceText.line("bookContent.spokenPassageNeedsFormattedText", "\(command) works in formatted text.")
    }
}
