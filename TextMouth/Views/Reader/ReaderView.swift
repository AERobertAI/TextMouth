import SwiftUI
import TextMouthBase
import TextMouthExport

/// A reader window's content: the book, its toolbar, and its panels, each a
/// sheet over the reader that a toolbar button or a menu command opens.
///
/// The body only puts the parts together, each a view, a property, or a
/// modifier of its own (board #829). A view's body is type-checked as one
/// expression, and when every part was written out inside it, the body sat
/// at the compiler's limit: one more modifier, or a parameter whose type
/// changed, failed the build with "unable to type-check this expression in
/// reasonable time". Each part is type-checked on its own now. The parts
/// draw what the body drew, in the same order, with the same labels.
struct ReaderView: View {
    @ObservedObject var viewModel: ReaderViewModel
    @EnvironmentObject var soundEffectService: SoundEffectService
    /// Which of the reader's panels are showing.
    @State private var panels = ReaderPanels()
    /// The reader's transcription dialogs (FR05), kept here so that the
    /// report of a speech refusal can wait while one shows.
    @StateObject private var transcription = TranscriptionPresenter()
    /// Closes this reader's window, for Close in the cloud download view.
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let _ = ViewBodyCounter.record("ReaderView")
        readerContent
            .toolbar { toolbarItems }
            .onAppear {
                viewModel.soundEffectService = soundEffectService
            }
            // Export and the other commands on the book as a whole (FR05).
            .modifier(ReaderBookCommandsSupport(
                viewModel: viewModel,
                exportModel: $panels.export,
                moveToLibrary: $panels.moveToLibrary,
                transcription: transcription,
                makesRoom: { !transcription.isShowingAny && panels.makeRoomForDialog() },
                isCovered: { transcription.isShowingAny || panels.isShowingAny }
            ))
            .modifier(ReaderErrorAlert(viewModel: viewModel))
            .modifier(ReaderScanQuestionAlert(viewModel: viewModel))
            .modifier(ReaderPanelSheets(viewModel: viewModel, panels: $panels))
            .modifier(ReaderPanelCommands(viewModel: viewModel, panels: $panels, isCovered: { transcription.isShowingAny }))
            // The report of a speech refusal, once nothing else shows over
            // the reader (B05).
            .modifier(SpeechRefusalReportPresenter(viewModel: viewModel, panels: panels, transcription: transcription))
    }

    // MARK: - Content

    /// What the window shows: the book being got from the cloud, the book
    /// loading, why it could not be loaded, or, once it has loaded, the
    /// book itself: where the reader is, the info bar, the text, and the
    /// playback controls, top to bottom.
    private var readerContent: some View {
        VStack(spacing: 0) {
            if let phase = viewModel.cloudPhase {
                // The book, or the chapter about to play, is being got from
                // the cloud, or could not be (FR02).
                ReaderCloudPhaseView(
                    phase: phase,
                    title: viewModel.book.title,
                    provider: viewModel.cloudProvider,
                    actions: cloudPhaseActions
                )
            } else if let prompt = viewModel.unlockPrompt {
                // A protected book asks for its password in place of the
                // book (FR41).
                UnlockBookPanel(
                    title: viewModel.book.title,
                    // A temporary book's password is neither taken off nor remembered (FR131).
                    offersRemoval: viewModel.book.belongsToSharedLibrary,
                    offersRemembering: viewModel.book.belongsToSharedLibrary,
                    state: prompt,
                    onUnlock: { viewModel.submitUnlock($0) },
                    onCancel: { dismissWindow() }
                )
                .keepsWindowKeys(KeyBinding.buttonKeys)
            } else if viewModel.isLoading {
                ProgressView(ReaderViewWording.loadingBook)
                    .accessibilityLabel(ReaderViewWording.loading(title: viewModel.book.title))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.loadErrorMessage {
                // The conversion that such a load may need (FR118).
                ReaderConversionStrip(reader: viewModel)
                ReaderLoadFailureView(message: error)
            } else {
                // The book's title, the heading being read, and its number.
                ReaderLocationHeader(viewModel: viewModel)

                // Info bar with progress, time remaining, sleep timer
                BookInfoBar(viewModel: viewModel)

                Divider()

                // The book's text: plain, formatted, or hidden (FR78).
                ReaderBookContent(viewModel: viewModel)

                // The conversion Play waits for, with Cancel, while there is
                // one (FR118). SwiftUI gives Escape to the first control that
                // asks for it, so an open Go To panel, above, comes first.
                ReaderConversionStrip(reader: viewModel)

                Divider()

                // Playback controls
                PlaybackControlsView(viewModel: viewModel)
            }
        }
    }

    /// What the cloud download view's buttons do: Cancel, Download, and
    /// Try Again act on the reader, and Close closes its window.
    private var cloudPhaseActions: ReaderCloudPhaseView.Actions {
        ReaderCloudPhaseView.Actions(
            cancel: { viewModel.cancelDownload() },
            download: { viewModel.downloadAgain() },
            tryAgain: { viewModel.retryOpening() },
            close: { dismissWindow() }
        )
    }

    // MARK: - Toolbar

    /// The reader's toolbar, in order: Return, while there is a reading
    /// position to return to; Where Am I?; the buttons that open the
    /// Headings, Bookmarks, Sleep Timer, Search (a text book's, or a transcribed
    /// audiobook's), and Book Settings panels; Save to Library, for a temporary
    /// book alone (FR131); and the speed in force.
    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup {
            // A place to return speech to, or a link of the formatted
            // text to return the view to (FR78's phase 5).
            if viewModel.hasSavedPosition || viewModel.hasFormattedLinkReturn {
                toolbarButton(
                    ReaderViewWording.returnTitle,
                    systemImage: "arrow.uturn.backward",
                    spokenLabel: ReaderViewWording.returnSpoken
                ) {
                    viewModel.returnToSavedPosition()
                }
                .accessibilityHint(ReaderViewWording.returnHint)
            }

            ReaderWhereAmIToolbarButton(isSpeaking: viewModel.isWhereAmISpeaking) { detail in
                viewModel.whereAmI(detail)
            }

            toolbarButton(ReaderViewWording.headingsTitle, systemImage: "list.bullet", spokenLabel: ReaderViewWording.headingsSpoken) {
                panels.toggle(\.headings)
            }

            toolbarButton(ReaderViewWording.bookmarksTitle, systemImage: "bookmark", spokenLabel: ReaderViewWording.bookmarksSpoken) {
                panels.toggle(\.bookmarks)
            }

            toolbarButton(ReaderViewWording.sleepTimerTitle, systemImage: "moon", spokenLabel: ReaderViewWording.sleepTimerSpoken) {
                panels.toggle(\.sleepTimer)
            }

            if viewModel.canSearchText {
                toolbarButton(ReaderViewWording.searchTitle, systemImage: "magnifyingglass", spokenLabel: ReaderViewWording.searchSpoken) {
                    panels.toggle(\.search)
                }
            }

            // Everything about the book: its voice, speed, and pitch, its
            // details, and its file (FR112).
            toolbarButton(
                BookSettingsWording.name, systemImage: LibraryFolderSettingsWording.systemImage, spokenLabel: BookSettingsWording.name
            ) {
                panels.bookSettings = true
            }

            // A temporary book can be kept (FR131): the button is there for no other book. Once the library has the
            // book, the button stays in this window, dimmed, so that VoiceOver isn't left without the button it is on.
            let isTemporary = !viewModel.book.belongsToSharedLibrary
            if isTemporary || viewModel.wasTemporary, TemporaryBookSessions.shared.offersSave {
                toolbarButton(
                    TemporaryBookWording.saveToLibrary, systemImage: "tray.and.arrow.down",
                    spokenLabel: TemporaryBookWording.saveToLibrary
                ) {
                    let id = viewModel.book.id
                    Task { @MainActor in _ = await TemporaryBookSessions.shared.save(id) }
                }
                .disabled(!isTemporary)
            }

            speedCaption
        }
    }

    /// A toolbar button showing `title` beside the SF Symbol `systemImage`,
    /// which VoiceOver speaks as `spokenLabel`, and which runs `action`.
    private func toolbarButton(
        _ title: String,
        systemImage: String,
        spokenLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
        }
        .accessibilityLabel(spokenLabel)
    }

    /// The speed in force, at the toolbar's end: an audiobook's speed, or a
    /// text book's words per minute, in the accent color while the book, or a
    /// place around it, has a speed of its own.
    private var speedCaption: some View {
        // Shared formatter: "1.25x" on screen, "1.25 times speed" spoken.
        Text(viewModel.isAudioBook
            ? AudioSpeed.visibleLabel(for: viewModel.audioSpeed)
            : ReaderViewWording.wpmCaption(Int(viewModel.speechService.wordsPerMinute)))
            .font(.caption)
            .foregroundColor(viewModel.book.localWPM != nil || viewModel.speedPlace != nil ? .accentColor : .secondary)
            .accessibilityLabel(Self.spokenSpeed(of: viewModel))
    }

    /// What VoiceOver says for the speed in force, naming the feed, folder,
    /// or list whose own speed it is (FR23).
    static func spokenSpeed(of reader: ReaderViewModel) -> String {
        let speed = reader.isAudioBook
            ? AudioSpeed.spokenLabel(for: reader.audioSpeed)
            : ReaderViewWording.wpmSpoken(Int(reader.speechService.wordsPerMinute), bookSpecific: reader.book.localWPM != nil)
        return reader.speedPlace.map { PlaybackScopeWording.value(speed, setBy: $0) } ?? speed
    }

}

// MARK: - The Reader's Parts

/// Which of a reader's panels are showing, each as a sheet over the reader.
/// The toolbar's buttons and the menu commands (`ReaderPanelCommands`) open
/// and close them, and `ReaderPanelSheets` presents them; the Export dialog
/// is opened and presented by `ReaderBookCommandsSupport`.
struct ReaderPanels {
    /// The headings (`HeadingNavigatorView`).
    var headings = false
    /// The bookmarks (`BookmarkPanelView`).
    var bookmarks = false
    /// The sleep timer (`SleepTimerView`).
    var sleepTimer = false
    /// Book Settings (`ReaderBookSettingsSheet`).
    var bookSettings = false
    /// Search in the book (`BookSearchView`), for a text book only.
    var search = false
    /// The Export dialog (`BookExportSheet`) for the book as a whole
    /// (FR05), which File > Export… and the toolbar's Export button open
    /// (`ReaderBookCommandsSupport`): the export it shows, or nil.
    var export: BookExportModel? { didSet { if export != nil { closeLists() } } }
    /// Move to Library…'s sheet (`MoveToLibrarySheet`) for an episode or
    /// article in its feed (FR11, branch D), which Book > Move to Library…
    /// opens (`ReaderBookCommandsSupport`): what it moves, or nil.
    var moveToLibrary: MoveToLibraryRequest? { didSet { if moveToLibrary != nil { closeLists() } } }

    /// What a panel's key, its menu command and its button do: close `panel`
    /// if it shows, and otherwise open it in place of the headings, the
    /// bookmarks, the sleep timer or the search. A window shows one sheet at
    /// a time, so until December 29, 2026 Bookmarks' key in Headings opened
    /// nothing and said nothing, and Bookmarks came up once Headings was
    /// closed. Book Settings, Export and Move to Library… may hold what the
    /// listener hasn't finished: nothing opens while one shows, as on the
    /// iPhone.
    mutating func toggle(_ panel: WritableKeyPath<ReaderPanels, Bool>) {
        let opens = !self[keyPath: panel]
        guard makeRoomForDialog() else { return }
        self[keyPath: panel] = opens
    }

    /// Closes the lists, so that what opens next is seen, unless Book
    /// Settings, Export or Move to Library… shows.
    /// - Returns: Whether something may open now.
    mutating func makeRoomForDialog() -> Bool {
        guard !bookSettings, export == nil, moveToLibrary == nil else { return false }
        closeLists()
        return true
    }

    /// Closes the panels that hold nothing to be lost.
    private mutating func closeLists() {
        (headings, bookmarks, sleepTimer, search) = (false, false, false, false)
    }
}

/// The reader toolbar's Where Am I? button (FR12). Pressed, it speaks the
/// brief summary, or stops the announcement speaking; VoiceOver calls it by
/// what a press does. Its VoiceOver action "Where Am I? Full Summary"
/// (VO-Command-Space), named as the Playback menu names the command, speaks
/// the full summary, as W twice does: with quick clicks no longer reaching
/// the full summary once the three-second rule was retired, the toolbar had
/// no way to it (board #1593).
struct ReaderWhereAmIToolbarButton: View {
    /// Whether an announcement speaks now, which a press stops.
    let isSpeaking: Bool
    /// Asks the reader for a summary: the brief one at a press, the full
    /// one from the VoiceOver action.
    let whereAmI: (SummaryDetail) -> Void

    /// The words on the button.
    nonisolated static var title: String {
        // Translators: Menu item, reader toolbar button, and Information/audio-editor shortcut action.
        InterfaceText.line("common.whereAmI", "Where Am I?")
    }
    /// What VoiceOver calls the button while nothing is announced.
    nonisolated static var spokenLabel: String {
        // Translators: VoiceOver label of Where Am I? toolbar button while idle.
        InterfaceText.line("readerWhereAmIToolbarButton.spokenLabel", "Where Am I? Announces current position in the book")
    }
    /// What VoiceOver calls it while an announcement speaks, which a press
    /// stops.
    nonisolated static var stopLabel: String {
        // Translators: VoiceOver label of Where Am I? toolbar button while announcing.
        InterfaceText.line("readerWhereAmIToolbarButton.stopLabel", "Stop Where Am I announcement")
    }
    /// The name of its VoiceOver action, the Playback menu's name for the
    /// command (`ShortcutAction.whereAmIFull`).
    static var fullSummaryActionName: String { ShortcutAction.whereAmIFull.title }

    var body: some View {
        Button {
            whereAmI(.brief)
        } label: {
            Label(Self.title, systemImage: "location.circle")
        }
        .accessibilityLabel(isSpeaking ? Self.stopLabel : Self.spokenLabel)
        .voiceOverActions([VoiceOverAction(Self.fullSummaryActionName, shortcut: .whereAmIFull, perform: speakFullSummary)])
    }

    /// What the VoiceOver action does: asks for the full summary, which
    /// stops the full summary while it speaks, as W twice does then.
    func speakFullSummary() {
        whereAmI(.full)
    }
}

/// Why the book could not be loaded, shown in place of the book, and read
/// by VoiceOver as one element: "Failed to load book", then the reason.
struct ReaderLoadFailureView: View {
    /// What went wrong, the reader's `loadErrorMessage`.
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundColor(.red)
                .accessibilityHidden(true)
            Text(ReaderViewWording.failedToLoad)
                .font(.headline)
            Text(message)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The header above the info bar, the reader's status line: the book's
/// title, the heading being read, and that heading's number among all the
/// book's headings, the same list and numbering the headings panel shows.
/// Internal content units (spine files, audio files) are never counted
/// here. It follows the display cursor, so it moves with playback
/// across headings without drawing again at every word.
struct ReaderLocationHeader: View {
    @ObservedObject var viewModel: ReaderViewModel

    var body: some View {
        let _ = ViewBodyCounter.record("ReaderLocationHeader")
        VStack(alignment: .leading, spacing: 4) {
            if viewModel.content != nil {
                Text(viewModel.book.title).sectionHeading(.title2, weight: .bold)

                // A book read from the reading list says where it stands in
                // the list, as plain text VoiceOver reads after the title
                // (FR09); the window's title says "Reading List" too.
                if let place = viewModel.readingListPlace {
                    Text(ReadingListReaderWording.place(place)).secondaryCaption()
                }

                // A book read from its saved text says that its file isn't
                // here, for as long as it isn't (FR115).
                if let note = viewModel.savedTextNote {
                    Text(note).secondaryCaption(wraps: true)
                }

                let position = viewModel.displayHeadingPosition
                if let title = viewModel.locationTitle(
                    for: position,
                    chapterIndex: viewModel.displayChapterIndex
                ) {
                    Text(title)
                        .font(.title3)
                        .foregroundColor(.secondary)
                }

                // Empty for a book without headings.
                if !position.label.isEmpty {
                    Text(position.label).secondaryCaption()
                }
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The book's text in a reader window, between the info bar and the playback
/// controls, shown the way the person chose (`BookContentMode`, FR78): the
/// plain text area, the formatted text, or nothing, where a spacer keeps the
/// controls at the window's bottom. Only one shows, in the same place, so
/// VoiceOver's order stays: header, info bar, Book content, Playback
/// controls. An audiobook always shows the plain text area.
///
/// It also answers the switching command (Option-Command-R) and the View
/// menu's Show Text As. A switch moves VoiceOver into the new text only if it
/// was in the old one, so focus never stays on a view that has gone, and
/// never leaves a button for the text; when the text is hidden from under
/// it, focus goes to Play.
///
/// And it answers the two commands that move focus on purpose (FR78's
/// phase 1): Control-Tab, between the text and Play, and Go to Spoken
/// Passage.
struct ReaderBookContent: View {
    /// The reader, read when a command arrives and handed to the text
    /// shown; not observed, since each text observes what it needs.
    let viewModel: ReaderViewModel
    /// The settings, observed so every open reader follows a switch at once.
    @ObservedObject private var settingsViewModel: SettingsViewModel
    /// Whether the text a switch is about to show takes focus, because the
    /// text it replaces had it.
    @State private var newTextTakesFocus = false
    /// Whether the plain text is hidden from VoiceOver, for the moment in
    /// which Control-Tab takes it from there to Play (B249). It is this
    /// reader's own: another window's text stays where it is.
    @State private var plainTextIsHidden = false

    /// The book content of `viewModel`'s reader.
    init(viewModel: ReaderViewModel) {
        self.viewModel = viewModel
        self.settingsViewModel = viewModel.settingsViewModel
    }

    /// What this reader shows for the choice in force.
    private var shownMode: BookContentMode {
        settingsViewModel.bookContentMode.shown(forAudiobook: viewModel.isAudioBook)
    }

    var body: some View {
        content
            .onWindowCommand(.switchBookContent, hostWindow: viewModel.hostWindow) { switchContent() }
            // View > Show Text As: the way the menu chose.
            .onReceive(NotificationCenter.default.publisher(for: .showBookContentAs)) { notification in
                guard viewModel.acceptsCommand(notification),
                      let raw = notification.userInfo?[BookContentMode.userInfoKey] as? String,
                      let mode = BookContentMode(rawValue: raw) else { return }
                show(mode)
            }
            // Control-Tab: between the text and Play.
            .onWindowCommand(.moveBetweenContentAndControls, hostWindow: viewModel.hostWindow) {
                moveBetweenContentAndControls()
            }
            // Navigate > Go to Spoken Passage.
            .onWindowCommand(.goToSpokenPassage, hostWindow: viewModel.hostWindow) { viewModel.goToSpokenPassage() }
    }

    /// The text shown.
    @ViewBuilder
    private var content: some View {
        switch shownMode {
        case .plain:
            plainText
        case .formatted:
            #if os(macOS)
            FormattedTextArea(viewModel: viewModel, takesFocus: newTextTakesFocus)
                .onAppear { newTextTakesFocus = false }
            #else
            // The iPhone's reader has a screen of its own, whose formatted
            // text is `PhoneFormattedText`; it never draws this view.
            plainText
            #endif
        case .hidden:
            Spacer()
        }
    }

    /// The plain text area, which takes VoiceOver when a switch from
    /// formatted text owes it.
    private var plainText: some View {
        ReaderTextArea(viewModel: viewModel)
            .accessibilityHidden(plainTextIsHidden)
            .onAppear {
                // A text that comes back from a switch is there for VoiceOver.
                plainTextIsHidden = false
                guard newTextTakesFocus else { return }
                newTextTakesFocus = false
                // On the next turn, when the area is in the window's tree.
                DispatchQueue.main.async { bringVoiceOverToPlainText() }
            }
    }

    /// Shows the book's text the other way, and says which: Formatted Text
    /// from Plain Text or Hidden, Plain Text from Formatted Text. An
    /// audiobook's text stays plain, and the command says so.
    private func switchContent() {
        guard !viewModel.isAudioBook else {
            VoiceOverAnnouncer.announce(BookContentWording.plainText, from: viewModel.hostWindow)
            return
        }
        let new = settingsViewModel.bookContentMode.switched
        show(new)
        // The name of the text now shown: the switch never hides the text.
        VoiceOverAnnouncer.announce(BookContentWording.value(for: new), from: viewModel.hostWindow)
    }

    /// Shows the book's text as `mode`, saying nothing: the switching key
    /// says the new text's name itself, and VoiceOver reads the menu's item.
    /// The new text takes focus only if the old one had it, and focus that
    /// was in a text now hidden goes to Play. An audiobook's text stays
    /// plain, whatever is asked.
    private func show(_ mode: BookContentMode) {
        guard !viewModel.isAudioBook, mode != settingsViewModel.bookContentMode else { return }
        let hadFocus = focusIsInContent
        newTextTakesFocus = hadFocus && mode != .hidden
        settingsViewModel.bookContentMode = mode
        if hadFocus, mode == .hidden { moveFocusToControls() }
    }

    /// Whether keyboard focus, or VoiceOver's cursor, is in the text shown.
    private var focusIsInContent: Bool {
        #if os(macOS)
        // Control-Tab has left the text, though VoiceOver can be on it until
        // the keyboard goes to Play: pressed again, it goes back in.
        if let window = viewModel.hostWindow, VoiceOverLanding.shared.isLeavingText(in: window) { return false }
        #endif
        switch shownMode {
        case .plain: return ReaderTextArea.holdsVoiceOver(of: viewModel)
        // A focus that waits for a loading page counts: the person asked
        // for focus in the text (B57).
        case .formatted: return viewModel.formattedText.map { $0.focusIsInView() || $0.owesFocus } ?? false
        case .hidden: return false
        }
    }

    /// Brings VoiceOver to the plain text, by the app's own request. SwiftUI's
    /// focus state brought it too, and had it say "1 updated item" (B243). An
    /// open panel that it comes from is hidden from it meanwhile (B355).
    private func bringVoiceOverToPlainText() {
        #if os(macOS)
        guard let window = viewModel.hostWindow else { return }
        let landing = VoiceOverLanding.shared, panel = JumpFieldPanel.accessibilityID
        var hidesPanel: VoiceOverLanding.PlaceHider?
        if landing.isInside(panel, in: window) || VoiceOverLanding.keyboardIsInside(panel, in: window) {
            hidesPanel = { viewModel.jumpPanelIsHidden = $0 }
        }
        landing.move(toElement: ReaderTextArea.accessibilityID, in: window, hidesPanel: hidesPanel)
        #endif
    }

    /// Control-Tab (`ShortcutAction.moveBetweenContentAndControls`): from
    /// the text to Play, and from anywhere else into the text, by
    /// `BookContentMode.move(focusIsInContent:)`. Into formatted text, focus
    /// goes to the paragraph it was last on there, or the one being spoken.
    /// With the text hidden it says so, and focus stays.
    private func moveBetweenContentAndControls() {
        let move = shownMode.move(focusIsInContent: focusIsInContent)
        #if os(macOS)
        // In a book that has just opened, VoiceOver can still be on its way
        // to Play, and the keyboard with it: the listener goes elsewhere.
        if move != .sayHidden, let window = viewModel.hostWindow { VoiceOverLanding.shared.listenerActed(in: window) }
        #endif
        switch move {
        case .toControls:
            moveFocusToControls()
        case .intoFormattedText:
            viewModel.formattedText?.focusLastOrSpokenBlock()
        case .intoPlainText:
            bringVoiceOverToPlainText()
        case .sayHidden:
            VoiceOverAnnouncer.announce(BookContentWording.contentIsHidden, from: viewModel.hostWindow)
        }
    }

    /// Puts keyboard focus, and VoiceOver, on the reader's Play button.
    private func moveFocusToControls() {
        // A focus still waiting for a loading page would pull focus back.
        viewModel.formattedText?.focusWentElsewhere()
        #if os(macOS)
        guard let window = viewModel.hostWindow else { return }
        var hidesText: VoiceOverLanding.PlaceHider?
        if shownMode == .plain { hidesText = { plainTextIsHidden = $0 } }
        ReaderControlsFocus.place(in: window, hidesText: hidesText)
        #endif
    }
}

/// The book's text, in a scroll area VoiceOver calls "Book content", where
/// VoiceOver and a braille display read its words whole.
///
/// The label names the scroll area, never the text (TODO A11). On the text
/// it became the text's value in place of its words: while the book
/// played, VoiceOver read "Book content" and nothing of the book; while it
/// was paused, when the text can be selected, the value said "Book
/// content" while the characters were the book's, and VoiceOver showed as
/// many of them as the label has, twelve: "Where did th".
///
/// Only a window of text around the current position is drawn. The full
/// chapter text lives in the model for TTS; rendering hundreds of thousands
/// of characters in a SwiftUI Text view freezes the main thread.
struct ReaderTextArea: View {
    @ObservedObject var viewModel: ReaderViewModel

    /// What VoiceOver calls the scroll area holding the book's text.
    nonisolated static var accessibilityLabel: String {
        // Translators: VoiceOver label of the reader's scrolling book text area.
        InterfaceText.line("readerTextArea.accessibilityLabel", "Book content")
    }

    /// The scroll area's accessibility identifier, by which VoiceOver is known to be in the text and is brought to it.
    nonisolated static let accessibilityID = "book-plain-text"

    /// Whether VoiceOver is in the plain text of `reader`'s window. It lands
    /// on the text inside the scroll area, never on the area itself, so
    /// whether the area has it was always answered no, and Control-Tab never
    /// led to Play (B249).
    static func holdsVoiceOver(of reader: ReaderViewModel) -> Bool {
        #if os(macOS)
        return reader.hostWindow.map { VoiceOverLanding.shared.isInside(accessibilityID, in: $0) } ?? false
        #else
        return false
        #endif
    }

    /// How long the area has a jump's sentence before its name once VoiceOver
    /// is there, in seconds: it asks for the name as it lands.
    static let sentenceStay: TimeInterval = 2

    /// Takes VoiceOver back into the plain text of `reader`'s window, from a
    /// panel that closes there (B291).
    ///
    /// `sentence` tells where a jump has led. VoiceOver hears it before the
    /// area's name, which it says as it comes there, and then reads the text.
    /// Announced, it would be cut off by that name, or would cut the text off,
    /// or wait until VoiceOver has read all of it (B343).
    static func takeBackVoiceOver(of reader: ReaderViewModel, saying sentence: String? = nil) {
        #if os(macOS)
        guard let window = reader.hostWindow else { return }
        reader.plainTextSentence = sentence
        VoiceOverLanding.shared.comeBack(from: JumpFieldPanel.accessibilityID, into: accessibilityID, in: window)
        guard let sentence else { return }
        let isComing = VoiceOverLanding.shared.whenArrived(in: window) { [weak reader] isThere in
            guard let reader else { return }
            if !isThere { reader.announceToVoiceOverAfterCurrentSpeech(sentence) }
            DispatchQueue.main.asyncAfter(deadline: .now() + (isThere ? sentenceStay : 0)) {
                if reader.plainTextSentence == sentence { reader.plainTextSentence = nil }
            }
        }
        guard !isComing else { return }
        // The listener has gone on to somewhere else meanwhile.
        reader.plainTextSentence = nil
        reader.announceToVoiceOver(sentence)
        #endif
    }

    /// The area's name, after a jump's sentence while there is one.
    private var spokenName: String {
        [viewModel.plainTextSentence, Self.accessibilityLabel].compactMap(\.self).joined(separator: " ")
    }

    var body: some View {
        let _ = ViewBodyCounter.record("ReaderTextArea")
        ScrollView {
            if let content = viewModel.content,
               viewModel.displayChapterIndex < content.chapters.count {
                if viewModel.isPlaybackActivelyAdvancing {
                    // Keep selection disabled while the playback window is
                    // still capable of moving. A constantly replaced
                    // selectable Text view was the most likely trigger for
                    // the huge VoiceOver/AppKit memory spike during live
                    // playback.
                    visibleText
                        .textSelection(.disabled)
                } else {
                    selectableText
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel(spokenName)
        .accessibilityIdentifier(Self.accessibilityID)
    }

    /// The paused reader's text, which can be selected and copied.
    ///
    /// On macOS 27 a selectable text gives VoiceOver an outer text holding a
    /// copy of its words as a child, and names that copy in its navigation
    /// order, so VoiceOver moved to the book's words twice (train 1202-0423).
    /// There VoiceOver is given one plain text with the same words in its
    /// place, read by its value, whole, as the playing reader's text always
    /// has been; the text on screen can still be selected. Earlier macOS keep
    /// the selectable text as it was.
    @ViewBuilder
    private var selectableText: some View {
        #if os(macOS)
        if #available(macOS 27, *) {
            visibleText
                .textSelection(.enabled)
                .accessibilityRepresentation {
                    Text(viewModel.displayVisibleTextWindow)
                }
        } else {
            visibleText
                .textSelection(.enabled)
        }
        #else
        visibleText
            .textSelection(.enabled)
        #endif
    }

    /// The reading direction of `viewModel`'s currently displayed chapter:
    /// right-to-left when the book's declared language is RTL, or when an
    /// untagged chapter opens with an RTL letter; left-to-right otherwise,
    /// independent of the interface language and of where the visible text
    /// window currently sits inside the chapter.
    static func bookLayoutDirection(for viewModel: ReaderViewModel) -> LayoutDirection {
        let chapterText: String
        if let content = viewModel.content, content.chapters.indices.contains(viewModel.displayChapterIndex) {
            chapterText = content.transcript?.chapterText(viewModel.displayChapterIndex)
                ?? content.chapters[viewModel.displayChapterIndex].text
        } else {
            chapterText = viewModel.displayVisibleTextWindow
        }
        return bookLayoutDirection(language: ExportBookDetails(viewModel.book).knownLanguage, chapterText: chapterText)
    }

    /// The reading direction of a chapter in `language` (nil when untagged)
    /// whose whole text is `chapterText`.
    static func bookLayoutDirection(language: String?, chapterText: String) -> LayoutDirection {
        ExportTextDirection.isRightToLeft(language: language, chapterText: chapterText) ? .rightToLeft : .leftToRight
    }

    /// The window of text around the current position, laid out across the
    /// area's width in the book's own reading direction.
    private var visibleText: some View {
        Text(viewModel.displayVisibleTextWindow)
            .font(.body)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, Self.bookLayoutDirection(for: viewModel))
    }
}

/// A problem met after the book has loaded, such as a chapter whose audio
/// cannot be played or could not be got from the cloud, shown as an alert
/// over the reader, which stays usable behind it. Return chooses the
/// default button, Retry (Try Again for the cloud) or OK, and Escape
/// cancels.
struct ReaderErrorAlert: ViewModifier {
    /// The reader whose error the alert shows, observed so the alert comes
    /// and goes with it.
    @ObservedObject var viewModel: ReaderViewModel

    func body(content: Content) -> some View {
        content.alert(
            viewModel.errorAlert?.title ?? "",
            isPresented: isPresented,
            presenting: viewModel.errorAlert
        ) { alert in
            if alert.offersRetry {
                Button(alert.retryTitle) {
                    // SwiftUI closes the alert around this action. Retrying
                    // on the next turn of the main queue lets a retry that
                    // fails again present a fresh alert, rather than having
                    // the closing alert clear its message.
                    DispatchQueue.main.async { viewModel.retryAudioPlayback() }
                }
                Button(CommonWording.cancel, role: .cancel) {}
            } else {
                Button(CommonWording.ok, role: .cancel) {}
            }
        } message: { alert in
            Text(alert.message)
        }
    }

    /// Whether the error alert is showing: while the reader has an error to
    /// show over its content. Closing the alert by any button, or with
    /// Escape, forgets the error.
    private var isPresented: Binding<Bool> {
        Binding(
            get: { viewModel.errorAlert != nil },
            set: { isPresented in
                if !isPresented {
                    viewModel.dismissErrorAlert()
                }
            }
        )
    }
}

/// The question about a scan's pages as its book opens (B225, FU98). Return
/// presses the first button, and Escape the one that changes nothing.
struct ReaderScanQuestionAlert: ViewModifier {
    /// The reader that asks, observed so the alert comes and goes with its question.
    @ObservedObject var viewModel: ReaderViewModel

    func body(content: Content) -> some View {
        content.alert(
            viewModel.scanQuestion.map(ScanReadingWording.title(of:)) ?? "",
            isPresented: Binding(get: { viewModel.scanQuestion != nil }, set: { if !$0 { viewModel.scanQuestion = nil } }),
            presenting: viewModel.scanQuestion
        ) { question in
            ScanQuestionButtons(question: question, reader: viewModel)
        } message: { question in
            Text(ScanReadingWording.message(of: question, bookTitle: viewModel.book.title))
        }
    }
}

/// The reader's panels, each presented as a sheet over the reader while
/// `panels` says it shows. The reader is observed, as the reader view
/// observed it when it presented them itself, so a sheet that is showing
/// is made again with what the reader holds now.
struct ReaderPanelSheets: ViewModifier {
    @ObservedObject var viewModel: ReaderViewModel
    @Binding var panels: ReaderPanels

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $panels.headings) {
                HeadingNavigatorView(viewModel: viewModel)
            }
            .sheet(isPresented: $panels.bookmarks) {
                BookmarkPanelView(viewModel: viewModel)
            }
            .sheet(isPresented: $panels.sleepTimer) {
                sleepTimerSheet
            }
            .sheet(isPresented: $panels.bookSettings) {
                ReaderBookSettingsSheet(viewModel: viewModel)
            }
            // A result of a transcript moves the audio while the sheet closes;
            // where it moved to is said once the sheet has gone and VoiceOver
            // has settled on the reader.
            .sheet(isPresented: $panels.search, onDismiss: { viewModel.announcePendingJump() }) {
                searchSheet
            }
    }

    /// The sleep timer of this reader's window, whose start plays the book
    /// unless it is playing already, and whose Close, or its closing by
    /// itself when Settings say so, closes the sheet.
    private var sleepTimerSheet: some View {
        SleepTimerView.sheet(for: viewModel) {
            panels.sleepTimer = false
        }
    }

    /// Search in the loaded book: a text book's text, or a transcribed
    /// audiobook's transcript, whose results say when they are heard.
    /// Choosing a result moves the reader there and closes the sheet.
    @ViewBuilder
    private var searchSheet: some View {
        if let content = viewModel.content, let corpus = viewModel.searchCorpus {
            // A timed corpus is a transcript, whose results are places in
            // its text, not in the audio's spacing.
            let isTranscript = corpus.timing != nil
            BookSearchView(
                corpus: corpus,
                pages: viewModel.bookPages,
                totalCharacterCount: content.totalCharacterCount,
                totalWordCount: content.totalWordCount,
                currentWPM: viewModel.speechService.wordsPerMinute,
                announce: viewModel.announceToVoiceOver,
                onNavigate: { chapterIndex, charOffset in
                    viewModel.goToSearchResult(
                        chapterIndex: chapterIndex,
                        characterOffset: charOffset,
                        inTranscript: isTranscript
                    )
                    panels.search = false
                }
            )
        }
    }
}

/// The menu commands that open and close the reader's panels: Headings,
/// Bookmarks, Sleep Timer, and Search toggle theirs, and Book Settings opens
/// its own. The reader is read only when a command arrives, so it is not
/// observed.
struct ReaderPanelCommands: ViewModifier {
    /// The reader the panels belong to.
    let viewModel: ReaderViewModel
    @Binding var panels: ReaderPanels
    /// Whether a sheet that is none of the panels covers the reader, asked as a command arrives.
    var isCovered: () -> Bool = { false }

    func body(content: Content) -> some View {
        content
            .onWindowCommand(.showHeadingList, hostWindow: viewModel.hostWindow) { toggle(\.headings) }
            .onWindowCommand(.showBookmarkList, hostWindow: viewModel.hostWindow) { toggle(\.bookmarks) }
            .onWindowCommand(.showSleepTimer, hostWindow: viewModel.hostWindow) { toggle(\.sleepTimer) }
            .onWindowCommand(.searchInBook, hostWindow: viewModel.hostWindow) {
                if viewModel.canSearchText {
                    toggle(\.search)
                } else if viewModel.isAudioBook, viewModel.content != nil {
                    // A loaded audiobook with no transcript text has only
                    // spacing that counts time, which the toolbar offers no
                    // Search for; the menu command says why rather than
                    // staying silent: that it has no transcript, and the
                    // command that makes one, or, for a transcript whose text
                    // is not shown, why not.
                    viewModel.announceNoTextToSearch(
                        hasTranscript: TranscribedBooks.shared.contains(viewModel.book.id)
                    )
                }
            }
            .onWindowCommand(.goBack, hostWindow: viewModel.hostWindow) { viewModel.goBack() }
            // Asking for Book Settings again must never close an editor with unsaved changes.
            .onWindowCommand(.showBookInfo, hostWindow: viewModel.hostWindow) { panels.bookSettings = true }
    }

    /// Closes `panel` or opens it (`ReaderPanels.toggle`), unless one of the
    /// transcription dialogs covers the reader: the panel would come up only
    /// once that had closed.
    private func toggle(_ panel: WritableKeyPath<ReaderPanels, Bool>) {
        guard !isCovered() else { return }
        panels.toggle(panel)
    }
}

// MARK: - Cloud Download (FR02)

/// What a reader window shows in place of its book while it gets the book
/// from the cloud (FR02): the download under way, whose progress bar
/// VoiceOver lands on, or why the book isn't ready and what can be done.
/// Every value is spoken as well as shown, and every button is labelled and
/// reachable from the keyboard. The buttons' Return and Escape stay theirs,
/// whatever shortcut has them elsewhere (B143).
struct ReaderCloudPhaseView: View {
    /// What the view's buttons do.
    struct Actions {
        /// Cancel: stops waiting for the download.
        let cancel: () -> Void
        /// Download: downloads the book again after a cancel.
        let download: () -> Void
        /// Try Again: opens the book afresh.
        let tryAgain: () -> Void
        /// Close: closes the reader's window.
        let close: () -> Void
    }

    let phase: ReaderCloudPhase
    /// The book's title.
    let title: String
    /// The sync service holding the library, when known.
    let provider: CloudProvider?
    let actions: Actions

    var body: some View {
        Group {
            switch phase {
            case .downloading(let download):
                ReaderDownloadProgressView(download: download, title: title, onCancel: actions.cancel)
            case .notDownloaded:
                ReaderCloudMessageView(
                    symbol: "icloud.and.arrow.down",
                    message: ReaderCloudWording.notDownloaded(title: title),
                    primaryTitle: ReaderViewWording.downloadTitle,
                    primaryHint: ReaderViewWording.downloadHint,
                    onPrimary: actions.download,
                    onClose: actions.close
                )
            case .failed(let failure):
                ReaderCloudMessageView(
                    symbol: "exclamationmark.icloud",
                    message: ReaderCloudWording.message(for: failure, title: title, provider: provider),
                    primaryTitle: ReaderViewWording.tryAgainTitle,
                    primaryHint: ReaderViewWording.tryAgainHint,
                    onPrimary: actions.tryAgain,
                    onClose: actions.close
                )
            case .waitingForSync:
                ReaderCloudMessageView(
                    symbol: "arrow.clockwise.icloud",
                    message: ReaderCloudWording.waitingForSync(title: title, provider: provider),
                    primaryTitle: ReaderViewWording.tryAgainTitle,
                    primaryHint: ReaderViewWording.lookAgainHint,
                    onPrimary: actions.tryAgain,
                    onClose: actions.close
                )
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A download under way: the heading "Downloading <title>", where it comes
/// from, a progress bar labelled "Download progress" whose value says how
/// far it has got, and Cancel (Escape). VoiceOver moves to the progress bar
/// when the view appears.
struct ReaderDownloadProgressView: View {
    let download: ReaderDownload
    /// The book's title.
    let title: String
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text(ReaderCloudWording.heading(title: title))
                .font(.title2)
                .fontWeight(.bold)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(ReaderCloudWording.source(provider: download.provider, chapterNumber: download.chapterNumber))
                .foregroundColor(.secondary)

            // The time waited steps every few seconds, so a value read by
            // VoiceOver or shown on a braille display does not churn.
            TimelineView(.periodic(from: download.startedAt, by: ReaderCloudWording.elapsedStep)) { context in
                let elapsed = ReaderCloudWording.elapsed(since: download.startedAt, at: context.date)
                VStack(spacing: 6) {
                    // One progress view, with no value while there is no
                    // percentage, so it stays the same element for
                    // VoiceOver whether or not it shows one.
                    ProgressView(value: ReaderCloudWording.fraction(of: download))
                        .progressViewStyle(.linear)
                        .accessibilityLabel(ReaderCloudWording.progressLabel)
                        .accessibilityValue(ReaderCloudWording.progressValue(of: download, elapsed: elapsed, spoken: true))
                        .modifier(InitialVoiceOverFocusModifier(isTarget: true))
                    // The bar's value, shown; VoiceOver hears it on the bar.
                    Text(ReaderCloudWording.progressValue(of: download, elapsed: elapsed, spoken: false))
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundColor(.secondary)
                        .accessibilityHidden(true)
                }
            }

            Button(CommonWording.cancel, action: onCancel)
                .keyboardShortcut(.cancelAction)
                .accessibilityHint(ReaderViewWording.cancelDownloadHint)
        }
        .frame(maxWidth: 420)
        .keepsWindowKeys(KeyBinding.cancelButtonKeys)
    }
}

/// Why a book isn't ready to read: the reason, which VoiceOver moves to,
/// and a button to try once more (Return) beside Close.
struct ReaderCloudMessageView: View {
    /// The SF Symbol above the message; hidden from VoiceOver.
    let symbol: String
    /// What happened, shown and spoken.
    let message: String
    /// The title of the button that tries again.
    let primaryTitle: String
    /// What that button does, as VoiceOver hints it.
    let primaryHint: String
    let onPrimary: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.largeTitle)
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .modifier(InitialVoiceOverFocusModifier(isTarget: true))
            HStack(spacing: 12) {
                Button(CommonWording.close, action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityHint(ReaderViewWording.closeWindowHint)
                Button(primaryTitle, action: onPrimary)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityHint(primaryHint)
            }
        }
        .frame(maxWidth: 420)
        .keepsWindowKeys(KeyBinding.buttonKeys)
    }
}

// MARK: - Book Settings Bar

/// The strip above the reader text showing progress, the page (PG03, for a
/// book with pages, while the setting that shows it is on), time-remaining,
/// total time, and (when active) the sleep timer. The percent, page, and
/// time-remaining labels are buttons — clicking one expands a collapsible
/// jump panel below the bar with a field for jumping to a specific point
/// (`ReaderJumpPanels.swift`). The "Total" label and the sleep timer
/// indicator are non-interactive (no jump UI; that would just duplicate the
/// percent / time-remaining flows). Go to Page… opens the page panel even
/// while the page button is not drawn.
struct BookInfoBar: View {
    @ObservedObject var viewModel: ReaderViewModel
    /// The settings, observed so the time left and the total follow the
    /// setting that names their speed beside them at once (P08).
    @ObservedObject private var settingsViewModel: SettingsViewModel

    /// The status row of `viewModel`'s reader.
    init(viewModel: ReaderViewModel) {
        self.viewModel = viewModel
        self.settingsViewModel = viewModel.settingsViewModel
    }

    /// Mutually-exclusive expansion state — clicking percent collapses
    /// any open time or page panel and vice-versa, so the bar never grows by
    /// two panel-heights at once. Nil means everything collapsed.
    @State private var expandedPanel: ExpandedPanel?

    enum ExpandedPanel {
        case percent
        case page
        case time
    }

    /// Takes VoiceOver back to where it was as the open panel was asked for
    /// (B291).
    @State private var wayBack: WayBack?

    /// Takes VoiceOver somewhere as the open panel closes. After a jump it has
    /// `sentence` said, which tells where that has led, so that the landing
    /// doesn't cut it off (B343); nil without a jump.
    typealias WayBack = @MainActor (_ sentence: String?) -> Void

    var body: some View {
        let _ = ViewBodyCounter.record("BookInfoBar")
        VStack(spacing: 0) {
            statusRow
            Group {
                if expandedPanel == .percent {
                    JumpToPercentPanel(viewModel: viewModel, onJump: { closePanel(saying: $0) }, onCancel: { closePanel() })
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else if expandedPanel == .page {
                    // Shown whether or not the page button is drawn, so Go to
                    // Page… works with the setting that shows the page off.
                    JumpToPagePanel(
                        viewModel: viewModel,
                        focusRequests: viewModel.goToPageRequests,
                        onJump: { closePanel(saying: $0) },
                        onCancel: { closePanel() }
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                } else if expandedPanel == .time {
                    JumpToTimePanel(viewModel: viewModel, onJump: { closePanel(saying: $0) }, onCancel: { closePanel() })
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .accessibilityHidden(viewModel.jumpPanelIsHidden)
        }
        .background(Color.secondary.opacity(0.08))
        .accessibilityElement(children: .contain)
        // Go to Page… (PG03): opens the page panel, and never closes it; a
        // request made while it is open puts the keyboard back in its field.
        .onChange(of: viewModel.goToPageRequests) { _, _ in openPanel(.page) }
        // A book that no longer has pages to move by has no page panel to
        // leave open.
        .onChange(of: viewModel.hasSeveralPages) { _, hasSeveralPages in
            if !hasSeveralPages && expandedPanel == .page { expandedPanel = nil }
        }
    }

    /// Opens `panel`, in place of another that is open.
    private func openPanel(_ panel: ExpandedPanel) {
        // Asked for from inside an open panel, whose field is about to go,
        // the way back is still that panel's.
        if expandedPanel == nil || voiceOverHasLeftPanel || isInFormattedText { wayBack = wayBackToHere }
        // VoiceOver is wanted in the panel now, though it may just have left.
        viewModel.jumpPanelIsHidden = false
        withAnimation(.easeInOut(duration: 0.15)) { expandedPanel = panel }
    }

    /// The open panel closes, without a jump or after one that has `sentence`
    /// to say. VoiceOver goes back to where the listener asked for it, or stays
    /// where they have taken it meanwhile, out of the panel (B354).
    private func closePanel(saying sentence: String? = nil) {
        // Chosen while the panel is still there, and may have the keyboard.
        let way = wayToStay ?? wayBack
        expandedPanel = nil
        if let way { way(sentence) } else if let sentence { viewModel.announceToVoiceOver(sentence) }
    }

    /// The way back to where the listener is now. In formatted text a jump
    /// takes VoiceOver to the page's first paragraph, and Cancel to the one it
    /// came from. Plain text is one element, which begins at the reading
    /// position in both cases. Anywhere else it is the element VoiceOver is
    /// on, such as the button that opens the panel, or Play as Go to Page's
    /// key is pressed. Nil while nothing is known of VoiceOver.
    private var wayBackToHere: WayBack? {
        let reader = viewModel
        if isInFormattedText {
            return { sentence in
                if let sentence { reader.returnIntoText(saying: sentence) } else { reader.formattedText?.focusLastOrSpokenBlock() }
            }
        }
        if ReaderTextArea.holdsVoiceOver(of: reader) {
            return { ReaderTextArea.takeBackVoiceOver(of: reader, saying: $0) }
        }
        #if os(macOS)
        guard let window = reader.hostWindow, let element = VoiceOverLanding.shared.element(in: window) else { return nil }
        return { [weak element] sentence in
            var isComing = false
            if let element, let window = reader.hostWindow {
                VoiceOverLanding.shared.comeBack(from: JumpFieldPanel.accessibilityID, to: element, in: window)
                // The control's name first, then where the jump has led.
                if let sentence {
                    isComing = VoiceOverLanding.shared.whenArrived(in: window) { _ in reader.announceToVoiceOverAfterCurrentSpeech(sentence) }
                }
            }
            if let sentence, !isComing { reader.announceToVoiceOver(sentence) }
        }
        #else
        return nil
        #endif
    }

    /// Whether the listener is in the formatted text, by the keyboard or, where
    /// that has stayed in an open panel, by VoiceOver.
    private var isInFormattedText: Bool {
        guard let text = viewModel.formattedText else { return false }
        #if os(macOS)
        return text.holdsListener || FormattedTextView.holdsVoiceOver(text.webView)
        #else
        return text.holdsListener
        #endif
    }

    /// Whether VoiceOver is out of the open panel: where the listener has taken
    /// it, or still where it was as they asked for the panel.
    private var voiceOverHasLeftPanel: Bool {
        #if os(macOS)
        return viewModel.hostWindow.map { VoiceOverLanding.shared.isOutside(JumpFieldPanel.accessibilityID, in: $0) } ?? false
        #else
        return false
        #endif
    }

    /// The way for VoiceOver to stay where it is, out of the open panel; nil
    /// while it is in there, or nothing is known of it.
    ///
    /// On a control nothing needs to be done: the keyboard has come along. A
    /// text can't have it. It stays in the panel then, and as the panel goes,
    /// VoiceOver would go with it to the window's toolbar, so it is asked for
    /// where it is (B354).
    private var wayToStay: WayBack? {
        #if os(macOS)
        guard let window = viewModel.hostWindow, voiceOverHasLeftPanel else { return nil }
        guard VoiceOverLanding.keyboardIsInside(JumpFieldPanel.accessibilityID, in: window) else {
            return { [viewModel] sentence in
                if let sentence { viewModel.announceToVoiceOver(sentence) }
            }
        }
        return wayBackToHere
        #else
        return nil
        #endif
    }

    /// The status row — percent / time-remaining / total / sleep
    /// timer. The first two are buttons; the rest are read-only.
    private var statusRow: some View {
        HStack(spacing: 16) {
            // Progress percentage — click to open jump-to-percent
            Button {
                togglePanel(.percent)
            } label: {
                Label {
                    Text(viewModel.displayFormattedPercentComplete)
                } icon: {
                    Image(systemName: "chart.bar.fill")
                        .foregroundColor(.blue)
                }
                .font(.caption)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(ReaderViewWording.throughTheBook(percent: viewModel.displayFormattedPercentComplete))
            .accessibilityHint(percentButtonHint)

            // The page — click to open jump-to-page (PG03). Drawn for a book
            // with more than one page while the setting that shows it is on.
            if settingsViewModel.showsPageInReader && viewModel.hasSeveralPages {
                Button {
                    togglePanel(.page)
                } label: {
                    Label {
                        Text(viewModel.displayPagePosition.label)
                    } icon: {
                        Image(systemName: "doc.text")
                            .foregroundColor(.purple)
                    }
                    .font(.caption)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(viewModel.displayPagePosition.label)
                .accessibilityHint(pageButtonHint)
            }

            // Time remaining — click to open jump-to-time. With the setting
            // on, it and the total name the speed they count at (P08).
            Button {
                togglePanel(.time)
            } label: {
                Label {
                    Text(ReaderTimeWording.timeLeftShown(viewModel.displayFormattedTimeRemaining, namedSpeed))
                } icon: {
                    Image(systemName: "clock")
                        .foregroundColor(.green)
                }
                .font(.caption)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(ReaderTimeWording.timeLeftSpoken(viewModel.displayTimeRemaining, namedSpeed))
            .accessibilityHint(timeButtonHint)

            // Total book time — non-interactive
            Label {
                Text(ReaderTimeWording.totalShown(viewModel.formattedTotalTime, namedSpeed))
            } icon: {
                Image(systemName: "book.closed")
                    .foregroundColor(.secondary)
            }
            .font(.caption)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(ReaderTimeWording.totalSpoken(viewModel.totalEstimatedTime, namedSpeed))

            Spacer()

            // Sleep timer status — non-interactive (managed via the
            // sleep timer sheet; clicking it would duplicate that flow).
            // The label observes the timer itself, so it moves each second
            // whether or not the reader publishes (`SleepTimerStatusLabel`).
            SleepTimerStatusLabel(timer: viewModel.sleepTimerService) { timer in
                Label {
                    Text(timer.formattedRemaining)
                } icon: {
                    Image(systemName: "moon.fill")
                        .foregroundColor(.orange)
                }
                .font(.caption)
                .foregroundColor(.orange)
                .accessibilityElement(children: .combine)
                // "Sleep timer: 4:59 remaining", or where a timer set for
                // a place in the book stops playback. The label holds the
                // time, so there is no value to read it again (TODO A10).
                .accessibilityLabel(timer.spokenLabel)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    /// The speed the time left and the total name beside them, or nil while
    /// the setting is off (`ReaderViewModel.namedListeningSpeed`).
    private var namedSpeed: ReaderTimeWording.ListeningSpeed? {
        viewModel.namedListeningSpeed
    }

    /// Opens `panel`, with a small animation, or closes it if it is open, at
    /// once, as Cancel does: a field that fades out would take VoiceOver along
    /// after it had been asked to stay.
    private func togglePanel(_ panel: ExpandedPanel) {
        if expandedPanel == panel { closePanel() } else { openPanel(panel) }
    }

    /// VoiceOver hint for the percent button. Three states — closed,
    /// percent already open, the OTHER (time) panel open — each with a
    /// distinct sentence so the user always hears what activating the
    /// button will actually do. Previously the "open / hide" wording
    /// alone left the cross-switch case ambiguous: focusing the
    /// percent button while the time panel was open would say "Opens
    /// jump-to-percent" without acknowledging the side effect of
    /// closing the time panel.
    private var percentButtonHint: String {
        switch expandedPanel {
        case nil: return ReaderViewWording.openPercentHint
        case .percent: return ReaderViewWording.hidePercentHint
        case .page, .time: return ReaderViewWording.switchPercentHint
        }
    }

    /// Same three-state pattern as `percentButtonHint`, mirrored for
    /// the time button.
    private var timeButtonHint: String {
        switch expandedPanel {
        case nil: return ReaderViewWording.openTimeHint
        case .time: return ReaderViewWording.hideTimeHint
        case .percent, .page: return ReaderViewWording.switchTimeHint
        }
    }

    /// Same three-state pattern, mirrored for the page button (PG03).
    private var pageButtonHint: String {
        switch expandedPanel {
        case nil: return ReaderPageWording.openHint
        case .page: return ReaderPageWording.hideHint
        case .percent, .time: return ReaderPageWording.switchHint
        }
    }
}

// MARK: - Wording

/// The words of the reader's own screen that no other wording type holds: the
/// toolbar's buttons, the loading and failure views, the cloud views' buttons,
/// the voice's controls in Book Settings, and the status row.
enum ReaderViewWording {
    // MARK: Loading and failing

    /// The words beside the spinner while a book loads.
    static var loadingBook: String {
        // Translators: Text beside reader loading spinner.
        InterfaceText.line("readerView.loadingBook", "Loading book...")
    }
    /// What VoiceOver says for the spinner while a book loads.
    static func loading(title: String) -> String {
        // Translators: VoiceOver label of reader loading spinner. %@: book title.
        InterfaceText.line("readerView.loading", "Loading \(title)")
    }
    /// The heading of the view shown when a book could not be loaded.
    static var failedToLoad: String {
        // Translators: Heading when a book fails to load; reason follows.
        InterfaceText.line("readerView.failedToLoad", "Failed to load book")
    }

    // MARK: Cloud views

    /// The button that downloads a book that is only in the cloud.
    static var downloadTitle: String {
        // Translators: Reader button downloading cloud-only book; command downloading/retrying feed item. Title case.
        InterfaceText.line("common.download", "Download")
    }
    /// That button's hint.
    static var downloadHint: String {
        // Translators: Hint of Download button in reader for a cloud-only book.
        InterfaceText.line("readerView.downloadHint", "Downloads the book again")
    }
    /// The button that tries to get a book again.
    static var tryAgainTitle: String {
        // Translators: Button retrying index read (name cited in text), cloud download, or library folder check.
        InterfaceText.line("common.tryAgain", "Try Again")
    }
    /// The hint of Try Again after a failure.
    static var tryAgainHint: String {
        // Translators: Hint of Try Again button in reader after cloud download failed.
        InterfaceText.line("readerView.tryAgainHint", "Tries to get the book again")
    }
    /// The hint of Try Again while the cloud has not yet synced the book.
    static var lookAgainHint: String {
        // Translators: Hint of Try Again button in reader for an unsynced cloud book.
        InterfaceText.line("readerView.lookAgainHint", "Looks for the book again")
    }
    /// The hint of Cancel while a book downloads.
    static var cancelDownloadHint: String {
        // Translators: Hint of Cancel button in reader while a book downloads.
        InterfaceText.line("readerView.cancelDownloadHint", "Stops waiting for the download")
    }
    /// The hint of Close in the reader's view for a book that is not ready.
    static var closeWindowHint: String {
        // Translators: Hint of Close button in reader when a book is not ready.
        InterfaceText.line("readerView.closeWindowHint", "Closes this book's window")
    }

    // MARK: Dialogs

    /// Why Export… or a transcription command opens nothing while another
    /// of the reader's dialogs is open.
    static var closeThisFirst: String {
        // Translators: Spoken when a menu command can't open its dialog because another dialog is open. "this": the open dialog.
        InterfaceText.line("readerView.closeThisFirst", "Close this first.")
    }

    // MARK: Toolbar

    /// The Return button's title.
    static var returnTitle: String {
        // Translators: Reader toolbar button returning to position before browsing.
        InterfaceText.line("readerView.returnTitle", "Return")
    }
    /// What VoiceOver calls the Return button.
    static var returnSpoken: String {
        // Translators: VoiceOver label of reader toolbar Return button.
        InterfaceText.line("readerView.returnSpoken", "Return to previous reading position")
    }
    /// The Return button's hint.
    static var returnHint: String {
        // Translators: Hint of the reader toolbar's Return button.
        InterfaceText.line("readerView.returnHint", "Go back to where you were before browsing headings or bookmarks")
    }
    /// The Headings button's title.
    static var headingsTitle: String {
        // Translators: Headings sheet title, reader toolbar button, and Export dialog checkbox.
        InterfaceText.line("common.headings", "Headings")
    }
    /// What VoiceOver calls the Headings button.
    static var headingsSpoken: String {
        // Translators: VoiceOver label of reader toolbar Headings button.
        InterfaceText.line("readerView.headingsSpoken", "Show heading navigator")
    }
    /// The Bookmarks button's title.
    static var bookmarksTitle: String {
        // Translators: Bookmarks menu, toolbar button, sheet/rotor title, Export checkbox, shortcut group heading.
        InterfaceText.line("common.bookmarks", "Bookmarks")
    }
    /// What VoiceOver calls the Bookmarks button.
    static var bookmarksSpoken: String {
        // Translators: VoiceOver label of reader toolbar Bookmarks button.
        InterfaceText.line("readerView.bookmarksSpoken", "Show bookmarks")
    }
    /// The Sleep Timer button's title.
    static var sleepTimerTitle: String {
        // Translators: Sleep Timer sheet title, reader toolbar button, and Playback settings group heading.
        InterfaceText.line("common.sleepTimer", "Sleep Timer")
    }
    /// What VoiceOver calls the Sleep Timer button.
    static var sleepTimerSpoken: String {
        // Translators: VoiceOver label of reader toolbar Sleep Timer button.
        InterfaceText.line("readerView.sleepTimerSpoken", "Sleep timer")
    }
    /// The Search button's title.
    static var searchTitle: String {
        // Translators: Button searching Apple's podcast directory; reader toolbar button opening book search.
        InterfaceText.line("common.search", "Search")
    }
    /// What VoiceOver calls the Search button.
    static var searchSpoken: String {
        // Translators: VoiceOver label of reader toolbar Search button.
        InterfaceText.line("readerView.searchSpoken", "Search in book")
    }
    /// The speed caption of a text book: "500 WPM".
    static func wpmCaption(_ wordsPerMinute: Int) -> String {
        // Translators: Reader toolbar speed caption for text books. WPM: words per minute. %lld: count.
        InterfaceText.line("readerView.wpmCaption", "\(number: wordsPerMinute) WPM")
    }
    /// What VoiceOver says for that caption, naming a speed the book has of its own.
    static func wpmSpoken(_ wordsPerMinute: Int, bookSpecific: Bool) -> String {
        bookSpecific
            // Translators: VoiceOver label of toolbar speed caption for per-book speed. %lld: words per minute.
            ? InterfaceText.line("readerView.wpmSpoken", "\(number: wordsPerMinute) words per minute, book-specific speed")
            : PlaybackControlsWording.wordsPerMinute(wordsPerMinute)
    }

    // MARK: Voice and speed

    /// The choice of the languages that shows every one.
    static var allLanguages: String {
        // Translators: Language pop-up/list choice in Voice settings: voices of every language.
        InterfaceText.line("common.all", "All")
    }
    /// What VoiceOver calls the language filter.
    static var languageFilterLabel: String {
        // Translators: VoiceOver label of Book Settings voice language filter menu.
        InterfaceText.line("readerView.languageFilterLabel", "Voice language filter")
    }
    /// The voice menu's title, and the heading of its group.
    static var voiceTitle: String {
        // Translators: Voice Settings tab, voice pop-up/menu title, and group heading.
        InterfaceText.line("common.voice", "Voice")
    }
    /// What VoiceOver calls the voice menu.
    static var selectVoiceLabel: String {
        // Translators: What VoiceOver calls Book Settings' menu of voices.
        InterfaceText.line("readerView.selectVoiceLabel", "Select voice for this book")
    }
    /// The preview button's title.
    static var previewTitle: String {
        // Translators: Button speaking a voice sample in Voice settings and Book Settings.
        InterfaceText.line("common.previewVoice", "Preview Voice")
    }
    /// What VoiceOver calls the preview button.
    static var previewLabel: String {
        // Translators: VoiceOver label of Preview Voice button in Voice settings and Book Settings.
        InterfaceText.line("common.previewSelectedVoice", "Preview selected voice")
    }
    /// The speed caption for an audiobook: "Speed: 1.25x".
    static func speedShown(_ speed: String) -> String {
        // Translators: Caption above audiobook speed slider. %@: speed (1.25x).
        InterfaceText.line("readerView.speedShown", "Speed: \(speed)")
    }
    /// The speed group's heading and the slider's VoiceOver label.
    static var speedTitle: String {
        // Translators: Voice speed slider label (VoiceOver, Export spoken audio) and group heading.
        InterfaceText.line("common.speed", "Speed")
    }
    /// The pitch caption: "Pitch: 1.0".
    static func pitchShown(_ pitch: String) -> String {
        // Translators: Caption above voice or audiobook pitch slider. %@: pitch (1.0x).
        InterfaceText.line("readerView.pitchShown", "Pitch: \(pitch)")
    }
    /// The pitch group's heading, the slider's label, and what VoiceOver calls it.
    static var pitchTitle: String {
        // Translators: Voice pitch slider label (Voice settings, Export spoken audio, Book Settings) and group heading.
        InterfaceText.line("common.pitch", "Pitch")
    }
    /// What VoiceOver calls the end of book menu.
    static var endOfBookLabel: String {
        // Translators: VoiceOver label of per-book end-of-book behavior menu.
        InterfaceText.line("readerView.endOfBookLabel", "End of book behavior for this book")
    }
    /// The button that removes the book's own end of book choice.
    static var useGlobalDefaultTitle: String {
        // Translators: Book Settings button clearing per-book end-of-book choice.
        InterfaceText.line("readerView.useGlobalDefaultTitle", "Use Global Default")
    }
    /// What VoiceOver calls that button.
    static var useGlobalDefaultLabel: String {
        // Translators: VoiceOver label of button clearing per-book end-of-book setting.
        InterfaceText.line("readerView.useGlobalDefaultLabel", "Reset to global end-of-book setting")
    }

    // MARK: Status row

    /// What VoiceOver says for the percent button, "22.9% through the book",
    /// and the full Where Am I? summary, "30 percent through the book".
    static func throughTheBook(percent: String) -> String {
        // Translators: VoiceOver label of percent button and Where Am I? part. %@: percent ("22.9%" or "30 percent").
        InterfaceText.line("readerView.throughTheBook", "\(percent) through the book")
    }
    /// The percent button's hint while no panel is open.
    static var openPercentHint: String {
        // Translators: Hint of reader percent button when no jump panel is open.
        InterfaceText.line("readerView.openPercentHint", "Opens jump to percent controls")
    }
    /// The percent button's hint while the percent panel is open.
    static var hidePercentHint: String {
        // Translators: Hint of reader percent button while jump-to-percent panel is open.
        InterfaceText.line("readerView.hidePercentHint", "Hides jump to percent controls")
    }
    /// The percent button's hint while another jump panel is open.
    static var switchPercentHint: String {
        // Translators: Hint of reader percent button while time or page jump panel is open.
        InterfaceText.line("readerView.switchPercentHint", "Switches to jump to percent controls")
    }
    /// The time button's hint while no panel is open.
    static var openTimeHint: String {
        // Translators: Hint of reader time button when no jump panel is open.
        InterfaceText.line("readerView.openTimeHint", "Opens jump to time controls")
    }
    /// The time button's hint while the time panel is open.
    static var hideTimeHint: String {
        // Translators: Hint of reader time button while jump-to-time panel is open.
        InterfaceText.line("readerView.hideTimeHint", "Hides jump to time controls")
    }
    /// The time button's hint while another jump panel is open.
    static var switchTimeHint: String {
        // Translators: Hint of reader time button while percent or page jump panel is open.
        InterfaceText.line("readerView.switchTimeHint", "Switches to jump to time controls")
    }
}
