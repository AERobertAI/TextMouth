import XCTest
@testable import TextMouthParsers

/// The byte-level readers under the reader of Keynote, Numbers, and Pages
/// documents: raw Snappy blocks, the protobuf wire format read without a
/// schema, and the `.iwa` file's chunks and objects. Every length in them
/// comes from an untrusted file, so each test of damage ends in an error,
/// never a trap.
final class IWorkBytesTests: XCTestCase {

    // MARK: - Helpers

    /// What `block` unpacks to, as text.
    private func unpacked(_ block: [UInt8], limit: Int = 1 << 20) throws -> String {
        var output: [UInt8] = []
        try IWorkSnappy.unpack(block[...], onto: &output, limit: limit)
        return String(decoding: output, as: UTF8.self)
    }

    /// Asserts that unpacking `block` throws `damage`.
    private func assertDamaged(
        _ block: [UInt8], _ damage: IWorkDamage, limit: Int = 1 << 20, _ label: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try unpacked(block, limit: limit), label, file: file, line: line) { error in
            XCTAssertEqual(error as? IWorkDamage, damage, label, file: file, line: line)
        }
    }

    /// A literal element of `text`, its length in its tag (up to 60 bytes).
    private func literal(_ text: String) -> [UInt8] {
        [UInt8(text.utf8.count - 1) << 2] + Array(text.utf8)
    }

    // MARK: - Snappy

    /// A block of literals reads as its bytes, with each way a literal's
    /// length is written: in the tag, in one byte after it, and in two.
    func testLiteralsOfEveryLengthForm() throws {
        XCTAssertEqual(try unpacked([5] + literal("tides")), "tides")
        // 61 bytes: the tag says "one length byte follows", which holds 60.
        let sixtyOne = String(repeating: "a", count: 61)
        XCTAssertEqual(try unpacked([61, 60 << 2, 60] + Array(sixtyOne.utf8)), sixtyOne)
        // 300 bytes: two length bytes, little-endian, holding 299.
        let threeHundred = String(repeating: "b", count: 300)
        XCTAssertEqual(try unpacked([0xAC, 0x02, 61 << 2, 0x2B, 0x01] + Array(threeHundred.utf8)), threeHundred)
        // An empty block is its length alone.
        XCTAssertEqual(try unpacked([0]), "")
    }

    /// Each kind of copy reads back what was unpacked before it: with a
    /// one-byte offset, a two-byte offset, and a four-byte offset.
    func testEveryKindOfCopy() throws {
        // "abcd", then four bytes from four back (tag: length 4, kind 1).
        XCTAssertEqual(try unpacked([8] + literal("abcd") + [0b000_000_01, 4]), "abcdabcd")
        // Kind 2: length 4 in the tag, the offset in two bytes.
        XCTAssertEqual(try unpacked([8] + literal("abcd") + [3 << 2 | 2, 4, 0]), "abcdabcd")
        // Kind 3: the offset in four bytes.
        XCTAssertEqual(try unpacked([8] + literal("abcd") + [3 << 2 | 3, 4, 0, 0, 0]), "abcdabcd")
        // Two back, six long: the copy reads bytes it has just written.
        XCTAssertEqual(try unpacked([8] + literal("ab") + [5 << 2 | 2, 2, 0]), "abababab")
        // One back: a run of one letter.
        XCTAssertEqual(try unpacked([7] + literal("z") + [5 << 2 | 2, 1, 0]), "zzzzzzz")
    }

    /// A block unpacks onto what the output already holds, and a copy never
    /// reaches back into that: each block stands alone.
    func testACopyReachesOnlyIntoItsOwnBlock() throws {
        var output = Array("earlier".utf8)
        try IWorkSnappy.unpack(([4] + literal("next"))[...], onto: &output, limit: 100)
        XCTAssertEqual(String(decoding: output, as: UTF8.self), "earliernext")
        // Four back from the block's start would read "lier".
        XCTAssertThrowsError(try IWorkSnappy.unpack([4, 3 << 2 | 2, 4, 0][...], onto: &output, limit: 100)) { error in
            XCTAssertEqual(error as? IWorkDamage, .malformed)
        }
    }

    /// Many small blocks unpacked onto one array, as an object file's
    /// chunks are, make the array grow by doublings: a reservation of
    /// exactly what each block needs would copy everything unpacked so far
    /// for each block, which a file of thousands of chunks turns into
    /// minutes of copying.
    func testManyBlocksGrowTheOutputByDoublings() throws {
        let block = [16] + literal("sixteen bytes on")
        var output: [UInt8] = []
        var capacities: Set<Int> = []
        for _ in 0..<2_000 {
            try IWorkSnappy.unpack(block[...], onto: &output, limit: 100)
            capacities.insert(output.capacity)
        }
        XCTAssertEqual(output.count, 32_000)
        // Doubling from 16 bytes to 32,000 takes 11 steps.
        XCTAssertLessThanOrEqual(capacities.count, 16, "the output was given room \(capacities.count) times")
    }

    /// Every way a block can lie or end early is refused, not trapped on.
    func testDamagedBlocksAreRefused() {
        assertDamaged([], .malformed, "no bytes at all")
        assertDamaged([0x80], .malformed, "a length that never ends")
        assertDamaged([5] + literal("tide"), .malformed, "fewer bytes than announced")
        assertDamaged([3] + literal("tide"), .malformed, "more bytes than announced")
        assertDamaged([5, 4 << 2, 0x74], .malformed, "a literal cut short")
        assertDamaged([5, 60 << 2], .malformed, "a literal whose length byte is missing")
        assertDamaged([5, 61 << 2, 4], .malformed, "a literal with one of two length bytes")
        assertDamaged([8] + literal("abcd") + [0b000_000_01], .malformed, "a copy with no offset")
        assertDamaged([8] + literal("abcd") + [3 << 2 | 2, 4], .malformed, "a copy with half an offset")
        assertDamaged([8] + literal("abcd") + [3 << 2 | 3, 4, 0], .malformed, "a copy with half a long offset")
        assertDamaged([8] + literal("abcd") + [3 << 2 | 2, 0, 0], .malformed, "a copy from no bytes back")
        assertDamaged([8] + literal("abcd") + [3 << 2 | 2, 5, 0], .malformed, "a copy from before the start")
        assertDamaged([4, 3 << 2 | 2, 1, 0], .malformed, "a copy before any byte")
        assertDamaged([6] + literal("abcd") + [3 << 2 | 2, 4, 0], .malformed, "a copy past the announced length")
        assertDamaged([0xFF, 0xFF, 0xFF, 0xFF, 0x0F], .tooLarge, "a length past the limit")
        assertDamaged([11] + literal("0123456789a"), .tooLarge, limit: 10, "one byte past a small limit")
    }

    // MARK: - Varints and Fields

    /// A varint reads as its value and leaves the position after it.
    func testVarints() throws {
        for (bytes, value) in [
            ([0x00], UInt64(0)), ([0x7F], 127), ([0x80, 0x01], 128), ([0xAC, 0x02], 300),
            ([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01], UInt64.max),
        ] as [([UInt8], UInt64)] {
            var position = 0
            XCTAssertEqual(try IWorkWire.varint(in: bytes[...], at: &position), value)
            XCTAssertEqual(position, bytes.count)
            // The fixture's writer and the reader agree.
            XCTAssertEqual(IWorkFixture.varint(value), bytes)
        }
        // One that runs off the end, and one longer than a 64-bit value takes.
        for bad in [[0x80], [0xFF, 0xFF], [UInt8](repeating: 0x80, count: 11) + [0x01]] as [[UInt8]] {
            var position = 0
            XCTAssertThrowsError(try IWorkWire.varint(in: bad[...], at: &position))
        }
    }

    /// A slice of a longer buffer is read by its own indexes.
    func testASliceIsReadByItsOwnIndexes() throws {
        let buffer: [UInt8] = [0xFF, 0xFF] + IWorkFixture.message([.int(1, 7), .string(2, "quay")]) + [0xFF]
        let message = IWorkMessage(buffer[2..<(buffer.count - 1)])
        XCTAssertEqual(message.integer(1), 7)
        XCTAssertEqual(message.string(2), "quay")
    }

    /// A message gives each kind of field by its number, the first of a
    /// repeated field for a single question and all of them for a list.
    func testAMessagesFields() {
        let message = IWorkMessage(IWorkFixture.message([
            .int(1, 42), .string(2, "first"), .string(2, "second"), .double(3, 1.5),
            .message(4, [.int(1, 9)]), .reference(5, 100), .reference(5, 200), .int(6, 0), .int(7, 1),
        ])[...])
        XCTAssertEqual(message.integer(1), 42)
        XCTAssertEqual(message.string(2), "first")
        XCTAssertEqual(message.strings(2), ["first", "second"])
        XCTAssertEqual(message.integer(3), (1.5).bitPattern)
        XCTAssertEqual(message.message(4)?.integer(1), 9)
        XCTAssertEqual(message.reference(5), 100)
        XCTAssertEqual(message.references(5), [100, 200])
        XCTAssertFalse(message.flag(6))
        XCTAssertTrue(message.flag(7))
        // What is not there, and what is there as another kind.
        XCTAssertNil(message.integer(9))
        XCTAssertFalse(message.flag(9))
        XCTAssertNil(message.string(1))
        XCTAssertNil(message.integer(2))
        XCTAssertEqual(message.references(9), [])
    }

    /// A message that is damaged gives the fields before the damage, so a
    /// reader finds what it looks for or does not, and never fails.
    func testADamagedMessageGivesTheFieldsBeforeTheDamage() {
        let good = IWorkFixture.message([.int(1, 5), .string(2, "kept")])
        for (damage, label) in [
            ([0x1A, 0x09, 0x61], "a string longer than what is left"),
            ([0x19, 0x01, 0x02], "a double cut short"),
            ([0x1D, 0x01], "a float cut short"),
            ([0x18, 0x80], "a varint cut short"),
            ([0x1B], "a group, which these files never use"),
            ([0x1E], "a wire type that does not exist"),
            ([0x00, 0x01], "field number zero"),
        ] as [([UInt8], String)] {
            let message = IWorkMessage((good + damage)[...])
            XCTAssertEqual(message.fields.count, 2, label)
            XCTAssertEqual(message.integer(1), 5, label)
            XCTAssertEqual(message.string(2), "kept", label)
        }
        // No bytes are no fields.
        XCTAssertTrue(IWorkMessage([UInt8]()[...]).fields.isEmpty)
        // The count of fields read is held to the limit.
        let many = IWorkFixture.message((0..<50).map { .int(1, UInt64($0)) })
        XCTAssertEqual(IWorkWire.fields(of: many[...], limit: 10).count, 10)
    }

    // MARK: - Object Files

    /// An object file gives each object by its identifier, with its type,
    /// however its bytes are cut into chunks.
    func testAnObjectFileGivesItsObjects() throws {
        let objects = [
            IWorkFixtureObject(1, 10_000, [.reference(4, 7)]),
            IWorkFixture.storage(7, "A text that runs across more than one chunk of the file."),
            IWorkFixtureObject(9, 6002, []),
        ]
        for chunkSize in [65_536, 16, 5, 1] {
            var store = IWorkObjectStore()
            try store.add(iwa: IWorkFixture.iwa(objects, chunkSize: chunkSize))
            XCTAssertEqual(store.objects.count, 3, "chunks of \(chunkSize)")
            XCTAssertEqual(store.object(1)?.type, 10_000)
            XCTAssertEqual(store.message(1, of: 10_000)?.reference(4), 7)
            XCTAssertEqual(store.message(7, of: IWorkType.storage)?.string(3), "A text that runs across more than one chunk of the file.")
            // An object of another type than asked for is not given.
            XCTAssertNil(store.message(7, of: 10_000))
            XCTAssertNotNil(store.object(9))
            XCTAssertNil(store.object(8))
            XCTAssertNil(store.object(nil))
        }
        // An empty file holds no object, and is no damage.
        var empty = IWorkObjectStore()
        try empty.add(iwa: [])
        XCTAssertTrue(empty.objects.isEmpty)
    }

    /// The objects of several files are one document's, and an object told
    /// again whole replaces the earlier telling, while a patch does not.
    func testObjectsOfSeveralFilesAndObjectsToldTwice() throws {
        var store = IWorkObjectStore()
        try store.add(iwa: IWorkFixture.iwa([IWorkFixture.storage(7, "first")]))
        try store.add(iwa: IWorkFixture.iwa([IWorkFixture.storage(8, "other")]))
        try store.add(iwa: IWorkFixture.iwa([IWorkFixture.storage(7, "second")]))
        XCTAssertEqual(store.objects.count, 2)
        XCTAssertEqual(store.object(7)?.message.string(3), "second")

        // An archive whose info says it merges into the object (field 3).
        let payload = IWorkFixture.message([.string(3, "patch")])
        let info = IWorkFixture.message([
            .int(1, 7), .message(2, [.int(1, 2001), .int(3, UInt64(payload.count))]), .int(3, 1),
        ])
        let patch = IWorkFixture.varint(UInt64(info.count)) + info + payload
        try store.add(iwa: IWorkFixture.chunk(IWorkFixture.snappyLiterals(patch)))
        XCTAssertEqual(store.object(7)?.message.string(3), "second")
    }

    /// Only the first payload of an archive is the object; the rest are
    /// passed over by their lengths, and the next archive is still found.
    func testAnArchiveWithSeveralPayloads() throws {
        let first = IWorkFixture.message([.string(3, "the object")])
        let second = IWorkFixture.message([.string(3, "a patch to it")])
        let info = IWorkFixture.message([
            .int(1, 7),
            .message(2, [.int(1, 2001), .int(3, UInt64(first.count))]),
            .message(2, [.int(1, 2001), .int(3, UInt64(second.count))]),
        ])
        let bytes = joinedBytes(
            IWorkFixture.varint(UInt64(info.count)), info, first, second,
            IWorkFixture.archives([IWorkFixture.storage(8, "the next")])
        )
        var store = IWorkObjectStore()
        try store.add(iwa: IWorkFixture.chunk(IWorkFixture.snappyLiterals(bytes)))
        XCTAssertEqual(store.object(7)?.message.string(3), "the object")
        XCTAssertEqual(store.object(8)?.message.string(3), "the next")
    }

    /// A file that is not chunks of Snappy around objects is refused.
    func testDamagedObjectFilesAreRefused() {
        let good = IWorkFixture.iwa([IWorkFixture.storage(7, "text")])
        /// Asserts that adding `file` is refused as malformed.
        func assertRefused(_ file: [UInt8], _ label: String, line: UInt = #line) {
            var store = IWorkObjectStore()
            XCTAssertThrowsError(try store.add(iwa: file), label, line: line) { error in
                XCTAssertEqual(error as? IWorkDamage, .malformed, label, line: line)
            }
        }
        assertRefused([1] + good.dropFirst(), "a chunk of another type")
        assertRefused(Array(good.prefix(3)), "a header cut short")
        assertRefused(Array(good.dropLast()), "a chunk shorter than its header says")
        assertRefused(good + [0, 9, 0, 0], "a second chunk that is not there")
        assertRefused(Array("This is plain text, not an object file.".utf8), "plain text")
        // An info that announces more bytes than follow, and a payload that does.
        assertRefused(IWorkFixture.chunk(IWorkFixture.snappyLiterals([0x7F, 0x08, 0x01])), "an info longer than the file")
        let info = IWorkFixture.message([.int(1, 7), .message(2, [.int(1, 2001), .int(3, 999)])])
        assertRefused(
            IWorkFixture.chunk(IWorkFixture.snappyLiterals(IWorkFixture.varint(UInt64(info.count)) + info + [1, 2, 3])),
            "a payload longer than the file"
        )
    }

    /// The limits on a chunk, on a document's unpacked bytes, and on its
    /// count of objects each refuse a file past them.
    func testTheLimitsOnAnObjectFile() throws {
        let objects = (1...20).map { IWorkFixture.storage(UInt64($0), "Paragraph number \($0).") }
        let file = IWorkFixture.iwa(objects)
        /// Asserts that `file` is too large under `limits`.
        func assertTooLarge(_ limits: IWorkLimits, _ label: String, line: UInt = #line) throws {
            try IWorkLimits.$current.withValue(limits) {
                var store = IWorkObjectStore()
                XCTAssertThrowsError(try store.add(iwa: file), label, line: line) { error in
                    XCTAssertEqual(error as? IWorkDamage, .tooLarge, label, line: line)
                }
            }
        }
        var limits = IWorkLimits.standard
        limits.chunkBytes = 64
        try assertTooLarge(limits, "a chunk past the limit")
        limits = .standard
        limits.totalBytes = 100
        try assertTooLarge(limits, "the document's bytes past the limit")
        limits = .standard
        limits.objects = 19
        try assertTooLarge(limits, "one object too many")
        // Exactly at the limit is read.
        limits.objects = 20
        try IWorkLimits.$current.withValue(limits) {
            var store = IWorkObjectStore()
            try store.add(iwa: file)
            XCTAssertEqual(store.objects.count, 20)
        }
        // The bytes of every file of the document count together.
        limits = .standard
        limits.totalBytes = IWorkFixture.archives(objects).count + 10
        try IWorkLimits.$current.withValue(limits) {
            var store = IWorkObjectStore()
            try store.add(iwa: file)
            XCTAssertThrowsError(try store.add(iwa: file)) { error in
                XCTAssertEqual(error as? IWorkDamage, .tooLarge)
            }
        }
    }
}
