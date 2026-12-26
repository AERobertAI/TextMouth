import SwiftUI
import AVFoundation
import TextMouthBase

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
                transcription: transcription
            ))
            .modifier(ReaderErrorAlert(viewModel: viewModel))
            .modifier(ReaderScanQuestionAlert(viewModel: viewModel))
            .modifier(ReaderPanelSheets(viewModel: viewModel, panels: $panels))
            .modifier(ReaderPanelCommands(viewModel: viewModel, panels: $panels))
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
    /// audiobook's), Voice
    /// or Audio Settings, and Book Info panels; and the speed in force.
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
                panels.headings.toggle()
            }

            toolbarButton(ReaderViewWording.bookmarksTitle, systemImage: "bookmark", spokenLabel: ReaderViewWording.bookmarksSpoken) {
                panels.bookmarks.toggle()
            }

            toolbarButton(ReaderViewWording.sleepTimerTitle, systemImage: "moon", spokenLabel: ReaderViewWording.sleepTimerSpoken) {
                panels.sleepTimer.toggle()
            }

            if viewModel.canSearchText {
                toolbarButton(ReaderViewWording.searchTitle, systemImage: "magnifyingglass", spokenLabel: ReaderViewWording.searchSpoken) {
                    panels.search.toggle()
                }
            }

            // The book's own settings: a text book's voice, or an
            // audiobook's audio settings (TODO A11).
            toolbarButton(
                BookSettingsWording.buttonTitle(isAudioBook: viewModel.isAudioBook),
                systemImage: Self.bookSettingsSymbol(isAudioBook: viewModel.isAudioBook),
                spokenLabel: BookSettingsWording.buttonLabel(isAudioBook: viewModel.isAudioBook)
            ) {
                panels.voice.toggle()
            }

            // An episode's or article's Book Info edits nothing (FR11), and
            // the button says so.
            toolbarButton(
                ReaderViewWording.bookInfoTitle,
                systemImage: "info.circle",
                spokenLabel: FeedItemBookInfoWording.readerButtonLabel(readOnly: viewModel.book.hasReadOnlyBookInfo)
            ) {
                panels.bookInfo.toggle()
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

    /// SF Symbol for the toolbar button that opens per-book settings. An
    /// audiobook's Audio Settings show a speed gauge, for the speed they
    /// set first, rather than the voice icon a sighted user would read as
    /// "voice settings".
    static func bookSettingsSymbol(isAudioBook: Bool) -> String {
        isAudioBook ? "gauge.with.needle" : "person.wave.2"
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
    /// The book's info (`ReaderBookInfoSheet`).
    var bookInfo = false
    /// The book's voice and speed, or an audiobook's audio settings
    /// (`BookVoicePickerView`).
    var voice = false
    /// Search in the book (`BookSearchView`), for a text book only.
    var search = false
    /// The Export dialog (`BookExportSheet`) for the book as a whole
    /// (FR05), which File > Export… and the toolbar's Export button open
    /// (`ReaderBookCommandsSupport`): the export it shows, or nil.
    var export: BookExportModel?
    /// Move to Library…'s sheet (`MoveToLibrarySheet`) for an episode or
    /// article in its feed (FR11, branch D), which Book > Move to Library…
    /// opens (`ReaderBookCommandsSupport`): what it moves, or nil.
    var moveToLibrary: MoveToLibraryRequest?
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
        // Translators: Title of the reader toolbar's button that says where the reader is in the book.
        InterfaceText.line("common.whereAmI", "Where Am I?")
    }
    /// What VoiceOver calls the button while nothing is announced.
    nonisolated static var spokenLabel: String {
        // Translators: What VoiceOver calls the reader toolbar's Where Am I? button while nothing is announced.
        InterfaceText.line("readerWhereAmIToolbarButton.spokenLabel", "Where Am I? Announces current position in the book")
    }
    /// What VoiceOver calls it while an announcement speaks, which a press
    /// stops.
    nonisolated static var stopLabel: String {
        // Translators: What VoiceOver calls the reader toolbar's Where Am I? button while an announcement speaks; pressing it stops the announcement.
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
                Text(viewModel.book.title)
                    .font(.title2)
                    .fontWeight(.bold)
                    .accessibilityAddTraits(.isHeader)

                // A book read from the reading list says where it stands in
                // the list, as plain text VoiceOver reads after the title
                // (FR09); the window's title says "Reading List" too.
                if let place = viewModel.readingListPlace {
                    Text(ReadingListReaderWording.place(place))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                // A book read from its saved text says that its file isn't
                // here, for as long as it isn't (FR115).
                if let note = viewModel.savedTextNote {
                    Text(note)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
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
                    Text(position.label)
                        .font(.caption)
                        .foregroundColor(.secondary)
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
            .onReceive(NotificationCenter.default.publisher(for: .switchBookContent)) { notification in
                // Only the reader that takes the command acts, as for the panels.
                guard viewModel.acceptsCommand(notification) else { return }
                switchContent()
            }
            // View > Show Text As: the way the menu chose.
            .onReceive(NotificationCenter.default.publisher(for: .showBookContentAs)) { notification in
                guard viewModel.acceptsCommand(notification),
                      let raw = notification.userInfo?[BookContentMode.userInfoKey] as? String,
                      let mode = BookContentMode(rawValue: raw) else { return }
                show(mode)
            }
            // Control-Tab: between the text and Play.
            .onReceive(NotificationCenter.default.publisher(for: .moveBetweenContentAndControls)) { notification in
                guard viewModel.acceptsCommand(notification) else { return }
                moveBetweenContentAndControls()
            }
            // Navigate > Go to Spoken Passage.
            .onReceive(NotificationCenter.default.publisher(for: .goToSpokenPassage)) { notification in
                guard viewModel.acceptsCommand(notification) else { return }
                viewModel.goToSpokenPassage()
            }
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
    /// focus state brought it too, and had it say "1 updated item" (B243).
    private func bringVoiceOverToPlainText() {
        #if os(macOS)
        guard let window = viewModel.hostWindow else { return }
        VoiceOverLanding.shared.move(toElement: ReaderTextArea.accessibilityID, in: window)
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
        var hidesText: VoiceOverLanding.TextHider?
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
        // Translators: What VoiceOver calls the scrolling area that holds the book's text in the reader.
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

    /// Takes VoiceOver back into the plain text of `reader`'s window, from a
    /// panel that closes there (B291).
    static func takeBackVoiceOver(of reader: ReaderViewModel) {
        #if os(macOS)
        guard let window = reader.hostWindow else { return }
        VoiceOverLanding.shared.comeBack(from: JumpFieldPanel.accessibilityID, into: accessibilityID, in: window)
        #endif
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
        .accessibilityLabel(Self.accessibilityLabel)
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

    /// The window of text around the current position, laid out across the
    /// area's width.
    private var visibleText: some View {
        Text(viewModel.displayVisibleTextWindow)
            .font(.body)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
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
                Button(ReaderViewWording.cancelTitle, role: .cancel) {}
            } else {
                Button(ReaderViewWording.okTitle, role: .cancel) {}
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
            .sheet(isPresented: $panels.bookInfo) {
                ReaderBookInfoSheet(viewModel: viewModel)
                    .offeringKeptCopies(of: viewModel.book, in: viewModel.libraryViewModel)
            }
            .sheet(isPresented: $panels.voice) {
                BookVoicePickerView(viewModel: viewModel)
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
                pages: content.pages,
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

/// The reader's Book Info sheet: an EPUB's metadata or an audiobook's, in
/// the metadata editor, or for any other book (plain text, Markdown, HTML)
/// the simple info editor the library uses. Each says after a field's label
/// that the user edited it by hand, from the book's record (`Book.handEdits`),
/// as the Library window's Book Info does. The reader's copy of the book
/// takes the record from every save of its row, the reader's own saves
/// included, and the reader is observed, so the sheet, opened again, says
/// "edited by hand" for a field just saved.
///
/// While the sheet is open the reader takes every change the library makes
/// to the book (another window's save, the launch metadata refresh), and
/// the sheet is made again with it. Each editor keeps what it opened with
/// and its save hands that on, so the save changes, and marks, only what
/// the user changed in it (`Book.MetadataEdit`): the library's change is
/// neither put back nor counted as the user's.
///
/// An episode or article in its feed has no editor here (FR11,
/// `Book.hasReadOnlyBookInfo`): its Book Info is read-only, as in the
/// Library.
struct ReaderBookInfoSheet: View {
    @ObservedObject var viewModel: ReaderViewModel

    var body: some View {
        if viewModel.book.hasReadOnlyBookInfo {
            FeedItemBookInfoSheet(
                book: viewModel.book,
                info: viewModel.audioMetadata.map { .audio($0, isCloudOnly: false) } ?? .simple,
                feedTitle: viewModel.libraryViewModel.feedTitle(of: viewModel.book)
            )
        } else if let metadata = viewModel.epubMetadata {
            MetadataEditorView(
                metadata: metadata,
                isEPUB: viewModel.book.format == .epub,
                editedByHand: viewModel.book.fieldsEditedByHand,
                onSave: { edited, opened, writeToFile in
                    viewModel.saveEPUBMetadata(edited, openedAs: opened, writeToFile: writeToFile)
                }
            )
            .countingPictures(of: viewModel.book)
        } else if let audioMeta = viewModel.audioMetadata {
            MetadataEditorView(
                audioMetadata: audioMeta,
                editedByHand: viewModel.book.fieldsEditedByHand,
                book: viewModel.book,
                onSave: { edited, opened in
                    viewModel.saveAudioMetadata(edited, openedAs: opened)
                }
            )
        } else {
            // Plain text, Markdown, HTML: the simple info editor, which
            // reads the book's record of hand edits itself.
            LibraryBookInfoSheet(
                book: viewModel.book,
                libraryViewModel: viewModel.libraryViewModel
            )
        }
    }
}

/// The menu commands that open and close the reader's panels: Headings,
/// Bookmarks, Sleep Timer, and Search toggle theirs, and Book Info opens
/// its own. The reader is read only when a command arrives, so it is not
/// observed.
struct ReaderPanelCommands: ViewModifier {
    /// The reader the panels belong to.
    let viewModel: ReaderViewModel
    @Binding var panels: ReaderPanels

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .showHeadingList)) { notification in
                guard shouldAcceptPanelCommand(notification) else { return }
                panels.headings.toggle()
            }
            .onReceive(NotificationCenter.default.publisher(for: .showBookmarkList)) { notification in
                guard shouldAcceptPanelCommand(notification) else { return }
                panels.bookmarks.toggle()
            }
            .onReceive(NotificationCenter.default.publisher(for: .showSleepTimer)) { notification in
                guard shouldAcceptPanelCommand(notification) else { return }
                panels.sleepTimer.toggle()
            }
            .onReceive(NotificationCenter.default.publisher(for: .searchInBook)) { notification in
                guard shouldAcceptPanelCommand(notification) else { return }
                if viewModel.canSearchText {
                    panels.search.toggle()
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
            .onReceive(NotificationCenter.default.publisher(for: .goBack)) { notification in
                // Go Back returns a reader to where it was before a jump from
                // a panel (a search result, a heading, a bookmark). Only the
                // reader that takes the command acts, as for the panels; a
                // Library window takes the same command for its folders.
                guard shouldAcceptPanelCommand(notification) else { return }
                viewModel.goBack()
            }
            .onReceive(NotificationCenter.default.publisher(for: .showBookInfo)) { notification in
                // Only open in the focused reader window
                if let sourceWindow = notification.userInfo?["sourceWindow"] as? PlatformWindow {
                    guard sourceWindow === viewModel.hostWindow else { return }
                } else {
                    guard viewModel.hostWindow == nil || viewModel.hostWindow?.isKeyWindow == true else { return }
                }
                panels.bookInfo = true
            }
    }

    /// Accept panel commands from the reader window itself or from a sheet
    /// attached to that reader. This makes each panel's opening shortcut a
    /// reliable toggle while preserving correct routing between book windows.
    private func shouldAcceptPanelCommand(_ notification: Notification) -> Bool {
        viewModel.acceptsCommand(notification)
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

            Button(ReaderViewWording.cancelTitle, action: onCancel)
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
                Button(ReaderViewWording.closeTitle, action: onClose)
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

// MARK: - Per-Book Voice Picker

struct BookVoicePickerView: View {
    /// What the sheet shows of its reader: the voice, speed, pitch, or audio
    /// speed in force, the end-of-book choice, and whether the book has
    /// settings of its own (PERF30). The sheet draws again when this
    /// changes, and only then, rather than with each of the reader's
    /// publishes, about one a second while it plays. Its body reads the reader
    /// itself, whose values these are by the time it draws.
    struct ReaderState: Equatable {
        let title: String
        let isAudioBook: Bool
        let voiceIdentifier: String?
        let wordsPerMinute: Double
        let pitchMultiplier: Double
        let audioSpeed: Double
        let audioPitch: Double
        /// The speed of an audiobook with none of its own, which its Reset
        /// button names (FR71).
        let defaultAudioSpeed: Double
        /// The pitch of an audiobook with none of its own, which its Reset
        /// button names too (FR81).
        let defaultAudioPitch: Double
        let endOfBookBehavior: EndOfBookBehavior
        let hasLocalEndOfBookBehavior: Bool
        let hasLocalSettings: Bool
        /// The places around the book with settings of their own (FR23).
        let playbackLayers: [PlaybackLayer]

        /// What `reader` shows the sheet now.
        @MainActor
        init(of reader: ReaderViewModel) {
            title = reader.book.title
            isAudioBook = reader.isAudioBook
            voiceIdentifier = reader.speechService.currentVoice?.identifier
            wordsPerMinute = reader.speechService.wordsPerMinute
            pitchMultiplier = reader.speechService.pitchMultiplier
            audioSpeed = reader.audioSpeed
            audioPitch = reader.audioPitch
            defaultAudioSpeed = reader.settingsViewModel.defaultAudioSpeed
            defaultAudioPitch = reader.settingsViewModel.defaultAudioPitch
            endOfBookBehavior = reader.effectiveEndOfBookBehavior
            hasLocalEndOfBookBehavior = reader.book.localEndOfBookBehavior != nil
            hasLocalSettings = reader.hasLocalSettings
            playbackLayers = reader.playbackLayers
        }
    }

    /// The reader whose voice, speed, and pitch the sheet sets. Not
    /// observed: the sheet follows `shown` instead (PERF30).
    let viewModel: ReaderViewModel
    /// What the sheet shows of the reader, republished only when it changes.
    @StateObject private var shown: ReaderSnapshot<ReaderState>
    /// The installed voices, listed once and shared (TODO PERF07), observed
    /// so the pickers fill as soon as the list arrives.
    @ObservedObject private var voiceCatalog = VoiceCatalog.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selectedLanguage: String = ""
    /// The synthesizer that previews a voice, made at the first preview: a
    /// default value would make one each time the sheet is made, that is
    /// each time the reader view presenting it draws (PERF30). A
    /// `StoppableSynthesizer` (FU38), as Settings' preview is.
    @State private var previewSynthesizer: StoppableSynthesizer?

    /// A sheet that sets `viewModel`'s voice, speed, and pitch, or an
    /// audiobook's speed, and what happens when the book ends.
    init(viewModel: ReaderViewModel) {
        self.viewModel = viewModel
        _shown = StateObject(wrappedValue: ReaderSnapshot(of: viewModel, ReaderState.init(of:)))
    }

    var body: some View {
        let _ = ViewBodyCounter.record("BookVoicePickerView")
        VStack(spacing: 16) {
            Text(BookSettingsWording.heading(
                isAudioBook: viewModel.isAudioBook, isForThisBook: viewModel.playbackOwner == nil
            ))
            .font(.headline)
            .accessibilityAddTraits(.isHeader)

            Form {
                if !viewModel.playbackLayers.isEmpty {
                    ownSettingsSection
                }
                if viewModel.isAudioBook {
                    // Audio settings use multipliers throughout; the TTS
                    // voice, WPM, and pitch controls would otherwise write
                    // incompatible local state, so none of them appear here.
                    Section(ReaderViewWording.audioSpeedHeading) {
                        audioSpeedSlider
                    }
                    // The audio's own pitch, under its speed (FR81).
                    Section(ReaderViewWording.audioPitchHeading) {
                        audioPitchSlider
                    }
                } else {
                    Section {
                        Picker(ReaderViewWording.languageTitle, selection: $selectedLanguage) {
                            Text(ReaderViewWording.allLanguages).tag("")
                            ForEach(availableLanguages, id: \.self) { lang in
                                Text(InterfaceLanguage.current.locale.localizedString(forLanguageCode: lang) ?? lang)
                                    .tag(lang)
                            }
                        }
                        .accessibilityLabel(ReaderViewWording.languageFilterLabel)

                        Picker(ReaderViewWording.voiceTitle, selection: Binding(
                            get: { viewModel.speechService.currentVoice?.identifier ?? "" },
                            set: { id in
                                if let voice = viewModel.speechService.voiceLookup.answeredVoice(.identifier(id)) {
                                    viewModel.setLocalVoice(voice)
                                }
                            }
                        )) {
                            ForEach(filteredVoices, id: \.identifier) { voice in
                                HStack {
                                    Text(voice.name)
                                    Text(ReaderViewWording.qualityShown(voiceQualityLabel(voice)))
                                        .foregroundColor(.secondary)
                                }
                                .tag(voice.identifier)
                                .accessibilityLabel(ReaderViewWording.voiceSpoken(name: voice.name, quality: voiceQualityLabel(voice)))
                            }
                        }
                        .accessibilityLabel(ReaderViewWording.selectVoiceLabel)

                        Button(ReaderViewWording.previewTitle) {
                            previewVoice()
                        }
                        .accessibilityLabel(ReaderViewWording.previewLabel)
                    } header: {
                        Text(ReaderViewWording.voiceTitle)
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        // The speed for the eye; VoiceOver hears it once, as
                        // the slider's value (TODO A10).
                        Text(ReaderViewWording.speedWPM(Int(viewModel.speechService.wordsPerMinute)))
                            .accessibilityHidden(true)

                        Slider(
                            value: Binding(
                                get: { viewModel.speechService.wordsPerMinute },
                                set: { newWPM in
                                    let speedRange = SettingsPolicy.wordsPerMinute.range
                                    let clamped = max(speedRange.lowerBound, min(newWPM, speedRange.upperBound))
                                    let delta = clamped - viewModel.speechService.wordsPerMinute
                                    if abs(delta) >= 1 {
                                        viewModel.adjustSpeed(delta: delta)
                                    }
                                }
                            ),
                            in: SettingsPolicy.wordsPerMinute.range,
                            step: 25
                        ) {
                            Text(ReaderViewWording.wordsPerMinuteLabel)
                        }
                        // VoiceOver says the control's kind itself, so the
                        // label names the setting alone (TODO A10).
                        .accessibilityLabel(ReaderViewWording.speedTitle)
                        .accessibilityValue(PlaybackControlsWording.wordsPerMinute(Int(viewModel.speechService.wordsPerMinute)))
                    }
                } header: {
                    Text(ReaderViewWording.speedTitle)
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        // The pitch for the eye; VoiceOver hears it once, as
                        // the slider's value (TODO A10).
                        Text(ReaderViewWording.pitchShown(SpeechService.pitchLabel(viewModel.speechService.pitchMultiplier)))
                            .accessibilityHidden(true)

                        Slider(
                            value: Binding(
                                get: { viewModel.speechService.pitchMultiplier },
                                set: { newPitch in
                                    let clamped = SpeechService.clampedPitch(newPitch)
                                    if abs(clamped - viewModel.speechService.pitchMultiplier) >= 0.05 {
                                        viewModel.adjustPitch(to: clamped)
                                    }
                                }
                            ),
                            in: SettingsPolicy.pitchMultiplier.range,
                            step: SettingsPolicy.pitchStep
                        ) {
                            Text(ReaderViewWording.pitchTitle)
                        }
                        .accessibilityLabel(ReaderViewWording.pitchTitle)
                        .accessibilityValue(SpeechService.pitchLabel(viewModel.speechService.pitchMultiplier))
                    }
                } header: {
                    Text(ReaderViewWording.pitchTitle)
                }
                }

                Section {
                    Picker(ReaderViewWording.endOfBookTitle, selection: Binding(
                        get: { viewModel.effectiveEndOfBookBehavior },
                        set: { viewModel.setLocalEndOfBookBehavior($0) }
                    )) {
                        ForEach(EndOfBookBehavior.allCases, id: \.self) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    }
                    .accessibilityLabel(ReaderViewWording.endOfBookLabel)

                    if viewModel.book.localEndOfBookBehavior != nil {
                        Button(ReaderViewWording.useGlobalDefaultTitle) {
                            viewModel.setLocalEndOfBookBehavior(nil)
                        }
                        .accessibilityLabel(ReaderViewWording.useGlobalDefaultLabel)
                    }
                } header: {
                    Text(ReaderViewWording.endOfBookHeading)
                }

                Section {
                    // For a text book and an audiobook alike (FR71). The playback
                    // bar's button says the same: both copy what the kind of
                    // book keeps of its own (`BookGlobalDefaults`, TODO A10).
                    Button(BookSettingsWording.saveButtonTitle) {
                        viewModel.saveSettingsToGlobal()
                    }
                    .accessibilityLabel(BookSettingsWording.saveLabel(isAudioBook: viewModel.isAudioBook))
                    .accessibilityHint(BookSettingsWording.saveHint(isAudioBook: viewModel.isAudioBook))

                    // Where a place around the book has settings of its
                    // own, turning the switch above off is the reset (FR23).
                    if viewModel.hasLocalSettings, viewModel.playbackLayers.isEmpty {
                        // An audiobook's reset names the global audio speed
                        // and pitch it goes to.
                        let audioDefault = shown.value.defaultAudioSpeed
                        let pitchDefault = shown.value.defaultAudioPitch
                        let isAudioBook = viewModel.isAudioBook
                        Button(BookSettingsWording.resetButtonTitle(
                            isAudioBook: isAudioBook, audioDefault: audioDefault, pitchDefault: pitchDefault
                        )) {
                            viewModel.resetToGlobalSettings()
                        }
                        .accessibilityLabel(BookSettingsWording.resetLabel(
                            isAudioBook: isAudioBook, audioDefault: audioDefault, pitchDefault: pitchDefault
                        ))
                        .accessibilityHint(BookSettingsWording.resetHint(
                            isAudioBook: isAudioBook, audioDefault: audioDefault, pitchDefault: pitchDefault
                        ))
                    }
                }
            }

            Button(ReaderViewWording.closeTitle) { dismiss() }
                .keyboardShortcut(.escape, modifiers: [])
        }
        .padding()
        // Its form does not scroll, so the section about whose settings
        // these are comes with the room it takes (FR23).
        .frame(width: 450, height: viewModel.playbackLayers.isEmpty ? 600 : 660)
        .navigationTitle(BookSettingsWording.title(isAudioBook: viewModel.isAudioBook, bookTitle: viewModel.book.title))
        .onAppear {
            // Default to the current voice's language
            if let voice = viewModel.speechService.currentVoice {
                selectedLanguage = String(voice.language.prefix(2))
            }
            // Should the sheet come before the first Library window.
            voiceCatalog.loadIfNeeded()
        }
    }

    /// Whose settings the controls below change, and the switch that lets
    /// this book keep its own (FR23): the first things in the sheet, so a
    /// listener hears them before changing anything. Shown while the book's
    /// feed, its folder, or the Reading List has settings of its own.
    private var ownSettingsSection: some View {
        let label = PlaybackScopeWording.ownSwitch(nil, PlaybackKind(of: viewModel.book))
        let hint = PlaybackScopeWording.ownHint(nil)
        return Section {
            Text(PlaybackScopeWording.changesAreFor(viewModel.playbackOwner))
            Toggle(label, isOn: Binding(
                get: { viewModel.keepsOwnPlayback },
                set: { viewModel.keepsOwnPlayback = $0 }
            ))
            .checkboxToggleStyle()
            .help(hint)
            .accessibilityLabel(label)
            .accessibilityHint(hint)
        }
    }

    /// An audiobook's speed, set with one slider as a text book's is
    /// (TODO A11). A stepper beside it did the same thing, and a line of
    /// text read the speed to VoiceOver a third time. The slider moves by
    /// `AudioSpeed.fineStep`, and VoiceOver reads it once: "Audio speed,
    /// 1.25 times speed", then the step as its hint. The speed shown above
    /// it is for the eye alone, as on a text book's sheet.
    ///
    /// The slider is a `HintedSlider`, so VoiceOver says "slider" and then
    /// the step as its hint on macOS 27 too, where SwiftUI's own slider spoke
    /// the hint in place of "slider".
    private var audioSpeedSlider: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The speed for the eye; VoiceOver hears it once, as the
            // slider's value.
            Text(ReaderViewWording.speedShown(AudioSpeed.visibleLabel(for: viewModel.audioSpeed)))
                .accessibilityHidden(true)

            HintedSlider(
                value: audioSpeedBinding,
                range: AudioSpeed.range,
                step: AudioSpeed.fineStep,
                label: BookSettingsWording.audioSpeedLabel,
                spokenValue: AudioSpeed.spokenLabel(for: viewModel.audioSpeed),
                hint: AudioSpeed.stepHint(AudioSpeed.fineStep)
            )
        }
    }

    /// The binding behind the audio speed slider. Writes go through
    /// `setAudioSpeed(_:)`, which snaps, clamps, applies, saves, and announces
    /// the speed, so the playback bar and toolbar caption update at once.
    /// Internal (not private) so hosted tests can drive exactly what the
    /// slider does.
    var audioSpeedBinding: Binding<Double> {
        Binding(
            get: { viewModel.audioSpeed },
            set: { viewModel.setAudioSpeed($0) }
        )
    }

    /// An audiobook's pitch (FR81), set with one slider under its speed's
    /// and on the same steps, which VoiceOver reads as it reads that one:
    /// "Audio pitch, 1.25 times pitch", then the step as its hint. The pitch
    /// shown above it is for the eye alone.
    private var audioPitchSlider: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The pitch for the eye; VoiceOver hears it once, as the
            // slider's value.
            Text(ReaderViewWording.pitchShown(AudioPitch.visibleLabel(for: viewModel.audioPitch)))
                .accessibilityHidden(true)

            HintedSlider(
                value: audioPitchBinding,
                range: AudioPitch.range,
                step: AudioPitch.step,
                label: BookSettingsWording.audioPitchLabel,
                spokenValue: AudioPitch.spokenLabel(for: viewModel.audioPitch),
                hint: AudioPitch.stepHint(AudioPitch.step)
            )
        }
    }

    /// The binding behind the audio pitch slider: writes go through
    /// `setAudioPitch(_:)`, which snaps, clamps, applies, saves, and
    /// announces the pitch. Internal so hosted tests can drive it.
    var audioPitchBinding: Binding<Double> {
        Binding(
            get: { viewModel.audioPitch },
            set: { viewModel.setAudioPitch($0) }
        )
    }

    /// The languages the Language picker offers: the shared catalog's, read
    /// rather than listed each time the sheet draws (TODO PERF07).
    private var availableLanguages: [String] {
        voiceCatalog.languages
    }

    /// The voices the Voice picker offers for the language chosen, every
    /// voice when none is, from the shared catalog (TODO PERF07).
    private var filteredVoices: [AVSpeechSynthesisVoice] {
        voiceCatalog.voices(forLanguage: selectedLanguage)
    }

    private func voiceQualityLabel(_ voice: AVSpeechSynthesisVoice) -> String {
        voice.qualityLabel
    }

    /// Speaks a sample in the voice, speed, and pitch chosen, with the
    /// sheet's own synthesizer, made the first time.
    private func previewVoice() {
        let synthesizer = previewSynthesizer ?? StoppableSynthesizer()
        previewSynthesizer = synthesizer
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: "Hello! This is how I'll read for you.")
        utterance.voice = viewModel.speechService.currentVoice
        utterance.rate = SpeechService.rateForWPM(viewModel.speechService.wordsPerMinute)
        utterance.pitchMultiplier = Float(SpeechService.clampedPitch(viewModel.speechService.pitchMultiplier))
        synthesizer.speak(utterance)
    }
}

/// The voice sheet's only input is its reader (PERF30).
extension BookVoicePickerView: SheetOverOneReader {}

/// Every word a book's own settings say: the reader's settings sheet
/// (`BookVoicePickerView`), the toolbar button that opens it, the Save and
/// Reset buttons, and the playback bar's save button.
///
/// - The sheet is a text book's voice, speed, and pitch, or an audiobook's
///   audio settings. The user asked on October 10 (TODO A11) that the
///   audiobook's be named "audio settings", since the sheet holds more than
///   the speed it was named for. Its button says the same words on screen
///   and to VoiceOver.
/// - The playback bar's save button and the sheet's Save to Global Settings
///   both run `ReaderViewModel.saveSettingsToGlobal()`, which copies the
///   book's voice, speed, and pitch, so both name all three (TODO A10; the
///   bar's said "speed" and the sheet's "voice and speed"). The sheet's
///   Reset to Global Settings, which clears all three, says so too.
enum BookSettingsWording {
    /// An audiobook's sheet: the button's title, its VoiceOver label, and
    /// the sheet's name.
    private static var audioSettings: String {
        // Translators: Name of the reader's sheet and toolbar button for an audiobook's own settings (its speed), and what VoiceOver calls that button.
        InterfaceText.line("bookSettings.audioSettings", "Audio Settings")
    }

    /// The sheet's name, which begins its heading and its title: "Audio
    /// Settings", or a text book's "Voice & Speed".
    private static func sheetName(isAudioBook: Bool) -> String {
        isAudioBook
            ? audioSettings
            // Translators: Name of the reader's sheet for a text book's own voice, speed and pitch.
            : InterfaceText.line("bookSettings.sheetName", "Voice & Speed")
    }

    /// The toolbar button's title: "Audio Settings", or a text book's
    /// "Voice".
    static func buttonTitle(isAudioBook: Bool) -> String {
        isAudioBook
            ? audioSettings
            // Translators: Title of the reader toolbar's button that opens a text book's own voice settings.
            : InterfaceText.line("common.voice", "Voice")
    }

    /// What VoiceOver calls the toolbar button: an audiobook's is its title.
    static func buttonLabel(isAudioBook: Bool) -> String {
        isAudioBook
            ? audioSettings
            // Translators: What VoiceOver calls the reader toolbar's button that opens a text book's own voice settings.
            : InterfaceText.line("bookSettings.buttonLabel", "Change voice for this book")
    }

    /// The heading at the top of the sheet: "Audio Settings for This Book",
    /// or "Audio Settings" alone while what is changed there is not this
    /// book's but that of its feed, its folder, or the Reading List (FR23).
    static func heading(isAudioBook: Bool, isForThisBook: Bool = true) -> String {
        guard isForThisBook else { return sheetName(isAudioBook: isAudioBook) }
        // Translators: Heading at the top of the reader's sheet for a book's own settings. %@ is the sheet's name, "Audio Settings" or "Voice & Speed".
        return InterfaceText.line("bookSettings.heading", "\(sheetName(isAudioBook: isAudioBook)) for This Book")
    }

    /// The sheet's title, naming the book: "Audio Settings: " and the title.
    static func title(isAudioBook: Bool, bookTitle: String) -> String {
        // Translators: Title of the reader's sheet for a book's own settings. %1$@ is the sheet's name, "Audio Settings" or "Voice & Speed"; %2$@ is the book's title.
        InterfaceText.line("common.valueColonValue", "\(sheetName(isAudioBook: isAudioBook)): \(bookTitle)")
    }

    /// The audiobook speed slider's label, which VoiceOver reads before the
    /// speed: "Audio speed, 1.25 times speed".
    static var audioSpeedLabel: String {
        // Translators: Label of an audiobook's speed slider; VoiceOver reads it before the speed.
        InterfaceText.line("bookSettings.audioSpeedLabel", "Audio speed")
    }

    /// The audiobook pitch slider's label, which VoiceOver reads before the
    /// pitch: "Audio pitch, 1.25 times pitch" (FR81).
    static var audioPitchLabel: String {
        // Translators: Label of an audiobook's pitch slider, under its speed slider; VoiceOver reads it before the pitch. The pitch is the recording's own, raised or lowered.
        InterfaceText.line("bookSettings.audioPitchLabel", "Audio pitch")
    }

    // MARK: Saving and resetting

    /// The sheet's Save to Global Settings button's title, for a text book
    /// and an audiobook alike (FR71).
    static var saveButtonTitle: String {
        // Translators: Button of a text book's own settings sheet that saves its voice, speed and pitch as the settings for every book.
        InterfaceText.line("bookSettings.saveButtonTitle", "Save to Global Settings")
    }

    /// The save buttons' VoiceOver label.
    static var saveAsDefaultsLabel: String {
        // Translators: What VoiceOver calls the buttons that save a text book's voice, speed and pitch as the settings for every book.
        InterfaceText.line("bookSettings.saveAsDefaultsLabel", "Save this book's voice, speed, and pitch as the global defaults")
    }

    /// The save buttons' hint, and the bar's tooltip: what saving does.
    static var saveAsDefaultsHint: String {
        // Translators: Hint and tooltip of the buttons that save a text book's voice, speed and pitch as the settings for every book.
        InterfaceText.line("bookSettings.saveAsDefaultsHint", "Updates the default voice, speed, and pitch for every book without settings of its own.")
    }

    /// What VoiceOver calls the save buttons: an audiobook's names the two
    /// settings it copies (FR81), a text book's is `saveAsDefaultsLabel`
    /// (FR71).
    static func saveLabel(isAudioBook: Bool) -> String {
        isAudioBook
            // Translators: What VoiceOver calls the buttons that save an audiobook's speed and pitch as the ones for every audiobook.
            ? InterfaceText.line("bookSettings.saveAsDefaultsLabel.speedAndPitch", "Save this book's audio speed and pitch as the global defaults")
            : saveAsDefaultsLabel
    }

    /// The save buttons' hint, and the bar's tooltip: an audiobook's says
    /// what saving does to its speed and pitch, a text book's is
    /// `saveAsDefaultsHint`.
    static func saveHint(isAudioBook: Bool) -> String {
        isAudioBook
            // Translators: Hint and tooltip of the buttons that save an audiobook's speed and pitch as the ones for every audiobook without its own.
            ? InterfaceText.line("bookSettings.saveAsDefaultsHint.speedAndPitch", "Updates the default audio speed and pitch for every audiobook without settings of its own.")
            : saveAsDefaultsHint
    }

    /// The sheet's Reset button's title: an audiobook's "Reset to Normal
    /// Speed and Pitch", or a text book's "Reset to Global Settings".
    ///
    /// An audiobook's says "Normal Speed and Pitch" while the global audio
    /// speed (`audioDefault`) and pitch (`pitchDefault`) are the normal ones,
    /// and "Global Settings" once either is another (FR71, FR81), since it
    /// then sets the book to that.
    static func resetButtonTitle(
        isAudioBook: Bool,
        audioDefault: Double = AudioSpeed.normal,
        pitchDefault: Double = AudioPitch.normal
    ) -> String {
        resetsToNormal(isAudioBook: isAudioBook, audioDefault: audioDefault, pitchDefault: pitchDefault)
            // Translators: Button of an audiobook's own settings sheet that sets its speed and pitch back to normal.
            ? InterfaceText.line("bookSettings.resetTitle.normalSpeedAndPitch", "Reset to Normal Speed and Pitch")
            // Translators: Button of a book's own settings sheet that removes its own voice, speed and pitch, or an audiobook's own speed and pitch, once the speed or pitch for every audiobook is not the normal one.
            : InterfaceText.line("bookSettings.resetButtonTitle.global", "Reset to Global Settings")
    }

    /// Whether an audiobook's reset goes to the normal speed and pitch: it
    /// is an audiobook, and the global audio speed (`audioDefault`) and pitch
    /// (`pitchDefault`) are the normal ones.
    private static func resetsToNormal(isAudioBook: Bool, audioDefault: Double, pitchDefault: Double) -> Bool {
        isAudioBook && AudioSpeed.normalized(audioDefault) == AudioSpeed.normal && !AudioPitch.isShifted(pitchDefault)
    }

    /// The VoiceOver label of a text book's Reset to Global Settings.
    static var resetToDefaultsLabel: String {
        // Translators: What VoiceOver calls the button that removes a text book's own voice, speed and pitch.
        InterfaceText.line("bookSettings.resetToDefaultsLabel", "Reset this book's voice, speed, and pitch to the global defaults")
    }

    /// A text book's Reset hint: what resetting does.
    static var resetToDefaultsHint: String {
        // Translators: Hint of the button that removes a text book's own voice, speed and pitch.
        InterfaceText.line("bookSettings.resetToDefaultsHint", "Removes this book's own voice, speed, and pitch, so it uses the global defaults.")
    }

    /// What VoiceOver calls the sheet's Reset button: an audiobook's "Reset
    /// to normal audio speed and pitch", or a text book's
    /// `resetToDefaultsLabel`.
    static func resetLabel(
        isAudioBook: Bool,
        audioDefault: Double = AudioSpeed.normal,
        pitchDefault: Double = AudioPitch.normal
    ) -> String {
        guard isAudioBook else { return resetToDefaultsLabel }
        return resetsToNormal(isAudioBook: true, audioDefault: audioDefault, pitchDefault: pitchDefault)
            // Translators: What VoiceOver calls the button that sets an audiobook's speed and pitch back to normal.
            ? InterfaceText.line("bookSettings.resetLabel.normalSpeedAndPitch", "Reset to normal audio speed and pitch")
            // Translators: What VoiceOver calls the button that removes an audiobook's own speed and pitch, so it plays at the ones for every audiobook, which are not both the normal ones.
            : InterfaceText.line("bookSettings.resetLabel.globalSpeedAndPitch", "Reset this book's audio speed and pitch to the global defaults")
    }

    /// The sheet's Reset button's hint: an audiobook's names the speed and
    /// pitch it resets to, a text book's is `resetToDefaultsHint`.
    static func resetHint(
        isAudioBook: Bool,
        audioDefault: Double = AudioSpeed.normal,
        pitchDefault: Double = AudioPitch.normal
    ) -> String {
        guard isAudioBook else { return resetToDefaultsHint }
        let speed = AudioSpeed.spokenLabel(for: audioDefault)
        let pitch = AudioPitch.spokenLabel(for: pitchDefault)
        // Translators: Hint of the button that sets an audiobook's speed and pitch back to the ones for every audiobook. %1$@ names that speed, such as "1.0 times speed"; %2$@ names that pitch, such as "1.0 times pitch".
        return InterfaceText.line("bookSettings.resetHint.speedAndPitch", "Resets this book to \(speed), \(pitch)")
    }

    /// What VoiceOver is told once a text book's reset has run; it names
    /// all three settings the reset clears, as the button does.
    static var resetDone: String {
        // Translators: Announcement after a text book's own voice, speed and pitch were removed, so it uses the settings for every book.
        InterfaceText.line("bookSettings.resetDone", "Using global voice, speed, and pitch settings")
    }
}

// MARK: - Book Info Bar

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
    /// (B291); the panel says as it closes whether it has jumped.
    @State private var wayBack: WayBack?

    typealias WayBack = @MainActor (_ hasJumped: Bool) -> Void

    var body: some View {
        let _ = ViewBodyCounter.record("BookInfoBar")
        VStack(spacing: 0) {
            statusRow
            if expandedPanel == .percent {
                JumpToPercentPanel(
                    viewModel: viewModel,
                    onJump: { closePanel(hasJumped: true) },
                    onCancel: { closePanel(hasJumped: false) }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if expandedPanel == .page {
                // Shown whether or not the page button is drawn, so Go to
                // Page… works with the setting that shows the page off.
                JumpToPagePanel(
                    viewModel: viewModel,
                    focusRequests: viewModel.goToPageRequests,
                    onJump: { closePanel(hasJumped: true) },
                    onCancel: { closePanel(hasJumped: false) }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if expandedPanel == .time {
                JumpToTimePanel(
                    viewModel: viewModel,
                    onJump: { closePanel(hasJumped: true) },
                    onCancel: { closePanel(hasJumped: false) }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(Color.secondary.opacity(0.08))
        .accessibilityElement(children: .contain)
        // Go to Page… (PG03): opens the page panel, and never closes it; a
        // request made while it is open puts the keyboard back in its field.
        .onChange(of: viewModel.goToPageRequests) { _, _ in
            // Asked for from inside an open panel, whose field is about to go,
            // the way back is still that panel's.
            wayBack = wayBackIntoText ?? (expandedPanel == nil ? wayBackToElement : wayBack)
            withAnimation(.easeInOut(duration: 0.15)) { expandedPanel = .page }
        }
        // A book that no longer has pages to move by has no page panel to
        // leave open.
        .onChange(of: viewModel.hasSeveralPages) { _, hasSeveralPages in
            if !hasSeveralPages && expandedPanel == .page { expandedPanel = nil }
        }
    }

    /// The open panel closes, after a jump or without one, and VoiceOver goes
    /// back to where the listener asked for it.
    private func closePanel(hasJumped: Bool) {
        expandedPanel = nil
        wayBack?(hasJumped)
    }

    /// The way back for a listener who is in the book's text now. In
    /// formatted text a jump takes VoiceOver to the page's first paragraph,
    /// and Cancel to the one it came from; plain text is one element, which
    /// begins at the reading position in both cases.
    private var wayBackIntoText: WayBack? {
        let reader = viewModel
        if reader.formattedText?.holdsListener == true {
            return { hasJumped in
                if hasJumped { reader.returnIntoText() } else { reader.formattedText?.focusLastOrSpokenBlock() }
            }
        }
        guard ReaderTextArea.holdsVoiceOver(of: reader) else { return nil }
        return { _ in ReaderTextArea.takeBackVoiceOver(of: reader) }
    }

    /// The way back to the element VoiceOver is on now, such as the button
    /// that opens the panel, or Play as Go to Page's key is pressed.
    private var wayBackToElement: WayBack? {
        #if os(macOS)
        let reader = viewModel
        guard let window = reader.hostWindow, let element = VoiceOverLanding.shared.element(in: window) else { return nil }
        return { [weak element] _ in
            guard let element, let window = reader.hostWindow else { return }
            VoiceOverLanding.shared.comeBack(from: JumpFieldPanel.accessibilityID, to: element, in: window)
        }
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

    /// Mutual-exclusion expand/collapse with a small animation. Tapping
    /// the same panel that's already open collapses it.
    private func togglePanel(_ panel: ExpandedPanel) {
        wayBack = wayBackIntoText ?? wayBackToElement
        withAnimation(.easeInOut(duration: 0.15)) {
            if expandedPanel == panel {
                expandedPanel = nil
            } else {
                expandedPanel = panel
            }
        }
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
/// the voice sheet's controls, and the status row.
enum ReaderViewWording {
    // MARK: Loading and failing

    /// The words beside the spinner while a book loads.
    static var loadingBook: String {
        // Translators: Words beside the spinner in the reader while a book loads.
        InterfaceText.line("readerView.loadingBook", "Loading book...")
    }
    /// What VoiceOver says for the spinner while a book loads.
    static func loading(title: String) -> String {
        // Translators: What VoiceOver says for the spinner in the reader while a book loads. %@ is the book's title.
        InterfaceText.line("readerView.loading", "Loading \(title)")
    }
    /// The heading of the view shown when a book could not be loaded.
    static var failedToLoad: String {
        // Translators: Heading of the view shown in place of a book that could not be loaded; the reason follows it.
        InterfaceText.line("readerView.failedToLoad", "Failed to load book")
    }
    /// The Cancel button of the reader's alerts and views.
    static var cancelTitle: String {
        // Translators: Button that closes an alert or stops waiting, in the reader.
        InterfaceText.line("common.cancel", "Cancel")
    }
    /// The OK button of the reader's alerts.
    static var okTitle: String {
        // Translators: Button that dismisses the reader's error alert.
        InterfaceText.line("common.ok", "OK")
    }
    /// The Close button of the reader's views and sheets.
    static var closeTitle: String {
        // Translators: Button that closes a reader view or sheet.
        InterfaceText.line("common.close", "Close")
    }

    // MARK: Cloud views

    /// The button that downloads a book that is only in the cloud.
    static var downloadTitle: String {
        // Translators: Button of the reader's view for a book that is only in the cloud; it downloads the book.
        InterfaceText.line("common.download", "Download")
    }
    /// That button's hint.
    static var downloadHint: String {
        // Translators: Hint of the Download button of the reader's view for a book that is only in the cloud.
        InterfaceText.line("readerView.downloadHint", "Downloads the book again")
    }
    /// The button that tries to get a book again.
    static var tryAgainTitle: String {
        // Translators: Button of the reader's view for a book that could not be got from the cloud; it tries again.
        InterfaceText.line("common.tryAgain", "Try Again")
    }
    /// The hint of Try Again after a failure.
    static var tryAgainHint: String {
        // Translators: Hint of the Try Again button of the reader's view for a book that could not be got from the cloud.
        InterfaceText.line("readerView.tryAgainHint", "Tries to get the book again")
    }
    /// The hint of Try Again while the cloud has not yet synced the book.
    static var lookAgainHint: String {
        // Translators: Hint of the Try Again button of the reader's view for a book that the cloud has not yet synced.
        InterfaceText.line("readerView.lookAgainHint", "Looks for the book again")
    }
    /// The hint of Cancel while a book downloads.
    static var cancelDownloadHint: String {
        // Translators: Hint of the Cancel button of the reader's view while a book downloads.
        InterfaceText.line("readerView.cancelDownloadHint", "Stops waiting for the download")
    }
    /// The hint of Close in the reader's view for a book that is not ready.
    static var closeWindowHint: String {
        // Translators: Hint of the Close button of the reader's view for a book that is not ready to read.
        InterfaceText.line("readerView.closeWindowHint", "Closes this book's window")
    }

    // MARK: Toolbar

    /// The Return button's title.
    static var returnTitle: String {
        // Translators: Title of the reader toolbar's button that goes back to the reading position left before browsing.
        InterfaceText.line("readerView.returnTitle", "Return")
    }
    /// What VoiceOver calls the Return button.
    static var returnSpoken: String {
        // Translators: What VoiceOver calls the reader toolbar's Return button.
        InterfaceText.line("readerView.returnSpoken", "Return to previous reading position")
    }
    /// The Return button's hint.
    static var returnHint: String {
        // Translators: Hint of the reader toolbar's Return button.
        InterfaceText.line("readerView.returnHint", "Go back to where you were before browsing headings or bookmarks")
    }
    /// The Headings button's title.
    static var headingsTitle: String {
        // Translators: Title of the reader toolbar's button that opens the headings sheet.
        InterfaceText.line("common.headings", "Headings")
    }
    /// What VoiceOver calls the Headings button.
    static var headingsSpoken: String {
        // Translators: What VoiceOver calls the reader toolbar's button that opens the headings sheet.
        InterfaceText.line("readerView.headingsSpoken", "Show heading navigator")
    }
    /// The Bookmarks button's title.
    static var bookmarksTitle: String {
        // Translators: Title of the reader toolbar's button that opens the bookmarks sheet.
        InterfaceText.line("common.bookmarks", "Bookmarks")
    }
    /// What VoiceOver calls the Bookmarks button.
    static var bookmarksSpoken: String {
        // Translators: What VoiceOver calls the reader toolbar's button that opens the bookmarks sheet.
        InterfaceText.line("readerView.bookmarksSpoken", "Show bookmarks")
    }
    /// The Sleep Timer button's title.
    static var sleepTimerTitle: String {
        // Translators: Title of the reader toolbar's button that opens the sleep timer sheet.
        InterfaceText.line("common.sleepTimer", "Sleep Timer")
    }
    /// What VoiceOver calls the Sleep Timer button.
    static var sleepTimerSpoken: String {
        // Translators: What VoiceOver calls the reader toolbar's button that opens the sleep timer sheet.
        InterfaceText.line("readerView.sleepTimerSpoken", "Sleep timer")
    }
    /// The Search button's title.
    static var searchTitle: String {
        // Translators: Title of the reader toolbar's button that opens the search in the book.
        InterfaceText.line("common.search", "Search")
    }
    /// What VoiceOver calls the Search button.
    static var searchSpoken: String {
        // Translators: What VoiceOver calls the reader toolbar's button that opens the search in the book.
        InterfaceText.line("readerView.searchSpoken", "Search in book")
    }
    /// The Book Info button's title.
    static var bookInfoTitle: String {
        // Translators: Title of the reader toolbar's button that opens the book's information sheet.
        InterfaceText.line("common.bookInfo", "Book Info")
    }
    /// The speed caption of a text book: "500 WPM".
    static func wpmCaption(_ wordsPerMinute: Int) -> String {
        // Translators: The reader toolbar's caption for a text book's speed. WPM is the abbreviation of words per minute; %lld is the number of words.
        InterfaceText.line("readerView.wpmCaption", "\(number: wordsPerMinute) WPM")
    }
    /// What VoiceOver says for that caption, naming a speed the book has of its own.
    static func wpmSpoken(_ wordsPerMinute: Int, bookSpecific: Bool) -> String {
        bookSpecific
            // Translators: What VoiceOver says for the reader toolbar's speed caption when this book has a speed of its own. %lld is the number of words read in a minute.
            ? InterfaceText.line("readerView.wpmSpoken", "\(number: wordsPerMinute) words per minute, book-specific speed")
            : PlaybackControlsWording.wordsPerMinute(wordsPerMinute)
    }

    // MARK: Voice sheet

    /// The heading of the audio speed group.
    static var audioSpeedHeading: String {
        // Translators: Heading of the group in an audiobook's own settings sheet that holds its speed.
        InterfaceText.line("readerView.audioSpeedHeading", "Audio Speed")
    }
    /// The heading of the audio pitch group, under the speed's (FR81).
    static var audioPitchHeading: String {
        // Translators: Heading of the group in an audiobook's own settings sheet that holds its pitch, under the group of its speed.
        InterfaceText.line("readerView.audioPitchHeading", "Audio Pitch")
    }
    /// The language filter's title.
    static var languageTitle: String {
        // Translators: Title of the voice sheet's menu that limits the voices listed to one language.
        InterfaceText.line("common.language", "Language")
    }
    /// The language filter's choice that shows every language.
    static var allLanguages: String {
        // Translators: Choice of the voice sheet's language menu that lists the voices of every language.
        InterfaceText.line("common.all", "All")
    }
    /// What VoiceOver calls the language filter.
    static var languageFilterLabel: String {
        // Translators: What VoiceOver calls the voice sheet's menu that limits the voices listed to one language.
        InterfaceText.line("readerView.languageFilterLabel", "Voice language filter")
    }
    /// The voice menu's title, and the heading of its group.
    static var voiceTitle: String {
        // Translators: Title of the voice sheet's menu of voices, and the heading of its group.
        InterfaceText.line("common.voice", "Voice")
    }
    /// A voice's quality in parentheses, beside its name.
    static func qualityShown(_ quality: String) -> String {
        // Translators: A voice's quality shown in parentheses beside its name in the voice sheet. %@ is the quality, such as Enhanced.
        InterfaceText.line("common.openValueClose", "(\(quality))")
    }
    /// What VoiceOver says for a voice in the menu.
    static func voiceSpoken(name: String, quality: String) -> String {
        // Translators: What VoiceOver says for a voice in the voice sheet's menu. %1$@ is the voice's name; %2$@ is its quality, such as Enhanced.
        InterfaceText.line("common.valueValueQuality", "\(name), \(quality) quality")
    }
    /// What VoiceOver calls the voice menu.
    static var selectVoiceLabel: String {
        // Translators: What VoiceOver calls the voice sheet's menu of voices.
        InterfaceText.line("readerView.selectVoiceLabel", "Select voice for this book")
    }
    /// The preview button's title.
    static var previewTitle: String {
        // Translators: Button of the voice sheet that speaks a sample in the chosen voice.
        InterfaceText.line("common.previewVoice", "Preview Voice")
    }
    /// What VoiceOver calls the preview button.
    static var previewLabel: String {
        // Translators: What VoiceOver calls the voice sheet's button that speaks a sample in the chosen voice.
        InterfaceText.line("common.previewSelectedVoice", "Preview selected voice")
    }
    /// The speed slider's caption for a text book: "Speed: 175 WPM".
    static func speedWPM(_ wordsPerMinute: Int) -> String {
        // Translators: Caption above the voice sheet's speed slider for a text book. WPM is the abbreviation of words per minute; %lld is the number of words.
        InterfaceText.line("readerView.speedWPM", "Speed: \(number: wordsPerMinute) WPM")
    }
    /// The speed caption for an audiobook: "Speed: 1.25x".
    static func speedShown(_ speed: String) -> String {
        // Translators: Caption above an audiobook's speed slider in its own settings sheet. %@ is the speed, such as 1.25x.
        InterfaceText.line("readerView.speedShown", "Speed: \(speed)")
    }
    /// The slider's own text label.
    static var wordsPerMinuteLabel: String {
        // Translators: Label of the voice sheet's speed slider, shown beside it.
        InterfaceText.line("common.wordsPerMinute", "Words per minute")
    }
    /// The speed group's heading and the slider's VoiceOver label.
    static var speedTitle: String {
        // Translators: Heading of the voice sheet's speed group, and what VoiceOver calls its speed slider.
        InterfaceText.line("common.speed", "Speed")
    }
    /// The pitch caption: "Pitch: 1.0".
    static func pitchShown(_ pitch: String) -> String {
        // Translators: Caption above the pitch slider of a book's own settings sheet: the voice's pitch, or an audiobook's own. %@ is the pitch, such as 1.0x.
        InterfaceText.line("readerView.pitchShown", "Pitch: \(pitch)")
    }
    /// The pitch group's heading, the slider's label, and what VoiceOver calls it.
    static var pitchTitle: String {
        // Translators: Heading of the voice sheet's pitch group, and the label of its pitch slider.
        InterfaceText.line("common.pitch", "Pitch")
    }
    /// The end of book menu's title.
    static var endOfBookTitle: String {
        // Translators: Title of the book's own settings menu that chooses what happens when this book ends.
        InterfaceText.line("readerView.endOfBookTitle", "When this book ends")
    }
    /// What VoiceOver calls the end of book menu.
    static var endOfBookLabel: String {
        // Translators: What VoiceOver calls the book's own settings menu that chooses what happens when this book ends.
        InterfaceText.line("readerView.endOfBookLabel", "End of book behavior for this book")
    }
    /// The button that removes the book's own end of book choice.
    static var useGlobalDefaultTitle: String {
        // Translators: Button of the book's own settings sheet that removes its own end of book choice, so the setting for every book applies.
        InterfaceText.line("readerView.useGlobalDefaultTitle", "Use Global Default")
    }
    /// What VoiceOver calls that button.
    static var useGlobalDefaultLabel: String {
        // Translators: What VoiceOver calls the button that removes the book's own end of book choice.
        InterfaceText.line("readerView.useGlobalDefaultLabel", "Reset to global end-of-book setting")
    }
    /// The heading of the end of book group.
    static var endOfBookHeading: String {
        // Translators: Heading of the group in a book's own settings sheet that holds what happens when the book ends.
        InterfaceText.line("common.endOfBook", "End of Book")
    }

    // MARK: Status row

    /// What VoiceOver says for the percent button, "22.9% through the book",
    /// and the full Where Am I? summary, "30 percent through the book".
    static func throughTheBook(percent: String) -> String {
        // Translators: What VoiceOver says for the reader's percent button, and part of the full Where Am I? summary. %@ is the percent, such as 22.9%, or in words, such as 30 percent.
        InterfaceText.line("readerView.throughTheBook", "\(percent) through the book")
    }
    /// The percent button's hint while no panel is open.
    static var openPercentHint: String {
        // Translators: Hint of the reader's percent button while no jump panel is open.
        InterfaceText.line("readerView.openPercentHint", "Opens jump to percent controls")
    }
    /// The percent button's hint while the percent panel is open.
    static var hidePercentHint: String {
        // Translators: Hint of the reader's percent button while the jump to percent panel is open.
        InterfaceText.line("readerView.hidePercentHint", "Hides jump to percent controls")
    }
    /// The percent button's hint while another jump panel is open.
    static var switchPercentHint: String {
        // Translators: Hint of the reader's percent button while the jump to time or page panel is open.
        InterfaceText.line("readerView.switchPercentHint", "Switches to jump to percent controls")
    }
    /// The time button's hint while no panel is open.
    static var openTimeHint: String {
        // Translators: Hint of the reader's time button while no jump panel is open.
        InterfaceText.line("readerView.openTimeHint", "Opens jump to time controls")
    }
    /// The time button's hint while the time panel is open.
    static var hideTimeHint: String {
        // Translators: Hint of the reader's time button while the jump to time panel is open.
        InterfaceText.line("readerView.hideTimeHint", "Hides jump to time controls")
    }
    /// The time button's hint while another jump panel is open.
    static var switchTimeHint: String {
        // Translators: Hint of the reader's time button while the jump to percent or page panel is open.
        InterfaceText.line("readerView.switchTimeHint", "Switches to jump to time controls")
    }
}
