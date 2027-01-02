import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

/// Everything the iPhone app holds for as long as it runs: the library, the
/// settings, the sounds, the session that owns the open readers, the navigation
/// path, and the life cycle every slice joins.
///
/// It is made once for the process, never once per scene: the system may
/// disconnect a scene to reclaim memory while a book plays on with the screen
/// locked, and a second model would be a second library over the same files.
///
/// It compiles on the Mac too, where only the tests reach it. The Mac's own app
/// never makes one, so nothing here happens on the Mac.
@MainActor
final class PhoneAppModel: ObservableObject {
    /// The library, loaded as this model is made.
    let library: LibraryViewModel
    /// The index recovery sheet over the root view, kept here since the
    /// reader's screen waits while it is up (`showReader()`).
    @Published var indexRecoverySheet = PhoneIndexRecovery()
    /// Asks the Library on screen to take VoiceOver's focus back, as the
    /// index recovery sheet closes over it (`indexRecoverySheetClosed()`).
    let indexRecoveryClosed = PassthroughSubject<Void, Never>()
    /// The settings, read from config.json as this model is made.
    let settings: SettingsViewModel
    /// Plays the sounds of every reader.
    let soundEffects: SoundEffectService
    /// The owner of the open readers.
    let session: PhoneSession
    /// The life cycle, which the scene delegate calls and each slice joins.
    let lifeCycle = PhoneLifeCycle()

    /// One trail for the lifetime of this stack, shared by all folder screens.
    let folderHistory = PhoneFolderHistory()

    /// A sheet presented by the root belongs to the screen beneath it.
    /// Even a quick Back must retire a pending confirmation.
    let screenConfirmations = SheetConfirmations()

    /// The screens pushed over the Library, which `NavigationStack(path:)`
    /// binds to. The session hears whether the reader's screen is among them,
    /// and a Back or a scrub off it (`PhoneSession.leaveReader()`), wherever
    /// the change came from.
    @Published var path: [PhoneRoute] = [] {
        didSet {
            if oldValue != path { screenConfirmations.close() }
            if !path.contains(.librarySearch) { searchRowLeft = nil }
            folderHistory.followStack(from: oldValue, to: path)
            session.readerScreenShows = PhoneRoute.showsReader(path)
            if PhoneRoute.showsReader(oldValue), !session.readerScreenShows {
                session.leaveReader()
            }
        }
    }

    #if os(iOS)
    /// A folder's numbered view command, consumed by the root on return.
    var pendingViewNumber: Int?
    /// A row for the next folder screen to put VoiceOver on as it arrives
    /// (FU28: the folder of a book whose audio editor has closed).
    var pendingRowFocus: PhoneRowID?
    #endif

    /// Search Library's searches and results (DR01), made when the screen
    /// first opens and kept for the process, as the Mac keeps its window's:
    /// leaving the screen keeps the query, its options, and its results, and
    /// opening it again shows them.
    private(set) lazy var librarySearch: LibrarySearchModel = PhoneLibrarySearch.makeModel(for: self)

    /// The match to return to. Choosing one from a reader's new search
    /// changes the order of the screens and can rebuild the search view.
    var searchRowLeft: String?

    /// Whether the reader's screen waits for the index recovery sheet to
    /// close (`showReader()`).
    private var readerAwaitsRecoverySheet = false

    /// Whether `startAfterFirstWindow()` has run: a scene that reconnects shows
    /// a first window of its own, in the same process.
    private var hasStartedAfterFirstWindow = false
    /// The session's requests to show the reader's screen.
    private var showReaderSubscription: AnyCancellable?

    /// The app's own model, its parts made in the order the Mac's `TextMouthApp`
    /// holds them: the library, the settings, then the sounds. The phone's
    /// settings are applied as the model is made, before any reader can exist.
    /// The Mac's cloud services and window router have no
    /// part on a phone.
    convenience init() {
        let library = LibraryViewModel()
        let settings = SettingsViewModel()
        let soundEffects = SoundEffectService()
        self.init(
            library: library,
            settings: settings,
            soundEffects: soundEffects,
            session: PhoneSession(library: library, settings: settings, soundEffects: soundEffects),
            config: .shared
        )
    }

    /// A model of the parts given, which applies the phone's settings
    /// (`PhoneDefaults`) over `config`, and joins the parts together.
    init(
        library: LibraryViewModel,
        settings: SettingsViewModel,
        soundEffects: SoundEffectService,
        session: PhoneSession,
        config: ConfigService
    ) {
        self.library = library
        self.settings = settings
        self.soundEffects = soundEffects
        self.session = session
        folderHistory.observeFolders(in: library)
        PhoneDefaults.apply(to: settings, config: config)

        // A deletion closes the reader of a book it takes, which the session
        // does, and leaves that reader's screen if it shows, as when a book
        // went on to an episode while the question about its feed was up, or
        // one was opened while the feed's deletion waited for an import.
        library.readerCloser = { [weak self] bookID in
            self?.closeReader(ofBook: bookID)
        }

        // Work that should finish when TextMouth leaves the screen is held
        // through the life cycle's hold, a background task on iOS.
        let hold: @MainActor (_ name: String) -> (@MainActor () -> Void) = { [weak lifeCycle] name in
            lifeCycle?.beginHold(name) ?? {}
        }
        // A hand-over to the next book.
        session.beginHold = hold
        // A book being read again (Book Settings' Text Encoding, Braille Code,
        // Braille File Characters, and Reading rows, and a choice another
        // device made), so leaving TextMouth mid-read lets it finish
        // (`TextRereads.beginHold`).
        library.textRereads.beginHold = hold
        // Redo Text Extraction, which goes on a moment longer, and pauses
        // until TextMouth is back.
        library.textExtraction.beginHold = hold
        // Keep completed descriptions if the listener leaves the app.
        #if os(iOS)
        PictureDescriptionJobs.shared.follow(lifeCycle)
        #endif
        #if os(iOS) && DEBUG
        // A UI test's scan, read by no text recognition (FU98).
        if let words = PhoneLaunchRequest.scanText(ProcessInfo.processInfo.environment) {
            PDFTextParser.defaultRecognizer = PhoneUITestRecognizer(words: words)
        }
        // Stand in for a failed save in the UI test sandbox. A private ID
        // keeps the retry separate from any real writes. Neither touches disk.
        if let title = PhoneLaunchRequest.unsavedBook(ProcessInfo.processInfo.environment) {
            let id = UUID()
            let center = library.failureCenter
            center.recordFailure(.bookRecord(bookID: id, title: title), path: "bookInfo.json", error: CocoaError(.fileWriteOutOfSpace)) {
                [weak center] _ in center?.recordSuccess(.book(id))
            }
        }
        // A UI test's stand-in, which converts nothing, and lasts until Cancel.
        if let title = PhoneLaunchRequest.bookBeingConverted(ProcessInfo.processInfo.environment) {
            let conversion = library.oggConversion
            let bookID = UUID()
            conversion.enqueue(bookID: bookID, asked: false) {
                conversion.begin(bookID: bookID, title: title, tracks: 12)
                try? await Task.sleep(for: .seconds(3_600))
                conversion.end(bookID: bookID)
                return .cancelled
            }
        }
        #endif
        // What a temporary book's own library (FR131) has like the listener's.
        let equip: @MainActor (LibraryViewModel) -> Void = { library in
            // A book's audio being converted, which does the same (B146), and,
            // when somebody pressed Play for it, goes on under the system's
            // continued task, with the iPhone locked or another app in front.
            library.oggConversion.beginHold = hold
            let conversionTask = PhoneConversionTask(tasking: .platform) { [weak library] bookID in
                library?.cancelConversion(ofBook: bookID, saying: OggConversionWording.stoppedBySystem(title:))
            }
            library.oggConversion.onAskedStep = { [weak library] step in
                guard let library else { return }
                conversionTask.follow(step, of: library.oggConversion)
            }
            // A move of books between folders, whose index is saved last, and
            // the naming of chapters.
            library.beginHold = hold
        }
        equip(library)
        session.temporaryBooks.equip = equip
        session.temporaryBooks.takesAlong = PhoneFileEditorDrafts.shared.takeDrafts(ofBook:from:)
        // Files from other apps go to the library once it has started. The
        // import slice replaces this with its holding and its copying: a file
        // opened in place is security-scoped, and must be copied in its scope.
        lifeCycle.openedFiles = { [weak library] urls in
            guard let library, library.hasStartedLibrary else { return }
            library.importAndOpenFiles(urls: urls, from: nil)
        }
        // A library that iOS kept shut when it started TextMouth, before the
        // iPhone's first unlock, opens before it first shows (B98).
        lifeCycle.onWillEnterForeground { [weak library] in
            library?.openLibraryIfItIsBack()
            if let library, library.hasStartedLibrary, library.indexRecovery == nil {
                library.recentlyDeleted?.refresh(sweep: true)
            }
        }
        // Leaving the screen: what reopens the book is kept, then everything
        // waiting is saved, since iOS gives a suspended app no last call. The
        // reader is not closed, nor its listening session ended: a book playing
        // with the screen locked is still being listened to. The flush is the
        // life cycle's one timed and logged flush, so every flush is measured
        // the same way.
        lifeCycle.onDidEnterBackground { [weak self] in
            guard let self else { return }
            self.session.noteAppLeavingForeground(readerScreenShowing: PhoneRoute.showsReader(self.path))
            PhoneLifeCycle.flushPendingWrites(because: "entered-background")
        }
        // Search Library on top as the app leaves the screen is that screen
        // left, as Back leaves it, and the app's return is its return: iOS
        // calls no `onDisappear` or `onAppear` for either, and a book playing
        // behind a locked phone would otherwise have the library's texts
        // prepared under it (DR01's check).
        lifeCycle.onDidEnterBackground { [weak self] in
            guard let self, PhoneRoute.showsLibrarySearch(self.path) else { return }
            self.librarySearch.screenClosed()
        }
        lifeCycle.onWillEnterForeground { [weak self] in
            guard let self, PhoneRoute.showsLibrarySearch(self.path) else { return }
            self.librarySearch.screenOpened()
        }
        showReaderSubscription = session.showReaderRequests.sink { [weak self] _ in
            self?.showReader()
        }
    }

    /// Shows the reader's screen, pushing it unless it is there.
    ///
    /// While the index recovery sheet asks what to do or says what it did
    /// (B98), as at a launch that opens the last book again, the screen
    /// waits for it to close. As it arrives, the screen puts VoiceOver's
    /// focus on Play and says the book's title: under the sheet, the
    /// listener could reach neither, and would be left on no control once
    /// the sheet had closed.
    func showReader() {
        readerAwaitsRecoverySheet = indexRecoverySheet.isPresented(in: library)
        guard !readerAwaitsRecoverySheet else { return }
        path = PhoneRoute.showingReader(on: path)
    }

    /// The index recovery sheet has closed: the reader's screen that waited
    /// for it arrives, and otherwise the Library, when it is the one on
    /// screen, takes VoiceOver's focus back.
    func indexRecoverySheetClosed() {
        if readerAwaitsRecoverySheet, session.reader != nil {
            showReader()
        } else if path.isEmpty {
            indexRecoveryClosed.send()
        }
        readerAwaitsRecoverySheet = false
    }

    /// Closes the reader of the book `bookID`, as the audio editor asks
    /// before it opens on that book, since a save replaces the file the
    /// reader plays (`AudioEditorLauncher.open`), and as a deletion asks
    /// before the book's files go (`LibraryViewModel.readerCloser`). Another
    /// open book is left as it was.
    ///
    /// When that book's reader was the one the reader's screen shows, as when
    /// Edit Audio… was chosen in its Book Actions (FR61), the screen is left
    /// too. It would otherwise stay, showing no book or the book that went
    /// on behind. Search Library stays on screen if it was already on top.
    ///
    /// The screen is left first, as Back leaves it (`PhoneSession
    /// .leaveReader()`, which the path's change calls), and the book closed
    /// after: a book open behind then comes back as it was. Closed first,
    /// that book would be the one on screen as the screen left, and one the
    /// listener never played, moved in, or read would be closed with it.
    func closeReader(ofBook bookID: UUID) {
        if session.reader?.book.id == bookID, PhoneRoute.showsReader(path) {
            path = PhoneRoute.leavingReader(path)
        }
        session.closeBook(id: bookID)
    }

    /// What the app starts once the first screen shows, rather than before it,
    /// once for the process: listing the voices, off the main thread, as the
    /// Mac's first window does, without which "No voices are installed" would be
    /// said falsely; and the log's line naming this build, as the Mac's app
    /// delegate writes it.
    func startAfterFirstWindow() {
        guard !hasStartedAfterFirstWindow else { return }
        hasStartedAfterFirstWindow = true
        VoiceCatalog.shared.loadIfNeeded()
        DiagnosticLog.event(.app, BuildIdentity.current.diagnosticLine)
        // An interface test's temporary book (FR131), in a sandbox alone. No listener has a way in yet.
        if let file = PhoneLaunchRequest.temporaryBook(ProcessInfo.processInfo.environment) {
            Task { @MainActor [library] in _ = await library.openTemporaryBook(from: file) }
        }
    }
}

extension PictureDescriptionJobs {
    /// Connect a reader's jobs to the phone's background time and its
    /// return to the screen. The shared reader only needs those events.
    func follow(_ lifeCycle: PhoneLifeCycle) {
        lifeCycle.onDidEnterBackground { [weak self, weak lifeCycle] in
            guard let lifeCycle else { return }
            self?.enteredBackground {
                lifeCycle.beginHold("Describe Pictures") // l10n: no (an iOS background task name)
            }
        }
        lifeCycle.onDidBecomeActive { [weak self] in self?.becameActive() }
    }
}
