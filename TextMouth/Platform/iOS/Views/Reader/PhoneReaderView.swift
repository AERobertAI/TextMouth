import Combine
import SwiftUI
import TextMouthBase
import UIKit

/// UIKit can keep Book Actions open after the reader advances. Every
/// press belongs to the row that supplied the menu, even if its reader
/// has closed. An edit or a rename gets the row's current values.
@MainActor
struct PhoneBookMenu {
    let book: Book
    let library: LibraryViewModel

    /// Never fall back to a removed book, or to the one playing now.
    func resolve(
        saying say: @MainActor (String) -> Void = { PhoneAnnouncer.say($0, after: VoiceOverAnnouncer.afterSheetDelay) }
    ) -> Book? {
        guard let row = library.bookByID(book.id) else {
            say(LibrarySearchWording.bookGone(title: book.title))
            return nil
        }
        return row
    }

    /// Protect must not become Change Password or switch books under
    /// the menu. The panel still checks the actual file before saving.
    func passwordRequest(for row: Book, changing: Bool) -> BookPasswordRequest? {
        guard row.id == book.id, let request = BookPasswordRequest(row), request.changing == changing else { return nil }
        return request
    }

    /// Wait one turn for the menu to start closing before presenting
    /// a sheet. Resolve the choice once, after that wait.
    func action(_ title: String, key: String? = nil, run: @escaping @MainActor (Book) async -> Void) -> UIAction {
        UIAction(title: title, subtitle: key) { _ in
            Task { @MainActor in
                guard let row = resolve() else { return }
                #if DEBUG && targetEnvironment(simulator)
                if let folder = PhoneLaunchRequest.noteFolder("TEXTMOUTH_UI_BOOK_ACTIONS", ProcessInfo.processInfo.environment) {
                    PhoneLaunchRequest.note("chosen \(row.title)", in: folder) // l10n: no (test diagnostic)
                }
                #endif
                await run(row)
            }
        }
    }
}

/// The reader's screen: Book content, Play between the two skips, and a grid
/// of up to three columns (`PhoneReaderControl.gridRows`), in the spec's order and
/// layout (the spec, under "The reader"), its less frequent actions under
/// Book Actions (FR51).
///
/// The view is thin. It reads the session's snapshot, which changes only
/// when the book's title, playing, or loading does, never as the place moves;
/// every word comes from `PhoneReaderModel` when VoiceOver asks; and every
/// control is a UIKit view (`PhoneControl`, `PhoneBookContent`). The screen
/// is never keyed by book, so focus survives the next book.
///
/// "Show text as" selects plain text, formatted text (`PhoneFormattedText`)
/// or no text (FR78). "Show text by" follows it when the formatted book can
/// show one page at a time (FR95).
///
/// `ListeningFlowUITests` checks the stacked layout. On a device, check the
/// flick order, focus on Play at each opening and finding Play by touch.
struct PhoneReaderView: View {
    /// The owner of the reader.
    @ObservedObject var session: PhoneSession

    /// The sheet open over the reader, if any.
    @State private var sheet: PhoneReaderSheet?
    /// Protect or change the book chosen when Book Actions opened (FR41).
    @State private var passwordRequest: BookPasswordRequest?
    /// Book Settings and Export keep their book even after it closes.
    @State private var sheetBook: PhoneReaderSheetContent.Subject?
    /// Only commands that move or play the book need its reader back on screen.
    @State private var whenReopened: (readerID: UUID, action: ReaderAction)?
    /// The control that opened it, which focus returns to when it closes.
    @State private var sheetOpener: PhoneReaderControl?
    /// The actual control that had focus before a keyboard-opened sheet.
    @State private var keyboardOpener: PhoneShortcutReturn?
    /// Whether a key asked for Go To from inside formatted text, and whether it
    /// has moved the book since: VoiceOver then goes back into the text, where
    /// the book now is (`ReaderViewModel.returnIntoText()`).
    @State private var goTo = (isFromText: false, hasJumped: false)
    /// The command a key gave in a sheet that must close before it (FU89).
    @State private var commandAfterSheet: ShortcutAction?
    /// Nil is the original sheet, which sets both directions.
    @State private var unitDirection: PlaybackSkipDirection?
    /// The bookmark with a note that Add bookmark asks about removing.
    @State private var bookmarkToRemove: PhoneBookmarkRemoval?
    /// Whether the load failure has VoiceOver's focus.
    @AccessibilityFocusState private var failureFocused: Bool
    /// Whether a sleep timer runs, changing only when that does.
    @StateObject private var timer = PhoneSleepTimerWatcher.onTheReader()
    /// How the book's text is shown (FR78), changing only when that does.
    @StateObject private var textMode = PhoneTextModeWatcher()

    /// At accessibility text sizes the grid becomes one column.
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Twelve lines of body text at any size: Book content's height at
    /// Medium, the reader's main area, as Voice Dream Reader's text is (FR48);
    /// Settings' Book content height scales it (FR54).
    @ScaledMetric(relativeTo: .body) private var textHeight: CGFloat = 300
    /// Play's height, the same in every book.
    @ScaledMetric(relativeTo: .title2) private var playHeight: CGFloat = 88

    /// The one model for the session's readers.
    private var model: PhoneReaderModel {
        PhoneReaderModel.attached(to: session)
    }

    var body: some View {
        content
            // Attach Transcript…'s file picker, which only this screen's Book Actions open (DR27), on an element of
            // its own, apart from the sheets and alerts below.
            .phoneShortcuts(readerShortcuts)
            .phoneTranscriptAttachPicker(library: bookLibrary)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $sheet, onDismiss: sheetClosed) { shown in
                sheetView(shown)
            }
            .sheet(item: $passwordRequest, onDismiss: sheetClosed) { request in
                BookPasswordPanel(request: request, library: bookLibrary, window: nil)
            }
            .phoneAlert(
                bookmarkToRemove?.title ?? "",
                isPresented: Binding(
                    get: { bookmarkToRemove != nil },
                    set: { if !$0 { bookmarkToRemove = nil } }
                ),
                presenting: bookmarkToRemove
            ) { question in
                Button(PhoneReaderWording.remove, role: .destructive) {
                    model.confirmBookmarkRemoval(question)
                }
                Button(CommonWording.cancel, role: .cancel) {}
            } message: { question in
                Text(question.bookmark.label)
            }
            // The Mac's error alert, and the Speech Stopped sheet, which waits
            // while a panel, an alert, or the error alert is over the reader.
            .modifier(PhoneReaderErrorAlert(
                alert: session.snapshot?.errorAlert,
                reader: session.reader,
                closed: errorAlertClosed
            ))
            .modifier(PhoneScanQuestionAlert(
                question: session.snapshot?.scanQuestion, reader: session.reader, closed: errorAlertClosed
            ))
            .sheet(isPresented: speechRefusalShows, onDismiss: speechRefusalDismissed) {
                if let reader = session.reader {
                    PhoneSpeechRefusalSheet(reader: reader)
                }
            }
            // Once per arrival, never per book: the next book keeps the
            // screen, and focus stays where the listener put it.
            .background(VoiceOverArrivalRunner(appeared: arrive).accessibilityHidden(true))
            .task {
                await sayLoadingIfSlow()
            }
            // A transcription sheet, question, or file picker closing returns focus to Book Actions, which opened it (DR27),
            // whichever book the reader shows by then: sheets and alerts don't return focus by themselves.
            .onReceive(PhoneTranscriptionHub.shared.closedBooks) { closing in
                guard closing.origin == .reader else { return }
                returnFocus(to: PhoneReaderControl.bookActions.focusKind)
            }
            // The root owns Move to Library. Only a menu invocation
            // should return to Book Actions when that sheet goes away.
            .onReceive(PhoneFeedsHub.shared.readerMoveClosings) {
                if !restoreKeyboardOpener() { returnFocus(to: PhoneReaderControl.bookActions.focusKind) }
            }
            .onChange(of: session.snapshot) { finishReopening() }
            .onDisappear { whenReopened = nil }
            // The same reader keeps the same watch on its timer; the next book's is a new one.
            .task(id: session.reader.map(ObjectIdentifier.init)) {
                timer.watch(session.reader?.sleepTimerService)
                textMode.watch(session.reader)
            }
            // A protected book asks for its password over the reader (FR41).
            // One overlay for every book and none, so its identity never
            // changes; it watches the reader's prompt alone.
            .overlay {
                PhoneUnlockOverlay(reader: session.reader, unlocked: { landOnPlay() })
            }
    }

    // MARK: - The Screen

    /// The column, or the Mac's load failure in place of the moving
    /// controls, with Back still working.
    private var content: some View {
        // While the book is got from the cloud its download view takes the place of all of it (FR43).
        PhoneReaderCloudGate(
            reader: session.reader,
            // The download ended and the controls are there: focus goes to Play, as it does when a book opens.
            contentArrived: { landOnPlay() }
        ) { readerContent }
    }

    /// The library that holds the book on screen, for the sheets and panels that work on that book: a temporary book's own
    /// (FR131), and the listener's for every other and with no book open.
    private var bookLibrary: LibraryViewModel {
        session.reader?.libraryViewModel ?? session.library
    }

    /// The column, or the load failure, once the book is on the phone.
    @ViewBuilder
    private var readerContent: some View {
        if let failure = loadFailure {
            ReaderLoadFailureView(message: failure)
                .accessibilityFocused($failureFocused)
                .task { PhoneListFocus.focus($failureFocused) }
        } else {
            ScrollView {
                column
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// Book content, Play, and the grid. No `accessibilityElement(children:)`
    /// wraps it, or the UIKit views would vanish from VoiceOver.
    private var column: some View {
        // Book content's chosen lines at the text size in force (FR54), read
        // here, as the reader is drawn, and not inside the frame's closure.
        let contentLines = Self.contentHeight.scaled(fromTwelveLines: Double(textHeight))
        // At accessibility sizes the rows form one column, with the same gap within and between rows.
        let gap: CGFloat = 12
        let rowLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: gap))
            : AnyLayout(HStackLayout(spacing: gap))
        return VStack(spacing: gap) {
            bookText(scaledLines: contentLines)

            rowLayout {
                ForEach(PhoneReaderControl.playRow, id: \.self) { item in
                    playRowControl(item)
                }
            }

            // While a timer runs, the Sleep Timer shows under Play, its value
            // the time left (`PhoneReaderControl.screen(timerRuns:)`).
            if timer.runs {
                control(.sleepTimer)
            }

            // Previous in Reading List and Next in Reading List are in the
            // grid for a book read from the list (FR88), and Show text by
            // while formatted text can show one page at a time (FR95).
            let readFromList = session.snapshot?.isReadFromReadingList ?? false
            let offersTextBy = shownText == .formatted && session.snapshot?.textScope != nil
            ForEach(PhoneReaderControl.gridRows(readFromReadingList: readFromList, offersTextBy: offersTextBy), id: \.self) { row in
                rowLayout {
                    ForEach(row, id: \.self) { item in
                        control(item)
                    }
                }
            }

            // A book read from its saved text says that its file isn't here
            // (FR115), after the last button, so no control moves for it.
            if session.snapshot?.missingFiles != nil, let note = session.reader?.savedTextNote {
                Text(note)
                    .font(.footnote)
                    .phoneSecondaryText()
                    .phoneWholeWords()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// What stands in Book content's place (FR78): the plain text, the
    /// formatted text, or, while Show text as says Hidden, nothing, so Play's
    /// row is the first thing on the screen. Either text has Book content's
    /// height.
    @ViewBuilder
    private func bookText(scaledLines: Double) -> some View {
        switch shownText {
        case .plain:
            PhoneBookContent(
                model: model,
                snapshot: session.snapshot,
                followsInBraille: { PhoneReaderView.followsInBraille }
            )
            .atBookContentHeight(scaledLines: scaledLines)
        case .formatted:
            if let reader = session.reader {
                // A view of each reader's own, as the Mac's reader is keyed
                // by its book: the page, and all the coordinator keeps of
                // it, belong to one book.
                PhoneFormattedText(model: model, reader: reader)
                    .id(ObjectIdentifier(reader))
                    .atBookContentHeight(scaledLines: scaledLines)
            }
        case .hidden:
            EmptyView()
        }
    }

    /// How the screen shows the book's text now
    /// (`PhoneReaderControls.textShown`); the plain text with no book open.
    private var shownText: BookContentMode {
        guard let reader = session.reader else { return .plain }
        // The prompt is read here, not watched: it comes and goes with a
        // change of the snapshot's isLoading, which redraws the screen.
        return PhoneReaderControls.textShown(
            mode: textMode.mode(of: reader),
            isAudioBook: reader.isAudioBook,
            isLoading: session.snapshot?.isLoading ?? true,
            isLocked: reader.unlockPrompt != nil
        )
    }

    /// One control of Play's row: Play always at Play's height, the skips at
    /// it too beside Play, so the row is one even band to find by touch.
    private func playRowControl(_ item: PhoneReaderControl) -> some View {
        control(item)
            .frame(height: item == .play || !typeSize.isAccessibilitySize ? playHeight : nil)
    }

    /// The book's title, with the Mac's prefix for a book read from the
    /// Reading List, read from the snapshot, so the title follows a book
    /// that leaves the list while it is open.
    private var title: String {
        guard let snapshot = session.snapshot else { return "" }
        // A temporary book says so before its title (FR131), as its window does on the Mac.
        if session.reader?.book.belongsToSharedLibrary == false {
            return SentenceWording.labelled(TemporaryBookWording.windowTitlePrefix, snapshot.title)
        }
        guard snapshot.isReadFromReadingList else { return snapshot.title }
        return SentenceWording.labelled(ReadingListReaderWording.windowTitlePrefix, snapshot.title)
    }

    /// Why the book couldn't load, once loading has ended.
    private var loadFailure: String? {
        guard session.snapshot?.isLoading == false else { return nil }
        return session.reader?.loadErrorMessage
    }

    // MARK: - The Controls

    /// The UIKit control for `item`, with what it does.
    private func control(_ item: PhoneReaderControl) -> some View {
        let model = model
        return PhoneControl(
            describe: { model.description(of: item) },
            activate: action(for: item),
            increment: adjustment(for: item, up: true),
            decrement: adjustment(for: item, up: false),
            perform: performAction,
            focusKind: item.focusKind,
            showsValue: [.navigationUnit, .speed, .sleepTimer, .showTextAs, .showTextBy].contains(item),
            rotors: rotors(for: item),
            menuItems: menuItems(for: item),
            refreshesEverySecond: item == .sleepTimer,
            hiddenFromVoiceOver: item.isHiddenFromVoiceOver(hidingSkips: Self.hidesSkips)
        )
        .frame(maxWidth: .infinity)
    }

    /// The same command handles VoiceOver's action and the touch menu.
    private func performAction(_ action: PhoneControlAction) {
        if case .chooseStep(let forward, _) = action {
            unitDirection = forward ? .forward : .backward
            openSheet(of: .navigationUnit, from: .navigationUnit)
        } else {
            model.perform(action)
        }
    }

    /// Book Actions opens on activation. The skips and Navigation unit
    /// offer their VoiceOver actions in a menu on touch and hold.
    private func menuItems(for item: PhoneReaderControl) -> (@MainActor () -> [UIMenuElement])? {
        if item == .bookActions { return { bookActionsMenu() } }
        guard item.isSkip || item == .navigationUnit else { return nil }
        return {
            (model.description(of: item)?.actions ?? []).map { action in
                UIAction(title: action.name) { _ in
                    // Let the menu start closing before presenting a sheet.
                    Task { @MainActor in performAction(action) }
                }
            }
        }
    }

    /// The Book Actions menu's items (FR51), made as it opens: each is its
    /// old button's label, and opens that button's sheet. Its second line is
    /// the key that does the same, while a hardware keyboard is connected
    /// (FR22). Focus comes back to Book Actions when the sheet closes, since
    /// the item's own button isn't on screen.
    ///
    /// The book's own commands follow its sheets, each only for a book
    /// it applies to (`PhoneBookActionCommand.commands(for:)`):
    /// Edit Audio… for an audiobook whose audio can be edited (FR61),
    /// Describe Pictures… for a book whose pictures TextMouth can describe, and
    /// Move to Library… for an episode or article in its feed (FR101).
    /// Search Library, Release Media Controls and Sync Now use their key
    /// handlers. Progress and the two Speak Info commands end the menu.
    private func bookActionsMenu() -> [UIMenuElement] {
        let model = model
        guard let reader = model.reader else { return [] }
        let menu = PhoneBookMenu(book: reader.book, library: reader.libraryViewModel)
        let keys = readerShortcuts.namedKeys()
        #if DEBUG && targetEnvironment(simulator)
        if let folder = PhoneLaunchRequest.noteFolder("TEXTMOUTH_UI_BOOK_ACTIONS", ProcessInfo.processInfo.environment) {
            advanceForMenuTest(from: menu.book, signal: folder.appendingPathComponent("advance")) { title in
                PhoneLaunchRequest.note("loaded \(title)", in: folder) // l10n: no (test diagnostic)
            }
        }
        #endif

        var items: [UIMenuElement] = PhoneReaderControl.bookActionItems.compactMap { item in
            guard let description = model.description(of: item) else { return nil }
            return menu.action(description.label, key: keys.words(for: PhoneShortcuts.shortcut(for: item))) { book in
                guard item.sheet?.holdsWork == true else { return onScreen(.sheet(item), for: book) }
                // A closed reader no longer supplies the details for an
                // EPUB or audiobook. Use the Library's off-main read.
                let subject: PhoneReaderSheetContent.Subject
                if item == .bookInfo, session.reader !== reader {
                    let info = await LibraryBookInfoReader.system.info(for: book)
                    guard readerShortcuts.available(), let row = menu.resolve() else { return }
                    subject = .init(row, from: reader, info: info)
                } else {
                    subject = .init(book, from: reader)
                }
                sheetOpener = .bookActions
                presentReaderSheet(item.sheet, for: subject)
            }
        }
        // A temporary book can be kept (FR131): first of the menu, and there for no other book. It stays open, and goes
        // on playing if it plays.
        if !menu.book.belongsToSharedLibrary, TemporaryBookSessions.shared.offersSave {
            items.insert(menu.action(TemporaryBookWording.saveToLibrary) { book in
                _ = await TemporaryBookSessions.shared.save(book.id, goesOn: true)
            }, at: 0)
        }
        let isTranscribed = TranscribedBooks.shared.contains(menu.book.id)
        items += PhoneBookActionCommand.commands(for: menu.book, isTranscribed: isTranscribed).map { command in
            // Capture this run as the menu opens. If it finishes
            // meanwhile the old Cancel cannot start another run.
            if command == .describePictures, let job = PictureDescriptionJobs.shared.cancellable[menu.book.id] {
                return menu.action(PictureWording.cancelCommand) { _ in job.cancel() }
            }
            return menu.action(command.title, key: keys.words(for: PhoneShortcuts.shortcut(for: command))) { book in
                await perform(command, on: book, in: menu.library)
            }
        }
        items += PhoneBookEditCommand.commands(for: reader).map { command in
            menu.action(command.title) { book in
                await PhoneFileEditorHub.shared.perform(command, on: book, in: menu.library, from: .reader)
            }
        }
        if let offered = BookPasswordRequest(menu.book) {
            items.append(menu.action(offered.title) { book in
                guard let request = menu.passwordRequest(for: book, changing: offered.changing) else {
                    PhoneAnnouncer.say(ProtectionWording.unavailable, after: VoiceOverAnnouncer.afterSheetDelay)
                    return
                }
                sheetOpener = .bookActions
                passwordRequest = request
            })
        }

        // Capture the key's handler at opening. Search Library and Sync
        // Now survive a change of reader. Release still tests this book.
        items += [ShortcutAction.searchLibrary, .releaseMediaControls, .syncNow].compactMap { command in
            guard menuRefusal(command, in: reader) == nil, let run = readerHandler(command) else { return nil }
            return menu.action(command.title, key: keys.words(for: command)) { _ in
                guard readerShortcuts.available() else { return }
                if let reason = menuRefusal(command, in: reader) {
                    PhoneAnnouncer.say(reason)
                } else {
                    run()
                }
            }
        }
        // Progress belongs to the whole library, even if the book is removed.
        let progress = PhoneProgressCommand.offered(
            importing: PhoneImportCopier.shared.isUnderWay,
            downloading: menu.library.feedDownloadProgress.state.isRunning
        )
        items += progress.map { command in
            UIAction(title: command.title, subtitle: keys.words(for: command.shortcut)) { _ in
                command.announceAfterMenu(in: menu.library)
            }
        }
        items += PhoneSpeakInfo.details.map { detail in
            menu.action(PhoneSpeakInfo.title(of: detail), key: keys.words(for: PhoneSpeakInfo.shortcut(of: detail))) { _ in
                _ = model.speakInfo(detail, afterMenu: true, for: reader)
            }
        }
        return items
    }

    #if DEBUG
    /// Q91. The interface test gives the signal only after it finds a real
    /// menu item. Send the notification a finished book sends, without a
    /// request for audio. The reader under a menu can be hidden from XCTest,
    /// so report the second book's arrival through the test's own folder.
    private func advanceForMenuTest(from book: Book, signal: URL, loaded: @escaping @MainActor (String) -> Void) {
        guard let next = session.library.library.books.first(where: { $0.id != book.id }) else { return }
        let request = ReaderAutoplayRequest(bookID: next.id, previousBookID: book.id, createdAt: Date())
        Task { @MainActor [weak session] in
            var sent = false
            for _ in 0..<600 {
                // End a cancelled probe without posting the signal later.
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard let session else { return }
                if sent {
                    guard let page = session.snapshot, page.bookID == next.id, !page.isLoading else { continue }
                    loaded(page.title)
                    return
                }
                guard session.reader?.book.id == book.id else { return }
                guard (try? String(contentsOf: signal, encoding: .utf8)) == book.title else { continue }
                sent = true
                NotificationCenter.default.post(name: .continueToNextBook, object: nil, userInfo: request.notificationUserInfo)
            }
        }
    }
    #endif

    /// A menu opened before sync reported a large removal must never
    /// confirm it. Check this again at the press, before running the key's command.
    /// Controls that another book took meanwhile are none to release.
    private func menuRefusal(_ command: ShortcutAction, in reader: ReaderViewModel) -> String? {
        switch command {
        case .syncNow:
            return PhoneSyncSettingsModel.readerSyncRefusal(SyncCenter.shared.status, recovering: session.library.indexRecovery != nil)
        case .releaseMediaControls:
            return !reader.hasClosed && reader.canReleaseMediaControls ? nil : MediaControlsWording.notHeld
        default:
            return nil
        }
    }

    /// A search result, a spoken passage and a timer's Play need the
    /// chosen book on screen. Settings, Export and the other commands
    /// can leave the next book there.
    private enum ReaderAction {
        case sheet(PhoneReaderControl)
        case spokenPassage
    }

    /// Opening a row leaves the playing book going behind it. Wait for
    /// a reopened book to load before asking it for places in its text.
    private func onScreen(_ action: ReaderAction, for book: Book) {
        if session.reader?.book.id != book.id {
            guard let opened = session.open(book) else { return }
            whenReopened = (opened.readerID, action)
            finishReopening()
        } else {
            take(action)
        }
    }

    /// A different opening or leaving the reader withdraws the command.
    private func finishReopening() {
        guard let pending = whenReopened else { return }
        guard let reader = session.reader, reader.readerID == pending.readerID, !reader.hasClosed else {
            whenReopened = nil
            return
        }
        guard !reader.isLoading else { return }
        whenReopened = nil
        guard readerShortcuts.available(), loadFailure == nil else { return }
        take(pending.action)
    }

    /// Use the same focus and refusal rules as a press before the advance.
    private func take(_ action: ReaderAction) {
        switch action {
        case .sheet(let item): openSheet(of: item, from: .bookActions)
        case .spokenPassage: model.goToSpokenPassage(afterMenu: VoiceOverLanding.shared.afterMenu)
        }
    }

    /// Does `command`, a command of the Book Actions menu that opens no sheet
    /// of the reader's, for the chosen book, as the Mac's Book menu takes it.
    ///
    /// - Edit Audio… (FR61) hands the book to the way in the Library row's
    ///   command uses (`AudioEditorLauncher.edit`), so the same editor opens
    ///   by the same steps: the book's reader closes first, since a save
    ///   replaces the file it plays, this screen is left for the Library
    ///   if it still shows that book (`PhoneAppModel.closeReader(ofBook:)`), and whichever book plays is
    ///   paused and stays paused once the editor has closed.
    /// - Describe Pictures…: VoiceOver says that the work began, about once
    ///   a minute how far a long run is, and what it did.
    /// - Go to Spoken Passage (FR78) is the model's, which says what the
    ///   command says a moment later, as every answer is said.
    /// - Move to Library… (FR101) opens the sheet the Library row's command
    ///   opens, over this screen. The book stays open through the move, and one
    ///   that plays plays on: the reader follows its book's package, as on the
    ///   Mac.
    @MainActor
    private func perform(_ command: PhoneBookActionCommand, on book: Book, in library: LibraryViewModel) async {
        switch command {
        case .goToSpokenPassage:
            onScreen(.spokenPassage, for: book)
        case .editAudio:
            AudioEditorLauncher.edit(book, in: library, from: nil)
        case .transcribe, .retranscribe, .cleanUpTranscript, .deleteTranscript:
            // The Mac's own commands, whose sheet and questions the root shows over the reader (DR27).
            if let audioCommand = command.audioCommand(for: book) {
                PhoneTranscriptionHub.shared.perform(audioCommand, in: library, from: .reader)
            }
        case .attachTranscript:
            PhoneTranscriptionHub.shared.chooseTranscriptFile(for: book, from: .reader)
        case .describePictures:
            VoiceOverAnnouncer.announce(PictureWording.describing)
            let said = await library.describePictures(of: book) { progress in
                // At low priority: it waits for whatever VoiceOver reads.
                VoiceOverAnnouncer.announce(progress, priority: .low)
            }
            PictureDescriptionJobs.shared.whenActive { VoiceOverAnnouncer.announce(said) }
        case .moveToLibrary:
            PhoneFeedsHub.shared.moveFromReader(book, in: library)
        case .reloadFromWeb:
            // As the Mac's Book menu runs it: said as it begins, and what came of it (FR69).
            await library.reloadFromWebSayingOutcome(bookID: book.id)
        }
    }

    /// Remember the button or menu that opened the sheet. A refused search leaves focus alone.
    private func openSheet(of item: PhoneReaderControl, from opener: PhoneReaderControl) {
        if item == .searchInBook, !model.openSearch() { return }
        sheetOpener = opener
        presentReaderSheet(item.sheet)
    }

    /// A key goes to the book on screen. Menu items supply their own
    /// row and reader ID, including when that reader has closed.
    private func presentReaderSheet(_ destination: PhoneReaderSheet?, for chosen: PhoneReaderSheetContent.Subject? = nil) {
        guard destination?.holdsWork == true else {
            sheet = destination
            return
        }
        guard let reader = session.reader else { return }
        let subject = chosen ?? .init(reader.libraryViewModel.bookByID(reader.book.id) ?? reader.book, from: reader)
        // A selection in the new reader must never enter the old book's export.
        guard destination == .export, reader.readerID == subject.readerID else {
            sheetBook = subject
            sheet = destination
            return
        }
        let previous = sheet
        reader.selectionForExport(showing: shownText, plain: {
            let view = PhoneFocusRegistry.shared.view(for: .bookContent) as? PhoneBookTextView
            return view?.selectionForExport(of: reader)
        }) { words in
            // A late web reply must not replace another sheet or
            // present a book that has been removed in the meantime.
            guard sheet == previous, bookIsShown, chosen != nil || session.reader === reader else { return }
            let target = PhoneBookMenu(book: subject.book, library: reader.libraryViewModel)
            guard target.resolve() != nil else { return }
            var selection = subject
            selection.selectedText = words
            sheetBook = selection
            sheet = destination
        }
    }

    /// Whether the reader is the screen shown, under any sheets, and its
    /// book is here and unlocked.
    private var bookIsShown: Bool {
        TextMouthAppDelegate.model.path.last == .reader
            && session.reader?.unlockPrompt == nil && session.reader?.cloudPhase == nil
    }

    /// Keyboard commands belong only to the unobstructed book on screen.
    private var readerShortcuts: PhoneShortcuts {
        PhoneShortcuts(kind: .reader, actions: PhoneShortcuts.reader, available: {
            bookIsShown && sheet == nil && bookmarkToRemove == nil
                && session.snapshot?.errorAlert == nil && session.snapshot?.scanQuestion == nil && !speechRefusalShows.wrappedValue
                && !session.library.showError && PhoneImportCopier.shared.question == nil
        }, target: { .reader(session.reader.map(ObjectIdentifier.init)) }, secondarySkip: { forward in
            guard let reader = session.reader else { return }
            let unit = model.steps(of: reader, secondary: true).unit(forward: forward)
            model.perform(.secondSkip(forward: forward, unit: unit))
        }, presentingSheet: { sheet != nil }, inSheet: sheetShortcuts, handler: readerHandler)
    }

    /// The commands a sheet over the reader takes (FU89). Its kind leaves out
    /// every one that needs the book in front, by the Mac's own rule
    /// (`ShortcutAction.needsTheOpenBook`).
    private func sheetShortcuts(isOnlySheet: Bool) -> PhoneShortcuts {
        let shown = sheet
        return PhoneShortcuts(
            kind: .readerSheet, actions: PhoneShortcuts.reader, available: { bookIsShown },
            target: { .reader(session.reader.map(ObjectIdentifier.init)) },
            presentingSheet: { sheet != nil && sheet != shown },
            handler: { sheetHandler($0, in: isOnlySheet ? shown : nil) }
        )
    }

    /// What `command`'s key does in a sheet over the reader. `ours` is the
    /// reader's own sheet while no other lies on it: it alone closes, or gives
    /// its place to another, at a key.
    private func sheetHandler(_ command: ShortcutAction, in ours: PhoneReaderSheet?) -> PhoneShortcuts.Handler? {
        guard let run = readerHandler(command) else { return nil }
        if let asked = PhoneShortcuts.controls[command]?.sheet {
            switch ours?.answer(toKeyFor: asked) {
            case .closes: return { sheet = nil }
            case .givesWay: return { if asked != .search || model.openSearch() { presentReaderSheet(asked) } }
            case .stays, nil: return nil
            }
        }
        // These commands leave the reader's screen, or cover it. Move to Library… does only for a book that is in a feed.
        guard command == .goToLibrary || command == .searchLibrary
            || (command == .moveToLibrary && session.reader?.book.isFeedItem == true) else { return run }
        guard let ours, !ours.holdsWork else { return nil }
        return {
            commandAfterSheet = command
            sheet = nil
        }
    }

    /// A shortcut belongs only to the current reader. Use its latest
    /// library row, as for a menu item pressed without an advance.
    private func performKey(_ choice: PhoneBookActionCommand, in reader: ReaderViewModel) async {
        guard session.reader === reader else { return }
        let target = PhoneBookMenu(book: reader.book, library: reader.libraryViewModel)
        if let book = target.resolve(saying: { PhoneAnnouncer.say($0) }) {
            await perform(choice, on: book, in: target.library)
        }
    }

    /// Buttons, menu items and adjustable controls all use the reader's own
    /// feedback. Only an adjustment needs its value spoken explicitly.
    /// Not private, for `PhoneMediaCommandsTests`.
    func readerHandler(_ command: ShortcutAction) -> PhoneShortcuts.Handler? {
        if command == .goToLibrary { return { TextMouthAppDelegate.model.path = PhoneRoute.leavingReader(TextMouthAppDelegate.model.path) } }
        // Play and Go To can wait for loading to finish, as their buttons do.
        // The app's progress and sync commands need no book content either.
        guard let reader = session.reader, !reader.hasClosed, loadFailure == nil,
              !reader.isLoading || PhoneShortcuts.common.contains(command) || command == .goToPage else { return nil }
        if let item = PhoneShortcuts.controls[command] {
            if item == .showTextAs { return { model.showTextTheNextWay(byShortcut: true) } }
            if let destination = item.sheet {
                return {
                    if item == .searchInBook, !model.openSearch() { return }
                    keyboardOpener = PhoneShortcutReturn()
                    goTo = (isFromText: item == .goTo && reader.formattedText?.holdsListener == true, hasJumped: false)
                    presentReaderSheet(destination)
                }
            }
            return action(for: item)
        }
        switch command {
        case .searchLibrary:
            return {
                let app = TextMouthAppDelegate.model
                guard app.path.last == .reader else { return }
                app.path = PhoneRoute.showingLibrarySearch(on: app.path)
            }
        case .whereAmIFull: return { model.whereAmIFullSummary() }
        case .cycleForwardNavigationUnit, .cycleBackwardNavigationUnit:
            return {
                let forward = command == .cycleForwardNavigationUnit
                let current = model.steps(of: reader).unit(forward: forward)
                let next = PlaybackSkipUnitPolicy.unit(after: current, up: true, in: model.offeredUnits(of: reader))
                model.choose(next, direction: forward ? .forward : .backward)
                PhoneAnnouncer.say(model.steps(of: reader).value)
            }
        case .increaseSpeed, .decreaseSpeed:
            return {
                model.adjustSpeed(up: command == .increaseSpeed)
                if let value = model.description(of: .speed)?.value { PhoneAnnouncer.say(value) }
            }
        case .nextHeading, .previousHeading, .nextBookmark, .previousBookmark:
            return {
                model.moveOnScreen(forward: command == .nextHeading || command == .nextBookmark,
                                   unit: command == .nextHeading || command == .previousHeading ? .heading : .bookmark,
                                   source: .command)
            }
        case .copyReadingPosition: return { model.copyReadingPosition() }
        case .restartSleepTimer: return { model.restartOrStartLastSleepTimer() }
        case .speakInfo, .speakFullInfo: return { _ = model.speakInfo(command == .speakInfo ? .brief : .full) }
        // Its key answers in a book that holds no controls too, as on the Mac.
        case .releaseMediaControls: return { reader.releaseMediaControls() }
        case .moveBetweenContentAndControls:
            return { moveBetweenContentAndControls(reader) }
        default:
            guard let choice = PhoneShortcuts.bookCommands[command] else {
                return PhoneShortcuts.commonHandler(command, library: session.library)
            }
            // In a book that the command isn't for, its key says so, as on the Mac, and opens nothing.
            guard choice.isOffered(for: reader.book) else {
                return { Task { @MainActor in await performKey(choice, in: reader) } }
            }
            return {
                Task { @MainActor in
                    // Reload from Web opens nothing, so a sheet may be open.
                    guard choice == .reloadFromWeb ? bookIsShown : readerShortcuts.available(), session.reader === reader,
                          choice.isOffered(for: reader.book) else { return }
                    // A shortcut has no menu to wait for.
                    if choice == .goToSpokenPassage {
                        model.goToSpokenPassage()
                        return
                    }
                    if choice == .moveToLibrary { keyboardOpener = PhoneShortcutReturn() }
                    await performKey(choice, in: reader)
                    // The download may have disappeared before presentation.
                    if choice == .moveToLibrary, !PhoneFeedsHub.shared.isMovingToLibrary { keyboardOpener = nil }
                }
            }
        }
    }

    /// A listener explicitly pressed Control-Tab. Follow the Mac's direction
    /// and the formatted reader's own memory of the spoken paragraph.
    private func moveBetweenContentAndControls(_ reader: ReaderViewModel) {
        let registry = PhoneFocusRegistry.shared
        let plain = registry.view(for: .bookContent) as? PhoneBookTextView
        let inContent = plain?.hasFocus == true || reader.formattedText?.focusIsInView() == true
            || reader.formattedText?.owesFocus == true
        switch shownText.move(focusIsInContent: inContent) {
        case .toControls:
            reader.formattedText?.focusWentElsewhere()
            VoiceOverLanding.shared.arrive(at: .view { registry.view(for: .play) }, immediately: true)
        case .intoFormattedText: reader.formattedText?.focusLastOrSpokenBlock()
        case .intoPlainText:
            VoiceOverLanding.shared.arrive(at: .view { registry.view(for: .bookContent) }, immediately: true)
        case .sayHidden: VoiceOverAnnouncer.announce(BookContentWording.contentIsHidden)
        }
    }

    /// A keyboard-opened sheet has no fallback menu or toolbar control.
    /// Consume its opener even if a different screen is now in front.
    private func restoreKeyboardOpener() -> Bool {
        guard let keyboardOpener else { return false }
        self.keyboardOpener = nil
        if readerShortcuts.available() { keyboardOpener.restore() }
        return true
    }

    /// What activating `item` does.
    private func action(for item: PhoneReaderControl) -> (@MainActor () -> Void)? {
        let model = model
        switch item {
        case .bookContent, .speed, .bookActions:
            // Book content and Speed have no action; Book Actions opens its menu.
            return nil
        case .play:
            return { model.togglePlayPause() }
        case .whereAmI:
            return { model.whereAmI() }
        case .skipBackward:
            return { model.moveOnScreen(forward: false, source: .command) }
        case .skipForward:
            return { model.moveOnScreen(forward: true, source: .command) }
        case .addBookmark:
            return { toggleBookmark() }
        case .returnToPlace:
            return { model.returnToPreviousPlace() }
        case .showTextAs:
            return { model.showTextTheNextWay() }
        case .showTextBy:
            return { model.showTextByTheNextScope() }
        case .searchInBook, .navigationUnit, .bookmarks, .headings, .goTo, .sleepTimer, .bookInfo, .export:
            return { openSheet(of: item, from: item) }
        case .previousInFolder, .nextInFolder, .previousInReadingList, .nextInReadingList:
            // The Mac's four commands (FR88): the model makes the move and
            // says which book it went to, or why none.
            guard let move = item.bookMove else { return nil }
            return { model.go(move) }
        }
    }

    /// Adds a bookmark at the place, or removes the one there. One with a
    /// note asks first, in the sheet in front if a key was pressed in one: the
    /// reader's own alert can't show over it.
    private func toggleBookmark() {
        guard let removal = model.bookmarkToConfirmRemoving else { return model.toggleBookmark() }
        let window = PhoneFocusRegistry.shared.view(for: .play)?.window as? MagicTapWindow
        guard let front = window?.sheetInFront else {
            bookmarkToRemove = removal
            return
        }
        let question = UIAlertController(
            title: removal.title, message: removal.bookmark.label, preferredStyle: .alert
        )
        question.addAction(UIAlertAction(title: PhoneReaderWording.remove, style: .destructive) { [model] _ in
            model.confirmBookmarkRemoval(removal)
        })
        question.addAction(UIAlertAction(title: CommonWording.cancel, style: .cancel))
        front.present(question, animated: true)
    }

    /// `item`'s own rotors: Play's, while their flag is on; none otherwise.
    private func rotors(for item: PhoneReaderControl) -> (@MainActor (UIView) -> [UIAccessibilityCustomRotor])? {
        guard item == .play, Self.playRotorsEnabled else { return nil }
        let model = model
        return { element in Self.playRotors(on: element, model: model) }
    }

    /// What adjusting `item` up or down does, by `PhoneReaderControl
    /// .adjustment`: Play moves by the unit, Navigation unit steps through the
    /// units, and Speed steps the speed.
    private func adjustment(for item: PhoneReaderControl, up: Bool) -> (@MainActor () -> Void)? {
        let model = model
        switch item.adjustment {
        case .move?:
            // Up is forward, as Voice Dream's and Apple's "increase" have it.
            return { model.moveOnScreen(forward: up, source: .adjustingPlay) }
        case .unit?:
            return { model.adjustUnit(up: up) }
        case .speed?:
            return { model.adjustSpeed(up: up) }
        case nil:
            return nil
        }
    }

    // MARK: - Sheets

    /// The sheet's content: Navigation unit's choices here, the panels'
    /// sheets from `PhoneReaderSheetContent`.
    @ViewBuilder
    private func sheetView(_ shown: PhoneReaderSheet) -> some View {
        if shown == .navigationUnit, let reader = session.reader {
            let steps = model.steps(of: reader)
            let selected = unitDirection.map { steps.unit(forward: $0 == .forward) }
                ?? (steps.forward == steps.backward ? steps.forward : nil)
            PhoneChoiceSheet(
                title: unitDirection.map { $0 == .forward ? ShortcutAction.skipForward.title : ShortcutAction.skipBackward.title }
                    ?? PhoneReaderVocabulary.navigationUnit,
                choices: model.offeredUnits(of: reader).map { PhoneChoice(id: $0, label: $0.title) },
                selected: selected,
                onChoose: { model.choose($0, direction: unitDirection) }
            )
        } else if let reader = session.reader {
            PhoneReaderSheetContent(
                sheet: shown,
                reader: reader,
                subject: sheetBook,
                noteJumped: { [model] in
                    model.noteJumped()
                    goTo.hasJumped = shown == .goTo
                },
                playBook: { [model] in model.playScreenBookUnlessUnderWay(ifItIs: reader) },
                library: reader.libraryViewModel,
                pauseBookForPreview: { [session] in session.pauseBookForPreview() },
                beginHold: { [session] name in session.beginHold(name) }
            )
        }
    }

    /// A sheet closed: the text follows a jump made in it, and focus returns
    /// to the control that opened it, or to Play when that control has left
    /// the screen (the Sleep Timer under Play, its timer turned off in the
    /// sheet: `PhoneReaderControl.focusTarget`).
    private func sheetClosed() {
        if sheet?.holdsWork != true { sheetBook = nil }
        unitDirection = nil
        model.invalidate()
        model.placeDidMove?()
        // A key opened another sheet in its place, and focus goes there.
        guard sheet == nil else { return }
        let returnsIntoText = goTo == (true, true)
        goTo = (false, false)
        if let command = commandAfterSheet {
            commandAfterSheet = nil
            keyboardOpener = nil
            sheetOpener = nil
            readerHandler(command)?()
            return
        }
        // The paragraph Go To was asked for from may have gone with its page.
        if returnsIntoText, readerShortcuts.available() {
            keyboardOpener = nil
            session.reader?.returnIntoText()
            return
        }
        if restoreKeyboardOpener() { return }
        guard let opener = sheetOpener else { return }
        sheetOpener = nil
        let timerRuns = session.reader?.sleepTimerService.isActive ?? false
        returnFocus(to: PhoneReaderControl.focusTarget(returningTo: opener, timerRuns: timerRuns).focusKind)
    }

    /// Returns VoiceOver to the control of `kind` once what was over the
    /// reader has closed: asked only if VoiceOver comes back
    /// elsewhere (`PhoneFocusRegistry.returnVoiceOver`). While `unless`
    /// answers true, focus is left where it is.
    private func returnFocus(to kind: PhoneControlKind, unless skip: @escaping @MainActor () -> Bool = { false }) {
        PhoneFocusRegistry.shared.returnVoiceOver(to: kind, unless: skip)
    }

    /// The Speech Stopped sheet went away: focus returns to Play (the spec,
    /// "While the book is loading, or can't load"), unless the sheet was only
    /// put aside, for a panel or the report is still kept, since focus is
    /// then on what came over it.
    private func speechRefusalDismissed() {
        returnFocus(to: .play) { [session] in
            sheet != nil || session.snapshot?.hasSpeechRefusalReport == true
        }
    }

    /// The error alert, or the question about a scan, closed: focus returns to Play unless a retry that
    /// failed again has presented a fresh alert, which VoiceOver is on
    /// (`PhoneErrorAlertPlan.returnsFocusToPlay`).
    private func errorAlertClosed() {
        returnFocus(to: .play) { [session] in
            !PhoneErrorAlertPlan.returnsFocusToPlay(errorAlertNow: session.snapshot?.errorAlert)
        }
    }

    /// Whether the Speech Stopped sheet shows: while the reader keeps a
    /// report and nothing else is over the reader. Closed by its own Close,
    /// or by the system putting it away, which closes the report too.
    private var speechRefusalShows: Binding<Bool> {
        Binding(
            get: {
                PhoneSpeechRefusalPresentation.shows(
                    hasReport: session.snapshot?.hasSpeechRefusalReport == true,
                    panelSheetShows: sheet != nil,
                    errorAlertShows: session.snapshot?.errorAlert != nil,
                    otherAlertShows: bookmarkToRemove != nil || session.snapshot?.scanQuestion != nil
                )
            },
            set: { shown in
                // Put aside for a panel or an alert, SwiftUI doesn't call
                // this; a swipe down does, and closes the report.
                if !shown { session.reader?.closeSpeechRefusalReport() }
            }
        )
    }

    // MARK: - Arrival

    /// The reader's screen has appeared: VoiceOver lands on Play
    /// (`landOnPlay`), and the title is said after it with low priority.
    private func arrive() {
        guard let snapshot = session.snapshot else { return }
        // Don't repeat a previous book's name over a new reader or the Library.
        let sayTitle: @MainActor () -> Void = { [weak session] in
            PhoneAnnouncer.sayResult(snapshot.title) {
                session?.snapshot?.bookID == snapshot.bookID && session?.snapshot?.title == snapshot.title
                    && PhoneAnnouncer.canHearReader(session?.reader)
            }
        }
        // A book that is being downloaded has no Play to land on; the cloud view takes VoiceOver, and it lands on Play when the
        // controls come (`contentArrived`). A locked book's password panel covers Play, with VoiceOver in its password field,
        // and VoiceOver lands on Play once the book is unlocked (`PhoneUnlockOverlay`).
        if let reader = session.reader, model.canLandOnPlay(for: reader) {
            landOnPlay(onLanding: sayTitle)
        } else {
            sayTitle()
        }
    }

    /// Begins VoiceOver's arrival on Play (`VoiceOverLanding`): where the system lands it elsewhere, on Back or on Book
    /// content, it is asked to move to Play. `onLanding` runs on confirmation or when VoiceOver is off.
    private func landOnPlay(onLanding: (@MainActor () -> Void)? = nil) {
        let model = model
        guard let reader = model.reader, model.canLandOnPlay(for: reader) else { return }
        // Resolve again for both requests. The same screen can now hold a different book.
        VoiceOverLanding.shared.arrive(at: .view { [weak reader] in
            guard let reader, model.canLandOnPlay(for: reader) else { return nil }
            return PhoneFocusRegistry.shared.view(for: .play)
        }, onLanding: onLanding)
    }

    /// A load that takes more than 5 seconds says "Loading Moby-Dick" once,
    /// with low priority.
    private func sayLoadingIfSlow() async {
        guard let snapshot = session.snapshot else { return }
        guard session.snapshot?.isLoading == true, session.reader?.cloudPhase == nil else { return }
        try? await Task.sleep(for: .seconds(5))
        // Leaving the screen cancels this task, and `try?` swallows the
        // cancellation, so without this a book still loading and kept open
        // would be announced over the Library as the listener leaves.
        guard !Task.isCancelled else { return }
        // A book that is being downloaded says so itself; "Loading" would be a second, wrong word for it.
        if session.snapshot?.bookID == snapshot.bookID, session.snapshot?.isLoading == true,
           session.reader?.cloudPhase == nil, PhoneAnnouncer.canHearReader(session.reader) {
            PhoneAnnouncer.say(PhoneReaderVocabulary.loading(snapshot.title))
        }
    }

    // MARK: - The Rotors on Play

    /// The one flag the rotors on Play sit behind: off, the safe choice, until
    /// a first run shows a move inside a rotor's search can be silent and
    /// happens only when the listener flicks. A search VoiceOver makes when
    /// nobody flicked would move the place unasked (the spec, under "The
    /// rotors"; the engineering review's F20). Adjusting Play and Next
    /// Heading are the design; this is a second way.
    static let playRotorsEnabled = false

    /// Play's rotors: Headings as the system's heading rotor, then Pages and
    /// Bookmarks, each where the book has them. A flick down moves forward,
    /// as on every rotor, and a flick up back; each returns Play itself, so
    /// focus stays there and nothing is read but what the move says, or nil
    /// with nothing that way, which is VoiceOver's boundary sound.
    private static func playRotors(on play: UIView, model: PhoneReaderModel) -> [UIAccessibilityCustomRotor] {
        model.playRotorUnits.map { unit in
            let search = { [weak play, weak model] (predicate: UIAccessibilityCustomRotorSearchPredicate) -> UIAccessibilityCustomRotorItemResult? in
                guard let play, let model else { return nil }
                let moved = model.moveOnScreen(forward: predicate.searchDirection == .next, unit: unit, source: .command)
                return moved ? UIAccessibilityCustomRotorItemResult(targetElement: play, targetRange: nil) : nil
            }
            switch unit {
            case .heading:
                return UIAccessibilityCustomRotor(systemType: .heading, itemSearch: search)
            case .page:
                return UIAccessibilityCustomRotor(name: PhoneReaderWording.pagesRotor, itemSearch: search)
            default:
                return UIAccessibilityCustomRotor(name: PhoneReaderVocabulary.bookmarks, itemSearch: search)
            }
        }
    }

    /// Settings' Book content height, read from preferences as the reader is
    /// drawn (FR54).
    private static var contentHeight: PhoneBookContentHeight {
        PhoneDefaults.bookContentHeight(in: TextMouthRuntime.current.preferences)
    }

    /// Whether Settings' "Hide skip buttons from VoiceOver" is on, read from
    /// preferences as each control is drawn: Settings is reached from the
    /// Library, so the reader is drawn again after any change (FR54).
    private static var hidesSkips: Bool {
        PhoneDefaults.hidesSkipsFromVoiceOver(in: TextMouthRuntime.current.preferences)
    }

    /// Whether Settings' Move VoiceOver to the spoken paragraph is on, which
    /// the plain text follows as it followed Follow in Braille, read from
    /// preferences.
    private static var followsInBraille: Bool {
        FormattedTextFollowPolicy.movesVoiceOverPreference.read(from: TextMouthRuntime.current.preferences)
    }
}

private extension View {
    /// Gives the view Book content's height (FR48): the lines Settings
    /// choose, `scaledLines` at the text size in force, but never so tall
    /// that Play falls below the first screen at the largest text sizes.
    /// The share is of the reader's scroll view, the nearest container.
    func atBookContentHeight(scaledLines: Double) -> some View {
        containerRelativeFrame(.vertical) { visible, _ in
            CGFloat(PhoneReaderControls.bookContentHeight(scaled: scaledLines, visible: Double(visible)))
        }
    }
}

// MARK: - Protected Books

/// The password panel over the phone's reader while its book is locked
/// (FR41), and while it shows nothing beneath it is reachable by VoiceOver
/// (a modal element). The reader's arrival holds back while it shows
/// (`PhoneReaderView.arrive`), and once the book is unlocked focus goes to
/// Play, as when any book opens.
///
/// It watches the reader's prompt alone (`PhoneUnlockPromptWatcher`), never
/// the reader itself, as the cloud gate watches its phase
/// (`PhoneReaderCloudGate`): the reader publishes at every word it speaks,
/// and a view on the reader's screen that drew itself again at each word
/// closed a sheet presented from the screen (Export). The panel comes and
/// goes inside a stack, so the overlay keeps one identity throughout.
private struct PhoneUnlockOverlay: View {
    /// The open reader, or none.
    let reader: ReaderViewModel?
    /// Restore the reader only after the password panel goes away.
    let unlocked: @MainActor () -> Void
    /// Goes back to the library, as Back does.
    @Environment(\.dismiss) private var dismiss
    /// The reader's prompt, changing only when the prompt does.
    @StateObject private var watcher = PhoneUnlockPromptWatcher()

    var body: some View {
        // A stack, not a Group: a Group hands its modifiers to its contents,
        // and with no panel there would be nothing to watch the prompt go.
        ZStack {
            if let reader, let prompt = watcher.prompt(of: reader) {
                UnlockBookPanel(
                    title: reader.book.title,
                    // A temporary book's password is neither taken off nor remembered (FR131).
                    offersRemoval: reader.book.belongsToSharedLibrary,
                    offersRemembering: reader.book.belongsToSharedLibrary,
                    state: prompt,
                    onUnlock: { reader.submitUnlock($0) },
                    onCancel: { dismiss() }
                )
                // Behind the keyboard too: it comes a moment after the space made for it, and lets what is behind it through.
                .background { Color(.systemBackground).ignoresSafeArea() }
                // Before the escape, whose empty view would be a modal one as well.
                .accessibilityAddTraits(.isModal)
                // This modal panel sits over the reader without a separate
                // presentation. Its Cancel goes back to the Library.
                .phoneSheetEscape { dismiss() }
            }
        }
        // The same reader keeps the same watch; the next book's is a new one.
        .task(id: reader.map(ObjectIdentifier.init)) { watcher.watch(reader) }
        // From a prompt to none: unlocked, and focus goes to Play. (Cancel
        // leaves the screen with the panel still up, so nothing runs then.)
        .onChange(of: watcher.hasPrompt) { was, has in
            if has { VoiceOverLanding.shared.listenerActed() }
            if was && !has { unlocked() }
        }
    }
}

/// The password prompt of one reader (FR41), republished when it changes and
/// not when anything else of the reader does, as `PhoneCloudPhaseWatcher`
/// republishes its cloud phase.
@MainActor
private final class PhoneUnlockPromptWatcher: ObservableObject {
    /// The prompt of the reader being watched; nil when its book needs none, or no reader is open.
    @Published private(set) var watchedPrompt: UnlockPromptState?
    /// The subscription to the reader's `unlockPrompt`.
    private var subscription: AnyCancellable?
    /// The reader being watched, by identity.
    private var watched: ObjectIdentifier?

    /// Whether a prompt is up for the reader being watched.
    var hasPrompt: Bool { watchedPrompt != nil }

    /// The prompt to show for `reader`. Until the watch has moved to a reader
    /// that has just opened, the prompt held is the last reader's, so the new
    /// reader's own is read at once: no frame shows one book's panel over another.
    func prompt(of reader: ReaderViewModel) -> UnlockPromptState? {
        watched == ObjectIdentifier(reader) ? watchedPrompt : reader.unlockPrompt
    }

    /// Watches `reader`, or nothing.
    func watch(_ reader: ReaderViewModel?) {
        watched = reader.map(ObjectIdentifier.init)
        watchedPrompt = reader?.unlockPrompt
        subscription = reader?.$unlockPrompt
            .removeDuplicates()
            .sink { [weak self] new in
                // `$unlockPrompt` publishes just before the change, with the new value.
                MainActor.assumeIsolated { self?.watchedPrompt = new }
            }
    }
}

// MARK: - The Sleep Timer

extension PhoneSleepTimerWatcher {
    /// The reader's watcher: VoiceOver's focus read and moved through the
    /// focus registry, which asks for Play only if VoiceOver lands elsewhere.
    static func onTheReader() -> PhoneSleepTimerWatcher {
        PhoneSleepTimerWatcher(
            isFocusedOnTimer: {
                PhoneFocusRegistry.shared.view(for: .sleepTimer)?.accessibilityElementIsFocused() == true
            },
            requestFocus: { kind, unless in
                PhoneFocusRegistry.shared.returnVoiceOver(to: kind, unless: unless)
            }
        )
    }
}
