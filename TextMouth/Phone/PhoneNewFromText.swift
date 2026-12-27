import Combine
import Foundation
import TextMouthBase

// MARK: - New from Text… on the iPhone (FR85)

/// The same fields, autosave and error messages on both platforms.
@MainActor
final class NewFromTextModel: ObservableObject, Identifiable {
    /// The library folder the new book goes in: the one the Library showed.
    let folderPath: String
    /// Whether the book also joins the end of the reading list: the Library
    /// showed the Reading List (FU64).
    let addsToReadingList: Bool
    /// The book's title, which starts as the Mac's does: "Paste" and the
    /// date and time the screen opened.
    @Published var title: String { didSet { edited() } }
    /// The book's author, which starts as the Mac's does: "Unknown".
    @Published var author = Book.unknownAuthor { didSet { edited() } }
    /// The book's text: typed, dictated, or pasted.
    @Published var text = "" { didSet { edited() } }
    /// Why the last paste did nothing, shown under the text as well as
    /// spoken, so a braille display shows it too. Cleared when the text
    /// changes and when the next paste begins.
    @Published var failureMessage: String?

    /// A screen whose book goes in the folder at `folderPath`, and on the
    /// reading list when `addsToReadingList`, titled for `date`, the moment
    /// it opens.
    init(folderPath: String, addsToReadingList: Bool = false, openedAt date: Date = Date()) {
        self.folderPath = folderPath
        self.addsToReadingList = addsToReadingList
        title = TextImportPolicy.defaultTitle(for: date)
    }

    /// Editors with unsaved changes at quit. Weak entries do not keep a
    /// closed editor or its text alive.
    private static let editors = NSHashTable<NewFromTextModel>.weakObjects()
    private var store: TextDraftStore?
    private var pause: Task<Void, Never>?
    private var dirty = false
    private var revision = 0
    private(set) var draftID = UUID()
    @Published private(set) var draftFailure: String?
    /// Read first on returning from a failed save. Unlike a paste error
    /// this stays visible until the next attempt.
    @Published var saveFailure: String?

    /// Reopen the same draft, retaining its identity through every retry.
    convenience init(draft: TextDraft) {
        self.init(folderPath: draft.folderPath, addsToReadingList: draft.addsToReadingList)
        draftID = draft.id
        title = draft.title
        author = draft.author
        text = draft.text
    }

    /// Start on appearance, so constructing an unused view writes nothing.
    func watch(in store: TextDraftStore = .shared) {
        self.store = store
        Self.editors.add(self)
    }

    /// A keystroke only restarts the pause. Copy the fields once it ends.
    private func edited() {
        guard store != nil else { return }
        dirty = true
        revision &+= 1
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Submit pending edits before dismissal, backgrounding or quit.
    func flush() {
        pause?.cancel()
        pause = nil
        guard dirty, let store else { return }
        dirty = false
        // Without text there is nothing to add or to lose, and the next
        // launch would offer to continue a text that isn't there.
        guard canAdd else {
            store.remove(draftID)
            draftFailure = nil
            return
        }
        let snapshot = TextDraft(
            id: draftID, title: title, author: author, text: text,
            folderPath: folderPath, addsToReadingList: addsToReadingList
        )
        store.write(snapshot) { [weak self, revision] message in
            guard let self, self.revision == revision, self.store != nil else { return }
            // A recovered disk must also clear the warning the braille
            // display reads. Older results never speak for newer edits.
            guard let message else {
                draftFailure = nil
                return
            }
            dirty = true
            let warning = SentenceWording.joined([TextInputWording.draftFailed, message])
            if draftFailure != warning { VoiceOverAnnouncer.announce(warning) }
            draftFailure = warning
        }
    }

    /// Cancel and committed saves are the only callers. A late disappearance
    /// or write failure cannot resurrect this draft.
    func retire() {
        pause?.cancel()
        dirty = false
        store?.remove(draftID)
        store = nil
    }

    /// Include a keystroke still inside the pause when leaving the app.
    static func flushEditors() {
        for editor in editors.allObjects { editor.flush() }
    }

    /// An iPhone may be suspended immediately after the scene leaves.
    static func install(on lifeCycle: PhoneLifeCycle) {
        lifeCycle.onDidEnterBackground { [weak lifeCycle] in
            let finish = lifeCycle?.beginHold("Saving text") ?? {} // l10n: no (background task name)
            flushEditors()
            TextDraftStore.shared.whenIdle { finish() }
        }
    }

    /// Whether Add to Library can be pressed: the Mac's rule, some text
    /// that is not all blanks.
    var canAdd: Bool { TextImportPolicy.canAdd(text: text) }

    /// Takes Cancel, on both platforms: returns whether the screen must ask
    /// first (`discardTitle`), since the text area holds text that would make
    /// a book, and runs `close` at once when it needn't. A title or an author
    /// alone never asks (the user's rule, B144).
    func requestCancel(close: () -> Void) -> Bool {
        guard !canAdd else { return true }
        close()
        return false
    }

    /// What Cancel asks before typed text goes: the file editor's question.
    /// Read here on both platforms, since the Mac's code names none of the
    /// iPhone's types (`IOSBranchTests`).
    static var discardTitle: String { PhoneFileEditorWording.discardTitle }

    /// The hint of Add to Library: the Mac's "Enter some text first." while
    /// the button is dimmed, and none once it is not, when its label says all.
    var addHint: String { canAdd ? "" : TextInputWording.addDisabledHint }

    /// Takes `contents`, what Paste from Clipboard found on the clipboard:
    /// text replaces the text, as on the Mac, and otherwise the text stays
    /// and the reason, the Mac's sentence or the one for a refusal iOS made,
    /// is shown on the screen and said through VoiceOver, once.
    func paste(_ contents: TextImportPolicy.ClipboardContents) {
        failureMessage = nil
        guard let pasted = contents.text else {
            failureMessage = contents.noTextAnnouncement
            VoiceOverAnnouncer.announce(contents.noTextAnnouncement)
            return
        }
        text = pasted
    }
}

/// The original iPhone model name, also used by the shared tests.
typealias PhoneNewFromTextModel = NewFromTextModel

/// The phone has one hub, and each Mac Library window has its own.
typealias PhoneNewFromTextHub = NewFromTextHub

/// New from Text and Add from URL both open once, after Add to Library closes (FU68).
@MainActor
class BookImportSheetHub<Model>: ObservableObject {
    /// The sheet's work while it is open.
    @Published var model: Model?
    private var requestedPlace: (folderPath: String, addsToReadingList: Bool)?

    /// Remember the destination at the time of the choice, even if the Library moves meanwhile.
    func request(folderPath: String, addsToReadingList: Bool) {
        requestedPlace = (folderPath, addsToReadingList)
    }

    /// Consume the choice before yielding a turn for the old sheet to finish closing.
    func openRequested(_ show: @escaping @MainActor (String, Bool) -> Void) {
        guard let place = requestedPlace else { return }
        requestedPlace = nil
        DispatchQueue.main.async { [self] in
            guard model == nil else { return }
            show(place.folderPath, place.addsToReadingList)
        }
    }
}

/// Opens the New Book from Text screen over the iPhone's one window (FR85),
/// as `PhoneAddFromURLHub` opens Add from URL: the Add to Library sheet's row
/// asks for it and closes, and the screen opens in its place once that sheet
/// has gone, since a sheet opened while another is still closing is refused.
///
/// Add to Library closes the screen first and makes the book only once it
/// has gone (`screenClosed(in:)`): a text's import takes a moment, and its
/// end, "Finished importing …", would otherwise be said while VoiceOver is still
/// leaving the screen. The book is made by the Mac's own path
/// (`LibraryViewModel.createBookFromText`).
@MainActor
final class NewFromTextHub: BookImportSheetHub<PhoneNewFromTextModel> {
    /// The app's hub.
    static let shared = PhoneNewFromTextHub()

    /// The fields of a screen that Add to Library closed, until its book is made.
    private var accepted: PhoneNewFromTextModel?

    /// Opens the screen that was asked for, if one was, in the window of
    /// `origin`. The texts that Not Now left for later are offered first
    /// (`TextDraftRecovery.offerAgain(before:from:in:otherwise:)`).
    func showRequested(in library: LibraryViewModel, from origin: ImportOrigin? = nil) {
        openRequested { [self] folder, adds in
            let screen = PhoneNewFromTextModel(folderPath: folder, addsToReadingList: adds)
            library.textDrafts.offerAgain(before: screen, from: origin, in: library) { [self] in
                if model == nil { model = screen }
            }
        }
    }

    /// Takes Add to Library on the screen of `shown`: the screen closes, and
    /// its book is made once it has. A screen with no text, whose button is
    /// dimmed, stays as it is.
    func add(_ shown: PhoneNewFromTextModel) {
        guard shown.canAdd else { return }
        shown.flush()
        accepted = shown
        model = nil
    }

    /// Takes Cancel: the screen closes and no book is made.
    func cancel() {
        model?.retire()
        model = nil
    }

    /// Takes the screen having gone: when Add to Library closed it, the book
    /// is made in `library` from what was typed, through the Mac's path, so
    /// its duplicate question, its failures, and the words at its end are
    /// the Mac's. A screen closed any other way makes nothing.
    /// Returns whether a book was set going, so a test can tell what the hub
    /// decided from what the library does only later.
    @discardableResult
    func screenClosed(in library: LibraryViewModel, from origin: ImportOrigin? = nil) -> Bool {
        library.textDrafts.closed(by: self, in: library)
        guard let fields = accepted else { return false }
        accepted = nil
        library.createBookFromText(
            title: fields.title,
            author: fields.author,
            text: fields.text,
            toFolder: fields.folderPath,
            from: origin,
            addingToReadingList: fields.addsToReadingList,
            editor: fields
        )
        return true
    }
}

/// One launch scan per library, the offer that New from Text makes again
/// after Not Now (Q30), and one editor at a time for drafts that return.
/// Each Mac window has its own hub. The phone has one for the app.
@MainActor
final class TextDraftRecovery {
    private var scanned = false
    /// Where the launch looked for texts, for New from Text to look again.
    private var store = TextDraftStore.shared
    /// The texts that Not Now left for later, which New from Text offers too
    /// (Q30). None while a question about them waits for its answer.
    private var leftForLater: Set<UUID> = []
    private var pending: ArraySlice<(editor: NewFromTextModel, origin: ImportOrigin?)> = []
    private weak var showing: PhoneNewFromTextHub?
    private var scheduled = false
    let ready = PassthroughSubject<ImportOrigin?, Never>()

    /// Queue a single question for all drafts. While the library can't be
    /// reached its folders aren't known, so every draft would lose its own:
    /// the presentation scans again once it can.
    func scan(in library: LibraryViewModel, store: TextDraftStore = .shared) {
        guard !scanned, library.dataDirectoryUnavailability == nil else { return }
        scanned = true
        self.store = store
        #if os(iOS) && DEBUG
        // A UI test's launch finds the text it asked for.
        if let left = PhoneLaunchRequest.textLeftBehind(ProcessInfo.processInfo.environment) {
            store.write(left) { _ in }
        }
        #endif
        offer(in: library)
    }

    /// Offers the texts that Not Now left for later, as New from Text is
    /// chosen in the window of `origin` (Q30), before `screen`, the empty one
    /// it was chosen for. With none left, or while another window would keep
    /// the offer waiting (`waitsForAnotherWindow(in:)`), `open` opens that at
    /// once, and the texts stay for the next time.
    func offerAgain(
        before screen: NewFromTextModel, from origin: ImportOrigin?, in library: LibraryViewModel,
        otherwise open: @escaping @MainActor () -> Void
    ) {
        guard !leftForLater.isEmpty, !waitsForAnotherWindow(in: library) else { return open() }
        let ids = leftForLater
        leftForLater = []
        offer(ids, before: screen, from: origin, in: library, otherwise: open)
    }

    /// Whether an offer made now, or the screen its answer opens, would wait
    /// for what may be in another Library window: a question ahead of it, or
    /// a text screen that an answer opened there, since those come one at a
    /// time. New from Text would seem to do nothing. The iPhone has one
    /// window, where the listener sees what goes first.
    private func waitsForAnotherWindow(in library: LibraryViewModel) -> Bool {
        #if os(macOS)
        return !library.importDecisions.isEmpty || showing != nil || !pending.isEmpty
        #else
        return false
        #endif
    }

    /// Asks one question about all the drafts, or those of `ids`, newest
    /// first. No file is removed by answering or ignoring it. They are read
    /// anew each time: another copy of TextMouth may have discarded one.
    private func offer(
        _ ids: Set<UUID>? = nil, before screen: NewFromTextModel? = nil, from origin: ImportOrigin? = nil,
        in library: LibraryViewModel, otherwise open: @escaping @MainActor () -> Void = {}
    ) {
        Task { [weak library, store] in
            let drafts = await store.recover().filter { ids?.contains($0.id) ?? true }
            guard let library else { return }
            guard !drafts.isEmpty else { return open() }
            library.ask(ImportDecision(kind: .textDrafts(drafts, before: screen), request: ImportRequest(origin: origin)))
        }
    }

    /// Not Now: `drafts` stay for the next New from Text and the next launch.
    func leaveForLater(_ drafts: [TextDraft]) {
        leftForLater.formUnion(drafts.map(\.id))
    }

    /// Keep the editor itself on a failed write. Even the draft folder
    /// may be unwritable, in which case memory is the only copy.
    func reopen(_ editor: NewFromTextModel, from origin: ImportOrigin?, in library: LibraryViewModel) {
        pending.append((editor, origin))
        schedule(in: library)
    }

    /// Let the question or earlier sheet finish closing. Recheck if the
    /// window is busy or has closed. Never replace an editor being used.
    /// While the listener is away from TextMouth, perhaps for hours with a
    /// book playing, nothing rechecks: the library calls this as they come
    /// back (`LibraryViewModel.observeTheListenersPlace(in:)`).
    func schedule(in library: LibraryViewModel) {
        guard !scheduled, showing == nil, !pending.isEmpty else { return }
        scheduled = true
        VoiceOverAnnouncer.afterSheetCloses { [weak self, weak library] in
            guard let self else { return }
            scheduled = false
            guard let library, let next = pending.first, library.listenerPlace() != .away else { return }
            if library.canReturnToText { ready.send(next.origin) }
            schedule(in: library)
        }
    }

    /// Only the first eligible window takes the editor. VoiceOver stays
    /// where the system puts it, and one that is back because its book
    /// could not be made says why once VoiceOver has landed in it. Check
    /// the failure again on each retry, even if the same draft returns.
    func present(in hub: PhoneNewFromTextHub, of library: LibraryViewModel) {
        guard showing == nil, hub.model == nil, let editor = pending.popFirst()?.editor else { return }
        if pending.isEmpty { pending = [] }
        showing = hub
        hub.model = editor
        guard let reason = editor.saveFailure else { return }
        PhoneAnnouncer.sayResult(reason, after: VoiceOverAnnouncer.sheetOpeningDelay) { [weak hub, weak editor] in
            hub?.model === editor && editor?.saveFailure == reason
        }
    }

    /// An unrelated window closing must not release the editor on screen.
    func closed(by hub: PhoneNewFromTextHub, in library: LibraryViewModel) {
        guard showing === hub else { return }
        showing = nil
        schedule(in: library)
    }
}
