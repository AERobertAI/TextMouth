import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The parts of TextMouth's Zstandard decoder that every block uses (phase 1
/// of Zstandard support): the backward bitstream; the FSE tables, the
/// predefined ones against RFC 8878's Appendix A and descriptions written by
/// hand; the Huffman tables, the format's own example and the limits on a
/// code; and XXH64 against its published values.
final class ZstdEntropyTests: XCTestCase {

    // MARK: - Helpers

    /// Runs `body` with a reader of `bytes`.
    private func withBits<Result>(_ bytes: [UInt8], _ body: (inout ZstdBackwardBits) throws -> Result) throws -> Result {
        try bytes.withUnsafeBufferPointer { buffer in
            var bits = try ZstdBackwardBits(buffer, damage: .sequences)
            return try body(&bits)
        }
    }

    /// The FSE table that `description` describes, and how many of its bytes
    /// it used.
    private func readTable(_ description: [UInt8], maxSymbol: Int = 35, maxAccuracyLog: Int = 9) throws -> (table: ZstdFSETable, used: Int) {
        try description.withUnsafeBufferPointer { buffer in
            var position = 0
            let table = try ZstdFSETable.read(buffer, at: &position, end: buffer.count, maxSymbol: maxSymbol, maxAccuracyLog: maxAccuracyLog)
            return (table, position)
        }
    }

    /// The Huffman table of `description`, and the literals `stream` decodes
    /// to, `count` of them.
    private func huffmanDecode(_ description: [UInt8], stream: [UInt8], count: Int) throws -> [UInt8] {
        let table = try description.withUnsafeBufferPointer { buffer in
            var position = 0
            return try ZstdHuffmanTable.read(buffer, at: &position, end: buffer.count)
        }
        var output = [UInt8](repeating: 0, count: count)
        try stream.withUnsafeBufferPointer { input in
            try output.withUnsafeMutableBufferPointer { try table.decode(input, into: $0) }
        }
        return output
    }

    /// The table rows of RFC 8878's Appendix A (format 0.4.3, its errata
    /// applied), as symbol, bits, and base, state by state.
    private static let appendixLiteralLengths: [Int] = [
        0, 4, 0, 0, 4, 16, 1, 5, 32, 3, 5, 0, 4, 5, 0, 6, 5, 0, 7, 5, 0, 9, 5, 0,
        10, 5, 0, 12, 5, 0, 14, 6, 0, 16, 5, 0, 18, 5, 0, 19, 5, 0, 21, 5, 0, 22, 5, 0,
        24, 5, 0, 25, 5, 32, 26, 5, 0, 27, 6, 0, 29, 6, 0, 31, 6, 0, 0, 4, 32, 1, 4, 0,
        2, 5, 0, 4, 5, 32, 5, 5, 0, 7, 5, 32, 8, 5, 0, 10, 5, 32, 11, 5, 0, 13, 6, 0,
        16, 5, 32, 17, 5, 0, 19, 5, 32, 20, 5, 0, 22, 5, 32, 23, 5, 0, 25, 4, 0, 25, 4, 16,
        26, 5, 32, 28, 6, 0, 30, 6, 0, 0, 4, 48, 1, 4, 16, 2, 5, 32, 3, 5, 32, 5, 5, 32,
        6, 5, 32, 8, 5, 32, 9, 5, 32, 11, 5, 32, 12, 5, 32, 15, 6, 0, 17, 5, 32, 18, 5, 32,
        20, 5, 32, 21, 5, 32, 23, 5, 32, 24, 5, 32, 35, 6, 0, 34, 6, 0, 33, 6, 0, 32, 6, 0
    ]
    private static let appendixMatchLengths: [Int] = [
        0, 6, 0, 1, 4, 0, 2, 5, 32, 3, 5, 0, 5, 5, 0, 6, 5, 0, 8, 5, 0, 10, 6, 0,
        13, 6, 0, 16, 6, 0, 19, 6, 0, 22, 6, 0, 25, 6, 0, 28, 6, 0, 31, 6, 0, 33, 6, 0,
        35, 6, 0, 37, 6, 0, 39, 6, 0, 41, 6, 0, 43, 6, 0, 45, 6, 0, 1, 4, 16, 2, 4, 0,
        3, 5, 32, 4, 5, 0, 6, 5, 32, 7, 5, 0, 9, 6, 0, 12, 6, 0, 15, 6, 0, 18, 6, 0,
        21, 6, 0, 24, 6, 0, 27, 6, 0, 30, 6, 0, 32, 6, 0, 34, 6, 0, 36, 6, 0, 38, 6, 0,
        40, 6, 0, 42, 6, 0, 44, 6, 0, 1, 4, 32, 1, 4, 48, 2, 4, 16, 4, 5, 32, 5, 5, 32,
        7, 5, 32, 8, 5, 32, 11, 6, 0, 14, 6, 0, 17, 6, 0, 20, 6, 0, 23, 6, 0, 26, 6, 0,
        29, 6, 0, 52, 6, 0, 51, 6, 0, 50, 6, 0, 49, 6, 0, 48, 6, 0, 47, 6, 0, 46, 6, 0
    ]
    private static let appendixOffsets: [Int] = [
        0, 5, 0, 6, 4, 0, 9, 5, 0, 15, 5, 0, 21, 5, 0, 3, 5, 0, 7, 4, 0, 12, 5, 0,
        18, 5, 0, 23, 5, 0, 5, 5, 0, 8, 4, 0, 14, 5, 0, 20, 5, 0, 2, 5, 0, 7, 4, 16,
        11, 5, 0, 17, 5, 0, 22, 5, 0, 4, 5, 0, 8, 4, 16, 13, 5, 0, 19, 5, 0, 1, 5, 0,
        6, 4, 16, 10, 5, 0, 16, 5, 0, 28, 5, 0, 27, 5, 0, 26, 5, 0, 25, 5, 0, 24, 5, 0
    ]

    /// The rows of `table` that differ from `expected` (symbol, bits, base
    /// by state), each as "state: got, expected".
    private func differences(_ table: ZstdFSETable?, _ expected: [Int]) -> [String] {
        guard let table else { return ["the table was not built"] }
        var found: [String] = []
        if table.entries.count * 3 != expected.count { found.append("\(table.entries.count) states, expected \(expected.count / 3)") }
        for (state, entry) in table.entries.enumerated() where state * 3 + 2 < expected.count {
            let row = [Int(entry.symbol), Int(entry.bits), Int(entry.base)]
            let wanted = Array(expected[(state * 3)..<(state * 3 + 3)])
            if row != wanted { found.append("\(state): \(row), expected \(wanted)") }
        }
        return found
    }

    // MARK: - The Backward Bitstream

    func testTheBitstreamReadsDownFromItsEndMarkAndCountsWhatPassesItsStart() throws {
        // Reads of every width a decoder makes, a 0-bit one among them, come
        // out in the order they were laid down for.
        let reads: [(value: Int, width: Int)] = [(1, 1), (0b01, 2), (0b0000, 4), (0b0001, 4), (0x1F_FFFF, 21), (0, 0), (5, 3)]
        try withBits(ZstdTestBytes.backwardStream(reads)) { bits in
            for (value, width) in reads { XCTAssertEqual(bits.read(width), value, "a read of \(width) bits") }
            XCTAssertTrue(bits.isUsedExactly, "every bit was read")
            XCTAssertFalse(bits.isOverrun)
            // Past the start, 0s come, and the reader counts them.
            XCTAssertEqual(bits.read(3), 0)
            XCTAssertTrue(bits.isOverrun)
            XCTAssertFalse(bits.isUsedExactly)
        }
        // Bits left over are not "used exactly"; the part past the start reads as 0.
        try withBits(ZstdTestBytes.backwardStream([(0b101, 3)])) { bits in
            XCTAssertEqual(bits.peek(2), 0b10)
            XCTAssertEqual(bits.read(2), 0b10)
            XCTAssertFalse(bits.isUsedExactly)
            XCTAssertEqual(bits.read(4), 0b1000, "the last bit at the top, three 0s below")
            XCTAssertTrue(bits.isOverrun)
        }
    }

    func testABitstreamWithNoEndMarkIsDamage() {
        ZstdTestBytes.assertThrows(.damaged(.sequences), try withBits([]) { _ in }, "an empty stream")
        ZstdTestBytes.assertThrows(.damaged(.sequences), try withBits([0x35, 0x00]) { _ in }, "a last byte of 0")
    }

    // MARK: - FSE Tables

    func testThePredefinedTablesAreThoseOfTheFormatsAppendix() {
        XCTAssertEqual(differences(ZstdFSETable.predefinedLiteralLengths, Self.appendixLiteralLengths), [], "literal lengths")
        XCTAssertEqual(differences(ZstdFSETable.predefinedMatchLengths, Self.appendixMatchLengths), [], "match lengths")
        XCTAssertEqual(differences(ZstdFSETable.predefinedOffsets, Self.appendixOffsets), [], "offsets")
    }

    func testATableDescriptionReadsBackItsCountsAndItsLength() throws {
        // A "less than 1" count, a run of zeros long enough for two repeat
        // flags, and counts whose values take one bit fewer and one more.
        let counts = [10, -1, 0, 0, 0, 0, 0, 7, 2, 1, -1, 10]
        let description = ZstdTestBytes.fseDescription(accuracyLog: 5, counts: counts)
        let (table, used) = try readTable(description + [0xAA, 0xBB])
        XCTAssertEqual(used, description.count, "the description ends at a byte, and nothing after it is read")
        XCTAssertEqual(table.accuracyLog, 5)
        var counted = [Int](repeating: 0, count: counts.count)
        for entry in table.entries { counted[Int(entry.symbol)] += 1 }
        XCTAssertEqual(counted, counts.map { $0 < 0 ? 1 : $0 }, "each symbol has as many states as its count")
        // A "less than 1" symbol has one state at the table's end, which reads
        // the whole accuracy log.
        XCTAssertEqual(table.entries.suffix(2).map { Int($0.symbol) }, [10, 1])
        XCTAssertEqual(table.entries.suffix(2).map { Int($0.bits) }, [5, 5])
        // One symbol may take every state (as RLE mode would): each reads no bits.
        let single = try readTable(ZstdTestBytes.fseDescription(accuracyLog: 6, counts: [0, 0, 64])).table
        XCTAssertEqual(Set(single.entries.map(\.symbol)), [2])
        XCTAssertEqual(Set(single.entries.map(\.bits)), [0])
        XCTAssertEqual(single.entries.map { Int($0.base) }, Array(0..<64))
    }

    func testADescriptionPastItsLimitsOrItsSumIsDamage() {
        // An accuracy log over the code's highest (9 for lengths, 8 for offsets).
        ZstdTestBytes.assertThrows(.damaged(.fseTable), try readTable(ZstdTestBytes.fseDescription(accuracyLog: 10, counts: [1023, 1])))
        ZstdTestBytes.assertThrows(
            .damaged(.fseTable), try readTable(ZstdTestBytes.fseDescription(accuracyLog: 9, counts: [511, 1]), maxSymbol: 31, maxAccuracyLog: 8)
        )
        // A symbol past the code's highest: here 36 for a literal length.
        let counts = (0...36).map { $0 == 0 ? 31 : $0 == 36 ? 1 : 0 }
        ZstdTestBytes.assertThrows(.damaged(.fseTable), try readTable(ZstdTestBytes.fseDescription(accuracyLog: 5, counts: counts)))
        // A description cut short, so its counts never reach the table's size.
        let description = ZstdTestBytes.fseDescription(accuracyLog: 7, counts: [40, 30, 20, 10, 28])
        ZstdTestBytes.assertThrows(.damaged(.fseTable), try readTable(Array(description.prefix(description.count - 1))))
    }

    func testTheTableBuilderRefusesCountsThatDoNotFillItsStates() {
        ZstdTestBytes.assertThrows(.damaged(.fseTable), try ZstdFSETable(counts: [20, 10], accuracyLog: 5), "30 of 32 states")
        ZstdTestBytes.assertThrows(.damaged(.fseTable), try ZstdFSETable(counts: [30, 10], accuracyLog: 5), "40 of 32 states")
        ZstdTestBytes.assertThrows(.damaged(.fseTable), try ZstdFSETable(counts: [Int16](repeating: -1, count: 33), accuracyLog: 5))
        ZstdTestBytes.assertThrows(.damaged(.fseTable), try ZstdFSETable(counts: [], accuracyLog: 5))
    }

    // MARK: - Huffman Tables

    /// The weights of the format's own example (RFC 8878 4.2.1.1): A to E as
    /// symbols 65 to 69, with F (70) implied, after 65 symbols of weight 0.
    private static let exampleWeights: [UInt8] = [UInt8](repeating: 0, count: 65) + [4, 3, 2, 0, 1]

    func testTheFormatsExampleTreeGivesItsPrefixCodes() throws {
        // A 1, B 01, C 001, E 0000, F 0001; D has weight 0 and no code.
        let codes: [UInt8: (value: Int, width: Int)] = [65: (1, 1), 66: (1, 2), 67: (1, 3), 69: (0, 4), 70: (1, 4)]
        let literals = Array("ABCEFFECBAAB".utf8)
        let stream = ZstdTestBytes.backwardStream(literals.compactMap { codes[$0] })
        XCTAssertEqual(try huffmanDecode(ZstdTestBytes.directWeights(Self.exampleWeights), stream: stream, count: literals.count), literals)
        // A literal too many runs the stream past its start, and one too few
        // leaves bits over: both are damage.
        let description = ZstdTestBytes.directWeights(Self.exampleWeights)
        ZstdTestBytes.assertThrows(.damaged(.huffmanStream), try huffmanDecode(description, stream: stream, count: literals.count + 1))
        ZstdTestBytes.assertThrows(.damaged(.huffmanStream), try huffmanDecode(description, stream: stream, count: literals.count - 1))
    }

    func testFSECodedWeightsThatNeverRunOutAreDamage() {
        // FSE-coded weights end when a state's update runs out of bits. With
        // one symbol in every state, no update reads a bit, so the weights
        // would never end: past 255 of them they are damage. (The samples'
        // real trees, most of them coded so, decode in ZstdSampleTests.)
        var coded = ZstdTestBytes.fseDescription(accuracyLog: 5, counts: [0, 32])
        coded += ZstdTestBytes.backwardStream([(0, 5), (0, 5)])
        var description: [UInt8] = [UInt8(coded.count)]
        description += coded
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try huffmanDecode(description, stream: [1], count: 0))
        // The same weights with the second first state cut off: it is damage
        // too, as zstd 1.5.7 holds (golden-error-truncated_huff_state.zst).
        var cut = ZstdTestBytes.fseDescription(accuracyLog: 5, counts: [0, 32])
        cut += ZstdTestBytes.backwardStream([(0, 5)])
        var cutDescription: [UInt8] = [UInt8(cut.count)]
        cutDescription += cut
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try huffmanDecode(cutDescription, stream: [1], count: 0))
    }

    func testAnOverLongCodeAndWeightsThatMakeNoTreeAreDamage() throws {
        // Weights of 1, 1, then 2 to 11 sum to 2^11, so the implied last
        // weight is 12 and the longest code 12 bits: a sound tree in all but
        // its depth, which only the 11-bit limit refuses.
        let tooDeep: [UInt8] = [1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try ZstdHuffmanTable(weights: tooDeep), "a 12-bit code")
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try ZstdHuffmanTable(weights: [11, 11]), "a 12-bit code, no weight of 1")
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try ZstdHuffmanTable(weights: [12, 1]), "a weight of 12")
        // Codes of 11 bits are the longest allowed.
        let longest = try ZstdHuffmanTable(weights: [1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
        XCTAssertEqual(longest.maxBits, 11)
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try ZstdHuffmanTable(weights: [11, 1]), "no one weight completes 1025 to 2048")
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try ZstdHuffmanTable(weights: [0, 0, 0]), "no weight at all")
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try ZstdHuffmanTable(weights: [2, 2]), "no two weights of 1")
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try ZstdHuffmanTable(weights: [UInt8](repeating: 1, count: 256)), "256 weights")
        // A description that runs past its room.
        let description = ZstdTestBytes.directWeights(Self.exampleWeights)
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try huffmanDecode(Array(description.prefix(10)), stream: [1], count: 0))
        ZstdTestBytes.assertThrows(.damaged(.huffmanTable), try huffmanDecode([0], stream: [1], count: 0), "FSE-coded weights of no bytes")
    }

    // MARK: - XXH64

    func testXXH64GivesItsPublishedValuesWhateverThePieces() {
        // The first four are xxHash's own published values; the last two came
        // from an XXH64 written from the specification, whose low 32 bits
        // matched zstd's frame checksums at 135 lengths.
        let counting: [UInt8] = (0..<32).map { UInt8($0) }
        let cycle: [UInt8] = (0..<1_024).map { UInt8($0 & 0xFF) }
        let vectors: [(input: [UInt8], hash: UInt64)] = [
            ([], 0xEF46_DB37_51D8_E999), (Array("a".utf8), 0xD24E_C4F1_A98C_6E5B), (Array("abc".utf8), 0x44BC_2CF5_AD77_0999),
            (Array("Nobody inspects the spammish repetition".utf8), 0xFBCE_A83C_8A37_8BF1),
            (counting, 0xCBF5_9C51_16FF_32B4), (cycle, 0x6F39_14F1_8FE4_DF57)
        ]
        for (input, hash) in vectors {
            for pieceSize in [1, 3, 31, 32, 33, 1_000] {
                var hasher = ZstdXXHash64()
                for start in stride(from: 0, to: input.count, by: pieceSize) {
                    input[start..<min(start + pieceSize, input.count)].withUnsafeBytes { hasher.update($0) }
                }
                XCTAssertEqual(hasher.digest(), hash, "\(input.count) bytes in pieces of \(pieceSize)")
            }
        }
    }
}
