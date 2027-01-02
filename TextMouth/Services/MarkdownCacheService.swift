import Foundation
import os
import SwiftSoup
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

extension ExtractionReport {
    /// Add may keep recovered words with a warning. A reload must refuse
    /// them before publishing a package or rewriting an open book's cache,
    /// unless `held`, the library's copy, lacks the same. The publisher's file
    /// then never had it, and the book would never be updated again (B515).
    /// - Parameter file: The file `held` was read from, where a reload in
    ///   place has already put another under its name.
    func requireCompleteForReload(of held: Book? = nil, readFrom file: URL? = nil) throws {
        guard !isComplete else { return }
        if let held, MarkdownCacheService.lacksTheSame(held, readFrom: file ?? held.bookFileURL, as: self) { return }
        throw LibraryEditFailure(message: message)
    }
}

/// Manages cached Markdown content files (content.md) inside .tmb packages.
/// All non-audio book formats are converted to Markdown at import time and stored
/// in the .tmb bundle. The reader loads from this cache instead of re-parsing
/// the original file on every open.
enum MarkdownCacheService {

    /// Current semantic version of the extracted Markdown. Bump this when source
    /// extraction or the stored representation changes. Changes confined to
    /// reading-text/index derivation should bump BookContentIndex.currentVersion
    /// instead, so existing Markdown can be reindexed without source conversion.
    /// Older versions (or nil) regenerate through startup maintenance.
    /// Uses semantic versioning: major.minor.patch
    /// 3.0.5: EPUB page lists, landmarks, and hidden content no longer become
    /// headings or speech; a navigation annotation never enters a heading or
    /// begins a line (which hid that line's words); named anchors add no "[]";
    /// and a heading with a line break stays one heading.
    /// 3.0.6: plain-text books are stored as literal Markdown, so text that
    /// looks like Markdown or HTML is read as written and matches the direct
    /// parser; and DAISY 2.02 inline fragments are read in full, where caches
    /// written earlier kept only a fragment's first child element's text.
    /// 3.0.7: HTML text (HTML, EPUB, DAISY 2.02) is literal Markdown keeping block, row, and cell boundaries and code lines.
    static let currentCacheVersion: String = "3.0.7"

    /// Whether a cache stamped `stored` is older than `current`
    /// (`SemanticVersion.isOutdated(stored:current:)`), and so is extracted
    /// again.
    static func isCacheOutdated(stored: String?, current: String = currentCacheVersion) -> Bool {
        SemanticVersion.isOutdated(stored: stored, current: current)
    }

    /// EPUB extraction already produces reading chapters to resolve heading
    /// coordinates. Keep those results until indexing instead of parsing the
    /// newly written Markdown a second time. Other formats supply Markdown only.
    /// `report` names the chapters the source could not supply; formats that
    /// do not report omissions leave it empty. A document that names its own
    /// title and author, as a document reader's does in the head of its HTML,
    /// gives them in `title` and `author`, read from the one conversion that
    /// made the Markdown; every other format leaves them nil. A PDF and
    /// pictures of which a page keeps its earlier text say so in
    /// `pageRunFailed` (PG16); every other format, and a run that succeeded, leaves it false.
    /// A text file read in a guessed encoding (FMT16) names it in
    /// `guessedEncoding`, by its identifier, for the book to record.
    private struct ExtractedCache {
        var markdown: String
        /// A fresh write and the launch comparison must predict identical bytes.
        var storedMarkdown: String { Equation.storedText(from: markdown) }
        /// This reading's own text of every page, when `markdown` keeps the
        /// text the book had on some (B225); nil when the two are the same.
        var wholeMarkdown: String? = nil
        var chapters: [Chapter]? = nil
        var report = ExtractionReport()
        var title: String? = nil
        var author: String? = nil
        var pageRunFailed = false
        var guessedEncoding: String? = nil
        /// How the content.md reads its tables (`GeneratedCache.tableReading`).
        var tableReading: TableReading? = nil
        /// For a spreadsheet read another way than its text on disk, the
        /// extraction that kept its rows both ways (FR58).
        var sheet: TableExtraction? = nil
    }

    /// What one successful cache generation produced: the book's reading
    /// content, indexed, and the report of chapters its source could not
    /// supply, kept beside the content so a reader can later say what is
    /// missing from it.
    struct GeneratedCache {
        var content: DocumentContent
        var report: ExtractionReport
        /// The book's saved places, moved from its old text to the one just
        /// written (T06's branch D); nil when nothing needed moving. The copy
        /// of the old text stays until the book's record holds them, so the
        /// caller commits them (`MovedPlaces.discardSnapshot()` after).
        var movedPlaces: MovedPlaces? = nil
        /// The title and author the source document names, nil for a format
        /// that names none (everything but the document readers' formats) and for a
        /// document that names none.
        var title: String? = nil
        var author: String? = nil
        /// The version of the page reader that wrote this content.md
        /// (`PageReaderVersions`, PG09): the format's current one, since a
        /// generation always writes pages, noting a failure when the run for
        /// them failed (`PageReaderVersions.stamp(for:pageRunFailed:previous:)`,
        /// PG16); nil for a format without pages.
        var pageReaderVersion: String? = nil
        /// The encoding a text file's bytes were guessed to be in (FMT16),
        /// by its identifier in `TextEncodingCatalog`, for the book to
        /// record (`Book.textEncoding`); nil for a generation that guessed
        /// nothing: any rebuild of an existing book, any other format, and
        /// bytes that named their encoding or that Windows-1252 reads well.
        var guessedEncoding: String? = nil
        /// How the content.md just written read its tables (B26): `.commas`
        /// when it begins with the marker, as a generation that read a table
        /// with commas writes it, for the book to record
        /// (`Book.tableReading`), and what a spreadsheet records, whose
        /// content.md has no mark of it (FR58); nil when it read none so.
        var tableReading: TableReading? = nil
    }

    /// A batch or a Book Settings re-read owns one write until the package record accepts the new analysis.
    /// Take the backup only after extraction, just before the write, so a refused file
    /// costs no backup and a save made during a long extraction is kept.
    final class BatchWrite {
        private var journal: RereadJournal?
        private var previous: (text: PackageFileBeforeInstall, index: PackageFileBeforeInstall)?
        /// Our write, once it is in place: the stamp it left, and when it replaced an edit that travels by sync, if it did.
        private var written: (stamp: FileStamp?, droppedAt: Date?)?
        /// Which file we installed, including its inode and status-change time.
        private var textIdentity: ContentFileIdentity?
        /// What the book's Edit Text session, if one is open, knew of its files before our write.
        private var baseline: BookTextBaseline?
        private let access: MaintenanceFileAccess

        /// Book Settings must keep both files or refuse the re-read.
        private let requiresJournal: Bool
        /// A change of a library switch or printed PDF must leave a hand
        /// edit in place, including one saved during extraction or synced.
        fileprivate let leavesEditedText: Bool
        /// Describe Pictures alone can add to a saved edit, after checking
        /// the same bytes it used to identify the surviving references.
        private let expectedEdit: String?
        /// Whether the book is read again only to say its tables' column names
        /// (FR25), so a text without any to say stays as it is.
        fileprivate let isForColumnNames: Bool
        /// The book's earlier file, which a web reload has put aside. The old
        /// text and index stay untouched when the new file lacks more of its text.
        fileprivate let reloadedFrom: URL?
        /// A print upgrade must keep each marked word or leave the old text alone.
        fileprivate let checksPDFPlaces: Bool

        /// Redo may deliberately replace a dataless cache without downloading it (FR02).
        init(
            access: MaintenanceFileAccess, requiresJournal: Bool = false, leavesEditedText: Bool = false,
            isForColumnNames: Bool = false, expectedEdit: String? = nil, checksPDFPlaces: Bool = false,
            reloadedFrom: URL? = nil
        ) {
            self.access = access
            self.reloadedFrom = reloadedFrom
            self.checksPDFPlaces = checksPDFPlaces
            let protect = leavesEditedText || expectedEdit != nil || checksPDFPlaces
            self.leavesEditedText = protect
            self.requiresJournal = requiresJournal || protect
            self.expectedEdit = expectedEdit
            self.isForColumnNames = isForColumnNames
        }

        /// Back up the text at the point of replacement, with the digest the index will use.
        fileprivate func begin(_ book: Book, cache: URL, digest: String, unrecordedDigest: String? = nil) throws {
            if access.isInCloud(cache) {
                if requiresJournal { throw RereadJournal.NotBegun() }
                return
            }
            let text = PackageFileBeforeInstall(cache)
            if leavesEditedText {
                // Test the very bytes being journaled. The earlier check
                // predates extraction, and a record can be ahead of its row.
                guard BookTextEditSessions.recordedEditDigest(of: book, access: access) == expectedEdit,
                      expectedEdit == nil || text.keptBytes != nil else {
                    throw EditedTextKept(bookTitle: book.title)
                }
                if let bytes = text.keptBytes {
                    guard let wanted = book.pictureTextDigest(edit: expectedEdit, access: access) ?? unrecordedDigest,
                          wanted == access.hasher.digestOfData(bytes) else {
                        throw EditedTextKept(bookTitle: book.title)
                    }
                }
            }
            let index = PackageFileBeforeInstall(TextMouthPaths.contentIndexPath(in: book.tmbDirectory))
            do {
                journal = try RereadJournal.begin(for: book, text: text, index: index, batchDigest: digest)
            } catch where requiresJournal {
                // Book Settings gives a refusal without a path. Batches report
                // the original error themselves through TEXT_CACHE_FAILED.
                let failure = error as NSError
                DiagnosticLog.event(
                    .storage, "\(RereadJournal.logTag): \(book.diagnosticTitle): not begun, error \(failure.code) in \(failure.domain)"
                )
                throw RereadJournal.NotBegun()
            }
            previous = (text, index)
            baseline = BookTextEditSessions.shared.baseline(of: book.id)
        }

        /// A verified write may not leave a place at its old offset in a different
        /// text. Finish the move before the write, while we still have both
        /// texts. A missing cache or a failed snapshot waits for a retry.
        fileprivate func movePlaces(
            of book: Book, from snapshot: PlaceSnapshot?, to content: DocumentContent, writing bytes: Data
        ) throws -> MovedPlaces? {
            guard book.holdsPlacesToMove, previous?.text.keptBytes != bytes else { return nil }
            guard let snapshot else { throw RereadJournal.NotBegun() }
            if checksPDFPlaces {
                return try snapshot.movingPrintedPDFPlaces(to: content, isFeedItem: book.isFeedItem)
            }
            do {
                return try snapshot.movingPlaces(to: content, episode: book.feedLink)
            } catch {
                throw RereadJournal.NotBegun()
            }
        }

        /// A save during the copies for the journal and the places also
        /// belongs to the listener. Check again just before the atomic write.
        fileprivate func checkForLateSave(of book: Book) throws {
            guard leavesEditedText else { return }
            guard !BookTextEditSessions.shared.isEditing(book.id), previous?.text.isAsItWas == true else {
                throw EditedTextKept(bookTitle: book.title)
            }
        }

        /// Even a save during the exchange wins. This checks the file
        /// actually displaced against the bytes the journal kept, and
        /// returns the staged file's own stamp for the index and rollback.
        fileprivate func installVerifiedText(_ bytes: Data, of book: Book) throws -> FileStamp {
            guard leavesEditedText, let text = previous?.text, text.isKept,
                  let stamp = try TranscriptStore.installText(bytes, replacing: text.keptFile, for: book, at: text.url)
            else { throw EditedTextKept(bookTitle: book.title) }
            return stamp
        }

        /// Our text is `book`'s now. The sync drop waits until the record is durable.
        fileprivate func didWrite(_ stamp: FileStamp?, of book: Book, dropsEdit: Bool) {
            textIdentity = previous.flatMap { ContentFileIdentity(of: $0.text.url) }
            written = (stamp, dropsEdit ? EditedTextTravel.time(in: book.tmbDirectory) : nil)
        }

        /// End the journal on every normal exit. Restore only files that still hold
        /// our write, leaving an intervening save by the user's editor alone.
        func finish(_ book: Book, committed: Bool) {
            if committed {
                // Dated by the write, so that an edit saved since is the newer one on every device.
                if let droppedAt = written?.droppedAt {
                    EditedTextTravel.noteDropped(in: book.tmbDirectory, at: droppedAt)
                }
            } else if let previous, let written {
                // An editor can replace the file and preserve even a
                // nanosecond stamp. Undo only the bytes we journaled.
                var textStamp = written.stamp
                if let digest = journal?.record.batchDigest, let stamp = textStamp,
                   PackageFileBeforeInstall.regularFileStamp(previous.text.url) == stamp {
                    guard let bytes = try? SavedFile.readWithoutDownloading(previous.text.url) else { return }
                    if access.hasher.digestOfData(bytes) != digest { textStamp = nil }
                }
                // A refused commit may never have touched the index. Check
                // which text it describes before undoing a journaled write.
                let indexStamp: FileStamp?
                if let journal {
                    indexStamp = journal.writtenIndexStamp(at: previous.index.url, for: written.stamp)
                } else {
                    indexStamp = FileStamp(of: previous.index.url)
                }
                // Hashing a long text or reading its index can take time. A
                // second writer may have saved even these same bytes and
                // supplied their own index while we were checking them.
                let ours = textIdentity != nil && ContentFileIdentity(of: previous.text.url) == textIdentity
                if !ours { textStamp = nil }
                PackageFileBeforeInstall.putBack(
                    [(previous.text, textStamp), (previous.index, ours ? indexStamp : nil)],
                    of: book, after: "the cache update", logTag: RereadJournal.logTag // l10n: no (debug log)
                )
                if previous.text.isAsItWas {
                    // The session was told of our text, and goes by the old one again.
                    if let old = previous.text.keptBytes {
                        let before = baseline.flatMap { files in
                            files.source.map { TextCacheFingerprint(source: $0, cache: files.cache) }
                        }
                        BookTextEditSessions.shared.textRebuilt(book, writing: old, fingerprint: before)
                    }
                } else {
                    // If the disk filled up or went away, then or as we wrote, leave the backup
                    // for launch recovery. A newer save by the editor supersedes the journal.
                    let current = FileStamp(of: previous.text.url)
                    if written.stamp == nil || current == nil || current == textStamp { return }
                }
            }
            journal?.finish()
        }
    }

    /// Shorten only text we wrote ourselves. The checked exchange protects
    /// a save made during the comparison. The batch journal protects both
    /// files through a failed commit or a stop before bookInfo.json is saved.
    static func shortenForEditing(
        _ book: Book, upTo limit: Int, sessions: BookTextEditSessions, access: MaintenanceFileAccess
    ) -> ContentAnalysisSummary? {
        let url = cacheURL(for: book)
        guard BookTextEditSessions.canEditText(of: book, isTranscribed: false), book.editedText == nil,
              !sessions.isEditing(book.id), access.fileInCloud(of: book, reading: [.record, .textCache]) == nil,
              // A scan waiting for a decision is tied to the present digest.
              !MaintenanceFileAccess.hasItem(at: HeldTextReadings.file(of: book.id, home: book.home)) else { return nil }
        do {
            let record = try access.read(TextMouthPaths.bookInfoPath(in: book.tmbDirectory)) {
                try StoredBookRecord.read(from: book.tmbDirectory).info
            }
            guard record.metadata.bookID == book.id, record.state.editedText == nil,
                  let old = record.state.textCacheFingerprint, let size = FileStamp(of: url)?.byteCount, size <= limit,
                  let file = try access.read(url, { try PackageFileBeforeInstall(checkingTextAt: url).keptFile }),
                  access.hasher.digestOfData(file.bytes) == old.cache.digest,
                  let text = ContentMarkdown.exactText(of: file.bytes),
                  // In a Markdown book the spelling of a note, even one
                  // still being written, belongs to its author (FMT66).
                  book.format != .markdown || !text.contains("[^") else { return nil }
            let shorter = MarkdownLiteral.forEditing(text, tables: record.metadata.tableReading) { difference in
                DiagnosticLog.event(.storage, "TEXT_EDIT_KEPT: \(book.diagnosticTitle): different \(difference)")
            }
            guard shorter.utf8.count < file.bytes.count else { return nil }

            let bytes = Data(shorter.utf8), digest = access.hasher.digestOfData(bytes)
            let batch = BatchWrite(access: access, leavesEditedText: true)
            var saved = false, stopped = false
            defer { if !stopped { batch.finish(book, committed: saved) } }
            try batch.begin(book, cache: url, digest: digest)
            try batch.checkForLateSave(of: book)
            guard !sessions.isEditing(book.id), let stamp = try TranscriptStore.installText(bytes, replacing: file, for: book) else {
                DiagnosticLog.event(.storage, "TEXT_EDIT_KEPT: \(book.diagnosticTitle): text changed while opening")
                return nil
            }
            batch.didWrite(stamp, of: book, dropsEdit: false)
            stopped = RereadJournal.stops(at: .textWritten)
            guard !stopped else { return nil }
            let cache = FileFingerprint(stamp: stamp, digest: digest)
            guard let committed = try LibraryPersistenceService.saveCacheSpelling(cache, of: book, replacing: old) else {
                DiagnosticLog.event(.storage, "TEXT_EDIT_KEPT: \(book.diagnosticTitle): record did not accept the new fingerprint")
                return nil
            }
            saved = true
            return ContentAnalysisSummary(committed: committed)
        } catch {
            DiagnosticLog.event(.storage, "TEXT_EDIT_KEPT: \(book.diagnosticTitle): \(failureReason(error))")
            return nil
        }
    }

    // MARK: - Cache Generation

    /// Generate the cache and its reading content together, with the book's
    /// places moved to the new text, treating any failure as no cache.
    /// Chapters the source could not supply are still recorded in the debug
    /// log (see `generateReportedCacheContent`).
    static func generateCacheContent(for book: Book) -> GeneratedCache? {
        do {
            return try generateReportedCacheContent(for: book)
        } catch {
            logGenerationFailure(error, for: book)
            return nil
        }
    }

    /// Generate the cache and its reading content together, with the report
    /// of chapters the source could not supply. Index construction reuses
    /// EPUB's prepared chapters and performs only one Markdown pass for other
    /// formats. No result escapes until the atomic cache write succeeds.
    ///
    /// Every generation path (import, startup maintenance, Redo Text
    /// Extraction, legacy migration, and the reader's regeneration) passes
    /// through here, so each one writes a report with omissions to the debug
    /// log as a single `<FORMAT>_INCOMPLETE_CONTENT: <title>: <message>` line.
    /// Only an import presents it to the reader (see `FileImportService`).
    ///
    /// Each one also fingerprints the source and the content.md it writes
    /// (TODO T07), so the index returned carries what a later load checks
    /// the cache against. The source is fingerprinted before extraction
    /// reads it: one replaced meanwhile then differs from its fingerprint
    /// next time, instead of being recorded as the one this cache came from.
    /// Each one also removes the reading text this Mac kept for the book
    /// (`ReadingTextCache`), which the old content.md gave.
    /// While the book's text is being edited in the user's editor (FR05),
    /// what the user saved in content.md is kept beside it before anything
    /// replaces it, and an edit not taken is never replaced at all
    /// (`BookTextEditSessions.permitTextRebuild(of:writing:)`).
    /// A finished edit is protected too (B12): when the book records an edit
    /// taken (`Book.editedText`) and content.md still holds exactly that
    /// text, no generation replaces it unless `replacingEditedText` is set,
    /// which only Redo Text Extraction does. Otherwise it throws
    /// `EditedTextKept` before reading the source, and logs one
    /// `TEXT_EDIT_KEPT` line.
    /// Each one also copies the old content.md aside with the book's places
    /// and moves them to the new text (T06's branch D, `PlaceSnapshot`),
    /// returned in `movedPlaces` for the caller to commit with the book's
    /// analysis; the copy stays until the record holds them.
    /// `source` is what the text comes from: the book's file, or a reading of
    /// it made before (`TextSource`, B225, FU98).
    ///
    /// Every generation is storage work (TODO S04): a data-directory move
    /// waits for it, so its cache lands where it chose to write it, and one
    /// started during a move waits until the move has published. A book
    /// captured before a move is read and cached in the new data directory.
    /// - Returns: nil for a book with no text cache: an audio book, or one
    ///   without a package.
    /// - Throws: why no cache could be written. A cache written earlier is
    ///   left as it was, so a failed rebuild never empties a readable book.
    ///
    /// With `adoptingDocumentNames`, as an import of a file the user chose
    /// sets it, the title and author the document names (`GeneratedCache`)
    /// are the book's while its content is read, in place of the book's own
    /// (a file name at that point). A regeneration never sets it: the
    /// book's title and author may have been edited by hand.
    ///
    /// With `decidingEncoding`, the read decides the book's encoding, as an
    /// import of a file the user chose and a re-read in another encoding
    /// from Book Settings do (encodingchoice): the book is read as its
    /// own row says, whatever its package record holds, and a plain-text,
    /// Markdown, or HTML file of a row that records nothing (an import, or
    /// Automatic), whose bytes name no encoding, is read in the encoding
    /// `TextEncodingGuesser` finds, which the result names for the book to
    /// record (`GeneratedCache.guessedEncoding`, FMT16). Nothing else
    /// guesses or decides: any other read goes by the encoding that stands
    /// between the row and the record (`Book.recordedTextEncodingRecord()`),
    /// and a book that records none is read as it always was, so no rebuild
    /// or migration changes the text of a book already in the library.
    /// Such a read also reads a braille book's file in the braille file
    /// characters its row records (`Book.brailleFileCode`, braillecodes),
    /// which an import sets on the row before the read, and so will a
    /// re-read in other braille file characters; any other read goes by the
    /// code that stands between the row and the record
    /// (`Book.recordedBrailleFileCode()`).
    static func generateReportedCacheContent(
        for book: Book, from source: TextSource = .file, adoptingDocumentNames: Bool = false, replacingEditedText: Bool = false,
        decidingEncoding: Bool = false, adoptingTableCommas: Bool = false, batch: BatchWrite? = nil
    ) throws -> GeneratedCache? {
        guard !book.format.isAudio, !book.tmbDirectoryName.isEmpty else { return nil }
        // A book with a password gets no content.md, from any pass or command
        // (FR41): the launch re-reads, cache rebuilds, and Redo Text Extraction
        // all come through here, and leave it alone silently.
        guard !book.isPasswordProtected else { return nil }
        let boundary = StorageBoundary.shared
        return try boundary.perform(.textExtraction) { _ in
            try writeCache(
                for: boundary.rebasedToCurrent(book),
                from: source,
                adoptingDocumentNames: adoptingDocumentNames,
                replacingEditedText: replacingEditedText,
                decidingEncoding: decidingEncoding, adoptingTableCommas: adoptingTableCommas, batch: batch
            )
        }
    }

    /// What a generation takes a book's text from.
    enum TextSource: Sendable {
        /// The book's file, a scan's poorer pages keeping the text they have.
        case file
        /// An eBraille grade guess already walked the book's documents.
        /// Only the identical staged file can use those cells and pages.
        case gradedBraille(EBrailleReader.Structure, sourceDigest: String)
        /// The book's file, for the listener's own Redo Text Extraction: a scan
        /// some of whose pages have less text than before is not written, but
        /// thrown for the listener to decide (`PagesCameBackWithLess`, B225).
        case fileAskingFirst
        /// One text of a reading made before, whose pages `report` tells of.
        case reading(HeldTextReading, HeldTextReading.Text, report: ExtractionReport)
        /// A one-book re-read for Describe Pictures. On recognized pages
        /// it keeps the transcript, on every book it defers to a late edit.
        case pictureFile
        /// Only these numbered references survived in the text with this digest.
        case pictureEdit(digest: String, references: [Int: String])

        /// An edit is the input to the write and must remain an edit afterwards.
        var expectedEdit: String? {
            if case .pictureEdit(let digest, _) = self { return digest }
            return nil
        }

        /// Describe Pictures never grants the permission to replace an
        /// edit that the listener gives with Redo Text Extraction.
        var isAddingPictures: Bool {
            if case .pictureFile = self { return true }
            return expectedEdit != nil
        }
    }

    /// How a text file in `book` is read: for a read `decidingEncoding`, as
    /// the book's row says, by a guess when it records nothing; otherwise by
    /// the encoding that stands between the row and the package record
    /// (`Book.recordedTextEncodingRecord()`): in the encoding the listener
    /// chose, whatever the bytes say (encodingchoice); in the encoding
    /// guessed, when the bytes name none; or as it always was read, when
    /// nothing is recorded.
    private static func encodingPolicy(of book: Book, decidingEncoding: Bool = false) -> TextFileDecoder.EncodingPolicy {
        guard decidingEncoding else { return book.recordedTextEncodingRecord().policy }
        return book.textEncodingRecord.isEmpty ? .guess : book.textEncodingRecord.policy
    }

    /// The braille file characters a braille book's file is read in, by the
    /// code's id (braillecodes). A read `decidingEncoding` reads the code the
    /// book's row names, as the row says it: an import of a file the user
    /// chose sets it before the read, and so will a re-read in other braille
    /// file characters from Book Settings. Any other read takes the code
    /// that stands between the row and the package record, the record's for
    /// a row that lags behind a re-read or lost its own, and, for a BRF or
    /// BRL that records none, Unicode braille patterns when its bytes say so
    /// for certain (`Book.brailleFileCodeForReading()`, review finding 1).
    /// Nil reads North American Braille ASCII; every format but braille
    /// ignores it.
    private static func brailleFileCode(of book: Book, decidingEncoding: Bool) -> String? {
        decidingEncoding ? book.brailleFileCode : book.brailleFileCodeForReading()
    }

    /// The work of `generateReportedCacheContent(for:)` for a book with a
    /// package, whose paths are in the current data directory: extracts the
    /// source, writes content.md, and indexes and fingerprints the result.
    /// - Throws: `EditedTextKept` when `replacingEditedText` is false and
    ///   content.md holds the text of an edit the user made (B12); nothing
    ///   is read or written then. `PagesNotReadAgain` when the reading would
    ///   take a page's words away, `PagesCameBackWithLess` when the listener is
    ///   to say what becomes of it, `HeldTextReading.Outdated` for a
    ///   reading of another file or beside another text, and `NoColumnNames`
    ///   for a book read again only for them; nothing is written then.
    private static func writeCache(
        for book: Book, from source: TextSource, adoptingDocumentNames: Bool, replacingEditedText: Bool, decidingEncoding: Bool,
        adoptingTableCommas: Bool, batch: BatchWrite?
    ) throws -> GeneratedCache {
        // An automatic re-read never replaces the user's finished edit.
        if !replacingEditedText, BookTextEditSessions.holdsTakenEdit(book, access: BookTextEditSessions.shared.access) {
            BookTextEditSessions.logEditedTextKept(of: book)
            throw EditedTextKept(bookTitle: book.title)
        }
        let cachePath = cacheURL(for: book)
        // For a cache older than fingerprints, remember the bytes before
        // extraction. The journal still prefers a recorded fingerprint.
        let unrecordedDigest: String?
        if source.isAddingPictures, book.textCacheFingerprint == nil {
            unrecordedDigest = try? DatalessFiles.withoutDownloading { try FingerprintHasher.md5.digestOfFile(cachePath) }
        } else {
            unrecordedDigest = nil
        }
        extractionObserver?(book)
        let fileURL = URL(fileURLWithPath: book.filePath)
        let sourceFingerprint = FileFingerprint(of: fileURL, hasher: .md5)

        let extracted: ExtractedCache
        var editedBytes: Data?
        if case .pictureEdit(let digest, let references) = source {
            // Never parse a fresh book over an edit or use the parser's
            // normalized text for writing. The journal checks these same
            // bytes again after parsing and just before the atomic write.
            guard batch?.leavesEditedText == true,
                  let record = try pictureDescriptions(of: book) else { throw HeldTextReading.Outdated() }
            let bytes = try DatalessFiles.withoutDownloading { try DocumentByteLimit.contents(of: cachePath) }
            guard FingerprintHasher.md5.digestOfData(bytes) == digest, let old = ContentMarkdown.exactText(of: bytes),
                  let sourceFingerprint,
                  BookTextEditSessions.recordedTextCacheFingerprint(of: book, access: .live)?.source.digest == sourceFingerprint.digest
            else { throw EditedTextKept(bookTitle: book.title) }
            let woven = try PictureMarkdown.weavingIntoEdit(
                old, references: references, record: record, words: pictureNotes(includesPages: true)
            )
            guard !old.utf8.elementsEqual(woven.utf8) else { throw NoPictureChanges() }
            try DocumentByteLimit.check(byteCount: Int64(woven.utf8.count))
            // Parse the same working copy as a reopen. Install the edit
            // itself, including its original equation numbers and lines.
            let edited = Data(woven.utf8)
            editedBytes = edited
            let working = try cacheText(from: edited, at: cachePath, tables: book.tableReading)
            extracted = ExtractedCache(markdown: working, tableReading: book.tableReading)
        } else if case .pictureFile = source, let pages = try book.picturePages() {
            // The reader already recognized these pages. Weave at the
            // saved page markers and retain every other character.
            guard let previous = earlierRecognizedText(of: book, readFrom: sourceFingerprint, forPictures: true),
                  let record = try pictureDescriptions(of: book) else { throw HeldTextReading.Outdated() }
            let named = try pages.namingPictures(in: PictureMarkdown.unweaving(previous.markdown))
            let woven = try pages.weaving(record, into: [(named, "")]).markdown.first ?? named
            let text = PictureMarkdown.notingUndescribed(woven, words: pictureNotes(includesPages: true))
            extracted = ExtractedCache(markdown: text.markdown, tableReading: book.tableReading)
        } else if case .reading(let reading, let text, let report) = source {
            // Only over the very text it was compared with, and for the file it was read from.
            guard reading.sourceDigest == sourceFingerprint?.digest, reading.textDigest == presentText(of: book)?.digest else {
                throw HeldTextReading.Outdated()
            }
            let markdown = reading.markdown(text)
            extracted = ExtractedCache(
                markdown: markdown, report: report, pageRunFailed: report.keepsEarlierPages,
                tableReading: TableReading.recorded(in: markdown)
            )
        } else {
            var graded: EBrailleReader.Structure?
            if case .gradedBraille(let structure, let digest) = source {
                guard sourceFingerprint?.digest == digest else { throw OriginalFileChanged() }
                graded = structure
            }
            let earlierText = earlierRecognizedText(of: book, readFrom: sourceFingerprint)
            do {
                // A refresh of an old text needs the names even before
                // the first description has been saved.
                extracted = try PictureMarkdown.$includeNames.withValue(source.isAddingPictures) {
                    try extractCache(
                        for: book, includesPages: true, decidingEncoding: decidingEncoding, adoptingTableCommas: adoptingTableCommas,
                        keeping: earlierText?.markdown, gradedBraille: graded
                    )
                }
            } catch EPUBParserError.noReadableChapters(let report) {
                // Nothing can be cached, but which chapters could not be read is
                // still worth recording before the failure is passed on.
                logIncompleteContent(report, of: book)
                throw EPUBParserError.noReadableChapters(report)
            }
            // An open book bypasses staged import, which refuses a partial
            // copy. Protect its text here, before anything is written.
            if let earlier = batch?.reloadedFrom { try extracted.report.requireCompleteForReload(of: book, readFrom: earlier) }
            if case .fileAskingFirst = source, extracted.report.pdf?.leavesTextsToChoose == true,
               let reading = heldReading(of: book, extracted, beside: earlierText, source: sourceFingerprint) {
                throw PagesCameBackWithLess(reading: reading)
            }
            try requireWordsStay(in: book, read: extracted.report, keeping: earlierText?.markdown, isRedo: replacingEditedText)
            if batch?.isForColumnNames == true, extracted.tableReading != .columnNames, cacheExists(for: book),
               presentTableReading(of: book) != .columnNames { throw NoColumnNames() }
        }

        // The names the content is read under: the document's own when this
        // import adopts them and it names them, otherwise the book's.
        let bookTitle = adoptingDocumentNames ? extracted.title ?? book.title : book.title
        let bookAuthor = adoptingDocumentNames ? extracted.author ?? book.author : book.author

        let parsed: DocumentContent
        if let chapters = extracted.chapters, !chapters.isEmpty {
            parsed = DocumentContent(
                title: documentTitle(of: chapters, bookTitle: bookTitle),
                author: bookAuthor,
                chapters: chapters,
                contentIndex: BookContentIndex.build(fromChapters: chapters, format: book.format)
            )
        } else {
            // Preserve the cache reader's empty-document and chapter-marker
            // behavior as well as its title fallback for non-EPUB formats.
            // A text that nests too deeply to read is refused here, with its
            // sentence, before anything is written: no content.md is left behind.
            let markdownContent = try parseMultiChapterMarkdownRefusing(
                extracted.markdown, bookTitle: bookTitle, bookAuthor: bookAuthor
            )
            parsed = DocumentContent(
                title: markdownContent.title, author: markdownContent.author, chapters: markdownContent.chapters,
                contentIndex: markdownContent.contentIndex.replacingFormat(book.format)
            )
        }
        // A spreadsheet about to say its columns' names, or to stop, carries
        // its places by its cells (FR58), found before anything is written:
        // without them the places could only be guessed at.
        let tableCells = try extracted.sheet?.tableCells(in: parsed)
        // Digest and journal only what goes to disk. An edit may even
        // have a leading byte-order mark that the reader dropped.
        let bytes = editedBytes ?? Data(extracted.storedMarkdown.utf8)
        try refuseTextOfBookProtectedMeanwhile(book)
        // A book being edited in the user's editor keeps what the user saved
        // there: copied aside before it is replaced, and an edit not taken
        // never replaced (FR05). Asked only now, after extraction, so a save
        // made while the source was read is not missed.
        let edits = BookTextEditSessions.shared
        // A verified write checks the journal's bytes below. Copying an
        // edit aside is only for a replacement the listener requested.
        let followsSwitch = batch?.leavesEditedText == true
        let dropsEdit = followsSwitch ? false : try edits.permitTextRebuild(of: book, writing: bytes)
        // Recovery and the committed index must describe exactly the same bytes.
        let digest = FingerprintHasher.md5.digestOfData(bytes)
        try batch?.begin(book, cache: cachePath, digest: digest, unrecordedDigest: unrecordedDigest)
        // The book's places are copied aside with the old text, so they can
        // be moved to the new one; a failed write leaves no copy behind.
        let snapshot = keptPlaceSnapshot(of: book, replacing: cachePath, with: bytes, verifiedText: followsSwitch)
        var movedPlaces: MovedPlaces?
        let written: FileStamp?
        do {
            if let batch, followsSwitch {
                // Include the cell map in the same move as the words.
                var next = parsed
                next.tableCells = tableCells
                movedPlaces = try batch.movePlaces(of: book, from: snapshot, to: next, writing: bytes)
            }
            try batch?.checkForLateSave(of: book)
            if source.isAddingPictures || batch?.checksPDFPlaces == true {
                guard let batch else { throw RereadJournal.NotBegun() }
                written = try batch.installVerifiedText(bytes, of: book)
            } else {
                try SavedFile.write(bytes, to: cachePath)
                written = FileStamp(of: cachePath)
                try refuseTextOfBookProtectedMeanwhile(book, written: written)
            }
        } catch {
            snapshot?.discard()
            throw error
        }
        // The reading text this Mac kept for the book was read from the
        // content.md just replaced, so it goes now rather than at the next
        // open, which would find it no longer matches (PERF22).
        book.home.readingTexts().remove(bookID: book.id)
        var index = parsed.contentIndex
        index.textCacheFingerprint = fingerprint(source: sourceFingerprint, digest: digest, stamp: written)
        // The user's next save is checked against the text just written, from now on: a check
        // made before a batch saves its record would take that text for an edit.
        edits.textRebuilt(book, writing: bytes, fingerprint: index.textCacheFingerprint)
        // An edit that travels is dropped on the listener's other devices too (FU26),
        // but never for a text that was not written or may yet be undone.
        if let batch {
            batch.didWrite(written ?? FileStamp(of: cachePath), of: book, dropsEdit: dropsEdit)
        } else if dropsEdit {
            EditedTextTravel.noteDropped(in: book.tmbDirectory)
        }
        var content = DocumentContent(
            title: parsed.title, author: parsed.author, chapters: parsed.chapters, contentIndex: index
        )
        content.tableCells = tableCells
        logIncompleteContent(extracted.report, of: book)
        // A verified write already moved these. An ordinary rebuild
        // can go ahead even if the old text is unavailable.
        if !followsSwitch { movedPlaces = snapshot?.movePlaces(to: content, episode: book.feedLink) }
        // A run for the pages that failed records no pages as read (PG16),
        // and neither do pictures or a PDF of which a page keeps its earlier
        // text (B56, B225), nor a reading that recognition stopped in (B252).
        let stop = extracted.report.pdf?.recognitionStop
        let pageRunFailed = extracted.pageRunFailed || stop != nil
        let pageReaderVersion = source.isAddingPictures ? book.pageReaderVersion : PageReaderVersions.stamp(
            for: book.format, pageRunFailed: pageRunFailed, previous: book.pageReaderVersion, stop: stop,
            leavesPagesUnread: extracted.report.pdf?.isComplete == false
        )
        if pageRunFailed || PageReaderVersions.notesFailure(pageReaderVersion) {
            DiagnosticLog.event(.storage, PageReaderVersions.failedRunLogLine(
                title: book.diagnosticTitle, problem: extracted.report.pdf?.logProblem, stamp: pageReaderVersion
            ))
        }
        return GeneratedCache(
            content: content, report: extracted.report, movedPlaces: movedPlaces,
            title: extracted.title, author: extracted.author,
            pageReaderVersion: pageReaderVersion, guessedEncoding: extracted.guessedEncoding,
            tableReading: extracted.tableReading
        )
    }

    /// Why a text stays as it is that was to say its tables' column names
    /// (FR25): no table of the book's file declares a header with any. Even
    /// spaces between its cells stay, as in a text from before B26.
    struct NoColumnNames: Error {}

    /// A move cannot vouch for a saved word on its printed page (T10).
    struct MarkedPDFWordRemoved: Error {}

    /// A repeated request must not create a newer edit with unchanged words.
    struct NoPictureChanges: Error {}

    /// Read the same table rule for both a rebuild and the launch comparison
    /// (B26). Only a fresh import, Storage's Redo, and a changed copy from
    /// the web (B92) opt in (`adoptingTableCommas`), and with the cells' columns
    /// named where this device's switch is on (FR25; a spreadsheet keeps its
    /// own reading). Every other reading (an
    /// automatic repair, a picture rewrite, an encoding change) reads a
    /// book's tables as the book records (`Book.tableReading`), or as its
    /// content.md's own lines say, and a book that records neither as before
    /// B26, but with commas where the format always has them
    /// (`BookFormat.alwaysReadsTableCommas`). A read without pages, which the
    /// launch compares with content.md to tell TextMouth's own text from an
    /// edit (PG09, PG16), follows the same rule, so it gives the text TextMouth
    /// wrote: a book read before B26 its spaces, and one read since, whose run
    /// for its pages failed, its commas.
    /// - Parameter earlierRecognizedText: What `earlierRecognizedText(of:readFrom:)`
    ///   gives, for a generation that replaces it.
    private static func extractCache(
        for book: Book, includesPages: Bool, decidingEncoding: Bool = false,
        adoptingTableCommas: Bool = false, keepingSheetRows: Bool = false, kindleHalf: MOBIBook.HybridChoice? = nil,
        keeping earlierRecognizedText: String? = nil, gradedBraille: EBrailleReader.Structure? = nil
    ) throws -> ExtractedCache {
        // The book's own reading (B26) decides: its row keeps it when content.md
        // is lost, emptied, or only in the cloud, where its first lines cannot
        // be read, and those lines keep it for a row that lost it.
        // A spreadsheet's cells are joined by commas whatever it records, and
        // follow their columns' names when it records that (FR58).
        let (recorded, changesRows) = book.tableReadingForReading()
        let asNew = adoptingTableCommas && !book.format.isSpreadsheet
            ? SpreadsheetPreferences.tableReading(ofNew: book.format, in: TextMouthRuntime.current.preferences) : nil
        let reading = asNew ?? recorded
        // The rows are kept both ways where a text read the other way is
        // about to be replaced; a book just added has none yet.
        let keepsRows = keepingSheetRows || (changesRows && cacheExists(for: book))
        let asked = adoptingTableCommas || keepsRows || reading != nil
        let tables = asked ? TableExtraction(reading: reading ?? .commas, keepingSheetRows: keepsRows) : nil
        // What is read of its margins is the book's own reading too (DR15, DR16).
        let descriptions = try pictureDescriptions(of: book)
        // Preserve otherwise lost picture names only during the command
        // and a regeneration that can restore a saved description.
        let names = PictureMarkdown.includeNames || descriptions?.pictures.isEmpty == false
        var result = try PictureMarkdown.$includeNames.withValue(names) {
            try MarginReading.$current.withValue(book.marginReadingForReading()) {
                try TableExtraction.$current.withValue(tables) {
                    try extractCache(
                        from: URL(fileURLWithPath: book.filePath), format: book.format, brailleTable: book.brailleTable,
                        brailleTableVersion: book.brailleTableVersion,
                        brailleFileCode: brailleFileCode(of: book, decidingEncoding: decidingEncoding),
                        encodingPolicy: encodingPolicy(of: book, decidingEncoding: decidingEncoding),
                        includesPages: includesPages, kindleHalf: kindleHalf,
                        pictureDescriptions: descriptions, htmlArticle: book.htmlArticleRequest,
                        earlierRecognizedText: earlierRecognizedText, gradedBraille: gradedBraille
                    )
                }
            }
        }
        // EPUB needs its chapter paths and FictionBook has its pictures
        // in hand while reading. Other readers have whole names in the
        // text. Weave before counting the pictures still without words.
        if let descriptions, !descriptions.pictures.isEmpty, book.format != .epub, book.format != .fictionBook,
           let open = book.format.pictureReader {
            let source = try open(book.bookFileURL)
            // An explicit later Redo or a first reading of a synced book
            // has new page markers. Match descriptions to those pages too.
            let pages = includesPages ? source as? any PagePictureSource : nil
            /// Apply the saved descriptions to either choice after a
            /// rescan. A page may have words in only one of the two.
            func described(_ markdown: String) throws -> String? {
                let named = try pages?.namingPictures(in: markdown) ?? markdown
                let woven = try source.weaving(descriptions, into: [(named, "")])
                return woven.wroteAny ? woven.markdown.first : nil
            }
            if let text = try described(result.markdown) {
                result.markdown = text
                result.chapters = nil
            }
            result.wholeMarkdown = try result.wholeMarkdown.map { try described($0) ?? $0 }
        }
        let text = finishedText(result.markdown, format: book.format, tables: tables, includesPages: includesPages)
        result.markdown = text.markdown
        // Then the chapters are read from the Markdown, as a later load reads them.
        if text.wroteNotes { result.chapters = nil }
        result.wholeMarkdown = result.wholeMarkdown.map {
            finishedText($0, format: book.format, tables: tables, includesPages: includesPages).markdown
        }
        result.tableReading = book.format.isSpreadsheet
            ? recorded : tableReadingToRecord(for: book, read: TableReading.recorded(in: result.markdown), asNew: adoptingTableCommas)
        result.sheet = keepsRows ? tables : nil
        return result
    }

    /// Apply the same table marks and picture notes to a standalone read
    /// and to content.md. New notes invalidate any precomputed chapters.
    private static func finishedText(
        _ markdown: String, format: BookFormat, tables: TableExtraction?, includesPages: Bool
    ) -> (markdown: String, wroteNotes: Bool) {
        // A handwritten Markdown book keeps the author's words. An EPUB's
        // chapters already have their notes from extractFromEPUB (FR62).
        let noted = format == .markdown || format == .epub
            ? (markdown: markdown, wroteAny: false)
            : PictureMarkdown.notingUndescribed(markdown, words: pictureNotes(includesPages: includesPages))
        let marked = tables?.marked(
            noted.markdown, mayContainPipeTables: format == .markdown || format == .docx, isMarkdownFile: format == .markdown
        )
        return (marked ?? noted.markdown, noted.wroteAny)
    }

    /// What `book`, no spreadsheet, is to record of how its tables are read,
    /// once its new text says `reading` of itself; nil for nothing.
    /// - Parameter asNew: Whether it was read as a book just added is.
    private static func tableReadingToRecord(for book: Book, read reading: TableReading?, asNew: Bool) -> TableReading? {
        switch reading {
        case .columnNames:
            return reading
        case .commas:
            // Commas that a book has by its format alone (FR125) stay out of its
            // record: the listener's other devices would read the book again for
            // them, over an edit made there (`BookSharedValues.tableReading`).
            return book.format.alwaysReadsTableCommas && book.tableReading == nil && !asNew ? nil : reading
        case nil:
            // Its file has no table any more: names on record would stay there
            // unless something takes their place.
            return book.tableReading == .columnNames && book.tableReadingOfPresentText() == .columnNames
                && cacheExists(for: book) ? .commas : nil
        }
    }

    /// The content.md of `book`, a PDF or a book of pictures, of which the
    /// pages text recognition reads keep their text there where a new reading
    /// is clearly the poorer (B56, B225, `PageImageText.lettersMissed(by:of:)`).
    /// Nil for another format, and for a content.md that
    /// is no reading of the file as it is now, `source`: one the user edited,
    /// whose Redo Text Extraction asks for the file's own text, or one made
    /// from another file. One only in the cloud is left there.
    private static func earlierRecognizedText(
        of book: Book, readFrom source: FileFingerprint?, forPictures: Bool = false
    ) -> PresentText? {
        let access = BookTextEditSessions.shared.access
        guard forPictures || HeldTextReading.formats.contains(book.format),
              !BookTextEditSessions.holdsTakenEdit(book, access: access) else { return nil }
        if let recorded = BookTextEditSessions.recordedTextCacheFingerprint(of: book, access: access),
           recorded.source.digest != source?.digest { return nil }
        return presentText(of: book)
    }

    /// The text a content.md holds, with the digest of those very bytes.
    private struct PresentText {
        var markdown: String
        var digest: String
    }

    /// What the content.md of `book` holds now; nil when it can't be read, or is only in the cloud, where it is left.
    private static func presentText(of book: Book) -> PresentText? {
        let url = cacheURL(for: book)
        return DatalessFiles.withoutDownloading {
            guard let bytes = try? Data(contentsOf: url),
                  let markdown = try? cacheText(from: bytes, at: url, tables: book.tableReading) else { return nil }
            return PresentText(markdown: markdown, digest: FingerprintHasher.md5.digestOfData(bytes))
        }
    }

    // MARK: - A Scan Read Beside Its Text (B225, FU98)

    /// Why Redo Text Extraction left a scan as it was: every page was read, but
    /// some have less text than before, so the listener says what becomes of `reading`.
    struct PagesCameBackWithLess: Error {
        let reading: HeldTextReading
    }

    /// Reads the scan `book` again beside its text, writing nothing: what it
    /// may then be given (`TextSource.reading`), and how the pages were read.
    /// A page without a better reading keeps its text in `betterPages`, as in
    /// a reading TextMouth starts by itself.
    /// - Throws: why the book is to stay as it is: `PagesNotReadAgain` also
    ///   where recognition stopped, `HeldTextReading.Outdated` when content.md
    ///   isn't a reading of the file as it is, and `ImportCancelled` when the
    ///   reading was stopped.
    static func newReading(of book: Book) throws -> (reading: HeldTextReading, report: ExtractionReport) {
        let source = FileFingerprint(of: book.bookFileURL, hasher: .md5)
        guard let earlier = earlierRecognizedText(of: book, readFrom: source) else { throw HeldTextReading.Outdated() }
        let extracted = try extractCache(for: book, includesPages: true, keeping: earlier.markdown)
        let report = extracted.report
        guard report.pdf?.recognitionStop?.worksAgain != false else { throw PagesNotReadAgain(report: report) }
        try requireWordsStay(in: book, read: report, keeping: earlier.markdown, isRedo: false)
        guard let reading = heldReading(of: book, extracted, beside: earlier, source: source) else { throw HeldTextReading.Outdated() }
        return (reading, report)
    }

    /// What `extracted`, a reading of the scan `book` whose file was `source`,
    /// is for the listener to choose from, `earlier` being the text it was
    /// compared with; nil without one, when there is nothing to choose.
    private static func heldReading(
        of book: Book, _ extracted: ExtractedCache, beside earlier: PresentText?, source: FileFingerprint?
    ) -> HeldTextReading? {
        guard let earlier, let source, let pages = extracted.report.pdf else { return nil }
        return HeldTextReading(
            bookID: book.id, sourceDigest: source.digest, textDigest: earlier.digest,
            pagesWithLess: pages.pagesWithLessText.count, pageCount: pages.pages.count,
            whole: extracted.wholeMarkdown ?? extracted.markdown, better: extracted.markdown
        )
    }

    /// The map to `content`, the text of `book` here, from the text its file
    /// reads as the other way, with its columns' names or without them (FR58,
    /// FR25): for places saved in that text, by another device
    /// (`PlaceRelocator.relocate(_:within:cells:)`) or in the copy
    /// this one replaces. Reads the book's file again. Nil for a book whose
    /// tables have no names, for a file that can't be read now, and for a text
    /// that no longer holds the file's rows, as one the listener edited may
    /// not. For a book that is no spreadsheet, `content` is a text without
    /// names: one with them says itself where they stand.
    static func tableCells(of book: Book, in content: DocumentContent) -> TableCellMap? {
        if book.format.isSpreadsheet {
            return try? extractCache(for: book, includesPages: false, keepingSheetRows: true).sheet?.tableCells(in: content)
        }
        // A text that says nothing of its tables has none.
        guard book.format.mayNameColumns, presentTableReading(of: book) != nil,
              TableHeaderSearch.mayFindHeader(in: book.bookFileURL, format: book.format) else { return nil }
        var named = book
        named.tableReading = .columnNames
        return (try? extractCache(for: named, includesPages: true)).flatMap {
            TableCellMap(to: content, fromNamesIn: parseMultiChapterMarkdown($0.markdown, bookTitle: "", bookAuthor: ""))
        }
    }

    /// How the content.md of `book`, no spreadsheet, reads its tables, by the
    /// lines it begins with, read without fetching a cloud file; one without
    /// them reads with commas where its format never writes them for that
    /// (`BookFormat.leavesTableCommasUnsaid`). Nil for any other text without
    /// them, and for a missing or an emptied one, which supplies no evidence
    /// that the book opted into commas or names; the book's own record does
    /// (`Book.tableReading`).
    static func presentTableReading(of book: Book) -> TableReading? {
        DatalessFiles.withoutDownloading {
            let url = cacheURL(for: book)
            guard !DatalessFiles.isDataless(url), let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            let longest = ContentMarkdown.TableLines.allCases.map(\.text.utf8.count).max() ?? 0
            guard let beginning = try? handle.read(upToCount: longest), !beginning.isEmpty else { return nil }
            return ContentMarkdown.TableLines(ofBytes: beginning)?.reading ?? (book.format.leavesTableCommasUnsaid ? .commas : nil)
        }
    }

    /// What reading a book's file again gives (`extractedText(for:includesPages:)`):
    /// the Markdown a generation would write, and whether the run that reads
    /// its pages failed.
    struct ExtractedText: Equatable {
        /// The Markdown.
        var markdown: String
        /// Whether pages were asked for and a page keeps its earlier text, as
        /// in a PDF or pictures (PG16); false for every other format, and
        /// without pages.
        var pageRunFailed: Bool
        /// Whether the file gave all of its text (`ExtractionReport.isComplete`).
        var isComplete: Bool

        /// The bytes a generation writes for `markdown`: its UTF-8.
        var bytes: Data { Data(markdown.utf8) }
    }

    /// What reading `book`'s file again would write to content.md, exactly:
    /// with page markers, as every generation writes it, or without them
    /// (`includesPages: false`), as it was written before pages (PG09). The
    /// launch's re-read for pages compares each, byte for byte, with the
    /// content.md the book has, to tell a text TextMouth wrote from one
    /// changed by hand, and needs to know when the run for the pages failed
    /// (PG16). It extracts exactly as a generation does, and writes nothing:
    /// no content.md, no snapshot, no record.
    /// - Parameter kindleHalf: For a Kindle book that is a hybrid file, the half read:
    ///   nil for the one a generation reads now (the KF8 half), `.mobi6` for the text an
    ///   older TextMouth stored, which the upgrade of an unstamped book compares with.
    /// - Returns: The text; nil for a book with no text cache (an audio
    ///   book, or one without a package).
    /// - Throws: why the file could not be read, as a generation does.
    static func extractedText(
        for book: Book, includesPages: Bool, kindleHalf: MOBIBook.HybridChoice? = nil
    ) throws -> ExtractedText? {
        guard !book.format.isAudio, !book.tmbDirectoryName.isEmpty else { return nil }
        let boundary = StorageBoundary.shared
        return try boundary.perform(.textExtraction) { _ in
            let current = boundary.rebasedToCurrent(book)
            let extracted = try extractCache(for: current, includesPages: includesPages, kindleHalf: kindleHalf)
            return ExtractedText(
                markdown: extracted.storedMarkdown, pageRunFailed: extracted.pageRunFailed, isComplete: extracted.report.isComplete
            )
        }
    }

    /// Copies the book's old content.md aside with its saved places, before
    /// a rebuild replaces it (T06's branch D), so the places can be moved to
    /// the new text. Nil, with nothing copied, unless all of these hold,
    /// checked cheapest first:
    /// - the book holds a place to move;
    /// - the old content.md is not the one that came with a spreadsheet from
    ///   another device (`Book.recordsNoReadingHere`), whose rows may read the
    ///   other way (FR58): lining the two texts up would guess between cells
    ///   that say the same. The places stay as that device saved them, and
    ///   opening the book finds each in its cell (`tableCells(of:in:)`).
    ///   A switch has already verified the bytes against a local fingerprint
    ///   (`BatchWrite.begin`), even when only the package still holds it;
    /// - the book is not held by an Edit Text session, whose places that
    ///   session moves;
    /// - the old content.md exists and is on this Mac: one only in the cloud
    ///   is never downloaded for this;
    /// - the old content.md differs from `newBytes`: an unchanged text moves
    ///   nothing.
    /// A failure to read or copy the old text is logged once as
    /// `PLACES_NOT_KEPT` and gives nil. A switch then waits. An ordinary
    /// rebuild goes on and the places stay at their numbers.
    private static func keptPlaceSnapshot(
        of book: Book, replacing cacheURL: URL, with newBytes: Data, verifiedText: Bool
    ) -> PlaceSnapshot? {
        guard book.holdsPlacesToMove,
              verifiedText || !book.format.isSpreadsheet || !book.recordsNoReadingHere,
              !BookTextEditSessions.shared.isEditing(book.id),
              FileManager.default.fileExists(atPath: cacheURL.path),
              !DatalessFiles.isDataless(cacheURL)
        else { return nil }
        do {
            // Read without asking the cloud to download anything.
            let oldBytes = try DatalessFiles.withoutDownloading { try Data(contentsOf: cacheURL) }
            guard oldBytes != newBytes else { return nil }
            // The old text's own table reading, which `book` may no longer
            // hold: read with commas it doesn't have, that text would leave a
            // place saved without its words one character early for each of them.
            let record = PlaceSnapshot.Record(
                bookID: book.id, title: book.title, author: book.author, tableReading: book.tableReadingOfPresentText(),
                places: book.relocatablePlaces, takenAt: Date()
            )
            return try PlaceSnapshot.keep(textAt: cacheURL, record: record, in: book.home.localFolder(MachineLocalPaths.placeSnapshots))
        } catch {
            DiagnosticLog.event(.storage, "PLACES_NOT_KEPT: \(book.diagnosticTitle): \(book.isFeedItem ? error.logSummary : error.localizedDescription)")
            return nil
        }
    }

    /// Why a book keeps the text it has: text recognition could not read
    /// pages again that have words in it, or read them clearly worse
    /// (`requireWordsStay(in:read:keeping:isRedo:)`). It is no refusal of the file
    /// (`RereadFailure`), so the next launch tries again.
    struct PagesNotReadAgain: LocalizedError, LogDescribing {
        /// How the pages were read this time.
        let report: ExtractionReport

        // Recognition that stopped is told alone: the text stands, so no page is missing from it.
        var errorDescription: String? { report.pdf?.recognitionStop?.message ?? report.message }
        var logDescription: String { report.logMessage }
    }

    /// Whether `error`, from a reading of a book, says that text recognition
    /// stopped (B252) and didn't work again.
    static func saysRecognitionStopped(_ error: any Error) -> Bool {
        error is TextRecognitionStopped || (error as? PagesNotReadAgain)?.report.pdf?.recognitionStop?.worksAgain == false
    }

    /// Makes sure that a reading of `book` takes no page's words away. Text
    /// recognition can fail for a while, as when the system has no room for
    /// its model or the app is in the background, and a page it failed on
    /// has no text in `report`'s reading, though it may have some in the
    /// book's content.md. Only such a page counts, so that one which can
    /// never be read doesn't keep its book from being read again.
    ///
    /// A content.md that is only in the cloud, or that doesn't have the
    /// pages of the book's file, says nothing of them.
    ///
    /// Pictures of pages and the pages of a scanned PDF keep their words page
    /// by page (`PageImageReader`, `PDFTextParser`), and the others take the
    /// new reading. Only `isRedo`, the user's own Redo
    /// Text Extraction, takes all of a book or nothing, since it says which
    /// books couldn't be read again.
    ///
    /// Where recognition stopped (B252), the pages it left unread have their
    /// words too, so a long book gains the pages each launch reads. A
    /// content.md whose pages can't be told, `earlier`, stands as a whole.
    /// - Parameter earlier: What `earlierRecognizedText(of:readFrom:)` gave
    ///   the reading.
    /// - Throws: `PagesNotReadAgain`.
    private static func requireWordsStay(
        in book: Book, read report: ExtractionReport, keeping earlier: String?, isRedo: Bool
    ) throws {
        guard let pages = report.pdf else { return }
        if pages.recognitionStop != nil, FileManager.default.fileExists(atPath: cacheURL(for: book).path) {
            guard !isRedo, let earlier, PageImageText.pageTexts(in: earlier).count == pages.pages.count else {
                throw PagesNotReadAgain(report: report)
            }
            return
        }
        if isRedo, report.keepsEarlierPages { throw PagesNotReadAgain(report: report) }
        let unread = Set(pages.pagesWhereOCRCouldNotRun).intersection(pages.pagesWithoutText)
        guard !unread.isEmpty, let kept = DatalessFiles.withoutDownloading({ try? loadFromCache(for: book) }),
              kept.pages.count == pages.pages.count, unread.contains(where: { kept.pageHoldsWord(at: $0 - 1) })
        else { return }
        throw PagesNotReadAgain(report: report)
    }

    /// Whether `held`, a book from the web, lacks all that `report` says its
    /// new copy lacks: chapters, by their paths in the EPUB at `file`, or pages
    /// that text recognition couldn't read, which have no word in the book's
    /// text. Of anything else, such as a file that breaks off, nobody can say
    /// whether the new copy has less of it.
    fileprivate static func lacksTheSame(_ held: Book, readFrom file: URL, as report: ExtractionReport) -> Bool {
        guard report.lacksOnlyNamedParts else { return false }
        if let pages = report.pdf {
            guard pages.recognitionStop == nil, let text = DatalessFiles.withoutDownloading({ try? loadFromCache(for: held) }),
                  text.pages.count == pages.pages.count else { return false }
            return !pages.pagesWhereOCRCouldNotRun.contains { text.pageHoldsWord(at: $0 - 1) }
        }
        guard held.format == .epub,
              let known = try? EPUBParser.prepareBook(url: file, includesPages: false).report.omissions else { return false }
        return Set(report.omissions.map(\.member)).isSubset(of: known.map(\.member))
    }

    /// The fingerprint of a cache just written with `digest` and `stamp` from
    /// a source fingerprinted as `source` before extraction read it. Nil
    /// when either file could not be fingerprinted (the source could not be
    /// read twice, say), so the cache counts as one written before
    /// fingerprints and the next verified load fingerprints it.
    private static func fingerprint(source: FileFingerprint?, digest: String, stamp: FileStamp?) -> TextCacheFingerprint? {
        guard let source, let stamp else { return nil }
        return TextCacheFingerprint(
            source: source,
            cache: FileFingerprint(stamp: stamp, digest: digest)
        )
    }

    /// Write the cache, stamp `book` with the cache
    /// version and its index summary, and return the content with the report
    /// of chapters the source could not supply.
    /// With `adoptingDocumentNames`, `book` also takes the title and author
    /// the document names (`generateReportedCacheContent(for:adoptingDocumentNames:)`),
    /// keeping its own for any the document leaves out.
    /// With `replacingEditedText`, as Redo Text Extraction sets it, the book's
    /// file is read over the text of an edit the user made (B12), and `book`
    /// loses its record of that edit, since content.md is no longer it.
    /// With another `source` than its file, the text is a reading made before
    /// (`TextSource`).
    /// With `decidingEncoding`, as an import of a file the user chose and a
    /// re-read in another encoding set it, the file is read as `book`'s row
    /// says (`generateReportedCacheContent`), and a text file whose bytes
    /// name no encoding, of a row that records nothing, is read in a guessed
    /// one, which `book` records (`Book.textEncoding`, FMT16) so that every
    /// later reading of it uses the same. Without it, the book is read in
    /// the encoding that stands between its row and its package record,
    /// which `book` takes, with who decided it
    /// (`Book.recordedTextEncodingRecord()`): a row that lost its encoding
    /// takes the record's back, and one that lags behind a re-read takes its
    /// decision; the library row takes it with the analysis the caller
    /// commits (`ContentAnalysisSummary`).
    /// A read `decidingEncoding` also reads a braille book's file in the
    /// braille file characters its row records (`Book.brailleFileCode`,
    /// braillecodes), which an import sets on the row before the read, and
    /// so will a re-read in other braille file characters, and `book` keeps
    /// that code. Without it, the file is read in the code that stands
    /// between the row and the record (`Book.recordedBrailleFileCode()`),
    /// which `book` takes, as it takes the encoding.
    /// A generation that read a table with commas, as an import, Redo Text
    /// Extraction, or a book that records them reads one, records them on
    /// `book` (`Book.tableReading`, B26), as it records the reading a
    /// spreadsheet was read in (FR58), or its columns' names (FR25), so every
    /// later reading of it reads its tables alike; one that read none leaves
    /// the book's own, unless that was names, of which its text has none.
    /// - Returns: nil for a book with no text cache.
    /// - Throws: why no cache could be written; `book` is then unchanged.
    ///   `EditedTextKept` when content.md holds the user's edit and
    ///   `replacingEditedText` is false.
    static func generateReportedCacheAnalyzeAndStamp(
        for book: inout Book, from source: TextSource = .file, adoptingDocumentNames: Bool = false, replacingEditedText: Bool = false,
        decidingEncoding: Bool = false, adoptingTableCommas: Bool = false, batch: BatchWrite? = nil
    ) throws -> GeneratedCache? {
        guard let generated = try generateReportedCacheContent(
            for: book, from: source, adoptingDocumentNames: adoptingDocumentNames, replacingEditedText: replacingEditedText,
            decidingEncoding: decidingEncoding, adoptingTableCommas: adoptingTableCommas, batch: batch
        ) else { return nil }
        book.cacheFormatVersion = currentCacheVersion
        // The content.md just written has its format's pages (PG09).
        book.pageReaderVersion = generated.pageReaderVersion
        book.applyContentIndexSummary(generated.content.contentIndex)
        if adoptingDocumentNames {
            if let title = generated.title { book.title = title }
            if let author = generated.author { book.author = author }
        }
        if let guessed = generated.guessedEncoding {
            // The encoding the file was guessed to be in is the book's from now on.
            book.textEncoding = guessed
        } else if !decidingEncoding {
            // The book takes the encoding the file was just read in, with
            // who decided it: its own, the record's for a row that lost its
            // own, or the record's decision for a row that lags behind it.
            book.textEncodingRecord = book.recordedTextEncodingRecord()
        }
        if !decidingEncoding {
            // The book takes the braille file characters its file was just
            // read in (braillecodes): the record's for a row that lags behind
            // a re-read or lost its own, or Unicode braille patterns for a
            // BRF or BRL that records none and whose bytes say so (review
            // finding 1), which its next save records. Another format's row
            // keeps its own.
            book.brailleFileCode = book.brailleFileCodeForReading()
        }
        // How its tables were read is the book's reading from now on (B26, FR58).
        if let tableReading = generated.tableReading {
            book.tableReading = tableReading
        } else if !book.format.isSpreadsheet, book.tableReading == .columnNames {
            book.tableReading = nil
        }
        return generated
    }

    /// Refuses the plain text of a book that was given a password while its
    /// file was read (FR41). Reading a scan takes minutes, and the exchange
    /// that protects a book is one rename, so the write that follows would
    /// land in the protected package by its path, and nothing would take
    /// it out again. Asked before the write, and once more after it with
    /// the stamp of the text just written, which then goes again: an
    /// exchange can fall between the first look and the write.
    /// - Throws: `BookLockedError` for a book that is protected now.
    static func refuseTextOfBookProtectedMeanwhile(_ book: Book, written: FileStamp? = nil) throws {
        guard book.isPasswordProtected else { return }
        let text = cacheURL(for: book)
        // Only the bytes of this write: a draft from another device is the listener's.
        if let written, FileStamp(of: text) == written { try? FileManager.default.removeItem(at: text) }
        throw BookLockedError()
    }

    // MARK: - Test Seam

    /// Told, with the book, once a cache generation has chosen where its
    /// content.md goes and before it reads the source, on the thread doing
    /// the work; nil in the app. Tests set it to hold a rebuild there.
    static var extractionObserver: (@Sendable (Book) -> Void)? {
        get { storedExtractionObserver.withLock { $0 } }
        set { storedExtractionObserver.withLock { $0 = newValue } }
    }

    /// A generation takes a copy under the lock and calls it after unlocking.
    private static let storedExtractionObserver = OSAllocatedUnfairLock<(@Sendable (Book) -> Void)?>(initialState: nil)

    // MARK: - Generation Diagnostics

    /// Record why no cache could be generated for `book`, for the callers that
    /// treat a failure as no cache, as one `TEXT_CACHE_FAILED: <title>: <why>`
    /// line in the debug log (B80). Text kept for the user's edit has a line
    /// of its own, and a file only in the cloud is no failure (FR02).
    static func logGenerationFailure(_ error: Error, for book: Book) {
        guard !(error is EditedTextKept || error is BookTextEditPending || DatalessFiles.isDownloadRefusal(error)) else { return }
        logGenerationFailure(failureReason(error), for: book)
    }

    /// Why a book's text couldn't be made, for that line. An error of TextMouth's own says it in its log words
    /// (`LogDescribing`), which quote nothing of the book. The few that name a file by its place on the disk, which may be
    /// outside the library, have fixed words here. Any other error's own words may quote the book or name a path, so it is
    /// given by its domain and code.
    static func failureReason(_ error: any Error) -> String {
        if ErrorLogDescription.isOutOfSpace(error) { return ErrorLogDescription.logDescription(of: error) }
        switch error {
        case EPUBParserError.fileNotFound, PDFParserError.fileNotFound, DOCXParserError.fileNotFound,
             DAISYParserError.fileNotFound, CocoaError.fileReadNoSuchFile, POSIXError.ENOENT:
            return "its file could not be found" // l10n: no (debug log)
        case DAISYPackageError.referenceOutsidePackage:
            return "one of its files refers to a file outside the book's folder" // l10n: no (debug log)
        case is CancellationError, is ImportCancelled:
            return "cancelled" // l10n: no (debug log)
        case let own as any LogDescribing:
            return own.logDescription
        default:
            let failure = error as NSError
            return "error \(failure.code) in \(failure.domain)" // l10n: no (debug log)
        }
    }

    /// Record the same line with a `reason` in words, as the pass that reads
    /// the library's books again gives one.
    static func logGenerationFailure(_ reason: String, for book: Book) {
        // DiagnosticLog.policed flattens newlines in both the title and the reason.
        DiagnosticLog.event(.storage, "TEXT_CACHE_FAILED: \(book.diagnosticTitle): \(reason)")
    }

    /// Record a report that is not complete as one line in the console and
    /// the debug log, tagged by format ("EPUB_INCOMPLETE_CONTENT"), in the
    /// form every format's damage reports take (see `PackageDamage.log`).
    /// A complete report records nothing.
    private static func logIncompleteContent(_ report: ExtractionReport, of book: Book) {
        guard !report.isComplete else { return }
        PackageDamage.log(
            IncompleteContent(title: book.diagnosticTitle, report: report),
            tag: "\(book.format.rawValue.uppercased())_INCOMPLETE_CONTENT"
        )
    }

    /// A book whose extraction left part of it out, described for the log line
    /// that `PackageDamage.log` writes: the book's title, then the report.
    private struct IncompleteContent: LocalizedError, LogDescribing {
        var title: String
        var report: ExtractionReport

        /// A line break in the title (or in a file name) becomes a space,
        /// so the entry stays on the one line that readers of the log expect.
        /// The report is in English, since only the debug log reads it (FR34).
        var errorDescription: String? { logDescription }

        /// The log's line: the book's title, then the report in English.
        var logDescription: String {
            "\(title): \(report.logMessage)".components(separatedBy: .newlines).joined(separator: " ") // l10n: no (debug log)
        }
    }

    /// Where `book`'s content.md is: in its package, whether or not one has
    /// been written there yet.
    static func cacheURL(for book: Book) -> URL {
        TextMouthPaths.contentMarkdownPath(in: book.tmbDirectory)
    }

    /// Check whether a cached content.md exists for a book.
    static func cacheExists(for book: Book) -> Bool {
        guard !book.tmbDirectoryName.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: cacheURL(for: book).path)
    }

    // MARK: - Cache Loading

    /// Load DocumentContent from the cached content.md file.
    /// Parses chapter markers and runs each chapter through the Markdown parser
    /// to produce plain text + headings for TTS consumption.
    /// Only the launch pass capturing old places still counts a note's mark.
    static func loadFromCache(
        for book: Book,
        contentIndex: BookContentIndex? = nil,
        readsFootnotes: Bool = true
    ) throws -> DocumentContent {
        let url = cacheURL(for: book)
        let markdown = try cacheText(from: Data(contentsOf: url), at: url, tables: book.tableReading)

        return ContentMarkdown.parseMultiChapterMarkdown(
            markdown,
            bookTitle: book.title,
            bookAuthor: book.author,
            contentIndex: contentIndex,
            readsFootnotes: readsFootnotes
        )
    }

    // MARK: - Format-Specific Extraction

    /// Extract Markdown content from a book file based on its format.
    /// EPUB: converts each chapter's HTML to Markdown with chapter separators.
    /// HTML: converts the HTML to Markdown, stripping duplicate navigation
    /// exactly as the direct parser (HTMLParser) does.
    /// Markdown: uses the file's text as-is.
    /// Plain text: literal Markdown with the plain-text headings as ATX headings.
    /// HTML, Markdown, and plain-text files are decoded by `TextFileDecoder`,
    /// as the direct parsers decode them (see `BookParser.parse(url:format:)`).
    /// RTF, RTFD, Word 97-2003, OpenDocument text, and Word 2003 XML are
    /// read by TextMouth's own readers (`DocumentHTMLReader`), which block
    /// while they read: like DOCX's regeneration, this runs off the main
    /// thread, in the import queue, startup maintenance, Redo Text
    /// Extraction, and the reader's background load.
    /// A braille book (FMT20) is read through liblouis in the braille helper,
    /// which blocks the same way, with the table the book was imported with
    /// (`brailleTable`, `Book.brailleTable`; the default table for a book
    /// that has none), and a BRF or BRL file in the braille file characters
    /// the book records (`brailleFileCode`, braillecodes; North American
    /// Braille ASCII for a book that records none), so a rebuild of the
    /// cache never changes its text; one of this Mac's tables must still
    /// have the liblouis version the book was read with
    /// (`brailleTableVersion`, review R2), and the code must be one this
    /// TextMouth knows, or the rebuild fails by name and the old content.md
    /// stays.
    /// - Parameter encodingPolicy: What a plain-text, Markdown, or HTML file
    ///   is read as when its bytes name no encoding (FMT16): the book's
    ///   recorded encoding, a guess for the import of a new file, or the
    ///   Windows-1252 fallback. The result names a guessed encoding.
    /// - Parameter includesPages: Whether page markers are written: true for
    ///   every cache the app writes; false reads as cache format 3.0.7 did,
    ///   which PG09 compares against to find text changed by hand.
    /// - Parameter htmlArticle: For an HTML book or a web archive read in
    ///   reader mode (`Book.htmlArticleRequest`, FR67), the request that
    ///   reads its article alone, as `BookParser.parse` reads it; nil reads
    ///   the whole page.
    /// - Parameter earlierRecognizedText: For a PDF or a book of pictures that
    ///   is read again, the content.md it has (`earlierRecognizedText(of:readFrom:)`).
    /// - Parameter suppliedText: Already decoded Terminal input. Keep it in
    ///   memory while applying the file reader's usual text and table rules.
    private static func extractCache(
        from url: URL, format: BookFormat, brailleTable: String?, brailleTableVersion: String?,
        brailleFileCode: String?, encodingPolicy: TextFileDecoder.EncodingPolicy, includesPages: Bool,
        kindleHalf: MOBIBook.HybridChoice? = nil, pictureDescriptions: PictureDescriptionRecord? = nil,
        htmlArticle: HTMLArticleRequest? = nil, earlierRecognizedText: String? = nil,
        gradedBraille: EBrailleReader.Structure? = nil, suppliedText: DecodedText? = nil
    ) throws -> ExtractedCache {
        /// A pipe has a name for the writer, but no file to open.
        func decodedText() throws -> DecodedText {
            try suppliedText ?? TextFileDecoder.readDecodedText(at: url, format: format, policy: encodingPolicy)
        }
        let markdown: String
        var guessedEncoding: String?
        var report = ExtractionReport()
        switch format {
        case .epub:
            return try extractFromEPUB(url: url, includesPages: includesPages, pictureDescriptions: pictureDescriptions)
        case .html:
            let decoded = try decodedText()
            guessedEncoding = decoded.guessedEncodingIdentifier
            if HTMLParser.breaksOff(decoded.text) { report.noteBreakOff() }
            markdown = try HTMLToMarkdownConverter.convert(
                HTMLReaderMode.reading(of: decoded.text, as: htmlArticle), stripDuplicateNavigation: true,
                includesPages: includesPages)
        case .webarchive:
            markdown = try WebArchiveReader.mainPage(of: url).reading(as: htmlArticle).markdown(includesPages: includesPages)
        case .ssml:
            // Read as text, never as SSML for the speech engine (see BookParser).
            markdown = try HTMLToMarkdownConverter.convert(SSMLReader.html(from: url), includesPages: includesPages)
        case .markdown:
            // Already Markdown — use the decoded text as-is. Only a marker of
            // ours that it begins with, as a copy of a content.md does, is left
            // out: how the tables are read is the book's to say (B92).
            var decoded = try decodedText()
            decoded.text = ContentMarkdown.withoutTableMarker(decoded.text)
            guessedEncoding = decoded.guessedEncodingIdentifier
            markdown = decoded.text
        case .webVTT, .subRip, .lrc, .ttml:
            let caption = try TimedTextReader.bookMarkdown(at: url, format: format, policy: encodingPolicy)
            return ExtractedCache(markdown: caption.markdown, guessedEncoding: caption.guessedEncoding)
        case .txt:
            // The same line analysis as the direct parser, written as literal
            // Markdown, so a cached book reads exactly as
            // PlainTextParser.parse(text:) reads it.
            let decoded = try decodedText()
            guessedEncoding = decoded.guessedEncodingIdentifier
            markdown = PlainTextParser.markdown(text: decoded.text, includesPages: includesPages)
        case .docx:
            let document = try DOCXParser.extract(from: url, includesPages: includesPages)
            return ExtractedCache(markdown: document.markdown, report: document.report)
        case .rtf, .rtfd, .doc, .odt, .wordml:
            // One reading gives the Markdown and the names the head of its
            // HTML holds.
            let extraction = try DocumentHTMLReader.extract(from: url, bookFormat: format, includesPages: includesPages)
            return ExtractedCache(
                markdown: extraction.markdown, report: extraction.report, title: extraction.title, author: extraction.author
            )
        case .braille:
            let table = brailleTable ?? BrailleTableCatalog.defaultTableID
            if let gradedBraille {
                // Keep the same page, table version and platform checks.
                markdown = try EBrailleReader.markdown(
                    of: gradedBraille, table: table, recordedVersion: brailleTableVersion, includesPages: includesPages, workingBeside: url
                )
            } else {
                markdown = try BrailleBookReader.markdown(
                    of: url, table: table, recordedVersion: brailleTableVersion, fileCode: brailleFileCode, includesPages: includesPages
                )
            }
        case .daisy:
            let document = try DAISYParser.extract(from: url, includesPages: includesPages)
            return ExtractedCache(markdown: document.markdown, report: document.report)
        case .mobi:
            return extractFromKindle(try MOBIParser.prepareBook(
                url: url, includesPages: includesPages, hybrid: kindleHalf ?? MOBIBook.hybridChoice))
        case .kfx:
            return extractFromKindle(try KFXParser.prepareBook(url: url, includesPages: includesPages))
        case .email:
            markdown = try EmailParser.markdown(url: url)
        case .fictionBook:
            // A FictionBook's chapters are kept as a Kindle book's are (FMT26).
            guard let pictureDescriptions, !pictureDescriptions.pictures.isEmpty else {
                return extractFromKindle(try FictionBookParser.prepareBook(url: url, notesPictures: includesPages))
            }
            let prepared = try FictionBookParser.bookAndPictures(url: url, notesPictures: includesPages)
            let described = try prepared.pictures.markdown(of: prepared.book.chapters, describedBy: pictureDescriptions)
            guard described.wroteAny else { return extractFromKindle(prepared.book) }
            // Read the index from the changed text, as for a described EPUB.
            return ExtractedCache(markdown: chapterMarkdown(prepared.book.chapters, texts: described.markdown))
        case .pdf:
            // The report says how each page was read and names any page
            // whose pictures OCR could not read, so an import warns and
            // keeps the original, and every generation logs those pages.
            let pdf = try PDFTextParser.extract(from: url, includesPages: includesPages, keeping: earlierRecognizedText)
            return ExtractedCache(markdown: pdf.markdown, wholeMarkdown: pdf.wholeMarkdown, report: pdf.report, pageRunFailed: pdf.report.keepsEarlierPages)
        case .spreadsheet:
            // A heading for each sheet and a paragraph for each row (FMT35,
            // FMT36); a spreadsheet has no pages.
            let sheet = try SpreadsheetReader.extract(from: url)
            return ExtractedCache(markdown: sheet.markdown, report: sheet.report)
        case .csv:
            // The same for the one table of a delimited text file (FMT15),
            // decoded as plain text is.
            let decoded = try TextFileDecoder.readDecodedText(at: url, format: format, policy: encodingPolicy)
            guessedEncoding = decoded.guessedEncodingIdentifier
            markdown = try DelimitedTextReader.markdown(text: decoded.text, fileExtension: url.pathExtension)
        case .picture, .comic:
            // Pictures of pages, read by text recognition as a scanned PDF's
            // pages are (FMT34); the report names any page that could not be
            // read, so an import warns and keeps the original.
            let pictures = try PageImageReader.extract(
                from: url, format: format, includesPages: includesPages, keeping: earlierRecognizedText
            )
            return ExtractedCache(
                markdown: pictures.markdown, wholeMarkdown: pictures.wholeMarkdown, report: pictures.report,
                pageRunFailed: pictures.report.keepsEarlierPages
            )
        case .slides:
            // A slide deck as a book of its slides (FMT33, FMT36).
            let deck = try SlideBookReader.extract(from: url, includesPages: includesPages)
            return ExtractedCache(markdown: deck.markdown, report: deck.report)
        case .iworkPages, .iworkKeynote, .iworkNumbers:
            // Apple's three apps' documents, read from their own objects, or
            // from the PDF an old one carries, whose report names any page
            // that could not be read.
            let document = try IWorkDocumentReader.extract(from: url, format: format, includesPages: includesPages)
            return ExtractedCache(markdown: document.markdown, report: document.report)
        case .audio:
            // Audio books don't get text caching
            markdown = ""
        }
        return ExtractedCache(markdown: markdown, report: report, guessedEncoding: guessedEncoding)
    }

    #if os(macOS)
    /// The import's first reading of a standalone file. Start at the file
    /// reader, below the part that consults a package and writes a cache.
    /// Never offer a partial extraction as a successful conversion.
    static func standaloneText(at url: URL, format: BookFormat, suppliedText: DecodedText? = nil) throws
        -> (markdown: String, names: ImportedFileMetadata) {
        let braille = format == .braille ? FileImportService.brailleReading(ofImported: url) : nil
        var names = try ImportedFileMetadata.readForImport(
            from: url, format: format, fallbackTitle: nil, brailleReading: braille.map { ($0.table, $0.fileCode) }
        )
        let preferences = TextMouthRuntime.current.preferences
        let tables = TableExtraction(reading: SpreadsheetPreferences.tableReading(ofNew: format, in: preferences) ?? .commas)
        let margins = DocumentPreferences.marginReading(ofNew: format, in: preferences) ?? .neither
        let read = try MarginReading.$current.withValue(margins) {
            try TableExtraction.$current.withValue(tables) {
                try extractCache(from: url, format: format, brailleTable: braille?.table, brailleTableVersion: nil,
                                 brailleFileCode: braille?.fileCode, encodingPolicy: .guess, includesPages: true,
                                 suppliedText: suppliedText)
            }
        }
        guard read.report.isComplete else { throw CocoaError(.fileReadCorruptFile) }
        if let title = read.title?.nonBlank { names.title = title }
        if let author = read.author?.nonBlank { names.author = author }
        return (finishedText(read.markdown, format: format, tables: tables, includesPages: true).markdown, names)
    }
    #endif

    /// Use the direct EPUB parser's navigation recovery as the cache source.
    /// Chapter markers preserve boundaries; heading annotations preserve TOC
    /// labels and offsets without inserting any extra text into the book.
    ///
    /// A book whose pictures were described (`pictureDescriptions`) has each
    /// description written at its picture's place, as the alternative text
    /// the author left out (`EPUBPictures.markdown(of:describedBy:)`). Its
    /// chapters are then read from that Markdown, as a later load reads
    /// them, since the prepared chapters hold the text without it. A book
    /// with no description to write is read exactly as before, byte for byte.
    /// The notes at pictures without a description (FR62) are written here,
    /// where each chapter's document tells which file an address leads to.
    private static func extractFromEPUB(
        url: URL, includesPages: Bool, pictureDescriptions: PictureDescriptionRecord? = nil
    ) throws -> ExtractedCache {
        let book = try EPUBParser.prepareBook(url: url, includesPages: includesPages)
        var chapterMarkdown = book.chapters.map(\.markdown)
        var chapters: [Chapter]? = book.chapters.map(\.chapter)
        if let pictureDescriptions, !pictureDescriptions.pictures.isEmpty {
            let described = try EPUBPictures(url: url).markdown(of: book.chapters, describedBy: pictureDescriptions)
            if described.wroteAny {
                chapterMarkdown = described.markdown
                chapters = nil
            }
        }
        let noted = PictureMarkdown.notingUndescribed(in: chapterMarkdown, words: pictureNotes(includesPages: includesPages)) {
            EPUBPictures.path(ofPictureAt: $1, inDocument: book.chapters[$0].path) ?? $1
        }
        chapterMarkdown = noted.texts
        if noted.wroteAny { chapters = nil }
        let markdown = Self.chapterMarkdown(book.chapters, texts: chapterMarkdown)
        return ExtractedCache(markdown: markdown, chapters: chapters, report: book.report)
    }

    /// Keeps the chapter titles when picture descriptions change their text.
    private static func chapterMarkdown(_ chapters: [EPUBParser.PreparedChapter], texts: [String]) -> String {
        zip(chapters, texts).map { prepared, markdown in
            "\(chapterMarker(title: prepared.chapter.title))\n\(markdown)"
        }.joined(separator: "\n\n")
    }

    /// The words of the notes at pictures without a description
    /// (`PictureMarkdown.notingUndescribed`); none for a text without pages,
    /// which is the text of before, for the launch's compare.
    private static func pictureNotes(includesPages: Bool) -> ((Int) -> String)? {
        includesPages ? { PictureWording.noDescription(ofPictures: $0) } : nil
    }

    /// The picture descriptions `book`'s package holds, which its text is
    /// written with; nil for a book with none, for a format whose pictures
    /// TextMouth does not describe yet, and for descriptions that cannot be
    /// used (`PictureDescriptionStore` preserves and logs those).
    /// - Throws: the refusal of a read that would download a file
    ///   (`DatalessFiles.isDownloadRefusal`) when the descriptions are only
    ///   in the cloud: the text is not written without them, and the book
    ///   is left for the next pass, as any book in the cloud is.
    private static func pictureDescriptions(of book: Book) throws -> PictureDescriptionRecord? {
        guard book.supportsPictureDescriptions else { return nil }
        switch PictureDescriptionStore.read(from: book.tmbDirectory) {
        case .found(let record):
            return record
        case .inCloud:
            throw POSIXError(.EDEADLK)
        case .missing, .unsupportedVersion, .unusable:
            return nil
        }
    }

    /// A Kindle book (FMT42, FMT52) read by `MOBIParser` or `KFXParser`:
    /// chapter markers preserve its chapters, and heading annotations its
    /// deeper entries, without inserting any extra text into the book, as an
    /// EPUB's do. A MOBI 6 book has no print pages, so none are written
    /// whatever `includesPages` says; a KF8 book's page-break elements and a
    /// KFX book's own print page list are written as pages with it.
    private static func extractFromKindle(_ book: MOBIParser.PreparedBook) -> ExtractedCache {
        let markdown = book.chapters.map { prepared in
            "\(chapterMarker(title: prepared.chapter.title))\n\(prepared.markdown)"
        }.joined(separator: "\n\n")
        return ExtractedCache(markdown: markdown, chapters: book.chapters.map(\.chapter))
    }

    // MARK: - content.md's Chapters

    // The names the app's callers and tests use for content.md's chapters, whose
    // code is `ContentMarkdown`'s, below the app in TextMouthParsers (FR76).
    // Each forwards unchanged.

    /// `ContentMarkdown.chapterMarker(title:)`.
    static func chapterMarker(title: String) -> String {
        ContentMarkdown.chapterMarker(title: title)
    }

    /// `ContentMarkdown.cacheText(from:at:tables:)`.
    static func cacheText(from bytes: Data, at url: URL, tables: TableReading?) throws -> String {
        try ContentMarkdown.cacheText(from: bytes, at: url, tables: tables)
    }

    /// `ContentMarkdown.parseMultiChapterMarkdown(_:bookTitle:bookAuthor:contentIndex:)`.
    static func parseMultiChapterMarkdown(
        _ markdown: String,
        bookTitle: String,
        bookAuthor: String,
        contentIndex: BookContentIndex? = nil
    ) -> DocumentContent {
        ContentMarkdown.parseMultiChapterMarkdown(
            markdown, bookTitle: bookTitle, bookAuthor: bookAuthor, contentIndex: contentIndex
        )
    }

    /// `ContentMarkdown.parseMultiChapterMarkdownRefusing(_:bookTitle:bookAuthor:contentIndex:)`.
    static func parseMultiChapterMarkdownRefusing(
        _ markdown: String,
        bookTitle: String,
        bookAuthor: String,
        contentIndex: BookContentIndex? = nil
    ) throws -> DocumentContent {
        try ContentMarkdown.parseMultiChapterMarkdownRefusing(
            markdown, bookTitle: bookTitle, bookAuthor: bookAuthor, contentIndex: contentIndex
        )
    }

    /// `ContentMarkdown.parseMultiChapterMarkdownNamingRefusal(_:bookTitle:bookAuthor:contentIndex:)`.
    static func parseMultiChapterMarkdownNamingRefusal(
        _ markdown: String,
        bookTitle: String,
        bookAuthor: String,
        contentIndex: BookContentIndex? = nil
    ) throws -> DocumentContent {
        try ContentMarkdown.parseMultiChapterMarkdownNamingRefusal(
            markdown, bookTitle: bookTitle, bookAuthor: bookAuthor, contentIndex: contentIndex
        )
    }

    /// `ContentMarkdown.RefusedChapter`.
    typealias RefusedChapter = ContentMarkdown.RefusedChapter

    /// `ContentMarkdown.keptRawLogTag`.
    static let keptRawLogTag = ContentMarkdown.keptRawLogTag

    /// `ContentMarkdown.documentTitle(of:bookTitle:)`.
    static func documentTitle(of chapters: [Chapter], bookTitle: String) -> String {
        ContentMarkdown.documentTitle(of: chapters, bookTitle: bookTitle)
    }

    /// `ContentMarkdown.splitChapters(_:)`.
    static func splitChapters(_ markdown: String) -> [(title: String, content: String)] {
        ContentMarkdown.splitChapters(markdown)
    }
}
