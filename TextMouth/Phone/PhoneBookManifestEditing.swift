import Foundation
import TextMouthBase
import TextMouthParsers

/// Edit Manifest… on the iPhone (FR84): an audiobook of tracks'
/// manifest.json edited in TextMouth's own editor and taken through the
/// Mac's own reading back, as Edit Text… is (`PhoneBookTextEditing`).
///
/// The editor's Save writes the manifest, as the person's editor does on the
/// Mac, and the book's session (`BookManifestEditSessions`) checks it as an
/// import checks one: a good manifest rebuilds the book's headings, moves
/// its places to their tracks, is committed to its record, and reaches the
/// library's row and the open readers (`LibraryViewModel.commitManifestEdit`);
/// one with a problem changes nothing, and the problem is said in the
/// import's words.
///
/// A refused manifest stays in the book's folder on the Mac while the
/// person mends it in their editor. The iPhone's editor holds the refused
/// text, and keeps it as a draft (`PhoneFileEditorDrafts`), so the manifest
/// TextMouth last took is put back at once, before Save answers
/// (`putBackRefusedSave(of:)`): iOS may end the app at any moment in the
/// background, and the book must never keep a manifest nobody can reach to
/// mend.
///
/// This type also acts on what a look at a manifest found outside any
/// editor (FR18, `handle(_:for:in:)`): an edit that came from another
/// device, or was found as a book loaded, is given to the library and said,
/// as on the Mac.
///
/// **When it is said.** The looks run as TextMouth starts, as a book opens,
/// and as TextMouth becomes active with a book open: never at the moment a
/// sync brings a file. The Mac says "Manifest updated" at once while it is
/// the active app, and otherwise keeps the words until it is
/// (`PackageFileEditing.announce`), so they never talk over another app.
/// The iPhone does the same (`say(_:)`, `announcePending()`): TextMouth can
/// start in the background there, where nothing said is heard. The words
/// are queued behind what VoiceOver is reading and never cut it off, since
/// the listener did not ask for them.
///
/// Shared code, so the Mac's test host tests it; only the iPhone app opens
/// an editor.
@MainActor
final class PhoneBookManifestEditing {
    /// The app's Edit Manifest….
    static let shared = PhoneBookManifestEditing()

    /// One book whose manifest is open in the editor.
    private struct OpenEdit {
        /// The library the book belongs to.
        weak var library: LibraryViewModel?
        /// The same package use that sync checks for an audio edit. It
        /// lasts through a refused save and any restoration on close.
        let lease: AudioEditActivity.Lease
        /// The manifest as TextMouth last took or wrote it, which a refused
        /// save is put back to.
        var takenBytes: Data
        /// The digest of a save not taken that the manifest may still hold;
        /// nil while it holds what TextMouth took or wrote.
        var refusedDigest: String?
        /// The digest of what the manifest holds as far as this editor knows: what it read, saved, or put back. Save
        /// writes over nothing else, and over a save of its own also where that one waits for tracks still to come.
        var heldDigest: String
    }

    /// The sessions of the manifests being edited.
    let sessions: BookManifestEditSessions
    /// The books whose manifest is open in the editor, by ID.
    private var edits: [UUID: OpenEdit] = [:]
    /// What the sessions' checks found, for a save to wait on.
    private let results = PhoneEditCheckResults<BookManifestEditCheck>()
    /// The digest of the manifest last refused for each book outside the
    /// editor, so the same refused bytes are said once, however often they
    /// are looked at.
    private var announcedRefusals: [UUID: String] = [:]
    /// Where the first-use explanation is remembered.
    private let preferences: UserDefaults
    /// Says what a look outside the editor found.
    private let announce: @MainActor (String) -> Void
    /// Whether TextMouth is the active app, so that someone is there to
    /// hear what a look found. The iPhone app sets it at launch; the Mac's
    /// test host, and a test, are always active.
    var isAppActive: @MainActor () -> Bool = { true }
    /// What the looks found while TextMouth was not active, oldest first,
    /// each sentence once, to be said as it becomes active.
    private(set) var pendingAnnouncements: [String] = []

    /// An Edit Manifest… over `sessions`, which remembers its explanation
    /// in `preferences` and says what a look found through `announce`: the
    /// app's, unless a test passes its own.
    init(
        sessions: BookManifestEditSessions = .shared,
        preferences: UserDefaults = TextMouthRuntime.current.preferences,
        announce: @escaping @MainActor (String) -> Void = { PhoneAnnouncer.sayResult($0) }
    ) {
        self.sessions = sessions
        self.preferences = preferences
        self.announce = announce
    }

    // MARK: Opening

    /// Readies `book`'s manifest for the editor, as the Mac's Edit Manifest
    /// does before it opens the file: a book without a manifest is given
    /// one first, from the book as it is (`BookManifestFile.prepare`), and
    /// the book's session begins.
    /// - Returns: What the editor shows, or why nothing opens, in the Mac's
    ///   words: a book that is no audiobook of tracks, one only in the cloud
    ///   (FR02), or a manifest that could not be written or read.
    func open(_ book: Book, in library: LibraryViewModel) async -> Result<PhoneFileEditorDocument, PhoneFileEditorRefusal> {
        let bookID = book.id
        guard BookManifestEditing.canEditManifest(of: book, isTrackFolder: true) else {
            return .failure(PhoneFileEditorRefusal(BookManifestEditWording.noManifest(bookTitle: book.title)))
        }
        // An editor left open on the book by a screen that went without closing it ends first.
        if let old = edits[bookID] { await close(old.lease) }
        // Hold the package before the first read, including preparation
        // of a missing manifest. A failed open releases the local lease.
        let lease = library.audioEditActivity.lease(bookID)
        let bytes: Data
        switch await beginSession(for: book, in: library) {
        case .failure(let refusal):
            return .failure(refusal)
        case .success(let read):
            bytes = read
        }
        let text: String
        switch PhoneFileEditorLimits.text(from: bytes) {
        case .success(let read):
            text = read
        case .failure(let failure):
            sessions.end(bookID)
            let reason: String
            switch failure {
            case .tooLarge(let sizes): reason = sizes
            case .notText: reason = BookManifestEditWording.unreadable
            }
            return .failure(PhoneFileEditorRefusal(BookManifestEditWording.openFailed(bookTitle: book.title, reason: reason)))
        }
        edits[bookID] = OpenEdit(library: library, lease: lease, takenBytes: bytes, heldDigest: FingerprintHasher.md5.digestOfData(bytes))
        return .success(PhoneFileEditorDocument(
            kind: .manifest(bookID),
            home: book.home,
            title: PhoneFileEditorWording.manifestTitle(bookTitle: book.title),
            text: text,
            notice: explanationTheFirstTime(),
            keepsDraft: { [weak library] in library?.workKept(bookID) },
            save: { [weak self] text in
                await self?.save(text, using: lease) ?? .refused(BookManifestEditWording.cannotBegin(bookTitle: book.title, reason: BookManifestEditWording.unreadable))
            },
            close: { [weak self] in await self?.close(lease) }
        ))
    }

    /// The Mac's explanation of Edit Manifest, in the iPhone's words for
    /// where the manifest opens, the first time on this iPhone, and nil ever
    /// after: remembered under the Mac's own key, machine-local.
    private func explanationTheFirstTime() -> String? {
        guard !BookManifestEditor.explainedPreference.read(from: preferences) else { return nil }
        BookManifestEditor.explainedPreference.write(true, to: preferences)
        return BookManifestEditWording.explanationInApp
    }

    /// Begins `book`'s session from its manifest as it is now, written
    /// first for a book without one, and returns the manifest's bytes. Says
    /// why not in the Mac's words.
    private func beginSession(for book: Book, in library: LibraryViewModel) async -> Result<Data, PhoneFileEditorRefusal> {
        let title = book.title
        let folder = book.bookFileURL
        switch await OffMainWork.run({ BookManifestEditing.isTrackFolder(folder) }) {
        case nil:
            return .failure(PhoneFileEditorRefusal(BookManifestEditWording.inCloud(bookTitle: title)))
        case false?:
            return .failure(PhoneFileEditorRefusal(BookManifestEditWording.noManifest(bookTitle: title)))
        case true?:
            break
        }
        let sessions = self.sessions
        let ready: BookManifestFile.Ready
        switch await OffMainWork.run({ BookManifestFile.prepare(book, sessions: sessions) }) {
        case .failure(.inCloud):
            return .failure(PhoneFileEditorRefusal(BookManifestEditWording.inCloud(bookTitle: title)))
        case .failure(.notTrackFolder):
            return .failure(PhoneFileEditorRefusal(BookManifestEditWording.noManifest(bookTitle: title)))
        case .failure(.failed(let reason)):
            return .failure(PhoneFileEditorRefusal(BookManifestEditWording.cannotBegin(bookTitle: title, reason: reason)))
        case .success(let found):
            ready = found
        }
        // The bytes shown must be the bytes the session starts from: a manifest that changed since it was fingerprinted
        // is refused as one that can't be read, and the person asks again.
        let url = ready.location.url
        guard let bytes = await OffMainWork.run({ try? Data(contentsOf: url) }),
              FingerprintHasher.md5.digestOfData(bytes) == ready.fingerprint.digest else {
            return .failure(PhoneFileEditorRefusal(BookManifestEditWording.cannotBegin(bookTitle: title, reason: BookManifestEditWording.unreadable)))
        }
        sessions.begin(book.id, BookManifestEditSessions.Session(
            baseline: ready.fingerprint,
            // Heard on the checking queue, and acted on in the order the checks ran: the main queue is first in, first out.
            report: { [weak self, weak library] bookID, found in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let library else { return }
                        self?.handle(found, for: bookID, in: library)
                    }
                }
            }
        ))
        return .success(bytes)
    }

    // MARK: Saving

    /// Only the sheet that read these bytes can save them. A late
    /// callback must not borrow a new sheet's baseline or a replacement
    /// book's manifest, even if the library kept the same book ID.
    private func save(_ text: String, using lease: AudioEditActivity.Lease) async -> PhoneFileEditorSaveOutcome {
        let bookID = lease.bookID
        guard let edit = edits[bookID], edit.lease === lease, let library = edit.library, let book = library.bookByID(bookID) else {
            return .refused(BookManifestEditWording.cannotBegin(bookTitle: "", reason: BookManifestEditWording.unreadable))
        }
        let sessions = self.sessions
        let data = Data(text.utf8)
        let digest: String
        do {
            let held = edit.heldDigest
            digest = try await OffMainWork.runThrowing {
                try Self.write(data, asManifestOf: book, sessions: sessions, notingIt: false, onlyOver: held)
                return FingerprintHasher.md5.digestOfData(data)
            }
        } catch {
            return .refused(BookManifestEditWording.cannotBegin(bookTitle: book.title, reason: error.localizedDescription))
        }
        if edits[bookID]?.lease === lease { edits[bookID]?.heldDigest = digest }
        let found = await results.check(bookID, on: sessions.queue) { sessions.scheduleCheck(of: book) }
        // A replacement can land between our write and the session's
        // check. Report success or restore only for our own exact bytes.
        guard edits[bookID]?.lease === lease else { return .refused(BookManifestEditWording.unreadable) }
        switch found {
        case .adopted?, .unchanged?:
            guard sessions.baseline(of: bookID)?.digest == digest else { return .refused(BookManifestEditWording.unreadable) }
            edits[bookID]?.takenBytes = data
            edits[bookID]?.refusedDigest = nil
            if case .adopted? = found { return .saved(announcement: BookManifestEditWording.updated) }
            return .saved(announcement: nil)
        case .refused(let problem, let checked)?:
            if checked == digest {
                edits[bookID]?.refusedDigest = digest
                await putBackRefusedSave(of: bookID)
            }
            return .refused(BookManifestEditWording.notTaken(problem: problem, bookTitle: book.title))
        case .inCloud?:
            return .refused(BookManifestEditWording.inCloud(bookTitle: book.title))
        case .missing?, nil:
            return .refused(BookManifestEditWording.cannotBegin(bookTitle: book.title, reason: BookManifestEditWording.unreadable))
        }
    }

    /// Writes `data` only over the expected version of `book`'s manifest,
    /// in one step, as storage work, with the book's paths under the data
    /// directory in use. With `notingIt`, the write is TextMouth's own, which
    /// the book's session starts from (`BookManifestFile.write`); without,
    /// it is the person's save, which the session's next check finds.
    private nonisolated static func write(
        _ data: Data,
        asManifestOf book: Book,
        sessions: BookManifestEditSessions,
        notingIt: Bool,
        onlyOver expected: String
    ) throws {
        try sessions.boundary.perform(.contentAnalysis) { _ in
            let current = sessions.boundary.rebasedToCurrent(book)
            let folder = current.bookFileURL
            let location = AudioManifestLocation.find(in: folder) ?? AudioManifestLocation.forNewManifest(in: folder)
            let held = try Data(contentsOf: location.url)
            guard sessions.isEditing(book.id), FingerprintHasher.md5.digestOfData(held) == expected else {
                // Restoration is already settled when the refused bytes
                // are gone. Save must tell the editor to keep the draft.
                if notingIt { return }
                throw CocoaError(.fileWriteFileExists)
            }
            if notingIt {
                try BookManifestFile.write(data: data, at: location, of: current.id, sessions: sessions)
            } else {
                try SavedFile.write(data, to: location.url)
            }
        }
    }

    // MARK: Closing

    /// The editor on the manifest of the book `bookID` has closed: a refused
    /// save that could not be put back when it was refused is tried once
    /// more, and the book's session ends. Nothing for a book not open in
    /// the editor.
    private func close(_ lease: AudioEditActivity.Lease) async {
        let bookID = lease.bookID
        guard edits[bookID]?.lease === lease else { return }
        await putBackRefusedSave(of: bookID)
        guard edits[bookID]?.lease === lease else { return }
        edits[bookID] = nil
        defer { lease.end() }
        results.forget(bookID)
        sessions.end(bookID)
    }

    /// Puts the manifest of the book `bookID` back to the one TextMouth last
    /// took when a check found it holding a save that was refused
    /// (`OpenEdit.refusedDigest`), off the main thread, as a write of
    /// TextMouth's own, which the book's session starts from; and forgets
    /// the refusal unless the write failed, which is logged by the book's
    /// title alone. Nothing without one.
    private func putBackRefusedSave(of bookID: UUID) async {
        guard let edit = edits[bookID], let refused = edit.refusedDigest, let book = edit.library?.bookByID(bookID) else { return }
        let taken = edit.takenBytes
        let sessions = self.sessions
        let isSettled = await OffMainWork.run {
            do {
                try Self.write(taken, asManifestOf: book, sessions: sessions, notingIt: true, onlyOver: refused)
                return true
            } catch {
                // The tag of every manifest write that fails.
                DiagnosticLog.event(.storage, "MANIFEST_NOT_WRITTEN: \(book.diagnosticTitle): \(book.loggable(error))")
                return false
            }
        }
        // Still the same refusal: a later check may have found another meanwhile.
        if isSettled, edits[bookID]?.lease === edit.lease, edits[bookID]?.refusedDigest == refused {
            edits[bookID]?.refusedDigest = nil
            edits[bookID]?.heldDigest = FingerprintHasher.md5.digestOfData(taken)
        }
    }

    /// Ends the session of the book `bookID`, as Replace Existing does for
    /// the copy it replaces: quietly, as on the Mac. An editor open on the
    /// book keeps its draft but cannot save it over the new copy.
    func end(_ bookID: UUID) {
        sessions.end(bookID)
        // The new copy's manifest is in the folder: nothing of the editor's is put back over it.
        edits[bookID]?.refusedDigest = nil
        announcedRefusals[bookID] = nil
    }

    // MARK: What a Check or a Look Found

    /// Acts on what a check of the book `bookID` of `library` found, or
    /// what a look at its manifest outside any editor found (FR18), and
    /// records it for a save that waits on it: an edit taken is given to
    /// the library, which refreshes the book's row and its open readers; an
    /// edit refused changes nothing. While the book's manifest is open in
    /// the editor, the editor's own screen says what a save came to;
    /// otherwise VoiceOver hears "Manifest updated", or a refusal once for
    /// the same bytes, as on the Mac.
    func handle(_ found: BookManifestEditCheck, for bookID: UUID, in library: LibraryViewModel) {
        let isOpenInEditor = edits[bookID] != nil
        var isUnchanged = false
        switch found {
        case .unchanged:
            isUnchanged = true
        case .inCloud, .missing:
            break
        case .adopted(let edit):
            announcedRefusals[bookID] = nil
            edits[bookID]?.refusedDigest = nil
            library.commitManifestEdit(edit)
            if !isOpenInEditor {
                say(BookManifestEditWording.updated)
            }
        case .refused(let problem, let digest):
            if !isOpenInEditor, announcedRefusals[bookID] != digest {
                announcedRefusals[bookID] = digest
                say(BookManifestEditWording.notTaken(problem: problem, bookTitle: library.bookByID(bookID)?.title ?? ""))
            }
        }
        if isOpenInEditor {
            results.record(found, for: bookID, isUnchanged: isUnchanged)
        }
    }

    // MARK: Saying What a Look Found

    /// Says `sentence`, what a look outside the editor found, now while
    /// TextMouth is active; otherwise keeps it, once, until it is.
    private func say(_ sentence: String) {
        guard isAppActive() else {
            if !pendingAnnouncements.contains(sentence) {
                pendingAnnouncements.append(sentence)
            }
            return
        }
        announce(sentence)
    }

    /// TextMouth became active: says what waited for it, as one
    /// announcement, so no sentence cuts off the one before it.
    func announcePending() {
        guard !pendingAnnouncements.isEmpty else { return }
        let sentences = pendingAnnouncements
        pendingAnnouncements = []
        announce(SentenceWording.joined(sentences))
    }

    /// Looks at `book`'s manifest for an edit made outside the editor, off
    /// the main thread (`BookManifestEditSessions.scheduleLook`), and acts
    /// on what was found in `library`: for a book open in a reader as
    /// TextMouth becomes active, `pauses` being the pauses the reader keeps
    /// between its tracks. As the Mac's editor looks (FR18).
    func lookForOutsideEdit(of book: Book, showingPauses pauses: ChapterPauses?, in library: LibraryViewModel) {
        let bookID = book.id
        // Weak at both closures: a strong capture in the outer one would hold the library until the look ends.
        sessions.scheduleLook(at: book, showingPauses: pauses) { [weak self, weak library] found in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let library else { return }
                    self.handle(found, for: bookID, in: library)
                }
            }
        }
    }
}
