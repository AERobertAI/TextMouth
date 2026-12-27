import SwiftUI

/// Extension for bookmark CRUD operations — adding, updating labels,
/// removing, and querying bookmarks for a specific book.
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
        audioPlace: AudioEditPlaces.Mark? = nil
    ) {
        library.addBookmark(
            bookID: bookID,
            chapterIndex: chapterIndex,
            characterOffset: characterOffset,
            label: label,
            anchor: anchor, audioPlace: audioPlace
        )
        save()
        if let book = library.books.first(where: { $0.id == bookID }) {
            LibraryPersistenceService.saveBookInfo(for: book)
        }
    }

    /// Gives `bookmark` of the book `bookID` the note `label`, and saves it in the book's row and its record. A bookmark
    /// that was deleted on another device meanwhile is kept with the note (`Library.updateBookmarkLabel`).
    func updateBookmarkLabel(bookID: UUID, bookmark: Bookmark, label: String) {
        library.updateBookmarkLabel(bookID: bookID, bookmark: bookmark, label: label)
        save()
        if let book = library.books.first(where: { $0.id == bookID }) {
            LibraryPersistenceService.saveBookInfo(for: book)
        }
    }

    func removeBookmark(bookID: UUID, bookmarkID: UUID) {
        library.removeBookmark(bookID: bookID, bookmarkID: bookmarkID)
        save()
        if let book = library.books.first(where: { $0.id == bookID }) {
            LibraryPersistenceService.saveBookInfo(for: book)
        }
    }

    func bookmarksForBook(_ bookID: UUID) -> [Bookmark] {
        library.books.first(where: { $0.id == bookID })?.bookmarks ?? []
    }
}
