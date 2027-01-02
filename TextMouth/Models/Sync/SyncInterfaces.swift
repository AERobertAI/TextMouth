import Foundation
import TextMouthBase
import TextMouthParsers

// SyncInterfaces.swift: the contract of syncing the library between devices
// (FR43): the first three parts of section 9 of
// research/CLOUD-SYNC-BUILD-PLAN-2026-11-25.md. This file is owned by
// sync-core: only its owner changes it, and the other branches build against
// it. At `sync/base` every body is inert (it returns an empty or default
// value, and never traps); sync-core fills them in.

// MARK: - Stamps, keys, and entries

/// When a change was made and by which device: milliseconds, a counter, and
/// the device ID, compared in that order (a hybrid logical clock), so any two
/// stamps are ordered the same way on every device.
struct SyncStamp: Comparable, Hashable, Codable, Sendable {
    /// Wall-clock milliseconds since 1970.
    var wall: Int64
    /// Tells apart changes of one millisecond.
    var counter: UInt32
    /// The device's ID, the last tie-breaker.
    var device: String

    /// Orders by wall time, then counter, then device ID.
    static func < (lhs: SyncStamp, rhs: SyncStamp) -> Bool {
        (lhs.wall, lhs.counter, lhs.device) < (rhs.wall, rhs.counter, rhs.device)
    }

    /// Whether this is no date: of what a device already held when it first recorded it (`SyncMerge.joiningStamp`).
    var isUndated: Bool { wall == 0 }

    /// The first stamp after this one, made by `device`: for an entry that is to win over the one stamped with
    /// this, and over nothing that was made later. The next millisecond takes over from a spent counter (never in
    /// practice).
    func next(by device: String) -> SyncStamp { later(by: 1, on: device) }

    /// The stamp `steps` after this one, made by `device`. Carry the remaining steps into the next millisecond:
    /// starting again at zero would let a move tie a removal or a rename just across that boundary.
    private func later(by steps: UInt32, on device: String) -> SyncStamp {
        let (next, carry) = counter.addingReportingOverflow(steps)
        // A damaged entry can already name the greatest millisecond a file can hold.
        if carry && wall == .max { return SyncStamp(wall: .max, counter: .max, device: device) }
        return SyncStamp(wall: carry ? wall + 1 : wall, counter: next, device: device)
    }

    /// How far after an entry a person's change of it comes, for the moves made meanwhile (`nextChoice(by:)`). No entry
    /// is ever moved so often without a person's change of it.
    static let choiceGap: UInt32 = 1024

    /// The stamp of a person's change, made on `device`, of the entry stamped with this, where such an entry can also move
    /// by itself (`SyncValueCoding.canMove`). It comes after every move of that entry which other devices make meanwhile:
    /// each move comes right after the last (`next(by:)`), so without the gap a new name and a move could tie, and the
    /// device's ID would choose (B278).
    func nextChoice(by device: String) -> SyncStamp { later(by: Self.choiceGap, on: device) }

    /// The stamp of a book's removal, made on `device`, that follows this stamp, of the book's entry under `key`.
    ///
    /// An edit of the book's audio on a device that hasn't heard of the removal moves the bookmarks and the place, and a
    /// launch there may read another title from the book's file (B295). Each comes right after its entry (`next(by:)`), and
    /// must not bring the book back (B285). So the removal leaves room for three of them. It leaves no more, since a
    /// person's own word does bring the book back: a bookmark's new name (`nextChoice(by:)`), or some minutes of listening,
    /// in which each save of the place is one step.
    func nextRemoval(following key: SyncKey, by device: String) -> SyncStamp {
        later(by: key.isSavedPlace || key.isReadFromFile ? 4 : 1, on: device)
    }
}

/// A device's hybrid logical clock: stamps its changes, and moves past each
/// stamp it merges.
struct SyncClock: Codable, Sendable {
    /// The latest stamp made or observed.
    private(set) var last: SyncStamp

    /// A clock for `device` that goes on from the time of `saved`, or has made no stamp yet.
    init(device: String, after saved: SyncClock? = nil) {
        last = SyncStamp(wall: saved?.last.wall ?? 0, counter: saved?.last.counter ?? 0, device: device)
    }

    /// The stamp for a change made at `now`: the later of the last stamp and
    /// the clock, so a clock set back never dates a change before an earlier
    /// one. Each call gives a stamp above every earlier one.
    mutating func next(at now: Date) -> SyncStamp {
        let milliseconds = Self.milliseconds(of: now)
        if milliseconds > last.wall {
            // The clock moved on: a fresh millisecond starts its counter again.
            last = SyncStamp(wall: milliseconds, counter: 0, device: last.device)
        } else {
            // The same millisecond, or a clock set back: the counter orders the change.
            last = last.next(by: last.device)
        }
        return last
    }

    /// How far ahead of the clock a remote stamp may be and still be taken, a day in milliseconds.
    /// One device whose clock is years ahead must not freeze every other device's time.
    static let maximumAhead: Int64 = 24 * 60 * 60 * 1000

    /// Moves the clock past `remote`, a stamp merged from another device, so
    /// that this device's next change is dated after it. A stamp the clock
    /// is already past changes nothing.
    /// - Returns: false, with the clock unchanged, for a stamp more than `maximumAhead`
    ///   ahead of `now`, which the caller logs; true otherwise.
    @discardableResult
    mutating func observe(_ remote: SyncStamp, at now: Date) -> Bool {
        let milliseconds = Self.milliseconds(of: now)
        guard remote.wall <= milliseconds + Self.maximumAhead else { return false }
        // Only the wall time and counter count here: the device ID is this clock's own.
        guard (remote.wall, remote.counter) >= (last.wall, last.counter) else { return true }
        let wall = max(remote.wall, milliseconds)
        if wall != remote.wall {
            last = SyncStamp(wall: wall, counter: 0, device: last.device)
        } else if remote.counter == UInt32.max {
            // The remote counter is spent: the next millisecond takes over, as `next(at:)` does.
            last = SyncStamp(wall: wall + 1, counter: 0, device: last.device)
        } else {
            last = SyncStamp(wall: wall, counter: remote.counter + 1, device: last.device)
        }
        return true
    }

    /// `date` in whole milliseconds since 1970.
    static func milliseconds(of date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
    }
}

/// The fields of a book that sync, one register each.
enum SyncBookField: String, Codable, Sendable, CaseIterable {
    case presence, content, title, author, publisher, publicationDate, album, genre, year
    case folder, voice, rate, pitch, skipForward, skipBackward, endOfBook, position, skippedHeadings, lastOpened
    /// Keep on All Devices (section 16): `true` or `false`, stamped by `SyncCenter.setKeep`. Never projected
    /// from the library (`SyncProjection.of` leaves it out) and applied to no row (`SyncMerge.apply`).
    case keep
    /// Where on the web the book came from, and how often it is reloaded by itself (FR69): `address`
    /// and `reload` (`SyncSourceValue`), or null for a book added any other way. What a server said of
    /// a copy (validators, digests, check times) stays on each device. A TextMouth before it knows no
    /// such field, and leaves its entries out.
    case source
}

/// The value of a book's `source` register (FR69): what a person decided of a book added from a web
/// address, which every device takes. A device lacking a book whose `reload` is set makes its row from
/// the registers and fetches `address` itself, as each device fetches a feed's items.
struct SyncSourceValue: Codable, Equatable, Sendable {
    /// The address the book is fetched from (`WebSource.address`).
    var address: URL
    /// The hours between the book's own reloads (`WebSource.reloadHours`); nil when only a person reloads it.
    var reload: Int?
    /// Which book to fetch when the address is an archive (FU37).
    var archiveMember: [String]?
}

/// The fields of a folder that sync. Those from the fourth on are what it has of its own: its voice, speed, and pitch
/// (FR23, `SyncPlaybackValues`), and its listening options, each named as `ListeningOptions` saves it (FU140,
/// `SyncFolderOptions`). A change of theirs never brings a removed folder back, as one of its name or parent does
/// (`SyncFolderPlan`).
enum SyncFolderField: String, Codable, Sendable {
    case presence, name, parent, speechPlayback, audioPlayback, continuation, skipsFinished, nextBookWindow
}

/// The fields of a feed (a subscription) that sync (FR56): only what a person
/// decides, never what a refresh reads from the feed, so a refresh writes no
/// entry. A device lacking the feed makes its record from `address`,
/// `subscribed`, and `folder`; research/FR56-FEED-SYNC-2026-11-27.md is the design.
enum SyncFeedField: String, Codable, Sendable, CaseIterable {
    /// `true`, or null for Delete Feed….
    case presence
    /// The address the feed is fetched from (`Feed.feedURL`).
    case address
    /// When the subscription began (`Feed.subscribedDate`), which never changes.
    case subscribed
    /// The library folder the feed lists its episodes in, by ID (`Feed.folderID`).
    case folder
    /// When the listener unsubscribed (`Feed.unsubscribedDate`), or null while subscribed.
    case unsubscribed
    /// The feed's own "List and download" choice (`Feed.itemPolicyOverride`), or null for the global one.
    case itemPolicy
    /// The feed's own days after playing that a download goes, or null for the setting.
    case deleteAfterPlayed
    /// The feed's own listening options (FR19), or null for the standard ones.
    case listening
    /// The feed's own voice, speed, and pitch for its articles, and speed and
    /// pitch for its episodes (FR23, `SyncPlaybackValues`), or null.
    case speechPlayback, audioPlayback
}

/// The stable part of a feed link. A GUID can itself be a long private address.
struct SyncEpisode: Hashable, Sendable {
    let feedID: UUID
    let digest: String
    static let length = 32
}

extension SyncEpisode {
    /// Use the identity the record kept through refreshes, never today's enclosure.
    init(feedID: UUID, itemID: String) {
        // The feed matcher compares Swift strings. Give canonically equal
        // IDs the same UTF-8 bytes even if each device kept a different spelling.
        let identity = itemID.precomposedStringWithCanonicalMapping
        self.init(feedID: feedID, digest: String(WebFetcher.digest(ofText: identity).prefix(Self.length)))
    }
}

/// Delete Episode has its own date. No value of a place or played mark can undo it.
enum SyncFeedItemField: String, Sendable { case position, played, deleted }

/// The reading list's options that sync, its own voice, speed, and pitch
/// (FR23, `SyncPlaybackValues`) among them.
enum SyncListOption: String, Codable, Sendable {
    case continuation, skipsFinished, removesFinished, speechPlayback, audioPlayback
}

/// What a value belongs to: one register of the shared state.
enum SyncKey: Hashable, Codable, Sendable {
    case book(UUID, SyncBookField), bookmark(book: UUID, id: UUID)
    case folder(UUID, SyncFolderField), readingList(book: UUID), readingListOption(SyncListOption)
    /// A feed's field (FR56). A TextMouth before it knows no `feed/` key and leaves its entries out.
    case feed(UUID, SyncFeedField)
    /// A receipt (FR99), separate from subscription fields so learning
    /// about an episode never revives a deleted subscription.
    case feedSeen(address: String, item: String)
    /// Independent of the download's local book ID and of subscription presence.
    case feedItem(SyncEpisode, SyncFeedItemField), feedBookmark(SyncEpisode, id: UUID)
    /// A book's shared value, by its name (FU25, `BookSharedValues`): a per-book choice that no typed
    /// field carries. A TextMouth before it knows no `bookValue/` key and leaves its entries out; this
    /// one keeps an entry whose name it does not know, a later TextMouth's, and applies it to nothing.
    case bookValue(UUID, name: String)
    /// A rule of a list, by what it does (FR117, `SyncRules`), the list's order, and the cleanup rules'
    /// version and date. A TextMouth before it knows none of the three and leaves their entries out.
    case rule(SyncRuleList, id: String), ruleOrder(SyncRuleList), ruleEdition(SyncRuleList)

    /// The key as one line of text, which is how a file holds it and how
    /// keys are sorted: `book/<id>/<field>`, `bookmark/<book id>/<id>`,
    /// `folder/<id>/<field>`, `readingList/<book id>`,
    /// `readingListOption/<option>`, `feed/<id>/<field>`, `bookValue/<book id>/<name>`,
    /// `rule/<list>/<id>`, `ruleOrder/<list>`, and `ruleEdition/<list>`, with lower-case IDs.
    var text: String {
        switch self {
        case .book(let id, let field): return "book/\(Self.text(of: id))/\(field.rawValue)"
        case .bookmark(let book, let id): return "bookmark/\(Self.text(of: book))/\(Self.text(of: id))"
        case .folder(let id, let field): return "folder/\(Self.text(of: id))/\(field.rawValue)"
        case .readingList(let book): return "readingList/\(Self.text(of: book))"
        case .readingListOption(let option): return "readingListOption/\(option.rawValue)"
        case .feed(let id, let field): return "feed/\(Self.text(of: id))/\(field.rawValue)"
        case .feedSeen(let address, let item): return "feedSeen/\(address)/\(item)"
        case .feedItem(let episode, let field): return "feedItem/\(Self.text(of: episode.feedID))/\(episode.digest)/\(field.rawValue)"
        case .feedBookmark(let episode, let id): return "feedBookmark/\(Self.text(of: episode.feedID))/\(episode.digest)/\(Self.text(of: id))"
        case .bookValue(let id, let name): return "bookValue/\(Self.text(of: id))/\(name)"
        case .rule(let list, let id): return "rule/\(list.rawValue)/\(id)"
        case .ruleOrder(let list): return "ruleOrder/\(list.rawValue)"
        case .ruleEdition(let list): return "ruleEdition/\(list.rawValue)"
        }
    }

    /// The key `text` names, or nil for text that names none (a key a later
    /// TextMouth added, which an older one leaves out).
    init?(text: String) {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        switch (parts.first, parts.count) {
        case ("book", 3):
            guard let id = UUID(uuidString: parts[1]), let field = SyncBookField(rawValue: parts[2]) else { return nil }
            self = .book(id, field)
        case ("bookmark", 3):
            guard let book = UUID(uuidString: parts[1]), let id = UUID(uuidString: parts[2]) else { return nil }
            self = .bookmark(book: book, id: id)
        case ("folder", 3):
            guard let id = UUID(uuidString: parts[1]), let field = SyncFolderField(rawValue: parts[2]) else { return nil }
            self = .folder(id, field)
        case ("readingList", 2):
            guard let book = UUID(uuidString: parts[1]) else { return nil }
            self = .readingList(book: book)
        case ("readingListOption", 2):
            guard let option = SyncListOption(rawValue: parts[1]) else { return nil }
            self = .readingListOption(option)
        case ("feed", 3):
            guard let id = UUID(uuidString: parts[1]), let field = SyncFeedField(rawValue: parts[2]) else { return nil }
            self = .feed(id, field)
        case ("feedSeen", 3):
            guard SyncNames.isDigest(parts[1]), SyncNames.isDigest(parts[2]) else { return nil }
            self = .feedSeen(address: parts[1], item: parts[2])
        case ("feedItem", 4), ("feedBookmark", 4):
            guard let feed = UUID(uuidString: parts[1]), SyncNames.isDigest(parts[2], length: SyncEpisode.length) else { return nil }
            let episode = SyncEpisode(feedID: feed, digest: parts[2])
            if parts[0] == "feedItem", let field = SyncFeedItemField(rawValue: parts[3]) {
                self = .feedItem(episode, field)
            } else if parts[0] == "feedBookmark", let id = UUID(uuidString: parts[3]) {
                self = .feedBookmark(episode, id: id)
            } else { return nil }
        case ("bookValue", 3):
            guard let id = UUID(uuidString: parts[1]), BookSharedValues.isName(parts[2]) else { return nil }
            self = .bookValue(id, name: parts[2])
        case ("rule", 3):
            guard let list = SyncRuleList(rawValue: parts[1]), SyncRules.isID(parts[2]) else { return nil }
            self = .rule(list, id: parts[2])
        case ("ruleOrder", 2), ("ruleEdition", 2):
            guard let list = SyncRuleList(rawValue: parts[1]) else { return nil }
            self = parts[0] == "ruleOrder" ? .ruleOrder(list) : .ruleEdition(list)
        default:
            return nil
        }
    }

    /// An ID as the lower-case text files hold.
    private static func text(of id: UUID) -> String { id.uuidString.lowercased() }

    /// Reads the key from its text; a text that names no key is a decoding error.
    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let key = SyncKey(text: text) else {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "Not a sync key." // l10n: no (damage reason: what is wrong inside a file stays English)
            ))
        }
        self = key
    }

    /// Writes the key as its text.
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// One value of one key with its stamp. `.null` is a removal mark.
struct SyncEntry: Codable, Equatable, Sendable {
    var key: SyncKey
    var value: JSONValue
    var stamp: SyncStamp
    /// True when a person made the change (`HandEdits`), which outranks any other.
    var byHand: Bool

    /// Whether this entry beats `other` for the same key: a hand edit first,
    /// then the later stamp. Two entries of one stamp and one kind (which a
    /// correct device never writes) are told apart by their values' text, so
    /// that every device picks the same one.
    func outranks(_ other: SyncEntry) -> Bool {
        if byHand != other.byHand { return byHand }
        if stamp != other.stamp { return stamp > other.stamp }
        return SyncValueCoding.canonicalText(of: value) > SyncValueCoding.canonicalText(of: other.value)
    }

    /// Whether this entry, of the same row, is a later word on it than its removal `mark`, so that the row lives.
    func bringsBack(from mark: SyncEntry) -> Bool {
        if case .book(_, .presence) = key { return false }
        // Only keeping a book is a sign it is wanted; stopping to keep it is not.
        if case .book(_, .keep) = key, value != .bool(true) { return false }
        // A bookmark or list place that was only removed is no sign the book lives. A Keep on
        // All Devices that came later is one: a person wanted the book.
        return !key.marksRemoval(value) && stamp > mark.stamp
    }
}

// MARK: - Keys of a Later TextMouth in This Device's Own Files

/// A list in one of this device's own sync files (`registers.json`, `baseline.json`). It keeps apart the items under
/// keys this TextMouth does not know, which a later one wrote before the listener went back to this version.
///
/// Such an item takes no part in recording or merging, as in another device's file (`SyncFormats.decodeChangeFile`).
/// It is kept: every save writes it back as it was, behind the items known here. The later TextMouth needs it after the
/// next update, as a baseline without it would take the library's value, by then perhaps an old one, for a change made
/// just now. Only this device's snapshots are without it until then. While such a key was an error (0.6.9 and earlier),
/// the whole file read as nothing, and the whole library went out as new changes.
struct SyncOwnList<Item: Codable> {
    /// The items whose keys this TextMouth knows.
    var known: [Item]
    /// The items of a later TextMouth, each as the JSON it is.
    var later: [JSONValue]
}

extension SyncOwnList: Codable {
    /// Reads the list. An item that does not read for any reason but an unknown key is damage, and the list's error.
    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        known = []
        later = []
        while !list.isAtEnd {
            do {
                known.append(try list.decode(Item.self))
            } catch {
                // After an error the list still stands at the same item.
                let item = try list.decode(JSONValue.self)
                guard let key = SyncKey.text(in: item), SyncKey(text: key) == nil else { throw error }
                later.append(item)
            }
        }
    }

    /// Writes the known items, then the later TextMouth's.
    func encode(to encoder: Encoder) throws {
        var list = encoder.unkeyedContainer()
        try list.encode(contentsOf: known)
        try list.encode(contentsOf: later)
    }
}

extension Sequence {
    /// The elements in the order of their keys' texts, each text made once: the order in which changes are sent, and in
    /// which entries of one stamp stand in a file, so that the same changes always make the same bytes.
    /// One copy for registers, baselines and pending changes. It sorts the places of the texts, which are the same type for
    /// all of them, so a file of 20,000 values is not slowed.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func sorted(byKey key: (Element) -> SyncKey) -> [Element] {
        let elements = Array(self), texts = elements.map { key($0).text }
        return texts.indices.sorted { texts[$0] < texts[$1] }.map { elements[$0] }
    }
}

extension SyncKey {
    /// The text of the key that `item`, of a list in a sync file, is under: its `key`, or the item itself in a list of keys.
    fileprivate static func text(in item: JSONValue) -> String? { item["key"]?.stringValue ?? item.stringValue }

    /// How many keys of each kind `items` are under, for the debug log, as in `1 book/voice, 12 feedSeen`. A kind is a
    /// key's first word, with the field's name where the key is known to end in one. No ID, digest, or value is named.
    static func kinds(of items: [JSONValue]) -> String {
        var counts: [String: Int] = [:]
        // A key with a value and a hand-edit mark is in two lists, and still one key.
        for key in Set(items.compactMap(text(in:))) {
            let words = key.split(separator: "/")
            guard let first = words.first, let last = words.last else { continue }
            let endsInAField = ["book", "folder", "feed", "readingListOption"].contains(first)
            counts[endsInAField ? "\(first)/\(last)" : String(first), default: 0] += 1
        }
        return counts.sortedStably { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
    }
}

/// Every key's winning entry, and the last outbox file merged into them.
struct SyncRegisters: Codable, Equatable, Sendable {
    /// The winning entry of each key.
    private(set) var entries: [SyncKey: SyncEntry]
    /// The entries a later TextMouth left in the file (`SyncOwnList`): no merge sees them, and they are written back.
    private(set) var laterEntries: [JSONValue] = []
    /// The last outbox file (`seq`) in these registers.
    var throughSeq: Int
    /// The last file of each other device in these registers, saved with them, so that older ones put back from a backup
    /// read again what they lack (B485). TextMouth 0.6.21 and earlier wrote none here.
    var cursors: SyncCursors?

    /// Registers holding `entries`, none by default.
    init(entries: [SyncKey: SyncEntry] = [:], throughSeq: Int = 0) {
        self.entries = entries
        self.throughSeq = throughSeq
    }

    /// Merges `incoming`, each key keeping its highest entry; returns the keys
    /// whose winner changed. Any order of merging gives the same registers,
    /// and merging an entry again changes nothing.
    @discardableResult
    mutating func merge(_ incoming: [SyncEntry]) -> Set<SyncKey> {
        var changed = Set<SyncKey>()
        for entry in incoming {
            if let current = entries[entry.key], !entry.outranks(current) { continue }
            entries[entry.key] = entry
            changed.insert(entry.key)
        }
        return changed
    }

    /// The entries in the order in which a file holds them: by their stamps, and those of one stamp by their keys.
    var inOrder: [SyncEntry] {
        entries.values.sorted(byKey: \.key).sortedStably { $0.stamp < $1.stamp }
    }

    // A dictionary keyed by an enum with payloads does not encode as a JSON
    // object, so the entries are stored as an array.
    private enum CodingKeys: String, CodingKey { case entries, throughSeq, cursors }

    /// Reads the entry list into the dictionary.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let list = try container.decode(SyncOwnList<SyncEntry>.self, forKey: .entries)
        entries = list.known.dictionaryKeepingFirst { ($0.key, $0) }
        laterEntries = list.later
        throughSeq = try container.decode(Int.self, forKey: .throughSeq)
        cursors = try container.decodeIfPresent(SyncCursors.self, forKey: .cursors)
    }

    /// Writes the entries as a list, in order, so the same registers write the same bytes.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(SyncOwnList(known: inOrder, later: laterEntries), forKey: .entries)
        try container.encode(throughSeq, forKey: .throughSeq)
        try container.encodeIfPresent(cursors, forKey: .cursors)
    }
}

// MARK: - Projection and merge

/// What a device lacking a book makes its row from; only `manifest` is compared.
struct SyncContent: Codable, Equatable, Sendable {
    var manifest: String
    var format: BookFormat
    var dateAdded: Date
    var md5Hash: String
    var totalWordCount: Int?
    var audioDuration: TimeInterval?
    /// An import can ask about the original on either device (FU126).
    var audioImportHash: String?
}

extension SyncContent {
    /// What the row of `book` says of the files that the version `manifest` holds.
    init(manifest: String, of book: Book) {
        self.init(
            manifest: manifest, format: book.format, dateAdded: book.dateAdded, md5Hash: book.md5Hash,
            totalWordCount: book.totalWordCount, audioDuration: book.audioDuration, audioImportHash: book.audioImportHash
        )
    }
}

/// A book another device added, with what its row is made from.
struct SyncNewBook: Sendable {
    var book: Book
    var content: SyncContent
}

/// Another device's version of a book this device holds (B37): the content that won, for the sync to
/// bring the book's files to (`StoreFetch.update`), from the version the book's pointer names. Its key is
/// applied only once the files are here.
struct SyncContentUpdate: Equatable, Sendable {
    var bookID: UUID
    var content: SyncContent
}

/// What applying a merge does to the library.
struct SyncApplication: Sendable {
    var library: Library
    var booksToAdd: [SyncNewBook]
    var booksToRemove: [UUID]
    /// True when packages move, so the change goes through `performLibraryTransition`.
    var movesPackages: Bool
    /// Entries to record, the merge's own marks: a same-named folder was folded into another, or a later change
    /// brought back a book or a feed that was removed. Each is stamped right after what it answers
    /// (`SyncEngine.didApply`), so it never wins over what a person has done since on another device.
    var entriesToRecord: [SyncKey: JSONValue]
    var appliedKeys: Set<SyncKey>
    /// What the merge does to the feeds (FR56); nothing for a merge made without them.
    var feeds = SyncFeedApplication()
    /// What the merge does to the lists of rules (FR117); nothing for a merge made without them.
    var rules = SyncRuleApplication()
    /// The books this device holds whose winning content names another version than the one it holds
    /// (B37), in the library's order. None of their `content` keys is in `appliedKeys`.
    var contentUpdates: [SyncContentUpdate] = []
    /// The books another device reloads from the web on a schedule, which this device lacks (FR69):
    /// their rows, made from the registers alone, for the host to give a package that waits for its
    /// first fetch from the address (`SyncPlaceholder.makeWebPackage`). Their files are in no backup,
    /// so they are never among `booksToAdd`.
    var webBooksToAdd: [Book] = []
    /// The shared values another device chose for books this device holds, each differing from the
    /// book's own here (FU25), in the library's order. None of their keys is in `appliedKeys`: the host
    /// carries each out, by reading the book again where it must (`SyncLibraryHost.syncApplySharedValue`).
    var sharedValueUpdates: [SyncSharedValueUpdate] = []
    /// What the book held before each proposed re-read, or null if it had no choice. A different
    /// choice when its files arrive belongs to the listener (FU21). Only used during this merge.
    var sharedValuesBefore: [SyncKey: JSONValue] = [:]
    /// The books this device lacks and the merge adds, however their files come.
    var addedBookIDs: Set<UUID> { Set(booksToAdd.map(\.book.id)).union(webBooksToAdd.map(\.id)) }
    /// The path changes for this device's sort choices (B111).
    var sortPaths = FolderSortPaths()
    /// What this device holds once the merge is in it, under each key where that is not the winner's value: the
    /// folder that a book, a folder, or a feed landed in because the one it names is gone or was folded into
    /// another, and, for a row new here, what it holds in place of a value that could not land (no voice, where
    /// this device lacks the one chosen; the top level, until the book's folder has arrived). The baseline takes
    /// these values (`SyncProjection.absorbApplied`), so none is ever sent as a change made here.
    var ownValues: [SyncKey: JSONValue] = [:]
    /// The books whose saved places, voice, speed, and pitch wait, since the winning version of their files is of the other
    /// kind, text or audio, than the files here (B250): another device's new file hasn't come yet, or this device's own
    /// hasn't gone up. None of those keys is in `appliedKeys`.
    var booksAwaitingFiles: Set<UUID> = []
    /// Places that a listener saved in the text of a book which is a recording here, by book (B250). Their numbers count
    /// letters, so the host finds them by their words (`SyncLibraryHost.syncPlacesInRecording`). No key is in `appliedKeys`.
    var placesInWords: [UUID: [SyncKey: JSONValue]] = [:]
    /// The checksums by which another device's new book passed for one that this library has, and was left out. The one in a
    /// row can be another file's, so the host looks at the files (B269, `LibraryViewModel.lookAtFiles(withChecksums:)`).
    var checksumsHeldHere: Set<String> = []
}

/// One decision for the feed record. Delete Episode takes precedence over
/// played and unplayed marks, even a later one from a copy still playing.
enum SyncEpisodeMark: Equatable, Sendable {
    /// A nil date means the listener explicitly marked the episode unplayed.
    case setPlayedDate(Date?)
    case deleted(Date)
}

/// A mark that changes a listed item. Compare with the starting date before
/// applying it, in case the listener made a choice during the merge.
struct SyncEpisodeEdit: Equatable, Sendable {
    let itemID: FeedItem.ID
    let wasPlayed: Date?
    let mark: SyncEpisodeMark
}

/// A view of the winning registers for an item with no local row or listing.
/// Rebuilt at sync and launch, never another saved copy of the library.
struct SyncEpisodeState: Equatable, Sendable {
    var position: ReadingPosition?
    var bookmarks: [Bookmark] = []
    var mark: SyncEpisodeMark?
}

/// What applying a merge does to the feeds (FR56), for the feed store to
/// carry out (`FeedCenter.applySync(_:)`). Each feed is given whole, as the
/// winners make it from this device's own record, so the host writes only
/// the synced fields of it.
struct SyncFeedApplication: Equatable, Sendable {
    /// Feeds another device subscribed to, which this device lacks: a record
    /// each, made from their address, date, and folder, with their settings.
    var feedsToAdd: [Feed] = []
    /// Feeds of this device whose synced fields the winners change.
    var feedsToChange: [Feed] = []
    /// Feeds another device deleted (Delete Feed…), by ID, in ID order.
    var feedsToRemove: [UUID] = []
    /// The feeds to change and to remove as this device had them when the merge was made, by
    /// ID: a feed a person changed since keeps their change, and its keys are offered again.
    var startFeeds: [UUID: Feed] = [:]
    /// Dates for listed items, batched per feed. A fresh listing takes its dates from waiting.
    var edits: [UUID: [SyncEpisodeEdit]] = [:]
    var waiting: [SyncEpisode: SyncEpisodeState] = [:]
    /// Local book IDs are only for declining changes to a stale row.
    var rows: [SyncEpisode: UUID] = [:]
    /// True when the merge was made without the feeds (the host's not loaded yet) while the
    /// winners hold feed keys: none of those was applied, so the host applies again later.
    var waitsForFeeds = false

    /// Whether the merge changes no feed.
    var isEmpty: Bool { feedsToAdd.isEmpty && feedsToChange.isEmpty && feedsToRemove.isEmpty && edits.isEmpty && waiting.isEmpty }

    /// A refresh or download can finish while the engine computes a merge. If
    /// the waiting item now has a home, use the normal merge on the new row.
    /// Unchanged arrays share storage. Inspect only listings that changed.
    func hasArrival(from start: Library, to current: Library, before: [UUID: FeedRecord], now: [UUID: FeedRecord]) -> Bool {
        guard !waiting.isEmpty else { return false }
        if start.books != current.books || start.feedShelf.rows != current.feedShelf.rows {
            for row in [current.books, current.feedShelf.rows].joined() {
                guard let link = row.feedLink else { continue }
                let episode = SyncEpisode(feedID: link.feedID, itemID: link.itemID)
                if rows[episode] == nil && waiting[episode] != nil { return true }
            }
        }
        for (id, record) in now where record.items != before[id]?.items {
            let previous = Set(before[id]?.items.map(\.id) ?? [])
            for item in record.items where !previous.contains(item.id) {
                if waiting[SyncEpisode(feedID: id, itemID: item.id)]?.mark != nil { return true }
            }
        }
        return false
    }
}

/// What of a merge did not land in the feeds (FR56): offered again at a later sync.
struct SyncFeedRefusals: Equatable, Sendable {
    /// Feeds that wait whole: one whose own change did not land, or whose record isn't on disk yet.
    var feeds: Set<UUID> = []
    /// Single keys: the mark of one episode, such as the deletion of one still open, or the setting of a feed that a
    /// person changed during the merge. What else came for the feed did land, and the baseline must know it: a bookmark
    /// deleted or a mark taken back meanwhile would be put back otherwise, and another device's setting sent as one made
    /// here, over a later one.
    var keys: Set<SyncKey> = []

    /// Whether `key` waits.
    func holds(_ key: SyncKey) -> Bool {
        keys.contains(key) || key.subscription.map(feeds.contains) == true
    }
}

/// The pure merge: what changed locally, and what a merged state does to a
/// library. `changes(from:to:atLaunch:)` is in SyncProjection.swift and
/// `apply(_:to:voices:)` in SyncApplier.swift.
enum SyncMerge {}

// MARK: - Stored formats

/// `store.json`: names the sync folder's store.
struct SyncStoreFile: Codable, Equatable, Sendable {
    var formatVersion: Int
    var storeID: UUID
    var created: Date
    var createdBy, createdByVersion: String
}

/// `Devices/<id>/device.json`: the one file a device replaces.
struct SyncDeviceFile: Codable, Equatable, Sendable {
    var formatVersion: Int
    var deviceID, name, platform, appVersion: String
    var lastSeq: Int
    var updated: Date
}

/// `<seq>.changes.json` and `<seq>.snapshot.json`.
struct SyncChangeFile: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case changes, snapshot }
    var formatVersion: Int
    var deviceID: String
    var incarnation: UUID
    var seq: Int
    var kind: Kind
    var count: Int
    var entries: [SyncEntry]
}

/// `Books/<id>/<sha256>.manifest.json`: a book's files and their blobs.
struct StoreManifest: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        /// `role` is content, record, or other.
        var path, sha256, blob, role: String
        var size: Int64
        /// True only for a source named like a text cache (B141). An
        /// older writer also says "content" but can send stale bytes.
        var cacheNamedSource: Bool?
    }
    var formatVersion: Int
    var bookID: UUID
    var files: [File]
    /// The versions this one was made from, by their manifests' names, the newest first, and `beginning` after the
    /// first: whoever made it had taken each of them. So a version that isn't among them was made at the same time on
    /// another device (B161, `fork(named:from:)`). Nil from TextMouth 0.6.10 and earlier, which don't say.
    var madeFrom: [String]?
    /// Those of `madeFrom` that the book's own file here was made without. The device that made this version had changed the
    /// file before it saw them, and its own stayed in use. So a device that still holds one of them keeps its file, and its
    /// listener is told, as where two versions were made at the same time (FU104). TextMouth 0.6.12 and earlier pass over
    /// it, and drop it from the versions they make.
    var madeWithout: [String]?
    /// A description or transcript this version carries over from a different line of versions (B366), or the book's one file
    /// (B370). Only the file of this name and digest went on from those versions. The book itself needn't have. Where it
    /// waited to go up with another device's version, the first one named is the one that had this very file (B369).
    struct CarriedFile: Codable, Equatable, Sendable {
        var sha256: String
        var versions: [String]
    }
    /// By path, the earlier versions of just these files. TextMouth 0.6.17 and earlier pass over the key and drop it on
    /// writing. Every version made since has it, empty where there is nothing to say, so one without it is an older
    /// TextMouth's, which can have put words of its own over another device's (`StoreUpdatePlan.WordsGivingWay`, B369).
    var carriedFrom: [String: CarriedFile]?
    /// The file that opens the book on the device that made this version, by its name at the top of the package. Only where
    /// the version holds several that could (`rowNames(in:)`), so that the others open the same one (B237). TextMouth
    /// 0.6.11 and earlier pass over it, and open the first by name.
    var opens: String?

    /// What stands in `madeFrom` before a book's first version. It names no manifest.
    static let beginning = "beginning"
    /// The most versions `madeFrom` names, so a book edited every day for years keeps a small manifest.
    static let mostVersionsNamed = 100
}

/// `.storeCopy.json` in a book's package: its manifest and which files are here.
struct StorePointer: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        var path, sha256: String
        var size, modified: Int64
        /// False for a file that is away: only the sync folder has it, and a download brings it. A file that is gone from
        /// the package counts as away too (`StorePointer.markingMissingFilesAway`), unless TextMouth itself deleted it.
        var onThisDevice: Bool
        /// Only for a content file with a reserved spelling. The local
        /// record can still name a placeholder during a stopped fetch.
        var reservedContent: Bool?
        /// True for a confirmed content.md.* source. Nil on old pointers.
        /// False keeps the digest of a source a peer failed to list, so
        /// the next backup can restore it without losing the common copy.
        var cacheNamedSource: Bool?
    }
    var formatVersion: Int
    var storeID, bookID: UUID
    var manifest: String
    var uploaded: String?
    var files: [File]
    /// The files listed as here that TextMouth itself deleted, such as a track that an edit replaced: each one's path, with
    /// the path of the file that took its place, or "". They stay listed until the book's next version, which lacks them,
    /// has gone up (B38). Nothing else that makes a file go missing here deletes it on another device (B203).
    var deleted: [String: String]?
    /// `StoreManifest.madeFrom` of the version `manifest` names, so that the next one says it without reading that (B161).
    var madeFrom: [String]?
    /// Those of the version `manifest` names and the ones before it that the book's own file in use here was made without
    /// (`StoreManifest.madeWithout`), so that the next version says it.
    var madeWithout: [String]?
    /// As in the manifest, including the line of a file that stays here as another device's version comes in, and waits to go
    /// up (`hasWaiting`). Where the package has another than the one named, somebody put it back, and the next version says
    /// so (`StoreBackup.back`).
    var carriedFrom: [String: StoreManifest.CarriedFile]?
    /// True where this device made that version itself, and nil where it took it from another. So it is the one to keep a
    /// copy of a file that only the sync folder has any more (B161).
    var madeHere: Bool?
    /// True once a TextMouth that notes what it deletes (`deleted`, B203) has written this pointer. One that 0.6.10 or
    /// earlier wrote last hasn't got it, since they pass over a key they don't know, and only for that one may a file be
    /// gone because TextMouth replaced it and didn't say (`replacedUnnoted`, B235).
    var notesDeletions: Bool?
    /// What this device was doing with the package, so that a stop between two of its steps isn't taken for a change that
    /// a person made here (B236). TextMouth 0.6.11 and earlier pass over both, and drop them when they write the pointer.
    var recording: Recording?
    var arriving: Arrival?
    /// Between installing two conflicting files and telling the listener, whether this device's file is in use.
    /// Nil once told. Local to this package. Older apps ignore it and drop it when they write the pointer (FU109).
    var keptBothUsingOwnFile: Bool?
    /// This version changed a file used to form the text without changing the book itself. If the library
    /// still asks to apply this version after a stop, the row needs its text again (FU109). Local, like the notice above.
    var readingFilesChanged: Bool?
    /// The files of the version `manifest` names that this volume can't hold, since it ignores capitals and has another file
    /// by that name (B176, `StoreManifest.split`). They stay in the book: the next version made here lists them as they are.
    /// TextMouth 0.6.11 and earlier pass over this key and drop it. In a pointer of the `replacementVersion`, also those
    /// that a replacement found away, whatever their names.
    var unheld: [StoreManifest.File]?

    /// The `formatVersion` of the pointer that Replace Existing hands on where files of the old copy were only in the sync
    /// folder, and sync was off, so that nothing could bring them (B255). The new copy stands in for the book's own. The
    /// others wait in `unheld` for the book's next version, or are still to be learned from the version the pointer names,
    /// for a book never downloaded here, whose pointer lists none (`StoreFetch.learningFiles`).
    ///
    /// TextMouth 0.6.12 and earlier would drop those files from the book on every device. To them this is no pointer, so
    /// they send nothing of such a book.
    static let replacementVersion = 2

    /// The version made from this package's files that is about to become the book's newest. What the package holds is
    /// that version, or was changed since, even while `manifest` names the one before it.
    struct Recording: Codable, Equatable, Sendable {
        var manifest: String
        /// True once Replace Existing has handed this pointer to a new package, which has none of that version's files.
        var isReplaced: Bool?
    }

    /// Another device's version on its way into this package.
    struct Arrival: Codable, Equatable, Sendable {
        /// Its files, as they are listed once they are in place.
        var files: [File]
        /// True where both devices had changed the book's file, until the listener is told (B161).
        var keptBothFiles: Bool?
        /// The names of those of the book's own files that are in place already and that the version here has none of. The
        /// files that they replace may still be here (`StoreFetch.takingBackLanded`).
        var landed: [String]?
    }
    static let fileName = ".storeCopy.json"
}
