import Foundation
import TextMouthBase

extension UnknownKeys {
    /// An unreadable value occupies its original slot instead of being
    /// saved as the displayed default.
    func writeKeepingUnreadable<Value: Encodable, Key: CodingKey>(
        _ value: Value?, _ key: Key, to container: inout KeyedEncodingContainer<Key>
    ) throws {
        try UnreadableFields.write(value, saved: unreadable[key.stringValue], key, to: &container)
    }
}

/// These saved values do not change the visible
/// choices or their equality. Keep them beside the usable defaults.
///
/// There are hardly ever any. Yet some fifty types hold these fields deep
/// inside them, and each copies and destroys every reference in there by
/// code of its own, so there is only one, nil while nothing is kept (R08).
struct UnreadableFields: Hashable, Sendable {
    /// All that is kept, as one value.
    private struct Values: Sendable {
        var whole: JSONValue?
        var fields: [String: JSONValue] = [:]
        var entries: [(position: Int, value: JSONValue)] = []

        /// Whether there is nothing to keep.
        var isEmpty: Bool { whole == nil && fields.isEmpty && entries.isEmpty }
    }

    /// What is kept, or nil when that is nothing.
    private var kept: Boxed<Values>?

    /// What is kept, to read or to change.
    private var values: Values {
        get { kept?.wrappedValue ?? Values() }
        _modify {
            // Out of its box while it changes, so that a list of many entries is added to in place.
            var changed = values
            kept = nil
            defer { kept = changed.isEmpty ? nil : Boxed(wrappedValue: changed) }
            yield &changed
        }
    }

    /// The owner's saved value as a whole, when it is of another kind than
    /// this version reads, or has keys that this version does not know.
    var whole: JSONValue? {
        get { values.whole }
        set { values.whole = newValue }
    }
    /// The values under known keys that this version cannot read, by key.
    var fields: [String: JSONValue] {
        get { values.fields }
        _modify { yield &values.fields }
    }
    /// The entries of a saved list that this version cannot read, each with
    /// its place in the list.
    var entries: [(position: Int, value: JSONValue)] {
        get { values.entries }
        _modify { yield &values.entries }
    }

    /// Whether the owner represents all of its saved data.
    var isEmpty: Bool { kept == nil }

    /// Compare only the owner's usable values.
    static func == (lhs: Self, rhs: Self) -> Bool { true }

    /// Kept data contributes nothing to the owner's hash.
    func hash(into hasher: inout Hasher) {}

    /// Keep a future option object whole if it also has new keys.
    /// Nested options may be outside the index's unknown-key scan.
    /// These operations work the same for every record. As in LenientFields,
    /// keep a single implementation across the keys and value types.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    mutating func keepExtras<Key: CodingKey>(_ type: Key.Type, from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        if container.allKeys.contains(where: { Key(stringValue: $0.stringValue) == nil }) {
            whole = try JSONValue(from: decoder)
        }
    }

    /// Read a known key, keeping an unrecognized value beside its fallback.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    mutating func read<Value: Decodable, Key: CodingKey>(
        _ type: Value.Type, _ key: Key, in container: KeyedDecodingContainer<Key>
    ) throws -> Value? {
        guard container.contains(key) else { return nil }
        if let value = try? container.decode(type, forKey: key) { return value }
        fields[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
        return nil
    }

    /// Lets the listener's own choice take the place of what was kept under its key. An object kept whole for the other
    /// keys it has takes the choice in; nil, no choice, takes the key out of it.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    mutating func choose(_ value: JSONValue?, _ key: some CodingKey) {
        guard !isEmpty else { return }
        fields[key.stringValue] = nil
        guard case .object(var members)? = whole else { return whole = nil }
        members[key.stringValue] = value
        whole = .object(members)
    }

    /// Write the value in its original slot, including a saved null.
    func write<Value: Encodable, Key: CodingKey>(
        _ value: Value?, _ key: Key, to container: inout KeyedEncodingContainer<Key>
    ) throws {
        try Self.write(value, saved: fields[key.stringValue], key, to: &container)
    }

    /// Use the same encoding rule for a list and a book's fields.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    static func write<Value: Encodable, Key: CodingKey>(
        _ value: Value?, saved: JSONValue?, _ key: Key, to container: inout KeyedEncodingContainer<Key>
    ) throws {
        if let saved {
            try container.encode(saved, forKey: key)
        } else {
            try container.encodeIfPresent(value, forKey: key)
        }
    }
}

// MARK: - The Reading List (FR09)

/// The reading list: books from anywhere in the library, in an order the
/// user arranges, and what a book opened from the list does when it ends
/// (FR09). The user asked on October 7, 2026 for "a reading list feature
/// ... which in most ways will act like a manually reorderable folder view
/// but the books can come from anywhere", with options for how to continue
/// and for skipping finished books.
///
/// The list names its books by ID, so a book stays in it wherever it is
/// moved, and holds each book at most once. It is saved in library.json
/// with the rest of the index (`Library.readingList`); a book removed from
/// the library leaves it (`Library.removeBook(id:)`).
struct ReadingList: Codable, Equatable, Sendable, KeepsUnknownKeysBesideSynthesizedCoding {

    // MARK: Options

    /// What a book opened from the reading list does when it ends: play the
    /// book below it in the list, play the book above it, or stop. "Below"
    /// and "above" are where the books are in the list as it is shown and
    /// spoken, which the user found clearer than "next" and "previous".
    enum Continuation: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Play the book after this one in the list: the default.
        case playBookBelow
        /// Play the book before this one in the list.
        case playBookAbove
        /// Stop at the end of the book.
        case stop

        /// The option's identity, for the options bar's picker.
        var id: String { rawValue }

        /// The option's name, as the options bar's picker shows and speaks
        /// it. Saved under its raw value, never under these words, so the
        /// words can change without losing anyone's choice, and localized
        /// (FR35).
        var title: String {
            switch self {
            case .playBookBelow:
                // Translators: When a book ends pop-up choice (Reading List and folder): play next book in list/folder.
                return InterfaceText.line("common.playTheBookBelow", "Play the book below")
            case .playBookAbove:
                // Translators: When a book ends pop-up choice (Reading List and folder): play previous book in list/folder.
                return InterfaceText.line("common.playTheBookAbove", "Play the book above")
            case .stop:
                return CommonWording.stop
            }
        }

        /// The way through the list the option continues, or nil for Stop.
        var direction: Direction? {
            switch self {
            case .playBookBelow: return .down
            case .playBookAbove: return .up
            case .stop: return nil
            }
        }
    }

    /// A way through the list: down, toward its end, to the book after;
    /// up, toward its start, to the book before.
    enum Direction: CaseIterable, Sendable {
        /// Toward the start of the list: the book above.
        case up
        /// Toward the end of the list: the book below.
        case down

        /// The other way: down for up, up for down.
        var opposite: Direction {
            self == .up ? .down : .up
        }

        /// The step through the list's positions: -1 up, +1 down.
        var step: Int {
            self == .up ? -1 : 1
        }

        /// The direction of a step as Move Book Up and Move Book Down give
        /// it: up for a negative step, down for a positive one, and nil for
        /// none.
        init?(step: Int) {
            if step < 0 {
                self = .up
            } else if step > 0 {
                self = .down
            } else {
                return nil
            }
        }
    }

    // MARK: Contents

    /// The books in reading order, by ID, each at most once. Only the
    /// list's own operations change it, and each keeps every ID once.
    private(set) var bookIDs: [UUID] {
        // The listener's list takes the place of one this version can't read. Single entries kept among its books stay.
        didSet {
            guard bookIDs != oldValue else { return }
            unreadable.whole = nil
            unreadable.fields[CodingKeys.bookIDs.rawValue] = nil
        }
    }
    /// What a book opened from the list does when it ends.
    var continuation: Continuation { didSet { unreadable.choose(.string(continuation.rawValue), CodingKeys.continuation) } }
    /// Whether continuing passes over the books already finished.
    var skipsFinished: Bool { didSet { unreadable.choose(.bool(skipsFinished), CodingKeys.skipsFinished) } }
    /// Whether a book on the list leaves it as soon as it is finished
    /// (the user, November 13, 2026: "there really should be an option in
    /// the reading list screen to remove books as you finish them from the
    /// list"). Off by default, and for a list saved before the option
    /// existed; it acts on books finished from the moment it is turned on,
    /// and takes off none already finished.
    var removesFinished: Bool { didSet { unreadable.choose(.bool(removesFinished), CodingKeys.removesFinished) } }
    /// The voice, speed, and pitch the list keeps of its own (FR23), for the
    /// books opened from it that keep none. Nil while they are switched off,
    /// and then not written.
    var playbackScope: PlaybackScope? {
        didSet { unreadable.choose(playbackScope.map { SyncValueCoding.json($0) }, CodingKeys.playbackScope) }
    }
    /// The keys of the list in library.json that this TextMouth does not
    /// know (V04, `UnknownKeys`), as an option a later TextMouth adds is,
    /// written back as they were; none in a list made here. It is not one
    /// of the coding keys below, so the list's own coding passes it over:
    /// `Library` reads and writes them beside the list's fields
    /// (`WithUnknownKeys`).
    var unknownKeys = UnknownKeys()
    /// Entries and options we could not decode survive unrelated saves. An
    /// option the listener sets takes the place of the one kept for it.
    var unreadable = UnreadableFields()

    /// Whether `name` is a key of the stored list that this version knows
    /// (`KeepsUnknownKeysBesideSynthesizedCoding`).
    static func isCodingKey(_ name: String) -> Bool {
        CodingKeys(stringValue: name) != nil
    }

    /// What the stored list holds, for the scan that says whether a file
    /// can hold unknown keys (`StoredKeyScan`).
    static let keySchema = StoredKeySchema(isKnown: { ReadingList.isStoredKey($0) })

    /// A list of `bookIDs`, in that order and each kept once, with the
    /// given options: by default empty, continuing to the book below,
    /// skipping finished books, and keeping them on the list.
    init(
        bookIDs: [UUID] = [],
        continuation: Continuation = .playBookBelow,
        skipsFinished: Bool = true,
        removesFinished: Bool = false
    ) {
        self.bookIDs = Self.firstOccurrences(of: bookIDs)
        self.continuation = continuation
        self.skipsFinished = skipsFinished
        self.removesFinished = removesFinished
    }

    /// Put each hidden entry behind the nearest preceding book that
    /// remains, both after a local edit and after a sync.
    func keeping(_ localOnly: Set<UUID>, in order: [UUID]) -> [UUID] {
        guard !localOnly.isEmpty else { return order }
        let listed = Set(order)
        // The retained entries behind each book, in their order; under nil, the ones at the top.
        var following: [UUID?: [UUID]] = [:]
        var book: UUID?
        for id in bookIDs {
            if localOnly.contains(id), !listed.contains(id) {
                following[book, default: []].append(id)
            } else if listed.contains(id) {
                book = id
            }
        }
        return (following[nil] ?? []) + order.flatMap { [$0] + (following[$0] ?? []) }
    }

    /// Restore entries that were absent from the editable list.
    mutating func keepHidden(_ ids: Set<UUID>, from original: ReadingList) {
        bookIDs = original.keeping(ids, in: bookIDs)
    }

    // MARK: Membership

    /// Whether the list holds the book `id`.
    func contains(_ id: UUID) -> Bool {
        bookIDs.contains(id)
    }

    /// Appends each of `ids` the list does not hold yet to its end, in the
    /// order given and each once. Returns the IDs appended.
    @discardableResult
    mutating func append(_ ids: [UUID]) -> [UUID] {
        var held = Set(bookIDs)
        let appended = ids.filter { held.insert($0).inserted }
        bookIDs += appended
        return appended
    }

    /// Takes the books `ids` names off the list, keeping the others in
    /// their order. Returns the IDs taken off, in the list's order.
    @discardableResult
    mutating func remove(_ ids: Set<UUID>) -> [UUID] {
        let removed = bookIDs.filter { ids.contains($0) }
        guard !removed.isEmpty else { return [] }
        bookIDs.removeAll { ids.contains($0) }
        return removed
    }

    /// Puts the book `replacement` in the place of the book `id`, as a book
    /// replaced by a new copy of itself keeps its place (FR09). Should the
    /// list hold `replacement` elsewhere already, that place gives way, so
    /// each book is held once. Returns whether the list held `id`; when it
    /// did not, nothing changes.
    @discardableResult
    mutating func replace(_ id: UUID, with replacement: UUID) -> Bool {
        guard let position = bookIDs.firstIndex(of: id) else { return false }
        bookIDs = bookIDs.enumerated().compactMap { index, held in
            if index == position {
                return replacement
            }
            return held == replacement ? nil : held
        }
        return true
    }

    /// Keeps only the books `existing` holds, in their order, as the list
    /// is shown: an ID naming no book in the library is left out. Returns
    /// whether any was.
    @discardableResult
    mutating func keepOnly(_ existing: Set<UUID>) -> Bool {
        let count = bookIDs.count
        bookIDs.removeAll { !existing.contains($0) }
        return bookIDs.count != count
    }

    // MARK: Order

    /// Moves the book `id` one place in `direction`, changing places with
    /// the book beside it, as Move Book Up and Move Book Down do. Returns
    /// its new position, or nil, changing nothing, when the list does not
    /// hold it or it is already first (up) or last (down).
    @discardableResult
    mutating func move(_ id: UUID, _ direction: Direction) -> Int? {
        guard let position = bookIDs.firstIndex(of: id) else { return nil }
        let destination = position + direction.step
        guard bookIDs.indices.contains(destination) else { return nil }
        bookIDs.swapAt(position, destination)
        return destination
    }

    /// Moves the books at the positions `source` so that they come, in
    /// their order, before the book that was at `destination` before the
    /// move, or at the end when `destination` is the count: what a drag in
    /// the list does, as SwiftUI's `move(fromOffsets:toOffset:)` moves a
    /// list's rows. Returns false, changing nothing, when `source` is empty
    /// or a position is outside the list.
    @discardableResult
    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) -> Bool {
        guard !source.isEmpty,
              source.allSatisfy({ bookIDs.indices.contains($0) }),
              (0...bookIDs.count).contains(destination) else { return false }
        let moving = source.map { bookIDs[$0] }
        var staying = bookIDs.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        // The books taken out ahead of the destination no longer count
        // toward its position, which therefore lies within what stays.
        let insertion = destination - source.count(in: 0..<destination)
        staying.insert(contentsOf: moving, at: min(max(insertion, 0), staying.count))
        bookIDs = staying
        return true
    }

    // MARK: Neighbors

    /// The nearest book after `id` (down) or before it (up) that
    /// `isEligible` accepts; nil when the list does not hold `id`, or holds
    /// no such book that way.
    func neighbor(of id: UUID, _ direction: Direction, where isEligible: (UUID) -> Bool) -> UUID? {
        ListNeighbors.neighbor(of: id, direction, in: bookIDs, where: isEligible)
    }

    // MARK: Coding

    /// The keys of the list in library.json. A TextMouth older than
    /// `removesFinished` reads a list with that key all the same: it names
    /// only the keys it knows and ignores the rest, and so loses the option
    /// (reads as off) should it save the list. From V04 on a TextMouth
    /// keeps the keys it does not know (`unknownKeys`), so that one keeps
    /// such an option through its saves.
    private enum CodingKeys: String, CodingKey {
        case bookIDs, continuation, skipsFinished, removesFinished, playbackScope
    }

    /// Reads a saved list, leniently, so the list can never make the whole
    /// library index unreadable: an ID that cannot be read is skipped and
    /// the rest kept, an ID listed twice is kept once, where it first
    /// appears, and an option that is missing or unknown, as a later
    /// version might write, reads as its default.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var ids: [UUID] = []
        var kept = UnreadableFields()
        if var entries = try? container.nestedUnkeyedContainer(forKey: .bookIDs) {
            while !entries.isAtEnd {
                if let id = try? entries.decode(UUID.self) {
                    ids.append(id)
                } else {
                    // Failed unkeyed decodes do not advance the container.
                    let position = entries.currentIndex
                    kept.entries.append((position, try entries.decode(JSONValue.self)))
                }
            }
        } else if container.contains(.bookIDs) {
            kept.fields[CodingKeys.bookIDs.rawValue] = try container.decode(JSONValue.self, forKey: .bookIDs)
        } else {
            // A future list may rename its membership key. A sound empty
            // list has an explicit empty array. Do not invent one here.
            kept.whole = try JSONValue(from: decoder)
        }
        bookIDs = Self.firstOccurrences(of: ids)
        continuation = try kept.read(Continuation.self, .continuation, in: container) ?? .playBookBelow
        skipsFinished = try kept.read(Bool.self, .skipsFinished, in: container) ?? true
        removesFinished = try kept.read(Bool.self, .removesFinished, in: container) ?? false
        playbackScope = try kept.read(PlaybackScope.self, .playbackScope, in: container)
        unreadable = kept
    }

    /// Keep unreadable entries in their original slots as far as edits
    /// permit. A sound list is written key by key, its scope only when set.
    func encode(to encoder: Encoder) throws {
        if let whole = unreadable.whole {
            // WithUnknownKeys may already have opened a keyed container
            // for this object. Do not request a second, single-value one.
            if case .object(let fields) = whole {
                var saved = encoder.container(keyedBy: AnyCodingKey.self)
                for (name, value) in fields { try saved.encode(value, forKey: AnyCodingKey(name)) }
                return
            }
            try whole.encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        if unreadable.entries.isEmpty {
            try unreadable.write(bookIDs, .bookIDs, to: &container)
        } else {
            var entries = container.nestedUnkeyedContainer(forKey: .bookIDs)
            var known = bookIDs.makeIterator()
            for kept in unreadable.entries {
                while entries.count < kept.position, let id = known.next() { try entries.encode(id) }
                try entries.encode(kept.value)
            }
            while let id = known.next() { try entries.encode(id) }
        }
        try unreadable.write(continuation, .continuation, to: &container)
        try unreadable.write(skipsFinished, .skipsFinished, to: &container)
        try unreadable.write(removesFinished, .removesFinished, to: &container)
        try unreadable.write(playbackScope, .playbackScope, to: &container)
    }

    /// Keep each ID at its first position.
    private static func firstOccurrences(of ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }
}
