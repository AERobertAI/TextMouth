import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

/// Why a speech export (FMT43) could not speak a book into a file, in the
/// words the Export dialog shows and VoiceOver speaks. Each is found before
/// anything is spoken, and each says what the listener can do about it.
enum SpeechExportError: LocalizedError, Equatable {
    /// The voice the book is read with is a Personal Voice, named `name`,
    /// which macOS speaks aloud but never into a file.
    case personalVoice(name: String)
    /// No voice is installed to speak the book: neither the book's own nor
    /// the global one, nor the system's voice for US English.
    case noVoice
    /// A disk lacks room for the export: the spoken chapters kept on this
    /// Mac, the exported file, or both, which need about `needed` bytes on
    /// it beyond the room TextMouth always leaves free.
    case notEnoughSpace(needed: Int64)
    /// Another book is being exported as spoken audio; one export runs at a
    /// time (`SpeechExportStore.claim()`).
    case busy
    /// The part of the book chosen to export, the whole book or a range of
    /// its headings, has no words to speak.
    case nothingToSpeak
    /// A heading the Export dialog's range names is no longer in the book:
    /// the book's headings changed after the dialog opened.
    case headingsChanged

    var errorDescription: String? {
        description(onPhone: SpeechRefusalWording.runsOnPhone)
    }

    /// The refusal in the words of the device: the Mac's, or, with `onPhone`, the iPhone's, which names no macOS
    /// setting. A parameter so that a test on the Mac reaches both, as the refusal report's lines do.
    func description(onPhone: Bool) -> String {
        switch self {
        case .personalVoice(let name):
            if onPhone {
                // Translators: Spoken export refusal on iPhone: Personal Voice. %1$@: voice name. %2$@: reader Book Settings button.
                return InterfaceText.line("speechExportError.personalVoice.iphone", "“\(name)” is a Personal Voice, which the iPhone can't record to a file. Choose another voice with the \(BookSettingsWording.name) button in the reader, then export again.")
            }
            // Translators: Spoken export refusal: Personal Voice. %1$@: voice name. %2$@: reader Book Settings button.
            return InterfaceText.line("speechExportError.personalVoice", "“\(name)” is a Personal Voice, which macOS can't record to a file. Choose another voice with the \(BookSettingsWording.name) button in the reader, then export again.")
        case .noVoice:
            if onPhone {
                // Translators: Spoken export refusal on iPhone. Match iOS names: Settings, Accessibility, Spoken Content.
                return InterfaceText.line("speechExportError.noVoice.iphone", "No voice is installed. Add one in Settings, Accessibility, Spoken Content, then export again.")
            }
            // Translators: Spoken export refusal. Match macOS names: System Settings, Accessibility, Spoken Content.
            return InterfaceText.line("speechExportError.noVoice", "No voice is installed. Add one in System Settings, Accessibility, Spoken Content, then export again.")
        case .notEnoughSpace(let needed):
            // Translators: Spoken export refusal: low disk space. %1$@: needed size. %2$@: free reserve (such as 1 GB).
            return InterfaceText.line("speechExportError.notEnoughSpace", "The disk lacks room: this needs about \(needed.interfaceFileSize()), and TextMouth keeps \(ArchiveLimits.standard.freeSpaceReserve.interfaceFileSize()) free. Free some space, then export again.")
        case .busy:
            // Translators: Spoken export refusal: another export is running.
            return InterfaceText.line("speechExportError.busy", "TextMouth exports one spoken audio file at a time. Export this once the current one has finished.")
        case .nothingToSpeak:
            // Translators: Spoken export refusal: chosen range has no words.
            return InterfaceText.line("speechExportError.nothingToSpeak", "The part of the book chosen has no words to speak.")
        case .headingsChanged:
            // Translators: Spoken export refusal: headings changed since Export dialog opened.
            return InterfaceText.line("speechExportError.headingsChanged", "The book's headings changed after the dialog opened. Reopen it and choose the range again.")
        }
    }
}
