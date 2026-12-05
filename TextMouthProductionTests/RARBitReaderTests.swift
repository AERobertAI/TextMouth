import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The bit reader every RAR decoder reads through (FMT58): the order of the
/// bits, both ways an input ends, and arguments no valid stream gives.
final class RARBitReaderTests: XCTestCase {

    // MARK: - Order

    func testBitsComeMostSignificantFirst() throws {
        var reader = RARBitReader([0b1011_0010, 0b0100_0001])
        XCTAssertEqual(try reader.readBits(1), 1)
        XCTAssertEqual(try reader.readBits(2), 0b01)
        XCTAssertEqual(try reader.readBits(5), 0b1_0010)
        // A read that crosses a byte boundary keeps the order.
        var crossing = RARBitReader([0b1011_0010, 0b0100_0001])
        XCTAssertEqual(try crossing.readBits(12), 0b1011_0010_0100)
        XCTAssertEqual(try crossing.readBits(4), 0b0001)
    }

    func testAReadOfNoBitsIsZeroAndTakesNothing() throws {
        var reader = RARBitReader([0xFF])
        XCTAssertEqual(try reader.readBits(0), 0)
        XCTAssertEqual(try reader.readBits(8), 0xFF)
    }

    func testTheWidestReadReturnsEveryBit() throws {
        var reader = RARBitReader([0x80, 1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(try reader.readBits(1), 1)
        // Seven zero bits, six whole bytes, and the top bit of the 7.
        XCTAssertEqual(try reader.readBits(RARBitReader.maxBitsPerRead), 0x0102_0304_0506 << 1)
    }

    func testUnreadBitsAreReadAgain() throws {
        var reader = RARBitReader([0b1100_1010, 0b1111_0000])
        XCTAssertEqual(try reader.readBits(15), 0b110_0101_0111_1000)
        // Back to the fourth bit.
        reader.unreadBits(12)
        XCTAssertEqual(try reader.readBits(4), 0b0101)
        XCTAssertEqual(try reader.readBits(9), 0b0_1111_0000)
    }

    func testAlignSkipsToTheNextByte() throws {
        var reader = RARBitReader([0xFF, 0x5A, 0x3C])
        XCTAssertEqual(try reader.readBits(3), 0b111)
        reader.alignToByte()
        XCTAssertEqual(try reader.readBits(8), 0x5A)
        // On a boundary, aligning moves nothing.
        reader.alignToByte()
        XCTAssertEqual(try reader.readByte(), 0x3C)
    }

    func testBytesAreReadAcrossTheCache() throws {
        var reader = RARBitReader([0xAB, 0xCD, 0xEF, 0x12])
        XCTAssertEqual(try reader.readBits(4), 0xA)
        XCTAssertEqual(try reader.readByte(), 0xBC)
        XCTAssertEqual(try reader.readBytes(2), [0xDE, 0xF1])
        XCTAssertEqual(reader.unloadedByteCount, 0)
    }

    // MARK: - The end, with no limit (RAR 1.5 to 4)

    func testReadingPastTheBytesIsEndOfInput() throws {
        var reader = RARBitReader([0xF0])
        XCTAssertEqual(try reader.readBits(4), 0xF)
        XCTAssertThrowsError(try reader.readBits(5)) { XCTAssertEqual($0 as? RARError, .endOfInput) }
        // The bits that are there can still be read.
        XCTAssertEqual(try reader.readBits(4), 0)
        XCTAssertThrowsError(try reader.readByte()) { XCTAssertEqual($0 as? RARError, .endOfInput) }
        var empty = RARBitReader([])
        XCTAssertThrowsError(try empty.readBits(1)) { XCTAssertEqual($0 as? RARError, .endOfInput) }
    }

    func testMoreBytesThanTheInputHoldsAreRefusedBeforeAnyAreAllocated() {
        var reader = RARBitReader([1, 2, 3])
        XCTAssertThrowsError(try reader.readBytes(Int.max)) { XCTAssertEqual($0 as? RARError, .endOfInput) }
        XCTAssertThrowsError(try reader.readBytes(-1)) { XCTAssertEqual($0 as? RARError, .endOfInput) }
        XCTAssertEqual(try reader.readBytes(3), [1, 2, 3])
    }

    // MARK: - The end, with a bit limit (RAR 5)

    func testABlockEndsWhereItsBitLimitDoes() throws {
        var reader = RARBitReader([0b1010_1111, 0b0110_0000, 0x77])
        // A block of 11 bits ends inside the second byte.
        reader.setBitLimit(11)
        XCTAssertEqual(try reader.readBits(8), 0b1010_1111)
        XCTAssertEqual(try reader.readBits(3), 0b011)
        XCTAssertThrowsError(try reader.readBits(1)) { XCTAssertEqual($0 as? RARError, .endOfInput) }
        // The header of the next block starts at the next whole byte.
        XCTAssertEqual(try reader.readByte(), 0x77)
    }

    func testAReadAcrossTheBlocksEndKeepsTheBitsBeforeIt() throws {
        var reader = RARBitReader([0b1011_0000, 0xFF])
        reader.setBitLimit(4)
        // Fifteen bits are not there, but the block's four still are.
        XCTAssertThrowsError(try reader.readBits(15)) { XCTAssertEqual($0 as? RARError, .endOfInput) }
        XCTAssertEqual(try reader.readBits(4), 0b1011)
    }

    func testBytesThatRunOutInsideABlockAreATruncatedMember() {
        var reader = RARBitReader([0xFF])
        reader.setBitLimit(20)
        XCTAssertThrowsError(try reader.readBits(12)) { XCTAssertEqual($0 as? RARError, .truncated) }
    }

    func testABlockOfNoBitsOrFewerEndsAtOnce() {
        for limit in [0, -1, Int.min] {
            var reader = RARBitReader([0xFF, 0xFF])
            reader.setBitLimit(limit)
            XCTAssertThrowsError(try reader.readBits(1), "limit \(limit)") { XCTAssertEqual($0 as? RARError, .endOfInput) }
        }
    }

    func testANewLimitDropsTheBitsLeftInTheCache() throws {
        var reader = RARBitReader([0b1100_0000, 0b1010_0000])
        XCTAssertEqual(try reader.readBits(2), 0b11)
        reader.setBitLimit(3)
        XCTAssertEqual(try reader.readBits(3), 0b101)
    }

    // MARK: - RAR 3's variable-length numbers

    func testRAR3NumbersInEachOfTheirForms() throws {
        // Form 0: four bits.
        var reader = RARBitReader(RARBitWriter.bytes("00 1011"))
        XCTAssertEqual(try reader.readRAR3UInt32(), 0b1011)
        // Form 1 with a high nibble: eight bits.
        reader = RARBitReader(RARBitWriter.bytes("01 1010 0101"))
        XCTAssertEqual(try reader.readRAR3UInt32(), 0xA5)
        // Form 1 with a zero high nibble: a byte under 24 set bits.
        reader = RARBitReader(RARBitWriter.bytes("01 0000 1000 0001"))
        XCTAssertEqual(try reader.readRAR3UInt32(), 0xFFFF_FF81)
        // Form 2: sixteen bits.
        reader = RARBitReader(RARBitWriter.bytes("10 1111 0000 1010 0101"))
        XCTAssertEqual(try reader.readRAR3UInt32(), 0xF0A5)
        // Form 3: thirty-two bits.
        reader = RARBitReader(RARBitWriter.bytes("11 1000 0000 0000 0000 0000 0000 0000 0001"))
        XCTAssertEqual(try reader.readRAR3UInt32(), 0x8000_0001)
    }

    // MARK: - Bytes a piece at a time

    /// An input that gives `pieces` in turn, empty ones among them.
    private func input(_ pieces: [[UInt8]]) -> RARPackedInput {
        var left = pieces[...]
        return RARPackedInput(count: Int64(pieces.joined().count), wholeLimit: 6) { left.popFirst() }
    }

    func testPiecesReadAsOneStreamAcrossTheirSeams() throws {
        var reader = RARBitReader(input: input([[0b1011_0010], [], [0b0100_0001, 0xAB], [0xCD]]))
        XCTAssertEqual(reader.unloadedByteCount, 4)
        // Twelve bits across the first seam, then bytes across the next.
        XCTAssertEqual(try reader.readBits(12), 0b1011_0010_0100)
        XCTAssertEqual(try reader.readBits(4), 0b0001)
        XCTAssertEqual(try reader.readByte(), 0xAB)
        XCTAssertEqual(try reader.readByte(), 0xCD)
        XCTAssertEqual(reader.unloadedByteCount, 0)
        XCTAssertThrowsError(try reader.readByte()) { XCTAssertEqual($0 as? RARError, .endOfInput) }
    }

    func testAWholeReadStopsAtItsLimitAndThePiecesEndOnce() throws {
        XCTAssertEqual(try input([[1, 2], [], [3]]).whole(), [1, 2, 3])
        XCTAssertThrowsError(try input([[1, 2, 3], [4, 5, 6, 7]]).whole()) {
            XCTAssertEqual($0 as? RARError, .tooLarge(.member))
        }
        let single = RARPackedInput(bytes: [9])
        XCTAssertEqual(try single.next(), [9])
        XCTAssertNil(try single.next())
        XCTAssertEqual(single.remaining, 0)
    }

    // MARK: - Arguments no valid stream gives

    func testCountsOutsideTheRangeThrowAndNeverTrap() {
        var reader = RARBitReader([UInt8](repeating: 0xFF, count: 32))
        for count in [-1, RARBitReader.maxBitsPerRead + 1, 64, Int.max, Int.min] {
            XCTAssertThrowsError(try reader.readBits(count), "count \(count)") {
                XCTAssertEqual($0 as? RARError, .damaged(.compressedData))
            }
        }
        // Putting back more than was read, or a negative count, is harmless.
        reader.unreadBits(Int.max)
        reader.unreadBits(-5)
        XCTAssertNoThrow(try reader.readBits(8))
    }
}
