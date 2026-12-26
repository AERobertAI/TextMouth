import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Which Descriptions Are Spoken

/// Which descriptions of pictures the reader speaks: the Pictures setting.
///
/// A picture's words are part of a book's reading text whatever this says,
/// so the text view, search, and a braille display show them, and changing
/// the setting moves no saved place; it decides only what speech says
/// (`PictureLineFilter`).
///
/// The raw values are the words config.json and the preferences store hold.
enum PictureReading: String, CaseIterable, Sendable, Equatable {
    /// Every description: the author's, and the computer's, which is always
    /// said to be the computer's, and each note that a picture has none (FR62).
    /// The setting TextMouth starts with: a book has the computer's
    /// descriptions only once the user asked for them.
    case all
    /// The author's own descriptions, and the ones the user changed, which
    /// they vouched for; never the computer's, nor a note that there is none.
    case authorOnly
    /// No description at all.
    case none

    /// Whether a picture's words from `source` are spoken under this choice.
    func speaks(_ source: PictureDescriptionSource) -> Bool {
        switch self {
        case .all: return true
        case .authorOnly: return source == .author || source == .edited
        case .none: return false
        }
    }
}

// MARK: - The Preferences

/// The picture preferences TextMouth keeps in the preferences store, each
/// defined once here, which the settings model mirrors in config.json under
/// the same names.
enum PicturePreferences {
    /// Which descriptions are spoken, saved as its raw value and read
    /// through `SettingsPolicy.pictureReading`, so a missing or unsupported
    /// value reads as the default.
    static let reading = StoredPreference<PictureReading>(
        key: SettingsPolicy.pictureReading.key,
        read: { store, key in SettingsPolicy.pictureReading.value(fromRaw: store.object(forKey: key) as? String) },
        write: { choice, store, key in store.set(choice.rawValue, forKey: key) }
    )

    /// The user's own instructions to the language model that describes
    /// pictures, read and written through `PictureInstructions.validated(_:)`,
    /// so every reader of the store sees them trimmed, on one line, and
    /// within the limit. Empty until the user types some.
    static let instructions = StoredPreference<String>(
        key: PictureInstructions.key,
        read: { store, key in PictureInstructions.validated(store.string(forKey: key) ?? "") },
        write: { text, store, key in store.set(PictureInstructions.validated(text), forKey: key) }
    )

    /// The store keys of both, for the settings model's mirror.
    static var keys: [String] {
        [reading.key, instructions.key]
    }
}

extension SettingsPolicy {
    /// Which descriptions of pictures are spoken: all of them until the
    /// user chooses otherwise.
    static let pictureReading = EnumSettingRule(key: "pictureReading", defaultValue: PictureReading.all)
}

// MARK: - The User's Instructions

/// The rule of the user's own instructions to the language model that
/// writes a sentence about a picture (the Description instructions setting).
///
/// They are appended to TextMouth's fixed instructions and never replace
/// them (`PicturePrompt`), and they are kept short: the on-device model
/// reads about 4,000 tokens in all, most of which the facts of a picture
/// with much text may need.
enum PictureInstructions {
    /// The key they are saved under, in the store and in config.json.
    static let key = "pictureDescriptionInstructions"

    /// The most Characters kept.
    static let maximumLength = 500

    /// What the field holds once `typed` was typed or pasted into it: its
    /// first `maximumLength` Characters, and whether any were cut. The
    /// field says so when they were (`PictureWording.instructionsFull`): a
    /// listener hears each key they press, and must not find later that
    /// nothing past the limit was taken.
    static func fitted(_ typed: String) -> (text: String, wasCut: Bool) {
        guard typed.count > maximumLength else { return (typed, false) }
        return (String(typed.prefix(maximumLength)), true)
    }

    /// `text` as it is kept: on one line, each run of whitespace and line
    /// breaks as one space, control characters left out, trimmed, and cut
    /// to `maximumLength` Characters and trimmed again. Format characters
    /// stay: Persian and Urdu spell words with the zero-width non-joiner.
    static func validated(_ text: String) -> String {
        let visible = String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            // A line break or tab is a space; any other control character
            // has no place in an instruction.
            scalar.properties.isWhitespace ? " " : scalar
        }.filter { $0.properties.generalCategory != .control }))
        let oneLine = visible.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return String(oneLine.prefix(maximumLength)).trimmingCharacters(in: .whitespaces)
    }
}
