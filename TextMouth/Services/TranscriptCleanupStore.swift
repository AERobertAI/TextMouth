import Foundation
import TextMouthBase
import TextMouthParsers

/// Why a transcript cleanup, or its undo, was not made (FR05), in words a
/// listener understands, the same on screen, in VoiceOver, and in braille.
enum TranscriptCleanupError: LocalizedError, Equatable {
    /// The book's transcript can't be read now: it is gone, only in the
    /// cloud, unusable, or of a layout this TextMouth does not read.
    case transcriptUnavailable
    /// transcript.json changed since the sheet showed it, as when another
    /// device transcribed the book again, or the user edited it meanwhile.
    case transcriptChanged
    /// The rules change nothing in the transcript.
    case nothingToChange
    /// There is no cleanup to undo: the transcript is not cleaned up, or the
    /// transcript from before it is gone.
    case nothingToUndo
    /// The transcript from before the cleanup is only in the cloud.
    case previousInCloud
    /// The transcript from before the cleanup can't be used, for the reason
    /// given, which names a field and never quotes the transcript.
    case previousUnusable(String)
    /// A file of the book's audio is not the one transcribed any more, for
    /// the reason given, so its transcript no longer fits it.
    case audioChanged(String)
    /// The book is being transcribed again now.
    case busyTranscribing
    /// The data directory can't be used now, or the app lacks its own rules.
    case libraryUnavailable

    var errorDescription: String? {
        switch self {
        case .transcriptUnavailable:
            // Translators: Error when Clean Up Transcript can't read transcript.
            return InterfaceText.line("transcriptCleanupError.transcriptUnavailable", "The transcript can't be read. If the book is only in the cloud, download it and try again.")
        case .transcriptChanged:
            // Translators: Error when transcript changed while sheet was open. Clean Up Transcript is the command name.
            return InterfaceText.line("transcriptCleanupError.transcriptChanged", "The transcript changed since this was shown. Reopen Clean Up Transcript to see the changes.")
        case .nothingToChange:
            // Translators: Summary line and Apply error in Clean Up Transcript when rules change nothing.
            return InterfaceText.line("common.noRuleChangesThisTranscript", "No rule changes this transcript.")
        case .nothingToUndo:
            // Translators: Error on Undo Cleanup when pre-cleanup transcript is gone.
            return InterfaceText.line("transcriptCleanupError.nothingToUndo", "No cleanup to undo: the earlier transcript is gone.")
        case .previousInCloud:
            // Translators: Error on Undo Cleanup when pre-cleanup transcript is cloud-only.
            return InterfaceText.line("transcriptCleanupError.previousInCloud", "The pre-cleanup transcript is only in the cloud. Download the book and try again.")
        case .previousUnusable(let reason):
            // Translators: Error on Undo Cleanup when pre-cleanup transcript is damaged. %@: English technical reason.
            return InterfaceText.line("transcriptCleanupError.previousUnusable", "The transcript from before the cleanup can't be used: \(reason).")
        case .audioChanged(let reason):
            // Translators: Error when audio changed since transcription. %@: short English reason.
            return InterfaceText.line("transcriptCleanupError.audioChanged", "The book's audio changed since it was transcribed (\(reason)), so the transcript no longer fits. Transcribe again.")
        case .busyTranscribing:
            // Translators: Error when cleanup runs during transcription.
            return InterfaceText.line("transcriptCleanupError.busyTranscribing", "The book is being transcribed again. Clean up its transcript once that finishes.")
        case .libraryUnavailable:
            // Translators: Error when Edit Rules runs while library is unavailable.
            return InterfaceText.line("transcriptCleanupError.libraryUnavailable", "The library isn't available, so the rules can't be opened now.")
        }
    }
}

/// What a cleanup saved (`TranscriptStore.cleanUp`).
struct TranscriptCleanupResult: Sendable {
    /// The cleaned transcript, installed as the book's text.
    let installation: TranscriptInstallation
    /// How many corrections it made.
    let corrections: Int
    /// How many sentences it changed.
    let changedSentences: Int
}

extension TranscriptStore {
    /// Cleans up `book`'s transcript with `rules`, from `source` (FR05,
    /// experimental), when transcript.json still holds `expected`, the
    /// transcript the user saw the changes for.
    ///
    /// transcript.json as it was is kept beside it first, as
    /// transcript.json.before-cleanup, replacing a copy an earlier cleanup
    /// kept, so Undo Cleanup can put it back (`undoCleanup(of:expecting:)`). The
    /// cleaned transcript records the cleanup (`TranscriptCleanupNote`), and
    /// is installed as a transcription installs one
    /// (`install(_:for:hasher:)`): transcript.json, content.md written from
    /// it, with any text there that TextMouth did not write kept beside it,
    /// and the transcript's layer of the book's audio index, saved through
    /// the book's record. A cleanup that fails leaves transcript.json and its
    /// text as they were, since an install that fails puts back what it
    /// wrote, and so the copy beside it too. Positions and bookmarks stay as
    /// they are: they count time, which a cleanup does not change.
    ///
    /// Runs as storage work, which a data-directory move waits for, and
    /// blocks while it reads and writes; call it off the main thread.
    /// - Throws: `TranscriptionError.notAnAudiobook`; `TranscriptCleanupError`
    ///   when the transcript, or the copy an earlier cleanup kept, can't be
    ///   read, the transcript changed, or would not change, or the book's
    ///   audio changed since it was transcribed;
    ///   and what installing it throws.
    @discardableResult
    static func cleanUp(
        _ book: Book,
        expecting expected: Transcript,
        with rules: TranscriptCleanupRuleSet,
        from source: TranscriptCleanupRuleSource,
        now: Date = Date(),
        hasher: FingerprintHasher = .md5
    ) throws -> TranscriptCleanupResult {
        guard book.format.isAudio else { throw TranscriptionError.notAnAudiobook }
        let boundary = StorageBoundary.shared
        return try boundary.perform(.textExtraction) { _ in
            let book = boundary.rebasedToCurrent(book)
            let transcriptURL = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
            guard case .contents(let bytes) = SavedFile.read(transcriptURL, using: SavedFile.readWithoutDownloading),
                  let transcript = try? decoded(bytes), transcript.validationFailure() == nil else {
                throw TranscriptCleanupError.transcriptUnavailable
            }
            guard transcript == expected else { throw TranscriptCleanupError.transcriptChanged }
            let preview = TranscriptCleanup(rules: rules.rules).preview(of: transcript)
            guard preview.corrections > 0 else { throw TranscriptCleanupError.nothingToChange }
            var cleaned = preview.cleaned
            cleaned.cleanedUp = TranscriptCleanupNote(
                // Whole seconds, as transcript.json keeps its dates.
                cleanedAt: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)),
                rulesVersion: rules.version,
                rulesDate: rules.date,
                rules: source.rawValue,
                corrections: preview.corrections
            )

            let copyURL = TextMouthPaths.transcriptBeforeCleanupPath(in: book.tmbDirectory)
            // The copy an earlier cleanup kept, to put back should this one
            // fail before it replaces the transcript. One that can't be read
            // now couldn't be put back, so nothing takes its place (B267).
            let earlierCopy = try transcriptBeforeCleanup(at: copyURL)
            try SavedFile.write(bytes, to: copyURL)
            let installation: TranscriptInstallation
            do {
                installation = try install(cleaned, for: book, reviewed: Revision(bytes), hasher: hasher)
            } catch {
                let failure = cleanupError(for: error)
                // Nothing cleaned up is in place, whether transcript.json is
                // unchanged or another arrived: the copy goes back to what it was.
                if failure as? TranscriptCleanupError == .transcriptChanged
                    || (try? SavedFile.readWithoutDownloading(transcriptURL)) == bytes {
                    if let earlierCopy {
                        try? SavedFile.write(earlierCopy, to: copyURL)
                    } else {
                        try? FileManager.default.removeItem(at: copyURL)
                        StoreFetch.noteDeleted([copyURL.lastPathComponent], in: book.tmbDirectory)
                    }
                }
                throw failure
            }
            DiagnosticLog.event(
                .storage,
                "\(cleanupTag): \(book.diagnosticTitle): \(preview.corrections) correction(s) in \(preview.changedSentences) sentence(s), "
                    + "\(source.rawValue) rules version \(rules.version); transcript.json kept as \(copyURL.lastPathComponent)"
            )
            return TranscriptCleanupResult(
                installation: installation,
                corrections: preview.corrections,
                changedSentences: preview.changedSentences
            )
        }
    }

    /// Undoes the last cleanup of `book`'s transcript (FR05): the transcript
    /// kept beside it before the cleanup, transcript.json.before-cleanup, is
    /// installed again as a transcription installs one, and the copy goes.
    /// Edits made in the user's editor since the cleanup go with it, as the
    /// Clean Up sheet says first. So transcript.json must still hold
    /// `expected`, the transcript that sheet showed: an edit taken since, or
    /// one that sync brought, is not lost unsaid.
    ///
    /// Runs as storage work, and blocks while it reads and writes; call it
    /// off the main thread.
    /// - Throws: `TranscriptionError.notAnAudiobook`; `TranscriptCleanupError`
    ///   when there is no cleanup to undo, the transcript changed, the copy
    ///   can't be used, or the book's audio changed since it was transcribed;
    ///   and what installing it throws.
    @discardableResult
    static func undoCleanup(
        of book: Book,
        expecting expected: Transcript,
        hasher: FingerprintHasher = .md5
    ) throws -> TranscriptInstallation {
        guard book.format.isAudio else { throw TranscriptionError.notAnAudiobook }
        let boundary = StorageBoundary.shared
        return try boundary.perform(.textExtraction) { _ in
            let book = boundary.rebasedToCurrent(book)
            let (lookup, revision) = review(from: book.tmbDirectory)
            guard case .found(let current) = lookup, current.cleanedUp != nil else {
                throw TranscriptCleanupError.nothingToUndo
            }
            guard current == expected else { throw TranscriptCleanupError.transcriptChanged }
            let copyURL = TextMouthPaths.transcriptBeforeCleanupPath(in: book.tmbDirectory)
            guard let bytes = try transcriptBeforeCleanup(at: copyURL) else { throw TranscriptCleanupError.nothingToUndo }
            let previous: Transcript
            do {
                previous = try decoded(bytes)
            } catch {
                throw TranscriptCleanupError.previousUnusable(describe(error))
            }
            if let reason = previous.validationFailure() {
                throw TranscriptCleanupError.previousUnusable(reason)
            }
            let installation: TranscriptInstallation
            do {
                installation = try install(previous, for: book, reviewed: revision, hasher: hasher)
            } catch {
                throw cleanupError(for: error)
            }
            do {
                try FileManager.default.removeItem(at: copyURL)
                StoreFetch.noteDeleted([copyURL.lastPathComponent], in: book.tmbDirectory)
            } catch {
                // The transcript is back; a copy left behind is offered for
                // undoing only while a cleaned transcript stands beside it.
                let failure = error as NSError
                DiagnosticLog.event(
                    .storage,
                    "\(cleanupTag): \(book.diagnosticTitle): could not remove \(copyURL.lastPathComponent): "
                        + "error \(failure.code) in \(failure.domain)"
                )
            }
            DiagnosticLog.event(.storage, "\(cleanupUndoneTag): \(book.diagnosticTitle): the transcript from before the cleanup is back")
            return installation
        }
    }

    /// The bytes of the transcript that a cleanup kept at `copyURL`, or nil
    /// when there is none. Nothing is downloaded.
    /// - Throws: `TranscriptCleanupError` when one is there and can't be
    ///   read now.
    private static func transcriptBeforeCleanup(at copyURL: URL) throws -> Data? {
        switch SavedFile.read(copyURL, using: SavedFile.readWithoutDownloading) {
        case .missing: return nil
        case .contents(let bytes): return bytes
        case .inCloud: throw TranscriptCleanupError.previousInCloud
        case .unreadable(let reason): throw TranscriptCleanupError.previousUnusable(reason)
        }
    }

    /// `error`, from installing a transcript for a cleanup or its undo, in
    /// the cleanup's own words where it has them: audio changed since the
    /// book was transcribed, which a transcription words as a change while
    /// it ran, and a transcript that arrived while the audio was checked.
    private static func cleanupError(for error: Error) -> Error {
        if case .audioChanged(let reason)? = error as? TranscriptionError {
            return TranscriptCleanupError.audioChanged(reason)
        }
        return error as? OutsideTranscriptError == .changedMeanwhile ? TranscriptCleanupError.transcriptChanged : error
    }

    /// Whether `book`'s package holds the transcript kept before a cleanup,
    /// by a look at its folder, which never downloads anything.
    static func hasTranscriptBeforeCleanup(of book: Book) -> Bool {
        FileManager.default.fileExists(atPath: TextMouthPaths.transcriptBeforeCleanupPath(in: book.tmbDirectory).path)
    }

    /// The tag of the debug log's line about a cleanup saved.
    static let cleanupTag = "TRANSCRIPT_CLEANED_UP"
    /// The tag of the line about a cleanup undone.
    static let cleanupUndoneTag = "TRANSCRIPT_CLEANUP_UNDONE"
}
