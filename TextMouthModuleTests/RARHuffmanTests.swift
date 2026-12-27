import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The Huffman tables of the RAR decoders (FMT58), on tables and bit streams
/// made by hand: the canonical code order, both table widths, the last bits
/// of an input, and tables no encoder writes.
final class RARHuffmanTests: XCTestCase {

    // MARK: - Helpers

    /// The symbols read from `pattern` with `table`, `count` of them. Zero
    /// bits follow the pattern, so every read has its fifteen bits.
    private func symbols(_ count: Int, of pattern: String, with table: RARHuffman) throws -> [Int] {
        var reader = RARBitReader(RARBitWriter.bytes(pattern + String(repeating: "0", count: 16)))
        return try (0..<count).map { _ in try table.readSymbol(&reader) }
    }

    /// A stream of the four-bit lengths of a length table, given as
    /// nibbles, followed by `symbols`.
    private func lengthStream(nibbles: [Int], symbols: String) -> RARBitReader {
        var writer = RARBitWriter()
        for nibble in nibbles { writer.write(nibble, bits: 4) }
        writer.write(pattern: symbols)
        return RARBitReader(writer.bytes)
    }

    // MARK: - Reading symbols

    func testAHandMadeTableReadsItsCanonicalCodes() throws {
        // Lengths 1, 2, 3, 3 give the codes 0, 10, 110, 111.
        let table = RARHuffman(codeLengths: [1, 2, 3, 3])
        XCTAssertEqual(try symbols(6, of: "0 10 110 111 10 0", with: table), [0, 1, 2, 3, 1, 0])
    }

    func testSymbolsLeftOutOfATableTakeNoCode() throws {
        // Symbols 1 and 3 have no code; 0, 2, and 4 take 0, 10, 11.
        let table = RARHuffman(codeLengths: [1, 0, 2, 0, 2])
        XCTAssertEqual(try symbols(4, of: "11 10 0 11", with: table), [4, 2, 0, 4])
    }

    func testCodesLongerThanTheQuickTableAreReadTheSlowWay() throws {
        // Symbol k is k ones and a zero; the last is twelve ones.
        let table = RARHuffman(codeLengths: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 12])
        let eleven = String(repeating: "1", count: 11) + "0"
        let twelve = String(repeating: "1", count: 12)
        let nine = String(repeating: "1", count: 9) + "0"
        XCTAssertEqual(try symbols(5, of: eleven + twelve + "0" + nine + "110", with: table), [11, 12, 0, 9, 2])
    }

    func testALargeAlphabetUsesTheWiderQuickTable() throws {
        // 32 six-bit codes (symbols 256 to 287) come before 256 nine-bit ones.
        var lengths = [UInt8](repeating: 9, count: 256) + [UInt8](repeating: 6, count: 32)
        lengths += [UInt8](repeating: 0, count: 18)
        let table = RARHuffman(codeLengths: lengths[...])
        XCTAssertEqual(try symbols(4, of: "000100 100000101 111111111 011111", with: table), [260, 5, 255, 287])
    }

    func testTheLastBitsOfAnInputAreReadOneAtATime() throws {
        let table = RARHuffman(codeLengths: [1, 2, 3, 3])
        // Exactly one byte: 110, 111, 10, and then nothing.
        var reader = RARBitReader(RARBitWriter.bytes("110 111 10"))
        XCTAssertEqual(try table.readSymbol(&reader), 2)
        XCTAssertEqual(try table.readSymbol(&reader), 3)
        XCTAssertEqual(try table.readSymbol(&reader), 1)
        XCTAssertThrowsError(try table.readSymbol(&reader)) { XCTAssertEqual($0 as? RARError, .endOfInput) }
    }

    func testACodeTheInputDoesNotFinishIsEndOfInput() {
        let table = RARHuffman(codeLengths: [1, 2, 3, 3])
        var reader = RARBitReader([0b1100_0000])
        // The block holds "11", the start of a three-bit code.
        reader.setBitLimit(2)
        XCTAssertThrowsError(try table.readSymbol(&reader)) { XCTAssertEqual($0 as? RARError, .endOfInput) }
    }

    // MARK: - Tables no encoder writes

    func testAnEmptyTableRefusesEveryCode() {
        for table in [RARHuffman(), RARHuffman(codeLengths: [])] {
            XCTAssertThrowsError(try symbols(1, of: "0", with: table)) { XCTAssertEqual($0 as? RARError, .damaged(.huffmanCode)) }
            XCTAssertThrowsError(try symbols(1, of: "1111 1111 1111 1111", with: table)) {
                XCTAssertEqual($0 as? RARError, .damaged(.huffmanCode))
            }
            var short = RARBitReader([0xFF])
            XCTAssertThrowsError(try table.readSymbol(&short))
        }
    }

    func testATableOfSymbolsWithNoCodesReadsAsRardecodeDoes() throws {
        // Every length is zero, so no code exists. rardecode answers the
        // all-zero code with the first symbol and refuses every other; a
        // sound stream never reads such a table.
        let table = RARHuffman(codeLengths: [0, 0, 0])
        XCTAssertEqual(try symbols(1, of: "0", with: table), [0])
        XCTAssertThrowsError(try symbols(1, of: "0000 0000 0000 1", with: table)) {
            XCTAssertEqual($0 as? RARError, .damaged(.huffmanCode))
        }
    }

    func testACodeAnIncompleteTableDoesNotHoldIsDamage() throws {
        // One two-bit code, 00, and nothing else.
        let table = RARHuffman(codeLengths: [2])
        XCTAssertEqual(try symbols(1, of: "00", with: table), [0])
        XCTAssertThrowsError(try symbols(1, of: "11", with: table)) { XCTAssertEqual($0 as? RARError, .damaged(.huffmanCode)) }
        // With too few bits left for the quick way, the same code is refused.
        var short = RARBitReader([0xFF])
        XCTAssertThrowsError(try table.readSymbol(&short))
    }

    func testTablesWithTooManyCodesOrWildLengthsNeverTrap() {
        let oversubscribed = [UInt8](repeating: 1, count: 300)
        let wild = (0..<400).map { UInt8(truncatingIfNeeded: $0 &* 37) }
        let noise = RARScript.noise(512, seed: 7)
        for lengths in [oversubscribed, wild, [UInt8](repeating: 15, count: 70_000)] {
            let table = RARHuffman(codeLengths: lengths[...])
            var reader = RARBitReader(noise)
            // Each read gives a symbol of the table or throws; none traps.
            for _ in 0..<200 {
                if let symbol = try? table.readSymbol(&reader) {
                    XCTAssertTrue((0..<lengths.count).contains(symbol))
                }
            }
        }
    }

    func testRebuildingATableForgetsTheOldOne() throws {
        var table = RARHuffman(codeLengths: [1, 2, 3, 3])
        table.build(codeLengths: [2, 2, 2, 2])
        XCTAssertEqual(try symbols(4, of: "11 00 10 01", with: table), [3, 0, 2, 1])
    }

    // MARK: - Code-length tables

    /// RAR 2.0 uses two bits for repeats. Both zero runs stop at the
    /// active table's end, leaving later channels' lengths untouched.
    func testRAR20RepeatAndZeroRuns() throws {
        let codes = [0, 2] + [Int](repeating: 0, count: 14) + [2, 2, 2]
        var reader = lengthStream(nibbles: codes, symbols: "00 01 01 10 000 11 0000000")
        var lengths = [UInt8](repeating: 2, count: 11)
        try RARCodeLengths.read20(into: &lengths, count: 10, from: &reader)
        XCTAssertEqual(lengths, [3, 3, 3, 3, 3, 0, 0, 0, 0, 0, 2])
    }

    func testACodeLengthTableWithLiteralLengthsAndARunOfZeros() throws {
        // Length symbols 3 and 18 get the codes 0 and 1; the fourteen
        // lengths between them are one run (15, then 12 for 14 zeros).
        var reader = lengthStream(nibbles: [0, 0, 0, 1, 15, 12, 1, 0], symbols: "0 0 0 0 1 001")
        var lengths = [UInt8](repeating: 9, count: 8)
        try RARCodeLengths.read(into: &lengths, from: &reader, addingToOld: false)
        XCTAssertEqual(lengths, [3, 3, 3, 3, 0, 0, 0, 0])
    }

    func testRepeatsOfTheLengthBeforeAndAddingToTheOldTable() throws {
        // Length symbols 2 and 16 get the codes 0 and 1.
        let nibbles = [0, 0, 1, 15, 11, 1, 0, 0, 0]
        var reader = lengthStream(nibbles: nibbles, symbols: "0 1 000")
        var lengths: [UInt8] = [1, 1, 1, 1]
        try RARCodeLengths.read(into: &lengths, from: &reader, addingToOld: true)
        // 1 + 2, then that length three more times.
        XCTAssertEqual(lengths, [3, 3, 3, 3])

        // Without the old table, the lengths are the ones read.
        reader = lengthStream(nibbles: nibbles, symbols: "0 1 000")
        try RARCodeLengths.read(into: &lengths, from: &reader, addingToOld: false)
        XCTAssertEqual(lengths, [2, 2, 2, 2])

        // Added lengths wrap at 16.
        reader = lengthStream(nibbles: nibbles, symbols: "0 0 0 0")
        lengths = [15, 14, 13, 0]
        try RARCodeLengths.read(into: &lengths, from: &reader, addingToOld: true)
        XCTAssertEqual(lengths, [1, 0, 15, 2])
    }

    func testLongRunsAndARunCutAtTheTablesEnd() throws {
        // Length symbols 5, 17, and 19 get the codes 0, 10, and 11.
        let nibbles = [15, 3, 1, 15, 9, 2, 0, 2]
        let five: UInt8 = 5
        var reader = lengthStream(nibbles: nibbles, symbols: "0 10 0000001 11 0000000 0 0 0 0 0 0")
        var lengths = [UInt8](repeating: 9, count: 30)
        try RARCodeLengths.read(into: &lengths, from: &reader, addingToOld: false)
        // A 5, twelve more of it, eleven zeros, and six 5s.
        var expected = [UInt8](repeating: five, count: 13)
        expected += [UInt8](repeating: 0, count: 11)
        expected += [UInt8](repeating: five, count: 6)
        XCTAssertEqual(lengths, expected)

        // A run of 138 zeros that the table has room for seven of.
        reader = lengthStream(nibbles: nibbles, symbols: "0 10 0000001 11 1111111")
        lengths = [UInt8](repeating: 9, count: 20)
        try RARCodeLengths.read(into: &lengths, from: &reader, addingToOld: false)
        XCTAssertEqual(lengths, [UInt8](repeating: five, count: 13) + [UInt8](repeating: 0, count: 7))
    }

    func testARepeatWithNoLengthBeforeItIsDamage() {
        var reader = lengthStream(nibbles: [0, 0, 1, 15, 11, 1, 0, 0, 0], symbols: "1 000")
        var lengths = [UInt8](repeating: 0, count: 4)
        XCTAssertThrowsError(try RARCodeLengths.read(into: &lengths, from: &reader, addingToOld: false)) {
            XCTAssertEqual($0 as? RARError, .damaged(.lengthTable))
        }
    }

    func testACodeLengthTableThatEndsEarlyThrows() {
        var empty = RARBitReader([])
        var lengths = [UInt8](repeating: 0, count: 4)
        XCTAssertThrowsError(try RARCodeLengths.read(into: &lengths, from: &empty, addingToOld: false)) {
            XCTAssertEqual($0 as? RARError, .endOfInput)
        }
        // The twenty lengths are there, and no symbol after them.
        var reader = RARBitReader([UInt8](repeating: 0x11, count: 10))
        XCTAssertThrowsError(try RARCodeLengths.read(into: &lengths, from: &reader, addingToOld: false))
        // Noise never traps, whatever it decodes to.
        for seed in 1...50 {
            var noisy = RARBitReader(RARScript.noise(64, seed: UInt32(seed)))
            var table = [UInt8](repeating: 0, count: 430)
            _ = try? RARCodeLengths.read(into: &table, from: &noisy, addingToOld: seed % 2 == 0)
            XCTAssertTrue(table.allSatisfy { $0 < 16 })
        }
    }
}
