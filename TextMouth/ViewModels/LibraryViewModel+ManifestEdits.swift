import Foundation
import TextMouthBase

// MARK: - Edited Manifests (FR17)

extension LibraryViewModel {
    /// Gives the library an edit of a book's manifest that Edit Manifest
    /// took, already committed to the book's record
    /// (`BookManifestEditSessions`): the book's row takes the edit's
    /// analysis (its duration, its counts, and its index version), which
    /// its list shows, and the moves of its places the record took, and is
    /// saved; then its row takes the title, author and details the manifest
    /// gives, and the manifest is written nothing (`setRowTitleAndAuthor`); then
    /// the book's open readers show the new arrangement as they play on
    /// (`LibraryBookEvent.tracksRearranged`). The row's changes reach the
    /// readers first, through the usual updates, so their copies of the book
    /// agree with the headings they show.
    ///
    /// The manifest holds the title and author already, since the take read
    /// them from it. A write of them queued now would run only after this
    /// main-thread turn and the manifest queue's earlier work. It would put
    /// the values the take read over any save the user made in between, and
    /// TextMouth would never take that save (Q16). A field the manifest is
    /// owed (`ManifestOwedFields`), which the edit leaves out, stays owed,
    /// and is written as every owed field is: before the next look
    /// compares, or by the next retitle.
    func commitManifestEdit(_ edit: BookManifestEdit) {
        applyAnalysisSummaries([ContentAnalysisSummary(committed: edit.committed, movedPlaces: edit.movedPlaces)])
        setRowTitleAndAuthor(of: edit.committed.id, title: edit.title, author: edit.author, details: edit.details)
        bookUpdates.tracksRearranged(bookID: edit.committed.id, by: edit)
        workKept(edit.committed.id)
    }

    // MARK: Hand Edits Made Before Manifests Took Them, Kept Once

    /// The preference that records the one-time pass keeping hand edits
    /// in manifests (`keepHandEditedTitlesInManifestsOnce`)
    /// as made on this Mac for the library this Mac expects
    /// (`DataDirectoryPreferences.expectedIdentity`), so each library has it
    /// once: its version, `manifestHandEditsKeptVersion`, once made.
    nonisolated static func manifestHandEditsKeptKey(in preferences: UserDefaults) -> String {
        let base = "library.manifestHandEditsKeptVersion"
        guard let identity = DataDirectoryPreferences.expectedIdentity.read(from: preferences) else { return base }
        return base + "." + identity.uuidString
    }

    /// The version of the one-time pass this TextMouth makes: the first
    /// kept titles and authors, and the second keeps the details too.
    nonisolated static let manifestHandEditsKeptVersion = 2

    /// What the one-time pass did, counts alone.
    struct ManifestHandEditsOutcome: Equatable, Sendable {
        /// The books whose manifests were given what was typed for them.
        var kept = 0
        /// The books left for a later launch: files only in the cloud, or a
        /// manifest that could not be written.
        var waiting = 0

        /// The debug log's line for the pass.
        var logLine: String {
            "MANIFEST_HAND_EDITS_KEPT: wrote the hand edits of \(kept) book(s) of tracks into their manifests; "
                + "\(waiting) wait for a later launch"
        }
    }

    /// Writes, once for each library, the title, the author and the details
    /// each book of tracks' row records as edited by hand into its manifest,
    /// where the manifest gives another (`BookManifestFile.keepHandEdits`),
    /// before any look takes an edit made outside a session (FR18): since
    /// FR17, and for the details since FU100, the two change together, so
    /// such a disagreement can only be a hand edit made before, which must
    /// never be lost. Where the pass was made before it kept the details,
    /// it is made again for them alone. After the pass,
    /// a manifest that disagrees with its book wins, as an edit made outside
    /// TextMouth. A row without a hand edit is left alone, so a title
    /// changed in the manifest is still taken.
    ///
    /// The pass runs on the manifest sessions' queue, so every look waits
    /// for it, and until it is recorded as done each look keeps its book's
    /// hand edits first. A book whose files are only in the cloud waits for
    /// a later launch, which tries only the waiting books again. Otherwise
    /// one unavailable book would undo later edits to other manifests.
    /// One `MANIFEST_HAND_EDITS_KEPT` line in the debug log counts what was
    /// done.
    /// - Parameters:
    ///   - preferences: Where the pass is recorded as made.
    ///   - access: How the pass reaches the books' files (FR02).
    ///   - sessions: The manifest sessions whose queue the pass runs on.
    ///   - completion: Called on the main actor with what the pass did, or
    ///     with nil, at once, when it was made already.
    func keepHandEditedTitlesInManifestsOnce(
        preferences: UserDefaults = TextMouthRuntime.current.preferences,
        access: MaintenanceFileAccess = .live,
        sessions: BookManifestEditSessions = .shared,
        then completion: (@MainActor @Sendable (ManifestHandEditsOutcome?) -> Void)? = nil
    ) {
        let key = Self.manifestHandEditsKeptKey(in: preferences)
        let made = preferences.integer(forKey: key)
        guard made < Self.manifestHandEditsKeptVersion else {
            completion?(nil)
            return
        }
        // The first version kept the others, and an edit of a manifest's
        // title made since then stands.
        let fields = made == 0 ? ManifestOwedFields.owable : Set(ManifestOwedFields.details)
        let waitingKey = key + ".waiting.\(Self.manifestHandEditsKeptVersion)"
        let pending = preferences.stringArray(forKey: waitingKey).map { Set($0.compactMap(UUID.init(uuidString:))) }
        let books = library.books.filter { book in
            pending?.contains(book.id) != false && BookManifestEditing.mayHaveTrackFolder(book)
                && !book.fieldsEditedByHand.isDisjoint(with: fields)
        }
        sessions.setHandEditsKeptFirst(fields, for: Set(books.map(\.id)))
        // The pass and later successful retries share this record. A look
        // can finish the migration as soon as a file becomes writable.
        let record: @MainActor @Sendable (Set<UUID>) -> Void = { waiting in
            if waiting.isEmpty {
                preferences.set(Self.manifestHandEditsKeptVersion, forKey: key)
                preferences.removeObject(forKey: waitingKey)
            } else {
                preferences.set(waiting.map(\.uuidString), forKey: waitingKey)
            }
        }
        let isDataless = access.isDataless
        sessions.queue.async {
            var outcome = ManifestHandEditsOutcome()
            var waiting = Set<UUID>()
            for book in books {
                switch BookManifestFile.keepHandEdits(fields, of: book, sessions: sessions, isDataless: isDataless) {
                case .kept:
                    outcome.kept += 1
                case .waiting:
                    waiting.insert(book.id)
                case .unchanged:
                    break
                }
            }
            // The next look may already be queued. Narrow its work before
            // yielding this queue, without waiting for the main actor.
            sessions.setHandEditsKeptFirst(fields, for: waiting, recordRemaining: record)
            outcome.waiting = waiting.count
            let done = outcome, remaining = waiting
            DispatchQueue.main.async {
                DiagnosticLog.event(.storage, done.logLine)
                record(remaining)
                completion?(done)
            }
        }
    }

    // MARK: Edits Made While TextMouth Was Closed (FR18)

    /// Looks once, at launch, at the manifest of every audiobook that may
    /// play a folder of tracks, for an edit made outside Edit Manifest while
    /// TextMouth was closed or on another Mac, and hands what each look
    /// found to `editor`, which takes an edit as a save through Edit
    /// Manifest is taken and announces it (`BookManifestEditSessions.look`).
    /// The looks run one book at a time off the main thread, beside the
    /// launch's other maintenance of books
    /// (`updateContentCachesAndStatistics(access:then:)`), each reading only
    /// a book's record, its manifest, and its audio folder's listing; a book
    /// whose files are only in the cloud by `access` is left as it is (FR02).
    /// - Parameter completion: Called on the main actor once every look has
    ///   been acted on.
    func takeOutsideManifestEdits(
        access: MaintenanceFileAccess = .live,
        editor: BookManifestEditor = .shared,
        then completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        let books = library.books.filter(BookManifestEditing.mayHaveTrackFolder)
        guard !books.isEmpty else {
            completion?()
            return
        }
        let sessions = editor.sessions
        let isDataless = access.isDataless
        // Weak here too: a strong capture would hold the library until the
        // looks end, though the closure below is written for its going.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            // A changed manifest can trigger the very same track analysis
            // that ended the previous launch. An explicit open still tries.
            let found = books.compactMap { book -> (bookID: UUID, found: BookManifestEditCheck)? in
                guard !ReadingNotes.closedTextMouth(book) else { return nil }
                return (book.id, sessions.look(at: book, isDataless: isDataless))
            }
            DispatchQueue.main.async { [weak self] in
                if let self {
                    for look in found {
                        editor.handle(look.found, for: look.bookID, in: self)
                    }
                }
                completion?()
            }
        }
    }

    // MARK: Title and Author, Kept in Step

    /// The one write of the title, author and details of an audiobook of
    /// tracks (FR17, FU100), so that its manifest and the book never say different things.
    /// The user, October 13, 2026: "I kind of think hand edited meta data in
    /// TextMouth in this case should just be synced / stored in the
    /// MANIFEST since it's both user editable and them diverging might get
    /// someone confused."
    ///
    /// The book's row, and so its record, takes `title`, `author` and
    /// `details` now, nil or an absent detail leaving each
    /// (`setRowTitleAndAuthor`); then its manifest takes
    /// them, as storage work on the manifest sessions' queue, in the order
    /// they were given (`BookManifestFile.keepTitleAndAuthor`). A metadata
    /// editor's save (`updateBookMetadata`) changes a manifest book's title
    /// or author through this, its row holding them already. An edited
    /// manifest taken (`commitManifestEdit`) changes only the row
    /// (`setRowTitleAndAuthor`), since the manifest holds them already, and
    /// a write of them would land on any save the user made since (Q16).
    /// The launch's metadata refresh doesn't write here: it leaves the title
    /// and the author of a folder of tracks, and gives its row only a series
    /// or a narrator that the row lacks, which the manifest may leave out
    /// (`AudioManifest.details(over:)`). A book that is no audiobook of
    /// tracks has only its row changed.
    ///
    /// A value the manifest cannot take now (it is only in the
    /// cloud, or is midway through an edit) is kept as owed to it, on this
    /// device, and written before the next look compares (`ManifestOwedFields`,
    /// `BookManifestEditSessions.settleOwedFields(of:adding:isDataless:)`),
    /// so the manifest's old value never replaces the user's edit.
    /// - Parameters:
    ///   - written: Called on the main actor with whether the manifest was
    ///     written by this call.
    ///   - isDataless: Tells a file only in the cloud; tests stand in for it.
    func setTitleAndAuthor(
        ofManifestBook bookID: UUID,
        title: String?,
        author: String?,
        details: Book.MetadataValues = [:],
        sessions: BookManifestEditSessions = .shared,
        written: (@MainActor @Sendable (Bool) -> Void)? = nil,
        isDataless: @escaping @Sendable (URL) -> Bool = { DatalessFiles.isDataless($0) }
    ) {
        guard let book = setRowTitleAndAuthor(of: bookID, title: title, author: author, details: details),
              BookManifestEditing.canEditManifest(of: book, isTrackFolder: true) else {
            written?(false)
            return
        }
        // The fields this call gives: the manifest is owed them from now on,
        // until a write puts them in (`ManifestOwedFields`).
        var given = Set(details.keys)
        if title != nil { given.insert(.title) }
        if author != nil { given.insert(.author) }
        let owedByThisCall = given
        sessions.queue.async {
            let didWrite = sessions.settleOwedFields(of: book, adding: owedByThisCall, isDataless: isDataless)
            Task { @MainActor in
                written?(didWrite)
            }
        }
    }

    /// The row's half of a manifest book's title, author and details: the
    /// row of the book `bookID`, and so its record (`updateBook`), takes
    /// `title`, `author` and `details`, nil or an absent detail leaving
    /// each, and is saved only when one differs.
    /// Writes nothing into the manifest.
    /// - Returns: The row as it is now; nil, with nothing changed, for a
    ///   book not in the library, or when nothing is given.
    @discardableResult
    private func setRowTitleAndAuthor(of bookID: UUID, title: String?, author: String?, details: Book.MetadataValues = [:]) -> Book? {
        guard let row = bookByID(bookID), title != nil || author != nil || !details.isEmpty else { return nil }
        let newTitle = title ?? row.title
        let newAuthor = author ?? row.author
        let newDetails = details.keepingEntries { !$0.value.hasSameSpelling(as: row.details[$0.key] ?? "") }
        if !newTitle.hasSameSpelling(as: row.title) || !newAuthor.hasSameSpelling(as: row.author) || !newDetails.isEmpty {
            updateBook(id: bookID) { book in
                book.title = newTitle
                book.author = newAuthor
                for (field, value) in newDetails { book.details[field] = value }
            }
        }
        return bookByID(bookID)
    }
}
