import Foundation
import TextMouthBase
import TextMouthParsers

/// Shared proportional remaining-time calculation for library rows and reader
/// windows. Both surfaces must provide the same total duration and cursor,
/// and what the listener skips from there on (`Book.skippedLength(from:)`),
/// which counts as read.
enum ReadingTimeEstimator {
    static func remaining(
        totalDuration: TimeInterval,
        globalOffset: Int,
        skippedAhead: Int = 0,
        totalCharacterCount: Int
    ) -> TimeInterval {
        guard totalDuration > 0, totalCharacterCount > 0 else { return 0 }
        let clampedOffset = min(max(globalOffset, 0).clampedPlus(skippedAhead), totalCharacterCount)
        let remainingFraction = 1 - Double(clampedOffset) / Double(totalCharacterCount)
        return totalDuration * remainingFraction
    }
}

/// The record that a book's content.md holds text the user changed with
/// Edit Text (B12): the digest of the content.md bytes the edit left, and
/// when the edit was taken. An automatic re-read of the book's file (a
/// cache-format bump, the reader's rebuild of an outdated cache, a page
/// re-read) never replaces a content.md whose digest is this one; only
/// Redo Text Extraction does, and the record then goes
/// (`Book.applyContentAnalysis(_:cacheFormatVersion:)`). The record is kept
/// with the book's analysis fields (`Book.ContentAnalysisFields`), in its
/// library row and its package record, so a rebuilt library keeps it.
struct EditedText: Codable, Hashable, Sendable, KeepsUnknownKeys {
    /// The digest of the content.md bytes the edit left, as
    /// `BookTextEditSessions.check` computes it (`FingerprintHasher.digestOfData`).
    var cacheDigest: String
    /// When TextMouth took the edit as the book's text.
    var takenAt: Date
    /// True for an edit made on another device, which a sync brought here
    /// (`EditedTextTravel`). Nil for one made here, and for one that
    /// TextMouth 0.6.17 or earlier took.
    var isFromAnotherDevice: Bool?
    /// The digests of the edits that this one was written over, the newest
    /// first (`namedByTheNext`). Nil for a book's first edit, and for one
    /// that TextMouth 0.6.17 or earlier took.
    var writtenOver: [String]?
    /// The keys of the stored record that this TextMouth does not know
    /// (V04), written back as they were; none in a record made here.
    var unknownKeys = UnknownKeys()
}

// The coding is in an extension, so the struct keeps its memberwise
// initializer.
extension EditedText {
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case cacheDigest, takenAt, isFromAnotherDevice, writtenOver
    }

    /// The names of the record's keys that this version knows.
    private static let knownKeyNames = CodingKeys.names

    /// What a stored record of an edit holds, for the scan that says whether a file
    /// can hold unknown keys (`StoredKeyScan`).
    static let keySchema = StoredKeySchema(names: knownKeyNames)

    /// What an edit written over this one says of the edits before it
    /// (`writtenOver`): this one, and those this one names. Each save in a
    /// text editor is an edit, and each name takes 35 bytes in the library's
    /// index, so at most 50 are named.
    var namedByTheNext: [String] {
        Array(([cacheDigest] + (writtenOver ?? [])).prefix(50))
    }

    /// Reads a record as the synthesized decoder read it, the digest and
    /// the time required, and keeps every other key as it is (V04).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cacheDigest = try container.decode(String.self, forKey: .cacheDigest)
        takenAt = try container.decode(Date.self, forKey: .takenAt)
        isFromAnotherDevice = try container.decodeIfPresent(Bool.self, forKey: .isFromAnotherDevice)
        writtenOver = try container.decodeIfPresent([String].self, forKey: .writtenOver)
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
    }

    /// Writes the record as the synthesized encoder wrote it, after the
    /// keys this version does not know (V04).
    func encode(to encoder: Encoder) throws {
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cacheDigest, forKey: .cacheDigest)
        try container.encode(takenAt, forKey: .takenAt)
        try container.encodeIfPresent(isFromAnotherDevice, forKey: .isFromAnotherDevice)
        try container.encodeIfPresent(writtenOver, forKey: .writtenOver)
    }
}

/// One book of the library: its row, and what the app keeps of it.
///
/// A `Book` is a value, and it behaves as one: copying it and changing the
/// copy never changes the original. It holds its fields, though, in one
/// shared box (`Storage`), copied only when a copy is written (copy on
/// write, as `Array` does). A book has about fifty fields, and a struct that
/// held them inline made every type that holds a book copy and destroy each
/// field by its own written-out code; one reference makes each of those a
/// retain and a release, which is a megabyte less in the app (audit C13).
///
/// The API is the struct's own: every field is a property, and `Codable`
/// and `Equatable` read the fields, so the stored JSON is exactly what a
/// plain struct of the same fields wrote (`OnDiskContractTests`).
/// `Hashable` reads the id alone (R07, `hash(into:)`).
struct Book: Identifiable, Codable, Hashable, KeepsUnknownKeys {
    /// The path's owner travels with every copy. Only the path goes in the index.
    private struct Source: Equatable {
        let path: String
        let home: LibraryHome
        let belongsToSharedLibrary: Bool

        /// Check the reserved path only when it changes, outside the writer's
        /// walk of all the rows at each checkpoint. A data directory chosen
        /// inside the reserved folder is still the listener's: refusing its
        /// books would lose each save unheard. No private home is made beside
        /// one (`LibraryHome.temporary(exclude:)`).
        init(_ path: String = "", home: LibraryHome = .shared) {
            self.path = home.sourcePath(path)
            self.home = home
            belongsToSharedLibrary = home == .shared
                && (!MachineLocalPaths.isTemporarySource(path) || path.hasPrefix(TextMouthPaths.root.path + "/"))
        }
    }

    /// Every stored field of a book, held once and shared by every copy of
    /// the struct until one is written.
    ///
    /// The fields follow the struct's documented order, and each is
    /// documented on the `Book` property that reads it. Nothing outside
    /// `Book` can reach a box.
    ///
    /// `@unchecked Sendable`: a box is never written while it is shared.
    /// Every write goes through `Book.makeUnique()` first, so a box that two
    /// `Book` values can reach is never changed, and a box one value owns is
    /// written only by that value, which as a struct only one thread at a
    /// time may write (no lock is needed).
    private final class Storage: @unchecked Sendable {
        var id: UUID
        var title: String = ""
        var author: String = ""
        var format: BookFormat
        var filePath = Source()
        var md5Hash: String = ""
        var audioImportHash: String?
        var folderPath: String = ""
        var dateAdded: Date
        var lastOpened: Date? = nil
        var readingPosition: ReadingPosition? = nil
        var bookmarks: [Bookmark] = []
        var totalWordCount: Int? = nil
        var totalCharacterCount: Int? = nil
        var tmbDirectoryName: String = ""
        var sourceFilePath: String? = nil
        var lastPlaybackStarted: Date? = nil
        var lastPlaybackStopped: Date? = nil
        var localVoiceID: String? = nil
        var localWPM: Double? = nil
        var localPitch: Double? = nil
        var localHeadingPause: Double? = nil
        var skippedHeadingIDs: [String]? = nil
        var skippedHeadings: [SkippedHeading]? = nil
        var waitingSkippedHeadings: [SkippedHeading]? = nil
        var localEndOfBookBehavior: String? = nil
        var localSkipForwardUnit: String? = nil
        var localSkipBackwardUnit: String? = nil
        var formattedTextScope: String? = nil
        var manualSortOrder: Int? = nil
        var audioDuration: TimeInterval? = nil
        var audioAlbum: String? = nil
        var audioGenre: String? = nil
        var audioYear: String? = nil
        var epubPublisher: String? = nil
        var epubPublicationDate: String? = nil
        var epubISBN: String? = nil
        var epubLanguage: String? = nil
        var epubIdentifier: String? = nil
        var epubVersion: String? = nil
        var cacheFormatVersion: String? = nil
        var contentIndexVersion: String? = nil
        var textCacheFingerprint: TextCacheFingerprint? = nil
        var editedText: EditedText? = nil
        var pageReaderVersion: String? = nil
        var metadataReaderVersion: String? = nil
        var handEdits: HandEdits? = nil
        var details = BookDetails()
        var feedLink: FeedBookLink? = nil
        var brailleTable: String? = nil
        var brailleTableVersion: String? = nil
        var brailleTableOrigin: BrailleTableOrigin? = nil
        var brailleFileCode: String? = nil
        var textEncoding: String? = nil
        var textEncodingSource: TextEncodingSource? = nil
        var htmlReading: HTMLReading? = nil
        var tableReading: TableReading? = nil
        var marginReading: MarginReading? = nil
        var webSource: WebSource? = nil
        var unknownKeys = UnknownKeys()
        init(id: UUID, format: BookFormat, dateAdded: Date) {
            self.id = id
            self.format = format
            self.dateAdded = dateAdded
        }
        /// A field-for-field copy, for a write to a shared box.
        func copy() -> Storage {
            let c = Storage(id: id, format: format, dateAdded: dateAdded)
            c.title = title
            c.author = author
            c.filePath = filePath
            c.md5Hash = md5Hash
            c.audioImportHash = audioImportHash
            c.folderPath = folderPath
            c.lastOpened = lastOpened
            c.readingPosition = readingPosition
            c.bookmarks = bookmarks
            c.totalWordCount = totalWordCount
            c.totalCharacterCount = totalCharacterCount
            c.tmbDirectoryName = tmbDirectoryName
            c.sourceFilePath = sourceFilePath
            c.lastPlaybackStarted = lastPlaybackStarted
            c.lastPlaybackStopped = lastPlaybackStopped
            c.localVoiceID = localVoiceID
            c.localWPM = localWPM
            c.localPitch = localPitch
            c.localHeadingPause = localHeadingPause
            c.skippedHeadingIDs = skippedHeadingIDs
            c.skippedHeadings = skippedHeadings
            c.waitingSkippedHeadings = waitingSkippedHeadings
            c.localEndOfBookBehavior = localEndOfBookBehavior
            c.localSkipForwardUnit = localSkipForwardUnit
            c.localSkipBackwardUnit = localSkipBackwardUnit
            c.formattedTextScope = formattedTextScope
            c.manualSortOrder = manualSortOrder
            c.audioDuration = audioDuration
            c.audioAlbum = audioAlbum
            c.audioGenre = audioGenre
            c.audioYear = audioYear
            c.epubPublisher = epubPublisher
            c.epubPublicationDate = epubPublicationDate
            c.epubISBN = epubISBN
            c.epubLanguage = epubLanguage
            c.epubIdentifier = epubIdentifier
            c.epubVersion = epubVersion
            c.cacheFormatVersion = cacheFormatVersion
            c.contentIndexVersion = contentIndexVersion
            c.textCacheFingerprint = textCacheFingerprint
            c.editedText = editedText
            c.pageReaderVersion = pageReaderVersion
            c.metadataReaderVersion = metadataReaderVersion
            c.handEdits = handEdits
            c.details = details
            c.feedLink = feedLink
            c.brailleTable = brailleTable
            c.brailleTableVersion = brailleTableVersion
            c.brailleTableOrigin = brailleTableOrigin
            c.brailleFileCode = brailleFileCode
            c.textEncoding = textEncoding
            c.textEncodingSource = textEncodingSource
            c.htmlReading = htmlReading
            c.tableReading = tableReading
            c.marginReading = marginReading
            c.webSource = webSource
            c.unknownKeys = unknownKeys
            return c
        }
    }
    /// The box that holds this book's fields. Shared by every copy of the
    /// book until one of them is written; only `makeUnique()` replaces it.
    private var storage: Storage

    /// Gives this copy its own box before a write when the box is shared.
    /// Every setter and `_modify` below calls it first, so a shared box is
    /// never written. The accessors below all read and write `storage`
    /// the same way, and each is documented as the field it stands for.
    private mutating func makeUnique() {
        if !isKnownUniquelyReferenced(&storage) { storage = storage.copy() }
    }

    /// The book's identity: fixed when it is made, never written.
    var id: UUID { storage.id }
    /// The book's title.
    var title: String {
        get { storage.title }
        set { makeUnique(); storage.title = newValue }
        _modify { makeUnique(); yield &storage.title }
    }
    var author: String {
        get { storage.author }
        set { makeUnique(); storage.author = newValue }
        _modify { makeUnique(); yield &storage.author }
    }
    var format: BookFormat {
        get { storage.format }
        set { makeUnique(); storage.format = newValue }
        _modify { makeUnique(); yield &storage.format }
    }
    var home: LibraryHome { storage.filePath.home }
    var belongsToSharedLibrary: Bool { storage.filePath.belongsToSharedLibrary }
    var filePath: String {
        get { storage.filePath.path }
        set { makeUnique(); storage.filePath = Source(newValue, home: home) }
    }
    /// This book in `home`, whose package holds its file under the same name. A book changes its home only for a staged
    /// package (`ImportStaging`): as an import builds and publishes it, and while a protected one is read.
    func inHome(_ home: LibraryHome) -> Book {
        guard home != self.home else { return self }
        var book = self
        book.makeUnique()
        book.storage.filePath = Source(filePath, home: home)
        if let package = home.package { book.storage.tmbDirectoryName = package.lastPathComponent }
        return book
    }
    var md5Hash: String {
        get { storage.md5Hash }
        set { makeUnique(); storage.md5Hash = newValue }
        _modify { makeUnique(); yield &storage.md5Hash }
    }
    /// The file as imported, once an audio edit changes its checksum.
    /// It can prompt a duplicate question, never prove a copy is kept.
    var audioImportHash: String? {
        get { storage.audioImportHash }
        set { makeUnique(); storage.audioImportHash = newValue; storage.unknownKeys.unreadable["audioImportHash"] = nil }
    }

    /// Keep the first checksum across successive edits, including saves
    /// that finish on the next launch and rows sharing the file (FU126).
    mutating func takeEditedAudioHash(_ hash: String) {
        guard hash != md5Hash else { return }
        if audioImportHash == nil, !md5Hash.isEmpty { audioImportHash = md5Hash }
        md5Hash = hash
    }
    /// Editing a different track changes the folder checksum but leaves
    /// this track's places in the same recording (B213, FU126).
    var audioTrackSourceHash: String { audioImportHash ?? md5Hash }

    /// e.g. "Fiction/Sci-Fi" or "" for root
    var folderPath: String {
        get { storage.folderPath }
        set { makeUnique(); storage.folderPath = newValue }
        _modify { makeUnique(); yield &storage.folderPath }
    }
    var dateAdded: Date {
        get { storage.dateAdded }
        set { makeUnique(); storage.dateAdded = newValue }
        _modify { makeUnique(); yield &storage.dateAdded }
    }
    var lastOpened: Date? {
        get { storage.lastOpened }
        set { makeUnique(); storage.lastOpened = newValue }
        _modify { makeUnique(); yield &storage.lastOpened }
    }
    var readingPosition: ReadingPosition? {
        get { storage.readingPosition }
        set { makeUnique(); storage.readingPosition = newValue }
        _modify { makeUnique(); yield &storage.readingPosition }
    }
    /// Failed decodes of values this device would otherwise send as
    /// defaults. A valid choice made later takes their place.
    var unreadableFields: [String: JSONValue] { storage.unknownKeys.unreadable }

    var bookmarks: [Bookmark] {
        get { storage.bookmarks }
        set { makeUnique(); storage.bookmarks = newValue }
        _modify { makeUnique(); yield &storage.bookmarks }
    }
    /// Total word count — populated when the book is first opened and parsed
    var totalWordCount: Int? {
        get { storage.totalWordCount }
        set { makeUnique(); storage.totalWordCount = newValue }
        _modify { makeUnique(); yield &storage.totalWordCount }
    }
    /// Total character count — populated when the book is first opened and parsed
    var totalCharacterCount: Int? {
        get { storage.totalCharacterCount }
        set { makeUnique(); storage.totalCharacterCount = newValue }
        _modify { makeUnique(); yield &storage.totalCharacterCount }
    }
    /// Name of the .tmb directory (e.g. "Title-Author-123456.tmb")
    var tmbDirectoryName: String {
        get { storage.tmbDirectoryName }
        set { makeUnique(); storage.tmbDirectoryName = newValue }
        _modify { makeUnique(); yield &storage.tmbDirectoryName }
    }
    /// Path to the original source file this book was imported from
    var sourceFilePath: String? {
        get { storage.sourceFilePath }
        set { makeUnique(); storage.sourceFilePath = newValue }
        _modify { makeUnique(); yield &storage.sourceFilePath }
    }
    /// When playback was last started (for rewind-on-resume)
    var lastPlaybackStarted: Date? {
        get { storage.lastPlaybackStarted }
        set { makeUnique(); storage.lastPlaybackStarted = newValue }
        _modify { makeUnique(); yield &storage.lastPlaybackStarted }
    }
    /// When playback was last stopped/paused (for rewind-on-resume)
    var lastPlaybackStopped: Date? {
        get { storage.lastPlaybackStopped }
        set { makeUnique(); storage.lastPlaybackStopped = newValue }
        _modify { makeUnique(); yield &storage.lastPlaybackStopped }
    }
    /// Per-book voice ID override (nil = use global setting)
    var localVoiceID: String? {
        get { storage.localVoiceID }
        set { makeUnique(); storage.localVoiceID = newValue }
        _modify { makeUnique(); yield &storage.localVoiceID }
    }
    /// Per-book WPM override (nil = use global setting)
    var localWPM: Double? {
        get { storage.localWPM }
        set { makeUnique(); storage.localWPM = newValue; storage.unknownKeys.unreadable["localWPM"] = nil }
        _modify { makeUnique(); yield &storage.localWPM }
    }
    /// Per-book pitch multiplier override (nil = use global setting, range 0.5–2.0)
    var localPitch: Double? {
        get { storage.localPitch }
        set { makeUnique(); storage.localPitch = newValue; storage.unknownKeys.unreadable["localPitch"] = nil }
        _modify { makeUnique(); yield &storage.localPitch }
    }
    /// Seconds, including zero, or the explicit return to Settings. Older rows omit it.
    var localHeadingPause: Double? {
        get { storage.localHeadingPause }
        set { makeUnique(); storage.localHeadingPause = newValue; storage.unknownKeys.unreadable["localHeadingPause"] = nil }
        _modify { makeUnique(); yield &storage.localHeadingPause }
    }
    /// Heading IDs that should be skipped during playback (`Heading.id`):
    /// what the reader matches against the book's headings, and all older
    /// builds read. Written from `skippedHeadings`, which the reader saves
    /// (`setSkippedHeadings(_:)`, T06's branch B). A caller that names
    /// skips by their IDs alone, as an older build's row does, may still
    /// set them: `skippedHeadings` then follows, keeping the anchor of each
    /// heading still named.
    var skippedHeadingIDs: [String]? {
        get { storage.skippedHeadingIDs }
        set { makeUnique(); storage.skippedHeadingIDs = newValue; storage.skippedHeadings = SkippedHeading.inStep(with: storage.skippedHeadingIDs, keeping: storage.skippedHeadings) }
    }
    /// The headings skipped during playback by their level, label, and
    /// place, with the text at their start (T06), so a skip can follow its
    /// heading when the book's text is read anew: what TextMouth saves,
    /// through `setSkippedHeadings(_:)`, which writes `skippedHeadingIDs`
    /// from them. A row or record holding IDs alone, as every one written
    /// before T06 does, has them made from its IDs, without anchors; one
    /// holding both keeps the anchor of each heading its IDs name, since
    /// the IDs, which every build writes, say which headings are skipped.
    private(set) var skippedHeadings: [SkippedHeading]? {
        get { storage.skippedHeadings }
        set { makeUnique(); storage.skippedHeadings = newValue; storage.unknownKeys.unreadable["skippedHeadings"] = nil }
        _modify { makeUnique(); yield &storage.skippedHeadings }
    }
    /// The headings skipped during playback for which a rebuild of the
    /// book's text found no heading (T06's branch D). Each waits, naming no
    /// heading, so neither this build's reader nor an older build skips
    /// anything for it, and it is kept so a later rebuild may find its
    /// heading. Never in `skippedHeadingIDs`; written with the moved places
    /// (`takeMovedPlaces(original:moved:)`). Nil when there are none, never
    /// an empty array.
    var waitingSkippedHeadings: [SkippedHeading]? {
        get { storage.waitingSkippedHeadings }
        set { makeUnique(); storage.waitingSkippedHeadings = newValue; storage.unknownKeys.unreadable["waitingSkippedHeadings"] = nil }
        _modify { makeUnique(); yield &storage.waitingSkippedHeadings }
    }
    /// Per-book end-of-book behavior override (nil = use global)
    var localEndOfBookBehavior: String? {
        get { storage.localEndOfBookBehavior }
        set { makeUnique(); storage.localEndOfBookBehavior = newValue }
        _modify { makeUnique(); yield &storage.localEndOfBookBehavior }
    }
    /// Per-book forward navigation unit (nil or invalid = use global).
    var localSkipForwardUnit: String? {
        get { storage.localSkipForwardUnit }
        set { makeUnique(); storage.localSkipForwardUnit = newValue }
        _modify { makeUnique(); yield &storage.localSkipForwardUnit }
    }
    /// Per-book backward navigation unit (nil or invalid = use global).
    var localSkipBackwardUnit: String? {
        get { storage.localSkipBackwardUnit }
        set { makeUnique(); storage.localSkipBackwardUnit = newValue }
        _modify { makeUnique(); yield &storage.localSkipBackwardUnit }
    }
    /// How much of the book's formatted text shows at once (FR95), as
    /// `FormattedTextScope`'s raw value. Nil, or a value a later TextMouth
    /// wrote, shows a chapter, and the value stays as it is until the
    /// listener chooses another.
    var formattedTextScope: String? {
        get { storage.formattedTextScope }
        set { makeUnique(); storage.formattedTextScope = newValue; storage.unknownKeys.unreadable["formattedTextScope"] = nil }
        _modify { makeUnique(); yield &storage.formattedTextScope }
    }
    /// Manual sort order within folder (lower = earlier)
    var manualSortOrder: Int? {
        get { storage.manualSortOrder }
        set { makeUnique(); storage.manualSortOrder = newValue }
        _modify { makeUnique(); yield &storage.manualSortOrder }
    }
    /// Total audio duration in seconds (for audio books only)
    var audioDuration: TimeInterval? {
        get { storage.audioDuration }
        set { makeUnique(); storage.audioDuration = newValue }
        _modify { makeUnique(); yield &storage.audioDuration }
    }
    /// Audio-specific metadata fields (album, genre, year) persisted in bookInfo.json
    var audioAlbum: String? {
        get { storage.audioAlbum }
        set { makeUnique(); storage.audioAlbum = newValue }
        _modify { makeUnique(); yield &storage.audioAlbum }
    }
    var audioGenre: String? {
        get { storage.audioGenre }
        set { makeUnique(); storage.audioGenre = newValue }
        _modify { makeUnique(); yield &storage.audioGenre }
    }
    var audioYear: String? {
        get { storage.audioYear }
        set { makeUnique(); storage.audioYear = newValue }
        _modify { makeUnique(); yield &storage.audioYear }
    }
    /// EPUB metadata is stored independently from optional file write-back so
    /// library-only edits survive reopening the editor and saving reading state.
    var epubPublisher: String? {
        get { storage.epubPublisher }
        set { makeUnique(); storage.epubPublisher = newValue }
        _modify { makeUnique(); yield &storage.epubPublisher }
    }
    var epubPublicationDate: String? {
        get { storage.epubPublicationDate }
        set { makeUnique(); storage.epubPublicationDate = newValue }
        _modify { makeUnique(); yield &storage.epubPublicationDate }
    }
    var epubISBN: String? {
        get { storage.epubISBN }
        set { makeUnique(); storage.epubISBN = newValue }
        _modify { makeUnique(); yield &storage.epubISBN }
    }
    var epubLanguage: String? {
        get { storage.epubLanguage }
        set { makeUnique(); storage.epubLanguage = newValue }
        _modify { makeUnique(); yield &storage.epubLanguage }
    }
    var epubIdentifier: String? {
        get { storage.epubIdentifier }
        set { makeUnique(); storage.epubIdentifier = newValue }
        _modify { makeUnique(); yield &storage.epubIdentifier }
    }
    var epubVersion: String? {
        get { storage.epubVersion }
        set { makeUnique(); storage.epubVersion = newValue }
        _modify { makeUnique(); yield &storage.epubVersion }
    }
    /// Version of the content.md cache format. When this is lower than
    /// MarkdownCacheService.currentCacheVersion the cache will be regenerated
    /// on the next app launch to pick up parser improvements.
    var cacheFormatVersion: String? {
        get { storage.cacheFormatVersion }
        set { makeUnique(); storage.cacheFormatVersion = newValue }
        _modify { makeUnique(); yield &storage.cacheFormatVersion }
    }
    /// Compact validity marker for the full index stored in bookInfo.json.
    var contentIndexVersion: String? {
        get { storage.contentIndexVersion }
        set { makeUnique(); storage.contentIndexVersion = newValue }
        _modify { makeUnique(); yield &storage.contentIndexVersion }
    }
    /// The fingerprints of the source and content.md the text cache was
    /// written from (see `TextCacheFingerprint`), recorded with the analysis
    /// that measured them; nil for audio and for a cache written before
    /// fingerprints. Startup maintenance compares them with the files.
    var textCacheFingerprint: TextCacheFingerprint? {
        get { storage.textCacheFingerprint }
        set { makeUnique(); storage.textCacheFingerprint = newValue }
        _modify { makeUnique(); yield &storage.textCacheFingerprint }
    }
    /// The edit of the book's text that content.md holds, if the user made
    /// one with Edit Text (`EditedText`, B12): nil for every book until an
    /// edit is taken, and again once content.md is no longer that edit. It
    /// is an analysis field, so it follows the fingerprints it describes.
    var editedText: EditedText? {
        get { storage.editedText }
        set { makeUnique(); storage.editedText = newValue }
        _modify { makeUnique(); yield &storage.editedText }
    }
    /// The version of the page reader (`PageReaderVersions`, PG09) that read
    /// the book's file into content.md: the version of its format when
    /// content.md was last written from the file with page markers, nil for
    /// every book written before pages and for a format without pages. A
    /// book whose format has a newer page reader is read again at launch
    /// (`LibraryViewModel.booksNeedingCacheUpdate`) while that re-read is
    /// switched on (`PageReaderVersions.launchRereadIsOn`, on since PG16),
    /// unless the user changed its text, which is kept as it is. A note
    /// after the version, as in "1.0.0+failed-once", says that reader could
    /// not read the book's pages (`PageReaderVersions.stamp(for:pageRunFailed:previous:)`).
    /// A row with no content.md here, whose file was refused, keeps that
    /// note instead (`refusedReadingNote(stampedBefore:)`, B79).
    /// An analysis field, like the cache's own version.
    var pageReaderVersion: String? {
        get { storage.pageReaderVersion }
        set { makeUnique(); storage.pageReaderVersion = newValue }
        _modify { makeUnique(); yield &storage.pageReaderVersion }
    }
    /// The version of the metadata reader (`ImportedFileMetadata.readerVersion`)
    /// that last read this book's file for its title and author: the
    /// import's, or the launch refresh's. A row stamped by an older reader,
    /// or by none, as every row was before readers were versioned, is read
    /// again at launch (`LibraryViewModel.refreshOutdatedMetadata`). Kept
    /// in the row and, from the book's next save on, in its record, so a
    /// library rebuilt from its records reads again only the books whose
    /// records were written before that.
    var metadataReaderVersion: String? {
        get { storage.metadataReaderVersion }
        set { makeUnique(); storage.metadataReaderVersion = newValue }
        _modify { makeUnique(); yield &storage.metadataReaderVersion }
    }
    /// Which of this book's metadata fields the user edited by hand, and
    /// since when (`HandEdits`); nil for a book nothing has recorded for:
    /// every row saved before October 7, 2026, and a book made since by an
    /// import that does not begin a record (a feed's download, a recording,
    /// New from Text, an audio or DAISY archive), until an editor's save
    /// begins one. A file imported since then begins an empty record kept
    /// since the import (`HandEdits.noneSinceImport`, `FileImportService`).
    /// Every editor's save records the fields it changed
    /// (`LibraryViewModel.updateBookMetadata`), Book Settings says which
    /// values are the user's own, and the launch metadata refresh never
    /// replaces a recorded field (`LibraryViewModel.refreshedValues(of:from:)`).
    /// Kept in the row and in the book's record; a reader's copy takes the
    /// row's (`EditableMetadata`).
    var handEdits: HandEdits? {
        get { storage.handEdits }
        set { makeUnique(); storage.handEdits = newValue; storage.unknownKeys.unreadable["handEdits"] = nil }
        _modify { makeUnique(); yield &storage.handEdits }
    }
    /// The book's series, its number there, and its narrator, and which of
    /// them the person typed (FR110, FR114): what its import read, what the
    /// launch refresh read of a book imported before, or what another device
    /// or the person gave it. Details that cannot be read, as a later
    /// TextMouth's may be, count as none and are written back as they were,
    /// until one is changed. Kept in the row, the record, and the removal
    /// marker.
    var details: BookDetails {
        get { storage.details }
        set { makeUnique(); storage.details = newValue; storage.unknownKeys.unreadable["details"] = nil }
        _modify { makeUnique(); storage.unknownKeys.unreadable["details"] = nil; yield &storage.details }
    }
    /// The feed item this row's book was downloaded from (FR03): set for a
    /// podcast episode or an article while it belongs to its feed (FR11),
    /// nil for every other book. A row with a link is a feed item's: its
    /// package lives in its feed's own folder (`Feeds/<feed ID>/`, see
    /// `tmbDirectory`), its row is kept in that feed's index rather than in
    /// library.json (`FeedIndex`), and the library's lists and counts leave
    /// it out (`isFeedItem`). Read when present and written only when set,
    /// so library.json's rows are exactly as they were. The package's record
    /// keeps the link too (`BookMetadata.feedLink`), and keeps it when a
    /// row's link is cleared.
    var feedLink: FeedBookLink? {
        get { storage.feedLink }
        set { makeUnique(); storage.feedLink = newValue }
        _modify { makeUnique(); yield &storage.feedLink }
    }
    /// How this HTML book's page is read (FR67): reader mode's article, or
    /// the whole page, as Book Settings' Reading pop-up chose it or as
    /// Add from URL… set it (`.article`). Nil for every book that records
    /// none, which reads the whole page, as every HTML book did before the
    /// choice (`standingHTMLReading`). A value that cannot be read, as a
    /// later TextMouth's may be, counts as none. A re-read writes it into
    /// the package record with the new text, and the row takes it
    /// afterwards. Kept in the row and the record.
    var htmlReading: HTMLReading? {
        get { storage.htmlReading }
        set { makeUnique(); storage.htmlReading = newValue; storage.unknownKeys.unreadable["htmlReading"] = nil }
        _modify { makeUnique(); yield &storage.htmlReading }
    }
    /// How this book's tables are read (B26): `.commas` once a table in its
    /// text was read with each row's cells joined by a comma and a space, by
    /// an import, by Redo Text Extraction, by a reload from the web, or on
    /// another device, whose reading arrives as a shared value. Every later
    /// rebuild of its content.md reads its tables so, one of a content.md
    /// that was lost, emptied, or left in the cloud included
    /// (`MarkdownCacheService`). Nil for every book that records none, which
    /// reads one space between cells, as every book did before B26, or commas
    /// where its format always has them (`BookFormat.alwaysReadsTableCommas`).
    /// Only such a reading sets it, and nothing clears it but Replace Existing,
    /// whose new copy brings its own.
    ///
    /// `.columnNames` has each cell read after its column's name, in a
    /// spreadsheet (FR58) and in any other book's table that declares a
    /// header (FR25): an import sets it as "Say column names before cells"
    /// says, and a change of that switch, here or on another device, reads the
    /// book again and sets it anew, to `.commas` when the names go. A
    /// spreadsheet's cells are joined by commas whichever it records, and with
    /// none. A value that cannot be read, as a later TextMouth's may be,
    /// counts as none. Kept in the row and the record.
    var tableReading: TableReading? {
        get { storage.tableReading }
        set { makeUnique(); storage.tableReading = newValue; storage.unknownKeys.unreadable["tableReading"] = nil }
        _modify { makeUnique(); yield &storage.tableReading }
    }
    /// The Documents choices this format can apply (DR15, DR16). Adding
    /// the book, changing a switch here or taking a reading by sync sets
    /// them for later reads, including a rebuild of a lost content.md.
    /// When neither the row nor the record gives a readable choice, use
    /// the original reading with numbered slides and without headers,
    /// footers or comments.
    var marginReading: MarginReading? {
        get { storage.marginReading }
        set { makeUnique(); storage.marginReading = newValue; storage.unknownKeys.unreadable["marginReading"] = nil }
        _modify { makeUnique(); yield &storage.marginReading }
    }
    /// The web address this book was added from with Add from URL…, and
    /// what its server said of the copy the book holds (FR67): nil for
    /// every other book. Read when present and written only when set, so
    /// every other row is exactly as it was. Kept in the row and the
    /// record, which keeps it when a row lost its own.
    var webSource: WebSource? {
        get { storage.webSource }
        set { makeUnique(); storage.webSource = newValue; storage.unknownKeys.unreadable["webSource"] = nil }
        _modify { makeUnique(); yield &storage.webSource }
    }
    /// The braille table this braille book's text was read with (FMT21), by
    /// its stored value (`BrailleTableSource`): a bundled table's file name,
    /// such as "en-ueb-g2.ctb", or "mac:" and the file name of one of this
    /// Mac's VoiceOver tables, such as "mac:fr-bfu-g2.ctb" (October 20,
    /// 2026): the Braille setting's table when the book was imported, which
    /// every later reading of the book uses, the Markdown cache's rebuild
    /// included, so a change of the setting never moves the book's text
    /// under its places. A Mac table a macOS update removes or changes is
    /// kept: the book keeps its text, and a rebuild that needs the table
    /// fails by name. Nil for every other book, and read as
    /// `BrailleTableCatalog.defaultTableID` for a braille book whose row and
    /// record lack one. Kept in the row and the record.
    var brailleTable: String? {
        get { storage.brailleTable }
        set { makeUnique(); storage.brailleTable = newValue; storage.unknownKeys.unreadable["brailleTable"] = nil }
        _modify { makeUnique(); yield &storage.brailleTable }
    }
    /// The liblouis version of this Mac's tables when this braille book was
    /// read with one of them (review R2, decision 8), such as "3.34.0", from
    /// the property list beside the Mac's tables. Apple installs liblouis's
    /// tables whole and unmodified, recording the release they come from, so
    /// a macOS update that changes a table changes this version. A rebuild
    /// that finds another version fails by name and keeps the book's text
    /// (`BrailleBookReader.requireUnchangedTable(_:recordedVersion:)`). Nil
    /// for a bundled table, for a book imported before it was recorded, and
    /// when the Mac's tables name no version. Kept in the row, the record,
    /// and the removal marker.
    var brailleTableVersion: String? {
        get { storage.brailleTableVersion }
        set { makeUnique(); storage.brailleTableVersion = newValue; storage.unknownKeys.unreadable["brailleTableVersion"] = nil }
        _modify { makeUnique(); yield &storage.brailleTableVersion }
    }

    /// Who chose `brailleTable` when it was not the listener (brfguess):
    /// `.guessed` for a BRF or BRL whose import found it clearly written in
    /// English Braille, American Edition, and read it with that code's table
    /// in place of the Braille setting's contracted Unified English table
    /// (`BrailleTableGuess`). Nil for every other book, every book imported
    /// before guesses were recorded, and one whose table the listener
    /// chose; choosing a table in Book Settings sets it nil for good. A
    /// value that cannot be read, as a later TextMouth's might be, is nil.
    var brailleTableOrigin: BrailleTableOrigin? {
        get { storage.brailleTableOrigin }
        set { makeUnique(); storage.brailleTableOrigin = newValue; storage.unknownKeys.unreadable["brailleTableOrigin"] = nil }
        _modify { makeUnique(); yield &storage.brailleTableOrigin }
    }
    /// The braille file characters this BRF or BRL book's file writes its
    /// cells in (braillecodes), by the code's id (`BrailleFileCode`), such
    /// as "ascii-na" for North American Braille ASCII, "ascii-eurobraille"
    /// for Eurobraille's six-dot code, or "unicode" for Unicode braille
    /// patterns: the code an import read the file with, or the one a re-read
    /// in other braille file characters in Book Settings read it with,
    /// which every later reading of the book uses. Nil for a book that
    /// records none: every braille book imported before codes were recorded,
    /// every PEF, and every book of another format; a braille book's nil is
    /// read as North American Braille ASCII. An id this TextMouth does not
    /// know, as a later TextMouth's may be, is kept exactly as it is stored,
    /// through every save, and the book's reading refuses it by name, never
    /// reading it as another code. A value that cannot be read counts as
    /// none. A re-read writes its id into the package record first, with
    /// the new text, and the row takes it afterwards, so the record's code
    /// stands over the row's when it names one
    /// (`BrailleFileCodeRecord.standing(row:recorded:)`). An older TextMouth
    /// ignores the key, and drops it from both the row and the record at its
    /// next write: a Unicode book then heals at its next rebuild here, its
    /// bytes recognized (`brailleFileCodeForReading()`), but a Eurobraille
    /// book is read as North American Braille ASCII, which is why the
    /// changelog asks that such a library not be opened in an earlier
    /// TextMouth (the review of October 30, finding 1). Kept in the row, the
    /// record, and the removal marker.
    var brailleFileCode: String? {
        get { storage.brailleFileCode }
        set { makeUnique(); storage.brailleFileCode = newValue; storage.unknownKeys.unreadable["brailleFileCode"] = nil }
        _modify { makeUnique(); yield &storage.brailleFileCode }
    }
    /// The encoding TextMouth guessed this plain-text, Markdown, or HTML
    /// book's file is in (FMT16), by its identifier in `TextEncodingCatalog`,
    /// such as "windows-1251" or "koi8-r": set when the book is imported from
    /// a file whose bytes named no encoding (not UTF-8, no byte-order mark,
    /// no declaration) and `TextEncodingGuesser` found one that reads them
    /// better than the Windows-1252 default. Every later reading of the
    /// book uses it, the Markdown cache's rebuild included
    /// (`TextFileDecoder.EncodingPolicy.recorded(_:)`), so that a better
    /// guesser, or a macOS update, never moves the book's text under its
    /// reader's places. Nil for a book whose bytes named their encoding, for
    /// one Windows-1252 reads correctly, and for every book imported before
    /// guesses were recorded, which are read as they always were. Kept in the
    /// row, the record, and the removal marker.
    ///
    /// Since the listener can choose a book's encoding in Book Settings
    /// (encodingchoice), it holds the choice too, and `textEncodingSource`
    /// says who decided it: the two travel together (`textEncodingRecord`).
    var textEncoding: String? {
        get { storage.textEncoding }
        set { makeUnique(); storage.textEncoding = newValue; storage.unknownKeys.unreadable["textEncoding"] = nil }
        _modify { makeUnique(); yield &storage.textEncoding }
    }
    /// Who decided `textEncoding` (encodingchoice): the listener's choice of
    /// an encoding, or of Automatic, in Book Settings; nil for the
    /// import (FMT16), which is every book the listener has not chosen for,
    /// so their rows and records are written exactly as before. A value that
    /// cannot be read, as a later TextMouth's might be, is nil. Kept in the
    /// row, the record, and the removal marker.
    var textEncodingSource: TextEncodingSource? {
        get { storage.textEncodingSource }
        set { makeUnique(); storage.textEncodingSource = newValue; storage.unknownKeys.unreadable["textEncodingSource"] = nil }
        _modify { makeUnique(); yield &storage.textEncodingSource }
    }
    /// The keys of this book's library row that this TextMouth does not know
    /// (V04, `UnknownKeys`): what a later TextMouth added to the row, read
    /// with it and written back with it exactly as they were. Empty for
    /// every row this version or an earlier one wrote, and for every book
    /// made here. They are the row's own: every change to a field leaves
    /// them alone, a copy keeps them, and they are compared by `==`. The
    /// package's record keeps its own (`BookInfo.unknownKeys`,
    /// `BookMetadata.unknownKeys`, `BookState.unknownKeys`), under names of
    /// its own, so neither is ever written into the other.
    var unknownKeys: UnknownKeys {
        get { storage.unknownKeys }
        set { makeUnique(); storage.unknownKeys = newValue }
        _modify { makeUnique(); yield &storage.unknownKeys }
    }
    /// The keys of a library row. `CaseIterable`, so that the names this
    /// version knows can be listed (`knownKeyNames`) and tests can hold the
    /// hand-written encoder and decoder to them.
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case audioImportHash, localHeadingPause
        case id, title, author, format, filePath, md5Hash, folderPath, dateAdded, lastOpened, readingPosition, bookmarks, totalWordCount, totalCharacterCount, tmbDirectoryName, sourceFilePath, lastPlaybackStarted, lastPlaybackStopped, localVoiceID, localWPM, localPitch, skippedHeadingIDs, skippedHeadings, waitingSkippedHeadings, localEndOfBookBehavior, localSkipForwardUnit, localSkipBackwardUnit, formattedTextScope, manualSortOrder, audioDuration, audioAlbum, audioGenre, audioYear, epubPublisher, epubPublicationDate, epubISBN, epubLanguage, epubIdentifier, epubVersion, cacheFormatVersion, contentIndexVersion, textCacheFingerprint, editedText, pageReaderVersion, metadataReaderVersion, handEdits, details, feedLink, brailleTable, brailleTableVersion, brailleTableOrigin, brailleFileCode, textEncoding, textEncodingSource, htmlReading, tableReading, marginReading, webSource
    }
    /// The names of a row's keys that this version knows: every other member
    /// of a row is kept as it is (`unknownKeys`). Not private, so a test can
    /// hold the encoder and the box's fields to them.
    static let knownKeyNames = CodingKeys.names
    /// What a stored row holds, for the scan that says whether a file can
    /// hold unknown keys (`StoredKeyScan`): its keys, and each member that
    /// is a record keeping unknown keys of its own, or a list of them. A
    /// field added to `Book` whose type keeps unknown keys is added here
    /// too (`UnknownKeysTests` fails until it is).
    static let keySchema = StoredKeySchema(
        names: knownKeyNames,
        objects: [
            CodingKeys.readingPosition.stringValue: ReadingPosition.keySchema,
            CodingKeys.bookmarks.stringValue: Bookmark.keySchema,
            CodingKeys.skippedHeadings.stringValue: SkippedHeading.keySchema,
            CodingKeys.waitingSkippedHeadings.stringValue: SkippedHeading.keySchema,
            CodingKeys.textCacheFingerprint.stringValue: TextCacheFingerprint.keySchema,
            CodingKeys.editedText.stringValue: EditedText.keySchema,
            CodingKeys.handEdits.stringValue: HandEdits.keySchema,
            CodingKeys.details.stringValue: BookDetails.keySchema,
            CodingKeys.feedLink.stringValue: FeedBookLink.keySchema,
            CodingKeys.webSource.stringValue: WebSource.keySchema,
        ]
    )
    func encode(to encoder: Encoder) throws {
        guard LibraryHome.acceptsSharedWrite(belongsToSharedLibrary) else { throw CocoaError(.fileWriteNoPermission) }
        // The row's unknown keys first, so a field always wins (V04);
        // nothing at all for a row without any.
        try storage.unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(storage.id, forKey: .id)
        try container.encode(storage.title, forKey: .title)
        try container.encode(storage.author, forKey: .author)
        try container.encode(storage.format, forKey: .format)
        try container.encode(filePath, forKey: .filePath)
        try container.encode(storage.md5Hash, forKey: .md5Hash)
        try storage.unknownKeys.writeKeepingUnreadable(storage.audioImportHash, .audioImportHash, to: &container)
        try container.encode(storage.folderPath, forKey: .folderPath)
        try container.encode(storage.dateAdded, forKey: .dateAdded)
        try container.encodeIfPresent(storage.lastOpened, forKey: .lastOpened)
        try container.encodeIfPresent(storage.readingPosition, forKey: .readingPosition)
        try container.encode(storage.bookmarks, forKey: .bookmarks)
        try container.encodeIfPresent(storage.totalWordCount, forKey: .totalWordCount)
        try container.encodeIfPresent(storage.totalCharacterCount, forKey: .totalCharacterCount)
        try container.encode(storage.tmbDirectoryName, forKey: .tmbDirectoryName)
        try container.encodeIfPresent(storage.sourceFilePath, forKey: .sourceFilePath)
        try container.encodeIfPresent(storage.lastPlaybackStarted, forKey: .lastPlaybackStarted)
        try container.encodeIfPresent(storage.lastPlaybackStopped, forKey: .lastPlaybackStopped)
        try container.encodeIfPresent(storage.localVoiceID, forKey: .localVoiceID)
        try storage.unknownKeys.writeKeepingUnreadable(storage.localWPM, .localWPM, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.localPitch, .localPitch, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.localHeadingPause, .localHeadingPause, to: &container)
        try container.encodeIfPresent(storage.skippedHeadingIDs, forKey: .skippedHeadingIDs)
        try storage.unknownKeys.writeKeepingUnreadable(skipsForStorage, .skippedHeadings, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.waitingSkippedHeadings, .waitingSkippedHeadings, to: &container)
        try container.encodeIfPresent(storage.localEndOfBookBehavior, forKey: .localEndOfBookBehavior)
        try container.encodeIfPresent(storage.localSkipForwardUnit, forKey: .localSkipForwardUnit)
        try container.encodeIfPresent(storage.localSkipBackwardUnit, forKey: .localSkipBackwardUnit)
        try storage.unknownKeys.writeKeepingUnreadable(storage.formattedTextScope, .formattedTextScope, to: &container)
        try container.encodeIfPresent(storage.manualSortOrder, forKey: .manualSortOrder)
        try container.encodeIfPresent(storage.audioDuration, forKey: .audioDuration)
        try container.encodeIfPresent(storage.audioAlbum, forKey: .audioAlbum)
        try container.encodeIfPresent(storage.audioGenre, forKey: .audioGenre)
        try container.encodeIfPresent(storage.audioYear, forKey: .audioYear)
        try container.encodeIfPresent(storage.epubPublisher, forKey: .epubPublisher)
        try container.encodeIfPresent(storage.epubPublicationDate, forKey: .epubPublicationDate)
        try container.encodeIfPresent(storage.epubISBN, forKey: .epubISBN)
        try container.encodeIfPresent(storage.epubLanguage, forKey: .epubLanguage)
        try container.encodeIfPresent(storage.epubIdentifier, forKey: .epubIdentifier)
        try container.encodeIfPresent(storage.epubVersion, forKey: .epubVersion)
        try container.encodeIfPresent(storage.cacheFormatVersion, forKey: .cacheFormatVersion)
        try container.encodeIfPresent(storage.contentIndexVersion, forKey: .contentIndexVersion)
        try container.encodeIfPresent(storage.textCacheFingerprint, forKey: .textCacheFingerprint)
        try container.encodeIfPresent(storage.editedText, forKey: .editedText)
        try container.encodeIfPresent(storage.pageReaderVersion, forKey: .pageReaderVersion)
        try container.encodeIfPresent(storage.metadataReaderVersion, forKey: .metadataReaderVersion)
        try storage.unknownKeys.writeKeepingUnreadable(storage.handEdits, .handEdits, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.details.stored, .details, to: &container)
        try container.encodeIfPresent(storage.feedLink, forKey: .feedLink)
        try storage.unknownKeys.writeKeepingUnreadable(storage.brailleTable, .brailleTable, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.brailleTableVersion, .brailleTableVersion, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.brailleTableOrigin, .brailleTableOrigin, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.brailleFileCode, .brailleFileCode, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.textEncoding, .textEncoding, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.textEncodingSource, .textEncodingSource, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.htmlReading, .htmlReading, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.tableReading, .tableReading, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.marginReading, .marginReading, to: &container)
        try storage.unknownKeys.writeKeepingUnreadable(storage.webSource, .webSource, to: &container)
    }
    static func == (lhs: Book, rhs: Book) -> Bool {
        if lhs.storage === rhs.storage { return true }
        return lhs.storage.id == rhs.storage.id
            && lhs.storage.title == rhs.storage.title
            && lhs.storage.author == rhs.storage.author
            && lhs.storage.format == rhs.storage.format
            && lhs.storage.filePath == rhs.storage.filePath
            && lhs.storage.md5Hash == rhs.storage.md5Hash
            && lhs.storage.audioImportHash == rhs.storage.audioImportHash
            && lhs.storage.folderPath == rhs.storage.folderPath
            && lhs.storage.dateAdded == rhs.storage.dateAdded
            && lhs.storage.lastOpened == rhs.storage.lastOpened
            && lhs.storage.readingPosition == rhs.storage.readingPosition
            && lhs.storage.bookmarks == rhs.storage.bookmarks
            && lhs.storage.totalWordCount == rhs.storage.totalWordCount
            && lhs.storage.totalCharacterCount == rhs.storage.totalCharacterCount
            && lhs.storage.tmbDirectoryName == rhs.storage.tmbDirectoryName
            && lhs.storage.sourceFilePath == rhs.storage.sourceFilePath
            && lhs.storage.lastPlaybackStarted == rhs.storage.lastPlaybackStarted
            && lhs.storage.lastPlaybackStopped == rhs.storage.lastPlaybackStopped
            && lhs.storage.localVoiceID == rhs.storage.localVoiceID
            && lhs.storage.localWPM == rhs.storage.localWPM
            && lhs.storage.localPitch == rhs.storage.localPitch
            && lhs.storage.localHeadingPause == rhs.storage.localHeadingPause
            && lhs.storage.skippedHeadingIDs == rhs.storage.skippedHeadingIDs
            && lhs.storage.skippedHeadings == rhs.storage.skippedHeadings
            && lhs.storage.waitingSkippedHeadings == rhs.storage.waitingSkippedHeadings
            && lhs.storage.localEndOfBookBehavior == rhs.storage.localEndOfBookBehavior
            && lhs.storage.localSkipForwardUnit == rhs.storage.localSkipForwardUnit
            && lhs.storage.localSkipBackwardUnit == rhs.storage.localSkipBackwardUnit
            && lhs.storage.formattedTextScope == rhs.storage.formattedTextScope
            && lhs.storage.manualSortOrder == rhs.storage.manualSortOrder
            && lhs.storage.audioDuration == rhs.storage.audioDuration
            && lhs.storage.audioAlbum == rhs.storage.audioAlbum
            && lhs.storage.audioGenre == rhs.storage.audioGenre
            && lhs.storage.audioYear == rhs.storage.audioYear
            && lhs.storage.epubPublisher == rhs.storage.epubPublisher
            && lhs.storage.epubPublicationDate == rhs.storage.epubPublicationDate
            && lhs.storage.epubISBN == rhs.storage.epubISBN
            && lhs.storage.epubLanguage == rhs.storage.epubLanguage
            && lhs.storage.epubIdentifier == rhs.storage.epubIdentifier
            && lhs.storage.epubVersion == rhs.storage.epubVersion
            && lhs.storage.cacheFormatVersion == rhs.storage.cacheFormatVersion
            && lhs.storage.contentIndexVersion == rhs.storage.contentIndexVersion
            && lhs.storage.textCacheFingerprint == rhs.storage.textCacheFingerprint
            && lhs.storage.editedText == rhs.storage.editedText
            && lhs.storage.pageReaderVersion == rhs.storage.pageReaderVersion
            && lhs.storage.metadataReaderVersion == rhs.storage.metadataReaderVersion
            && lhs.storage.handEdits == rhs.storage.handEdits
            && lhs.storage.details == rhs.storage.details
            && lhs.storage.feedLink == rhs.storage.feedLink
            && lhs.storage.brailleTable == rhs.storage.brailleTable
            && lhs.storage.brailleTableVersion == rhs.storage.brailleTableVersion
            && lhs.storage.brailleTableOrigin == rhs.storage.brailleTableOrigin
            && lhs.storage.brailleFileCode == rhs.storage.brailleFileCode
            && lhs.storage.textEncoding == rhs.storage.textEncoding
            && lhs.storage.textEncodingSource == rhs.storage.textEncodingSource
            && lhs.storage.htmlReading == rhs.storage.htmlReading
            && lhs.storage.tableReading == rhs.storage.tableReading
            && lhs.storage.marginReading == rhs.storage.marginReading
            && lhs.storage.webSource == rhs.storage.webSource
            && lhs.storage.unknownKeys == rhs.storage.unknownKeys
    }
    /// Hashes the book's id alone. `==` compares the id among all its other
    /// fields, so two equal books always share an id and so hash alike, which
    /// is all `Hashable` asks. Two books with one id and different fields hash
    /// the same and still compare unequal, so a `Set` or dictionary keeps them
    /// apart; the id is also the one field no edit changes, so a book's hash
    /// stays put while its fields change.
    func hash(into hasher: inout Hasher) {
        hasher.combine(storage.id)
    }
    /// A book is unopened while it has never been opened (`lastOpened` is
    /// nil). It is what the Unopened category lists, and what a row's "New"
    /// and `BookState.isNew` read.
    var isUnopened: Bool { lastOpened == nil }

    /// Whether this row is a feed item's download (FR11): its feed lists it,
    /// and the library's own lists, counts, and maintenance leave it out.
    var isFeedItem: Bool {
        feedLink != nil
    }
    /// The author a book is listed under when nothing names one
    /// (`AuthorPlaceholder.unknownAuthor`, with the parsers in TextMouthParsers).
    static let unknownAuthor = AuthorPlaceholder.unknownAuthor

    /// Whether `author` is the placeholder for an author nothing named
    /// (`AuthorPlaceholder.isUnknownAuthor(_:)`).
    static func isUnknownAuthor(_ author: String) -> Bool {
        AuthorPlaceholder.isUnknownAuthor(author)
    }

    /// The author as the interface shows it: the placeholder `unknownAuthor`
    /// (which the library stores in English) in the interface language, and
    /// any other author as written.
    nonisolated static func displayAuthor(_ author: String) -> String {
        author == unknownAuthor
            // Translators: Fallback author in library column and book information.
            ? InterfaceText.line("book.unknownAuthor", "Unknown")
            : author
    }

    init(
        id: UUID = UUID(),
        title: String,
        author: String = Book.unknownAuthor,
        format: BookFormat,
        filePath: String,
        md5Hash: String,
        audioImportHash: String? = nil,
        folderPath: String = "",
        dateAdded: Date = Date(),
        lastOpened: Date? = nil,
        readingPosition: ReadingPosition? = nil,
        bookmarks: [Bookmark] = [],
        totalWordCount: Int? = nil,
        totalCharacterCount: Int? = nil,
        tmbDirectoryName: String = "",
        sourceFilePath: String? = nil,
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
        audioAlbum: String? = nil,
        audioGenre: String? = nil,
        audioYear: String? = nil,
        epubPublisher: String? = nil,
        epubPublicationDate: String? = nil,
        epubISBN: String? = nil,
        epubLanguage: String? = nil,
        epubIdentifier: String? = nil,
        epubVersion: String? = nil,
        cacheFormatVersion: String? = nil,
        contentIndexVersion: String? = nil,
        textCacheFingerprint: TextCacheFingerprint? = nil,
        editedText: EditedText? = nil,
        pageReaderVersion: String? = nil,
        metadataReaderVersion: String? = nil,
        handEdits: HandEdits? = nil,
        details: BookDetails = BookDetails(),
        feedLink: FeedBookLink? = nil,
        brailleTable: String? = nil,
        brailleTableVersion: String? = nil,
        brailleFileCode: String? = nil,
        textEncoding: String? = nil,
        textEncodingSource: TextEncodingSource? = nil,
        brailleTableOrigin: BrailleTableOrigin? = nil,
        htmlReading: HTMLReading? = nil,
        tableReading: TableReading? = nil,
        marginReading: MarginReading? = nil,
        webSource: WebSource? = nil,
        home: LibraryHome = .shared
    ) {
        storage = Storage(id: id, format: format, dateAdded: dateAdded)
        // The assignments below write this new, unshared box directly, so
        // they need no copy on write.
        storage.title = title
        storage.author = author
        storage.format = format
        storage.filePath = Source(filePath, home: home)
        storage.md5Hash = md5Hash
        storage.audioImportHash = audioImportHash
        storage.folderPath = folderPath
        storage.dateAdded = dateAdded
        storage.lastOpened = lastOpened
        storage.readingPosition = readingPosition
        storage.bookmarks = bookmarks
        storage.totalWordCount = totalWordCount
        storage.totalCharacterCount = totalCharacterCount
        storage.tmbDirectoryName = home.package?.lastPathComponent ?? tmbDirectoryName
        storage.sourceFilePath = sourceFilePath
        storage.lastPlaybackStarted = lastPlaybackStarted
        storage.lastPlaybackStopped = lastPlaybackStopped
        storage.localVoiceID = localVoiceID
        storage.localWPM = localWPM
        storage.localPitch = localPitch
        storage.localHeadingPause = localHeadingPause
        storage.skippedHeadingIDs = skippedHeadingIDs
        storage.skippedHeadings = SkippedHeading.inStep(with: skippedHeadingIDs, keeping: skippedHeadings)
        storage.waitingSkippedHeadings = SkippedHeading.stored(waitingSkippedHeadings)
        storage.localEndOfBookBehavior = localEndOfBookBehavior
        storage.localSkipForwardUnit = localSkipForwardUnit
        storage.localSkipBackwardUnit = localSkipBackwardUnit
        storage.formattedTextScope = formattedTextScope
        storage.manualSortOrder = manualSortOrder
        storage.audioDuration = audioDuration
        storage.audioAlbum = audioAlbum
        storage.audioGenre = audioGenre
        storage.audioYear = audioYear
        storage.epubPublisher = epubPublisher
        storage.epubPublicationDate = epubPublicationDate
        storage.epubISBN = epubISBN
        storage.epubLanguage = epubLanguage
        storage.epubIdentifier = epubIdentifier
        storage.epubVersion = epubVersion
        storage.cacheFormatVersion = cacheFormatVersion
        storage.contentIndexVersion = contentIndexVersion
        storage.textCacheFingerprint = textCacheFingerprint
        storage.editedText = editedText
        storage.pageReaderVersion = pageReaderVersion
        storage.metadataReaderVersion = metadataReaderVersion
        storage.handEdits = handEdits
        storage.details = details
        storage.feedLink = feedLink
        storage.brailleTable = brailleTable
        storage.brailleTableVersion = brailleTableVersion
        storage.brailleFileCode = brailleFileCode
        storage.textEncoding = textEncoding
        storage.textEncodingSource = textEncodingSource
        storage.brailleTableOrigin = brailleTableOrigin
        storage.htmlReading = htmlReading
        storage.tableReading = tableReading
        storage.marginReading = marginReading
        storage.webSource = webSource
    }

    // Custom decoding to handle missing fields from old library.json.
    // Counts, speed, and pitch are validated with `SettingsPolicy` (and
    // positions and bookmarks validate themselves), so a hand-edited or
    // damaged value is repaired instead of failing the whole library.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var unreadable: [String: JSONValue] = [:]
        let fields = LenientFields(container, source: SettingsPolicy.bookStateSource) { key, raw in
            // Local caches, counts and feed links keep their usual repair.
            switch key {
            case .localWPM, .localPitch, .localHeadingPause, .skippedHeadings, .waitingSkippedHeadings, .handEdits, .details,
                 .brailleTable, .brailleTableVersion, .brailleFileCode, .brailleTableOrigin,
                 .textEncoding, .textEncodingSource, .htmlReading, .tableReading, .marginReading, .webSource,
                 .formattedTextScope, .audioImportHash:
                unreadable[key.stringValue] = raw
            default: break
            }
        }
        // The box needs an id, a format, and a date to exist; each is
        // overwritten by its decoded value just below.
        storage = Storage(id: UUID(), format: .epub, dateAdded: Date())
        storage.id = try container.decode(UUID.self, forKey: .id)
        storage.title = try container.decode(String.self, forKey: .title)
        storage.author = try container.decode(String.self, forKey: .author)
        storage.format = try container.decode(BookFormat.self, forKey: .format)
        storage.filePath = Source(try container.decode(String.self, forKey: .filePath))
        storage.md5Hash = try container.decode(String.self, forKey: .md5Hash)
        storage.audioImportHash = fields.optionalValue(.audioImportHash) { $0.isEmpty ? nil : $0 }
        storage.folderPath = try container.decode(String.self, forKey: .folderPath)
        storage.dateAdded = try container.decode(Date.self, forKey: .dateAdded)
        storage.lastOpened = try container.decodeIfPresent(Date.self, forKey: .lastOpened)
        storage.readingPosition = try container.decodeIfPresent(ReadingPosition.self, forKey: .readingPosition)
        storage.bookmarks = try container.decode([Bookmark].self, forKey: .bookmarks)
        storage.totalWordCount = fields.count(.totalWordCount)
        storage.totalCharacterCount = fields.count(.totalCharacterCount)
        storage.tmbDirectoryName = try container.decodeIfPresent(String.self, forKey: .tmbDirectoryName) ?? ""
        storage.sourceFilePath = try container.decodeIfPresent(String.self, forKey: .sourceFilePath)
        storage.lastPlaybackStarted = try container.decodeIfPresent(Date.self, forKey: .lastPlaybackStarted)
        storage.lastPlaybackStopped = try container.decodeIfPresent(Date.self, forKey: .lastPlaybackStopped)
        storage.localVoiceID = try container.decodeIfPresent(String.self, forKey: .localVoiceID)
        // `localWPM` holds words per minute for text and a multiplier for audio.
        let isAudio = format.isAudio
        storage.localWPM = fields.optionalValue(.localWPM) { SettingsPolicy.validatedLocalSpeed($0, isAudio: isAudio) }
        storage.localPitch = fields.optionalValue(.localPitch, validate: SettingsPolicy.validatedLocalPitch)
        storage.localHeadingPause = fields.optionalValue(.localHeadingPause, validate: SettingsPolicy.localHeadingPause)
        storage.skippedHeadingIDs = try container.decodeIfPresent([String].self, forKey: .skippedHeadingIDs)
        // Skipped headings that cannot be read count as none; either way
        // they are put in step with the IDs, which an older build may have
        // changed alone.
        storage.skippedHeadings = SkippedHeading.inStep(with: skippedHeadingIDs, keeping: fields.optionalValue(.skippedHeadings) { $0 })
        // Waiting skips that cannot be read count as none; an empty list is
        // none too.
        storage.waitingSkippedHeadings = SkippedHeading.stored(fields.optionalValue(.waitingSkippedHeadings) { $0 })
        storage.localEndOfBookBehavior = try container.decodeIfPresent(String.self, forKey: .localEndOfBookBehavior)
        storage.localSkipForwardUnit = try container.decodeIfPresent(String.self, forKey: .localSkipForwardUnit)
        storage.localSkipBackwardUnit = try container.decodeIfPresent(String.self, forKey: .localSkipBackwardUnit)
        // How the formatted text shows is never worth failing the library over.
        storage.formattedTextScope = fields.optionalValue(.formattedTextScope) { $0 }
        storage.manualSortOrder = try container.decodeIfPresent(Int.self, forKey: .manualSortOrder)
        storage.audioDuration = try container.decodeIfPresent(TimeInterval.self, forKey: .audioDuration)
        storage.audioAlbum = try container.decodeIfPresent(String.self, forKey: .audioAlbum)
        storage.audioGenre = try container.decodeIfPresent(String.self, forKey: .audioGenre)
        storage.audioYear = try container.decodeIfPresent(String.self, forKey: .audioYear)
        storage.epubPublisher = try container.decodeIfPresent(String.self, forKey: .epubPublisher)
        storage.epubPublicationDate = try container.decodeIfPresent(String.self, forKey: .epubPublicationDate)
        storage.epubISBN = try container.decodeIfPresent(String.self, forKey: .epubISBN)
        storage.epubLanguage = try container.decodeIfPresent(String.self, forKey: .epubLanguage)
        storage.epubIdentifier = try container.decodeIfPresent(String.self, forKey: .epubIdentifier)
        storage.epubVersion = try container.decodeIfPresent(String.self, forKey: .epubVersion)
        // Decode as String, falling back to converting old Int values for compatibility
        if let str = try? container.decodeIfPresent(String.self, forKey: .cacheFormatVersion) {
            storage.cacheFormatVersion = str
        } else if let intVal = try? container.decodeIfPresent(Int.self, forKey: .cacheFormatVersion) {
            storage.cacheFormatVersion = "\(intVal).0.0"
        } else {
            storage.cacheFormatVersion = nil
        }
        storage.contentIndexVersion = try container.decodeIfPresent(String.self, forKey: .contentIndexVersion)
        // A fingerprint that cannot be read counts as none: the cache is then
        // checked as one written before fingerprints, instead of the whole
        // library failing over one damaged field.
        storage.textCacheFingerprint = fields.optionalValue(.textCacheFingerprint) { $0 }
        // A record of an edit that cannot be read counts as none, as a
        // fingerprint does; older rows have none (B12).
        storage.editedText = fields.optionalValue(.editedText) { $0 }
        // A version that cannot be read counts as none: the book is then
        // read again for its pages, which only keeps its text if it is
        // unchanged (PG09).
        storage.pageReaderVersion = fields.optionalValue(.pageReaderVersion) { $0 }
        storage.metadataReaderVersion = try container.decodeIfPresent(String.self, forKey: .metadataReaderVersion)
        // A record of hand edits that cannot be read counts as none, as a
        // fingerprint does: the row is then one nothing was recorded for,
        // which the metadata refresh treats with the most care.
        storage.handEdits = fields.optionalValue(.handEdits) { $0 }
        // Details that cannot be read count as none, instead of the whole
        // library failing over them, and stay in the row as they were.
        storage.details = fields.optionalValue(.details) { $0 } ?? BookDetails()
        // A feed link that cannot be read counts as none (FR11): the row is
        // then a book of the library's own rather than the whole library
        // failing over it.
        storage.feedLink = fields.optionalValue(.feedLink) { $0 }
        // A braille table name that cannot be read counts as none (FMT21),
        // so the book reads with the default table instead of the whole
        // library failing over one damaged field.
        storage.brailleTable = fields.optionalValue(.brailleTable) { $0 }
        storage.brailleTableVersion = fields.optionalValue(.brailleTableVersion) { $0 }
        // A braille file code that cannot be read counts as none
        // (braillecodes), as a damaged table name does, instead of the whole
        // library failing over it; the package record's code, when it names
        // one, stands over it (`BrailleFileCodeRecord.standing(row:recorded:)`).
        storage.brailleFileCode = fields.optionalValue(.brailleFileCode) { $0 }
        // A text encoding that cannot be read counts as none (FMT16): the book
        // is then read as every book was before guesses were recorded.
        storage.textEncoding = fields.optionalValue(.textEncoding) { $0 }
        // Who decided it, when it cannot be read (a later TextMouth's value),
        // counts as the import: the encoding then reads as a guess.
        storage.textEncodingSource = fields.optionalValue(.textEncodingSource) { $0 }
        // Who chose the braille table, when it cannot be read (a later
        // TextMouth's value), counts as nobody: the table then reads as the
        // listener's own, with no "guessed" said of it.
        storage.brailleTableOrigin = fields.optionalValue(.brailleTableOrigin) { $0 }
        // How an HTML book is read, and where on the web a book came from
        // (FR67): either that cannot be read counts as none, so the book
        // reads the whole page, or is a book with no address to reload,
        // instead of the whole library failing over it.
        storage.htmlReading = fields.optionalValue(.htmlReading) { $0 }
        storage.webSource = fields.optionalValue(.webSource) { $0 }
        // How a book's tables are read (B26): a value that cannot be read
        // counts as none, so the book reads its tables as before B26 unless
        // its content.md or its record says otherwise, instead of the whole
        // library failing over it.
        storage.tableReading = fields.optionalValue(.tableReading) { $0 }
        // What is read of its margins (DR15, DR16), the same way.
        storage.marginReading = fields.optionalValue(.marginReading) { $0 }
        // Every member that is none of the keys above is kept as it is, to
        // be written back with the row (V04).
        storage.unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
        storage.unknownKeys.unreadable = unreadable
    }

    /// The .tmb package directory URL: in the library, or, while an import
    /// is staging this book's package, wherever the import builds it, which
    /// can be this Mac's Import Staging folder (`ImportStaging`, FR02).
    ///
    /// A feed item's package is in its feed's own folder, `Feeds/<feed
    /// ID>/`, outside the Library folder (FR11); every other book's is in its
    /// library folder. Every use of an existing package follows this one
    /// rule: record saves, package deletion, cloud state, transcripts, the
    /// reader's working copy, and Show in Finder.
    var tmbDirectory: URL {
        if let package = home.package { return package }
        if let staged = ImportStaging.directory(ofStagedPackage: tmbDirectoryName) {
            return staged
        }
        return packageDirectory(inDataDirectory: TextMouthPaths.root)
    }

    /// Where this book's package is in the data directory at `root`, as
    /// `tmbDirectory` places it there: in its feed's folder for a feed item
    /// (FR11), and otherwise in its library folder, exactly where
    /// `TextMouthPaths.tmbPath(folderPath:tmbName:)` names it for the data
    /// directory in use. A data-directory move places each package of the
    /// copy it stages this way (`DataDirectoryMigrator`).
    func packageDirectory(inDataDirectory root: URL) -> URL {
        fileLocation.packageDirectory(inDataDirectory: root)
    }

    /// The actual book file URL inside the .tmb package
    var bookFileURL: URL {
        URL(fileURLWithPath: filePath)
    }

    /// The effective WPM for this book: local override if set, otherwise the provided fallback
    func effectiveWPM(fallback: Double) -> Double {
        localWPM ?? fallback
    }

    /// The playback speed of this audiobook: its own (saved in `localWPM`,
    /// which holds a multiplier for an audiobook), else `fallback`, the
    /// global default (`SettingsViewModel.defaultAudioSpeed`, FR71). Either
    /// way it is clamped and snapped as every audio speed is
    /// (`AudioSpeed.normalized(_:)`), including a legacy zero-speed value.
    func effectiveAudioSpeed(fallback: Double) -> Double {
        AudioSpeed.normalized(localWPM ?? fallback)
    }

    /// The pitch of this audiobook's audio (FR81): its own (saved in
    /// `localPitch`, which holds the audio's pitch for an audiobook, as
    /// `localWPM` holds its speed), else `fallback`, the global default
    /// (`SettingsViewModel.defaultAudioPitch`), on the grid every audio pitch
    /// is on (`AudioPitch.normalized(_:)`).
    func effectiveAudioPitch(fallback: Double) -> Double {
        AudioPitch.normalized(localPitch ?? fallback)
    }

    /// The fields of a book that content analysis owns: the word and
    /// character counts, the audio duration, the versions of the content
    /// index and text cache they were measured from, and the fingerprints of
    /// the files that text cache was written from, and the edit of the text
    /// that content.md holds (`EditedText`), if any. An analysis result
    /// changes these and nothing else, whether it lands in the package
    /// record or on the library row. Every other field of a book is user
    /// state or metadata, which only the user's own actions change.
    struct ContentAnalysisFields: Equatable, Sendable {
        var totalWordCount: Int?
        var totalCharacterCount: Int?
        var audioDuration: TimeInterval?
        var contentIndexVersion: String?
        var cacheFormatVersion: String?
        var textCacheFingerprint: TextCacheFingerprint? = nil
        var editedText: EditedText? = nil
        var pageReaderVersion: String? = nil
    }

    /// This book's analysis-owned fields. Setting them changes exactly those
    /// fields, so a record or a row that takes an analysis keeps every
    /// reading position, bookmark, setting, and edit it had.
    var contentAnalysisFields: ContentAnalysisFields {
        get {
            ContentAnalysisFields(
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
        set {
            totalWordCount = newValue.totalWordCount
            totalCharacterCount = newValue.totalCharacterCount
            audioDuration = newValue.audioDuration
            contentIndexVersion = newValue.contentIndexVersion
            cacheFormatVersion = newValue.cacheFormatVersion
            textCacheFingerprint = newValue.textCacheFingerprint
            editedText = newValue.editedText
            pageReaderVersion = newValue.pageReaderVersion
        }
    }

    /// Records a completed analysis of this book: the statistics and version
    /// of `index` and, when the analysis vouches for one, the version of the
    /// text cache it read or wrote. A nil `cacheFormatVersion` keeps the
    /// book's own, since such an analysis says nothing about the cache. The
    /// cache's fingerprints always come from `index`, which carries those of
    /// the files it was made from, so a book never keeps fingerprints that
    /// describe another index than the one recorded with them.
    ///
    /// The record of an edit (`editedText`, B12) holds only while content.md
    /// is that edit: when `index` carries a text-cache fingerprint whose
    /// content.md digest is another than the edit's, the book's text is not
    /// the edit any more (Redo Text Extraction wrote the source's text, or
    /// another edit was taken), and the record goes. An index with no
    /// fingerprint says nothing about content.md, so the record stays.
    mutating func applyContentAnalysis(_ index: BookContentIndex, cacheFormatVersion: String?) {
        contentAnalysisFields = ContentAnalysisFields(
            totalWordCount: index.totalWordCount,
            totalCharacterCount: index.totalCharacterCount,
            audioDuration: index.totalAudioDuration,
            contentIndexVersion: index.version,
            cacheFormatVersion: cacheFormatVersion ?? self.cacheFormatVersion,
            textCacheFingerprint: index.textCacheFingerprint,
            editedText: editedText.flatMap { edit in
                guard let digest = index.textCacheFingerprint?.cache.digest else { return edit }
                return digest == edit.cacheDigest ? edit : nil
            },
            // An analysis says nothing about which page reader wrote
            // content.md: only a generation stamps it (PG09).
            pageReaderVersion: pageReaderVersion
        )
    }

    /// Records the statistics and version of `index`, keeping the book's text
    /// cache version (see `applyContentAnalysis(_:cacheFormatVersion:)`).
    mutating func applyContentIndexSummary(_ index: BookContentIndex) {
        applyContentAnalysis(index, cacheFormatVersion: nil)
    }

    /// Whether this book overrides any global voice, speed, or pitch setting.
    var hasLocalVoiceSettings: Bool {
        localVoiceID != nil || localWPM != nil || localPitch != nil
    }

    /// The voice, speed, and pitch this book keeps of its own, together: what
    /// a reader sets, and what Save to Global Settings copies. The speed is in
    /// words a minute, or a multiple for an audiobook (`PlaybackKind`).
    var localVoiceSettings: PlaybackChoices {
        get { PlaybackChoices(voiceID: localVoiceID, speed: localWPM, pitch: localPitch) }
        set {
            localVoiceID = newValue.voiceID
            localWPM = newValue.speed
            localPitch = newValue.pitch
        }
    }

    /// Whether this book keeps a setting of its own of the kind it plays as,
    /// so that a change made while reading it changes the book alone (FR23).
    /// An audiobook's voice is none: only "Where Am I?" speaks in it.
    var keepsOwnPlayback: Bool {
        format.isAudio ? localWPM != nil || localPitch != nil : hasLocalVoiceSettings
    }

    /// Remove all per-book voice overrides atomically from the model.
    mutating func clearLocalVoiceSettings() {
        localVoiceSettings = PlaybackChoices()
    }

    /// The metadata the library's and the reader's metadata editors change:
    /// the title and author, an audiobook's album, genre, and year, and an
    /// EPUB's publisher and publication date, and the details any book may
    /// have (`details`), together with the content
    /// hash, which changes when an edit is written into the book's EPUB
    /// file, and the record of which of them the user edited by hand
    /// (`handEdits`), which every save of them keeps.
    struct EditableMetadata: Equatable, Sendable {
        var title: String
        var author: String
        var md5Hash: String
        var audioAlbum: String?
        var audioGenre: String?
        var audioYear: String?
        var epubPublisher: String?
        var epubPublicationDate: String?
        var epubLanguage: String?
        var epubISBN: String?
        var handEdits: HandEdits?
        var details = BookDetails()
    }

    /// This book's editable metadata. Setting it changes exactly those
    /// fields, so the book's identity, files, and reading state stay as they
    /// were.
    var editableMetadata: EditableMetadata {
        get {
            EditableMetadata(
                title: title,
                author: author,
                md5Hash: md5Hash,
                audioAlbum: audioAlbum,
                audioGenre: audioGenre,
                audioYear: audioYear,
                epubPublisher: epubPublisher,
                epubPublicationDate: epubPublicationDate,
                epubLanguage: epubLanguage,
                epubISBN: epubISBN,
                handEdits: handEdits,
                details: details
            )
        }
        set {
            title = newValue.title
            author = newValue.author
            md5Hash = newValue.md5Hash
            audioAlbum = newValue.audioAlbum
            audioGenre = newValue.audioGenre
            audioYear = newValue.audioYear
            epubPublisher = newValue.epubPublisher
            epubPublicationDate = newValue.epubPublicationDate
            epubLanguage = newValue.epubLanguage
            epubISBN = newValue.epubISBN
            handEdits = newValue.handEdits
            // Details this TextMouth can't read count as none, and setting
            // any lets go of them: they stay while none are set.
            if details != newValue.details { details = newValue.details }
        }
    }

    /// Apply the metadata fields that can be edited by the library and reader
    /// metadata sheets (`EditableMetadata`). Keeping this mutation on Book
    /// makes the complete field set independently testable and prevents
    /// individual callers from silently dropping format-specific values.
    mutating func applyEditableMetadata(from updatedBook: Book) {
        editableMetadata = updatedBook.editableMetadata
    }

    /// Where a book's files are: the library folder holding its package, the
    /// package's name, and the path the book reads from inside it (its file,
    /// or its folder of audio tracks), and, for a feed item, the feed whose
    /// folder holds the package instead (FR11). Moving the book, renaming or
    /// moving a folder above it, moving it into its feed's folder, and moving
    /// the data directory change it.
    struct FileLocation: Equatable, Sendable {
        var folderPath: String
        var filePath: String
        var tmbDirectoryName: String
        /// The feed item a feed item's package belongs to, which puts the
        /// package in its feed's folder (`Book.tmbDirectory`); nil for every
        /// other book.
        var feedLink: FeedBookLink? = nil
        var home: LibraryHome = .shared

        /// Where the package this location names is in the data directory
        /// at `root`: in its feed's folder for a feed item (FR11), and
        /// otherwise in its library folder, exactly where
        /// `TextMouthPaths.tmbPath(folderPath:tmbName:)` names it for the
        /// data directory in use. The one rule `Book.tmbDirectory` and every
        /// other user of a package's place follow.
        func packageDirectory(inDataDirectory root: URL) -> URL {
            if let package = home.package { return package }
            if let feedLink {
                return FeedPaths.packageDirectory(named: tmbDirectoryName, of: feedLink.feedID, in: root)
            }
            let library = root.appendingPathComponent(TextMouthPaths.libraryFolderName, isDirectory: true)
            return TextMouthPaths.tmbPath(folderPath: folderPath, tmbName: tmbDirectoryName, in: library)
        }
    }

    /// This book's file location. Setting it changes exactly those fields,
    /// so a reader taking a moved row's location (`libraryFields`) finds the
    /// package wherever the library now places it, a feed's folder included.
    var fileLocation: FileLocation {
        get {
            FileLocation(folderPath: folderPath, filePath: filePath, tmbDirectoryName: tmbDirectoryName, feedLink: feedLink, home: home)
        }
        set {
            guard newValue.home == home else { return }
            folderPath = newValue.folderPath
            filePath = newValue.filePath
            tmbDirectoryName = newValue.tmbDirectoryName
            feedLink = newValue.feedLink
        }
    }

    /// What a reader takes from the library's row of its book whenever the
    /// library changes that row while the reader has the book open (TODO
    /// P10): where the book's files are, its editable metadata, what content
    /// analysis measured, the encoding its text file is read in, with who
    /// decided it (encodingchoice), the braille file characters its BRF
    /// or BRL file is read in (braillecodes), and the braille table its
    /// braille is translated to print by, with the version of this Mac's
    /// tables it was read under (FMT21), and how its tables (B26) and its
    /// margins (DR16) are read, so the reader's Book Settings shows a new
    /// choice and any reading of the file the reader makes uses it.
    ///
    /// Everything else is the reader's own: its position and bookmarks, its
    /// voice, speed, pitch, navigation units, skipped sections, end-of-book
    /// behavior, and playback times, each of which it writes through to the
    /// library as it changes them. The library's own bookkeeping (when the
    /// book was added and last opened, its place in manual order) is nothing
    /// a reader shows or uses.
    struct LibraryFields: Equatable, Sendable {
        var location: FileLocation
        var metadata: EditableMetadata
        var analysis: ContentAnalysisFields
        var textEncoding: TextEncodingRecord
        var brailleFileCode: String?
        var brailleTable: String?
        var brailleTableVersion: String?
        var brailleTableOrigin: BrailleTableOrigin?
        var htmlReading: HTMLReading?
        var tableReading: TableReading?
        var marginReading: MarginReading?
        var webSource: WebSource?
    }

    /// This book's library fields. Setting them changes exactly those
    /// fields, so a reader that takes them keeps all of its own state.
    var libraryFields: LibraryFields {
        get {
            LibraryFields(
                location: fileLocation,
                metadata: editableMetadata,
                analysis: contentAnalysisFields,
                textEncoding: textEncodingRecord,
                brailleFileCode: brailleFileCode,
                brailleTable: brailleTable,
                brailleTableVersion: brailleTableVersion,
                brailleTableOrigin: brailleTableOrigin,
                htmlReading: htmlReading,
                tableReading: tableReading,
                marginReading: marginReading,
                webSource: webSource
            )
        }
        set {
            fileLocation = newValue.location
            editableMetadata = newValue.metadata
            contentAnalysisFields = newValue.analysis
            textEncodingRecord = newValue.textEncoding
            brailleFileCode = newValue.brailleFileCode
            brailleTable = newValue.brailleTable
            brailleTableVersion = newValue.brailleTableVersion
            brailleTableOrigin = newValue.brailleTableOrigin
            htmlReading = newValue.htmlReading
            tableReading = newValue.tableReading
            marginReading = newValue.marginReading
            webSource = newValue.webSource
        }
    }

    /// This book's reading state (`ReadingState`, in Book+ReadingState.swift,
    /// risk 2 of the local-first research). Setting it changes exactly those
    /// fields, as `libraryFields` changes its own, so everything else stays.
    /// It lives here, beside the fields, because the skipped headings are
    /// set together: their IDs first, which the headings follow, then the
    /// headings exactly as the state holds them, so the two lists stay the
    /// pair the state's copy of the book kept.
    ///
    /// A value this TextMouth can't read, as a later one's may be, counts as
    /// none, and setting its field lets go of it. So a field that has such
    /// values (`unreadableFields`) is set only where the state differs: the
    /// value stays while the state has none either, as `editableMetadata`
    /// keeps the details.
    var readingState: ReadingState {
        get {
            ReadingState(
                readingPosition: readingPosition,
                lastOpened: lastOpened,
                lastPlaybackStarted: lastPlaybackStarted,
                lastPlaybackStopped: lastPlaybackStopped,
                bookmarks: bookmarks,
                skippedHeadingIDs: skippedHeadingIDs,
                skippedHeadings: skippedHeadings,
                waitingSkippedHeadings: waitingSkippedHeadings,
                localVoiceID: localVoiceID,
                localWPM: localWPM,
                localPitch: localPitch,
                localHeadingPause: localHeadingPause,
                localEndOfBookBehavior: localEndOfBookBehavior,
                localSkipForwardUnit: localSkipForwardUnit,
                localSkipBackwardUnit: localSkipBackwardUnit,
                formattedTextScope: formattedTextScope
            )
        }
        set {
            readingPosition = newValue.readingPosition
            lastOpened = newValue.lastOpened
            lastPlaybackStarted = newValue.lastPlaybackStarted
            lastPlaybackStopped = newValue.lastPlaybackStopped
            bookmarks = newValue.bookmarks
            if skippedHeadingIDs != newValue.skippedHeadingIDs || skippedHeadings != newValue.skippedHeadings {
                skippedHeadingIDs = newValue.skippedHeadingIDs
                skippedHeadings = newValue.skippedHeadings
            }
            if waitingSkippedHeadings != newValue.waitingSkippedHeadings { waitingSkippedHeadings = newValue.waitingSkippedHeadings }
            localVoiceID = newValue.localVoiceID
            if localWPM != newValue.localWPM { localWPM = newValue.localWPM }
            if localPitch != newValue.localPitch { localPitch = newValue.localPitch }
            if localHeadingPause != newValue.localHeadingPause { localHeadingPause = newValue.localHeadingPause }
            localEndOfBookBehavior = newValue.localEndOfBookBehavior
            localSkipForwardUnit = newValue.localSkipForwardUnit
            localSkipBackwardUnit = newValue.localSkipBackwardUnit
            if formattedTextScope != newValue.formattedTextScope { formattedTextScope = newValue.formattedTextScope }
        }
    }

    /// Overlay metadata kept by TextMouth onto values extracted from the EPUB.
    /// Optional fields distinguish an unedited legacy book from an intentional
    /// empty-string edit that clears publisher or publication date.
    func mergingEditableEPUBMetadata(_ extracted: EPUBMetadata) -> EPUBMetadata {
        var merged = extracted
        merged.title = title
        merged.author = author
        if let epubPublisher { merged.publisher = epubPublisher }
        if let epubPublicationDate { merged.publicationDate = epubPublicationDate }
        if let epubLanguage { merged.language = epubLanguage }
        if let epubISBN { merged.isbn = epubISBN }
        merged.details = details.over(extracted.details)
        // As at launch, the file cannot supply names beside a hand edit.
        // An old row that predates edit tracking can also disagree with
        // the file. Only use that file's list beside its own first name.
        if fieldsEditedByHand.contains(.author) || author != extracted.author || hasUnreadableDetails {
            merged.details.authors = details.authors
        }
        // Even a single changed author can have a sort name in the file.
        // The writer distinguishes a missing list from an explicit clear.
        merged.fieldsToWrite = Set(fieldsEditedByHand.compactMap { EPUBMetadata.Field(rawValue: $0.rawValue) })
        // A save writes the series only once the row says something of it: a
        // book whose series nothing has read keeps its file's (FU100).
        if let series = details[.series] ?? (details[.seriesNumber] == nil ? nil : merged.details.series.nonBlank) {
            merged.seriesToWrite = EPUBSeries(name: series, number: details[.seriesNumber] ?? merged.details.seriesNumber.nonBlank)
        }
        return merged
    }

    /// This EPUB's package metadata as the book's row keeps it, when the row
    /// keeps every field of it, as it does for each book imported since rows
    /// kept them: what the import read from the file, with the book's own
    /// edits. That is exactly what reading the file and laying those edits
    /// over it gives (`mergingEditableEPUBMetadata(_:)`), since the import
    /// copies the file as it read it, and writing an edit into the file
    /// (TODO A09) changes only the fields the row keeps the edit in.
    ///
    /// Nil for any other format, and for a row without one of the fields, as
    /// a book imported before rows kept them has: an unedited publisher or
    /// publication date, among others, is then known only to the file.
    var keptEPUBMetadata: EPUBMetadata? {
        guard format == .epub,
              epubPublisher != nil, epubPublicationDate != nil, epubISBN != nil,
              epubLanguage != nil, epubIdentifier != nil, epubVersion != nil else { return nil }
        // Every field is there, so none of the defaults for a missing one,
        // which Book Settings shows for a book only in the cloud, applies.
        return storedEPUBMetadata
    }

    /// Overlay metadata kept by TextMouth onto values read from an audio
    /// file's tags: the title and author always, since they are the names
    /// the library gives the book, and the album, genre, and year once they
    /// have been edited. Nil means never edited, so the tag's value stands;
    /// an empty string is an edit that clears it.
    func mergingEditableAudioMetadata(_ extracted: AudioMetadata) -> AudioMetadata {
        var merged = extracted
        merged.title = title
        merged.artist = author
        if let audioAlbum { merged.album = audioAlbum }
        if let audioGenre { merged.genre = audioGenre }
        if let audioYear { merged.year = audioYear }
        merged.publication = publication
        merged.details = details.over(extracted.details)
        return merged
    }

    /// Estimated time remaining in seconds, or nil if unknown.
    /// For audio books: uses actual duration adjusted by the speed the book
    /// will play at, its own or else `defaultAudioSpeed` (FU33), the speed
    /// playback uses (`effectiveAudioSpeed(fallback:)`).
    /// For text books: uses WPM-based estimate with per-book override.
    /// Both leave out the sections the listener skips from the place on
    /// (FU143).
    /// - Parameters:
    ///   - wpm: The speech rate a text book without a rate of its own is
    ///     estimated at.
    ///   - defaultAudioSpeed: The speed an audiobook without a speed of its
    ///     own plays at (`SettingsViewModel.defaultAudioSpeed`); a text book
    ///     ignores it.
    func estimatedTimeRemaining(wpm: Double, defaultAudioSpeed: Double) -> TimeInterval? {
        if format.isAudio {
            guard let duration = audioDuration, duration.isFinite, duration > 0 else { return nil }
            // For audio, localWPM stores the multiplier. The speed is
            // normalized exactly as the reader and player do (clamped and
            // snapped) before division, including legacy zero-speed values.
            let speed = effectiveAudioSpeed(fallback: defaultAudioSpeed)
            let adjustedDuration = duration / speed
            guard let totalChars = totalCharacterCount, totalChars > 0 else { return adjustedDuration }
            return timeRemaining(of: adjustedDuration, totalCharacterCount: totalChars)
        }

        let effectiveSpeed = effectiveWPM(fallback: wpm)
        guard let totalWords = totalWordCount, let totalChars = totalCharacterCount,
              totalChars > 0, effectiveSpeed > 0 else { return nil }
        return timeRemaining(of: Double(totalWords) / effectiveSpeed * 60.0, totalCharacterCount: totalChars)
    }

    /// What is left of `totalDuration`, the time of the whole book, from the
    /// saved place on, or from the start of a book never opened.
    private func timeRemaining(of totalDuration: TimeInterval, totalCharacterCount: Int) -> TimeInterval {
        let position = readingPosition
        return ReadingTimeEstimator.remaining(
            totalDuration: totalDuration,
            globalOffset: position.map { $0.globalCharacterOffset ?? $0.characterOffset } ?? 0,
            skippedAhead: skippedLength(from: position?.textPlace()),
            totalCharacterCount: totalCharacterCount
        )
    }

    /// Percent of the book already read (0–100), or nil when the book has no
    /// saved position or has not been measured yet. Library rows hold only
    /// this model, never parsed content, so they report overall progress
    /// instead of a heading. The cursor and total match
    /// `estimatedTimeRemaining(wpm:defaultAudioSpeed:)`, so a row's percent and time left agree,
    /// but for the sections skipped ahead, which only the time leaves out: the percent is a place in the whole book.
    var percentComplete: Double? {
        guard let position = readingPosition,
              let totalChars = totalCharacterCount, totalChars > 0 else { return nil }
        let globalOffset = position.globalCharacterOffset ?? position.characterOffset
        let clampedOffset = min(max(globalOffset, 0), totalChars)
        return Double(clampedOffset) / Double(totalChars) * 100
    }

    /// Whether the book rests at its end, finished (TODO P07): its saved
    /// place is at or past the end of its text, where a book that played or
    /// was read to its end is saved (`ReaderViewModel.restAtEnd()`), its
    /// last chapter at its full length. The user decided on October 10,
    /// 2026 that such a book is saved exactly at its end and stays finished
    /// after TextMouth quits, which needs no field of its own: the place
    /// says it, so older files and older TextMouth builds read it as an
    /// ordinary place. A place short of the end, however near, is not the
    /// end: speech or a player saved there stopped before the book did.
    ///
    /// The cursor and the total are the ones `percentComplete` reads, so a
    /// book resting at its end reads 100 percent there too. False for a
    /// book with no saved place, or not measured yet.
    var restsAtEnd: Bool {
        guard let position = readingPosition, let totalChars = totalCharacterCount else { return false }
        // The one rule for the end of a book (`TextPlace.restsAtEnd`), which
        // the place relocator follows too.
        return TextPlace.restsAtEnd(globalOffset: position.globalCharacterOffset ?? position.characterOffset, bookLength: totalChars)
    }

    /// Save this book's data to its bookInfo.json
    func saveBookInfo() {
        try? saveBookInfoThrowing()
    }

    /// Throwing variant used by filesystem transactions that must roll back if
    /// metadata cannot be committed alongside a package move. Writes over the
    /// record now in the package as `bookInfo(replacing:contentIndex:revisionFloor:)`
    /// describes, reading bookInfo.json alone: the package keeps its content
    /// index file unless `contentIndex` replaces it (PERF15).
    func saveBookInfoThrowing(contentIndex: BookContentIndex? = nil) throws {
        try saveBookInfoThrowing(contentIndex: contentIndex, inPackageAt: tmbDirectory)
    }

    /// Writes this book's record over the record in the package at `tmbDir`,
    /// exactly as `saveBookInfoThrowing(contentIndex:)` writes over the one
    /// in the book's own package: for a copy of that package, as a
    /// data-directory move writes each staged copy's record
    /// (`DataDirectoryMigrator`). The record it replaces is read without its
    /// content index, and a damaged one is set aside
    /// (`StoredBookRecord.toReplace(in:)`); one that is there but can't be
    /// read now fails the save. The package keeps its content index file as
    /// it is unless `contentIndex` replaces it. `movedToLibrary` is the time
    /// Move to Library… made the book the library's own, which the record
    /// notes (`BookMetadata.movedToLibrary`, risk 4); nil keeps the note
    /// the record holds, if any.
    /// - Returns: The exact record bytes written, even if another writer saves immediately afterwards.
    @discardableResult
    func saveBookInfoThrowing(
        contentIndex: BookContentIndex? = nil,
        inPackageAt tmbDir: URL,
        notingMoveToLibraryAt movedToLibrary: Date? = nil
    ) throws -> Data {
        guard belongsToSharedLibrary || tmbDir == home.package else { throw CocoaError(.fileWriteNoPermission) }
        guard belongsToSharedLibrary else { return try savePrivateRecord(contentIndex: contentIndex)?.bytes ?? Data() }
        let stored = try StoredBookRecord.toReplace(in: tmbDir)
        return try bookInfo(replacing: stored, contentIndex: contentIndex, notingMoveToLibraryAt: movedToLibrary)
            .saveRecord(to: tmbDir)
    }

    /// Writes the record of a book in a private home over the one there (FR131). Only that home's own queue may call it
    /// once a reader has the book, so this row always has the latest places. A protected book keeps its words inside the
    /// wrapper and its notes sealed (FR41). The last two parameters are those of
    /// `bookInfo(replacing:contentIndex:revisionFloor:decidingTextEncoding:decidingBrailleFileCode:)`.
    /// - Returns: The exact record bytes written, and the metadata they hold. Nil when nothing was: this row is from before a
    ///   password was set or removed, and the record already describes the file made since.
    func savePrivateRecord(
        contentIndex: BookContentIndex?, decidingTextEncoding: Bool = false, decidingBrailleFileCode: Bool = false
    ) throws -> (bytes: Data, metadata: BookMetadata)? {
        guard !belongsToSharedLibrary else { throw CocoaError(.fileWriteNoPermission) }
        let stored = try StoredBookRecord.toReplace(in: tmbDirectory)
        if let record = stored?.info.metadata, PasswordChangeJournal.supersedes(self, in: record) { return nil }
        let protected = isPasswordProtected || isProtectedForDisplay
        if protected && bookmarks.contains(where: \.needsSealing) { throw CocoaError(.fileWriteNoPermission) }
        let row = protected ? withoutPrivateDetails() : self
        var record = row.bookInfo(
            replacing: protected ? nil : stored, contentIndex: protected ? nil : contentIndex,
            revisionFloor: stored?.info.state.revision ?? 0, decidingTextEncoding: decidingTextEncoding,
            decidingBrailleFileCode: decidingBrailleFileCode, takingStandingReadingState: false
        )
        if !protected { record.noteKeys = stored?.info.noteKeys }
        return (try record.saveRecord(to: tmbDirectory), record.metadata)
    }

    /// The record now in this book's package, with its content index, or
    /// nil when there is none or it cannot be read.
    func storedBookInfo() -> BookInfo? {
        try? BookInfo.load(from: tmbDirectory)
    }

    /// The encoding to read a text book's file in, and who decided it
    /// (FMT16, encodingchoice): the one that stands between the row's
    /// (`textEncodingRecord`) and the one the package's record keeps
    /// (`BookMetadata.textEncodingRecord`), as every save of the record
    /// keeps it (`TextEncodingRecord.standing(row:recorded:)`). The record's
    /// decision comes first, so a rebuild reads the text in the encoding
    /// its record will label it with, though the row lags behind a re-read
    /// (review of October 25, item 3); then the row's; then the record's,
    /// for a row that lost both. A value in library.json that cannot be read
    /// decodes as none, and so does a row an older build wrote, while
    /// bookInfo.json keeps the encoding through every save of the book;
    /// reading it here keeps a rebuild from reading the book as Windows-1252
    /// for want of a row. The record counts for nothing when it names
    /// another book, cannot be read, or is in the cloud (which is not
    /// downloaded for this), and is not read for a format that does not
    /// read text files, nor for a book without a package. Every reading of
    /// the book's file goes by its policy (`TextEncodingRecord.policy`).
    func recordedTextEncodingRecord() -> TextEncodingRecord {
        guard format.usesTextFileDecoder else { return textEncodingRecord }
        let recorded = ownStoredMetadata()?.textEncodingRecord ?? .unrecorded
        return .standing(row: textEncodingRecord, recorded: recorded)
    }

    /// The braille file characters to read a braille book's file in
    /// (braillecodes), by the code's id: the one that stands between the
    /// row's (`brailleFileCode`) and the one the package's record keeps
    /// (`BookMetadata.brailleFileCode`), as every save of the record keeps
    /// it (`BrailleFileCodeRecord.standing(row:recorded:)`). The record's
    /// code comes first, so a rebuild reads the file in the characters its
    /// record will label the new text with, though the row lags behind a
    /// re-read in other braille file characters; then the row's, nil
    /// included, which a later reading takes for North American Braille
    /// ASCII. A value in library.json that cannot be read decodes as none,
    /// and so does a row an older build wrote, while bookInfo.json keeps the
    /// code through every save of the book. The record counts for nothing
    /// when it names another book, cannot be read, or is in the cloud (which
    /// is not downloaded for this), and is not read for a book of another
    /// format, which returns its row's code, nor for a book without a
    /// package.
    func recordedBrailleFileCode() -> String? {
        guard format == .braille else { return brailleFileCode }
        return BrailleFileCodeRecord.standing(row: brailleFileCode, recorded: ownStoredMetadata()?.brailleFileCode)
    }

    /// How a reading of this book's file reads its tables (B26, FR58): as its
    /// row says, or, when the row records nothing, as a spreadsheet's package
    /// records and as any other book's content.md says of itself
    /// (`ContentMarkdown.TableLines`), so a row an older index or build left
    /// without its reading doesn't lose its columns' names. Rich text and
    /// OpenDocument have commas at least (FR125).
    ///
    /// `changesRows` is whether that reads a spreadsheet's rows another way
    /// than its text now has them, which the record describes until the new
    /// text is committed: the places then go by their cells (`TableCellMap`).
    func tableReadingForReading() -> (reading: TableReading?, changesRows: Bool) {
        guard format.isSpreadsheet else {
            let reading = tableReading ?? MarkdownCacheService.presentTableReading(of: self)
            return (reading ?? (format.alwaysReadsTableCommas ? .commas : nil), false)
        }
        let recorded = ownStoredMetadata()?.tableReading
        let reading = tableReading ?? recorded
        return (reading, (reading == .columnNames) != (recorded == .columnNames))
    }

    /// How the text this book has now reads its tables (B92): as its
    /// package's record says, which takes a new reading only together with the
    /// text read in it, while a re-read has already given the new one to the
    /// book it reads. A book without a record of its own goes by its row.
    func tableReadingOfPresentText() -> TableReading? {
        guard let recorded = ownStoredMetadata() else { return tableReading }
        return recorded.tableReading
    }

    /// Whether this book is read with each column's name before its cells: a
    /// spreadsheet as its row and record say (FR58), and any other book as its
    /// text here says of itself, or else as its row does (FR25). It looks at
    /// the package, so ask off the main thread.
    var saysColumnNames: Bool {
        guard format.mayNameColumns else { return false }
        if format.isSpreadsheet { return tableReadingForReading().reading == .columnNames }
        return (MarkdownCacheService.presentTableReading(of: self) ?? tableReading) == .columnNames
    }

    /// What a reading of this book's file reads of its margins (DR15, DR16):
    /// as its row says, or, when the row records nothing, as its package's
    /// record does, so a row an older index or build left without it doesn't
    /// change the text a rebuild makes. Neither for a book that records none,
    /// and never what the format has none of.
    func marginReadingForReading() -> MarginReading {
        guard format.margins != .neither else { return .neither }
        return (marginReading ?? ownStoredMetadata()?.marginReading ?? .neither).intersection(format.margins)
    }

    /// The metadata of the record now in this book's package when that
    /// record is this book's own (`ownStoredRecord()`): what
    /// `recordedTextEncodingRecord()`, `recordedBrailleFileCode()`,
    /// `tableReadingForReading()`, `tableReadingOfPresentText()`, and
    /// `marginReadingForReading()` weigh against the row. Another book's
    /// record must never give this row its encoding, braille file code, or
    /// reading, which every later reading of this book would then use.
    private func ownStoredMetadata() -> BookMetadata? {
        ownStoredRecord()?.metadata
    }

    /// The record now in this book's package, without its content index,
    /// when that record is this book's own (its `bookID` is this row's
    /// `id`), read without downloading anything. Nil for a book without a
    /// package, and when the package holds no record, one that cannot be
    /// read, one only in the cloud, or another book's, as an old shared
    /// package's may. The load that opens a book weighs the reading state it
    /// holds against the reader's copy of the book
    /// (`ReaderViewModel.readContent(of:audioTagsFrom:readingTexts:weighingRecordedState:)`,
    /// risk 2). Blocks on the file, so call it off the main thread.
    func ownStoredRecord() -> BookInfo? {
        guard !tmbDirectoryName.isEmpty else { return nil }
        let stored = try? DatalessFiles.withoutDownloading { try StoredBookRecord.read(from: tmbDirectory) }
        // The record counts only when it is this book's.
        guard let info = stored?.info, info.metadata.bookID == id else { return nil }
        return info
    }

    /// The record this book writes over `stored`, the record now in its
    /// package (nil when there is none or it cannot be read).
    ///
    /// The content index and the analysis fields measured with it
    /// (`ContentAnalysisFields`) travel together. A write that carries
    /// `contentIndex` records it with this book's analysis fields, which
    /// describe it. A write without one, such as a position, bookmark, or
    /// metadata save, keeps the stored index together with the stored
    /// fields: a library row can lag behind an analysis committed moments
    /// earlier, and its older counts and versions must neither erase that
    /// analysis nor be recorded beside an index they do not describe. Only
    /// when no index is stored does such a write record its own fields.
    ///
    /// The result carries an index only when the write must put one in the
    /// package's contentIndex.json (`BookInfo.saveRecord(to:)`): `contentIndex`,
    /// or an index an older version kept inside the stored bookInfo.json,
    /// which this write moves into its own file. An index already in its own
    /// file is kept by writing nothing to it.
    ///
    /// The record's note of the book's transcript (`BookState.transcript`,
    /// FR05) belongs to the package alone: a library row never carries one.
    /// It follows the index it describes: a write carrying an index notes
    /// that index's transcript text, or none, and any other write keeps the
    /// note the stored record holds, as it keeps the stored index.
    ///
    /// The feed item a downloaded episode or article came from
    /// (`BookMetadata.feedLink`, FR03) is the row's when the row names one
    /// (FR11), and otherwise the one the stored record holds, so a row that
    /// never carried a link, or whose link was cleared, never erases it.
    ///
    /// The note that Move to Library… made a feed's download the library's
    /// own (`BookMetadata.movedToLibrary`, risk 4) is record-only, as the
    /// transcript note is: the write that makes the move passes its time
    /// (`movedToLibrary`), and every other write keeps the stored record's,
    /// so no save of the book's state ever erases it.
    ///
    /// A braille book's table (`BookMetadata.brailleTable`, FMT21) is kept
    /// the same way: the stored record's survives a row that lost it; and so
    /// is the Mac's liblouis version it was read with (review R2).
    ///
    /// A braille book's file code (`BookMetadata.brailleFileCode`,
    /// braillecodes) is the stored record's when it names one, and otherwise
    /// the row's (`BrailleFileCodeRecord.standing(row:recorded:)`): a re-read
    /// in other braille file characters writes its code into the record
    /// with the new text before the library row takes it, so only a write
    /// `decidingBrailleFileCode` (the next re-read's) replaces it, and a row
    /// that lags behind, with or without an index, never writes the old code
    /// back beside the new text.
    ///
    /// The encoding a text book's file is read in (`BookMetadata.textEncoding`,
    /// FMT16) and who decided it (`BookMetadata.textEncodingSource`,
    /// encodingchoice) are taken as one. A decision the stored record holds
    /// is a re-read's, which writes it with the new text before the library
    /// row takes it, so only a write `decidingTextEncoding` (the next
    /// re-read's) replaces it: a row that lags behind the re-read, as a
    /// reading checkpoint's can, with or without an index, never writes the
    /// old encoding back beside the new text (review of October 24,
    /// finding 5). Over a record that names no decision, a row that holds
    /// either writes its own, its nil encoding included; only a row that
    /// holds neither takes the stored record's. The rule is one
    /// (`TextEncodingRecord.standing(row:recorded:)`), which a recovered
    /// analysis and every reading of the book's file follow too.
    ///
    /// The listener's reading state (`ReadingState`: the place, the playback
    /// times, the bookmarks, the skipped headings, and the book's own
    /// settings) is the one that stands between the row's and the stored
    /// record's (`readingState(standingAgainst:)`, risk 2 of the local-first
    /// research): the row's, unless the stored record, this book's own, holds
    /// a place saved later, as another Mac sharing the library writes one
    /// while this Mac's row lags behind. So a row that lags never writes its
    /// older place, bookmarks, or settings over the record's. On one Mac the
    /// record is written from the row, and the row's state is written as it
    /// always was.
    ///
    /// The revision is one more than the stored record's, or one more than
    /// `revisionFloor` when that is higher. The metadata queue passes the
    /// highest revision it has written for this book, so its revisions keep
    /// rising even when the stored record has lost its own.
    /// - Parameters:
    ///   - decidingTextEncoding: Whether the write records a new decision
    ///     about the encoding, this book's own: a re-read in another
    ///     encoding (`LibraryPersistenceService.saveContentAnalysis`'s
    ///     `textEncoding`).
    ///   - decidingBrailleFileCode: Whether the write records a new braille
    ///     file code, this book's own: a re-read in other braille file
    ///     characters (`LibraryPersistenceService.saveContentAnalysis`'s
    ///     `brailleFileCode`).
    ///   - movedToLibrary: When Move to Library… made the book the library's
    ///     own, for the write that makes the move; nil keeps the stored
    ///     record's note.
    func bookInfo(
        replacing stored: StoredBookRecord?,
        contentIndex: BookContentIndex?,
        revisionFloor: Int = 0,
        decidingTextEncoding: Bool = false,
        decidingBrailleFileCode: Bool = false,
        notingMoveToLibraryAt movedToLibrary: Date? = nil,
        takingStandingReadingState: Bool = true
    ) -> BookInfo {
        var recorded = self
        // The reading state that stands between the row and the stored
        // record: the record's only when it holds the later place (risk 2).
        // A sync merge's write keeps the row's, which the merge chose
        // (`LibraryPersistenceService.saveBookInfo(for:asMerged:)`).
        if let stored, takingStandingReadingState {
            recorded.takeStandingReadingState(of: stored.info)
        }
        var index = contentIndex
        if index == nil, let stored, stored.keepsContentIndex {
            index = stored.info.contentIndex
            recorded.contentAnalysisFields = stored.info.state.contentAnalysisFields
        }
        var info = recorded.makeBookInfo()
        // The keys of the stored record that this TextMouth does not know,
        // at its top level, in its metadata, and in its state (V04): the
        // new record is made from the row, which knows nothing of them.
        if let stored {
            info.keepUnknownKeys(of: stored.info)
        }
        info.contentIndex = index
        if let contentIndex {
            info.state.transcript = contentIndex.transcript?.transcript
        } else {
            info.state.transcript = stored?.info.state.transcript
        }
        info.state.revision = BookState.revision(after: max(stored?.info.state.revision ?? 0, revisionFloor))
        // The feed item: the row's, or else the stored record's (FR03, FR11).
        info.metadata.feedLink = feedLink ?? stored?.info.metadata.feedLink
        // How an HTML book is read, and the web address a book came from
        // (FR67): the row's, or else the stored record's, so a row that
        // lost either never erases it.
        info.metadata.htmlReading = htmlReading ?? stored?.info.metadata.htmlReading
        info.metadata.webSource = webSource ?? stored?.info.metadata.webSource
        // How the book's tables are read (B26): the row's, or else the
        // stored record's, so a row that lost it never erases it.
        info.metadata.tableReading = tableReading ?? stored?.info.metadata.tableReading
        // What is read of its margins (DR15, DR16), the same way.
        info.metadata.marginReading = marginReading ?? stored?.info.metadata.marginReading
        // The series and the narrator (FR110, FR114): the row's, and the
        // stored record's for each the row has none of.
        info.metadata.details = details.filled(from: stored?.info.metadata.details).stored
        // Move to Library's note: this write's, or else the stored record's
        // (risk 4).
        info.metadata.movedToLibrary = movedToLibrary ?? stored?.info.metadata.movedToLibrary
        // The braille table: the row's, or else the stored record's (FMT21).
        // Its version is the row's, or else the stored record's only when
        // that describes the same table: a book read again from one of this
        // Mac's tables to a bundled one has no version, and keeps none of
        // the Mac table's.
        let storedTable = stored?.info.metadata.brailleTable
        info.metadata.brailleTable = brailleTable ?? storedTable
        info.metadata.brailleTableVersion = brailleTableVersion
            ?? (info.metadata.brailleTable == storedTable ? stored?.info.metadata.brailleTableVersion : nil)
        // Who chose that table (brfguess) goes with it, as the version does:
        // the row's own when the row holds a table, so a choice in Book
        // Settings (which sets the table and clears the guess) replaces a
        // guess the record holds; the stored record's only when the row
        // holds no table at all and the record's is the one used.
        info.metadata.brailleTableOrigin = brailleTable != nil
            ? brailleTableOrigin
            : stored?.info.metadata.brailleTableOrigin
        // The braille file code (braillecodes): this write's own when it
        // decides anew, and otherwise the one that stands between the row
        // and the stored record, the record's whenever it names one.
        info.metadata.brailleFileCode = decidingBrailleFileCode && brailleFileCode != nil
            ? brailleFileCode
            : BrailleFileCodeRecord.standing(row: brailleFileCode, recorded: stored?.info.metadata.brailleFileCode)
        // The text encoding and who decided it, as one (FMT16, encodingchoice):
        // this write's own when it decides anew, and otherwise the one that
        // stands between the row and the stored record.
        let storedEncoding = stored?.info.metadata.textEncodingRecord ?? .unrecorded
        info.metadata.textEncodingRecord = decidingTextEncoding && !textEncodingRecord.isEmpty
            ? textEncodingRecord
            : TextEncodingRecord.standing(row: textEncodingRecord, recorded: storedEncoding)
        return info
    }

    /// This book's metadata, state, and bookmarks as bookInfo.json records
    /// them, its feed link included, without a content index or revision:
    /// those depend on the record being replaced
    /// (`bookInfo(replacing:contentIndex:revisionFloor:)`).
    func makeBookInfo() -> BookInfo {
        var info = BookInfo(
            metadata: BookMetadata(
                title: title,
                author: author,
                format: format,
                md5Hash: md5Hash,
                dateAdded: dateAdded,
                lastOpened: lastOpened,
                originalFileName: bookFileURL.lastPathComponent,
                folderPath: folderPath,
                bookID: id,
                sourceFilePath: sourceFilePath,
                publisher: epubPublisher,
                publicationDate: epubPublicationDate,
                isbn: epubISBN,
                language: epubLanguage,
                epubIdentifier: epubIdentifier,
                epubVersion: epubVersion,
                audioAlbum: audioAlbum,
                audioGenre: audioGenre,
                audioYear: audioYear,
                metadataReaderVersion: metadataReaderVersion,
                handEdits: handEdits
            ),
            state: BookState(
                readingPosition: readingPosition,
                totalWordCount: totalWordCount,
                totalCharacterCount: totalCharacterCount,
                isNew: isUnopened,
                tmbDirectoryName: tmbDirectoryName,
                lastPlaybackStarted: lastPlaybackStarted,
                lastPlaybackStopped: lastPlaybackStopped,
                localVoiceID: localVoiceID,
                localWPM: localWPM,
                localPitch: localPitch,
                localHeadingPause: localHeadingPause,
                skippedHeadingIDs: skippedHeadingIDs,
                skippedHeadings: skipsForStorage,
                waitingSkippedHeadings: waitingSkippedHeadings,
                localEndOfBookBehavior: localEndOfBookBehavior,
                localSkipForwardUnit: localSkipForwardUnit,
                localSkipBackwardUnit: localSkipBackwardUnit,
                formattedTextScope: formattedTextScope,
                manualSortOrder: manualSortOrder,
                audioDuration: audioDuration,
                cacheFormatVersion: cacheFormatVersion,
                contentIndexVersion: contentIndexVersion,
                textCacheFingerprint: textCacheFingerprint,
                editedText: editedText,
                pageReaderVersion: pageReaderVersion
            ),
            bookmarks: bookmarks
        )
        info.metadata.feedLink = feedLink
        info.metadata.brailleTable = brailleTable
        info.metadata.brailleTableVersion = brailleTableVersion
        info.metadata.brailleTableOrigin = brailleTableOrigin
        info.metadata.brailleFileCode = brailleFileCode
        info.metadata.textEncodingRecord = textEncodingRecord
        info.metadata.htmlReading = htmlReading
        info.metadata.tableReading = tableReading
        info.metadata.marginReading = marginReading
        info.metadata.details = details.stored
        info.metadata.audioImportHash = audioImportHash
        info.metadata.webSource = webSource
        return info
    }

    /// The book a package record describes, the inverse of `makeBookInfo()`.
    /// Every field bookInfo.json keeps comes from `record`, the feed link
    /// included. The file path, folder, and package name come from where
    /// the caller found the package, because a record cannot vouch for
    /// where its package is now; a caller that found the package in the
    /// Library folder clears the link, since a package there is a book of
    /// the library's own (`placedInLibraryFolder()`, FR11).
    ///
    /// The row made here holds no unknown keys of its own (V04), on
    /// purpose: a record keeps the keys it does not know under its own
    /// sections (`BookInfo.unknownKeys`, and its metadata's and state's),
    /// whose names are not a row's (a record's "publisher" is a row's
    /// "epubPublisher"), so nothing says which of them a later TextMouth
    /// would write in a row. The record keeps them; a row rebuilt from it,
    /// as Rebuild Library Index rebuilds every row, starts without. The
    /// places and the other records nested in it (the reading position, the
    /// bookmarks, the fingerprints) keep theirs, since they are the same
    /// objects in a row and in a record.
    init(record: BookInfo, filePath: String, folderPath: String, tmbDirectoryName: String, home: LibraryHome) {
        let metadata = record.metadata
        let state = record.state
        self.init(
            id: metadata.bookID,
            title: metadata.title,
            author: metadata.author,
            format: metadata.format,
            filePath: filePath,
            md5Hash: metadata.md5Hash,
            audioImportHash: metadata.audioImportHash,
            folderPath: folderPath,
            dateAdded: metadata.dateAdded,
            lastOpened: metadata.lastOpened,
            readingPosition: state.readingPosition,
            bookmarks: record.bookmarks,
            totalWordCount: state.totalWordCount,
            totalCharacterCount: state.totalCharacterCount,
            tmbDirectoryName: tmbDirectoryName,
            sourceFilePath: metadata.sourceFilePath,
            lastPlaybackStarted: state.lastPlaybackStarted,
            lastPlaybackStopped: state.lastPlaybackStopped,
            localVoiceID: state.localVoiceID,
            localWPM: state.localWPM,
            localPitch: state.localPitch,
            localHeadingPause: state.localHeadingPause,
            skippedHeadingIDs: state.skippedHeadingIDs,
            skippedHeadings: state.skippedHeadings,
            waitingSkippedHeadings: state.waitingSkippedHeadings,
            localEndOfBookBehavior: state.localEndOfBookBehavior,
            localSkipForwardUnit: state.localSkipForwardUnit,
            localSkipBackwardUnit: state.localSkipBackwardUnit,
            formattedTextScope: state.formattedTextScope,
            manualSortOrder: state.manualSortOrder,
            audioDuration: state.audioDuration,
            audioAlbum: metadata.audioAlbum,
            audioGenre: metadata.audioGenre,
            audioYear: metadata.audioYear,
            epubPublisher: metadata.publisher,
            epubPublicationDate: metadata.publicationDate,
            epubISBN: metadata.isbn,
            epubLanguage: metadata.language,
            epubIdentifier: metadata.epubIdentifier,
            epubVersion: metadata.epubVersion,
            cacheFormatVersion: state.cacheFormatVersion,
            contentIndexVersion: state.contentIndexVersion,
            textCacheFingerprint: state.textCacheFingerprint,
            editedText: state.editedText,
            pageReaderVersion: state.pageReaderVersion,
            metadataReaderVersion: metadata.metadataReaderVersion,
            handEdits: metadata.handEdits,
            details: metadata.details ?? BookDetails(),
            feedLink: metadata.feedLink,
            brailleTable: metadata.brailleTable,
            brailleTableVersion: metadata.brailleTableVersion,
            brailleFileCode: metadata.brailleFileCode,
            textEncoding: metadata.textEncoding,
            textEncodingSource: metadata.textEncodingSource,
            brailleTableOrigin: metadata.brailleTableOrigin,
            htmlReading: metadata.htmlReading,
            tableReading: metadata.tableReading,
            marginReading: metadata.marginReading,
            webSource: metadata.webSource,
            home: home
        )
    }

    /// This book as a row of the library's own, for a package found in the
    /// Library folder (FR11): the same book without a feed link, whatever
    /// its record says, since only a package in its feed's folder is a feed
    /// item's. Its record keeps the link (`bookInfo(replacing:...)`), which
    /// says the book came from a feed.
    func placedInLibraryFolder() -> Book {
        var book = self
        book.feedLink = nil
        return book
    }
}

// MARK: - Hand Edits

extension Book {
    /// A field of a book's metadata the user can edit by hand in Edit
    /// Details: in the simple editor (the title and author), the EPUB metadata
    /// editor (the title, author, publisher, and publication date), or the
    /// audio metadata editor (the title, the author as the artist, and the
    /// album, genre, and year), and in all three the details every book may
    /// have (`details`). Named by its raw value in a row's and a record's
    /// `HandEdits`, or for a detail in its `BookDetails`.
    enum MetadataField: String, Codable, CaseIterable, Sendable {
        case title
        case author
        case publisher
        case publicationDate
        case audioAlbum
        case audioGenre
        case audioYear
        case series
        case seriesNumber
        case narrator
        case language
        case isbn
        case translators
        case bookDescription
        case subjects
        case editors
        case contributors

        /// The fields a book of any kind may have (FR110, FR114), kept
        /// together with their hand edits in `Book.details`.
        static let details: [MetadataField] = [.series, .seriesNumber, .narrator, .translators, .bookDescription, .subjects, .editors, .contributors]

        /// The fields the launch metadata refresh may replace with what a
        /// book's file names (`LibraryViewModel.refreshedValues(of:from:)`):
        /// the ones every import reads. An audiobook's album, genre, and
        /// year are read once, at its import.
        static let refreshable: [MetadataField] = [.title, .author, .publisher, .publicationDate, .language, .isbn] + details

        /// `fields` in the order of `allCases`, the order the editors show
        /// them in, each once: the one list a set of fields is written as.
        static func ordered(_ fields: Set<MetadataField>) -> [MetadataField] {
            allCases.filter(fields.contains)
        }

        /// This field's value in `metadata`, or nil where the book keeps
        /// none: an EPUB keeps no album, and a row imported before rows
        /// kept an EPUB's publisher and publication date has neither until
        /// an editor saves them.
        func value(in metadata: EditableMetadata) -> String? {
            switch self {
            case .title: return metadata.title
            case .author: return metadata.author
            case .publisher: return metadata.epubPublisher
            case .publicationDate: return metadata.epubPublicationDate
            case .language: return metadata.epubLanguage
            case .isbn: return metadata.epubISBN
            case .audioAlbum: return metadata.audioAlbum
            case .audioGenre: return metadata.audioGenre
            case .audioYear: return metadata.audioYear
            case .series, .seriesNumber, .narrator, .translators, .bookDescription, .subjects, .editors, .contributors:
                return metadata.details[self]
            }
        }

        /// Sets this field of `book` to `value`.
        func set(_ value: String, in book: inout Book) {
            switch self {
            case .title: book.title = value
            case .author: book.author = value
            case .publisher: book.epubPublisher = value
            case .publicationDate: book.epubPublicationDate = value
            case .language: book.epubLanguage = value
            case .isbn: book.epubISBN = value
            case .audioAlbum: book.audioAlbum = value
            case .audioGenre: book.audioGenre = value
            case .audioYear: book.audioYear = value
            case .series, .seriesNumber, .narrator, .translators, .bookDescription, .subjects, .editors, .contributors:
                book.details[self] = value
            }
        }

        /// The values of the fields `metadata` keeps, by field; a field it
        /// keeps none of is absent.
        static func values(in metadata: EditableMetadata) -> MetadataValues {
            var values: MetadataValues = [:]
            for field in allCases {
                values[field] = field.value(in: metadata)
            }
            return values
        }

        /// The values of the fields the EPUB editor changes, as `metadata`
        /// has them: what the editor opened with, or what it saved.
        static func values(in metadata: EPUBMetadata) -> MetadataValues {
            var values = values(in: metadata.details, publication: metadata.publication)
            values[.title] = metadata.title
            values[.author] = metadata.author
            return values
        }

        /// The values of the fields the audio editor changes, as `metadata`
        /// has them, its artist as the author: what the editor opened with,
        /// or what it saved.
        static func values(in metadata: AudioMetadata) -> MetadataValues {
            var values = values(in: metadata.details, publication: metadata.publication)
            values[.title] = metadata.title
            values[.author] = metadata.artist
            values[.audioAlbum] = metadata.album
            values[.audioGenre] = metadata.genre
            values[.audioYear] = metadata.year
            return values
        }

        /// The values of the details every editor shows (FR110, FR114), as
        /// `named` has them.
        static func values(in named: NamedDetails, publication: BookPublication? = nil) -> MetadataValues {
            var values: MetadataValues = [.series: named.series, .seriesNumber: named.seriesNumber, .narrator: named.narrator]
            values[.publisher] = publication?.publisher
            values[.publicationDate] = publication?.publicationDate
            values[.language] = publication?.language
            values[.isbn] = publication?.isbn
            values[.bookDescription] = named.bookDescription
            values[.translators] = named.translators?.joined(separator: "\n")
            values[.editors] = named.editors?.joined(separator: "\n")
            values[.subjects] = named.subjects?.joined(separator: "\n")
            values[.contributors] = named.contributors?.map(\.creditLine).joined(separator: "\n")
            return values
        }
    }

    /// The values of some metadata fields, by field: what an editor opened
    /// with or saved, or what a book's file names. A field without a value
    /// is absent.
    typealias MetadataValues = [MetadataField: String]

    /// One save of a metadata editor (the simple one, or the EPUB's or an
    /// audiobook's): the values of the fields the editor shows, as it
    /// opened with them and as the user saved them.
    ///
    /// The fields the user changed are told from what the editor opened
    /// with, never from the book's row: the row may have changed while the
    /// editor was open (another window's save, the launch metadata
    /// refresh), and an editor shows the file's value for a field the row
    /// keeps none of. A save applies the changes alone to the row as it is
    /// by then (`Book.applyMetadataEdit(_:)`), so every other field keeps
    /// whatever value the row has.
    struct MetadataEdit: Equatable, Sendable {
        /// The values the editor opened with.
        var opened: MetadataValues
        /// The values the user saved.
        var saved: MetadataValues
        /// A change to a list can leave the old text field identical. Keep
        /// only changed lists, with [] for an explicit removal. A newer
        /// primary name can still arrive while the editor is open.
        private(set) var authors: [String]?
        private(set) var narrators: [String]?

        /// The edit of an editor that opened with `opened` and saved
        /// `saved`.
        init(opened: MetadataValues, saved: MetadataValues, before: NamedDetails? = nil, after: NamedDetails? = nil) {
            self.opened = opened
            self.saved = saved
            guard let before, let after else { return }
            authors = Self.changedList(before.authors, after.authors)
            narrators = Self.changedList(before.narrators, after.narrators)
        }

        /// Compare the spelling of each name, including composition (B339).
        private static func changedList(_ old: [String]?, _ new: [String]?) -> [String]? {
            let names = new ?? []
            return (old ?? []).elementsEqual(names, by: { $0.hasSameSpelling(as: $1) }) ? nil : names
        }

        /// Each changed credit marks the same field an older app knows.
        var editedFields: Set<MetadataField> {
            var fields = Set(changes.keys)
            if authors != nil { fields.insert(.author) }
            if narrators != nil { fields.insert(.narrator) }
            return fields
        }

        /// The EPUB editor's edit: its title, author, publisher, and
        /// publication date, as it opened with them and as they were saved.
        init(opened: EPUBMetadata, saved: EPUBMetadata) {
            self.init(opened: MetadataField.values(in: opened), saved: MetadataField.values(in: saved),
                      before: opened.details, after: saved.details)
        }

        /// The audio editor's edit: its title, artist as the author, album,
        /// genre, and year, as it opened with them and as they were saved.
        init(opened: AudioMetadata, saved: AudioMetadata) {
            self.init(opened: MetadataField.values(in: opened), saved: MetadataField.values(in: saved),
                      before: opened.details, after: saved.details)
        }

        /// The fields the user changed, each with the value saved: every
        /// field saved with a value other than the one the editor opened
        /// with. A field saved as it opened is no change, nor is a field
        /// the save has no value for.
        ///
        /// An editor shows a field it has no value for, one nothing knew,
        /// as empty, so a field it opened without counts as opened empty:
        /// saved empty, it is no change and stays unknown (nil) on the row,
        /// so the book's file still gives its value later, as it does for
        /// a cloud-only book's EPUB publisher and date or an audiobook's
        /// album, genre, and year. Only a value typed into it is saved.
        ///
        /// A title of nothing but blanks is never a change: a book keeps
        /// the name it has, and a book with none is not given spaces, nor
        /// has its blank swapped for another (`clearsTitle(opened:edited:)`),
        /// whichever editor asks, so that the refusal an editor makes is not
        /// the only thing between a save and a book with no name.
        ///
        /// Every value is saved without the blanks around it, whichever
        /// editor typed it, so a field of nothing but blanks over an empty
        /// one is no change, and "Press " is saved as "Press". A field is
        /// a change only when what was typed differs from what the editor
        /// opened with, and so does the trimmed value, comparing stored
        /// Unicode scalars so an accent changed between composed and
        /// decomposed forms is kept (B339): a value the editor opened with
        /// and the user left alone is never rewritten, even when it keeps
        /// blanks an earlier version saved.
        var changes: MetadataValues {
            var changed: MetadataValues = [:]
            for (field, typed) in saved {
                if field == .title, Self.isBlank(typed) { continue }
                let before = opened[field] ?? ""
                // Normalize only an edit, so the file's older spelling
                // cannot turn into a hand edit on opening the sheet.
                let value: String
                switch field {
                case .language: value = BookPublication.tag(typed) ?? Self.trimmed(typed)
                case .isbn: value = ISBN.displayValue(of: typed) ?? Self.trimmed(typed)
                default: value = Self.trimmed(typed)
                }
                if !typed.hasSameSpelling(as: before), !value.hasSameSpelling(as: before) {
                    changed[field] = value
                }
            }
            return changed
        }

        /// `text` without the blanks and line breaks around it.
        private static func trimmed(_ text: String) -> String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// Whether `title` holds nothing but blanks, or nothing.
        private static func isBlank(_ title: String) -> Bool {
            trimmed(title).isEmpty
        }

        /// Whether saving `edited` as a title would leave the book without
        /// one: the editor opened with a title, and the edit holds nothing
        /// but blanks. A book that had no title to begin with may be saved
        /// without one, so a change to another field is never held back.
        static func clearsTitle(opened: String, edited: String) -> Bool {
            !isBlank(opened) && isBlank(edited)
        }
    }

    /// Which of a book's metadata fields the user edited by hand, and since
    /// when the record has been kept. Every editor's save adds the fields
    /// it changed (`Book.markEditedByHand(_:)`), but for the details of
    /// `MetadataField.details`, which `BookDetails` notes; nothing ever
    /// removes one, so a field edited back to an earlier value stays the
    /// user's own.
    struct HandEdits: Codable, Hashable, Sendable, KeepsUnknownKeys {
        /// The fields edited by hand, in `MetadataField.allCases` order and
        /// each once (`MetadataField.ordered(_:)`), so one record is always
        /// written as the same bytes.
        private(set) var fields: [MetadataField]
        /// Whether the record has been kept since the book was imported, so
        /// that every hand edit of the book is in `fields`. False for a
        /// book imported before edits were recorded (October 7, 2026),
        /// whose record began with its first edit since: its other fields
        /// may hold older edits nothing recorded, so the launch metadata
        /// refresh treats them as it treats a row without a record.
        var sinceImport: Bool
        /// The keys of the stored record that this TextMouth does not know
        /// (V04), written back as they were; none in a record made here.
        var unknownKeys = UnknownKeys()

        private enum CodingKeys: String, CodingKey, CaseIterable {
            case fields, sinceImport
        }

        /// The names of the record's keys that this version knows.
        private static let knownKeyNames = CodingKeys.names

        /// What a stored record of hand edits holds, for the scan that says
        /// whether a file can hold unknown keys (`StoredKeyScan`).
        static let keySchema = StoredKeySchema(names: knownKeyNames)

        /// The record of `fields`, kept since the import when `sinceImport`.
        init(fields: Set<MetadataField> = [], sinceImport: Bool) {
            self.fields = MetadataField.ordered(fields)
            self.sinceImport = sinceImport
        }

        /// The record of a book nothing has edited by hand since it was
        /// imported: what an import gives a new book.
        static let noneSinceImport = HandEdits(sinceImport: true)

        /// Decodes a record, keeping the fields this version knows: a name
        /// a newer version of TextMouth wrote for a field this one cannot
        /// edit is left out rather than failing the row, and a record
        /// without `sinceImport` counts as begun by an edit. Every other key
        /// of the record is kept as it is (V04).
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let names = try container.decodeIfPresent([String].self, forKey: .fields) ?? []
            fields = MetadataField.ordered(Set(names.compactMap(MetadataField.init(rawValue:))))
            sinceImport = try container.decodeIfPresent(Bool.self, forKey: .sinceImport) ?? false
            unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
            // An editor cannot mark a field it cannot name, but saving
            // the other fields must not remove its hand-edit protection.
            if names.contains(where: { MetadataField(rawValue: $0) == nil }) {
                unknownKeys.unreadable["fields"] = .array(names.map(JSONValue.string))
            }
        }

        /// Writes the record as the synthesized encoder wrote it, after the
        /// keys this version does not know (V04).
        func encode(to encoder: Encoder) throws {
            try unknownKeys.write(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            if case .array(let original)? = unknownKeys.unreadable["fields"] {
                let names = original.compactMap(\.stringValue)
                let known = Set(names)
                try container.encode(names + fields.map(\.rawValue).filter { !known.contains($0) }, forKey: .fields)
            } else {
                try container.encode(fields, forKey: .fields)
            }
            try container.encode(sinceImport, forKey: .sinceImport)
        }

        /// Editors compare the choices they can display. Retained names
        /// outside this version's field set have no effect on that choice.
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.fields == rhs.fields && lhs.sinceImport == rhs.sinceImport
                && lhs.unknownKeys.members == rhs.unknownKeys.members
        }

        /// Whether `field` was edited by hand.
        func contains(_ field: MetadataField) -> Bool {
            fields.contains(field)
        }

        /// Adds `edited` to the fields edited by hand.
        mutating func mark(_ edited: Set<MetadataField>) {
            fields = MetadataField.ordered(Set(fields).union(edited))
        }
    }

    /// Records `fields` as edited by hand: a detail in the book's details
    /// (`BookDetails.markEditedByHand(_:)`), and any other field added to this
    /// book's record, or, for a book without one, begun as a record kept from
    /// this edit on (`HandEdits.sinceImport` false). Marking no field changes
    /// nothing, so a save that changes nothing leaves a row as it was.
    mutating func markEditedByHand(_ fields: Set<MetadataField>) {
        let ofDetails = fields.intersection(MetadataField.details)
        if !ofDetails.isEmpty { details.markEditedByHand(ofDetails) }
        let fields = fields.subtracting(ofDetails)
        guard !fields.isEmpty else { return }
        var record = handEdits ?? HandEdits(sinceImport: false)
        record.mark(fields)
        handEdits = record
    }

    /// The editor or an older device may change just the first name.
    /// Clearing it clears the whole credit. An explicit empty list keeps
    /// an older package from supplying those names again (B394, B395).
    mutating func normalizeAuthorList() {
        guard details.authors != nil else { return }
        let names = authorNames
        details.authors = names.count > 1 ? names : []
    }

    /// Applies `edit`, one save of a metadata editor, to this book: each
    /// field the user changed (`MetadataEdit.changes`) takes the value
    /// saved and is recorded as edited by hand; every other field keeps the
    /// value this book has, which may be newer than the one the editor
    /// opened with. An edit that changed nothing leaves the book as it was.
    ///
    /// The number that stood beside a series the user retyped is kept with
    /// it, where this book has none: the editor showed the file's, which
    /// counts beside the file's series only (`BookDetails.filled(from:)`),
    /// so correcting one letter of the series would lose it.
    mutating func applyMetadataEdit(_ edit: MetadataEdit) {
        let changes = edit.changes
        for (field, value) in changes {
            field.set(value, in: &self)
        }
        if let authors = edit.authors { details.authors = authors }
        if changes[.author] != nil || edit.authors != nil { normalizeAuthorList() }
        if let narrators = edit.narrators {
            details.narrators = narrators
        }
        if changes[.series]?.isEmpty == false, details[.seriesNumber] == nil,
           let number = edit.saved[.seriesNumber], !number.isEmpty {
            details[.seriesNumber] = number
        }
        markEditedByHand(edit.editedFields)
    }
}

struct ReadingPosition: Codable, Hashable, KeepsUnknownKeys {
    // Moving the time retires its words, even if a later edit moves back.
    var chapterIndex: Int { didSet { if chapterIndex != oldValue { passage = nil } } }
    var headingIndex: Int?
    var characterOffset: Int { didSet { if characterOffset != oldValue { passage = nil } } }
    /// Global character offset across all chapters (for library time estimation)
    var globalCharacterOffset: Int?
    var lastUpdated: Date
    /// The text around this place when it was saved (T06), by which it is
    /// found again when the book's text is read anew (`TextAnchorFinder`);
    /// nil for a place saved before anchors, or by a build without them.
    var anchor: TextAnchor?
    /// The recording in which the numbers were saved. Older readers keep it as an unknown key.
    var audioPlace: AudioEditPlaces.Mark?
    /// The passage that the place is in, where a narrator left one out (FR113). Older readers keep it, as they do `audioPlace`.
    var passage: TranscriptPassageMark?
    /// The keys of the stored position that this TextMouth does not know
    /// (V04), written back as they were. A position made here, as for a new
    /// place, has none: what a later TextMouth noted about the place it
    /// replaces would describe the wrong place.
    var unknownKeys = UnknownKeys()
    /// Positions and anchors this version can only display as defaults.
    var hasUnreadableLocation: Bool { !unknownKeys.unreadable.isEmpty }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case chapterIndex, headingIndex, characterOffset, globalCharacterOffset, lastUpdated, anchor, audioPlace, passage
    }

    /// The names of a position's keys that this version knows.
    private static let knownKeyNames = CodingKeys.names

    /// What a stored position holds, for the scan that says whether a file
    /// can hold unknown keys (`StoredKeyScan`).
    static let keySchema = StoredKeySchema(
        names: knownKeyNames, objects: ["anchor": TextAnchor.keySchema, "audioPlace": AudioEditPlaces.Mark.keySchema]
    )

    init(chapterIndex: Int = 0, headingIndex: Int? = nil, characterOffset: Int = 0, globalCharacterOffset: Int? = nil, anchor: TextAnchor? = nil) {
        self.chapterIndex = chapterIndex
        self.headingIndex = headingIndex
        self.characterOffset = characterOffset
        self.globalCharacterOffset = globalCharacterOffset
        self.lastUpdated = Date()
        self.anchor = anchor
    }

    /// Decodes a saved position, repairing indices and offsets no position
    /// can have (negative, or too large for an `Int`) instead of failing the
    /// book and, with it, the whole library. The reader still clamps the
    /// result against the loaded content. An anchor that cannot be read
    /// counts as none: the place keeps its numbers. Every other key of the
    /// position is kept as it is (V04).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var kept: [String: JSONValue] = [:]
        let fields = LenientFields(container, source: SettingsPolicy.bookStateSource) { key, raw in
            kept[key.stringValue] = raw
        }
        chapterIndex = fields.position(.chapterIndex)
        headingIndex = fields.optionalPosition(.headingIndex)
        characterOffset = fields.position(.characterOffset)
        globalCharacterOffset = fields.optionalPosition(.globalCharacterOffset)
        lastUpdated = try container.decode(Date.self, forKey: .lastUpdated)
        anchor = fields.optionalValue(.anchor) { $0 }
        audioPlace = fields.optionalValue(.audioPlace) { $0 }
        passage = fields.optionalValue(.passage) { $0 }
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
        unknownKeys.unreadable = kept
    }

    /// Writes the position as the synthesized encoder wrote it (an optional
    /// field is left out when nil), after the keys this version does not
    /// know (V04).
    func encode(to encoder: Encoder) throws {
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try unknownKeys.writeKeepingUnreadable(chapterIndex, .chapterIndex, to: &container)
        try unknownKeys.writeKeepingUnreadable(headingIndex, .headingIndex, to: &container)
        try unknownKeys.writeKeepingUnreadable(characterOffset, .characterOffset, to: &container)
        try unknownKeys.writeKeepingUnreadable(globalCharacterOffset, .globalCharacterOffset, to: &container)
        try container.encode(lastUpdated, forKey: .lastUpdated)
        try unknownKeys.writeKeepingUnreadable(anchor, .anchor, to: &container)
        try unknownKeys.writeKeepingUnreadable(audioPlace, .audioPlace, to: &container)
        try unknownKeys.writeKeepingUnreadable(passage, .passage, to: &container)
    }
}

extension ReadingPosition {
    /// This position with the unknown keys of `stored`, the position it is
    /// saved over, where the two are the same (V04): the position's own
    /// when they are at the same chapter and offset, and the anchor's when
    /// both hold an anchor of the same words. For a position made anew at
    /// a place that has not moved, as a reader makes one at every save
    /// (`Library.updateReadingPosition`). A position or an anchor that
    /// already holds unknown keys keeps its own, and a place that moved, or
    /// words that changed, take none: what a later TextMouth noted would
    /// describe another place or other words.
    func keepingUnknownKeys(ofSamePlaceIn stored: ReadingPosition?) -> ReadingPosition {
        guard let stored else { return self }
        var kept = self
        if unknownKeys.isEmpty, chapterIndex == stored.chapterIndex, characterOffset == stored.characterOffset {
            kept.unknownKeys = stored.unknownKeys
        }
        if var anchor = anchor, let storedAnchor = stored.anchor, anchor.unknownKeys.isEmpty,
           anchor.before == storedAnchor.before, anchor.after == storedAnchor.after {
            anchor.unknownKeys = storedAnchor.unknownKeys
            kept.anchor = anchor
        }
        return kept
    }
}

struct Bookmark: Identifiable, Codable, Hashable, KeepsUnknownKeys {
    let id: UUID
    var number: Int
    // A change of time, unlike a rename, leaves the passage behind.
    var chapterIndex: Int { didSet { if chapterIndex != oldValue { passage = nil } } }
    var characterOffset: Int { didSet { if characterOffset != oldValue { passage = nil } } }
    var label: String
    var dateCreated: Date
    /// The text around the bookmark's place when it was made (T06), by
    /// which the place is found again when the book's text is read anew
    /// (`TextAnchorFinder`); nil for a bookmark made before anchors, or by a
    /// build without them.
    var anchor: TextAnchor?
    /// Like a reading position's, kept separately from the bookmark on the sync wire (B213).
    var audioPlace: AudioEditPlaces.Mark?
    /// The passage it is in, as a reading position has one (FR113). It is sent beside the bookmark too.
    var passage: TranscriptPassageMark?
    /// The keys of the stored bookmark that this TextMouth does not know
    /// (V04), written back as they were; none in a bookmark made here. A
    /// bookmark renamed or given its words in place keeps them.
    var unknownKeys = UnknownKeys()
    /// Positions and anchors this version can only display as defaults.
    var hasUnreadableLocation: Bool { !unknownKeys.unreadable.isEmpty }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, number, chapterIndex, characterOffset, label, dateCreated, anchor, audioPlace, passage
    }

    /// The names of a bookmark's keys that this version knows.
    private static let knownKeyNames = CodingKeys.names

    /// What a stored bookmark holds, for the scan that says whether a file
    /// can hold unknown keys (`StoredKeyScan`).
    static let keySchema = StoredKeySchema(
        names: knownKeyNames, objects: ["anchor": TextAnchor.keySchema, "audioPlace": AudioEditPlaces.Mark.keySchema]
    )

    init(
        id: UUID = UUID(),
        number: Int,
        chapterIndex: Int,
        characterOffset: Int,
        label: String = "",
        dateCreated: Date = Date(),
        anchor: TextAnchor? = nil
    ) {
        self.id = id
        self.number = number
        self.chapterIndex = chapterIndex
        self.characterOffset = characterOffset
        self.label = label
        self.dateCreated = dateCreated
        self.anchor = anchor
    }

    /// Decodes a saved bookmark, repairing a location no bookmark can have
    /// (negative, or too large for an `Int`) instead of failing the book. An
    /// anchor that cannot be read counts as none: the bookmark keeps its
    /// numbers. Every other key of the bookmark is kept as it is (V04).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var kept: [String: JSONValue] = [:]
        let fields = LenientFields(container, source: SettingsPolicy.bookStateSource) { key, raw in
            kept[key.stringValue] = raw
        }
        id = try container.decode(UUID.self, forKey: .id)
        number = try container.decode(Int.self, forKey: .number)
        chapterIndex = fields.position(.chapterIndex)
        characterOffset = fields.position(.characterOffset)
        label = try container.decode(String.self, forKey: .label)
        dateCreated = try container.decode(Date.self, forKey: .dateCreated)
        anchor = fields.optionalValue(.anchor) { $0 }
        audioPlace = fields.optionalValue(.audioPlace) { $0 }
        passage = fields.optionalValue(.passage) { $0 }
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
        unknownKeys.unreadable = kept
    }

    /// Writes the bookmark as the synthesized encoder wrote it (the anchor
    /// is left out when nil), after the keys this version does not know
    /// (V04).
    func encode(to encoder: Encoder) throws {
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(number, forKey: .number)
        try unknownKeys.writeKeepingUnreadable(chapterIndex, .chapterIndex, to: &container)
        try unknownKeys.writeKeepingUnreadable(characterOffset, .characterOffset, to: &container)
        try container.encode(label, forKey: .label)
        try container.encode(dateCreated, forKey: .dateCreated)
        try unknownKeys.writeKeepingUnreadable(anchor, .anchor, to: &container)
        try unknownKeys.writeKeepingUnreadable(audioPlace, .audioPlace, to: &container)
        try unknownKeys.writeKeepingUnreadable(passage, .passage, to: &container)
    }

    /// The bookmark's name, by its number, as its row shows it and VoiceOver
    /// says it after a move to it: "Bookmark 3". Localized (FR35).
    var name: String {
        // Translators: Bookmark name in list, VoiceOver move, and exported labels. %@: number, no grouping.
        InterfaceText.line("common.bookmarkValue", "Bookmark \(String(number))")
    }

    /// Concise label shared by bookmark rows and the bookmarks rotor, such as
    /// "Bookmark 3, The Battle, Note: Check this, added October 9, 2026".
    /// `headingText` names the heading containing the bookmark. When it is
    /// unknown (content not loaded, or no heading at that point) the
    /// location is simply omitted: internal content-unit numbers are never
    /// shown in its place. The date is the one the row shows (`dateText`),
    /// which VoiceOver did not hear until TODO A10.
    ///
    /// Localized as one whole label for each set of parts a bookmark has
    /// (FR35), not parts joined by commas, so a language may order them as it
    /// needs.
    func accessibilityLabel(headingText: String?) -> String {
        switch (headingText?.nonBlank, label.isEmpty ? nil : label) {
        case let (heading?, note?):
            // Translators: VoiceOver label and rotor entry for bookmark. %1$@: number, no grouping. %2$@: heading. %3$@: user note. %4$@: date added, such as October 9, 2026.
            return InterfaceText.line("bookmark.accessibilityLabel.headingNoteAdded", "Bookmark \(String(number)), \(heading), Note: \(note), added \(dateText)")
        case let (heading?, nil):
            // Translators: VoiceOver label and rotor entry for bookmark without note. %1$@: number, no grouping. %2$@: heading. %3$@: date added, such as October 9, 2026.
            return InterfaceText.line("bookmark.accessibilityLabel.headingAdded", "Bookmark \(String(number)), \(heading), added \(dateText)")
        case let (nil, note?):
            // Translators: VoiceOver label and rotor entry for bookmark without heading. %1$@: number, no grouping. %2$@: user note. %3$@: date added, such as October 9, 2026.
            return InterfaceText.line("bookmark.accessibilityLabel.numberNoteAdded", "Bookmark \(String(number)), Note: \(note), added \(dateText)")
        case (nil, nil):
            // Translators: VoiceOver label and rotor entry for bookmark without note or heading. %1$@: number, no grouping. %2$@: date added, such as October 9, 2026.
            return InterfaceText.line("bookmark.accessibilityLabel.numberAdded", "Bookmark \(String(number)), added \(dateText)")
        }
    }

    /// The day the bookmark was added, as its row shows it and its label
    /// speaks it: the long date of the user's locale, "October 9, 2026".
    var dateText: String {
        dateCreated.interfaceFormatted(date: .long, time: .omitted)
    }
}

extension [Bookmark] {
    /// Puts the bookmarks in the order they were made in, by date, then ID, and numbers them so: every device then gives
    /// the bookmarks that a sync brought together the same numbers.
    mutating func numberByDate() {
        sortStably { ($0.dateCreated, $0.id.uuidString) < ($1.dateCreated, $1.id.uuidString) }
        for index in indices { self[index].number = index + 1 }
    }

    /// The bookmarks in the order they lie in the book: by chapter, then by
    /// place within it, two at one place by their numbers. The passages that
    /// a narrator left out share one time (FR113), and there `words` tells
    /// how far into the chapter's text a bookmark is.
    func inBookOrder(words: (Bookmark) -> Int = { _ in 0 }) -> [Bookmark] {
        map { ($0, (chapter: $0.chapterIndex, offset: $0.characterOffset, words: words($0), number: $0.number)) }
            .sortedStably { $0.1 < $1.1 }
            .map(\.0)
    }
}

/// A heading the listener skips (T06): its level, its label, and where it
/// starts, with the text at its start, so the skip can follow its heading
/// when the book's text is read anew (`PlaceRelocator.relocate(_:)`).
///
/// A skip has been a heading ID (`Heading.id`,
/// "<chapter>-<offset>-<level>-<label>"), which changes whenever the text
/// before the heading or its label changes, and then names no heading, so
/// the section plays again: 456 of 735 skipped headings in the real
/// extraction changes measured (TEXT-ANCHORS-ADDENDUM-2026-10-10.md,
/// section 5). A book keeps both, in step (`Book.skippedHeadings`,
/// `Book.skippedHeadingIDs`): the IDs for older builds, which know nothing
/// else.
struct SkippedHeading: Codable, Hashable, Sendable, KeepsUnknownKeys {
    /// The heading's level, 1 to 6.
    var level: Int
    /// The heading's label, as the Headings sheet shows it.
    var label: String
    /// The chapter the heading starts in.
    var chapterIndex: Int
    /// Where the heading starts in its chapter's reading text, in UTF-16
    /// units.
    var characterOffset: Int
    /// The text at the heading's start when it was skipped; nil for a skip
    /// made before anchors.
    var anchor: TextAnchor?
    /// True for Skip Section from 0.6.21 on (FU144). An older choice stops at
    /// the next heading of any level or the end of this chapter, even after
    /// the heading moves. Only a fresh choice can extend it.
    var includesSubheadings: Bool
    /// How much of the book the skip takes out, in UTF-16 units, which in
    /// an audiobook count tenths of a second (FU143): what the time
    /// remaining leaves out, in the Library too, which has no text to
    /// measure. Kept by a reader that has the text
    /// (`ReaderViewModel.measureSkippedSections()`). Nil for a skip not
    /// measured yet, and for one that takes nothing out, as a part's heading
    /// right before its first chapter's.
    var length: Int?
    /// How much of this skip comes before a place. A listener who is in
    /// the middle of a piece will hear it out, so it counts as before.
    private struct Part: Codable, Hashable, Sendable {
        let chapter: Int
        let offset: Int
        let before: Int
    }
    /// Starts under this heading, for the open reader only. Even a skip of
    /// thousands of pages writes just one choice and at most one measure
    /// inside it, at the Library's saved place.
    private var parts: [Part] = []
    private var atSavedPlace: Part?
    /// The keys of the stored skip that this TextMouth does not know (V04),
    /// written back as they were; none in a skip made here, or read from a
    /// heading ID alone.
    var unknownKeys = UnknownKeys()

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case level, label, chapterIndex, characterOffset, anchor, includesSubheadings, length, atSavedPlace
    }

    /// The names of a skip's keys that this version knows.
    private static let knownKeyNames = CodingKeys.names

    /// What a stored skipped heading holds, for the scan that says whether a file
    /// can hold unknown keys (`StoredKeyScan`).
    static let keySchema = StoredKeySchema(names: knownKeyNames, objects: ["anchor": TextAnchor.keySchema])

    /// An ID or a record from before FU144 implies the original reach.
    init(
        level: Int, label: String, chapterIndex: Int, characterOffset: Int, anchor: TextAnchor? = nil,
        includesSubheadings: Bool = false, length: Int? = nil
    ) {
        self.level = level
        self.label = label
        self.chapterIndex = chapterIndex
        self.characterOffset = characterOffset
        self.anchor = anchor
        self.includesSubheadings = includesSubheadings
        self.length = length
    }

    /// Reads a skip as the synthesized decoder read it (its level, label,
    /// chapter, and offset required; its anchor optional), and keeps every
    /// other key as it is (V04). A length that can't be read is measured
    /// anew, and never costs the skip.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        level = try container.decode(Int.self, forKey: .level)
        label = try container.decode(String.self, forKey: .label)
        chapterIndex = try container.decode(Int.self, forKey: .chapterIndex)
        characterOffset = try container.decode(Int.self, forKey: .characterOffset)
        anchor = try container.decodeIfPresent(TextAnchor.self, forKey: .anchor)
        // A damaged flag must never silence more of a book.
        includesSubheadings = (try? container.decode(Bool.self, forKey: .includesSubheadings)) ?? false
        length = try? container.decodeIfPresent(Int.self, forKey: .length)
        atSavedPlace = try? container.decodeIfPresent(Part.self, forKey: .atSavedPlace)
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
    }

    /// Writes the skip as the synthesized encoder wrote it (the anchor and the
    /// length are left out when nil), after the keys this version does not
    /// know (V04).
    func encode(to encoder: Encoder) throws {
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(level, forKey: .level)
        try container.encode(label, forKey: .label)
        try container.encode(chapterIndex, forKey: .chapterIndex)
        try container.encode(characterOffset, forKey: .characterOffset)
        try container.encodeIfPresent(anchor, forKey: .anchor)
        if includesSubheadings { try container.encode(true, forKey: .includesSubheadings) }
        try container.encodeIfPresent(length, forKey: .length)
        try container.encodeIfPresent(atSavedPlace, forKey: .atSavedPlace)
    }

    /// The skip of `heading`, with the text at its start.
    init(_ heading: Heading, anchor: TextAnchor? = nil, includesSubheadings: Bool = false) {
        self.init(
            level: heading.level,
            label: heading.text,
            chapterIndex: heading.chapterIndex,
            characterOffset: heading.characterOffset,
            anchor: anchor,
            includesSubheadings: includesSubheadings
        )
    }

    /// Move a skip with its heading. Change only its place and words so
    /// its reach and the keys a newer reader gave it always follow it.
    func moved(to heading: Heading, anchor: TextAnchor?) -> Self {
        var moved = self
        moved.level = heading.level
        moved.label = heading.text
        moved.chapterIndex = heading.chapterIndex
        moved.characterOffset = heading.characterOffset
        moved.anchor = anchor
        return moved
    }

    /// Start a fresh measure when the text or the units have changed.
    mutating func forgetMeasure() {
        length = nil
        parts = []
        atSavedPlace = nil
    }

    /// Credit a slice only to its outermost skip. Its own start is already
    /// on the skip, so a one-piece section needs no list.
    mutating func take(_ range: Range<Int>, in chapter: Int) {
        let before = length ?? 0
        if includesSubheadings, chapter != chapterIndex || range.lowerBound != characterOffset {
            parts.append(Part(chapter: chapter, offset: range.lowerBound, before: before))
        }
        length = before.clampedPlus(range.count)
    }

    /// Find the first piece that has not started yet. A heading behind the
    /// cursor can still have many pages ahead, so use the ordered starts.
    func lengthAhead(of place: TextPlace) -> Int {
        guard let length, length > 0 else { return 0 }
        let here = (place.chapter, place.offset)
        if (chapterIndex, characterOffset) >= here { return length }
        guard includesSubheadings else { return 0 }
        if let saved = atSavedPlace, (saved.chapter, saved.offset) == here {
            return length - min(length, max(0, saved.before))
        }
        var low = 0, high = parts.count
        while low < high {
            let mid = low + (high - low) / 2
            let part = parts[mid]
            if (part.chapter, part.offset) < here { low = mid + 1 }
            else { high = mid }
        }
        return low == parts.count ? 0 : length - min(length, parts[low].before)
    }

    /// The Library can ask about only its saved place until a reader has
    /// the book's text again. Save one answer if it falls inside this skip.
    func forStorage(at place: TextPlace) -> Self {
        guard !parts.isEmpty, let length, (chapterIndex, characterOffset) < (place.chapter, place.offset) else { return self }
        let rest = lengthAhead(of: place)
        guard rest > 0 else { return self }
        var copy = self
        copy.atSavedPlace = Part(chapter: place.chapter, offset: place.offset, before: length - rest)
        return copy
    }

    /// The skip a heading ID names, read from the ID's form,
    /// "<chapter>-<offset>-<level>-<label>" (a label may hold hyphens of its
    /// own); nil for an ID not exactly in that form, as a hand-edited or
    /// damaged one may be, which names no heading TextMouth makes.
    init?(id: String) {
        // A label's first combining mark can join the preceding hyphen
        // into a single Character. Match the three ASCII separators by byte.
        let parts = id.utf8.split(separator: UInt8(ascii: "-"), maxSplits: 3, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        guard parts.count == 4,
              let chapterIndex = Int(parts[0]),
              let characterOffset = Int(parts[1]),
              let level = Int(parts[2])
        else { return nil }
        self.init(level: level, label: parts[3], chapterIndex: chapterIndex, characterOffset: characterOffset)
        // Only an ID this skip writes back the same is in today's form
        // ("07-…" or "+7-…" would read as chapter 7 but is no heading's ID).
        guard self.id == id else { return nil }
    }

    /// The heading ID this skip has (`Heading.id`), which the reader and
    /// older builds match against the book's headings.
    var id: String {
        Heading(level: level, text: label, chapterIndex: chapterIndex, characterOffset: characterOffset).id
    }

    /// The skipped headings `ids` names, in their order and in step with
    /// them: each one of `kept` whose ID is among them, with its anchor, and
    /// each other read from its ID; an ID not in today's form is left out.
    /// Nil when none is left, as for no IDs.
    static func inStep(with ids: [String]?, keeping kept: [SkippedHeading]?) -> [SkippedHeading]? {
        guard let ids, !ids.isEmpty else { return nil }
        var keptByID: [String: SkippedHeading] = [:]
        for heading in kept ?? [] where keptByID[heading.id] == nil {
            keptByID[heading.id] = heading
        }
        let headings = ids.compactMap { keptByID[$0] ?? SkippedHeading(id: $0) }
        return stored(headings)
    }

    /// `headings` as a book keeps a list of skips: nil when there are
    /// none, never an empty list.
    static func stored(_ headings: [SkippedHeading]?) -> [SkippedHeading]? {
        headings.flatMap { $0.isEmpty ? nil : $0 }
    }
}

// MARK: - Saving Skipped Headings (T06)

extension Book {
    /// The Library and the book's own record need the same time at the
    /// saved place, even before the reader has the headings again.
    var skipsForStorage: [SkippedHeading]? {
        guard let place = readingPosition?.textPlace() else { return skippedHeadings }
        return skippedHeadings?.map { $0.forStorage(at: place) }
    }

    /// Saves `headings` as the headings this book skips during playback,
    /// each with the text at its start (T06's branch B): what the reader
    /// saves when a skip is toggled. `skippedHeadingIDs` is written from
    /// them, for the reader's filter and for older builds, which read the
    /// IDs alone. None, or nil, skips nothing and writes neither.
    mutating func setSkippedHeadings(_ headings: [SkippedHeading]?) {
        let skipped = SkippedHeading.stored(headings)
        // The IDs first: their observer puts the skipped headings in step
        // with them, keeping old anchors, and the headings saved then
        // replace those with their own.
        skippedHeadingIDs = skipped?.map(\.id)
        skippedHeadings = skipped
    }

    /// A sync with only IDs is an older device's choice. Keep the anchors
    /// of matching headings, but never lend them a newer choice's reach.
    mutating func takeLegacySkips(_ ids: [String]) {
        skippedHeadingIDs = ids
        guard var skips = skippedHeadings else { return }
        for index in skips.indices where skips[index].includesSubheadings {
            skips[index].includesSubheadings = false
            skips[index].forgetMeasure()
        }
        skippedHeadings = skips
    }

    /// How much of the book the listener skips from `place` on, in the units
    /// of `totalCharacterCount`, as far as it was measured
    /// (`SkippedHeading.length`, FU143); of the whole book without a place.
    /// The section that `place` is in the middle of still counts as time to
    /// come, as it is read on to its end
    /// (`ReaderViewModel.skippedSection(holding:)`).
    func skippedLength(from place: TextPlace?) -> Int {
        guard let skippedHeadings else { return 0 }
        let start = place ?? TextPlace(chapter: 0, offset: 0)
        if skippedHeadings.count == 1 { return skippedHeadings.first?.lengthAhead(of: start) ?? 0 }
        // A repeated ID in a record takes the first copy's measure on load.
        var seen: Set<String> = []
        return skippedHeadings.reduce(0) { total, skip in
            seen.insert(skip.id).inserted ? total.clampedPlus(skip.lengthAhead(of: start)) : total
        }
    }

    /// Measures what each skipped section takes out of the text that `index`
    /// describes, and returns whether that changed anything. The headings
    /// stay the same, and so do their IDs.
    mutating func measureSkippedSections(in index: BookContentIndex) -> Bool {
        guard let skipped = skippedHeadings else { return false }
        let measured = SkippedSectionFilter.measured(skipped, in: index)
        guard measured != skipped else { return false }
        skippedHeadings = measured
        return true
    }

    /// How many of this book's saved places keep no words yet (T06): its
    /// reading position, its bookmarks, and its skipped headings without
    /// anchors. An audiobook's places count time in its recording and need
    /// none (P08), so it has none.
    var placesWithoutAnchors: Int {
        guard !format.isAudio else { return 0 }
        let position = readingPosition.map { $0.anchor == nil ? 1 : 0 } ?? 0
        return position
            + bookmarks.filter { $0.anchor == nil }.count
            + (skippedHeadings ?? []).filter { $0.anchor == nil }.count
    }

    /// This book's saved places as `PlaceRelocator` takes them (T06's branch
    /// D): its reading position, its bookmarks, its skipped headings that
    /// name a heading, and those that wait.
    var relocatablePlaces: PlaceRelocator.Places {
        PlaceRelocator.Places(
            position: readingPosition,
            bookmarks: bookmarks,
            skippedHeadings: skippedHeadings ?? [],
            waitingSkippedHeadings: waitingSkippedHeadings ?? []
        )
    }

    /// Whether this book has a place a rebuild of its text could move: a
    /// reading position past the book's start, a bookmark, a skipped
    /// heading, or a waiting one. An audiobook has none, since its places
    /// count time in its recording (P08), and a position at the very start
    /// stays at the start of any text.
    var holdsPlacesToMove: Bool {
        guard !format.isAudio else { return false }
        let positionPastStart = readingPosition.map { $0.chapterIndex != 0 || $0.characterOffset != 0 } ?? false
        return positionPastStart
            || !bookmarks.isEmpty
            || !(skippedHeadings ?? []).isEmpty
            || !(waitingSkippedHeadings ?? []).isEmpty
    }

    /// Takes the places `PlaceRelocator` moved (`moved`), each only where
    /// this book still holds it exactly as it was when the moves were
    /// computed (`original`), and returns whether any of the book's places
    /// changed. The moves are computed from the places as they were when the
    /// old text was copied aside; by the time they are written, the listener
    /// may have saved a place again, and a place saved meanwhile wins. The
    /// moves are silent: nothing is spoken or shown, and nothing else of the
    /// book changes (no date, no last-opened time, no other field).
    ///
    /// - The reading position moves when it is still `original`'s, as it is
    ///   stored (`isAsStored`): the record keeps dates to the second.
    /// - Each bookmark moves when this book still holds it, by its `id`,
    ///   equal to `original`'s; a bookmark added, changed, or removed
    ///   meanwhile stays as this book has it, and the book's order is kept.
    /// - The skips move as one: only when both lists are still `original`'s,
    ///   since the relocator merges skips that come to name one heading, so
    ///   its lists do not match the old ones skip for skip. A skip toggled
    ///   meanwhile keeps the listener's whole choice.
    @discardableResult
    mutating func takeMovedPlaces(original: PlaceRelocator.Places, moved: PlaceRelocator.Places) -> Bool {
        let before = relocatablePlaces

        // The position, where it still is as it was.
        if Self.isAsStored(readingPosition, original.position) {
            readingPosition = moved.position
        }

        // Each bookmark, where it still is as it was. The first of any
        // bookmarks sharing an ID answers for it.
        let originalBookmarks = original.bookmarks.firstByID
        let movedBookmarks = moved.bookmarks.firstByID
        bookmarks = bookmarks.map { held in
            guard Self.isAsStored(held, originalBookmarks[held.id]), let now = movedBookmarks[held.id] else { return held }
            return now
        }

        // Leave the current measures alone when only other places moved.
        if (original.skippedHeadings != moved.skippedHeadings || original.waitingSkippedHeadings != moved.waitingSkippedHeadings),
           holdsSkips(of: original) {
            setSkippedHeadings(moved.skippedHeadings)
            waitingSkippedHeadings = SkippedHeading.stored(moved.waitingSkippedHeadings)
        }

        return relocatablePlaces != before
    }

    /// A reader has every piece of a skipped section, the record only a
    /// measure at the saved place. Neither that difference nor a fresh
    /// measurement is a reason to refuse a move. Check both lists together,
    /// including the reach, anchors and any keys a newer version left.
    func holdsSkips(of places: PlaceRelocator.Places) -> Bool {
        // Compare the rest of each skip exactly as before.
        func same(_ held: SkippedHeading, _ saved: SkippedHeading) -> Bool {
            var held = held, saved = saved
            held.forgetMeasure()
            saved.forgetMeasure()
            return held == saved
        }
        return (skippedHeadings ?? []).elementsEqual(places.skippedHeadings, by: same)
            && (waitingSkippedHeadings ?? []).elementsEqual(places.waitingSkippedHeadings, by: same)
    }

    /// Whether every place of this book is as it was in `places`, as it is stored and whatever its skips measure.
    func holds(_ places: PlaceRelocator.Places) -> Bool {
        Self.isAsStored(readingPosition, places.position) && Self.isAsStored(bookmarks, places.bookmarks) && holdsSkips(of: places)
    }

    /// Whether the place `held` is `original` as the library index and the
    /// package record keep places: equal, or equal once both are written as
    /// those files write them, with ISO 8601 dates, to the second. A place
    /// saved during this run holds fractions of a second that its stored
    /// copy has lost, so without this the same place, read back from disk
    /// on one side, would never be "as it was", and would not move. Two
    /// nils are alike; a nil and a place are not. `MovedPlaces.taken(by:)`
    /// uses it too, to tell the moves a record took from the ones it refused.
    static func isAsStored<Place: Encodable & Equatable>(_ held: Place?, _ original: Place?) -> Bool {
        if held == original { return true }
        guard let held, let original else { return false }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        guard let heldForm = try? encoder.encode(held), let originalForm = try? encoder.encode(original) else { return false }
        return heldForm == originalForm
    }

    /// Gives each of this book's places that `captured` holds words for
    /// those words, when the place is still saved where they were captured
    /// and still has none (T06, question 6), and returns the words it gave.
    /// A place the listener moved meanwhile, or one given words meanwhile,
    /// keeps its own. Nothing else changes: a place's date stays, since it
    /// has not moved, and so do the skipped headings' IDs.
    @discardableResult
    mutating func adoptCapturedAnchors(_ captured: CapturedPlaceAnchors) -> CapturedPlaceAnchors {
        var adopted = CapturedPlaceAnchors()
        if let placed = captured.position, var position = readingPosition, position.anchor == nil,
           position.chapterIndex == placed.place.chapter, position.characterOffset == placed.place.offset {
            position.anchor = placed.anchor
            readingPosition = position
            adopted.position = placed
        }
        for index in bookmarks.indices {
            let bookmark = bookmarks[index]
            guard bookmark.anchor == nil, let placed = captured.bookmarks[bookmark.id],
                  bookmark.chapterIndex == placed.place.chapter,
                  bookmark.characterOffset == placed.place.offset else { continue }
            bookmarks[index].anchor = placed.anchor
            adopted.bookmarks[bookmark.id] = placed
        }
        if var skipped = skippedHeadings, !captured.skippedHeadings.isEmpty {
            for index in skipped.indices where skipped[index].anchor == nil {
                guard let anchor = captured.skippedHeadings[skipped[index].id] else { continue }
                skipped[index].anchor = anchor
                adopted.skippedHeadings[skipped[index].id] = anchor
            }
            // Set directly, not through `setSkippedHeadings(_:)`: the same
            // headings, now with their words, keep the IDs as they are.
            skippedHeadings = skipped
        }
        return adopted
    }
}
