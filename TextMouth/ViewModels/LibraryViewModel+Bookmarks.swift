import Foundation
import TextMouthParsers

/// The bookmarks of one library book, saved in its row and its record.
extension LibraryViewModel {

    /// Adds a bookmark to the book `bookID` with `label` and `anchor`, the
    /// words around its place (T06), and saves it in the book's row and its
    /// record (`Library.addBookmark`).
    @discardableResult
    func addBookmark(
        bookID: UUID,
        chapterIndex: Int,
        characterOffset: Int,
        label: String = "",
        anchor: TextAnchor? = nil,
        audioPlace: AudioEditPlaces.Mark? = nil,
        passage: TranscriptPassageMark? = nil
    ) -> Bool {
        editBookmarks(of: bookID) { copy in
            copy.addBookmark(
                bookID: bookID, chapterIndex: chapterIndex, characterOffset: characterOffset,
                label: label, anchor: anchor, audioPlace: audioPlace, passage: passage
            )
        }
    }

    /// Gives `bookmark` of the book `bookID` the note `label`, and saves it in the book's row and its record. A bookmark
    /// that was deleted on another device meanwhile is kept with the note (`Library.updateBookmarkLabel`).
    @discardableResult
    func updateBookmarkLabel(bookID: UUID, bookmark: Bookmark, label: String) -> Bool {
        editBookmarks(of: bookID, updating: bookmark.id) { copy in
            copy.updateBookmarkLabel(bookID: bookID, bookmark: bookmark, label: label)
        }
    }

    /// Open the target before removing it. A PDF's other password can
    /// make a note look empty while its words are still in the record.
    @discardableResult
    func removeBookmark(bookID: UUID, bookmarkID: UUID) -> Bool {
        editBookmarks(of: bookID, updating: bookmarkID) { $0.removeBookmark(bookID: bookID, bookmarkID: bookmarkID) }
    }

    /// When an older device wrote notes in the clear, the first successful
    /// unlock provides the key to protect them. No change to an existing
    /// sealed label, whose bytes identify the note in a sync merge.
    func protectEarlierNotes(of id: UUID) {
        guard let book = bookByID(id),
              book.bookmarks.contains(where: \.needsSealing)
        else { return }
        editBookmarks(of: id) { _ in }
    }

    /// Use the usual numbering and restoration rules on a private row.
    /// Publishing even a transient plain note would let a save or a sync
    /// take it. Open only the note being edited, preserving its anchor and
    /// leaving unrelated encrypted notes byte for byte as they were.
    /// Return false on refusal so editors keep the draft and readers
    /// never follow a refusal with a successful save announcement.
    @discardableResult
    private func editBookmarks(of id: UUID, updating note: UUID? = nil, _ edit: (inout Library) -> Void) -> Bool {
        guard var book = bookByID(id) else { return false }
        if let work = textRereads.works[id], work == .passwordChange || work == .passwordRemoval {
            VoiceOverAnnouncer.announce(ProtectionWording.changing)
            return false
        }
        if !book.isPasswordProtected && !book.isProtectedForDisplay {
            // A late note from before Remove Password is the listener's plain words from its next save on.
            let keys = book.bookmarks.contains(where: \.hasSealedWords) ? book.earlierNoteKeys : []
            if let last = keys.last {
                updateBook(id: id) { $0.bookmarks = $0.bookmarks.map { (try? $0.opened(using: last, or: keys)) ?? $0 } }
            }
            edit(&library)
            save()
            if let changed = bookByID(id) { LibraryPersistenceService.saveBookInfo(for: changed) }
            return true
        }
        guard let key = UnlockedSources.readingKey(for: book.bookFileURL) else {
            VoiceOverAnnouncer.announce(ProtectionWording.lockedRefusal)
            return false
        }
        // A TextMouth file has one password. A note that none of its keys
        // opens can come back by no other, so it stops nothing and may go.
        let ownFile = UnlockedSources.sealedFile(for: book.bookFileURL) != nil
        do {
            let unchanged = Set(book.bookmarks.filter { $0.hasSealedWords && $0.id != note }.map(\.id))
            if let note, let index = book.bookmarks.firstIndex(where: { $0.id == note }) {
                do {
                    book.bookmarks[index] = try book.bookmarks[index].opened(using: key, or: book.earlierNoteKeys)
                } catch where ownFile {
                    var copy = Library(books: [book])
                    edit(&copy)
                    // Only its removal: new words can't be joined to ones nobody can read.
                    guard let left = copy.books.first?.bookmarks, !left.contains(where: { $0.id == note }) else { throw error }
                    updateBook(id: id) { $0.bookmarks = left }
                    return true
                }
            }
            var copy = Library(books: [book])
            edit(&copy)
            guard let changed = copy.books.first else { return false }
            // A PDF can open with either of two passwords. Before
            // committing new words, check that this key can also read
            // every note we keep. Removal must work with one password.
            if !ownFile, changed.bookmarks.contains(where: { !unchanged.contains($0.id) && $0.hasPrivateFields }) {
                for kept in changed.bookmarks where unchanged.contains(kept.id) {
                    _ = try kept.opened(using: key)
                }
            }
            let stored = try changed.bookmarks.map { mark in
                guard unchanged.contains(mark.id) else { return try mark.sealed(using: key) }
                // One that only an earlier key opens is sealed with today's from now on.
                guard (try? mark.opened(using: key)) == nil, let late = try? mark.opened(using: key, or: book.earlierNoteKeys) else { return mark }
                return try late.sealed(using: key)
            }
            updateBook(id: id) { $0.bookmarks = stored }
            return true
        } catch {
            VoiceOverAnnouncer.announce(ProtectionWording.notesFailed)
            return false
        }
    }

    /// The book's bookmarks in stored order, empty if it has left the library.
    func bookmarksForBook(_ bookID: UUID) -> [Bookmark] {
        bookByID(bookID)?.readerBookmarks ?? []
    }
}
