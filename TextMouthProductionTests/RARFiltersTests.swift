import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// The filters RAR 3, 4, and 5 share (FMT58): delta, the x86 call-address
/// transform, and the ARM one, on stretches worked out by hand.
final class RARFiltersTests: XCTestCase {

    // MARK: - Helpers

    /// `bytes` after the x86 filter.
    private func x86(_ bytes: [UInt8], position: Int64, alsoJumps: Bool = false, wrapsPosition: Bool = true) -> [UInt8] {
        var bytes = bytes
        RARFilters.x86(alsoJumps: alsoJumps, wrapsPosition: wrapsPosition, &bytes, position: position)
        return bytes
    }

    /// `bytes` after the delta filter.
    private func delta(_ bytes: [UInt8], channels: Int) -> [UInt8] {
        var bytes = bytes
        RARFilters.delta(channels: channels, &bytes)
        return bytes
    }

    /// `bytes` after the ARM filter.
    private func arm(_ bytes: [UInt8], position: Int64) -> [UInt8] {
        var bytes = bytes
        RARFilters.arm(&bytes, position: position)
        return bytes
    }

    // MARK: - Delta

    func testDeltaSubtractsEachByteFromTheOneBeforeInItsChannel() {
        // One channel: each byte is the one before minus the stored byte.
        XCTAssertEqual(delta([1, 1, 1], channels: 1), [255, 254, 253])
        // Two channels are stored one after the other and come out interleaved.
        XCTAssertEqual(delta([1, 2, 10, 20], channels: 2), [255, 246, 253, 226])
        // Three channels over seven bytes: the first channel has three bytes.
        XCTAssertEqual(delta([1, 1, 1, 2, 2, 3, 3], channels: 3), [255, 254, 253, 254, 252, 250, 253])
    }

    func testDeltaWithChannelCountsNoEncoderWrites() {
        // More channels than bytes: every byte is its own channel.
        XCTAssertEqual(delta([1, 2, 3], channels: 10), [255, 254, 253])
        XCTAssertEqual(delta([1, 2, 3], channels: Int.max), [255, 254, 253])
        // No channels: nothing is written.
        XCTAssertEqual(delta([1, 2, 3], channels: 0), [0, 0, 0])
        XCTAssertEqual(delta([1, 2, 3], channels: -4), [0, 0, 0])
        XCTAssertEqual(delta([], channels: 3), [])
    }

    // MARK: - x86

    func testACallsAbsoluteAddressBecomesRelative() {
        // The address counts from the byte after the opcode: 0x2000 - 0x1001.
        XCTAssertEqual(x86([0xE8, 0x00, 0x20, 0x00, 0x00], position: 0x1000), [0xE8, 0xFF, 0x0F, 0x00, 0x00])
        // An opcode later in the stretch counts from its own place.
        XCTAssertEqual(
            x86([0x90, 0x90, 0xE8, 0x00, 0x20, 0x00, 0x00, 0x90], position: 0x1000),
            [0x90, 0x90, 0xE8, 0xFD, 0x0F, 0x00, 0x00, 0x90])
    }

    func testNegativeAndFarAddresses() {
        // A small negative address wraps up by 16 MB.
        XCTAssertEqual(x86([0xE8, 0xFB, 0xFF, 0xFF, 0xFF], position: 0x1000), [0xE8, 0xFB, 0xFF, 0xFF, 0x00])
        // An address further below zero than the position stays.
        XCTAssertEqual(x86([0xE8, 0x00, 0xE0, 0xFF, 0xFF], position: 0x1000), [0xE8, 0x00, 0xE0, 0xFF, 0xFF])
        // An address of 16 MB or more stays.
        XCTAssertEqual(x86([0xE8, 0x00, 0x00, 0x00, 0x01], position: 0x1000), [0xE8, 0x00, 0x00, 0x00, 0x01])
    }

    func testJumpsCountOnlyWhenAsked() {
        let jump: [UInt8] = [0xE9, 0x00, 0x20, 0x00, 0x00]
        XCTAssertEqual(x86(jump, position: 0x1000), jump)
        XCTAssertEqual(x86(jump, position: 0x1000, alsoJumps: true), [0xE9, 0xFF, 0x0F, 0x00, 0x00])
    }

    func testAnOpcodeNeedsFourBytesAfterItAndItsAddressIsSkipped() {
        // Four bytes are too few.
        XCTAssertEqual(x86([0xE8, 0x00, 0x20, 0x00], position: 0), [0xE8, 0x00, 0x20, 0x00])
        // The E8 inside an address is data, and the last E8 has no room.
        XCTAssertEqual(
            x86([0xE8, 0xE8, 0x20, 0x00, 0x00, 0xE8, 0x01, 0x02, 0x03], position: 0),
            [0xE8, 0xE7, 0x20, 0x00, 0x00, 0xE8, 0x01, 0x02, 0x03])
        XCTAssertEqual(x86([], position: 5), [])
    }

    func testThePositionWrapsAtSixteenMegabytesOnlyInRAR5sForm() {
        let call: [UInt8] = [0xE8, 0x20, 0x00, 0x00, 0x00]
        let position: Int64 = 0x100_0010
        // Wrapped, the position is 0x11: 0x20 - 0x11.
        XCTAssertEqual(x86(call, position: position), [0xE8, 0x0F, 0x00, 0x00, 0x00])
        // Unwrapped, it is 0x1000011: 0x20 - 0x1000011, as 32 bits.
        XCTAssertEqual(x86(call, position: position, wrapsPosition: false), [0xE8, 0x0F, 0x00, 0x00, 0xFF])
    }

    func testPositionsPast32BitsNeverTrap() {
        let call: [UInt8] = [0xE8, 0xFF, 0xFF, 0xFF, 0x7F, 0xE8, 0x00, 0x00, 0x00, 0x80]
        for position in [Int64.max, Int64.min, Int64(Int32.max), Int64(Int32.max) + 1, -1] {
            for wraps in [true, false] {
                XCTAssertEqual(x86(call, position: position, alsoJumps: true, wrapsPosition: wraps).count, call.count)
            }
        }
    }

    // MARK: - The shared word helpers

    func testWordsAreReadAndStoredLowByteFirst() {
        var bytes: [UInt8] = [0xAA, 0x78, 0x56, 0x34, 0x12, 0xBB]
        XCTAssertEqual(bytes.littleEndianWord32(at: 1), 0x1234_5678)
        bytes.setLittleEndianWord32(0xCAFE_F00D, at: 2)
        // Only the four bytes at the index change.
        XCTAssertEqual(bytes, [0xAA, 0x78, 0x0D, 0xF0, 0xFE, 0xCA])
        XCTAssertEqual(bytes.littleEndianWord32(at: 2), 0xCAFE_F00D)
    }

    // MARK: - ARM

    func testABranchsAbsoluteOffsetBecomesRelative() {
        // The instruction at byte 8 is instruction 2: 0x10 - 2.
        XCTAssertEqual(arm([0x10, 0x00, 0x00, 0xEB], position: 8), [0x0E, 0x00, 0x00, 0xEB])
        // The second instruction of a stretch is one further on, and other
        // instructions, and a tail shorter than one, stay.
        XCTAssertEqual(
            arm([0x10, 0x00, 0x00, 0xEA, 0x10, 0x00, 0x00, 0xEB, 0xEB, 0xEB, 0xEB], position: 8),
            [0x10, 0x00, 0x00, 0xEA, 0x0D, 0x00, 0x00, 0xEB, 0xEB, 0xEB, 0xEB])
    }

    func testABranchOffsetWrapsIn24Bits() {
        XCTAssertEqual(arm([0x00, 0x00, 0x00, 0xEB], position: 4), [0xFF, 0xFF, 0xFF, 0xEB])
        for position in [Int64.max, Int64.min, -1] {
            XCTAssertEqual(arm([0x00, 0x00, 0x00, 0xEB], position: position).count, 4)
        }
        XCTAssertEqual(arm([], position: 0), [])
    }

    // MARK: - A RAR 5 filter's length

    /// A RAR 5 member of one block: a delta filter of one channel over the
    /// `filterLength` bytes from the member's start, then the literal "A".
    ///
    /// Its main table codes 65 as "0" and 256 (a filter) as "1", by a
    /// length table in which 1 is "0" and 19 (a long run of zeros, seven
    /// bits of its length less 11) is "1".
    private func rar5Member(filterLength: Int) -> [UInt8] {
        var bits = RARBitWriter()
        for symbol in 0..<20 { bits.write(symbol == 1 || symbol == 19 ? 1 : 0, bits: 4) }
        /// A run of `count` zero lengths.
        func writeZeroLengths(_ count: Int) {
            bits.write(pattern: "1")
            bits.write(count - 11, bits: 7)
        }
        // The 430 lengths of the four tables: all zero but those of 65 and 256.
        writeZeroLengths(65)
        bits.write(pattern: "0")
        writeZeroLengths(138)
        writeZeroLengths(52)
        bits.write(pattern: "0")
        writeZeroLengths(138)
        writeZeroLengths(35)
        // The filter: its offset, 0, in one byte; its length in four, the
        // lowest first; type 0, delta; and one channel.
        bits.write(pattern: "1 00 00000000 11")
        for shift in stride(from: 0, to: 32, by: 8) { bits.write(filterLength >> shift & 0xFF, bits: 8) }
        bits.write(pattern: "000 00000")
        bits.write(pattern: "0")
        // The block's header: new tables, the last block, one byte of size;
        // how many bits of its last byte count; and its check byte.
        let flags = 0x80 | 0x40 | (bits.bitCount - 1) % 8
        let size = bits.bytes.count
        var member: [UInt8] = [UInt8(flags), UInt8(0x5A ^ flags ^ size), UInt8(size)]
        member += bits.bytes
        return member
    }

    /// Unpacks a RAR 5 member of one byte in the smallest window.
    private func unpackRAR5(_ packed: [UInt8]) throws -> [UInt8] {
        let unpacker = try RARUnpacker(version: .v50, windowSize: 0, solidArchive: false)
        var output: [UInt8] = []
        try unpacker.unpack(packed: packed, version: .v50, solid: false, unpackedSize: 1, limit: 16) { output += $0 }
        return output
    }

    func testARAR5FilterLongerThanFourMegabytesIsRefused() throws {
        // A filter's stretch is held whole beside the window, and delta
        // makes a second copy: one as long as a window of a gigabyte held
        // three times the memory the window's own limit allows.
        XCTAssertEqual(RAR5Decoder.maxFilterLength, 4 << 20)
        // Over one byte, delta gives its difference from zero.
        XCTAssertEqual(try unpackRAR5(rar5Member(filterLength: 1)), [0 &- UInt8(ascii: "A")])
        XCTAssertThrowsError(try unpackRAR5(rar5Member(filterLength: RAR5Decoder.maxFilterLength + 1))) {
            XCTAssertEqual($0 as? RARError, .damaged(.filter))
        }
    }

    func testTheRAR5DecoderAsksAtEachBlockWhetherItsImportWasCancelled() throws {
        // A block may decode to nothing, so only the decoder can ask.
        let cancellation = ImportCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) { try unpackRAR5(rar5Member(filterLength: 1)) }) {
            XCTAssertTrue($0 is ImportCancelled, "\($0)")
        }
    }
}
