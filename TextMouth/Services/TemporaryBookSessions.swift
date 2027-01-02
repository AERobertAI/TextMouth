import Foundation
import TextMouthBase

/// The temporary books that are open (FR131): for each, its owner and the one-book library that its reader works on.
///
/// The listener's library never holds such a book, so whoever shows a reader asks here first which library a book ID belongs
/// to (`library(ofBook:)`). A temporary book has an ID of its own, which no book of the listener's shares.
@MainActor
final class TemporaryBookSessions {
    /// The app's open temporary books. A test makes a registry of its own.
    static let shared = TemporaryBookSessions()

    /// One open temporary book.
    private struct Session {
        /// Takes the book's home off the disk at the end.
        let owner: TemporaryBook
        /// The library of this one book, which its reader and the reader's sheets get in place of the listener's.
        let library: LibraryViewModel
    }

    /// The open books by their IDs.
    private var sessions: [UUID: Session] = [:]

    /// A registry with no book.
    init() {}

    /// The IDs of the open temporary books.
    var bookIDs: Set<UUID> { Set(sessions.keys) }

    /// Takes over the book of `owner`, which nobody has claimed, so that a reader can be opened for the ID it returns.
    /// - Parameter configure: Gives the book's own library what the app gives the listener's, before any reader sees it.
    /// - Returns: The book's ID, or nil for a book that was claimed or has ended.
    func begin(_ owner: TemporaryBook, configure: (LibraryViewModel) -> Void = { _ in }) -> UUID? {
        guard let library = owner.claim() else { return nil }
        configure(library)
        let id = owner.imported.book.id
        sessions[id] = Session(owner: owner, library: library)
        return id
    }

    /// The library of the open temporary book `id`; nil for every other book, which the listener's library answers for.
    func library(ofBook id: UUID) -> LibraryViewModel? { sessions[id]?.library }

    /// Whether `id` is an open temporary book.
    func holds(_ id: UUID) -> Bool { sessions[id] != nil }

    /// The reader of `id` has closed: once no reader has the book open, the book goes, with all that was done in it. Any
    /// other ID does nothing, and so does a second call.
    func readerClosed(ofBook id: UUID) {
        guard let session = sessions[id], !session.library.isBookOpenNow(id) else { return }
        end(id)
    }

    /// Takes the temporary book `id` off the disk, whatever has it open: its reader has to be closed first, since a reader
    /// that writes later would make the book's folder again.
    func end(_ id: UUID) {
        sessions.removeValue(forKey: id)?.owner.end()
    }

    /// Ends every open book and waits until each is off the disk: as the app quits.
    func endAll() {
        for id in sessions.keys { end(id) }
        TemporaryBook.waitForRemovals()
    }
}
