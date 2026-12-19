import Foundation
import TextMouthSearch

// MARK: - A Library Row as Search Library Reads It

extension LibrarySearchBook {
    /// The search's view of `book`, a library row: its content.md and its
    /// package, where the reader finds them. It is the app's, beside the
    /// search engine rather than in it, since only the app knows `Book`.
    init(_ book: Book) {
        self.init(
            id: book.id,
            title: book.title,
            author: book.author,
            contentURL: MarkdownCacheService.cacheURL(for: book),
            packageURL: book.tmbDirectoryName.isEmpty ? nil : book.tmbDirectory,
            isAudiobook: book.format.isAudio
        )
        // Where a transcript's audio is looked at before its matches are
        // given times (DR04).
        audioURL = book.format.isAudio ? book.bookFileURL : nil
    }
}
