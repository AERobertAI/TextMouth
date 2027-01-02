import Combine
import Foundation
import TextMouthBase

/// What Save to Library asks and tells (FR131), where the listener is then. Each app brings its own.
@MainActor
struct TemporaryBookSaveDialogs {
    /// Asks whether to save `book` although the library has `existing`, a copy of the same file. False leaves it temporary.
    var keepsBoth: @MainActor (_ book: Book, _ existing: Book) async -> Bool
    /// Tells why `book` was not saved.
    var tellsFailure: @MainActor (_ book: Book, _ reason: String) async -> Void
}

/// The temporary books that are open (FR131): for each, its owner and the one-book library that its reader works on.
///
/// The listener's library never holds such a book, so whoever shows a reader asks here first which library a book ID belongs
/// to (`library(ofBook:)`). A temporary book has an ID of its own, which no book of the listener's shares.
@MainActor
final class TemporaryBookSessions {
    /// The app's open temporary books. A test makes a registry of its own.
    static let shared = TemporaryBookSessions()

    /// One open temporary book.
    @MainActor
    private final class Session {
        /// Takes the book's home off the disk at the end.
        let owner: TemporaryBook
        /// The library of this one book, which its reader and the reader's sheets get in place of the listener's.
        let library: LibraryViewModel
        /// Whether the listener changed something in the book, now or earlier: a change taken back counts as well, since
        /// taking it back was work too.
        var isChanged = false
        /// The listener's work as the library last showed it, which the next change is compared with.
        var work: TemporaryBookWork
        /// Follows the library's changes for as long as the book is open.
        var changes: AnyCancellable?
        /// Whether the audio editor has the book in place of its reader (`audioEditorOpens(on:)`).
        var isInAudioEditor = false

        /// Whether the listener changed something, or may have: a text that is open in an editor counts.
        var mayBeChanged: Bool { isChanged || library.isOpenForEditing(owner.imported.book.id) }

        /// Whether work that the listener began goes on in the book and would end with it.
        var isAtWork: Bool {
            library.bookByID(owner.imported.book.id).map { library.workInTheWay(of: $0, jobsOnly: true) != nil } ?? false
        }

        init(owner: TemporaryBook, library: LibraryViewModel) {
            self.owner = owner
            self.library = library
            work = TemporaryBookWork(of: owner.imported.book)
        }
    }

    /// The name of the empty file in a book's private folder that says, also after a crash, that the listener changed
    /// something in the book (`isChanged(_:)`). A folder without it holds nothing that anybody would miss.
    nonisolated static let changedMarkName = "Changed" // l10n: no (a file's name on disk)

    /// Makes the open temporary book with the given ID a book of the library, and says whether it did; it tells the
    /// listener itself why not (`LibraryViewModel.saveTemporaryBook(_:sessions:)`). Only `save(_:)` calls it. The library
    /// that started sets it; until then nothing offers Save to Library (`offersSave`).
    var saver: (@MainActor (_ id: UUID) async -> Bool)?
    /// What a save asks and tells. The app sets it as it starts.
    var dialogs: TemporaryBookSaveDialogs?

    /// Whether Save to Library can be offered.
    var offersSave: Bool { saver != nil }

    /// Gives a book's own library, before any reader sees it, what the app gives the listener's for long work: what keeps the
    /// device awake, and on the iPhone what lets work go on behind the lock.
    var equip: @MainActor (LibraryViewModel) -> Void = { _ in }

    /// Brings along what a device keeps beside a book, as the book leaves the home given for the library: on the iPhone an
    /// edit its editors never saved.
    var takesAlong: @MainActor (_ book: UUID, _ home: LibraryHome) -> Void = { _, _ in }

    /// What the setting for closing says now: config.json's, unless a test gives its own. No control of Settings
    /// changes it yet.
    var closing: @MainActor () -> TemporaryBookClosing = { ConfigService.shared.config.temporaryBookClosing }

    /// The open books by their IDs.
    private var sessions: [UUID: Session] = [:]
    /// The books whose question at a quit was answered with Delete (`noteDeleteAtQuit(_:)`).
    private var deletesAtQuit: Set<UUID> = []
    /// The private copies of books that were saved to the library, by the books' IDs, each with the library that has the
    /// book now. A copy waits for the readers that had it open to close (`finishSaved(_:in:)`).
    private var saved: [UUID: (owner: TemporaryBook, library: LibraryViewModel)] = [:]
    /// The saves under way by the IDs of their books.
    private var saving: [UUID: Task<Bool, Never>] = [:]
    /// The books that this run saved to the library, by their IDs, which they keep there.
    private var savedIDs: Set<UUID> = []
    /// The books that went off the disk in this run (`end(_:)`), so that a window which still names one shows nothing in
    /// its last moments, and never looks for the book in the listener's library.
    private var ended: Set<UUID> = []
    /// Tells of each book that was saved to the library, by its ID, which the library's book has too. Its readers have
    /// turned to the library's book by then (`ReaderViewModel.turn(to:)`).
    let saves = PassthroughSubject<UUID, Never>()

    /// A registry with no book.
    init() {}

    /// The IDs of the open temporary books.
    var bookIDs: Set<UUID> { Set(sessions.keys) }

    /// The open temporary books, each as its library has it now.
    var books: [Book] { sessions.compactMap { $0.value.library.bookByID($0.key) } }

    /// Takes over the book of `owner`, which nobody has claimed, so that a reader can be opened for the ID it returns.
    /// - Returns: The book's ID, or nil for a book that was claimed or has ended.
    func begin(_ owner: TemporaryBook) -> UUID? {
        guard let library = owner.claim() else { return nil }
        library.workKept = { [weak self] in self?.noteChanged($0) }
        equip(library)
        let id = owner.imported.book.id
        let session = Session(owner: owner, library: library)
        sessions[id] = session
        // Each value of the library, from the next one on, is looked at for the listener's work.
        // The session holds what follows it, so that holds neither the session nor the registry.
        session.changes = library.libraryPublisher.dropFirst().sink { [weak self, weak session] library in
            guard let self, let session, let row = library.books.first(where: { $0.id == id }) else { return }
            self.compare(row, in: session)
        }
        return id
    }

    // MARK: - What the listener changed

    /// Whether the listener changed something in the open temporary book `id`, as its row shows (`TemporaryBookWork`) or as
    /// a command told (`LibraryViewModel.workKept`). False for any other book.
    func isChanged(_ id: UUID) -> Bool { sessions[id]?.isChanged == true }

    /// Counts the open temporary book `id` as changed.
    func noteChanged(_ id: UUID) {
        guard let session = sessions[id] else { return }
        // An answer given at a quit was for the book as it was then. What the work that went on in it has made since is
        // covered by that answer.
        if !session.isAtWork { deletesAtQuit.remove(id) }
        guard !session.isChanged else { return }
        session.isChanged = true
        mark(session)
    }

    /// Has the next start bring the book of `session` back (`changedMarkName`), so that a crash doesn't lose it. Only a
    /// failure is logged, without a name.
    private func mark(_ session: Session) {
        guard let mark = session.library.home.directory?.appendingPathComponent(Self.changedMarkName, isDirectory: false) else { return }
        if !FileManager.default.createFile(atPath: mark.path, contents: nil) {
            DiagnosticLog.event(.storage, "Could not mark a temporary book as changed") // l10n: no (a log line)
        }
    }

    /// Takes the mark of the book of `session` away: no later start would bring the book back.
    private func unmark(_ session: Session) {
        guard let folder = session.library.home.directory else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(Self.changedMarkName, isDirectory: false))
    }

    /// Takes `row`, the book as its library now has it, and counts the book as changed if the listener's work differs
    /// from what `session` saw last.
    private func compare(_ row: Book, in session: Session) {
        let work = TemporaryBookWork(of: row)
        guard work != session.work else { return }
        session.work = work
        noteChanged(row.id)
    }

    /// A window of the open temporary book `id` is asked to close: whether the listener is asked first
    /// (`asksBeforeClosing(_:)`). A quit that was cancelled after its question is over by now, so its answer counts no more.
    /// Nobody is asked when the audio editor takes the window's place, as the book stays.
    func asksBeforeClosingWindow(of id: UUID) -> Bool {
        deletesAtQuit.remove(id)
        return sessions[id]?.isInAudioEditor == false && asksBeforeClosing(id)
    }

    /// Whether closing the open temporary book `id` asks the listener first, by the setting (`closing`) and by what was
    /// done in the book. Work that goes on in it counts like a change. Always for a book that is being saved, which nobody
    /// wants to lose; whoever asks finds the answer in that save (`isSaving(_:)`). False for any other book.
    func asksBeforeClosing(_ id: UUID) -> Bool {
        guard let session = sessions[id] else { return false }
        return isSaving(id) || closing().asks(changed: session.mayBeChanged || session.isAtWork)
    }

    /// What the question about the open temporary book `id` explains, as the book stands now.
    func closeMessage(for id: UUID) -> String {
        TemporaryBookWording.closeMessage(changed: sessions[id]?.mayBeChanged == true, atWork: sessions[id]?.isAtWork == true)
    }

    /// The library of the open temporary book `id`; nil for every other book, which the listener's library answers for.
    func library(ofBook id: UUID) -> LibraryViewModel? { sessions[id]?.library }

    /// Whether `id` is an open temporary book.
    func holds(_ id: UUID) -> Bool { sessions[id] != nil }

    /// Whether `id` was a temporary book that has gone off the disk since this run began.
    func hasEnded(_ id: UUID) -> Bool { ended.contains(id) }

    /// The reader of `id` has closed: once no reader has the book open, the book goes, with all that was done in it. Any
    /// other ID does nothing, and so does a second call. A book that is being saved stays until the save has ended, and one
    /// that the audio editor has until that closes.
    func readerClosed(ofBook id: UUID) {
        // The private copy of a book that was saved goes without a word: the library has the book. A reader that had it
        // open may hold files of it to the end.
        if let left = saved[id], !left.library.isBookOpenNow(id) {
            saved[id] = nil
            left.owner.end()
        }
        guard let session = sessions[id], !session.isInAudioEditor, !isSaving(id), !session.library.isBookOpenNow(id) else { return }
        end(id)
    }

    /// The iPhone's way, where a reader closes before anybody could be asked, by Back or because another book took its
    /// place: the reader of `id` has closed. A book that the setting has no question for goes, as in
    /// `readerClosed(ofBook:)`. One that it has a question for stays, on the disk and here, until its answer ends it
    /// (`end(_:)`), saves it, or opens it again.
    /// - Returns: The book to ask about, or nil when there is no question.
    func readerClosedAskingAfterwards(ofBook id: UUID) -> Book? {
        guard let session = sessions[id], !session.isInAudioEditor, asksBeforeClosing(id) else {
            readerClosed(ofBook: id)
            return nil
        }
        return session.library.isBookOpenNow(id) ? nil : session.library.bookByID(id)
    }

    /// The audio editor is about to close the reader of the temporary book `id`, since a save replaces the file that the
    /// reader plays. The book stays all the same, until `audioEditorClosed(on:)`. Any other ID does nothing.
    func audioEditorOpens(on id: UUID) { sessions[id]?.isInAudioEditor = true }

    /// The audio editor of the temporary book `id` has closed, or couldn't open after all. The book's reader opens again:
    /// without one the listener couldn't reach the book any more.
    /// - Returns: False for any other book, whose reader is the caller's to open.
    @discardableResult
    func audioEditorClosed(on id: UUID) -> Bool {
        guard let session = sessions[id], session.isInAudioEditor else { return false }
        session.isInAudioEditor = false
        if !session.library.isBookOpenNow(id) { session.library.readerOpener(id) }
        return true
    }

    // MARK: - Save to Library

    /// Has the books saved to `library`, the listener's.
    func saveBooks(to library: LibraryViewModel) {
        saver = { [weak self, weak library] id in
            guard let self, let library else { return false }
            return await library.saveTemporaryBook(id, sessions: self)
        }
    }

    /// Save to Library for the temporary book `id`, through `saver`.
    ///
    /// A book is saved once. Another call while a save is under way, as from a window that is closed meanwhile, waits for
    /// that save and has its result, since two at a time would leave two packages of the book in the library. While it
    /// lasts the book has its mark, changed or not: the listener wants to keep it, so a crash on the way brings it back.
    /// - Returns: Whether the library has the book. Otherwise the book is as it was, and the listener knows why.
    func save(_ id: UUID) async -> Bool {
        if savedIDs.contains(id) { return true }
        if let underWay = saving[id] { return await underWay.value }
        guard let saver, let session = sessions[id] else { return false }
        mark(session)
        let task = Task { @MainActor in
            let isSaved = await saver(id)
            saving[id] = nil
            if !isSaved, !session.isChanged { unmark(session) }
            return isSaved
        }
        // The task begins once this function waits for it.
        saving[id] = task
        return await task.value
    }

    /// Whether the temporary book `id` is being saved to the library.
    func isSaving(_ id: UUID) -> Bool { saving[id] != nil }

    /// The open temporary book `id` is in `library` now, and its readers have turned to it. The registry lets go of the
    /// book at once and tells (`saves`), so that nothing asks about it any more. Its private copy loses its mark, so that no
    /// later start brings it back beside the library's book, and goes off the disk when the last of those readers closes.
    func finishSaved(_ id: UUID, in library: LibraryViewModel) {
        deletesAtQuit.remove(id)
        guard let session = sessions.removeValue(forKey: id) else { return }
        session.changes = nil
        unmark(session)
        savedIDs.insert(id)
        saved[id] = (session.owner, library)
        saves.send(id)
        readerClosed(ofBook: id)
    }

    /// Takes the temporary book `id` off the disk, whatever has it open: its reader has to be closed first, since a reader
    /// that writes later would make the book's folder again. Work that goes on in the book stops, without a word. What the
    /// preferences keep under the book's ID goes with it.
    func end(_ id: UUID) {
        deletesAtQuit.remove(id)
        guard let session = sessions.removeValue(forKey: id) else { return }
        session.changes = nil
        ended.insert(id)
        session.library.stopWork(on: id)
        session.owner.end()
        NarrationChoice.save(prefersText: false, for: id)
        BookManifestEditSessions.shared.forget(id)
    }

    /// Ends every open book and waits until each is off the disk.
    func endAll() {
        for id in sessions.keys { end(id) }
        saved.values.forEach { $0.owner.end() }
        saved = [:]
        TemporaryBook.waitForRemovals()
    }

    // MARK: - Quitting and starting

    /// The open books that a quit has to ask about, by the setting, in the order of their titles. One whose question
    /// was answered with Delete for an earlier try at this quit isn't asked about again unless it has changed since.
    var booksToAskAboutAtQuit: [Book] {
        sessions.keys.filter { asksBeforeClosing($0) && !deletesAtQuit.contains($0) }
            .compactMap { sessions[$0]?.library.bookByID($0) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// A quit goes on, and the listener answered Delete for the books `ids`. Nothing goes yet: something else can still
    /// cancel the quit (`forgetDeletesAtQuit()`).
    func noteDeleteAtQuit(_ ids: some Sequence<UUID>) { deletesAtQuit.formUnion(ids) }

    /// The quit was cancelled after all. The listener goes on with the books, so the next quit asks about them again.
    func forgetDeletesAtQuit() { deletesAtQuit = [] }

    /// The app is ending. Every open book goes off the disk, except one that still had a question to ask and got no
    /// answer, as when the system ends the session: its folder keeps its mark, and the next start finds it.
    func endForTermination() {
        for id in sessions.keys where !asksBeforeClosing(id) || deletesAtQuit.contains(id) { end(id) }
        // A book that stays saw a clean end, so the next start may open it again.
        for session in sessions.values {
            guard let folder = session.library.home.directory else { continue }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(Self.reopeningMarkName, isDirectory: false))
        }
        // The private copies of saved books go too, whatever still has them open.
        saved.values.forEach { $0.owner.end() }
        saved = [:]
        TemporaryBook.waitForRemovals()
    }

    /// As the app starts: clears away what earlier runs left among the temporary books, except the books that the
    /// listener had changed (`changedMarkName`), which wait to be opened again.
    /// - Parameter launch: When this run began. A folder made since is an import's of this run and stays.
    nonisolated static func clearLeftovers(madeBefore launch: Date) {
        LibraryHome.removeLeftovers(madeBefore: launch) { folder in
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(changedMarkName, isDirectory: false).path)
        }
    }

    /// The name of the file in a book's folder that counts the starts that opened the book again without a clean end
    /// since (`changedBooksLeft()`).
    nonisolated static let reopeningMarkName = "Reopening" // l10n: no (a file's name on disk)
    /// After this many starts of the Mac app in a row that opened a book again and didn't end cleanly, the book is left
    /// alone on the disk: it may be what ends TextMouth.
    nonisolated static let reopeningLimit = 2

    /// As the app starts, once the leftovers are cleared: the owners of the changed books that earlier runs left
    /// (`changedMarkName`), in the order of their folders' names. A folder that is no book, or whose book was opened
    /// again twice without a clean end since, stays on the disk untouched. Reads the disk, so off the main thread.
    nonisolated static func changedBooksLeft() -> [TemporaryBook] {
        let files = FileManager.default
        let parent = MachineLocalPaths.temporaryBooks
        let names = ((try? files.contentsOfDirectory(atPath: parent.path)) ?? []).sorted()
        // The iPhone only asks about such a book and opens none by itself, and the system ends the app there without a
        // word every day. So only the Mac counts its starts.
        let counts = !ThisDevice.isPhone
        return names.filter { !$0.hasPrefix(LibraryHome.removalPrefix) }.compactMap { name -> TemporaryBook? in
            let folder = parent.appendingPathComponent(name, isDirectory: true)
            guard files.fileExists(atPath: folder.appendingPathComponent(changedMarkName, isDirectory: false).path) else { return nil }
            let count = folder.appendingPathComponent(reopeningMarkName, isDirectory: false)
            let tries = (try? String(contentsOf: count, encoding: .utf8)).flatMap { Int($0) } ?? 0
            guard !counts || tries < reopeningLimit, let owner = try? TemporaryBook.reopen(at: folder) else {
                DiagnosticLog.event(.storage, "Left a changed temporary book on the disk unopened") // l10n: no (a log line)
                return nil
            }
            if counts { try? SavedFile.write(Data(String(tries + 1).utf8), to: count) }
            return owner
        }
    }

    /// Takes over `owners`, the changed books that an earlier run left (`changedBooksLeft()`), as open and changed books.
    /// - Returns: The IDs of those that are open now, for whoever shows their readers or asks about them.
    func takeBack(_ owners: [TemporaryBook]) -> [UUID] {
        owners.compactMap { owner -> UUID? in
            // A book that this run has open already, as when the library started late, is not taken a second time:
            // two libraries would write one record.
            let known = owner.imported.book.id
            guard !holds(known), saved[known] == nil, let id = begin(owner) else { return nil }
            sessions[id]?.isChanged = true
            return id
        }
    }
}
