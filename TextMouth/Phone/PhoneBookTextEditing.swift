import Foundation
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

/// Edit Text… on the iPhone (FR84): a book's text, or a transcribed
/// audiobook's transcript text, edited in TextMouth's own editor and taken
/// through the Mac's own reading back.
///
/// The Mac opens content.md in another app, and a session
/// (`BookTextEditSessions`) checks the file whenever that app saves it. Here
/// the editor's Save is the other app: it writes the text to content.md and
/// has the same session check it, so the same code decides whether the edit
/// is taken, indexes it, commits it to the book's record, moves the book's
/// places with their words, drops the kept reading text, and refreshes the
/// library's row and the open reader (`LibraryViewModel.commitTextEdit`).
/// Sync, the launch's cache pass, and every rebuild see a book being
/// edited exactly as they do on the Mac, since the session is the Mac's.
///
/// What differs is what a phone needs:
/// - **A refused save.** The Mac leaves the refused text in content.md for
///   the person to mend in their editor, with a copy kept beside it. On the
///   iPhone the editor holds that text, and keeps it as a draft
///   (`PhoneFileEditorDrafts`), so content.md has no need of it: it is put
///   back to the text TextMouth last took at once, before Save answers
///   (`putBackRefusedSave(of:)`). iOS may end the app at any moment in the
///   background, and a refused text left in content.md until the editor
///   closed would then stay there, the book held by text nobody can reach
///   and its earlier text gone. The copy kept beside content.md stays.
/// - **A session that ended under the editor,** because a transcription or
///   a re-read rewrote the text: the next Save begins one again from the
///   text as it is then, as the Mac's `resumeEditing(of:)` does.
/// - **A book replaced or removed under the editor:** Save says so, in the
///   Mac's words, and the text stays in the editor to copy.
/// - **The lines about tables,** TextMouth's own, which begin the text of a
///   book and say how its tables read (`ContentMarkdown.TableLines`), aren't
///   shown, so VoiceOver doesn't read them at the top of the text (B92). Save
///   writes them back. The Mac's editor opens the file itself, and shows them.
///
/// Shared code, so the Mac's test host tests it; only the iPhone app opens
/// an editor.
@MainActor
final class PhoneBookTextEditing {
    /// The app's Edit Text….
    static let shared = PhoneBookTextEditing()

    /// One book open in the editor.
    private struct OpenEdit {
        /// The library the book belongs to.
        weak var library: LibraryViewModel?
        /// The sessions the book is edited in: the library's own.
        let sessions: BookTextEditSessions
        /// The book's title as the editor opened, to name it by if it leaves
        /// the library.
        let title: String
        /// content.md as TextMouth last took or wrote it, which a refused
        /// save is put back to.
        var takenBytes: Data
        /// The digest of a save not taken that content.md may still hold;
        /// nil while it holds what TextMouth took or wrote.
        var refusedDigest: String?
        /// Why saves are no longer taken, in the Mac's words: the book was
        /// replaced by a new copy. Nil while they are.
        var stopped: String?
    }

    /// Reserve a short-lived restoration across awaits, including when a
    /// second window tries to open an editor while the session begins.
    private var restoring: Set<UUID> = []

    /// The books open in the editor, by ID. A phone shows one editor, so
    /// this holds one book at most; it is keyed so that every report names
    /// its book.
    private var edits: [UUID: OpenEdit] = [:]
    /// What the sessions' checks found, for a save to wait on.
    private let results = PhoneEditCheckResults<BookTextEditCheck>()
    /// Where the first-use explanation is remembered.
    private let preferences: UserDefaults
    /// Says what happened to a book under the open editor, after whatever
    /// VoiceOver is reading.
    private let announce: @MainActor (String) -> Void

    /// An Edit Text… that remembers its explanation in `preferences` and
    /// says what happens under the editor through `announce`: the app's,
    /// unless a test passes its own.
    init(
        preferences: UserDefaults = TextMouthRuntime.current.preferences,
        announce: @escaping @MainActor (String) -> Void = { PhoneAnnouncer.say($0) }
    ) {
        self.preferences = preferences
        self.announce = announce
    }

    // MARK: Opening

    /// Whether the book `bookID` is open in the editor.
    func isOpen(_ bookID: UUID) -> Bool {
        edits[bookID] != nil
    }

    /// Readies `book`'s text for the editor, as the Mac's Edit Text does
    /// before it opens content.md: waits for a removal of the book's
    /// download to end, reads the baseline once no re-read is under way,
    /// reads the text, and begins the book's session. Without `shortening`,
    /// the text stays as it is spelled, for unsaved changes typed into it.
    /// - Returns: What the editor shows, or why nothing opens, in the Mac's
    ///   words: an audiobook without a transcript, a text only in the cloud
    ///   (FR02) or not written yet, one being read again, one that can't be
    ///   read, or one larger than the editor takes.
    func open(
        _ book: Book, in library: LibraryViewModel, shortening: Bool = true
    ) async -> Result<PhoneFileEditorDocument, PhoneFileEditorRefusal> {
        let bookID = book.id
        // A removal of the book's download whose last look has said yes ends first (FR46), as on the Mac.
        await library.booksBeingFreed.waitUntilFreed([bookID])
        guard await BookTextEditSessions.hasText(book) else {
            return .failure(PhoneFileEditorRefusal(BookTextEditWording.noText(bookTitle: book.title)))
        }
        guard !restoring.contains(bookID) else {
            return .failure(PhoneFileEditorRefusal(BookTextEditWording.cannotBegin(.unreadable, bookTitle: book.title)))
        }
        // An editor left open on the book by a screen that went without closing it ends first.
        await close(bookID)
        let sessions = library.textEditSessions
        let bytes: Data
        switch await beginSession(for: book, in: library, sessions: sessions, purpose: .open(shortening: shortening)) {
        case .failure(let refusal):
            return .failure(refusal)
        case .success(let read):
            bytes = read
        }
        let text: String
        switch PhoneFileEditorLimits.text(from: bytes) {
        case .success(let read):
            text = ContentMarkdown.withoutTableMarker(read)
        case .failure(let failure):
            sessions.end(bookID)
            switch failure {
            case .tooLarge(let sizes):
                return .failure(PhoneFileEditorRefusal(BookTextEditWording.openFailed(bookTitle: book.title, reason: sizes)))
            case .notText:
                return .failure(PhoneFileEditorRefusal(BookTextEditWording.cannotBegin(.unreadable, bookTitle: book.title)))
            }
        }
        edits[bookID] = OpenEdit(library: library, sessions: sessions, title: book.title, takenBytes: bytes)
        return .success(PhoneFileEditorDocument(
            kind: .bookText(bookID),
            home: book.home,
            title: PhoneFileEditorWording.textTitle(bookTitle: book.title),
            text: text,
            notice: explanationTheFirstTime(),
            save: { [weak self] text in
                await self?.save(text, of: bookID) ?? .refused(BookTextEditWording.refused(.failed(BookTextEditWording.recordUnavailable), bookTitle: book.title))
            },
            close: { [weak self] in await self?.close(bookID) }
        ))
    }

    /// The Mac's explanation of Edit Text, in the iPhone's words for where
    /// the text opens, the first time on this iPhone, and nil ever after:
    /// remembered under the Mac's own key, machine-local.
    private func explanationTheFirstTime() -> String? {
        guard !BookTextEditor.explainedPreference.read(from: preferences) else { return nil }
        BookTextEditor.explainedPreference.write(true, to: preferences)
        return BookTextEditWording.explanationInApp
    }

    /// How often a baseline is read again when content.md changed between
    /// its fingerprint and its bytes being read.
    private static let baselineTries = 3

    /// Only opening the editor can shorten a book or refuse it for size.
    /// A resumed save may need to put back a larger file.
    private enum SessionPurpose: Equatable {
        case open(shortening: Bool)
        case restore
        case resume
    }

    /// Begins `book`'s session from the text its content.md holds now, and
    /// returns that text's bytes: the baseline is the library's
    /// (`LibraryViewModel.textEditBaseline`), and the bytes read
    /// after it must be the very bytes it fingerprinted, or both are read
    /// again, so the editor never shows one text while its session starts
    /// from another.
    private func beginSession(
        for book: Book,
        in library: LibraryViewModel,
        sessions: BookTextEditSessions, purpose: SessionPurpose = .resume
    ) async -> Result<Data, PhoneFileEditorRefusal> {
        // Only an opening may shorten. Put Back and a resumed Save compare
        // against the package as it is, even for an identical kept copy.
        let limit = purpose == .open(shortening: true) ? PhoneFileEditorLimits.largestTextBytes : nil
        for _ in 0..<Self.baselineTries {
            let baseline: BookTextBaseline
            switch await library.textEditBaseline(of: book, access: sessions.access, shortenUpTo: limit) {
            case .failure(let refusal):
                return .failure(PhoneFileEditorRefusal(refusal.message))
            case .success(let read):
                baseline = read
            }
            // A saved book can outgrow an earlier draft. Refuse it before
            // allocating the whole file or starting a session (B484).
            if case .open = purpose, baseline.cache.byteCount > PhoneFileEditorLimits.largestTextBytes {
                let sizes = PhoneFileEditorWording.tooLarge(bytes: Int(clamping: baseline.cache.byteCount),
                                                          limit: PhoneFileEditorLimits.largestTextBytes)
                return .failure(PhoneFileEditorRefusal(BookTextEditWording.openFailed(bookTitle: book.title, reason: sizes)))
            }
            guard let bytes = await OffMainWork.run({ Self.textBytes(of: book, sessions: sessions) }) else { break }
            guard sessions.access.hasher.digestOfData(bytes) == baseline.cache.digest else { continue }
            let bookID = book.id
            guard restoring.contains(bookID) == (purpose == .restore) else {
                return .failure(PhoneFileEditorRefusal(BookTextEditWording.cannotBegin(.unreadable, bookTitle: book.title)))
            }
            sessions.begin(bookID, BookTextEditSessions.Session(
                baseline: baseline,
                // Heard on the checking queue, and acted on in the order the checks ran: the main queue is first in, first out.
                report: { [weak self] bookID, found in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.handle(found, for: bookID) }
                    }
                }
            ))
            // The session's copy of the text its edits replace, from which an edit taken moves the book's places.
            sessions.keepOldText(of: book)
            return .success(bytes)
        }
        return .failure(PhoneFileEditorRefusal(BookTextEditWording.cannotBegin(.unreadable, bookTitle: book.title)))
    }

    /// The bytes of `book`'s content.md, read as storage work, with the
    /// book's paths under the data directory in use, and never downloaded;
    /// nil when they can't be read.
    private nonisolated static func textBytes(of book: Book, sessions: BookTextEditSessions) -> Data? {
        sessions.boundary.perform(.contentAnalysis) { _ in
            let url = MarkdownCacheService.cacheURL(for: sessions.boundary.rebasedToCurrent(book))
            return try? sessions.access.read(url) { try Data(contentsOf: url) }
        }
    }

    /// Restore a kept Markdown through the same session and refusal rollback
    /// as Save. Never take over a live editor or consume its first-use notice.
    func putBack(_ copy: PhoneKeptCopy, for book: Book, in library: LibraryViewModel) async -> PhoneFileEditorSaveOutcome {
        let sessions = library.textEditSessions
        let unavailable = PhoneFileEditorSaveOutcome.refused(BookTextEditWording.refused(
            .failed(BookTextEditWording.recordUnavailable), bookTitle: book.title
        ))
        guard restoring.insert(book.id).inserted else { return unavailable }
        defer { restoring.remove(book.id) }
        guard !isOpen(book.id), !sessions.isEditing(book.id),
              copy.canPutBack(in: book, hasTranscript: await BookTextEditSessions.hasText(book)) else { return unavailable }
        let text: String
        do {
            text = try await OffMainWork.runThrowing {
                guard PhoneKeptCopy.hasEditableCache(in: book.tmbDirectory) else { throw CocoaError(.fileReadTooLarge) }
                return try copy.text(in: book.tmbDirectory)
            }
        } catch {
            return .refused(BookTextEditWording.cannotBegin(.unreadable, bookTitle: book.title))
        }
        guard !isOpen(book.id), !sessions.isEditing(book.id), !library.keptCopyBusy(book) else { return unavailable }
        switch await beginSession(for: book, in: library, sessions: sessions, purpose: .restore) {
        case .failure(let refusal):
            return .refused(refusal.message)
        case .success(let before):
            guard !library.keptCopyBusy(book), before.count <= PhoneFileEditorLimits.largestTextBytes else {
                sessions.end(book.id)
                return unavailable
            }
            edits[book.id] = OpenEdit(library: library, sessions: sessions, title: book.title, takenBytes: before)
            let outcome = await save(text, of: book.id, restoring: copy)
            await close(book.id)
            return outcome
        }
    }

    // MARK: Saving

    /// Saves `text` as the text of the book `bookID`: writes it to
    /// content.md, as the person's editor does on the Mac, and has the
    /// book's session check it. An edit taken has reached the library's row
    /// and the open readers by the time this returns.
    private func save(_ text: String, of bookID: UUID, restoring copy: PhoneKeptCopy? = nil) async -> PhoneFileEditorSaveOutcome {
        guard let edit = edits[bookID] else {
            return .refused(BookTextEditWording.refused(.failed(BookTextEditWording.recordUnavailable), bookTitle: ""))
        }
        if let stopped = edit.stopped {
            return .refused(stopped)
        }
        guard let library = edit.library, let book = library.bookByID(bookID) else {
            return .refused(BookTextEditWording.stoppedBookGone(bookTitle: edit.title))
        }
        let sessions = edit.sessions
        // A session that a rewrite of the text ended (`pauseEditing(of:)`) begins again from the text as it is now.
        if !sessions.isEditing(bookID) {
            switch await beginSession(for: book, in: library, sessions: sessions) {
            case .failure(let refusal):
                return .refused(refusal.message)
            case .success(let bytes):
                edits[bookID]?.takenBytes = bytes
                edits[bookID]?.refusedDigest = nil
            }
        }
        // A restarted session may have read a different original. Use it
        // for both the marker and the copy protecting this save.
        let before = edits[bookID]?.takenBytes ?? edit.takenBytes
        let data = copy == nil ? Self.bytes(of: text, replacing: before) : Data(text.utf8)
        let recovery: SaveRecovery?
        do {
            // Put Back saves immediately after opening. Queue the write behind
            // keepOldText so the places always move from the previous text.
            let write = await OffMainWork.run(on: sessions.queue) {
                Result { try Self.write(data, asTextOf: book, sessions: sessions, restoring: copy, over: before) }
            }
            recovery = try write.get()
        } catch let refusal as PhoneFileEditorRefusal {
            return .refused(refusal.message)
        } catch {
            return .refused(BookTextEditWording.refused(.failed(error.localizedDescription), bookTitle: book.title))
        }
        let found = await results.check(bookID, on: sessions.queue) { sessions.scheduleCheck(of: book) }
        // The queue orders our checks, but a second device can still
        // replace content.md between our rename and the check. Only the
        // submitted bytes can justify closing the editor or rolling back.
        let submitted = await OffMainWork.run { sessions.access.hasher.digestOfData(data) }
        switch found {
        case .adopted?, .unchanged?:
            // A transcript's time lines may have been refreshed since it was
            // read, so its own edit is compared, not what lies there now.
            var read = sessions.baseline(of: bookID)?.cache
            if case .adopted(let taken)? = found, let edited = taken.edited { read = edited }
            guard read?.digest == submitted else {
                return .refused(BookTextEditWording.stoppedBookReadAgain(bookTitle: book.title))
            }
            edits[bookID]?.takenBytes = data
            await recovery?.discard(in: sessions)
            guard case .adopted(let taken)? = found else {
                return .saved(announcement: copy == nil ? nil : KeptCopyWording.unchanged)
            }
            edits[bookID]?.takenBytes = taken.markedBytes ?? data
            // A feed episode's transcript says where it stays, as the first edit of a Mac session does.
            if taken.committed.isFeedItem {
                return .saved(announcement: BookTextEditWording.updatedInFeed, includesNotice: true)
            }
            return .saved(announcement: BookTextEditWording.updated)
        case .refused(let refusal, let digest, let keptCopy)?:
            if let digest, digest != submitted {
                return .refused(BookTextEditWording.stoppedBookReadAgain(bookTitle: book.title))
            }
            edits[bookID]?.refusedDigest = digest
            // The editor keeps the refused text; content.md gets back the text last taken before this answers.
            if await putBackRefusedSave(of: bookID) {
                await recovery?.discard(in: sessions)
                // The session finds the text it last took, and no longer holds a refusal against a rebuild.
                _ = await results.check(bookID, on: sessions.queue) { sessions.scheduleCheck(of: book) }
            }
            return .refused(BookTextEditWording.notTaken(refusal, bookTitle: book.title, keptCopy: keptCopy))
        case .inCloud?:
            return .refused(BookTextEditWording.cannotBegin(.inCloud, bookTitle: book.title))
        case .missing?, .replaced?, nil:
            guard library.bookByID(bookID) != nil else {
                return .refused(BookTextEditWording.stoppedBookGone(bookTitle: edit.title))
            }
            return .refused(BookTextEditWording.refused(.failed(BookTextEditWording.recordUnavailable), bookTitle: book.title))
        }
    }

    /// The bytes of the content.md that holds `text`, the text as the editor
    /// has it, in place of `taken`: behind the lines about tables that `taken`
    /// begins with, if it does, which the editor didn't show. A draft an earlier
    /// version kept can hold such a line; those of `taken` go in its place.
    private nonisolated static func bytes(of text: String, replacing taken: Data) -> Data {
        let bytes = Data(text.utf8)
        guard let hidden = ContentMarkdown.TableLines(ofBytes: taken) else { return bytes }
        let drafted = ContentMarkdown.TableLines(ofBytes: bytes)?.text.utf8.count ?? 0
        return Data(hidden.text.utf8) + bytes.dropFirst(drafted)
    }

    /// An atomic write alone protects only until the rename. The expensive
    /// parse and diff follow it. Until the record takes the edit or the old
    /// text is back in place, keep the original in Kept Copies (B75). No
    /// cleanup on deinit: an interrupted save must leave it there.
    struct SaveRecovery: Sendable {
        private let url: URL
        private let identity: ContentFileIdentity

        /// A new file owned by this save alone. A normal keepCopy may
        /// instead return a user's existing copy, which must never go.
        init(
            _ before: Data, beside cache: URL,
            write: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .withoutOverwriting) }
        ) throws {
            let base = LibraryIndexQuarantine.copyURL(for: cache, at: Date(), marker: TextMouthPaths.keptTextCopyMarker)
            url = base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + "-" + UUID().uuidString)
            // A partial file under its final name already appears in
            // Kept Copies. Finish the write away from the package first.
            let folder = try BookExportService.makeScratchFolder(near: cache)
            defer { try? FileManager.default.removeItem(at: folder) }
            let staged = folder.appendingPathComponent(cache.lastPathComponent)
            try write(before, staged)
            try SavedFile.flushToDisk(staged)
            try BookExportService.moveExclusively(staged, to: url)
            guard let written = ContentFileIdentity(of: url), written.byteCount == before.count else {
                throw CocoaError(.fileReadUnknown)
            }
            identity = written
        }

        /// Leave a moved or replaced file alone. A failed unlink just
        /// leaves another copy for the listener.
        func discard(in sessions: BookTextEditSessions) async {
            await OffMainWork.run(on: sessions.queue) {
                sessions.boundary.perform(.contentAnalysis) { _ in
                    guard ContentFileIdentity(of: url) == identity else { return }
                    _ = unlink(url.path)
                }
            }
        }
    }

    /// Publish in one step, after preserving the previous bytes. Exposed
    /// to tests so they can stop before the session even begins checking.
    nonisolated static func write(
        _ data: Data, asTextOf book: Book, sessions: BookTextEditSessions, restoring copy: PhoneKeptCopy?, over before: Data
    ) throws -> SaveRecovery? {
        try sessions.boundary.perform(.contentAnalysis) { _ in
            let url = MarkdownCacheService.cacheURL(for: sessions.boundary.rebasedToCurrent(book))
            try copy?.check(in: book.tmbDirectory)
            // Compare the bytes once. Don't load an unexpectedly large
            // replacement, or read another whole book after making a copy.
            func changed() -> PhoneFileEditorRefusal {
                PhoneFileEditorRefusal(BookTextEditWording.stoppedBookReadAgain(bookTitle: book.title))
            }
            guard sessions.isEditing(book.id), let original = ContentFileIdentity(of: url),
                  original.byteCount == before.count, textBytes(of: book, sessions: sessions) == before
            else { throw changed() }
            if before == data { return nil }
            let recovery: SaveRecovery?
            if copy != nil {
                // Put Back keeps a permanent copy even after adoption.
                guard BookTextEditSessions.keepCopy(of: url, bytes: before) != nil else {
                    throw PhoneFileEditorRefusal(BookTextEditWording.refused(.failed(BookTextEditWording.noCopyKept), bookTitle: book.title))
                }
                recovery = nil
            } else {
                recovery = try SaveRecovery(before, beside: url)
            }
            // An in-place change moves ctime, a replacement changes the inode.
            guard sessions.isEditing(book.id), ContentFileIdentity(of: url) == original else { throw changed() }
            try SavedFile.write(data, to: url)
            return recovery
        }
    }

    // MARK: Closing

    /// The editor on the book `bookID` has closed: a refused save that
    /// could not be put back when it was refused is tried once more, and
    /// the book's session ends, with its copy of the text. Nothing for a
    /// book not open in the editor.
    private func close(_ bookID: UUID) async {
        guard edits[bookID] != nil else { return }
        await putBackRefusedSave(of: bookID)
        guard let edit = edits.removeValue(forKey: bookID) else { return }
        results.forget(bookID)
        edit.sessions.end(bookID)
    }

    /// Puts content.md of the book `bookID` back to the text TextMouth last
    /// took when a check found it holding a save that was refused
    /// (`OpenEdit.refusedDigest`), off the main thread, and forgets the
    /// refusal once content.md no longer holds it. Nothing without one.
    /// - Returns: Whether content.md was written.
    @discardableResult
    private func putBackRefusedSave(of bookID: UUID) async -> Bool {
        guard let edit = edits[bookID], let refused = edit.refusedDigest, let book = edit.library?.bookByID(bookID) else { return false }
        let taken = edit.takenBytes
        let sessions = edit.sessions
        let outcome = await OffMainWork.run { Self.putBack(taken, over: refused, of: book, sessions: sessions) }
        // Still the same refusal: a later check may have found another meanwhile.
        if outcome != .failed, edits[bookID]?.refusedDigest == refused {
            edits[bookID]?.refusedDigest = nil
        }
        return outcome == .written
    }

    /// What putting a refused save back came to.
    private enum PutBack {
        /// content.md holds the text last taken again.
        case written
        /// content.md no longer held the refused save, so it was left alone.
        case notHeld
        /// The write failed, and content.md still holds the refused save.
        case failed
    }

    /// Writes `taken`, the text TextMouth last took, as `book`'s content.md
    /// again, only while content.md still holds the refused save whose
    /// digest is `refused`: text a rebuild or another device has written
    /// there since is never written over. A write that fails is logged, by
    /// the book's title alone, and leaves content.md as the Mac would: the
    /// refused text, with its copy beside it.
    private nonisolated static func putBack(_ taken: Data, over refused: String, of book: Book, sessions: BookTextEditSessions) -> PutBack {
        sessions.boundary.perform(.contentAnalysis) { _ in
            let url = MarkdownCacheService.cacheURL(for: sessions.boundary.rebasedToCurrent(book))
            guard let held = try? sessions.access.read(url, { try Data(contentsOf: url) }),
                  sessions.access.hasher.digestOfData(held) == refused else { return .notHeld }
            do {
                try SavedFile.write(taken, to: url)
                return .written
            } catch {
                // The tag of an edit that could not be read or committed, as a check logs it.
                let reason = book.isFeedItem ? error.logSummary : error.localizedDescription
                DiagnosticLog.event(.storage, "TEXT_EDIT_FAILED: \(book.diagnosticTitle): its earlier text could not be put back: \(reason)") // l10n: no (debug log text)
                return .failed
            }
        }
    }

    // MARK: What a Check Found

    /// Acts on what a check of the book `bookID` found, or what a rebuild
    /// of its text did, and records it for the save that waits on it: an
    /// edit taken is given to the library, which refreshes the book's row
    /// and its open readers; only Save can identify a refusal as its
    /// own to put back; text a rebuild replaced is said, with where the
    /// text it replaced was kept; a book gone from the library ends its
    /// session. The editor's own screen says what a save came to.
    func handle(_ found: BookTextEditCheck, for bookID: UUID) {
        guard let edit = edits[bookID] else { return }
        var isUnchanged = false
        switch found {
        case .unchanged:
            isUnchanged = true
        case .inCloud, .refused:
            break
        case .adopted(let taken):
            edit.library?.commitTextEdit(taken)
            edits[bookID]?.refusedDigest = nil
        case .replaced:
            // content.md holds the rebuilt text now: nothing of the editor's is there to put back.
            edits[bookID]?.refusedDigest = nil
            announce(BookTextEditWording.replaced(bookTitle: edit.library?.bookByID(bookID)?.title ?? edit.title))
        case .missing:
            if edit.library?.bookByID(bookID) == nil {
                edit.sessions.end(bookID)
            }
        }
        results.record(found, for: bookID, isUnchanged: isUnchanged)
    }

    // MARK: Rewrites of the Text Under the Editor

    /// Pauses `book`'s session before a change rewrites its transcript or
    /// its text, as the Mac's editor does: an edit saved but not yet
    /// checked is settled off the main thread, and the session ends, since
    /// the change rewrites the text it watched. The editor stays open; its
    /// next Save begins a session again.
    /// - Returns: Whether the book was being edited.
    func pauseEditing(of book: Book) async -> Bool {
        guard let edit = edits[book.id], edit.sessions.isEditing(book.id) else { return false }
        let sessions = edit.sessions
        // What the settlement says to read is of no use here: the change that follows rewrites the text itself.
        _ = await OffMainWork.run { sessions.settlePendingEdit(of: book) }
        sessions.end(book.id)
        // The change writes content.md itself, keeping any text it replaces: nothing of the editor's is put back over it.
        edits[book.id]?.refusedDigest = nil
        return true
    }

    /// Begins `book`'s session again after a change that `pauseEditing(of:)`
    /// paused has failed, from the text the book has now. Says why when the
    /// text can't be read, as the Mac does.
    func resumeEditing(of book: Book) async {
        guard let edit = edits[book.id], let library = edit.library, !edit.sessions.isEditing(book.id) else { return }
        switch await beginSession(for: book, in: library, sessions: edit.sessions) {
        case .failure(let refusal):
            announce(refusal.message)
        case .success(let bytes):
            edits[book.id]?.takenBytes = bytes
        }
    }

    /// Ends the session of the book `bookID` because Replace Existing put a
    /// new copy, `title` before it, in the book's place (ST04), saying so in
    /// the Mac's words: the text in the editor went with the old copy, so
    /// its Save says the same and takes nothing. Nothing for a book not open
    /// in the editor.
    func endBecauseBookWasReplaced(_ bookID: UUID, title: String) {
        guard let edit = edits[bookID] else { return }
        let words = BookTextEditWording.stoppedBookReplaced(bookTitle: edit.title.isEmpty ? title : edit.title)
        edits[bookID]?.stopped = words
        // The new copy's text is in content.md: nothing of the editor's is put back over it.
        edits[bookID]?.refusedDigest = nil
        edit.sessions.end(bookID)
        announce(words)
    }
}
