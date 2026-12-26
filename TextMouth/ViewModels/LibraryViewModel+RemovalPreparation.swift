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

    /// `message`, which the question before removing `books` says, with one
    /// sentence more when that stops anything: the book that plays and those
    /// that are open, which close (`readerCloser`), and the conversions of
    /// the books' audio. A book that stays, as the refusal then says, stops
    /// and closes nothing, so nothing is said of it.
    /// - Parameter keepingFiles: Whether the question offers Remove from
    ///   Library Only, which also takes a book whose files another book uses.
    func deletionMessage(_ message: String, deleting books: some Collection<Book>, keepingFiles: Bool = false) -> String {
        let (playing, open, converting) = whatStops(with: books, keepingFiles: keepingFiles)
        var clauses: [String] = []
        if let playing { clauses.append(RemovalText.playingCloses(title: playing.title)) }
        if let first = open.first {
            clauses.append(books.count == 1
                ? RemovalText.openCloses(title: first.title)
                : RemovalText.openBooksClose(open.count, besidesPlaying: playing != nil))
        }
        if !converting.isEmpty {
            clauses.append(RemovalText.conversionsStop(converting.count, ofOneBook: books.count == 1))
        }
        return clauses.isEmpty ? message : SentenceWording.joined([message, RemovalText.stopping(clauses)])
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
    /// audio of any. None is of a book that stays for the work on it, or,
    /// unless `keepingFiles`, because its files are another book's too.
    private func whatStops(
        with books: some Collection<Book>, keepingFiles: Bool = false
    ) -> (playing: Book?, open: [Book], converting: Set<UUID>) {
        let player = playingBookID()
        let openInReaders = openBookIDsNow
        // Only check package ownership if something could stop. A download
        // has its own feed folder, so asking about it needs no library scan.
        let active = books.filter { book in
            guard book.id == player || openInReaders.contains(book.id) || audioEditActivity.isBeingEdited(book.id)
                || oggConversion.isConverting(book.id) else { return false }
            return !book.isFeedItem || !audioEditorIsAtWork(book.id)
        }
        let shared = !keepingFiles && active.contains { !$0.isFeedItem } ? sharedPackages() : []
        let going = active.compactMap { removalCandidate($0, shared: shared) }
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

    /// Runs `remove`, the listener's removal of `books`, once it can go ahead
    /// (`readyForRemoval(_:)`): at once when nothing has to be asked or
    /// stopped first, and never when the listener keeps the books.
    /// - Parameters:
    ///   - keepingFiles: For Remove from Library Only (`readyForRemoval(_:keepingFiles:)`).
    ///   - checking: Refuses a stale request before asking about edits or
    ///     stopping work, and again if anything could change during the wait.
    func whenReadyForRemoval(
        of books: [Book], keepingFiles: Bool = false, checking: @escaping @MainActor () -> Bool = { true }, _ remove: @escaping @MainActor () -> Void
    ) {
        guard unsavedEditsReview(Set(books.map(\.id))) != nil || books.contains(where: { oggConversion.holds($0.id) }) else {
            if checking() { remove() }
            return
        }
        Task {
            guard checking(), await readyForRemoval(books, keepingFiles: keepingFiles), checking() else { return }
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
    /// - Parameter keepingFiles: Whether the books' files stay. Then a book
    ///   that shares them with another goes too.
    /// - Returns: Whether the removal goes ahead.
    func readyForRemoval(_ books: [Book], keepingFiles: Bool = false) async -> Bool {
        let shared = keepingFiles ? [] : sharedPackages()
        // Use the same row Remove will check. A download moved to the library keeps its ID,
        // and a book moved between folders can now share a package with another row.
        let going = Set(books.compactMap { removalCandidate($0, shared: shared)?.id })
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
        return "\(requested.title): \(RemovalText.libraryChanged)"
    }

    /// Only warn about stopping work that the removal can actually stop.
    /// Check the current row again when the listener answers the question.
    private func removalCandidate(_ requested: Book, shared: Set<String>) -> Book? {
        guard let book = bookByID(requested.id), removalTargetChanged(requested, current: book) == nil,
              removalRefusalWhileMoving(book) == nil, packageRemovalRefusal(book, shared: shared) == nil else { return nil }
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
