import SwiftUI
import TextMouthExport

extension ReaderViewModel {
    /// AppKit and UIKit count UTF-16 units in the view's own string.
    /// The same passage in the reader can spell an accent differently
    /// and give a different word at that offset.
    static func selectedPassage(_ selection: NSRange, in text: String?, showing visible: String) -> String? {
        guard selection.location != NSNotFound, selection.length > 0,
              let text, text == visible, let range = Range(selection, in: text) else { return nil }
        return String(text[range])
    }

    /// Snapshot the selection before presenting the sheet. Only the
    /// displayed text can provide it, and a web reply belongs to the
    /// reader and book that requested it.
    func selectionForExport(
        showing mode: BookContentMode,
        plain: () -> String?,
        then present: @escaping @MainActor (String?) -> Void
    ) {
        guard !isAudioBook, !isLoading, mode != .hidden else { present(nil); return }
        if mode == .plain { present(plain()); return }
        guard let page = formattedText else { present(nil); return }
        let id = book.id
        page.selectedTextForExport { [weak self, weak page] text in
            guard let self, !hasClosed, book.id == id else { return }
            present(formattedText === page ? text : nil)
        }
    }
}

#if os(macOS)
extension ReaderTextArea {
    /// A text input client may adjust a proposed range. Accept just the
    /// original extent, or let the Services requestor supply the selection.
    static func exactInputSelection(of client: NSTextInputClient) -> String? {
        let selection = client.selectedRange()
        var actual = selection
        guard selection.location != NSNotFound, selection.length > 0,
              let words = client.attributedSubstring(forProposedRange: selection, actualRange: &actual)?.string,
              actual == selection, words.utf16.count == selection.length else { return nil }
        return words
    }

    /// The paused SwiftUI text can supply its selection as a text input
    /// client or through AppKit's Services requestor. Use a pasteboard of
    /// this call's own for the latter, leaving the user's clipboard alone.
    /// Never offer text from another field in the window.
    static func selectionForExport(from responder: NSResponder?, showing visible: String) -> String? {
        guard let responder, !visible.isEmpty else { return nil }
        if let view = responder as? NSTextView {
            guard view.selectedRanges.count == 1 else { return nil }
            return ReaderViewModel.selectedPassage(view.selectedRange(), in: view.string, showing: visible)
        }
        if let client = responder as? NSTextInputClient, let words = exactInputSelection(of: client), visible.contains(words) {
            return words
        }
        // Services checks for the selector. A requestor may implement it
        // without declaring conformance to NSServicesMenuRequestor.
        guard let source = responder.validRequestor(forSendType: .string, returnType: nil) as? NSObject,
              source.responds(to: #selector(NSServicesMenuRequestor.writeSelection(to:types:))) else {
            return nil
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        guard (source as AnyObject).writeSelection?(to: board, types: [.string]) == true,
              let words = board.string(forType: .string), !words.isEmpty, visible.contains(words) else { return nil }
        return words
    }
}
#endif

extension View {
    /// Read the reader's weak host when the command arrives. SwiftUI can
    /// subscribe before the window attaches, and changing it draws no view.
    @MainActor
    func onWindowCommand(
        _ name: Notification.Name,
        hostWindow: @autoclosure @escaping @MainActor () -> PlatformWindow?,
        perform action: @escaping @MainActor () -> Void
    ) -> some View {
        onReceive(NotificationCenter.default.publisher(for: name)) { notification in
            guard WindowCommandRouting.accepts(notification, hostWindow: hostWindow()) else { return }
            action()
        }
    }
}

/// What a reader window does for the commands that act on its book as a
/// whole (FR05): File > Export… exports the book of the reader that takes
/// the command, and, when Playback settings say so, an Export button in the
/// toolbar does the same. The Export dialog opens as a sheet on the reader.
/// The Book menu's Edit Text in Default Editor and Edit Text With… open the
/// book's text in the user's own editor (`BookTextEditor`), and are
/// available only while the reader's book has text to edit. Its Transcribe
/// Audio… opens the Transcribe Audio sheet on the reader for an audiobook,
/// Attach Transcript… asks for a transcript file to make an
/// audiobook's transcript instead (FMT23), Clean Up Transcript
/// (Experimental)… opens the Clean Up sheet for a transcribed one, and
/// Delete Transcript… asks to delete a transcribed audiobook's
/// transcript. Its Edit Audio… opens an audiobook in the audio
/// editor (FR04), which first asks this reader to close, since editing
/// changes the audio it plays. Its Move to Library… opens Move to Library…'s
/// sheet for an episode or article in its feed (FR11, branch D), and the
/// reader follows its book's package as it moves into the library.
///
/// ReaderView attaches this in one line, as it attaches each of its parts,
/// so that its body stays well clear of the type checker's limit (board
/// #829); for the same reason, the commands this takes and the scene values
/// it publishes are steps of their own (`takingCommands(_:)`,
/// `publishingSceneValues(_:)`). The reader itself is not observed, so a
/// playing reader's frequent publishes never draw this again; only the
/// settings it shows, which books are transcribed, and which a transcript
/// is being attached to, are.
struct ReaderBookCommandsSupport: ViewModifier {
    /// The reader whose book the commands act on.
    let viewModel: ReaderViewModel
    /// The settings, observed for the toolbar's Export button.
    @ObservedObject private var settings: SettingsViewModel
    /// The Export dialog showing, or nil: one of the reader's panels
    /// (`ReaderPanels.export`), so that the report of a speech refusal waits
    /// while it shows.
    @Binding var exportModel: BookExportModel?
    /// Move to Library…'s sheet showing, or nil (FR11, branch D): one of the
    /// reader's panels too (`ReaderPanels.moveToLibrary`).
    @Binding var moveToLibrary: MoveToLibraryRequest?
    /// The reader's transcription dialogs (FR05), which the reader view
    /// keeps, so that the report of a speech refusal waits while one shows.
    @ObservedObject var transcription: TranscriptionPresenter
    /// Closes a list that is over the reader, such as Headings, and says
    /// whether a dialog may open now (`openDialog(_:)`).
    private let makesRoom: @MainActor () -> Bool
    /// Whether anything is over the reader, a list too (`openExport()`).
    private let isCovered: @MainActor () -> Bool
    /// Which audiobooks are transcribed (FR05), observed so Edit Text and
    /// Delete Transcript… follow the reader's book.
    @ObservedObject private var transcribedBooks = TranscribedBooks.shared
    /// Which audiobooks play a folder of tracks, whose manifest can be
    /// edited (FR17).
    @ObservedObject private var trackFolderBooks = TrackFolderBooks.shared
    /// Which audiobooks a transcript is being attached to (FMT23), observed
    /// so Attach Transcript… is dimmed for the reader's book while one is.
    @ObservedObject private var attachments = TranscriptAttachments.shared
    /// Observe a run starting or finishing, never its per-picture progress.
    @ObservedObject private var pictureJobs = PictureDescriptionJobs.shared

    /// The commands of `viewModel`'s book, opening the Export dialog through
    /// `exportModel`, Move to Library…'s sheet through `moveToLibrary`
    /// (FR11, branch D), and the transcription dialogs through
    /// `transcription`, each once `makesRoom` has said that it may, and
    /// Export only while `isCovered` says that nothing else has opened.
    init(
        viewModel: ReaderViewModel,
        exportModel: Binding<BookExportModel?>,
        moveToLibrary: Binding<MoveToLibraryRequest?> = .constant(nil),
        transcription: TranscriptionPresenter,
        makesRoom: @escaping @MainActor () -> Bool = { true },
        isCovered: @escaping @MainActor () -> Bool = { false }
    ) {
        self.viewModel = viewModel
        _settings = ObservedObject(wrappedValue: viewModel.settingsViewModel)
        _exportModel = exportModel
        _moveToLibrary = moveToLibrary
        _transcription = ObservedObject(wrappedValue: transcription)
        self.makesRoom = makesRoom
        self.isCovered = isCovered
    }

    func body(content: Content) -> some View {
        publishingSceneValues(takingCommands(content))
            .toolbar {
                if settings.showExportInReaderToolbar {
                    ToolbarItem {
                        ReaderExportToolbarButton(action: openExport)
                    }
                }
            }
            .sheet(item: $exportModel) { model in
                BookExportSheet(model: model, close: { exportModel = nil })
            }
            // What the move did is said once the sheet has closed (REV11 F6).
            .modifier(MoveToLibrarySheetPresentation(
                request: $moveToLibrary,
                library: viewModel.libraryViewModel,
                say: { [weak viewModel] message in VoiceOverAnnouncer.announce(message, from: viewModel?.hostWindow) }
            ))
            .modifier(TranscriptionPresentation(presenter: transcription))
            .modifier(ReaderPasswordCommand(viewModel: viewModel))
    }

    /// `view` taking the File and Book menus' commands for this reader, each
    /// when the reader's window, or a sheet over it, is key
    /// (`onWindowCommand`), and closing as the audio editor opens on its book.
    /// A step of its own, which the type checker reads apart from the rest
    /// of the body, so the body stays well clear of its limit (board #829).
    private func takingCommands(_ view: some View) -> some View {
        view
            .onWindowCommand(.exportBooks, hostWindow: viewModel.hostWindow) { openDialog(openExport) }
            .onWindowCommand(.editBookText, hostWindow: viewModel.hostWindow) { editText(choosingApp: false) }
            .onWindowCommand(.editBookTextWith, hostWindow: viewModel.hostWindow) { editText(choosingApp: true) }
            .onWindowCommand(.editBookManifest, hostWindow: viewModel.hostWindow) { editManifest(choosingApp: false) }
            .onWindowCommand(.editBookManifestWith, hostWindow: viewModel.hostWindow) { editManifest(choosingApp: true) }
            .onWindowCommand(.transcribeBookAudio, hostWindow: viewModel.hostWindow) { openDialog(transcribe) }
            .onWindowCommand(.attachBookTranscript, hostWindow: viewModel.hostWindow) { openDialog(attachTranscript) }
            .onWindowCommand(.describeBookPictures, hostWindow: viewModel.hostWindow) { describePictures() }
            .onWindowCommand(.cleanUpBookTranscript, hostWindow: viewModel.hostWindow) { openDialog(cleanUpTranscript) }
            .onWindowCommand(.deleteBookTranscript, hostWindow: viewModel.hostWindow) { openDialog(deleteTranscript) }
            .onWindowCommand(.editBookAudio, hostWindow: viewModel.hostWindow) { editAudio() }
            .onWindowCommand(.moveToLibrary, hostWindow: viewModel.hostWindow) { requestMoveToLibrary() }
            .onWindowCommand(.reloadFromWeb, hostWindow: viewModel.hostWindow) { reloadFromWeb() }
            .onReceive(NotificationCenter.default.publisher(for: .closeReaderForAudioEditing)) { notification in
                // The audio editor is opening on this reader's book.
                guard notification.object as? UUID == viewModel.book.id else { return }
                viewModel.hostWindow?.performClose(nil)
            }
    }

    /// `view` publishing which of the Book menu's commands the reader's book
    /// takes, as scene values: published whenever this reader's window is
    /// key, even while none of its views has keyboard focus, as when
    /// VoiceOver reads its text, since a focused value would leave the Book
    /// menu's commands unavailable then. A step of its own, as
    /// `takingCommands(_:)` is.
    private func publishingSceneValues(_ view: some View) -> some View {
        view
            .focusedSceneValue(
                \.canEditBookText,
                BookTextEditor.canEditText(of: viewModel.book, isTranscribed: transcribedBooks.contains(viewModel.book.id))
            )
            .focusedSceneValue(
                \.canEditBookManifest,
                BookManifestEditing.canEditManifest(of: viewModel.book, isTrackFolder: trackFolderBooks.contains(viewModel.book.id))
            )
            // Dimmed while a transcript is being attached to the book.
            .focusedSceneValue(
                \.canTranscribeBookAudio,
                TranscriptAttachments.canTranscribe(viewModel.book, attaching: attachments.bookIDs)
            )
            .focusedSceneValue(
                \.canAttachBookTranscript,
                TranscriptAttachments.canAttach(viewModel.book, attaching: attachments.bookIDs)
            )
            // A transcribed audiobook's transcript is cleaned up, an episode's
            // in its feed included: the transcript is the listener's own work.
            .focusedSceneValue(\.canCleanUpBookTranscript, hasTranscript)
            .focusedSceneValue(\.canDeleteBookTranscript, hasTranscript)
            .focusedSceneValue(\.canEditBookAudio, AudioEditorLauncher.canEdit(viewModel.book))
            .focusedSceneValue(\.canDescribeBookPictures, LibraryViewModel.canDescribePictures(of: viewModel.book))
            .focusedSceneValue(\.describingBookPictures, pictureJobs.cancellable[viewModel.book.id])
            // An episode or article in its feed moves into the library
            // (FR11, branch D); once it has, it is the library's own.
            .focusedSceneValue(\.canMoveBookToLibrary, viewModel.book.isFeedItem)
            // A book added from a web address reloads from it, here in place (FR69).
            .focusedSceneValue(\.canReloadBookFromWeb, viewModel.book.offersWebReload)
    }

    /// Opens a dialog over the reader by `open`. A window shows one at a
    /// time: a list, such as Headings, gives way to it, and while Book
    /// Settings or another dialog shows, which may hold what isn't
    /// finished, VoiceOver hears to close that first. Until 0.6.21 it came
    /// up unasked once the other had closed (FU145).
    private func openDialog(_ open: @MainActor () -> Void) {
        guard makesRoom() else { return sayCloseThisFirst() }
        open()
    }

    /// Says that what is over the reader must be closed before a dialog opens.
    private func sayCloseThisFirst() {
        VoiceOverAnnouncer.announce(ReaderViewWording.closeThisFirst, from: viewModel.hostWindow)
    }

    /// Reloads the reader's book from the web address it was added from
    /// (FR69), in place: the reader shows the new text at its place moved,
    /// and VoiceOver hears what the reload came to.
    private func reloadFromWeb() {
        let library = viewModel.libraryViewModel
        let bookID = viewModel.book.id
        let window = viewModel.hostWindow
        Task {
            await library.reloadFromWebSayingOutcome(bookID: bookID) { VoiceOverAnnouncer.announce($0, from: window) }
        }
    }

    /// Whether the reader's book is a transcribed audiobook, whose
    /// transcript Clean Up Transcript (Experimental)… and Delete Transcript…
    /// act on.
    private var hasTranscript: Bool {
        LibraryAudioCommand.isTranscribable(viewModel.book) && transcribedBooks.contains(viewModel.book.id)
    }

    /// Look up the library's latest copy when the command arrives. If the
    /// book has left the library, the reader still has the copy it opened.
    private var currentBook: Book {
        viewModel.libraryViewModel.bookByID(viewModel.book.id) ?? viewModel.book
    }

    /// Opens the Transcribe Audio sheet for the reader's audiobook, as the
    /// library holds the book now (FR05).
    private func transcribe() {
        let library = viewModel.libraryViewModel
        transcription.transcribe([currentBook], library: library, window: viewModel.hostWindow)
    }

    /// Asks for a file to make the reader's audiobook's
    /// transcript, as the library holds the book now (FMT23).
    private func attachTranscript() {
        let library = viewModel.libraryViewModel
        transcription.chooseTranscriptFile(for: currentBook, library: library, window: viewModel.hostWindow)
    }

    /// Opens the Clean Up sheet for the reader's audiobook's transcript, as
    /// the library holds the book now (FR05, experimental).
    private func cleanUpTranscript() {
        let library = viewModel.libraryViewModel
        transcription.cleanUp(currentBook, library: library, window: viewModel.hostWindow)
    }

    /// Opens Move to Library…'s sheet for the reader's book, as the library
    /// holds it now, when it is an episode or article downloaded in its feed
    /// (FR11, branch D); for any other book, as when the command's key is
    /// pressed over one, VoiceOver hears why and no sheet opens. The reader
    /// follows its book's package as it moves.
    private func requestMoveToLibrary() {
        let library = viewModel.libraryViewModel
        guard let request = MoveToLibraryRequest.forBooks([currentBook], in: library) else {
            VoiceOverAnnouncer.announce(FeedWording.nothingToMoveToLibrary, from: viewModel.hostWindow)
            return
        }
        openDialog { moveToLibrary = request }
    }

    /// Opens the reader's audiobook, as the library holds it now, in the
    /// audio editor (FR04), which closes this reader first.
    private func editAudio() {
        let library = viewModel.libraryViewModel
        AudioEditorLauncher.edit(currentBook, in: library, from: viewModel.hostWindow)
    }

    /// Asks to delete the transcript of the reader's audiobook, as the
    /// library holds the book now (FR05).
    private func deleteTranscript() {
        let library = viewModel.libraryViewModel
        let book = currentBook
        let window = viewModel.hostWindow
        Task {
            await transcription.confirmDeletion(of: book, library: library, window: window)
        }
    }

    /// Describes the pictures of the reader's book that have no
    /// description, as the library holds the book now (Describe Pictures…).
    /// VoiceOver hears that the work began, about once a minute how far a
    /// long run is, and, once it is done, what it did; the reader is given
    /// the book's new text as it is written.
    private func describePictures() {
        let library = viewModel.libraryViewModel
        let book = currentBook
        let window = viewModel.hostWindow
        VoiceOverAnnouncer.announce(PictureWording.describing, from: window)
        Task {
            let said = await library.describePictures(of: book) { progress in
                // At low priority: it waits for whatever VoiceOver reads.
                VoiceOverAnnouncer.announce(progress, from: window, priority: .low)
            }
            VoiceOverAnnouncer.announce(said, from: window)
        }
    }

    /// Opens the reader's book's text in the user's own editor, or in an
    /// app they choose, as the library holds the book now.
    private func editText(choosingApp: Bool) {
        let library = viewModel.libraryViewModel
        let book = currentBook
        let window = viewModel.hostWindow
        Task {
            await BookTextEditor.shared.edit(book, choosingApp: choosingApp, in: library, from: window)
        }
    }

    /// Opens the reader's audiobook's manifest in the user's own editor, or
    /// in an app they choose, as the library holds the book now (FR17).
    private func editManifest(choosingApp: Bool) {
        let library = viewModel.libraryViewModel
        let book = currentBook
        let window = viewModel.hostWindow
        Task {
            await BookManifestEditor.shared.edit(book, choosingApp: choosingApp, in: library, from: window)
        }
    }

    /// Opens the Export dialog for the reader's book, as the library holds
    /// it now, unless it is open already. Formatted text gives its selection
    /// a moment later: what the listener opened meanwhile stays (B446).
    private func openExport() {
        guard exportModel == nil else { return }
        let mode = settings.bookContentMode.shown(forAudiobook: viewModel.isAudioBook)
        viewModel.selectionForExport(showing: mode, plain: {
            #if os(macOS)
            guard !viewModel.isPlaybackActivelyAdvancing else { return nil }
            return ReaderTextArea.selectionForExport(
                from: viewModel.hostWindow?.firstResponder, showing: viewModel.displayVisibleTextWindow
            )
            #else
            return nil
            #endif
        }) { words in
            guard exportModel == nil else { return }
            guard !isCovered() else { return sayCloseThisFirst() }
            exportModel = BookExportModel(
                books: [currentBook], library: viewModel.libraryViewModel, fromReadingList: viewModel.isOpenedFromReadingList,
                selectedText: words, sharing: .live
            )
        }
    }
}

/// The Book menu's Remove Password… for the reader's book (FU09): it asks
/// first. The reader is observed here, since a book is unlocked, and loses
/// its password, while its window is open, and the menu item is dimmed when
/// there is none to remove.
private struct ReaderPasswordCommand: ViewModifier {
    @ObservedObject var viewModel: ReaderViewModel
    /// The book this window was showing when the listener chose the command.
    @State private var passwordRequest: BookPasswordRequest?
    /// Whether the question is up.
    @State private var isAsking = false

    /// Only the window taking the command may ask for the password.
    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.setBookPasswordTitle, BookPasswordRequest(viewModel.book)?.title)
            .onWindowCommand(.setBookPassword, hostWindow: viewModel.hostWindow) {
                passwordRequest = BookPasswordRequest(viewModel.book)
            }
            .sheet(item: $passwordRequest) { request in
                BookPasswordPanel(request: request, library: viewModel.libraryViewModel, window: viewModel.hostWindow)
            }
            .removePasswordQuestion(of: viewModel, isAsked: $isAsking)
            .onWindowCommand(.removeBookPassword, hostWindow: viewModel.hostWindow) {
                guard viewModel.canRemovePassword else { return }
                isAsking = true
            }
            .focusedSceneValue(\.removeBookPasswordHint, viewModel.canRemovePassword
                ? ProtectionWording.removePasswordHint(isTemporary: !viewModel.book.belongsToSharedLibrary) : nil)
    }
}

/// The reader toolbar's Export button, shown while Playback settings' "Show
/// Export in the reader toolbar" is on: a labelled button with a hint.
struct ReaderExportToolbarButton: View {
    /// Opens the Export dialog.
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(BookExportWording.toolbarTitle, systemImage: "square.and.arrow.up")
        }
        .accessibilityLabel(BookExportWording.toolbarLabel)
        .accessibilityHint(BookExportWording.toolbarHint)
    }
}
