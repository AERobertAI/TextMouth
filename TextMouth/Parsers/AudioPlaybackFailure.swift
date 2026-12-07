import Foundation
import TextMouthBase

/// Why the audio player could not play a file, or stopped playing it.
///
/// Every failure names its file, so a listener can be told which track to
/// restore, and keeps AVFoundation's own error, when it gave one, for the
/// debug log.
package struct AudioPlaybackFailure: Error, Equatable, Sendable {
    /// What went wrong, in the terms a listener is told.
    package enum Reason: Equatable, Sendable, SelfDescribingCase {
        /// Nothing exists at the file's path.
        case fileMissing
        /// The file cannot be read, or what it holds is not audio that
        /// AVFoundation can play: a damaged track, a folder, or some other
        /// kind of file under an audio name.
        case fileUnreadable
        /// The file started playing and then failed partway through.
        case failedDuringPlayback
        /// Audio stopped arriving, or never started, and playback did not
        /// recover in time.
        case stalled
        /// The player's time stopped moving partway through, its rate above
        /// zero: the system's audio stopped responding, as Apple's Vorbis
        /// decoder did on October 14, 2026, whatever the file (B07).
        case stoppedResponding
        /// TextMouth's memory grew to `footprint` bytes while the audio
        /// played, and the memory guard stopped playback (B07).
        case memoryRunaway(footprint: UInt64)
    }

    /// What went wrong.
    package let reason: Reason
    /// The file that failed, as the player was asked to load it.
    package let url: URL
    /// AVFoundation's description of the failure, when it gave one.
    package let underlyingError: NSError?

    package init(reason: Reason, url: URL, underlyingError: Error? = nil) {
        self.reason = reason
        self.url = url
        self.underlyingError = underlyingError.map { $0 as NSError }
    }

    /// The file's name, such as "03.mp3". A listener knows a track by its
    /// name, never by the package path around it.
    package var fileName: String { url.lastPathComponent }

    /// What happened to the file, as a clause that can end a longer
    /// sentence: "the file 03.mp3 is missing".
    package var problem: String {
        let name = fileName
        switch reason {
        case .fileMissing:
            // Translators: A clause that ends a longer sentence about an audio file that cannot play: the file is not there. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.problem.fileMissing", "the file \(name) is missing")
        case .fileUnreadable:
            // Translators: A clause that ends a longer sentence about an audio file that cannot play: it cannot be read as audio. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.problem.fileUnreadable", "the file \(name) is damaged, unreadable, or not an audio file")
        case .failedDuringPlayback:
            // Translators: A clause that ends a longer sentence about an audio file that cannot play: it failed while playing. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.problem.failedPartway", "the file \(name) failed partway through")
        case .stalled:
            // Translators: A clause that ends a longer sentence about an audio file that cannot play: the disk was too slow. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.problem.stalled", "the file \(name) could not be read quickly enough")
        case .stoppedResponding:
            // Translators: A clause that ends a longer sentence about an audio file that cannot play: playback stopped responding. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.problem.stoppedResponding", "the file \(name) stopped responding")
        case .memoryRunaway:
            // Translators: A clause that ends a longer sentence about an audio file that cannot play: TextMouth stopped it to protect the Mac. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.problem.memoryRunaway", "the file \(name) was stopped because TextMouth's memory grew too large")
        }
    }

    /// The problem as a sentence in English whatever the interface language,
    /// for the debug log, which stays English: "The file 03.mp3 is missing."
    package var logMessage: String {
        let what: String
        switch reason {
        case .fileMissing: what = "is missing" // l10n: no (debug log)
        case .fileUnreadable: what = "is damaged, unreadable, or not an audio file" // l10n: no (debug log)
        case .failedDuringPlayback: what = "failed partway through" // l10n: no (debug log)
        case .stalled: what = "could not be read quickly enough" // l10n: no (debug log)
        case .stoppedResponding: what = "stopped responding" // l10n: no (debug log)
        case .memoryRunaway: what = "was stopped because TextMouth's memory grew too large" // l10n: no (debug log)
        }
        return "The file \(fileName) \(what)." // l10n: no (debug log)
    }

    /// The problem as a sentence of its own, to show or speak:
    /// "The file 03.mp3 is missing."
    package var message: String {
        let name = fileName
        switch reason {
        case .fileMissing:
            // Translators: A sentence telling an audio file is not there. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.message.fileMissing", "The file \(name) is missing.")
        case .fileUnreadable:
            // Translators: A sentence telling an audio file cannot be read as audio. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.message.fileUnreadable", "The file \(name) is damaged, unreadable, or not an audio file.")
        case .failedDuringPlayback:
            // Translators: A sentence telling an audio file failed while playing. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.message.failedPartway", "The file \(name) failed partway through.")
        case .stalled:
            // Translators: A sentence telling an audio file could not be read fast enough to play. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.message.stalled", "The file \(name) could not be read quickly enough.")
        case .stoppedResponding:
            // Translators: A sentence telling playback of an audio file stopped responding. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.message.stoppedResponding", "The file \(name) stopped responding.")
        case .memoryRunaway:
            // Translators: A sentence telling TextMouth stopped an audio file to protect the Mac. %@ is the file's name, such as 03.mp3.
            return InterfaceText.line("audioPlaybackFailure.message.memoryRunaway", "The file \(name) was stopped because TextMouth's memory grew too large.")
        }
    }

    /// The reason for an error AVFoundation raised while opening or playing
    /// a file.
    ///
    /// What is wrong with the file now comes first, so a track deleted or
    /// made unreadable after it was checked is reported as exactly that.
    /// Otherwise an item that never became ready to play could not be
    /// opened as audio, and one that did failed partway through.
    ///
    /// - Parameters:
    ///   - fileProblem: What `AudioPlaybackService.fileProblem(at:)` finds
    ///     wrong with the file now, or nil when nothing is.
    ///   - itemBecameReady: Whether the item ever reached `.readyToPlay`.
    package static func reasonForPlaybackError(
        fileProblem: Reason?,
        itemBecameReady: Bool
    ) -> Reason {
        fileProblem ?? (itemBecameReady ? .failedDuringPlayback : .fileUnreadable)
    }
}

// MARK: - Their Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the value of one that has any in parentheses.
extension AudioPlaybackFailure.Reason {
    package var description: String {
        switch self {
        case .fileMissing: return "fileMissing"  // l10n: no (log text)
        case .fileUnreadable: return "fileUnreadable"  // l10n: no (log text)
        case .failedDuringPlayback: return "failedDuringPlayback"  // l10n: no (log text)
        case .stalled: return "stalled"  // l10n: no (log text)
        case .stoppedResponding: return "stoppedResponding"  // l10n: no (log text)
        case .memoryRunaway(let footprint): return "memoryRunaway(footprint: \(footprint))"  // l10n: no (log text)
        }
    }
}
