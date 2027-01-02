import Combine
import Foundation
import TextMouthBase

/// The owner of the iPhone's open readers, above the navigation: leaving a
/// reader's screen closes no book that has more to play, as a Mac window's
/// closing does, so a book plays on in the Library and with the screen locked.
///
/// Two readers at most, by the user's review (finding 3): opening book B while
/// book A is open makes B and leaves A alone, playing or not. B is the reader
/// on screen (`reader`), and A goes on in the background (`listeningReader`),
/// and stays in the Continue row. When B plays, the shared code pauses A, as
/// every start passes through `NowPlayingService.prepareForPlayback`, and the
/// session closes A: B is then the one reader. Leaving B's screen before B has
/// played closes B, and A is as it was. So a mistaken double-tap on a row
/// stops nothing, and Back undoes it.
///
/// It compiles on the Mac too, where only the tests reach it, and it names no
/// UIKit. The Mac's own app never makes one.
@MainActor
final class PhoneSession: ObservableObject {
    // MARK: - The Preferences

    /// The book to open again at the next launch: the one in reach as the app
    /// last left the screen. Written as it changes, never at the end, since iOS
    /// may end a suspended app without a word.
    nonisolated static let reopenBookKey = "phone.reopenBookID"
    /// Whether that book's reader was on screen as the app left the foreground.
    nonisolated static let reopenShowsReaderKey = "phone.reopenShowsReader"
    /// Whether that book was being read from the Reading List.
    nonisolated static let reopenFromReadingListKey = "phone.reopenFromReadingList"
    /// The finished books that are to leave the Reading List once their readers
    /// close (`LibraryViewModel.finishedBooksAwaitingRelease`, B216).
    nonisolated static let finishedInReadingListKey = "phone.finishedInReadingList"
    /// The book whose reader is being made and loaded. Written before the
    /// reader is made and removed once its load ends: still there at launch, it
    /// says the app ended while opening that book, which is then not opened by
    /// itself again, so a book that crashes on loading cannot do so at every
    /// launch (the engineering review's F4).
    nonisolated static let openingBookKey = "phone.openingBookID"

    // MARK: - What Screens Read

    /// The reader on screen, or, with no screen showing one, the one reader
    /// open. A view calls it and reads `snapshot` for what it shows: observing
    /// the reader itself would rebuild the view about once a second while the
    /// book plays.
    @Published private(set) var reader: ReaderViewModel?
    /// The book that goes on behind `reader`'s, playing or paused: the one open
    /// when the listener opened `reader`'s, until `reader` plays or is left.
    @Published private(set) var listeningReader: ReaderViewModel?
    /// What a screen shows of `reader`, changing only when a field does.
    @Published private(set) var snapshot: PhoneReaderSnapshot?
    /// What a screen shows of `listeningReader`.
    @Published private(set) var listeningSnapshot: PhoneReaderSnapshot?
    /// Whether a press of Play waits for `reader`'s book to finish loading: a
    /// reader ignores Play while it loads, and the listener should not have to
    /// find Play twice (F9). Set by Play, the magic tap, or a remote Play during
    /// loading, cleared by a second press, and taken as loading ends. A press
    /// the sleep timer has ended since, or made too long ago, waits no more
    /// (`WaitingPlay`).
    var playWhenLoaded: Bool { waitingPlay?.isWanted(at: autoplayRequests.currentDate) == true }

    /// What the Continue row shows: the book that goes on behind the one on
    /// screen, else the one reader.
    var continueSnapshot: PhoneReaderSnapshot? {
        listeningSnapshot ?? snapshot
    }

    /// Whether the reader's screen shows, on top or under another, as the
    /// navigation says (`PhoneAppModel.path`): the book there never closes by
    /// itself (`closeFinishedBook(id:)`).
    var readerScreenShows = false

    /// The launch's wait for the feeds' records (`whenReopeningIsKnown(_:)`).
    private var reopeningWait: AnyCancellable?

    /// Tells the navigation to show the reader's screen, with the book's ID:
    /// a book opened by something other than its row, such as an import that
    /// opens what it added. Going on to the next book sends nothing: a
    /// listener in the Library stays there.
    let showReaderRequests = PassthroughSubject<UUID, Never>()

    /// Tells of each reader once, as the session makes it, before anything can
    /// play it and whichever slot it takes. The parts of the phone that give a
    /// reader its hooks (the audio session, the life cycle's background hold)
    /// join here, so that none can miss a reader that goes straight behind the
    /// screen, as the next book of a hand-over does.
    let readerMade = PassthroughSubject<ReaderViewModel, Never>()

    /// Begins a hold that keeps the app running for work the system must let
    /// finish, and returns what ends it: `PhoneAppModel` passes its life
    /// cycle's, a background task on iOS.
    var beginHold: @MainActor (_ name: String) -> (@MainActor () -> Void) = { _ in {} }

    // MARK: - What It Works With

    /// Makes a reader for a book, given the library's row: the app's way, or a
    /// test's, whose readers use its own notification center and media session.
    typealias ReaderMaker = @MainActor (Book) -> ReaderViewModel

    /// The temporary books whose readers have closed and that the setting has a question for (FR131), the one to ask
    /// about first. Each stays on the disk until its answer (`answerTemporaryBookQuestion(about:_:)`).
    @Published private(set) var temporaryBookQuestions: [Book] = []

    /// A temporary book that is to be saved although the library has `existing`, a copy of the same file (FR131). Its save
    /// waits for the answer.
    struct KeepBothQuestion {
        let book: Book
        let existing: Book
        fileprivate let answer: CheckedContinuation<Bool, Never>
    }
    /// Those questions, the one to ask first (`answerKeepBothQuestion(keepsBoth:)`).
    @Published private(set) var keepBothQuestions: [KeepBothQuestion] = []

    /// The library the books come from.
    let library: LibraryViewModel
    /// The open temporary books, each in a library of its own that the listener's never holds (FR131).
    private let temporaryBooks: TemporaryBookSessions
    /// Plays each reader's sounds.
    private let soundEffects: SoundEffectService
    /// Makes each reader.
    private let makeReader: ReaderMaker
    /// Where a finished book asks the next one to start playing.
    private let autoplayRequests: ReaderAutoplayRequests
    /// The preferences that keep what is reopened, and the book being opened.
    private let preferences: UserDefaults
    /// The configuration whose last opened book a reader records as it opens.
    private let config: ConfigService

    /// The book that was being opened when the app last ended, read and cleared
    /// as the session is made, which is at launch, before any reader exists.
    /// Read there rather than at the first activation, since a lock-screen Play
    /// that wakes the app opens a book first, and its own mark would be taken
    /// for a crash. `takeReopeningAtLaunch` acts on it.
    private var openingBookAtLastEnd: String?

    /// The reader `reader` is, with what is followed of it.
    private var current: OpenReader?
    /// The reader `listeningReader` is, with what is followed of it.
    private var listening: OpenReader?
    /// The press of Play that waits for `current`'s load (`playWhenLoaded`).
    private var waitingPlay: WaitingPlay?
    /// The book that the Reading List goes on to from the finished one closed
    /// last, or nil. With no reader open, Play from anywhere plays it, as it
    /// did in that reader: off the list, the finished book would follow its own
    /// end rule instead (B216).
    private var nextInReadingList: UUID?
    /// The app-wide requests to open a book, heard while the session lasts.
    private var booksAskedForSubscription: AnyCancellable?
    /// The temporary books saved to the library, heard while the session lasts (`turnToSavedBook(_:from:)`).
    private var savedBooksSubscription: AnyCancellable?

    /// A session over the app's stores, or a test's.
    ///
    /// - Parameters:
    ///   - notificationCenter: Where readers post the books they ask for: the
    ///     app's, or a test's, so that the running app's windows never hear it.
    ///   - autoplayRequests: Where a finished book's request for the next one
    ///     waits. Nil uses the shared store, read here rather than as a default
    ///     argument, inside this main-actor initializer, as `ReaderViewModel`
    ///     does.
    ///   - preferences: Keeps what is reopened.
    ///   - config: Nil uses the shared configuration, which every reader writes.
    ///   - temporaryBooks: Nil uses the app's open temporary books.
    ///   - makeReader: Makes each reader; nil makes the app's, over
    ///     `notificationCenter` and `autoplayRequests`.
    init(
        library: LibraryViewModel,
        settings: SettingsViewModel,
        soundEffects: SoundEffectService,
        notificationCenter: NotificationCenter = .default,
        autoplayRequests: ReaderAutoplayRequests? = nil,
        preferences: UserDefaults = TextMouthRuntime.current.preferences,
        config: ConfigService? = nil,
        temporaryBooks: TemporaryBookSessions? = nil,
        makeReader: ReaderMaker? = nil
    ) {
        let requests = autoplayRequests ?? .shared
        let temporary = temporaryBooks ?? .shared
        self.temporaryBooks = temporary
        // Before anything can write its own mark (`openingBookKey`).
        openingBookAtLastEnd = preferences.string(forKey: Self.openingBookKey)
        preferences.removeObject(forKey: Self.openingBookKey)
        // The reopen keys go with the guard, in the same breath: the guard is
        // gone from disk now, so a crash before the first activation
        // (`takeReopeningAtLaunch`) must not find the keys still naming the
        // book the app ended opening, and open it again at the next launch.
        // The verdict stays in `openingBookAtLastEnd`.
        if openingBookAtLastEnd != nil {
            Self.forgetReopening(in: preferences)
        }
        self.library = library
        self.soundEffects = soundEffects
        self.autoplayRequests = requests
        self.preferences = preferences
        self.config = config ?? .shared
        // The phone shows one reader at a time, and its readers share one
        // sleep timer (November 13, 2026: each Mac window has its own): the
        // iPhone's, which its life cycle checks as the app comes back, and
        // one of the session's own where there is no iPhone, as in the Mac's
        // tests.
        #if os(iOS)
        let phoneTimer = SleepTimerService.shared
        #else
        let phoneTimer = SleepTimerService()
        #endif
        self.makeReader = makeReader ?? { book in
            BookReaderWindowView.makeReader(
                book: book,
                // A temporary book's reader works on the book's own library (FR131).
                libraryViewModel: temporary.library(ofBook: book.id) ?? library,
                settingsViewModel: settings,
                // No switcher: a reader with none goes on to the next book by
                // the notifications heard below, whatever the window setting.
                showBook: nil,
                requestedBookID: book.id,
                autoplayRequests: requests,
                notificationCenter: notificationCenter,
                sleepTimer: phoneTimer
            )
        }

        // An import that opens its book, or a feed's episode, opens it here.
        // The library holds this closure and the session holds the library, so
        // it captures the session weakly.
        library.readerOpener = { [weak self] bookID in
            guard let self, let book = self.row(bookID) else {
                self?.refuse(bookID)
                return
            }
            self.open(book)
            self.showReaderRequests.send(bookID)
        }
        // A book about to be deleted closes first, whichever screen it is
        // deleted from: its row in the Library, its folder's Delete
        // Everything, or Settings' Find Duplicate Books. So does one whose
        // download is removed, or that another copy replaces (B192).
        library.readerCloser = { [weak self] bookID in
            self?.closeBook(id: bookID)
        }
        library.closesReaders = true
        // The rule that deletes played episodes' downloads takes the one
        // heard last too, once nothing is left to hear of it (B206).
        library.finishedReaderCloser = { [weak self] bookID in
            self?.closeFinishedBook(id: bookID)
        }
        // iOS ends the app with its readers open, often after a book that ended
        // at night: the book leaves the Reading List all the same, as its
        // reader closes in a later launch, or at the launch (B216).
        let kept = preferences.stringArray(forKey: Self.finishedInReadingListKey) ?? []
        library.finishedBooksAwaitingRelease = Set(kept.compactMap(UUID.init(uuidString:)))
        library.keepFinishedBooksAwaitingRelease = { bookIDs in
            preferences.set(bookIDs.map(\.uuidString), forKey: Self.finishedInReadingListKey)
        }
        // The question before that deletion says that the book stops playing.
        library.playingBookID = { [weak self] in self?.playingBookID }
        booksAskedForSubscription = Self.booksAskedFor(on: notificationCenter)
            .sink { [weak self] asked in
                // Delivered on the main queue, as `booksAskedFor(on:)` asks.
                MainActor.assumeIsolated {
                    self?.take(asked)
                }
            }
        // The changed temporary books that an earlier run left are asked about, one after the other (FR131): the
        // phone shows one reader, and Cancel opens the book.
        library.temporaryBookReturner = { [weak self] ids in
            guard let self else { return }
            self.temporaryBookQuestions += ids.compactMap { self.row($0) }
        }
        // A temporary book saved to the library goes on as the library's book (FR131). Told on the main actor.
        savedBooksSubscription = temporary.saves.sink { [weak self] id in self?.turnToSavedBook(id) }
        // What a save asks and tells comes up over whichever screen shows.
        temporary.dialogs = TemporaryBookSaveDialogs(
            keepsBoth: { [weak self] book, existing in
                await withCheckedContinuation { answer in
                    guard let self else { return answer.resume(returning: false) }
                    self.keepBothQuestions.append(KeepBothQuestion(book: book, existing: existing, answer: answer))
                }
            },
            tellsFailure: { [weak library] book, reason in
                library?.presentAlert(reason, title: TemporaryBookWording.notSaved(title: book.title))
            }
        )
    }

    // MARK: - The App-Wide Requests

    /// The books the app asks to have opened on `center`. On the Mac only the
    /// window router hears these, through the app delegate; here the session is
    /// the app's one "window", and without this, Continue to Next Book says
    /// "Starting: Dune" and nothing starts.
    ///
    /// Nonisolated, so that the closures reading each notification belong to no
    /// actor: a notification reaches its observers on the thread that posted
    /// it, and a main-actor closure stops the app if run on another. Delivered
    /// on the main queue a turn after the post: the reader posting is partway
    /// through its own work (`showNextBook`), and closing it inside the post
    /// would pull it out from under that work.
    private nonisolated static func booksAskedFor(on center: NotificationCenter) -> AnyPublisher<BookAskedFor, Never> {
        let next = center.publisher(for: .continueToNextBook).compactMap { notification -> BookAskedFor? in
            guard let bookID = notification.nextBookID else { return nil }
            return .next(bookID, after: notification.previousBookID)
        }
        let open = center.publisher(for: .openBookWindow).compactMap { notification -> BookAskedFor? in
            guard let bookID = notification.object as? UUID else { return nil }
            return .open(bookID, after: notification.previousBookID)
        }
        return next.merge(with: open)
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    /// Takes one app-wide request. A book asked for from another book, to be
    /// played or only opened, takes that book's place (`goOn(to:after:)`):
    /// the end of a book going on, and Next and Previous in Folder and in
    /// Reading List (FR88). A book asked for from nowhere, as an import's is,
    /// opens over the book on screen.
    private func take(_ asked: BookAskedFor) {
        switch asked {
        case let .next(bookID, previous):
            goOn(to: bookID, after: previous)
        case let .open(bookID, previous):
            guard previous == nil else { return goOn(to: bookID, after: previous) }
            guard let book = row(bookID) else { return refuse(bookID) }
            open(book)
        }
    }

    /// The library that holds the book `bookID`: a temporary book's own (FR131), and the listener's for every other.
    private func owner(of bookID: UUID) -> LibraryViewModel {
        temporaryBooks.library(ofBook: bookID) ?? library
    }

    /// The row of the book `bookID` in the library that holds it (`owner(of:)`), or nil for a book that has gone.
    private func row(_ bookID: UUID) -> Book? {
        owner(of: bookID).bookByID(bookID)
    }

    /// Refuses a book that has left the library since it was asked for:
    /// nothing opens, and nothing is left waiting for it, neither its request
    /// to play nor a sleep timer, which would count toward pausing nothing.
    private func refuse(_ bookID: UUID) {
        DiagnosticLog.event(
            .app,
            "phone session: asked to open a book no longer in the library: \(bookID.logTag)"
        )
        autoplayRequests.discard(for: bookID)
        SleepTimerRegistry.shared.releaseHeld(forBook: bookID)
    }

    // MARK: - Opening

    /// Opens `book` on screen: its reader when it is open already, and
    /// otherwise a new reader, at the book's place, not playing.
    ///
    /// The reader open now goes on behind it, playing or not, unless one is
    /// already there; then the one on screen gives way, as Back would. The
    /// book going on behind, if asked for, comes forward instead.
    ///
    /// - Parameter book: The book to open. The library's own row for it is what
    ///   the reader starts from, so a row a view read a while ago never opens
    ///   the book at an old place; a book no longer in the library is refused,
    ///   and never stood in for, as the Mac's window does for a missing book.
    /// - Returns: The book's reader, or nil when the book was refused.
    @discardableResult
    func open(_ book: Book) -> ReaderViewModel? {
        guard let row = row(book.id) else {
            refuse(book.id)
            return nil
        }
        if let current, current.bookID == row.id, !current.reader.hasClosed {
            return current.reader
        }
        waitingPlay = nil
        if let listening, listening.bookID == row.id {
            closeOnScreen(current, bringingForward: listening)
            rememberForReopening()
            return listening.reader
        }
        if let current {
            if let listening {
                close(current, leavingTimerTo: listening)
            } else {
                // The book open now goes on behind the new one.
                setListening(current)
            }
        }
        let opened = makeOpenReader(for: row)
        setCurrent(opened)
        rememberForReopening()
        return opened.reader
    }

    /// Opens `book` from a Library screen showing `location`, by its row. At
    /// the Reading List the book's reader is asked first to read it from the
    /// list (FR09, FR88), by the Mac's own rule for a Library window
    /// (`ReadingListOpenRequests.marksOpens(in:libraryIsMoving:)`), so the
    /// list's choices decide what its end does and Next in Reading List goes
    /// through the list; anywhere else it opens as any book, even one in the
    /// list, as it does from the Continue row.
    ///
    /// - Parameters:
    ///   - book: The book whose row was opened.
    ///   - location: What the Library screen shows.
    ///   - readingListRequests: Where the request is made; the readers' own
    ///     store unless a test gives one.
    /// - Returns: The book's reader, or nil when the book was refused.
    @discardableResult
    func open(
        _ book: Book,
        shownAt location: LibraryLocation,
        readingListRequests: ReadingListOpenRequests = .shared
    ) -> ReaderViewModel? {
        open(
            book,
            readFromReadingList: ReadingListOpenRequests.marksOpens(
                in: location.category, libraryIsMoving: library.dataDirectoryMove != nil
            ),
            readingListRequests: readingListRequests
        )
    }

    /// Opens `book` on screen (`open(_:)`), asked first to be read from the
    /// Reading List when `readFromReadingList`: the one way the phone opens
    /// a book from the list, by its row there, at launch for a book that
    /// was read from it, and after the system's media services were reset.
    ///
    /// A reader already open for the book claims the request as it is made,
    /// and one made here claims it as it is made. A book the session refuses
    /// leaves no request behind for a later reader of it to claim.
    ///
    /// - Returns: The book's reader, or nil when the book was refused.
    @discardableResult
    func open(
        _ book: Book,
        readFromReadingList: Bool,
        readingListRequests: ReadingListOpenRequests = .shared
    ) -> ReaderViewModel? {
        if readFromReadingList {
            readingListRequests.request(for: book.id)
        }
        let opened = open(book)
        if opened == nil {
            readingListRequests.discard(for: book.id)
        }
        return opened
    }

    /// Closes every open book and opens again, paused at its place, the one
    /// heard: the book going on behind the screen when there is one, else
    /// the one on screen. For the system's media services having been reset,
    /// after which a reader's players are dead (`PhoneAudioSession`).
    ///
    /// A book that was read from the Reading List is read from it again
    /// (FR88): its new reader would otherwise read it as any book, and the
    /// list's When a book ends, its Remove books when finished, and Next in
    /// Reading List would stop applying without a word. One that ended, which
    /// Remove books when finished takes off the list as its last reader
    /// closes, waits on the list for the new reader (FU92). A sleep timer goes
    /// on with the new reader too, as with a move, halted until it plays (B148).
    ///
    /// - Returns: The book's new reader, or nil when no book was open or the
    ///   book has left the library.
    @discardableResult
    func reopenBookHeard(readingListRequests: ReadingListOpenRequests = .shared) -> ReaderViewModel? {
        guard let heard = listening ?? current else { return nil }
        let book = heard.reader.book
        let wasReadFromReadingList = heard.reader.isOpenedFromReadingList
        let restedOnList = heard.reader.holdsFinishedBookOnReadingList
        if restedOnList { library.holdFinishedBookOnReadingList(book.id) }
        // A timer held for a book ends as the book's last reader closes, so it
        // is held for no book until then.
        let noBook = UUID()
        heard.reader.holdSleepTimer(forBook: noBook)
        closeReader()
        if let timer = SleepTimerRegistry.shared.timer(heldForBook: noBook),
           timer.passOnHold(fromBook: noBook, toBook: book.id, isBookOpen: heard.reader.bookIsOpenCheck) {
            timer.markAsked(forBook: book.id)
        }
        let reopened = open(book, readFromReadingList: wasReadFromReadingList, readingListRequests: readingListRequests)
        if restedOnList {
            // The new reader's hold first, then the one that bridged the two.
            reopened?.holdFinishedBookOnReadingList()
            library.releaseFinishedBookFromReadingList(book.id)
        }
        return reopened
    }

    /// Goes on from the book `previous` to the book `bookID`, as a finished
    /// book asks, or a command of its reader's (Next and Previous in Folder
    /// and in Reading List, FR88): the new reader takes the old one's place,
    /// as the Mac's window shows the next book in place of the book there,
    /// and claims the request to play, if one waits, as it loads, as a reader
    /// does on the Mac. The old reader closes, which saves its book's place
    /// as closing a Mac window saves it.
    ///
    /// A book open already is not opened twice: the one on screen stays, and
    /// the one behind the screen comes forward when the book on screen asked
    /// for it, as its row would bring it (`open(_:)`); either claims a request
    /// to play itself.
    ///
    /// So that TextMouth stays the Now Playing app with the screen locked, the
    /// new reader is made first, given its item, paused, and only then is the
    /// old one closed: the old one's leaving shows the new item at once. The
    /// order the Mac has always run, its old window staying open while the new
    /// one opens (the engineering review's F1). A hold covers the time until the
    /// new book has loaded, should the app be in the background.
    private func goOn(to bookID: UUID, after previous: UUID?) {
        guard let book = row(bookID) else { return refuse(bookID) }
        // A book open already claims its request itself.
        if current?.bookID == bookID { return }
        if listening?.bookID == bookID {
            // Asked for from the screen: the listener moved to it there.
            if previous != nil, current?.bookID == previous { open(book) }
            return
        }
        let replacesListening = previous != nil && listening?.bookID == previous
        let replacesCurrent = !replacesListening && previous != nil && current?.bookID == previous
        guard replacesListening || replacesCurrent else {
            open(book)
            return
        }
        let opened = makeOpenReader(for: book)
        opened.holdUntilLoaded(beginHold("Going on to the next book")) // l10n: no (a background task's name, in the system's diagnostics only)
        opened.reader.nowPlayingService.updateNowPlayingInfo(
            title: book.title,
            author: book.briefAuthor,
            isPlaying: false
        )
        if replacesListening, let old = listening {
            setListening(opened)
            close(old)
        } else if let old = current {
            setCurrent(opened)
            close(old)
        }
        rememberForReopening()
    }

    // MARK: - The Question About a Temporary Book

    /// Whether the listener changed something in the temporary book `id`, which its question says (FR131).
    func temporaryBookIsChanged(_ id: UUID) -> Bool { temporaryBooks.isChanged(id) }

    /// Whether a temporary book's question offers Save to Library.
    var savesTemporaryBooks: Bool { temporaryBooks.offersSave }

    /// Takes the answer to the question about the temporary book `id`, whose reader has closed (FR131): Delete takes the
    /// book off the disk, Cancel opens it again on screen where it was left, and Save to Library makes it a book of the
    /// library. A save that fails says why, and the question comes again.
    func answerTemporaryBookQuestion(about id: UUID, _ choice: TemporaryBookCloseChoice) {
        guard let index = temporaryBookQuestions.firstIndex(where: { $0.id == id }) else { return }
        let book = temporaryBookQuestions.remove(at: index)
        switch choice {
        case .delete:
            temporaryBooks.end(id)
        case .cancel:
            if open(book) != nil { showReaderRequests.send(id) }
        case .save:
            saveClosedBook(book)
        }
    }

    /// Saves the temporary book `book`, whose reader has closed, to the library. A save that fails says why, and then the
    /// question about the book comes, first of those that wait.
    private func saveClosedBook(_ book: Book) {
        Task { [weak self, temporaryBooks] in
            // Nothing is left to go on playing.
            if await !temporaryBooks.save(book.id, goesOn: false) { self?.temporaryBookQuestions.insert(book, at: 0) }
        }
    }

    /// Takes the answer to the first of `keepBothQuestions`: whether the book is saved beside the library's copy.
    func answerKeepBothQuestion(keepsBoth: Bool) {
        guard !keepBothQuestions.isEmpty else { return }
        keepBothQuestions.removeFirst().answer.resume(returning: keepsBoth)
    }

    /// The temporary book `id`, which is open here, was saved to the library (FR131). Its reader gives way to one of the
    /// library's book, on screen or behind as it was, and a book that plays goes on playing. The new reader is made first,
    /// as when a book goes on to the next one, so that TextMouth stays the Now Playing app.
    private func turnToSavedBook(_ id: UUID) {
        guard let book = library.bookByID(id) else { return }
        guard let old = [listening, current].compactMap({ $0 })
            .first(where: { $0.bookID == id && $0.reader.libraryViewModel !== library }) else { return }
        // What plays goes on playing: the new reader starts once it has loaded, as a book starts that another one went
        // on to. The temporary book asks as a book of no library, since a book that asks for itself is taken for its
        // sleep timer's.
        if old.latest.isHeard { autoplayRequests.request(for: id, from: UUID()) }
        let opened = makeOpenReader(for: book)
        if old === listening { setListening(opened) } else { setCurrent(opened) }
        close(old)
        rememberForReopening()
    }

    /// Makes the reader of `book`, with everything the session follows of it.
    /// The book being opened is written first, so that a crash in the making or
    /// the load is known at the next launch (`openingBookKey`).
    private func makeOpenReader(for book: Book) -> OpenReader {
        preferences.set(book.id.uuidString, forKey: Self.openingBookKey)
        let lastOpenedBookID = config.config.lastOpenedBookID
        let made = makeReader(book)
        // At once, not as a view appears: a Play from the AirPods, or a request
        // to play the book, may come first, and it plays a sound.
        made.soundEffectService = soundEffects
        let opened = OpenReader(
            reader: made,
            lastOpenedBefore: book.lastOpened,
            lastOpenedBookIDBefore: lastOpenedBookID
        )
        follow(opened)
        readerMade.send(made)
        return opened
    }

    // MARK: - Leaving and Closing

    /// The reader's screen was left, by Back or the scrub. A book open behind,
    /// with the one on screen never played, comes back as it was, and the one
    /// on screen closes. A book never played, moved, or read closes too: it
    /// was opened by mistake, and the Continue row must not name it. Any other
    /// book stays open, playing or not.
    ///
    /// Two books that have not played stay open all the same, since closing
    /// either would lose what the listener was told is coming (FR88):
    /// - one about to play (`isAboutToPlay(_:)`): the listener pressed Play
    ///   while it loaded, or a book that ended, or Next in Folder from a
    ///   book that played, said "Starting: Dune" and Dune is still loading;
    /// - one with no book behind it that a sleep timer goes with
    ///   (`ReaderViewModel.carriesSleepTimerOnAMove`): the timer came with a
    ///   move from a paused book, or was set here, and closing its book
    ///   would stop it without a word.
    ///
    /// The book then left on screen closes as well when it has ended and waits
    /// only for its reader to go: an episode's download is due (B206), or the
    /// Reading List drops its finished books (B216). The listener leaves it
    /// here as they close its window on the Mac.
    func leaveReader() {
        defer {
            if let bookID = current?.bookID,
               library.finishedBooksAwaitingRelease.contains(bookID) || library.feeds.downloadIsDue(ofBook: bookID) {
                library.closeFinishedReader(of: bookID)
            }
        }
        guard let current, !isAboutToPlay(current) else { return }
        // A temporary book has no row to come back by (FR131). So one that plays goes on, and one that is paused closes,
        // played or not, and is gone. (The orchestrator's advice of December 30, which the user has not answered.)
        let isTemporary = temporaryBooks.holds(current.bookID)
        guard isTemporary ? !current.latest.isHeard : !current.hasPlayed else { return }
        // A press that waited for a password is given up with its panel.
        waitingPlay = nil
        if let listening {
            closeOnScreen(current, bringingForward: listening)
        } else if isTemporary || (!current.isEngaged && !current.reader.carriesSleepTimerOnAMove) {
            close(current)
            setCurrent(nil)
        }
        rememberForReopening()
    }

    /// Whether `opened`, the book on screen, is about to play though it has
    /// not played yet: a press of Play waits for its load (`playWhenLoaded`),
    /// or a request to play it waits for its reader to claim as the load
    /// ends (`ReaderAutoplayRequests`), as after "Starting: Dune". A book that
    /// asks for its password is not: nothing plays it until the listener
    /// comes back to its panel.
    private func isAboutToPlay(_ opened: OpenReader) -> Bool {
        opened.reader.unlockPrompt == nil
            && (playWhenLoaded || autoplayRequests.hasRequest(for: opened.bookID))
    }

    /// A move to another book began from the book on screen (Next or
    /// Previous in Folder or in Reading List, FR88): a press of Play that
    /// waited for this book's load is dropped, since the listener has moved
    /// on from it. Otherwise a load ending in the half second before the
    /// book moved to is asked for would play this book over VoiceOver's
    /// "Opening: Dune".
    func noteMoveBegan() {
        waitingPlay = nil
    }

    /// A recording begins, which has paused every book that plays: a book still
    /// to play, for a press of Play or a finished book's request, gives up its
    /// play too. Refused a start as it loaded, it had the reason spoken into
    /// the take.
    func dropWaitingPlays() {
        waitingPlay = nil
        for opened in [current, listening].compactMap({ $0 }) {
            autoplayRequests.discard(for: opened.bookID)
        }
    }

    /// Saves and closes every open book: the one on screen and the one behind
    /// it. A closed reader is finished and never plays again, which is why
    /// nothing calls this from a view's disappearing.
    func closeReader() {
        if let listening {
            setListening(nil)
            close(listening)
        }
        if let current {
            setCurrent(nil)
            close(current)
        }
        rememberForReopening()
    }

    /// Saves and closes the reader of the book `bookID` alone, leaving the
    /// other open book as it was: for a book removed from the library while
    /// it is open behind the screen, which must not stop the other book that
    /// plays on. Nothing happens when the book is not open.
    ///
    /// When the book was the one on screen and another goes on behind it,
    /// that one comes forward, as it does when Back leaves an unplayed
    /// reader (`leaveReader`).
    func closeBook(id bookID: UUID) {
        if let behind = listening, behind.bookID == bookID {
            setListening(nil)
            close(behind, leavingTimerTo: current)
        } else if let onScreen = current, onScreen.bookID == bookID {
            if let behind = listening {
                closeOnScreen(onScreen, bringingForward: behind)
            } else {
                setCurrent(nil)
                close(onScreen)
            }
        } else {
            return
        }
        rememberForReopening()
    }

    /// Hand over the timer before publishing the book behind as the only reader.
    private func closeOnScreen(_ onScreen: OpenReader?, bringingForward behind: OpenReader) {
        if let onScreen { close(onScreen, leavingTimerTo: behind) }
        setListening(nil)
        setCurrent(behind)
    }

    /// Closes the reader of the book `bookID` as `closeBook(id:)` does, but
    /// only with nothing left to hear (`ReaderViewModel.hasNothingLeftToHear`)
    /// or to see in it: the book whose screen shows stays, and so does one
    /// about to play. For the rule that deletes played episodes' downloads, and
    /// for the Reading List's Remove books when finished
    /// (`LibraryViewModel.closeFinishedReader(of:)`, B206, B216).
    private func closeFinishedBook(id bookID: UUID) {
        guard let opened = [current, listening].compactMap({ $0 }).first(where: { $0.bookID == bookID }),
              !(readerScreenShows && opened === current), !isAboutToPlay(opened),
              opened.reader.hasNothingLeftToHear else { return }
        closeBook(id: bookID)
    }

    /// Closes `opened`: it is followed no more, it saves and closes, and, if
    /// the listener never engaged with its book, the book is left as it was:
    /// still "New", still unopened, and not among the recently opened, which a
    /// reader's own saving would otherwise change.
    ///
    /// - Parameter staying: The other open book, when it stays open. A sleep
    ///   timer of `opened`'s reader goes on with it: the listener set the
    ///   timer for their listening, not for one book (B68). One set in a book
    ///   that never played once ended here without a word, while the book
    ///   behind played on.
    private func close(_ opened: OpenReader, leavingTimerTo staying: OpenReader? = nil) {
        opened.stopFollowing()
        endOpening(opened)
        if let staying { leaveSleepTimer(of: opened, to: staying) }
        // Asked first: as its reader closes the finished book may leave the
        // list, which answers only for a book it holds.
        nextInReadingList = opened.reader.holdsFinishedBookOnReadingList
            ? library.readingListContinuation(after: opened.bookID)?.id : nil
        opened.reader.close()
        // Followed no more, it is not heard to stop (`readerChanged`).
        if opened.latest.isHeard { library.bringWhatWaitsOnceClosed() }
        // A temporary book goes with its reader (FR131), and one that was saved to the library lets its private copy go.
        // Neither leaves anything to put back in the listener's library.
        guard opened.reader.libraryViewModel === library else {
            // Whatever closed it, nothing that the listener changed goes without the question that the setting asks for.
            // A book that is being saved has its answer.
            if let asked = temporaryBooks.readerClosedAskingAfterwards(ofBook: opened.bookID) {
                if temporaryBooks.isSaving(asked.id) { saveClosedBook(asked) } else { temporaryBookQuestions.append(asked) }
            }
            return
        }
        guard !opened.isEngaged else { return }
        if library.bookByID(opened.bookID)?.lastOpened != opened.lastOpenedBefore {
            library.updateBook(id: opened.bookID) { $0.lastOpened = opened.lastOpenedBefore }
        }
        if config.config.lastOpenedBookID == opened.bookID.uuidString,
           opened.lastOpenedBookIDBefore != opened.bookID.uuidString {
            config.config.lastOpenedBookID = opened.lastOpenedBookIDBefore
            config.scheduleSave()
        }
    }

    /// `opened` is no longer being opened, because its load ended or it
    /// closed: its mark in the crash guard goes, if it is still the one
    /// written, and any hold begun for the wait ends.
    private func endOpening(_ opened: OpenReader) {
        if preferences.string(forKey: Self.openingBookKey) == opened.bookID.uuidString {
            preferences.removeObject(forKey: Self.openingBookKey)
        }
        opened.endHoldOnLoad?()
        opened.endHoldOnLoad = nil
    }

    /// Makes `opened` the reader on screen, publishing it and its snapshot, ending
    /// a press that waited for the book before it, and making it the target of
    /// a remote Play.
    private func setCurrent(_ opened: OpenReader?) {
        current = opened
        // A press that waited belonged to the book that was on screen.
        waitingPlay = nil
        // One rule for which book a remote Play reaches: the one on screen,
        // as the magic tap does. Nothing else on iOS focuses a reader
        // (`NowPlayingSession.focus()`).
        opened?.reader.nowPlayingService.focus()
        reader = opened?.reader
        snapshot = opened?.latest
    }

    /// Makes `opened` the reader behind, publishing it and its snapshot.
    private func setListening(_ opened: OpenReader?) {
        listening = opened
        listeningReader = opened?.reader
        listeningSnapshot = opened?.latest
    }

    // MARK: - Engaging

    /// The listener engaged with the book on screen: its first Play, its first
    /// move, or Book content taking focus. Only then does the book count as
    /// opened, so a mistaken double-tap on a row leaves it as it was.
    func noteBookEngaged() {
        guard let current else { return }
        engage(current)
    }

    /// Counts `opened`'s book as opened, once.
    private func engage(_ opened: OpenReader) {
        guard !opened.isEngaged else { return }
        opened.isEngaged = true
        owner(of: opened.bookID).markBookOpened(opened.bookID)
    }

    // MARK: - Play and Pause

    /// Plays or pauses the book on screen, as its Play button does. A press
    /// while it loads waits for the load to end (`playWhenLoaded`), and a
    /// second one takes it back. While a finished book's request to play waits
    /// for it, the book is about to play, so the press means stop.
    func togglePlayPause() {
        guard let reader else { return }
        guard reader.isYetToLoad else {
            reader.togglePlayPause()
            return
        }
        let bookID = reader.book.id
        if autoplayRequests.hasRequest(for: bookID) {
            autoplayRequests.discard(for: bookID)
            waitingPlay = nil
        } else if playWhenLoaded {
            waitingPlay = nil
        } else {
            playOnceLoaded()
        }
    }

    /// Plays the book on screen for the sleep timer, whose sheet, Reset Timer
    /// action, and restart by shaking play the book: now, or once it has
    /// loaded, unless the timer is cancelled first; a book playing is left as
    /// it is.
    ///
    /// The timer then counts for the book the listener hears
    /// (`settleSleepTimer(of:)`), and comes along as this one plays
    /// (`ReaderViewModel.claimPlayback()`).
    func play() {
        guard let current else { return }
        let reader = current.reader
        if !reader.isYetToLoad {
            // Only a timer's Play can still find Where Am I speaking.
            // Listen from Here has just ended it by moving the place.
            reader.playOrResume(forSleepTimer: reader.sleepTimerService.isActive)
        } else {
            // The listener's own press, which may wait already, is not the
            // timer's to take back. It is made anew all the same: one made as
            // an earlier timer faded out would play the book though this one
            // had run out, and one made long ago would lapse before its time.
            let isListenersOwn = playWhenLoaded && waitingPlay?.goesWithTimer == false
            playOnceLoaded(goingWithTimer: reader.sleepTimerService.isActive && !isListenersOwn)
        }
        settleSleepTimer(of: current)
    }

    /// Leaves the sleep timer, when it is that of `opened`, the book on screen,
    /// with the book the listener hears. A book that doesn't play has nothing
    /// for it to pause: one that loads, asks for its password, or couldn't
    /// load, a finished one, whose Play may only say so, and one the system
    /// lets start nothing, as during a call. The timer is then for the book
    /// behind. Left here it paused only this one as it ran out, and the other
    /// played all night (B148). With no book behind, it stands still until this
    /// one plays, as on the Mac.
    private func settleSleepTimer(of opened: OpenReader) {
        let reader = opened.reader
        guard reader.isSilentUnderItsSleepTimer else { return }
        // A book still loading behind takes no timer yet, and closing it, as
        // this one plays, would end one on its way to it.
        if let listening, !listening.reader.isLoading {
            leaveSleepTimer(of: opened, to: listening)
        } else {
            reader.sleepTimerService.pauseCountdown(by: reader.readerID)
        }
    }

    /// Keeps a press of Play for the end of the load of the book on screen,
    /// which the listener engages with by it.
    ///
    /// - Parameter goingWithTimer: Whether the sleep timer asked for the play,
    ///   which goes with it when it is cancelled.
    private func playOnceLoaded(goingWithTimer: Bool = false) {
        guard let current else { return }
        waitingPlay = WaitingPlay(
            for: current.reader, goesWithTimer: goingWithTimer, madeAt: autoplayRequests.currentDate
        )
        engage(current)
    }

    /// Gives the sleep timer, when it is `opened`'s, to `staying`'s reader, now
    /// or as that one's load ends. It counts on there while that book plays,
    /// and stands still until it does.
    private func leaveSleepTimer(of opened: OpenReader, to staying: OpenReader) {
        let reader = opened.reader
        if !staying.reader.playsOrWillPlayOn {
            // Halted while it is this reader's: the other takes the countdown
            // as it finds it, and this one's close could halt it no longer.
            reader.sleepTimerService.pauseCountdown(by: reader.readerID)
        }
        reader.holdSleepTimer(forBook: staying.bookID)
        SleepTimerRegistry.shared.markAsked(forBook: staying.bookID)
    }

    /// VoiceOver's magic tap, the two-finger double tap: with the book on
    /// screen paused, nothing else audible, and Play from VoiceOver's place
    /// on, it plays from the paragraph VoiceOver is on in the formatted text
    /// (`ReaderViewModel.playFromVoiceOverPlace()`, FR78), by Listen from
    /// Here's way in, which counts the book as opened; otherwise it plays or
    /// pauses as from anywhere (`togglePlayPauseFromAnywhere()`).
    /// The gesture is made wherever VoiceOver is, which the remote commands
    /// and the Library's Play button are not, so only it asks.
    ///
    /// - Returns: False when there is no book to play, so that the system's
    ///   own fallback runs.
    func performMagicTap() -> Bool {
        if audible == nil, let reader, !reader.isLoading, reader.playFromVoiceOverPlace() { return true }
        return togglePlayPauseFromAnywhere()
    }

    /// The reader heard now, the one listened to behind the book on screen
    /// first: what the magic tap and the remote commands pause.
    private var audible: OpenReader? {
        [listening, current].compactMap { $0 }.first { $0.reader.isPlaybackActivelyAdvancing }
    }

    /// What the magic tap does, and the fallback of the remote commands: with
    /// anything audible, pauses it; from silence, plays the book on screen, or
    /// else the book in reach (`bookInReach`), opened where the listener is,
    /// and played once it has loaded, as a press of Play would, so a finished
    /// book says what Play says of it. A book read from the Reading List when
    /// the app was last left is read from it again, as a launch reopens it
    /// (`takeReopeningAtLaunch`), and so plays at the list's own speed. After a
    /// finished book read from the list, the list's next book plays, announced
    /// as at a book's end (`nextInReadingList`).
    ///
    /// - Returns: False when there is no book to play, so that the system's
    ///   own fallback runs.
    func togglePlayPauseFromAnywhere() -> Bool {
        if let audible {
            audible.reader.togglePlayPause()
            return true
        }
        if current != nil {
            togglePlayPause()
            return true
        }
        let next = nextInReadingList.flatMap { library.readingList.contains($0) ? library.bookByID($0) : nil }
        guard let book = next ?? bookInReach else { return false }
        // A Play that wakes a killed app opens the book in the background; the
        // app is held until it has loaded, as a hand-over's is (`goOn`).
        let endHold = beginHold("Playing from the lock screen") // l10n: no (a background task's name, in the system's diagnostics only)
        let wasReadFromReadingList = preferences.string(forKey: Self.reopenBookKey) == book.id.uuidString
            && preferences.bool(forKey: Self.reopenFromReadingListKey)
        guard let opened = open(book, readFromReadingList: next != nil || wasReadFromReadingList) else {
            endHold()
            return false
        }
        if next != nil { opened.announceToVoiceOver(EndOfBookWording.starting(book.title)) }
        if opened.isLoading, let holder = current {
            holder.holdUntilLoaded(endHold)
            playOnceLoaded()
        } else {
            endHold()
            opened.playOrResume()
        }
        return true
    }

    /// Both editors leave the book paused until Play. An interruption may
    /// already have paused it, in which case the preview finds nothing to
    /// pause but the end of the call must still leave it quiet (B493).
    func installEditorPauses(
        text: PhoneFileEditorHub, audio: PhoneAudioEditorHub,
        cancelInterruptionResume: @escaping @MainActor () -> Void
    ) {
        let pause: @MainActor () -> Void = { [weak self] in
            cancelInterruptionResume()
            // Unlike a voice preview, closing an editor never resumes a book.
            _ = self?.pauseBookForPreview()
        }
        text.pausePlayingBook = pause
        audio.pausePlayingBook = pause
    }

    /// Pauses the book that plays, whichever of the two readers it is, for
    /// Preview Voice, and returns what plays it on (`PhonePreviewPause`), or
    /// nil when none plays. The pause is the reader's own, without its pause
    /// sound, since the preview is about to speak.
    func pauseBookForPreview() -> (@MainActor () -> Void)? {
        // The two may be one reader; it is paused once.
        var seen: [ObjectIdentifier] = []
        let readers = [listening, current].compactMap { $0?.reader }.filter { reader in
            let id = ObjectIdentifier(reader)
            defer { seen.append(id) }
            return !seen.contains(id)
        }
        return PhonePreviewPause.pause(readers.map { reader in
            let outputsLost = reader.outputsLost
            return PhonePreviewPause.Reader(
                isPlaying: { reader.isPlaybackActivelyAdvancing },
                pause: { reader.pause(playingPauseSound: false) },
                // Headphones that left meanwhile leave the book paused (B508).
                resume: { if reader.outputsLost == outputsLost { reader.playOrResume() } }
            )
        })
    }

    /// The open book that plays, the one on screen or the one behind it, or
    /// that will as Where Am I? ends; nil when none does. Both snapshots are
    /// read: with one book playing behind an unplayed one, the screen's
    /// snapshot alone says nothing plays.
    var playingBookID: UUID? {
        [snapshot, listeningSnapshot].compactMap { $0 }.first(where: \.isHeard)?.bookID
    }

    /// Whether any open book plays (`playingBookID`).
    var isAnyBookPlaying: Bool { playingBookID != nil }

    /// The book a press reaches with no reader to press: the open reader's
    /// book, else the book last opened, else the row opened most recently, else
    /// none.
    var bookInReach: Book? {
        if let open = listening ?? current, let book = row(open.bookID) {
            return book
        }
        if let last = library.lastOpenedBook {
            return last
        }
        return library.library.books
            .filter { $0.lastOpened != nil }
            .max { ($0.lastOpened ?? .distantPast) < ($1.lastOpened ?? .distantPast) }
    }

    // MARK: - Following

    /// Follows `opened` for as long as it is open: a follower of its own reads
    /// the reader a turn of the main queue after each change, and tells only of
    /// a value that differs, so nothing here hears the reader's place move. A
    /// second subscription hears its load end.
    private func follow(_ opened: OpenReader) {
        let follower = ReaderSnapshot(of: opened.reader) { PhoneReaderSnapshot(of: $0) }
        opened.follower = follower
        opened.latest = follower.value
        follower.$value
            .sink { [weak self, weak opened] latest in
                guard let self, let opened else { return }
                self.readerChanged(opened, to: latest)
            }
            .store(in: &opened.subscriptions)
        opened.reader.$isLoading
            // Heard before the value is stored, and before the rest of the
            // load's end runs: read on the main queue's next turn, by which
            // time the reader has claimed any request to play.
            .receive(on: DispatchQueue.main)
            .removeDuplicates()
            .filter { !$0 }
            .sink { [weak self, weak opened] _ in
                MainActor.assumeIsolated {
                    guard let self, let opened else { return }
                    self.loadEnded(opened)
                }
            }
            .store(in: &opened.subscriptions)
        // A download that failed or was cancelled leaves the reader loading,
        // for its Try Again or Download. The opening ends here all the same, as
        // with a load that fails, and so does a press of Play that waited for
        // the book. Still marked as opening, the book was blamed at the next
        // launch for TextMouth's end, and the one listened to stayed closed.
        opened.reader.$cloudPhase
            .filter { $0?.endsTheOpening == true }
            .sink { [weak self, weak opened] _ in
                guard let self, let opened else { return }
                self.endOpening(opened)
                if opened === self.current { self.waitingPlay = nil }
            }
            .store(in: &opened.subscriptions)
    }

    /// Publishes `latest`, `opened`'s snapshot. The first time its book plays,
    /// it counts as opened and played; and the book on screen playing closes
    /// the book behind it, which the start itself has paused, and whose sleep
    /// timer it has taken (`ReaderViewModel.claimPlayback()`).
    private func readerChanged(_ opened: OpenReader, to latest: PhoneReaderSnapshot) {
        let hasStopped = opened.latest.isHeard && !latest.isHeard
        opened.latest = latest
        // What imports have to tell has waited for the book to stop (FU52).
        if hasStopped { library.bringWhatWaitsOnceClosed() }
        if opened === current {
            snapshot = latest
        } else if opened === listening {
            listeningSnapshot = latest
        }
        guard latest.isPlaying, !opened.hasPlayed else { return }
        opened.hasPlayed = true
        engage(opened)
        if opened === current, let behind = listening {
            setListening(nil)
            // The last press wins: a book that ended behind the screen no
            // longer goes on to the next, nor does a next one loading there
            // play when it is opened again.
            behind.reader.cancelPendingMoves()
            autoplayRequests.discard(for: behind.bookID)
            close(behind)
            rememberForReopening()
        }
    }

    /// `opened`'s load ended, loaded or not: it is no longer being opened, a
    /// hand-over's hold ends, and a press of Play that waited plays the book on
    /// screen, if it loaded; one that failed has nothing to play. For a book
    /// that asks for its password, the press goes on waiting: it loads once it
    /// is unlocked.
    private func loadEnded(_ opened: OpenReader) {
        endOpening(opened)
        guard opened === current, !opened.reader.isYetToLoad else { return }
        let request = playWhenLoaded ? waitingPlay : nil
        waitingPlay = nil
        guard let request, opened.reader.loadErrorMessage == nil else { return }
        opened.reader.playOrResume(forSleepTimer: request.goesWithTimer)
    }

    // MARK: - Reopening

    /// Keeps the book in reach for the next launch, or, with none open, keeps
    /// nothing: the one behind the screen's when there is one, since the
    /// screen's has not been played.
    private func rememberForReopening() {
        // A temporary book is never the one to open again (FR131): the next launch's library doesn't hold it.
        guard let kept = [listening, current].compactMap({ $0 }).first(where: { !temporaryBooks.holds($0.bookID) }) else {
            forgetReopening()
            return
        }
        preferences.set(kept.bookID.uuidString, forKey: Self.reopenBookKey)
    }

    /// The app is leaving the foreground: keeps whether the reader's screen
    /// showing is the kept book's, and whether that book is read from the
    /// Reading List, so the next launch can open it as it was.
    func noteAppLeavingForeground(readerScreenShowing: Bool) {
        rememberForReopening()
        guard let kept = listening ?? current else { return }
        preferences.set(readerScreenShowing && kept === current, forKey: Self.reopenShowsReaderKey)
        preferences.set(kept.reader.isOpenedFromReadingList, forKey: Self.reopenFromReadingListKey)
    }

    /// The book kept for reopening, as the next launch would open it: none
    /// while the app ended opening a book, and none once that book has left the
    /// library. It changes nothing; `takeReopeningAtLaunch(fileOpened:)` does.
    var bookToReopenAtLaunch: Book? {
        guard openingBookAtLastEnd == nil,
              let saved = preferences.string(forKey: Self.reopenBookKey),
              let bookID = UUID(uuidString: saved) else { return nil }
        return library.bookByID(bookID)
    }

    /// Calls `decide` once the launch can tell whether to open the kept book
    /// again: now, or, for an episode that has ended, once the feeds' records
    /// are read, which say whether its download is due to go (B206).
    func whenReopeningIsKnown(_ decide: @escaping @MainActor () -> Void) {
        let store = library.feeds.store
        guard !store.hasLoaded, let book = bookToReopenAtLaunch, book.isFeedItem, book.restsAtEnd else { return decide() }
        // Published before it is stored, so it is read on the next turn.
        reopeningWait = store.$hasLoaded
            .first(where: { $0 })
            .receive(on: DispatchQueue.main)
            .sink { _ in decide() }
    }

    /// What the app does at launch about the book open when it last ended,
    /// once: it clears what should not be tried again. A file opened at launch
    /// wins over reopening. An episode that has ended and whose download is
    /// due to go is not opened again, which would keep the download from
    /// going (B206).
    func takeReopeningAtLaunch(fileOpened: Bool) -> PhoneLaunchReopening {
        if let opening = openingBookAtLastEnd {
            // The reopen keys were cleared when the guard was (in `init`); not
            // again here, since a book opened since then (a Play from the
            // lock screen) has written keys of its own, which stand.
            openingBookAtLastEnd = nil
            let title = UUID(uuidString: opening).flatMap { library.bookByID($0) }?.title
            return title.map { .closedWhileOpening(PhoneAppWording.closedWhileOpening($0)) } ?? .nothing
        }
        guard !fileOpened, let book = bookToReopenAtLaunch else {
            if !fileOpened { forgetReopening() }
            return .nothing
        }
        if book.restsAtEnd, library.feeds.downloadIsDue(ofBook: book.id) {
            DiagnosticLog.event(.app, "PHONE_REOPEN_PLAYED: the episode heard last has ended and its download is due to go")
            forgetReopening()
            return .nothing
        }
        return .reopen(PhoneReopening(
            book: book,
            showsReaderScreen: preferences.bool(forKey: Self.reopenShowsReaderKey),
            readFromReadingList: preferences.bool(forKey: Self.reopenFromReadingListKey)
        ))
    }

    /// Lets each book that ended in an earlier launch, and that this one has not
    /// opened again, leave the Reading List as its reader's closing would have
    /// (B216). One the listener has gone back over stays.
    func releaseFinishedBooksLeftOpen() {
        for bookID in library.finishedBooksAwaitingRelease
        where library.readingListHoldCounts[bookID] == nil && library.bookByID(bookID)?.restsAtEnd == true {
            nextInReadingList = library.readingListContinuation(after: bookID)?.id
            library.releaseFinishedBookFromReadingList(bookID)
        }
    }

    /// Keeps nothing to reopen.
    private func forgetReopening() {
        Self.forgetReopening(in: preferences)
    }

    /// Removes the three keys that name the book to reopen from `preferences`:
    /// the one place they are listed, so the session's instance and its `init`
    /// (which cannot call an instance method before it has finished) share it.
    private static func forgetReopening(in preferences: UserDefaults) {
        for key in [reopenBookKey, reopenShowsReaderKey, reopenFromReadingListKey] {
            preferences.removeObject(forKey: key)
        }
    }
}

// MARK: - A Book Asked For

/// A book the app asks to have opened, read from a notification on whatever
/// thread posted it, so it belongs to no actor.
private enum BookAskedFor: Sendable {
    /// The book after one that finished, to open and play (`.continueToNextBook`).
    case next(UUID, after: UUID?)
    /// A book to open without playing (`.openBookWindow`): after the book a
    /// command moved from, Next in Folder's or Next in Reading List's, or
    /// after none, as an import's is.
    case open(UUID, after: UUID?)
}

// MARK: - An Open Reader

/// A reader the session holds, with what the session follows of it.
@MainActor
private final class OpenReader {
    /// The reader.
    let reader: ReaderViewModel
    /// Its book, as it opened.
    let bookID: UUID
    /// The book's last opening before this one, given back if the listener
    /// never engages with it.
    let lastOpenedBefore: Date?
    /// The last opened book the configuration named before this reader
    /// recorded its own, given back likewise.
    let lastOpenedBookIDBefore: String
    /// Reads the reader after each change, telling only of a value that
    /// differs.
    var follower: ReaderSnapshot<PhoneReaderSnapshot>?
    /// What the follower last told.
    var latest: PhoneReaderSnapshot
    /// What the session hears of the reader.
    var subscriptions = Set<AnyCancellable>()
    /// Whether the listener has engaged with the book: played it, moved in it,
    /// or read it.
    var isEngaged = false
    /// Whether the book has played since it opened.
    var hasPlayed = false
    /// Ends the holds begun for the wait until the book has loaded.
    var endHoldOnLoad: (@MainActor () -> Void)?

    /// Keeps `endHold`, to run once the book has loaded; a hold kept already
    /// ends too, so a book asked for twice during its load holds the app once
    /// for each and releases both.
    func holdUntilLoaded(_ endHold: @escaping @MainActor () -> Void) {
        let before = endHoldOnLoad
        endHoldOnLoad = {
            before?()
            endHold()
        }
    }

    init(reader: ReaderViewModel, lastOpenedBefore: Date?, lastOpenedBookIDBefore: String) {
        self.reader = reader
        bookID = reader.book.id
        self.lastOpenedBefore = lastOpenedBefore
        self.lastOpenedBookIDBefore = lastOpenedBookIDBefore
        latest = PhoneReaderSnapshot(of: reader)
    }

    /// Hears nothing more of the reader.
    func stopFollowing() {
        follower = nil
        subscriptions.removeAll()
    }
}

// MARK: - A Press of Play That Waits

/// A press of Play that waits for its book to load, with the sleep timer as it
/// was. A timer that has run out since, or begun to fade out, has ended
/// listening, as before the next book of a move starts: the listener may be
/// asleep by the time the book has loaded, which then must not play. Nor must
/// it when the book took too long (`ReaderAutoplayRequest.longestWaitForABook`),
/// or when the headphones have gone since, as it would play on the speaker
/// (B508).
@MainActor
private struct WaitingPlay {
    /// The reader whose book loads.
    private weak var reader: ReaderViewModel?
    /// How often its output had gone (`ReaderViewModel.outputsLost`).
    private let outputsLost: Int
    /// The timer, which the phone's readers share.
    private let timer: SleepTimerService
    /// When it had last ended by itself.
    private let endedBefore: ContinuousClock.Instant?
    /// Whether it was fading out.
    private let wasFadingOut: Bool
    /// A timer can be cancelled and another set before the load ends. The
    /// new timer's own announcement must finish before it can ask for Play.
    private let timerGeneration: Int?
    /// A listener's own press has no timer to take it back.
    var goesWithTimer: Bool { timerGeneration != nil }
    /// When it was made.
    private let madeAt: Date

    /// A press made now, at `madeAt`, for the book `reader` loads.
    init(for reader: ReaderViewModel, goesWithTimer: Bool, madeAt: Date) {
        self.reader = reader
        outputsLost = reader.outputsLost
        timer = reader.sleepTimerService
        timerGeneration = goesWithTimer ? timer.generation : nil
        self.madeAt = madeAt
        endedBefore = timer.endedByItselfAt
        wasFadingOut = timer.isFadingOut
    }

    /// Whether the press still is to play the book at `date`.
    func isWanted(at date: Date) -> Bool {
        guard reader?.outputsLost == outputsLost,
              abs(date.timeIntervalSince(madeAt)) <= ReaderAutoplayRequest.longestWaitForABook else { return false }
        if let timerGeneration {
            return timer.isActive && !timer.isFadingOut && timer.generation == timerGeneration
        }
        // A listener who presses Play as the sound fades is awake.
        if wasFadingOut { return true }
        if timer.isFadingOut { return false }
        return timer.endedByItselfAt == nil || timer.endedByItselfAt == endedBefore
    }
}

// MARK: - Reopening at Launch

/// A book to open again at launch, as it was when the app last left the screen.
struct PhoneReopening: Equatable {
    /// The book, opened paused at its place.
    let book: Book
    /// Whether its reader's screen was showing, and so is pushed again.
    let showsReaderScreen: Bool
    /// Whether it was being read from the Reading List.
    let readFromReadingList: Bool
}

/// What the app does at launch about the book open when it last ended.
enum PhoneLaunchReopening: Equatable {
    /// Nothing: no book was open, a file opened at launch comes first, or the
    /// book has left the library.
    case nothing
    /// Open this book again.
    case reopen(PhoneReopening)
    /// The app ended while opening a book, which is not opened again; say this,
    /// with low priority.
    case closedWhileOpening(String)
}
