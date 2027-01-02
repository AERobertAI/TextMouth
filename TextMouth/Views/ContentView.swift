import SwiftUI
import Combine
import TextMouthBase
import TextMouthParsers

/// The Library window's progress overlay and the fallback wording for
/// errors. The Mac and iPhone share the buttons through `CommonWording`.
enum LibraryWindowWording {
    /// The title of the overlay shown while the library's text is extracted.
    static var extractingTextTitle: String {
        // Translators: Progress overlay title when extracting book text; count follows.
        InterfaceText.line("libraryWindow.extractingTextTitle", "Extracting Text")
    }

    /// The title of the alert about a problem, when it has no more specific title.
    static var errorTitle: String {
        // Translators: Generic alert title for errors in the app or reader.
        InterfaceText.line("common.error", "Error")
    }

    /// The message of an alert about a problem, when nothing more is known about it.
    static var unknownError: String {
        // Translators: Alert message when no details are known about an error.
        InterfaceText.line("common.anUnknownErrorOccurred", "An unknown error occurred.")
    }
}

/// Root view for a library window. Each library window has its own navigation state.
struct LibraryWindowView: View {
    /// The ID of the Library's window group. Without one, its windows are named after the whole type of their content, which
    /// changes with nearly every version, and a size saved under that name was lost with it (B385). The app that hosts the
    /// tests has another, so that it leaves the size of the listener's own Library window alone.
    nonisolated static let windowID = TextMouthRuntime.current.isHostedTest ? "library-tests" : "library"

    @EnvironmentObject var libraryViewModel: LibraryViewModel
    @EnvironmentObject var settingsViewModel: SettingsViewModel
    @EnvironmentObject var libraryWindowRouter: LibraryWindowRouter
    @Environment(\.openWindow) private var openWindow

    @State private var currentFolderPath = ""
    /// The view this window shows (October 30, 2026): nil until the window
    /// first appears, when it takes the first view the View pop-up offers
    /// and keeps it, however the list of views changes, until the listener
    /// chooses another (or it is deleted).
    @State private var viewID: LibraryViewID?
    /// The Library's views, observed so the title and the view shown follow
    /// a change made in Settings or config.json.
    @ObservedObject private var views = LibraryViewDefinitionStore.shared
    @State private var showFileImporter = false
    /// Presents the New from Text sheet, from the toolbar or through the
    /// router for File > New from Text....
    @State private var showTextInput = false
    /// Keep this window's editor alive when the list gives way to the
    /// Library Not Available screen during an edit or a save.
    @StateObject private var textHub = NewFromTextHub()
    /// The NSWindow hosting this library view, captured via WindowAccessor
    @State private var hostWindow: PlatformWindow?
    /// The app-wide actions that reached this window while the library's
    /// files were on their way from the cloud, such as books opened from
    /// Finder, in order: all taken once the library opens, all refused, with
    /// the books named, if it does not.
    @State private var heldGlobalActions: [GlobalAction] = []

    /// Finder-style folder navigation history (back/forward with Cmd+[ / Cmd+])
    @StateObject private var folderNav = FolderNavigationHistory()
    /// The removal preferences, observed so the Remove Book dialog's words
    /// follow a change made in Settings, even while the dialog is open.
    @ObservedObject private var removal = RemovalPreferencesModel.shared

    var body: some View {
        // Read while the view is installed, as SwiftUI requires, and lent to
        // the router with this window's way of taking app-wide actions.
        let openReaderWindow = openWindow
        // Use the same books, sync state and file choice for the words
        // and the answer, even if another window changes the library.
        let books = libraryViewModel.pendingRemoveBooks
        let sharing = libraryViewModel.pendingRemovalSharing
        let syncWhenAsked = !books.isEmpty && SyncCenter.shared.maySendRemovals(from: libraryViewModel)
        let removalChoice = RemovalChoiceWording(
            books: books, movesToTrash: removal.preferences.movesToTrash, filesStay: !books.isEmpty && sharing.staying.count == books.count
        )
        ZStack {
            // While the data directory can't be used, the whole window says
            // why, with Try Again and Quit, in place of the library (FR02).
            if let unavailability = libraryViewModel.dataDirectoryUnavailability {
                DataDirectoryUnavailableView(
                    unavailability: unavailability,
                    notice: libraryViewModel.dataDirectoryRefusalNotice,
                    onAnnounce: { libraryViewModel.announceDataDirectoryUnavailability(from: hostWindow) },
                    onTryAgain: { libraryViewModel.retryDataDirectory() },
                    onQuit: {
                        // Quitting is the Mac's; an iPhone app closes from
                        // the system, so the button does nothing there.
                        #if os(macOS)
                        QuitRequest.ask()
                        #endif
                    },
                    // A library file that did not arrive beside the other
                    // (risk 5): opened without it only as the listener chooses.
                    onOpenWithoutAwaitedFile: { libraryViewModel.openLibraryWithoutTheAwaitedFile() }
                )
            } else {
                LibraryView(
                    currentFolderPath: $currentFolderPath,
                    shownViewID: shownViewID,
                    showFileImporter: $showFileImporter,
                    showTextInput: $showTextInput,
                    textHub: textHub,
                    onOpenBook: { book in
                        // No book opens while the library moves (FR02).
                        guard !refuseWhileTheLibraryMoves(.openBookWindow(book.id)) else { return }
                        openWindow(id: BookReaderWindowView.windowID, value: book.id)
                    }
                )
                // The feed downloads section, below the list while feed
                // downloads run, which insets the list by its height and
                // hides nothing of it, since downloads may run for many
                // minutes; redrawn alone, as the downloads report (FR10).
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    FeedDownloadProgressObserver(library: libraryViewModel, progress: libraryViewModel.feedDownloadProgress)
                }
                // Library index recovery: presented at launch when library.json
                // cannot be read, and again from the recovery banner.
                .sheet(isPresented: shown(\.showIndexRecoveryOptions, cameUpIn: \.recoveryWindow)) { indexRecoverySheet }

                Self.progressOverlays(for: libraryViewModel)
            }
        }
        .background(WindowAccessor(onWindowFound: { window in
            if let previousWindow = hostWindow, previousWindow !== window {
                libraryWindowRouter.unregister(previousWindow)
            }
            hostWindow = window
            registerForGlobalActions(window, openingReadersWith: openReaderWindow)
            NotificationCenter.default.post(name: .refreshContextMenus, object: nil)
        }))
        // Tell SwiftUI that an existing Library scene can receive any incoming
        // file URL. Without this registration, external book opens fall
        // through to a newly-created instance of the first WindowGroup.
        .handlesExternalEvents(preferring: [], allowing: ["*"])
        .focusedValue(\.activeWindowType, .library)
        .onAppear {
            // A new window keeps the view it opens at, the first one offered.
            if viewID == nil {
                viewID = shownView.id
            }
            // SwiftUI shows a closed Library window again, rather than open
            // a new one, for a book opened from Finder; the window takes
            // app-wide actions again from then on. A window appearing for
            // the first time registers once its hosting window is found.
            if let hostWindow {
                registerForGlobalActions(hostWindow, openingReadersWith: openReaderWindow)
            }
            NotificationCenter.default.post(name: .refreshContextMenus, object: nil)
        }
        .onDisappear {
            refuseHeldGlobalActions()
            if let hostWindow {
                libraryWindowRouter.unregister(hostWindow)
            }
        }
        .navigationTitle(windowTitle)
        // A held action is taken when the library opens, or refused when the
        // fetch ends without it.
        .onChange(of: libraryViewModel.dataDirectoryUnavailability) {
            releaseHeldGlobalActions(openingReadersWith: openReaderWindow)
        }
        // Nor can they open when another library was chosen.
        .onChange(of: libraryViewModel.librarySwitchPending) {
            if libraryViewModel.librarySwitchPending {
                refuseHeldGlobalActions()
            }
        }
        .frame(minWidth: 600, minHeight: 400)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: FileImportService.supportedTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                // Chosen at the Reading List, the books join it, and go to
                // the folder this window showed last (FR09).
                libraryViewModel.importFiles(
                    urls: urls,
                    toFolder: currentFolderPath,
                    from: ImportOrigin(window: hostWindow),
                    addingToReadingList: shownView.addsImportedBooksToReadingList
                )
            case .failure(let error):
                libraryViewModel.presentAlert(error.localizedDescription)
            }
        }
        .alert(
            libraryViewModel.errorTitle ?? LibraryWindowWording.errorTitle,
            isPresented: shown(\.showError, cameUpIn: \.alertWindow)
        ) {
            Button(CommonWording.ok, role: .cancel) {}
        } message: {
            Text(libraryViewModel.errorMessage ?? LibraryWindowWording.unknownError)
        }
        // Remove book confirmation dialog (supports single or multiple books).
        // Its words say whether the files go to the Trash, are deleted
        // permanently, or stay, as the Trash preference chooses (TODO A08).
        .alert(
            removalChoice.title,
            isPresented: shown(\.showRemoveBookDialog, cameUpIn: \.removalWindow)
        ) {
            if removalChoice.offersDeletion {
                Button(removalChoice.deleteButtonTitle, role: .destructive) {
                    libraryViewModel.pendingRemoveBooks = []
                    libraryViewModel.confirmRemoval(of: books, mode: removalChoice.deletion.mode, sharing: sharing, syncWhenAsked: syncWhenAsked) { report in
                        // Say what Delete Download kept after the question closes (REV11 F6).
                        VoiceOverAnnouncer.announceAfterSheetCloses(report, from: hostWindow)
                    }
                }
            }
            // Not for feed items alone, which Remove from Library Only refuses:
            // their Remove is Delete Download (FR11).
            if removalChoice.offersLibraryOnly {
                Button(removalChoice.keepButtonTitle) {
                    libraryViewModel.pendingRemoveBooks = []
                    libraryViewModel.confirmRemoval(of: books, mode: .keepFiles, sharing: sharing, syncWhenAsked: syncWhenAsked) { report in
                        VoiceOverAnnouncer.announceAfterSheetCloses(report, from: hostWindow)
                    }
                }
            }
            Button(CommonWording.cancel, role: .cancel) {
                libraryViewModel.pendingRemoveBooks = []
            }
        } message: {
            if !books.isEmpty {
                Text(libraryViewModel.deletionMessage(
                    removalChoice.message(syncIsOn: syncWhenAsked && sharing.local.isEmpty), deleting: books,
                    sharing: sharing, syncIsOn: syncWhenAsked,
                    downloadsWith: removalChoice.offersLibraryOnly ? removalChoice.deleteButtonTitle : nil
                ))
            }
        }
        // Import questions: replace or keep a duplicate, delete an original
        // file, put a ZIP archive's books in a folder. They wait in one queue
        // and are asked one at a time, each in the window its import started
        // in (TODO I01). With them the passwords of protected books, and New
        // from Text.
        .modifier(LibraryWindowSheets(library: libraryViewModel, texts: textHub, window: hostWindow, router: libraryWindowRouter))
        // While the library moves, its progress and Cancel, in a sheet that
        // keeps this window's library from changing until the move ends
        // (FR02). It closes by itself when the move does.
        .sheet(item: movingLibrary) { move in
            DataDirectoryMoveSheet(move: move)
        }
        // Open Book..., New from Text..., Import Folder…, Go to Library,
        // items opened from Finder, opening a book's reader, and Continue to
        // Next Book are app-wide actions: the router hands each to exactly
        // one window (TODO A05), this one through
        // `takeGlobalAction(_:openingReadersWith:)` when it is chosen.
        .onReceive(NotificationCenter.default.publisher(for: .goBack)) { _ in take(.back) }
        .onReceive(NotificationCenter.default.publisher(for: .goForward)) { _ in take(.forward) }
        .onReceive(NotificationCenter.default.publisher(for: .navigateUpLevel)) { _ in take(.up) }
        // Record folder changes into the navigation history and announce them.
        // The sort shown follows the location without any loading: the window
        // title and the list restore it from the library whenever they draw.
        // Search Library's "Search in" reads where this window is (DR02).
        .onChange(of: LibraryLocation(view: shownView, folderPath: currentFolderPath), initial: true) { _, location in
            libraryViewModel.shownLocation = location
        }
        .onChange(of: currentFolderPath) { _, newPath in
            folderNav.recordVisit(to: newPath)
            announceFolderChange(newPath)
        }
    }

    /// The options of the index recovery, while the library's index can't be read.
    @ViewBuilder private var indexRecoverySheet: some View {
        if let recovery = libraryViewModel.indexRecovery {
            LibraryIndexRecoverySheet(
                recovery: recovery,
                onTryAgain: { announceRecoveryOutcome(libraryViewModel.retryLibraryIndex()) },
                onRebuild: { announceRecoveryOutcome(libraryViewModel.rebuildLibraryIndex()) },
                onContinue: { libraryViewModel.showIndexRecoveryOptions = false },
                onQuit: { libraryViewModel.quitWithoutWritingLibraryIndex() }
            )
        }
    }

    /// Announce what a library index recovery action did. When the action
    /// closed the recovery sheet, wait for VoiceOver to settle on the library
    /// first, so the change of focus does not cut the announcement off.
    private func announceRecoveryOutcome(_ outcome: LibraryIndexRecoveryOutcome) {
        if libraryViewModel.showIndexRecoveryOptions {
            VoiceOverAnnouncer.announce(outcome.message, from: hostWindow)
        } else {
            VoiceOverAnnouncer.announceAfterSheetCloses(outcome.message, from: hostWindow)
        }
    }

    /// Whether this window shows the library's alert, question or sheet that `flag` stands for and that came up in `origin`:
    /// with several Library windows open, one does, and the others close nothing. `origin` is read as the binding is, since a
    /// question asked anew in another window takes the first one's away, whose closing must not close the new one.
    private func shown(
        _ flag: ReferenceWritableKeyPath<LibraryViewModel, Bool>, cameUpIn origin: KeyPath<LibraryViewModel, PlatformWindow?>
    ) -> Binding<Bool> {
        let library = libraryViewModel, router = libraryWindowRouter, window = hostWindow
        return .droppingRepeats(
            get: { library[keyPath: flag] && router.shows(window, whatCameUpIn: library[keyPath: origin]) },
            set: { library[keyPath: flag] = $0 }
        )
    }

    /// The window title: the location and the sort it shows, restored from
    /// the setting saved for the location by the same function the list
    /// sorts with, so the title agrees with the order and the Sort menu from
    /// the first frame (TODO A06).
    private var windowTitle: String {
        // VoiceOver names the window by its title when moving between
        // windows, so it says why the library isn't shown (FR02).
        if let reason = libraryViewModel.dataDirectoryUnavailability {
            return DataDirectoryUnavailableText.title(for: reason)
        }
        let location = LibraryLocation(view: shownView, folderPath: currentFolderPath)
        return location.windowTitle(sortedBy: libraryViewModel.sortState(at: location))
    }

    /// The view this window shows: the one it keeps, or, before it first
    /// appears, or once the one it kept is deleted, the first view its
    /// pop-up offers (`LibraryViewModel.shownView`).
    private var shownView: LibraryViewDefinition {
        libraryViewModel.shownView(viewID, in: views.list, center: LibraryFeedFolders.shared.center).view
    }

    /// The binding the window's list shows its view through, set by the View
    /// pop-up and a feed row's open: the view this window keeps, even once
    /// it is deleted, so the list notices, moves to the first view offered,
    /// and says so (`LibraryView.followDeletedView`); before the window first
    /// appears, the first view offered.
    ///
    /// It is the state's own binding, never one made of closures. SwiftUI
    /// takes a binding made of closures for changed whenever anything around
    /// its view changes, so the whole list was drawn again each time the
    /// window gained or lost the front or a shortcut changed (FR22).
    private var shownViewID: Binding<LibraryViewID> {
        $viewID[or: shownView.id]
    }

    /// Goes to the folder that `step` leads to, if this window is in front
    /// and there is one (`FolderNavigationHistory.path(after:at:in:)`).
    private func take(_ step: FolderStep) {
        let location = LibraryLocation(view: shownView, folderPath: currentFolderPath)
        guard isKeyLibraryWindow, let path = folderNav.path(after: step, at: location, in: libraryViewModel.library) else { return }
        currentFolderPath = path
    }

    /// Announce the new folder name and book count to VoiceOver when
    /// navigating; a feed's folder is announced with its feed's items
    /// counted (FR03). Only Folders shows a folder: behind another view it
    /// changes when another window or device deletes it, and nothing is said.
    private func announceFolderChange(_ path: String) {
        guard shownView.kind == .folders else { return }
        let message = FolderNavigationHistory.announcement(
            for: path,
            library: libraryViewModel.library,
            feedFolders: .shared
        )
        // Through the announcer, which picks the window when this one isn't
        // known yet and records rather than posts under hosted tests (TODO
        // 3645).
        VoiceOverAnnouncer.announce(message, from: hostWindow)
    }

    /// True when this library window is the current key (focused) window.
    /// Used to prevent multiple library windows from all responding to the same
    /// global notification (e.g. opening a file dialog in every library window at once).
    private var isKeyLibraryWindow: Bool {
        guard let hostWindow = hostWindow else { return true }
        return hostWindow.isKeyWindow
    }

    // MARK: - App-Wide Actions (TODO A05)

    /// Registers this Library window with the router, lending it the way
    /// this window takes app-wide actions. The router decides which one
    /// window takes each action; this window never acts on an app-wide
    /// notification by itself, since SwiftUI keeps a closed Library window's
    /// view alive and still receiving notifications.
    ///
    /// - Parameters:
    ///   - window: This view's hosting window.
    ///   - openReaderWindow: This window's `openWindow` action, read while
    ///     the view was installed, which opens a book's reader window.
    private func registerForGlobalActions(_ window: PlatformWindow, openingReadersWith openReaderWindow: OpenWindowAction) {
        libraryWindowRouter.register(window) { action in
            takeGlobalAction(action, openingReadersWith: openReaderWindow)
        }
    }

    /// Refuses `actions` because the library can't be used: the window says
    /// so, and the requests the actions carried are dropped with them. Actions
    /// that were held while the files were on their way (`wasHeld`) are
    /// refused together in one sentence that names the books not opened.
    private func refuse(_ actions: [GlobalAction], wasHeld: Bool) {
        let message = wasHeld
            ? DataDirectoryUnavailableText.heldRefusal(of: actions)
            : actions.first.flatMap(DataDirectoryUnavailableText.refusal(of:))
        for action in actions {
            ReaderOpenRefusal.dropRequests(for: action)
        }
        guard let message else { return }
        libraryViewModel.refuseWhileDataDirectoryUnavailable(message, from: hostWindow)
    }

    /// Refuses every held action: the fetch failed, the window is closing, or
    /// another library was chosen. Does nothing when none is held.
    private func refuseHeldGlobalActions() {
        guard !heldGlobalActions.isEmpty else { return }
        let held = heldGlobalActions
        heldGlobalActions = []
        refuse(held, wasHeld: true)
    }

    /// Takes every held action, in order, once the library is open, or
    /// refuses them all when the library is unavailable and no longer on its
    /// way. Nothing happens while the files are still arriving.
    private func releaseHeldGlobalActions(openingReadersWith openReaderWindow: OpenWindowAction) {
        guard !heldGlobalActions.isEmpty else { return }
        let reason = libraryViewModel.dataDirectoryUnavailability
        guard reason?.isGettingFromCloud != true else { return }
        if reason == nil {
            let held = heldGlobalActions
            heldGlobalActions = []
            for action in held {
                takeGlobalAction(action, openingReadersWith: openReaderWindow)
            }
        } else {
            refuseHeldGlobalActions()
        }
    }

    /// Takes an app-wide action the router chose this Library window for.
    /// A panel is presented on this window, brought to the front first: a
    /// reader, Settings, or another Library window may be key, and the panel
    /// must appear where the user and VoiceOver are.
    private func takeGlobalAction(_ action: GlobalAction, openingReadersWith openReaderWindow: OpenWindowAction) {
        // Nothing is added to the library or opened from it while it can't
        // be used (FR02): the window comes forward and says so instead, and
        // a refused open's requests are dropped with it.
        // While the library's files are on their way, the action waits for
        // the library, which opens by itself, instead of being refused.
        if let reason = libraryViewModel.dataDirectoryUnavailability,
           DataDirectoryUnavailableText.refusal(of: action) != nil {
            bringToFront()
            if reason.isGettingFromCloud {
                heldGlobalActions.append(action)
            } else {
                refuse([action], wasHeld: false)
            }
            return
        }
        // Nor while it moves (FR02).
        if refuseWhileTheLibraryMoves(action) {
            bringToFront()
            return
        }
        switch action {
        case .openBookFile:
            bringToFront()
            showFileImporter = true
        case .newFromText:
            bringToFront()
            showTextInput = true
        case .importDAISYFolder:
            bringToFront()
            presentDAISYFolderPanel()
        case .addFromURL(let address):
            bringToFront()
            AddLink.fillIn(address, inLibraryWindow: hostWindow)
        case .goToLibrary:
            bringToFront()
        case .openFiles(let items):
            // A Library window is already on screen for the items: SwiftUI
            // shows one for them, or the router opened one. The import's
            // progress and questions appear there, and each book imported
            // opens afterwards.
            libraryViewModel.importAndOpenFiles(urls: items, from: ImportOrigin(window: hostWindow))
        case .openBookWindow(let bookID), .continueToNextBook(let bookID):
            // Opens the book's reader window, or brings it forward when it
            // is already open.
            openReaderWindow(id: BookReaderWindowView.windowID, value: bookID)
        }
    }

    /// Brings this Library window to the front as the key window, out of
    /// the Dock first when it was minimized.
    private func bringToFront() {
        #if os(macOS)
        guard let hostWindow else { return }
        if hostWindow.isMiniaturized {
            hostWindow.deminiaturize(nil)
        }
        hostWindow.makeKeyAndOrderFront(nil)
        #endif
    }

    // MARK: - While the Library Moves (FR02)

    /// The move under way, which presents its sheet while there is one. The
    /// model alone ends it: SwiftUI closing the sheet changes nothing.
    private var movingLibrary: Binding<DataDirectoryMoveProgress?> {
        Binding(get: { libraryViewModel.dataDirectoryMove }, set: { _ in })
    }

    /// Refuses `action` while the library moves, when it opens or adds a
    /// book: the move's sheet shows why and VoiceOver hears it, from the key
    /// window, which is the sheet itself while it is in front. A refused
    /// open's requests to start the book or read it from the reading list
    /// are dropped at once, rather than left to wait out their lifetime
    /// (`ReaderOpenRefusal`). Returns whether it was refused.
    private func refuseWhileTheLibraryMoves(_ action: GlobalAction) -> Bool {
        guard let move = libraryViewModel.dataDirectoryMove,
              let refusal = DataDirectoryMoveWording.refusal(of: action) else { return false }
        move.refuse { DataDirectoryMoveWording.refusal(of: action) ?? refusal }
        VoiceOverAnnouncer.announce(refusal)
        ReaderOpenRefusal.dropRequests(for: action)
        return true
    }

    /// Presents the folder-only panel of Library > Import Folder… as a
    /// sheet on this Library window (on its own while the window is not yet
    /// known), and imports the folders chosen into the folder being viewed
    /// (TODO I02), or, at the Reading List, into the folder viewed last, the
    /// books then joining the list (FR09).
    private func presentDAISYFolderPanel() {
        #if os(macOS)
        let panel = LibraryViewModel.makeDAISYFolderPanel().makePanel()
        let destination = currentFolderPath
        let origin = ImportOrigin(window: hostWindow)
        let addsToReadingList = shownView.addsImportedBooksToReadingList
        let viewModel = libraryViewModel
        panel.present(on: hostWindow) { response in
            guard response == .OK else { return }
            viewModel.importDAISYFolders(
                panel.urls,
                toFolder: destination,
                from: origin,
                addingToReadingList: addsToReadingList
            )
        }
        #else
        // Importing folders on iPhone is phase 1's: there is no folder
        // panel here, so the command does nothing.
        return
        #endif
    }
}

private extension Optional where Wrapped == LibraryViewID {
    /// The view a window keeps, or `first` while it keeps none, for a binding
    /// to the kept view (`LibraryWindowView.shownViewID`).
    subscript(or first: LibraryViewID) -> LibraryViewID {
        get { self ?? first }
        set { self = newValue }
    }
}

// MARK: - Progress Overlay

/// Reusable progress overlay for long-running operations (import, extraction, etc.)
///
/// For VoiceOver the overlay is a container labelled with its status
/// (`spokenStatus`). It contains its parts rather than combining them, so a
/// Cancel button inside stays a control of its own that VoiceOver can reach
/// and press (TODO I05).
struct ProgressOverlay: View {
    let title: String
    let current: Int
    let total: Int
    let message: String
    /// Words the count of the items done of the total, the noun agreeing
    /// with the total: "0 of 1 book extracted", "3 of 10 books processed".
    /// Each caller's own line, so every language counts by its own rules.
    let count: (_ done: Int, _ total: Int) -> String
    /// Lines shown under the message, each on its own: the import overlay's
    /// time on the book under way and its time left, or that the imports
    /// are cancelling (FR10). A caller that shows any words `spokenSummary`
    /// to read them too, as the import overlay does. None by default.
    var details: [String] = []
    /// What VoiceOver reads for the overlay, when the caller words it, as
    /// the import overlay does with every line it shows (FR10,
    /// `ImportProgressState.spokenStatus`); nil reads the title and the
    /// count, or the message while the bar only spins.
    var spokenSummary: String? = nil
    /// Cancels the operation the overlay shows, from its Cancel button or
    /// the Escape key; nil, the default, shows no Cancel button.
    var onCancel: (@MainActor () -> Void)? = nil
    /// What VoiceOver calls the Cancel button, and says it does: the
    /// import's words, unless the caller cancels something else.
    var cancelLabel = Self.cancelButtonLabel
    var cancelHint = Self.cancelButtonHint
    /// Only the first operation takes Escape and Command-Period when two offer Cancel.
    var cancelShortcut: KeyboardShortcut? = .cancelAction

    /// What VoiceOver calls the import's Cancel button, which says what it
    /// cancels (`ImportProgressWording.cancelButtonLabel`).
    nonisolated static var cancelButtonLabel: String { ImportProgressWording.cancelButtonLabel }
    /// What VoiceOver says the import's Cancel button does
    /// (`ImportProgressWording.cancelButtonHint`).
    nonisolated static var cancelButtonHint: String { ImportProgressWording.cancelButtonHint }

    /// The items done of the total, as the overlay shows them and VoiceOver
    /// reads them.
    var shownCount: String { count(current, total) }

    var body: some View {
        VStack(spacing: 16) {
            Text(title).sectionHeading()

            // VoiceOver can reach a bar directly, without reading the
            // heading or the status of the group it belongs to.
            Group {
                if total > 0 {
                    ProgressView(value: Double(current), total: Double(total))
                        .progressViewStyle(.linear)
                        .frame(width: 300)
                } else {
                    ProgressView()
                        .progressViewStyle(.circular)
                }
            }
            .accessibilityLabel(title)

            if total > 0 {
                Text(shownCount)
                    .font(.body)
            }

            if !message.isEmpty {
                Text(message).secondaryCaption()
            }

            // By position: two details never repeat, but a line's words
            // change as the import moves, and its place stays the same.
            ForEach(Array(details.enumerated()), id: \.offset) { _, line in
                Text(line).secondaryCaption()
            }

            if let onCancel {
                Button(CommonWording.cancel, action: onCancel)
                    .keyboardShortcut(cancelShortcut)
                    .accessibilityLabel(cancelLabel)
                    .accessibilityHint(cancelHint)
            }
        }
        .padding(32)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(radius: 10)
        // A container, not one combined element: combining would fold the
        // Cancel button into the status, out of VoiceOver's reach.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spokenStatus)
    }

    /// What VoiceOver reads for the overlay: the caller's own summary when
    /// it gives one (`spokenSummary`); otherwise its title, then the items
    /// done of the total while the bar has one, whose message, such as the
    /// text cache's "Updating text cache: 3 of 60...", only repeats the
    /// count. While the bar is indeterminate, the message carries the
    /// progress instead, so it follows the title; with no message, the
    /// title is read alone.
    var spokenStatus: String {
        if let spokenSummary {
            return spokenSummary
        }
        if total > 0 {
            return SentenceWording.labelled(title, shownCount)
        }
        return message.isEmpty ? title : SentenceWording.labelled(title, message)
    }
}

extension LibraryWindowView {
    /// Independent operations can run together. Stack their progress and keep every button reachable in a small
    /// window. Only the progress that changes observes its updates, leaving the Library list alone.
    static func progressOverlays(for libraryViewModel: LibraryViewModel) -> some View {
        let stack = VStack(spacing: 16) {
            // Import progress overlay, whose Cancel button stops ZIP
            // imports, redrawn alone as the imports report (FR10)
            if libraryViewModel.isImporting {
                ProgressObserver(progress: libraryViewModel.importProgress) { progress in
                    // Ticks in the steps the time on a book moves in,
                    // counted from when the book under way began, so
                    // that time keeps up between the import's reports.
                    TimelineView(.periodic(from: progress.state.book?.startedAt ?? Date(), by: ImportProgressWording.timeOnBookStep)) { _ in
                        importProgressOverlay(for: libraryViewModel, at: progress.now())
                    }
                }
            }

            // Text extraction progress overlay (shown on startup or
            // re-extraction), redrawn alone as each book finishes (TODO PERF12)
            ProgressObserver(progress: libraryViewModel.textExtraction) { extraction in
                if extraction.isExtracting {
                    ProgressOverlay(
                        title: LibraryWindowWording.extractingTextTitle,
                        current: extraction.current,
                        total: extraction.total,
                        message: extraction.message,
                        count: TextExtractionProgress.count(done:of:)
                    )
                }
            }

            // The conversion of audio the library already has, a book at
            // a time, redrawn alone as each track is converted (B06, B88)
            ProgressObserver(progress: libraryViewModel.oggConversion) { conversion in
                if conversion.isConverting {
                    Self.conversionProgressOverlay(for: conversion, in: libraryViewModel)
                }
            }
        }
        return ViewThatFits(in: .vertical) {
            stack
            ScrollView { stack.padding(12) }
                .frame(maxWidth: 520)
        }
    }

    /// The overlay a Library window shows while imports run, as it is at
    /// `now`: their progress, the time on the book under way and the time
    /// left (FR10), and a Cancel button, which Escape presses too, that
    /// stops the import under way and those queued
    /// (`LibraryViewModel.cancelImports()`, TODO I05). The window's body
    /// shows exactly this overlay, made here so tests can press the very
    /// button the window shows.
    static func importProgressOverlay(for libraryViewModel: LibraryViewModel, at now: Date = Date()) -> ProgressOverlay {
        let state = libraryViewModel.importProgress.state
        return ProgressOverlay(
            title: ImportProgressWording.title,
            current: state.current,
            total: state.total,
            message: state.message,
            count: ImportProgressWording.count(done:of:),
            details: state.details(at: now),
            spokenSummary: state.spokenStatus(at: now),
            onCancel: libraryViewModel.cancelImports
        )
    }

    /// The overlay a Library window shows while a book's audio is converted:
    /// how much of it is done, and Cancel, which Escape presses outside an import (FR118).
    /// Made here for the tests, as the import's is.
    static func conversionProgressOverlay(
        for conversion: OggConversionProgress,
        in libraryViewModel: LibraryViewModel
    ) -> ProgressOverlay {
        ProgressOverlay(
            title: OggConversionProgress.title,
            current: conversion.percent,
            total: 100,
            message: conversion.message,
            count: { percent, _ in OggConversionProgress.percentConverted(percent) },
            onCancel: conversion.cancelAction(perform: libraryViewModel.cancelConversionUnderWay),
            cancelLabel: OggConversionWording.cancelButtonLabel,
            cancelHint: OggConversionWording.cancelHint,
            cancelShortcut: libraryViewModel.isImporting ? nil : .cancelAction
        )
    }
}

/// Shows `content`, drawn from `progress`, and redraws only that content as
/// `progress` publishes (TODO PERF12): the Library window or the Storage
/// settings tab around it, which observe the library model, are not redrawn
/// for each report of the work `progress` follows, and the library model is
/// never republished for it. The text extraction's overlay and Storage rows
/// and the import overlay (FR10) each observe their progress this way.
struct ProgressObserver<Progress: ObservableObject, Content: View>: View {
    /// The progress shown, observed here alone.
    @ObservedObject var progress: Progress
    /// What to show for the progress as it is now.
    @ViewBuilder let content: (Progress) -> Content

    var body: some View {
        content(progress)
    }
}
