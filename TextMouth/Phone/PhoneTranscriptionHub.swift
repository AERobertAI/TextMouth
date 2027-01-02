import Combine
import Foundation

// MARK: - The Library's Card

/// What the card at the top of the iPhone's Library says of a transcription (DR27): one that goes on with its sheet
/// closed, with how far it has come and Cancel, and then how it ended, with Close. A value, so the Mac's test host
/// reads what the card says.
struct PhoneTranscriptionCard: Equatable, Sendable {
    /// The book being transcribed, or that was.
    let bookID: UUID
    /// The card's heading, the sheet's own while it transcribes: "Transcribing Moby-Dick".
    let title: String
    /// While it runs, how far it has come, as the sheet's progress bar says it: "40 percent, file 3 of 12". Once it has
    /// ended, what it did, in the words VoiceOver heard.
    let status: String
    /// How far it has come, from 0 to 1; nil before its first file begins, and once it has ended.
    let fraction: Double?
    /// Whether it is still transcribing: the card then holds Cancel, and otherwise Close.
    let isRunning: Bool

    /// The card of `job` while it transcribes.
    static func running(_ job: TranscriptionJob) -> PhoneTranscriptionCard {
        PhoneTranscriptionCard(
            bookID: job.bookID,
            title: TranscriptionWording.progressTitle(bookTitle: job.bookTitle),
            status: TranscriptionWording.progressValue(job.progress),
            fraction: job.progress?.fractionDone,
            isRunning: true
        )
    }

    /// The card of `job` once it has ended, saying `words`.
    static func ended(_ job: TranscriptionJob, saying words: String) -> PhoneTranscriptionCard {
        PhoneTranscriptionCard(
            bookID: job.bookID,
            title: TranscriptionWording.progressTitle(bookTitle: job.bookTitle),
            status: words,
            fraction: nil,
            isRunning: false
        )
    }
}

#if DEBUG
/// The speech model's download in an interface test's launch that asked for a missing model
/// (`PhoneLaunchRequest.speechModelVariable`): it downloads nothing and ends at once as a cancelled download does, so
/// the sheet says so and still offers Download. Compiled into debug builds only.
struct PhoneUITestModelInstaller: TranscriptionModelInstalling {
    func install(locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws {
        throw CancellationError()
    }
}
#endif

/// The book Attach Transcript… was chosen for, while the iPhone's file picker shows (DR27).
struct PhoneTranscriptAttachChoice: Identifiable, Equatable {
    /// Tells one showing of the picker from the next.
    let id = UUID()
    /// The book the file chosen is attached to.
    let book: Book
}

/// What transcription's one alert on the iPhone shows (DR27): the Mac's three alerts, one at a time, in the Mac's
/// words. A value, so the Mac's test host reads which shows and what it says.
enum PhoneTranscriptionAlert: Equatable {
    /// Why a command did nothing, or why it failed, with OK.
    case notice(TranscriptionNotice)
    /// The question before Delete Transcript.
    case deletion(TranscriptDeletionRequest)
    /// The question before a file's transcript replaces the book's own.
    case replacement(TranscriptAttachRequest)

    /// The alert for what the presenter holds: the notice first, since it says why what was just asked did nothing,
    /// then the question before a deletion, then the one before a replacement; nil when it holds none.
    init?(notice: TranscriptionNotice?, deletion: TranscriptDeletionRequest?, replacement: TranscriptAttachRequest?) {
        if let notice {
            self = .notice(notice)
        } else if let deletion {
            self = .deletion(deletion)
        } else if let replacement {
            self = .replacement(replacement)
        } else {
            return nil
        }
    }

    /// The alert's title.
    var title: String {
        switch self {
        case .notice(let notice): return notice.title
        case .deletion(let request): return TranscriptionWording.deleteConfirmationTitle(bookTitle: request.book.title)
        case .replacement(let request): return TranscriptionWording.replaceConfirmationTitle(bookTitle: request.book.title)
        }
    }

    /// The alert's message.
    var message: String {
        switch self {
        case .notice(let notice):
            return notice.message
        case .deletion(let request):
            return TranscriptionWording.deleteConfirmationMessage(isEdited: request.isEdited)
        case .replacement(let request):
            return TranscriptionWording.replaceConfirmationMessage(
                fileName: request.fileName,
                isEdited: request.isEdited,
                isCleanedUp: request.isCleanedUp
            )
        }
    }
}

/// A book whose transcription sheet, question, or file picker has closed (DR27), and the screen its command was
/// chosen on, which alone takes VoiceOver's focus back: the Library stays under the reader, and a request from a
/// screen that is covered would ask for a row nobody can reach.
struct PhoneTranscriptionClosing: Equatable, Sendable {
    /// The screen a command was chosen on.
    enum Origin: Equatable, Sendable {
        /// A book's row in a Library screen, or the import question that offered to transcribe.
        case library
        /// The reader's Book Actions.
        case reader
    }

    /// The book the command was for.
    let bookID: UUID
    /// Where the command was chosen.
    let origin: Origin
}

// MARK: - The Hub

/// What the iPhone's screens share of transcription (DR27): the one presenter whose sheets and alerts the root shows
/// (`PhoneTranscriptionPresentations`), the way a Library row's or the reader's command reaches the Mac's own
/// (`TranscriptionPresenter`), the system's continued task that keeps a long transcription running with the screen
/// locked, the card the Library shows of a transcription whose sheet is closed, and the offer accepted after an import.
///
/// The Mac gives each window a `TranscriptionPresenter`; the phone has one window, so one presenter serves every
/// screen. The transcription itself is the Mac's (`TranscriptionJobCenter`, `TranscriptionService`), so the transcript
/// saved is the Mac's, by the same code.
///
/// **A long transcription.** As one starts, with the person's press of Transcribe, the system is asked for a continued
/// processing task, as a spoken audio export asks (`PhoneExportTasking`): its progress in the Live Activity, cancellable
/// there. iOS ending the task, by its expiry or by the person's Cancel there, cancels the transcription. Nothing of a
/// transcription is kept until it is whole (`TranscriptionService` returns the transcript and writes nothing), so
/// there is no part to go on from: the book is as it was, and the end says so (`PhoneTranscriptionWording
/// .stoppedBySystem`), in the center's one announcement of the end (`TranscriptionJobCenter.cancel(saying:)`) and on a
/// card that stays until the person closes it, since nobody hears an announcement made while the phone is locked.
///
/// A plain type that compiles on both apps, so the Mac's test host drives it with a task of its own making.
@MainActor
final class PhoneTranscriptionHub: ObservableObject {
    /// The app's one hub, over the app's presenter and transcriptions.
    static let shared = PhoneTranscriptionHub()

    /// The sheets and alerts the root shows, and the runner of every command.
    let presenter: TranscriptionPresenter
    /// The app's transcriptions, one at a time.
    private let center: TranscriptionJobCenter

    /// How the system's continued task is started: none until the app joins its own (`PhoneTranscriptionWiring`).
    var tasking: PhoneExportTasking = .none
    /// Begins work the system must let finish should the app leave the screen, and returns what ends it: the life
    /// cycle's hold, which covers a transcription the system gave no continued task.
    var beginHold: @MainActor (_ name: String) -> (@MainActor () -> Void) = { _ in {} }
    /// Looks for the books' transcripts again (`TranscribedBooks.refresh`); a test counts the looks instead.
    var refreshTranscribed: @MainActor ([Book]) async -> Void = { await TranscribedBooks.shared.refresh($0) }

    /// The card the Library shows, or nil for none.
    @Published private(set) var card: PhoneTranscriptionCard?
    /// The book the file picker of Attach Transcript… shows for, or nil while it is closed.
    @Published var attachChoice: PhoneTranscriptAttachChoice?
    /// The book the picker was last opened for, kept for the file it gives: the system closes the picker, which
    /// forgets `attachChoice`, before or after it hands the file over.
    private var attachBook: Book?

    /// Says what happens to the card, once for each event, in the export card's own events, so the Library moves
    /// VoiceOver's focus for both cards by one rule (`PhoneExportCardFocus`).
    let cardEvents = PassthroughSubject<PhoneExportSession.CardEvent, Never>()
    /// Names the book whose sheet, question, or file picker has just closed, and the screen its command came from,
    /// which returns VoiceOver's focus to the row or the control that opened it.
    let closedBooks = PassthroughSubject<PhoneTranscriptionClosing, Never>()

    /// The transcription under way, as last heard from the center.
    private var tracked: TranscriptionJob?
    /// The system's task for `tracked`, while there is one.
    private var handle: (any PhoneExportTaskHandle)?
    /// What the task has been told, so that its bar never goes back.
    private var told = PhoneExportTaskMirror.NeverBackwards()
    /// Ends the life cycle's hold for `tracked`.
    private var endHold: (@MainActor () -> Void)?
    /// The transcription iOS stopped, until its end is heard.
    private var stoppedBySystemJobID: UUID?
    /// The book of the Transcribe Audio sheet showing, or nil for none or a sheet that only says why.
    private var sheetBookID: UUID?
    /// The book whose sheet, alert, or file picker showed last, and where its command came from, for `closedBooks`.
    private var lastPresented: PhoneTranscriptionClosing?
    /// Whether the app is on screen and active: an end heard while it is not gets a card, since its announcement
    /// reaches nobody.
    private var isAppActive = true
    /// What the hub hears: the center, the presenter, and the library.
    private var subscriptions: Set<AnyCancellable> = []
    /// The library whose offers this hub receives, also used to resume
    /// waiting offers after an alert or file picker closes.
    private weak var listeningTo: LibraryViewModel?

    /// A hub over `presenter` and `center`: the app's own unless a test passes others. The app's presenter says what it
    /// does through the phone's announcer, queued after VoiceOver's own speech, as the Library's other words are.
    /// `editor` is told whether the Clean Up sheet is open, over which it shows that sheet's rules (FR96).
    init(
        presenter: TranscriptionPresenter? = nil,
        center: TranscriptionJobCenter = .shared,
        editor: PhoneFileEditorHub = .shared
    ) {
        self.presenter = presenter ?? TranscriptionPresenter(
            services: {
                var services = TranscriptionSheetServices.live
                services.announce = { message, _ in PhoneAnnouncer.say(message) }
                #if DEBUG
                // An interface test's launch that asked for it meets a phone that can transcribe and lacks the model.
                if PhoneLaunchRequest.scriptsAMissingSpeechModel(ProcessInfo.processInfo.environment) {
                    services.systemSupport = { .available }
                    services.modelStatus = { .needsDownload($0) }
                    services.installer = PhoneUITestModelInstaller()
                }
                #endif
                return services
            },
            cleanupServices: {
                var services = TranscriptCleanupServices.live
                services.announce = { message, _ in PhoneAnnouncer.say(message) }
                // Said again when VoiceOver's return from the closing sheet cuts it off.
                services.announceResult = PhoneLibraryEdit.announceResult
                return services
            }
        )
        self.center = center
        center.$current
            .sink { [weak self] job in self?.transcriptionChanged(job) }
            .store(in: &subscriptions)
        center.$lastEnding
            .compactMap { $0 }
            .sink { [weak self] event in self?.transcriptionEnded(event) }
            .store(in: &subscriptions)
        self.presenter.$sheet
            .sink { [weak self] sheet in self?.sheetChanged(to: sheet) }
            .store(in: &subscriptions)
        self.presenter.$cleanup
            .sink { sheet in editor.isCleanUpSheetOpen = sheet != nil }
            .store(in: &subscriptions)
    }

    // MARK: - Commands

    /// Runs `command`, chosen on `origin` (a Library row, or the reader's Book Actions), in `library`, as the Mac's
    /// presenter runs it: its sheets, questions, and notices are the root's.
    func perform(_ command: LibraryAudioCommand, in library: LibraryViewModel, from origin: PhoneTranscriptionClosing.Origin) {
        let bookID: UUID?
        switch command {
        case .transcribe(let books):
            bookID = books.count == 1 ? books.first?.id : nil
        case .editAudio(let book), .retranscribe(let book), .cleanUpTranscript(let book), .deleteTranscript(let book):
            bookID = book.id
        }
        lastPresented = bookID.map { PhoneTranscriptionClosing(bookID: $0, origin: origin) }
        presenter.perform(command, library: library, window: nil)
    }

    /// Attach Transcript… for `book`, chosen on `origin`: opens the file picker, unless the Mac's rules refuse
    /// (`TranscriptAttachments.canAttach`, and a book being transcribed, which gets the Mac's notice instead).
    func chooseTranscriptFile(for book: Book, from origin: PhoneTranscriptionClosing.Origin) {
        guard attachChoice == nil, presenter.attachReplacement == nil,
              TranscriptAttachments.canAttach(book, attaching: TranscriptAttachments.shared.bookIDs) else { return }
        lastPresented = PhoneTranscriptionClosing(bookID: book.id, origin: origin)
        if let busy = TranscriptionPresenter.transcribingNotice(for: book, center: center) {
            presenter.notice = busy
            return
        }
        attachBook = book
        attachChoice = PhoneTranscriptAttachChoice(book: book)
    }

    /// The book the picker's file is for, given once: a file handed over twice is attached once.
    func takeAttachBook() -> Book? {
        defer { attachBook = nil }
        return attachBook
    }

    /// The file picker gave `url` for `book`: attaches it through the Mac's presenter, which reads it, asks before it
    /// replaces a transcript, and says what came of it. The file is the Files app's, read under its security scope,
    /// which ends once the presenter has read it (a replacement asked about carries what was read, not the file).
    func attach(fileAt url: URL, to book: Book, in library: LibraryViewModel) async {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isScoped { url.stopAccessingSecurityScopedResource() }
        }
        await presenter.attachTranscript(fileAt: url, to: book, library: library, window: nil)
    }

    /// A sheet, an alert, or the file picker of the hub's has closed: the screen that lists its book takes VoiceOver's
    /// focus back to it. Nothing is asked while another of them still shows, as when a question follows the picker.
    func presentationClosed() {
        guard !presenter.isShowingAny, attachChoice == nil, let closing = lastPresented else { return }
        lastPresented = nil
        closedBooks.send(closing)
        if let library = listeningTo {
            showAcceptedOffer(in: library, questionWaiting: !library.importDecisions.isEmpty)
        }
    }

    // MARK: - The Library and the App

    /// Starts following `library`, once: an offer to transcribe accepted after an import is kept for its sheet
    /// (`showAcceptedOffer(in:questionWaiting:)`), and the books' transcripts are looked for whenever the number of
    /// books changes, as the Mac's Library window looks (`LibraryTranscriptionSupport`), so the rows say Transcribed.
    func listen(to library: LibraryViewModel) {
        guard listeningTo == nil else { return }
        listeningTo = library
        library.acceptedTranscriptionOffers
            .sink { [weak self] acceptance in self?.presenter.acceptOffer(acceptance) }
            .store(in: &subscriptions)
        // The library sends the new value before storing it. Read the books a turn later, once they are in place.
        library.libraryPublisher
            .map(\.books.count)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak library] _ in
                MainActor.assumeIsolated {
                    guard let self, let library else { return }
                    self.lookForTranscripts(in: library)
                }
            }
            .store(in: &subscriptions)
    }

    /// Looks for the books' transcripts again, as when the app becomes active: another device that shares the library
    /// may have transcribed a book.
    func lookForTranscripts(in library: LibraryViewModel) {
        let books = library.library.books
        Task { await refreshTranscribed(books) }
    }

    /// The app became active, or left the screen (`isActive` false).
    func appChanged(isActive: Bool) {
        isAppActive = isActive
    }

    /// Opens the Transcribe Audio sheet of the book whose offer was accepted, pressing Transcribe for the person once
    /// it can, as on the Mac: called once the import question's sheet has closed, since a sheet opened while that one
    /// is still closing would be refused. While another question waits (`questionWaiting`), the sheet waits too, for
    /// that question's sheet to close.
    func showAcceptedOffer(in library: LibraryViewModel, questionWaiting: Bool) {
        guard !questionWaiting, attachChoice == nil else { return }
        presenter.showAcceptedOffer(in: library, window: nil) { [weak self] bookID in
            self?.lastPresented = PhoneTranscriptionClosing(bookID: bookID, origin: .library)
        }
    }

    // MARK: - The Transcription Under Way

    /// Follows the center's transcription: a new one begins its task and its hold, and each change of its progress is
    /// passed on to the task and the card. Called as the center changes, before the change is in place, so only `job`
    /// is read.
    private func transcriptionChanged(_ job: TranscriptionJob?) {
        // An end is heard from `lastEnding`, with how it ended.
        guard let job else { return }
        if tracked?.id != job.id {
            begin(job)
        }
        tracked = job
        handle?.update(told.next(taskUpdate(for: job)))
        showRunningCard()
    }

    /// Begins to carry `job`: asks the system for its continued task, with the person's press of Transcribe, and holds
    /// the app as any long work does. A card left from an earlier transcription goes with the new one.
    private func begin(_ job: TranscriptionJob) {
        told = PhoneExportTaskMirror.NeverBackwards()
        stoppedBySystemJobID = nil
        if card != nil {
            card = nil
            cardEvents.send(.replaced)
        }
        endHold?()
        endHold = beginHold("Transcribing audio") // l10n: no (a background task's name, in the system's diagnostics only)
        let first = taskUpdate(for: job)
        let jobID = job.id
        handle = tasking.begin(first.title, first.subtitle) { [weak self] in
            // The system's expiry, or Cancel in the Live Activity.
            Task { @MainActor in self?.stopBySystem(jobID) }
        }
    }

    /// What the task shows of `job` now: the sheet's title, the progress bar's words, and how far it has come.
    private func taskUpdate(for job: TranscriptionJob) -> PhoneExportTaskMirror.Update {
        PhoneExportTaskMirror.update(
            title: TranscriptionWording.progressTitle(bookTitle: job.bookTitle),
            progressText: TranscriptionWording.progressValue(job.progress),
            fraction: job.progress?.fractionDone
        )
    }

    /// iOS ended the task of the transcription `jobID`, by its expiry or by the person's Cancel in the Live Activity:
    /// the transcription is cancelled, and its end says that iOS stopped it, which the person's own Cancel never does,
    /// in the center's one announcement of the end rather than a second one after it.
    func stopBySystem(_ jobID: UUID) {
        guard let job = tracked, job.id == jobID else { return }
        stoppedBySystemJobID = jobID
        center.cancel(saying: PhoneTranscriptionWording.stoppedBySystem(bookTitle: job.bookTitle))
    }

    /// The transcription `event` names has ended: its task ends with it, a success only when its transcript was saved,
    /// and its hold is let go. Its end stays on a card, in the words VoiceOver heard, when a card showed it, when iOS
    /// stopped it, or when the app was not on screen, so that it is read later; an end the open sheet shows by itself
    /// gets none.
    private func transcriptionEnded(_ event: TranscriptionJobEndingEvent) {
        guard let job = tracked, job.id == event.job.id else { return }
        tracked = nil
        var isSaved = false
        if case .finished = event.ending { isSaved = true }
        var isFailure = false
        if case .failed = event.ending { isFailure = true }
        handle?.finish(success: isSaved)
        handle = nil
        endHold?()
        endHold = nil
        // iOS's stop, when it took effect: a transcription that finished first says so, and needs no card of iOS's.
        let bySystem = stoppedBySystemJobID == job.id && event.ending == .cancelled
        stoppedBySystemJobID = nil
        // Nobody is told of a temporary book that was deleted (FR131), by a card either. VoiceOver is not in the card then:
        // the question about the book was just answered.
        guard !event.words.isEmpty else {
            card = nil
            return
        }
        let hadCard = card != nil
        // A failure the open sheet shows, with its Close, needs no card too.
        let sheetShowsIt = isFailure && sheetBookID == job.bookID && isAppActive
        guard hadCard || bySystem || (!isAppActive && !sheetShowsIt) else { return }
        card = .ended(job, saying: event.words)
        if hadCard { cardEvents.send(.ended) }
    }

    // MARK: - The Sheet and the Card

    /// The Transcribe Audio sheet changed to `sheet`, or closed (nil): a transcription whose sheet has closed goes on,
    /// with its card in the Library. Called before the change is in place, so only `sheet` is read.
    private func sheetChanged(to sheet: TranscriptionSheetModel?) {
        sheetBookID = sheet?.book?.id
        // A sheet that closes as its transcription ends leaves no card: the center has no transcription by then.
        guard center.current != nil else { return }
        showRunningCard()
    }

    /// Shows the card of the transcription under way while no sheet shows it, and takes it away while one does.
    private func showRunningCard() {
        guard let job = tracked else { return }
        guard sheetBookID != job.bookID else {
            if card?.isRunning == true { card = nil }
            return
        }
        let appeared = card == nil
        let shown = PhoneTranscriptionCard.running(job)
        if card != shown { card = shown }
        if appeared { cardEvents.send(.appeared) }
    }

    /// Cancels the transcription under way, from the card: the book stays as it was.
    func cancelFromCard() {
        guard card?.isRunning == true else { return }
        center.cancel()
    }

    /// Closes the card, once its transcription has ended.
    func closeCard() {
        guard let card, !card.isRunning else { return }
        self.card = nil
        cardEvents.send(.closed)
    }
}
