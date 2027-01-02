import Foundation
import TextMouthBase
import TextMouthParsers

// SyncProjection.swift: the library as sync keys and values, and what changed
// between two such projections (FR43). Pure: no file, no clock, no randomness.

// MARK: - A book's fields as values

/// How each field of a book that syncs is read from a row and written to it.
/// The projection reads, and the applier reads (to see whether a value
/// differs) and writes, through these, so one place says what a field is.
enum SyncBookValues {
    /// The hand-edit field a detail of a book is, or nil for a field that is no detail.
    static func metadataField(of field: SyncBookField) -> Book.MetadataField? {
        switch field {
        case .title: return .title
        case .author: return .author
        case .publisher: return .publisher
        case .publicationDate: return .publicationDate
        case .album: return .audioAlbum
        case .genre: return .audioGenre
        case .year: return .audioYear
        default: return nil
        }
    }

    /// The fields read from the row alone, in a fixed order: every field but
    /// `presence`, `content`, `folder` (which need the library or the store),
    /// and `keep` (which a person sets and no row holds).
    static let rowFields: [SyncBookField] = SyncBookField.allCases.filter {
        ![.presence, .content, .folder, .keep].contains($0)
    }

    /// The value of `field` in `book`, or nil for a field the row alone does not give.
    static func value(of field: SyncBookField, in book: Book) -> JSONValue? {
        switch field {
        case .title: return .string(book.title)
        case .author: return .string(book.author)
        case .publisher: return SyncValueCoding.string(book.epubPublisher)
        case .publicationDate: return SyncValueCoding.string(book.epubPublicationDate)
        case .album: return SyncValueCoding.string(book.audioAlbum)
        case .genre: return SyncValueCoding.string(book.audioGenre)
        case .year: return SyncValueCoding.string(book.audioYear)
        case .voice: return SyncValueCoding.string(book.localVoiceID)
        case .rate: return SyncValueCoding.number(book.localWPM)
        case .pitch: return SyncValueCoding.number(book.localPitch)
        case .skipForward: return SyncValueCoding.string(book.localSkipForwardUnit)
        case .skipBackward: return SyncValueCoding.string(book.localSkipBackwardUnit)
        case .endOfBook: return SyncValueCoding.string(book.localEndOfBookBehavior)
        case .position: return book.readingPosition.map { SyncValueCoding.json($0) } ?? .null
        case .skippedHeadings: return SyncValueCoding.json(SyncSkippedHeadingsValue(book))
        case .lastOpened: return SyncValueCoding.json(date: book.lastOpened)
        case .source: return sourceValue(of: book)
        case .presence, .content, .folder, .keep: return nil
        }
    }

    /// The value `SyncProjection.of` records for `field` of `book`: `value(of:in:)`, except that a
    /// book added any other way than from a web address records no `source` at all (FR69). Its null would
    /// apply as nothing (`setSource`), yet every book projecting one would make the first sync after the
    /// register arrived stamp an entry for each book of the library, on each device, and an older
    /// TextMouth would meet the key for every book. The applier and the row merge still read null
    /// (`value(of:in:)`), so a book without a record takes one from another device's register.
    static func projectedValue(of field: SyncBookField, in book: Book) -> JSONValue? {
        if field == .source, book.webSource == nil { return nil }
        return value(of: field, in: book)
    }

    /// Do not take a display fallback for an edit, in either direction.
    static func canSync(_ field: SyncBookField, in book: Book) -> Bool {
        if field == .position { return book.readingPosition?.hasUnreadableLocation != true }
        let kept = book.unreadableFields
        guard !kept.isEmpty else { return true }
        switch field {
        case .skippedHeadings: return kept["skippedHeadings"] == nil && kept["waitingSkippedHeadings"] == nil
        case .rate: return kept["localWPM"] == nil
        case .pitch: return kept["localPitch"] == nil
        case .source: return kept["webSource"] == nil
        default: return kept["handEdits"] == nil || metadataField(of: field) == nil
        }
    }

    /// The same of a shared value, which one or more fields of the row hold.
    static func canSync(_ shared: BookSharedValue, in book: Book) -> Bool {
        // Coauthors, language and ISBN keep their notes in the row's hand edits.
        if let field = shared.detail, !Book.MetadataField.details.contains(field), book.unreadableFields["handEdits"] != nil {
            return false
        }
        return !shared.rowKeys.contains { book.unreadableFields[$0] != nil }
    }

    /// The value of a book's `source` register (FR69): its web address and reload interval, or null
    /// for a book added any other way.
    private static func sourceValue(of book: Book) -> JSONValue {
        guard let source = book.webSource else { return .null }
        return SyncValueCoding.json(SyncSourceValue(
            address: source.address, reload: source.reloadHours, archiveMember: source.archiveMember
        ))
    }

    /// Writes a `source` register's `value` to `book` (FR69). Null leaves the book as it is: a web
    /// record is never taken away by a device that holds none. Otherwise the book's record takes the
    /// address and interval, keeping the server's answer for the same resource. A book without a record
    /// gets one, with nothing fetched under it yet. False for a value that is no source.
    private static func setSource(_ value: JSONValue, in book: inout Book) -> Bool {
        // A device that still holds the former address cannot make
        // the wrapped book a scheduled download again.
        if ProtectionDetector.keptScheme(ofFileAt: book.bookFileURL) == .sealed { return true }
        if value == .null { return true }
        guard let decoded = SyncValueCoding.decode(SyncSourceValue.self, from: value) else { return false }
        var source = book.webSource ?? WebSource(address: decoded.address)
        source.takeLocation(decoded.address, member: decoded.archiveMember)
        // An interval this TextMouth can't keep (a later one's) reads as never, as the record's reader takes it.
        source.reloadHours = decoded.reload.flatMap { WebSource.reloadHoursRange.contains($0) ? $0 : nil }
        book.webSource = source
        return true
    }

    /// Writes `value` to `field` of `book`. Returns false, changing nothing,
    /// for a value the field cannot hold (text where a number belongs, or no
    /// title) or a field the row alone does not hold.
    @discardableResult
    static func set(_ field: SyncBookField, to value: JSONValue, in book: inout Book) -> Bool {
        switch field {
        case .title:
            guard let text = value.stringValue else { return false }
            book.title = text
        case .author:
            guard let text = value.stringValue else { return false }
            book.author = text
            // Older devices can rename or clear the primary author
            // without sending anything under the new coauthors key.
            if !book.hasUnreadableDetails {
                book.details.authors = book.details.authors.map { names in
                    names.prefix(1) + Book.furtherAuthors(Array(names.dropFirst()), beside: text)
                }
                book.normalizeAuthorList()
            }
        case .publisher: return setText(value) { book.epubPublisher = $0 }
        case .publicationDate: return setText(value) { book.epubPublicationDate = $0 }
        case .album: return setText(value) { book.audioAlbum = $0 }
        case .genre: return setText(value) { book.audioGenre = $0 }
        case .year: return setText(value) { book.audioYear = $0 }
        case .voice: return setText(value) { book.localVoiceID = $0 }
        case .skipForward: return setText(value) { book.localSkipForwardUnit = $0 }
        case .skipBackward: return setText(value) { book.localSkipBackwardUnit = $0 }
        case .endOfBook: return setText(value) { book.localEndOfBookBehavior = $0 }
        case .rate: return setNumber(value) { book.localWPM = $0 }
        case .pitch: return setNumber(value) { book.localPitch = $0 }
        case .position:
            if value == .null {
                book.readingPosition = nil
            } else {
                guard let place = SyncValueCoding.decode(ReadingPosition.self, from: value) else { return false }
                book.readingPosition = place.keepingUnknownKeys(ofSamePlaceIn: book.readingPosition)
            }
        case .skippedHeadings:
            guard let lists = SyncValueCoding.decode(SyncSkippedHeadingsValue.self, from: value) else { return false }
            lists.write(to: &book)
        case .lastOpened:
            if value == .null {
                book.lastOpened = nil
            } else {
                guard let date = SyncValueCoding.date(from: value) else { return false }
                book.lastOpened = date
            }
        case .source:
            return setSource(value, in: &book)
        case .presence, .content, .folder, .keep:
            return false
        }
        return true
    }

    /// Passes the text `value` holds, or nil for `.null`, to `store`; false for any other value.
    private static func setText(_ value: JSONValue, _ store: (String?) -> Void) -> Bool {
        switch value {
        case .null: store(nil)
        case .string(let text): store(text)
        default: return false
        }
        return true
    }

    /// Passes the number `value` holds, or nil for `.null`, to `store`; false for any other value.
    private static func setNumber(_ value: JSONValue, _ store: (Double?) -> Void) -> Bool {
        if value == .null {
            store(nil)
            return true
        }
        guard let number = SyncValueCoding.double(from: value) else { return false }
        store(number)
        return true
    }

    /// The value of a book's content, as the entry holds it.
    static func value(of content: SyncContent) -> JSONValue {
        SyncValueCoding.json(content)
    }
}

// MARK: - Keys

extension SyncKey {
    /// The book a key is about: the book's own fields and shared values, its bookmarks, and its
    /// place on the reading list.
    var bookID: UUID? {
        switch self {
        case .book(let id, _), .bookValue(let id, _): return id
        case .bookmark(let book, _): return book
        case .readingList(let book): return book
        case .folder, .readingListOption, .feed, .feedSeen, .feedItem, .feedBookmark, .rule, .ruleOrder, .ruleEdition: return nil
        }
    }

    /// Episode keys never count as a change to the subscription or its local book.
    var episode: SyncEpisode? {
        switch self {
        case .feedItem(let item, _), .feedBookmark(let item, _): item
        default: nil
        }
    }

    /// Both kinds of position take their stamp from the visit.
    var isPosition: Bool {
        switch self {
        case .book(_, .position), .feedItem(_, .position): true
        default: false
        }
    }

    /// Whether the key is a book's shared value (FU25).
    var isSharedValue: Bool {
        if case .bookValue = self { return true }
        return false
    }

    /// Whether the key is of a value that a launch may read anew from the book's file (`Book.MetadataField.refreshable`):
    /// its title, author, publisher, or date, its series and the number there, or its narrator.
    var isReadFromFile: Bool {
        switch self {
        case .book(_, let field): SyncBookValues.metadataField(of: field).map(Book.MetadataField.refreshable.contains) ?? false
        case .bookValue(_, let name): BookSharedValues.named(name)?.detail != nil
        default: false
        }
    }

    /// The folder a key is about, or nil.
    var folderID: UUID? {
        if case .folder(let id, _) = self { return id }
        return nil
    }

    /// The feed a key is about (FR56), or nil.
    var feedID: UUID? {
        if case .feed(let id, _) = self { return id }
        return nil
    }

    /// Whether the key is a place that a listener saved in a book. In a text it counts letters, and in a recording time.
    var isSavedPlace: Bool {
        switch self {
        case .bookmark, .feedBookmark, .book(_, .skippedHeadings): true
        default: isPosition
        }
    }

    /// Whether the key is a book's own voice, speed, or pitch. A text's speed is in words a minute, and a recording's in
    /// times its own.
    var isVoiceSetting: Bool {
        switch self {
        case .book(_, .voice), .book(_, .rate), .book(_, .pitch): true
        default: false
        }
    }

    /// The key that says the row this key is about is there: the book's, the folder's, or the feed's own
    /// `presence`; nil for an option of the reading list.
    var rowPresence: SyncKey? {
        bookID.map { .book($0, .presence) } ?? folderID.map { .folder($0, .presence) } ?? feedID.map { .feed($0, .presence) }
    }

    /// Whether `value`, under this key, is a removal mark: of a book or a
    /// bookmark or a place on the reading list or a feed (`.null`), or of a folder
    /// (`.null`, or the ID of the folder it was folded into). Any other
    /// `.null` is a value that is none (a detail cleared, say).
    func marksRemoval(_ value: JSONValue) -> Bool {
        switch self {
        case .book(_, .presence), .bookmark, .readingList, .feed(_, .presence), .feedBookmark, .feedItem(_, .played): return value == .null
        case .folder(_, .presence): return value == .null || value.stringValue != nil
        default: return false
        }
    }
}

// MARK: - Projecting a library

/// The folder tree of a library, by ID and by path, since a book names its
/// folder by path and the sync names it by ID.
struct SyncFolderIndex: Sendable {
    /// The folders' IDs by their full paths.
    private(set) var idByPath: [String: UUID] = [:]

    /// The index of `folders`.
    init(_ folders: [BookFolder]) {
        for folder in folders { idByPath[folder.fullPath] = folder.id }
    }

    /// The ID of the folder at `path`; nil for the top level and for a path no folder has.
    func id(atPath path: String) -> UUID? { idByPath[path] }
}

/// What could not be saved, by what the next start finds instead (B120, B379).
struct SyncUnsavedRecords: Equatable, Sendable {
    /// Whether the library's index couldn't be: library.json, or a feed's own, which has its episodes' places and bookmarks.
    var index = false
    /// The books and the feeds whose own records couldn't be.
    var books: Set<UUID> = [], feeds: Set<UUID> = []
    /// The feeds that the listener deleted since the last recording. One that an unsaved merge had brought was here, though
    /// neither a file nor the baseline says so (B381).
    var deletedFeeds: Set<UUID> = []

    /// Whether the next start finds the old value under `key`. It doesn't use a library.json that is behind: a book is then
    /// where its package is and as the record there has it, and the folders and the Reading List are as the sync's own
    /// record has them (`SyncProjection.restoringArrangement(ofOlder:)`).
    func holds(_ key: SyncKey) -> Bool {
        switch key {
        case .readingList, .book(_, .presence), .book(_, .folder): false
        default:
            if let book = key.companionBook ?? key.bookID { index && books.contains(book) }
            else { index && key.episode != nil || key.subscription.map(feeds.contains) == true }
        }
    }
}

/// The library's syncing values, key by key: the projection of a library
/// (`of(_:contents:)`), and the baseline, the projection as last recorded or
/// applied, which the changes are measured from.
///
/// A baseline is kept only through `absorb(_:)` (what this device recorded),
/// `absorbApplied(_:from:)` (what an apply took from the winners) and
/// `absorbUnsaved(in:removed:unsaved:)` (what of it could not be saved, but is in memory):
/// removals are forgotten, hand edits noted, and each book's place on the
/// reading list kept as its order key. The values cannot be set from outside,
/// so a caller cannot keep one wrongly. A baseline is saved and read as
/// itself (`Codable`), but without what is in memory alone (`saved`).
struct SyncProjection: Equatable, Sendable {
    /// In a baseline, the number of the library.json it was saved beside (B120, `Library.IndexNumber`). It has no key, so
    /// it never leaves this device.
    var indexNumber: Int64?
    /// In a baseline, whether the folders' listening options have been recorded with it (FU140). Before that they traveled
    /// nowhere, so what they were is no choice made now.
    var hasFolderOptions = false
    /// Each key's value. A book's place on the reading list is its order, a
    /// whole number, in the projection of a library, and its order key, a
    /// string, in a baseline; `SyncMerge.changes` knows both.
    private(set) var values: [SyncKey: JSONValue]
    /// The keys a person edited by hand (`HandEdits`).
    private(set) var byHand: Set<SyncKey>
    /// True for a projection made without the feeds (FR56), because the host
    /// had none to give (its feeds not loaded yet, or a host without feeds):
    /// it holds no `feed/` key, and `SyncMerge.changes` then reports no feed
    /// key at all, rather than every feed as removed. Never true in a baseline.
    private(set) var leavesFeedsAlone = false
    /// The lists of rules the projection was made from (FR117). It says nothing of any other list, and
    /// `SyncMerge.changes` then reports none of that one's keys. Always empty in a baseline.
    private(set) var ruleLists: Set<SyncRuleList> = []
    /// Never infer a removal or an edit from an incomplete list (B119).
    private(set) var leavesListAlone = false
    /// A saved book with unreadable fields is still present.
    fileprivate var unreadableBooks: Set<UUID> = []
    /// Missing from the projection because they did not read: a bookmark's
    /// location, or a place's own voice, speed, and pitch.
    fileprivate var unreadableMarks: Set<SyncKey> = []
    /// Evidence for removals only, never stored. Losing a download or dropping an item from
    /// the newest-N window must not say Mark as Unplayed or delete a bookmark. Each episode with its row's ID.
    fileprivate var episodeRows: [SyncEpisode: UUID] = [:]
    fileprivate var episodeRecords: [UUID: FeedRecord] = [:]
    /// The books whose saved places this projection leaves out (`leaveOut(placesOf:settingsOf:)`).
    fileprivate var booksWithoutPlaces: Set<UUID> = []
    /// Only the current library knows which files are protected.
    /// A saved baseline keeps the public values alone.
    private var protectedBooks: Set<UUID> = []
    /// What a later TextMouth left in the two lists of a saved baseline (`SyncOwnList`): nothing here compares it, and
    /// it is written back.
    private var laterValues: [JSONValue] = [], laterByHand: [JSONValue] = []

    /// Both, for the debug log.
    var laterItems: [JSONValue] { laterValues + laterByHand }

    /// What a baseline knows of one key: its value, nil for none, and whether a person made it.
    private struct Known: Equatable, Sendable {
        var value: JSONValue?
        var isByHand: Bool
    }
    /// What a merge that could not be saved brought to a baseline, until the library is looked at for it (`absorbUnsaved`).
    private var brought: [SyncKey: Known] = [:]
    /// What the next start still finds where the library is ahead of its files (`saved`, `SyncUnsavedRecords`).
    private var onDisk: [SyncKey: Known] = [:]

    /// A new baseline needs all three options to recognize its next
    /// record. Keep these local defaults out of registers and the outbox.
    mutating func seedUnreadableList(from projection: SyncProjection) {
        guard projection.leavesListAlone else { return }
        for (key, value) in projection.values {
            if case .readingListOption = key { values[key] = value }
        }
    }

    /// A projection holding nothing: the baseline of a library never recorded.
    init() {
        values = [:]
        byHand = []
    }

    /// Removing only the words beside a position is normally invisible
    /// to sync. Coauthors, series and narrator have no key once absent.
    /// Retire the former values in an existing store without inventing
    /// entries for a book that never had them, or changing a place's date.
    mutating func retirePrivateValues(from previous: Self, in changes: inout [SyncKey: JSONValue]) {
        for id in protectedBooks {
            let place = SyncKey.book(id, .position)
            if let safe = values[place], let held = previous.values[place], safe != held,
               SyncValueCoding.isSame(held, safe, for: place),
               let saved = SyncValueCoding.decode(ReadingPosition.self, from: held), !saved.hasUnreadableLocation {
                var publicPlace = saved
                publicPlace.omitWords()
                if publicPlace != saved { changes[place] = safe }
            }
            // Clear each detail in its own wire format. Keep its priority
            // or an earlier hand edit wins.
            for detail in BookSharedValues.details {
                let key = SyncKey.bookValue(id, name: detail.name)
                guard let old = previous.values[key], old != detail.clearedDetail else { continue }
                changes[key] = detail.clearedDetail
                if previous.byHand.contains(key) { byHand.insert(key) }
            }
        }
    }

    /// A projection of `values`, for `of(_:contents:feeds:)` and for tests.
    fileprivate init(values: [SyncKey: JSONValue], byHand: Set<SyncKey>, leavesFeedsAlone: Bool = false) {
        self.values = values
        self.byHand = byHand
        self.leavesFeedsAlone = leavesFeedsAlone
    }

    /// Even an empty library records all three options. A backup can
    /// save a content key before the first library record, or after a
    /// baseline went missing. Such a file cannot date library edits.
    var hasLibraryRecord: Bool {
        values[.readingListOption(.continuation)]?.stringValue != nil
            && values[.readingListOption(.skipsFinished)] != nil
            && values[.readingListOption(.removesFinished)] != nil
    }

    /// Leaves out what would mean something else in the files that the other devices have of a book, where those are of the
    /// other kind, text or audio, than its row here (B250). No change of it is then reported, nor its lack.
    /// - Parameters:
    ///   - replaced: The books whose own files here, of the other kind, have yet to go up, as after Replace Existing put a
    ///     narrated EPUB in the place of its text. Their places wait for the new file, and so do their voice, speed, and
    ///     pitch.
    ///   - awaited: The books whose new version from another device is of the other kind than the files here. A place in a
    ///     text goes out all the same: its words lead to it in a recording (`SyncApplication.placesInWords`). So does each
    ///     bookmark, for its name.
    mutating func leaveOut(placesOf replaced: Set<UUID>, settingsOf awaited: Set<UUID>) {
        guard !replaced.isEmpty || !awaited.isEmpty else { return }
        booksWithoutPlaces = replaced
        values = values.keepingEntries { key, value in
            guard key.isSavedPlace || key.isVoiceSetting, let book = key.bookID else { return true }
            if replaced.contains(book) { return false }
            guard awaited.contains(book) else { return true }
            if case .book(_, .position) = key { return SyncValueCoding.isPlaceInText(value, for: key) }
            return key.isSavedPlace
        }
    }

    /// Takes what `row`, whose files a sync has just turned from a text into a recording or back, holds now of the voice,
    /// speed, and pitch (`Book.takeFiles`), and of the places without words, for no person changed them. The next merge
    /// then gives it the store's. A place in the text is still to go out, by its words, and so is a bookmark that the
    /// store lacks, as `isKnown` tells.
    mutating func absorbTurned(_ row: Book, isKnown: (SyncKey) -> Bool) {
        var library = Library()
        library.books = [row]
        for (key, value) in SyncProjection.of(library, contents: [:]).values where key.isSavedPlace || key.isVoiceSetting {
            if case .bookmark = key, !isKnown(key) { continue }
            if !SyncValueCoding.isPlaceInText(value, for: key) { values[key] = value }
        }
    }

    /// Whether `key` is that of a voice, speed, and pitch some place has of its own (FR23), and this library has the
    /// place without them: they are off, or were lost. A feed or a folder that is gone takes them with it, and a
    /// projection without the feeds or the reading list, or with settings it can't read, says nothing of them.
    fileprivate func holdsPlaceWithout(_ key: SyncKey) -> Bool {
        guard SyncPlaybackValues.kind(of: key) != nil, values[key] == nil, !unreadableMarks.contains(key) else { return false }
        return key.rowPresence.map { values[$0] != nil } ?? !leavesListAlone
    }

    /// Forgets which books the reading list held, for a list that says
    /// nothing of them (`SyncEngine.record`).
    mutating func forgetReadingList() {
        values = values.keepingEntries { key, _ in
            if case .readingList = key { return false }
            return true
        }
    }

    /// Forgets what the list of rules `list` held, for a list that says nothing of it (`SyncEngine.record`).
    mutating func forgetRules(of list: SyncRuleList) {
        values = values.keepingEntries { key, _ in key.ruleList != list }
    }

    /// A book backup can save its manifest independently of a library
    /// record. Keep those versions when rebuilding an incomplete baseline.
    mutating func keepOnlyContent() {
        values = values.keepingEntries { key, _ in
            if case .book(_, .content) = key { return true }
            return false
        }
        byHand.removeAll()
    }

    // MARK: Keeping a baseline

    /// Takes `entries`, which this device just stamped and recorded, into the
    /// baseline: each key's value, whether a person made it, and, for a
    /// removal mark, the removal. A removed book or folder takes all its
    /// keys with it.
    ///
    /// Where a merge brought them (`ofAMerge`), a row keeps its note that a person typed a value here, whatever value it has
    /// now. Forgotten, the next record would send a value nobody typed as one typed now, over what was typed elsewhere since.
    mutating func absorb(_ entries: [SyncEntry], ofAMerge: Bool = false) {
        for entry in entries {
            let keepsNote = ofAMerge && byHand.contains(entry.key)
            absorb(entry)
            if keepsNote { byHand.insert(entry.key) }
        }
    }

    /// Takes the winning entries of `keys` from `winners`, which an apply
    /// has just put in the library (`SyncApplication.appliedKeys`, or what
    /// the host's `applySync` returned). A key with no winner is left alone.
    ///
    /// `own` gives what the library holds where that is not the winner's value (`SyncApplication.ownValues`), and
    /// the baseline takes that instead. With the winner's, the next record would find this device's value
    /// different and send it as a change made here, stamped then: over what another device has chosen since, and
    /// late enough to bring back a book deleted there.
    mutating func absorbApplied(_ keys: Set<SyncKey>, from winners: SyncRegisters, own: [SyncKey: JSONValue] = [:]) {
        let landed = keys.compactMap { key -> SyncEntry? in
            guard var entry = winners.entries[key] else { return nil }
            if let value = own[key] { entry.value = value }
            return entry
        }
        // Remember the companion of a received bookmark just as we do
        // for one made here. Its wire value alone cannot identify the file.
        for entry in landed {
            if let key = entry.key.audioPlaceKey, let mark = winners.entries[key], mark.stamp <= entry.stamp {
                absorb(mark)
            }
        }
        // Removal marks last: a removed book or folder takes all its keys with it, its place on the list too.
        absorb(landed.filter { !$0.key.marksRemoval($0.value) }, ofAMerge: true)
        for entry in landed where entry.key.marksRemoval(entry.value) { absorb(entry) }
        // What a new row holds under a key whose winner could not land.
        for (key, value) in own where !keys.contains(key) { values[key] = value }
    }

    /// Notes what a merge brought under `keys`, which did not land, mostly because the library or a feed's record could not
    /// be saved. The library can have it all the same, in memory: the next record looks (`absorbUnsaved(in:removed:unsaved:)`).
    /// A list of rules never has, as it is written before it is used, and while it is being edited no look could tell.
    mutating func noteUnsaved(_ keys: Set<SyncKey>, from winners: SyncRegisters, own: [SyncKey: JSONValue] = [:]) {
        guard !keys.isEmpty else { return }
        var merged = self
        merged.absorbApplied(keys, from: winners, own: own)
        for key in Set(values.keys).union(merged.values.keys) where key.ruleList == nil && merged[key] != self[key] {
            brought[key] = merged[key]
        }
    }

    /// Takes what a merge brought that could not be saved, as far as the library, `now`, doesn't say otherwise. So it is no
    /// change made here, whatever the other devices say by the time it is saved, and the listener's change of it is one
    /// (B379). What `now` has otherwise never reached the library, or the listener has changed it already.
    /// - Parameters:
    ///   - removed: The books the listener removed here. One that the merge brought had reached the library.
    ///   - unsaved: What still can't be saved.
    /// - Returns: Whether the file of this baseline has to be written again.
    mutating func absorbUnsaved(in now: SyncProjection, removed: Set<UUID>, unsaved: SyncUnsavedRecords) -> Bool {
        let behind = onDisk.count
        noteSaved(besides: unsaved)
        guard !brought.isEmpty else { return onDisk.count != behind }
        var others = Set(SyncMerge.changes(from: taking(brought), to: now, atLaunch: false).keys)
        others.subtract(removed.map { .book($0, .presence) })
        others.subtract(unsaved.deletedFeeds.map { .feed($0, .presence) })
        // A bookmark goes with the recording it is of, and the reading list goes whole: its keys only say what comes first.
        others.formUnion(others.compactMap(\.audioPlaceKey))
        let isOnList = { (key: SyncKey) in if case .readingList = key { true } else { false } }
        if others.contains(where: isOnList) { others.formUnion(brought.keys.filter(isOnList)) }
        for (key, known) in brought where !others.contains(key) {
            // Nothing counts of a row that is here, or gone, against the merge.
            if let row = key.rowPresence ?? key.subscription.map({ .feed($0, .presence) }), others.contains(row) { continue }
            keepOnDisk([key], of: unsaved)
            self[key] = known
        }
        brought = [:]
        return true
    }

    /// Notes what the next start finds under `keys`, which are about to change in this baseline, and beside its bookmarks,
    /// where `unsaved` has them.
    mutating func keepOnDisk(_ keys: some Sequence<SyncKey>, of unsaved: SyncUnsavedRecords) {
        guard unsaved != SyncUnsavedRecords() else { return }
        for key in keys {
            for held in [key, key.audioPlaceKey].compactMap({ $0 }) where onDisk[held] == nil && unsaved.holds(held) {
                onDisk[held] = self[held]
            }
        }
    }

    /// Notes that the files have all that the library holds, but for what `unsaved` has.
    mutating func noteSaved(besides unsaved: SyncUnsavedRecords) {
        onDisk = onDisk.keepingEntries { unsaved.holds($0.key) }
    }

    /// This baseline as its file says it, which the next start holds against the library it finds: what is in memory alone
    /// is not in it. Taken for known there, its lack would be sent as the listener's change.
    var saved: SyncProjection {
        var saved = taking(onDisk)
        (saved.brought, saved.onDisk) = ([:], [:])
        return saved
    }

    /// This baseline with `others` in place of what it knows of their keys.
    private func taking(_ others: [SyncKey: Known]) -> SyncProjection {
        others.reduce(into: self) { $0[$1.key] = $1.value }
    }

    /// What this baseline knows of `key`.
    private subscript(key: SyncKey) -> Known {
        get { Known(value: values[key], isByHand: byHand.contains(key)) }
        set {
            values[key] = newValue.value
            if newValue.isByHand { byHand.insert(key) } else { byHand.remove(key) }
        }
    }

    /// Takes one entry, as `absorb(_:)` does.
    private mutating func absorb(_ entry: SyncEntry) {
        if entry.byHand { byHand.insert(entry.key) } else { byHand.remove(entry.key) }
        if entry.key.marksRemoval(entry.value) {
            forget(entry.key)
        } else {
            values[entry.key] = entry.value
        }
    }

    /// A cut after a bookmark or a replacement can leave the time and
    /// date unchanged. Send the new file once so the other device won't
    /// later edit that time as if it still belonged to the old recording.
    fileprivate func changedRecording(of key: SyncKey, to value: JSONValue) -> Bool {
        guard key.isSavedPlace, let mark = value["audioPlace"], let file = mark["file"] else { return false }
        let previous = values[key]?["audioPlace"] ?? key.audioPlaceKey.flatMap { values[$0] }
        // Only a conversion has a text place to send with a first mark.
        guard let before = previous?["file"] else { return mark["text"] != nil }
        return previous?["at"] == mark["at"] && before != file
    }

    /// Forgets the key a removal mark is for, and, for a book or a folder, all its keys.
    fileprivate mutating func forget(_ key: SyncKey) {
        switch key {
        case .book(let id, .presence):
            for gone in values.keys.filter({ $0.bookID == id }) { values[gone] = nil; byHand.remove(gone) }
        case .folder(let id, .presence):
            for gone in values.keys.filter({ $0.folderID == id }) { values[gone] = nil; byHand.remove(gone) }
        case .feed(let id, .presence):
            for gone in values.keys.filter({ $0.subscription == id }) { values[gone] = nil; byHand.remove(gone) }
        default:
            values[key] = nil
            byHand.remove(key)
        }
    }

    // MARK: Saving a baseline

    /// How a baseline is written: its values and hand-edited keys as sorted lists, so the same
    /// baseline is always the same bytes.
    private struct Stored: Codable {
        struct Pair: Codable {
            var key: SyncKey
            var value: JSONValue
        }
        var values: SyncOwnList<Pair>
        var byHand: SyncOwnList<SyncKey>
        var indexNumber: Int64?
        var hasFolderOptions: Bool?
    }
}

extension SyncProjection: Codable {
    /// Reads a baseline written by `encode(to:)`.
    init(from decoder: Decoder) throws {
        let stored = try Stored(from: decoder)
        indexNumber = stored.indexNumber
        hasFolderOptions = stored.hasFolderOptions == true
        values = Dictionary(stored.values.known.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })
        byHand = Set(stored.byHand.known)
        laterValues = stored.values.later
        laterByHand = stored.byHand.later
    }

    /// Writes the baseline in a fixed order.
    func encode(to encoder: Encoder) throws {
        let pairs = values.sorted(byKey: \.key).map { Stored.Pair(key: $0.key, value: $0.key.wireValue($0.value)) }
        let stored = Stored(
            values: SyncOwnList(known: pairs, later: laterValues),
            byHand: SyncOwnList(known: byHand.sorted(byKey: { $0 }), later: laterByHand),
            indexNumber: indexNumber, hasFolderOptions: hasFolderOptions ? true : nil
        )
        try stored.encode(to: encoder)
    }
}

extension SyncProjection {
    /// The projection of `library`: a key for each value the sync keeps.
    /// - Parameters:
    ///   - contents: the uploaded content of the books that have any; a book
    ///     without it has no `content` key yet.
    ///   - feeds: the subscriptions (FR56), or nil when the host has none to give yet (its feed
    ///     store not loaded): the projection then holds no feed key and leaves the feeds alone.
    ///   - rules: the lists of rules that can be read now (FR117); it leaves any other list alone.
    ///   - feedRecords: the local played and deleted dates, read with the subscriptions.
    /// - Note: A book's place on the reading list is its order, a whole number.
    ///   Feed items stay off the shared reading list and out of book backups.
    static func of(
        _ library: Library, contents: [UUID: SyncContent], feeds: [Feed]? = nil, rules: [SyncRules] = [],
        feedRecords: [UUID: FeedRecord] = [:]
    ) -> SyncProjection {
        guard library.home == .shared else { return SyncProjection() }
        var values: [SyncKey: JSONValue] = [:]
        var byHand = Set<SyncKey>()
        let index = SyncFolderIndex(library.folders)

        var unreadableMarks = Set<SyncKey>()
        // Folders: that they exist, their names, and their parents.
        for folder in library.folders {
            values[.folder(folder.id, .presence)] = .bool(true)
            values[.folder(folder.id, .name)] = .string(folder.name)
            values[.folder(folder.id, .parent)] = SyncValueCoding.id(index.id(atPath: folder.parentPath))
            // Its listening options (FU140), only those it has of its own.
            values.merge(SyncFolderOptions.values(of: folder), uniquingKeysWith: { _, own in own })
            unreadableMarks.formUnion(SyncFolderOptions.unreadableKeys(of: folder))
        }

        // Books, their fields, and their bookmarks. A feed item is no book of the library's own.
        var bookIDs = Set<UUID>()
        var protectedBooks = Set<UUID>()
        for source in library.books where source.belongsToSharedLibrary && !source.isFeedItem {
            // Never upload the old row's anchors or an unsealed note
            // while an incoming book is waiting for its first unlock.
            let protected = source.isProtectedForDisplay
            if protected { protectedBooks.insert(source.id) }
            let book = protected ? source.withoutPrivateDetails() : source
            bookIDs.insert(book.id)
            values[.book(book.id, .presence)] = .bool(true)
            if let content = contents[book.id] {
                values[.book(book.id, .content)] = SyncValueCoding.json(content)
            }
            // A path that names no folder says nothing of where the book is. A folder deleted on another device goes at
            // once, while a book of it that is open here stays until its reader closes: "at the top level" would be
            // sent as a move, made after the deletion, which brings the book back on every device.
            let folder = index.id(atPath: book.folderPath)
            if folder != nil || book.folderPath.isEmpty { values[.book(book.id, .folder)] = SyncValueCoding.id(folder) }
            for field in SyncBookValues.rowFields where SyncBookValues.canSync(field, in: book) {
                // Retire the previous address instead of omitting its key.
                values[.book(book.id, field)] = protected && field == .source
                    ? .null : SyncBookValues.projectedValue(of: field, in: book)
                // The details a person edited by hand outrank any other change to them.
                if let edited = SyncBookValues.metadataField(of: field), book.handEdits?.contains(edited) == true {
                    byHand.insert(.book(book.id, field))
                }
            }
            // The shared values (FU25): a key only for a choice or a detail the book holds.
            for shared in BookSharedValues.all where SyncBookValues.canSync(shared, in: book) {
                // Only send ISBN edits. An edition's own ISBN could give
                // false duplicate matches on a different device. The live
                // row still needs to see it while merging the first edit.
                if shared.detail == .isbn, !book.fieldsEditedByHand.contains(.isbn) { continue }
                guard let value = shared.value(book) else { continue }
                let key = SyncKey.bookValue(book.id, name: shared.name)
                values[key] = value
                if let detail = shared.detail, book.fieldsEditedByHand.contains(detail) { byHand.insert(key) }
            }
            for bookmark in book.bookmarks {
                let key = SyncKey.bookmark(book: book.id, id: bookmark.id)
                if !bookmark.hasUnreadableLocation && !(protected && bookmark.needsSealing) {
                    values[key] = SyncValueCoding.json(SyncBookmarkValue(bookmark))
                } else {
                    unreadableMarks.insert(key)
                }
            }
        }

        // The voice, speed, and pitch that a folder or the reading list has of its own (FR23).
        var places = library.folders.map { (PlaybackPlace.folder($0.id), $0.playbackScope) }
        places.append((.readingList, library.readingList.playbackScope))
        for (place, scope) in places {
            values.merge(SyncPlaybackValues.values(of: scope, at: place), uniquingKeysWith: { _, own in own })
            unreadableMarks.formUnion(SyncPlaybackValues.unreadableKeys(of: scope, at: place))
        }

        // The reading list: each book's order, and the list's options.
        for (order, id) in library.readingList.bookIDs.enumerated() where bookIDs.contains(id) {
            values[.readingList(book: id)] = .integer(Int64(order))
        }
        values[.readingListOption(.continuation)] = .string(library.readingList.continuation.rawValue)
        values[.readingListOption(.skipsFinished)] = .bool(library.readingList.skipsFinished)
        values[.readingListOption(.removesFinished)] = .bool(library.readingList.removesFinished)

        // The feeds: what a person decided of each, never what a refresh read (FR56).
        if let feeds {
            values.merge(SyncFeedValues.values(of: feeds), uniquingKeysWith: { _, feed in feed })
            for feed in feeds { unreadableMarks.formUnion(SyncPlaybackValues.unreadableKeys(of: feed.playbackScope, at: .feed(feed.id))) }
            // Receipts can only be added. They carry no playback state or titles.
            for feed in feeds {
                guard let items = feed.seenItemDigests else { continue }
                let address = feed.receiptAddress
                for item in items { values[.feedSeen(address: address, item: item)] = .bool(true) }
            }
        }
        for list in rules { values.merge(list.values, uniquingKeysWith: { _, rule in rule }) }
        var result = SyncProjection(values: values, byHand: byHand, leavesFeedsAlone: feeds == nil)
        result.ruleLists = Set(rules.map(\.list))
        result.leavesListAlone = !library.readingList.unreadable.isEmpty
        result.unreadableBooks = library.unreadableBookIDs
        result.unreadableMarks = unreadableMarks
        result.protectedBooks = protectedBooks
        if let feeds { result.projectEpisodes(in: library, feeds: feeds, records: feedRecords) }
        return result
    }

    /// Only a listener's state travels. A feed book can be in either index, and a played or
    /// deleted item need never have had a book here. The record keeps its first identity.
    private mutating func projectEpisodes(in library: Library, feeds: [Feed], records: [UUID: FeedRecord]) {
        let known = Set(feeds.map(\.id))
        for feedID in known {
            guard let record = records[feedID] else { continue }
            episodeRecords[feedID] = record
            for item in record.items where item.deletedDate != nil || item.playedDate != nil {
                let episode = SyncEpisode(feedID: feedID, itemID: item.id)
                if let deleted = item.deletedDate {
                    values[.feedItem(episode, .deleted)] = SyncValueCoding.json(date: deleted)
                } else if let played = item.playedDate {
                    values[.feedItem(episode, .played)] = SyncValueCoding.json(date: played)
                }
            }
        }
        for row in [library.books, library.feedShelf.rows].joined() where row.belongsToSharedLibrary {
            guard let link = row.feedLink, known.contains(link.feedID),
                  !library.feedShelf.indexesLeftAlone.contains(link.feedID) else { continue }
            let episode = SyncEpisode(feedID: link.feedID, itemID: link.itemID)
            guard episodeRows[episode] == nil else { continue }
            episodeRows[episode] = row.id
            if let place = row.readingPosition, !place.hasUnreadableLocation {
                values[.feedItem(episode, .position)] = SyncValueCoding.json(place)
            }
            for mark in row.bookmarks {
                let key = SyncKey.feedBookmark(episode, id: mark.id)
                if mark.hasUnreadableLocation { unreadableMarks.insert(key) }
                else { values[key] = SyncValueCoding.json(SyncBookmarkValue(mark)) }
            }
        }
    }
}

// MARK: - What this version can't read

/// The parts of a library that hold something this TextMouth can't read, as a later version writes it. Each such part is
/// kept as it is and syncs neither way, so that nothing of it is lost (B98), which the Sync section says (B134).
struct SyncUnreadableParts: Equatable, Sendable {
    /// The reading list, which stays out of the sync whole for one entry or option.
    var readingList = false
    /// A book, or a choice or bookmark of a book, a folder, or a feed: that one alone stays out.
    var others = false
}

extension SyncUnreadableParts {
    /// Looks through `library` and `feeds`, nil while the host has none to give.
    init(of library: Library, feeds: [Feed]?) {
        readingList = !library.readingList.unreadable.isEmpty || !SyncPlaybackValues.canSync(library.readingList.playbackScope)
        others = !library.unreadableRows.isEmpty
            || library.folders.contains { !SyncPlaybackValues.canSync($0.playbackScope) || !SyncFolderOptions.unreadableKeys(of: $0).isEmpty }
            || (feeds ?? []).contains { feed in SyncFeedField.allCases.contains { !SyncFeedValues.canSync($0, in: feed) } }
            || library.books.contains { !$0.isFeedItem && Self.holdsSome($0) }
    }

    /// Whether `book` holds a value or a bookmark that stays out of the sync.
    private static func holdsSome(_ book: Book) -> Bool {
        SyncBookValues.rowFields.contains { !SyncBookValues.canSync($0, in: book) }
            || BookSharedValues.all.contains { !SyncBookValues.canSync($0, in: book) }
            || book.bookmarks.contains(where: \.hasUnreadableLocation)
    }
}

// MARK: - After an episode was downloaded anew

extension SyncProjection {
    /// What the new rows of `episodes` bring that is no choice of the listener's. A download takes what the last merge left
    /// waiting for its episode (`FeedStore.waitingEpisodes`), and they can have gone on since in a row that is gone, as
    /// Move to Library takes it along. Theirs are only a place later than the one known and a bookmark nobody knows.
    func olderWaitingKeys(in changes: [SyncKey: JSONValue], rowsOf episodes: Set<SyncEpisode>, winners: [SyncKey: SyncEntry]) -> Set<SyncKey> {
        guard !episodes.isEmpty else { return [] }
        let place = { SyncValueCoding.decode(ReadingPosition.self, from: $0) }
        return Set(changes.filter { key, value in
            guard key.isSavedPlace, key.episode.map(episodes.contains) == true,
                  let known = values[key] ?? winners[key]?.value else { return false }
            return !key.isPosition || place(value)?.isSavedLater(than: place(known)) != true
        }.keys)
    }
}

// MARK: - After the library's index was lost

extension SyncProjection {
    /// A package used in a rebuild can predate the library's last
    /// checkpoint. Follow Book.readingState(standingAgainst:) for the
    /// places and settings it carries. Last opened and played have their own dates.
    /// A bookmark of such a package that was deleted since (`winners` holds
    /// its removal) is as old, though this baseline has forgotten it.
    func olderReadingKeys(in changes: [SyncKey: JSONValue], now: SyncProjection, winners: SyncRegisters) -> Set<SyncKey> {
        var older = Set<UUID>()
        var olderEpisodes = Set<SyncEpisode>()
        var held = Set<SyncKey>()
        for (key, value) in changes {
            // A never-opened episode projects no position key, so the
            // position comparison below cannot see this older package.
            if case .feedBookmark(let episode, _) = key {
                let position = SyncKey.feedItem(episode, .position)
                if values[position] != nil, now.values[position] == nil { olderEpisodes.insert(episode) }
            }
            guard let previous = values[key] else { continue }
            switch key {
            case .book(_, .position), .feedItem(_, .position):
                if let saved = SyncValueCoding.decode(ReadingPosition.self, from: previous),
                   saved.isSavedLater(than: SyncValueCoding.decode(ReadingPosition.self, from: value)) {
                    if let id = key.bookID { older.insert(id) }
                    if let episode = key.episode { olderEpisodes.insert(episode) }
                }
            case .book(_, .lastOpened), .feedItem(_, .played):
                if let saved = SyncValueCoding.date(from: previous),
                   saved > (SyncValueCoding.date(from: value) ?? .distantPast) {
                    held.insert(key)
                }
            default: break
            }
        }
        guard !older.isEmpty || !olderEpisodes.isEmpty else { return held }
        for key in changes.keys {
            if let episode = key.episode, olderEpisodes.contains(episode), key.isSavedPlace,
               values[key] != nil || winners.entries[key]?.value == .null {
                held.insert(key)
            }
            guard let id = key.bookID, older.contains(id), values[key] != nil || winners.entries[key]?.value == .null else { continue }
            switch key {
            case .bookmark, .book(_, .position), .book(_, .skippedHeadings),
                 .book(_, .voice), .book(_, .rate), .book(_, .pitch),
                 .book(_, .skipForward), .book(_, .skipBackward), .book(_, .endOfBook):
                held.insert(key)
            default: break
            }
        }
        return held
    }

    /// If the index and baseline both failed, the registers still know
    /// folder IDs and list keys. Use them only to rebuild the arrangement,
    /// never as evidence that the library applied other devices' edits.
    /// An option no entry names was never changed from what every library
    /// starts with. Nil before the first record, when there is no entry.
    static func arrangement(from registers: SyncRegisters) -> SyncProjection? {
        guard !registers.entries.isEmpty else { return nil }
        var arrangement = SyncProjection.of(Library(), contents: [:])
        for (key, entry) in registers.entries {
            switch key {
            case .readingList, .readingListOption, .folder(_, .speechPlayback), .folder(_, .audioPlayback): arrangement.absorb(entry)
            case _ where key.isFolderOption: arrangement.absorb(entry)
            default: break
            }
        }
        // Resolve folds and removals with the original stamps before
        // keeping the live tree. No book rows or manifests are copied.
        let plan = SyncFolderPlan(library: Library(), entries: registers.entries)
        var tree = Library()
        tree.folders = plan.folders
        let folders = SyncProjection.of(tree, contents: [:])
        arrangement.values.merge(folders.values) { recorded, _ in recorded }
        return arrangement
    }

    /// `library`, whose rows were just made again from the books' own files because its index was lost (B98),
    /// with what this baseline remembers of it and no book's file holds: each folder's ID, by its path, with its own
    /// voice, speed, and pitch (FR23) and listening options (FU140), and, when `readingList` is true, the reading list's
    /// books, their order, and its options.
    ///
    /// Without it the loss would travel. The next record measures the library against this baseline, so a list
    /// that came back empty is the removal of every book on it, and a folder that came back under a new ID is a
    /// move of every book in it, all stamped now: every device would lose its list, and a book that another
    /// device moved or deleted meanwhile would be moved back, or come back.
    ///
    /// A folder or a book this baseline holds and `library` lacks is not added here: it was missing at launch, so
    /// its removal is never recorded (`SyncLaunchHold`), and the next apply brings it back with its files.
    func restoringArrangement(of library: Library, readingList: Bool) -> Library {
        var restored = library
        // The folders' paths by the merge's own rules, which leave no two folders at one path.
        let pathByID = SyncFolderPlan(library: Library(), entries: entries { $0.folderID != nil }).pathByID
        let idByPath = pathByID.dictionaryKeepingFirst { ($0.value, $0.key) }
        // An ID that a row has already is never given to a second one.
        var used = Set(library.folders.map(\.id))
        restored.folders = library.folders.map { folder in
            guard let id = idByPath[folder.fullPath], used.insert(id).inserted else { return folder }
            var row = folder.withID(id)
            row.playbackScope = SyncPlaybackValues.scope(of: .folder(id), in: values)
            SyncFolderOptions.restore(&row, from: values)
            return row
        }
        guard readingList else { return restored }
        // The list as the merge makes it from its keys alone.
        let listed = SyncRegisters(entries: entries { key in
            switch key {
            case .readingList, .readingListOption: return true
            default: return false
            }
        })
        restored.readingList = SyncMerge.apply(listed, to: restored, voices: nil).library.readingList
        return restored
    }

    /// `copy`, an older library.json whose books were read again from their packages (B120), with the folders and the
    /// Reading List of this baseline. What `copy` has of those and this baseline doesn't was removed since. What doesn't
    /// sync stays, as a feed's items on the list and the sort settings, which go along with a folder's new name.
    func restoringArrangement(ofOlder copy: Library) -> Library {
        let isArranged = { (key: SyncKey) in
            switch key {
            case .readingList, .readingListOption: true
            default: key.folderID != nil
            }
        }
        var record = self
        for key in Self.of(copy, contents: [:]).values.keys where isArranged(key) && values[key] == nil {
            // A baseline of before the folders' listening options traveled says nothing of them: the copy's stay.
            if knowsFolderOptions || !key.isFolderOption { record.values[key] = .null }
        }
        var restored = SyncMerge.apply(SyncRegisters(entries: record.entries(where: isArranged)), to: copy, voices: nil).library
        // The merge moves the books of a folder that has another name now. These lie there already.
        restored.books = copy.books
        // Entries without a date give way to an option that a folder has of its own, and here the record is the newer.
        for index in restored.folders.indices { SyncFolderOptions.restore(&restored.folders[index], from: record.values) }
        return restored
    }

    /// The values whose keys `isIncluded` picks, in the form the merge reads: entries older than any other.
    private func entries(where isIncluded: (SyncKey) -> Bool) -> [SyncKey: SyncEntry] {
        var picked: [SyncKey: SyncEntry] = [:]
        for (key, value) in values where isIncluded(key) {
            picked[key] = SyncEntry(
                key: key, value: value, stamp: SyncStamp(wall: 0, counter: 0, device: ""), byHand: byHand.contains(key)
            )
        }
        return picked
    }
}

// MARK: - Comparing values

extension SyncValueCoding {
    /// `value` as `changes` and the applier compare it: without what TextMouth
    /// rewrites without the person moving anything. A place is its chapter, offset,
    /// and date; a bookmark and a skipped heading are without their anchors (the words
    /// around them, which a reader gives a place it opens and a launch gives every
    /// place), and a skipped heading without the length a reader measured (FU143); and a
    /// place's heading index and global offset are left out.
    static func comparable(_ value: JSONValue, for key: SyncKey) -> JSONValue {
        switch key {
        case .book(_, .position), .feedItem(_, .position):
            guard case .object(let members) = value else { return value }
            return .object(members.keepingEntries { ["chapterIndex", "characterOffset", "lastUpdated"].contains($0.key) })
        case .bookmark, .feedBookmark:
            guard case .object(var members) = key.wireValue(value) else { return value }
            members["anchor"] = nil
            return .object(members)
        case .book(_, .skippedHeadings):
            guard case .object(var members) = value else { return value }
            for list in ["skipped", "waiting"] {
                guard case .array(let items)? = members[list] else { continue }
                members[list] = .array(items.map { item in
                    guard case .object(var skip) = item else { return item }
                    skip["anchor"] = nil
                    skip["length"] = nil
                    skip["atSavedPlace"] = nil
                    return .object(skip)
                })
            }
            return .object(members)
        case .feed(_, let field):
            // A feed's setting through its own type, so a field a later TextMouth added is no change (V04).
            return SyncFeedValues.comparable(value, of: field)
        case .folder(_, .speechPlayback), .readingListOption(.speechPlayback):
            return SyncPlaybackValues.comparable(value, for: .speech)
        case .folder(_, .audioPlayback), .readingListOption(.audioPlayback):
            return SyncPlaybackValues.comparable(value, for: .audio)
        case .bookValue(_, let name):
            // A shared value without what each device decides for itself (FU25).
            return BookSharedValues.named(name)?.comparable(value) ?? value
        case .rule:
            // A rule without the name of the one it replaced, which no list holds (FR117).
            return value["rule"] ?? .null
        default:
            return value
        }
    }

    /// Whether `left` and `right` are one value of `key`, as `comparable(_:for:)` reads them.
    ///
    /// A place with its words is one value wherever its numbers put it (B197). Each device counts them in its own
    /// version of the book's text, and moves its places by their words when that text changes. So a reading is told by
    /// its date, and a bookmark by its label and its date. No device then sends its own numbers as a change, which
    /// another would answer with its own in turn, and a merge leaves a row the numbers of its own text. The headings a
    /// book skips are told by their words in the same way (B211, `SyncSkippedHeadingsValue.skipsTheSame(as:)`).
    static func isSame(_ left: JSONValue, _ right: JSONValue, for key: SyncKey) -> Bool {
        if left == right { return true }
        let one = comparable(left, for: key), other = comparable(right, for: key)
        if one == other { return true }
        if case .book(_, .skippedHeadings) = key {
            guard let mine = decode(SyncSkippedHeadingsValue.self, from: left),
                  let theirs = decode(SyncSkippedHeadingsValue.self, from: right) else { return false }
            return mine.skipsTheSame(as: theirs)
        }
        guard isPlaceWithWords(left, for: key), isPlaceWithWords(right, for: key) else { return false }
        return withoutNumbers(one) == withoutNumbers(other)
    }

    /// Whether `value`, a bookmark, is `held` with other numbers and nothing else changed; or, a list of skipped headings,
    /// names in a recording the ones that `held` names in the text it was made from.
    static func isMovedAlone(_ value: JSONValue, from held: JSONValue, for key: SyncKey) -> Bool {
        switch key {
        case .bookmark, .feedBookmark:
            guard case .object = value, case .object = held else { return false }
            return withoutNumbers(comparable(value, for: key)) == withoutNumbers(comparable(held, for: key))
        case .book(_, .skippedHeadings):
            guard isPlaceInText(held, for: key), !isPlaceInText(value, for: key),
                  let mine = decode(SyncSkippedHeadingsValue.self, from: value),
                  let theirs = decode(SyncSkippedHeadingsValue.self, from: held) else { return false }
            return mine.labels == theirs.labels
        default: return false
        }
    }

    /// Whether what is saved under `key` can move without a person's choice: the cases of `isMovedAlone`.
    static func canMove(_ key: SyncKey) -> Bool {
        switch key {
        case .bookmark, .feedBookmark, .book(_, .skippedHeadings): true
        default: false
        }
    }

    /// Whether the files that `content`, a book's content as its entry holds it, is about are audio; nil for a format this
    /// TextMouth doesn't know.
    static func isAudio(content: JSONValue) -> Bool? {
        content["format"]?.stringValue.flatMap(BookFormat.init(rawValue:))?.isAudio
    }

    /// Whether `value`, saved in a book under `key`, is a place in a text, which it has the words around (B250). A place in a
    /// recording has none (P08), save a skipped heading that waits there for its words to come back.
    static func isPlaceInText(_ value: JSONValue, for key: SyncKey) -> Bool {
        guard case .book(_, .skippedHeadings) = key else { return isPlaceWithWords(value, for: key) }
        guard case .array(let skips)? = value["skipped"] else { return false }
        return skips.contains { $0["anchor"].map { $0 != .null } ?? false }
    }

    /// Whether `value` is a reading position or a bookmark that holds the words around it.
    private static func isPlaceWithWords(_ value: JSONValue, for key: SyncKey) -> Bool {
        switch key {
        case .book(_, .position), .feedItem(_, .position), .bookmark, .feedBookmark: value["anchor"].map { $0 != .null } ?? false
        default: false
        }
    }

    /// `place`, a reading position's or a bookmark's value, without the numbers that say where it is in one text.
    private static func withoutNumbers(_ place: JSONValue) -> JSONValue {
        guard case .object(var members) = place else { return place }
        members["chapterIndex"] = nil
        members["characterOffset"] = nil
        return .object(members)
    }
}

// MARK: - What was missing at launch

/// The books and folders that were missing when TextMouth started, which the
/// sync puts back and never reports as removed (rule R7: a removal crosses
/// only when a person made it in a running TextMouth).
///
/// One value for each run of the app, not saved. At the first record after
/// launch it learns which book and folder keys the baseline holds that the
/// library lacks; those stay held, however many records are made, until the
/// first apply after launch has had its chance to put them back (the books
/// whose content is in the store come back). Then `settle` forgets the ones
/// still missing, silently. A book a person removes in the running app is
/// not held: it was in the library when the app started.
///
/// The voice, speed, and pitch that a feed, a folder, or the reading list had
/// of its own (FR23) are held the same way. A listener who went back to an
/// older TextMouth for a while finds a feed without them, since that version
/// writes the feed's record without what it doesn't know. Reported, that loss
/// would switch them off on every device.
struct SyncLaunchHold: Sendable {
    /// The keys held back: the presence keys of books, folders, and feeds missing at launch, and the keys of a
    /// place's own voice, speed, and pitch, and missing episode bookmarks and played marks.
    private(set) var held: Set<SyncKey> = []
    /// Whether the launch has been looked at.
    private(set) var hasObserved = false
    /// Whether the feeds have been looked at (FR56). The host gives them only once its feed
    /// store has loaded, which may be after the first record, so they are looked at, held,
    /// and settled on their own: at the first record and the first settle that have them.
    private(set) var hasObservedFeeds = false
    /// Whether the feeds' hold has ended.
    private var hasSettledFeeds = false
    /// The row of each episode when it was last looked at (`observeLaunch`).
    private var episodeRows: [SyncEpisode: UUID] = [:]
    /// The episodes whose row is a new one since the look before, as a download makes it.
    private(set) var newEpisodeRows: Set<SyncEpisode> = []

    init() {}

    /// Looks at the library as it stands at launch: the first call holds what of the library
    /// the baseline has and `now` lacks, and the first call whose `now` has the feeds holds what
    /// is missing of them the same way. Later calls let go of what is there again: once a person
    /// has made it, or it was put back, its loss is a person's. They hold nothing more, but for an
    /// episode whose row is gone, as Move to Library takes it, or is a new one. The feed store gives
    /// a new download what the last merge left waiting for it, and that is nothing where the episode
    /// had a row by then: no person took the bookmarks that the new row lacks.
    /// - Returns: Whether something of such an episode is held, which the next merge puts in its
    ///   new row or leaves waiting for one.
    @discardableResult
    mutating func observeLaunch(baseline: SyncProjection, now: SyncProjection) -> Bool {
        held = held.filter { now.values[$0] == nil }
        let observesFeeds = !hasObservedFeeds && !now.leavesFeedsAlone
        let rows = now.leavesFeedsAlone ? episodeRows : now.episodeRows
        let parted = Set(episodeRows.filter { rows[$0.key] != $0.value }.keys)
        newEpisodeRows = observesFeeds ? [] : Set(rows.filter { episodeRows[$0.key] != $0.value }.keys)
        episodeRows = rows
        let left: [SyncKey] = parted.isEmpty ? [] : baseline.values.compactMap { key, value in
            value != .null && key.isSavedPlace && now.values[key] == nil && key.episode.map(parted.contains) == true ? key : nil
        }
        held.formUnion(left)
        guard !hasObserved || observesFeeds else { return !left.isEmpty }
        let observesLibrary = !hasObserved
        hasObserved = true
        if observesFeeds { hasObservedFeeds = true }
        held.formUnion(baseline.values.keys.filter { key in
            guard now.values[key] == nil, key.subscription == nil ? observesLibrary : observesFeeds else { return false }
            switch key {
            case .book(_, .presence), .folder(_, .presence), .feed(_, .presence): return true
            // A first listing or a rebuilt package may precede the waiting registers.
            case .feedBookmark, .feedItem(_, .played): return true
            default: return now.holdsPlaceWithout(key)
            }
        })
        return !left.isEmpty
    }

    /// A rebuilt episode can still lack both marks when the first merge
    /// cannot save a feed or move a folder. Release each only on success.
    mutating func appliedEpisodes(_ keys: Set<SyncKey>) {
        held = held.filter { $0.episode == nil || !keys.contains($0) }
    }

    /// Ends the hold after the first apply after launch: a held key that is still missing from
    /// `now` is dropped from `baseline`, so it is neither put back nor reported as removed.
    /// The feeds' keys wait for a settle whose `now` has the feeds and follows their observing.
    mutating func settle(baseline: inout SyncProjection, now: SyncProjection, preserving: Set<UUID> = []) {
        let settlesFeeds = hasObservedFeeds && !now.leavesFeedsAlone
        for key in held {
            if key.episode != nil { continue }
            let isFeed = key.subscription != nil
            if isFeed && !settlesFeeds { continue }
            // A held request still needs its baseline at confirmation.
            if now.values[key] == nil, key.bookID.map(preserving.contains) != true { baseline.forget(key) }
            held.remove(key)
        }
        if settlesFeeds { hasSettledFeeds = true }
    }

    /// Whether the feeds' hold has yet to end (FR56): the host asks for another settle after
    /// an apply that had the feeds.
    var awaitsFeeds: Bool { !hasSettledFeeds }
}

// MARK: - What changed

extension SyncMerge {
    /// Which of `changes`, the differences of `library` from its baseline, a merge made and no person: the merge put
    /// them in the library, and then the baseline never took them, as TextMouth stopped before that (a merge can wait
    /// for minutes while books download) or the library was saved only later. They belong in the baseline and are sent to
    /// nobody. Sent, they would be dated now, so they would win over what another device has changed since, and undo
    /// a deletion made there.
    ///
    /// The merge made of `library` again tells them apart: whatever it leaves as it is, it can have put there.
    /// - Parameters:
    ///   - isByHand: whether a person has edited the value under a key by hand since the baseline.
    ///   - isNewRow: whether a key is about a row that the store has and the baseline doesn't. What such a row lacks is
    ///     what could not land: a voice this device doesn't have, a folder that has yet to arrive.
    /// - Returns: what the baseline is to take. Where the library's reading list is the store's, that is the store's
    ///   order key of each of its books, so a book added since is placed among those.
    static func changesOfAMerge(
        among changes: [SyncKey: JSONValue], in library: Library, feeds: [Feed]?, rules: SyncRuleFiles, held: [UUID: SyncContent],
        winners: SyncRegisters, isByHand: (SyncKey) -> Bool, isNewRow: (SyncKey) -> Bool
    ) -> [SyncEntry] {
        guard !changes.isEmpty, !winners.entries.isEmpty else { return [] }
        // Every voice counts as there: one that isn't is found by the row that lacks it.
        let again = apply(winners, to: library, feeds: feeds, rules: rules, voices: nil, held: held)
        let shared = SyncFeedAliases(winners).sharing(winners, with: Set((feeds ?? []).map(\.id)))
        var made: [SyncEntry] = changes.compactMap { key, value in
            guard var entry = shared.entries[key], entry.byHand || !isByHand(key) else { return nil }
            if case .readingList = key { return nil }
            let isMade = key.marksRemoval(value)
                ? key.marksRemoval(entry.value)
                : (value == .null && isNewRow(key))
                    || (again.appliedKeys.contains(key) && SyncValueCoding.isSame(value, again.ownValues[key] ?? entry.value, for: key))
            entry.value = value
            return isMade ? entry : nil
        }
        if again.library.readingList.bookIDs == library.readingList.bookIDs {
            made += winners.entries.values.filter { entry in
                if case .readingList = entry.key { return again.appliedKeys.contains(entry.key) }
                return false
            }
        }
        return made
    }

    /// The keys whose values differ between `baseline` (the library as last
    /// recorded or applied) and `now`, with the value each has now: the
    /// entries to stamp. A book or folder gone from `now` is a `.null`
    /// presence, and so is a bookmark or a place on the reading list; the
    /// other keys of a vanished book are not reported.
    ///
    /// - Parameter atLaunch: true to report no removal of a book or folder at all, for a caller that
    ///   has only this one call to make (rule R7). A running app uses `changes(from:to:hold:)`.
    /// - Note: The reading list is compared by order: `baseline` holds each
    ///   book's order key, `now` its place in the list, and only a book that
    ///   was moved or added is given a key (`SyncOrderKey.assign`). A place
    ///   or bookmark that differs only in its anchor is no change, nor is
    ///   one with words that differs only in its numbers (B197), nor a list
    ///   of skipped headings that names the same ones (B211).
    static func changes(from baseline: SyncProjection, to now: SyncProjection, atLaunch: Bool) -> [SyncKey: JSONValue] {
        changes(from: baseline, to: now, reportsRemovalOfBooksAndFolders: !atLaunch, holding: [])
    }

    /// The changes as `changes(from:to:atLaunch:)` finds them, except that the keys `hold` holds
    /// are not reported as removed, whatever record this is.
    static func changes(from baseline: SyncProjection, to now: SyncProjection, hold: SyncLaunchHold) -> [SyncKey: JSONValue] {
        changes(from: baseline, to: now, reportsRemovalOfBooksAndFolders: true, holding: hold.held)
    }

    /// The one implementation of both forms.
    private static func changes(
        from baseline: SyncProjection, to now: SyncProjection,
        reportsRemovalOfBooksAndFolders reportsRemoval: Bool, holding held: Set<SyncKey>
    ) -> [SyncKey: JSONValue] {
        var changes: [SyncKey: JSONValue] = [:]

        // Values that are new or different, and details a person has newly edited by hand.
        for (key, value) in now.values {
            if case .readingList = key { continue }
            if now.leavesListAlone, case .readingListOption = key { continue }
            let known = baseline.values[key]
            let differs = known.map { !SyncValueCoding.isSame($0, value, for: key) } ?? true
            if differs || baseline.changedRecording(of: key, to: value) || (now.byHand.contains(key) && !baseline.byHand.contains(key)) {
                changes[key] = value
            }
        }

        // Check the local catalogue only when a played date went missing. Most
        // records need never hash the identities of thousands of untouched items.
        var unplayed: [UUID: Set<SyncEpisode>] = [:]
        for (key, stored) in baseline.values where now.values[key] == nil {
            if now.unreadableMarks.contains(key) { continue }
            if let book = key.bookID, now.unreadableBooks.contains(book) { continue }
            if key.isSavedPlace, let book = key.bookID, now.booksWithoutPlaces.contains(book) { continue }
            // A removal already in the baseline is not reported again.
            if stored == .null, key.marksRemoval(.null) { continue }
            switch key {
            case .feed(_, .presence):
                // A projection without the feeds says nothing of them (FR56); a feed missing at launch is put back.
                if reportsRemoval && !now.leavesFeedsAlone && !held.contains(key) { changes[key] = .null }
            case .book(_, .presence), .folder(_, .presence):
                // A book or folder missing at launch is put back, not removed.
                if reportsRemoval && !held.contains(key) { changes[key] = .null }
            case .bookmark(let book, _):
                // A vanished book takes its bookmarks with it.
                if now.values[.book(book, .presence)] != nil { changes[key] = .null }
            case .feedBookmark(let episode, _):
                if reportsRemoval && !held.contains(key) && now.episodeRows[episode] != nil { changes[key] = .null }
            case .feedItem(let episode, .played):
                guard reportsRemoval && !held.contains(key) else { continue }
                let id = episode.feedID
                if unplayed[id] == nil, let record = now.episodeRecords[id] {
                    unplayed[id] = Set(record.items.lazy.filter { $0.playedDate == nil && $0.deletedDate == nil }
                        .map { SyncEpisode(feedID: id, itemID: $0.id) })
                }
                if unplayed[id]?.contains(episode) == true { changes[key] = .null }
            case .readingList:
                // Membership and order are compared together below.
                break
            case .rule(let list, _), .ruleOrder(let list), .ruleEdition(let list):
                // The list holds here what it holds before anyone changes it (FR117).
                let untouched = SyncRules.untouched(key)
                if now.ruleLists.contains(list), !SyncValueCoding.isSame(stored, untouched, for: key) { changes[key] = untouched }
            case .folder(let id, _) where key.isFolderOption:
                // A listening option is as in Settings again (FU140). At a launch, too: it was set back just before
                // TextMouth ended. An index made again has had its options back before (`restoringArrangement(of:)`).
                if stored != .null, now.values[.folder(id, .presence)] != nil { changes[key] = .null }
            case _ where stored != .null && now.holdsPlaceWithout(key):
                // A place's own voice, speed, and pitch were switched off (FR23), unless they were missing at launch.
                if reportsRemoval && !held.contains(key) { changes[key] = .null }
            default:
                break
            }
        }

        if !now.leavesListAlone {
            changes.merge(readingListChanges(from: baseline, to: now), uniquingKeysWith: { _, new in new })
        }
        for list in now.ruleLists { SyncRules.nameReplaced(in: &changes, of: list, from: baseline.values, to: now.values) }
        return changes
    }

    /// The reading list's changes: a key for each book added or moved, and a
    /// removal mark for each book that left the list.
    private static func readingListChanges(from baseline: SyncProjection, to now: SyncProjection) -> [SyncKey: JSONValue] {
        var changes: [SyncKey: JSONValue] = [:]
        var baselineKeys: [UUID: String] = [:]
        for (key, value) in baseline.values {
            if case .readingList(let book) = key, let order = value.stringValue { baselineKeys[book] = order }
        }
        // The list as it stands now, in order.
        let order: [UUID] = now.values.compactMap { key, value -> (UUID, Int64)? in
            if case .readingList(let book) = key, case .integer(let place) = value { return (book, place) }
            return nil
        }
        .sortedStably { ($0.1, $0.0.uuidString) < ($1.1, $1.0.uuidString) }
        .map(\.0)

        for (book, key) in SyncOrderKey.assign(order: order, existing: baselineKeys) {
            changes[.readingList(book: book)] = .string(key)
        }
        // A book that left the list, while it is still in the library.
        let listed = Set(order)
        for book in baselineKeys.keys where !listed.contains(book) && now.values[.book(book, .presence)] != nil {
            changes[.readingList(book: book)] = .null
        }
        return changes
    }

    /// The stamp of a change that this device records. Most get the time of the record.
    ///
    /// A change of what this device had from another whose clock is more than a day ahead, which this one's doesn't follow
    /// (`SyncClock.observe`), comes right after that. By the time alone it would be the older of the two, and the next
    /// merge would undo it. Where the entry can also move by itself, the change comes after what other devices only moved
    /// of it (`SyncStamp.nextChoice`). Nothing else has that gap: a book's removal comes right after all that was known of
    /// the book, and would lose to its mere opening elsewhere, made before it (B278).
    ///
    /// A book's place is stamped with when the listener was there, not when it is recorded, which can be a day later
    /// (B109). So a place recorded late loses to where they went on since on another device.
    ///
    /// Where the store's place under the key has a later stamp already, that alone says little: an older TextMouth
    /// stamps a place as it records it, and two devices' clocks can differ. The new place then comes right after it,
    /// and wins, unless the listener left it for the store's: this device had not heard of the store's place, and
    /// that one's own date is the later.
    ///
    /// A bookmark that only moved, as an audiobook's does with its sound when the audio is edited, is as old as the
    /// listener's last change to it (B212). It comes right after the store's entry of it, so a removal or a new name
    /// from another device since wins over the move, and a store that this device had not heard of keeps its own. So does
    /// a list of skipped headings that went over to a recording of the text (B250).
    /// - Parameters:
    ///   - previous: the entry the store holds under the key.
    ///   - held: the value this device's library held until this change, nil for none.
    ///   - recorded: the stamp of an entry made now.
    static func checkpointStamp(
        for key: SyncKey, value: JSONValue, previous: SyncEntry?, held: JSONValue?, recorded: SyncStamp, now: Date
    ) -> SyncStamp {
        // Whether this device's library held the store's value until this change, or lacked what the store has as removed.
        let wasHere = previous.map { entry in held.map { SyncValueCoding.isSame($0, entry.value, for: key) } ?? (entry.value == .null) } ?? false
        let saved = joiningStamp(for: key, value: value, device: recorded.device, now: now)
        if let previous, let held, SyncValueCoding.isMovedAlone(value, from: held, for: key) {
            return wasHere ? previous.stamp.next(by: recorded.device) : saved
        }
        guard key.isPosition, value != .null, saved.wall > 0 else {
            guard wasHere, let previous else { return recorded }
            let device = recorded.device
            return max(recorded, SyncValueCoding.canMove(key) ? previous.stamp.nextChoice(by: device) : previous.stamp.next(by: device))
        }
        guard let previous, previous.stamp.wall >= saved.wall else { return saved }
        if !wasHere, let date = previous.value["lastUpdated"].flatMap({ SyncValueCoding.date(from: $0) }),
           SyncClock.milliseconds(of: date) > saved.wall { return saved }
        return previous.stamp.next(by: recorded.device)
    }

    // MARK: The stamp of a joining device

    /// The stamp for an entry of a device's first record in a store (a library that joins, or is
    /// restored or copied, already holding books): the value's own date where it has one, a
    /// place's `lastUpdated`, a bookmark's date, or when a book was last opened; otherwise the
    /// lowest stamp. So what the device brings never outranks what is already in the store,
    /// and still wins where nothing competes.
    /// A date after `now` counts as `now`: a place dated in the future (a clock that was ahead)
    /// must not get a stamp that `SyncClock.observe` then refuses as too far ahead.
    static func joiningStamp(for key: SyncKey, value: JSONValue, device: String, now: Date = Date()) -> SyncStamp {
        let dated: JSONValue?
        switch key {
        case .book(_, .position), .feedItem(_, .position): dated = value["lastUpdated"]
        case .bookmark, .feedBookmark: dated = value["dateCreated"]
        case .book(_, .lastOpened), .feedItem(_, .played), .feedItem(_, .deleted): dated = value
        default: dated = nil
        }
        let milliseconds = dated.flatMap { SyncValueCoding.date(from: $0) }.map { SyncClock.milliseconds(of: $0) } ?? 0
        return SyncStamp(wall: min(max(0, milliseconds), SyncClock.milliseconds(of: now)), counter: 0, device: device)
    }
}
