import Foundation
import TextMouthBase
import TextMouthParsers

/// The record of a book kept inside its .tmb package: its metadata, reading
/// state, bookmarks, and content index.
///
/// Two files hold it (PERF15). bookInfo.json holds everything but the
/// content index, about a kilobyte, so the save the reader makes every 30
/// seconds of playback writes only that. The content index, which can run
/// to hundreds of kilobytes and changes only when the book is analyzed or
/// imported, has a file of its own beside it, contentIndex.json
/// (`TextMouthPaths.contentIndexPath(in:)`).
///
/// Older versions of TextMouth kept the index inside bookInfo.json. Such a
/// record still loads with its index, and the next save of the book moves
/// the index into contentIndex.json. An index found inside bookInfo.json
/// wins over contentIndex.json: TextMouth no longer writes one there, so
/// either an older version wrote it after the file was written, or a save
/// that would have replaced it was interrupted, and either way it is the
/// index the record's analysis fields describe. An older version reading a
/// record written since finds no index in it and builds the book's index
/// once, as for any book without one, keeping it inside bookInfo.json, from
/// where the next save here moves it out again.
///
/// A record keeps the keys it does not know (V04, `UnknownKeys`): those of
/// bookInfo.json's top level here (`unknownKeys`), and those of its
/// metadata and its state in each of them. A save of a book's state writes
/// a new record from the book's row, and takes all three from the record it
/// replaces (`Book.bookInfo(replacing:contentIndex:revisionFloor:)`).
///
/// The metadata and the state are boxed (`Boxed`): a record is mostly handed
/// on, inside a dozen other types, and each would copy their eighty
/// references one by one (R08).
struct BookInfo: Codable, KeepsUnknownKeys {
    @Boxed var metadata: BookMetadata
    @Boxed var state: BookState
    var bookmarks: [Bookmark]
    /// Versioned chapter/heading/statistics index. Kept per package rather than
    /// in library.json so startup does not decode every heading in the library.
    /// On disk it lives in contentIndex.json; bookInfo.json holds it only as
    /// an older version of TextMouth wrote it (see the type's notes).
    var contentIndex: BookContentIndex?
    /// The top-level keys of bookInfo.json that this TextMouth does not
    /// know (V04), written back as they were; none in a record made here.
    var unknownKeys = UnknownKeys()
    /// Only during removal, the restored package can reach disk before
    /// the library index. Keep the row's own extra fields separate from
    /// this record's until that index is safe.
    var passwordChangeRow: RetainedFields?
    /// The reading keys of the protected files this plain book was, kept
    /// from Remove Password on: a note that another device sealed before
    /// the plain file reached it opens with one. The text lies open by
    /// then, so they protect nothing. A protected book's record has none.
    var noteKeys: [Data]?

    /// The keys of bookInfo.json. The content index is only ever read under
    /// its key, from a record an older version wrote; it is never written.
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case metadata
        case state
        case bookmarks
        case contentIndex
        case passwordChangeRow
        case noteKeys
    }

    /// The names of bookInfo.json's keys that this version knows. The
    /// content index's is one of them, so an index an older version kept
    /// inside the record is never kept a second time as an unknown key.
    private static let knownKeyNames = CodingKeys.names

    /// What bookInfo.json holds, for the scan that says whether a record
    /// can hold unknown keys (`StoredKeyScan`). A content index an older
    /// version kept inside the record is not described: it holds
    /// fingerprints, which keep unknown keys, so a record with one is
    /// always looked through.
    static let keySchema = StoredKeySchema(
        names: knownKeyNames,
        objects: [
            CodingKeys.metadata.stringValue: BookMetadata.keySchema,
            CodingKeys.state.stringValue: BookState.keySchema,
            CodingKeys.bookmarks.stringValue: Bookmark.keySchema,
        ],
        undescribed: [CodingKeys.contentIndex.stringValue, CodingKeys.passwordChangeRow.stringValue, CodingKeys.noteKeys.stringValue]
    )

    init(
        metadata: BookMetadata = BookMetadata(),
        state: BookState = BookState(),
        bookmarks: [Bookmark] = [],
        contentIndex: BookContentIndex? = nil
    ) {
        self.metadata = metadata
        self.state = state
        self.bookmarks = bookmarks
        self.contentIndex = contentIndex
    }

    /// Decodes a package's bookInfo.json. `BookState` repairs what it can
    /// check on its own; the per-book speed also depends on the format, so
    /// its range is applied here, once the metadata is known.
    ///
    /// The metadata and the state are read with the keys each does not
    /// know (`WithUnknownKeys`, V04), and the record's own are kept too.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        metadata = try container.decode(WithUnknownKeys<BookMetadata>.self, forKey: .metadata).value
        state = try container.decode(WithUnknownKeys<BookState>.self, forKey: .state).value
        bookmarks = try container.decode([Bookmark].self, forKey: .bookmarks)
        contentIndex = try container.decodeIfPresent(BookContentIndex.self, forKey: .contentIndex)
        passwordChangeRow = try container.decodeIfPresent(RetainedFields.self, forKey: .passwordChangeRow)
        noteKeys = try container.decodeIfPresent([Data].self, forKey: .noteKeys)
        state.applyLocalSpeedRange(
            isAudio: metadata.format.isAudio,
            codingPath: container.codingPath + [CodingKeys.state]
        )
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
    }

    /// Encodes the record as bookInfo.json holds it: its metadata, state,
    /// and bookmarks, each after the keys this version does not know (V04).
    /// The content index is never encoded here; it is written to
    /// contentIndex.json (`save(to:)` and `saveRecord(to:)`).
    func encode(to encoder: Encoder) throws {
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(WithUnknownKeys(metadata), forKey: .metadata)
        try container.encode(WithUnknownKeys(state), forKey: .state)
        try container.encode(bookmarks, forKey: .bookmarks)
        try container.encodeIfPresent(passwordChangeRow, forKey: .passwordChangeRow)
        try container.encodeIfPresent(noteKeys, forKey: .noteKeys)
    }

    /// Takes the keys `stored`, the record this one replaces, holds that
    /// this TextMouth does not know (V04): the record's own, its
    /// metadata's, and its state's. This record is made from the book's row
    /// (`Book.makeBookInfo()`), which knows nothing of them, so without
    /// this every save of a book would drop what a later TextMouth keeps in
    /// its record. The places inside (the reading position, the bookmarks,
    /// the skipped headings) and the other nested records carry their own
    /// unknown keys with them, from the row.
    ///
    /// Nothing is taken from a record of another book, as an old package
    /// two books shared can hold (`Book.takeStandingReadingState(of:)`
    /// checks the same): what a later TextMouth noted there is not this
    /// book's.
    mutating func keepUnknownKeys(of stored: BookInfo) {
        guard stored.metadata.bookID == metadata.bookID else { return }
        unknownKeys = stored.unknownKeys
        metadata.unknownKeys = stored.metadata.unknownKeys
        state.unknownKeys = stored.state.unknownKeys
    }

    /// Serializable forms of the two parts of UnknownKeys. A later
    /// value of the same key always takes precedence.
    struct RetainedFields: Codable {
        var members: [String: JSONValue] = [:]
        var unreadable: [String: JSONValue] = [:]

        /// Fold in the values found at this save.
        mutating func take(_ keys: UnknownKeys) {
            members.merge(keys.members) { _, newer in newer }
            unreadable.merge(keys.unreadable) { _, newer in newer }
        }

        /// Restore them over the fields of the original document.
        func restore(over keys: inout UnknownKeys) {
            var result = UnknownKeys(keys.members.merging(members) { _, newer in newer })
            result.unreadable = keys.unreadable.merging(unreadable) { _, newer in newer }
            keys = result
        }
    }
}

/// Built-in and user-editable metadata for a book
struct BookMetadata: Codable, KeepsUnknownKeysBesideSynthesizedCoding {
    var title: String
    var author: String
    var format: BookFormat
    var md5Hash: String
    /// The original before an audio edit, for the duplicate question (FU126).
    @LenientOptional var audioImportHash: String? = nil
    var dateAdded: Date
    var lastOpened: Date?
    /// Original filename of the imported book
    var originalFileName: String
    /// The folder path within the library (virtual folder assignment)
    var folderPath: String
    /// UUID of the book (stable across sessions)
    var bookID: UUID
    /// Path to the original source file this book was imported from (if known)
    var sourceFilePath: String?

    // EPUB-specific metadata (populated when available)
    var publisher: String?
    var publicationDate: String?
    var isbn: String?
    var language: String?
    var epubIdentifier: String?
    var epubVersion: String?

    // Audio-specific metadata (populated from file tags when available)
    var audioAlbum: String?
    var audioGenre: String?
    var audioYear: String?

    /// The version of the metadata reader that last read the book's file
    /// for its title and author (`Book.metadataReaderVersion`); nil in a
    /// record written before readers were versioned.
    var metadataReaderVersion: String?

    /// Which of the book's metadata fields the user edited by hand, and
    /// since when (`Book.handEdits`); nil in a record written before edits
    /// were recorded, and for a book made by an import that begins no
    /// record (a feed's download, a recording, New from Text, an audio or
    /// DAISY archive) until an edit is recorded. A file imported since then
    /// begins an empty record (`Book.HandEdits.noneSinceImport`).
    var handEdits: Book.HandEdits?

    /// The book's series, its number there, and its narrator, and which of
    /// them the person typed (FR110, FR114): the row's field
    /// (`Book.details`); nil for a book with none, and left out of the file
    /// then. Details that cannot be read are nil and do not fail the record.
    @LenientOptional var details: BookDetails? = nil

    /// The feed item the book was downloaded from (FR03), for a podcast
    /// episode or an article; nil for every other book. Never in
    /// library.json: a row carries it only while its book belongs to its
    /// feed, in the feed's own index (`Book.feedLink`, FR11). Each save of
    /// the book's state writes the row's link, or carries this one forward
    /// when the row has none (`Book.bookInfo(replacing:contentIndex:revisionFloor:)`).
    var feedLink: FeedBookLink? = nil

    /// The braille table a braille book's text was read with (FMT21): the
    /// row's field (`Book.brailleTable`), by its stored value ("mac:" before
    /// the file name of one of this Mac's tables), nil for every other book
    /// and for a record written before braille books.
    var brailleTable: String? = nil
    /// The liblouis version of this Mac's tables the book was read with
    /// (`Book.brailleTableVersion`, review R2); nil for a bundled table and
    /// for a record written before it was kept.
    var brailleTableVersion: String? = nil
    /// Who chose the braille table (`Book.brailleTableOrigin`, brfguess):
    /// `.guessed` when the import found the book clearly English Braille,
    /// American Edition and read it so; nil for every other book and for a
    /// record written before guesses were kept. A value that cannot be read
    /// is nil, as the row's is, and does not fail the record.
    @LenientOptional var brailleTableOrigin: BrailleTableOrigin? = nil
    /// The braille file characters a BRF or BRL book's file writes its cells
    /// in (braillecodes): the row's field (`Book.brailleFileCode`), by the
    /// code's id, kept here too, where it stands over a row that lags behind
    /// it (`BrailleFileCodeRecord.standing(row:recorded:)`). Nil for every
    /// book that records none and for a record written before it was kept;
    /// an id this TextMouth does not know is kept exactly as it is stored. A
    /// value that cannot be read is nil, as the row's is, and does not fail
    /// the record.
    @LenientOptional var brailleFileCode: String? = nil

    /// The encoding a text book's file was guessed to be in (FMT16): the
    /// row's field (`Book.textEncoding`), by its identifier in
    /// `TextEncodingCatalog`; nil for every book whose bytes named their
    /// encoding or that Windows-1252 reads correctly, and for a record
    /// written before guesses were kept. A value that cannot be read is nil,
    /// as the row's is, and does not fail the record. It holds the
    /// listener's choice too (encodingchoice).
    @LenientOptional var textEncoding: String? = nil
    /// Who decided `textEncoding` (encodingchoice): the row's field
    /// (`Book.textEncodingSource`); nil for the import, and for a record
    /// written before the listener could choose. A value that cannot be read
    /// is nil, as the row's is, and does not fail the record.
    @LenientOptional var textEncodingSource: TextEncodingSource? = nil

    /// How an HTML book's page is read (FR67): the row's field
    /// (`Book.htmlReading`); nil for every book that records none, which
    /// reads the whole page. A value that cannot be read is nil, as the
    /// row's is, and does not fail the record.
    @LenientOptional var htmlReading: HTMLReading? = nil
    /// How the book's tables are read (B26, FR58): the row's field
    /// (`Book.tableReading`), kept here too, so a row that lost it takes it
    /// back and a content.md read again reads its tables as before; nil for
    /// every book that records none, which reads one space between a row's
    /// cells, or a spreadsheet's commas without its columns' names, and left
    /// out of the file then. A value that cannot be read is
    /// nil, as the row's is, and does not fail the record.
    @LenientOptional var tableReading: TableReading? = nil
    /// The book's reading of headers, footers, comments and slide numbers
    /// (DR15, DR16). Keep `Book.marginReading` here for the same reason as
    /// `tableReading`. A book with no choice on record omits the field.
    @LenientOptional var marginReading: MarginReading? = nil
    /// The web address the book was added from, and what its server said
    /// of the copy it holds (FR67): the row's field (`Book.webSource`); nil
    /// for every other book, and left out of the file then. A value that
    /// cannot be read is nil and does not fail the record.
    @LenientOptional var webSource: WebSource? = nil

    /// When Move to Library… made this book, a feed's download, a book of
    /// the library's own (FR11's branch D): the book's own word that it is
    /// the library's, which no feed's record can contradict (risk 4 of
    /// LOCAL-FIRST-LIBRARY-RESEARCH-2026-11-13.md). Another Mac's record of
    /// the feed, written whole from memory, can still call the item
    /// downloaded; the launch's move of downloads made before FR11 into
    /// their feeds passes over a book whose record holds this note
    /// (`LibraryViewModel.downloadsToMoveIntoTheirFeeds(records:access:)`),
    /// so its file is never its feed's again for a rule to delete. Only Move
    /// to Library… writes it; every later save of the record carries it
    /// forward (`Book.bookInfo(replacing:contentIndex:revisionFloor:...)`),
    /// as the feed link is. Nil for every other book, and left out of the
    /// file then, so their records are exactly as before; a value that
    /// cannot be read is nil and does not fail the record. An older
    /// TextMouth drops it when it next writes the record.
    @LenientOptional var movedToLibrary: Date? = nil

    /// The keys of the stored metadata that this TextMouth does not know
    /// (V04), written back as they were; none in metadata made here. The
    /// synthesized coding passes them over: `BookInfo` reads and writes
    /// them beside the fields (`WithUnknownKeys`).
    var unknownKeys = UnknownKeys()

    /// Whether `name` is a key of the stored metadata that this version
    /// knows (`KeepsUnknownKeysBesideSynthesizedCoding`).
    static func isCodingKey(_ name: String) -> Bool {
        CodingKeys(stringValue: name) != nil
    }

    /// What stored metadata holds, for the scan that says whether a record
    /// can hold unknown keys (`StoredKeyScan`).
    static let keySchema = StoredKeySchema(
        isKnown: { BookMetadata.isStoredKey($0) },
        objects: [
            "handEdits": Book.HandEdits.keySchema,
            "details": BookDetails.keySchema,
            "feedLink": FeedBookLink.keySchema,
            "webSource": WebSource.keySchema,
        ]
    )

    init(
        title: String = "Untitled", // l10n: no (stored id: the library keeps this placeholder title as written)
        author: String = Book.unknownAuthor,
        format: BookFormat = .txt,
        md5Hash: String = "",
        dateAdded: Date = Date(),
        lastOpened: Date? = nil,
        originalFileName: String = "",
        folderPath: String = "",
        bookID: UUID = UUID(),
        sourceFilePath: String? = nil,
        publisher: String? = nil,
        publicationDate: String? = nil,
        isbn: String? = nil,
        language: String? = nil,
        epubIdentifier: String? = nil,
        epubVersion: String? = nil,
        audioAlbum: String? = nil,
        audioGenre: String? = nil,
        audioYear: String? = nil,
        metadataReaderVersion: String? = nil,
        handEdits: Book.HandEdits? = nil
    ) {
        self.title = title
        self.author = author
        self.format = format
        self.md5Hash = md5Hash
        self.dateAdded = dateAdded
        self.lastOpened = lastOpened
        self.originalFileName = originalFileName
        self.folderPath = folderPath
        self.bookID = bookID
        self.sourceFilePath = sourceFilePath
        self.publisher = publisher
        self.publicationDate = publicationDate
        self.isbn = isbn
        self.language = language
        self.epubIdentifier = epubIdentifier
        self.epubVersion = epubVersion
        self.audioAlbum = audioAlbum
        self.audioGenre = audioGenre
        self.audioYear = audioYear
        self.metadataReaderVersion = metadataReaderVersion
        self.handEdits = handEdits
    }
}

/// Reading state and computed book data
struct BookState: Codable, KeepsUnknownKeysBesideSynthesizedCoding {
    var readingPosition: ReadingPosition?
    var totalWordCount: Int?
    var totalCharacterCount: Int?
    /// Whether the book has been opened (read) at least once
    var isNew: Bool
    /// The name of the .tmb directory (e.g. "Title-Author-123456.tmb")
    var tmbDirectoryName: String
    /// When playback was last started (for rewind-on-resume elapsed time)
    var lastPlaybackStarted: Date?
    /// When playback was last stopped/paused (for rewind-on-resume elapsed time)
    var lastPlaybackStopped: Date?
    /// Per-book voice ID override (nil = use global setting)
    var localVoiceID: String?
    /// Per-book WPM override (nil = use global setting)
    var localWPM: Double?
    /// Per-book pitch multiplier override (nil = use global setting, range 0.5–2.0)
    var localPitch: Double?
    /// The book's choice of pause in seconds, including a return to Settings.
    var localHeadingPause: Double?
    /// Heading IDs that should be skipped during playback (`Heading.id`),
    /// which all older builds keep; `skippedHeadings` follows every change
    /// to them (T06), as `Book`'s do.
    var skippedHeadingIDs: [String]? {
        didSet { skippedHeadings = SkippedHeading.inStep(with: skippedHeadingIDs, keeping: skippedHeadings) }
    }
    /// The headings skipped during playback, in step with
    /// `skippedHeadingIDs` (`Book.skippedHeadings`, T06).
    var skippedHeadings: [SkippedHeading]?
    /// The skipped headings that wait, naming no heading, kept apart from
    /// `skippedHeadingIDs` (`Book.waitingSkippedHeadings`, T06's branch D).
    var waitingSkippedHeadings: [SkippedHeading]?
    /// Per-book end-of-book behavior override (nil = use global setting)
    var localEndOfBookBehavior: String?
    /// Per-book forward navigation unit override (nil = use global setting)
    var localSkipForwardUnit: String?
    /// Per-book backward navigation unit override (nil = use global setting)
    var localSkipBackwardUnit: String?
    /// How much of the book's formatted text shows at once (`Book.formattedTextScope`, FR95)
    var formattedTextScope: String?
    /// Manual sort order within folder (lower = earlier)
    var manualSortOrder: Int?
    /// Total audio duration in seconds (audio books only)
    var audioDuration: TimeInterval?
    /// Version of the content.md cache format used when the cache was generated
    var cacheFormatVersion: String?
    /// Version of the persisted BookContentIndex in this package.
    var contentIndexVersion: String?
    /// The fingerprints of the source and content.md the text cache was
    /// written from, kept with the cache's format version (see
    /// `Book.textCacheFingerprint`). A load checks the package's files
    /// against these before it trusts the cache or the index.
    var textCacheFingerprint: TextCacheFingerprint?
    /// The edit of the book's text that content.md holds, if the user made
    /// one with Edit Text (`Book.editedText`, B12). Kept in the record so a
    /// library rebuilt from its records still refuses to read the book's
    /// file over the user's text.
    var editedText: EditedText?
    /// The page reader that wrote content.md (`Book.pageReaderVersion`,
    /// PG09). Kept in the record so a library rebuilt from its records
    /// re-reads only the books whose content.md predates their format's
    /// pages.
    var pageReaderVersion: String?
    /// What the package's transcript is, for a transcribed audiobook
    /// (FR05): its layout version, language, and date, so knowing whether a
    /// book has a transcript never means reading transcript.json or the
    /// content index. Only the package record holds it; library.json does
    /// not, and a library row never carries it. It follows the content
    /// index's transcript text: a write carrying an index notes that index's
    /// transcript, and every other save of the book's state keeps the note
    /// the record holds (`Book.bookInfo(replacing:contentIndex:revisionFloor:)`).
    /// Nil for any other book.
    var transcript: TranscriptNote?
    /// How many times this record has been written. Every write of
    /// bookInfo.json stores at least one more than the record it replaces
    /// (`Book.bookInfo(replacing:contentIndex:revisionFloor:)`), so of two
    /// writes the later carries the higher revision, across restarts too.
    /// Nil in a record written before revisions were kept, which counts as 0.
    var revision: Int?

    /// The keys of the stored state that this TextMouth does not know
    /// (V04), written back as they were; none in a state made here. The
    /// synthesized encoder passes them over, and the decoder below does not
    /// read them: `BookInfo` reads and writes them beside the fields
    /// (`WithUnknownKeys`).
    var unknownKeys = UnknownKeys()

    /// Whether `name` is a key of the stored state that this version knows
    /// (`KeepsUnknownKeysBesideSynthesizedCoding`).
    static func isCodingKey(_ name: String) -> Bool {
        CodingKeys(stringValue: name) != nil
    }

    /// What a stored state holds, for the scan that says whether a record
    /// can hold unknown keys (`StoredKeyScan`). The members are named as
    /// the file names them, here and in the metadata: the synthesized
    /// coding keys cannot be read in this initializer, and
    /// `UnknownKeysTests` fails for a name that is wrong or missing.
    static let keySchema = StoredKeySchema(
        isKnown: { BookState.isStoredKey($0) },
        objects: [
            "readingPosition": ReadingPosition.keySchema,
            "skippedHeadings": SkippedHeading.keySchema,
            "waitingSkippedHeadings": SkippedHeading.keySchema,
            "textCacheFingerprint": TextCacheFingerprint.keySchema,
            "editedText": EditedText.keySchema,
            "transcript": TranscriptNote.keySchema,
        ]
    )

    init(
        readingPosition: ReadingPosition? = nil,
        totalWordCount: Int? = nil,
        totalCharacterCount: Int? = nil,
        isNew: Bool = true,
        tmbDirectoryName: String = "",
        lastPlaybackStarted: Date? = nil,
        lastPlaybackStopped: Date? = nil,
        localVoiceID: String? = nil,
        localWPM: Double? = nil,
        localPitch: Double? = nil,
        localHeadingPause: Double? = nil,
        skippedHeadingIDs: [String]? = nil,
        skippedHeadings: [SkippedHeading]? = nil,
        waitingSkippedHeadings: [SkippedHeading]? = nil,
        localEndOfBookBehavior: String? = nil,
        localSkipForwardUnit: String? = nil,
        localSkipBackwardUnit: String? = nil,
        formattedTextScope: String? = nil,
        manualSortOrder: Int? = nil,
        audioDuration: TimeInterval? = nil,
        cacheFormatVersion: String? = nil,
        contentIndexVersion: String? = nil,
        textCacheFingerprint: TextCacheFingerprint? = nil,
        editedText: EditedText? = nil,
        pageReaderVersion: String? = nil,
        transcript: TranscriptNote? = nil,
        revision: Int? = nil
    ) {
        self.readingPosition = readingPosition
        self.totalWordCount = totalWordCount
        self.totalCharacterCount = totalCharacterCount
        self.isNew = isNew
        self.tmbDirectoryName = tmbDirectoryName
        self.lastPlaybackStarted = lastPlaybackStarted
        self.lastPlaybackStopped = lastPlaybackStopped
        self.localVoiceID = localVoiceID
        self.localWPM = localWPM
        self.localPitch = localPitch
        self.localHeadingPause = localHeadingPause
        self.skippedHeadingIDs = skippedHeadingIDs
        self.skippedHeadings = SkippedHeading.inStep(with: skippedHeadingIDs, keeping: skippedHeadings)
        self.waitingSkippedHeadings = SkippedHeading.stored(waitingSkippedHeadings)
        self.localEndOfBookBehavior = localEndOfBookBehavior
        self.localSkipForwardUnit = localSkipForwardUnit
        self.localSkipBackwardUnit = localSkipBackwardUnit
        self.formattedTextScope = formattedTextScope
        self.manualSortOrder = manualSortOrder
        self.audioDuration = audioDuration
        self.cacheFormatVersion = cacheFormatVersion
        self.contentIndexVersion = contentIndexVersion
        self.textCacheFingerprint = textCacheFingerprint
        self.editedText = editedText
        self.pageReaderVersion = pageReaderVersion
        self.transcript = transcript
        self.revision = revision
    }

    /// Decodes saved state, repairing the values `SettingsPolicy` checks
    /// (counts, speed, and pitch; positions and bookmarks repair themselves)
    /// instead of failing the package. Every other field decodes exactly as
    /// the synthesized decoder did. The state cannot know its book's format,
    /// so this only drops speeds no book can have; `BookInfo` then applies
    /// the format's range.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fields = LenientFields(container, source: SettingsPolicy.bookStateSource)
        readingPosition = try container.decodeIfPresent(ReadingPosition.self, forKey: .readingPosition)
        totalWordCount = fields.count(.totalWordCount)
        totalCharacterCount = fields.count(.totalCharacterCount)
        isNew = try container.decode(Bool.self, forKey: .isNew)
        tmbDirectoryName = try container.decode(String.self, forKey: .tmbDirectoryName)
        lastPlaybackStarted = try container.decodeIfPresent(Date.self, forKey: .lastPlaybackStarted)
        lastPlaybackStopped = try container.decodeIfPresent(Date.self, forKey: .lastPlaybackStopped)
        localVoiceID = try container.decodeIfPresent(String.self, forKey: .localVoiceID)
        localWPM = fields.optionalValue(.localWPM, validate: SettingsPolicy.usableLocalSpeed)
        localPitch = fields.optionalValue(.localPitch, validate: SettingsPolicy.validatedLocalPitch)
        localHeadingPause = fields.optionalValue(.localHeadingPause, validate: SettingsPolicy.localHeadingPause)
        skippedHeadingIDs = try container.decodeIfPresent([String].self, forKey: .skippedHeadingIDs)
        // As `Book` decodes them: unreadable ones count as none, and they
        // are put in step with the IDs.
        skippedHeadings = SkippedHeading.inStep(with: skippedHeadingIDs, keeping: fields.optionalValue(.skippedHeadings) { $0 })
        // As `Book` decodes them: unreadable or empty ones count as none.
        waitingSkippedHeadings = SkippedHeading.stored(fields.optionalValue(.waitingSkippedHeadings) { $0 })
        localEndOfBookBehavior = try container.decodeIfPresent(String.self, forKey: .localEndOfBookBehavior)
        localSkipForwardUnit = try container.decodeIfPresent(String.self, forKey: .localSkipForwardUnit)
        localSkipBackwardUnit = try container.decodeIfPresent(String.self, forKey: .localSkipBackwardUnit)
        // As `Book` decodes it: one that cannot be read counts as none.
        formattedTextScope = fields.optionalValue(.formattedTextScope) { $0 }
        manualSortOrder = try container.decodeIfPresent(Int.self, forKey: .manualSortOrder)
        audioDuration = try container.decodeIfPresent(TimeInterval.self, forKey: .audioDuration)
        cacheFormatVersion = try container.decodeIfPresent(String.self, forKey: .cacheFormatVersion)
        contentIndexVersion = try container.decodeIfPresent(String.self, forKey: .contentIndexVersion)
        // A fingerprint that cannot be read counts as none, so the cache is
        // checked as one written before fingerprints and fingerprinted
        // again, instead of the whole record failing.
        textCacheFingerprint = fields.optionalValue(.textCacheFingerprint) { $0 }
        // A record of an edit that cannot be read counts as none, as a
        // fingerprint does; a record written before B12 has none.
        editedText = fields.optionalValue(.editedText) { $0 }
        // A version that cannot be read counts as none, as an edit does.
        pageReaderVersion = fields.optionalValue(.pageReaderVersion) { $0 }
        // A note that cannot be read counts as none, as a fingerprint does:
        // the book's transcript is still read from transcript.json itself.
        transcript = fields.optionalValue(.transcript) { $0 }
        // Like a count, a revision is never negative. One that cannot be
        // read counts as none, so the next write numbers from there instead
        // of the whole record failing over a bookkeeping field.
        revision = fields.count(.revision)
    }
}

extension BookState {
    /// The analysis-owned fields this state records (see
    /// `Book.ContentAnalysisFields`).
    var contentAnalysisFields: Book.ContentAnalysisFields {
        Book.ContentAnalysisFields(
            totalWordCount: totalWordCount,
            totalCharacterCount: totalCharacterCount,
            audioDuration: audioDuration,
            contentIndexVersion: contentIndexVersion,
            cacheFormatVersion: cacheFormatVersion,
            textCacheFingerprint: textCacheFingerprint,
            editedText: editedText,
            pageReaderVersion: pageReaderVersion
        )
    }

    /// The revision that follows `latest`. At `Int.max`, which only a
    /// hand-edited file could hold, it stays put rather than overflow.
    static func revision(after latest: Int) -> Int {
        latest == .max ? latest : latest + 1
    }

    /// Applies the book format's range to `localWPM`: the words-per-minute
    /// range for text, `AudioSpeed` normalization for an audio multiplier.
    /// `BookInfo` calls this once it has decoded the format; `codingPath`
    /// locates this state in the file for the repair log.
    fileprivate mutating func applyLocalSpeedRange(isAudio: Bool, codingPath: [CodingKey]) {
        guard let saved = localWPM else { return }
        localWPM = StoredValueRepair.validated(
            saved,
            source: SettingsPolicy.bookStateSource,
            codingPath: codingPath + [CodingKeys.localWPM]
        ) { SettingsPolicy.validatedLocalSpeed($0, isAudio: isAudio) }
    }
}

// MARK: - BookInfo I/O

extension BookInfo {

    /// How bookInfo.json is written: readable, with sorted keys, so two
    /// records of one book compare line by line.
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    /// How contentIndex.json is written: compact, since only TextMouth reads
    /// it and it is a package's largest record, with sorted keys, so one
    /// index is always written as the same bytes.
    private static let contentIndexEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// The decoder of a bookInfo.json whose bytes a scan found to hold no
    /// unknown key (`StoredKeyScan`): as `decoder`, and told so, so that
    /// nothing is looked for object by object.
    private static let decoderOfRecordsWithoutUnknownKeys: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.userInfo[StoredKeyScan.noUnknownKeysInfoKey] = true
        return d
    }()

    // MARK: Writing

    /// Replaces the package's whole record with this one: afterwards
    /// contentIndex.json holds `contentIndex`, or is gone when it is nil,
    /// and bookInfo.json holds the rest. For a package written whole, as an
    /// import, a data-directory move, or a repair that separates a shared
    /// package writes one. A save of a book's state uses `saveRecord(to:)`,
    /// which leaves the package's index alone.
    func save(to tmbDir: URL) throws {
        if let contentIndex {
            try Self.writeContentIndex(contentIndex, in: tmbDir)
        } else {
            try Self.removeContentIndex(from: tmbDir)
        }
        try writeRecordFile(in: tmbDir)
    }

    /// Writes this record over the package's, as every save of a book's
    /// state does (PERF15). A record that carries a content index writes it
    /// into contentIndex.json first: a new analysis's index, or one an older
    /// version of TextMouth kept inside bookInfo.json, moving into its own
    /// file. A record without one leaves the package's contentIndex.json as
    /// it is, so a reading checkpoint writes about a kilobyte.
    ///
    /// The index goes first, so bookInfo.json, whose analysis fields describe
    /// the index (`Book.ContentAnalysisFields`), never names one that is not
    /// on disk yet. A failure between the two leaves the new index beside the
    /// older record: every load checks a saved index against the book's text
    /// before it trusts it, and the next save writes both again.
    /// - Returns: The bytes written to bookInfo.json, for a guarded rollback.
    @discardableResult
    func saveRecord(to tmbDir: URL) throws -> Data {
        if let contentIndex {
            try Self.writeContentIndex(contentIndex, in: tmbDir)
        }
        return try writeRecordFile(in: tmbDir)
    }

    /// The same bytes for saving a record and checking an interrupted save.
    func encodedRecord() throws -> Data {
        try Self.encoder.encode(self)
    }

    /// Writes bookInfo.json alone, which never holds the content index
    /// (`encode(to:)`), replacing it atomically.
    @discardableResult
    private func writeRecordFile(in tmbDir: URL) throws -> Data {
        let data = try encodedRecord()
        try SavedFile.write(data, to: TextMouthPaths.bookInfoPath(in: tmbDir))
        return data
    }

    /// Writes `index` as the package's contentIndex.json, replacing it
    /// atomically.
    private static func writeContentIndex(_ index: BookContentIndex, in tmbDir: URL) throws {
        let data = try contentIndexEncoder.encode(index)
        try SavedFile.write(data, to: TextMouthPaths.contentIndexPath(in: tmbDir))
    }

    /// Removes the package's contentIndex.json. A package without one is
    /// left as it is.
    private static func removeContentIndex(from tmbDir: URL) throws {
        do {
            try FileManager.default.removeItem(at: TextMouthPaths.contentIndexPath(in: tmbDir))
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            // Nothing to remove.
        }
    }

    // MARK: Reading

    /// The package's whole record: bookInfo.json, with the content index
    /// from contentIndex.json, unless bookInfo.json still holds one an older
    /// version of TextMouth kept there, which wins (see the type's notes).
    ///
    /// Throws when bookInfo.json is missing or cannot be read. A missing,
    /// unreadable, or damaged contentIndex.json leaves the record without an
    /// index, which the book's next load builds afresh, as for a book never
    /// indexed; but a read refused because either file is only in the cloud
    /// throws that refusal (`DatalessFiles.isDownloadRefusal`), so a pass
    /// that must not download leaves the book as it is.
    static func load(from tmbDir: URL) throws -> BookInfo {
        var info = try loadRecordFile(from: tmbDir)
        if info.contentIndex == nil {
            info.contentIndex = try loadContentIndex(from: tmbDir)
        }
        return info
    }

    /// bookInfo.json alone, with the index an older version kept inside it,
    /// if any. Throws when it is missing or cannot be read.
    fileprivate static func loadRecordFile(from tmbDir: URL) throws -> BookInfo {
        let data = try Data(contentsOf: TextMouthPaths.bookInfoPath(in: tmbDir))
        return try decodeRecordFile(data)
    }

    /// Decodes the bytes of a bookInfo.json as every read of one does, which
    /// Compare Libraries uses for the records of another copy, read
    /// without touching the package.
    ///
    /// The bytes are scanned first for a key some part of a record does not
    /// know (`StoredKeyScan`); only a record that may hold one is looked
    /// through for them as it is decoded (V04).
    static func decodeRecordFile(_ data: Data) throws -> BookInfo {
        let mayHoldUnknownKeys = StoredKeyScan.mayHoldUnknownKeys(data, schema: keySchema)
        return try (mayHoldUnknownKeys ? decoder : decoderOfRecordsWithoutUnknownKeys).decode(BookInfo.self, from: data)
    }

    /// The package's contentIndex.json: nil when there is none, or when it
    /// cannot be read or decoded, which counts as none. Throws only a read
    /// refused because the file is only in the cloud.
    private static func loadContentIndex(from tmbDir: URL) throws -> BookContentIndex? {
        let data: Data
        do {
            data = try Data(contentsOf: TextMouthPaths.contentIndexPath(in: tmbDir))
        } catch where DatalessFiles.isDownloadRefusal(error) {
            throw error
        } catch {
            return nil
        }
        return try? decoder.decode(BookContentIndex.self, from: data)
    }

    /// Whether the package holds a contentIndex.json, downloaded or not,
    /// asked of the file's metadata alone, reading no content.
    fileprivate static func hasContentIndexFile(in tmbDir: URL) -> Bool {
        MaintenanceFileAccess.hasItem(at: TextMouthPaths.contentIndexPath(in: tmbDir))
    }
}

// MARK: - The Record a Save Replaces

/// A package's record as a save of the book's state finds it before
/// replacing it (PERF15): bookInfo.json, and whether the package keeps a
/// content index. Such a save needs nothing more of the index than whether
/// there is one (`Book.bookInfo(replacing:contentIndex:revisionFloor:)`),
/// so reading this never reads contentIndex.json, which can hold hundreds
/// of kilobytes.
struct StoredBookRecord {
    /// bookInfo.json. Its `contentIndex` is set only when an older version
    /// of TextMouth kept the index inside it; the next save moves that index
    /// into its own file.
    var info: BookInfo
    /// Whether the package keeps a content index: in contentIndex.json, or
    /// inside `info`.
    var keepsContentIndex: Bool

    /// Package-only operations have no library row. Consult just the
    /// record, never downloading a cloud file to resolve a reserved name.
    static func sourceName(in package: URL) -> String? {
        try? DatalessFiles.withoutDownloading {
            try BookInfo.loadRecordFile(from: package).metadata.originalFileName
        }
    }

    /// What the book in `package` opens, by paths in the package, as its record and its content index name it: its one
    /// file or folder, or each file that the chapters of a book of several tracks play. Empty for a record that can't be
    /// read. Nothing is downloaded to look.
    static func openedFiles(in package: URL) -> Set<String> {
        guard let info = try? DatalessFiles.withoutDownloading({ try BookInfo.load(from: package) }) else { return [] }
        let name = info.metadata.originalFileName
        let tracks = (info.contentIndex?.chapters ?? []).flatMap { chapter in
            [chapter.audioFilePath] + (chapter.audio?.clips ?? []).map(\.audioFilePath)
        }.compactMap { $0 }
        return tracks.isEmpty ? [name] : Set(tracks.map { "\(name)/\($0)" })
    }

    /// The record in the package at `tmbDir`. Throws when bookInfo.json is
    /// missing or cannot be read, as `BookInfo.load(from:)` does.
    static func read(from tmbDir: URL) throws -> StoredBookRecord {
        try holding(BookInfo.loadRecordFile(from: tmbDir), in: tmbDir)
    }

    /// `info`, the record in the package at `tmbDir`, with whether that package keeps a content index.
    private static func holding(_ info: BookInfo, in tmbDir: URL) -> StoredBookRecord {
        StoredBookRecord(info: info, keepsContentIndex: info.contentIndex != nil || BookInfo.hasContentIndexFile(in: tmbDir))
    }

    /// The record in the package at `tmbDir` that a save is about to write over, for every save of one (B262); nil when
    /// there is none, or a damaged one.
    ///
    /// A damaged record is set aside first, since the library's row, which stands in for it, holds most of a record and not
    /// all. Its copy has the name of a record kept beside a later save (`PackageFileNames.isKeptMetadataCopy`): it stays on
    /// this device, goes along into a new download's package, and is listed among the book's kept copies. The same bytes
    /// are kept once, however often a save is tried. Of one that holds nothing, as a power cut leaves it, no copy is made.
    /// - Throws: Why a record that is there can't be read now, as one only in the cloud, one TextMouth has no permission
    ///   for, or one on a disk that is gone. It can be whole, so nothing is to be written over it. And that a damaged one
    ///   could not be set aside.
    static func toReplace(in tmbDir: URL) throws -> StoredBookRecord? {
        let file = TextMouthPaths.bookInfoPath(in: tmbDir)
        let bytes: Data
        do {
            bytes = try Data(contentsOf: file)
        } catch where BookCloudStorageService.isMissingItem(error) {
            return nil
        }
        do {
            return try holding(BookInfo.decodeRecordFile(bytes), in: tmbDir)
        } catch {
            guard bytes.contains(where: { $0 != 0 }) else { return nil }
            let copy = SavedFile.preserveUnusable(
                file, bytes: bytes, because: error.localizedDescription, logging: "BOOK_RECORD_DAMAGED", in: .storage,
                standIn: "the library's row stands in for it", marker: PackageFileNames.keptTextCopyMarker // l10n: no (debug log text)
            )
            guard copy != nil else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: file.path]) }
            return nil
        }
    }
}
