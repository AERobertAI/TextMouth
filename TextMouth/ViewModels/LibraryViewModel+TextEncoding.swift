import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Reading a Book Again in Another Encoding or Other Braille File Characters (encodingchoice, braillecodes)

/// What a re-read of a book's text decides, once the listener has confirmed
/// it in Book Settings (`LibraryViewModel.readTextAgain(bookID:choosing:access:)`):
/// how the book's file is read from now on. A text book's choice is its
/// encoding (encodingchoice); a BRF or BRL braille book's is its braille
/// file characters, the code its file writes its cells in (braillecodes).
/// The re-read is one and the same for both, but for what this decides.
enum TextRereadChoice: Hashable, Sendable {
    /// A plain-text, Markdown, or HTML book's file read in the encoding the
    /// option names, or automatically, as an import reads it.
    case textEncoding(TextEncodingOption)
    /// A BRF or BRL braille book's file read with the braille file
    /// characters of this code.
    case brailleFileCode(BrailleFileCode)
    /// A braille book's file read with this braille table, the braille code
    /// its cells are translated to print by (`Book.brailleTable`, FMT21).
    case brailleTable(BrailleTable)
    /// A braille book's file read with these braille file characters and
    /// this braille table together, one re-read for both: what Replace
    /// Existing carries to a copy of the same file when the listener chose
    /// both for the old copy in Book Settings.
    case brailleFileCodeAndTable(BrailleFileCode, BrailleTable)
    /// An HTML book's or a web archive's page read in this reading: reader
    /// mode's article alone, or the whole page (`HTMLReading`, FR67).
    case htmlReading(HTMLReading)
    /// A book's file read with its tables read this way (`TableReading`): as
    /// "Say column names before cells" now says (FR58, FR25,
    /// `LibraryViewModel.followColumnNamesSwitch`), or the reading another of
    /// the listener's devices gave the book (`BookSharedValues.tableReading`),
    /// where that switch was turned, or where Redo Text Extraction read its
    /// tables with commas (B26). No choice of Book Settings'.
    case tableReading(TableReading)
    /// A document's file read with its own choices of headers and footers,
    /// comments and slide numbers (`MarginReading`, DR15, DR16), as the
    /// Documents switches now say
    /// (`LibraryViewModel.followDocumentSwitches`), or as they did on another
    /// of the listener's devices. No choice of Book Settings'.
    case marginReading(MarginReading)
    /// A book added from a web address read again from this file, the
    /// changed copy its address now gives, which first takes the place of
    /// the book's own file (FR69): a reload of a book a reader has open,
    /// which shows the new text at its place moved, as it does after any
    /// re-read. No choice of Book Settings': Reload from Web asks for it
    /// (`LibraryViewModel.reloadFromWeb`). How the book is read stays as it
    /// is, but for tables read before B26: like Replace Existing's copy, the
    /// new one is read with commas between their cells (B92).
    case reloadedFile(URL)

    /// The file a reload puts in the place of the book's own, or nil for
    /// every other re-read.
    var reloadedFile: URL? {
        if case .reloadedFile(let file) = self { return file }
        return nil
    }

    /// Whether `book` is of the kind this choice reads again, whether or not Book Settings offers
    /// it there: what a choice another device made needs (FU25). A text encoding fits any book read
    /// through the text file decoder; the braille choices fit as they are offered.
    func fits(_ book: Book) -> Bool {
        if case .textEncoding = self { return book.format.usesTextFileDecoder && !book.isFeedItem }
        // Any book with a text cache may hold a table, and some formats' tables may name their columns.
        // A protected book keeps no text to rewrite (FR41):
        // its re-read refuses, as every re-read of one does, without a look at its file here.
        if case .tableReading(let reading) = self {
            return !book.format.isAudio && !book.isFeedItem && (reading == .commas || book.format.mayNameColumns)
        }
        // Sync can deliver a reading for a previous copy of this book.
        // Never save an option the current format cannot apply.
        if case .marginReading(let reading) = self {
            let supported = book.format.margins
            return !book.isFeedItem && supported != .neither && reading.intersection(supported) == reading
        }
        return isOffered(to: book)
    }

    /// Whether Book Settings offers `book` a choice of this kind: its
    /// Text Encoding pop-up (`Book.offersTextEncodingChoice`), its braille
    /// file characters (`Book.offersBrailleFileCodeChoice`), or its braille
    /// code (`Book.offersBrailleTableChoice`).
    func isOffered(to book: Book) -> Bool {
        switch self {
        case .textEncoding: return book.offersTextEncodingChoice
        case .brailleFileCode: return book.offersBrailleFileCodeChoice
        case .brailleTable: return book.offersBrailleTableChoice
        case .brailleFileCodeAndTable: return book.offersBrailleFileCodeChoice && book.offersBrailleTableChoice
        case .htmlReading: return book.offersHTMLReadingChoice
        // Book Settings offers no choice of how tables or margins are read.
        case .tableReading, .marginReading: return false
        case .reloadedFile: return book.offersWebReload && book.reloadsInPlace
        }
    }

    /// Whether this re-read leaves `book` as it is when its text is the
    /// listener's own, where any other keeps that text beside the new one: the
    /// column names of its tables and a document's margins follow a switch,
    /// here or on another device (FR58, FR25, DR15, DR16), which nobody turned
    /// to have an edit of this book replaced.
    func leavesEditedText(of book: Book) -> Bool {
        switch self {
        case .tableReading(let reading):
            return book.format.isSpreadsheet || reading == .columnNames || book.tableReading == .columnNames
        case .marginReading: return true
        case .textEncoding, .brailleFileCode, .brailleTable, .brailleFileCodeAndTable, .htmlReading, .reloadedFile: return false
        }
    }

    /// The tag that begins the debug log's lines of a re-read of this kind,
    /// its own line and a line naming a file it could not put back.
    var logTag: String {
        switch self {
        case .textEncoding: return LibraryViewModel.textEncodingChangedLogTag
        case .brailleFileCode, .brailleFileCodeAndTable: return LibraryViewModel.brailleFileCodeChangedLogTag
        case .brailleTable: return LibraryViewModel.brailleTableChangedLogTag
        case .htmlReading: return LibraryViewModel.htmlReadingChangedLogTag
        case .tableReading: return LibraryViewModel.tableReadingChangedLogTag
        case .marginReading: return LibraryViewModel.marginReadingChangedLogTag
        case .reloadedFile: return LibraryViewModel.webReloadedLogTag
        }
    }
}

/// The work a book is marked as being read again for
/// (`TextRereads.begin(_:for:)`), so the sentence that says why something
/// waits names the work under way.
enum TextRereadWork: Equatable, Sendable {
    /// A text book read again in another encoding (Book Settings' Text
    /// Encoding pop-up).
    case encoding
    /// A BRF or BRL braille book read again with other braille file
    /// characters (the Braille File Characters pop-up).
    case brailleFileCode
    /// A braille book read again with another braille code (the Braille
    /// Code pop-up).
    case brailleCode
    /// A new copy taking the place of the book (Replace Existing), made
    /// ready off the main actor, which may read it again in the old copy's
    /// reading.
    case replacement
    /// An HTML book read again in another reading (Book Settings'
    /// Reading pop-up), or a book reloaded from its web address (FR67).
    case webPage
    /// A book read again with another table reading
    /// (`TextRereadChoice.tableReading`, B26, FR58).
    case tableReading
    /// A document read again with more or less of its margins
    /// (`TextRereadChoice.marginReading`, DR15, DR16).
    case marginReading
    /// A text book taking the text a person edited on another of their
    /// devices (FU26, `LibraryViewModel.syncReconcileEditedTexts`), or
    /// writing its own edit to travel.
    case travelingEdit
    /// A scan whose pages were read again, taking the text the listener chose
    /// (`LibraryViewModel.settle(_:with:access:)`, B225).
    case scannedPages
    /// A book's file being rewritten without its password (FU09,
    /// `LibraryViewModel.removePassword(of:)`).
    case passwordRemoval
    /// A new password or a different password for the library copy.
    case passwordChange

    /// The work a re-read of `choice` is.
    init(_ choice: TextRereadChoice) {
        switch choice {
        case .textEncoding: self = .encoding
        case .brailleFileCode: self = .brailleFileCode
        case .brailleTable, .brailleFileCodeAndTable: self = .brailleCode
        case .htmlReading, .reloadedFile: self = .webPage
        case .tableReading: self = .tableReading
        case .marginReading: self = .marginReading
        }
    }

    /// Why what would rewrite the text of the book titled `bookTitle` waits
    /// while this work is under way, in full.
    func refusal(bookTitle: String) -> String {
        switch self {
        case .encoding: return TextEncodingWording.readingAgainRefusal(bookTitle: bookTitle)
        case .brailleFileCode: return BrailleFileCodeWording.readingAgainRefusal(bookTitle: bookTitle)
        case .brailleCode: return BrailleCodeWording.readingAgainRefusal(bookTitle: bookTitle)
        case .replacement: return DuplicateCopyWording.replacingRefusal(bookTitle: bookTitle)
        case .webPage: return HTMLReadingWording.readingAgainRefusal(bookTitle: bookTitle)
        // The web page's sentence names no reading ("is reading “…” again"), so it says these too.
        case .tableReading, .marginReading, .scannedPages: return HTMLReadingWording.readingAgainRefusal(bookTitle: bookTitle)
        case .travelingEdit: return SyncWording.takingEditedTextRefusal(bookTitle: bookTitle)
        case .passwordRemoval: return ProtectionWording.removingRefusal(bookTitle: bookTitle)
        case .passwordChange: return ProtectionWording.changing
        }
    }
}

/// What the work of reading a book's text again, off the main actor, came
/// to (`LibraryViewModel.rereadText(of:as:access:isOpenInReader:)`).
enum TextReread: Sendable {
    /// The text was read again and committed: what the book's package now
    /// records, with the new text for an open reader; what the book is read
    /// in now, in words for VoiceOver (the encoding's description, or the
    /// braille file characters' name), or nil when that could not be learnt;
    /// and the copy kept of text TextMouth did not write, if any.
    case readAgain(TextCacheUpdate, reading: String?, keptCopy: URL?)
    /// Nothing changed, for the reason given, in full. `lasts` when what the
    /// book holds is why, and would be refused again as it is: its own file
    /// (`RereadFailure.isLasting`), or text the listener edited.
    /// `hasNoColumnNames` when the book was to say its tables' column names,
    /// and none of them declares any (`MarkdownCacheService.NoColumnNames`).
    case refused(String, lasts: Bool = false, hasNoColumnNames: Bool = false)
}

extension LibraryViewModel {

    // MARK: Refusals

    /// Why the text of `book` can't be read again now, in full, or nil when
    /// it can, asked for either choice, another encoding or other braille
    /// file characters (`TextRereadChoice`), as far as the library can tell
    /// without looking at the book's files, which are looked at as it is
    /// read (`rereadText(of:as:access:isOpenInReader:)`): a file only in the
    /// cloud, bytes not valid in the encoding chosen, or a file not braille
    /// in the characters chosen.
    ///
    /// - Another operation holds the library's storage work (a folder edit
    ///   moving books, Rebuild Directory, a data-directory move, a switch of
    ///   libraries): the re-read would write into packages moving under it.
    ///   Replace Existing waits for the same (`replacementRefusal(of:)`), in
    ///   the same words (`StorageBusyError`).
    /// - The library's text is being read again (the launch batch, Redo Text
    ///   Extraction), which may be rewriting this very book.
    /// - The book is being read again already, from Book Settings in the
    ///   library or in a reader (`readingAgainRefusal(of:)`).
    /// - The book is being exported: the export would write the old text or
    ///   the new, whichever it read. Of the uses Replace Existing waits for
    ///   (`FeedBookUse`), it is the one a text book can have but for a
    ///   reader, which shows the new text instead.
    ///
    /// A book being edited with Edit Text is not refused: its session stops
    /// for the re-read, as it does for Replace Existing
    /// (`readTextAgain(bookID:choosing:access:)`, review of October 24,
    /// finding 6).
    func textEncodingChangeRefusal(of book: Book) -> String? {
        if let refusal = textRewriteRefusal(of: book.id) {
            return refusal
        }
        if BookExportModel.booksBeingExported.contains(book.id) {
            return TextEncodingWording.exportingRefusal(bookTitle: book.title)
        }
        return nil
    }

    /// The first three of those refusals, which taking a password off waits
    /// for too (`removePassword(of:)`). An export doesn't stand in its way:
    /// it reads on from the file or the plain form it has open.
    func textRewriteRefusal(of bookID: UUID) -> String? {
        if let held = StorageBoundary.shared.heldFor {
            return StorageBusyError(reason: held).errorDescription
        }
        return isExtracting ? TextEncodingWording.extractionRefusal : readingAgainRefusal(of: bookID)
    }

    /// Why text can't be rewritten now because TextMouth is reading a book's
    /// text again in another encoding or with other braille file characters
    /// (`booksBeingReadAgain`), in full, in the words of the re-read under
    /// way: the book `bookID`'s, or, when nil, any book's, as Redo Text
    /// Extraction asks, since it rewrites every book's text. Nil when no such
    /// re-read is under way. A second re-read of the book, Edit Text, Redo Text
    /// Extraction, and Replace Existing (`replacementRefusal(of:)`) all ask
    /// here, so each waits in the same words, and none leaves content.md
    /// from one run beside the record of another (review of October 24,
    /// finding 3); so does the launch's text batch, which leaves such a book
    /// alone (`extractMissingContentCaches(access:then:)`), and a reader's
    /// load, which waits for its re-read (`ReaderViewModel.beginReadingForLoad()`).
    func readingAgainRefusal(of bookID: UUID? = nil) -> String? {
        guard !booksBeingReadAgain.isEmpty else { return nil }
        let busy = library.books.first { book in
            booksBeingReadAgain.contains(book.id) && (bookID == nil || book.id == bookID)
        }
        // The work that marked the book names itself (a replacement, a
        // braille code's re-read, ...). A book marked without one (the set
        // assigned directly) is worded by its format: a braille book's by its
        // braille file characters, any other book's by its encoding.
        return busy.map { book in
            let work = textRereads.works[book.id] ?? (book.format == .braille ? .brailleFileCode : .encoding)
            return work.refusal(bookTitle: book.title)
        }
    }

    // MARK: Reading Again

    /// Reads the text of the book `bookID` again from its file as `choice`
    /// says, once the listener has confirmed it in Book Settings: a text
    /// book's in one encoding, which the book records as chosen, or
    /// automatically, as an import reads a file, which records the guess, if
    /// it made one, and that the listener chose Automatic (encodingchoice); a
    /// BRF or BRL braille book's with other braille file characters, which
    /// the book records by their code's id (braillecodes). It is one re-read
    /// for both: only whether the book offers the choice, how the choice is
    /// checked against the file, and what the commit records, the debug log
    /// says, and VoiceOver hears differ by the choice.
    ///
    /// It is the one-book form of what Redo Text Extraction does
    /// (`MarkdownCacheService.generateReportedCacheAnalyzeAndStamp`, then
    /// `LibraryPersistenceService.saveContentAnalysis`), with its
    /// protections: the book's places move with the text (T06); a reader
    /// that has the book open shows the new text, its cursor following its
    /// words (ST01); and nothing is downloaded. Text TextMouth did not write
    /// (an Edit Text change, or a save no edit took) is kept beside the new
    /// text first, as Replace Existing keeps it, and VoiceOver hears where;
    /// a spreadsheet's column names and a document's margins never replace it
    /// at all (`TextRereadChoice.leavesEditedText(of:)`).
    /// The analysis and the choice (the encoding, or the braille file
    /// characters) go into the book's record in one write, before the row
    /// takes them.
    ///
    /// A book being edited with Edit Text has its session paused first, an
    /// edit saved and not yet checked being taken
    /// (`BookTextEditor.pauseEditing(of:)`): the session watches the
    /// content.md the re-read replaces, and would take the new reading for
    /// an edit. A re-read that goes ahead ends it, as Replace Existing ends
    /// one, keeping its text beside the new reading, and VoiceOver hears
    /// that Edit Text has stopped (review of October 24, finding 6); one
    /// that changes nothing begins it again (`resumeEditing(of:)`), so the
    /// listener's later saves are still taken.
    ///
    /// Nothing changes, and why is returned, when the book is not offered
    /// such a choice (`TextRereadChoice.isOffered(to:)`), when it is busy
    /// (`textEncodingChangeRefusal(of:)`), when a file it reads is only in
    /// the cloud, when its bytes are not valid in the encoding chosen, which
    /// is read strictly (`TextFileDecoder.EncodingPolicy.chosen(_:)`), or
    /// its pages are not braille in the characters chosen
    /// (`BrailleBookReader.requireReadable(_:as:)`), when the text TextMouth
    /// did not write cannot be kept, and when the reading fails.
    /// - Returns: `.success` with what VoiceOver was told, or `.failure`
    ///   with why nothing changed, which Book Settings shows and
    ///   announces.
    /// - Parameter quietly: true when nobody chose it in Book Settings: a sync carries out a
    ///   choice made on another of the listener's devices (FU25), or the library's spreadsheets or
    ///   documents follow their switches, which says once what all of them came to (FR58). The choice then needs
    ///   only a book of its kind, since a book that arrived by sync has no source file here for Book
    ///   Settings to offer the encoding by, and nothing is said aloud, unless a sync replaced text
    ///   edited here: then the listener hears where it was kept (`SyncWording.replacedEditedText`).
    /// - Parameter notingLastingRefusal: Called before a failure returns when what the book holds is why, and
    ///   would be refused again as it is (`TextReread.refused`), for a caller that would otherwise try again by
    ///   itself.
    /// - Parameter notingNoColumnNames: Called, before that, when that is that its tables have no column names.
    func readTextAgain(
        bookID: UUID,
        choosing choice: TextRereadChoice,
        quietly: Bool = false,
        access: MaintenanceFileAccess = .live,
        notingNoColumnNames: () -> Void = {},
        notingLastingRefusal: () -> Void = {}
    ) async -> OperationOutcome {
        guard let book = bookByID(bookID) else {
            return .failure(TextEncodingWording.bookGoneRefusal)
        }
        // Book Settings offers no such choice for such a book; refused all the same.
        guard choice.isOffered(to: book) || (quietly && choice.fits(book)) else {
            return .failure(TextEncodingWording.failedRefusal(bookTitle: book.title, reason: nil))
        }
        if let refusal = textEncodingChangeRefusal(of: book) {
            return .failure(refusal)
        }
        // A book that ended TextMouth as it was read is read again only for a listener who asks for it (B298).
        guard !quietly || !ReadingNotes.closedTextMouth(book) else {
            return .failure(TextEncodingWording.failedRefusal(bookTitle: book.title, reason: nil))
        }
        // The book is busy until its row has the new reading: whatever would
        // rewrite its text meanwhile waits (`readingAgainRefusal(of:)`).
        textRereads.begin(bookID, for: TextRereadWork(choice))
        defer { textRereads.end(bookID) }
        // Edit Text's session pauses, an editor made only for a session
        // there is, as Replace Existing makes one.
        let editor = textEditSessions.isEditing(bookID) ? bookTextEditor() : nil
        let wasEditing = await editor?.pauseEditing(of: book) ?? false
        // The row as the pause left it, with any edit it took.
        guard let current = bookByID(bookID) else {
            return .failure(TextEncodingWording.bookGoneRefusal)
        }
        // Asked from the work's thread at the commit: the activity mirrors
        // the books open in readers (`openBookIDs`) behind a lock, as the
        // batch asks it.
        let activity = audioEditActivity
        let isOpenInReader: @Sendable (UUID) -> Bool = { activity.isOpenInReader($0) }
        let reread = await OffMainWork.run {
            Self.rereadText(of: current, as: choice, access: access, isOpenInReader: isOpenInReader)
        }
        // A temporary book that was deleted meanwhile (FR131) has no use for it, and nobody hears of it.
        guard !home.isGivenUp else { return .failure("") }
        switch reread {
        case let .refused(reason, lasts, hasNoColumnNames):
            if wasEditing, let editor {
                await editor.resumeEditing(of: current)
            }
            if hasNoColumnNames { notingNoColumnNames() }
            if lasts { notingLastingRefusal() }
            return .failure(reason)
        case let .readAgain(update, reading, keptCopy):
            applyTextCacheUpdate(update, atOnce: true)
            // The debug log's lines say what the record now decides, in the
            // choice's own words.
            for line in Self.rereadLogLines(title: book.diagnosticTitle, choice: choice, update: update, keptCopy: keptCopy) {
                DiagnosticLog.event(.storage, line)
            }
            // A reload says what it came to itself, once, with these clauses
            // after its own sentence (`reloadInPlace`).
            if choice.reloadedFile != nil {
                var clauses: [String] = []
                if keptCopy != nil { clauses.append(KeptCopyWording.kept) }
                if wasEditing { clauses.append(BookTextEditWording.stoppedBookReadAgain(bookTitle: book.title)) }
                return .success(clauses.isEmpty ? nil : SentenceWording.joined(clauses))
            }
            let announcement = TextEncodingWording.readAgainAnnouncement(
                bookTitle: book.title, readingDescription: reading, keptCopy: keptCopy, stoppedEditing: wasEditing
            )
            if !quietly {
                VoiceOverAnnouncer.announce(announcement)
            } else if keptCopy != nil {
                // Nobody asked for it here, but text edited here was replaced: the listener hears where it was kept.
                VoiceOverAnnouncer.announce(SyncWording.replacedEditedText(bookTitle: book.title))
            }
            return .success(announcement)
        }
    }

    /// The work of `readTextAgain(bookID:choosing:access:)` off the main
    /// actor, for `book` as the library held it: every file checked to be on
    /// this Mac; the choice checked against the file before anything is
    /// written (the bytes read strictly in the encoding chosen, or the pages
    /// read with the braille file characters chosen); the text TextMouth did
    /// not write kept; the file read again, with its places moved; and the
    /// analysis committed with what the choice decides (the encoding and who
    /// decided it, or the braille file characters), in one write of the
    /// book's record.
    ///
    /// It is one piece of storage work, from the first read to the commit
    /// (`StorageBoundary.perform`, whose work started inside it, such as the
    /// rebuild's own, is part of it): a folder edit or a data-directory move
    /// that begins meanwhile waits for it to end, so the book's package
    /// never moves between content.md's write and the record's commit
    /// (review of October 24, finding 2).
    nonisolated static func rereadText(
        of book: Book,
        as choice: TextRereadChoice,
        access: MaintenanceFileAccess,
        isOpenInReader: @escaping @Sendable (UUID) -> Bool
    ) -> TextReread {
        let notDownloaded = TextReread.refused(LibraryCloudWording.notDownloaded(titles: [book.title]))
        return StorageBoundary.shared.perform(.textExtraction) { _ in
            // Its paths in the data directory in use now, should a move have
            // published while the work waited to begin.
            let book = StorageBoundary.shared.rebasedToCurrent(book)
            if let refusal = access.missingFileRefusal(of: book) {
                // A file that nothing is to bring back stays refused, judged as a failed reading of it is (FR58): the
                // column names' pass would otherwise try the book again at every launch.
                let missing = RereadFailure(CocoaError(.fileReadNoSuchFile), reading: book, stampedBefore: nil, access: access)
                return .refused(refusal, lasts: missing.isLasting)
            }
            // The file as it is before it is read, which a failure is judged by.
            let stamp = FileStamp(of: book.bookFileURL)
            do {
                return try access.read(book.bookFileURL) { try ReadingNotes.whileReading(book) {
                    try rereadFiles(of: book, as: choice, access: access, isOpenInReader: isOpenInReader)
                } }
            } catch where DatalessFiles.isDownloadRefusal(error) {
                return notDownloaded
            } catch let kept as EditedTextKept {
                return .refused(kept.localizedDescription, lasts: true)
            } catch is MarkdownCacheService.NoColumnNames {
                return .refused(
                    TextEncodingWording.failedRefusal(bookTitle: book.title, reason: nil), lasts: true, hasNoColumnNames: true
                )
            } catch is UnwrittenTextNotKept {
                return .refused(TextEncodingWording.editNotKeptRefusal(bookTitle: book.title))
            } catch is CommitDropped {
                return .refused(TextEncodingWording.failedRefusal(bookTitle: book.title, reason: nil))
            } catch is RereadJournal.NotBegun {
                // What the book holds could not be kept through a stop, so nothing was replaced.
                return .refused(TextEncodingWording.failedRefusal(bookTitle: book.title, reason: nil))
            } catch is RereadJournal.Stopped {
                // A test's stop, worded as any failure: the test reads the files, not this.
                return .refused(TextEncodingWording.failedRefusal(bookTitle: book.title, reason: nil))
            } catch {
                return .refused(
                    TextEncodingWording.failedRefusal(bookTitle: book.title, reason: error.localizedDescription),
                    lasts: RereadFailure(error, reading: book, stampedBefore: stamp, access: access).isLasting
                )
            }
        }
    }

    /// The reads and writes of `rereadText(of:as:access:isOpenInReader:)`,
    /// with dataless files left in the cloud.
    ///
    /// content.md is put back as it was, its bytes and its dates, when
    /// anything fails once it is replaced, as a transcript's install puts
    /// back what it wrote (`PackageFileBeforeInstall`): the record then still
    /// describes it, so no later load takes the new reading for text changed
    /// by hand, and the refusal's "left the book as it was" is true. Putting
    /// back is simpler than committing the record first, since the record's
    /// fingerprint of content.md is only known once content.md is written.
    /// contentIndex.json is put back the same way when the commit wrote it
    /// before bookInfo.json failed (`BookInfo.saveRecord(to:)` writes the
    /// index first), so the package keeps a text and an index that match
    /// (review of October 25, item 4).
    ///
    /// A stop, where nothing more runs (iOS ending the app once it left the
    /// screen, a power cut), is covered by a journal of both files as they
    /// were, on disk from before content.md is replaced until the record is
    /// written (`RereadJournal`). Launch undoes an interrupted write only
    /// while the book still holds that text, preserving a later save.
    /// - Throws: why the book was not read again; `CommitDropped` when the
    ///   record took nothing (`LibraryPersistenceService.saveContentAnalysis`).
    private nonisolated static func rereadFiles(
        of book: Book,
        as choice: TextRereadChoice,
        access: MaintenanceFileAccess,
        isOpenInReader: @Sendable (UUID) -> Bool
    ) throws -> TextReread {
        // 1. The choice checked against the file before anything is written,
        // then set on the book to be read again, as its row will hold it.
        // The read decides (`decidingEncoding`), so it reads as this book
        // says, never as the decision the record holds, which it replaces.
        var updated = book
        var chosen: TextEncodingRecord?
        var decidesEncoding = true
        switch choice {
        case .textEncoding(let option):
            // The encoding chosen, read strictly; Automatic sets none, and
            // the read guesses as an import does.
            if option != .automatic {
                guard let validated = try validatedChoice(of: option, for: book) else {
                    return .refused(
                        TextEncodingWording.notValidRefusal(bookTitle: book.title, encoding: TextEncodingChoices.name(of: option)),
                        lasts: true
                    )
                }
                chosen = validated
            }
            updated.textEncodingRecord = chosen ?? .unrecorded
        case .brailleFileCode(let code):
            if let refusal = try settingBrailleFileCode(code, on: &updated, of: book) { return refusal }
        case .brailleTable(let table):
            settingBrailleTable(table, on: &updated)
        case .brailleFileCodeAndTable(let code, let table):
            // One re-read for both: the file checked in the code chosen, then
            // both set on the book to be read again.
            if let refusal = try settingBrailleFileCode(code, on: &updated, of: book) { return refusal }
            settingBrailleTable(table, on: &updated)
        case .htmlReading(let reading):
            // Nothing to check beforehand: a page in which reader mode finds
            // no article is read whole, and Book Settings says so.
            updated.htmlReading = reading
        case .tableReading(let reading):
            // Nothing to check beforehand: a file with no table reads as it did.
            updated.tableReading = reading
            // A web page or a text file stays in the encoding on record,
            // which a row may have lost, and is never guessed at again.
            decidesEncoding = book.format.isSpreadsheet
        case .marginReading(let reading):
            // Nor here: a document without any of them reads as it did.
            updated.marginReading = reading
        case .reloadedFile:
            // The reload already weighed the copy against the book (`weigh`).
            break
        }
        // 2. Text TextMouth did not write: left alone where the choice was
        // not made for this book, or kept beside the new text, the copies
        // already there noted first.
        let leavesEditedText = choice.leavesEditedText(of: book)
        if leavesEditedText, try hasEditedText(book, access: access) {
            return .refused(BookTextEditWording.keptOnReRead(bookTitle: book.title), lasts: true)
        }
        let copiesBefore = Set(keptTextCopies(of: book))
        let keptCopy = leavesEditedText ? nil : try keptUnwrittenText(of: book, access: access)
        // A reload's copy takes the place of the book's file now, the old
        // file kept aside until the commit, and put back when anything below
        // fails or refuses, so the book is then as it was (FR69).
        let reloaded = try choice.reloadedFile.map { try ReloadedBookFile.install($0, inPlaceOf: book.bookFileURL) }
        // 3. Like a batch, keep both files and the intended digest just before
        // the atomic write. A test's stop leaves the journal for the next launch.
        let write = MarkdownCacheService.BatchWrite(
            access: access, requiresJournal: true, leavesEditedText: leavesEditedText,
            isForColumnNames: choice == .tableReading(.columnNames) && !book.format.isSpreadsheet,
            isWebReload: reloaded != nil
        )
        var journalStays = false
        var saved = false
        defer {
            if !journalStays { write.finish(book, committed: saved) }
        }
        let generated: MarkdownCacheService.GeneratedCache
        do {
            guard let made = try MarkdownCacheService.generateReportedCacheAnalyzeAndStamp(
                for: &updated, replacingEditedText: !leavesEditedText, decidingEncoding: decidesEncoding,
                adoptingTableCommas: choice.reloadedFile != nil, batch: write
            ) else {
                reloaded?.putBack()
                return .refused(TextEncodingWording.failedRefusal(bookTitle: book.title, reason: nil))
            }
            generated = made
        } catch {
            reloaded?.putBack()
            throw error
        }
        if RereadJournal.stops(at: .textWritten) {
            journalStays = true
            throw RereadJournal.Stopped()
        }
        do {
            // What the record takes as decided, with the analysis: the
            // encoding and who decided it, or the braille file characters.
            let decidedEncoding: TextEncodingRecord?
            let decidedCode: String?
            let decidedTable: LibraryPersistenceService.BrailleTableDecision?
            var decidedReading: HTMLReading?
            var decidedMargins: MarginReading?
            switch choice {
            case .textEncoding:
                // Automatic records its guess, if it made one, and that the
                // listener chose Automatic, so no older choice in the record
                // comes back in place of nothing (`TextEncodingSource`).
                let record = chosen ?? TextEncodingRecord(identifier: updated.textEncoding, source: .automatic)
                updated.textEncodingRecord = record
                decidedEncoding = record
                // The text holds the page as the row has it read, which Replace Existing may have just set.
                decidedReading = updated.htmlReading
                decidedCode = nil
                decidedTable = nil
            case .brailleFileCode(let code):
                decidedEncoding = nil
                decidedCode = code.id
                decidedTable = nil
            case .brailleTable(let table):
                // The table and the version it was read under, as the
                // reading above recorded them on the book.
                decidedEncoding = nil
                decidedCode = nil
                decidedTable = .init(table: table.id, version: updated.brailleTableVersion)
            case .brailleFileCodeAndTable(let code, let table):
                // Both, in the one write.
                decidedEncoding = nil
                decidedCode = code.id
                decidedTable = .init(table: table.id, version: updated.brailleTableVersion)
            case .htmlReading(let reading):
                decidedEncoding = nil
                decidedCode = nil
                decidedTable = nil
                decidedReading = reading
            case .marginReading(let reading):
                decidedEncoding = nil
                decidedCode = nil
                decidedTable = nil
                decidedMargins = reading
            case .tableReading, .reloadedFile:
                decidedEncoding = nil
                decidedCode = nil
                decidedTable = nil
            }
            // A file that went to the cloud meanwhile may have been read in
            // part, so nothing is committed from it.
            try access.requireOnThisMac(book, reading: .all)
            guard let committed = try LibraryPersistenceService.saveContentAnalysis(
                for: updated,
                index: generated.content.contentIndex,
                cacheFormatVersion: MarkdownCacheService.currentCacheVersion,
                movedPlaces: generated.movedPlaces,
                pageReaderVersion: .some(generated.pageReaderVersion),
                textEncoding: decidedEncoding,
                brailleFileCode: decidedCode,
                brailleTable: decidedTable,
                htmlReading: decidedReading,
                // How the new text's tables are read (B26): the reading
                // chosen, or the one the read wrote, which the generation
                // recorded on the book (`generateReportedCacheAnalyzeAndStamp`).
                tableReading: updated.tableReading,
                marginReading: decidedMargins
            ) else { throw CommitDropped() }
            saved = true
            if RereadJournal.stops(at: .committed) {
                journalStays = true
                throw RereadJournal.Stopped()
            }
            // Which readers have the book open is asked now, at the commit,
            // as the batch asks it (`updateTextCache`): a reader opened while
            // the book was read is given the new text too, so its checkpoints
            // never write the old text's places.
            let textForOpenReader = isOpenInReader(book.id)
                ? TextForOpenReader(content: generated.content, movedPlaces: generated.movedPlaces)
                : nil
            let update = TextCacheUpdate(
                summary: ContentAnalysisSummary(committed: committed, movedPlaces: generated.movedPlaces),
                textForOpenReader: textForOpenReader
            )
            // The copy VoiceOver hears of is the one kept last, which holds
            // the newest text: a save made after the copy above, which the
            // rebuild kept as a second (review of October 25, item 5).
            let lastKept = keptTextCopies(of: book).last { !copiesBefore.contains($0) } ?? keptCopy
            // What it is read in now, in words, for VoiceOver to say: the
            // encoding as the book's record and file now say it, nil when
            // that can't be learnt; or the braille file characters' name.
            let reading: String?
            switch choice {
            case .textEncoding:
                if case .known(let encoding) = TextEncodingReading.current(of: committed, access: access) {
                    reading = encoding.description
                } else {
                    reading = nil
                }
            case .brailleFileCode(let code):
                reading = code.name
            case .brailleTable(let table):
                reading = BrailleTableCatalog.description(ofTableID: table.id)
            case .brailleFileCodeAndTable(let code, let table):
                reading = "\(code.name), \(BrailleTableCatalog.description(ofTableID: table.id))"
            case .htmlReading(let chosen):
                reading = HTMLReadingWording.name(of: chosen)
            case .tableReading, .marginReading, .reloadedFile:
                reading = nil
            }
            // The commit stands: the file the reload replaced goes.
            reloaded?.finish()
            return .readAgain(update, reading: reading, keptCopy: lastKept)
        } catch let stopped as RereadJournal.Stopped {
            // A test's stop: nothing is put back, as when the app is ended.
            throw stopped
        } catch {
            // The deferred finish restores the text and index if they still hold our write.
            reloaded?.putBack()
            throw error
        }
    }

    /// Sets the braille file characters `code` on `updated`, the book to be
    /// read again, after checking that the file's pages read with them: the
    /// refusal is the reader's own sentence, and any other error passes on,
    /// as the encoding's does. The code is set by its id, North American
    /// Braille ASCII's included, never nil, so the record's decision stands
    /// over a row that lags behind it (`BrailleFileCodeRecord.standing(row:recorded:)`).
    /// - Returns: the refusal when the file is not braille in `code`, else nil.
    private nonisolated static func settingBrailleFileCode(
        _ code: BrailleFileCode, on updated: inout Book, of book: Book
    ) throws -> TextReread? {
        do {
            try BrailleBookReader.requireReadable(book.bookFileURL, as: code)
        } catch let error as BrailleFileError {
            return .refused(
                BrailleFileCodeWording.notReadableRefusal(bookTitle: book.title, codeName: code.name, reason: error.localizedDescription),
                lasts: ReaderRefusal.isLasting(error)
            )
        }
        updated.brailleFileCode = code.id
        return nil
    }

    /// Sets the braille table `table` on `updated`, the book to be read
    /// again, as an import sets it: its stored value, and the liblouis
    /// version of this Mac's tables for one of them
    /// (`BrailleTableCatalog.versionToRecord(forTable:)`), so the reading
    /// checks that the Mac's tables are the ones it was made with. Nothing
    /// is checked beforehand: any braille translates to print in any table,
    /// and a table that cannot be used (one a macOS update removed) fails the
    /// reading, before anything is written.
    private nonisolated static func settingBrailleTable(_ table: BrailleTable, on updated: inout Book) {
        updated.brailleTable = table.id
        updated.brailleTableVersion = BrailleTableCatalog.versionToRecord(forTable: table.id)
        // A choice replaces a guess for good (brfguess): the table is the
        // listener's now, whichever table it is, the guessed one included.
        updated.brailleTableOrigin = nil
    }

    /// The record a choice of `option` gives `book`: the first identifier of
    /// the option's name whose encoding reads every byte of the book's file
    /// (`TextEncodingChoices.identifiers(of:)`), as chosen; nil when none
    /// does. Reads the file, and writes nothing.
    /// - Throws: why the file could not be read; bytes not valid in an
    ///   encoding only send it on to the next.
    private nonisolated static func validatedChoice(of option: TextEncodingOption, for book: Book) throws -> TextEncodingRecord? {
        for identifier in TextEncodingChoices.identifiers(of: option) {
            do {
                _ = try TextFileDecoder.readDecodedText(at: book.bookFileURL, format: book.format, policy: .chosen(identifier))
                return TextEncodingRecord(identifier: identifier, source: .chosen)
            } catch TextEncodingError.invalidForChosenEncoding {
                continue
            }
        }
        return nil
    }

    /// A switch leaves both a recorded edit and an editor's unacknowledged
    /// save alone. After a stop the package record can be ahead of the row.
    nonisolated static func hasEditedText(_ book: Book, access: MaintenanceFileAccess) throws -> Bool {
        if BookTextEditSessions.recordedEdit(of: book, access: access) != nil { return true }
        return try unwrittenText(of: book, access: access) != nil
    }

    /// Keeps the text `book`'s content.md holds beside it before the re-read
    /// replaces it, when TextMouth did not write it: an Edit Text change, or
    /// a save no edit took, as Replace Existing keeps it
    /// (`DuplicateReplacement.holdsUnwrittenText(_:of:hasher:)`). The copy is
    /// named as Edit Text names the copies it keeps
    /// (`BookTextEditSessions.keepCopy(of:bytes:)`), and the rebuild that
    /// follows finds it and keeps no second one. Nil when there is no such
    /// text, or no content.md.
    /// - Throws: `UnwrittenTextNotKept` when it could not be kept, so the
    ///   book is not read again over it.
    private nonisolated static func keptUnwrittenText(of book: Book, access: MaintenanceFileAccess) throws -> URL? {
        guard let bytes = try unwrittenText(of: book, access: access) else { return nil }
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        guard let copy = BookTextEditSessions.keepCopy(of: cacheURL, bytes: bytes) else { throw UnwrittenTextNotKept() }
        return copy
    }

    /// The copies kept beside `book`'s content.md of text TextMouth did not
    /// write, oldest first (`LibraryIndexQuarantine.existingCopies`).
    private nonisolated static func keptTextCopies(of book: Book) -> [URL] {
        LibraryIndexQuarantine.existingCopies(
            of: MarkdownCacheService.cacheURL(for: book), marker: TextMouthPaths.keptTextCopyMarker,
            source: book.bookFileURL.lastPathComponent
        )
    }

    /// The bytes of `book`'s content.md when they hold text TextMouth did not
    /// write, which a re-read keeps beside the new reading: an Edit Text
    /// change, or a save no edit took
    /// (`DuplicateReplacement.holdsUnwrittenText(_:of:hasher:)`). Nil when
    /// there is no such text, or no content.md. Read through `access`, so a
    /// content.md only in the cloud is never downloaded for it; the
    /// confirmation asks it too, to say whether a copy will be kept
    /// (`rereadPreflight(of:access:)`).
    /// - Throws: why content.md could not be read.
    nonisolated static func unwrittenText(of book: Book, access: MaintenanceFileAccess) throws -> Data? {
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        guard FileStamp(of: cacheURL) != nil else { return nil }
        let bytes = try access.read(cacheURL) { try Data(contentsOf: cacheURL) }
        return DuplicateReplacement.holdsUnwrittenText(bytes, of: book, hasher: access.hasher) ? bytes : nil
    }

    /// The debug log's lines for the book titled `title` read again as
    /// `choice` says, which `update` committed and which kept `keptCopy` of
    /// text TextMouth did not write: a text book's
    /// (`textEncodingLogLine(title:record:keptCopy:)`, none when the commit
    /// recorded no encoding), or a braille book's, one for its braille file
    /// characters (`brailleFileCodeLogLine(title:code:keptCopy:)`) and one
    /// for its table (`brailleTableLogLine(title:table:keptCopy:)`), both
    /// when both were chosen, the kept copy named in the first. One place
    /// for the re-read of Book Settings and the one Replace Existing
    /// makes of the new copy (`DuplicateReplacement`).
    nonisolated static func rereadLogLines(
        title: String, choice: TextRereadChoice, update: TextCacheUpdate, keptCopy: URL?
    ) -> [String] {
        switch choice {
        case .textEncoding:
            return update.summary.map { [textEncodingLogLine(title: title, record: $0.textEncodingRecord, keptCopy: keptCopy)] } ?? []
        case .brailleFileCode(let code):
            return [brailleFileCodeLogLine(title: title, code: code, keptCopy: keptCopy)]
        case .brailleTable(let table):
            return [brailleTableLogLine(title: title, table: table, keptCopy: keptCopy)]
        case .brailleFileCodeAndTable(let code, let table):
            return [
                brailleFileCodeLogLine(title: title, code: code, keptCopy: keptCopy),
                brailleTableLogLine(title: title, table: table, keptCopy: nil),
            ]
        case .htmlReading(let reading):
            return ["\(htmlReadingChangedLogTag): \(title): read again as \(reading.rawValue)" + keptCopyClause(keptCopy)]
        case .tableReading(let reading):
            return ["\(tableReadingChangedLogTag): \(title): read again with its tables' \(reading.rawValue)" + keptCopyClause(keptCopy)]
        case .marginReading(let reading):
            return ["\(marginReadingChangedLogTag): \(title): read again with \(reading.rawValue)" + keptCopyClause(keptCopy)] // l10n: no (debug log text)
        case .reloadedFile:
            return ["\(webReloadedLogTag): \(title): the changed copy took its file's place, in an open reader" + keptCopyClause(keptCopy)] // l10n: no (debug log text)
        }
    }

    /// The debug log's line for a book read again in another encoding: the
    /// title, the encoding it records and who decided it, and where text
    /// TextMouth did not write was kept, as
    /// `TEXT_ENCODING_CHANGED: Ledger: read again as koi8-r, chosen`.
    nonisolated static func textEncodingLogLine(title: String, record: TextEncodingRecord, keptCopy: URL?) -> String {
        var line = "\(textEncodingChangedLogTag): \(title): "
        switch (record.identifier, record.source) {
        case (let identifier?, .chosen):
            line += "read again as \(identifier), chosen"
        case (let identifier?, _):
            line += "read again automatically, as \(identifier), guessed"
        case (nil, _):
            line += "read again automatically, with no encoding to record"
        }
        return line + keptCopyClause(keptCopy)
    }

    /// The tag that begins the log line of a book read again in another
    /// encoding.
    nonisolated static let textEncodingChangedLogTag = "TEXT_ENCODING_CHANGED"

    /// The debug log's line for a braille book read again with other braille
    /// file characters (braillecodes): the title, the id of the code it
    /// records, and where text TextMouth did not write was kept, as
    /// `BRAILLE_FILE_CODE_CHANGED: Ledger: read again with ascii-eurobraille`.
    nonisolated static func brailleFileCodeLogLine(title: String, code: BrailleFileCode, keptCopy: URL?) -> String {
        "\(brailleFileCodeChangedLogTag): \(title): read again with \(code.id)" + keptCopyClause(keptCopy)
    }

    /// The tag that begins the log line of a braille book read again with
    /// other braille file characters.
    nonisolated static let brailleFileCodeChangedLogTag = "BRAILLE_FILE_CODE_CHANGED"

    /// The debug log's line for a braille book read again with another
    /// braille table (its braille code): the title, the stored value of the
    /// table it records, and where text TextMouth did not write was kept, as
    /// `BRAILLE_TABLE_CHANGED: Ledger: read again with en-ueb-g1.ctb`.
    nonisolated static func brailleTableLogLine(title: String, table: BrailleTable, keptCopy: URL?) -> String {
        "\(brailleTableChangedLogTag): \(title): read again with \(table.id)" + keptCopyClause(keptCopy)
    }

    /// The tag that begins the log line of a braille book read again with
    /// another braille table.
    nonisolated static let brailleTableChangedLogTag = "BRAILLE_TABLE_CHANGED"

    /// The tag that begins the log line of an HTML book read again in
    /// another reading (FR67), as
    /// `HTML_READING_CHANGED: Ledger: read again as article`.
    nonisolated static let htmlReadingChangedLogTag = "HTML_READING_CHANGED"

    /// The tag that begins the log line of a book read again with another
    /// table reading (B26, FR58), as
    /// `TABLE_READING_CHANGED: Ledger: read again with its tables'
    /// columnNames`, or of a spreadsheet that couldn't be, with why.
    nonisolated static let tableReadingChangedLogTag = "TABLE_READING_CHANGED"

    /// The tag that begins the log line of a document read again with more or
    /// less of its margins (DR15, DR16), as `MARGIN_READING_CHANGED: Ledger:
    /// read again with headersAndFooters`, or of one that couldn't be, with
    /// why.
    nonisolated static let marginReadingChangedLogTag = "MARGIN_READING_CHANGED"

    /// What a re-read's log line ends with: where text TextMouth did not
    /// write was kept, by the copy's name, as "; its earlier text was kept as
    /// content.md.edited-20261024T120000Z", or nothing when none was.
    private nonisolated static func keptCopyClause(_ keptCopy: URL?) -> String {
        keptCopy.map { "; its earlier text was kept as \($0.lastPathComponent)" } ?? "" // l10n: no (debug-log text)
    }
}

/// Why a book was not read again: the text TextMouth did not write could not
/// be kept beside the new reading.
private struct UnwrittenTextNotKept: Error {}

/// Why a book was not read again: its record took nothing, as when its file
/// was replaced or moved meanwhile, so content.md is put back.
private struct CommitDropped: Error {}

// MARK: - Re-reads Under Way

/// The books whose text is being read again, in another encoding, with
/// other braille file characters, or with another braille code, or whose
/// copy is being replaced by a new one, app-wide: from the listener's
/// confirmation until the library row has the new reading
/// (`LibraryViewModel.readTextAgain(bookID:choosing:access:)`, which marks
/// them through `LibraryViewModel.booksBeingReadAgain`). What would rewrite
/// such a book's text waits for its re-read
/// (`LibraryViewModel.readingAgainRefusal(of:)`), and so does a quit
/// (`quitWork()`): a re-read stopped between content.md's write and its
/// record's would leave the new reading beside the old record, which the
/// next launch takes for an edit saved while TextMouth was closed (review
/// of October 25, item 1).
@MainActor
final class TextRereads {
    /// The app's re-reads, which its library model marks and its quit waits for.
    static let shared = TextRereads()

    /// The longest a quit waits for the re-reads under way: one takes about
    /// a second for a long book, and past this TextMouth quits anyway.
    static let longestQuitWait: Duration = .seconds(10)

    /// The name of the hold that keeps the iPhone app running while a book
    /// is read again.
    nonisolated static let holdName = "Reading a book again" // l10n: no (a background task's name, in the system's diagnostics only)

    /// Begins work the system must let finish should the app leave the
    /// screen, and returns what ends it (`PhoneLifeCycle.beginHold`): the
    /// iPhone's form of the Mac's wait at Quit (`quitWork()`), since iOS may
    /// suspend an app that leaves the screen and then end it without a word.
    /// A re-read holds the app from its first book to its last, so leaving
    /// TextMouth mid-read lets the book's text and its record both be
    /// written. The device stays awake meanwhile (`LibraryWorkPower`).
    var beginHold: @MainActor (_ name: String) -> (@MainActor () -> Void) = { _ in {} }

    /// What ends the hold of the re-reads under way, or nil when none runs.
    private var endHold: (@MainActor () -> Void)?

    /// The books being read again.
    var bookIDs: Set<UUID> = [] {
        didSet {
            begun &+= bookIDs.subtracting(oldValue).count
            holdWhileReadingAgain()
            // The work of a book that is no longer being read again is forgotten.
            if works.keys.contains(where: { !bookIDs.contains($0) }) {
                works = works.keepingEntries { bookIDs.contains($0.key) }
            }
            resumeWaitersWhoMayGoOn()
        }
    }

    /// What each book in `bookIDs` is being read again for, when the work
    /// that marked it said (`begin(_:for:)`): the busy sentence names it
    /// (`LibraryViewModel.readingAgainRefusal(of:)`). A book marked without
    /// (`bookIDs` set directly) has none, and is worded by its format.
    private(set) var works: [UUID: TextRereadWork] = [:]

    /// Marks the book `bookID` as being read again for `work`.
    func begin(_ bookID: UUID, for work: TextRereadWork) {
        works[bookID] = work
        bookIDs.insert(bookID)
    }

    /// Marks the book `bookID` as no longer being read again.
    func end(_ bookID: UUID) {
        bookIDs.remove(bookID)
    }

    /// What stops each scan being read again beside its text, by its book
    /// (`LibraryViewModel.readScanAgain(_:access:)`, FU98). Nothing waits for
    /// such a reading, a quit no more than an edit: it writes nothing until it
    /// is whole, and only then is its book marked.
    var scansBeingRead: [UUID: ImportCancellation] = [:]

    /// How many re-reads have begun, so a reader of a book's text can tell
    /// whether one began, and maybe ended, while it read (`BookTextEditor`).
    private(set) var begun = 0

    /// Those waiting for a re-read to end, each with the book it waits for,
    /// or nil for every book (`ended(_:)`).
    private var waiters: [(bookID: UUID?, continuation: CheckedContinuation<Void, Never>)] = []

    /// Whether the book `bookID` is being read again, or, when nil, any book.
    func isReadingAgain(_ bookID: UUID? = nil) -> Bool {
        bookID.map(bookIDs.contains) ?? !bookIDs.isEmpty
    }

    /// Returns once the book `bookID` is no longer being read again, or,
    /// when nil, once no book is: at once when that is so already.
    func ended(_ bookID: UUID? = nil) async {
        guard isReadingAgain(bookID) else { return }
        await withCheckedContinuation { waiters.append((bookID, $0)) }
    }

    /// The re-reads as work a quit waits for (`QuitHold`): while any runs,
    /// until every one has ended, for at most `longestWait`.
    func quitWork(longestWait: Duration = TextRereads.longestQuitWait) -> QuitHold.Work {
        QuitHold.Work(
            isRunning: { self.isReadingAgain() },
            end: { await self.ended() },
            longestWait: longestWait,
            kind: "text re-reads",
            finishing: {
                if self.works.values.contains(.passwordRemoval) { return ProtectionWording.removingQuitWork }
                if self.works.values.contains(.passwordChange) { return ProtectionWording.changingQuitWork }
                // One whole phrase for each count, as a plural string, that is
                // true of every other kind of re-read (`TextRereadWork`).
                let count = self.bookIDs.count
                // Translators: Follows "TextMouth is finishing up before it quits:". Lowercase start. %lld: book count.
                return InterfaceText.line("textRereads.quitWork", "reading the text of \(number: count) books again")
            }
        )
    }

    /// Keeps one hold (`beginHold`) from the first book being read again
    /// until none is, however many are read at once.
    private func holdWhileReadingAgain() {
        if bookIDs.isEmpty {
            endHold?()
            endHold = nil
        } else if endHold == nil {
            endHold = beginHold(Self.holdName)
        }
    }

    /// Lets each waiter whose book is no longer being read again go on.
    private func resumeWaitersWhoMayGoOn() {
        let ready = waiters.filter { !isReadingAgain($0.bookID) }
        guard !ready.isEmpty else { return }
        waiters.removeAll { !isReadingAgain($0.bookID) }
        for waiter in ready {
            waiter.continuation.resume()
        }
    }
}
