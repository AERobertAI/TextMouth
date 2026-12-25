import Foundation
import TextMouthBase
import TextMouthParsers

// LibraryViewModel+ScanReadings.swift: scans whose pages were read again, and
// what the listener chose for them (B225).

extension LibraryViewModel {

    // MARK: Pages That Came Back With Less Text (B225)

    /// What to ask about the scans whose new reading waits for the listener
    /// (`HeldTextReadings`); nil when none waits.
    /// - Parameter bookID: The one book to ask about, as its reader opens; nil for the whole library.
    func poorerPagesQuestion(about bookID: UUID? = nil, access: MaintenanceFileAccess = .live) async -> PoorerPagesQuestion? {
        let books = bookID.map { id in bookByID(id).map { [$0] } ?? [] } ?? library.books
        return await OffMainWork.run(on: .global(qos: .utility)) { HeldTextReadings.question(about: books, access: access) }
    }

    /// Gives the scans of `question` the text the listener chose, or none, and
    /// forgets their readings.
    ///
    /// Each book is written as Redo Text Extraction writes one: whole or not
    /// at all, its places moved with their words, and an open reader given the
    /// new text. A quit in between leaves the readings of the books not yet
    /// written, so they are asked about again. Other work on a book's text is
    /// waited for: the listener has answered, and isn't asked to do so again.
    /// - Parameter text: The text chosen; nil to change nothing.
    /// - Returns: What was done, and which books were left and why; without a message when nothing was to change.
    @discardableResult
    func settle(
        _ question: PoorerPagesQuestion, with text: HeldTextReading.Text?, access: MaintenanceFileAccess = .live
    ) async -> OperationOutcome {
        var rewritten = 0
        var left = TextCachesLeft()
        for scan in question.scans {
            guard let text, let book = await beginReadingScan(scan.bookID) else {
                HeldTextReadings.remove(scan.bookID)
                continue
            }
            defer { textRereads.end(scan.bookID) }
            let reading = await OffMainWork.run { HeldTextReadings.reading(of: book.id) }
            // Answered already, in another window.
            guard let reading else { continue }
            let written = await write(text, of: reading, report: ExtractionReport(), into: book, access: access)
            rewritten += written.isEmpty ? 1 : 0
            left.inCloud += written.inCloud
            left.heldByEdits += written.heldByEdits
            left.unread += written.unread
        }
        return Self.textReextractionOutcome(
            done: rewritten > 0 ? ScanReadingWording.tookNewText(rewritten) : nil,
            skippedInCloud: left.inCloud, heldByEdits: left.heldByEdits, unread: left.unread
        )
    }

    // MARK: One Scan

    /// Marks the scan `bookID` as being read again, once nothing else rewrites
    /// its text, and returns its row as it is then; nil when it has left the library.
    private func beginReadingScan(_ bookID: UUID) async -> Book? {
        while isExtracting || textRereads.isReadingAgain(bookID) {
            await textExtraction.ended()
            await textRereads.ended(bookID)
        }
        guard let book = bookByID(bookID) else { return nil }
        textRereads.begin(bookID, for: .scannedPages)
        return book
    }

    /// Writes `text` of `reading` into `book`, in place of the text the reading
    /// was made beside, and gives it to the library and to an open reader.
    /// - Parameter report: How its pages were read, when that is to be recorded; empty for a text the listener chose.
    /// - Returns: Why the book was left as it was; empty once it has the text.
    private func write(
        _ text: HeldTextReading.Text, of reading: HeldTextReading, report: ExtractionReport, into book: Book,
        access: MaintenanceFileAccess
    ) async -> TextCachesLeft {
        let activity = audioEditActivity
        let (update, left) = await OffMainWork.run {
            StorageBoundary.shared.perform(.textExtraction) { _ in
                let skips = CloudSkips(.textReextraction), held = BookTally(), unread = BookTally()
                let update = Self.updateTextCache(
                    of: StorageBoundary.shared.rebasedToCurrent(book), force: true, from: .reading(reading, text, report: report),
                    reading: .all, access: access, skips: skips, held: held, unread: unread,
                    isOpenInReader: { activity.isOpenInReader($0) }
                )
                skips.log()
                return (update, TextCachesLeft(
                    inCloud: skips.count, heldByEdits: held.books.count, unread: unread.books.isEmpty ? [] : [book.title]
                ))
            }
        }
        applyTextCacheUpdate(update, atOnce: true)
        return left
    }
}
