import AppKit
import SwiftUI

/// Opens and closes the audio editor's windows (FR04): one for each book
/// being edited, each an AppKit window hosting `AudioEditorView`, as the
/// Record window is, so that closing it can be answered first; and, as
/// TextMouth quits, asks about every window's unsaved edits (`holdQuit`).
///
/// Every editor window carries the identifier "audio-editor", which tells
/// the menu bar it is neither a Library nor a reader window, so neither's
/// menus show while it is in front (`MenuVisibilityManager`), and tells the
/// shortcut manager to match the editor's own keys there. Edit Audio… for a
/// book whose editor is open brings that window forward instead of opening
/// another.
@MainActor
final class AudioEditorWindowController: NSObject, NSWindowDelegate {
    /// The app's controller.
    static let shared = AudioEditorWindowController()

    /// The identifier every editor window carries.
    nonisolated static let windowIdentifier = "audio-editor"

    /// One open editor: its window and its model.
    private struct Editor {
        let window: NSWindow
        let model: AudioEditorModel
        /// What the main Edit menu's Undo and Redo reach in its window.
        let undoManager: AudioEditorUndoManager

        /// Whether something of the editor's is still to be kept, or asked
        /// about, before it closes with TextMouth or with its book.
        @MainActor var needsReview: Bool {
            model.closeNeed == .unsavedEdits || model.session.isKeepingMarkers
        }

        /// Whether the editor records or is at work, so that nothing closes it now.
        @MainActor var isAtWork: Bool { [.working, .recording].contains(model.closeNeed) }
    }

    /// The window receiving keys, which the main Edit menu's commands act
    /// in (`AudioEditorEditMenu`): AppKit's, unless a test sets its own.
    var keyWindow: @MainActor () -> NSWindow? = { NSApp.keyWindow }

    /// The open temporary books, whose readers come back as their editors close (FR131): the app's, unless a test sets
    /// its own.
    var temporaryBooks = TemporaryBookSessions.shared

    /// The open editors, by book.
    private var editors: [UUID: Editor] = [:]
    /// The books whose editors are being opened now, so a second Edit
    /// Audio… meanwhile opens nothing more.
    private var opening: Set<UUID> = []

    // MARK: Which Editors Are Open

    /// Whether `bookID`'s editor is open.
    func isOpen(_ bookID: UUID) -> Bool {
        editors[bookID] != nil
    }

    /// The model of `bookID`'s editor, while it is open.
    func model(for bookID: UUID) -> AudioEditorModel? {
        editors[bookID]?.model
    }

    /// The window of `bookID`'s editor, while it is open.
    func window(for bookID: UUID) -> NSWindow? {
        editors[bookID]?.window
    }

    /// Brings `bookID`'s editor forward, if it is open.
    func bringForward(_ bookID: UUID) {
        guard let window = editors[bookID]?.window else { return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Notes that `bookID`'s editor is being opened, unless it is already
    /// open or opening; the result says whether it may open.
    func beginOpening(_ bookID: UUID) -> Bool {
        guard editors[bookID] == nil, !opening.contains(bookID) else { return false }
        opening.insert(bookID)
        return true
    }

    /// Notes that opening `bookID`'s editor has ended, opened or not.
    func endOpening(_ bookID: UUID) {
        opening.remove(bookID)
    }

    // MARK: Opening

    /// Opens a window around `model` and brings it forward. VoiceOver starts
    /// on its time display (`AudioEditorView`).
    func show(_ model: AudioEditorModel) {
        if let open = editors[model.bookID] {
            // Never two windows on one book: the new model lets go of what
            // it holds, and the open window comes forward.
            model.windowClosed()
            open.window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: AudioEditorView(model: model).followsInterfaceLanguage()))
        window.title = model.windowTitle
        // The title follows a switch of the interface language while the window is open (FR39).
        WindowTitleFollower.follow(window) { [weak model] in model?.windowTitle }
        window.identifier = NSUserInterfaceItemIdentifier(Self.windowIdentifier)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        // TextMouth reopens no window at launch (AppDelegate), this one too.
        window.isRestorable = false
        window.center()
        attach(model, to: window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // The menu bar shows this window's menus: none of Library's or a
        // reader's.
        NotificationCenter.default.post(name: .refreshContextMenus, object: nil)
    }

    /// Makes `window` the window of `model`'s editor, kept with it until it
    /// closes: this controller answers for the window, and the model takes
    /// it as the window its shortcuts are pressed in and its announcements
    /// are posted from. `show` attaches the windows it opens; tests attach
    /// windows they never show.
    func attach(_ model: AudioEditorModel, to window: NSWindow) {
        window.delegate = self
        model.hostWindow = window
        editors[model.bookID] = Editor(
            window: window,
            model: model,
            undoManager: AudioEditorUndoManager(model: model, window: window)
        )
    }

    /// The model and the undo manager of the editor whose window is
    /// `window`, if it is an editor's.
    func editor(in window: NSWindow) -> (model: AudioEditorModel, undoManager: AudioEditorUndoManager)? {
        editors.values.first { $0.window === window }.map { ($0.model, $0.undoManager) }
    }

    // MARK: Closing

    /// Lets the window close unless closing needs something first: work
    /// under way, or a recording, is said, and the window stays; edits
    /// waiting to be saved are asked about, Save, Discard, or Cancel, and
    /// the window closes once the answer is carried out.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let model = editors.values.first(where: { $0.window === sender })?.model else { return true }
        switch model.closeNeed {
        case .nothing:
            return true
        case .working:
            model.announce(AudioEditorWording.closeWhileWorking)
            return false
        case .recording:
            model.announce(AudioEditorWording.closeWhileRecording)
            return false
        case .unsavedEdits:
            // The question is already on screen: Command-W again changes
            // nothing.
            guard sender.attachedSheet == nil else { return false }
            let alert = Self.unsavedEditsQuestion(about: model, explanation: AudioEditorWording.closeExplanation)
            alert.beginSheetModal(for: sender) { [weak self] response in
                Task { @MainActor in await self?.answer(response, closing: sender, model: model) }
            }
            return false
        }
    }

    /// Carries out the answer to the close question, then closes the window
    /// unless the answer was Cancel or the save failed, which the window
    /// says (`AudioEditorModel.carryOut(_:)`).
    private func answer(_ response: NSApplication.ModalResponse, closing window: NSWindow, model: AudioEditorModel) async {
        if await model.carryOut(AudioEditorUnsavedEditsAnswer(response)) {
            window.close()
        }
    }

    /// Lets go of the window and its model as it closes: playing stops, and
    /// the edit session's use of the book ends. A reader the editor closed
    /// to open opens the book again.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let entry = editors.first(where: { $0.value.window === window }) else { return }
        let reopensReader = entry.value.model.reopensReaderOnClose
        entry.value.model.windowClosed()
        editors[entry.key] = nil
        NotificationCenter.default.post(name: .refreshContextMenus, object: nil)
        if !temporaryBooks.audioEditorClosed(on: entry.key), reopensReader {
            NotificationCenter.default.post(name: .openBookWindow, object: entry.key)
        }
    }

    // MARK: The Question About Unsaved Edits

    /// The question asked about `model`'s unsaved edits, as its window closes
    /// or TextMouth quits, explained by `explanation`: Save, the default
    /// button, then Discard, then Cancel on Escape in every language.
    private static func unsavedEditsQuestion(about model: AudioEditorModel, explanation: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AudioEditorWording.closeQuestion(book: model.bookTitle)
        alert.informativeText = explanation
        alert.addButton(withTitle: CommonWording.save)
        alert.addButton(withTitle: AudioEditorWording.discardButton)
        alert.addEscapeButton(withTitle: CommonWording.cancel)
        return alert
    }

    // MARK: Quitting

    /// Asks about an editor's unsaved edits as TextMouth quits: an alert over
    /// every window, its editor's window brought forward first (`askOverEveryWindow`),
    /// unless a test answers for it.
    var askBeforeQuitting: @MainActor (AudioEditorModel, NSWindow) async -> AudioEditorUnsavedEditsAnswer = { model, _ in
        AudioEditorWindowController.askOverEveryWindow(about: model, explanation: AudioEditorWording.quitExplanation)
    }

    /// The questions asked as TextMouth quits, while they are asked and
    /// carried out; tests wait for it.
    private(set) var quitReview: Task<Void, Never>?

    /// Set by a review that let every editor go, for the one request to
    /// quit it makes, so that request quits. The request arrives later than
    /// the review's end, so the next `holdQuit` clears it, not the review;
    /// if another hold cancels that request first (a take, a library move),
    /// the mark waits for the next quit, whose editors were all answered for
    /// just before.
    private var quitReviewed = false

    /// Holds a request to quit while an editor needs something first, as the
    /// app delegate asks before TextMouth quits (FR04); returns whether the
    /// request is to be cancelled for now.
    ///
    /// An editor still working or recording holds the quit: its window comes
    /// forward and says so, and nothing more happens. Otherwise each editor
    /// with unsaved edits is asked about in turn, by its book's title, Save,
    /// Discard, or Cancel, as closing its window asks, and each answer is
    /// carried out before the next question; the markers every editor asked
    /// to keep are written too. Once all are answered, `quit` asks to quit
    /// again, and that request quits; Cancel, or a save that fails, keeps
    /// TextMouth open. A request that comes while the questions are asked is
    /// cancelled without asking again. Nothing of edits.json is lost: every
    /// change to it is written before its command ends.
    func holdQuit(then quit: @escaping @MainActor @Sendable () -> Void) -> Bool {
        if quitReviewed {
            quitReviewed = false
            return false
        }
        guard quitReview == nil else { return true }
        let open = inTitleOrder(editors.values)
        if let busy = open.first(where: { $0.isAtWork }) {
            Self.raise(busy.window)
            let book = busy.model.bookTitle
            busy.model.announce(busy.model.closeNeed == .recording
                ? AudioEditorWording.quitWhileRecording(book: book)
                : AudioEditorWording.quitWhileWorking(book: book))
            return true
        }
        guard open.contains(where: { $0.needsReview }) else { return false }
        quitReview = Task { [weak self] in
            guard let self else { return }
            let goesOn = await review(open, asking: askBeforeQuitting)
            quitReview = nil
            guard goesOn else { return }
            // `quit()` only schedules the request (`QuitRequest.ask()`), which
            // arrives on a later turn of the run loop, so the mark is not
            // cleared here: the next `holdQuit` uses it up.
            quitReviewed = true
            quit()
        }
        return true
    }

    /// `open` in the order of their books' titles.
    private func inTitleOrder(_ open: some Sequence<Editor>) -> [Editor] {
        open.sortedStably { $0.model.bookTitle.localizedStandardCompare($1.model.bookTitle) == .orderedAscending }
    }

    /// Asks, with `ask`, about each of the `open` editors that has unsaved
    /// edits when its turn comes, its window brought forward, carrying out
    /// each answer before the next question; then waits for every editor's
    /// markers to be kept. Returns whether the quit, or the removal, goes on.
    private func review(
        _ open: [Editor], asking ask: @MainActor (AudioEditorModel, NSWindow) async -> AudioEditorUnsavedEditsAnswer
    ) async -> Bool {
        for editor in open where editor.model.closeNeed == .unsavedEdits {
            Self.raise(editor.window)
            let answer = await ask(editor.model, editor.window)
            guard await editor.model.carryOut(answer) else { return false }
        }
        for editor in open {
            await editor.model.session.markersKept()
        }
        return true
    }

    /// The app's question about `model`'s unsaved edits as TextMouth quits,
    /// or as the book is removed, explained by `explanation`: an alert over
    /// every window, so it can be asked whatever sheet the editor shows, once
    /// TextMouth is in front.
    private static func askOverEveryWindow(about model: AudioEditorModel, explanation: String) -> AudioEditorUnsavedEditsAnswer {
        NSApp.activate()
        return AudioEditorUnsavedEditsAnswer(unsavedEditsQuestion(about: model, explanation: explanation).runModal())
    }

    /// Brings `window` forward, when it is on screen or in the Dock, so the
    /// editor a quit speaks of is the one in front; a window never shown,
    /// as a test's, stays hidden.
    private static func raise(_ window: NSWindow) {
        guard window.isVisible || window.isMiniaturized else { return }
        window.makeKeyAndOrderFront(nil)
    }

    /// Closes the editor of the temporary book `bookID`, if it is open and not at work, as TextMouth quits and the book is
    /// to be saved to the library (FR131). Edits that the listener chose not to save stay in the book for later.
    func makeRoomForSave(of bookID: UUID) {
        guard let editor = editors[bookID], !editor.isAtWork else { return }
        editor.window.closeWithSheets()
    }

    // MARK: Removing the Book

    /// Whether the editor of the book `bookID` is open and records, or is at
    /// work, so that the book can't be removed now.
    func isAtWork(on bookID: UUID) -> Bool {
        editors[bookID]?.isAtWork == true
    }

    /// Asks about an editor's unsaved edits as its book is removed, as
    /// `askBeforeQuitting` does as TextMouth quits.
    var askBeforeRemoving: @MainActor (AudioEditorModel, NSWindow) async -> AudioEditorUnsavedEditsAnswer = { model, _ in
        AudioEditorWindowController.askOverEveryWindow(about: model, explanation: AudioEditorWording.removalExplanation)
    }

    /// What asks about the unsaved edits of the books `bookIDs`, which the
    /// listener is removing (B273), or nil when their editors hold none. Once
    /// it is called, each is asked about and its answer carried out
    /// (`review(_:asking:)`), and the editors asked about close. False, after
    /// Cancel or a save that fails, keeps every book, and the editors open.
    /// One at work, or recording, is asked nothing, and stays with its book;
    /// so does one that has begun to since it was asked about.
    func reviewBeforeRemoval(of bookIDs: Set<UUID>) -> (@MainActor () async -> Bool)? {
        let open = inTitleOrder(editors.filter { bookIDs.contains($0.key) && $0.value.needsReview }.values)
        guard !open.isEmpty else { return nil }
        return { [self] in
            // The removal's own question closes first.
            try? await Task.sleep(for: .seconds(VoiceOverAnnouncer.afterSheetDelay))
            let asked = open.filter { $0.model.closeNeed == .unsavedEdits }
            guard await review(open, asking: askBeforeRemoving) else { return false }
            // Also one whose edits Discard couldn't undo: they go with the book.
            for editor in asked where !editor.isAtWork { closeForRemoval(editor) }
            return true
        }
    }

    /// Closes the editor of the book `bookID`, which is being removed, if it
    /// is open and nothing in it would be lost: no work is under way, nothing
    /// is recorded, and no edits have come that nobody was asked about.
    func closeEditor(of bookID: UUID) {
        guard let editor = editors[bookID], editor.model.closeNeed == .nothing else { return }
        closeForRemoval(editor)
    }

    /// Closes the window of `editor`, whose book goes: no reader opens again.
    private func closeForRemoval(_ editor: Editor) {
        editor.model.reopensReaderOnClose = false
        editor.window.closeWithSheets()
    }
}

extension AudioEditorUnsavedEditsAnswer {
    /// The answer the question's alert gave as `response`: its buttons are
    /// Save, Discard, and Cancel, in that order, and anything else, as the
    /// alert ending without a button, is Cancel.
    init(_ response: NSApplication.ModalResponse) {
        switch response {
        case .alertFirstButtonReturn: self = .save
        case .alertSecondButtonReturn: self = .discard
        default: self = .cancel
        }
    }
}
