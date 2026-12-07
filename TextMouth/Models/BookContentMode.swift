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
}
