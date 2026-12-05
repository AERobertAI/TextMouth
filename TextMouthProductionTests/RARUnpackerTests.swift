import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The unpacker that drives a RAR decoder over its window (FMT58), with a
/// scripted decoder in place of a real one: the order of the output, the
/// wrap, filters, solid members, sizes, and decoders that misbehave.
final class RARUnpackerTests: XCTestCase {
    private typealias Step = ScriptedRARDecoder.Step

    // MARK: - Helpers

    /// An unpacker that plays `members`, one script for each member.
    private func unpacker(_ members: [Step]..., solidArchive: Bool = false) -> RARUnpacker {
        RARUnpacker(decoder: ScriptedRARDecoder(members: members), version: .v50, windowSize: 0, solidArchive: solidArchive)
    }

    /// A filter that inverts every bit of its stretch.
    private let invert: RARFilter = { bytes, _ in bytes = bytes.map { ~$0 } }

    /// Checks that unpacking the one member of `steps` throws `error`.
    private func assertUnpacking(
        _ steps: [Step],
        unpackedSize: Int64?,
        limit: Int64 = 1 << 30,
        throws error: RARError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try RARScript.unpack(unpacker(steps), unpackedSize: unpackedSize, limit: limit), file: file, line: line) {
            XCTAssertEqual($0 as? RARError, error, file: file, line: line)
        }
    }

    // MARK: - Output

    func testLiteralsAndCopiesComeOutInOrder() throws {
        let steps: [Step] = [.literal(Array("abc".utf8)), .copy(length: 6, distance: 3)]
        let output = try RARScript.unpack(unpacker(steps), unpackedSize: 9)
        XCTAssertEqual(String(decoding: output, as: UTF8.self), "abcabcabc")
    }

    func testAMemberLongerThanTheWindowWrapsIt() throws {
        var steps: [Step] = [.literal(RARScript.noise(1_000))]
        // 1,200 copies of 258 bytes, from near and far: 310,600 bytes in a
        // window of 262,144.
        for index in 0..<1_200 {
            steps.append(.copy(length: 258, distance: 1 + (index * 7_919) % 200_000))
            if index % 100 == 0 { steps.append(.literal(RARScript.noise(17, seed: UInt32(index + 2)))) }
        }
        let expected = RARScript.expected(steps)
        XCTAssertGreaterThan(expected.count, RARWindow.minimumSize)
        let output = try RARScript.unpack(unpacker(steps), unpackedSize: Int64(expected.count))
        XCTAssertEqual(output.count, expected.count)
        XCTAssertTrue(output == expected, "the wrapped output matches a plain array's")
    }

    func testACopyCutAtTheWindowsEndIsFinishedWhenTheMemberEndsThere() throws {
        // The decoder says the member ended with the window full and the
        // last copy's last 8 bytes waiting for the wrap.
        let steps: [Step] = [
            .literal(RARScript.noise(RARWindow.minimumSize - 2)), .copy(length: 10, distance: 1), .endAtOnce
        ]
        let expected = RARScript.expected(steps)
        let output = try RARScript.unpack(unpacker(steps), unpackedSize: Int64(expected.count))
        XCTAssertTrue(output == expected, "\(output.count) bytes of \(expected.count)")
    }

    func testTheSinkReceivesTheBytesInPieces() throws {
        let steps: [Step] = [.literal(RARScript.noise(RARWindow.minimumSize + 10))]
        var pieces: [Int] = []
        try unpacker(steps).unpack(packed: [0], version: .v50, solid: false, unpackedSize: Int64(RARWindow.minimumSize + 10), limit: 0) {
            pieces.append($0.count)
        }
        XCTAssertEqual(pieces, [RARWindow.minimumSize, 10])
    }

    // MARK: - Filters

    func testAFilterChangesItsStretchAndIsToldWhereItStarts() throws {
        let plain = RARScript.noise(50)
        var positions: [Int64] = []
        let steps: [Step] = [
            .literal(Array(plain.prefix(20))),
            .filter(offset: 5, length: 10) { bytes, position in
                positions.append(position)
                bytes = bytes.map { ~$0 }
            },
            .literal(Array(plain.dropFirst(20)))
        ]
        let output = try RARScript.unpack(unpacker(steps), unpackedSize: 50)
        let expected = plain.prefix(25) + plain[25..<35].map { ~$0 } + plain.suffix(15)
        XCTAssertEqual(output, Array(expected))
        XCTAssertEqual(positions, [25])
    }

    func testFiltersOverTheSameStretchRunInTheOrderQueued() throws {
        let steps: [Step] = [
            .filter(offset: 0, length: 4) { bytes, _ in bytes = bytes.map { $0 &+ 1 } },
            .filter(offset: 0, length: 4) { bytes, _ in bytes = bytes.map { $0 &* 2 } },
            .literal([1, 2, 3, 4, 5])
        ]
        XCTAssertEqual(try RARScript.unpack(unpacker(steps), unpackedSize: 5), [4, 6, 8, 10, 5])
    }

    func testOnlyAFewFiltersMayRunOverOneStretch() throws {
        // Each filter adds one to the four bytes of its stretch. Without
        // the cap a queue's 8,192 filters could all run over one stretch of
        // megabytes, for a record of a few bytes each.
        func steps(_ filters: Int) -> [Step] {
            var steps = [Step](repeating: .filter(offset: 0, length: 4) { bytes, _ in bytes = bytes.map { $0 &+ 1 } }, count: filters)
            steps.append(.literal([0, 0, 0, 0, 9]))
            return steps
        }
        let most = RARUnpacker.maxFiltersPerStretch
        XCTAssertEqual(most, 16)
        XCTAssertEqual(try RARScript.unpack(unpacker(steps(most)), unpackedSize: 5), [16, 16, 16, 16, 9])
        assertUnpacking(steps(most + 1), unpackedSize: 5, throws: .tooLarge(.filters))
    }

    func testOneFilterAfterAnother() throws {
        let plain = RARScript.noise(40, seed: 9)
        let steps: [Step] = [
            .filter(offset: 4, length: 6, apply: invert),
            .filter(offset: 20, length: 8, apply: invert),
            .literal(plain)
        ]
        var expected = plain
        for index in Array(4..<10) + Array(20..<28) { expected[index] = ~plain[index] }
        XCTAssertEqual(try RARScript.unpack(unpacker(steps), unpackedSize: 40), expected)
    }

    func testAFilterMayChangeItsStretchsLength() throws {
        let steps: [Step] = [
            .filter(offset: 0, length: 4) { bytes, _ in bytes = [7, 7] },
            .literal([1, 2, 3, 4, 9])
        ]
        XCTAssertEqual(try RARScript.unpack(unpacker(steps), unpackedSize: 3), [7, 7, 9])
    }

    func testAFiltersStretchMayCrossTheWindowsEnd() throws {
        let head = RARScript.noise(RARWindow.minimumSize - 5, seed: 4)
        let tail = RARScript.noise(20, seed: 5)
        let steps: [Step] = [.literal(head), .filter(offset: 0, length: 10, apply: invert), .literal(tail)]
        let output = try RARScript.unpack(unpacker(steps), unpackedSize: Int64(head.count + tail.count))
        XCTAssertTrue(output.prefix(head.count) == head[...])
        XCTAssertEqual(Array(output.suffix(20)), tail.prefix(10).map { ~$0 } + tail.suffix(10))
    }

    func testFiltersThatDoNotFitAreDamage() {
        // A second filter over the same start with another length.
        assertUnpacking(
            [.filter(offset: 0, length: 4, apply: invert), .filter(offset: 0, length: 3, apply: invert), .literal([1, 2, 3, 4, 5])],
            unpackedSize: 5, throws: .damaged(.filter))
        // A second filter that starts inside the first one's stretch.
        assertUnpacking(
            [.filter(offset: 0, length: 10, apply: invert), .filter(offset: 5, length: 10, apply: invert), .literal(RARScript.noise(30))],
            unpackedSize: 30, throws: .damaged(.filter))
        // A stretch that runs past the member's end.
        assertUnpacking([.filter(offset: 0, length: 10, apply: invert), .literal([1, 2, 3, 4, 5])], unpackedSize: 5, throws: .truncated)
        // A filter's own error refuses the member.
        assertUnpacking(
            [.filter(offset: 0, length: 2) { _, _ in throw RARError.damaged(.vmProgram) }, .literal([1, 2, 3])],
            unpackedSize: 3, throws: .damaged(.vmProgram))
    }

    // MARK: - Sizes

    func testAMemberThatEndsShortOfItsSizeIsTruncated() {
        assertUnpacking([.literal([1, 2, 3])], unpackedSize: 4, throws: .truncated)
        assertUnpacking([], unpackedSize: 1, throws: .truncated)
    }

    func testAMemberIsCutAtItsDeclaredSize() throws {
        XCTAssertEqual(try RARScript.unpack(unpacker([.literal([1, 2, 3, 4, 5])]), unpackedSize: 3), [1, 2, 3])
    }

    func testAMemberOfNoDeclaredSizeIsReadToItsEndWithinTheLimit() throws {
        let bytes = RARScript.noise(100)
        XCTAssertEqual(try RARScript.unpack(unpacker([.literal(bytes)]), unpackedSize: nil, limit: 100), bytes)
        assertUnpacking([.literal(bytes)], unpackedSize: nil, limit: 99, throws: .tooLarge(.member))
        // A copy that would never end is stopped at the limit too.
        assertUnpacking(
            [.literal([1])] + [Step](repeating: .copy(length: 100_000, distance: 1), count: 50),
            unpackedSize: nil, limit: 1_000_000, throws: .tooLarge(.member))
    }

    func testAnEmptyMemberNeverReachesTheDecoder() throws {
        let decoder = ScriptedRARDecoder(members: [[.literal([1])]])
        let unpacker = RARUnpacker(decoder: decoder, version: .v50, windowSize: 0, solidArchive: true)
        var output: [UInt8] = []
        try unpacker.unpack(packed: [], version: .v50, solid: true, unpackedSize: 0, limit: 10) { output += $0 }
        XCTAssertEqual(output, [])
        XCTAssertEqual(decoder.resets, [])
    }

    // MARK: - Solid archives

    func testASolidMemberCopiesFromTheMemberBefore() throws {
        let first: [Step] = [.literal(Array("hello ".utf8))]
        let second: [Step] = [.copy(length: 5, distance: 6), .literal(Array("!".utf8))]
        let decoder = ScriptedRARDecoder(members: [first, second])
        let unpacker = RARUnpacker(decoder: decoder, version: .v50, windowSize: 0, solidArchive: true)
        XCTAssertEqual(try RARScript.unpack(unpacker, unpackedSize: 6), Array("hello ".utf8))
        XCTAssertEqual(try RARScript.unpack(unpacker, solid: true, unpackedSize: 6), Array("hello!".utf8))
        XCTAssertEqual(decoder.resets, [true, false])
    }

    func testAMemberThatIsNotSolidStartsFromAnEmptyDictionary() throws {
        let first: [Step] = [.literal(Array("hello ".utf8))]
        let second: [Step] = [.copy(length: 5, distance: 6), .literal(Array("!".utf8))]
        let unpacker = unpacker(first, second)
        _ = try RARScript.unpack(unpacker, unpackedSize: 6)
        XCTAssertEqual(try RARScript.unpack(unpacker, unpackedSize: 6), [0, 0, 0, 0, 0, UInt8(ascii: "!")])
    }

    func testASolidMemberIsDecodedToItsEndForTheNext() throws {
        // The first member declares one window of bytes and decodes two
        // more, which the decoder writes only when asked again; the second
        // member copies those two.
        let size = RARWindow.minimumSize
        let first: [Step] = [.literal(RARScript.noise(size)), .literal([4, 5])]
        let second: [Step] = [.copy(length: 2, distance: 2)]
        let unpacker = unpacker(first, second, solidArchive: true)
        XCTAssertEqual(try RARScript.unpack(unpacker, unpackedSize: Int64(size)).count, size)
        XCTAssertEqual(try RARScript.unpack(unpacker, solid: true, unpackedSize: 2), [4, 5])
    }

    func testASolidMemberThatDecodesFarPastItsSizeIsDamage() {
        let endless: [Step] = [.literal([1])] + [Step](repeating: .copy(length: 200_000, distance: 1), count: 4)
        XCTAssertThrowsError(try RARScript.unpack(unpacker(endless, solidArchive: true), unpackedSize: 1)) {
            XCTAssertEqual($0 as? RARError, .damaged(.memberTooLong))
        }
    }

    func testTheMembersOfOneRunShareOneDecoder() throws {
        // RAR 5 and RAR 7 members are one decoder's; a RAR 3 member is not.
        let run = unpacker([.literal([1])], [.literal([2])])
        XCTAssertEqual(try RARScript.unpack(run, unpackedSize: 1, version: .v70), [1])
        XCTAssertThrowsError(try RARScript.unpack(run, unpackedSize: 1, version: .v29)) {
            XCTAssertEqual($0 as? RARError, .unsupported(.mixedDecoders))
        }
    }

    // MARK: - Decoders that misbehave

    func testADecoderThatReturnsWithoutWritingIsDamageNotALoop() {
        assertUnpacking([.literal([1, 2]), .stall, .stall, .literal([3])], unpackedSize: 3, throws: .damaged(.compressedData))
        assertUnpacking([.stall], unpackedSize: 1, throws: .damaged(.compressedData))
    }

    func testADecodersErrorRefusesTheMember() {
        assertUnpacking([.literal([1, 2]), .fail(.damaged(.huffmanCode))], unpackedSize: 2, throws: .damaged(.huffmanCode))
        assertUnpacking([.fail(.truncated)], unpackedSize: 2, throws: .truncated)
    }
}
