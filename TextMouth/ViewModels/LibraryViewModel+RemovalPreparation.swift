import Foundation
import TextMouthBase

/// What comes between a listener's removal of books and the books' going
/// (FU81, B273): what the question says of the work on them, the question
/// about edits that would be lost, and the end of that work, so that nothing
/// writes into a book that is gone.
///
/// Every command of the listener's that takes books away comes through here:
/// Remove, both kinds of it, Edit Mode's, Find Duplicate Books', a folder's
/// Delete Everything, and a feed's deletions. A removal that a sync brings
/// doesn't: it stops and closes nothing, and waits while a book is in use
/// (`isBookBusyForSync(_:)`).
extension LibraryViewModel {
    // MARK: - The Question

    /// `message`, which the question before removing `books` says, with a
    /// sentence for each book whose files stay, since another book uses them
    /// (B322), and one more when the removal stops anything: the book that
    /// plays and those that are open, which close (`readerCloser`), and the
    /// conversions of the books' audio. A book that stays, as the refusal
    /// then says, stops and closes nothing, so nothing is said of it.
    /// One copy, as in StableSort, serves a selection's list and a feed's
    /// dictionary of downloads; so do the other checks here.
    /// - Parameter downloadsWith: When Remove from Library Only is also
    ///   offered, the button that actually removes the downloads.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func deletionMessage(
        _ message: String, deleting books: some Collection<Book>, sharing: RemovalSharing? = nil,
        syncIsOn: Bool = false, folderName: String? = nil, downloadsWith button: String? = nil
    ) -> String {
        let terms = sharing ?? removalSharing(books)
        var effects = [message]
        for book in books where terms.local.contains(book.id) {
            if terms.staying.contains(book.id) { effects.append(RemovalText.filesStay(title: book.title)) }
            if terms.earlier.contains(book.id) { effects.append(RemovalText.losesPlaces(book.title)) }
            if syncIsOn { effects.append(RemovalText.staysLocal(book.title)) }
        }
        // The ordinary sync warning covers the whole selection. With a
        // shared book present, name exactly what still travels instead.
        if syncIsOn && !terms.local.isEmpty {
            var sent = books.filter { !$0.isFeedItem && !terms.local.contains($0.id) }.map { RemovalText.quoted($0.title) }
            if let folderName { sent.insert(RemovalText.quoted(folderName), at: 0) }
            if !sent.isEmpty { effects.append(RemovalText.syncRemoves(SentenceWording.commaJoined(sent))) }
        }
        let (playing, open, converting) = whatStops(with: books)
        var clauses: [String] = []
        var conditional: [String] = []
        /// Only a mixed choice on the Mac needs a separate sentence for downloads.
        func add(_ clause: String, download: Bool) {
            if download && button != nil { conditional.append(clause) }
            else { clauses.append(clause) }
        }
        if let playing { add(RemovalText.playingCloses(title: playing.title), download: playing.isFeedItem) }
        if books.count == 1, let first = open.first {
            clauses.append(RemovalText.openCloses(title: first.title))
        } else if !open.isEmpty {
            // Match the question's separate counts even when the readers close.
            let downloads = open.filter(\.isFeedItem).count
            if downloads < open.count {
                clauses.append(RemovalText.openBooksClose(open.count - downloads, besidesPlaying: playing?.isFeedItem == false))
            }
            if downloads > 0 { add(RemovalText.openDownloadsClose(downloads), download: true) }
        }
        if !converting.isEmpty {
            // A single item already has its title and says "its audio".
            let downloads = books.count == 1 ? 0 : books.filter { $0.isFeedItem && converting.contains($0.id) }.count
            if downloads < converting.count {
                clauses.append(RemovalText.conversionsStop(converting.count - downloads, ofOneBook: books.count == 1))
            }
            if downloads > 0 { add(RemovalText.downloadConversionsStop(downloads), download: true) }
        }
        if !clauses.isEmpty { effects.append(RemovalText.stopping(clauses)) }
        if let button, !conditional.isEmpty {
            effects.append(RemovalChoiceWording.optionSentence(button, SentenceWording.semicolonJoined(conditional)))
        }
        return SentenceWording.joined(effects)
    }

    /// Refuses the Library's Remove of `books` before it asks anything, while
    /// there is work on every one of them (`workRefusal(of:cloud:)`), so that
    /// no question promises what won't happen. The error alert says why.
    /// - Returns: Whether it refused. Nothing is removed then.
    func refusesRemoval(of books: [Book]) -> Bool {
        let refusals = books.compactMap { workRefusal(of: $0) }
        guard refusals.count == books.count else { return false }
        presentAlert(removalFailureMode.failureMessage(refusals))
        return true
    }

    /// Whether the Library's Remove asks before it takes `books`: when the
    /// listener wants it to, or an open download would close.
    func asksBeforeRemoving(_ books: [Book]) -> Bool {
        removalPreferences.confirmsFirst || closesOpenDownload(among: books)
    }

    /// Whether the removal of `books` closes an episode or article that is
    /// open, or plays. Deleting a download asks then, and only then (B273).
    func closesOpenDownload(among books: [Book]) -> Bool {
        let (playing, open, _) = whatStops(with: books.filter(\.isFeedItem))
        return playing != nil || !open.isEmpty
    }

    /// What a feed's question says of a deletion besides what goes: whether
    /// the files go to the Trash or for good, and whether the listener's
    /// other devices follow. Either can change before the deed.
    struct RemovalTerms: Equatable {
        let mode: RemovalMode
        let syncIsOn: Bool
    }

    /// The terms of a deletion now.
    var removalTerms: RemovalTerms {
        RemovalTerms(mode: removalPreferences.deletionMode, syncIsOn: SyncCenter.shared.maySendRemovals(from: self))
    }

    /// What the removal of `books` stops: the one that plays, the others that
    /// are open, in a reader or the audio editor, and the conversions of the
    /// audio of any. None is of a book that stays for the work on it.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    private func whatStops(with books: some Collection<Book>) -> (playing: Book?, open: [Book], converting: Set<UUID>) {
        let player = playingBookID()
        let openInReaders = openBookIDsNow
        let active = books.filter { book in
            guard book.id == player || openInReaders.contains(book.id) || audioEditActivity.isBeingEdited(book.id)
                || oggConversion.isConverting(book.id) else { return false }
            return !book.isFeedItem || !audioEditorIsAtWork(book.id)
        }
        let going = active.compactMap { removalCandidate($0) }
        let converting = Set(going.map(\.id).filter { oggConversion.isConverting($0) })
        // A reader that waits for a conversion shows Playing, but plays nothing yet.
        let playing = going.first { $0.id == player && !converting.contains($0.id) }
        let open = going.filter { book in
            book.id != playing?.id && (openInReaders.contains(book.id) || audioEditActivity.isBeingEdited(book.id))
        }
        return (playing, open, converting)
    }

    /// `hint`, of a button that closes the reader of `book` while the book
    /// itself stays, as Replace Existing and Remove Download do on the
    /// iPhone (`closesReaders`), with a sentence more while the book plays:
    /// that it stops (B192).
    func hint(_ hint: String, closing book: Book) -> String {
        guard closesReaders, book.id == playingBookID() else { return hint }
        return SentenceWording.joined([hint, RemovalText.playbackStops(title: book.title)])
    }

    // MARK: - Before the Books Go

    /// Whether the removal of the books `bookIDs` has something to ask or to
    /// stop first: unsaved edits of their audio, or a conversion. A command
    /// in Terminal, which does neither, is refused then (FR132).
    func removalWaits(for bookIDs: Set<UUID>) -> Bool {
        unsavedEditsReview(bookIDs) != nil || bookIDs.contains { oggConversion.holds($0) }
    }

    /// Runs `remove`, the listener's removal of `books`, once it can go ahead
    /// (`readyForRemoval(_:)`): at once when nothing has to be asked or
    /// stopped first, and never when the listener keeps the books.
    /// - Parameter checking: Refuses a stale request before asking about edits
    ///   or stopping work, and again if anything could change during the wait.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func whenReadyForRemoval(
        of books: some Collection<Book> & Sendable, checking: @escaping @MainActor () -> Bool = { true },
        _ remove: @escaping @MainActor () -> Void
    ) {
        guard removalWaits(for: Set(books.map(\.id))) else {
            if checking() { remove() }
            return
        }
        Task {
            guard checking(), await readyForRemoval(books), checking() else { return }
            remove()
        }
    }

    /// Readies `books` for the listener's removal of them. Unsaved edits of
    /// their audio are asked about first; an answer that keeps them keeps
    /// every book, and nothing is stopped. Then the conversions of the books'
    /// audio stop, and this returns once none works on their files any more:
    /// each has taken its own files away, or was already changing the book's,
    /// and has finished with that. A reader that waits for one waits no more,
    /// and VoiceOver hears of none of it: the question said so. A book whose
    /// removal is refused is asked about nothing, and goes on being converted.
    /// - Returns: Whether the removal goes ahead.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func readyForRemoval(_ books: some Collection<Book>) async -> Bool {
        // Use the same row Remove will check. A download moved to the library keeps its ID.
        let going = Set(books.compactMap { removalCandidate($0)?.id })
        if let review = unsavedEditsReview(going), await !review() { return false }
        await stopConversions(of: going)
        return true
    }

    /// Stops the conversions of the audio of the books `bookIDs`, which are
    /// about to be removed, and returns once none works on their files any
    /// more. A reader that waits for one waits no more. None starts meanwhile
    /// (`booksBeingRemoved`), and nothing is suspended between the last look
    /// and the return, so a removal that follows at once finds them stopped.
    /// - Returns: Whether there was any to stop, and so time passed.
    @discardableResult
    func stopConversions(of bookIDs: Set<UUID>) async -> Bool {
        booksBeingRemoved.formUnion(bookIDs)
        defer { booksBeingRemoved.subtract(bookIDs) }
        var stopped = false
        // Looked at again after each: the pass at launch may have come to
        // another of the books meanwhile.
        while let bookID = bookIDs.first(where: { oggConversion.holds($0) }) {
            oggConversion.tellWaiting(for: bookID, .cancelled)
            await oggConversion.stop(bookID)
            stopped = true
        }
        return stopped
    }

    // MARK: - What Keeps a Book

    /// The same ID survives Move to Library and Replace Existing. Neither the
    /// new library book nor a replacement package was offered for removal.
    /// Moving a folder and converting audio leave the package name alone.
    func removalTargetChanged(_ requested: Book, current: Book) -> String? {
        guard current.feedLink != requested.feedLink || current.tmbDirectoryName != requested.tmbDirectoryName else { return nil }
        return SentenceWording.labelled(requested.title, RemovalText.libraryChanged)
    }

    /// Only warn about stopping work that the removal can actually stop.
    /// Check the current row again when the listener answers the question.
    private func removalCandidate(_ requested: Book) -> Book? {
        guard let book = bookByID(requested.id), removalTargetChanged(requested, current: book) == nil,
              removalRefusalWhileMoving(book) == nil, packageRemovalRefusal(book) == nil else { return nil }
        if book.isFeedItem, feedBookWork(on: book.id) != nil { return nil }
        return book
    }

    /// Refuses to take `book` away while something writes into it that the
    /// removal stopped, or closed, before it came here: a conversion begun
    /// since then, or an audio editor that stayed open, since it holds edits
    /// nobody was asked about.
    func requireNothingWrites(into book: Book) throws {
        guard !oggConversion.isConverting(book.id), !oggConversion.holds(book.id) else { throw AudioConversionNeeded.underWay }
        guard !audioEditActivity.isBeingEdited(book.id) else { throw LibraryEditFailure(message: RecentlyDeletedWording.busy) }
    }
}
