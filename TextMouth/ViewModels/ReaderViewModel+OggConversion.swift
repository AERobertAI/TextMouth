import TextMouthBase
import TextMouthParsers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What a reader says when it will not play audio that must be converted
/// first (B06, B88), and what the audio editor and a transcription give as
/// their reason (`AudioConversionNeeded`).
enum ReaderOggWording {
    /// What Play says while the book's audio is being converted.
    static var beingConverted: String {
        // Translators: Why a book's audio can't be played, edited, or transcribed yet: TextMouth is converting it from a format it doesn't play.
        InterfaceText.line("readerOgg.beingConverted", "This book's audio is being converted to a format TextMouth plays. Try again when that finishes.")
    }
    /// What Play says for a book whose conversion failed at this launch: it
    /// is not tried again before the next one.
    static var conversionFailed: String {
        // Translators: Why a book's audio can't be played, edited, or transcribed: converting it from a format TextMouth doesn't play has failed since TextMouth started.
        InterfaceText.line("readerOgg.conversionFailed", "This book's audio could not be converted to a format TextMouth plays. To try again, quit and reopen TextMouth, then play the book.")
    }
    /// What Play says for a book found to need converting, whose conversion
    /// it starts.
    static var needsConverting: String {
        // Translators: Why a book's audio can't be played, edited, or transcribed yet: it is in a format TextMouth doesn't play, and TextMouth starts converting it now.
        InterfaceText.line("readerOgg.needsConverting", "This book's audio must be converted to a format TextMouth plays. TextMouth is converting it now. Try again when that finishes.")
    }
}

// MARK: - Audio Converted before It Plays (B06, B88)

extension ReaderViewModel {
    /// Whether the current chapter's audio may be handed to the player:
    /// never while the book's audio is being converted to AAC, and never
    /// from a file that must be converted before any reader decodes it
    /// (`ImportAudioConverter.mustBeConverted`, whose answer is kept). A file
    /// that is only in the cloud downloads first, and is asked about then.
    /// On October 14, 2026 Apple's Vorbis decoder locked up playing Ogg
    /// through AVPlayer and took the Mac down, so such audio is converted
    /// rather than played. A chapter that needs it, as one of a book added
    /// before TextMouth looked for it does, asks the library to convert its
    /// book. Either way the reader stops at the chapter and says why, in the
    /// error alert and aloud.
    func chapterAudioIsClearOfOgg() -> Bool {
        guard isAudioBook,
              libraryViewModel.oggConversion.isConverting(book.id) || chapterMustBeConverted() else { return true }
        let needed = libraryViewModel.askForConversion(ofBook: book.id)
        DiagnosticLog.event(
            .storage,
            "READER_READ_REFUSED: \(book.title): chapter \(currentChapterIndex + 1): \(needed.logDescription)"
        )
        refuseOggAudio(needed.localizedDescription)
        return false
    }

    /// Whether a file the current chapter plays from must be converted
    /// first. The book's working copy (FR02) is let go of when it is the one
    /// that can't be played: it was made before the library's own files were
    /// converted, so it holds the old file, or none under the new name.
    private func chapterMustBeConverted() -> Bool {
        let files = chapterAudioSource(forChapterAt: currentChapterIndex).files
        let mustConvert = files.contains(where: ImportAudioConverter.mustBeConverted)
        guard playsFromWorkingCopy,
              mustConvert || !files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return mustConvert }
        removeWorkingCopy()
        // Asked again of the library's own files, which there is no copy of now.
        return chapterMustBeConverted()
    }

    /// Why the load of the book at `filePath` failed with `error`, as the
    /// reader shows it. An audiobook without a saved index is measured from
    /// its files before it can show, and a file no reader may open can't be:
    /// the library is asked to convert the book then, and that is the reason.
    func loadFailureMessage(for error: Error, readFrom filePath: String) -> String {
        guard case let AudioParseError.unplayableFile(name, _) = error else { return error.localizedDescription }
        let audio = URL(fileURLWithPath: filePath)
        // The error names a book's one file, or a track by its path in the book's folder.
        let file = audio.lastPathComponent == name ? audio : audio.appendingPathComponent(name)
        guard ImportAudioConverter.mustBeConverted(file) else { return error.localizedDescription }
        return libraryViewModel.askForConversion(ofBook: book.id).localizedDescription
    }

    /// Stops the reader at the current chapter, and tells the listener
    /// `message` in the error alert and aloud.
    private func refuseOggAudio(_ message: String) {
        stop()
        errorMessage = message
        lastAnnouncement = message
        VoiceOverAnnouncer.announce(message, priority: .high)
    }
}
