import Foundation
import TextMouthBase

// MARK: - What Works on a Book

extension LibraryViewModel {
    /// Why nothing may take the package of `book` away, or copy it as a whole, just now; nil when nothing works on it. Its
    /// audio is edited, transcribed, exported or converted, its pictures are described, its text is read again or reloaded, or
    /// its transcript or its password changes: each of these reads or writes files in the package.
    ///
    /// A reader that has the book open and a session of Edit Text or Edit Manifest are not named. They work on the book only
    /// for moments, and what becomes of them is up to who asks.
    /// - Parameter namingBook: Whether the words name the book, which a dialog about that book does itself.
    func workInTheWay(of book: Book, namingBook: Bool = true) -> String? {
        let id = book.id
        /// `reason`, after the title of the book when nothing else names it.
        func worded(_ reason: String) -> String { namingBook ? SentenceWording.labelled(book.title, reason) : reason }
        if audioEditActivity.isBeingEdited(id) { return worded(RecentlyDeletedWording.busy) }
        if let words = packageRemovalRefusal(book) ?? readingAgainRefusal(of: id) { return words }
        if PictureDescriptionJobs.shared.isRunning(id) { return worded(PictureWording.waitForDescriptions) }
        if oggConversion.pendingBookIDs.contains(id) { return worded(ReaderOggWording.beingConverted) }
        guard isPackageBeingWritten(id) || reloadingWebBooks.contains(id) || removalWaits(for: [id])
                || TranscriptStore.rewriting.bookIDs.contains(id) || TranscriptAttachments.shared.bookIDs.contains(id)
        else { return nil }
        return worded(RecentlyDeletedWording.busy)
    }
}
