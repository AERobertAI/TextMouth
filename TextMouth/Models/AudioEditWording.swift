import Foundation
import TextMouthBase

/// The words the audio editor uses for edits (FR04), shared by the Edit
/// menu's undo and redo items, VoiceOver's announcements, and the braille
/// display, so each says the same thing the same way. Times keep tenths of
/// a second, which an edit needs and `TimeFormatting.spoken` leaves out.
enum AudioEditWording {
    /// `seconds` as spoken and brailled, to the tenth: "2.5 seconds",
    /// "1 second", "1 minute, 4.2 seconds". A length under a twentieth of a
    /// second keeps hundredths, so it never reads as nothing. With
    /// `titleCase`, as menu items are written: "2.5 Seconds".
    static func duration(_ seconds: TimeInterval, titleCase: Bool = false) -> String {
        // A length beyond a million hours is no length of audio, and would
        // overflow the whole numbers below.
        guard seconds.isFinite, seconds >= 0, seconds < 3.6e9 else {
            return titleCase
                // Translators: A length of audio that is no length (not a finite number of seconds), as a menu item's title-cased words, such as the Undo item's "Cut Unknown Length".
                ? InterfaceText.line("audioEdit.duration.unknownLengthTitle", "Unknown Length")
                // Translators: A length of audio that is no length (not a finite number of seconds), said in a sentence, such as "Cut unknown length."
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
            // Translators: Name of an edit, as the Undo and Redo menu items and VoiceOver say it after "Undo" or "Redo": trimming the start of the audio.
            return InterfaceText.line("audioEdit.actionName.trimStart", "Trim Start")
        case .trimEnd:
            // Translators: Name of an edit, as the Undo and Redo menu items and VoiceOver say it after "Undo" or "Redo": trimming the end of the audio.
            return InterfaceText.line("audioEdit.actionName.trimEnd", "Trim End")
        case .cut(let range):
            // Translators: Name of an edit, as the Undo and Redo menu items say it after "Undo" or "Redo": cutting a stretch of audio. %@ is its length in title-cased words, such as "2.5 Seconds".
            return InterfaceText.line("audioEdit.actionName.cut", "Cut \(duration(range.duration, titleCase: true))")
        case .move(let range, _):
            // Translators: Name of an edit, as the Undo and Redo menu items say it after "Undo" or "Redo": moving a stretch of audio. %@ is its length in title-cased words, such as "2.5 Seconds".
            return InterfaceText.line("audioEdit.actionName.move", "Move \(duration(range.duration, titleCase: true))")
        case .insertSilence(_, let length):
            // Translators: Name of an edit, as the Undo and Redo menu items say it after "Undo" or "Redo": inserting silence. %@ is its length in title-cased words, such as "1 Second".
            return InterfaceText.line("audioEdit.actionName.insertSilence", "Insert \(duration(length, titleCase: true)) of Silence")
        case .replace(let range, _):
            // Translators: Name of an edit, as the Undo and Redo menu items say it after "Undo" or "Redo": replacing a stretch of audio with a new recording. %@ is the replaced length in title-cased words, such as "2.5 Seconds".
            return InterfaceText.line("audioEdit.actionName.replace", "Replace \(duration(range.duration, titleCase: true))")
        case .insert(_, let take):
            // Translators: Name of an edit, as the Undo and Redo menu items say it after "Undo" or "Redo": inserting a new recording. %@ is its length in title-cased words, such as "2.5 Seconds".
            return InterfaceText.line("audioEdit.actionName.insert", "Insert \(duration(take.range.duration, titleCase: true)) of Audio")
        case .setChapter:
            // Translators: Name of an edit, as the Undo and Redo menu items and VoiceOver say it after "Undo" or "Redo": setting a chapter marker.
            return InterfaceText.line("audioEdit.actionName.setChapter", "Set Chapter Marker")
        case .removeChapter:
            // Translators: Name of an edit, as the Undo and Redo menu items and VoiceOver say it after "Undo" or "Redo": removing a chapter marker.
            return InterfaceText.line("audioEdit.actionName.removeChapter", "Remove Chapter Marker")
        case .filter:
            // Translators: Name of an edit, as the Undo and Redo menu items say it after "Undo" or "Redo"; also the title of the audio editor's filter sheet.
            return InterfaceText.line("common.applyFilter", "Apply Filter")
        case .gain(let decibels, _):
            // Translators: Name of an edit, as the Undo and Redo menu items say it after "Undo" or "Redo": changing the volume. %@ is the change with its sign, such as "+3 dB".
            return InterfaceText.line("audioEdit.actionName.gain", "Change Volume by \(signedDecibels(decibels))")
        }
    }

    /// A level change with its sign, as people say it: "+3 dB", "-6 dB",
    /// "+1.5 dB".
    static func signedDecibels(_ decibels: Double) -> String {
        let sign = decibels > 0 ? "+" : (decibels < 0 ? "-" : "")
        let size = abs(decibels).interfaceFormatted(fractionDigits: 0...2)
        // Translators: A level change in decibels with its sign, such as "+3 dB" or "-6 dB". %1$@ is the sign, "+" or "-" or nothing, and %2$@ the number, already formatted.
        return InterfaceText.line("audioEdit.signedDecibels", "\(sign)\(size) dB")
    }

    /// Why a filter that leaves nothing, as trimming the silence off a
    /// stretch of silence does, can't be previewed or applied.
    static var filterLeftNoSound: String {
        // Translators: Said by the audio editor when a filter would leave nothing of the audio it runs over, as one that trims silence does over a stretch of silence. The audio stays as it was.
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
            // Translators: Said when Undo is asked for and there is no edit to undo, and the hint of a dimmed Undo in the audio editor.
            return InterfaceText.line("audioEdit.undoLimit.nothingToUndo", "There's nothing to undo.")
        case .originalDeleted(let date):
            // Translators: Said when Undo can't reach edits already saved, and the hint of a dimmed Undo in the audio editor: the book's original audio was deleted. %@ is the date it was deleted, in long form.
            return InterfaceText.line("audioEdit.undoLimit.originalDeleted", "The original audio was deleted on \(date.interfaceFormatted(date: .long, time: .omitted)), so edits saved before then can't be undone.")
        case .editedInPlace:
            // Translators: Said when Undo can't reach edits already saved, and the hint of a dimmed Undo in the audio editor: the book keeps no original audio.
            return InterfaceText.line("audioEdit.undoLimit.editedInPlace", "No original audio is kept for this book, so saved edits can't be undone.")
        }
    }
}
