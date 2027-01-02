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
    /// - Parameters:
    ///   - namingBook: Whether the words name the book, which a dialog about that book does itself.
    ///   - jobsOnly: Whether only a job counts that the listener began and that would end unfinished. An open audio editor
    ///     keeps each edit as it is made, and a conversion of the audio only serves the playing and begins again with it.
    func workInTheWay(of book: Book, namingBook: Bool = true, jobsOnly: Bool = false) -> String? {
        let id = book.id
        /// `reason`, after the title of the book when nothing else names it.
        func worded(_ reason: String) -> String { namingBook ? SentenceWording.labelled(book.title, reason) : reason }
        if !jobsOnly, audioEditActivity.isBeingEdited(id) { return worded(RecentlyDeletedWording.busy) }
        if let words = packageRemovalRefusal(book) ?? readingAgainRefusal(of: id) { return words }
        if PictureDescriptionJobs.shared.isRunning(id) { return worded(PictureWording.waitForDescriptions) }
        if reloadingWebBooks.contains(id) || TranscriptStore.rewriting.bookIDs.contains(id)
            || TranscriptAttachments.shared.bookIDs.contains(id) { return worded(RecentlyDeletedWording.busy) }
        guard !jobsOnly else { return nil }
        if oggConversion.pendingBookIDs.contains(id) { return worded(ReaderOggWording.beingConverted) }
        return isPackageBeingWritten(id) || removalWaits(for: [id]) ? worded(RecentlyDeletedWording.busy) : nil
    }

    /// Stops what is about to copy `book` as a whole while something works on it.
    /// - Throws: What works on it (`workInTheWay(of:namingBook:)`), in words for a dialog that names the book itself.
    func checkNothingWorks(on book: Book) throws {
        if let work = workInTheWay(of: book, namingBook: false) { throw LibraryEditFailure(message: work) }
    }

    /// Stops all that works on the book `id`, a temporary book that is being deleted (FR131), and takes no more edits of its
    /// files. None of it is waited for. What hears of it late finds no files any more (`LibraryHome.remove()`), and tells
    /// nobody how it ended (`LibraryHome.isGivenUp`).
    func stopWork(on id: UUID) {
        bookTextEditor().end(id)
        BookManifestEditor.shared.end(id)
        if transcriptions().current?.bookID == id { transcriptions().cancel() }
        PictureDescriptionJobs.shared.cancellable[id]?.cancel()
        BookExportModel.stopExports(of: id)
        _ = cancelWebDownload(for: id)
        if oggConversion.holds(id) { Task { await stopConversions(of: [id]) } }
    }

    // MARK: - Files open in another app

    /// Whether the text or the manifest of the book `id` is open for editing. What was typed last may not be saved, or not
    /// be taken yet.
    func isOpenForEditing(_ id: UUID) -> Bool {
        textEditSessions.isEditing(id) || BookManifestEditor.shared.sessions.isEditing(id)
    }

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
