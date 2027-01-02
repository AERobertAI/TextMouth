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

    /// Stops what is about to copy `book` as a whole while something works on it.
    /// - Throws: What works on it (`workInTheWay(of:namingBook:)`), in words for a dialog that names the book itself.
    func checkNothingWorks(on book: Book) throws {
        if let work = workInTheWay(of: book, namingBook: false) { throw LibraryEditFailure(message: work) }
    }

    // MARK: - Files open in another app

    /// Takes what the listener saved for Edit Text or Edit Manifest of `book` and no check has found yet. The book's row has
    /// it once this returns.
    /// - Throws: `BookTextEditPending` while the text holds an edit that can't be taken.
    func takePendingEdits(of book: Book) async throws {
        let (texts, manifests, current) = (textEditSessions, BookManifestEditor.shared.sessions, bookByID(book.id) ?? book)
        let text = await OffMainWork.run {
            manifests.settlePendingEdit(of: current)
            return texts.settlePendingEdit(of: current)
        }
        if case .hold(let pending) = text { throw pending }
    }

    /// Ends Edit Text and Edit Manifest of `book`, since a copy takes its place and the other app has the old files open.
    /// - Returns: What the listener has to hear about it, a text for each of the two that was going on.
    func endFileEdits(ofReplaced book: Book) -> [String] {
        let manifests = BookManifestEditor.shared
        let editsManifest = manifests.sessions.isEditing(book.id)
        manifests.end(book.id)
        return [
            bookTextEditor().stopForNewCopy(of: book.id, title: book.title),
            editsManifest ? BookManifestEditWording.stoppedBookReplaced(bookTitle: book.title) : nil,
        ].compactMap { $0 }
    }
}
