import Foundation
import TextMouthBase

/// The words the iPhone's transcription says that the Mac's has no words for (DR27). Everything else it says is the
/// Mac's own, called where it lives (`TranscriptionWording`, `TranscriptCleanupWording`); only the iPhone's views and
/// tests use this type, so nothing here changes the Mac.
enum PhoneTranscriptionWording {
    /// Where the language is chosen, under the Transcribe Audio sheet's language line: the iPhone's Settings have a
    /// Transcription section of their own, where the Mac's have a Playback pane (`TranscriptionWording.languageHint`).
    static var languageHint: String {
        // Translators: Line under the language line of the iPhone's Transcribe Audio sheet, saying where the language is chosen. Settings and Transcription are the names of the iPhone app's Settings screen and its Transcription section.
        InterfaceText.line("phoneTranscription.languageHint", "Choose the language in Settings, Transcription.")
    }

    /// What Transcribe does, for a book with no transcript yet: the Mac's hint (`TranscriptionWording.transcribeHint`),
    /// which names the Mac, for an iPhone.
    static var transcribeHint: String {
        // Translators: VoiceOver hint of the Transcribe button on the iPhone's Transcribe Audio sheet.
        InterfaceText.line("phoneTranscription.transcribeHint", "Transcribes the book's audio on this iPhone, so VoiceOver and braille can read the narration as text.")
    }

    /// What the offer's Transcribe does, after an import: the Mac's hint (`TranscriptionWording.offerTranscribeHint`),
    /// which names the Mac, for an iPhone.
    static var offerTranscribeHint: String {
        // Translators: VoiceOver hint of the Transcribe button of the question the iPhone asks after importing an audiobook. Transcribe Audio is the name of a sheet, and Transcribe of its button.
        InterfaceText.line("phoneTranscription.offerTranscribeHint", "Opens Transcribe Audio, which starts at once if the language's model is on this iPhone; otherwise, download it there, then choose Transcribe.")
    }

    /// Why a transcription could not start, when the language's speech model is not on the iPhone: the Mac's sentence
    /// (`TranscriptionError.modelNotInstalled`), which names the Mac, for an iPhone.
    static func modelNotInstalled(language: String) -> String {
        // Translators: Error shown on the iPhone when transcription is tried before the language's speech model is downloaded. %@ is the language's name.
        InterfaceText.line("phoneTranscription.modelNotInstalled", "The speech model for \(language) isn't on this iPhone yet. Download it first.")
    }

    /// The hint of Close, in the sheet's bar while the book is transcribed: the sheet closes and the transcription goes
    /// on, shown by a card at the top of the Library.
    static var closeWhileTranscribing: String {
        // Translators: The hint of the Close button of the iPhone's Transcribe Audio sheet while a book is being transcribed: the sheet closes, the transcription goes on, and the Library shows its progress.
        InterfaceText.line("phoneTranscription.closeWhileTranscribing", "Closes this. The transcription goes on, and the Library shows how far it has come.")
    }

    /// What a transcription says at its end when iOS stopped it, by its expiry or by Cancel in the Live Activity, so
    /// that it is told from the person's own Cancel. Nothing of a transcription is kept until it is whole, so the book
    /// is as it was and transcribing it again starts from its beginning.
    static func stoppedBySystem(bookTitle: String) -> String {
        // Translators: Said and shown on the iPhone when iOS, not the person, stopped a book's transcription before it finished. %@ is the book's title. "iOS" is the name of the operating system.
        InterfaceText.line("phoneTranscription.stoppedBySystem", "iOS stopped transcribing \(bookTitle). Nothing was saved, and the book is as it was. Transcribing it again starts from the beginning.")
    }

    /// The hint of the card's Close, once its transcription has ended.
    static var closeCardHint: String {
        // Translators: The hint of the Close button of the card at the top of the iPhone's Library that says how a book's transcription ended.
        InterfaceText.line("phoneTranscription.closeCardHint", "Removes this notice from the Library.")
    }
}
