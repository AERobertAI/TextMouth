import Foundation
import TextMouthBase
import TextMouthParsers

/// How a value of the library becomes a `JSONValue` in a sync entry, and
/// back (FR43). One place holds it, so the projection, the applier, and the
/// change files agree on every byte: sorted keys, and dates written to the
/// second as ISO 8601 text.
enum SyncValueCoding {
    /// An encoder with the formats' fixed settings: sorted keys, dates to the second.
    static func makeEncoder() -> JSONEncoder {
        StoredJSON.encoder([.sortedKeys, .withoutEscapingSlashes], isoDates: true)
    }

    /// A decoder that reads what `makeEncoder()` wrote.
    static func makeDecoder() -> JSONDecoder {
        StoredJSON.decoder(isoDates: true)
    }

    // Keep the per-value coders private so no file reader can change their options.
    // JSONValue reads a date as text. Only decoding a typed Date uses the ISO strategy.
    private static let encoder = makeEncoder()
    private static let decoder = makeDecoder()

    /// The value of `thing`, or `.null` when it cannot be encoded (which a
    /// value of the library's own types never fails to be).
    static func json<Thing: Encodable>(_ thing: Thing) -> JSONValue {
        guard let data = try? encoder.encode(thing),
              let value = try? decoder.decode(JSONValue.self, from: data) else { return .null }
        return value
    }

    /// The `Thing` that `value` holds, or nil when it holds none.
    static func decode<Thing: Decodable>(_ type: Thing.Type, from value: JSONValue) -> Thing? {
        guard let data = try? encoder.encode(value) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    /// A date as the text a value holds it in, to the second.
    static func json(date: Date?) -> JSONValue {
        date.map { json($0) } ?? .null
    }

    /// The date a value holds, or nil for `.null` or text that is no date.
    static func date(from value: JSONValue) -> Date? {
        decode(Date.self, from: value)
    }

    /// A number as a value: a whole number is an integer, as a file reads it
    /// back, so a value compares equal to one read from a file.
    static func number(_ number: Double?) -> JSONValue {
        guard let number, number.isFinite else { return .null }
        if number == number.rounded(), abs(number) < 1e15 { return .integer(Int64(number)) }
        return .number(number)
    }

    /// The number a value holds, whole or not; nil for any other value.
    static func double(from value: JSONValue) -> Double? {
        switch value {
        case .integer(let whole): return Double(whole)
        case .number(let fraction): return fraction
        default: return nil
        }
    }

    /// A string, or `.null` for none.
    static func string(_ text: String?) -> JSONValue {
        text.map { .string($0) } ?? .null
    }

    /// An ID as the lower-case text a file holds, or `.null` for none.
    static func id(_ id: UUID?) -> JSONValue {
        id.map { .string($0.uuidString.lowercased()) } ?? .null
    }

    /// The ID a value holds as text; nil for `.null` or text that is no ID.
    static func uuid(from value: JSONValue) -> UUID? {
        value.stringValue.flatMap { UUID(uuidString: $0) }
    }

    /// `value` as JSON text with sorted keys: the same text for equal
    /// values on every device, which breaks a tie between two entries.
    static func canonicalText(of value: JSONValue) -> String {
        guard let data = try? encoder.encode(value) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// A bookmark as a sync entry holds it: everything but its `id`, which is in
/// the key, and its `number`, which removals renumber.
struct SyncBookmarkValue: Codable, Equatable, Sendable {
    var chapterIndex: Int
    var characterOffset: Int
    var label: String
    var dateCreated: Date
    var anchor: TextAnchor?
    /// A book sends this and `passage` as companion keys for older readers.
    /// An episode's bookmark keeps both in its own value.
    var audioPlace: AudioEditPlaces.Mark?
    /// The words of a passage that nobody recorded, which the bookmark's time can't name (FR113).
    var passage: TranscriptPassageMark?

    /// The value of `bookmark`.
    init(_ bookmark: Bookmark) {
        chapterIndex = bookmark.chapterIndex
        characterOffset = bookmark.characterOffset
        label = bookmark.label
        dateCreated = bookmark.dateCreated
        anchor = bookmark.anchor
        audioPlace = bookmark.audioPlace?.at == bookmark.place ? bookmark.audioPlace : nil
        if let words = bookmark.passage, words.belongs(toChapter: chapterIndex, cursor: characterOffset) { passage = words }
    }

    /// The bookmark this value makes, numbered `number`.
    func bookmark(id: UUID, number: Int) -> Bookmark {
        var mark = Bookmark(
            id: id, number: number, chapterIndex: chapterIndex, characterOffset: characterOffset,
            label: label, dateCreated: dateCreated, anchor: anchor
        )
        mark.audioPlace = audioPlace
        mark.passage = passage
        return mark
    }
}

extension SyncKey {
    /// Beside a bookmark: the recording that its time is of (B213).
    var audioPlaceKey: SyncKey? { companion("audioPlace") }

    /// Beside a bookmark: the unrecorded words that its time can't name (FR113).
    var passageKey: SyncKey? { companion("passage") }

    /// A missing passage on an older device's rename is no change. A move
    /// away from the time it names retires the mark, even on a device
    /// that misses the move and later receives the original time again.
    static func passageChange(for bookmark: JSONValue, previous: JSONValue?) -> JSONValue? {
        if let passage = bookmark["passage"] { return passage }
        guard let chapter = previous?["chapter"], let cursor = previous?["cursor"] else { return nil }
        if bookmark["chapterIndex"] == chapter, bookmark["characterOffset"] == cursor, bookmark["anchor"] == nil {
            return nil
        }
        return .null
    }

    /// 0.6.11 compares every bookmark member except the text anchor. Use
    /// a value it preserves without applying or answering it. File it under
    /// the bookmark's own ID. A later deletion leaves a book value behind
    /// on older devices, where it could otherwise bring a removed book back.
    private func companion(_ member: String) -> SyncKey? {
        guard case .bookmark(let book, let id) = self else { return nil }
        return .bookValue(id, name: member + book.uuidString.replacingOccurrences(of: "-", with: "").lowercased())
    }

    /// The book whose bookmark this key stands beside (`companion(_:)`), for its own ID is the bookmark's.
    var companionBook: UUID? {
        guard case .bookValue(_, let name) = self, name.count > 32 else { return nil }
        var digits = String(name.suffix(32))
        for place in [20, 16, 12, 8] { digits.insert("-", at: digits.index(digits.startIndex, offsetBy: place)) }
        return UUID(uuidString: digits)
    }

    /// An older version projects content through the fields it knows, so
    /// any extra field there would be lost and sent back as a new backup.
    static func audioChecksums(_ id: UUID) -> SyncKey {
        .bookValue(id, name: "audioChecksums")
    }

    /// Keep the old wire fields even in the baseline.
    func wireValue(_ value: JSONValue) -> JSONValue {
        let names: [String]
        switch self {
        case .bookmark: names = ["audioPlace", "passage"]
        case .book(_, .content): names = ["audioImportHash"]
        default: return value
        }
        guard case .object(var fields) = value else { return value }
        for name in names { fields[name] = nil }
        return .object(fields)
    }
}

extension SyncContent {
    /// Read the import checksum only for the corresponding recording.
    /// An older device can upload a new transcript or cover without
    /// repeating the companion. A replacement changes the audio checksum.
    static func read(_ value: JSONValue, checksums: JSONValue?) -> SyncContent? {
        guard var content = SyncValueCoding.decode(Self.self, from: value) else { return nil }
        guard content.format.isAudio, let original = checksums?["audioImportHash"]?.stringValue, !original.isEmpty,
              let file = checksums?["md5Hash"]?.stringValue, !file.isEmpty else { return content }
        // A repair to an older backup names that manifest alone. An
        // ordinary pair is good while this is still the same recording.
        if original == content.md5Hash, checksums?["manifest"]?.stringValue == content.manifest { content.md5Hash = file }
        if file == content.md5Hash { content.audioImportHash = original }
        return content
    }
}

/// A book's three lists of skipped headings as one value (the plan's
/// `skippedHeadings` key): the headings skipped by their place, the heading
/// IDs older builds read, and the skips that wait for a heading to come back.
struct SyncSkippedHeadingsValue: Codable, Equatable, Sendable {
    var skipped: [SkippedHeading]
    var ids: [String]
    var waiting: [SkippedHeading]

    /// The value of `book`'s three lists; none is an empty list.
    init(_ book: Book) {
        skipped = book.skipsForStorage ?? []
        ids = book.skippedHeadingIDs ?? []
        waiting = book.waitingSkippedHeadings ?? []
    }

    /// Writes the three lists to `book`, an empty one as none.
    ///
    /// A skip that waited on the other device, whose text lacks its heading, is written as one that names it: the text here
    /// may have the heading. The book's next load then looks for it by its words, as for every skip, and lets it wait here
    /// if they are not there (`PlaceRelocator.relocate(_:within:)`). Written as waiting, it would name its heading again
    /// only at the very numbers it had on the device where it was skipped (B211). A recording looks for no heading by its
    /// words, so what waits goes on waiting there (B250).
    func write(to book: inout Book) {
        if skipped.isEmpty, !ids.isEmpty {
            // A row that holds IDs alone, as an older build wrote it.
            book.takeLegacySkips(ids)
            book.waitingSkippedHeadings = SkippedHeading.stored(waiting)
        } else if book.format.isAudio {
            book.setSkippedHeadings(skipped)
            book.waitingSkippedHeadings = SkippedHeading.stored(waiting)
        } else {
            // The headings make the IDs, in step.
            book.setSkippedHeadings(skipped + waiting)
            book.waitingSkippedHeadings = nil
        }
    }

    /// Whether this value and `other` skip the same headings, each as its device's version of the book's text has them
    /// (B211). A device moves its skips with their headings when its text changes, so the lists of one choice differ in
    /// their numbers, in their order, and in which skips wait for a heading that one of the texts lacks. Taken for a
    /// change, the renumbered list was sent, dated now, and undid what the listener had skipped elsewhere since.
    ///
    /// In one text the IDs distinguish headings with the same words. In every text the choice includes how far the
    /// skip reaches, even where that heading has no subheading yet (FU144).
    func skipsTheSame(as other: SyncSkippedHeadingsValue) -> Bool {
        let mine = choices
        var left = other.choices, moved: [SkippedHeading] = []
        // IDs that name no heading are in neither list, so two empty ones say nothing.
        guard !mine.isEmpty, mine.count == left.count else { return false }
        // Each of `other`'s is taken once: first those with the same IDs, then the others by their words.
        for skip in mine {
            guard let place = left.firstIndex(where: { $0.id == skip.id }) else { moved.append(skip); continue }
            guard left.remove(at: place).hasSameChoice(as: skip) else { return false }
        }
        if moved.isEmpty { return true }
        return !isOfOneText(as: other) && moved.allSatisfy { skip in
            guard let place = left.firstIndex(where: skip.isOfSameHeading) else { return false }
            left.remove(at: place)
            return true
        }
    }

    /// Whether the two lists are known to number one text: a heading in both has one ID, the same words around it, and the
    /// same share of the book before it. A text of another length gives another share, except at its very start. A skip
    /// that waits says nothing, since it keeps the numbers of a text that is gone.
    private func isOfOneText(as other: SyncSkippedHeadingsValue) -> Bool {
        skipped.contains { mine in
            guard let anchor = mine.anchor, anchor.fraction > 0, anchor.fraction < 1 else { return false }
            return other.skipped.contains { theirs in
                theirs.id == mine.id && theirs.anchor.map {
                    ($0.fraction, $0.before, $0.after) == (anchor.fraction, anchor.before, anchor.after)
                } == true
            }
        }
    }

    /// A recording can renumber a heading and change its level. Its words and the listener's choice travel together.
    struct Label: Hashable {
        let words: String
        let includesSubheadings: Bool
    }

    /// The headings skipped in the text and its recording, each once (`NarratedPlaces`).
    var labels: Set<Label> {
        Set(choices.map { Label(words: $0.label.whitespaceCollapsed, includesSubheadings: $0.includesSubheadings) })
    }

    /// Every heading the listener chose to skip: those the text has, by the headings or the IDs alone, and those that wait.
    private var choices: [SkippedHeading] {
        (SkippedHeading.inStep(with: ids, keeping: skipped) ?? []) + waiting
    }
}

private extension SkippedHeading {
    /// Measuring a section or finding its new words is housekeeping. Changing its reach is a listener's choice.
    func hasSameChoice(as other: SkippedHeading) -> Bool {
        includesSubheadings == other.includesSubheadings && unknownKeys == other.unknownKeys
    }

    /// Whether this skip and `other` are of one heading in two versions of the book's text, by the words around its start.
    /// A new version may name the heading otherwise, or give it another level, and may change what stands on one side of
    /// it, but not all of that at once: then the two count as different.
    ///
    /// The words are compared as the search for a moved heading compares them (`TextAnchorFinder.findHeading`), without the
    /// spaces and signs between them. A heading that it found again would otherwise be another one here where a new
    /// version only breaks its lines otherwise, and two open devices would answer each other's lists for ever.
    func isOfSameHeading(as other: SkippedHeading) -> Bool {
        guard hasSameChoice(as: other), let mine = anchor, let theirs = other.anchor else { return false }
        let words = TextAnchorFinder.Quote(mine), others = TextAnchorFinder.Quote(theirs)
        let name = FineWords.keys(in: label), enough = words.counted(TextAnchorFinder.sectionProofWords)
        let sameAfter = !mine.after.isEmpty && mine.after == theirs.after
            || Self.agree(words.after, others.after, inAtLeast: name.count + enough)
        let sameBefore = !mine.before.isEmpty && mine.before == theirs.before
            || Self.agree(words.before.reversed(), others.before.reversed(), inAtLeast: enough)
        if sameAfter && (sameBefore || mine.before.isEmpty && theirs.before.isEmpty) { return true }
        return (sameAfter || sameBefore) && level == other.level && name == FineWords.keys(in: other.label)
    }

    /// Whether two runs of words, each from the heading outward, are the same as far as both go, in `least` words or more.
    /// Each was cut at a number of characters, so that other spaces leave one of them shorter.
    private static func agree(_ one: [UInt64], _ other: [UInt64], inAtLeast least: Int) -> Bool {
        let shared = min(one.count, other.count)
        return shared >= least && one.prefix(shared) == other.prefix(shared)
    }
}
