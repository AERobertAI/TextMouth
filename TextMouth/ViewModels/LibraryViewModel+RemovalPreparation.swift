import Foundation
import TextMouthBase

/// What comes between a listener's removal of books and the books' going
/// (FU81): what the question says of the work on them, and the end of that
/// work, so that nothing writes into a book that is gone.
///
/// Every command of the listener's that takes books away comes through here:
/// Remove, both kinds of it, Edit Mode's, Find Duplicate Books', a folder's
/// Delete Everything, and a feed's deletions. A removal that a sync brings
/// doesn't: it stops nothing, and waits while a book is at work
/// (`isBookBusyForSync(_:)`).
extension LibraryViewModel {
    // MARK: - The Question

    /// `message`, which the question before removing `books` says, with one
    /// sentence more when that stops anything: a book that plays, since its
    /// reader closes as it goes (`playingBookID`), and the conversions of the
    /// books' audio.
    func deletionMessage(_ message: String, deleting books: some Collection<Book>) -> String {
        let converting = Set(books.map(\.id).filter { oggConversion.isConverting($0) })
        var clauses: [String] = []
        // A reader that waits for a conversion shows Playing, but plays nothing yet.
        if let playing = playingBookID(), !converting.contains(playing), let book = books.first(where: { $0.id == playing }) {
            clauses.append(RemovalText.playingCloses(title: book.title))
        }
        if !converting.isEmpty {
            clauses.append(RemovalText.conversionsStop(converting.count, ofOneBook: books.count == 1))
        }
        return clauses.isEmpty ? message : SentenceWording.joined([message, RemovalText.stopping(clauses)])
    }

    /// `hint`, of a button that closes the reader of `book` while the book
    /// itself stays, as Replace Existing and Remove Download do on the
    /// iPhone, with a sentence more while the book plays: that it stops
    /// (B192).
    func hint(_ hint: String, closing book: Book) -> String {
        guard book.id == playingBookID() else { return hint }
        return SentenceWording.joined([hint, RemovalText.playbackStops(title: book.title)])
    }

    // MARK: - Before the Books Go

    /// Runs `remove`, the listener's removal of `books`, once nothing writes
    /// into them any more (`readyForRemoval(_:)`): at once when nothing does.
    func whenReadyForRemoval(of books: [Book], _ remove: @escaping @MainActor () -> Void) {
        guard books.contains(where: { oggConversion.holds($0.id) }) else { return remove() }
        Task {
            await readyForRemoval(books)
            remove()
        }
    }

    /// Stops the conversions of the audio of `books`, which the listener
    /// removes, and returns once none works on their files any more: each has
    /// taken its own files away, or was already changing the book's, and has
    /// finished with that. A reader that waits for one waits no more, and
    /// VoiceOver hears of none of it: the question said so. A book whose
    /// removal is refused goes on being converted.
    func readyForRemoval(_ books: [Book]) async {
        guard books.contains(where: { oggConversion.holds($0.id) }) else { return }
        let shared = sharedPackages()
        let going = Set(books.filter { removalRefusal(of: $0, shared: shared) == nil }.map(\.id))
        booksBeingRemoved.formUnion(going)
        defer { booksBeingRemoved.subtract(going) }
        // Looked at again after each: the pass at launch may have come to
        // another of the books meanwhile.
        while let bookID = going.first(where: { oggConversion.holds($0) }) {
            oggConversion.tellWaiting(for: bookID, .cancelled)
            await oggConversion.stop(bookID)
        }
    }

    /// Why `book` can't be removed now, whatever is stopped first, or nil.
    /// - Parameter shared: The packages of several books (`sharedPackages()`).
    private func removalRefusal(of book: Book, shared: Set<String>) -> String? {
        if let work = feedBookWork(on: book.id), book.isFeedItem {
            return FeedDownloadInUseError(title: book.title, use: work).localizedDescription
        }
        return removalRefusalWhileMoving(book) ?? packageRemovalRefusal(book, shared: shared)
    }

    /// Refuses to take `book` away while a conversion works on its files,
    /// whose end `readyForRemoval(_:)` waits for: one begun since then, or
    /// one that a sync's removal meets, would write into a book that is gone.
    func requireNoConversion(of book: Book) throws {
        guard !oggConversion.isConverting(book.id), !oggConversion.holds(book.id) else { throw AudioConversionNeeded.underWay }
    }
}
