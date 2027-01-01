import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Loops Kept in One Copy (TL125)
//
// Each generic function here is one copy of a standard library loop for the
// whole app, as in StableSort. A row costs several times as much as in a
// copy made for its kind, which a small list never shows. What goes through
// a whole library as its rows are shown or moved, or through every clip of
// a recording, keeps the plain call.

extension Sequence {
    /// What `transform` makes of each pair, in order, up to the end of the
    /// shorter sequence.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func mapPairs<Other: Sequence, Value>(
        with other: Other, _ transform: ((Element, Other.Element)) throws -> Value
    ) rethrows -> [Value] {
        try zip(self, other).map(transform)
    }

    /// The rows by key. Where a damaged library or sync file holds an ID or
    /// a path twice, the first counts, as in a search from the start.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func dictionaryKeepingFirst<Key: Hashable, Value>(_ pair: (Element) -> (Key, Value)) -> [Key: Value] {
        Dictionary(map(pair), uniquingKeysWith: { first, _ in first })
    }

    /// The rows of each key, in their own order.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func grouped<Key: Hashable>(by key: (Element) -> Key) -> [Key: [Element]] {
        Dictionary(grouping: self, by: key)
    }
}

extension Array where Element: Identifiable {
    /// Folders or bookmarks by ID, the first of two that share one.
    var firstByID: [Element.ID: Element] {
        dictionaryKeepingFirst { ($0.id, $0) }
    }
}

extension Array where Element == Book {
    /// The books by ID, the first of two that share one, in a copy of its
    /// own: the lists index a whole library with it on the main thread.
    var firstByID: [UUID: Book] {
        Dictionary(map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

extension Dictionary {
    /// The entries for which `matches` is true.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func keepingEntries(where matches: (Element) -> Bool) -> Self {
        filter(matches)
    }
}

/// Per-folder sort configuration. Stored in library.json keyed by folder
/// path, or by a category's reserved key (see `LibraryLocation`). A window
/// shows it through `LibrarySortState`, which applies the rule for manual
/// order (TODO A06).
struct FolderSortSetting: Codable, Equatable {
    /// The field the books are sorted by. Choosing one clears
    /// `unknownSortField`: a field the user picks replaces any a newer
    /// TextMouth saved.
    var sortField: LibrarySortField {
        didSet { unknownSortField = nil }
    }
    /// The direction of `sortField`. Manual order has no direction, so a
    /// setting whose field is manual ignores this value.
    var sortAscending: Bool
    /// The direction (true for ascending) the location last showed each of
    /// its other fields in, so choosing one again shows it the same way.
    /// Settings saved before TODO A06 have none, and an empty one is not
    /// written, so they read and write exactly as before.
    var rememberedDirections: [LibrarySortField: Bool]
    /// The name of the sort field a newer TextMouth saved that this one does
    /// not know (V03), kept exactly as read so the next save writes it back.
    /// The setting reads as `FolderSortSetting.defaultSort`'s field until a
    /// field is chosen (`sortField`'s `didSet` clears this). Only a decoded
    /// setting holds one; every initializer leaves it nil.
    private var unknownSortField: String?
    /// Future fields and malformed directions stay local to this setting.
    private var keptDirections = UnreadableFields()

    /// A setting that shows `sortField` in the given direction, remembering
    /// `rememberedDirections` for the other fields.
    init(
        sortField: LibrarySortField,
        sortAscending: Bool,
        rememberedDirections: [LibrarySortField: Bool] = [:]
    ) {
        self.sortField = sortField
        self.sortAscending = sortAscending
        self.rememberedDirections = rememberedDirections
    }

    /// Default sort: title ascending
    static let defaultSort = FolderSortSetting(sortField: .title, sortAscending: true)

    /// Default sort for the Recent category: last opened descending (newest first)
    static let recentDefault = FolderSortSetting(sortField: .lastOpened, sortAscending: false)

    /// Default sort for the Unopened category: date added descending (newest
    /// first), since no unopened book has a last-opened date to sort by.
    static let unopenedDefault = FolderSortSetting(sortField: .dateAdded, sortAscending: false)

    /// The one order of the Reading List (FR09): the list's own, which the
    /// user arranges, shown as manual order, which has no direction. The
    /// list never sorts by it; it shows its books as the list holds them.
    static let readingListOrder = FolderSortSetting(sortField: .manual, sortAscending: true)

    /// The setting in the one form a location shows it: manual order is
    /// ascending, because it has no direction, and no direction is
    /// remembered for the field shown or for manual order.
    var normalized: FolderSortSetting {
        FolderSortSetting(
            sortField: sortField,
            sortAscending: sortField.hasDirection ? sortAscending : true,
            rememberedDirections: rememberedDirections.keepingEntries { field, _ in
                field != sortField && field.hasDirection
            }
        )
    }

    // MARK: Coding

    private enum CodingKeys: String, CodingKey {
        case sortField, sortAscending, rememberedDirections
    }

    /// Reads a saved setting. Remembered directions are only a convenience,
    /// so a field this version does not know, or a value it cannot read, is
    /// skipped instead of failing the whole library index. The setting's own
    /// field, if this version does not know it, is read as the default field
    /// and kept to be written back (`unknownSortField`).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A field this TextMouth does not know is not an error (V03): the
        // setting reads as the default field and keeps the name to write back.
        // (Assigning inside an initializer does not run `sortField`'s didSet.)
        let savedField = try container.decode(String.self, forKey: .sortField)
        if let known = LibrarySortField(rawValue: savedField) {
            sortField = known
            unknownSortField = nil
        } else {
            sortField = Self.defaultSort.sortField
            unknownSortField = savedField
        }
        sortAscending = try container.decode(Bool.self, forKey: .sortAscending)
        rememberedDirections = [:]
        if let saved = try? container.decode([String: JSONValue].self, forKey: .rememberedDirections) {
            for (name, value) in saved {
                if let field = LibrarySortField(rawValue: name), case .bool(let ascending) = value {
                    rememberedDirections[field] = ascending
                } else {
                    keptDirections.fields[name] = value
                }
            }
        } else if container.contains(.rememberedDirections) {
            keptDirections.whole = try container.decode(JSONValue.self, forKey: .rememberedDirections)
        }
    }

    /// Writes the setting with remembered directions keyed by field name,
    /// and leaves them out when there are none.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(unknownSortField ?? sortField.rawValue, forKey: .sortField)
        try container.encode(sortAscending, forKey: .sortAscending)
        if let whole = keptDirections.whole {
            try container.encode(whole, forKey: .rememberedDirections)
        } else if !keptDirections.fields.isEmpty {
            var saved = keptDirections.fields
            for (field, flag) in rememberedDirections { saved[field.rawValue] = .bool(flag) }
            try container.encode(saved, forKey: .rememberedDirections)
        } else if !rememberedDirections.isEmpty {
            let byName = Dictionary(
                uniqueKeysWithValues: rememberedDirections.map { ($0.key.rawValue, $0.value) }
            )
            try container.encode(byName, forKey: .rememberedDirections)
        }
    }
}

/// What `Library.mergeEquivalentFolders` changed, for logging and for
/// persisting the package records of books that moved.
struct EquivalentFolderRepair: Equatable {
    /// A duplicate folder row folded into the earlier equivalent folder.
    struct Merge: Equatable {
        let duplicatePath: String
        let survivingPath: String
    }

    /// Duplicate rows removed, parents before children.
    var merges: [Merge] = []
    /// Books whose folder path moved onto a surviving folder's spelling.
    var relocatedBookIDs: [UUID] = []
    /// Whether any folder, book, or sort setting changed.
    var changedLibrary = false
}

/// A row of library.json this TextMouth could not read (V03): a book a later
/// TextMouth wrote, in a format or with fields this one does not know, or a
/// row damaged by hand. It is kept exactly as read, written back at every
/// save, and never shown, counted as a book, opened, or searched. Its
/// package is its own, which the walks of the packages respect.
struct UnreadableLibraryRow: Equatable, Sendable {
    /// The row as the file held it.
    let json: JSONValue

    /// The row's `id`, when it holds one that is a UUID.
    var id: UUID? {
        json["id"]?.stringValue.flatMap(UUID.init(uuidString:))
    }

    /// The name of the row's package folder, when the row names one.
    var tmbDirectoryName: String? {
        json["tmbDirectoryName"]?.stringValue
    }

    /// The library folder the row was filed in, when the row names one.
    var folderPath: String? {
        json["folderPath"]?.stringValue
    }

    /// Reads every remaining element of a `books` array from `container`: an
    /// element that decodes as a `Book` is a book, in order, and any other is
    /// kept as it was in `unreadable`, also in order. A failed decode does not
    /// move an unkeyed container on, so the same element is then read again
    /// as a `JSONValue`.
    ///
    /// Throws when an element cannot be read even as a `JSONValue` (one
    /// nested deeper than `JSONValue.maximumDepth`), as a library that cannot
    /// be read throws. A feed's index may read its rows this way later.
    static func decodeRows(
        from container: inout UnkeyedDecodingContainer
    ) throws -> (books: [Book], unreadable: [UnreadableLibraryRow]) {
        var books: [Book] = []
        var unreadable: [UnreadableLibraryRow] = []
        while !container.isAtEnd {
            if let book = try? container.decode(Book.self) {
                books.append(book)
            } else {
                unreadable.append(UnreadableLibraryRow(json: try container.decode(JSONValue.self)))
            }
        }
        return (books, unreadable)
    }
}

/// The packages that the kept rows of a library (`Library.unreadableRows`)
/// own (V03), and the one place that decides whether a package on disk is
/// one of them. Every walk of the packages (orphan adoption, with the startup
/// repair, Rebuild Directory, and Rebuild Library Index behind it) asks
/// `owns(folderPath:tmbDirectoryName:)` and leaves an owned package alone:
/// it is never adopted as a second book, made a row of, repaired, moved, or
/// deleted.
///
/// A kept row names its package by its `folderPath` and `tmbDirectoryName`
/// when both read, and by `tmbDirectoryName` alone, in any folder, when only
/// that reads (the folder may be the very field the row is unreadable for).
/// A row naming no package owns none. Names and folders are compared the way
/// the library compares folders on a volume that ignores case
/// (`FolderPathEquivalence.caseInsensitive`), and in precomposed form, as a
/// directory listing may spell them differently from the row. That can only
/// own more, never less, which is the safe way to be wrong.
struct KeptRowPackages: Equatable, Sendable {
    /// How names and folders are compared.
    private static let equivalence = FolderPathEquivalence.caseInsensitive

    /// Package names owned in one folder, by the folder's comparison key.
    private let namesByFolder: [String: Set<String>]
    /// Package names owned in any folder, by comparison key: those of rows
    /// that name no folder this TextMouth can read.
    private let namesInAnyFolder: Set<String>

    /// The packages `rows` own.
    init(_ rows: [UnreadableLibraryRow]) {
        var byFolder: [String: Set<String>] = [:]
        var inAnyFolder = Set<String>()
        for row in rows {
            // A row without a package name (a legacy row) owns no package.
            guard let name = row.tmbDirectoryName, !name.isEmpty else { continue }
            let nameKey = Self.equivalence.comparisonKey(for: name)
            if let folder = row.folderPath {
                byFolder[Self.equivalence.comparisonKey(for: folder), default: []].insert(nameKey)
            } else {
                inAnyFolder.insert(nameKey)
            }
        }
        namesByFolder = byFolder
        namesInAnyFolder = inAnyFolder
    }

    /// Whether no row owns a package.
    var isEmpty: Bool {
        namesByFolder.isEmpty && namesInAnyFolder.isEmpty
    }

    /// Whether a kept row owns a package named `tmbDirectoryName`, wherever
    /// it is: for a walk of a folder that is not a library folder, such as a
    /// feed's, where a package is placed by the folder, not by a row's
    /// `folderPath`.
    func owns(tmbDirectoryName: String) -> Bool {
        let nameKey = Self.equivalence.comparisonKey(for: tmbDirectoryName)
        return namesInAnyFolder.contains(nameKey) || namesByFolder.values.contains { $0.contains(nameKey) }
    }

    /// Whether the package named `tmbDirectoryName` in the library folder
    /// `folderPath` ("" for the top of the library) belongs to a kept row.
    func owns(folderPath: String, tmbDirectoryName: String) -> Bool {
        let nameKey = Self.equivalence.comparisonKey(for: tmbDirectoryName)
        if namesInAnyFolder.contains(nameKey) { return true }
        return namesByFolder[Self.equivalence.comparisonKey(for: folderPath)]?.contains(nameKey) ?? false
    }
}

/// A package as a row names it, without inspecting the disk. A removal
/// must also resolve aliases, and an edit must check the file inside it.
struct LibraryPackageKey: Hashable {
    let folder: String
    let name: String

    /// An episode's folder is outside the library. A legacy row without
    /// a package must never claim every book of its folder.
    init?(_ book: Book) {
        guard !book.isFeedItem, !book.tmbDirectoryName.isEmpty else { return nil }
        folder = book.folderPath
        name = book.tmbDirectoryName
    }
}

/// The library model: its books, folders, sort settings, reading list, feed
/// shelf, and the rows of library.json this TextMouth could not read, kept
/// as they are.
///
/// Its `==` is the one Swift synthesizes, which compares every stored field
/// (`books`, `folders`, `folderSortSettings`, `readingList`, `feedShelf`,
/// `unreadableRows`, and `unknownKeys`), each with its own `==`; a field added
/// later is compared too, or the build fails until it can be. Work that runs
/// off the main actor and then publishes a library it made from a snapshot
/// (`LibraryViewModel.library(after:current:)` and
/// `library(afterMoving:from:current:)`) asks this whether anything changed
/// meanwhile, so no change to any part is undone.
struct Library: Codable, Equatable, KeepsUnknownKeys {
    /// An empty private model must still be unable to replace the listener's index.
    private(set) var home: LibraryHome = .shared

    /// Whether the shared writer may have this library: not a private one, nor private rows alone, which would empty
    /// the listener's index. A private row that strayed among the listener's own never holds their save back, which they
    /// would not hear of. Every writer leaves such a row out (`libraryBooks`, `feedIndexRows`).
    var belongsToSharedLibrary: Bool {
        home == .shared && (books.isEmpty || books.contains { $0.belongsToSharedLibrary })
    }

    /// This library in the home of the model that takes it, whose reset to an empty one must not leave it.
    func inHome(_ owner: LibraryHome) -> Library {
        var library = self
        library.home = owner
        return library
    }

    /// The rows of the library model's books: every book of the library's
    /// own, and, while TextMouth runs, the rows of feed items whose files
    /// are here (FR11), which the library's lists and counts leave out
    /// (`libraryBooks`) and library.json never holds (`encode(to:)`).
    var books: [Book]
    var folders: [BookFolder]
    /// Per-folder sort settings keyed by folder path (empty string = root).
    /// Folders not in this dictionary use FolderSortSetting.defaultSort.
    var folderSortSettings: [String: FolderSortSetting]
    /// The reading list (FR09): books from anywhere in the library in the
    /// order the user arranged, with its options. Saved with the index.
    var readingList: ReadingList
    /// The feed items' rows held apart from `books`, and the feeds whose own
    /// indexes the library keeps (FR11). Never written to library.json: each
    /// feed's index holds its rows (`feedIndexRows`).
    var feedShelf: FeedShelf
    /// The rows of library.json this TextMouth could not read, in the order
    /// the file held them (V03). They are written back after the books at
    /// every save, and are never shown or counted. A library that replaces
    /// the one loaded carries these over.
    var unreadableRows: [UnreadableLibraryRow]
    /// The top-level sections of library.json that this TextMouth does not
    /// know (V04, `UnknownKeys`): what a later TextMouth keeps beside the
    /// books, folders, sort settings, and reading list, written back at
    /// every save exactly as it was. None in a library made here. A library
    /// that replaces the one loaded carries these over, as it carries
    /// `unreadableRows`.
    var unknownKeys = UnknownKeys()

    /// How many rows are kept unshown in all: those of library.json and
    /// those of the feeds' indexes (`FeedShelf.unreadableRows`).
    var unreadableRowCount: Int {
        unreadableRows.count + feedShelf.unreadableRowCount
    }

    /// Hidden rows in either index still own their IDs and places on
    /// the Reading List, even when their bookmarks are unreadable.
    var unreadableBookIDs: Set<UUID> {
        var ids = Set(unreadableRows.compactMap(\.id))
        for rows in feedShelf.unreadableRows.values {
            ids.formUnion(rows.compactMap(\.id))
        }
        return ids
    }

    /// The packages the kept rows of library.json own, which every walk of
    /// the library's packages leaves alone (`KeptRowPackages`).
    var keptRowPackages: KeptRowPackages {
        KeptRowPackages(unreadableRows)
    }

    /// The folder of each kept row of library.json (V03) filed in the folder
    /// at `path` or below it, one entry per row, as the row spells it:
    /// the books a newer TextMouth added there, which Delete Folder counts
    /// and keeps (stable020 review, finding 1). Folders are compared as
    /// `KeptRowPackages` compares them, without regard to case. A row whose
    /// folder does not read is in none.
    func keptRowFolders(inFolderTree path: String) -> [String] {
        unreadableRows.compactMap(\.folderPath).filter {
            FolderPathEquivalence.caseInsensitive.isPath($0, inSubtreeOf: path)
        }
    }

    /// A library of `books` and the rest. The shelf keeps the index of every
    /// feed whose rows are among `books` too, so a feed whose last row later
    /// leaves the library has its index written without it (FR11).
    init(
        books: [Book] = [],
        folders: [BookFolder] = [],
        folderSortSettings: [String: FolderSortSetting] = [:],
        readingList: ReadingList = ReadingList(),
        feedShelf: FeedShelf = FeedShelf(),
        unreadableRows: [UnreadableLibraryRow] = [],
        home: LibraryHome = .shared
    ) {
        // Private rows alone make a private library, which stays one without its last row. A stray one takes nobody along.
        self.home = home == .shared && books.allSatisfy { $0.home != .shared } ? books.first?.home ?? home : home
        self.books = books
        self.folders = folders
        self.folderSortSettings = folderSortSettings
        self.readingList = readingList
        self.feedShelf = feedShelf
        self.unreadableRows = unreadableRows
        for feedID in Set(books.compactMap { $0.feedLink?.feedID }) {
            self.feedShelf.keepIndex(of: feedID)
        }
    }

    // MARK: - Coding

    /// The keys of library.json. The feed shelf has none: it is never
    /// written there.
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case books, folders, folderSortSettings, readingList, indexNumber
    }

    /// The count of library.json's writes (B120), a member beside its sections. It belongs to a write, not to the
    /// library: a save changes nothing a reader edits. This device's sync record holds the number of the index it was
    /// made beside, so a copy put back from a backup is told by its smaller number, or by having none.
    enum IndexNumber {
        /// The member's name in a file. Inside a string its quotes would be escaped.
        private static let name = Data("\"\(CodingKeys.indexNumber.rawValue)\"".utf8)

        /// Even a damaged file at the integer limit must never wrap back to an older number or trap.
        static func next(after number: Int64) -> Int64 {
            number == .max ? .max : number + 1
        }

        /// `index`, encoded without a number, with `number` as its last member: a save encodes the library once.
        static func added(_ number: Int64, to index: Data) -> Data {
            index.dropLast() + Data(",".utf8) + name + Data(":\(number)}".utf8)
        }

        /// The number in `file`, a library.json or a sync record, and where its member stands; nil where there is none, or
        /// none that a write could have given.
        /// - Parameter order: Where to look first. An index has its number near the end, also where 0.6.11–0.6.17, which
        ///   pass it through, put it by the alphabet. A sync record has it near the start.
        static func find(in file: Data, _ order: Data.SearchOptions = .backwards) -> (number: Int64, member: Range<Data.Index>)? {
            guard let name = file.range(of: Self.name, options: order) else { return nil }
            let value = file[name.upperBound...].drop { ": ".utf8.contains($0) }.prefix { !",} \n".utf8.contains($0) }
            guard let number = Int64(String(decoding: value, as: UTF8.self)), number > 0 else { return nil }
            return (number, name.lowerBound..<value.endIndex)
        }

        /// `index` as the library was encoded for it, without the number and the comma before it.
        static func removed(from index: Data) -> Data {
            guard let member = find(in: index)?.member else { return index }
            return index[..<member.lowerBound].dropLast() + index[member.upperBound...]
        }
    }

    /// The place of library.json's books (FU132): after everything else but the file's number. A file that was cut off then
    /// still has what no book's record holds: the folders with the IDs that feeds and the sync know them by, the sort
    /// settings, the Reading List, and a later TextMouth's sections.
    enum BooksLast {
        /// The books' member up to its first row. Inside a string its quotes would be escaped.
        private static let opening = Data("\"\(CodingKeys.books.rawValue)\":[".utf8)

        /// `index`, a library encoded with its keys sorted, with the books moved behind the rest. `arrangement` is the same
        /// library encoded without books: the two differ in what its brackets hold and in nothing else. Without books, or
        /// should they differ elsewhere, `index` stays as it is, which every version reads just as well.
        static func moved(in index: Data, arrangement: Data) -> Data {
            let rows = zip(index, arrangement).prefix { $0 == $1 }.count
            let books = rows - opening.count, rest = arrangement.dropFirst(rows + 1)
            guard books > 0, index[books..<rows] == opening, rest.first == UInt8(ascii: ","), index.suffix(rest.count) == rest else {
                return index
            }
            return index[..<books] + rest.dropFirst().dropLast() + Data(",".utf8)
                + index[books..<(index.count - rest.count)] + Data("}".utf8)
        }

        /// What `file`, a library.json that can't be read as a whole, holds before its books, as JSON of its own. Nil for one
        /// that was cut off before them, and for one from before 0.6.22, whose books came first.
        static func arrangement(before file: Data) -> Data? {
            StoredKeyScan.comma(beforeMemberStartingWith: opening, in: file).map { file[..<$0] + Data("}".utf8) }
        }
    }

    /// The names of library.json's sections that this version knows. Not
    /// private: the salvage of an index that cannot be read as a whole
    /// keeps every other section too (`SalvagedLibraryArrangement`).
    static let knownKeyNames = CodingKeys.names

    /// What library.json holds, for the scan that says whether the file can
    /// hold unknown keys (`StoredKeyScan`): its sections, and of them the
    /// rows, the folders, and the reading list, which keep unknown keys.
    /// The sort settings keep none, and are not looked into.
    static let keySchema = StoredKeySchema(
        names: knownKeyNames,
        objects: [
            CodingKeys.books.stringValue: Book.keySchema,
            CodingKeys.folders.stringValue: BookFolder.keySchema,
            CodingKeys.readingList.stringValue: ReadingList.keySchema,
        ]
    )

    /// Backward-compatible decoding: folderSortSettings may be absent in
    /// older library.json files, and the reading list in any written before
    /// it existed (FR09). A reading list that cannot be read at all is left
    /// empty rather than making the whole index unreadable; its own reading
    /// already skips an entry it cannot read and keeps the rest.
    ///
    /// library.json holds only books of the library's own, so every row read
    /// from it is one, without a feed link, whatever a damaged or hand-edited
    /// file says (FR11): only a feed's own index makes a row a feed item's.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // One row at a time, so a row this version cannot read (a format a
        // later TextMouth added) is kept, not fatal (V03).
        var rows = try container.nestedUnkeyedContainer(forKey: .books)
        let decoded = try UnreadableLibraryRow.decodeRows(from: &rows)
        books = decoded.books.map { $0.placedInLibraryFolder() }
        unreadableRows = decoded.unreadable
        // Each folder and the reading list with the keys it does not know
        // (V04). A folder's sort setting keeps none: a change of sort makes
        // the setting anew (`LibrarySortState.setting`).
        folders = try container.decode([WithUnknownKeys<BookFolder>].self, forKey: .folders).map(\.value)
        folderSortSettings = try container.decodeIfPresent([String: FolderSortSetting].self, forKey: .folderSortSettings) ?? [:]
        if let list = try? container.decode(WithUnknownKeys<ReadingList>.self, forKey: .readingList) {
            readingList = list.value
        } else {
            readingList = ReadingList()
            // A pre-list index has no key. A present but unreadable list
            // belongs to its writer and must survive every save (B119).
            if container.contains(.readingList) {
                readingList.unreadable.whole = try container.decode(JSONValue.self, forKey: .readingList)
            }
        }
        feedShelf = FeedShelf()
        // Every other section is kept as it is, to be written back (V04).
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
    }

    /// Writes the library as library.json holds it: the books of the
    /// library's own, its folders, sort settings, and reading list, as the
    /// encoding it replaces wrote them, key for key. A feed item's row is
    /// never written here, wherever the library holds it (FR11): every
    /// writer of library.json (saves, checkpoints, the quit flush, retries,
    /// Rebuild Library Index, and the data-directory move) encodes a library
    /// this way, so none can.
    func encode(to encoder: Encoder) throws {
        guard LibraryHome.acceptsSharedWrite(belongsToSharedLibrary) else { throw CocoaError(.fileWriteNoPermission) }
        // A private row that strayed here is left out below. The log says that one came.
        _ = LibraryHome.acceptsSharedWrite(books.allSatisfy { $0.belongsToSharedLibrary })
        // The sections this version does not know first, so one of its own
        // always wins (V04); nothing at all for a library without any.
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        // The books, then the rows kept as they were read (V03). Without any
        // kept row this writes exactly what encoding the array wrote.
        var rows = container.nestedUnkeyedContainer(forKey: .books)
        for book in libraryBooks {
            try rows.encode(book)
        }
        for row in unreadableRows {
            try rows.encode(row.json)
        }
        try container.encode(folders.map(WithUnknownKeys.init), forKey: .folders)
        try container.encode(folderSortSettings, forKey: .folderSortSettings)
        try container.encode(WithUnknownKeys(readingList), forKey: .readingList)
    }

    // MARK: - Books and Feed Items (FR11)

    /// The books of the library's own: every row but a feed item's. The
    /// library's lists, counts, and maintenance read these; library.json
    /// holds exactly these.
    var libraryBooks: [Book] {
        home == .shared ? books.filter { $0.belongsToSharedLibrary && !$0.isFeedItem } : []
    }

    /// How many books the library counts: its own, never a feed's items.
    var libraryBookCount: Int {
        home == .shared ? books.reduce(0) { $1.isFeedItem || !$1.belongsToSharedLibrary ? $0 : $0 + 1 } : 0
    }

    /// Each book's place in `books`. A repeated ID keeps its first place,
    /// as a search from the start of the list would find it.
    var firstIndexByID: [UUID: Int] {
        Dictionary(books.indices.lazy.map { (books[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Takes only the new locations of the packages that moved. A move
    /// into a feed names it on the new row. Move to Library removes the
    /// link, so keep the old feed's index even when it will be written empty.
    /// Returning downloads of a gone feed leaves its index alone.
    mutating func adoptFileLocations(of rows: [Book], keepingFeedIndexes: Bool = true) {
        let positions = rows.count > 1 ? firstIndexByID : [:]
        for row in rows {
            let position = rows.count == 1 ? books.firstIndex { $0.id == row.id } : positions[row.id]
            guard let index = position else { continue }
            if keepingFeedIndexes, let feedID = row.feedLink?.feedID ?? books[index].feedLink?.feedID {
                feedShelf.keepIndex(of: feedID)
            }
            books[index].fileLocation = row.fileLocation
        }
    }

    /// Moves every feed item's row from `books` to the shelf (FR11), as the
    /// startup repair does before it reconciles the library's own books with
    /// the Library folder, which a feed item's package is never in.
    mutating func shelveFeedItems() {
        guard books.contains(where: \.isFeedItem) else { return }
        for row in books where row.isFeedItem {
            feedShelf.put(row)
        }
        books.removeAll(where: \.isFeedItem)
    }

    /// Runs `body` on this library with its feed items' rows set aside, and
    /// puts them back after it, as they were (FR11): for a pass that
    /// reconciles the library's own books with the Library folder, as
    /// Rebuild Directory does, which a feed item's package is never in.
    mutating func withFeedItemsSetAside<Result>(_ body: (inout Library) throws -> Result) rethrows -> Result {
        let feedItems = books.filter(\.isFeedItem)
        guard !feedItems.isEmpty else { return try body(&self) }
        books.removeAll(where: \.isFeedItem)
        defer { books.append(contentsOf: feedItems) }
        return try body(&self)
    }

    /// Each feed's rows as its own index keeps them: the feed items among
    /// `books`, then those on the shelf, by feed, and an empty list for each
    /// feed whose index the library keeps but which it holds no row of now,
    /// so that index is written empty. Every writer of a feed's index writes
    /// from this, so a feed whose index file is left alone
    /// (`FeedShelf.indexesLeftAlone`), such as one only in the cloud, is
    /// left out: its rows here stand in for an index this Mac did not read.
    var feedIndexRows: [UUID: [Book]] {
        var rows = Dictionary(uniqueKeysWithValues: feedShelf.indexedFeedIDs.map { ($0, [Book]()) })
        for book in books + feedShelf.rows where book.belongsToSharedLibrary {
            if let feedID = book.feedLink?.feedID {
                rows[feedID, default: []].append(book)
            }
        }
        for feedID in feedShelf.indexesLeftAlone {
            rows.removeValue(forKey: feedID)
        }
        return rows
    }

    // MARK: - Sort Settings

    /// Update the sort setting for a folder path.
    mutating func setSortSetting(_ setting: FolderSortSetting, for folderPath: String) {
        folderSortSettings[folderPath] = setting
    }

    /// Apply a sort setting to a folder and all its subfolders recursively.
    /// Every folder gets the setting in the form a location shows it
    /// (`normalized`), so each sorts, and switches fields, exactly as the
    /// folder does. For manual order that copies only the choice of manual
    /// order, never the order of the books: each folder holds different
    /// books and keeps its own order (TODO A06).
    mutating func applySortToSubfolders(_ setting: FolderSortSetting, from folderPath: String) {
        let applied = setting.normalized
        folderSortSettings[folderPath] = applied
        for folder in folders {
            let path = folder.fullPath
            // The root reaches every folder. The selected folder is set above.
            if folderPath.isEmpty || (Self.isPath(path, inTreeAt: folderPath) && path != folderPath) {
                folderSortSettings[path] = applied
            }
        }
    }

    // MARK: - Book Operations

    /// Adds a book and tells the caller whether it joined the library.
    /// Imports announce success only for a book the library accepted.
    @discardableResult
    mutating func addBook(_ book: Book) -> Bool {
        // Check for duplicate by MD5 hash among the library's own books: a
        // feed item may carry the same file as a book (FR11), as two shows
        // can carry one file.
        guard !books.contains(where: { !$0.isFeedItem && $0.md5Hash == book.md5Hash }) else { return false }
        books.append(book)
        return true
    }

    /// Takes the book `id` out of the library, and off the reading list
    /// (FR09): every removal of a book from the library, whether its package
    /// is deleted or kept, ends here or in `removeFolderAndContents(id:keepingFolders:)`. A
    /// feed item's row leaving keeps its feed's index, which the next save
    /// writes without it (FR11).
    mutating func removeBook(id: UUID) {
        for feedID in Set(books.filter { $0.id == id }.compactMap { $0.feedLink?.feedID }) {
            feedShelf.keepIndex(of: feedID)
        }
        books.removeAll { $0.id == id }
        readingList.remove([id])
    }

    mutating func moveBook(id: UUID, toFolder folderPath: String) {
        guard let index = books.firstIndex(where: { $0.id == id }) else { return }
        books[index].folderPath = folderPath
    }

    /// Saves `position` as the reading position of the book `bookID`, and,
    /// while `markingOpened`, dates the book's last opening now, as a
    /// reader's save does: the book a reader saves a place in is open.
    ///
    /// A place moved for a book nobody opened passes false, so the book's
    /// last-opened date stays the user's own: the one-time move of finished
    /// books to their ends (TODO P07) would otherwise have dated every book
    /// it moves as opened at the user's first launch, for good, and Recently
    /// Opened, the Last Opened sort, and Speak Info's "Last opened" would
    /// all have said so (REV14).
    ///
    /// A reader saves a place it makes anew each time, at every opening,
    /// closing, quit, and checkpoint, moved or not. When `position` is the
    /// place the row already holds, it takes the keys of that place that
    /// this TextMouth does not know, and its anchor takes the stored
    /// anchor's when its words are the same (V04,
    /// `ReadingPosition.keepingUnknownKeys(ofSamePlaceIn:)`): opening a book
    /// must not drop what a later TextMouth noted about a place that has
    /// not moved. A place that moved starts with none.
    mutating func updateReadingPosition(bookID: UUID, position: ReadingPosition, markingOpened: Bool = true) {
        guard let index = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[index].readingPosition = position.keepingUnknownKeys(ofSamePlaceIn: books[index].readingPosition)
        if markingOpened {
            books[index].lastOpened = Date()
        }
    }

    // MARK: - Bookmark Operations

    /// Adds a bookmark to the book `bookID` at `chapterIndex` and
    /// `characterOffset`, numbered after its others, with `label` and
    /// `anchor`, the words around its place (T06): nil for an audiobook's
    /// bookmark, whose place counts time, and for one made before the
    /// book's text loaded. `passage` is the one a narrator left out that
    /// such a place is in (FR113).
    mutating func addBookmark(
        bookID: UUID,
        chapterIndex: Int,
        characterOffset: Int,
        label: String = "",
        anchor: TextAnchor? = nil,
        audioPlace: AudioEditPlaces.Mark? = nil,
        passage: TranscriptPassageMark? = nil
    ) {
        guard let index = books.firstIndex(where: { $0.id == bookID }) else { return }
        let nextNumber = (books[index].bookmarks.map { $0.number }.max() ?? 0) + 1
        var bookmark = Bookmark(
            number: nextNumber,
            chapterIndex: chapterIndex,
            characterOffset: characterOffset,
            label: label,
            anchor: anchor
        )
        bookmark.audioPlace = audioPlace
        bookmark.passage = passage
        books[index].bookmarks.append(bookmark)
    }

    /// Gives `bookmark`, one of the book `bookID`, the note `label`.
    ///
    /// The note was written over a copy of the bookmark, and another device may have deleted it meanwhile. To save the
    /// note is to keep the bookmark (B214): it comes back as the copy has it, with the note, among the others by the order
    /// that a merge gives them.
    mutating func updateBookmarkLabel(bookID: UUID, bookmark: Bookmark, label: String) {
        guard let book = books.firstIndex(where: { $0.id == bookID }) else { return }
        if let held = books[book].bookmarks.firstIndex(where: { $0.id == bookmark.id }) {
            books[book].bookmarks[held].label = label
        } else {
            var kept = bookmark
            kept.label = label
            books[book].bookmarks.append(kept)
            books[book].bookmarks.numberByDate()
        }
    }

    mutating func removeBookmark(bookID: UUID, bookmarkID: UUID) {
        guard let bookIndex = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[bookIndex].bookmarks.removeAll { $0.id == bookmarkID }
        // Renumber bookmarks
        for i in books[bookIndex].bookmarks.indices {
            books[bookIndex].bookmarks[i].number = i + 1
        }
    }

    // MARK: - Folder Operations

    /// Validate one new folder before checking whether its name is taken.
    /// A caller walking an indexed path can supply the stored parent
    /// directly. Other callers resolve its spelling after validation.
    static func folderForCreation(
        name: String, parentPath: String, resolveParent: (String) -> String = { $0 }
    ) throws(FolderOperationConflict) -> BookFolder {
        guard let name = BookFolder.normalizedName(name) else { throw .invalidName }
        guard BookFolder.isValidLibraryPath(parentPath) else { throw .invalidPath(parentPath) }
        let folder = BookFolder(name: name, parentPath: resolveParent(parentPath))
        guard folder.depth <= BookFolder.maxDepth else { throw .tooDeep(folder.fullPath) }
        return folder
    }

    /// Creates a folder, or throws the conflict that prevents it. A parent
    /// path given in another spelling adopts the stored spelling of the
    /// existing folder it names, and a name equivalent to a folder already at
    /// that location is refused under the library volume's rule.
    @discardableResult
    mutating func createFolderThrowing(
        name: String,
        parentPath: String = "",
        equivalence: FolderPathEquivalence = .library
    ) throws(FolderOperationConflict) -> BookFolder {
        let folder = try Self.folderForCreation(name: name, parentPath: parentPath) {
            storedSpelling(of: $0, equivalence: equivalence)
        }
        if let existing = existingFolder(equivalentTo: folder.fullPath, equivalence: equivalence) {
            throw .nameInUse(proposedPath: folder.fullPath, existingPath: existing.fullPath)
        }
        folders.append(folder)
        return folder
    }

    /// Creates a folder, returning nil when `createFolderThrowing` refuses it.
    mutating func createFolder(
        name: String,
        parentPath: String = "",
        equivalence: FolderPathEquivalence = .library
    ) -> BookFolder? {
        try? createFolderThrowing(name: name, parentPath: parentPath, equivalence: equivalence)
    }

    /// Removes a folder and moves its books and subfolders, structure intact,
    /// into `destination` (empty for the library root), or throws the
    /// conflict that prevents it. Everything is validated before anything
    /// changes: the destination must be the root or an existing folder outside
    /// the removed subtree, no moved subfolder may land on a name already in
    /// use there or on another moved subfolder's name, and the moved subtree
    /// must stay within `BookFolder.maxDepth`. The removed folder's own name
    /// is free for its contents, because it disappears in the same edit.
    mutating func removeFolderThrowing(
        id: UUID,
        movingContentsTo destination: String = "",
        equivalence: FolderPathEquivalence = .library
    ) throws(FolderOperationConflict) {
        let (_, folder) = try editableFolder(id: id)
        guard BookFolder.isValidLibraryPath(destination) else { throw .invalidPath(destination) }

        // Resolve the destination to the stored spelling of the folder it names.
        let target: String
        if destination.isEmpty {
            target = ""
        } else if let existing = existingFolder(equivalentTo: destination, equivalence: equivalence) {
            target = existing.fullPath
        } else {
            throw .destinationNotFound(destination)
        }

        let subtree = FolderSubtree(rootPath: folder.fullPath, equivalence: equivalence)
        guard !subtree.contains(target) else {
            throw .destinationInsideFolder(folderPath: folder.fullPath, destinationPath: target)
        }
        try validateRelocation(of: subtree, to: target, vacating: folder.id)

        // The removed folder's own sort setting goes away; the settings of
        // its subfolders move with them.
        folderSortSettings = folderSortSettings.filter {
            !equivalence.areEquivalent($0.key, folder.fullPath)
        }

        // Books and subfolders keep their structure under the destination.
        relocate(subtree, to: target)

        // Remove only the folder itself (children have been reparented)
        folders.removeAll { $0.id == folder.id }
    }

    /// Removes a folder, moving its contents to `destination` (the library
    /// root by default). Returns false, changing nothing, when
    /// `removeFolderThrowing` refuses the edit.
    @discardableResult
    mutating func removeFolder(
        id: UUID,
        movingContentsTo destination: String = "",
        equivalence: FolderPathEquivalence = .library
    ) -> Bool {
        (try? removeFolderThrowing(id: id, movingContentsTo: destination, equivalence: equivalence)) != nil
    }

    /// Remove a folder and ALL its contents (books and subfolders) from the library model.
    /// The books are those of `booksInFolderTree(_:)`: a feed's items are
    /// never taken, being in no folder (FR11).
    /// The folders `keptFolders` names stay, with their sort settings: those
    /// that still hold a book a newer TextMouth added (V03, stable020
    /// review, finding 1), compared without regard to case, as the walk that
    /// found them on disk compares them
    /// (`FileImportService.removeLibraryFolder(at:folderPath:keepingPackagesOf:keptFolders:removeItem:)`).
    /// Does not touch disk — caller is responsible for deleting .tmb packages.
    mutating func removeFolderAndContents(id: UUID, keepingFolders keptFolders: [String] = []) -> [Book] {
        guard let folder = folders.first(where: { $0.id == id }) else { return [] }
        let folderPath = folder.fullPath

        // Collect books that will be removed, and take exactly those by ID so
        // the books returned and the books removed can never disagree.
        let removedBooks = booksInFolderTree(folderPath)
        let removedIDs = Set(removedBooks.map(\.id))

        // Remove those books, from the library and from the reading list (FR09)
        books.removeAll { removedIDs.contains($0.id) }
        readingList.remove(removedIDs)

        // A path in the tree goes unless a folder kept for its kept rows is it.
        let equivalence = FolderPathEquivalence.caseInsensitive
        let keptKeys = Set(keptFolders.map { equivalence.comparisonKey(for: $0) })
        let goes: (String) -> Bool = { path in
            Self.isPath(path, inTreeAt: folderPath) && !keptKeys.contains(equivalence.comparisonKey(for: path))
        }

        // Remove the folder and all subfolders, but those kept
        folders.removeAll { goes($0.fullPath) }

        // Clean up sort settings for the folders removed
        for key in folderSortSettings.keys where goes(key) {
            folderSortSettings.removeValue(forKey: key)
        }

        return removedBooks
    }

    /// Moves a folder under a new parent, carrying its subfolders, books, and
    /// sort settings along, or throws the conflict that prevents it: a
    /// destination inside the folder itself, a folder at the destination with
    /// an equivalent name, or a subtree that would exceed the depth limit.
    mutating func moveFolderThrowing(
        id: UUID,
        toParentPath newParent: String,
        equivalence: FolderPathEquivalence = .library
    ) throws(FolderOperationConflict) {
        guard BookFolder.isValidLibraryPath(newParent) else { throw .invalidPath(newParent) }
        let (index, folder) = try editableFolder(id: id)
        let parent = storedSpelling(of: newParent, equivalence: equivalence)
        guard !equivalence.areEquivalent(parent, folder.parentPath) else { throw .unchanged }

        let subtree = FolderSubtree(rootPath: folder.fullPath, equivalence: equivalence)
        guard !subtree.contains(parent) else {
            throw .destinationInsideFolder(folderPath: folder.fullPath, destinationPath: parent)
        }
        let newPath = BookFolder(name: folder.name, parentPath: parent).fullPath
        try validateRelocation(of: subtree, to: newPath, vacating: nil)

        // Carry descendants, books, and sort settings along, then reparent
        // the folder itself (its own parent lies outside the moved subtree).
        relocate(subtree, to: newPath)
        folders[index].parentPath = parent
    }

    /// Moves a folder, returning false when `moveFolderThrowing` refuses it.
    @discardableResult
    mutating func moveFolder(
        id: UUID,
        toParentPath newParent: String,
        equivalence: FolderPathEquivalence = .library
    ) -> Bool {
        (try? moveFolderThrowing(id: id, toParentPath: newParent, equivalence: equivalence)) != nil
    }

    /// Renames a folder, carrying its subfolders, books, and sort settings
    /// along, or throws the conflict that prevents it. A case-only or
    /// normalization-only change of the same folder is allowed: the new name
    /// only has to differ from every other folder at that location.
    mutating func renameFolderThrowing(
        id: UUID,
        to newName: String,
        equivalence: FolderPathEquivalence = .library
    ) throws(FolderOperationConflict) {
        guard let sanitized = BookFolder.normalizedName(newName) else { throw .invalidName }
        let (index, folder) = try editableFolder(id: id)
        // Compare exact spellings: turning a decomposed legacy name into its
        // composed form is a real rename, even though Swift's == calls the
        // two names equal.
        guard !BookFolder.spellingsMatch(sanitized, folder.name) else { throw .unchanged }

        let subtree = FolderSubtree(rootPath: folder.fullPath, equivalence: equivalence)
        let newPath = BookFolder(name: sanitized, parentPath: folder.parentPath).fullPath
        try validateRelocation(of: subtree, to: newPath, vacating: nil)

        // Carry descendants, books, and sort settings along, then rename the
        // folder itself.
        relocate(subtree, to: newPath)
        folders[index].name = sanitized
    }

    /// Renames a folder, returning false when `renameFolderThrowing` refuses it.
    @discardableResult
    mutating func renameFolder(
        id: UUID,
        to newName: String,
        equivalence: FolderPathEquivalence = .library
    ) -> Bool {
        (try? renameFolderThrowing(id: id, to: newName, equivalence: equivalence)) != nil
    }

    /// Gives a folder the place where its books were found, when it has none left and that place has no row: it was renamed
    /// or moved, by TextMouth shortly before a quit that library.json missed, or in the Finder (B381). Taken for a new
    /// folder, it would be in the library twice, and a sync would send each of its books as moved.
    /// - Parameter moves: by the folder that such books were listed in, the folders that their rows name now.
    mutating func followBooks(_ moves: [String: Set<String>]) {
        // Children first. A child renamed as well as its parent can
        // already be in its new place when we come to the parent's books.
        var followed = Set<String>()
        for from in moves.keys.sorted(by: >) {
            for to in moves[from, default: []].sorted() {
                let old = FolderSubtree.components(of: from), new = FolderSubtree.components(of: to)
                let alike = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
                // The highest folder that fits took those in it along.
                for below in stride(from: min(alike, old.count - 1, new.count - 1), through: 0, by: -1) {
                    let gone = FolderSubtree(rootPath: FolderSubtree.path(from: old.dropLast(below)), equivalence: .library)
                    let found = FolderSubtree(rootPath: FolderSubtree.path(from: new.dropLast(below)), equivalence: .library)
                    guard let row = folders.firstIndex(where: { $0.fullPath == gone.rootPath }),
                          !hasBooks(inFolderTree: gone.rootPath) else { continue }
                    // A split or a merge of books isn't a folder rename.
                    // Every path inside either tree must match on both
                    // sides, except a child we already followed within it.
                    let cameAlong = moves.allSatisfy { source, places in
                        let before = gone.relativeComponents(of: source)
                        return places.allSatisfy { destination in
                            let after = found.relativeComponents(of: destination)
                            return before == after || (followed.contains(source) && before?.isEmpty == false && after?.isEmpty == false)
                        }
                    }
                    guard cameAlong, (try? validateRelocation(of: gone, to: found.rootPath, vacating: nil)) != nil else { continue }
                    relocate(gone, to: found.rootPath)
                    folders[row].name = new[new.count - 1 - below]
                    folders[row].parentPath = FolderSubtree.path(from: new.dropLast(below + 1))
                    followed.insert(from)
                    break
                }
            }
        }
    }

    // MARK: - Folder Path Resolution

    /// The first folder whose path names the same directory as `path` under
    /// `equivalence`.
    func existingFolder(
        equivalentTo path: String,
        equivalence: FolderPathEquivalence = .library
    ) -> BookFolder? {
        let key = equivalence.comparisonKey(for: path)
        return folders.first { equivalence.comparisonKey(for: $0.fullPath) == key }
    }

    /// `path` respelled with the stored spelling of each existing folder it
    /// passes through, so "work/reports" resolves to the "Work/Reports" rows
    /// it names on a case-insensitive volume. Components that match no folder
    /// keep their spelling.
    func storedSpelling(
        of path: String,
        equivalence: FolderPathEquivalence = .library
    ) -> String {
        // The first spelling wins, matching the row duplicate repair keeps.
        var spellings: [String: String] = [:]
        for folder in folders {
            let key = equivalence.comparisonKey(for: folder.fullPath)
            if spellings[key] == nil { spellings[key] = folder.fullPath }
        }
        return Self.resolve(path, against: spellings, equivalence: equivalence)
    }

    /// Resolves `path` one component at a time against `spellings`, which
    /// maps comparison keys to stored folder paths, so each prefix takes the
    /// stored spelling of the folder it names. Unmatched components are kept.
    private static func resolve(
        _ path: String,
        against spellings: [String: String],
        equivalence: FolderPathEquivalence
    ) -> String {
        guard !path.isEmpty else { return path }
        var resolved: [String] = []
        for component in FolderSubtree.components(of: path) {
            let candidate = FolderSubtree.path(from: resolved + [component])
            let stored = spellings[equivalence.comparisonKey(for: candidate)] ?? candidate
            resolved = FolderSubtree.components(of: stored)
        }
        return FolderSubtree.path(from: resolved)
    }

    // MARK: - Equivalent Folder Repair

    /// Merges folder rows whose paths name the same directory under
    /// `equivalence`, which older versions could create (`Reports` and
    /// `reports` on a case-insensitive volume). The first row in library
    /// order survives; a later duplicate's books, subfolders, and sort
    /// settings, listening options, and playback scope move onto it and the
    /// duplicate row is removed. What a surviving folder has of its own of
    /// these wins over a duplicate's. Only the model
    /// changes: such rows already share one directory, so nothing on disk
    /// moves or is deleted. Running the repair again changes nothing.
    mutating func mergeEquivalentFolders(
        equivalence: FolderPathEquivalence = .library
    ) -> EquivalentFolderRepair {
        var repair = EquivalentFolderRepair()
        let originalPositions = folders.enumerated().dictionaryKeepingFirst { ($0.element.fullPath, $0.offset) }

        // Visit parents before children (library order among equals), so a
        // subfolder resolves against its parent's surviving spelling and
        // same-named subfolders of merged duplicates merge as well.
        var survivors: [String: String] = [:]
        var duplicateIDs: Set<UUID> = []
        // Where each surviving row is, so a duplicate can give it its options.
        var survivorIndices: [String: Int] = [:]
        let visitOrder = folders.indices.sortedStably { (folders[$0].depth, $0) < (folders[$1].depth, $1) }
        for index in visitOrder {
            let folder = folders[index]
            let parentPath = Self.resolve(folder.parentPath, against: survivors, equivalence: equivalence)
            let path = BookFolder(name: folder.name, parentPath: parentPath).fullPath
            let key = equivalence.comparisonKey(for: path)
            if let survivingPath = survivors[key] {
                duplicateIDs.insert(folder.id)
                // The survivor keeps its own listening options and playback
                // scope; else it takes the first duplicate's that has some
                // (rows are visited in library order), as its sort settings
                // do below.
                if let survivor = survivorIndices[key] {
                    folders[survivor].listeningOptions = folders[survivor].listeningOptions ?? folder.listeningOptions
                    folders[survivor].playbackScope = folders[survivor].playbackScope ?? folder.playbackScope
                }
                repair.merges.append(.init(duplicatePath: folder.fullPath, survivingPath: survivingPath))
            } else {
                survivors[key] = path
                survivorIndices[key] = index
                if !BookFolder.spellingsMatch(parentPath, folder.parentPath) {
                    folders[index].parentPath = parentPath
                    repair.changedLibrary = true
                }
            }
        }
        if !duplicateIDs.isEmpty {
            folders.removeAll { duplicateIDs.contains($0.id) }
            repair.changedLibrary = true
        }

        // Books follow their folder onto the surviving spelling. The package
        // already sits in the shared directory; only recorded paths change.
        for index in books.indices {
            let currentPath = books[index].folderPath
            let survivingPath = Self.resolve(currentPath, against: survivors, equivalence: equivalence)
            guard !BookFolder.spellingsMatch(survivingPath, currentPath) else { continue }
            let hasPackage = !books[index].tmbDirectoryName.isEmpty
            let oldPackagePrefix = books[index].tmbDirectory.path + "/"
            books[index].folderPath = survivingPath
            if hasPackage, books[index].filePath.hasPrefix(oldPackagePrefix) {
                let innerPath = books[index].filePath.dropFirst(oldPackagePrefix.count)
                books[index].filePath = books[index].tmbDirectory.path + "/" + innerPath
            }
            repair.relocatedBookIDs.append(books[index].id)
            repair.changedLibrary = true
        }

        // Sort settings keyed by a merged spelling fill in only where the
        // surviving folder has none, earlier duplicate rows first. Root and
        // category keys are not folder paths and stay as they are.
        var settings: [String: FolderSortSetting] = [:]
        var respelled: [(originalKey: String, survivingKey: String, setting: FolderSortSetting)] = []
        for (key, setting) in folderSortSettings {
            let survivingKey = key.isEmpty || !BookFolder.isValidLibraryPath(key)
                ? key
                : Self.resolve(key, against: survivors, equivalence: equivalence)
            if BookFolder.spellingsMatch(survivingKey, key) {
                settings[key] = setting
            } else {
                respelled.append((key, survivingKey, setting))
            }
        }
        let byLibraryOrder = respelled.sortedStably {
            (originalPositions[$0.originalKey] ?? Int.max, $0.originalKey)
                < (originalPositions[$1.originalKey] ?? Int.max, $1.originalKey)
        }
        for entry in byLibraryOrder where settings[entry.survivingKey] == nil {
            settings[entry.survivingKey] = entry.setting
        }
        if !respelled.isEmpty {
            folderSortSettings = settings
            repair.changedLibrary = true
        }
        return repair
    }

    /// The index and row of the folder with `id`, provided it can be edited.
    /// A folder with an empty stored path would claim every library path as
    /// its subtree, so it is refused instead of relocated.
    private func editableFolder(
        id: UUID
    ) throws(FolderOperationConflict) -> (index: Int, folder: BookFolder) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { throw .folderNotFound }
        guard !folders[index].fullPath.isEmpty else { throw .invalidPath("") }
        return (index, folders[index])
    }

    /// Checks, before anything changes, that relocating every folder in
    /// `subtree` so its root becomes `newRootPath` keeps each folder path
    /// unique under the subtree's rule and within `BookFolder.maxDepth`.
    /// `vacatedID` names a folder the same edit removes, which frees its path.
    /// Parents are checked before children, so a conflict is reported at the
    /// highest level where it occurs.
    private func validateRelocation(
        of subtree: FolderSubtree,
        to newRootPath: String,
        vacating vacatedID: UUID?
    ) throws(FolderOperationConflict) {
        let equivalence = subtree.equivalence
        let travelling = folders.enumerated()
            .filter { $0.element.id != vacatedID && subtree.contains($0.element.fullPath) }
            .sortedStably { ($0.element.depth, $0.offset) < ($1.element.depth, $1.offset) }
            .map(\.element)
        var departingIDs = Set(travelling.map(\.id))
        if let vacatedID { departingIDs.insert(vacatedID) }

        // Paths of the folders that stay where they are.
        var occupied: [String: String] = [:]
        for folder in folders where !departingIDs.contains(folder.id) {
            let key = equivalence.comparisonKey(for: folder.fullPath)
            if occupied[key] == nil { occupied[key] = folder.fullPath }
        }

        // Claim each destination in turn so two travelling folders can never
        // land on one name either.
        var claimed: [String: String] = [:]
        for folder in travelling {
            guard let newPath = subtree.relocating(folder.fullPath, to: newRootPath) else { continue }
            let newComponents = FolderSubtree.components(of: newPath)
            guard newComponents.count <= BookFolder.maxDepth else { throw .tooDeep(newPath) }
            let key = equivalence.comparisonKey(for: newPath)
            if let existingPath = occupied[key] {
                throw .nameInUse(proposedPath: newPath, existingPath: existingPath)
            }
            if let earlierPath = claimed[key] {
                throw .namesCollide(
                    firstPath: earlierPath,
                    secondPath: folder.fullPath,
                    parentPath: FolderSubtree.path(from: Array(newComponents.dropLast()))
                )
            }
            claimed[key] = folder.fullPath
        }
    }

    /// Rewrites every stored path inside `subtree` so the subtree's root
    /// becomes `newRootPath`: subfolder parents, book folders, and per-folder
    /// sort settings, including the root's own setting. The root folder's row
    /// is left to the caller, which renames, reparents, or removes it.
    private mutating func relocate(_ subtree: FolderSubtree, to newRootPath: String) {
        // A folder with an empty stored path would claim the whole library
        // as its subtree; relocating it would rewrite every path.
        guard !subtree.rootPath.isEmpty else { return }

        for index in folders.indices {
            if let parentPath = subtree.relocating(folders[index].parentPath, to: newRootPath) {
                folders[index].parentPath = parentPath
            }
        }
        for index in books.indices {
            if let folderPath = subtree.relocating(books[index].folderPath, to: newRootPath) {
                books[index].folderPath = folderPath
            }
        }

        // Rebuild the settings in one pass. Category keys such as
        // "__recent__" never match a folder subtree, so they stay put; a
        // relocated setting replaces any stale entry under its new key.
        var relocatedSettings: [String: FolderSortSetting] = [:]
        var otherSettings: [String: FolderSortSetting] = [:]
        for (key, setting) in folderSortSettings {
            if let newKey = subtree.relocating(key, to: newRootPath) {
                relocatedSettings[newKey] = setting
            } else {
                otherSettings[key] = setting
            }
        }
        folderSortSettings = otherSettings.merging(relocatedSettings) { _, relocated in relocated }
    }

    /// Check whether a folder contains any books or subfolders. A feed's
    /// items are in no folder (FR11), so they never count.
    func folderHasContents(_ folder: BookFolder) -> Bool {
        let path = folder.fullPath
        let hasSubfolders = folders.contains { $0.parentPath == path }
        return hasBooks(inFolderTree: path) || hasSubfolders
    }

    /// Count all books recursively inside a folder (including subfolders):
    /// the library's own, never a feed's items (FR11), which the library
    /// counts as their feeds instead. For the top level ("") it counts the
    /// books there, as it always has; `libraryBookCount` counts them all.
    func totalBooksInFolderTree(_ path: String) -> Int {
        booksInFolderTree(path).count
    }

    /// The library's own books in the folder at `path` and in every folder
    /// below it, in the library's order: never a feed's items, which name
    /// no folder (FR11). For the top level ("") it is the books there only,
    /// as `totalBooksInFolderTree(_:)` has always counted them. The one
    /// place that says what "in a folder's tree" means.
    func booksInFolderTree(_ path: String) -> [Book] {
        books.filter { isInFolderTree($0, at: path) }
    }

    /// Whether any of the library's own books is in the folder at `path` or
    /// below it, by the rule `booksInFolderTree(_:)` states. It stops at the
    /// first book it finds, where asking whether that list is empty would
    /// build the whole list.
    func hasBooks(inFolderTree path: String) -> Bool {
        books.contains { isInFolderTree($0, at: path) }
    }

    /// Whether `path` is `root` itself or a folder below it, at any depth.
    /// Whole path components only: "Essays Old" is not in the tree of
    /// "Essays". The one spelling of this rule, for folders, sort settings,
    /// and books alike.
    static func isPath(_ path: String, inTreeAt root: String) -> Bool {
        // By bytes too: a combining mark that begins a folder's name joins the
        // slash before it to one character, which `hasPrefix` doesn't split.
        path == root || path.hasPrefix(root + "/") || path.utf8.starts(with: (root + "/").utf8)
    }

    /// The rule `booksInFolderTree(_:)` states for one book: a library book
    /// (never a feed's item, which names no folder, FR11) in the folder at
    /// `path` or below it.
    private func isInFolderTree(_ book: Book, at path: String) -> Bool {
        !book.isFeedItem && Self.isPath(book.folderPath, inTreeAt: path)
    }

    // MARK: - Query

    /// The library's own books in the folder at `path` ("" for the top
    /// level): never a feed's items, which name no folder (FR11) and which
    /// their feed's folder lists instead
    /// (`LibraryViewModel.feedItems(listedIn:)`).
    func booksInFolder(_ path: String) -> [Book] {
        books.filter { !$0.isFeedItem && $0.folderPath == path }
    }

    func subfolders(of parentPath: String) -> [BookFolder] {
        folders.filter { $0.parentPath == parentPath }.sortedStably { $0.name < $1.name }
    }
}
