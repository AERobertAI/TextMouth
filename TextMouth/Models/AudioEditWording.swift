import Foundation
import TextMouthBase

/// The words the audio editor uses for edits (FR04), shared by the Edit
/// menu's undo and redo items, VoiceOver's announcements, and the braille
/// display, so each says the same thing the same way. Times keep tenths of
/// a second, which an edit needs and `TimeFormatting.spoken` leaves out.
enum AudioEditWording {
    /// Refuse an uncertain timing change before writing any sound.
    static var sectionTiming: String {
        // Translators: Audio edit refused to keep sections in sync.
        InterfaceText.line("audioEdit.sectionTiming", "This edit could put the book’s sections out of sync with the recording.")
    }

    /// `seconds` as spoken and brailled, to the tenth: "2.5 seconds",
    /// "1 second", "1 minute, 4.2 seconds". A length under a twentieth of a
    /// second keeps hundredths, so it never reads as nothing. With
    /// `titleCase`, as menu items are written: "2.5 Seconds".
    static func duration(_ seconds: TimeInterval, titleCase: Bool = false) -> String {
        // A length beyond a million hours is no length of audio, and would
        // overflow the whole numbers below.
        guard seconds.isFinite, seconds >= 0, seconds < 3.6e9 else {
            return titleCase
                // Translators: Unknown audio length in title case (such as Undo's "Cut Unknown Length").
                ? InterfaceText.line("audioEdit.duration.unknownLengthTitle", "Unknown Length")
                // Translators: Unknown audio length in a sentence (such as "Cut unknown length.").
                : InterfaceText.line("audioEdit.duration.unknownLengthSentence", "unknown length")
        }
        // Whole hundredths, so the words hold exactly the length rounded here.
        let tenths = Int((seconds * 10).rounded())
        let hundredths = tenths == 0 ? Int((seconds * 100).rounded()) : tenths * 10
        let phrase = Duration.milliseconds(hundredths * 10).interfaceWords(fractionDigits: 0...2)
        // The interface language, not `Locale.current`, decides the case: a
        // live switch of language leaves `Locale.current` behind (B32).
        let interface = InterfaceLanguage.current
        return titleCase && capitalizesTitles(interface) ? phrase.capitalized(with: interface.locale) : phrase
    }

    /// Whether the interface language capitalizes each word of a menu title,
    /// as English does ("Cut 2.5 Seconds"); other languages write a title in
    /// their ordinary case.
    private static func capitalizesTitles(_ interface: InterfaceLanguage.State) -> Bool {
        Locale.Language(identifier: interface.language).languageCode?.identifier == "en" // l10n: no (a language code)
    }

    /// The edit's name as the Edit menu gives it after "Undo" or "Redo", and
    /// VoiceOver reads it: "Cut 2.5 Seconds", "Insert 1 Second of Silence".
    static func actionName(_ edit: AudioEdit) -> String {
        switch edit {
        case .trimStart:
            // Translators: After "Undo" or "Redo" in menu and VoiceOver.
            return InterfaceText.line("audioEdit.actionName.trimStart", "Trim Start")
        case .trimEnd:
            // Translators: After "Undo" or "Redo" in menu and VoiceOver.
            return InterfaceText.line("audioEdit.actionName.trimEnd", "Trim End")
        case .cut(let range):
            // Translators: After "Undo" or "Redo" in menu. %@: title-cased length ("2.5 Seconds").
            return InterfaceText.line("audioEdit.actionName.cut", "Cut \(duration(range.duration, titleCase: true))")
        case .move(let range, _):
            // Translators: After "Undo" or "Redo" (moving audio). %@: title-cased length ("2.5 Seconds").
            return InterfaceText.line("audioEdit.actionName.move", "Move \(duration(range.duration, titleCase: true))")
        case .insertSilence(_, let length):
            // Translators: After "Undo" or "Redo" in menu. %@: title-cased length ("1 Second").
            return InterfaceText.line("audioEdit.actionName.insertSilence", "Insert \(duration(length, titleCase: true)) of Silence")
        case .replace(let range, _):
            // Translators: After "Undo" or "Redo" (replacing audio). %@: title-cased length ("2.5 Seconds").
            return InterfaceText.line("audioEdit.actionName.replace", "Replace \(duration(range.duration, titleCase: true))")
        case .insert(_, let take):
            // Translators: After "Undo" or "Redo" (new recording). %@: title-cased length ("2.5 Seconds").
            return InterfaceText.line("audioEdit.actionName.insert", "Insert \(duration(take.range.duration, titleCase: true)) of Audio")
        case .setChapter:
            // Translators: After "Undo" or "Redo" in menu and VoiceOver.
            return InterfaceText.line("audioEdit.actionName.setChapter", "Set Chapter Marker")
        case .removeChapter:
            // Translators: After "Undo" or "Redo" in menu and VoiceOver.
            return InterfaceText.line("audioEdit.actionName.removeChapter", "Remove Chapter Marker")
        case .filter:
            // Translators: Audio editor Undo/Redo edit name and filter sheet title.
            return InterfaceText.line("common.applyFilter", "Apply Filter")
        case .gain(let decibels, _):
            // Translators: After "Undo" or "Redo" in menu. %@: signed volume change ("+3 dB").
            return InterfaceText.line("audioEdit.actionName.gain", "Change Volume by \(signedDecibels(decibels))")
        }
    }

    /// A level change with its sign, as people say it: "+3 dB", "-6 dB",
    /// "+1.5 dB".
    static func signedDecibels(_ decibels: Double) -> String {
        let sign = decibels > 0 ? "+" : (decibels < 0 ? "-" : "")
        let size = abs(decibels).interfaceFormatted(fractionDigits: 0...2)
        // Translators: Signed decibel change ("+3 dB"). %1$@: "+", "-", or empty. %2$@: formatted number.
        return InterfaceText.line("audioEdit.signedDecibels", "\(sign)\(size) dB")
    }

    /// Why a filter that leaves nothing, as trimming the silence off a
    /// stretch of silence does, can't be previewed or applied.
    static var filterLeftNoSound: String {
        // Translators: Audio editor error when a filter leaves no audio.
        InterfaceText.line("audioEdit.filterLeftNoSound", "The filter left no sound at all.")
    }

    /// Why undo can go no further, as a sentence, or nil when it can: what
    /// the editor says when Undo is asked for and can't, and the hint of a
    /// dimmed Undo.
    static func undoLimit(_ limit: AudioEditUndoLimit) -> String? {
        switch limit {
        case .canUndo:
            return nil
        case .nothingToUndo:
            // Translators: Audio editor Undo error and dimmed Undo hint.
            return InterfaceText.line("audioEdit.undoLimit.nothingToUndo", "There's nothing to undo.")
        case .originalDeleted(let date):
            // Translators: Audio editor Undo error and dimmed Undo hint. %@: deletion date (long form).
            return InterfaceText.line("audioEdit.undoLimit.originalDeleted", "The original audio was deleted on \(date.interfaceFormatted(date: .long, time: .omitted)), so edits saved before then can't be undone.")
        case .editedInPlace:
            // Translators: Audio editor Undo error and dimmed Undo hint (no original kept).
            return InterfaceText.line("audioEdit.undoLimit.editedInPlace", "No original audio is kept for this book, so saved edits can't be undone.")
        }
    }
}
