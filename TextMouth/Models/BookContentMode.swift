import Foundation
import TextMouthBase

/// How a reader shows a text book's words (FR78): as plain text, as today;
/// as formatted text, with headings, paragraphs, and page breaks that
/// VoiceOver moves by; or not at all.
///
/// One choice serves every book and is kept on each device: a phone and a Mac
/// have different screens, so config.json and sync never carry it
/// (`ConfigService.AppConfig.Portability.localStoreKeys`).
enum BookContentMode: String, CaseIterable, Sendable {
    /// The plain text area, the way every book showed before FR78.
    case plain
    /// The formatted text, in a web view.
    case formatted
    /// No text: the header, the info bar, and the playback controls alone.
    case hidden

    /// The choice a device starts with.
    static let initial = BookContentMode.plain

    /// Where the choice is kept in the preferences store: its raw value, and
    /// `initial` for nothing or for a value this version does not know.
    static let preference = StoredPreference<BookContentMode>(
        key: "bookContentMode", // l10n: no (a preferences key)
        read: { store, key in store.string(forKey: key).flatMap(BookContentMode.init(rawValue:)) ?? initial },
        write: { mode, store, key in store.set(mode.rawValue, forKey: key) }
    )

    /// The choice the switching key (Option-Command-R) makes from this one:
    /// Plain Text from Formatted Text, and Formatted Text from the other two.
    var switched: BookContentMode {
        self == .formatted ? .plain : .formatted
    }

    /// What a reader shows for this choice: the choice itself for a text
    /// book, and Plain Text for an audiobook, whose place is a time and whose
    /// text area holds its transcript.
    func shown(forAudiobook isAudiobook: Bool) -> BookContentMode {
        isAudiobook ? .plain : self
    }

    // MARK: - Show Text As

    /// The choices in the order Show Text As lists them, in the Mac's View
    /// menu: Formatted Text, Plain Text, Hidden.
    static let menuOrder: [BookContentMode] = [.formatted, .plain, .hidden]

    /// The choice the iPhone's Show text as button makes from this one. It
    /// goes round the three: Plain Text, Formatted Text, Hidden, and Plain
    /// Text again.
    var next: BookContentMode {
        switch self {
        case .plain: return .formatted
        case .formatted: return .hidden
        case .hidden: return .plain
        }
    }

    /// The key a `Notification.Name.showBookContentAs` notification carries
    /// its choice's raw value under.
    static let userInfoKey = "bookContentMode" // l10n: no (a user-info key)

    // MARK: - Moving Between the Text and the Controls

    /// What the Mac's Control-Tab does in a reader
    /// (`ShortcutAction.moveBetweenContentAndControls`).
    enum Move: Equatable, Sendable {
        /// Focus goes from the text to the Play button.
        case toControls
        /// Focus goes into the formatted text: to the paragraph VoiceOver was
        /// last on there, or the one being spoken.
        case intoFormattedText
        /// Focus goes to the plain text area.
        case intoPlainText
        /// There is no text to go to: the command says so, and focus stays.
        case sayHidden
    }

    /// What Control-Tab does in a reader that shows this choice (what
    /// `shown(forAudiobook:)` gave): from the text it goes to the controls,
    /// and from anywhere else into the text, unless the text is hidden.
    ///
    /// - Parameter focusIsInContent: Whether keyboard focus, or VoiceOver's
    ///   cursor, is in the book's text.
    func move(focusIsInContent: Bool) -> Move {
        switch self {
        case .hidden: return .sayHidden
        case .formatted: return focusIsInContent ? .toControls : .intoFormattedText
        case .plain: return focusIsInContent ? .toControls : .intoPlainText
        }
    }
}

// MARK: - Show Text By

/// How much of a book's formatted text shows at once (FR95). The listener
/// chooses it for each book with Show Text By, beside Show Text As, and it
/// is kept with the book as its other choices are, so it goes to their other
/// devices too (`Book.formattedTextScope`, `BookSharedValues.formattedTextScope`).
///
/// The whole book is no choice: `docs/architecture/formatted-text.md`, "One
/// page at a time", says why.
enum FormattedTextScope: String, CaseIterable, Sendable {
    /// The chapter speech is in, or a part of one too long to show at once:
    /// how every book shows until its listener chooses.
    case chapter
    /// One page at a time, as the book numbers its pages, for a book that
    /// has more than one (`ReaderViewModel.hasSeveralPages`).
    case page

    /// The scope a book's row keeps as `kept`. None kept, or one that only a
    /// later TextMouth knows, shows a chapter, and the row keeps its value.
    init(kept: String?) {
        self = kept.flatMap(Self.init(rawValue:)) ?? .chapter
    }

    /// The scope the iPhone's Show text by button makes from this one.
    var next: FormattedTextScope {
        self == .chapter ? .page : .chapter
    }

    /// The key a `Notification.Name.showBookContentBy` notification carries
    /// its scope's raw value under.
    static let userInfoKey = "formattedTextScope" // l10n: no (a user-info key)
}
