import Foundation
import TextMouthBase

/// The words of the Export dialog's audio conversion (FMT30): the choices of
/// the Convert audio to picker, the option of an audiobook of several tracks,
/// and the progress.
enum AudioExportWording {
    // MARK: The Picker

    /// The name of the picker beside the Audio checkbox.
    static var convertToLabel: String {
        // Translators: Export dialog: audio format picker label beside Audio checkbox.
        InterfaceText.line("audioExport.convertToLabel", "Convert audio to")
    }

    /// The picker's first choice, the audio as it is.
    static var unchangedName: String {
        // Translators: Export dialog Convert audio to first choice (no conversion).
        InterfaceText.line("audioExport.unchangedName", "Unchanged")
    }

    /// What the picker's hint says of its first choice.
    static var unchangedHint: String {
        // Translators: Export dialog Convert audio to hint when Unchanged is chosen.
        InterfaceText.line("audioExport.unchangedHint", "Copies the audio files as they are.")
    }

    /// What the picker's hint says of `format`, and the checkbox while it is
    /// chosen: the sound it holds, and what becomes of the chapters there.
    static func hint(for format: AudioExportFormat) -> String {
        switch format {
        case .m4a, .m4b:
            // Translators: Export dialog Convert audio to hint (M4A and M4B).
            return InterfaceText.line("audioExport.hint.aac", "Small files with chapters.")
        case .mp3:
            // Translators: Export dialog Convert audio to hint (MP3). %@: maximum chapters (255).
            return InterfaceText.line("audioExport.hint.mp3", "Small files for any player, with at most \(MP3Tag.maximumChapters.interfaceFormatted()) chapters each.")
        case .appleLossless:
            // Translators: Export dialog Convert audio to hint (Apple Lossless).
            return InterfaceText.line("audioExport.hint.lossless", "Large files with all of the sound and with chapters.")
        case .flac:
            // Translators: Export dialog Convert audio to hint (FLAC). %@: maximum chapters (999).
            return InterfaceText.line("audioExport.hint.flac", "Large files with at most \(FLACTag.maximumChapters.interfaceFormatted()) chapters each.")
        case .wav, .aiff, .caf:
            // Translators: Export dialog Convert audio to hint (WAV, AIFF, CAF). Markers: sound file marks.
            return InterfaceText.line("audioExport.hint.pcm", "Very large files. Chapters are written as markers, which most players don't show.")
        }
    }

    // MARK: A Book of Tracks

    /// The option of a book of tracks: one file of them all.
    static var joinLabel: String {
        // Translators: Export dialog checkbox under Audio (for multi-track audiobooks).
        InterfaceText.line("audioExport.joinLabel", "Join the tracks into one file")
    }

    /// What the option does, on and off.
    static var joinHint: String {
        // Translators: Hint of "Join the tracks into one file" in Export dialog.
        InterfaceText.line("audioExport.joinHint", "The book's headings become the file's chapters. Turn this off to convert each track into a file of its own.")
    }

    // MARK: Progress

    /// An audio file or its chapter list changed since the dialog opened.
    /// Reopening the dialog lists the book again.
    static func changed(_ name: String) -> String {
        // Translators: Export error (content changed). %@: file name or book title.
        InterfaceText.line("audioExport.changed", "“\(name)” changed. Close this dialog and try again.")
    }

    /// A failure is spoken after its output name. When that name
    /// already identifies the track, avoid reading it twice. A joined
    /// book or a renamed file still needs the source name in the reason.
    static func reason(for error: AudioExportError, after name: String) -> String {
        let file = (name as NSString).lastPathComponent
        switch error {
        case .missingTrack(let track) where track == file:
            // Translators: Export error after a missing audio track's name.
            return InterfaceText.line("audioExport.named.missing", "The track is missing from the book.")
        case .changedSource(let source) where source == file:
            // Translators: Export error after file or book name (changed while dialog open).
            return InterfaceText.line("audioExport.named.changed", "The audio changed. Close this dialog and try again.")
        case .unreadableTrack(let track) where track == file:
            // Translators: Export error after file name. "Unchanged": Convert audio to option.
            return InterfaceText.line("audioExport.named.unreadable", "This file can't be converted. Export the audio unchanged instead.")
        default:
            return error.localizedDescription
        }
    }

    /// The progress of an export while its one audio file is converted.
    static var converting: String {
        // Translators: Export progress while converting audiobook audio.
        InterfaceText.line("audioExport.converting", "Converting the audio…")
    }
}
