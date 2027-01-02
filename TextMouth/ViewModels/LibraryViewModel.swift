import SwiftUI
import Combine
import ZIPFoundation
import TextMouthBase
import TextMouthFeeds
import TextMouthSearch

enum LibrarySortField: String, CaseIterable, Codable {
    case title = "Title" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case author = "Author" // l10n: no (stored id: config.json keeps it; `title` is shown)
    /// The books of one series together, in the order of their numbers
    /// (FU100). A TextMouth without it keeps the saved name and shows Title.
    case series = "Series" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case dateAdded = "Date Added" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case lastOpened = "Last Opened" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case fileSize = "File Size" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case manual = "Manual Order" // l10n: no (stored id: config.json keeps it; `title` is shown)

    /// The field's name as the interface shows and speaks it. The raw value
    /// is what config.json keeps.
    var title: String {
        switch self {
        // Translators: Field label (marker, recording, Edit Details) and Sort option (books and feed-only views).
        case .title: return InterfaceText.line("common.title", "Title")
        // Translators: Edit Details field label (VoiceOver); Sort menu, view editor, window title, announcements.
        case .author: return InterfaceText.line("common.author", "Author")
        // The word Book Settings labels the series with.
        case .series: return BookDetailsWording.seriesField
        // Translators: Sort option (menu, view editor, title, announcements) and view filter condition.
        case .dateAdded: return InterfaceText.line("common.dateAdded", "Date Added")
        // Translators: Book Settings row; Sort option in menu, view editor, window title, and announcements.
        case .lastOpened: return InterfaceText.line("common.lastOpened", "Last Opened")
        // Translators: Sort option (by file size) in Sort menu, view editor, window title, and announcements.
        case .fileSize: return InterfaceText.line("librarySortField.title.fileSize", "File Size")
        // Translators: Sort option (hand-arranged, no direction) in Sort menu, view editor, title, and announcements.
        case .manual: return InterfaceText.line("librarySortField.title.manual", "Manual Order")
        }
    }

    var accessibilityLabel: String { title }
}

/// The views of the library a Library window shows, as its View picker
/// names them, in the picker's order. Folders shows one folder at a time;
/// the others list books from every folder: all of them, those never
/// opened, those opened lately, and those in the reading list. Unopened
/// replaced No Folder, which listed the root's books; Folders still lists
/// those at the root. Recently Opened was called Recent until FR13.
enum LibraryCategory: String, CaseIterable, Codable {
    case folders = "Folders" // l10n: no (stored id: config.json keeps the view's name as written; built-in view names stay English)
    case allItems = "All Items" // l10n: no (stored id: config.json keeps the view's name as written; built-in view names stay English)
    /// Every book never opened, from every folder, and the feeds with items
    /// not yet played.
    case unopened = "Unopened" // l10n: no (stored id: config.json keeps the view's name as written; built-in view names stay English)
    /// The books opened last, newest first, and of each feed's episodes
    /// and articles the one opened last (FR11): named for what it lists,
    /// as the listener asked on October 9, 2026 (FR13).
    case recent = "Recently Opened" // l10n: no (stored id: config.json keeps the view's name as written; built-in view names stay English)
    /// The reading list (FR09): books from any folder, in the order the
    /// user arranges, which no sort changes.
    case readingList = "Reading List" // l10n: no (stored id: config.json keeps the view's name as written; built-in view names stay English)

    /// What the category Unopened replaced was called. A category saved
    /// under that name reads as Unopened.
    static let formerNoFolderName = "No Folder" // l10n: no (stored id: a name an older library saved)
    /// What Recently Opened was called until FR13. A category saved under
    /// that name reads as Recently Opened, and is saved under its new name
    /// from then on; its sort is kept under the same key (`__recent__`).
    static let formerRecentName = "Recent" // l10n: no (stored id: a name an older library saved)
    /// The key that category's sort was saved under. It is read as the
    /// Unopened sort until one is chosen at Unopened (`Library.sortSetting(at:)`)
    /// and never written, and no folder can take it as a name.
    static let formerNoFolderSortSettingsKey = "__noFolder__"

    /// Key used to store per-category sort settings in folderSortSettings.
    /// Folder category uses the actual folder path; other categories use
    /// a reserved key that cannot collide with real folder paths. The
    /// Reading List's is reserved too, though no sort is ever saved under
    /// it: the list keeps its own order (`LibraryLocation.keepsItsOwnOrder`).
    var sortSettingsKey: String? {
        switch self {
        case .folders:     return nil  // uses folder path instead
        case .allItems:    return "__allItems__"
        case .unopened:    return "__unopened__"
        case .recent:      return "__recent__"
        case .readingList: return "__readingList__"
        }
    }

    /// The default sort setting for this category when no user preference
    /// exists: newest first for Recent (by last opened) and for Unopened (by
    /// date added, since no unopened book has been opened), the list's own
    /// order for the Reading List, which is its only one, and title
    /// ascending elsewhere.
    var defaultSortSetting: FolderSortSetting {
        switch self {
        case .recent:      return .recentDefault
        case .unopened:    return .unopenedDefault
        case .readingList: return .readingListOrder
        default:           return .defaultSort
        }
    }

    /// Reads a category by the name it was saved under: its own name, or a
    /// former one, "No Folder" for Unopened, which replaced it, and "Recent"
    /// for Recently Opened (FR13); nil for any other name. The decoder and
    /// the Library views' stored identities (`LibraryViewID`) read names
    /// this one way, so nothing saved under an old name fails to load.
    init?(savedName name: String) {
        if let category = LibraryCategory(rawValue: name) {
            self = category
        } else if name == Self.formerNoFolderName {
            self = .unopened
        } else if name == Self.formerRecentName {
            self = .recent
        } else {
            return nil
        }
    }

    /// Reads a saved category by its name (`init(savedName:)`), so nothing
    /// saved under an old name fails to load. Saving still writes the name
    /// itself.
    init(from decoder: Decoder) throws {
        let name = try decoder.singleValueContainer().decode(String.self)
        guard let category = LibraryCategory(savedName: name) else {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "No library category is named \(name)." // l10n: no (damage reason: stays English, question 3)
            ))
        }
        self = category
    }
}

/// App-level library data and operations.
/// Per-window navigation state (folder path, category, search) lives in the views.
@MainActor
final class LibraryViewModel: ObservableObject {
    /// Survives replacing the entire library, including a reset to an empty one.
    let home: LibraryHome
    /// When this model was made. Nothing that it imported is older.
    let madeAt = Date()
    /// The Mac uses the system Trash and never scans the phone's store.
    var recentlyDeleted: RecentlyDeletedBooks?
    /// Where the Library window, on the iPhone the Library screen, is now:
    /// the view and folder it shows, which it sets as it moves and Search
    /// Library's "Search in" reads (DR02); nil until a Library has shown.
    /// With several Library windows open it is the one that moved last.
    var shownLocation: LibraryLocation?

    /// Published sends the new value before didSet. Even the first subscriber
    /// to see a reset must receive a library that still owns its home.
    var library: Library {
        get { libraryValue }
        set {
            // A private library never takes the place of the listener's.
            guard LibraryHome.acceptsSharedWrite(home != .shared || newValue.home == .shared) else { return }
            libraryValue = newValue.inHome(home)
        }
    }
    /// Each change, including the initial value, as the reader sees it.
    var libraryPublisher: Published<Library>.Publisher { $libraryValue }

    /// Offer the change to the list cache before updating the open readers.
    @Published private var libraryValue: Library {
        didSet {
            listCache.libraryDidChange(from: oldValue, to: libraryValue)
            bookUpdates.libraryDidChange(libraryValue)
            if oldValue.folders != libraryValue.folders { noteFormerFolders(oldValue.folders) }
            // The sync's recorder compares the library with what it last
            // recorded, a moment after the last change; inert until a sync
            // folder is set up (FR43).
            if home == .shared { SyncCenter.shared.libraryDidChange() }
        }
    }
    /// The lists Library windows show, each derived once and kept until a
    /// change it depends on (TODO PERF10); read through
    /// `displayedBooks(at:matching:)` and `bookCount(inFolderTree:)`.
    let listCache = LibraryListCache()
    /// Tells open readers when the library changes or moves their book.
    let bookUpdates = LibraryBookUpdates()
    /// The folders renamed, moved or deleted since TextMouth opened: the ID of each by the path it had, by which an
    /// import chosen for one finds it again (`folderNow(at:)`).
    var formerFolders: [String: UUID] = [:]
    /// Begins work the system must let finish should the app leave the
    /// screen, and returns what ends it (`PhoneLifeCycle.beginHold`): a
    /// folder move holds the iPhone app until the index on disk names every
    /// package's new place (`performLibraryTransition`). The device stays
    /// awake meanwhile (`LibraryWorkPower`).
    var beginHold: @MainActor (_ name: String) -> (@MainActor () -> Void) = { _ in {} }
    /// Keeps the cloud notes saying whether sync is on (`observeSyncStatus()`, FR43).
    var syncStatusSubscription: AnyCancellable?
    /// The name of the device that wrote the winning value of a sync key in the
    /// last merge (`SyncCenter.deviceName(forKey:)`); a test gives its own.
    var syncDeviceName: @MainActor (SyncKey) -> String? = { SyncCenter.shared.deviceName(forKey: $0) }
    /// Tells the sync that the library was read from the disk again (`SyncCenter
    /// .libraryWasReadAgain()`); a test gives its own.
    var syncAfterReadingAgain: @MainActor () -> Void = { SyncCenter.shared.libraryWasReadAgain() }
    /// Keeps the books kept on all devices current (`observeSyncStatus()`, FR43).
    var syncKeptSubscription: AnyCancellable?
    /// The reading list (FR09), as the library holds it: its books in
    /// reading order and its options. Changed only through the functions in
    /// LibraryViewModel+ReadingList, each of which saves the index.
    var readingList: ReadingList {
        library.readingList
    }
    /// How many rows this TextMouth cannot read and keeps as they are
    /// (V03): books a newer TextMouth added, those of library.json and
    /// those of every feed's index (`Library.unreadableRowCount`). Storage
    /// settings say so.
    var booksNeedingNewerTextMouth: Int {
        library.unreadableRowCount
    }
    /// The books the reading list's Skip Finished Books passes over (FR09):
    /// those Books Finished counts (`ReadingStats.finishedBookIDs`), which a
    /// book joins when it is played or read to its end and stops there or
    /// continues to the next book (`ReadingStatsService.markBookFinished`).
    /// That is a deliberate record, unlike a position near the end, which
    /// may be saved short of it (P07); a book counted once stays counted,
    /// even when read again. Tests give their own.
    var finishedBookIDs: @MainActor () -> Set<UUID> = { ReadingStatsService.shared.stats.finishedBookIDs }
    /// The cloud commands that keep the reading list's books on this Mac in
    /// a cloud library (`observeReadingListKeeping()`,
    /// `setKeepsReadingListBooks(_:)`); tests give their own, over their
    /// own kept books and cloud states.
    var cloudCommands: LibraryCloudCommands = .shared
    /// Where readers are between checkpoints (TODO PERF11), which the rows
    /// and the summary bar show: `updateLiveReadingPosition` reports there
    /// instead of changing the library, so a playing reader no longer
    /// publishes this model once a second.
    let livePositions = LiveReadingPositions()
    /// What the library alert says. Only `presentWaiting()` sets it and
    /// the title, so no message takes another's place before it is heard.
    @Published private(set) var errorMessage: String?
    /// The library alert's title, or nil for "Error", which most of its
    /// messages are. An import that ends without bringing anything in, and
    /// without failing, has a title of its own (October 13, 2026).
    @Published private(set) var errorTitle: String?
    /// The files the library alert tells of that are still on the iPhone,
    /// though not in the library: its buttons try them again, remove them or
    /// keep them (B274). Empty for every other alert, and on the Mac.
    @Published private(set) var errorFiles: [URL] = []
    /// The names of the sent files that Try Again has imported again. An alert
    /// that nothing came of them once more begins by saying so: in the same
    /// words as the first, it would sound as if the press did nothing (B318).
    var filesTriedAgain: Set<String> = []
    /// Whether the library alert shows. Once it closes, however it is
    /// closed, the title goes back to "Error", so the next alert, raised
    /// anywhere, is never given a title meant for another, and what waited
    /// behind this one follows.
    @Published var showError = false {
        didSet {
            if showError {
                isAlertUp = true
            } else {
                errorTitle = nil
                onceClosed { [weak self] in self?.alertHasClosed() }
            }
        }
    }
    /// The Library windows the alert came up in, the question of Remove, the options of the index recovery, and the password
    /// sheet (`placePasswordSheet(chosenIn:)`). With two windows open, only that one shows it
    /// (`LibraryWindowRouter.shows(_:whatCameUpIn:)`): both did until 0.6.21 (FU145).
    private(set) weak var alertWindow: PlatformWindow?
    weak var removalWindow: PlatformWindow?
    weak var recoveryWindow: PlatformWindow?
    weak var passwordWindow: PlatformWindow?
    /// Knows the open Library windows. A test gives its own.
    var windowRouter = LibraryWindowRouter.shared
    /// Runs work once the alert, or a question's sheet, has closed: a moment
    /// after its binding fell. A test of the order things come in gives a
    /// shorter wait.
    var onceClosed: @MainActor (@escaping AnnouncementResults.Work) -> Void = VoiceOverAnnouncer.afterSheetCloses
    /// Whether the library alert shows or, for a moment more, still closes.
    @Published private(set) var isAlertUp = false
    /// The messages the library alert has still to show, oldest first
    /// (`presentAlert`). Only the visible alert needs publishing.
    /// A slice drops one group without shifting every following message.
    private var waitingAlerts: ArraySlice<WaitingAlert> = []
    /// Book IDs currently open in a reader window. A book that leaves it
    /// drops its live position (TODO PERF11): its reader saved its position
    /// to the library as it closed, and the row shows that one again. The
    /// audio editing activity follows them, so the original policy never
    /// deletes an open book's original (FR04).
    @Published var openBookIDs: Set<UUID> = [] {
        didSet {
            livePositions.keepOnly(openBookIDs)
            audioEditActivity.setOpenInReaders(openBookIDs)
        }
    }
    /// How many readers are open for each book, from `registerOpenBook` to
    /// `unregisterOpenBook`: a book stays in `openBookIDs` until its last reader
    /// closes, since two windows may show one book.
    var openReaderCounts: [UUID: Int] = [:]
    /// The readers themselves, for Book Settings in the Library (FR112).
    let openReaders = OpenReaders()
    /// The books whose registration changed since `openBookIDs` last
    /// followed: it is published on the main queue's next turn, never while
    /// a reader is built inside SwiftUI's update (B22). Empty when none waits.
    var openBookIDsToPublish: Set<UUID> = []
    /// Which books' audio is in use in a way an original must stay for:
    /// open in a reader (mirrored from `openBookIDs`), or being edited or
    /// rendered (FR04, `AudioOriginalSweep`).
    let audioEditActivity = AudioEditActivity()
    /// The books whose rows begin or stop saying "Locked", each time a look
    /// at their files finds some (`lookForProtectedBooks(among:)`).
    let lockedNotesChanged = PassthroughSubject<Set<UUID>, Never>()
    /// The books whose downloads a synced library is taking off this
    /// device now (FR46), which the editors, an export, a transcription,
    /// and a sync's removal wait for.
    let booksBeingFreed = BooksBeingFreed()
    /// The books whose conversions a removal is stopping now
    /// (`readyForRemoval(_:)`, FU81).
    var booksBeingRemoved: Set<UUID> = []
    /// The books being edited with Edit Text, whose feed downloads the
    /// feeds' rules leave for their next pass (`feedBooksInUse`): the app's
    /// sessions, unless a test gives the model sessions of its own.
    var textEditSessions: BookTextEditSessions = .shared
    /// Which engine runs the filters of audio edits: the installed ffmpeg or
    /// TextMouth's own, as the setting and this Mac say (FR04); a test can
    /// choose one, so its results never depend on what this Mac has.
    var audioFilterEngine: () -> AudioFilterEngine = { AudioFilterEngine.current() }

    /// All windows share one launch scan and one line of drafts to reopen.
    let textDrafts = TextDraftRecovery()

    /// A returning editor waits for B85's sheets, including one in the
    /// process of closing. Even when its drive is absent the window
    /// can show the editor and the reason the save failed.
    var canReturnToText: Bool {
        !isAlertUp && !isImportAsking && phoneImportSheet == nil && dataDirectoryMove == nil
            && listenerPlace() != .away && !isCoveredOrAboutToBe
    }

    /// The questions imports are waiting to ask, one at a time and in the
    /// order they arose (TODO I01): whether to replace or keep a duplicate,
    /// whether to delete an original file, and whether to put a ZIP
    /// archive's books in a folder of their own. Only the import and
    /// question code in LibraryViewModel+Import and LibraryViewModel+Duplicates
    /// changes it; each Library window's question sheet shows its current
    /// question (`ImportDecisionPresenter`).
    @Published var importDecisions = ImportDecisionQueue() {
        didSet { importQuestionsChanged() }
    }
    /// What imports have left to tell until the listener can hear it
    /// (`bringWhatWaitsOnceClosed()`). The import and question code adds to
    /// it.
    var importWordsToTell = ImportWordsToTell()
    /// Where the listener is now, which those words wait for (`wordsWait`);
    /// a test says where.
    var listenerPlace: @MainActor () -> ListenerPlace = { .current }
    /// Whether a sheet or an editor covers the screen that the library alert
    /// comes up over, which the alert then waits for (`waitForCoverToGo()`);
    /// a test says whether.
    var isScreenCovered: @MainActor () -> Bool = { ListenerPlace.isLibraryCovered }
    /// Whether something covers the screen or is about to. The sheet of the
    /// index recovery opens with TextMouth (B98), just when a file another
    /// app sent or a text left behind can ask something too, and of two
    /// asked for at the same moment iOS shows neither (B85). The library's
    /// recovery goes first.
    private var isCoveredOrAboutToBe: Bool {
        isScreenCovered() || (Self.alertAndQuestionsTakeTurns && showIndexRecoveryOptions)
    }
    /// A hosted unit test has no SwiftUI sheet unless it simulates one.
    var watchesPhoneImportSheet = !TextMouthRuntime.current.hostsTestBundle
    /// Whether `waitForCoverToGo()` is to look again.
    private var looksForCoverToGo = false
    /// Imports share the screen's queue. A test can supply its own voice.
    var importResults = VoiceOverAnnouncer.results
    /// Hold later imports for a single summary until the active one ends.
    private var sayingImport: String?
    /// The phone keeps the last launch's import report until its turn
    /// with VoiceOver ends, even when several results are read together.
    var launchImportReport: (sentence: String, finished: AnnouncementResults.Work)?

    /// The phone records what an archive brought in as its books are in,
    /// before any question about them, and retires the report (nil) once
    /// the question about its folder settles.
    var archiveReport: ((URL, ZipImportResult?) -> Void)?

    /// Told as the import of the file or folder at a URL ends, with the books
    /// that now hold all of it, or nil if anything of it is in none. After an
    /// archive's file come its later volumes: those it was read from, or, if
    /// it was not read, those chosen with it (B281). The iPhone keeps a file
    /// another app sent until the library has it (B274), and answers with
    /// those that stay.
    var importEnded: ((_ sources: [URL], _ books: [UUID]?) -> [URL])?

    /// Told that a transcript or page file beside the file at a URL is in no
    /// book after all, though the library has that file's book: the listener
    /// discarded the new copy it came in with (`withItsBook`), or Replace
    /// Existing kept the older copy's transcript. The iPhone then keeps what
    /// another app sent of them (B281).
    var companionsLeftOut: ((_ source: URL, _ withItsBook: Bool) -> Void)?

    /// Tells `importEnded` that the import of `sources` ended, all of it in
    /// `books`, including books skipped as duplicates. Pass nil if anything
    /// is unaccounted for.
    /// - Returns: The files that stay on this device, for the alert that tells
    ///   of the end to offer again (`presentAlert`).
    @discardableResult
    func endImport(of sources: [URL], wholeIn books: [UUID]?) -> [URL] {
        importEnded?(sources, books) ?? []
    }

    /// The selections with protected books that were added while a question
    /// of the password sheet was up, in order (`askForPasswords(of:proceed:)`).
    /// Each keeps its own destination and continuation.
    var waitingProtectedImports: ArraySlice<ImportPasswordRequest> = []

    /// The books whose readers an import opens once the Mac asks for no
    /// password, in order (`openReader(afterImportOf:)`).
    var waitingReaders: [UUID] = []

    /// The books imports added locked that no question has asked about yet
    /// (FU10, `askAboutLockedArrivals()`). Their readers wait too.
    var lockedArrivals: [UUID] = []

    /// The question about protected books being added, while one waits for
    /// its answer (FR41, `ImportPasswordRequest`): a sheet, on the Mac of one
    /// Library window (`passwordWindow`).
    @Published var importPasswordRequest: ImportPasswordRequest? {
        didSet { importQuestionsChanged() }
    }

    /// The question a protected or large archive being imported asks, while
    /// its import waits for the answer (FR65, FR66, `CollectionQuestion`);
    /// shown in the same sheet as `importPasswordRequest`, on the Mac and
    /// the iPhone.
    @Published var collectionQuestion: CollectionQuestion? {
        didSet {
            if collectionQuestion == nil { advanceProtectedImports() }
            importQuestionsChanged()
        }
    }

    /// Book removal confirmation (supports single or multi-book removal)
    @Published var showRemoveBookDialog = false
    @Published var pendingRemoveBooks: [Book] = [] {
        didSet { pendingRemovalSharing = removalSharing(pendingRemoveBooks) }
    }
    /// Capture once when the command asks, never on every window redraw.
    private(set) var pendingRemovalSharing = RemovalSharing()

    /// Last folder path a book was moved to, used as default in move sheet
    @Published var lastMovedFolderPath: String = ""

    /// Whether any import is queued or running, which shows the import
    /// overlay in every Library window.
    @Published var isImporting = false
    /// What the import overlay shows: an object of its own, which only the
    /// overlay observes, so the many reports of a ZIP batch never redraw
    /// the Library windows' lists (FR10, as TODO PERF12 did for the text
    /// extraction's progress).
    let importProgress: ImportProgress
    let importOperationQueue = SerialImportQueue()
    /// What hears a talking book's audio to name its chapters as the library
    /// imports an archive (FMT63): the system's recognizer, on the Mac and
    /// the iPhone alike (D4), whose Add to Library and files from other apps
    /// reach the same import (`importZipAsync`). Tests give a stand-in that
    /// loads no speech model.
    var chapterNames: any ChapterNameTranscriber = FileImportService.systemChapterNames
    /// Opens a book's reader window, as an import that was asked to open its
    /// book does once the book is in the library. The app posts
    /// `.openBookWindow`, which the window router hands to one window (TODO
    /// A05); tests replace it to see which book an import opens without
    /// opening a window.
    var readerOpener: @MainActor (UUID) -> Void = { bookID in
        NotificationCenter.default.post(name: .openBookWindow, object: bookID)
    }
    /// Hears that the listener's work was kept in the book named where its row shows nothing of it, as in a transcript, in
    /// described pictures, in edited audio or in this device's preferences. The registry of the open temporary books sets it for theirs, since a changed
    /// one is asked about before it goes (`TemporaryBookSessions.noteChanged(_:)`, FR131).
    var workKept: @MainActor (UUID) -> Void = { _ in }
    /// Shows a changed temporary book that came back as the app started (FR131), by its ID. Nil opens a reader for each,
    /// as the Mac does; the iPhone's session asks about each instead, since it shows one reader.
    var temporaryBookReturner: (@MainActor (UUID) -> Void)?
    /// Closes whatever has a book open, before the book's files are deleted,
    /// taken off this device, or replaced: a deleted book would otherwise
    /// play on, with no row left to stop it from. The iPhone's one session
    /// sets it (`PhoneSession.closeBook(id:)`), and its app has the reader's
    /// screen left too (`PhoneAppModel.closeReader(ofBook:)`). The Mac's
    /// windows set it as well (`BookWindows.close(_:)`, B273), where only a
    /// removal reaches it (`closesReaders`).
    var readerCloser: @MainActor (UUID) -> Void = { _ in }
    /// Closes the reader that has a book open only if nothing is left to hear
    /// or to see in it, for the rule that deletes played episodes' downloads
    /// and the reading list that drops its finished books
    /// (`closeFinishedReader(of:)`, B206, B216). The iPhone's session sets it;
    /// the Mac's reader windows are the listener's to close, so there it does
    /// nothing.
    var finishedReaderCloser: @MainActor (UUID) -> Void = { _ in }
    /// Whether the commands that keep the book, Replace Existing, Remove
    /// Download, and Reload from Web, close its reader too, as the iPhone's
    /// session has it, where a played book stays open behind the Library. On
    /// the Mac, where an open book has its window, it refuses them (B192).
    var closesReaders = false
    /// The book that plays now, and that `readerCloser` stops, for the
    /// question before a deletion (`deletionMessage(_:deleting:)`) and the
    /// hints of the other commands that close it (`hint(_:closing:)`):
    /// `PhoneSession.playingBookID`, or a reader's window's on the Mac.
    var playingBookID: @MainActor () -> UUID? = { nil }
    /// The question about the unsaved edits of the audio of the books named,
    /// which the listener's removal would lose, or nil when there are none.
    /// It is asked, and its answers carried out, as it is called; its result
    /// is false when the listener keeps the books. The Mac's audio editor
    /// sets it (`AudioEditorWindowController.reviewBeforeRemoval(of:)`); the
    /// iPhone refuses to remove a book whose editor is open.
    var unsavedEditsReview: @MainActor (Set<UUID>) -> (@MainActor () async -> Bool)? = { _ in nil }
    /// Whether the audio editor of the book named records, or is at work, so
    /// that the book can't be removed now (`workRefusal(of:cloud:)`). The
    /// Mac's audio editor sets this too (`AudioEditorWindowController.isAtWork(on:)`).
    var audioEditorIsAtWork: @MainActor (UUID) -> Bool = { _ in false }
    /// Whether an import offers to transcribe the book it added (FR05):
    /// the setting and this Mac's system decide (`TranscriptionOffers`);
    /// tests replace it to offer without either.
    var offersTranscription: @MainActor (Book) -> Bool = { TranscriptionOffers.offersTranscription(of: $0) }
    /// Removes the package of a book Replace Existing replaced, once the new
    /// copy is committed (ST04), to the Trash when the flag is true and for
    /// good otherwise (`DuplicateReplacement.removeReplacedPackage`); tests
    /// replace it to make the removal fail.
    var removesReplacedPackage: @MainActor (Book, Bool) throws -> Void = { book, movesToTrash in
        try DuplicateReplacement.removeReplacedPackage(of: book, movesToTrash: movesToTrash)
    }
    /// The Edit Text editor whose session of a replaced book ends, saying
    /// so (ST04): the app's, made only when a session is to end; tests give
    /// their own, with the sessions they give `textEditSessions`.
    var bookTextEditor: @MainActor () -> BookTextEditor = { BookTextEditor.shared }
    /// What transcribes the books: the app's center, unless a test gives its own.
    var transcriptions: @MainActor () -> TranscriptionJobCenter = { TranscriptionJobCenter.shared }
    /// The re-reads in another encoding under way, app-wide, which a quit
    /// waits for (`TextRereads`): the app's, unless a test gives its own.
    var textRereads: TextRereads = .shared
    /// The checksums whose books' files were looked at in this launch, and the last such look (`lookAtFiles(withChecksums:)`).
    var checksumsLookedAt: Set<String> = []
    var checksumLook: Task<Void, Never>?
    /// Reloads, by itself, the books whose web record schedules it, and
    /// fetches the scheduled books another device added (FR69), on the feed
    /// engine's environment and rules; started with the feeds (`startFeeds()`).
    private(set) lazy var webReloads = WebReloadScheduler(environment: feeds.environment)
    /// Only the address request is cancellable. Drop its handle before a
    /// finished download can ask a question or start replacing a book.
    @Published var webDownloads: [UUID: Task<WebFetchResult, Error>] = [:]
    /// One reload per book, including the work before and after the
    /// cancellable transfer. An alert holds its turn only while it lives.
    var reloadingWebBooks: Set<UUID> = []
    let webReloadQuestions = NSHashTable<WebReloadQuestion>.weakObjects()
    /// The books whose traveling edit this TextMouth could not take as their text in this run of
    /// the app (FU26, `syncReconcileEditedTexts`), so no sync writes their text again for nothing.
    var editedTextsRefused: Set<UUID> = []
    /// The books whose text is being read again in another encoding, with
    /// other braille file characters, or with another braille code, or whose
    /// copy Replace Existing is replacing, from the moment the listener confirms
    /// until the library row has the new reading
    /// (`readTextAgain(bookID:choosing:access:)`, encodingchoice and
    /// braillecodes), kept in
    /// `textRereads`. What would rewrite such a book's text meanwhile waits
    /// for it, each asking `readingAgainRefusal(of:)`: a second re-read of
    /// it, from either Book Settings, Edit Text, Redo Text Extraction
    /// (review of October 24, finding 3), and Replace Existing.
    var booksBeingReadAgain: Set<UUID> {
        get { textRereads.bookIDs }
        set { textRereads.bookIDs = newValue }
    }
    /// The offers to transcribe that the user accepted (FR05), for the
    /// Library window that asked to open the Transcribe Audio sheet.
    let acceptedTranscriptionOffers = PassthroughSubject<TranscriptionOfferAcceptance, Never>()

    /// The text extraction batch's progress (startup cache generation and
    /// re-extraction), an object of its own so that each finished book
    /// redraws only the views showing it, never this model's observers
    /// (TODO PERF12).
    let textExtraction = TextExtractionProgress()
    #if os(iOS)
    /// Reopening Settings while a rebuild waits must show the same work.
    let directoryRebuild = PhoneDirectoryRebuild()
    #endif
    /// The conversion of the library's Ogg audio to AAC (B06): which book
    /// converts, which its reader refuses to play, and how far it has got,
    /// which the Library window's overlay shows.
    let oggConversion = OggConversionProgress()
    /// Whether a text extraction batch runs; a second is refused meanwhile.
    var isExtracting: Bool {
        textExtraction.isExtracting
    }
    /// Whether the metadata refresh runs
    /// (`refreshOutdatedMetadata(access:then:)`); a second is refused
    /// meanwhile.
    var isRefreshingMetadata = false
    /// Hears of each change of "Say column names before cells" (FR58, FR25,
    /// `observeColumnNamesSwitch()`).
    var columnNamesObserver: PreferenceObserver?
    /// A global opt-out also retires readings made before the change.
    private var sealedTextObserver: PreferenceObserver?
    /// The library's books with tables being read again as the switch says,
    /// while they are (`followColumnNamesSwitch(in:atLaunch:access:)`).
    var columnNamesPass: Task<Void, Never>?
    /// The same for the Documents switches (DR15, DR16,
    /// `followDocumentSwitches(in:atLaunch:access:)`).
    var documentSwitchesObserver: PreferenceObserver?
    var documentSwitchesPass: Task<Void, Never>?
    /// Finished books' analysis summaries, on their way to `library`
    /// together: in one change and one save at most every half second, at
    /// the end of each pass, and at quit (TODO PERF12).
    private(set) lazy var analysisSummaries = ContentAnalysisSummaryBuffer { [weak self] summaries in
        self?.applyAnalysisSummaries(summaries)
    }

    /// Set while library.json exists but cannot be read. The library shown is
    /// then provisional and index writes are suspended. Only the recovery
    /// actions in LibraryViewModel+IndexRecovery change it.
    @Published var indexRecovery: LibraryIndexRecovery?
    /// When library.json had last been saved as this process read it (B381): the folder of a feed added since isn't in it
    /// (`listFoldersOfUnsavedFeedsAgain()`). The far future where there was none to read.
    var indexSavedDate = Date.distantFuture
    /// Only IDs assigned by this launch's repair can give way to a feed's
    /// own ID once its record loads. Never replace a saved folder's ID.
    var adoptedFolderIDs: Set<UUID> = []
    /// Presents the index recovery options (a sheet, on the Mac of one
    /// Library window, `recoveryWindow`).
    @Published var showIndexRecoveryOptions = false

    /// Why the data directory can't be used, while it can't (FR02): at
    /// launch, the library is neither loaded nor created; after a loss,
    /// nothing more is saved there. Every Library window shows the Library
    /// Not Available screen while it is set. Only the data-directory
    /// functions at the end of this file change it.
    @Published private(set) var dataDirectoryUnavailability: DataDirectoryUnavailability?
    /// A sentence about the last app-wide action refused while the library
    /// is unavailable, such as opening a book from Finder, for the Library
    /// Not Available screen; nil when there is none.
    @Published var dataDirectoryRefusalNotice: String?
    /// The data-directory move under way, while one copies the library
    /// (FR02): every Library window shows its progress in a sheet that
    /// keeps the library from changing meanwhile, and Storage settings show
    /// it too. Only the data-directory move in LibraryViewModel+Migration
    /// sets it.
    @Published var dataDirectoryMove: DataDirectoryMoveProgress?

    /// False for the inert model used by previews and tests, which never
    /// starts disk maintenance, observers, or background analysis by itself.
    let runsBackgroundWork: Bool
    /// What the data-directory check and the session lease work with: the
    /// app's preferences, volume notifications, and lease, or a test's.
    let dataDirectoryEnvironment: DataDirectoryEnvironment
    /// Whether the startup the launch check defers has run: at launch, or
    /// on the Try Again that first found the library.
    private(set) var hasStartedLibrary = false
    /// The data directory the last check found the library in, which an
    /// unmount or a failed write may take away; nil until one is found.
    private(set) var availableDataDirectory: DataDirectoryLocation?
    /// The reason last announced to VoiceOver, so each is announced once.
    private(set) var announcedUnavailability: DataDirectoryUnavailability?
    /// The files the last check named as only in the cloud, which the fetch
    /// reads next (`LibraryFileFetch`); empty when the check named none.
    var pendingLibraryFiles: [URL] = []
    /// The data directory, by its standardized path, that the listener chose
    /// to open without its index, which did not arrive beside its identity
    /// file in a cloud location (risk 5,
    /// `openLibraryWithoutTheAwaitedFile()`), for the rest of this session;
    /// nil until then. The check of any other folder still waits.
    var libraryIndexWaitWaivedFor: String?
    /// The data directory, by its standardized path, that the listener chose
    /// to open without its identity file, which did not arrive beside its
    /// index in a cloud location, on a Mac that knows no identity for it
    /// (`LibraryFileAwaited.identityNotKnown`), for the rest of this
    /// session; nil until then.
    var libraryIdentityWaitWaivedFor: String?
    /// Writes the identity file the listener chose to restore, with the
    /// identity this Mac expects, into the data directory at the first
    /// argument, and returns the identity it holds then
    /// (`openLibraryWithoutTheAwaitedFile()`). `LibraryIdentity.adopt` unless
    /// a test stands for a file that is only a placeholder.
    var libraryIdentityAdopter: (URL, UUID) throws -> LibraryIdentity = { root, id in
        try LibraryIdentity.adopt(in: root, identifiedAs: id).identity
    }
    /// The fetch of those files while one runs (LibraryViewModel+LibraryFetch);
    /// nil otherwise, so a second never starts beside it.
    var libraryFetchTask: Task<Void, Never>?
    /// Names the running fetch: a fetch whose token is no longer this one's
    /// drops its results.
    var libraryFetchToken: UUID?
    /// The data directory's path the running fetch works for.
    var libraryFetchRoot: String?
    /// The standardized paths of the files whose fetch reads were started
    /// and have not returned, including those of a fetch that gave up on a
    /// stuck read: none is read again meanwhile, so no threads pile up.
    var libraryFilesBeingRead: Set<String> = []
    /// The slots that cap the fetch reads in flight, for the library's
    /// fetch and the launch files alike.
    let libraryFetchReadSlots = LibraryFetchReadSlots()
    /// Whether the user chose another library: this process is about to be
    /// replaced, so nothing opens in it, and the Library window says which
    /// book it was asked to open that will not be. Cleared if TextMouth can't
    /// open again.
    @Published var librarySwitchPending = false
    /// The waits before the retries of a fetch whose reads fail or bring
    /// nothing: a sync service that isn't up yet just after a restart often
    /// is within half a minute.
    var libraryFetchRetryDelays = LibraryViewModel.defaultLibraryFetchRetryDelays
    /// How long a fetch waits for its reads before it shows the failure.
    var libraryFetchStallLimit: Duration = BookCloudStorageService.defaultStallLimit
    /// Whether this Mac is online, which a stalled fetch's log line says.
    var libraryFetchReachability: NetworkReachability = .system
    /// The Library window that last announced the Library Not Available
    /// screen, which then announces that the library is available, since
    /// an announcement needs a window to come from.
    weak var unavailabilityWindow: PlatformWindow?
    /// What the services that read the library's small launch files are told
    /// when each has been fetched from the cloud (`fetchLaunchFilesInBackground`):
    /// the app's services, unless a test passes recorders.
    var launchFileTakeUp = LibraryLaunchFileTakeUp.app

    /// The feed engine whose feeds' items this library lists in their feeds'
    /// folders (FR11): the app's (`FeedCenter.shared`) while nil, or the one
    /// a test starts in this library, as `FeedTestWorld` does (`feeds`).
    var feedEngine: FeedCenter?
    /// Which feeds, folders, and reading list have a voice, speed, and pitch
    /// of their own (FR23), for the readers, the rows, and the exports. Made
    /// when first asked for, once a test has given its feed engine.
    private(set) lazy var playbackScopes = PlaybackScopes(library: self)
    /// Each feed's rows by item, and the library's books by ID, worked out
    /// once for each change of the library (FR11, branch A2): what the feed
    /// engine's counts and states find rows through
    /// (`feedItemRows(of:)`, `feedBook(withID:)`).
    let feedItemRowLookup = FeedItemRowLookup()
    /// Existing folder spellings while an OPML list adds subscriptions.
    let feedFolderLookup = FeedFolderLookup()

    /// How many readers rest on each book they read from the reading list
    /// and have finished: a book so held does not leave the list when it is
    /// finished, but when its readers have moved on or closed
    /// (`holdFinishedBookOnReadingList(_:)`). Not published: no view shows it.
    var readingListHoldCounts: [UUID: Int] = [:]
    /// Finished books the reading list is to drop (`ReadingList.removesFinished`)
    /// that a reader holds, which leave the list when the last hold is
    /// released (`releaseFinishedBookFromReadingList(_:)`).
    var finishedBooksAwaitingRelease: Set<UUID> = [] {
        didSet {
            if finishedBooksAwaitingRelease != oldValue { keepFinishedBooksAwaitingRelease(finishedBooksAwaitingRelease) }
        }
    }
    /// Keeps `finishedBooksAwaitingRelease` for the next launch, at each
    /// change. The iPhone's session sets it, since iOS ends the app with its
    /// readers open (B216); on the Mac it does nothing.
    var keepFinishedBooksAwaitingRelease: @MainActor (Set<UUID>) -> Void = { _ in }
    /// Tells the readers that the book it carries was just marked played by
    /// hand (a feed item's Mark Played or Mark All Played) while the list
    /// drops finished books: a reader that reads it from the list then rests
    /// on it, as at a book's end (`holdFinishedBookOnReadingList()`). Sent
    /// synchronously, so the holds are made before the list decides.
    let bookMarkedPlayedByHand = PassthroughSubject<UUID, Never>()
    /// Tells the readers that a sync merge gave a book another reading state
    /// (FR43): an open reader at rest moves to the place and says so; a
    /// playing one plays on, and its next checkpoint wins. Sent
    /// synchronously, after the merge's rows are in the library.
    let syncedReadingStates = PassthroughSubject<SyncedReadingState, Never>()

    /// Combine subscriptions shared across extension files
    var cancellables = Set<AnyCancellable>()
    /// Shared config service used across extension files. Reached when
    /// first needed rather than when the model is made, so config.json is
    /// never read before the launch check has found the library (FR02).
    var configService: ConfigService { .shared }

    /// An inert model lets previews and lifecycle tests opt out of disk migration,
    /// observers, and background maintenance; the app uses the default startup.
    /// - Parameter dataDirectoryEnvironment: Where the data-directory check
    ///   reads this Mac's expectations and hears of unmounted volumes: the
    ///   app's, unless a test passes its own.
    /// - Parameter importProgress: The overlay's progress, which a test can
    ///   time with its own clock from the start of the first import.
    init(
        initializeServices: Bool = true,
        dataDirectoryEnvironment: DataDirectoryEnvironment = .app,
        importProgress: ImportProgress = ImportProgress(),
        home: LibraryHome = .shared
    ) {
        self.home = home
        libraryValue = Library(home: home)
        recentlyDeleted = home == .shared && ThisDevice.isPhone ? RecentlyDeletedBooks() : nil
        self.importProgress = importProgress
        runsBackgroundWork = initializeServices && home == .shared
        self.dataDirectoryEnvironment = dataDirectoryEnvironment
        guard runsBackgroundWork else { return }
        // Migrate from old sandbox container if needed (before loading library)
        migrateFromSandboxContainer()

        observeDataDirectoryLoss()
        // Nothing is created or loaded until the library is known to be
        // there (FR02). Otherwise the Library windows say why, and Try
        // Again runs the startup once the library is back.
        if checkDataDirectory() {
            startLibrary()
        }
    }

    /// The startup the launch check defers until the library is there (FR02):
    /// the directory structure, the library's identity, the sweep of what
    /// interrupted imports left and of the reading texts this Mac kept that
    /// went unused for a day, the index with its repair, the sweep of the
    /// recordings' original takes whose time is up and of the audio
    /// editor's caches a crash left, the observers, and the background
    /// maintenance, after which the finished books are put at their ends
    /// once (`moveFinishedBooksToTheirEndsOnce`, TODO P07) and Search
    /// Library's texts are prepared in the background
    /// (`startupMaintenanceDidEnd()`). It runs once: at launch, or on the Try
    /// Again that first finds the library.
    func startLibrary() {
        guard home == .shared, !hasStartedLibrary else { return }
        hasStartedLibrary = true

        // Ensure directory structure exists on first launch
        try? TextMouthPaths.ensureDirectoryStructure()
        // Whether the library had an index before this startup gave it an
        // identity: one that had none is new (`saveIndexOfNewLibrary(...)`).
        let hadIndex = FileManager.default.fileExists(atPath: TextMouthPaths.libraryIndexFile.path)
        let madeIdentity = recordLibraryIdentity()
        // Clear what ZIP imports interrupted by a crash left extracted.
        removeLeftoverArchiveExtractions()
        // Clear the temporary books that an earlier run left unchanged or half imported (FR131), off the main thread.
        // Every import of this run goes through this model, so a folder made before the model is an earlier run's,
        // also when the library starts late, after a Try Again.
        let launch = madeAt
        // The books that the listener had changed come back (FR131). A process that hosts tests opens none by itself.
        let bringsBack = !TextMouthRuntime.current.isHostedTest
        DispatchQueue.global(qos: .utility).async { [weak self] in
            TemporaryBookSessions.clearLeftovers(madeBefore: launch)
            guard bringsBack else { return }
            let left = TemporaryBookSessions.changedBooksLeft()
            guard let self else { return }
            Task { @MainActor in await self.bringBackTemporaryBooks(left) }
        }
        // Save to Library, in a temporary book's reader and in the question before one goes, saves into this library.
        TemporaryBookSessions.shared.saveBooks(to: self)
        // Clear the reading texts this Mac kept that went unused for a day,
        // off the main thread; they are this Mac's own, never in the cloud.
        ReadingTextCache.shared.removeExpiredInBackground()

        // Load the index and run the startup repair; an unreadable index
        // enters recovery with a provisional library and saves nothing.
        loadLibraryIndex()
        saveIndexOfNewLibrary(madeIdentity: madeIdentity, hadIndex: hadIndex)
        // The copies a stop left in the packages while a password was being
        // removed (FR41) or an EPUB's metadata saved (B182) go, and every
        // book's file is looked at for a password, so the rows say "Locked"
        // (FR41). Both go through the library's books, so they wait for the
        // index: before it, the library has none.
        sweepLeftoversOfStoppedSaves()
        lookForProtectedBooks()
        setupDataDirectoryChangeHandler()
        // Delete the originals of recordings and edited audiobooks whose
        // time is up, off the main thread, downloading nothing (FR04), and
        // finish the saves of edited audio that a stop cut short (FU119).
        sweepAudioOriginalsAtLaunch()
        // Clear what the audio editor left in this Mac's caches when
        // TextMouth last ended with editors open, off the main thread.
        removeStaleAudioEditCachesInBackground()
        // A book finished leaves the reading list when it says to.
        observeFinishedBooks()
#if os(macOS)
        // Those a window still rests on leave it at quit (B217).
        observeQuitting(on: dataDirectoryEnvironment.quitNotifications)
#endif
        // The reading list's books are kept on this Mac in a cloud library.
        observeReadingListKeeping()
        // The import overlay follows the import queue (FR10).
        observeImportActivity()
        // What imports have to tell waits until the listener is where it
        // is heard (B85).
        observeTheListenersPlace()
        // Speak Import Progress, from any window (FR10).
        observeImportProgressRequests()
        // Speak Download Progress, from any window (FR10's feed half).
        observeDownloadProgressRequests()
        // The library's tables follow "Say column names before cells"
        // (FR58, FR25), and its documents the Documents switches (DR15, DR16).
        observeReadingSwitches()
        let preferences = TextMouthRuntime.current.preferences
        sealedTextObserver = PreferenceObserver(keys: [SealedText.preference.key], in: preferences) { [weak self] _ in
            if !SealedText.preference.read(from: preferences) { self?.lookForProtectedBooks() }
        }
        // Once the rows are measured, the books Books Finished counts at
        // 100 percent are put at their ends, once (TODO P07), and then
        // Search Library's texts are prepared in the background.
        updateContentCachesAndStatistics { [weak self] in
            self?.moveFinishedBooksToTheirEndsOnce { [weak self] in
                self?.startupMaintenanceDidEnd()
            }
        }
        // The podcast and article feeds start in the background (FR03).
        startFeeds()
        // In a library another Mac can open, say this Mac has it open.
        dataDirectoryEnvironment.sessionLease?.begin()
        // In a cloud library, the other small files it opens with that are
        // only in the cloud come down now, without holding anything back.
        fetchLaunchFilesInBackground()
        // The person's own interface lines are read now, on a background queue (a file only in the cloud is read once
        // the fetch above brings it), and followed from here on (FR39). Nothing here writes the file.
        // Not in a process hosting tests, where the shared service would follow every test's data folder and could change
        // the lines every later test reads; the tests of the service start their own.
        if !TextMouthRuntime.current.isHostedTest {
            InterfaceTextOverrides.shared.start()
        }
        // In a cloud library, a conflict copy a sync service set aside of
        // the index or a record is reported, once (Phase 0, compare0).
        reportConflictCopiesInBackground()
        // With a sync folder set up, the library syncs now, as install begins
        // the launch's sync itself (FR43); with none, it does nothing.
        SyncCenter.shared.install(host: self, dataDirectory: TextMouthPaths.root)
        observeSyncStatus()
    }

    /// What follows the startup maintenance, once every pass that rebuilds
    /// books' texts has ended: Search Library's texts are prepared in the
    /// background from now on (`LibrarySearchPreparation`), from the
    /// library's searchable books as they are at each pass, a data-directory
    /// move holding the preparation back while it lasts. `preparation` is
    /// the app's unless a test gives its own; the app's prepares nothing in
    /// a process hosting tests.
    ///
    /// The books the switches of FR58, DR15, and DR16 have still to change
    /// are read again now too: one turned while TextMouth was closed, or what
    /// a quit left.
    func startupMaintenanceDidEnd(preparation: LibrarySearchPreparation = .shared) {
        followColumnNamesSwitch(atLaunch: true)
        followDocumentSwitches(atLaunch: true)
        preparation.libraryIsReady(
            books: { [weak self] in
                self.map { LibrarySearchModel.searchableBooks(in: $0.library) } ?? []
            },
            // A feed's items are prepared only by a search that includes
            // feeds (DR03); a pass's sweep leaves their texts be.
            alsoKeeping: { [weak self] in
                self?.librarySearchSource.searchableIDs?() ?? []
            },
            moves: $dataDirectoryMove.map { $0 != nil }.eraseToAnyPublisher()
        )
    }

    // MARK: - The Library Alert

    /// A message for the library alert, and the title it goes under.
    private struct WaitingAlert {
        let message: String
        let title: String?
        /// A complete archive summary already has its own count.
        var batchSummary = false
        /// Non-nil for a list of file errors whose first is `message`.
        var moreFailures: ArraySlice<String>?
        /// An alert with its own buttons stays with its presenter. Only
        /// its place in this same queue belongs to the library (B101).
        var presenter: UUID?
        /// The book whose import `message` tells of, so that several are
        /// told of together (B166).
        var notice: ImportedBookNotice?
        /// The files `message` tells of that stay on the iPhone (B274).
        var keeping: [URL] = []
        /// An interrupted import stays in the launch record while the alert waits.
        var shown: AnnouncementResults.Work?
    }

    /// Automatic news gets the next free turn only after the listener's
    /// questions and alerts. Resolve its rows then, since a long book can
    /// leave it waiting while the listener plays or deletes an episode.
    private var phoneFeedTurn: (@MainActor () -> Void)?

    /// A later request covers all outstanding feed news.
    func requestFeedTurn(_ action: @escaping @MainActor () -> Void) {
        phoneFeedTurn = action
        presentWaiting()
    }

    /// The phone presenter whose alert has the screen until it closes.
    @Published private(set) var phoneAlertPresenter: UUID?

    /// A screen asks for its alert or goes away. A hidden screen must
    /// never hold a turn. It can ask again on its next appearance.
    func requestPhoneAlert(_ id: UUID, showing: Bool) {
        if showing {
            guard phoneAlertPresenter != id, !waitingAlerts.contains(where: { $0.presenter == id }) else { return }
            waitingAlerts.append(WaitingAlert(message: "", title: nil, presenter: id))
            presentWaiting()
        } else if phoneAlertPresenter == id {
            phoneAlertPresenter = nil
            onceClosed { [weak self] in self?.alertHasClosed() }
        } else {
            waitingAlerts.removeAll { $0.presenter == id }
        }
    }

    /// Says `message` in the library alert, which a Library window, or the
    /// iPhone's root, shows until OK is pressed.
    ///
    /// Without a `title` the alert says "Error", which only a failure may
    /// carry. An import names what came of it instead: what a book brought in
    /// is missing ("Book Imported"), or why nothing was ("Nothing Imported").
    ///
    /// While the alert shows another message, this one waits its turn. Files
    /// imported together each raise their own, and one put in another's place
    /// would leave a file whose end nobody heard (B85). On the iPhone it also
    /// waits while an import question is asked (`alertAndQuestionsTakeTurns`),
    /// and while a sheet or an editor covers the screen (`isScreenCovered`).
    ///
    /// `files` are those it tells of that another app sent and that stay on
    /// the iPhone, whose alert then offers to try them again (B274).
    func presentAlert(
        _ message: String, title: String? = nil, keeping files: [URL] = [], batchSummary: Bool = false,
        moreFailures: ArraySlice<String>? = nil, shown: AnnouncementResults.Work? = nil
    ) {
        let failedAgain = title == ImportProgressWording.nothingImportedTitle && !files.isEmpty
            && filesTriedAgain.isSuperset(of: files.map(\.lastPathComponent))
        let message = failedAgain ? SentenceWording.joined([ImportProgressWording.failedAgain, message]) : message
        queue(WaitingAlert(message: message, title: title, batchSummary: batchSummary, moreFailures: moreFailures, keeping: files, shown: shown))
    }

    /// Keep the reasons separate until we know how many are waiting
    /// together. An error itself may contain several lines.
    func presentAlert(_ failures: [String], title: String?, keeping files: [URL]) {
        guard let first = failures.first else { return }
        presentAlert(first, title: title, keeping: files, moreFailures: failures.dropFirst())
    }

    /// Says in the library alert, under "Book Imported", what the import of
    /// one book had to tell. Those that wait are told together, as an
    /// archive's are (`ImportedBookNotice.lines(for:)`, B166): of ten files
    /// chosen together, the first is told of at once and the other nine in
    /// the alert after it. `files` are those that stay, as for any alert.
    func presentAlert(_ notice: ImportedBookNotice, keeping files: [URL] = []) {
        notice.log()
        queue(WaitingAlert(
            message: notice.text, title: ImportProgressWording.bookImportedTitle, notice: notice, keeping: files
        ))
    }

    /// Shows `alert` when its turn comes.
    private func queue(_ alert: WaitingAlert) {
        waitingAlerts.append(alert)
        // With others ahead of it, the alert they wait for brings it along.
        guard waitingAlerts.count == 1 else { return }
        presentWaiting()
    }

    /// Whether the alert and the import questions come up one at a time: on
    /// the iPhone, which shows one thing over its screen. Asked for together,
    /// neither is shown, and one asked for over the other takes its place
    /// (measured on iOS 27.2, B85). On the Mac each is a sheet of a window,
    /// and that window may be another, so neither waits.
    #if os(iOS)
    private static let alertAndQuestionsTakeTurns = true
    #else
    private static let alertAndQuestionsTakeTurns = false
    #endif

    /// The two presenters share one screen on iPhone. Hold the current
    /// sheet until it has its answer, even if the other also needs one.
    enum ImportSheet {
        case decision
        case password
    }

    @Published private(set) var phoneImportSheet: ImportSheet?

    /// On the Mac the sheets of each Library window take turns by themselves
    /// (`LibraryWindowSheets`).
    func mayPresentImportSheet(_ sheet: ImportSheet) -> Bool {
        !Self.alertAndQuestionsTakeTurns || phoneImportSheet == sheet
    }

    /// Both the password prompt and the archive question use one sheet.
    var needsPasswordSheet: Bool {
        importPasswordRequest != nil || collectionQuestion != nil
    }

    /// Whether an import asks something now: about a book that came in, or
    /// for the password of one, or a protected or large archive's question.
    private var isImportAsking: Bool {
        !importDecisions.isEmpty || needsPasswordSheet
    }

    /// Never ask for two sheets at once. A request lost behind an editor
    /// would block both the import queue and every subsequent library alert.
    private func importQuestionsChanged() {
        // The duplicate and folder questions of a batch come first (FU10).
        askAboutLockedArrivals()
        if Self.alertAndQuestionsTakeTurns {
            switch phoneImportSheet {
            case .decision where !importDecisions.isEmpty, .password where needsPasswordSheet:
                return
            case nil where isImportAsking:
                presentWaiting()
                return
            case nil:
                break
            default:
                phoneImportSheet = nil
            }
        } else if isImportAsking {
            return
        }
        bringWhatWaitsOnceClosed()
    }

    /// Brings what waits for the alert, a question's sheet, or the last
    /// import to be gone, a moment after it has closed: a window presents
    /// nothing while it still closes a sheet, and VoiceOver, which moves as
    /// one closes, would cut off words said at once (B85).
    func bringWhatWaitsOnceClosed() {
        onceClosed { [weak self] in self?.bringWhatWaits() }
    }

    /// Takes the library alert as gone, a moment after it was closed, and
    /// brings what waited for it.
    private func alertHasClosed() {
        guard !showError, phoneAlertPresenter == nil else { return }
        isAlertUp = false
        bringWhatWaits()
    }

    /// Shows the alert's next message, and says what imports have left to
    /// tell, each unless it must still wait.
    private func bringWhatWaits() {
        presentWaiting()
        tellWhatImportsLeft()
    }

    /// App activation wakes pending sheets and alerts too. Neither needs
    /// a timer while another app is in front, even during audio playback.
    var hasWaitingImportPresentation: Bool {
        Self.alertAndQuestionsTakeTurns && (!waitingAlerts.isEmpty || isImportAsking || phoneFeedTurn != nil)
    }

    /// Shows the oldest message that waits, unless the alert shows one
    /// already or, on the iPhone, a question is asked or the screen is
    /// covered. Those right behind it under the same title come with it, a
    /// line each, as the failures of a ZIP archive are listed: a hundred
    /// files refused together take two presses of OK, not a hundred.
    private func presentWaiting() {
        guard !isAlertUp else { return }
        // Activation also resumes the check for a displaced question.
        if phoneImportSheet != nil {
            if watchesPhoneImportSheet { waitForCoverToGo() }
            return
        }
        let needsSheet = Self.alertAndQuestionsTakeTurns && isImportAsking
        guard needsSheet || !waitingAlerts.isEmpty || phoneFeedTurn != nil else { return }
        if Self.alertAndQuestionsTakeTurns && listenerPlace() == .away { return }
        guard !isCoveredOrAboutToBe else { return waitForCoverToGo() }
        if needsSheet {
            phoneImportSheet = needsPasswordSheet ? .password : .decision
            if needsPasswordSheet { announceCollectionQuestion() }
            if watchesPhoneImportSheet { waitForCoverToGo() }
            return
        }
        guard let oldest = waitingAlerts.first else {
            let turn = phoneFeedTurn
            phoneFeedTurn = nil
            turn?()
            return
        }
        // A Delete question, for example, cannot join a group of
        // errors even when both use the default title.
        if let presenter = oldest.presenter {
            waitingAlerts.removeFirst()
            isAlertUp = true
            phoneAlertPresenter = presenter
            return
        }
        let together = oldest.batchSummary ? waitingAlerts.prefix(1) : waitingAlerts.prefix {
            !$0.batchSummary && $0.presenter == nil && $0.title == oldest.title
                && ($0.notice == nil) == (oldest.notice == nil) && ($0.moreFailures == nil) == (oldest.moreFailures == nil)
        }
        waitingAlerts.removeFirst(together.count)
        // Release the slice's backing storage when the queue drains.
        if waitingAlerts.isEmpty { waitingAlerts = [] }
        let notices = together.compactMap(\.notice)
        // Count the first book too, before grouping notices with the same wording.
        var batch = ImportProgressWording.BatchNames()
        let lines: [String]
        if notices.count > 1 {
            lines = ImportedBookNotice.lines(for: batch.take(notices))
        } else if oldest.moreFailures != nil {
            lines = batch.take(together.flatMap { [$0.message] + ($0.moreFailures ?? []) })
        } else {
            lines = together.map(\.message)
        }
        errorTitle = notices.count > 1 ? ImportProgressWording.booksImportedTitle : oldest.title
        errorMessage = (lines + batch.remainder).joined(separator: "\n")
        errorFiles = together.flatMap(\.keeping)
        alertWindow = windowRouter.libraryWindowInFront
        showError = true
        for alert in together { alert.shown?() }
    }

    /// Brings what waits once no sheet or editor covers the iPhone's screen:
    /// the alert would take its place, with the text typed in it (B85). Each
    /// screen opens its own, and none says here that it has closed, so this
    /// looks again each moment. Another can follow it at once, as New Book
    /// from Text follows the Add to Library sheet, so the last look is a
    /// moment after the screen was found free.
    private func waitForCoverToGo() {
        guard !looksForCoverToGo else { return }
        looksForCoverToGo = true
        let offered = phoneImportSheet
        onceClosed { [weak self] in
            guard let self else { return }
            looksForCoverToGo = false
            guard !waitingAlerts.isEmpty || hasWaitingImportPresentation else { return }
            if Self.alertAndQuestionsTakeTurns && listenerPlace() == .away { return }
            // Give a newly offered sheet its own presentation interval.
            if offered != phoneImportSheet || isCoveredOrAboutToBe { return waitForCoverToGo() }
            // An unanswered sheet is itself a cover. If UIKit declined
            // it or dismissed it under another presentation, lower only
            // the binding. The original question and its answer survive
            // for the next turn, after SwiftUI has seen nil (B115).
            if watchesPhoneImportSheet, phoneImportSheet != nil {
                phoneImportSheet = nil
            }
            bringWhatWaitsOnceClosed()
        }
    }

    // MARK: - What Imports Have Left to Tell

    /// Whether what imports have to tell must wait: for what they told before
    /// to be said, for the listener to come back to TextMouth, for the book
    /// playing to stop, or for the question or the alert where they are to be
    /// gone. As one comes up or goes VoiceOver moves, which cuts off words,
    /// and words would cut off what it reads there.
    private var wordsWait: Bool {
        sayingImport != nil || importsAreCovered
    }

    /// Check this again before each post, including after another result.
    ///
    /// Nothing is said over a book or a recording on the iPhone (B99), and
    /// what came up then was dropped: a listener who had locked the phone with
    /// a book playing, and came back to it, never heard that the naming of a
    /// talking book's chapters had stopped (FU52). It waits for the pause.
    private var importsAreCovered: Bool {
        guard !importResults.audioIsBusy else { return true }
        switch listenerPlace() {
        case .away: return true
        case .library: return isImportAsking || isAlertUp
        case .elsewhere: return false
        }
    }

    /// Has VoiceOver say `sentence`, which the listener needs to hear of a
    /// book that came in: after the speech under way or, while it must wait
    /// (`wordsWait`), once nothing keeps it. The press that answers a
    /// question closes its sheet or brings the next, and either would cut off
    /// words said with the press (B85), as an alert would.
    func tellOfImport(_ sentence: String) {
        guard sayingImport != sentence else { return }
        let words = ImportEndWords(sentence: sentence)
        if wordsWait {
            importWordsToTell.add(words)
        } else {
            say([words])
        }
    }

    /// Has VoiceOver hear `end`, the end of an import: at once, or with the
    /// others left to tell, once no import is left or what they wait for is
    /// over. One that says only that a book came in is neither left nor said
    /// again when `isToldOtherwise`: the reader the book opens in, or the
    /// reading list's words, tell of it.
    ///
    /// Called once the import has raised its alert and its questions, which
    /// the words then wait for: the sheet that comes up for them would cut
    /// off words said before it (B85).
    func tellEnd(_ end: ImportEndWords?, isToldOtherwise: Bool = false) {
        guard let end, end.sentence != sayingImport else { return }
        let isNeeded = !(isToldOtherwise && end.isOneBook)
        if end.isSaidAtOnce, !wordsWait {
            say([end], retries: isNeeded)
        } else if isNeeded {
            importWordsToTell.add(end)
            // With no import left, as after a package's move to its folder,
            // nothing else brings them.
            if !isImporting { bringWhatWaitsOnceClosed() }
        }
    }

    /// Says what imports have left to tell, unless it must wait.
    private func tellWhatImportsLeft() {
        guard !importsAreCovered else { return }
        if let resume = importWordsToTell.resume {
            importWordsToTell.resume = nil
            resume()
        } else if sayingImport == nil {
            say(importWordsToTell.take(inLibrary: listenerPlace() == .library))
        }
    }

    /// Keep B85's grouping of waiting imports. An interrupted sentence
    /// finishes separately before the next group, so an interruption in
    /// the next group can never replay a result already heard.
    private func say(_ told: [ImportEndWords], retries: Bool = true) {
        guard let words = told.announcement else { return }
        sayingImport = words
        importResults.say(
            words, retries: retries,
            isCurrent: { [weak self] in self?.importsAreCovered == false },
            hold: { [weak self] resume in self?.importWordsToTell.resume = resume },
            finished: { [weak self] in
                guard let self else { return }
                sayingImport = nil
                if let report = launchImportReport, words == report.sentence || told.contains(where: { $0.sentence == report.sentence }) {
                    launchImportReport = nil
                    report.finished()
                }
                if !importWordsToTell.isEmpty { bringWhatWaitsOnceClosed() }
            },
            post: ImportProgress.announceUnasked
        )
    }

    // MARK: - Book Update Helpers

    /// Where the book `id` stands in the library now, the first of two that
    /// share the ID. Kept, as `saveBookUpdate` is, out of the code of each
    /// kind of edit.
    @inline(never)
    func libraryBookIndex(_ id: UUID) -> Int? {
        library.books.firstIndex { $0.id == id }
    }

    /// Change the row in place, then save the library and the package.
    func updateBook(id: UUID, _ mutate: (inout Book) -> Void) {
        guard let index = libraryBookIndex(id) else { return }
        mutate(&library.books[index])
        saveBookUpdate(at: index)
    }

    /// Saves the library, and then the record of the row at `index`.
    @inline(never)
    private func saveBookUpdate(at index: Int) {
        home.save(library, updating: library.books[index])
    }

    // MARK: - Persistence

    /// Save the library index, debounced to avoid rapid repeated writes.
    /// Position updates happen very frequently; this coalesces them.
    func save() {
        home.save(library)
    }

    /// Route externally edited config paths through the same validated migration
    /// workflow as the Storage settings UI.
    func setupDataDirectoryChangeHandler() {
        NotificationCenter.default.publisher(for: .dataDirectoryChangeRequested)
            .compactMap { $0.userInfo?["path"] as? String }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] path in
                guard let self else { return }
                let target = path.isEmpty
                    ? TextMouthPaths.defaultRoot
                    : URL(fileURLWithPath: path, isDirectory: true)
                self.moveDataDirectory(to: target)
            }
            .store(in: &cancellables)
    }

}

// MARK: - Data Directory Availability (FR02)

/// What the library model's data-directory check works with: the app's
/// own preferences, the workspace's volume notifications, and the session
/// lease, or a test's.
struct DataDirectoryEnvironment {
    /// The store naming the data directory and the library expected there.
    var preferences: UserDefaults
    /// Where volume unmounts are announced: the workspace's notification
    /// center in the app.
    var volumeNotifications: NotificationCenter
    #if os(macOS)
    /// Where TextMouth's quitting is announced: the app's center, unless a
    /// test, which must not tell the rest of the app of a quit, sets its own.
    var quitNotifications = NotificationCenter.default
    #endif
    /// The note in a library other Macs can open that this Mac has it open
    /// (`LibrarySessionLease`), held while the library is open; nil holds
    /// none.
    var sessionLease: LibrarySessionLease?
    /// Reads one file or folder of the library that is only in the cloud, so
    /// it comes to this Mac; nil fetches nothing, and the library then waits
    /// for Try Again as before.
    var libraryFetch: LibraryFileFetch?
    /// Whether the device is locked now. From an iPhone's restart until its
    /// first unlock that keeps every file of the library shut; after that,
    /// none, so the check also asks whether it can read one.
    var isDeviceLocked: @MainActor () -> Bool

    /// An environment of a test's own, holding no session lease and fetching
    /// nothing unless it passes them.
    init(
        preferences: UserDefaults,
        volumeNotifications: NotificationCenter,
        sessionLease: LibrarySessionLease? = nil,
        libraryFetch: LibraryFileFetch? = nil,
        isDeviceLocked: @escaping @MainActor () -> Bool = { false }
    ) {
        self.preferences = preferences
        self.volumeNotifications = volumeNotifications
        self.sessionLease = sessionLease
        self.libraryFetch = libraryFetch
        self.isDeviceLocked = isDeviceLocked
    }

    /// The app's: this process's preferences, the shared workspace, and the
    /// shared session lease.
    @MainActor static var app: DataDirectoryEnvironment {
        #if os(macOS)
        DataDirectoryEnvironment(
            preferences: TextMouthRuntime.current.preferences,
            volumeNotifications: NSWorkspace.shared.notificationCenter,
            sessionLease: .shared,
            libraryFetch: LibraryFileFetcher.app
        )
        #else
        // iOS has no workspace to announce unmounted volumes (phase 0): the
        // default center stands in, and nothing posts the unmount names to it.
        // A phone's library is in its own container, never shared with
        // another device and never in a cloud drive, so it holds no session
        // lease, whose repeating timer would run for nothing, and fetches
        // nothing from a cloud (the engineering review's F30).
        DataDirectoryEnvironment(
            preferences: TextMouthRuntime.current.preferences,
            volumeNotifications: .default,
            sessionLease: nil,
            libraryFetch: nil,
            isDeviceLocked: { !UIApplication.shared.isProtectedDataAvailable }
        )
        #endif
    }
}

extension LibraryViewModel {

    // MARK: Checking

    /// Checks the data directory and makes what it finds the model's state:
    /// the gate that lets writers in or keeps them out, the reason the
    /// Library windows show, and, when the bookmark found the library under
    /// another path, the data directory itself. Files only in the cloud start
    /// the library's fetch of them (LibraryViewModel+LibraryFetch), which
    /// runs this check again after each pass and ends when the library is
    /// available, so the check cancels a fetch the files have outrun.
    /// Returns whether the library is available.
    @discardableResult
    func checkDataDirectory() -> Bool {
        let preferences = dataDirectoryEnvironment.preferences
        let root = TextMouthPaths.root
        // While a fetch runs it reads the files itself, so the check asks
        // the sync service for nothing.
        let itemStatus: any CloudItemStatusProviding = libraryFetchTask == nil
            ? CloudServices.itemStatus
            : WithoutDownloadRequests(base: CloudServices.itemStatus)
        var check = DataDirectoryCheck.of(root: root, preferences: preferences)
        // The listener's choice to open this folder without its index (risk 5).
        check.opensWithoutItsIndex = libraryIndexWaitWaivedFor == root.standardizedFileURL.path
        check.opensWithoutItsIdentity = libraryIdentityWaitWaivedFor == root.standardizedFileURL.path
        check.isDeviceLocked = dataDirectoryEnvironment.isDeviceLocked()
        let (outcome, pending) = check.runNamingPending(itemStatus: itemStatus)
        pendingLibraryFiles = pending
        switch outcome {
        case .available(_, let relocated):
            // Files that arrived end any fetch still waiting on them.
            cancelLibraryFetch()
            if let relocated {
                useRelocatedDataDirectory(relocated, foundFor: root)
            }
            let current = TextMouthPaths.root
            DataDirectoryGate.open(current)
            availableDataDirectory = DataDirectoryLocation(current)
            if dataDirectoryUnavailability != nil {
                DiagnosticLog.event(
                    .storage,
                    "DATA_DIRECTORY_AVAILABLE: the library is back in \(DataDirectoryPaths.shortName(of: current))"
                )
                dataDirectoryUnavailability = nil
                dataDirectoryRefusalNotice = nil
            }
            return true
        case .unavailable(let reason):
            DataDirectoryGate.close(root)
            // Files only in the cloud are fetched, and the fetch says so
            // on the screen; any other reason is shown as it is.
            if !beginLibraryFetch(for: reason) {
                noteDataDirectoryUnavailable(reason)
            }
            return false
        }
    }

    /// Records that the data directory is unavailable for `reason`, once for
    /// each reason: the one place that sets `dataDirectoryUnavailability`.
    /// The check calls it, and tests use it to stand for a library whose
    /// drive dropped off.
    func noteDataDirectoryUnavailable(_ reason: DataDirectoryUnavailability) {
        guard reason != dataDirectoryUnavailability else { return }
        DiagnosticLog.event(.storage, "DATA_DIRECTORY_UNAVAILABLE: \(reason.logDescription)")
        dataDirectoryUnavailability = reason
    }

    /// Makes `folder`, where the bookmark found the library last named
    /// `root`, the data directory: the preferences name it, with a fresh
    /// bookmark, and the next storage generation starts there, between the
    /// persistence queues' writes, before anything is loaded or saved.
    private func useRelocatedDataDirectory(_ folder: URL, foundFor root: URL) {
        let line = TextMouthPaths.recordRelocation(from: root, to: folder, in: dataDirectoryEnvironment.preferences)
        LibraryPersistenceService.betweenWrites {
            StorageBoundary.shared.publish(root: folder)
        }
        DiagnosticLog.event(.storage, line)
    }

    /// Records which library this is, as it opens (FR02): a library without
    /// an identity, from before identities came in or just created, is given
    /// one; the identity becomes the one this Mac expects; and a custom data
    /// directory without a bookmark, chosen before bookmarks came in, gets
    /// one. A failure is logged and changes nothing: the next opening tries
    /// again.
    ///
    /// - Returns: Whether the library was given a new identity now.
    @discardableResult
    func recordLibraryIdentity() -> Bool {
        let root = TextMouthPaths.root
        let preferences = dataDirectoryEnvironment.preferences
        var madeIdentity = false
        do {
            let adopted = try LibraryIdentity.adopt(in: root)
            madeIdentity = adopted.isNew
            if adopted.isNew {
                DiagnosticLog.event(
                    .storage,
                    "LIBRARY_IDENTITY: gave the library in \(DataDirectoryPaths.shortName(of: root)) "
                        + "the identity \(adopted.identity.id.uuidString)"
                )
            }
            DataDirectoryPreferences.expectedIdentity.write(adopted.identity.id, to: preferences)
        } catch {
            DiagnosticLog.event(
                .storage,
                "LIBRARY_IDENTITY: could not record the identity of the library in "
                    + "\(DataDirectoryPaths.shortName(of: root)): \(error.localizedDescription)"
            )
        }
        if !TextMouthPaths.isDefaultLocation(root), DataDirectoryPreferences.bookmark.read(from: preferences) == nil {
            DataDirectoryPreferences.bookmark.write(DataDirectoryPreferences.makeBookmark(of: root), to: preferences)
        }
        return madeIdentity
    }

    /// Saves the index of a library that has just been made, once it is
    /// loaded, so that library.json is beside the identity file from the
    /// start (risk 5 of the local-first research). An empty library writes
    /// no index until something changes, so its next launch, in a cloud
    /// folder, would wait about 50 seconds for an index that was never
    /// written and then say it hadn't arrived. A library that had an index
    /// before it was given an identity, as one from before identities has,
    /// or whose index is being recovered, is left as it is.
    ///
    /// - Parameters:
    ///   - madeIdentity: Whether this startup gave the library its identity.
    ///   - hadIndex: Whether library.json was there before this startup.
    func saveIndexOfNewLibrary(madeIdentity: Bool, hadIndex: Bool) {
        guard madeIdentity, !hadIndex, indexRecovery == nil else { return }
        LibraryPersistenceService.saveAndWait(library)
    }

    // MARK: Try Again

    /// Try Again on the Library Not Available screen (FR02): checks the data
    /// directory again and, when the library is there, starts it: the whole
    /// startup when it was unavailable at launch, or, after it was lost while
    /// TextMouth ran, a fresh read of library.json that carries this
    /// session's reading progress into it, then the repair and the saves
    /// that waited. Services that left their files unread are told to read
    /// them. VoiceOver hears how it went.
    /// - Returns: Whether the library is available now.
    @discardableResult
    func retryDataDirectory() -> Bool {
        guard dataDirectoryUnavailability != nil else { return true }
        guard checkDataDirectory() else {
            if let reason = dataDirectoryUnavailability {
                announcedUnavailability = reason
                VoiceOverAnnouncer.announce(LibraryViewModelWording.stillNotAvailable(reason.explanation))
            }
            return false
        }
        openLibraryAfterDataDirectoryReturned()
        return true
    }

    /// Opens a library that was unavailable, if a check finds it now,
    /// without a word either way. The iPhone asks as TextMouth comes to its
    /// screen (`PhoneAppModel`): a library kept shut until the first unlock
    /// is one the listener never knew to be missing (B98).
    func openLibraryIfItIsBack() {
        guard dataDirectoryUnavailability != nil, checkDataDirectory() else { return }
        openLibraryAfterDataDirectoryReturned(isAnnounced: false)
    }

    /// Opens the library once a check has found it (the check has already
    /// opened the gate and cleared the reason): the whole startup when it
    /// was unavailable at launch, or, after it was lost while TextMouth ran,
    /// a fresh read of library.json, then the lease again. Services that
    /// left their files unread are told to read them, and VoiceOver hears
    /// that the library is available, unless `isAnnounced` is false. Try
    /// Again and the fetch of the library's files
    /// (LibraryViewModel+LibraryFetch) both end here.
    func openLibraryAfterDataDirectoryReturned(isAnnounced: Bool = true) {
        if hasStartedLibrary {
            reloadLibraryAfterDataDirectoryReturned()
            dataDirectoryEnvironment.sessionLease?.begin()
            fetchLaunchFilesInBackground()
        } else {
            startLibrary()
        }
        announcedUnavailability = nil
        NotificationCenter.default.post(name: .dataDirectoryDidBecomeAvailable, object: nil)
        guard isAnnounced else { return }
        VoiceOverAnnouncer.announce(LibraryViewModelWording.available, from: unavailabilityWindow)
    }

    // MARK: The Library Not Available Screen

    /// Tells VoiceOver why the library can't be used, once for each reason,
    /// however many Library windows show the screen (FR02). The screen asks
    /// for this once VoiceOver has moved to the reason.
    func announceDataDirectoryUnavailability(from window: PlatformWindow? = nil) {
        guard let reason = dataDirectoryUnavailability, reason != announcedUnavailability else { return }
        announcedUnavailability = reason
        unavailabilityWindow = window ?? unavailabilityWindow
        VoiceOverAnnouncer.announce(DataDirectoryUnavailableText.announcement(for: reason), from: window)
    }

    /// Refuses an app-wide action that needs the library while it can't be
    /// used (FR02), such as a book opened from Finder: the Library Not
    /// Available screen shows `refusal`, and VoiceOver hears it.
    func refuseWhileDataDirectoryUnavailable(_ refusal: String, from window: PlatformWindow? = nil) {
        dataDirectoryRefusalNotice = refusal
        VoiceOverAnnouncer.announce(refusal, from: window)
    }

    // MARK: Losing the Data Directory

    /// Starts listening for what can take the data directory away while
    /// TextMouth runs: an unmounted volume, and a write that found the
    /// folder gone (`LibraryPersistenceService`).
    func observeDataDirectoryLoss() {
        #if os(macOS)
        dataDirectoryEnvironment.volumeNotifications.publisher(for: NSWorkspace.didUnmountNotification)
            .compactMap { $0.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] volume in self?.volumeDidUnmount(volume) }
            .store(in: &cancellables)
        #endif
        NotificationCenter.default.publisher(for: .dataDirectoryWriteFoundFolderMissing)
            .compactMap { $0.userInfo?[DataDirectoryEvents.rootKey] as? String }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] root in self?.dataDirectoryMayHaveVanished(at: root) }
            .store(in: &cancellables)
    }

    /// Checks the data directory again when the volume mounted at `volume`
    /// held it, by its name or by the folder a link leads to.
    func volumeDidUnmount(_ volume: URL) {
        guard let available = availableDataDirectory else { return }
        let volumePath = volume.standardizedFileURL.path
        let isOnVolume = [available.named.path, available.real.path].contains {
            Library.isPath($0, inTreeAt: volumePath)
        }
        guard isOnVolume else { return }
        DiagnosticLog.event(
            .storage,
            "DATA_DIRECTORY_UNMOUNTED: the volume \(volume.lastPathComponent) holding the library was unmounted"
        )
        dataDirectoryMayHaveVanished()
    }

    /// Checks the data directory again after something suggested it is gone
    /// (FR02). When it is, saving stops: index writes wait behind the gate,
    /// and record writes that fail stay listed for a retry. The Library
    /// windows then show the Library Not Available screen, and Try Again
    /// resumes. A report about another data directory, such as one this
    /// process no longer uses, changes nothing.
    /// - Parameter root: The data directory a write found missing, or nil
    ///   for the one in use.
    func dataDirectoryMayHaveVanished(at root: String? = nil) {
        guard hasStartedLibrary, dataDirectoryUnavailability == nil, let available = availableDataDirectory else {
            return
        }
        if let root, URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL.path != available.named.path {
            return
        }
        guard !checkDataDirectory() else { return }
        // Its folder may be gone: the lease ages out unless Try Again
        // resumes it.
        dataDirectoryEnvironment.sessionLease?.pause()
        DiagnosticLog.event(.storage, "DATA_DIRECTORY_LOST: stopped saving until the library is back")
    }
}

extension Notification.Name {
    static let openBookWindow = Notification.Name("openBookWindow")
}

// MARK: - Wording

/// What the library's view model says that no other wording enum owns: what
/// VoiceOver hears as the library comes back (FR34).
enum LibraryViewModelWording {
    /// What VoiceOver hears when Try Again finds the library still missing:
    /// "The library is still not available. <why>".
    static func stillNotAvailable(_ explanation: String) -> String {
        // Translators: Announced after Try Again on Library Not Available screen. %@: reason sentence.
        InterfaceText.line("libraryViewModel.stillNotAvailable", "The library is still not available. \(explanation)")
    }

    /// What to do when TextMouth can't go on as it is: it couldn't open again
    /// on another library, or an update has replaced it while it ran.
    static var openAgain: String {
        // Translators: Last sentence of Use This Library relaunch failure. Also alone in Terminal.
        InterfaceText.line("libraryViewModel.quitOpenAgain", "Quit TextMouth and open it again.")
    }

    /// What VoiceOver hears when the library is found again.
    static var available: String {
        // Translators: Announced when a previously missing library is found again.
        InterfaceText.line("libraryViewModel.available", "The library is available.")
    }

    /// Why a launch left a book alone (B298), in an alert under the book's title.
    static var closedWhileReading: String {
        // Translators: Launch alert (title is book title) after background-update crash. "It" is the book.
        InterfaceText.line("libraryViewModel.closedWhileReading", "TextMouth closed while it was bringing this book up to date, so the book stays as it was until the next version of TextMouth. Opening it may close TextMouth again.")
    }

    // MARK: Failure contexts

    /// What begins the error alert's message when a library operation fails:
    /// `OperationOutcome.failure(_:_:)` writes "<context>: <reason>".

    /// The context of a folder that could not be created.
    static var couldNotCreateFolder: String {
        // Translators: Start of create-folder error; colon and reason follow.
        InterfaceText.line("libraryViewModel.couldNotCreateFolder", "Could not create folder")
    }

    /// The context of books that could not be moved to a folder.
    static var couldNotMoveBooks: String {
        // Translators: Start of move-books error; colon and reason follow.
        InterfaceText.line("libraryViewModel.couldNotMoveBooks", "Could not move books")
    }

    /// The context of a duplicate's new copy that could not be discarded.
    static var couldNotDiscardDuplicateImport: String {
        // Translators: Start of error discarding duplicate import; colon and reason follow.
        InterfaceText.line("libraryViewModel.couldNotDiscardDuplicateImport", "Could not discard duplicate import")
    }

    /// The context of a replacement that could not go ahead.
    static var couldNotReplaceDuplicate: String {
        // Translators: Start of Replace Existing error; colon and reason follow.
        InterfaceText.line("libraryViewModel.couldNotReplaceDuplicate", "Could not replace duplicate")
    }

    /// The context of the books of an imported archive, a ZIP or any other, that could not be filed in their new folder.
    static var couldNotOrganizeImportedZIPBooks: String {
        // Translators: Start of error moving archive (ZIP, RAR, 7z, tar) books into folder; colon and reason follow.
        InterfaceText.line("libraryViewModel.organizeZipFailed", "Could not organize imported books")
    }

    /// The context of a folder that could not be deleted with its contents moved out.
    static func couldNotDeleteFolderAndMoveContents(_ name: String) -> String {
        // Translators: Start of delete-folder error; colon and reason follow. %@: folder name.
        InterfaceText.line("libraryViewModel.deleteFolderFailed", "Could not delete \"\(name)\" and move its contents")
    }

    /// The context of a folder's contents that could not be relocated.
    static var couldNotRelocateFolderContents: String {
        // Translators: Start of error moving deleted folder's contents; colon and reason follow.
        InterfaceText.line("libraryViewModel.couldNotRelocateFolderContents", "Could not relocate folder contents")
    }

    /// What the alert says when a folder to remove has an invalid or changed library path.
    static var couldNotRemoveFolderPathInvalid: String {
        // Translators: Error when a folder's library path is invalid or moved.
        InterfaceText.line("libraryViewModel.couldNotRemoveFolderPathInvalid", "Could not remove folder: its library path is invalid or has changed.")
    }

    /// The context of a refused move of the folder named `name`.
    static func couldNotMoveNamedFolder(_ name: String) -> String {
        // Translators: Start of refused folder-move error; colon and reason follow. %@: folder name.
        InterfaceText.line("libraryViewModel.couldNotMoveNamedFolder", "Could not move \"\(name)\"")
    }

    /// The context of a folder move that failed after the library accepted it.
    static var couldNotMoveFolder: String {
        // Translators: Start of move-folder disk error (changes reverted); colon and reason follow.
        InterfaceText.line("libraryViewModel.couldNotMoveFolder", "Could not move folder")
    }

    /// The context of a refused rename of the folder named `name`.
    static func couldNotRenameNamedFolder(_ name: String) -> String {
        // Translators: Start of refused folder-rename error; colon and reason follow. %@: current folder name.
        InterfaceText.line("libraryViewModel.couldNotRenameNamedFolder", "Could not rename \"\(name)\"")
    }

    /// The context of a folder rename that failed after the library accepted it.
    static var couldNotRenameFolder: String {
        // Translators: Start of rename-folder disk error (changes reverted); colon and reason follow.
        InterfaceText.line("libraryViewModel.couldNotRenameFolder", "Could not rename folder")
    }

    /// The reason a move is refused when a destination folder's path is not a safe library path.
    static var invalidDestinationFolderPath: String {
        // Translators: Error when destination folder path is invalid for moving.
        InterfaceText.line("libraryViewModel.invalidDestinationFolderPath", "A destination folder path is invalid.")
    }

    // MARK: Remove from Library Only

    /// The heading of the books Remove from Library Only kept, which the
    /// error alert lists one a line under it. `count` is how many.
    static func removalRefusedHeading(count: Int) -> String {
        count == 1
            // Translators: Alert heading over one book that could not be removed; one line about it follows.
            ? InterfaceText.line("common.thisBookCouldNotBeRemoved", "This book could not be removed from the library and remains in it:")
            // Translators: Alert heading over several books that could not be removed; one line per book follows.
            : InterfaceText.line("common.theseBooksCouldNotBeRemoved", "These books could not be removed from the library and remain in it:")
    }

    /// The heading of the books Remove from Library Only removed but whose
    /// bookInfo.json file stays.
    static func removalRecordLeftHeading(count: Int) -> String {
        count == 1
            // Translators: Remove from Library Only error heading; title and reason follow. File name: bookInfo.json.
            ? InterfaceText.line("libraryViewModel.removalRecordLeftHeading.stays", "This book was removed from the library, but its bookInfo.json file could not be deleted. It stays out of the library:")
            // Translators: Remove from Library Only error heading; titles and reasons follow. File name: bookInfo.json.
            : InterfaceText.line("libraryViewModel.removalRecordLeftHeading.these", "These books were removed from the library, but their bookInfo.json files could not be deleted. They stay out of the library:")
    }
}
