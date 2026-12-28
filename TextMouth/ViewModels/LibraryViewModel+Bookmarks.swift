import Foundation
import TextMouthParsers

/// The bookmarks of one library book, saved in its row and its record.
extension LibraryViewModel {

    /// Adds a bookmark to the book `bookID` with `label` and `anchor`, the
    /// words around its place (T06), and saves it in the book's row and its
    /// record (`Library.addBookmark`).
    func addBookmark(
        bookID: UUID,
        chapterIndex: Int,
        characterOffset: Int,
        label: String = "",
        anchor: TextAnchor? = nil,
        audioPlace: AudioEditPlaces.Mark? = nil,
        passage: TranscriptPassageMark? = nil
    ) {
        library.addBookmark(
            bookID: bookID,
            chapterIndex: chapterIndex,
            characterOffset: characterOffset,
            label: label,
            anchor: anchor, audioPlace: audioPlace, passage: passage
        )
        persistBook(id: bookID)
    }

    /// Gives `bookmark` of the book `bookID` the note `label`, and saves it in the book's row and its record. A bookmark
    /// that was deleted on another device meanwhile is kept with the note (`Library.updateBookmarkLabel`).
    func updateBookmarkLabel(bookID: UUID, bookmark: Bookmark, label: String) {
        library.updateBookmarkLabel(bookID: bookID, bookmark: bookmark, label: label)
        persistBook(id: bookID)
    }

    /// Remove the bookmark and save the new numbers of the remaining ones.
    func removeBookmark(bookID: UUID, bookmarkID: UUID) {
        library.removeBookmark(bookID: bookID, bookmarkID: bookmarkID)
        persistBook(id: bookID)
    }

    /// Save the index even if the book left the library while its note was open.
    private func persistBook(id: UUID) {
        save()
        if let book = bookByID(id) { LibraryPersistenceService.saveBookInfo(for: book) }
    }

    /// The book's bookmarks in stored order, empty if it has left the library.
    func bookmarksForBook(_ bookID: UUID) -> [Bookmark] {
        bookByID(bookID)?.bookmarks ?? []
    }
}
