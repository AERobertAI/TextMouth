import Foundation
import TextMouthBase
import TextMouthParsers

// LibraryViewModel+ScanReadings.swift: scans whose pages can be read again
// better, or were, and what the listener chose for them (B225, FU98).

extension LibraryViewModel {

    // MARK: A Scan an Older Reading Made (FU98)

    /// What the reader that opened the book `bookID` is to ask about its
    /// pages: which text it is to have, when a new reading waits for that
    /// (B225), or whether to read them again, when an older reading made its
    /// text. Nil when there is nothing to ask, as while other work reads the
    /// book, which may leave another question.
    ///
    /// Asked once for each better reading: a PDF whose pages have their own
    /// text has nothing to gain, and is stamped here so that it isn't looked
    /// at again.
    func scanQuestion(about bookID: UUID, access: MaintenanceFileAccess = .live) async -> ScanQuestion? {
        guard textRereads.scansBeingRead[bookID] == nil, !textRereads.isReadingAgain(bookID), !isExtracting else { return nil }
        if let poorer = await poorerPagesQuestion(about: bookID, access: access) { return .lessText(poorer) }
        guard let book = bookByID(bookID), PageReaderVersions.offersBetterReading(of: book) else { return nil }
        let isScan = await OffMainWork.run(on: .global(qos: .utility)) {
            let cache = MarkdownCacheService.cacheURL(for: book)
            guard Self.holdsItsReading(book, access: access),
                  let text = try? access.read(cache, { try String(contentsOf: cache, encoding: .utf8) }) else { return Bool?.none }
            return PDFTextParser.isScan(at: book.bookFileURL, readAs: text)
        }
        if isScan == false { await leaveScan(bookID, access: access) }
        return isScan == true ? .readAgain : nil
    }

    /// Whether `book`'s file and content.md are on this device and as its
    /// record tells of them, and no one has edited the text. A file that was
    /// replaced has to be read by the next launch, so its book is never
    /// recorded as one that keeps its text.
    nonisolated private static func holdsItsReading(_ book: Book, access: MaintenanceFileAccess) -> Bool {
        guard !book.isPasswordProtected, access.fileInCloud(of: book, reading: .all) == nil,
              !BookTextEditSessions.shared.isEditing(book.id), !BookTextEditSessions.holdsTakenEdit(book, access: access),
              case .current? = try? BookTextEditSessions.textCacheVerification(of: book, access: access) else { return false }
        return true
    }

    /// Leaves the scan `bookID` its text, and doesn't ask about it again until
    /// a better reader of pages comes: only its record is written.
    func leaveScan(_ bookID: UUID, access: MaintenanceFileAccess = .live) async {
        guard let book = await beginReadingScan(bookID) else { return }
        defer { textRereads.end(bookID) }
        await markScanLeft(book, access: access)
    }

    /// Record the choice while the caller holds this book for a re-read.
    private func markScanLeft(_ book: Book, access: MaintenanceFileAccess) async {
        guard PageReaderVersions.offersBetterReading(of: book) else { return }
        let settled = await OffMainWork.run {
            Self.holdsItsReading(book, access: access)
                ? Self.settledText(of: book, pageReaderVersion: .some(PageReaderVersions.stampLeavingText(of: book)), access: access)
                : nil
        }
        applyTextCacheUpdate(.summaryOnly(settled), atOnce: true)
    }

    /// How reading a scan again ended.
    enum ScanReadAgain: Equatable {
        /// The book has its new text, or it couldn't be read: what to tell the listener.
        case ended(String)
        /// Some pages came back with less text, so the listener is to choose.
        case lessText(PoorerPagesQuestion)
        /// It was stopped, or another reading came first. The book is as it was.
        case stopped
    }

    /// Reads the pages of the scan `bookID` again beside its text, which the
    /// book keeps, and can be read by, until all of them are read. Then the
    /// new text takes its place, with the places the book has at that moment.
    ///
    /// The reading stops when the book is closed
    /// (`stopReadingScan(_:)`), and with TextMouth, and leaves nothing behind.
    func readScanAgain(_ bookID: UUID, access: MaintenanceFileAccess = .live) async -> ScanReadAgain {
        guard textRereads.scansBeingRead[bookID] == nil, let book = bookByID(bookID) else { return .stopped }
        let stop = ImportCancellation()
        textRereads.scansBeingRead[bookID] = stop
        let endHold = beginHold("Reading a scan again") // l10n: no (a background task's name, in the system's diagnostics only)
        defer {
            textRereads.scansBeingRead[bookID] = nil
            endHold()
        }
        let stamp = FileStamp(of: book.bookFileURL)
        let made = await OffMainWork.run(on: .global(qos: .utility)) {
            ImportCancellation.$current.withValue(stop) {
                Result { try access.read(book.bookFileURL) { try MarkdownCacheService.newReading(of: book) } }
            }
        }
        guard !stop.isCancelled else { return .stopped }
        do {
            let (reading, report) = try made.get()
            guard let book = await beginReadingScan(bookID) else { return .stopped }
            defer { textRereads.end(bookID) }
            // It may have been closed while other work ended, and Redo Text Extraction may have read it.
            guard !stop.isCancelled, PageReaderVersions.offersBetterReading(of: book) else { return .stopped }
            if report.pdf?.leavesTextsToChoose == true {
                try await OffMainWork.runThrowing { try HeldTextReadings.keep(reading, home: book.home) }
                // None is asked when the text was edited meanwhile.
                if let question = await poorerPagesQuestion(about: bookID, access: access) { return .lessText(question) }
            } else if await write(.betterPages, of: reading, report: report, into: book, access: access).isEmpty {
                return .ended(TextEncodingWording.readAgainAnnouncement(bookTitle: book.title, readingDescription: nil, keptCopy: nil))
            }
            return .ended(TextEncodingWording.failedRefusal(bookTitle: book.title, reason: nil))
        } catch is HeldTextReading.Outdated {
            return .ended(TextEncodingWording.failedRefusal(bookTitle: book.title, reason: nil))
        } catch {
            MarkdownCacheService.logGenerationFailure(error, for: book)
            // A file that is refused today as it is would be refused at every opening.
            if RereadFailure(error, reading: book, stampedBefore: stamp, access: access).isLasting {
                await leaveScan(bookID, access: access)
            }
            return .ended(TextEncodingWording.failedRefusal(bookTitle: book.title, reason: error.localizedDescription))
        }
    }

    /// Stops the scan `bookID` being read again, whose last reader closed.
    func stopReadingScan(_ bookID: UUID) {
        textRereads.scansBeingRead[bookID]?.cancel()
    }

    // MARK: Pages That Came Back With Less Text (B225)

    /// What to ask about the scans whose new reading waits for the listener
    /// (`HeldTextReadings`); nil when none waits.
    /// - Parameter bookID: The one book to ask about, as its reader opens; nil for the whole library.
    func poorerPagesQuestion(about bookID: UUID? = nil, access: MaintenanceFileAccess = .live) async -> PoorerPagesQuestion? {
        let books = bookID.map { id in bookByID(id).map { [$0] } ?? [] } ?? library.books
        return await OffMainWork.run(on: .global(qos: .utility)) { HeldTextReadings.question(about: books, access: access) }
    }

    /// Gives the scans of `question` the text the listener chose, or none, and
    /// forgets their readings. A scan that keeps its text isn't offered the
    /// same reading again as it opens (`leaveScan(_:access:)`).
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
            guard scan.home == home, let book = await beginReadingScan(scan.bookID) else { continue }
            defer { textRereads.end(scan.bookID) }
            // Wait for any newer redo first, even for Change Nothing. The ID alone names both readings.
            guard let text else {
                let discarded = await OffMainWork.run {
                    guard scan.stillWaits else { return false }
                    HeldTextReadings.remove(scan.bookID, home: book.home)
                    return true
                }
                if discarded { await markScanLeft(book, access: access) }
                continue
            }
            let reading = await OffMainWork.run {
                scan.stillWaits ? HeldTextReadings.reading(of: book.id, home: book.home) : nil
            }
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
                // A write that a book's move or removal undid has no failure of its own to tell.
                let isUnwritten = update.summary == nil && skips.count == 0 && held.books.isEmpty
                return (update, TextCachesLeft(
                    inCloud: skips.count, heldByEdits: held.books.count, unread: isUnwritten ? [book.title] : []
                ))
            }
        }
        applyTextCacheUpdate(update, atOnce: true)
        return left
    }
}
