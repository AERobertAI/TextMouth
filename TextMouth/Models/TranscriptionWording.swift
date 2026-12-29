import Foundation
import TextMouthBase
import TextMouthParsers

/// The words of transcription (FR05): the commands, the Transcribe Audio
/// sheet, and what VoiceOver hears as a transcription ends, each built once
/// for the screen and VoiceOver alike.
///
/// Every text is localized (FR34): each is a computed property or a function
/// that reads the String Catalog when it is asked, with a comment for its
/// translators. A transcript file's own text is the listener's content and is
/// never translated; only what TextMouth says about it is.
enum TranscriptionWording {
    /// The text of a narrated book, as the text editor names it.
    static var narrationText: String {
        // Translators: Mode choice (book's words by voice). Also VoiceOver label of iPhone editor text field.
        InterfaceText.line("phoneFileEditor.textLabel", "Text")
    }

    // MARK: Commands

    /// The command that opens the Transcribe Audio sheet for an audiobook,
    /// in the library's context menu and VoiceOver actions and the reader's
    /// Book menu.
    static var transcribeCommandTitle: String {
        // Translators: Menu item and VoiceOver action. Ellipsis: opens sheet.
        InterfaceText.line("transcription.transcribeCommandTitle", "Transcribe Audio…")
    }
    /// The same command once the book has a transcript: it transcribes the
    /// audio again, replacing the transcript, so it is named for that.
    static var retranscribeCommandTitle: String {
        // Translators: Menu item and VoiceOver action when transcript exists. Ellipsis: opens sheet.
        InterfaceText.line("transcription.retranscribeCommandTitle", "Retranscribe Audio…")
    }
    /// The title of the command that opens the Transcribe Audio sheet for a
    /// book that has a transcript when `hasTranscript`, and for one that has
    /// none otherwise: Retranscribe Audio… or Transcribe Audio….
    static func transcribeCommandTitle(hasTranscript: Bool) -> String {
        hasTranscript ? retranscribeCommandTitle : transcribeCommandTitle
    }
    /// The command that deletes a transcribed audiobook's transcript, in the
    /// same places, after a confirmation naming the book.
    static var deleteCommandTitle: String {
        // Translators: Menu item and VoiceOver action. Ellipsis: confirms first.
        InterfaceText.line("transcription.deleteCommandTitle", "Delete Transcript…")
    }

    /// What a feed episode's transcript's listener is told as they edit or
    /// clean it up: it stays with the episode, not with its download.
    static var feedEpisodeTranscriptNote: String {
        // Translators: Under episode transcript editor and cleanup sheet. Move to Library is a menu command.
        InterfaceText.line("transcription.feedEpisodeTranscriptNote", "The transcript, with your changes, stays with the episode in its feed, even after its download is deleted. Deleting the episode or feed deletes it; Move to Library keeps it as a book.")
    }

    // MARK: Refusals

    /// Why the command was refused for several books at once: transcription
    /// works on one book at a time.
    static var oneBookAtATime: String {
        SentenceWording.joined([
            // Translators: First sentence of alert when multiple books are selected.
            InterfaceText.line("transcription.oneBookAtATime.works", "Transcription works on one audiobook at a time."),
            // Translators: Second sentence when multiple books are selected. Transcribe Audio is a command name.
            InterfaceText.line("transcription.oneBookAtATime.transcribe", "Select one audiobook, then choose Transcribe Audio again.")
        ])
    }

    /// Why the command was refused for a book that is not an audiobook.
    static func notAnAudiobook(bookTitle: String) -> String {
        // Translators: Alert when Transcribe Audio is chosen for a text book. %@: book title.
        InterfaceText.line("transcription.notAnAudiobook", "\(bookTitle) isn't an audiobook; only audiobooks can be transcribed.")
    }

    // MARK: The Sheet

    /// The sheet's heading before a transcription: "Transcribe Moby-Dick".
    static func sheetTitle(bookTitle: String) -> String {
        // Translators: Heading of Transcribe Audio sheet before starting. %@: audiobook title.
        InterfaceText.line("transcription.sheetTitle", "Transcribe \(bookTitle)")
    }

    /// The sheet's heading before a book that has a transcript is transcribed
    /// again: "Retranscribe Moby-Dick".
    static func retranscribeSheetTitle(bookTitle: String) -> String {
        // Translators: Heading of Transcribe Audio sheet when transcript exists. %@: audiobook title.
        InterfaceText.line("transcription.retranscribeSheetTitle", "Retranscribe \(bookTitle)")
    }

    /// The sheet's heading while it explains why it cannot transcribe, as
    /// on a system older than macOS 26, or for several books at once.
    static var unavailableTitle: String {
        // Translators: Transcribe Audio sheet heading when unavailable, and alert title.
        InterfaceText.line("transcription.transcribeAudio", "Transcribe Audio")
    }

    /// The sheet's heading while the book is being transcribed:
    /// "Transcribing Moby-Dick".
    static func progressTitle(bookTitle: String) -> String {
        // Translators: Heading of Transcribe Audio sheet while running. %@: audiobook title.
        InterfaceText.line("transcription.progressTitle", "Transcribing \(bookTitle)")
    }

    /// The book's audio length, as the sheet shows and speaks it: "Audio:
    /// 6 hours, 12 minutes, 4 seconds." or, before the book's length is
    /// known, "Audio: length not known yet."
    static func audioLength(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite, seconds > 0 else {
            // Translators: Transcribe Audio sheet line before duration is known.
            return InterfaceText.line("transcription.audioLength.known", "Audio: length not known yet.")
        }
        // Translators: Transcribe Audio sheet line. %@: duration in words, such as "6 hours, 12 minutes, 4 seconds".
        return InterfaceText.line("transcription.audioLength.duration", "Audio: \(TimeFormatting.spoken(seconds)).")
    }

    /// How long the transcription should take, as the sheet shows and speaks
    /// it: "Time to transcribe: about 6 minutes." (`TranscriptionEstimate`).
    static func estimateLine(forAudio seconds: TimeInterval?) -> String {
        guard let words = TranscriptionEstimate.words(forAudio: seconds) else {
            // Translators: Transcribe Audio sheet line before duration is known.
            return InterfaceText.line("transcription.estimateLine.known", "Time to transcribe: not known yet.")
        }
        // Translators: Transcribe Audio sheet line. %@: estimate, such as "about 6 minutes" or "less than a minute".
        return InterfaceText.line("transcription.estimateLine.transcribe", "Time to transcribe: \(words).")
    }

    /// What the sheet says while it checks the language's speech model.
    static var checking: String {
        // Translators: Transcribe Audio sheet status while checking speech model.
        InterfaceText.line("transcription.checking", "Checking the speech model…")
    }

    /// The language line: "Language: English (United States), installed."
    static func languageLine(name: String, status: String) -> String {
        // Translators: Transcribe Audio sheet line. %1$@: language, such as "English (United States)". %2$@: model status.
        InterfaceText.line("transcription.languageLine", "Language: \(name), \(status).")
    }

    /// How the language line words a model's status.
    static var modelInstalled: String {
        // Translators: Model status after language name in Transcribe Audio and Settings.
        InterfaceText.line("transcription.modelInstalled", "installed")
    }
    static var modelNeedsDownload: String {
        // Translators: Model status after language name in Transcribe Audio and Settings.
        InterfaceText.line("transcription.modelNeedsDownload", "needs download")
    }
    static var modelDownloading: String {
        // Translators: Model status after language name in Transcribe Audio sheet.
        InterfaceText.line("transcription.modelDownloading", "downloading")
    }
    static var modelUnsupported: String {
        // Translators: Status after unsupported language name in Transcribe Audio and Settings.
        InterfaceText.line("transcription.modelUnsupported", "not supported")
    }

    /// The name a language's model download goes by: the language without
    /// its region, as one model serves every region ("English").
    static func modelLanguageName(of identifier: String) -> String {
        let code = Locale(identifier: identifier).language.languageCode?.identifier ?? identifier
        return InterfaceLanguage.current.locale.localizedString(forLanguageCode: code) ?? identifier
    }

    /// The catalog listed 138,412,032 bytes for the model shared by all
    /// English regions (TRANSCRIPTION-RESEARCH-2026-10-03.md).
    private static var modelSize: String {
        // Translators: Approximate English model size in Download button. MB = megabytes.
        InterfaceText.line("transcription.modelSize", "about 140 MB")
    }

    /// Use the language code, never its translated name, to decide
    /// whether a size is known before the download starts.
    static func downloadTitle(for identifier: String) -> String {
        let languageName = modelLanguageName(of: identifier)
        if Locale(identifier: identifier).language.languageCode == .english {
            // Translators: Button in Transcribe Audio sheet. %1$@: language, such as "English". %2$@: size, such as "about 140 MB".
            return InterfaceText.line("transcription.downloadTitle", "Download the \(languageName) model, \(modelSize)")
        }
        // Translators: Button in Transcribe Audio and iPhone Settings when size unknown. %@: language, such as "French".
        return InterfaceText.line("transcription.downloadTitle.noSize", "Download the \(languageName) model")
    }

    /// What the download button does.
    static var downloadHint: String {
        // Translators: Hint of speech model Download button.
        InterfaceText.line("transcription.downloadHint", "Downloads the speech model from Apple, kept and shared by macOS. Nothing else is downloaded, and the book's audio never leaves this Mac.")
    }

    /// The download's progress, shown and spoken: "Downloading the English
    /// model: 40 percent." or, before its size is known, "Downloading the
    /// English model…".
    static func downloading(languageName: String, fraction: Double?) -> String {
        guard let fraction else {
            // Translators: Transcribe Audio sheet status while downloading (unknown progress). %@: language name.
            return InterfaceText.line("transcription.downloading.model", "Downloading the \(languageName) model…")
        }
        // Translators: Transcribe Audio sheet and announcement. %1$@: language name. %2$lld: percent (0 to 100).
        return InterfaceText.line("transcription.downloading.percent", "Downloading the \(languageName) model: \(number: percent(fraction)) percent.")
    }

    /// The button that stops a download, and what it does.
    static var cancelDownloadTitle: String {
        // Translators: Button/command stopping a speech model, book, or feed item download. Title case.
        InterfaceText.line("common.cancelDownload", "Cancel Download")
    }
    static var cancelDownloadHint: String {
        // Translators: VoiceOver hint of the Cancel Download button.
        InterfaceText.line("transcription.cancelDownloadHint", "Stops the download. Nothing is installed.")
    }

    /// What VoiceOver hears when a model has downloaded.
    static func downloaded(languageName: String) -> String {
        // Translators: Announced and shown in Transcribe Audio sheet. %@: language name.
        InterfaceText.line("transcription.downloaded", "The \(languageName) model is downloaded. The book can be transcribed now.")
    }

    /// What VoiceOver hears, and the sheet shows, when a download stopped.
    static func downloadCancelled(languageName: String) -> String {
        // Translators: Announced and shown in Transcribe Audio sheet. %@: language name.
        InterfaceText.line("transcription.downloadCancelled", "The \(languageName) model's download was cancelled.")
    }

    /// Why a download failed, shown and spoken.
    static func downloadFailed(languageName: String, reason: String) -> String {
        // Translators: Announced and shown in Transcribe Audio sheet. %1$@: language name. %2$@: system error sentence.
        InterfaceText.line("transcription.downloadFailed", "The \(languageName) model couldn't be downloaded: \(reason)")
    }

    /// The line naming the transcript a book has already, which
    /// transcribing again replaces: "Transcribed on October 4, 2026, in
    /// English (United States). Transcribing again replaces this
    /// transcript."
    static func alreadyTranscribed(on date: Date, languageName: String) -> String {
        SentenceWording.joined([transcribedOn(date, languageName: languageName), transcribingAgainReplaces])
    }

    /// The sentence saying when and in which language recognition made a
    /// transcript: "Transcribed on October 4, 2026, in English (United
    /// States)." The sheet's line and Book Settings' both begin with it.
    private static func transcribedOn(_ date: Date, languageName: String) -> String {
        // Translators: In Transcribe Audio and Book Settings. %1$@: date, such as "October 4, 2026". %2$@: language name.
        InterfaceText.line("transcription.transcribedOn", "Transcribed on \(day(date)), in \(languageName).")
    }

    /// The line naming a transcript the book has from outside TextMouth's
    /// recognizer (FMT23, FMT25), which transcribing again replaces: one
    /// sentence of where it came from and when, as in "Attached from
    /// “lecture.vtt” on October 30, 2026. Transcribing again replaces this
    /// transcript."
    static func outsideTranscript(_ source: TranscriptSource, on date: Date) -> String {
        SentenceWording.joined([cameFrom(source, on: day(date)), transcribingAgainReplaces])
    }

    /// What each line naming the book's transcript ends with.
    private static var transcribingAgainReplaces: String {
        // Translators: Last sentence in Transcribe Audio sheet about existing transcript.
        InterfaceText.line("transcription.transcribingAgainReplaces", "Transcribing again replaces this transcript.")
    }

    /// Where a transcript from outside came from, as one sentence ending with
    /// `day`, the day the book was given it: attached from a file, named
    /// when one file was read and otherwise by its format; found when the
    /// book was imported; the podcast's own; or a narrated EPUB's text. An
    /// origin a later TextMouth wrote, which this one cannot name, is said
    /// only to be attached.
    private static func cameFrom(_ source: TranscriptSource, on day: String) -> String {
        let fileName = source.fileName
        let formatName = source.knownFormat?.name
        // Every format the files were of, said together: "WebVTT and
        // SubRip", when this TextMouth knows them all.
        let formatNames = source.knownFormats.flatMap { formats in
            formats.isEmpty ? nil : CountWording.list(formats.map(\.name))
        }
        switch source.knownOrigin {
        case .attached:
            if let fileName {
                // Translators: Transcript origin: user-attached file. %1$@: file name. %2$@: date, such as "October 30, 2026".
                return InterfaceText.line("transcription.cameFrom.attached.fromNamedOn", "Attached from “\(fileName)” on \(day).")
            }
            if let formatName {
                // Translators: Transcript origin: user-attached file. %1$@: format, such as WebVTT or SubRip. %2$@: date.
                return InterfaceText.line("transcription.cameFrom.attached.fromKindFileOn", "Attached from a \(formatName) file on \(day).")
            }
            // Translators: Transcript origin: user-attached file (name and format unknown). %@: date, such as "October 30, 2026".
            return InterfaceText.line("transcription.cameFrom.attached.file", "Attached from a file on \(day).")
        case .imported:
            // One file by its name; several by their formats, when known.
            if let fileName {
                // Translators: Transcript origin: file beside audio at import. %1$@: file name. %2$@: date.
                return InterfaceText.line("transcription.cameFrom.imported.attachedImport", "Attached from “\(fileName)” at import, on \(day).")
            }
            if let formatNames {
                // Translators: Transcript origin: files at import. %1$@: formats, such as "WebVTT and SubRip". %2$@: date.
                return InterfaceText.line("transcription.cameFrom.imported.kindFiles", "Attached from \(formatNames) files at import, on \(day).")
            }
            // Translators: Transcript origin: files beside audio at import. %@: date.
            return InterfaceText.line("transcription.cameFrom.imported.attachedFiles", "Attached from files at import, on \(day).")
        case .podcast:
            // Translators: Transcript origin: podcast-published transcript. %@: date.
            return InterfaceText.line("transcription.cameFrom.podcast", "The podcast's own transcript, downloaded with the episode on \(day).")
        case .narration:
            // Translators: Transcript origin: EPUB text with publisher narration. %@: date, such as "October 30, 2026".
            return InterfaceText.line("transcription.cameFrom.narration", "The book's own text, imported with its narration on \(day).")
        case nil:
            // Translators: Transcript origin when unknown. %@: date.
            return InterfaceText.line("transcription.cameFrom.nil", "Attached on \(day).")
        }
    }

    /// The line warning that transcribing again replaces the user's own
    /// edits: "You edited this transcript on October 5, 2026. Transcribing
    /// again replaces your edits."
    static func editedTranscript(on date: Date) -> String {
        // Translators: Warning in Transcribe Audio sheet. %@: date, such as "October 5, 2026".
        InterfaceText.line("transcription.editedTranscript", "You edited this transcript on \(day(date)). Transcribing again replaces your edits.")
    }

    /// The line warning that transcribing again replaces the user's cleanup
    /// of the transcript: "You cleaned up this transcript on October 5,
    /// 2026. Transcribing again replaces the cleanup."
    static func cleanedUpTranscript(on date: Date) -> String {
        // Translators: Warning in Transcribe Audio sheet. %@: date, such as "October 5, 2026".
        InterfaceText.line("transcription.cleanedUpTranscript", "You cleaned up this transcript on \(day(date)). Transcribing again replaces the cleanup.")
    }

    /// The line for a book whose transcript, transcript.json, is only in
    /// iCloud, which this Mac did not read: it cannot be seen, or its edits
    /// and cleanup told of, so the sheet offers no Retranscribe until the
    /// book is downloaded. In the words of `textInCloud`, which says the same
    /// of the transcript's text.
    static var transcriptInCloud: String {
        // Translators: Transcribe Audio sheet line when transcript is only in iCloud.
        InterfaceText.line("transcription.transcriptInCloud", "The transcript is only in iCloud, so TextMouth leaves it. Download the book, then try again.")
    }

    /// The line for a book whose text, content.md, is only in iCloud: a
    /// transcription is saved over that text, which TextMouth never does
    /// while the file is not on this Mac, so the sheet offers no Retranscribe
    /// until the book is downloaded, rather than refuse the finished
    /// transcript after the audio was transcribed. Also what a refused
    /// install says (`TranscriptTextError.textOnlyInCloud`).
    static var textInCloud: String {
        // Translators: Transcribe Audio sheet line and error when book text is only in iCloud.
        InterfaceText.line("transcription.textInCloud", "The book's text is only in iCloud, so TextMouth leaves it. Download the book, then try again.")
    }

    /// The line for a transcript written in a layout this TextMouth does
    /// not read.
    static var transcriptFromLaterVersion: String {
        SentenceWording.joined([
            laterVersionSentence,
            // Translators: Last sentence in Transcribe Audio sheet for newer-version transcript.
            InterfaceText.line("transcription.transcriptFromLaterVersion", "Transcribing again replaces it.")
        ])
    }

    /// The sentence saying a book's transcript is a later TextMouth's, which
    /// the sheet's line and Book Settings' both begin with.
    private static var laterVersionSentence: String {
        // Translators: In Transcribe Audio sheet and Book Settings: unreadable newer-version transcript.
        InterfaceText.line("transcription.laterVersionSentence", "This book has a transcript made by a later version of TextMouth.")
    }

    /// The line saying another book is being transcribed, which keeps
    /// Transcribe unavailable until it finishes.
    static func busy(bookTitle: String) -> String {
        TranscriptionError.busy(bookTitle).errorDescription ?? bookTitle
    }

    /// The sheet's buttons.
    static var transcribeTitle: String {
        // Translators: Button in Transcribe Audio sheet and post-import offer.
        InterfaceText.line("transcription.transcribe", "Transcribe")
    }
    /// The button of a book that has a transcript already: "Retranscribe".
    static var transcribeAgainTitle: String {
        // Translators: Button in Transcribe Audio sheet when transcript exists.
        InterfaceText.line("transcription.transcribeAgainTitle", "Retranscribe")
    }

    /// What Transcribe does.
    static var transcribeHint: String {
        // Translators: VoiceOver hint of the Transcribe button.
        InterfaceText.line("transcription.transcribeHint", "Transcribes the book's audio on this Mac, so VoiceOver and braille can read the narration as text.")
    }
    /// What Retranscribe does.
    static var transcribeAgainHint: String {
        // Translators: VoiceOver hint of the Retranscribe button.
        InterfaceText.line("transcription.transcribeAgainHint", "Transcribes the book's audio again, replacing its transcript.")
    }
    /// What Cancel does before a transcription.
    static var cancelHint: String {
        // Translators: Hint of Cancel in Transcribe Audio sheet before starting.
        InterfaceText.line("transcription.cancelHint", "Closes this without transcribing.")
    }

    /// What VoiceOver hears as the sheet appears, after its focus lands:
    /// its lines in one go, the heading first.
    static func sheetAnnouncement(lines: [String]) -> String {
        SentenceWording.joined(lines)
    }

    // MARK: Progress

    /// Which file is being transcribed: "File 3 of 12", or, once every file
    /// is done, "All 12 files".
    static func fileLine(_ progress: TranscriptionProgress) -> String {
        guard progress.fileIndex < progress.fileCount else {
            // Translators: Transcribe Audio sheet line when all files finish. %lld: file count.
            return InterfaceText.line("transcription.fileLine.files", "All \(number: progress.fileCount) files")
        }
        // Translators: Transcribe Audio sheet line. %1$lld: current file from 1. %2$lld: total files.
        return InterfaceText.line("transcription.fileLine.numberOfTotal", "File \(number: progress.fileIndex + 1) of \(number: progress.fileCount)")
    }

    /// The same as `fileLine`, written to follow a comma in the progress
    /// bar's value: "file 3 of 12", or "all 12 files".
    private static func fileLineAfterComma(_ progress: TranscriptionProgress) -> String {
        guard progress.fileIndex < progress.fileCount else {
            // Translators: End of progress bar spoken value after "100 percent, ". %lld: file count.
            return InterfaceText.line("transcription.fileLineAfterComma.files", "all \(number: progress.fileCount) files")
        }
        // Translators: End of progress bar spoken value after "40 percent, ". %1$lld: current file from 1. %2$lld: total files.
        return InterfaceText.line("transcription.fileLineAfterComma.numberOfTotal", "file \(number: progress.fileIndex + 1) of \(number: progress.fileCount)")
    }

    /// How much of the audio is done: "40 minutes of 6 hours, 12 minutes
    /// transcribed".
    static func secondsLine(_ progress: TranscriptionProgress) -> String {
        // Translators: Transcribe Audio progress line. %1$@: done, such as "40 minutes". %2$@: total, such as "6 hours, 12 minutes".
        InterfaceText.line("transcription.secondsLine", "\(TimeFormatting.spoken(progress.secondsDone)) of \(TimeFormatting.spoken(progress.secondsTotal)) transcribed")
    }

    /// How long the transcription has run: "Elapsed: 12 seconds".
    static func elapsedLine(_ seconds: TimeInterval) -> String {
        // Translators: Transcribe Audio sheet line. %@: elapsed time in words, such as "12 seconds".
        InterfaceText.line("transcription.elapsedLine", "Elapsed: \(TimeFormatting.spoken(seconds))")
    }

    /// What the sheet says before the first file has begun, while the
    /// system loads its speech model.
    static var starting: String {
        // Translators: Transcribe Audio sheet status while speech model loads.
        InterfaceText.line("transcription.starting", "Starting…")
    }

    /// The progress bar's label.
    static var progressLabel: String {
        // Translators: VoiceOver label of progress bar in Transcribe Audio sheet.
        InterfaceText.line("transcription.progressLabel", "Transcription progress")
    }

    /// The progress bar's value, which VoiceOver reads: "40 percent, file 3
    /// of 12", or "Starting" before the first file has begun.
    static func progressValue(_ progress: TranscriptionProgress?) -> String {
        guard let progress else {
            // Translators: Download progress prefix before sync reports progress; VoiceOver transcription progress start.
            return InterfaceText.line("common.starting", "Starting")
        }
        // Translators: VoiceOver value of progress bar. %1$lld: percent (0 to 100). %2$@: file status, such as "file 3 of 12".
        return InterfaceText.line("transcription.progressValue", "\(number: progress.percentDone) percent, \(fileLineAfterComma(progress))")
    }

    /// What the sheet's Cancel does while the book is transcribed.
    static var stopHint: String {
        // Translators: Hint of Cancel in Transcribe Audio sheet while running.
        InterfaceText.line("transcription.stopHint", "Stops transcribing. The book stays as it was.")
    }

    // MARK: What VoiceOver Hears

    /// A transcription began: "Transcribing Moby-Dick, about 1 minute.", or,
    /// before the audio's length is known, "Transcribing Moby-Dick."
    static func started(bookTitle: String, audioSeconds: TimeInterval?) -> String {
        guard let estimate = TranscriptionEstimate.words(forAudio: audioSeconds) else {
            // Translators: Announced at start when length unknown. %@: audiobook title.
            return InterfaceText.line("transcription.started.untimed", "Transcribing \(bookTitle).")
        }
        // Translators: Announced at start. %1$@: audiobook title. %2$@: estimate, such as "about 1 minute".
        return InterfaceText.line("transcription.started.withEstimate", "Transcribing \(bookTitle), \(estimate).")
    }

    /// The quarters a transcription is announced at, in percent.
    static let milestones = [25, 50, 75]

    /// A transcription passed a quarter: "Moby-Dick: 25 percent
    /// transcribed."
    static func milestone(bookTitle: String, percent: Int) -> String {
        // Translators: Announced at quarters. %1$@: audiobook title. %2$lld: percent (25, 50, or 75).
        InterfaceText.line("transcription.milestone", "\(bookTitle): \(number: percent) percent transcribed.")
    }

    /// A transcription ended with the transcript saved: "Transcribed
    /// Moby-Dick: 7,077 words in 51 seconds." The count is written with the
    /// user's grouping, as in "7,077".
    static func finished(bookTitle: String, wordCount: Int, seconds: TimeInterval) -> String {
        // Translators: Announced when done. %1$@: audiobook title. %2$@: words, such as "7,077 words". %3$@: duration, such as "51 seconds".
        InterfaceText.line("transcription.finished", "Transcribed \(bookTitle): \(words(wordCount)) in \(TimeFormatting.spoken(seconds)).")
    }

    /// Why a transcription stopped, as `TranscriptionError` words it, or as
    /// the error itself says when it is another.
    static func failed(_ error: Error) -> String {
        if let transcription = error as? TranscriptionError {
            // Translators: Announced when transcription stops with no system reason.
            return transcription.errorDescription ?? InterfaceText.line("transcription.failed.stopped", "Transcription stopped.")
        }
        // Translators: Announced when transcription fails. %@: system error sentence.
        return InterfaceText.line("transcription.failed.withReason", "Transcription stopped: \(error.localizedDescription)")
    }

    // MARK: Settings

    /// The group's heading in Playback settings.
    static var settingsSection: String {
        // Translators: Group heading in Playback settings.
        InterfaceText.line("transcription.settingsSection", "Transcription")
    }
    /// The language pop-up's label.
    static var languageLabel: String {
        // Translators: Pop-up label in Playback settings.
        InterfaceText.line("transcription.languageLabel", "Transcription language")
    }
    /// What the pop-up chooses.
    static var languagePickerHint: String {
        // Translators: Hint of transcription language pop-up. Match "needs download" status and Transcribe Audio command.
        InterfaceText.line("transcription.languagePickerHint", "Sets the transcription language. A language marked needs download downloads only from the Transcribe Audio sheet.")
    }
    /// One language in the pop-up: "English (United States), installed".
    static func languageChoice(name: String, status: String?) -> String {
        guard let status else { return name }
        // Translators: Joins name and note (braille table, model status, guessed code). %1$@: name. %2$@: note or lowercase contraction.
        return InterfaceText.line("common.nameAndNote", "\(name), \(status)")
    }
    /// The checkbox that offers a transcription after each audiobook import.
    static var offerTitle: String {
        // Translators: Checkbox in Playback settings.
        InterfaceText.line("transcription.offerTitle", "Offer to transcribe after importing an audiobook")
    }
    /// What the checkbox does.
    static var offerHint: String {
        // Translators: Hint of post-import offer checkbox. Transcribe Audio is a command name.
        InterfaceText.line("transcription.offerHint", "Asks after each audiobook import whether to transcribe it. Off, audiobooks are transcribed only with Transcribe Audio.")
    }
    /// Where the language is chosen, said under the sheet's language line.
    static var languageHint: String {
        // Translators: Under language in Transcribe Audio. Match Settings, Playback, and Transcription names.
        InterfaceText.line("transcription.languageHint", "Choose the language in Settings, Playback, Transcription.")
    }

    // MARK: The Offer After an Import

    /// The offer's title, as the import question sheet shows it.
    static var offerQuestionTitle: String {
        // Translators: Title of post-import transcription offer.
        InterfaceText.line("transcription.offerQuestionTitle", "Transcribe the Audiobook?")
    }

    /// What the offer asks: "“Moby-Dick” was imported, with 6 hours, 12
    /// minutes of audio. Transcribing it takes about 6 minutes. Transcribe
    /// it now?"
    static func offerMessage(bookTitle: String, audioSeconds: TimeInterval?) -> String {
        var sentences: [String] = []
        if let audioSeconds, audioSeconds.isFinite, audioSeconds > 0 {
            // Translators: First sentence, post-import offer. %1$@: audiobook title. %2$@: length, such as "6 hours, 12 minutes".
            sentences.append(InterfaceText.line("transcription.offerMessage.audio", "“\(bookTitle)” was imported, with \(TimeFormatting.spoken(audioSeconds)) of audio."))
        } else {
            // Translators: First sentence, post-import offer when length unknown. %@: audiobook title.
            sentences.append(InterfaceText.line("transcription.offerMessage.imported", "“\(bookTitle)” was imported."))
        }
        if let estimate = TranscriptionEstimate.words(forAudio: audioSeconds) {
            // Translators: Second sentence, post-import offer. %@: estimate, such as "about 6 minutes" or "less than a minute".
            sentences.append(InterfaceText.line("transcription.offerMessage.transcribing", "Transcribing it takes \(estimate)."))
        }
        // Translators: Last sentence, post-import transcription offer.
        sentences.append(InterfaceText.line("transcription.offerMessage.transcribe", "Transcribe it now?"))
        return SentenceWording.joined(sentences)
    }

    /// The offer's buttons and what they do.
    static var offerTranscribeTitle: String {
        // Translators: Button in Transcribe Audio sheet and post-import offer.
        InterfaceText.line("transcription.transcribe", "Transcribe")
    }
    static var offerTranscribeHint: String {
        // Translators: Hint of Transcribe in post-import offer. Match Transcribe Audio command and Transcribe button.
        InterfaceText.line("transcription.offerTranscribeHint", "Opens Transcribe Audio, which starts at once if the language's model is on this Mac; otherwise, download it there, then choose Transcribe.")
    }
    static var offerNotNowTitle: String {
        // Translators: Button in post-import transcription offer: skip for now.
        InterfaceText.line("transcription.offerNotNowTitle", "Not Now")
    }
    static var offerNotNowHint: String {
        // Translators: Hint of Not Now in post-import offer. Transcribe Audio is a command name.
        InterfaceText.line("transcription.offerNotNowHint", "Leaves the audiobook untranscribed; Transcribe Audio does it later.")
    }

    // MARK: Delete Transcript

    /// The confirmation's title: "Delete the Transcript of Moby-Dick?"
    static func deleteConfirmationTitle(bookTitle: String) -> String {
        // Translators: Confirmation title, Delete Transcript. %@: audiobook title.
        InterfaceText.line("transcription.deleteConfirmationTitle", "Delete the Transcript of \(bookTitle)?")
    }

    /// What the confirmation explains, saying when the user's own edits go
    /// too.
    static func deleteConfirmationMessage(isEdited: Bool) -> String {
        var sentences = [
            // Translators: First sentence, Delete Transcript confirmation.
            InterfaceText.line("transcription.deleteConfirmationMessage.text", "The transcript and the text made from it are deleted."),
            whatStays,
            // Translators: Last sentence, Delete Transcript confirmation, after what stays.
            InterfaceText.line("transcription.deleteConfirmation.transcribed", "The book can be transcribed again.")
        ]
        if isEdited {
            // Translators: Last sentence, Delete Transcript confirmation, when edited.
            sentences.append(InterfaceText.line("transcription.deleteConfirmationMessage.edits", "Your edits to the transcript are deleted too."))
        }
        return SentenceWording.joined(sentences)
    }

    /// What a confirmation before a transcript is deleted or replaced promises stays:
    /// "The audiobook's audio, your place, and your bookmarks stay as they
    /// are."
    private static var whatStays: String {
        // Translators: In Delete or Replace Transcript confirmation: what stays.
        InterfaceText.line("transcription.whatStays", "The audiobook's audio, your place, and your bookmarks stay as they are.")
    }

    /// The confirmation's deleting button.
    static var deleteButtonTitle: String {
        // Translators: Confirm button for deleting transcript; also alert title when it did nothing.
        InterfaceText.line("transcription.deleteTranscript", "Delete Transcript")
    }

    /// The title of the alert saying why Delete Transcript did nothing.
    static var deleteNoticeTitle: String {
        // Translators: Confirm button for deleting transcript; also alert title when it did nothing.
        InterfaceText.line("transcription.deleteTranscript", "Delete Transcript")
    }

    /// What VoiceOver hears once the transcript is deleted.
    static func deleted(bookTitle: String) -> String {
        // Translators: Announced after deleting transcript. %@: audiobook title.
        InterfaceText.line("transcription.deleted", "Deleted the transcript of \(bookTitle).")
    }

    /// Why the transcript could not be deleted.
    static func deleteFailed(bookTitle: String, reason: String) -> String {
        // Translators: Alert and announcement on delete failure. %1$@: audiobook title. %2$@: reason sentence.
        InterfaceText.line("transcription.deleteFailed", "Couldn't delete the transcript of \(bookTitle): \(reason)")
    }

    /// Why Delete Transcript waits while the same book is transcribed:
    /// "Moby-Dick is being transcribed. Cancel the transcription first, or
    /// delete the transcript once it finishes."
    static func deleteWhileTranscribing(bookTitle: String) -> String {
        // Translators: Alert when Delete Transcript is chosen during transcription. %@: audiobook title.
        InterfaceText.line("transcription.deleteWhileTranscribing", "\(bookTitle) is being transcribed. Cancel it, or delete the transcript once it finishes.")
    }

    // MARK: Attach Transcript

    /// The command that gives an audiobook a transcript from a transcript
    /// file instead of transcribing it, in the reader's Book menu (FMT23).
    static var attachCommandTitle: String {
        // Translators: Menu item: attach subtitle or transcript file. Ellipsis: opens file panel.
        InterfaceText.line("transcription.attachCommandTitle", "Attach Transcript…")
    }

    /// What the Open panel asks for: "Choose a transcript of Moby-Dick, timed
    /// from the start of its audio.", then the files it takes
    /// (`attachedFormats`). A book of several tracks takes one file for the
    /// whole book, its times running on across the tracks.
    static func attachPanelMessage(bookTitle: String) -> String {
        // Translators: First sentence of Attach Transcript file panel; next names formats. %@: audiobook title.
        let request = InterfaceText.line("transcription.attachPanelMessage", "Choose a transcript of \(bookTitle), timed from the start of its audio.")
        return SentenceWording.joined([request, attachedFormats])
    }

    /// The Open panel's button, which attaches the file chosen.
    static var attachPanelPrompt: String {
        // Translators: Confirm button of Attach Transcript file panel.
        InterfaceText.line("transcription.attachPanelPrompt", "Attach")
    }

    /// The title of the alert saying why Attach Transcript did nothing, or
    /// why the file chosen was not attached.
    static var attachNoticeTitle: String {
        // Translators: Alert title for Attach Transcript error or notice.
        InterfaceText.line("transcription.attachNoticeTitle", "Attach Transcript")
    }

    /// The title of the notice saying why Transcribe Audio did nothing.
    static var transcribeNoticeTitle: String {
        // Translators: Transcribe Audio sheet heading when unavailable, and alert title.
        InterfaceText.line("transcription.transcribeAudio", "Transcribe Audio")
    }

    /// Why Transcribe Audio waits while a transcript is being attached to
    /// the same book (follow-up 7): "A transcript is being attached to
    /// Moby-Dick. Transcribe it once that finishes."
    static func transcribeWhileAttaching(bookTitle: String) -> String {
        // Translators: Alert when Transcribe Audio is chosen while attaching. %@: audiobook title.
        InterfaceText.line("transcription.transcribeWhileAttaching", "A transcript is being attached to \(bookTitle). Transcribe it once that finishes.")
    }

    /// Why Attach Transcript waits while the same book is transcribed:
    /// "Moby-Dick is being transcribed. Cancel the transcription first, or
    /// attach the transcript once it finishes."
    static func attachWhileTranscribing(bookTitle: String) -> String {
        // Translators: Alert when Attach Transcript is chosen during transcription. %@: audiobook title.
        InterfaceText.line("transcription.attachWhileTranscribing", "\(bookTitle) is being transcribed. Cancel it, or attach the transcript once it finishes.")
    }

    /// The files Attach Transcript takes, for its Open panel and as the
    /// reason another file was not attached: "TextMouth attaches WebVTT
    /// (.vtt), SubRip (.srt), TTML (.ttml), and LRC (.lrc) files."
    static var attachedFormats: String {
        let formats = TimedTextFormat.cueFileFormats.map { format in
            let fileExtension = "." + format.fileExtension
            // Translators: Format "%@ (%@)": feed error, transcript type, text-recognition pages, or log path. %1$@: item/name. %2$@: reason, extension, or literal path.
            return InterfaceText.line("common.valueInParentheses", "\(format.name) (\(fileExtension))")
        }
        // Translators: Attach Transcript file panel and error. %@: format list, such as "WebVTT (.vtt), SubRip (.srt), and LRC (.lrc)".
        return InterfaceText.line("transcription.attachUnknownFormat", "TextMouth attaches \(CountWording.list(formats)) files.")
    }

    /// Why an item that is not a plain file (a named pipe, say) was not attached.
    static var attachNotAFile: String {
        // Translators: Attach Transcript alert for non-file item, such as folder or pipe.
        InterfaceText.line("transcription.attachNotAFile", "That item isn't a plain file TextMouth can read.")
    }

    /// Why the file chosen was not attached, `reason` saying it in a
    /// sentence of its own: "“lecture.vtt” wasn't attached to Moby-Dick:
    /// The file isn't a WebVTT transcript TextMouth can read."
    static func attachFailed(fileName: String, bookTitle: String, reason: String) -> String {
        // Translators: Alert and announcement when attach fails. %1$@: file name. %2$@: audiobook title. %3$@: reason sentence.
        InterfaceText.line("transcription.attachFailed", "“\(fileName)” wasn't attached to \(bookTitle): \(reason)")
    }

    /// The title of the confirmation before a transcript from a file
    /// replaces the book's own: "Replace the Transcript of Moby-Dick?"
    static func replaceConfirmationTitle(bookTitle: String) -> String {
        // Translators: Confirmation title, Replace Transcript. %@: audiobook title.
        InterfaceText.line("transcription.replaceConfirmationTitle", "Replace the Transcript of \(bookTitle)?")
    }

    /// What the confirmation explains: the transcript from the file named
    /// `fileName` replaces the book's and its text, while the audio, the
    /// place, and the bookmarks stay; then whether the user's own edits of
    /// the transcript go too, and whether its cleanup does.
    static func replaceConfirmationMessage(fileName: String, isEdited: Bool, isCleanedUp: Bool) -> String {
        var sentences = [
            // Translators: First sentence, Replace Transcript confirmation. %@: file name.
            InterfaceText.line("transcription.replaceConfirmation.replaces", "The transcript from “\(fileName)” replaces the book's transcript and the text made from it."),
            whatStays
        ]
        if isEdited {
            // Translators: In Replace Transcript confirmation when edited.
            sentences.append(InterfaceText.line("transcription.replaceConfirmationMessage.edits", "Your edits to the transcript are replaced too."))
        }
        if isCleanedUp {
            // Translators: In Replace Transcript confirmation when cleaned up.
            sentences.append(InterfaceText.line("transcription.replaceConfirmationMessage.cleanup", "Its cleanup is replaced too."))
        }
        return SentenceWording.joined(sentences)
    }

    /// The confirmation's replacing button.
    static var replaceButtonTitle: String {
        // Translators: Confirm button: replace transcript from file.
        InterfaceText.line("transcription.replaceButtonTitle", "Replace Transcript")
    }

    /// What VoiceOver hears as the file's transcript begins to be saved,
    /// the book's audio measured and fingerprinted, which takes seconds for
    /// a long book: "Attaching “lecture.vtt” to Moby-Dick.", in the words a
    /// transcription's start is said in ("Transcribing Moby-Dick.").
    static func attaching(fileName: String, bookTitle: String) -> String {
        // Translators: Announced when attaching starts. %1$@: file name. %2$@: audiobook title.
        InterfaceText.line("transcription.attaching", "Attaching “\(fileName)” to \(bookTitle).")
    }

    /// What VoiceOver hears once the file is attached: "Attached
    /// “lecture.vtt” to Moby-Dick: 7,077 words.", the count written with the
    /// user's grouping, as a finished transcription says it; then, when
    /// `skipped` of the file's timed passages could not be read, how many
    /// were left out: " 1 timed passage couldn't be read and was left out.";
    /// then, when `cut` of the passages were longer than TextMouth keeps and
    /// were cut short (`TimedTextLimits.maximumCueCharacters`), how many:
    /// " 1 timed passage was too long and was cut short."
    static func attached(fileName: String, bookTitle: String, wordCount: Int, skipped: Int, cut: Int = 0) -> String {
        let sentences = [
            // Translators: Announced after attaching transcript. %1$@: file name. %2$@: audiobook title. %3$@: words, such as "7,077 words".
            InterfaceText.line("transcription.attached.toAudiobook", "Attached “\(fileName)” to \(bookTitle): \(words(wordCount)).")
        ]
        return SentenceWording.joined(sentences + omittedPassages(skipped: skipped, cut: cut))
    }

    /// The same counts apply to a transcript chosen by hand and one found
    /// beside the recording when a book is imported.
    static func omittedPassages(skipped: Int, cut: Int) -> [String] {
        var sentences: [String] = []
        if skipped > 0 {
            // Translators: Added to attach announcement when passages were unreadable. %lld: count.
            sentences.append(InterfaceText.line("transcription.attached.unreadable", "\(number: skipped) timed passages were unreadable and left out."))
        }
        if cut > 0 {
            // Translators: Added to attach announcement when passages were truncated. %lld: count.
            sentences.append(InterfaceText.line("transcription.attached.short", "\(number: cut) timed passages were too long and cut short."))
        }
        return sentences
    }

    // MARK: Book Settings

    /// The label of the read-only detail in Book Settings that says where
    /// a book's transcript came from.
    static var bookInfoLabel: String {
        // Translators: Book Settings transcript-source row label; Export dialog checkbox.
        InterfaceText.line("common.transcript", "Transcript")
    }

    /// What Book Settings' detail says of a book's transcript, from what
    /// a read of it found: nil when the book has none the sheet could name
    /// (none, or one set aside as unusable, as the Transcribe Audio sheet
    /// counts them), and otherwise one line, with no word about
    /// transcribing again, which Book Settings does not offer.
    static func bookInfoLine(for lookup: TranscriptStore.Lookup) -> String? {
        switch lookup {
        case .missing, .unusable:
            return nil
        case .inCloud:
            return transcriptDetailsInCloud
        case .unsupportedVersion:
            return laterVersionSentence
        case .found(let transcript):
            return bookInfoLine(of: transcript)
        }
    }

    /// The line for a transcript that was read: where it came from and when
    /// (from outside, as the sheet words it, or from recognition, with its
    /// language), then, when the listener changed it, when they edited it
    /// and when they cleaned it up.
    static func bookInfoLine(of transcript: Transcript) -> String {
        var sentences: [String]
        if let source = transcript.source {
            // A transcript from outside names no language worth saying; as
            // in the sheet, where it came from is said instead.
            sentences = [cameFrom(source, on: day(transcript.createdAt))]
        } else {
            let language = TranscriptionLanguage.name(of: transcript.locale)
            sentences = [transcribedOn(transcript.createdAt, languageName: language)]
        }
        if let edited = transcript.editedAt {
            // Translators: Book Settings Transcript detail. %@: date, such as "October 5, 2026".
            sentences.append(InterfaceText.line("transcription.bookInfoLine.edited", "You edited it on \(day(edited))."))
        }
        if let cleaned = transcript.cleanedUp?.cleanedAt {
            // Translators: Book Settings Transcript detail. %@: date, such as "October 5, 2026".
            sentences.append(InterfaceText.line("transcription.bookInfoLine.cleaned", "You cleaned it up on \(day(cleaned))."))
        }
        return SentenceWording.joined(sentences)
    }

    /// The line for a book whose transcript is only in the cloud, which Book
    /// Settings does not download, so none of its details can be told
    /// yet: "in the cloud", as the app says it of every cloud drive, not
    /// iCloud alone.
    private static var transcriptDetailsInCloud: String {
        // Translators: Book Settings Transcript detail when transcript is only in cloud.
        InterfaceText.line("transcription.transcriptDetailsInCloud", "The transcript is only in the cloud. Its details appear once the book is downloaded.")
    }

    // MARK: The Library Row

    /// The note after a transcribed book's title, shown and spoken.
    static var transcribedNote: String {
        // Translators: Library note after title: audiobook has a transcript.
        InterfaceText.line("transcription.transcribedNote", "Transcribed")
    }
    /// The note while the book is being transcribed.
    static var transcribingNote: String {
        // Translators: Library note after title: audiobook is being transcribed.
        InterfaceText.line("transcription.transcribingNote", "Transcribing")
    }

    // MARK: Helpers

    /// `fraction`, from 0 to 1, as a whole percent rounded down, so 100
    /// means done.
    static func percent(_ fraction: Double) -> Int {
        Int((min(1, max(0, fraction)) * 100).rounded(.down))
    }

    /// `date` as a day in the user's own words: "October 4, 2026".
    static func day(_ date: Date) -> String {
        date.interfaceFormatted(date: .long, time: .omitted)
    }

    /// `count` words, the count written with the user's grouping: "1 word",
    /// "7,077 words".
    private static func words(_ count: Int) -> String {
        // Translators: Word count in announcements. %lld: count with digit grouping.
        InterfaceText.line("transcription.words", "\(number: count) words")
    }
}

// MARK: - The Estimate

/// How long transcribing a book's audio should take (FR05), from the speed
/// measured on this kind of Mac: about 65 seconds of audio a second, after
/// a few seconds while the system loads its model
/// (TRANSCRIPTION-RESEARCH-2026-10-03.md).
enum TranscriptionEstimate {
    /// Seconds of audio transcribed each second, as measured.
    static let audioSecondsPerSecond: TimeInterval = 65
    /// Seconds the system takes to load its model before the first result.
    static let startupSeconds: TimeInterval = 5

    /// Seconds a transcription of `audioSeconds` of audio should take; nil
    /// when the length is not known.
    static func seconds(forAudio audioSeconds: TimeInterval?) -> TimeInterval? {
        guard let audioSeconds, audioSeconds.isFinite, audioSeconds > 0 else { return nil }
        return startupSeconds + audioSeconds / audioSecondsPerSecond
    }

    /// The estimate in words: "less than a minute" under 45 seconds, and
    /// otherwise "about" the nearest whole minutes, as in "about 1 minute"
    /// or "about 1 hour, 5 minutes"; nil when the length is not known.
    static func words(forAudio audioSeconds: TimeInterval?) -> String? {
        guard let seconds = seconds(forAudio: audioSeconds) else { return nil }
        guard seconds >= 45 else {
            // Translators: Estimate after "Time to transcribe:" or mid-sentence, under 45 seconds.
            return InterfaceText.line("transcriptionEstimate.words", "less than a minute")
        }
        let minutes = max(1, (seconds / 60).rounded())
        // Translators: Time estimate or approximate Export text size. %@: duration like "6 minutes" or size like "12 KB".
        return InterfaceText.line("common.aboutValue", "about \(TimeFormatting.spoken(minutes * 60))")
    }
}
