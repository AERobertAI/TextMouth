import Combine
import SwiftUI
import TextMouthBase
import UniformTypeIdentifiers

/// Where VoiceOver's focus is sent on a Library screen: a row, or one of the
/// screen's own controls.
enum PhoneLibraryFocus: Hashable, Sendable {
    /// A book's or a folder's row.
    case row(PhoneRowID)
    /// Recovery Options, still present after Continue Reading.
    case recoveryOptions
    /// The Continue row.
    case continueRow
    /// The Library view row.
    case libraryView
    /// The Reading List Options row, at the Reading List (FR88).
    case readingListOptions
    /// The final row, while any removed books remain.
    case recentlyDeleted
    /// Settings, Folder Settings or Feed Settings in the bottom bar.
    case settings
    /// New Folder, in the bottom bar.
    case newFolder
    /// Sort, in the bottom bar.
    case sort
    /// Add to Library, the last button of the bottom bar.
    case addToLibrary
    /// The Move button of Edit Mode, which the folder sheet returns to.
    case moveSelection
    /// The Edit Mode menu returns here when Export closes.
    case bookActions
    /// The title of the export card at the top of the list.
    case exportCard
    /// The Stop button of the export card, which goes when its export ends.
    case exportCardStop
    /// The title of the transcription card at the top of the list (DR27).
    case transcriptionCard
    /// The Cancel button of the transcription card, which goes when its transcription ends.
    case transcriptionCardStop

    /// Only UIKit's bar buttons need a direct request at dismissal. The other openers are list rows.
    var isBarButton: Bool {
        switch self {
        case .settings, .newFolder, .sort, .addToLibrary, .moveSelection, .bookActions: return true
        default: return false
        }
    }

    /// Where VoiceOver returns as a sheet opened from here closes, or nil to leave it to iOS. Add to Library's own sheet
    /// returns to it through the copier (FR109); any other came from a keyboard shortcut pressed while VoiceOver stood there.
    var sheetReturn: PhoneLibraryFocus? { self == .addToLibrary ? nil : self }

    /// The accessibility identifier of the bottom bar's button for this case, by which UIKit's view of it is found
    /// when VoiceOver returns to it (`VoiceOverLanding.Target.barButton`).
    var barIdentifier: String {
        "library-bar-\(self)" // l10n: no (an identifier no person reads)
    }
}

/// One iPhone Library screen (the iPhone interface spec, "The Library"): the
/// top of the Folders view, a folder, or any other view, one view over a
/// `LibraryLocation`.
///
/// VoiceOver's order: the title, Search Library (the text of every book,
/// DR01), the search field (titles and authors), the Continue row, Library
/// view (not in a folder), the folders under "Folders", the books under the
/// Mac's "Books (743)" and, in a long Title or Author sort, under letters,
/// the summary, then the bottom bar: Settings (a folder's or feed's inside one), New Folder
/// (Folders only), Sort, and Add to Library.
///
/// The view is thin: every word, every row, and what each command offers come
/// from plain types (`PhoneLibraryRows`, `PhoneRowWording`, `PhoneLibraryOffer`,
/// `PhoneLibraryChoices`), which the Mac's test host tests. It observes those
/// rows, never the library, so nothing is redrawn as a book plays.
///
/// At the Reading List alone, Reading List Options comes directly after
/// Library view in VoiceOver's order (FR88).
///
/// Nothing here has run on iOS. Unverified until a first run, and on the
/// hand-check list: that VoiceOver's order runs through the list to the
/// bottom bar; that a heading-only section shows its heading; that
/// `onAppear` runs again on Back; that focus can be sent to a bottom bar's
/// button; and how quickly 700 rows flick by.
struct PhoneLibraryView: View {
    /// The app's model: the library, the settings, the session, the path.
    private let model: PhoneAppModel
    @ObservedObject private var folderHistory: PhoneFolderHistory
    /// Whether this is a folder's screen, which has Back, no Library view, and
    /// its own settings in place of the app's.
    private let isFolderScreen: Bool

    /// The folder the screen was pushed for, "" at the root: what the
    /// navigation path names it by. `rows.location` follows a folder that is
    /// renamed while its screen is open (FU71); the path does not.
    private let routeFolder: String

    /// The list, as values that change only when the list does.
    @StateObject var rows: PhoneLibraryRows
    /// What the search field holds.
    @State private var searchText = ""
    @State private var typing = PhoneTitleNavigation()
    @State private var pendingFocus: UUID?
    /// The sheet shown, if any.
    @State private var sheet: PhoneLibrarySheet?
    /// The control a sheet returns focus to when it closes.
    @State private var sheetOpener: PhoneLibraryFocus?
    /// The rows as they were when the sheet opened.
    @State private var rowsWhenSheetOpened: [PhoneRowID] = []
    /// What VoiceOver says once the sheet has closed.
    @State private var afterSheet: (@MainActor () -> Void)?
    /// New Folder and Sort confirm only while this screen is here.
    @State private var confirmations = SheetConfirmations()
    /// Whether the export card appeared as the sheet now closing closed (`PhoneExportCardFocus`): its dismissal then focuses
    /// the card.
    @State private var exportCardAppeared = false
    /// The Library's alert, if one shows: the removal question about a book, or why Remove Download left a book's
    /// download (FR46). One state and one alert modifier for both (`PhoneLibraryAlert`).
    @State private var alert: PhoneLibraryAlert?
    /// The reach of a single row's Remove when asked, shared by the message and the button (B313).
    @State private var rowSyncWhenAsked = false
    /// The row left for a book's, a folder's, or a feed's screen, which focus
    /// returns to, with the rows around it then, for the one that takes its
    /// place if it has gone.
    @State private var rowLeft: PhoneFeedFocusRequest?
    /// The row of the episode whose reader was just left and whose download goes now (B206), for VoiceOver to stay with the
    /// episode as its row changes (`feedRowsChanged(to:)`).
    @State private var rowOfDownloadGoing: PhoneFeedFocusRequest?
    /// Whether the screen has appeared before, so a folder says its words once.
    @State private var hasAppeared = false
    /// The row a feed command was run from, until the row it takes away has gone and focus has moved to its place (FR53).
    @State private var feedFocus: PhoneFeedFocusRequest?
    /// The count said once typing stops, waiting for a second of quiet.
    @State private var searchCountTask: Task<Void, Never>?
    /// Whether "No books match." was said for the current run of no results.
    @State private var saidNoMatches = false
    /// What was read of the book whose Book Settings is shown.
    @State private var bookInfo: LibraryBookInfo = .simple
    /// The Book Settings being read, so a later request replaces one still reading.
    @State private var bookInfoRequest: UUID?
    /// The list's scroller, kept for focus requests from outside its builder.
    @State private var scroller: ScrollViewProxy?
    /// The search field's keyboard focus, put down when a book opens.
    @FocusState var searchFieldFocused: Bool
    /// VoiceOver's focus on this screen, set only on arrival and return.
    @AccessibilityFocusState var focus: PhoneLibraryFocus?
    /// Pops this screen when it is a folder's, for the escape gesture.
    @Environment(\.dismiss) private var dismiss

    /// A Library screen at `location`.
    init(model: PhoneAppModel, location: LibraryLocation) {
        self.model = model
        folderHistory = model.folderHistory
        isFolderScreen = location.view.kind == .folders && !location.folderPath.isEmpty
        routeFolder = location.folderPath
        let session = model.session
        let settings = model.settings
        // The Continue row hears the book behind the one on screen, else the
        // one reader (`continueSnapshot`), which and whether it plays alone.
        let listening = Publishers.CombineLatest(session.$listeningSnapshot, session.$snapshot)
            .map { behind, onScreen in
                let shown = behind ?? onScreen
                return PhoneLibraryListening(bookID: shown?.bookID, isPlaying: shown?.isPlaying ?? false)
            }
            .eraseToAnyPublisher()
        _rows = StateObject(wrappedValue: PhoneLibraryRows(
            library: model.library,
            location: location,
            wordsPerMinute: { settings.wordsPerMinute },
            defaultAudioSpeed: { settings.defaultAudioSpeed },
            removalPreferences: { RemovalPreferencesModel.shared.preferences },
            bookInReach: { session.bookInReach },
            listening: listening
        ))
    }

    /// The library the rows come from, called but never observed here.
    var library: LibraryViewModel { model.library }

    var body: some View {
        let bar = rows.editBar
        let syncWhenAsked = rowSyncWhenAsked
        let typedRow = typing.reached
        // Format the count once, even with thousands of book rows.
        let selectionCount = bar?.count
        ScrollViewReader { proxy in
            List {
                if !isFolderScreen {
                    PhoneIndexNotices(library: library, focus: $focus)
                }
                // The import's progress, Slice 3's, at the top of the list
                // after the title (the spec's "Progress"): it shows nothing
                // while nothing imports, and observes only the import.
                PhoneImportProgressCard()
                // An export that goes on with its sheet closed (FR31, phase 2): the sheet's title, how far it has
                // come, and Stop; then what it did, and Close. It shows nothing while no export has its card.
                PhoneExportProgressCard(focus: $focus)
                // A transcription that goes on with its sheet closed (DR27): its title, how far it has come, and Cancel;
                // then how it ended, and Close. It shows nothing while no transcription has its card.
                PhoneTranscriptionProgressCard(focus: $focus)
                // A book's audio being converted to a format TextMouth plays (B146): its title, and how far it has come.
                PhoneConversionProgressCard(progress: library.oggConversion)
                // A launch update or a redo continuing after Settings closed.
                PhoneTextExtractionProgress(extraction: library.textExtraction)
                // The feed downloads under way, as the Mac's section shows them (FR53): its title, Cancel, how many are done and
                // how far the one under way has come, in one element for VoiceOver. It shows nothing while none runs, and
                // observes only the downloads' progress, so a download redraws it and nothing else of the list.
                FeedDownloadProgressObserver(library: library, progress: library.feedDownloadProgress)
                // The Mac's Storage problems notice, as it is, at the top of
                // the list while a write keeps failing: it observes only the
                // failure center, and shows nothing until then. Each of its
                // buttons keeps its own touch area in a row.
                PersistenceFailureBanner(center: library.failureCenter)
                    .buttonStyle(.borderless)
                if !rows.isSearching {
                    if let continueRow = rows.continueRow {
                        PhoneContinueRowView(
                            value: continueRow,
                            open: { openContinueBook(continueRow.bookID) },
                            playPause: { _ = model.session.togglePlayPauseFromAnywhere() }
                        )
                        .equatable()
                        .accessibilityFocused($focus, equals: .continueRow)
                        .id(PhoneLibraryFocus.continueRow)
                    }
                    if !isFolderScreen && !showsEmptyLibrary {
                        libraryViewRow
                    }
                    // The Reading List's own options, where the Mac shows
                    // them: above the list, after the choice of view (FR88).
                    if PhoneReadingListOptions.areOffered(at: rows.location) {
                        readingListOptionsRow
                    }
                }
                if let selectionCount {
                    // A wrapping count for sight. Both fixed bars say it too.
                    Text(selectionCount)
                        .accessibilityAddTraits(.isHeader)
                }
                PhoneLibraryRowSections(sections: rows.sections, highlighted: typedRow) { row in
                    rowView(row, selectionCount: selectionCount)
                        .accessibilityFocused($focus, equals: .row(row.id))
                        .accessibilityAddTraits(bar == nil && typedRow == row.id ? .isSelected : [])
                }
                if !rows.isSearching, let summary = rows.summary {
                    // One static element, built with the rows.
                    // A text style (it scales with Dynamic Type), given the
                    // row's whole width and as many lines as it needs, in
                    // the primary label color for contrast. No fixed size
                    // or line limit: the audit still found the footnote
                    // style with a vertical fixed size "partially
                    // unsupported", so it's the subheadline style, free to
                    // grow.
                    // With a Sync Now action for VoiceOver once sync is on (FR43).
                    PhoneLibrarySummaryText(summary: summary, library: library)
                }
                if !isFolderScreen, !rows.isSearching, bar == nil, let bin = library.recentlyDeleted {
                    PhoneRecentlyDeletedButton(library: library, bin: bin, alwaysShown: false) {
                        open(.recentlyDeleted, from: .recentlyDeleted)
                    }
                    .accessibilityFocused($focus, equals: .recentlyDeleted)
                    .id(PhoneLibraryFocus.recentlyDeleted)
                }
            }
            .modifier(LibraryRotors.phone(rows, target: PhoneLibraryFocus.row) { proxy.scrollTo($0) })
            .onAppear {
                scroller = proxy
                arrive()
            }
        }
        .onDrop( // lint-ok: Paste Web Address is also a menu, rotor and keyboard action.
            of: rows.editSelection == nil ? [.url] : [], delegate: WebAddressDrop(take: addressOffer)
        )
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text(PhoneLibraryVocabulary.searchPrompt)
        )
        // As in the other search fields, a name is looked for as it is written: the keyboard's correction made another of an
        // author it doesn't know.
        .autocorrectionDisabled()
        .searchFocused($searchFieldFocused)
        // While Settings covers the list, leave its announcements alone.
        // On return, arrive() reads the latest definition and sort together.
        .onReceive(LibraryViewDefinitionStore.shared.$list.dropFirst()) { list in
            guard model.path.isEmpty, !isFolderScreen else { return }
            followViews(in: list, opening: false)
        }
        // Published delivers the new path before model.path changes.
        .onReceive(model.$path.removeDuplicates().dropFirst()) { path in
            // Save the visible folder or view for Search in, including when
            // the reader opens next and the listener searches from there.
            if (path.last == .reader || path.last == .librarySearch), PhoneRoute.showsLibrary(at: routeFolder, on: model.path) {
                rows.prepareLibrarySearch()
            }
            rows.interruptEditing(from: model.path, to: path)
            if case .selection = alert { alert = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: PlatformApplication.didResignActiveNotification)) { _ in
            endTyping()
            rows.interruptEditing()
            if case .selection = alert { alert = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: PlatformApplication.didBecomeActiveNotification)) { _ in
            // Reconcile imports and sync before showing the surviving checks.
            if rows.editSelection != nil { rows.rebuild() }
        }
        // VoiceOver's escape leaves Edit Mode before clearing search or going Back.
        .accessibilityAction(.escape) { scrubbed() }
        .onDisappear {
            confirmations.close()
            endTyping()
        }
        .onChange(of: rows.buildCount) { _, _ in endTyping() }
        .onChange(of: sheet != nil || alert != nil) { _, covered in if covered { endTyping() } }
        .onChange(of: typingFocus) { old, new in
            if typing.shouldEnd(from: old, to: new, scrolling: pendingFocus != nil) { endTyping() }
        }
        .onChange(of: searchText) { _, text in
            searched(text)
        }
        // A feed command that took its row away (Delete Download, Delete Episode…) leaves focus on the row now in its place.
        .onChange(of: rows.rowIDs) { _, now in
            feedRowsChanged(to: now)
        }
        // A feed's item opens its book by itself, at once or when it has downloaded: Back returns focus to its row.
        .onReceive(model.session.showReaderRequests) { bookID in
            readerOpened(onBook: bookID)
        }
        // Move to Library…'s sheet is the root's: once it has closed, focus follows the row it moved, which changed under it.
        .onReceive(PhoneFeedsHub.shared.moveToLibrarySheetClosings) { moved in
            moveToLibrarySheetClosed(moved: moved)
        }
        // Feed Settings' sheet is the root's too. Only the screen that opened it remembers an opener, so the other Library
        // screens under it do nothing.
        .onReceive(PhoneFeedsHub.shared.feedInfoClosings) { sheetClosed() }
        .navigationTitle(PhoneRowWording.screenTitle(for: rows.location))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Search Library, in the navigation bar beside the title, on
            // every Library screen (DR01): the first control after the title,
            // just before the field that searches titles, so the two
            // searches are found together. Not in the bottom bar, whose four
            // buttons are all that fit at the largest text sizes (B41).
            ToolbarItem(placement: .topBarTrailing) {
                searchLibraryButton
            }
            ToolbarItem(placement: .topBarTrailing) {
                editButton(bar)
            }
            ToolbarItem(placement: .topBarTrailing) {
                forwardButton
            }
            ToolbarItemGroup(placement: .bottomBar) {
                if let bar { editButtons(bar) } else { bottomBar }
            }
        }
        // Around the toolbar, whose menu names its commands' keys too (FR22).
        .phoneShortcuts(libraryShortcuts)
        // The export card appearing, ending, and being closed moves VoiceOver's focus.
        .onReceive(PhoneExportSession.shared.cardEvents) { exportCardChanged($0) }
        // The transcription card's Cancel going, and the card being closed, move VoiceOver's focus by the same rule.
        .onReceive(PhoneTranscriptionHub.shared.cardEvents) { event in
            cardChanged(event, card: .transcriptionCard, focusWasOnStop: focus == .transcriptionCardStop)
        }
        // A transcription sheet or question closing returns VoiceOver's focus to the row of its book, where this screen
        // lists it.
        .onReceive(PhoneTranscriptionHub.shared.closedBooks) { closing in
            guard closing.origin == .library, rows.rowIDs.contains(.book(closing.bookID)) else { return }
            requestFocus(.row(.book(closing.bookID)))
        }
        // The audio editor closing returns VoiceOver's focus to the row of the book it edited, showing its folder if need be.
        .onReceive(PhoneAudioEditorHub.shared.closedBooks) { bookID in
            returnFromAudioEditor(to: bookID)
        }
        // The editor that a row's Edit Text… or Edit Manifest… opened returns focus to that row as it closes (FR84).
        .onReceive(PhoneFileEditorHub.shared.closed) { closing in
            guard let bookID = closing.libraryRowBookID, rows.rowIDs.contains(.book(bookID)) else { return }
            requestFocus(.row(.book(bookID)))
        }
        .onReceive(model.indexRecoveryClosed) {
            guard !isFolderScreen else { return }
            if library.indexRecovery != nil {
                requestFocus(.recoveryOptions)
            } else if let first = rows.rowIDs.first {
                requestFocus(.row(first))
            } else {
                returnToBar(.settings)
            }
        }
        .sheet(item: $sheet, onDismiss: { sheetClosed() }) { shown in
            sheetView(shown)
        }
        // The removal question, or why Remove Download kept a book's download (FR46), as the Mac shows it: one alert
        // modifier for both, since this screen stays under every screen pushed over it, the reader and its sheets.
        .phoneAlert(
            alert?.title ?? "",
            isPresented: Binding(
                get: { alert != nil },
                set: { if !$0 { alert = nil } }
            ),
            presenting: alert
        ) { shown in
            switch shown {
            case .removal(let book, let sharing):
                Button(PhoneRowWording.removalButton(for: book), role: .destructive) {
                    remove(book, sharing: sharing, syncWhenAsked: syncWhenAsked)
                }
                Button(CommonWording.cancel, role: .cancel) {}
            case .selection(let request):
                Button(request.buttonTitle, role: .destructive) {
                    removeSelection(request)
                }
                Button(CommonWording.cancel, role: .cancel) { rows.pendingRemovalID = nil }
            case .removeDownloadRefused:
                Button(CommonWording.close, role: .cancel) {}
            }
        } message: { shown in
            Text(shown.message(syncIsOn: syncWhenAsked, in: library))
        }
    }

    // MARK: - Rows

    /// Whether the list is the empty library's one sentence, with the rest
    /// of the list absent.
    private var showsEmptyLibrary: Bool {
        rows.rowIDs == [.note(.emptyLibrary)]
    }

    /// The Library view row: its label, its value the view's name, opening
    /// the choices.
    private var libraryViewRow: some View {
        Button {
            open(.libraryView(LibraryViewDefinitionStore.shared.list), from: .libraryView)
        } label: {
            // The system's label colors, not the button's tint, which
            // `LabeledContent` would take inside a Button.
            LabeledContent {
                // Full contrast (the audit found the secondary color not
                // enough); the label stays distinct by its semibold weight.
                Text(rows.location.view.name)
                    .phoneSecondaryText()
            } label: {
                Text(PhoneRowWording.libraryViewLabel)
                    .fontWeight(.semibold)
                    .phonePrimaryText()
            }
        }
        .accessibilityLabel(PhoneRowWording.libraryViewLabel)
        .accessibilityValue(rows.location.view.name)
        .accessibilityHint(PhoneRowWording.libraryViewHint)
        .accessibilityFocused($focus, equals: .libraryView)
        .id(PhoneLibraryFocus.libraryView)
    }

    /// The Reading List Options row (FR88): its label, its value what a
    /// book opened from the list does when it ends, opening the sheet of the
    /// list's three choices. One element, drawn as the Library view row is.
    private var readingListOptionsRow: some View {
        let value = PhoneReadingListOptions.value(for: library.readingList)
        return Button {
            open(.readingListOptions, from: .readingListOptions)
        } label: {
            // The system's label colors, not the button's tint, as the
            // Library view row has them.
            LabeledContent {
                Text(value)
                    .phoneSecondaryText()
            } label: {
                Text(PhoneReadingListOptions.title)
                    .fontWeight(.semibold)
                    .phonePrimaryText()
            }
        }
        .accessibilityLabel(PhoneReadingListOptions.title)
        .accessibilityValue(value)
        .accessibilityHint(PhoneReadingListOptions.hint)
        .accessibilityFocused($focus, equals: .readingListOptions)
        .id(PhoneLibraryFocus.readingListOptions)
    }

    /// The view of `row`, by its kind.
    @ViewBuilder
    private func rowView(_ row: PhoneRowValue, selectionCount: String?) -> some View {
        switch row.id {
        case .book(let bookID):
            PhoneBookRow(
                value: row, selected: rows.editSelection?.contains(bookID), selectionCount: selectionCount,
                open: { if !rows.toggleCheck(bookID) { openBook(bookID) } },
                perform: performing(on: row) { perform($0, onBook: bookID, titled: row) }
            )
            .equatable()
        case .folder(let folderID):
            PhoneFolderRow(
                value: row, editing: rows.editSelection != nil, open: { openFolder(folderID) }, perform: performing(on: row) { perform($0, onFolder: folderID, titled: row) }
            )
                .equatable()
        case .note:
            PhoneNoteRow(value: row)
        case .feed(let feedID):
            PhoneFeedRow(value: row, editing: rows.editSelection != nil, open: { openFeed(feedID) }, perform: performing(on: row) { perform($0, onFeed: feedID) })
                .equatable()
        case .feedItem(let feedID, let itemID):
            PhoneFeedItemRow(
                value: row, editing: rows.editSelection != nil,
                // The item's default action opens it, downloading it first when it is not here (FR53).
                open: { perform(.feedItem(.open), onItem: itemID, of: feedID, from: row.id) },
                perform: performing(on: row) { perform($0, onItem: itemID, of: feedID, from: row.id) }
            )
            .equatable()
        }
    }

    /// What runs a command of `row`: Speak Info and Speak Full Info, which
    /// every row offers after its own commands (FR86), say the row's
    /// information as the library holds it now, in the Mac's words
    /// (`PhoneSpeakInfo`), and move nothing; any other command is the row's
    /// own, and goes to `own`.
    private func performing(
        on row: PhoneRowValue,
        _ own: @escaping (PhoneLibraryOffer.Action) -> Void
    ) -> (PhoneLibraryOffer.Action) -> Void {
        { action in
            // A menu or rotor action can outlive the mode that offered it.
            guard rows.editSelection == nil || action.availableWhileEditing else { return }
            // The Reading List's own speed counts for the time left there.
            let fromList = rows.location.keepsItsOwnOrder
            switch action {
            case .spokenInfo(let detail):
                PhoneSpeakInfo.shared.press(detail, onRow: row, in: library, settings: model.settings, fromReadingList: fromList)
            case .spokenInfoFromMenu(let detail):
                PhoneSpeakInfo.shared.press(
                    detail, onRow: row, in: library, settings: model.settings, fromReadingList: fromList, afterMenu: true
                )
            default:
                own(action)
            }
        }
    }

    // MARK: - Search Library

    /// The button that opens Search Library's screen, a `Label` shown as its
    /// icon, as the bottom bar's buttons are (B41): VoiceOver, braille, and
    /// the Large Content Viewer read its title, the Mac's "Search Library".
    /// The keyboard is put down first, keeping what the field holds.
    private var searchLibraryButton: some View {
        Button {
            searchFieldFocused = false
            model.path.append(.librarySearch)
        } label: {
            Label(PhoneLibrarySearchVocabulary.title, systemImage: "text.magnifyingglass")
        }
        .accessibilityLabel(PhoneLibrarySearchVocabulary.title)
        .accessibilityHint(PhoneLibrarySearchVocabulary.buttonHint)
    }

    /// Always reserve the same icon width. A missing destination costs
    /// neither a VoiceOver stop nor a shift of the title or other buttons.
    private var forwardButton: some View {
        let step = folderHistory.index
        let target = folderHistory.forwardID
        let offered = target != nil
        return Button {
            guard PhoneRoute.showsLibrary(at: routeFolder, on: model.path),
                  let route = folderHistory.takeForward(target, from: step) else { return }
            searchFieldFocused = false
            // The stack change acknowledges goForward, keeping deeper visits.
            model.path.append(route)
        } label: {
            Label(ShortcutAction.goForward.title, systemImage: "arrow.forward")
        }
        .disabled(!offered)
        .opacity(offered ? 1 : 0)
        .accessibilityHidden(!offered)
    }

    // MARK: - The Bottom Bar

    /// Settings, New Folder, Sort, and Add to Library, each where the spec
    /// puts it: the last elements of the screen, Add to Library the very last,
    /// where VoiceOver's four-finger tap near the bottom lands.
    ///
    /// **Every button is a `Label`, shown as its icon** (B41). The bar draws a
    /// `Label` as UIKit's own bar button (`_UIButtonBarButton`, which shows it
    /// in the Large Content Viewer); a button of plain words it draws as
    /// SwiftUI text in a custom view on the glass. The UI snapshot kept with
    /// train 1130-2113 (iOS 27.2) showed both kinds side by side: words for
    /// Settings and Add to Library, UIKit's buttons for New Folder and Sort.
    /// Apple's audit failed the words: Settings' contrast below 3 to 1 where
    /// the screen showed black on white, and its Dynamic Type ("User will not
    /// be able to change the font size"), while it never flagged UIKit's
    /// buttons. And words are wide: at larger text sizes iOS 27 moved Add to
    /// Library into the bar's overflow menu ("More"), so it was no longer a
    /// direct action, nor the last element. Four icons fit at every size.
    /// VoiceOver, braille, and the Large Content Viewer read each title.
    @ViewBuilder
    private var bottomBar: some View {
        if !isFolderScreen {
            Button {
                model.path.append(.settings)
            } label: {
                Label(PhoneRowWording.settingsTitle, systemImage: "gearshape")
            }
            // Its label given outright, as the bar's other buttons' are, so
            // VoiceOver and braille say the spec's word whatever the system
            // makes of the icon.
            .accessibilityLabel(PhoneRowWording.settingsTitle)
            .accessibilityHint(PhoneRowWording.settingsHint)
            .accessibilityFocused($focus, equals: .settings)
            .accessibilityIdentifier(PhoneLibraryFocus.settings.barIdentifier)
        } else if let target = rows.settingsTarget() {
            // A folder replaces the app's Settings button, keeping all four
            // icons in reach even at the largest text size.
            Button {
                openSettings(rows.settingsTarget(), from: .settings)
            } label: {
                Label(target.buttonTitle, systemImage: target.systemImage)
            }
            .accessibilityLabel(target.accessibilityLabel)
            .accessibilityHint(target.accessibilityHint(for: rows.feedNoun))
            .accessibilityFocused($focus, equals: .settings)
            .accessibilityIdentifier(PhoneLibraryFocus.settings.barIdentifier)
        }
        if rows.location.view.kind == .folders {
            Button {
                open(.folder(.newFolder(parentPath: rows.location.folderPath)), from: .newFolder)
            } label: {
                Label(PhoneFolderVocabulary.newFolderTitle, systemImage: "folder.badge.plus")
            }
            .accessibilityLabel(PhoneLibraryVocabulary.newFolderLabel)
            .accessibilityFocused($focus, equals: .newFolder)
            .accessibilityIdentifier(PhoneLibraryFocus.newFolder.barIdentifier)
        }
        sortButton
        // A tap still opens Add to Library. Keep Paste off the main path
        // and in the same place for the long press and the Actions rotor.
        Menu {
            Button(AddFromURLWording.pasteAddress, action: pasteWebAddress)
        } label: {
            Label(AddToLibraryWording.buttonTitle, systemImage: "plus")
        } primaryAction: {
            // Only a folder screen has a folder path. The Reading List
            // imports at Library Root and adds the books to the list (FU64).
            PhoneImportCopier.shared.showAddToLibrary(at: rows.location) {
                // A book sent by another app may have opened over the Library.
                guard PhoneRoute.showsLibrary(at: routeFolder, on: model.path) else { return }
                returnToBar(.addToLibrary)
            }
        }
        .accessibilityLabel(AddToLibraryWording.buttonLabel)
        .accessibilityHint(PhoneRowWording.addToLibraryHint)
        .accessibilityFocused($focus, equals: .addToLibrary)
        .accessibilityIdentifier(PhoneLibraryFocus.addToLibrary.barIdentifier)
        .voiceOverActions([VoiceOverAction(AddFromURLWording.pasteAddress, perform: pasteWebAddress)])
    }

    /// Only the list that asked for the address can open its sheet or
    /// announce a refusal. A provider can finish after a move or a question.
    private var addressOffer: @MainActor (URL?) -> Void {
        let destination = rows.addressDestination(in: confirmations)
        return { address in
            guard let location = destination(), libraryInFront,
                  MagicTapWindow.current?.rootIsInFront == true else { return }
            guard let address else {
                PhoneAnnouncer.say(AddFromURLWording.noAddressPasted)
                return
            }
            endTyping()
            PhoneAddFromURLHub.shared.offer(address, in: library, at: location)
        }
    }

    /// Only the listener's Paste asks for the clipboard. A refusal to
    /// share it and a paste of ordinary text both leave the Library alone.
    private func pasteWebAddress() {
        guard rows.editSelection == nil, libraryInFront else { return }
        let offer = addressOffer
        WebAddressDrop.loadAddress(from: PhoneAddFromURLHub.clipboard(), onFailure: { offer(nil) }, then: offer)
    }

    /// Both modes sort the same list and return focus to the same button.
    var sortButton: some View {
        Button {
            open(.sort(.init(at: rows.location, in: library)), from: .sort)
        } label: {
            Label(PhoneLibraryVocabulary.sortTitle, systemImage: "arrow.up.arrow.down")
        }
        .accessibilityLabel(PhoneLibraryChoices.sortLabel(at: rows.location, sort: library.sortState(at: rows.location)))
        .accessibilityHint(PhoneRowWording.sortHint)
        .accessibilityFocused($focus, equals: .sort)
        .accessibilityIdentifier(PhoneLibraryFocus.sort.barIdentifier)
    }

    /// A selection always asks, even with single-row confirmation off.
    func askToRemove(_ books: [Book]) {
        alert = .selection(rows.removalQuestion(
            for: books, syncIsOn: SyncCenter.shared.maySendRemovals(from: library), sharing: library.removalSharing(books)
        ))
    }

    // MARK: - Sheets

    /// The view of `shown`.
    @ViewBuilder
    private func sheetView(_ shown: PhoneLibrarySheet) -> some View {
        switch shown {
        case .libraryView(let offered):
            PhoneChoiceSheet(
                title: PhoneRowWording.libraryViewLabel,
                choices: PhoneLibraryChoices.views(
                    in: library,
                    list: offered,
                    current: rows.location.view.id,
                    center: LibraryFeedFolders.shared.center
                ),
                selected: rows.location.view.id,
                onChoose: { chooseView($0, offeredIn: offered) }
            )
        case .sort(let offer):
            PhoneChoiceSheet(
                title: PhoneLibraryVocabulary.sortTitle,
                choices: PhoneLibraryChoices.sortChoices(
                    at: offer.location, sort: offer.sort, hasSubfolders: offer.hasSubfolders
                ),
                selected: PhoneLibraryChoices.currentSortChoice(at: offer.location, sort: offer.sort),
                onChoose: { chooseSort($0, offered: offer) }
            )
        case .recentlyDeleted:
            if let bin = library.recentlyDeleted { PhoneRecentlyDeleted(library: library, bin: bin) }
        case .readingListOptions:
            // Each choice is saved as it is made; Done closes the sheet.
            PhoneReadingListOptionsSheet(library: library)
        case .setPassword(let request):
            BookPasswordPanel(request: request, library: library, window: nil)
        case .bookInfo(let book):
            BookSettingsSheet(BookSettingsModel(
                book: book, library: library, settings: model.settings, info: bookInfo,
                fromReadingList: rows.location.keepsItsOwnOrder, pauseBook: { [session = model.session] in session.pauseBookForPreview() }
            ))
        case .folder(let request):
            folderSheet(request)
        case .moveSelection(let move):
            PhoneFolderSheet(model: move) { _ in }
                .environment(\.systemFocusOnArrival, true)
        case .exportSelection(let books):
            exportSheet(books, checkSelection: rows.checkedFiles(_:))
                .environment(\.systemFocusOnArrival, true)
        case .export(let book):
            // What keeps the app running while an export does is the life cycle's.
            exportSheet([book])
        case .exportFolder(let selection):
            exportSheet(selection.books, checkSelection: selection.check(in: library))
        }
    }

    /// Folder and Edit Mode exports both recheck the list before writing.
    private func exportSheet(_ books: [Book], checkSelection: BookExportModel.SelectionCheck? = nil) -> some View {
        PhoneExportSheet(
            books: books,
            library: library,
            // The Reading List's screen, as its rows open their books (FR09).
            fromReadingList: rows.location.keepsItsOwnOrder,
            beginHold: { [lifeCycle = model.lifeCycle] name in lifeCycle.beginHold(name) },
            checkSelection: checkSelection
        )
    }

    /// Slice 2b's folder sheet for `request`, one initializer for each. Each
    /// holds its own navigation stack and title, closes itself, and says its
    /// own words; focus returns in `sheetClosed()`, to the row in the place
    /// of one that left.
    @ViewBuilder
    private func folderSheet(_ request: PhoneLibraryFolderSheet) -> some View {
        switch request {
        case .newFolder(let parentPath):
            PhoneFolderSheet(library: library, newFolderIn: parentPath, confirmingIn: confirmations) { _ in }
        case .settings(let folderID):
            PhoneFolderSettingsSheet(model: FolderSettingsModel(
                folderID: folderID, library: library, feedFolders: .following(library.feeds),
                wordsPerMinute: model.settings.wordsPerMinute, defaultAudioSpeed: model.settings.defaultAudioSpeed,
                defaults: TextMouthRuntime.current.preferences
            ))
        case .rename(let folder):
            PhoneFolderSheet(library: library, renaming: folder) { _ in }
        case .move(let folder):
            PhoneFolderSheet(library: library, moving: folder) { _ in }
        case .delete(let folder):
            PhoneFolderSheet(library: library, deleting: folder) { _ in }
        case .moveBook(let book):
            PhoneFolderSheet(library: library, movingBooks: [book]) { _ in }
        }
    }

    /// Shows `shown`, and remembers `opener` for focus to return to, with the
    /// rows as they were, for a row a sheet moves or deletes.
    func open(_ shown: PhoneLibrarySheet, from opener: PhoneLibraryFocus?) {
        rememberOpener(opener)
        sheet = shown
    }

    /// Opens Feed Settings for the feed `feedID`, which the root shows, and
    /// remembers `opener` for focus to return to once it has closed
    /// (`PhoneFeedsHub.feedInfoClosings`). A feed gone meanwhile opens no
    /// sheet, so there is nothing to remember.
    private func openFeedInfo(_ feedID: UUID, from opener: PhoneLibraryFocus?) {
        PhoneFeedsHub.shared.perform(.feedInfo, feedID: feedID, in: library)
        if PhoneFeedsHub.shared.isShowingFeedInfo {
            rememberOpener(opener)
        }
    }

    /// Remembers `opener`, and the rows as they are, for `sheetClosed()`.
    private func rememberOpener(_ opener: PhoneLibraryFocus?) {
        sheetOpener = opener?.sheetReturn
        rowsWhenSheetOpened = rows.rowIDs
    }

    /// Once a sheet has closed: focus back on what opened it, or, for a row
    /// the sheet took out of the list, on the row now in its place, a turn
    /// later, once the list has heard of the change; then what the sheet's
    /// choice says, after VoiceOver has settled (the Mac's `afterSheetDelay`).
    private func sheetClosed() {
        // An export sheet that closed on a card gives focus to the card, and nothing else asks: one owner, one arrival.
        let landing = PhoneExportCardFocus.afterSheetClosed(cardAppeared: exportCardAppeared)
        exportCardAppeared = false
        // Edit Mode always returns to Book Actions, even for one book
        // whose spoken export carries on after Close.
        if landing == .card && sheetOpener != .bookActions {
            DispatchQueue.main.async { requestFocus(.exportCard) }
        } else if let opener = sheetOpener, opener.isBarButton {
            returnToBar(opener)
        } else if let opener = sheetOpener {
            let before = rowsWhenSheetOpened
            DispatchQueue.main.async {
                if opener == .recentlyDeleted, let bin = library.recentlyDeleted,
                   bin.entries.isEmpty, bin.drafts(in: library).isEmpty { return }
                guard case .row(let row) = opener else {
                    requestFocus(opener)
                    return
                }
                let now = rows.rowIDs
                if let target = PhoneListFocus.row(row, in: now, fallback: nil)
                    ?? PhoneListFocus.fallback(forGone: row, oldRows: before, newRows: now, otherwise: nil) {
                    requestFocus(.row(target))
                }
            }
        }
        sheetOpener = nil
        if let afterSheet { VoiceOverAnnouncer.afterSheetCloses(afterSheet) }
        afterSheet = nil
    }

    /// Only Sort confirms a choice. A refusal or a report about books
    /// left behind still matters after the list changes or disappears.
    func sayAfterSheet(_ words: String, isCurrent: @escaping @MainActor () -> Bool = { true }) {
        afterSheet = { PhoneAnnouncer.sayResult(words, isCurrent: isCurrent) }
    }

    /// Shows the view `id` in place, at its top. Nothing is said: focus
    /// returns to Library view, which reads the new value.
    private func chooseView(_ id: LibraryViewID, offeredIn list: LibraryViewDefinitionList) {
        guard let view = PhoneLibraryChoices.resolve(
            id, offeredIn: list, now: LibraryViewDefinitionStore.shared.list, current: rows.location.view.id, library: library
        ) else {
            sayAfterSheet(PhoneLibraryEditWording.changed)
            return
        }
        rows.show(LibraryLocation(view: view, folderPath: ""))
    }

    /// Makes the sort choice through the Mac's one path, lists the books in
    /// the new order, and says the Mac's words once the sheet has closed.
    private func chooseSort(_ choice: PhoneLibraryChoices.SortChoice, offered: PhoneLibraryChoices.SortOffer) {
        guard offered.permits(choice, at: rows.location, in: library) else {
            sayAfterSheet(PhoneLibraryEditWording.changed)
            return
        }
        let words = PhoneLibraryChoices.choose(choice, at: rows.location, in: library)
        sayAfterSheet(words, isCurrent: rows.sortIsCurrent(in: confirmations))
        rows.show(rows.location)
    }

    // MARK: - Opening

    /// Opens the book `bookID` in the session, without stopping the one that
    /// plays, and pushes the reader's screen. Back returns focus to its row.
    /// At the Reading List the book is read from the list, as on the Mac
    /// (`PhoneSession.open(_:shownAt:readingListRequests:)`, FR88).
    private func openBook(_ bookID: UUID) {
        guard let book = library.bookByID(bookID) else { return }
        leave(rowToReturnTo(fromBook: bookID))
        guard model.session.open(book, shownAt: rows.location) != nil else { return }
        model.showReader()
    }

    /// Opens the book the Continue row names and pushes the reader's screen;
    /// a book playing goes on playing.
    private func openContinueBook(_ bookID: UUID) {
        guard let book = library.bookByID(bookID) else { return }
        rowLeft = nil
        searchFieldFocused = false
        guard model.session.open(book) != nil else { return }
        model.showReader()
    }

    /// Pushes the folder `folderID`, by its path now. Back returns focus to
    /// its row.
    private func openFolder(_ folderID: UUID) {
        guard let folder = libraryFolder(folderID) else { return }
        leave(PhoneFeedFocusRequest(row: .folder(folderID), successor: nil, oldRows: rows.rowIDs))
        model.path.append(.folder(path: folder.fullPath))
    }

    /// The library's folder `folderID`, or nil once it has gone.
    private func libraryFolder(_ folderID: UUID) -> BookFolder? {
        library.library.folders.first { $0.id == folderID }
    }

    /// Remembers the row focus returns to, and puts the keyboard down, keeping
    /// the search.
    private func leave(_ row: PhoneFeedFocusRequest?) {
        rowLeft = row
        rowOfDownloadGoing = nil
        searchFieldFocused = false
    }

    /// The row focus returns to from the reader of the book `bookID`: the
    /// book's own, or its feed item's, whichever this screen lists by then;
    /// nil when it lists neither now.
    private func rowToReturnTo(fromBook bookID: UUID) -> PhoneFeedFocusRequest? {
        let linked = library.feeds.store.item(linkedTo: bookID)
        return .returning(
            toBook: bookID,
            itemRow: linked.map { .feedItem(feedID: $0.feed.id, itemID: $0.item.id) },
            among: rows.rowIDs
        )
    }

    /// The reader opened on the book `bookID` without a book's row being
    /// pressed, as a feed's item opens it (`PhoneSession.showReaderRequests`):
    /// the screen it covers remembers the book's row, when it lists one. The
    /// Library's other screens, under that one, keep the rows they were left by.
    private func readerOpened(onBook bookID: UUID) {
        let covered = PhoneRoute.leavingReader(model.path).last
        guard covered == (isFolderScreen ? .folder(path: routeFolder) : nil),
              let row = rowToReturnTo(fromBook: bookID) else { return }
        leave(row)
    }

    /// A fallback after deletion is worth repeating only while the
    /// replacement view is still on screen.
    private func followViews(in list: LibraryViewDefinitionList, opening: Bool) {
        guard let words = rows.followViews(in: list, opening: opening) else { return }
        let shown = rows.location
        PhoneAnnouncer.sayResult(words) { [weak rows, weak model] in
            model?.path.isEmpty == true && rows?.location == shown
        }
    }

    /// On arrival and on every return: the rows built afresh; a folder says
    /// its words once; a return sends focus to the row left, or to the row
    /// now in its place, or the Continue row.
    private func arrive() {
        followViews(in: LibraryViewDefinitionStore.shared.list, opening: !hasAppeared)
        let wanted = takePendingRow()

        guard hasAppeared else {
            hasAppeared = true
            if isFolderScreen {
                // Focus is left where VoiceOver puts it, the title or Back.
                let words = PhoneRowWording.folderArrival(
                    at: rows.location.folderPath,
                    in: library.library,
                    feedFolders: LibraryFeedFolders.shared
                )
                PhoneAnnouncer.sayResult(
                    words, after: PhoneListFocus.settleDelay + PhoneAnnouncer.delay,
                    isCurrent: folderHistory.arrivalIsCurrent(at: routeFolder)
                )
            }
            if let wanted { focusAfterLayout(wanted) }
            return
        }
        if let wanted {
            rowLeft = nil
            focusAfterLayout(wanted)
            return
        }
        if !isFolderScreen, let number = model.pendingViewNumber {
            model.pendingViewNumber = nil
            rowLeft = nil
            showNumberedView(number)
            return
        }
        guard let left = rowLeft else { return }
        rowLeft = nil
        if let target = left.rowOnReturn(in: rows.rowIDs) {
            // The download of an episode heard to its end can go as its reader closes, which gives the episode another row
            // (B206): the row is looked up again as VoiceOver lands, and followed if it changes only after that. The row
            // to follow is the one listed now, which is not the one left when the episode was downloaded to be opened.
            if case .book(let bookID) = target, library.feeds.downloadIsDue(ofBook: bookID) {
                rowOfDownloadGoing = rowToReturnTo(fromBook: bookID)
            }
            scroller?.scrollTo(PhoneLibraryFocus.row(target))
            PhoneListFocus.focus(choosing: { [rows] in left.rowOnReturn(in: rows.rowIDs).map(PhoneLibraryFocus.row) }, state: $focus)
        } else if rows.continueRow != nil {
            requestFocus(.continueRow)
        }
    }

    /// The row this screen was shown to put VoiceOver on (`PhoneAppModel.pendingRowFocus`), taken once, when this screen
    /// is the one showing and lists it.
    private func takePendingRow() -> PhoneRowID? {
        guard let wanted = model.pendingRowFocus,
              PhoneRoute.showsLibrary(at: routeFolder, on: model.path) else { return nil }
        model.pendingRowFocus = nil
        return revealEditedRow(wanted) ? wanted : nil
    }

    /// An unfiled book belongs at the top of Folders. A different view, such as the Reading List, has the same empty
    /// path but may have no row for that book. Keep the current view whenever it already lists the book.
    private func revealEditedRow(_ wanted: PhoneRowID) -> Bool {
        if rows.contains(wanted) { return true }
        guard !isFolderScreen, case .book(let id) = wanted, library.bookByID(id)?.folderPath == "",
              let folders = LibraryViewDefinitionStore.shared.list.view(.category(.folders)) else { return false }
        showLibraryRoot(folders)
        return rows.contains(wanted)
    }

    /// Before the new list has laid out its rows, no scroll reaches one below the screen. Only the screen that still
    /// shows the book when that turn comes can ask for its row.
    private func focusAfterLayout(_ wanted: PhoneRowID) {
        DispatchQueue.main.async {
            guard PhoneRoute.showsLibrary(at: routeFolder, on: model.path), rows.contains(wanted) else { return }
            requestFocus(.row(wanted))
        }
    }

    /// The audio editor has closed on the book `bookID`. The Library screen on top puts VoiceOver on the book's row; where
    /// it has none, as when the book was opened from Continue while it sits in a folder, it shows the book's folder, whose
    /// screen puts VoiceOver on the row there (FU28, the user's answer to question 28). A screen covered by another does
    /// nothing.
    private func returnFromAudioEditor(to bookID: UUID) {
        guard model.pendingRowFocus == nil, PhoneRoute.showsLibrary(at: routeFolder, on: model.path) else { return }
        let wanted = PhoneRowID.book(bookID)
        if rows.contains(wanted) {
            requestFocus(.row(wanted))
            return
        }
        guard let folder = library.bookByID(bookID)?.folderPath else { return }
        if folder == rows.location.folderPath {
            if revealEditedRow(wanted) { focusAfterLayout(wanted) }
            return
        }
        // The top has no BookFolder record. Returning to it pops the folder in which Continue was pressed.
        guard folder.isEmpty || library.library.folders.contains(where: { $0.fullPath == folder }) else { return }
        model.pendingRowFocus = wanted
        model.path = PhoneRoute.showingFolder(folder)
    }

    /// What happened to the export card (`PhoneExportCardFocus` decides): the card appearing is noted, for the dismissal of
    /// the sheet that closed on it to focus the card; its export ending moves focus only off its Stop, which has gone; and
    /// once it is closed focus goes to the Library's first row, so that it never rests on something that has gone.
    private func exportCardChanged(_ event: PhoneExportSession.CardEvent) {
        // Only a sheet of this screen leaves its dismissal to say; one over the reader, or none, leaves nothing to say.
        if event == .appeared, sheetOpener != nil { exportCardAppeared = true }
        cardChanged(event, card: .exportCard, focusWasOnStop: focus == .exportCardStop)
    }

    /// Moves VoiceOver's focus for `event` of a card at the top of the list, the export's or the transcription's, whose
    /// title is `card`, as `PhoneExportCardFocus` decides: to the title when focus was on the button that has gone, to the
    /// Library's first row once the card is closed, and nowhere otherwise.
    private func cardChanged(_ event: PhoneExportSession.CardEvent, card: PhoneLibraryFocus, focusWasOnStop: Bool) {
        switch PhoneExportCardFocus.target(for: event, focusWasOnStop: focusWasOnStop) {
        case .card?:
            requestFocus(card)
        case .firstRow?:
            if let first = rows.rowIDs.first { requestFocus(.row(first)) }
        case nil:
            break
        }
    }

    /// The direct onDismiss request brought VoiceOver to Sort 0.85 seconds sooner than waiting
    /// for another turn (rounds 3–4). Using it for the other bar buttons is an extrapolation.
    private func returnToBar(_ opener: PhoneLibraryFocus) {
        VoiceOverLanding.shared.arrive(at: .barButton(marked: opener.barIdentifier, $focus, opener), immediately: true)
    }

    /// Sends VoiceOver's focus to `target` by the list's one helper
    /// (`PhoneListFocus`): scrolled into being, then watched for a landing.
    private func requestFocus(_ target: PhoneLibraryFocus) {
        PhoneListFocus.focus(target, proxy: scroller, state: $focus)
    }

    // MARK: - Feeds (FR53)

    /// Opens the folder of the feed `feedID`, which lists its items, and
    /// pushes its screen; Back returns focus to its row. A feed whose folder
    /// has gone says so, as the Mac does, and opens nothing.
    private func openFeed(_ feedID: UUID) {
        guard let feed = library.feeds.store.record(of: feedID)?.feed else { return }
        guard let path = library.feeds.folderPath(of: feed) else {
            PhoneAnnouncer.say(FeedWording.folderMissing(title: feed.title))
            return
        }
        leave(PhoneFeedFocusRequest(row: .feed(feedID), successor: nil, oldRows: rows.rowIDs))
        model.path.append(.folder(path: path))
    }

    /// Runs a feed row's command, which the Mac's runner does and says: the
    /// questions it asks and the sheets it opens are the root's. Delete Feed…
    /// takes the row away once confirmed, so focus is asked to follow it to the
    /// row in its place (`feedRowsChanged(to:)`), as an item's Delete Episode… does.
    private func perform(_ action: PhoneLibraryOffer.Action, onFeed feedID: UUID) {
        guard case .feed(let command) = action else { return }
        // Any other command forgets a request a cancelled question left behind.
        feedFocus = command == .deleteFeed
            ? PhoneFeedFocusRequest(row: .feed(feedID), successor: nil, oldRows: rows.rowIDs)
            : nil
        if command == .feedInfo {
            openFeedInfo(feedID, from: .row(.feed(feedID)))
        } else {
            PhoneFeedsHub.shared.perform(command, feedID: feedID, in: library)
        }
    }

    /// Runs a feed item's command from its own row or its downloaded book's,
    /// `row`. A command that takes the row away or gives it another identity
    /// (Delete Download and Move to Library… make a book's row the item's;
    /// Delete Episode… takes it out of the list) first asks that focus follow
    /// it to the row in its place (`feedRowsChanged(to:)`).
    private func perform(_ action: PhoneLibraryOffer.Action, onItem itemID: String, of feedID: UUID, from row: PhoneRowID) {
        guard case .feedItem(let command) = action else { return }
        // Any other command forgets a request a cancelled question or sheet, or a refused deletion, left behind.
        feedFocus = PhoneFeedFocusRequest.following(command, feedID: feedID, itemID: itemID, from: row, among: rows.rowIDs)
        PhoneFeedsHub.shared.perform(command, feedID: feedID, itemID: itemID, in: library)
        // A command that opened no sheet (nothing was left to move, which the runner says) has none to wait for.
        if feedFocus?.awaitsSheet == true, !PhoneFeedsHub.shared.isMovingToLibrary {
            feedFocus = nil
        }
        rows.rebuild()
    }

    /// Once the list changes after a feed command, sends focus to the row in
    /// the place of the one the command took away: the row that took its
    /// identity, else the one after it, or before it. A row still there
    /// leaves focus where VoiceOver has it (the command was cancelled, or
    /// changed only the row's words), and so does a command whose sheet has
    /// yet to close (`PhoneFeedFocusRequest.resolution(in:)`).
    ///
    /// VoiceOver also stays with an episode whose download goes just after its
    /// reader was left, if it is still on the episode's row (B206).
    private func feedRowsChanged(to now: [PhoneRowID]) {
        if feedFocus == nil, let left = rowOfDownloadGoing, focus == .row(left.row), let heir = left.heir(in: now) {
            rowOfDownloadGoing = nil
            requestFocus(.row(heir))
        }
        guard case .focus(let target) = feedFocus?.resolution(in: now) else { return }
        feedFocus = nil
        if let target {
            requestFocus(.row(target))
        }
    }

    /// Once Move to Library…'s sheet has closed: a move that was made lets focus follow its row, which the list, read
    /// again, now shows as the feed's item "In Library"; a cancelled one forgets the request. Only the screen whose
    /// row asked holds a request that waits for the sheet, so the other Library screens under it do nothing.
    private func moveToLibrarySheetClosed(moved: Bool) {
        guard let request = feedFocus, request.awaitsSheet else { return }
        feedFocus = request.afterSheetClosed(moved: moved)
        rows.rebuild()
        feedRowsChanged(to: rows.rowIDs)
    }

    // MARK: - Searching

    /// Lists what `text` finds, and, once typing has stopped for a second,
    /// says the count with low priority; "No books match." is said once for a
    /// run of searches that find nothing.
    private func searched(_ text: String) {
        rows.search(for: text)
        searchCountTask?.cancel()
        guard rows.isSearching else {
            saidNoMatches = false
            return
        }
        searchCountTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            let counts = rows.searchCounts
            let foundNothing = counts.books == 0 && counts.folders == 0
            guard !(foundNothing && saidNoMatches) else { return }
            saidNoMatches = foundNothing
            PhoneAnnouncer.say(PhoneRowWording.searchCount(books: counts.books, folders: counts.folders))
        }
    }

    /// The escape gesture leaves Edit Mode first, else clears a search and puts focus on the field, else
    /// goes back from a folder to its parent. The top of the Library has
    /// nowhere to go, so nothing happens there.
    private func scrubbed() {
        if rows.endEditing() { return }
        switch PhoneEscapePolicy.libraryOutcome(isSearching: !searchText.isEmpty, isFolderScreen: isFolderScreen) {
        case .clearSearch:
            // The text's change reaches `rows` through `onChange(of:)`.
            searchText = ""
            searchFieldFocused = true
        case .goBack:
            dismiss()
        case .nothing:
            break
        }
    }

    // MARK: - Commands

    /// Whether the list can open a sheet. The toolbar can still be used
    /// while filtering titles, but the field keeps its own keyboard commands.
    private var libraryInFront: Bool {
        PhoneRoute.showsLibrary(at: routeFolder, on: model.path)
            && sheet == nil && alert == nil && !library.showError
            && PhoneImportCopier.shared.addToLibraryFolder == nil && PhoneImportCopier.shared.question == nil
            && !model.indexRecoverySheet.isPresented(in: library)
    }

    /// Only the current list, with no field, sheet or question in front.
    private var libraryShortcuts: PhoneShortcuts {
        PhoneShortcuts(kind: .library, actions: PhoneShortcuts.library, available: {
            libraryInFront && !searchFieldFocused
        }, target: { .library(keyboardRow, rows.editSelection, rows.buildCount) }, typeTitle: typeTitle,
           endTyping: endTyping, presentingSheet: {
               sheet != nil || PhoneImportCopier.shared.addToLibraryFolder != nil
           }, inSheet: { _ in
               .overLibrary(library) { PhoneRoute.showsLibrary(at: routeFolder, on: model.path) }
           }, openSettings: { model.path.append(.settings) },
           pasteAddress: rows.editSelection == nil ? pasteWebAddress : nil,
           cancelProgress: cancelProgress, handler: libraryHandler)
    }

    /// Cancel of the card that Command-Period is for now, in the cards' order, as in the Mac's Library, or nil while
    /// neither shows. Leave Escape to search and Back.
    private func cancelProgress() -> PhoneShortcuts.Handler? {
        let copier = PhoneImportCopier.shared
        if copier.isUnderWay { return { copier.cancelImports() } }
        let progress = library.oggConversion
        // Even if the cancelled book is still clearing up, leave a new Play of it alone.
        return progress.isConverting ? progress.cancelAction(perform: library.cancelConversionUnderWay) : nil
    }

    /// Keep both reads inside the closure so launch can lay out the
    /// Library before any title navigation depends on its focus.
    private var typingFocus: PhoneTitleNavigation.Focus? {
        typing.observedFocus { .init(inSearchField: searchFieldFocused, target: focus) }
    }

    /// The row a key acts on now. Read it only at a key press, since it
    /// reads the focus of the list's own rows (B140).
    private var keyboardRow: PhoneRowID? {
        typing.row(focus: focus, voiceOverOn: UIAccessibility.focusedElement(using: .notificationVoiceOver) as? NSObject)
    }

    /// Cancel any delayed focus before another screen, field or list takes over.
    private func endTyping() {
        // The first list build has no query. Replacing the empty state
        // there would schedule another update during first appearance.
        guard typing.hasQuery || pendingFocus != nil else { return }
        pendingFocus = nil
        typing = PhoneTitleNavigation()
    }

    /// Move only at the listener's request. A newer match supersedes any
    /// pending scroll. Typing never checks a book or opens it.
    private func typeTitle(_ characters: String) -> Bool {
        let articles = library.leadingArticles
        let selection = keyboardRow
        guard typing.type(characters, at: ProcessInfo.processInfo.systemUptime, revision: rows.buildCount,
                          selection: selection, articles: articles, rows: {
            PhoneTitleNavigation.rows(in: rows.sections, library: library, articles: articles)
        }) else { return false }
        guard let id = typing.reached else {
            pendingFocus = nil
            if typing.shouldSayNoMatch { PhoneAnnouncer.say(PhoneRowWording.noMatches) }
            return true
        }
        let revision = rows.buildCount
        scroller?.scrollTo(PhoneLibraryFocus.row(id))
        let request = UUID()
        pendingFocus = request
        PhoneListFocus.focus(choosing: {
            guard pendingFocus == request, libraryShortcuts.available(), revision == rows.buildCount,
                  rows.contains(id), typing.reached == id else { return nil }
            return PhoneLibraryFocus.row(id)
        }, state: $focus, whenOver: {
            if pendingFocus == request { pendingFocus = nil }
        })
        return true
    }

    /// Use the Mac's offered order, empty-view sentence and out-of-range
    /// answer. From a folder, the root consumes the request on return.
    private func showNumberedView(_ number: Int) {
        let result = library.goToView(numbered: number, in: LibraryViewDefinitionStore.shared.list,
                                      folderPath: "", center: library.feeds)
        if let view = result.view {
            endTyping()
            if isFolderScreen {
                model.pendingViewNumber = number
                model.path = []
                return
            }
            showLibraryRoot(view)
        }
        PhoneAnnouncer.say(result.announcement)
    }

    /// Reveal the chosen view's own rows, even if the top screen was left showing a search.
    private func showLibraryRoot(_ view: LibraryViewDefinition) {
        searchText = ""
        rows.search(for: "")
        rows.show(LibraryLocation(view: view, folderPath: ""))
    }

    /// Resolve navigation against today's history. Edit Mode's selection
    /// takes precedence over the row VoiceOver is reading.
    private func libraryHandler(_ action: ShortcutAction) -> PhoneShortcuts.Handler? {
        let bar = rows.editBar
        if let number = action.goToViewNumber { return { showNumberedView(number) } }
        switch action {
        case .toggleEditMode:
            return {
                rows.toggleEditing()
                PhoneAnnouncer.say(rows.editBar?.count ?? CommonWording.done)
            }
        case .goBack, .navigateUpLevel:
            guard isFolderScreen else { return nil }
            return { dismiss() }
        case .goForward:
            guard let target = folderHistory.forwardID else { return nil }
            let step = folderHistory.index
            return {
                if let route = folderHistory.takeForward(target, from: step) { model.path.append(route) }
            }
        case .searchLibrary: return { model.path.append(.librarySearch) }
        case .newFolder:
            guard bar == nil, rows.location.view.kind == .folders else { return nil }
            return { open(.folder(.newFolder(parentPath: rows.location.folderPath)), from: focus) }
        case .togglePlayback:
            guard !rows.isSearching, rows.continueRow != nil else { return nil }
            return { _ = model.session.togglePlayPauseFromAnywhere() }
        case .syncNow, .speakDownloadProgress, .speakImportProgress:
            return PhoneShortcuts.commonHandler(action, library: library)
        case .selectAll:
            guard let bar, !bar.listedBooks.isEmpty else { return nil }
            return {
                rows.selectAll(bar)
                if let count = rows.editBar?.count { PhoneAnnouncer.say(count) }
            }
        default: break
        }
        if PhoneShortcuts.imports.contains(action) {
            guard bar == nil else { return nil }
            return { PhoneImportCopier.shared.addToLibraryFolder = PhoneAddToLibraryRequest(location: rows.location, shortcut: action) }
        }
        if let bar, !bar.selected.isEmpty {
            switch action {
            case .moveToFolder: return { moveSelection(bar) }
            case .removeFromLibrary: return { withCheckedFiles(bar, moving: false) { askToRemove($0) } }
            case .addToReadingList, .removeFromReadingList:
                guard let item = bar.readingList.first(where: { $0.kind == (action == .addToReadingList ? .add : .remove) }),
                      !item.books.isEmpty else { return nil }
                return { changeReadingList(item) }
            default: break
            }
        }
        // The Mac command always addresses the folder on screen. A row
        // under VoiceOver can be an unrelated child folder, even in search.
        if action == .folderOrFeedSettings {
            guard bar == nil else { return nil }
            return { openSettings(rows.settingsTarget(), from: focus) }
        }
        guard let id = keyboardRow else { return nil }
        if action == .openSelectedBook, rows.contains(id) {
            switch id {
            case .book(let book): return { if !rows.toggleCheck(book) { openBook(book) } }
            case .folder(let folder): return { openFolder(folder) }
            case .feed(let feed): return { openFeed(feed) }
            case .feedItem(let feed, let item): return { perform(.feedItem(.open), onItem: item, of: feed, from: id) }
            case .note: return nil
            }
        }
        guard let row = rows.row(id) else { return nil }
        guard let choice = PhoneShortcuts.rowCommand(
            action, on: row, editing: bar != nil, feedInFolder: { LibraryFeedFolders.shared.feedID(inFolder: $0) }
        ) else { return bar == nil ? refusal(of: action, on: id) : nil }
        return {
            performing(on: row) { command in
                switch id {
                case .book(let book): perform(command, onBook: book, titled: row)
                case .folder(let folder): perform(command, onFolder: folder, titled: row)
                case .feed(let feed): perform(command, onFeed: feed)
                case .feedItem(let feed, let item): perform(command, onItem: item, of: feed, from: id)
                case .note: break
                }
            }(choice)
        }
    }

    /// What `action`'s key does on the row `id`, which doesn't offer the command: it says why, in the Mac's words, for a book that
    /// can't move that way, is on the Reading List already or not at all, stays in its feed, or is in none or not from the web. Nil
    /// for any other.
    private func refusal(of action: ShortcutAction, on id: PhoneRowID) -> PhoneShortcuts.Handler? {
        var books: [Book] = []
        if case .book(let bookID) = id, let book = library.bookByID(bookID) { books = [book] }
        switch action {
        case .moveBookUp, .moveBookDown:
            return {
                PhoneAnnouncer.say(library.moveSelection(
                    Set(books.map(\.id)), direction: action == .moveBookUp ? -1 : 1, at: rows.location,
                    sortedBy: library.sortState(at: rows.location)
                ))
            }
        case .addToReadingList:
            return { library.addToReadingList(books, announcingFrom: nil) { words, _ in PhoneAnnouncer.say(words) } }
        case .removeFromReadingList:
            return { library.removeFromReadingList(books, announcingFrom: nil) { words, _ in PhoneAnnouncer.say(words) } }
        case .moveToFolder:
            // Only a feed's item is a book that Move to Folder leaves out.
            guard let left = LibraryTransitionWording.feedItemsLeft(titles: books.map(\.title)) else { return nil }
            return { PhoneAnnouncer.say(left) }
        case .moveToLibrary:
            return { PhoneFeedsHub.shared.presenter.requestMoveToLibrary(books, in: PhoneFeedsHub.shared.context(in: library)) }
        case .reloadFromWeb: return { PhoneAnnouncer.say(WebSourceWording.notFromWeb) }
        default: return nil
        }
    }

    /// The shared runner speaks immediately. Let the menu close first,
    /// then verify sync itself as the row notes can lag a change by a turn.
    func performSelectionCommand(_ offered: LibraryCloudCommand, for books: [Book]) {
        VoiceOverAnnouncer.afterSheetCloses {
            Task { @MainActor in
                guard SyncCenter.shared.status.isOn,
                      let command = rows.checkedCloudCommand(offered, for: books, in: library) else {
                    PhoneAnnouncer.say(PhoneLibraryEditWording.changed)
                    return
                }
                await performCloudCommand(command)
            }
        }
    }

    /// One runner and one report for a single row or a selection. A refusal
    /// includes partial successes and is spoken only by the alert.
    private func performCloudCommand(_ command: LibraryCloudCommand) async {
        if let refusal = await library.cloudCommands.perform(command, in: library, from: nil) {
            alert = .removeDownloadRefused(refusal)
        }
        rows.rebuild()
    }

    /// Runs a book row's command.
    private func perform(_ action: PhoneLibraryOffer.Action, onBook bookID: UUID, titled row: PhoneRowValue) {
        guard let book = library.bookByID(bookID) else { return }
        switch action {
        case .selectionCount:
            if let count = rows.editBar?.count {
                PhoneLibraryEdit.announceResult(count)
            }
        case .select:
            searchFieldFocused = false
            rows.toggleEditing(selecting: bookID)
        case .bookInfo:
            showBookInfo(for: book)
        case .addToReadingList:
            PhoneAnnouncer.say(PhoneRowWording.readingListAdded(title: book.title, added: !library.addToReadingList([bookID]).isEmpty))
            rows.rebuild()
        case .removeFromReadingList:
            // At the Reading List the row leaves, and focus goes to its neighbor.
            let neighbor = rows.location.keepsItsOwnOrder ? rows.neighbor(of: .book(bookID)) : nil
            PhoneAnnouncer.say(PhoneRowWording.readingListRemoved(title: book.title, removed: !library.removeFromReadingList([bookID]).isEmpty))
            rows.rebuild()
            if let neighbor {
                requestFocus(.row(neighbor))
            }
        case .downloadNow, .removeDownload:
            // Remove Download proves each copy in iCloud Drive before freeing it.
            let kind: LibraryCloudCommand.Kind = action == .downloadNow ? .download : .removeDownload
            let commands = LibraryCloudCommand.commands(for: [book], isSelection: false, states: .shared, kept: [])
            if let command = commands.first(where: { $0.kind == kind }) {
                Task { await performCloudCommand(command) }
            }
        case .keepOnAllDevices, .stopKeepingOnAllDevices:
            // Stamped on this device and synced, the set following at once; the person is told, and the rows are built again.
            PhoneKeepOnAllDevices.set(action == .keepOnAllDevices, book)
            rows.rebuild()
        case .moveToFolder:
            open(.folder(.moveBook(book)), from: .row(.book(bookID)))
        case .export:
            open(.export(book), from: .row(.book(bookID)))
        case .setPassword:
            if let request = BookPasswordRequest(book) {
                open(.setPassword(request), from: .row(.book(bookID)))
            } else {
                PhoneAnnouncer.say(ProtectionWording.unavailable)
            }
        case .editAudio:
            // The editor's screen covers everything, presented by the root (`PhoneAudioEditorHub`); focus returns to
            // this row as it closes.
            AudioEditorLauncher.edit(book, in: library, from: nil)
        case .edit(let command):
            // The editor's screen covers everything, presented by the root (`PhoneFileEditorHub`); focus returns to this row as it closes.
            Task { await PhoneFileEditorHub.shared.perform(command, on: book, in: library, from: .library) }
        case .transcribe, .retranscribe, .cleanUpTranscript, .deleteTranscript:
            // The Mac's own commands, whose sheet and questions the root shows (`PhoneTranscriptionHub`); focus returns
            // to this row as they close (DR27).
            if let command = PhoneLibraryOffer.audioCommand(for: action, book: book) {
                PhoneTranscriptionHub.shared.perform(command, in: library, from: .library)
            }
        case .reloadFromWeb:
            // As the Mac's menus run it: VoiceOver hears that the address is asked, then what came of it (FR69).
            Task {
                await library.reloadFromWebSayingOutcome(bookID: bookID)
                rows.rebuild()
            }
        case .moveUp, .moveDown:
            move(book, direction: action == .moveUp ? -1 : 1)
        case .remove:
            guard !library.refusesRemoval(of: [book]) else { return }
            let sync = SyncCenter.shared.maySendRemovals(from: library)
            if library.asksBeforeRemoving([book]) {
                rowSyncWhenAsked = sync
                alert = .removal(book, sharing: library.removalSharing([book]))
            } else {
                remove(book, syncWhenAsked: sync)
            }
        case .feedItem:
            // The commands of the feed item the book was downloaded from (FR53).
            guard let link = book.feedLink else { return }
            perform(action, onItem: link.itemID, of: link.feedID, from: .book(bookID))
        case .folderSettings, .renameFolder, .moveFolder, .deleteFolder, .exportFolder, .feed, .spokenInfo, .spokenInfoFromMenu:
            // A folder's and a feed's commands, and the two every row shares (`performing(on:_:)`).
            break
        }
    }

    /// Opens the settings of `target`, a folder's, a feed's, or the Reading
    /// List's, as the bottom bar's button, a folder row's command, and the
    /// keyboard's ask. Focus returns to `opener` once the sheet has closed,
    /// whichever it was.
    private func openSettings(_ target: LibraryFolderSettingsTarget?, from opener: PhoneLibraryFocus?) {
        LibraryFolderSettingsTarget.open(
            target,
            showFeedInfo: { openFeedInfo($0, from: opener) },
            showFolderSettings: { open(.folder(.settings($0)), from: opener) },
            showReadingListSettings: { open(.readingListOptions, from: opener) },
            announce: { PhoneAnnouncer.say($0) }
        )
    }

    /// Runs a folder row's command: each a folder sheet. Delete Folder...
    /// first takes the Mac's step: a folder holding nothing is removed at
    /// once, with no question (`PhoneFolderSheetModel.startDeleting`).
    private func perform(_ action: PhoneLibraryOffer.Action, onFolder folderID: UUID, titled row: PhoneRowValue) {
        // Export needs the folder and count offered, even if sync has
        // since moved the folder or replaced the row under the menu.
        if case .exportFolder(let offer) = action {
            guard offer.id == folderID, let selection = offer.selection(in: library.library) else {
                PhoneAnnouncer.say(RemovalText.libraryChanged)
                return
            }
            open(.exportFolder(selection), from: .row(row.id))
            return
        }
        guard let folder = libraryFolder(folderID) else { return }
        let shown: PhoneLibraryFolderSheet
        switch action {
        case .folderSettings:
            openSettings(rows.settingsTarget(for: folder), from: .row(row.id))
            return
        case .renameFolder:
            shown = .rename(folder)
        case .moveFolder:
            shown = .move(folder)
        case .deleteFolder:
            guard PhoneFolderSheetModel.startDeleting(folder, in: library) == .asks else { return }
            shown = .delete(folder)
        default:
            return
        }
        open(.folder(shown), from: .row(.folder(folderID)))
    }

    /// Shows Book Settings for `book` once its file's details are read, off the
    /// main thread, as the Mac's Library reads them. A later request replaces
    /// one still reading.
    private func showBookInfo(for book: Book) {
        let request = UUID()
        bookInfoRequest = request
        Task { @MainActor in
            let info = await LibraryBookInfoReader.system.info(for: book)
            guard bookInfoRequest == request else { return }
            bookInfoRequest = nil
            bookInfo = info
            open(.bookInfo(book), from: .row(.book(book.id)))
        }
    }

    /// Moves `book` one place up (-1) or down (+1) in the order the list
    /// shows, and says the Mac's place, "Dune, 3 of 12". Focus stays on the
    /// row, whose identity is the same.
    private func move(_ book: Book, direction: Int) {
        let sort = library.sortState(at: rows.location)
        guard let target = rows.location.reorderTarget(sortedBy: sort) else { return }
        let said = library.moveBook(book.id, direction: direction, in: target)?.placeAnnouncement
            ?? ManualBookOrder.cannotMoveAnnouncement(book.title, direction: direction)
        rows.rebuild()
        PhoneAnnouncer.say(said)
    }

    /// Removes the book once nothing writes into it any more.
    private func remove(_ requested: Book, sharing: RemovalSharing? = nil, syncWhenAsked: Bool) {
        library.whenReadyForPhoneRemoval(
            of: requested, sharing: sharing, syncWhenAsked: syncWhenAsked, syncIsOn: { SyncCenter.shared.maySendRemovals(from: library) },
            changed: removalChanged
        ) { removeNow(requested) }
    }

    /// The question no longer describes what would be removed or where.
    private func removalChanged() {
        rows.rebuild()
        PhoneLibraryEdit.announceResult(PhoneLibraryEditWording.changed)
    }

    /// Move the book to Recently Deleted after the reader saves its place.
    /// A book that stays is named by the library's own alert.
    private func removeNow(_ requested: Book) {
        guard let book = library.confirmedPhoneBook(requested) else {
            removalChanged()
            return
        }
        let neighbor = rows.neighbor(of: .book(book.id))
        let follow = rows.row(.book(book.id)).flatMap {
            PhoneFeedFocusRequest.following(removalOf: book, from: $0, among: rows.rowIDs)
        }
        let report = library.removeBooksAndDelete([book])
        if book.isFeedItem, let report {
            // Command-Delete leaves VoiceOver where the row's own Delete Download does (`feedRowsChanged(to:)`).
            feedFocus = follow
            PhoneLibraryEdit.announceResult(report)
            rows.rebuild()
            return
        }
        guard !book.isFeedItem, library.bookByID(book.id) == nil else { return }
        rows.rebuild()
        if let neighbor {
            requestFocus(.row(neighbor))
        } else if rows.continueRow != nil {
            requestFocus(.continueRow)
        }
        // The report is of a book whose files another book uses: it went to no Recently Deleted (B322).
        let said = report ?? PhoneRowWording.removalDone(title: book.title)
        DispatchQueue.main.asyncAfter(deadline: .now() + VoiceOverAnnouncer.afterSheetDelay) {
            PhoneAnnouncer.sayResult(said)
        }
    }
}

/// Only these rows hear the library's recovery state. Keep the notice
/// above even an empty or filtered list. Each control has its own row.
private struct PhoneIndexNotices: View {
    @ObservedObject var library: LibraryViewModel
    let focus: AccessibilityFocusState<PhoneLibraryFocus?>.Binding

    /// Read the warning, how to return, and any books kept but unshown.
    var body: some View {
        if library.indexRecovery != nil {
            Text(LibraryIndexRecoveryText.banner)
                .phoneWholeWords()
            PhoneActionButton(title: LibraryIndexRecoveryText.recoveryOptionsTitle) {
                library.showIndexRecoveryOptions = true
            }
            .phoneWholeWords()
            .accessibilityHint(LibraryIndexRecoveryText.bannerHint)
            .accessibilityFocused(focus, equals: .recoveryOptions)
            .id(PhoneLibraryFocus.recoveryOptions)
        }
        if let newer = PhoneSyncSettingsModel.newerBooksNotice(in: library) {
            Text(newer).phoneWholeWords()
        }
    }
}
