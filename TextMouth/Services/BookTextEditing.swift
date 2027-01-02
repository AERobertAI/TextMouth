import Foundation
import os
import TextMouthBase
import TextMouthParsers

// MARK: - What an Edit Is Checked Against (FR05)

extension FileFingerprint {
    /// Edit Text and Edit Manifest can skip the bytes only on an exact
    /// match with a precise clock (FU06). APFS keeps nanoseconds, but an
    /// editor can still set a whole-second date. Clamped dates also hide
    /// changes, as can a newer attachment that sets an RTFD folder's date.
    func rulesOutEdit(with current: FileStamp, at url: URL) -> Bool {
        let time = current.modificationTimeNanoseconds
        guard current == stamp, time != .min, time != .max, !time.isMultiple(of: 1_000_000_000) else { return false }
        let file = try? url.resourceValues(forKeys: [.volumeTypeNameKey, .isRegularFileKey])
        return file?.isRegularFile == true && file?.volumeTypeName?.lowercased() == "apfs"
    }
}

/// What a book's files held when TextMouth last took its text as current:
/// when Edit Text began, or when it last took an edit. A later content.md
/// with other bytes, beside a source still holding these, is an edit the
/// user made.
struct BookTextBaseline: Equatable, Sendable {
    /// The file the text is written from (`BookTextEditSessions.sourceURL(of:)`):
    /// a text book's own file, or a transcribed audiobook's transcript.json;
    /// nil when it could not be fingerprinted (it is only in the cloud, or
    /// gone), which then counts as unchanged, as a source that cannot be
    /// examined does for every text cache (TODO T07).
    var source: FileFingerprint?
    /// content.md.
    var cache: FileFingerprint
}

/// Why an edited content.md was not taken as the book's text.
enum BookTextEditRefusal: Equatable, Sendable {
    /// Its bytes are not UTF-8 text.
    case notText
    /// It no longer holds a chapter with anything in it.
    case noChapters
    /// A chapter of it nests block quotes, lists, or emphasis more than
    /// `limit` levels deep (`MarkupGuard.Limits.deepestNesting`), past what
    /// the reader and the export walk can read without overflowing their
    /// stacks. `chapter` is the number, from 1 among its chapter markers, of
    /// the first chapter that does (nil for a text with no chapter markers),
    /// so that the user can find it: a text that was already too deep before
    /// the edit is refused for the chapter it was too deep in. The book keeps
    /// its earlier text, as for any refused edit.
    case nestedTooDeeply(chapter: Int?, limit: Int)
    /// The book's own file changed too since the edit began, so the book's
    /// text is read from that file again, as any stale text cache is
    /// rebuilt (TODO T07).
    case sourceChanged
    /// A transcribed audiobook's transcript changed too since the edit
    /// began, as when it is transcribed again, so its text is written from
    /// the new transcript again.
    case transcriptChanged
    /// A transcribed audiobook's edited text holds `found` chapters, where
    /// the audiobook has `expected`: its text keeps one chapter for each of
    /// the audio's.
    case chaptersChanged(found: Int, expected: Int)
    /// A transcribed audiobook's edited text changes a chapter's heading,
    /// which comes from the audio and which the transcript cannot keep
    /// another of; the book keeps its earlier text.
    case headingChanged
    /// A transcribed audiobook's edited text adds words to a chapter the
    /// transcript heard no speech in, where the transcript has no sentence
    /// to keep them; the book keeps its earlier text.
    case wordsWithoutSentences
    /// It could not be read, or the book's record could not take it, or a
    /// rebuild found it before any check had, with why: a sentence.
    case failed(String)

    /// Whether the book keeps the text it had while this edit stands, and
    /// nothing rebuilds its content.md over the edit (FR05): true but for a
    /// changed source or transcript, which the book's text is written from
    /// again once the edit is kept beside content.md.
    var keepsEarlierText: Bool {
        self != .sourceChanged && self != .transcriptChanged
    }
}

/// An edit taken as the book's text: committed to its record, with the
/// text readers show.
struct BookTextEdit: Sendable {
    /// What readers show of an edit.
    enum Text: Sendable {
        /// A text book's edited text, parsed and indexed. Share the immutable
        /// payload so the edit, its check and its settlement each copy just
        /// a reference for the text, as they do for a transcript (TL125).
        indirect case document(DocumentContent)
        /// A transcribed audiobook's edited transcript text (FR05), laid
        /// over the audio it plays on.
        case transcript(TranscriptText)
    }

    /// The book as its record now records it, with the edit's analysis.
    let committed: Book
    /// The edited text, as a reader shows it.
    let text: Text
    /// The book's places this edit moved (T06's branch E), narrowed to the
    /// moves its record took (`MovedPlaces.taken(by:)`); nil when it moved
    /// none, and for a transcript edit.
    var movedPlaces: MovedPlaces? = nil
    /// The edited text, the bytes taken, kept aside for the session's next
    /// take (`Session.oldText`); nil for a transcript edit, and when none
    /// could be kept.
    var textAside: PlaceSnapshot? = nil
    /// A transcript whose generated time lines changed on save. The phone
    /// restores these exact bytes if it must undo a later refused save.
    var markedBytes: Data? = nil
    /// A transcript's text cache as it was read, before its time lines were
    /// refreshed; nil for every other text, whose baseline is that itself.
    var edited: FileFingerprint? = nil
}

/// What checking a book's content.md for an edit found, or what a rebuild
/// of its text did to the text the user saved there.
enum BookTextEditCheck: Sendable {
    /// content.md holds what it held: nothing to do.
    case unchanged
    /// content.md, or the package holding it, is only in the cloud (FR02):
    /// it is left alone until it is on this Mac.
    case inCloud
    /// content.md is gone, or the book left the library: there is nothing
    /// to take.
    case missing
    /// content.md changed but was not taken, with why, the digest of what
    /// it held (nil when it could not be read), and the copy of it kept
    /// beside it (`BookTextEditSessions.keepCopy(of:bytes:)`), nil when
    /// none could be made. The book keeps its earlier text and index.
    case refused(BookTextEditRefusal, digest: String?, keptCopy: URL?)
    /// The edit is the book's text now.
    case adopted(BookTextEdit)
    /// A rebuild read the book's text from its own file again, over text
    /// the user had saved in content.md, which was kept first as this copy.
    case replaced(keptCopy: URL)
}

/// What a read of a book's files does about its text being edited, once
/// any edit saved has been checked (`BookTextEditSessions.settlePendingEdit`).
enum BookTextEditSettlement: Sendable {
    /// Read the book as usual: it is not being edited, nothing new was
    /// saved, or its own file changed, which its text is read from again
    /// once the edit is kept beside content.md.
    case readAsUsual
    /// Read the book as its record now records it, with the edit just
    /// taken, whose analysis the read then goes by, and whose moves of the
    /// book's places (`BookTextEdit.movedPlaces`) the read's reader takes
    /// into its own copy of the book first (T06's branch E).
    case readTaken(BookTextEdit)
    /// Read nothing: content.md holds an edit that cannot be taken, which a
    /// read would rebuild over from the book's own file. The read stops
    /// with this error, which says why and where the edit was kept.
    case hold(BookTextEditPending)
}

/// Why the text of a book being edited is neither read nor rebuilt now:
/// its content.md holds an edit TextMouth cannot take, which only the user
/// can settle in their editor (FR05). A reader shows its description in
/// place of the book; a rebuild that meets it leaves the book's text alone.
struct BookTextEditPending: LocalizedError, Sendable {
    /// The book's title.
    let bookTitle: String
    /// Why the edit cannot be taken.
    let refusal: BookTextEditRefusal
    /// The copy of the edited text kept beside content.md, or nil when none
    /// could be made.
    let keptCopy: URL?

    var errorDescription: String? {
        BookTextEditWording.held(refusal, bookTitle: bookTitle, keptCopy: keptCopy)
    }
}

/// Why an automatic re-read of a book's file left its text alone: content.md
/// holds text the user changed with Edit Text and TextMouth took (B12,
/// `Book.editedText`). Only Redo Text Extraction reads the book's file over
/// such text. A reader that meets it falls back to content.md as it is, and
/// a batch counts the book as done.
struct EditedTextKept: LocalizedError, Sendable {
    /// The book's title.
    let bookTitle: String

    var errorDescription: String? {
        BookTextEditWording.keptOnReRead(bookTitle: bookTitle)
    }
}

/// The books a text-cache batch left as they were for one reason, noted from
/// the batch's workers, each book once: over an edit not taken
/// (`BookTextEditPending`), or because their files couldn't be read (B80).
/// Redo Text Extraction tells of them.
final class BookTally: Sendable {
    /// The IDs of the books, guarded by the lock itself.
    private let noted = OSAllocatedUnfairLock<Set<UUID>>(initialState: [])

    /// Notes the book `bookID`, once however often it is recorded.
    func record(_ bookID: UUID) {
        _ = noted.withLock { $0.insert(bookID) }
    }

    /// The IDs of the books noted so far.
    var books: Set<UUID> {
        noted.withLock { $0 }
    }
}

// MARK: - Sessions

/// The books whose text is being edited in another app, each with its
/// baseline, shared by everything that checks for an edit (FR05): the
/// watcher of each content.md, TextMouth becoming the active app, and a
/// reader about to read the book's files (`settlePendingEdit(of:)`).
///
/// Every check runs on one serial queue, as storage work
/// (`StorageBoundary.perform`), so two checks of a book never overlap, a
/// check waits while a data-directory move or a folder edit holds the
/// storage work, and each sees the baseline the one before it left.
///
/// Nothing the user saves in content.md is lost while the book is being
/// edited. An edit a check cannot take is kept beside content.md first
/// (`keepCopy(of:bytes:)`), and while it stands, beside an unchanged source,
/// neither a reader (`settlePendingEdit(of:)`) nor any rebuild of the text
/// (`permitTextRebuild(of:writing:)`) replaces it; a rebuild that does
/// replace text the user saved, taken or not, keeps it the same way first.
/// Text saved in content.md while no session watched it, as while
/// TextMouth was closed, is taken by the launch's cache pass when it can be
/// (`settleEditSavedWhileClosed(of:access:)`), and kept beside content.md
/// before any rebuild otherwise. A session also keeps a copy of the book's
/// text as TextMouth last took or wrote it (`Session.oldText`), apart from
/// the rebuilds' snapshots, from which each edit taken will move the book's
/// places (T06's branch E); it is deleted when the session ends.
final class BookTextEditSessions: Sendable {
    /// The sessions of the app's Edit Text commands.
    static let shared = BookTextEditSessions()

    /// One book being edited.
    struct Session: Sendable {
        /// What the book's files held when its text was last taken, or last
        /// rebuilt from the book's own file.
        var baseline: BookTextBaseline
        /// Hears what each check found, on the checking queue, and what a
        /// rebuild replaced, on the rebuild's thread.
        let report: @Sendable (UUID, BookTextEditCheck) -> Void
        /// The edit the last check could not take; nil once an edit is
        /// taken, content.md holds the text taken again, or the text is
        /// rebuilt.
        var refused: RefusedEdit? = nil
        /// The copy kept of text the user saved, which the rebuild under way
        /// is about to replace (`permitTextRebuild(of:writing:)`), reported
        /// once the rebuild is written (`textRebuilt(_:writing:fingerprint:)`).
        var replacedCopy: URL? = nil
        /// The book's text as TextMouth last took or wrote it, kept aside in
        /// `MachineLocalPaths.editTextSnapshots` with the book's places, from
        /// which the next edit taken moves them. Nil before it is kept
        /// (`keepOldText(of:)`), for an audiobook, and when none could be
        /// kept. The session owns it: `end(_:)` deletes it.
        var oldText: PlaceSnapshot? = nil
    }

    /// An edit a check could not take: the digest of what content.md held,
    /// nil when it could not be read, and why.
    struct RefusedEdit: Equatable, Sendable {
        let digest: String?
        let refusal: BookTextEditRefusal
    }

    /// The sessions, by book ID, guarded by the lock itself.
    private let sessions = OSAllocatedUnfairLock<[UUID: Session]>(initialState: [:])

    /// The queue every check runs on, one at a time.
    let queue = DispatchQueue(label: "com.textmouth.text-edits", qos: .userInitiated)

    /// How a check reads files without downloading (FR02).
    let access: MaintenanceFileAccess
    /// The reading texts this Mac keeps, from which a book whose edit is
    /// taken has its own removed (PERF22).
    let readingTexts: ReadingTextCache
    /// The boundary checks run inside, as storage work.
    let boundary: StorageBoundary

    /// Sessions checked with `access`, dropping reading texts from
    /// `readingTexts`, as storage work of `boundary`: the app's, unless a
    /// test passes its own.
    init(
        access: MaintenanceFileAccess = .live,
        readingTexts: ReadingTextCache = .shared,
        boundary: StorageBoundary = .shared
    ) {
        self.access = access
        self.readingTexts = readingTexts
        self.boundary = boundary
    }

    // MARK: Which Books

    /// Whether `book`'s text can be edited, given whether it is
    /// `isTranscribed`: a text book's text, and any transcribed audiobook's
    /// transcript text, an episode's in its feed included (the user's request
    /// of October 23, 2026). Its content.md is its transcript's text, and its
    /// transcript takes the edit (`TranscriptStore.takeEdit`). Never a feed
    /// article's text, which belongs to its feed (FR11, question 4). An
    /// episode's edit is kept in its transcript, which stays in the
    /// episode's package when its download is deleted (`FeedItemPackage`),
    /// and goes only with Delete Episode, Delete Feed, or Delete Transcript.
    /// The Mac's Edit Text commands and the iPhone's Edit Text… are offered by
    /// this one rule. Every row of a list asks it, so it looks at no file.
    static func canEditText(of book: Book, isTranscribed: Bool) -> Bool {
        // Edit Text writes the text out as a plain file beside the book, so it is
        // off for a book with a password (FR41) until the password is removed.
        // Its text is on no disk until then, so an edit of a book whose file
        // hasn't been looked at yet doesn't begin (`baseline(of:access:)`).
        // Not yet for a temporary book (FR131): an edit is taken by the library's own writer, which takes nothing
        // for a book in a home of its own, so no menu offers it until the edit has a way through that home.
        book.belongsToSharedLibrary && !book.tmbDirectoryName.isEmpty && !book.isProtectedForDisplay
            && (book.format.isAudio ? isTranscribed : !book.isFeedItem)
    }

    /// Whether `book` has text to edit now: a text book always, an
    /// audiobook once its package holds a transcript, looked for off the
    /// main thread without reading it.
    static func hasText(_ book: Book) async -> Bool {
        // An action can outlive its menu, or arrive before the Library
        // checked a newly synced file. Verify the source on the worker.
        guard book.format.isAudio else { return await OffMainWork.run { !book.isPasswordProtected } }
        guard !book.tmbDirectoryName.isEmpty else { return false }
        let transcript = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        return await OffMainWork.run { FileManager.default.fileExists(atPath: transcript.path) }
    }

    // MARK: Beginning and Ending

    /// Starts, or starts again, the session of the book `bookID`. A session
    /// it replaces that holds a copy of the text discards that copy, unless
    /// the new session holds the same one.
    func begin(_ bookID: UUID, _ session: Session) {
        let replaced = sessions.withLock { $0.updateValue(session, forKey: bookID) }
        if let copy = replaced?.oldText, copy != session.oldText {
            copy.discard()
        }
    }

    /// Ends the session of the book `bookID`, if there is one, and deletes
    /// its copy of the text.
    func end(_ bookID: UUID) {
        let ended = sessions.withLock { $0.removeValue(forKey: bookID) }
        ended?.oldText?.discard()
    }

    /// Whether the book `bookID` is being edited.
    func isEditing(_ bookID: UUID) -> Bool {
        sessions.withLock { $0[bookID] != nil }
    }

    /// The books being edited.
    var bookIDs: Set<UUID> {
        sessions.withLock { Set($0.keys) }
    }

    /// The baseline of the book `bookID`, while it is being edited.
    func baseline(of bookID: UUID) -> BookTextBaseline? {
        sessions.withLock { $0[bookID]?.baseline }
    }

    // MARK: The Session's Copy of Its Old Text

    /// Keeps the text of `book`, as its content.md holds it when the
    /// session begins, aside with the book's places as the session's copy
    /// (`Session.oldText`), on the checking queue, as storage work with the
    /// book as the data directory in use holds it. It runs before any check
    /// of the session, which runs on the same serial queue.
    ///
    /// Nothing is kept for an audiobook, a book without a package, a
    /// content.md that is missing or only in the cloud (never downloaded for
    /// this), or a session that has ended or already holds a copy. A copy
    /// that cannot be made is logged once as `PLACES_NOT_KEPT` and the
    /// session goes on without one.
    func keepOldText(of book: Book) {
        queue.async { [self] in
            boundary.perform(.contentAnalysis) { _ in
                let current = boundary.rebasedToCurrent(book)
                guard !current.format.isAudio, !current.tmbDirectoryName.isEmpty,
                      let session = sessions.withLock({ $0[current.id] }), session.oldText == nil
                else { return }
                let cacheURL = MarkdownCacheService.cacheURL(for: current)
                guard FileStamp(of: cacheURL) != nil, !access.isInCloud(cacheURL) else { return }
                do {
                    let copy = try PlaceSnapshot.keep(
                        textAt: cacheURL,
                        record: Self.record(of: current),
                        in: current.home.localFolder(MachineLocalPaths.editTextSnapshots)
                    )
                    // Discards the copy at once when the session ended meanwhile.
                    putOldText(copy, on: current.id)
                } catch {
                    Self.logLine("PLACES_NOT_KEPT", about: current, error.localizedDescription)
                }
            }
        }
    }

    /// The record a copy of `book`'s text is kept with: the book and its
    /// places as they are now.
    private static func record(of book: Book) -> PlaceSnapshot.Record {
        PlaceSnapshot.Record(
            bookID: book.id, title: book.title, author: book.author, tableReading: book.tableReading,
            places: book.relocatablePlaces, takenAt: Date()
        )
    }

    /// Keeps `bytes`, text TextMouth just took or wrote as `book`'s
    /// content.md, aside in `MachineLocalPaths.editTextSnapshots` with the
    /// book's places. A copy that cannot be made is logged once as
    /// `PLACES_NOT_KEPT` and gives nil. Not private: taking an edit another
    /// device made keeps the text it replaces the same way (`EditedTextTravel`).
    static func keepOldText(_ bytes: Data, of book: Book) -> PlaceSnapshot? {
        do {
            return try PlaceSnapshot.keep(text: bytes, record: record(of: book), in: book.home.localFolder(MachineLocalPaths.editTextSnapshots))
        } catch {
            logLine("PLACES_NOT_KEPT", about: book, error.localizedDescription)
            return nil
        }
    }

    /// Puts `copy` on the session of the book `bookID` in place of the copy
    /// it holds, and deletes whichever is then no longer used: the replaced
    /// copy, or `copy` itself when the session has ended. A nil `copy`
    /// leaves the session with none, since the one it held is the text
    /// before the edit and no longer the text TextMouth last took.
    private func putOldText(_ copy: PlaceSnapshot?, on bookID: UUID) {
        let unused = sessions.withLock { all -> PlaceSnapshot? in
            guard all[bookID] != nil else { return copy }
            let previous = all[bookID]?.oldText
            all[bookID]?.oldText = copy
            return previous == copy ? nil : previous
        }
        // Deleted outside the lock: it touches the disk.
        unused?.discard()
    }

    // MARK: Checking

    /// Checks `book`, as the library holds it now, for an edit soon, on
    /// the checking queue.
    func scheduleCheck(of book: Book) {
        queue.async { [self] in
            check(book)
        }
    }

    /// Checks `book` for an edit now, waiting for the check, before a
    /// reader reads the book's files, and says what the read does
    /// (`BookTextEditSettlement`). It reads an edit just taken, rather than
    /// finding content.md changed under a record that does not describe it,
    /// which would have it rebuilt from the source (TODO T07). It stops
    /// while content.md holds an edit that cannot be taken, which the check
    /// kept beside content.md, rather than rebuild over it. Otherwise it
    /// reads as usual, as it does at once for a book not being edited. A
    /// check never waits for the main thread, so this may be called from
    /// it, as a test does.
    @discardableResult
    func settlePendingEdit(of book: Book) -> BookTextEditSettlement {
        guard isEditing(book.id) else { return .readAsUsual }
        let found = queue.sync {
            check(book)
        }
        switch found {
        case .adopted(let edit)?:
            return .readTaken(edit)
        case .refused(let refusal, _, let keptCopy)? where refusal.keepsEarlierText:
            return .hold(BookTextEditPending(bookTitle: book.title, refusal: refusal, keptCopy: keptCopy))
        default:
            return .readAsUsual
        }
    }

    /// Checks `book` for an edit, as storage work, so it waits while a
    /// data-directory move or a folder edit holds the storage work; its
    /// paths are then taken under the data directory in use. A folder edit
    /// that moved the book meanwhile leaves its files elsewhere, which this
    /// check finds missing; the next one, with the book as the library
    /// holds it then, finds them. Reports what was found to the session,
    /// keeps a new baseline when an edit was taken or the files were only
    /// rewritten, and remembers an edit it could not take, for a rebuild
    /// that meets it to say why (`permitTextRebuild(of:writing:)`). Runs on
    /// the queue.
    /// - Returns: What was found; nil for a book not being edited.
    @discardableResult
    private func check(_ book: Book) -> BookTextEditCheck? {
        let bookID = book.id
        guard let session = sessions.withLock({ $0[bookID] }) else { return nil }
        let found: BookTextEditCheck = boundary.perform(.contentAnalysis) { _ in
            // The baseline is read again: a check that waited for a hold
            // follows the one before it, and so does the copy of the text it
            // replaces (the one the last take kept aside).
            let (baseline, oldText) = sessions.withLock { all in
                (all[bookID]?.baseline ?? session.baseline, all[bookID]?.oldText)
            }
            let checked = Self.check(
                boundary.rebasedToCurrent(book),
                against: baseline,
                access: access,
                readingTexts: readingTexts,
                keepingTextAside: true,
                placesFrom: oldText
            )
            sessions.withLock { all in
                guard all[bookID] != nil else { return }
                if let baseline = checked.baseline {
                    all[bookID]?.baseline = baseline
                }
                switch checked.found {
                case .refused(let refusal, let digest, _):
                    all[bookID]?.refused = RefusedEdit(digest: digest, refusal: refusal)
                case .adopted, .unchanged:
                    all[bookID]?.refused = nil
                case .inCloud, .missing, .replaced:
                    break
                }
            }
            // The edit taken is the text the next take starts from.
            if case .adopted(let edit) = checked.found {
                putOldText(edit.textAside, on: bookID)
            }
            return checked.found
        }
        session.report(bookID, found)
        return found
    }

    // MARK: Rebuilds

    /// Lets a rebuild replace `book`'s content.md with `newBytes`, its text
    /// read again from the book's own file (`MarkdownCacheService`), once
    /// what the user saved there is safe.
    ///
    /// A book not being edited is rebuilt at once, once any text saved in
    /// its content.md while no session watched it, as while TextMouth was
    /// closed, is kept beside it (`keepTextSavedWithoutSession(of:replacedBy:)`).
    /// A book being edited whose content.md is gone or holds those very
    /// bytes is rebuilt at once too. Otherwise content.md holds text the
    /// user saved, taken or not, which is kept beside it first
    /// (`keepCopy(of:bytes:)`). The rebuild may then go on when that text was
    /// taken, or when the book's own file changed since, which the book's
    /// text is read from again; the session hears of the copy once the
    /// rebuild is written (`textRebuilt(_:writing:fingerprint:)`). It is
    /// refused while content.md holds an edit not taken beside an unchanged
    /// source, which only the user can settle in their editor, while
    /// content.md is only in the cloud, and when no copy could be kept.
    ///
    /// Runs on the rebuild's thread, inside its storage work, and never
    /// waits for the checking queue, whose check may itself be waiting for
    /// that storage work.
    /// - Throws: `BookTextEditPending`, saying why and where the edited
    ///   text was kept.
    /// - Returns: Whether to drop a traveling edit once the rebuild commits.
    func permitTextRebuild(of book: Book, writing newBytes: Data) throws -> Bool {
        guard let session = sessions.withLock({ $0[book.id] }) else {
            return try keepTextSavedWithoutSession(of: book, replacedBy: newBytes)
        }
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        guard FileStamp(of: cacheURL) != nil else { return false }
        guard !access.isInCloud(cacheURL) else {
            throw holding(book, .failed(BookTextEditWording.onlyInCloud), keptCopy: nil)
        }
        let bytes = try? access.read(cacheURL) { try Data(contentsOf: cacheURL) }
        guard bytes != newBytes else { return false }

        let kept = Self.keepCopy(of: cacheURL, bytes: bytes)
        let digest = bytes.map { access.hasher.digestOfData($0) }
        let wasTaken = digest != nil && digest == session.baseline.cache.digest
        let mayReplace = wasTaken || Self.hasChanged(session.baseline.source, at: Self.sourceURL(of: book), access: access)
        if let kept, mayReplace {
            sessions.withLock { $0[book.id]?.replacedCopy = kept }
            Self.logLine("TEXT_EDIT_KEPT", about: book, "content.md kept as \(kept.lastPathComponent) before its text was read again from the book's own file")
            return digest != nil && digest == Self.recordedEditDigest(of: book, access: access)
        }
        let refusal: BookTextEditRefusal
        if kept == nil {
            refusal = .failed(BookTextEditWording.noCopyKept)
        } else if let earlier = session.refused, earlier.digest == digest {
            refusal = earlier.refusal
        } else {
            refusal = .failed(BookTextEditWording.notReadYet)
        }
        throw holding(book, refusal, keptCopy: kept)
    }

    /// Takes the content.md a rebuild just wrote as `bytes`, read again from
    /// `book`'s own file, as the text of the book's session from now on, so
    /// the user's next save is checked against it and an edit refused before
    /// is forgotten. A copy kept of text the user had saved there
    /// (`permitTextRebuild(of:writing:)`) is reported, for VoiceOver to say
    /// where it is. `fingerprint` is what the rebuild recorded, when it could.
    /// A batch that could not save its record tells the session the same way
    /// of the text it put back (`MarkdownCacheService.BatchWrite`).
    func textRebuilt(_ book: Book, writing bytes: Data, fingerprint: TextCacheFingerprint?) {
        guard isEditing(book.id) else { return }
        // The rebuilt text is the one the next edit taken replaces. An
        // audiobook's session keeps no copy.
        if !book.format.isAudio {
            putOldText(Self.keepOldText(bytes, of: book), on: book.id)
        }
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let hasher = access.hasher
        guard let cache = fingerprint?.cache
            ?? FileStamp(of: cacheURL).map({ FileFingerprint(stamp: $0, digest: hasher.digestOfData(bytes)) }) else { return }
        let sourceURL = Self.sourceURL(of: book)
        let source = fingerprint?.source
            ?? (access.isInCloud(sourceURL) ? nil : FileFingerprint(of: sourceURL, hasher: hasher))
        // The session as it was, with the copy to report, once it is reset.
        let before = sessions.withLock { all -> Session? in
            guard let session = all[book.id] else { return nil }
            all[book.id]?.baseline = BookTextBaseline(source: source, cache: cache)
            all[book.id]?.refused = nil
            all[book.id]?.replacedCopy = nil
            return session
        }
        if let before, let kept = before.replacedCopy {
            before.report(book.id, .replaced(keptCopy: kept))
        }
    }

    // MARK: Edits Saved While TextMouth Was Closed

    /// Takes an edit of `book`'s text saved in its content.md while no
    /// session watched the book, as while TextMouth was closed (FR05). It is
    /// checked as a session's save is (`check(_:against:access:readingTexts:)`),
    /// against what the book's record says content.md and the book's own
    /// file held when TextMouth last wrote or took its text
    /// (`recordedTextCacheFingerprint(of:access:)`): content.md with other
    /// bytes beside an unchanged source is an edit, taken as the book's text
    /// when it parses, indexed and committed to the book's record; one that
    /// does not parse, or beside a changed source, is kept beside content.md
    /// first, as an edit refused during a session is, for the rebuild that
    /// follows. The launch's cache pass asks this before it rebuilds a text
    /// cache its record no longer describes, at launch and whenever a
    /// library opens.
    ///
    /// The book's places move with the edit taken, as a session's take
    /// moves them (T06's branch E), from the newest copy of the text a quit
    /// left for the book in `MachineLocalPaths.editTextSnapshots`
    /// (`PlaceSnapshot.leftovers(in:)`, which lists no copy a session of this
    /// run uses). The copy is used only when it is the text the places were
    /// saved in, which the record's fingerprint says (see
    /// `check(_:against:access:readingTexts:keepingTextAside:placesFrom:)`);
    /// with none, the places stay and a reader's next load finds them by
    /// their saved words. Once the check found anything but a file in the
    /// cloud, the session the copies served is over, and every copy of the
    /// book is deleted.
    ///
    /// Checked as storage work, with `access` reaching the files (FR02).
    /// - Returns: What the check found; nil for an audiobook, a book without
    ///   a package, a book being edited now, whose session checks it, and a
    ///   text whose record keeps no fingerprints to compare with.
    func settleEditSavedWhileClosed(of book: Book, access: MaintenanceFileAccess) -> BookTextEditCheck? {
        guard !book.format.isAudio, !book.tmbDirectoryName.isEmpty, !isEditing(book.id), !book.isPasswordProtected else { return nil }
        return boundary.perform(.contentAnalysis) { _ in
            let current = boundary.rebasedToCurrent(book)
            guard let recorded = Self.recordedTextCacheFingerprint(of: current, access: access) else { return nil }
            let baseline = BookTextBaseline(source: recorded.source, cache: recorded.cache)
            // Oldest first, so the last is the newest copy of the book.
            let copies = PlaceSnapshot.leftovers(in: current.home.localFolder(MachineLocalPaths.editTextSnapshots))
                .filter { $0.record.bookID == current.id }
            let found = Self.check(
                current,
                against: baseline,
                access: access,
                readingTexts: readingTexts,
                placesFrom: copies.last
            ).found
            if case .inCloud = found {
                // Not looked at yet: the copies serve the check that will be.
            } else {
                copies.forEach { $0.discard() }
            }
            return found
        }
    }

    /// The content index of `parsed`, content.md as an edit left it, for
    /// `book`: indexed for the book's format and fingerprinted with `cache`,
    /// what content.md holds, and `source`, what the book's own file held
    /// (nil when it could not be fingerprinted). One place builds the index
    /// of text taken as the book's own, whether an edit just saved
    /// (`check(_:against:access:readingTexts:keepingTextAside:placesFrom:)`)
    /// or one kept through a version bump (`settleKeptText(of:pageReaderVersion:recordingEdit:access:)`).
    private static func takenIndex(
        of parsed: DocumentContent,
        for book: Book,
        source: FileFingerprint?,
        cache: FileFingerprint
    ) -> BookContentIndex {
        var index = parsed.contentIndex.replacingFormat(book.format)
        index.textCacheFingerprint = source.map { TextCacheFingerprint(source: $0, cache: cache) }
        return index
    }

    /// Settles, once, a book whose content.md is kept as it is: the text of
    /// an edit taken (`holdsTakenEdit(_:access:)`, B12), or text changed by
    /// hand that a read for pages found different from its file's (PG09),
    /// when its record is outdated: a cache-format bump, a page reader
    /// newer than the book's, or a changed or re-dated source or content.md.
    /// The text is not read from the book's own file again (only Redo Text
    /// Extraction does that). It is parsed and indexed as the edit was,
    /// fingerprinted with the files as they are now, and committed with the
    /// current cache format, keeping the record of an edit, so the launch's
    /// batch does not visit the book again. So is the text of a book whose
    /// file is refused, or gone (B79). `pageReaderVersion` is the page
    /// reader to record (`LibraryPersistenceService.saveContentAnalysis`):
    /// the current one when the book was outdated by it, so the check runs
    /// once, and nil to leave the record's own. With `recordingEdit`, the
    /// text is recorded as an edit taken now (`Book.editedText`), as text
    /// the read for pages found changed by hand is (PG16), so that no later
    /// automatic re-read replaces it either. Nothing is written to
    /// content.md, and nothing is logged: the caller says why the text was
    /// kept.
    ///
    /// Checked as storage work, with `access` reaching the files (FR02).
    /// - Returns: The book as its record now holds it; nil when nothing was
    ///   committed: content.md could not be read or parsed, or the record
    ///   could not take the analysis now (it is only in the cloud, or the
    ///   book moved). The book then keeps what it had, and a later launch
    ///   tries again.
    func settleKeptText(
        of book: Book,
        pageReaderVersion: String??,
        recordingEdit: Bool = false,
        refusedSource: FileFingerprint? = nil,
        access: MaintenanceFileAccess
    ) -> Book? {
        boundary.perform(.contentAnalysis) { _ in
            let current = boundary.rebasedToCurrent(book)
            let cacheURL = MarkdownCacheService.cacheURL(for: current)
            // content.md is stamped before it is read, so a save while it is
            // read differs from this stamp next time.
            guard let cacheStamp = FileStamp(of: cacheURL),
                  let bytes = try? access.read(cacheURL, { try Data(contentsOf: cacheURL) }),
                  let text = try? MarkdownCacheService.cacheText(from: bytes, at: cacheURL, tables: current.tableReading)
            else { return nil }
            let parsed = MarkdownCacheService.parseMultiChapterMarkdown(
                text, bookTitle: current.title, bookAuthor: current.author
            )
            let sourceURL = Self.sourceURL(of: current)
            // Keep the fingerprint verified at refusal, including the sentinel for a missing file.
            // Never hash a replacement and associate it with the failed read of its predecessor.
            let source = refusedSource ?? (access.isInCloud(sourceURL) ? nil : FileFingerprint(of: sourceURL, hasher: access.hasher))
            let cache = FileFingerprint(stamp: cacheStamp, digest: access.hasher.digestOfData(bytes))
            let index = Self.takenIndex(of: parsed, for: current, source: source, cache: cache)
            // The record of the edit this text is travels with the analysis:
            // a new one, of these very bytes, when the text is recorded as
            // edited now; otherwise the newer of the row's and the package
            // record's (`recordedEdit(of:access:)`), in case the record
            // lacks it, so a lagging row never writes an older edit over a
            // newer one, and only while it is these bytes. content.md is
            // unchanged, so the reading text kept for it stays good.
            let edit = recordingEdit
                ? Self.record(ofEditWith: cache.digest, in: current, from: nil, access: access)
                : Self.recordedEdit(of: current, access: access).flatMap { $0.cacheDigest == cache.digest ? $0 : nil }
            // A print comparison can take seconds. Do not stamp an editor's
            // intervening save as our own, or pair old text with a new PDF.
            // Leave either change for the next launch's ordinary checks.
            if edit == nil, refusedSource == nil, PageReaderVersions.checksPrintedPDF(current),
               let recorded = Self.recordedTextCacheFingerprint(of: current, access: access),
               cache.digest != recorded.cache.digest || source?.digest != recorded.source.digest {
                return nil
            }
            return try? LibraryPersistenceService.saveContentAnalysis(
                for: current,
                index: index,
                cacheFormatVersion: MarkdownCacheService.currentCacheVersion,
                editedText: edit,
                pageReaderVersion: pageReaderVersion
            )
        }
    }

    /// The fingerprints of `book`'s text cache as its record (bookInfo.json)
    /// keeps them, read with dataless files left in the cloud: what
    /// content.md and the book's own file held when TextMouth last wrote or
    /// took its text. The record is read first, since it can be newer than
    /// the library's row; the book's own fingerprints stand in when it
    /// cannot be read. Nil when the one read keeps none, as for a cache
    /// written before fingerprints.
    static func recordedTextCacheFingerprint(of book: Book, access: MaintenanceFileAccess) -> TextCacheFingerprint? {
        let package = book.tmbDirectory
        let record = try? access.read(TextMouthPaths.bookInfoPath(in: package)) {
            try StoredBookRecord.read(from: package)
        }
        guard let record else { return book.textCacheFingerprint }
        return record.info.state.textCacheFingerprint
    }

    /// Whether `book`'s own file and content.md are, on the disk now, what
    /// that record says TextMouth last read and wrote or took
    /// (`TextCacheFingerprint.verify`). Files only in the cloud are left
    /// there and taken for unchanged. Nil when the record keeps no fingerprints.
    /// - Throws: why content.md could not be read, when its date has moved.
    static func textCacheVerification(of book: Book, access: MaintenanceFileAccess) throws -> TextCacheVerification? {
        guard let recorded = recordedTextCacheFingerprint(of: book, access: access) else { return nil }
        let source = book.bookFileURL, cache = MarkdownCacheService.cacheURL(for: book), hasher = access.hasher
        return try recorded.verify(
            sourceURL: source,
            sourceStamp: FileStamp(of: source),
            cacheStamp: FileStamp(of: cache),
            cacheDigest: { try hasher.digestOfFile(cache) },
            hasher: hasher,
            sourceIsDataless: access.isDataless(source),
            cacheIsDataless: access.isDataless(cache)
        )
    }

    // MARK: The Record of an Edit Taken (B12)

    /// The record of the last edit taken (B12) that `book` holds: the newer,
    /// by when each was taken, of its row's and its package record's, since
    /// either can lag the other (a row not saved when TextMouth stopped, a
    /// row made without a record, a record written from an older row); the
    /// one that holds an edit when the other holds none; nil when neither
    /// does. Read with dataless files left in the cloud.
    static func recordedEdit(of book: Book, access: MaintenanceFileAccess) -> EditedText? {
        let row = book.editedText
        guard !book.tmbDirectoryName.isEmpty else { return row }
        let package = book.tmbDirectory
        let stored = try? access.read(TextMouthPaths.bookInfoPath(in: package)) {
            try StoredBookRecord.read(from: package)
        }
        let record = stored?.info.state.editedText
        guard let row, let record else { return row ?? record }
        return record.takenAt > row.takenAt ? record : row
    }

    /// The digest of the content.md bytes the last edit taken left
    /// (`recordedEdit(of:access:)`); nil when no edit is recorded.
    static func recordedEditDigest(of book: Book, access: MaintenanceFileAccess) -> String? {
        recordedEdit(of: book, access: access)?.cacheDigest
    }

    /// The record of the edit that has just left `book`'s content.md with
    /// `digest`. One from another device (`traveling`, FU26) keeps the time
    /// it was made there, so a newer edit is told from it, and the names of
    /// the edits it was written over; one made here names the edit that it
    /// replaces (`EditedText.namedByTheNext`), and is later than the one that
    /// traveled here before it (`EditedTextTravel.time(in:now:)`).
    static func record(
        ofEditWith digest: String, in book: Book, from traveling: EditedTextEnvelope?, access: MaintenanceFileAccess
    ) -> EditedText {
        guard let traveling else {
            return EditedText(
                cacheDigest: digest, takenAt: EditedTextTravel.time(in: book.tmbDirectory),
                writtenOver: recordedEdit(of: book, access: access)?.namedByTheNext
            )
        }
        return EditedText(
            cacheDigest: digest, takenAt: traveling.takenAt, isFromAnotherDevice: true, writtenOver: traveling.writtenOver
        )
    }

    /// Whether `book`'s content.md holds exactly the text of an edit taken
    /// (B12): the book records an edit (`recordedEditDigest(of:access:)`),
    /// and content.md has that edit's digest now. This is the one question
    /// every automatic re-read asks before it replaces the text
    /// (`MarkdownCacheService.writeCache`, the launch batch's
    /// `committedTextCache`). A content.md only in the cloud, missing, or
    /// unreadable counts as not matching, and nothing is downloaded; a book
    /// recording no edit reads nothing of content.md.
    static func holdsTakenEdit(_ book: Book, access: MaintenanceFileAccess) -> Bool {
        guard !book.format.isAudio, let recorded = recordedEditDigest(of: book, access: access) else { return false }
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        guard FileStamp(of: cacheURL) != nil, !access.isInCloud(cacheURL),
              let bytes = try? access.read(cacheURL, { try Data(contentsOf: cacheURL) })
        else { return false }
        return access.hasher.digestOfData(bytes) == recorded
    }

    /// Records, in the debug log, that an automatic re-read of `book`
    /// kept the text the user changed with Edit Text (B12): one
    /// `TEXT_EDIT_KEPT` line naming the title only, never text.
    static func logEditedTextKept(of book: Book) {
        logLine(
            "TEXT_EDIT_KEPT",
            about: book,
            "an automatic re-read kept the text changed with Edit Text; Redo Text Extraction reads the book's file again"
        )
    }

    /// Keeps the text `book`'s content.md holds beside it before a rebuild
    /// replaces it with `newBytes`, when no session watches the book and
    /// content.md holds other bytes than its record says TextMouth last
    /// wrote or took there (`recordedTextCacheFingerprint(of:access:)`): an
    /// edit saved while TextMouth was closed, or in any app while no Edit
    /// Text session watched (FR05), which the rebuild would otherwise lose.
    /// It is kept as an edit refused during a session is
    /// (`keepCopy(of:bytes:)`), whether or not the book's own file changed
    /// too, logged as `TEXT_EDIT_KEPT`, and the rebuild goes on, as it
    /// always did for a book not being edited.
    ///
    /// An edit already taken (`Book.editedText`) is kept too, though its
    /// record describes it: only Redo Text Extraction reads over one
    /// (B12), and it must not lose the user's text without a copy. So is
    /// the text a book had while its own file was gone or refused (B79), which nothing
    /// compared with that file, and which may have been changed by hand
    /// before such edits were recorded.
    ///
    /// Nothing is kept for a content.md that is gone, only in the cloud,
    /// holding the bytes about to be written or (those two apart) those its
    /// record describes, or whose record keeps neither fingerprints nor an
    /// edit: one made while the book's own file was away has no fingerprints
    /// (B180). One in the cloud can't be copied, so a book whose record has
    /// an edit there is left as it is, as one whose own file is in the cloud
    /// is. One that can't be read is kept by a link to the file.
    /// content.md is read and digested even when stamped as its record says,
    /// since an edit can keep both its size and its date.
    /// - Throws: `BookTextEditPending` when no copy could be kept, and the
    ///   refusal of a download (`MaintenanceFileAccess.refusal(of:)`) for an
    ///   edit in the cloud, so the text is left as it is rather than lost.
    /// - Returns: Whether the replacement will drop a traveling edit.
    private func keepTextSavedWithoutSession(of book: Book, replacedBy newBytes: Data) throws -> Bool {
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        guard FileStamp(of: cacheURL) != nil else { return false }
        let recorded = Self.recordedTextCacheFingerprint(of: book, access: access)
        let edit = Self.recordedEdit(of: book, access: access)
        guard recorded != nil || edit != nil else { return false }
        // Nil for a file that is here and can't be read.
        let bytes: Data?
        do {
            guard !access.isInCloud(cacheURL) else { throw MaintenanceFileAccess.refusal(of: cacheURL) }
            bytes = try access.read(cacheURL) { try Data(contentsOf: cacheURL) }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            guard edit == nil else { throw error }
            return false
        } catch {
            bytes = nil
        }
        guard bytes != newBytes else { return false }
        let digest = bytes.map(access.hasher.digestOfData)
        let isTakenEdit = digest != nil && digest == edit?.cacheDigest
        // Whether the record says that these are the bytes TextMouth last wrote or took.
        let isAsRecorded = digest != nil && digest == recorded?.cache.digest
        // When due for pages, the page comparison has already kept a copy if needed.
        // A repaired file at the same reader version bypasses that comparison.
        let refused = PageReaderVersions.notesFailure(book.pageReaderVersion) && !PageReaderVersions.isDueForPages(book)
        guard !isAsRecorded || isTakenEdit || recorded?.source == .ofNoFile || refused else { return false }
        guard let kept = Self.keepCopy(of: cacheURL, bytes: bytes) else {
            throw holding(book, .failed(BookTextEditWording.noCopyKept), keptCopy: nil)
        }
        // An edit already taken is what Redo Text Extraction replaces here;
        // anything else is text saved while no session watched, or the text
        // of a file that was gone.
        let what: String
        if isTakenEdit {
            what = "the text taken from Edit Text" // l10n: no (debug-log reason)
        } else if bytes == nil {
            what = "text that could not be read" // l10n: no (debug-log reason)
        } else {
            what = isAsRecorded ? "the text it had while its file could not be read" : "text saved while no edit was open" // l10n: no (debug-log reason)
        }
        Self.logLine(
            "TEXT_EDIT_KEPT",
            about: book,
            "content.md held \(what); kept as \(kept.lastPathComponent) "
                + "before its text was read again from the book's own file"
        )
        return isTakenEdit
    }

    /// The error that keeps `book`'s text from being rebuilt or read, for
    /// `refusal`, with the copy kept of the edit, logged once as
    /// `TEXT_EDIT_HELD`.
    private func holding(_ book: Book, _ refusal: BookTextEditRefusal, keptCopy: URL?) -> BookTextEditPending {
        Self.logLine("TEXT_EDIT_HELD", about: book, "its text was not read again from the book's own file over an edit not taken\(Self.keptNote(keptCopy))")
        return BookTextEditPending(bookTitle: book.title, refusal: refusal, keptCopy: keptCopy)
    }

    /// Keeps a copy of the content.md at `url` beside it, holding `bytes`,
    /// or linked to the file when they could not be read, named like
    /// "content.md.edited-20261004T123012Z" (`TextMouthPaths.keptTextCopyMarker`).
    /// A copy kept earlier of the same bytes is used again, and nothing is
    /// downloaded (`SavedFile.preserveUnusable`).
    /// - Returns: The copy, or nil when none could be made.
    static func keepCopy(of url: URL, bytes: Data?) -> URL? {
        SavedFile.preserveUnusable(url, bytes: bytes, marker: TextMouthPaths.keptTextCopyMarker)
    }

    /// Logs, as `TEXT_EDIT_KEPT`, that adding `book` back to the library
    /// (Remove from Library Only, then its package opened) kept the text its
    /// package's content.md held as `copy`, before reading the book's own
    /// file wrote other text there: the marker of a book removed before
    /// markers carried an edit records no fingerprint, so nothing else says
    /// whether content.md held an edit. Names the title only, never text.
    static func logAddBackKeptText(of book: Book, copy: URL) {
        logLine(
            "TEXT_EDIT_KEPT",
            about: book,
            "adding the book back replaced the text content.md held; kept as \(copy.lastPathComponent)"
        )
    }

    /// The end of a log line saying where an edit was kept: "; kept as
    /// content.md.edited-…", or that no copy could be made.
    private static func keptNote(_ keptCopy: URL?) -> String {
        keptCopy.map { "; kept as \($0.lastPathComponent)" } ?? "; no copy of it could be kept"
    }

    // MARK: The Check

    /// The file `book`'s text is written from, which an edit is taken
    /// beside only while it holds what it held: a text book's own file, or,
    /// for a transcribed audiobook, its transcript.json (FR05).
    static func sourceURL(of book: Book) -> URL {
        book.format.isAudio ? TextMouthPaths.transcriptPath(in: book.tmbDirectory) : book.bookFileURL
    }

    /// What `book`'s files hold now, as the baseline an edit is checked
    /// against: content.md's fingerprint and its source's
    /// (`sourceURL(of:)`), read with dataless files left in the cloud
    /// (FR02). A source only in the cloud, or gone, is left unfingerprinted.
    /// - Returns: The baseline, or why editing cannot begin: content.md, or
    ///   its package, is in the cloud, or content.md is missing or cannot
    ///   be read.
    static func baseline(of book: Book, access: MaintenanceFileAccess) -> Result<BookTextBaseline, BookTextEditStartFailure> {
        guard !book.isPasswordProtected else { return .failure(.missing) }
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let sourceURL = sourceURL(of: book)
        if access.isInCloud(book.tmbDirectory) || access.isInCloud(cacheURL) {
            return .failure(.inCloud)
        }
        guard access.presence(of: cacheURL) == .present else { return .failure(.missing) }
        let hasher = access.hasher
        guard let cache = FileFingerprint(of: cacheURL, hasher: hasher) else {
            return .failure(.unreadable)
        }
        let source = access.isInCloud(sourceURL) ? nil : FileFingerprint(of: sourceURL, hasher: hasher)
        return .success(BookTextBaseline(source: source, cache: cache))
    }

    /// Checks `book`'s content.md against `baseline` and takes an edit as
    /// the book's text when content.md changed while its source did not.
    ///
    /// - content.md, or its package, only in the cloud is left alone, and so
    ///   is a content.md whose precise stamp rules out an edit, or that
    ///   holds the same bytes (which gives a new baseline).
    /// - An edit is refused beside a changed source, when content.md is not
    ///   UTF-8 or no longer holds a chapter with anything in it, and when it
    ///   cannot be read or committed; the book keeps its earlier index. A
    ///   refused edit is first kept beside content.md (`keepCopy(of:bytes:)`),
    ///   so nothing the user saved is lost when the text is rebuilt.
    /// - Otherwise content.md is indexed afresh (headings, lengths, and
    ///   counts), its fingerprints become those of the edited bytes and
    ///   the source, so the text is not rebuilt from the source, and the
    ///   index is committed to the book's record at once, its cache format
    ///   current (`LibraryPersistenceService.saveContentAnalysis`). The
    ///   reading text this Mac kept for the book is removed.
    /// - A transcribed audiobook's edit is taken into its transcript
    ///   instead (`TranscriptStore.takeEdit`): transcript.json takes the
    ///   edit, so the text written from it is the edit from then on, and the
    ///   book's audio index takes the text's layer. An edit that changes the
    ///   number of chapters, or of an audiobook whose audio changed since it
    ///   was transcribed, is refused as any other is.
    ///
    /// - A text book's edit taken is also kept aside when `keepingTextAside`
    ///   (`BookTextEdit.textAside`): the bytes taken, never content.md read
    ///   again, which may hold a newer save. A transcript edit keeps nothing.
    /// - A text book's edit taken moves the book's places (T06's branch E)
    ///   with the words they were saved by, from `oldText`, a copy of the
    ///   text the edit replaces (`movedPlaces(of:from:to:against:access:)`),
    ///   and commits them with the analysis, each only where the record still
    ///   holds the place as it was. The copy is used only when its bytes have
    ///   the digest of `baseline`'s cache, the text TextMouth last took or
    ///   wrote, which the places were saved in; any other copy moves nothing,
    ///   as does a nil one. A transcript edit moves nothing. The moves are
    ///   silent, and `BookTextEdit.movedPlaces` holds those the record took.
    /// - A text that a sync brought from another device (`traveling`, FU26)
    ///   is recorded as the edit it was there.
    /// - `afterStep` lets the editor's memory test measure which part of a
    ///   save holds the peak. It receives only the step's name.
    ///
    /// - Returns: What was found, and the baseline from now on when it
    ///   changed.
    static func check(
        _ book: Book,
        against baseline: BookTextBaseline,
        access: MaintenanceFileAccess,
        readingTexts: ReadingTextCache,
        keepingTextAside: Bool = false,
        placesFrom oldText: PlaceSnapshot? = nil,
        from traveling: EditedTextEnvelope? = nil,
        afterStep: (StaticString) -> Void = { _ in }
    ) -> (found: BookTextEditCheck, baseline: BookTextBaseline?) {
        guard !book.tmbDirectoryName.isEmpty else { return (.missing, nil) }
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let sourceURL = sourceURL(of: book)
        if access.isInCloud(book.tmbDirectory) || access.isInCloud(cacheURL) {
            return (.inCloud, nil)
        }
        // content.md is stamped before it is read, so a save while it is
        // read differs from this stamp next time.
        guard let cacheStamp = FileStamp(of: cacheURL) else { return (.missing, nil) }
        // The upgrade for notes or printed PDFs can have observed other
        // bytes with this very stamp. Check them before dismissing a save.
        let upgrading = PageReaderVersions.markdownNoteChange(of: book) != nil || PageReaderVersions.checksPrintedPDF(book)
        if !upgrading, baseline.cache.rulesOutEdit(with: cacheStamp, at: cacheURL) {
            return (.unchanged, nil)
        }
        let bytes: Data
        do {
            bytes = try access.read(cacheURL) { try Data(contentsOf: cacheURL) }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            return (.inCloud, nil)
        } catch {
            // Bytes that cannot be read are kept by a link to the file.
            let kept = keepCopy(of: cacheURL, bytes: nil)
            logLine("TEXT_EDIT_FAILED", about: book, "content.md could not be read: \(error.localizedDescription)\(keptNote(kept))")
            return (.refused(.failed(error.localizedDescription), digest: nil, keptCopy: kept), nil)
        }
        let digest = access.hasher.digestOfData(bytes)
        let cache = FileFingerprint(stamp: cacheStamp, digest: digest)
        guard digest != baseline.cache.digest else {
            // Rewritten with the same bytes: nothing was edited.
            return (.unchanged, BookTextBaseline(source: baseline.source, cache: cache))
        }
        /// Refuses the edit for `refusal`, keeping it beside content.md
        /// first, with one line tagged `tag` saying `why`.
        func refuse(_ refusal: BookTextEditRefusal, tag: String, _ why: String) -> (found: BookTextEditCheck, baseline: BookTextBaseline?) {
            let kept = keepCopy(of: cacheURL, bytes: bytes)
            logLine(tag, about: book, "\(why)\(keptNote(kept))")
            return (.refused(refusal, digest: digest, keptCopy: kept), nil)
        }
        let source: FileFingerprint?
        switch checkSource(baseline.source, at: sourceURL, access: access) {
        case .changed where book.format.isAudio:
            return refuse(
                .transcriptChanged,
                tag: "TEXT_EDIT_SOURCE_CHANGED",
                "the book's transcript changed too; its text will be written from that transcript again" // l10n: no (debug-log reason)
            )
        case .changed:
            return refuse(
                .sourceChanged,
                tag: "TEXT_EDIT_SOURCE_CHANGED",
                "the book's own file changed too; its text will be read from that file again" // l10n: no (debug-log reason)
            )
        case .unchanged(let fingerprint):
            source = fingerprint
        }

        afterStep("bytes")
        // Only a transcript also needs the decoded Markdown after parsing.
        // Let it go before indexing the two texts for the diff (FU131).
        // Keep the exact submitted bytes for a refusal or the next edit.
        let parsed: DocumentContent
        do {
            // Honor the recorded table reading even without the marker (B92).
            guard let text = try? MarkdownCacheService.cacheText(from: bytes, at: cacheURL, tables: book.tableReading) else {
                return refuse(.notText, tag: "TEXT_EDIT_REFUSED", "content.md is not UTF-8 text") // l10n: no (debug-log reason)
            }
            afterStep("decoded")
            // A chapter nested past the limit cannot be exported. Refuse
            // the edit even though the reader could keep the raw text.
            parsed = try autoreleasepool {
                try MarkdownCacheService.parseMultiChapterMarkdownNamingRefusal(
                    text, bookTitle: book.title, bookAuthor: book.author
                )
            }
            guard parsed.chapters.contains(where: { chapter in chapter.text.contains { !$0.isWhitespace } }) else {
                return refuse(.noChapters, tag: "TEXT_EDIT_REFUSED", "content.md holds no chapter with anything in it") // l10n: no (debug-log reason)
            }
            if book.format.isAudio {
                return takeTranscriptEdit(
                    of: book, parsed: parsed, markdown: text, cache: cache, source: source,
                    readingTexts: readingTexts, access: access, refuse: refuse
                )
            }
        } catch let refused as MarkdownCacheService.RefusedChapter {
            guard case let .nestedTooDeeply(limit)? = refused.refusal as? MarkupRefusal else {
                return refuse(.failed(refused.refusal.localizedDescription), tag: "TEXT_EDIT_REFUSED", refused.refusal.localizedDescription)
            }
            return refuse(
                .nestedTooDeeply(chapter: refused.number, limit: limit),
                tag: "TEXT_EDIT_REFUSED",
                "a chapter of content.md nests more than \(limit) levels deep" // l10n: no (debug-log reason)
            )
        } catch {
            return refuse(.failed(error.localizedDescription), tag: "TEXT_EDIT_REFUSED", error.localizedDescription)
        }
        afterStep("parsed")
        let index = takenIndex(of: parsed, for: book, source: source, cache: cache)
        let content = DocumentContent(title: parsed.title, author: parsed.author, chapters: parsed.chapters, contentIndex: index)
        afterStep("index")
        // The places follow their words into the edited text; they are
        // committed with the analysis, or not at all.
        let moved = movedPlaces(of: book, from: oldText, to: content, against: baseline, access: access)
        afterStep("places")
        let committed: Book?
        do {
            committed = try LibraryPersistenceService.saveContentAnalysis(
                for: book,
                index: index,
                cacheFormatVersion: MarkdownCacheService.currentCacheVersion,
                movedPlaces: moved,
                // The record that content.md holds this edit, so no
                // automatic re-read replaces it (B12).
                editedText: record(ofEditWith: digest, in: book, from: traveling, access: access),
                // The edit has already settled its words and places.
                pageReaderVersion: upgrading ? .some(PageReaderVersions.current(for: book.format)) : nil
            )
        } catch {
            return refuse(.failed(error.localizedDescription), tag: "TEXT_EDIT_FAILED", error.localizedDescription)
        }
        guard let committed else {
            // The record could not take it now (it is only in the cloud, or
            // the book moved meanwhile); the next check tries again.
            return refuse(
                .failed(BookTextEditWording.recordUnavailable),
                tag: "TEXT_EDIT_FAILED",
                "the book's record could not take the edit now" // l10n: no (debug-log reason)
            )
        }
        // The kept reading text was read from the content.md just replaced.
        book.home.readingTexts(readingTexts).remove(bookID: book.id)
        // A picture description the user changed is theirs from now on, in
        // the book's descriptions as in its text.
        PictureDescriptionStore.takeEdit(of: parsed.chapters, in: book.tmbDirectory)
        logLine(
            "TEXT_EDIT_ADOPTED",
            about: book,
            "\(index.chapters.count) chapter(s), \(index.totalWordCount) word(s), \(index.allHeadings.count) heading(s)"
        )
        afterStep("record")
        // The bytes just taken, with the book's places as its record holds
        // them now.
        let aside = keepingTextAside ? keepOldText(bytes, of: committed) : nil
        return (
            .adopted(BookTextEdit(
                committed: committed,
                text: .document(content),
                // Narrowed to the moves the record took.
                movedPlaces: moved?.taken(by: committed),
                textAside: aside
            )),
            BookTextBaseline(source: source, cache: cache)
        )
    }

    /// Moves `book`'s places from `oldText`, a copy of the text an edit
    /// replaces, to `content`, the edited text (T06's branch E), with
    /// `PlaceRelocator.relocate(_:from:to:)`: the same diff a rebuild
    /// of the text uses. Nothing moves, and nil is the result, when
    /// - the book holds no place to move (`Book.holdsPlacesToMove`), or
    ///   there is no copy: nothing is logged, a reader's next load finds the
    ///   places by their saved words;
    /// - the copy cannot be read, or is not the text the places were saved
    ///   in: its bytes lack the digest of `baseline`'s cache, the content.md
    ///   TextMouth last took or wrote. One debug-log line,
    ///   `PLACES_NOT_MOVED: <title>: its earlier text was not kept as its
    ///   places knew it`, names the title only, never text;
    /// - the copy's text cannot be parsed, with the same tag and the reason;
    /// - the moved places equal the saved ones: there is nothing to write.
    /// When anything moved, the debug log gets the counts' line
    /// (`PlaceRelocator.Counts.logLine(title:)`).
    /// - Returns: The moves, to commit with the analysis; their `snapshot`
    ///   is nil, since the session owns its copy.
    private static func movedPlaces(
        of book: Book,
        from oldText: PlaceSnapshot?,
        to content: DocumentContent,
        against baseline: BookTextBaseline,
        access: MaintenanceFileAccess
    ) -> MovedPlaces? {
        guard book.holdsPlacesToMove, let oldText else { return nil }
        let original = book.relocatablePlaces
        // The bytes are read once: digested here, parsed below.
        guard var oldBytes = try? oldText.textBytes(),
              access.hasher.digestOfData(oldBytes) == baseline.cache.digest
        else {
            logLine("PLACES_NOT_MOVED", about: book, "its earlier text was not kept as its places knew it")
            return nil
        }
        let outcome: PlaceRelocator.Outcome
        do {
            outcome = try PlaceRelocator.relocate(original, from: {
                // The relocator asks at most once. Release the checked bytes
                // and parsing temporaries before it builds the old word list.
                defer { oldBytes = Data() }
                return try autoreleasepool {
                    try oldText.oldText(from: oldBytes, readsFootnotes: PageReaderVersions.markdownNoteChange(of: book) == nil)
                }
            }, to: content)
        } catch {
            logLine("PLACES_NOT_MOVED", about: book, error.localizedDescription)
            return nil
        }
        if outcome.counts.anythingMoved {
            DiagnosticLog.event(.storage, outcome.counts.logLine(title: book.diagnosticTitle))
        }
        guard outcome.places != original else { return nil }
        return MovedPlaces(bookID: book.id, original: original, moved: outcome.places, snapshot: nil)
    }

    /// Takes the edit `parsed`, content.md as the user saved it, holding
    /// `markdown`, fingerprinted as `cache`, into the transcript of `book`,
    /// a transcribed audiobook (FR05, `TranscriptStore.takeEdit`), or
    /// refuses it through `refuse`, which keeps it beside content.md. The
    /// baseline from then on is the transcript.json the edit wrote, beside
    /// the user's content.md.
    private static func takeTranscriptEdit(
        of book: Book,
        parsed: DocumentContent,
        markdown: String,
        cache: FileFingerprint,
        source: FileFingerprint?,
        readingTexts: ReadingTextCache,
        access: MaintenanceFileAccess,
        refuse: (BookTextEditRefusal, String, String) -> (found: BookTextEditCheck, baseline: BookTextBaseline?)
    ) -> (found: BookTextEditCheck, baseline: BookTextBaseline?) {
        let taken: TranscriptStore.TakenEdit?
        do {
            taken = try TranscriptStore.takeEdit(
                parsed.chapters,
                markdown: markdown,
                cache: cache,
                of: book,
                expectedSource: source,
                isDataless: access.isInCloud,
                hasher: access.hasher
            )
        } catch TranscriptEditError.chaptersChanged(let found, let expected) {
            return refuse(
                .chaptersChanged(found: found, expected: expected),
                "TEXT_EDIT_REFUSED",
                "the edited transcript holds \(found) chapter(s), where the audiobook has \(expected)" // l10n: no (debug-log reason)
            )
        } catch TranscriptEditError.headingChanged {
            return refuse(
                .headingChanged,
                "TEXT_EDIT_REFUSED",
                "the edited transcript changes a chapter's heading" // l10n: no (debug-log reason)
            )
        } catch TranscriptEditError.wordsWithoutSentences {
            return refuse(
                .wordsWithoutSentences,
                "TEXT_EDIT_REFUSED",
                "the edited transcript adds words to a chapter without sentences" // l10n: no (debug-log reason)
            )
        } catch TranscriptEditError.audioChanged(let reason) {
            return refuse(
                .failed(BookTextEditWording.transcriptStale),
                "TEXT_EDIT_REFUSED",
                "the transcript no longer describes the audio: \(reason)" // l10n: no (debug-log reason)
            )
        } catch TranscriptEditError.transcriptChanged {
            return refuse(.transcriptChanged, "TEXT_EDIT_SOURCE_CHANGED", "the transcript changed while taking the edit") // l10n: no (debug-log reason)
        } catch TranscriptEditError.transcriptUnavailable {
            return refuse(.failed(BookTextEditWording.transcriptUnavailable), "TEXT_EDIT_FAILED", "transcript.json could not be read") // l10n: no (debug-log reason)
        } catch TranscriptEditError.unindexable(let failure) {
            return refuse(.failed(BookTextEditWording.transcriptUnindexable), "TEXT_EDIT_FAILED", "the edit could not be indexed: \(failure)") // l10n: no (debug-log reason)
        } catch {
            return refuse(.failed(error.localizedDescription), "TEXT_EDIT_FAILED", error.localizedDescription)
        }
        guard let taken else {
            // The record could not take it now (it is only in the cloud, or
            // the book moved meanwhile); the next check tries again.
            return refuse(.failed(BookTextEditWording.recordUnavailable), "TEXT_EDIT_FAILED", "the book's record could not take the edit now") // l10n: no (debug-log reason)
        }
        // The kept reading text was read from the content.md just replaced.
        book.home.readingTexts(readingTexts).remove(bookID: book.id)
        let chapterCount = taken.text.chapters.count
        let wordCount = taken.text.index.totalWordCount
        logLine("TEXT_EDIT_ADOPTED", about: book, "the transcript took it: \(chapterCount) chapter(s), \(wordCount) word(s)")
        return (
            .adopted(BookTextEdit(committed: taken.committed, text: .transcript(taken.text), markedBytes: taken.markedBytes,
                                  edited: taken.edited)),
            BookTextBaseline(source: taken.source, cache: taken.text.index.textCacheFingerprint.cache)
        )
    }

    /// What checking a book's source against its baseline found.
    private enum SourceCheck {
        /// The source holds other bytes than it did.
        case changed
        /// The source holds what it did, as this fingerprint now describes
        /// it; nil when it has none, being only in the cloud or gone.
        case unchanged(FileFingerprint?)
    }

    /// Whether the source at `url` still holds what `recorded` says it held:
    /// unchanged with its new stamp when it was only rewritten. A source
    /// only in the cloud, gone, or unreadable is no change, as for every
    /// text cache (TODO T07), and keeps `recorded`; one never fingerprinted
    /// is fingerprinted now, when it can be.
    private static func checkSource(_ recorded: FileFingerprint?, at url: URL, access: MaintenanceFileAccess) -> SourceCheck {
        let isInCloud = access.isInCloud(url)
        guard let recorded else {
            return .unchanged(isInCloud ? nil : FileFingerprint(of: url, hasher: access.hasher))
        }
        guard !isInCloud, let stamp = FileStamp(of: url) else { return .unchanged(recorded) }
        guard stamp.byteCount == recorded.byteCount else { return .changed }
        guard !recorded.rulesOutEdit(with: stamp, at: url),
              let digest = try? access.hasher.digestOfFile(url) else { return .unchanged(recorded) }
        return digest == recorded.digest ? .unchanged(FileFingerprint(stamp: stamp, digest: digest)) : .changed
    }

    /// Whether the source at `url` holds other bytes than `recorded` says it
    /// held (`checkSource(_:at:access:)`). Not private: an edit another device
    /// made waits while the book's own file is not the one its text was read
    /// from (`EditedTextTravel`).
    static func hasChanged(_ recorded: FileFingerprint?, at url: URL, access: MaintenanceFileAccess) -> Bool {
        if case .changed = checkSource(recorded, at: url, access: access) {
            return true
        }
        return false
    }

    /// Records `<tag>: <title>: <detail>` in the debug log, as an event of
    /// the storage category (`DiagnosticLog`). For a feed's transcript even
    /// the detail may be a system error naming the episode or its package.
    private static func logLine(_ tag: String, about book: Book, _ detail: String) {
        let suffix = book.isFeedItem ? "" : ": \(detail)"
        DiagnosticLog.event(.storage, "\(tag): \(book.diagnosticTitle)\(suffix)")
    }
}

/// Why Edit Text could not begin.
enum BookTextEditStartFailure: Error, Equatable, Sendable {
    /// content.md, or the package holding it, is only in the cloud (FR02).
    case inCloud
    /// The book has no content.md yet.
    case missing
    /// content.md cannot be read.
    case unreadable
}
