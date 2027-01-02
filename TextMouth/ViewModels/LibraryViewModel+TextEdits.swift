import Foundation
import TextMouthParsers

// MARK: - Edited Text (FR05)

extension LibraryViewModel {
    /// Gives the library an edit of a book's text that Edit Text took,
    /// already committed to the book's record (`BookTextEditSessions`): the
    /// book's row takes the edit's analysis (its word and character counts,
    /// its index and cache versions, and the fingerprints of the edited
    /// content.md) and nothing else, and is saved; then the book's open
    /// readers show the edited text, near where each was reading, or, for a
    /// transcribed audiobook, its edited transcript text as the book plays
    /// on. The row's change reaches the readers first, through the usual
    /// updates (`LibraryBookUpdates`), so their copies of the book agree
    /// with the text they show. The edit's moves of the book's saved places
    /// (`BookTextEdit.movedPlaces`) go to the readers with the text, so each
    /// reader's cursor, bookmarks, and skipped headings follow their words.
    func commitTextEdit(_ edit: BookTextEdit) {
        // The row takes the moves of the book's places that the record took.
        applyAnalysisSummaries([ContentAnalysisSummary(committed: edit.committed, movedPlaces: edit.movedPlaces)])
        switch edit.text {
        case .document(let content):
            bookUpdates.textReplaced(bookID: edit.committed.id, with: content, movedPlaces: edit.movedPlaces)
        case .transcript(let text):
            transcriptWasReplaced(bookID: edit.committed.id, with: text)
        }
    }

    /// The listener gave the audiobook `bookID` the transcript `text`, or took its
    /// transcript away: the book's readers show that as the book plays on, and
    /// it counts as work on the book (`workKept`).
    func transcriptWasReplaced(bookID: UUID, with text: TranscriptText?) {
        bookUpdates.transcriptReplaced(bookID: bookID, with: text)
        workKept(bookID)
    }

    // MARK: What Redo Text Extraction Replaces

    /// How many of the books that Redo Text Extraction reads again
    /// (`redoAllTextExtraction`) hold text the listener changed with Edit
    /// Text (`Book.editedText`), which its question tells of before it is
    /// replaced (`StorageSettingsWording.redoMessage(editedBooks:isPhone:)`).
    /// An audiobook's transcript isn't read again, so an edited one isn't
    /// counted, and neither is a book of which a file is in the cloud, its
    /// edited text or another: the pass skips it (B180). Their files are
    /// looked at off the main thread, which a slow disk could block.
    func editedBooksRedoReplaces(access: MaintenanceFileAccess = .live) async -> Int {
        let edited = library.books.filter { !$0.format.isAudio && !$0.tmbDirectoryName.isEmpty && $0.editedText != nil }
        return await OffMainWork.run { edited.count { access.fileInCloud(of: $0, reading: .all) == nil } }
    }

    // MARK: Where an Edit Begins

    /// The baseline of `book`'s text as it is now (`BookTextEditSessions.baseline(of:access:)`),
    /// for Edit Text to begin from, on the Mac and on the iPhone: read off
    /// the main actor once no re-read of the book in another encoding is
    /// under way, since the re-read replaces the text a session would watch
    /// (review of October 24, finding 3), and read again when one began, and
    /// maybe ended, while it was read (`TextRereads.begun`): a session begun
    /// from text a re-read then replaced would take the new reading for the
    /// listener's edit (review of October 25, item 2).
    /// - Returns: The baseline, or the words that say why the text can't be
    ///   edited now: it is being read again (`readingAgainRefusal(of:)`), or
    ///   it can't be read (`BookTextEditWording.cannotBegin`).
    func textEditBaseline(
        of book: Book, access: MaintenanceFileAccess, shortenUpTo limit: Int? = .max
    ) async -> Result<BookTextBaseline, BookTextEditStartRefusal> {
        while true {
            if let refusal = readingAgainRefusal(of: book.id) {
                return .failure(BookTextEditStartRefusal(message: refusal))
            }
            let begun = textRereads.begun
            // Serialize the write and read with other openings and saves.
            // An overlapping opening must not take a file we then roll back.
            let sessions = textEditSessions, boundary = sessions.boundary
            let current = isExtracting || textRereads.scansBeingRead[book.id] != nil ? nil : bookByID(book.id)
            let (summary, result) = await OffMainWork.run(on: sessions.queue) {
                boundary.perform(.textExtraction) { _ in
                    var summary: ContentAnalysisSummary?
                    if let limit, let current, current.tmbDirectoryName == book.tmbDirectoryName {
                        summary = MarkdownCacheService.shortenForEditing(boundary.rebasedToCurrent(current), upTo: limit, sessions: sessions, access: access)
                    }
                    return (summary, BookTextEditSessions.baseline(of: boundary.rebasedToCurrent(book), access: access))
                }
            }
            applyTextCacheUpdate(.summaryOnly(summary), atOnce: true)
            switch result {
            case .failure(let failure):
                return .failure(BookTextEditStartRefusal(message: BookTextEditWording.cannotBegin(failure, bookTitle: book.title)))
            case .success(let baseline) where begun == textRereads.begun:
                return .success(baseline)
            case .success:
                continue
            }
        }
    }
}

/// Why Edit Text could not begin for a book, in the words VoiceOver hears.
struct BookTextEditStartRefusal: Error, Equatable, Sendable {
    /// The sentence to say.
    let message: String
}
