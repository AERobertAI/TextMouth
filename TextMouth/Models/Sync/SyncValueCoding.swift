import Foundation
import TextMouthBase

/// How a value of the library becomes a `JSONValue` in a sync entry, and
/// back (FR43). One place holds it, so the projection, the applier, and the
/// change files agree on every byte: sorted keys, and dates written to the
/// second as ISO 8601 text.
enum SyncValueCoding {
    /// An encoder with the formats' fixed settings: sorted keys, dates to the second.
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    /// A decoder that reads what `makeEncoder()` wrote.
    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The value of `thing`, or `.null` when it cannot be encoded (which a
    /// value of the library's own types never fails to be). A caller that makes
    /// many values passes one `encoder` for all.
    static func json<Thing: Encodable>(_ thing: Thing, using encoder: JSONEncoder? = nil) -> JSONValue {
        guard let data = try? (encoder ?? makeEncoder()).encode(thing),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return .null }
        return value
    }

    /// The `Thing` that `value` holds, or nil when it holds none.
    static func decode<Thing: Decodable>(_ type: Thing.Type, from value: JSONValue) -> Thing? {
        guard let data = try? makeEncoder().encode(value) else { return nil }
        return try? makeDecoder().decode(type, from: data)
    }

    /// A date as the text a value holds it in, to the second.
    static func json(date: Date?, using encoder: JSONEncoder? = nil) -> JSONValue {
        date.map { json($0, using: encoder) } ?? .null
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
        guard let data = try? makeEncoder().encode(value) else { return "" }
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

    /// The value of `bookmark`.
    init(_ bookmark: Bookmark) {
        chapterIndex = bookmark.chapterIndex
        characterOffset = bookmark.characterOffset
        label = bookmark.label
        dateCreated = bookmark.dateCreated
        anchor = bookmark.anchor
    }

    /// The bookmark this value makes, numbered `number`.
    func bookmark(id: UUID, number: Int) -> Bookmark {
        Bookmark(
            id: id, number: number, chapterIndex: chapterIndex, characterOffset: characterOffset,
            label: label, dateCreated: dateCreated, anchor: anchor
        )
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
        skipped = book.skippedHeadings ?? []
        ids = book.skippedHeadingIDs ?? []
        waiting = book.waitingSkippedHeadings ?? []
    }

    /// Writes the three lists to `book`, an empty one as none.
    ///
    /// A skip that waited on the other device, whose text lacks its heading, is written as one that names it: the text here
    /// may have the heading. The book's next load then looks for it by its words, as for every skip, and lets it wait here
    /// if they are not there (`PlaceRelocator.relocate(_:within:)`). Written as waiting, it would name its heading again
    /// only at the very numbers it had on the device where it was skipped (B211).
    func write(to book: inout Book) {
        if skipped.isEmpty, !ids.isEmpty {
            // A row that holds IDs alone, as an older build wrote it.
            book.skippedHeadingIDs = ids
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
    func skipsTheSame(as other: SyncSkippedHeadingsValue) -> Bool {
        let mine = choices
        var left = other.choices
        // IDs that name no heading are in neither list, so two empty ones say nothing.
        guard !mine.isEmpty, mine.count == left.count else { return false }
        return mine.allSatisfy { skip in
            guard let place = left.firstIndex(where: skip.isOfSameHeading) else { return false }
            left.remove(at: place)
            return true
        }
    }

    /// Every heading the listener chose to skip: those the text has, by the headings or the IDs alone, and those that wait.
    private var choices: [SkippedHeading] {
        (SkippedHeading.inStep(with: ids, keeping: skipped) ?? []) + waiting
    }
}

private extension SkippedHeading {
    /// Whether this skip and `other` are of one heading, perhaps in two versions of the book's text: by its ID in one text,
    /// and otherwise by its words, those around its start. A new version may name the heading otherwise, or give it another
    /// level, and may change what stands on one side of it, but not all of that at once: then the two count as different.
    func isOfSameHeading(as other: SkippedHeading) -> Bool {
        guard unknownKeys == other.unknownKeys else { return false }
        if id == other.id { return true }
        guard let words = anchor, let others = other.anchor else { return false }
        let sameAfter = !words.after.isEmpty && words.after == others.after
        if sameAfter && words.before == others.before { return true }
        let sameBefore = !words.before.isEmpty && words.before == others.before
        return level == other.level && label == other.label && (sameAfter || sameBefore)
    }
}
