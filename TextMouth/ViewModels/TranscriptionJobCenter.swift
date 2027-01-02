#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - A Transcription Under Way

/// The transcription the app is running (FR05), as the Transcribe Audio
/// sheet and the library show it.
struct TranscriptionJob: Equatable, Sendable {
    /// Tells this transcription from every other.
    let id: UUID
    /// The book being transcribed.
    let bookID: UUID
    /// Its title when the transcription began, for what VoiceOver hears.
    let bookTitle: String
    /// When the transcription began.
    let startedAt: Date
    /// How far it has come, as last shown: nil until the first file begins,
    /// while the system loads its speech model.
    var progress: TranscriptionProgress?
}

/// How a transcription ended (FR05).
enum TranscriptionJobEnding: Equatable, Sendable {
    /// The transcript was saved: so many words, in so many seconds.
    case finished(wordCount: Int, seconds: TimeInterval)
    /// It was cancelled, and the book is as it was.
    case cancelled
    /// It stopped, for the reason given, in plain words.
    case failed(String)

    /// What VoiceOver hears as a transcription of the book titled
    /// `bookTitle` ends this way.
    func announcement(bookTitle: String) -> String {
        switch self {
        case .finished(let wordCount, let seconds):
            return TranscriptionWording.finished(bookTitle: bookTitle, wordCount: wordCount, seconds: seconds)
        case .cancelled:
            return TranscriptionWording.failed(TranscriptionError.cancelled)
        case .failed(let reason):
            return reason
        }
    }

    /// The ending `error` stopped a transcription with: a cancellation, or
    /// a failure in the words `TranscriptionError` gives it.
    static func ending(for error: Error) -> TranscriptionJobEnding {
        if error is CancellationError || error as? TranscriptionError == .cancelled {
            return .cancelled
        }
        return .failed(TranscriptionWording.failed(error))
    }
}

// MARK: - The Debug Log

/// The debug log's lines about transcriptions (FR05, `DiagnosticLog`): one
/// as a transcription starts, with the language it listens for, and one as
/// it ends, finished with the words it found and how long it took,
/// cancelled, or failed with why. Use a tag and an error code for a feed
/// episode, since even a failure can quote its source address.
enum TranscriptionLog {
    /// "TRANSCRIPTION_STARTED: Harbor Notes: en-US" for a transcription of
    /// the book titled `bookTitle` in `language`, a locale identifier.
    static func started(bookTitle: String, language: String) -> String {
        "TRANSCRIPTION_STARTED: \(bookTitle): \(language)"
    }

    /// The line for a transcription of the book titled `bookTitle` that
    /// ended as `ending` after running `elapsed` seconds: "TRANSCRIPTION_
    /// FINISHED: Harbor Notes: 17 words in 2.4 seconds" (the seconds the
    /// ending measured), "TRANSCRIPTION_CANCELLED: Harbor Notes: after 1.0
    /// seconds", or "TRANSCRIPTION_FAILED: Harbor Notes: after 0.3 seconds:
    /// Transcription stopped: the recognizer stopped."
    ///
    /// The log is English whatever language the interface speaks, so a
    /// failure is written as `failureLog`, the error's English words
    /// (`failureLog(for:)`), and only when none is given as the `reason` the
    /// ending carries, which is the interface's own sentence.
    static func ended(
        _ ending: TranscriptionJobEnding,
        bookTitle: String,
        elapsed: TimeInterval,
        failureLog: String? = nil
    ) -> String {
        switch ending {
        case .finished(let wordCount, let seconds):
            // The log's own English count words, never the interface's.
            let words = wordCount == 1 ? "1 word" : "\(wordCount) words"  // l10n: no (debug log)
            return "TRANSCRIPTION_FINISHED: \(bookTitle): \(words) in \(formatted(seconds)) seconds"
        case .cancelled:
            return "TRANSCRIPTION_CANCELLED: \(bookTitle): after \(formatted(elapsed)) seconds"
        case .failed(let reason):
            return "TRANSCRIPTION_FAILED: \(bookTitle): after \(formatted(elapsed)) seconds: \(failureLog ?? reason)"
        }
    }

    /// `error` in the English the log writes: a `TranscriptionError`'s
    /// `logDescription`, or another error's own description.
    static func failureLog(for error: Error) -> String {
        if let described = error as? any LogDescribing {
            return described.logDescription
        }
        return "Transcription stopped: \(error.localizedDescription)"  // l10n: no (debug log)
    }

    /// `seconds` to a tenth of a second, as "2.4".
    private static func formatted(_ seconds: TimeInterval) -> String {
        String(format: "%.1f", seconds)
    }
}

/// One transcription's end, as the center publishes it.
struct TranscriptionJobEndingEvent: Equatable, Sendable {
    /// The transcription that ended.
    let job: TranscriptionJob
    /// How it ended.
    let ending: TranscriptionJobEnding
    /// What VoiceOver heard of the end, once: the ending's own words (`TranscriptionJobEnding.announcement`), or, for a
    /// cancel the person did not make, the words it was cancelled with (`TranscriptionJobCenter.cancel(saying:)`). Empty
    /// for a temporary book that was deleted meanwhile (FR131): nobody hears of that.
    let words: String
}

// MARK: - The Center

/// Runs the app's transcriptions (FR05), one at a time, for every window:
/// the Transcribe Audio sheet starts one here and shows it, and a sheet
/// opened later for the same book shows it too.
///
/// A transcription transcribes the book's audio off the main thread
/// (`TranscriptionService.transcribe`), writing nothing, and then saves the
/// transcript into the book as the library holds it by then
/// (`TranscriptStore.install`), off the main thread too. Cancelling it
/// before the transcript is saved leaves the book as it was; quitting
/// TextMouth cancels it, asking nothing.
///
/// VoiceOver hears it start, pass each quarter, and end, from the window
/// that started it, and the debug log records its start and its end
/// (`TranscriptionLog`). Its progress is shown at most four times a second, and
/// whenever it moves to another file. Once its transcript is saved, the
/// book's open readers show the text, and its library row says it is
/// transcribed (`TranscribedBooks`).
@MainActor
final class TranscriptionJobCenter: ObservableObject {
    /// The app's center, transcribing with this Mac's engine.
    static let shared = TranscriptionJobCenter()

    /// The shortest time between two showings of a transcription's
    /// progress: results arrive many times a second, faster than anyone
    /// reads them.
    static let progressInterval: Duration = .milliseconds(250)

    /// Whether VoiceOver hears each quarter a transcription passes. The Mac says them; the iPhone turns them off
    /// (`PhoneTranscriptionWiring`), where progress is read on request, from the sheet, the Library's card, or the
    /// system's Live Activity, and only the start and the end are said (DR27).
    var announcesMilestones = true

    /// The transcription under way, or nil.
    @Published private(set) var current: TranscriptionJob?
    /// How the latest transcription ended, or nil before any has.
    @Published private(set) var lastEnding: TranscriptionJobEndingEvent?

    /// What transcribes the books.
    private let service: TranscriptionService
    /// What saves a transcript into its book, off the main thread.
    typealias Install = @Sendable (Transcript, Book, TranscriptStore.Revision) throws -> TranscriptInstallation
    private let install: Install
    /// Which books the library rows call transcribed.
    private let transcribedBooks: TranscribedBooks
    /// Settles and ends the Edit Text session of a book, whose edits of the
    /// transcript being replaced are no longer taken
    /// (`BookTextEditor.pauseEditing(of:)`); whether it was being edited.
    private let pauseTextEdit: @MainActor (Book) async -> Bool
    /// Begins the book's Edit Text session again when the install failed
    /// (`BookTextEditor.resumeEditing(of:)`).
    private let resumeTextEdit: @MainActor (Book) async -> Void
    /// The task running the transcription under way.
    private var task: Task<Void, Never>?
    /// The window that started the transcription under way, where what
    /// VoiceOver hears of it is announced from.
    private weak var announcingWindow: PlatformWindow?
    /// The quarters of the transcription under way already announced.
    private var announcedMilestones: Set<Int> = []
    /// What the end of the transcription under way says should it end cancelled, in place of the center's own words:
    /// set by `cancel(saying:)`, for a cancel the person did not make, and taken as the transcription ends.
    private var cancelledWords: String?
    /// When the transcription's progress was last shown.
    private var progressShownAt: ContinuousClock.Instant?
    /// The shortest time between two showings of the progress: `progressInterval`, unless a test has every report
    /// shown (`.zero`).
    private let progressGap: Duration

    /// A center transcribing with `service`, saving with `install`,
    /// recording transcribed books in `transcribedBooks`, ending a
    /// replaced transcript's Edit Text session with `pauseTextEdit`,
    /// beginning it again with `resumeTextEdit` if the install fails, and
    /// showing the progress at most once every `progressGap`: the app's own
    /// unless a test passes others.
    init(
        service: TranscriptionService = .shared,
        install: Install? = nil,
        transcribedBooks: TranscribedBooks = .shared,
        pauseTextEdit: @escaping @MainActor (Book) async -> Bool = { await BookTextEditor.shared.pauseEditing(of: $0) },
        resumeTextEdit: @escaping @MainActor (Book) async -> Void = { await BookTextEditor.shared.resumeEditing(of: $0) },
        progressGap: Duration = TranscriptionJobCenter.progressInterval
    ) {
        self.service = service
        self.install = install ?? { try TranscriptStore.install($0, for: $1, reviewed: $2) }
        self.transcribedBooks = transcribedBooks
        self.pauseTextEdit = pauseTextEdit
        self.resumeTextEdit = resumeTextEdit
        self.progressGap = progressGap
    }

    /// Starts transcribing `book` in `language`, a locale identifier the
    /// Transcribe Audio sheet resolved, saving the transcript into the book
    /// as `library` holds it once the audio is transcribed, and announcing
    /// from `window`. Without a reviewed revision it may only add a first
    /// transcript, even if another arrives while recognition runs.
    /// - Returns: Whether it started: false while another transcription is
    ///   under way, which the sheet says before Transcribe is offered.
    @discardableResult
    func start(
        _ book: Book, language: String, library: LibraryViewModel, window: PlatformWindow?,
        reviewed: TranscriptStore.Revision = .missing
    ) -> Bool {
        guard current == nil else { return false }
        let job = TranscriptionJob(id: UUID(), bookID: book.id, bookTitle: book.title, startedAt: Date())
        current = job
        announcingWindow = window
        announcedMilestones = []
        progressShownAt = nil
        transcribedBooks.setTranscribing(book.id)
        DiagnosticLog.event(.storage, TranscriptionLog.started(bookTitle: book.diagnosticTitle, language: language))
        VoiceOverAnnouncer.announce(
            TranscriptionWording.started(bookTitle: book.title, audioSeconds: book.audioDuration),
            from: window
        )
        let service = self.service
        let install = self.install
        // Each report is shown on the main actor, as it arrives.
        let report: @Sendable (TranscriptionProgress) -> Void = { [weak self] progress in
            Task { @MainActor in
                self?.receive(progress, for: job.id)
            }
        }
        // Moved to another folder while it is transcribed, the book is read on there.
        let currentBook: @Sendable () async -> Book? = { [weak library] in await library?.bookByID(book.id) }
        task = Task { [weak self, weak library] in
            let clock = ContinuousClock()
            let started = clock.now
            let ending: TranscriptionJobEnding
            // The English the log writes if the transcription fails.
            var failureLog: String?
            do {
                // A removal of the book's download whose last look has said yes ends first (FR46): the audio is never
                // read as it goes. The book is marked being transcribed already, so no later removal begins.
                await library?.booksBeingFreed.waitUntilFreed([book.id])
                // Audio no reader may open is converted first (B88).
                try await library?.requireConvertedAudio(ofBook: book.id)
                let transcript = try await service.transcribe(
                    book, language: language, currentBook: currentBook, progress: report
                )
                // The book as the library holds it now: a transcription
                // takes minutes, and the book may have moved meanwhile. A
                // move under way ends first, since the row tells the book's
                // new place only then.
                await StorageBoundary.shared.waitForRelease(after: StorageBoundary.shared.releases)
                guard let current = library?.bookByID(book.id) else { throw TranscriptionError.bookRemoved }
                guard !Task.isCancelled else { throw TranscriptionError.cancelled }
                // Settle pending edits before the install compares the
                // transcript with the one the sheet described. A new edit
                // keeps its place and the editing session resumes on failure.
                let wasEditing = await self?.pauseTextEdit(current) ?? false
                let installation: TranscriptInstallation
                do {
                    // A cancel can arrive while the editor settles or while
                    // the save waits on the dispatch queue. That queue has
                    // no current Swift task, so check the job's own handle.
                    let running = self?.task
                    installation = try await OffMainWork.runThrowing {
                        guard running?.isCancelled == false else { throw TranscriptionError.cancelled }
                        return try install(transcript, current, reviewed)
                    }
                } catch {
                    if wasEditing { await self?.resumeTextEdit(current) }
                    throw error
                }
                self?.saved(installation, of: book.id, in: library)
                ending = .finished(wordCount: transcript.wordCount, seconds: Self.seconds(clock.now - started))
            } catch {
                ending = .ending(for: error)
                failureLog = book.isFeedItem ? error.logSummary : TranscriptionLog.failureLog(for: error)
            }
            self?.finish(job, ending, of: book, failureLog: failureLog)
        }
        return true
    }

    /// Cancels the transcription under way, if any. It stops within a
    /// moment, and the book stays as it was unless its transcript was being
    /// saved already.
    func cancel() {
        task?.cancel()
    }

    /// Cancels the transcription under way, as `cancel()` does, for a reason the person did not give, which its end
    /// says in `words` in place of the center's own, in its one announcement: on the iPhone, iOS ending the
    /// transcription's continued task (`PhoneTranscriptionHub.stopBySystem(_:)`). A transcription that finished or
    /// failed before the cancel took effect says its own end.
    func cancel(saying words: String) {
        guard current != nil else { return }
        cancelledWords = words
        task?.cancel()
    }

    // MARK: Progress

    /// Takes `progress`, reported by the transcription `jobID`: announces
    /// each quarter it passes, once, the highest when it passes several at
    /// once, and shows it when enough time has passed since the last
    /// showing, when it moves to another file, or when it is done. A report
    /// arriving after its transcription ended changes nothing.
    private func receive(_ progress: TranscriptionProgress, for jobID: UUID) {
        guard let job = current, job.id == jobID else { return }
        let passed = TranscriptionWording.milestones.filter {
            progress.percentDone >= $0 && !announcedMilestones.contains($0)
        }
        // Passed quarters are noted whether or not they are said, so turning the saying on later says no old one.
        announcedMilestones.formUnion(passed)
        // One that was cancelled has nothing more to tell than its end.
        if announcesMilestones, task?.isCancelled != true, let highest = passed.max() {
            VoiceOverAnnouncer.announceProgress(
                TranscriptionWording.milestone(bookTitle: job.bookTitle, percent: highest),
                from: announcingWindow,
                priority: .medium
            )
        }
        let now = ContinuousClock.now
        let isDue = progressShownAt.map { now - $0 >= progressGap } ?? true
        let changesFile = job.progress?.fileIndex != progress.fileIndex
        guard isDue || changesFile || progress.fractionDone >= 1 else { return }
        progressShownAt = now
        current?.progress = progress
    }

    // MARK: The End

    /// Shows the transcript just saved for the book `bookID`, as
    /// `installation` describes it: the library row says the book is
    /// transcribed, and the book's open readers show the text.
    private func saved(_ installation: TranscriptInstallation, of bookID: UUID, in library: LibraryViewModel?) {
        transcribedBooks.record(bookID, isTranscribed: true)
        library?.bookUpdates.transcriptReplaced(bookID: bookID, with: installation.text)
    }

    /// Ends `job`, the transcription of `book`, as `ending` says: no
    /// transcription is under way any more, the end is logged and announced,
    /// once, and published for the sheet showing it, with the words
    /// VoiceOver heard.
    private func finish(_ job: TranscriptionJob, _ ending: TranscriptionJobEnding, of book: Book, failureLog: String?) {
        guard current?.id == job.id else { return }
        current = nil
        task = nil
        // The words of a cancel the person did not make are for a cancelled end alone, and for this transcription alone.
        let cancelledWords = self.cancelledWords
        self.cancelledWords = nil
        let words = book.home.isGivenUp ? ""
            : (ending == .cancelled ? cancelledWords : nil) ?? ending.announcement(bookTitle: job.bookTitle)
        transcribedBooks.setTranscribing(nil)
        DiagnosticLog.event(
            .storage,
            TranscriptionLog.ended(
                ending,
                bookTitle: book.diagnosticTitle,
                elapsed: Date().timeIntervalSince(job.startedAt),
                failureLog: failureLog
            )
        )
        VoiceOverAnnouncer.announce(words, from: announcingWindow)
        announcingWindow = nil
        lastEnding = TranscriptionJobEndingEvent(job: job, ending: ending, words: words)
    }

    /// `duration` in seconds.
    private static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}
