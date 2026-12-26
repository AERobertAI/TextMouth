import Foundation
import TextMouthBase

/// The words of the Export dialog's audio conversion (FMT30): the choices of
/// the Convert audio to picker, the option of an audiobook of several tracks,
/// and the progress.
enum AudioExportWording {
    // MARK: The Picker

    /// The name of the picker beside the Audio checkbox.
    static var convertToLabel: String {
        // Translators: The name of the picker beside the Audio checkbox in the Export dialog that chooses the format an audiobook's audio is exported in.
        InterfaceText.line("audioExport.convertToLabel", "Convert audio to")
    }

    /// The picker's first choice, the audio as it is.
    static var unchangedName: String {
        // Translators: The first choice of the Convert audio to picker in the Export dialog: the audio files are copied as they are, not converted.
        InterfaceText.line("audioExport.unchangedName", "Unchanged")
    }

    /// What the picker's hint says of its first choice.
    static var unchangedHint: String {
        // Translators: The hint of the Convert audio to picker in the Export dialog while Unchanged is chosen.
        InterfaceText.line("audioExport.unchangedHint", "Copies the audio files as they are.")
    }

    /// What the picker's hint says of `format`, and the checkbox while it is
    /// chosen: the sound it holds, and what becomes of the chapters there.
    static func hint(for format: AudioExportFormat) -> String {
        switch format {
        case .m4a, .m4b:
            // Translators: The hint of the M4A and M4B choices of the Convert audio to picker in the Export dialog.
            return InterfaceText.line("audioExport.hint.aac", "Small files with chapters.")
        case .mp3:
            // Translators: The hint of the MP3 choice of the Convert audio to picker in the Export dialog. %@ is the most chapters an MP3 file can have, 255.
            return InterfaceText.line("audioExport.hint.mp3", "Small files for any player, with at most \(MP3Tag.maximumChapters.interfaceFormatted()) chapters each.")
        case .appleLossless:
            // Translators: The hint of the Apple Lossless choice of the Convert audio to picker in the Export dialog.
            return InterfaceText.line("audioExport.hint.lossless", "Large files with all of the sound and with chapters.")
        case .flac:
            // Translators: The hint of the FLAC choice of the Convert audio to picker in the Export dialog. %@ is the maximum number of chapters TextMouth writes to a FLAC file, 999.
            return InterfaceText.line("audioExport.hint.flac", "Large files with at most \(FLACTag.maximumChapters.interfaceFormatted()) chapters each.")
        case .wav, .aiff, .caf:
            // Translators: The hint of the WAV, AIFF, and CAF choices of the Convert audio to picker in the Export dialog. Markers are places marked in a sound file; TextMouth reads them as chapters.
            return InterfaceText.line("audioExport.hint.pcm", "Very large files. Chapters are written as markers, which most players don't show.")
        }
    }

    // MARK: A Book of Tracks

    /// The option of a book of tracks: one file of them all.
    static var joinLabel: String {
        // Translators: A checkbox under the Audio checkbox in the Export dialog, for an audiobook of several audio files (tracks) that is converted to another format.
        InterfaceText.line("audioExport.joinLabel", "Join the tracks into one file")
    }

    /// What the option does, on and off.
    static var joinHint: String {
        // Translators: The hint of the "Join the tracks into one file" checkbox in the Export dialog.
        InterfaceText.line("audioExport.joinHint", "The book's headings become the file's chapters. Turn this off to convert each track into a file of its own.")
    }

    // MARK: Progress

    /// An audio file or its chapter list changed since the dialog opened.
    /// Reopening the dialog lists the book again.
    static func changed(_ name: String) -> String {
        // Translators: Export refused to write audio or a chapter list after a change. %@ is the file's name or the book's title.
        InterfaceText.line("audioExport.changed", "“\(name)” changed. Close this dialog and try again.")
    }

    /// A failure is spoken after its output name. When that name
    /// already identifies the track, avoid reading it twice. A joined
    /// book or a renamed file still needs the source name in the reason.
    static func reason(for error: AudioExportError, after name: String) -> String {
        let file = (name as NSString).lastPathComponent
        switch error {
        case .missingTrack(let track) where track == file:
            // Translators: After the name of an audio track Export could not write because it is missing.
            return InterfaceText.line("audioExport.named.missing", "The track is missing from the book.")
        case .changedSource(let source) where source == file:
            // Translators: After the name of an audio file or book that changed while the Export dialog was open.
            return InterfaceText.line("audioExport.named.changed", "The audio changed. Close this dialog and try again.")
        case .unreadableTrack(let track) where track == file:
            // Translators: After the name of an audio file. Unchanged is the first option of Convert audio to.
            return InterfaceText.line("audioExport.named.unreadable", "This file can't be converted. Export the audio unchanged instead.")
        default:
            return error.localizedDescription
        }
    }

    /// The progress of an export while its one audio file is converted.
    static var converting: String {
        // Translators: The progress of an export while an audiobook's audio is converted to another format.
        InterfaceText.line("audioExport.converting", "Converting the audio…")
    }
}
