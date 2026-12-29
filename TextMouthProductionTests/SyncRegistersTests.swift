import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The registers' merge (FR43): each key keeps its highest entry, in any order.
final class SyncRegistersTests: XCTestCase {
    /// An entry for `key` of `value`, stamped at `wall` by device `device`.
    private func entry(_ key: SyncKey, _ value: JSONValue, wall: Int64, device: String = "a", byHand: Bool = false) -> SyncEntry {
        SyncEntry(key: key, value: value, stamp: SyncStamp(wall: wall, counter: 0, device: device), byHand: byHand)
    }

    /// The first entry of a key is taken, and reported.
    func testFirstEntryWins() {
        let key = SyncKey.book(UUID(), .title)
        var registers = SyncRegisters()
        XCTAssertEqual(registers.merge([entry(key, .string("a"), wall: 1)]), [key])
        XCTAssertEqual(registers.entries[key]?.value, .string("a"))
    }

    /// A damaged file may list a key twice. Reading it keeps the first
    /// entry even if a merge would give the second entry precedence.
    func testARepeatedKeyInOneStoredListKeepsItsFirstEntry() throws {
        struct File: Encodable {
            let entries: [SyncEntry]
            let throughSeq: Int
        }
        let key = SyncKey.book(UUID(), .title)
        let original = entry(key, .string("First"), wall: 1)
        let repeated = entry(key, .string("Second"), wall: 2)
        let data = try SyncFormats.encode(File(entries: [original, repeated], throughSeq: 7))
        let read = try SyncValueCoding.makeDecoder().decode(SyncRegisters.self, from: data)
        XCTAssertEqual(read.inOrder, [original])
        XCTAssertEqual(read.throughSeq, 7)
    }

    /// A later entry replaces an earlier, and an earlier does not replace a later.
    func testLaterEntryWins() {
        let key = SyncKey.book(UUID(), .title)
        var registers = SyncRegisters()
        registers.merge([entry(key, .string("b"), wall: 5)])
        XCTAssertEqual(registers.merge([entry(key, .string("a"), wall: 1)]), [])
        XCTAssertEqual(registers.entries[key]?.value, .string("b"))
        XCTAssertEqual(registers.merge([entry(key, .string("c"), wall: 9)]), [key])
        XCTAssertEqual(registers.entries[key]?.value, .string("c"))
    }

    /// A hand edit stands over a later change that no person made.
    func testHandEditStandsOverALaterRefresh() {
        let key = SyncKey.book(UUID(), .title)
        var registers = SyncRegisters()
        registers.merge([entry(key, .string("mine"), wall: 1, byHand: true), entry(key, .string("read from file"), wall: 9)])
        XCTAssertEqual(registers.entries[key]?.value, .string("mine"))
    }

    /// Merging an entry again changes nothing.
    func testMergingTwiceChangesNothing() {
        let key = SyncKey.book(UUID(), .rate)
        var registers = SyncRegisters()
        let incoming = [entry(key, .integer(200), wall: 3)]
        registers.merge(incoming)
        let before = registers
        XCTAssertEqual(registers.merge(incoming), [])
        XCTAssertEqual(registers, before)
    }

    /// Any order of merging gives the same registers.
    func testOrderDoesNotMatter() {
        let key = SyncKey.book(UUID(), .title)
        let entries = [
            entry(key, .string("a"), wall: 1, device: "a"),
            entry(key, .string("b"), wall: 5, device: "b"),
            entry(key, .string("c"), wall: 5, device: "a"),
        ]
        var forward = SyncRegisters(), backward = SyncRegisters()
        forward.merge(entries)
        backward.merge(entries.reversed())
        XCTAssertEqual(forward, backward)
        XCTAssertEqual(forward.entries[key]?.value, .string("b"))
    }

    /// The registers read back from the file they were written to.
    func testRegistersRoundTripThroughTheirFile() throws {
        var registers = SyncRegisters(throughSeq: 4)
        registers.merge([
            entry(.book(UUID(), .title), .string("T"), wall: 1),
            entry(.folder(UUID(), .name), .string("F"), wall: 2),
            entry(.readingListOption(.skipsFinished), .bool(false), wall: 3),
        ])
        let data = try SyncFormats.encode(registers)
        XCTAssertEqual(try SyncValueCoding.makeDecoder().decode(SyncRegisters.self, from: data), registers)
        XCTAssertEqual(try SyncFormats.encode(registers), data, "the same registers write the same bytes")
    }

    /// The file's entries stand by their stamps, and those of one stamp by their keys' texts, whatever order they came in,
    /// so that two devices with the same registers hold the same bytes (R110).
    func testEntriesOfOneStampStandByTheirKeysTexts() throws {
        let low = try XCTUnwrap(UUID(uuidString: "0AAAAAAA-0000-0000-0000-000000000001"))
        let high = try XCTUnwrap(UUID(uuidString: "A0000000-0000-0000-0000-000000000002"))
        let digest = String(repeating: "a", count: 64)
        // Each key with its name in the file's order.
        let keys: [SyncKey] = [
            .book(low, .author), .book(low, .title), .book(high, .author), .bookValue(low, name: "brailleTable"),
            .bookValue(low, name: "textEncoding"), .bookmark(book: low, id: high), .bookmark(book: high, id: low),
            .feed(low, .address), .feedSeen(address: digest, item: digest), .folder(low, .name), .folder(low, .parent),
            .readingList(book: low), .readingListOption(.continuation), .readingListOption(.skipsFinished),
        ]
        let entries = keys.map { entry($0, .bool(true), wall: 5) }
        var registers = SyncRegisters()
        registers.merge(entries.shuffled() + [entry(.readingList(book: high), .integer(1), wall: 4)])
        let file = try SyncValueCoding.makeDecoder().decode(JSONValue.self, from: SyncFormats.encode(registers))
        guard case .array(let list)? = file["entries"] else { return XCTFail("Expected a list of entries") }
        XCTAssertEqual(list.compactMap { $0["key"]?.stringValue }, [SyncKey.readingList(book: high).text] + keys.map(\.text))
    }

    /// Equal stamps can span several runs of the sort. Two devices receiving a batch
    /// in opposite orders must still agree on every byte of their files.
    func testTiedEntriesKeepKeyOrderAcrossALargeBatch() throws {
        let book = UUID()
        let batch = (0..<160).map { index in
            entry(.bookValue(book, name: "setting\(index)"), .integer(Int64(index)), wall: Int64(index % 3))
        }
        var first = SyncRegisters(), second = SyncRegisters()
        first.merge(batch)
        second.merge(batch.reversed())
        let expected = batch.sorted { ($0.stamp, $0.key.text) < ($1.stamp, $1.key.text) }
        XCTAssertEqual(first.inOrder, expected)
        XCTAssertEqual(second.inOrder, expected)
        XCTAssertEqual(try SyncFormats.encode(first), try SyncFormats.encode(second))
    }

    /// A key reads back from its text, and a text that is no key reads as none.
    func testKeysHaveATextForm() throws {
        let book = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001"))
        let other = try XCTUnwrap(UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000002"))
        let keys: [SyncKey] = [
            .book(book, .skippedHeadings), .bookmark(book: book, id: other), .folder(other, .parent),
            .readingList(book: book), .readingListOption(.removesFinished),
        ]
        for key in keys { XCTAssertEqual(SyncKey(text: key.text), key) }
        XCTAssertEqual(SyncKey.book(book, .title).text, "book/aaaaaaaa-0000-0000-0000-000000000001/title")
        XCTAssertNil(SyncKey(text: "shelf/\(book.uuidString)/title"))
        XCTAssertNil(SyncKey(text: "book/not-an-id/title"))
        XCTAssertNil(SyncKey(text: "book/\(book.uuidString)/colour"))
    }
}
