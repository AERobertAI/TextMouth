import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Metadata Refresh

/// What the metadata refresh read of one book: the values its file names
/// now for the fields the refresh may replace
/// (`Book.MetadataField.refreshable`), on their way to the book's row. A
/// field the file names no value for, or that its format keeps none of, is
/// absent; the author is there only when the file names someone, never as
/// the placeholder.
struct MetadataReading: Sendable {
    let bookID: UUID
    let named: Book.MetadataValues
    /// The file's complete list, when it named more than one author.
    let authors: [String]?
    /// Names read separately, never recovered by splitting a comma.
    let narrators: [String]?

    /// The reading of `bookID`'s file, which names `named`, or nothing.
    init(bookID: UUID, named: Book.MetadataValues = [:], authors: [String]? = nil, narrators: [String]? = nil) {
        self.bookID = bookID
        self.named = named
        self.authors = authors
        self.narrators = narrators
    }

    /// What `metadata`, read from `bookID`'s file with an empty fallback
    /// title (`ImportedFileMetadata.read(from:format:fallbackTitle:)`),
    /// names: a title the file names, an author other than the
    /// placeholder and the publication details and credits it gives.
    init(bookID: UUID, read metadata: ImportedFileMetadata) {
        var named = metadata.details.values
        if !metadata.title.isEmpty {
            named[.title] = metadata.title
        }
        if !Book.isUnknownAuthor(metadata.author) {
            named[.author] = metadata.author
        }
        named[.language] = metadata.language?.nonBlank
        named[.isbn] = metadata.isbn?.nonBlank
        named[.publisher] = metadata.publisher?.nonBlank
        named[.publicationDate] = metadata.publicationDate?.nonBlank
        self.init(bookID: bookID, named: named, authors: metadata.details.authors, narrators: metadata.details.narrators)
    }
}

/// The launch pass that reads a book's file again for its metadata when an
/// older metadata reader read it (`Book.metadataReaderVersion`).
extension LibraryViewModel {

    /// Whether the refresh reads `book`'s file again: its row was stamped by
    /// an older reader than `ImportedFileMetadata.readerVersion`, or by
    /// none, as every row was before readers were versioned. Never for a
    /// feed's item (FR11), whose title and author come from its feed.
    nonisolated static func needsMetadataRefresh(_ book: Book) -> Bool {
        !book.isFeedItem
            && SemanticVersion.isOutdated(stored: book.metadataReaderVersion, current: ImportedFileMetadata.readerVersion(for: book.format))
            // A protected book's file cannot be read without its password
            // (FR41); asked last, since it looks at the file.
            && !book.isPasswordProtected
    }

    /// The fields of `book` the refresh replaces with what its file names
    /// (`reading`), each with its new value.
    ///
    /// A field the user edited by hand (`Book.handEdits`) is never
    /// replaced. For a row whose record of hand edits has been kept since
    /// its import (`Book.HandEdits.sinceImport`), every other refreshable
    /// field the file names a value for is replaced, so a better reading
    /// reaches every value the import read. For any other row, whose
    /// unrecorded fields may hold edits nothing recorded (every row from
    /// before October 7, 2026, with or without a record begun by an edit
    /// since), only an author at the placeholder is replaced, and only by
    /// a name. A missing field first offered in FR133 can still be filled:
    /// no earlier editor could have cleared it. A value the row already
    /// holds is not counted.
    ///
    /// The series, its number, and the narrator (FR110, FR114) are taken on
    /// every row, since each of their edits has been recorded from the
    /// first. The number goes with its series: the file's is not put beside
    /// a series the person typed, and one the file doesn't name goes when
    /// the series does. "3" in the file is no better reading of a row's "03":
    /// a converted audiobook's file holds only the number itself (FU121).
    nonisolated static func refreshedValues(of book: Book, from reading: MetadataReading) -> Book.MetadataValues {
        let typed = book.fieldsEditedByHand
        let keptSinceImport = book.handEdits?.sinceImport ?? false
        let row = Book.MetadataField.values(in: book.editableMetadata)
        var named = reading.named
        if let series = named[.series], series != row[.series] {
            if typed.contains(.series) {
                named[.seriesNumber] = nil
            } else if named[.seriesNumber] == nil, row[.seriesNumber] != nil {
                named[.seriesNumber] = ""
            }
        }
        var values: Book.MetadataValues = [:]
        for field in Book.MetadataField.refreshable {
            guard let read = named[field], read != row[field], !typed.contains(field) else { continue }
            if field == .seriesNumber, let number = Int(read), number == row[field].flatMap({ Int($0) }) { continue }
            let replaceable: Bool
            if Book.MetadataField.details.contains(field) {
                replaceable = !book.hasUnreadableDetails
            } else if row[field] == nil, field == .language || field == .isbn
                        || (book.format != .epub && (field == .publisher || field == .publicationDate)) {
                // Older EPUB editors already let someone clear the publisher
                // and date. Preserve their absence as well as an empty value.
                replaceable = true
            } else {
                replaceable = keptSinceImport || (field == .author && Book.isUnknownAuthor(row[.author] ?? ""))
            }
            if replaceable { values[field] = read }
        }
        return values
    }

    /// Reads again, off the main thread, the file of every book an older
    /// reader read (`needsMetadataRefresh(_:)`), with the reader imports use
    /// (`ImportedFileMetadata.read`), and then gives the rows what was read
    /// in one change of the library and one save
    /// (`applyMetadataReadings(_:)`): the fields the file names that the
    /// row may take (`refreshedValues(of:from:)`), and the reader's version
    /// on every row read. Runs at launch before the text cache batch, and
    /// takes a few seconds for several hundred books.
    ///
    /// Each read is storage work (TODO S04): a data-directory move waits
    /// for the one under way and holds the rest until it has published, and
    /// a book listed before the move is then read in the new data directory.
    /// A book whose files are in the cloud is left as it is, unstamped, and
    /// counted in the pass's one `MAINTENANCE_SKIPPED_IN_CLOUD` line (FR02),
    /// to be read once its files are on this Mac.
    /// - Parameters:
    ///   - access: How the pass reaches the books' files: `live` in the app;
    ///     tests pass one that pretends files are in the cloud.
    ///   - completion: Called on the main actor once the pass has ended and
    ///     the rows have what it read.
    func refreshOutdatedMetadata(
        access: MaintenanceFileAccess = .live,
        then completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        let books = library.books.filter(Self.needsMetadataRefresh)
        // A second scene must not start the same pass again: the pass under
        // way reads every row the second would have.
        guard !isRefreshingMetadata, !books.isEmpty else {
            completion?()
            return
        }
        isRefreshingMetadata = true
        // Weak here too: a strong capture would hold the library until the
        // pass ends, though the closure below is written for its going.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let boundary = StorageBoundary.shared
            let skips = CloudSkips(.metadataRefresh)
            // A book may be replaced under the same ID while other files
            // are read. Keep its original row to recognize that change.
            var readings: [UUID: (source: Book, reading: MetadataReading)] = [:]
            for listed in books {
                let reading = autoreleasepool {
                    boundary.perform(.metadataRefresh) { _ in
                        // The book as listed when the pass began, with its
                        // paths in the data directory in use now.
                        Self.readMetadataAgain(of: boundary.rebasedToCurrent(listed), access: access, skips: skips)
                    }
                }
                if let reading {
                    readings[reading.bookID] = (listed, reading)
                }
            }
            skips.log()
            let read = readings
            DispatchQueue.main.async { [weak self] in
                self?.applyMetadataReadings(read)
                self?.isRefreshingMetadata = false
                completion?()
            }
        }
    }

    /// What `book`'s file names now, read on the pass's thread with the
    /// reader imports use, or nil when the book is left as it is: its file
    /// is missing, for a launch that finds it; or its files are in the
    /// cloud, counted in `skips`, or went there while it was read, so
    /// nothing read in part is kept (FR02); or TextMouth ended as it read
    /// the file (`ReadingNotes`). A book whose format keeps no
    /// metadata in its file is not looked at and is read as naming
    /// nothing. A folder of tracks has no title or author of its own, and
    /// names a series and a narrator in its first track's tags, which count
    /// only where the row has none: the row's may be those of the DAISY book
    /// or the EPUB the tracks came from, which knows its narrator better.
    nonisolated private static func readMetadataAgain(
        of book: Book,
        access: MaintenanceFileAccess,
        skips: CloudSkips
    ) -> MetadataReading? {
        guard ImportedFileMetadata.readsFile(of: book.format) else {
            return MetadataReading(bookID: book.id)
        }
        let file = book.bookFileURL
        do {
            try access.requireOnThisMac(book, reading: .content)
            guard access.presence(of: file) == .present, !ReadingNotes.closedTextMouth(book) else { return nil }
            let reading = try access.read(file) { ReadingNotes.whileReading(book) {
                var isFolder: ObjCBool = false
                guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) else {
                    return MetadataReading(bookID: book.id)
                }
                if isFolder.boolValue {
                    guard book.format.isAudio else { return MetadataReading(bookID: book.id) }
                    let tracks = ImportedFileMetadata.details(ofTracksIn: file, scan: .package)
                    let lacking = book.details.over(tracks).values.keepingEntries { book.details[$0.key] == nil }
                    return MetadataReading(bookID: book.id, named: lacking, narrators: tracks.narrators)
                }
                // With an empty fallback title, a file that names no title
                // reads as naming none, where an import would list the
                // book under its file's name.
                // A braille book's title page is read with the table and the
                // file characters the book was imported with.
                let braille = book.brailleTable.map { (table: $0, fileCode: book.brailleFileCode) }
                let read = ImportedFileMetadata.read(
                    from: file, format: book.format, fallbackTitle: "", brailleReading: braille)
                return MetadataReading(bookID: book.id, read: read)
            } }
            // A file that went to the cloud while it was read may have been
            // read in part, so nothing read from it is kept.
            try access.requireOnThisMac(book, reading: .content)
            return reading
        } catch {
            // Only a refusal is thrown here: reading metadata never throws.
            if DatalessFiles.isDownloadRefusal(error) {
                skips.record(book)
            }
            return nil
        }
    }

    /// Gives the rows what the pass read, in one change of the library and
    /// one save: the fields each row may take from what its file names
    /// (`refreshedValues(of:from:)`), asked here, of the rows as they are
    /// now, because a field edited by hand while the pass ran is recorded
    /// on its row by then and stays; and the reader's version on every row
    /// read. The refresh records no edit of its own: a row without a
    /// record of hand edits keeps none. A row with a field replaced has its
    /// record written too, as any edit of it would; a row only stamped has
    /// not, so a library of hundreds of books writes nothing for them: the
    /// stamp reaches each record with the book's next save, and a library
    /// rebuilt from its records before then reads those books again once.
    /// One `METADATA_REFRESH` line in the debug log counts the books read,
    /// the fields replaced, and the rows they were replaced on. A book no
    /// longer in the library or replaced while the pass ran is skipped.
    func applyMetadataReadings(_ readings: [UUID: (source: Book, reading: MetadataReading)]) {
        guard !readings.isEmpty else { return }
        var books = library.books
        var changed: [Book] = []
        var replaced = 0
        for index in books.indices {
            // Protect keeps the ID and first author. Never stamp a new
            // edition or put private names back in its public row (B398).
            // A library move alone leaves both checksum and format intact.
            let current = books[index]
            guard let (source, reading) = readings[current.id],
                  current.md5Hash == source.md5Hash, current.format == source.format,
                  !current.isProtectedForDisplay else { continue }
            books[index].metadataReaderVersion = ImportedFileMetadata.readerVersion(for: books[index].format)
            let values = Self.refreshedValues(of: books[index], from: reading)
            for (field, value) in values {
                field.set(value, in: &books[index])
            }
            // A better reading can add names even when the old first name
            // was right. Compare after the ordinary refresh has protected
            // edits made while the file was being read, including older
            // rows whose edits TextMouth did not yet record.
            let row = books[index]
            var changedList = false
            if let authors = reading.authors, authors.first == row.author,
               !row.fieldsEditedByHand.contains(.author), !row.hasUnreadableDetails,
               row.details.authors != authors {
                books[index].details.authors = authors
                changedList = true
                if values[.author] == nil { replaced += 1 }
            }
            if let narrators = reading.narrators, narrators.joined(separator: ", ") == row.details[.narrator],
               !row.fieldsEditedByHand.contains(.narrator), !row.hasUnreadableDetails, row.details.narrators != narrators {
                books[index].details.narrators = narrators
                changedList = true
                if values[.narrator] == nil { replaced += 1 }
            }
            if values.isEmpty && !changedList { continue }
            changed.append(books[index])
            replaced += values.count
        }
        library.books = books
        save()
        for row in changed {
            LibraryPersistenceService.saveBookInfo(for: row)
        }
        DiagnosticLog.event(.storage, Self.metadataRefreshLogLine(read: readings.count, replaced: replaced, rows: changed.count))
    }

    /// The `METADATA_REFRESH` line: how many books were read again, and how
    /// many fields were replaced on how many of them.
    nonisolated static func metadataRefreshLogLine(read: Int, replaced: Int, rows: Int) -> String {
        "METADATA_REFRESH: read \(CountWording.books(read)) again; "
            + "replaced \(CountWording.phrase(replaced, singular: "field", plural: "fields")) of \(rows)"
    }
}
