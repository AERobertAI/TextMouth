import Combine
import TextMouthBase
import TextMouthParsers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What a reader says while its book's audio is converted before it can play
/// (B06, B88, FU81), and what the audio editor and a transcription give as
/// the reason they can't open it (`AudioConversionNeeded`).
enum ReaderOggWording {
    /// What Play says as the conversion of the book's audio begins, or, once
    /// it has come far enough to say so, how far it is.
    static func converting(percent: Int) -> String {
        guard percent > 0 else {
            // Translators: What VoiceOver hears after Play for a book whose audio TextMouth converts first to a format it plays.
            return InterfaceText.line("readerOgg.converting", "Converting this book's audio. The book starts when that finishes.")
        }
        // Translators: What VoiceOver hears after Play for a book whose audio TextMouth is converting already to a format it plays. %lld is the percent done, from 1 to 99.
        return InterfaceText.line("readerOgg.convertingPercent", "Converting this book's audio, \(number: percent) percent done. The book starts when that finishes.")
    }
    /// What Play says while the audio of the book titled `title` is converted
    /// before this one's.
    static func waitsItsTurn(after title: String) -> String {
        // Translators: What VoiceOver hears after Play for a book whose audio must be converted to a format TextMouth plays, while it converts another book's. %@ is the other book's title.
        InterfaceText.line("readerOgg.waitsItsTurn", "This book's audio will be converted after that of “\(title)”. The book starts when that finishes.")
    }
    /// Why the audio editor or a transcription can't open the audio while it
    /// is being converted.
    static var beingConverted: String {
        // Translators: Why a book's audio can't be edited or transcribed yet, or the book removed: TextMouth is converting the audio from a format it doesn't play.
        InterfaceText.line("readerOgg.beingConverted", "This book's audio is being converted to a format TextMouth plays. Try again when that finishes.")
    }
    /// Why the book didn't start: its conversion failed. The next Play tries
    /// again.
    static var conversionFailed: String {
        // Translators: Why a book's audio can't be played, edited, or transcribed: converting it from a format TextMouth doesn't play has failed.
        InterfaceText.line("readerOgg.conversionFailed", "This book's audio could not be converted to a format TextMouth plays. To try again, play the book.")
    }
    /// Why the audio editor or a transcription can't open audio found to need
    /// converting, whose conversion starts now, or the reader show its book.
    static var needsConverting: String {
        // Translators: Why a book's audio can't be shown, edited, or transcribed yet: it is in a format TextMouth doesn't play, and TextMouth starts converting it now.
        InterfaceText.line("readerOgg.needsConverting", "This book's audio must be converted to a format TextMouth plays. TextMouth is converting it now. Try again when that finishes.")
    }
}

// MARK: - Audio Converted before It Plays (B06, B88)

/// A Play that waits for the book's audio to be converted (FU81).
struct ReaderConversionWait {
    /// Which milestones of the conversion the listener has heard.
    var announcements = ReaderDownloadAnnouncements()
    /// Follows how far the conversion has come.
    var following: AnyCancellable?
}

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
    /// book. Either way the play waits (`waitForConversion()`), and the book
    /// starts once its audio is ready.
    func chapterAudioIsClearOfOgg() -> Bool {
        guard isAudioBook,
              libraryViewModel.oggConversion.isConverting(book.id) || chapterMustBeConverted() else { return true }
        waitForConversion()
        return false
    }

    // MARK: Waiting for the Conversion (FU81)

    /// Whether Play waits for the book's audio to be converted: the reader
    /// shows Playing, but nothing plays until that ends.
    var isWaitingForConversion: Bool { cloudSession.conversionWait != nil }

    /// Has the library convert the book, and waits for it, showing Playing as
    /// a chapter that downloads does. The listener hears that it begins, or
    /// how far it has come, then its milestones. The wait is silent, so it
    /// counts neither as listening nor against a sleep timer. Whatever pauses
    /// or stops the book ends the wait (`stopWaitingForConversion(because:)`),
    /// and the conversion goes on without starting it.
    private func waitForConversion() {
        isCurrentlyPlaying = true
        isCurrentlyPaused = false
        // A move to another chapter meanwhile finds the wait under way.
        guard !isWaitingForConversion else { return }
        // An earlier failure's alert is answered by this Play.
        dismissErrorAlert()
        DiagnosticLog.event(
            .storage,
            "READER_WAITS_FOR_CONVERSION: \(book.diagnosticTitle): chapter \(currentChapterIndex + 1)"
        )
        let conversion = libraryViewModel.oggConversion
        let percent = conversion.percent(of: book.id)
        libraryViewModel.requestOggConversion(ofBook: book.id, byPlay: true)
        conversion.wait(for: book.id) { [weak self] ending in self?.conversionEnded(ending) }
        var wait = ReaderConversionWait()
        // What the first sentence says is not said again.
        _ = wait.announcements.milestone(reachedAt: percent)
        wait.following = conversion.$percent.dropFirst().sink { [weak self] in self?.conversionReached($0) }
        cloudSession.conversionWait = wait
        readingStatsService.endSession(bookID: book.id)
        sleepTimerService.pauseCountdown(by: readerID)
        // So the AirPods and the media keys pause the book that waits.
        nowPlayingService.updateNowPlayingInfo(title: book.title, author: book.author, isPlaying: true)
        if let ahead = conversion.underWay, ahead.id != book.id {
            announceToVoiceOver(ReaderOggWording.waitsItsTurn(after: ahead.title))
        } else {
            announceToVoiceOver(ReaderOggWording.converting(percent: percent))
        }
    }

    /// Lets go of a wait for the conversion, when there is one, so that its
    /// end doesn't start the book: playback was paused or stopped. The
    /// conversion goes on, and the library says once the book can be played.
    func stopWaitingForConversion(because reason: String) {
        guard isWaitingForConversion else { return }
        cloudSession.conversionWait = nil
        libraryViewModel.oggConversion.stopWaiting(for: book.id)
        DiagnosticLog.trace(.playback, "the book does not start when its conversion ends: \(reason)")
    }

    /// The conversion under way has come to `percent`: a milestone is said,
    /// after VoiceOver's own speech, and never over Where Am I?. Nothing else
    /// plays: any other book that did was paused for this one.
    private func conversionReached(_ percent: Int) {
        guard libraryViewModel.oggConversion.underWay?.id == book.id,
              let milestone = cloudSession.conversionWait?.announcements.milestone(reachedAt: percent),
              !isWhereAmISpeaking else { return }
        announceToVoiceOverAfterCurrentSpeech(OggConversionProgress.percentConverted(milestone))
    }

    /// The conversion this reader waits for ended as `ending`: the book
    /// starts, or the reader stops and says why it doesn't. What a cancel or
    /// a standstill came to, the library says.
    private func conversionEnded(_ ending: AudioConversionEnding) {
        guard isWaitingForConversion else { return }
        switch ending {
        case .ready(let notice):
            if windowStanding.forbidsStartingUnasked {
                pause(playingPauseSound: false)
                libraryViewModel.tellOfImport(OggConversionWording.ready(title: book.title))
            } else {
                startConvertedBook()
            }
            // Sound that is missing is told as an import tells it: on the
            // iPhone, once the book pauses.
            if let notice { libraryViewModel.tellOfImport(notice) }
        case .cancelled:
            stop()
        case .stoodStill:
            pause(playingPauseSound: false)
        case let .failed(_, message):
            stopUnconverted(message)
        }
    }

    /// Plays the book from the cursor, as the Play that waited asked, now
    /// that its audio is converted. While Where Am I? speaks or sounds its
    /// end, the chapter waits for that, as one that was downloaded does.
    private func startConvertedBook() {
        #if os(iOS)
        // Sound starts after a silent wait: the audio is asked for again, as
        // at a chapter after its pause. Refused, the book pauses while the
        // wait still counts as playing, so the pause settles it.
        guard phoneHooks.audioMayStart() else {
            pause(playingPauseSound: false)
            return
        }
        #endif
        // Asked again rather than converted again, without end.
        guard !chapterMustBeConverted() else {
            stopUnconverted(ReaderOggWording.conversionFailed)
            return
        }
        cloudSession.conversionWait = nil
        sleepTimerService.resumeCountdown(by: readerID)
        readingStatsService.startSession(bookID: book.id)
        guard !isWhereAmISpeakingOrSoundingItsEnd else {
            isChapterHeldByWhereAmI = true
            return
        }
        playAudioChapter()
    }

    /// Stops the reader at the current chapter, whose audio could not be
    /// converted, and gives the reason, `message`, aloud and in the error
    /// alert.
    private func stopUnconverted(_ message: String) {
        stop()
        errorMessage = message
        announceToVoiceOver(message)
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
    /// The book loads by itself once it is converted, but doesn't play.
    func loadFailureMessage(for error: Error, readFrom filePath: String) -> String {
        guard case let AudioParseError.unplayableFile(name, _) = error else { return error.localizedDescription }
        let audio = URL(fileURLWithPath: filePath)
        // The error names a book's one file, or a track by its path in the book's folder.
        let file = audio.lastPathComponent == name ? audio : audio.appendingPathComponent(name)
        guard ImportAudioConverter.mustBeConverted(file) else { return error.localizedDescription }
        let needed = libraryViewModel.askForConversion(ofBook: book.id)
        cloudSession.loadsOnceConverted = libraryViewModel.oggConversion.converted
            .filter { [id = book.id] in $0 == id }
            .first()
            .sink { [weak self] _ in self?.loadConvertedBook() }
        return needed.localizedDescription
    }

    /// Loads the book, whose audio could not be measured before it was
    /// converted, unless the reader has closed or shows it by now.
    private func loadConvertedBook() {
        guard !hasClosed, loadErrorMessage != nil else { return }
        errorMessage = nil
        loadContent()
    }
}
