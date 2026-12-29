import Foundation
import TextMouthBase

/// The words the iPhone's transcription says that the Mac's has no words for (DR27). Everything else it says is the
/// Mac's own, called where it lives (`TranscriptionWording`, `TranscriptCleanupWording`); only the iPhone's views and
/// tests use this type, so nothing here changes the Mac.
enum PhoneTranscriptionWording {
    /// Where the language is chosen, under the Transcribe Audio sheet's language line: the iPhone's Settings have a
    /// Transcription section of their own, where the Mac's have a Playback pane (`TranscriptionWording.languageHint`).
    static var languageHint: String {
        // Translators: Line on iPhone Transcribe Audio sheet. Settings, Transcription: TextMouth's names.
        InterfaceText.line("phoneTranscription.languageHint", "Choose the language in Settings, Transcription.")
    }

    /// What Transcribe does, for a book with no transcript yet: the Mac's hint (`TranscriptionWording.transcribeHint`),
    /// which names the Mac, for an iPhone.
    static var transcribeHint: String {
        // Translators: Hint of Transcribe button on iPhone Transcribe Audio sheet.
        InterfaceText.line("phoneTranscription.transcribeHint", "Transcribes the book's audio on this iPhone, so VoiceOver and braille can read the narration as text.")
    }

    /// What the offer's Transcribe does, after an import: the Mac's hint (`TranscriptionWording.offerTranscribeHint`),
    /// which names the Mac, for an iPhone.
    static var offerTranscribeHint: String {
        // Translators: Hint of post-import Transcribe button. Match "Transcribe Audio" sheet and "Transcribe" button.
        InterfaceText.line("phoneTranscription.offerTranscribeHint", "Opens Transcribe Audio, which starts at once if the language's model is on this iPhone; otherwise, download it there, then choose Transcribe.")
    }

    /// Why a transcription could not start, when the language's speech model is not on the iPhone: the Mac's sentence
    /// (`TranscriptionError.modelNotInstalled`), which names the Mac, for an iPhone.
    static func modelNotInstalled(language: String) -> String {
        // Translators: iPhone transcription error before model download. %@: language name.
        InterfaceText.line("phoneTranscription.modelNotInstalled", "The speech model for \(language) isn't on this iPhone yet. Download it first.")
    }

    /// The hint of Close, in the sheet's bar while the book is transcribed: the sheet closes and the transcription goes
    /// on, shown by a card at the top of the Library.
    static var closeWhileTranscribing: String {
        // Translators: Hint of Close button on iPhone Transcribe Audio sheet while running.
        InterfaceText.line("phoneTranscription.closeWhileTranscribing", "Closes this. The transcription goes on, and the Library shows how far it has come.")
    }

    /// What a transcription says at its end when iOS stopped it, by its expiry or by Cancel in the Live Activity, so
    /// that it is told from the person's own Cancel. Nothing of a transcription is kept until it is whole, so the book
    /// is as it was and transcribing it again starts from its beginning.
    static func stoppedBySystem(bookTitle: String) -> String {
        // Translators: iPhone transcription stop message when iOS stopped it. %@: book title. Keep "iOS".
        InterfaceText.line("phoneTranscription.stoppedBySystem", "iOS stopped transcribing \(bookTitle). Nothing was saved, and the book is as it was. Transcribing it again starts from the beginning.")
    }

    /// The hint of the card's Close, once its transcription has ended.
    static var closeCardHint: String {
        // Translators: Hint of Close button on iPhone Library transcription result card.
        InterfaceText.line("phoneTranscription.closeCardHint", "Removes this notice from the Library.")
    }
}
