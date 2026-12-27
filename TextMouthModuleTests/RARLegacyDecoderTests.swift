import XCTest
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// The RAR 1.5, 2.0, and 2.9 decoders (FMT58) on streams laid out by hand,
/// for what no sample archive shows: a member whose last match reaches the
/// window's end, and the memory a stream's filter programs may hold.
final class RARLegacyDecoderTests: XCTestCase {

    // MARK: - Helpers

    /// The smallest window, which every member below outgrows.
    private static let windowSize = RARWindow.minimumSize

    /// Unpacks one member that is not solid, in the smallest window.
    private func unpack(
        _ packed: [UInt8], with decoder: any RARDecoder, version: RARDecoderVersion, size: Int64
    ) throws -> [UInt8] {
        let unpacker = RARUnpacker(decoder: decoder, version: version, windowSize: Self.windowSize, solidArchive: false)
        var output: [UInt8] = []
        try unpacker.unpack(packed: packed, version: version, solid: false, unpackedSize: size, limit: 1 << 30) {
            output += $0
        }
        return output
    }

    /// Writes a run of `count` zero code lengths with the symbol that
    /// `prefix` codes, the long zero run of RAR 2.0 (18) and 2.9 (19): seven
    /// bits of `count - 11`.
    private func writeZeroLengths(_ count: Int, prefix: String, to bits: inout RARBitWriter) {
        bits.write(pattern: prefix)
        bits.write(count - 11, bits: 7)
    }

    /// A RAR 2.0 member: the literal "A", then `matches` matches of 258
    /// bytes at distance 1, so every byte is "A".
    ///
    /// Its tables: main symbols 65 ("0") and 297 ("1", length 227 plus five
    /// bits), and distance slots 0 ("0") and 1, by a length table in which
    /// symbol 18 (a long run of zeros) is "0" and symbol 1 is "10".
    private func rar20Member(matches: Int) -> [UInt8] {
        var bits = RARBitWriter()
        bits.write(pattern: "0 0")
        for symbol in 0..<19 {
            bits.write(symbol == 18 ? 1 : (symbol == 1 || symbol == 17 ? 2 : 0), bits: 4)
        }
        writeZeroLengths(65, prefix: "0", to: &bits)
        bits.write(pattern: "10")
        writeZeroLengths(138, prefix: "0", to: &bits)
        writeZeroLengths(93, prefix: "0", to: &bits)
        bits.write(pattern: "10 10 10")
        writeZeroLengths(74, prefix: "0", to: &bits)
        bits.write(pattern: "0")
        for _ in 0..<matches { bits.write(pattern: "1 11111 0") }
        return bits.bytes
    }

    /// A RAR 1.5 member of zeros: a flag byte, a five-byte match from
    /// 32 KB back (code 14), and then zero bits, each six of which are a
    /// two-byte match at distance 1, with a flag byte every four.
    private func rar15Member(zeroBytes: Int) -> [UInt8] {
        var bytes = RARBitWriter.bytes("00000 1011 000 000000000000000")
        bytes += [UInt8](repeating: 0, count: zeroBytes)
        return bytes
    }

    /// A RAR 2.9 member: `programs` filter records, each defining a new
    /// program of `codeSize` zero bytes for the machine (its checksum byte
    /// is 0, the XOR of the rest), over no bytes; then the literal "A".
    /// With `forgettingEach`, each record names program 0, which forgets
    /// every program before it defines its own.
    ///
    /// Its main table codes 65 as "0" and 257 (a filter) as "1", by a
    /// length table in which 19 (a long run of zeros) is "0", 1 is "10",
    /// and 18 (a short run) is "11".
    private func rar29Member(programs: Int, codeSize: Int, forgettingEach: Bool = false, globalBytes: Int = 0) -> [UInt8] {
        var bits = RARBitWriter()
        bits.write(pattern: "0 0")
        for symbol in 0..<20 {
            bits.write(symbol == 19 ? 1 : (symbol == 1 || symbol == 18 ? 2 : 0), bits: 4)
        }
        writeZeroLengths(65, prefix: "0", to: &bits)
        bits.write(pattern: "10")
        writeZeroLengths(138, prefix: "0", to: &bits)
        writeZeroLengths(53, prefix: "0", to: &bits)
        bits.write(pattern: "10")
        writeZeroLengths(138, prefix: "0", to: &bits)
        bits.write(pattern: "11 101")
        for number in stride(from: 1, through: programs, by: 1) {
            // The filter's data: a new program's number, offset 0, and the
            // code, its numbers in the 16-bit form.
            var data = RARBitWriter()
            data.write(pattern: "10")
            data.write(forgettingEach ? 0 : number, bits: 16)
            data.write(pattern: "00 0000 10")
            data.write(codeSize, bits: 16)
            for _ in 0..<codeSize { data.write(0, bits: 8) }
            // Bit 3 supplies a block of global data for this run.
            if globalBytes > 0 {
                data.write(pattern: "10")
                data.write(globalBytes, bits: 16)
                for _ in 0..<globalBytes { data.write(0, bits: 8) }
            }
            // Symbol 257, then flags 0x87: a program number, and two bytes
            // of length.
            bits.write(pattern: "1")
            bits.write(globalBytes > 0 ? 0x8F : 0x87, bits: 8)
            bits.write(data.bytes.count, bits: 16)
            for byte in data.bytes { bits.write(Int(byte), bits: 8) }
        }
        bits.write(pattern: "0")
        return bits.bytes
    }

    // MARK: - A member that ends past the window's end

    func testARAR20MemberWhoseLastMatchCrossesTheWindowsEndComesOutWhole() throws {
        // 1 + 258 x 1,017 bytes: the last match starts 15 bytes before the
        // window's end and finishes after it wraps.
        let matches = 1017
        let size = 1 + 258 * matches
        XCTAssertGreaterThan(size, Self.windowSize)
        XCTAssertLessThan(size - 258, Self.windowSize)
        let output = try unpack(rar20Member(matches: matches), with: RAR20Decoder(), version: .v20, size: Int64(size))
        XCTAssertEqual(output.count, size)
        XCTAssertEqual(Set(output), [UInt8(ascii: "A")])
    }

    func testARAR15MemberWhoseLastMatchCrossesTheWindowsEndComesOutWhole() throws {
        // 5 + 2 x 131,070 bytes: the window holds an even count, so the
        // last two-byte match has one byte on each side of its end.
        let size = 5 + 2 * 131_070
        XCTAssertEqual(size, Self.windowSize + 1)
        let output = try unpack(rar15Member(zeroBytes: 130_000), with: RAR15Decoder(), version: .v15, size: Int64(size))
        XCTAssertEqual(output.count, size)
        XCTAssertEqual(Set(output), [0])
    }

    // MARK: - The programs a stream may hold

    func testFourOfTheLongestProgramsMayBeHeldAtOnce() throws {
        XCTAssertEqual(RAR29Decoder.maxHeldProgramCode, 4 * 0x10000)
        let output = try unpack(rar29Member(programs: 4, codeSize: 65_000), with: RAR29Decoder(), version: .v29, size: 1)
        XCTAssertEqual(output, Array("A".utf8))
    }

    func testProgramsPastTheCodeCapAreRefusedBeforeTheyAreParsed() {
        // Without the cap, 1,025 such programs held about 1.6 GB.
        XCTAssertThrowsError(
            try unpack(rar29Member(programs: 5, codeSize: 65_000), with: RAR29Decoder(), version: .v29, size: 1)
        ) { XCTAssertEqual($0 as? RARError, .tooLarge(.filters)) }
    }

    func testProgramsAStreamForgetsStillCountWhileItsFiltersMayHoldThem() throws {
        // Each record forgets the programs before it and defines its own,
        // and each one's filter waits in the window with its program. When
        // forgetting gave the code back, 8,192 of the longest could wait at
        // once: gigabytes of parsed commands.
        let four = rar29Member(programs: 4, codeSize: 65_000, forgettingEach: true)
        XCTAssertEqual(try unpack(four, with: RAR29Decoder(), version: .v29, size: 1), Array("A".utf8))
        let five = rar29Member(programs: 5, codeSize: 65_000, forgettingEach: true)
        XCTAssertThrowsError(try unpack(five, with: RAR29Decoder(), version: .v29, size: 1)) {
            XCTAssertEqual($0 as? RARError, .tooLarge(.filters))
        }
    }

    /// Filling alone must refuse too much queued data, before the separate
    /// limit on the number of filters applied to one stretch can stop it.
    func testWaitingProgramsAreChargedForTheirGlobalData() throws {
        let decoder = RAR29Decoder()
        var window = RARWindow(size: 0)
        let block = 4_096
        let packed = rar29Member(programs: window.size / block + 1, codeSize: 16, forgettingEach: true, globalBytes: block)
        try decoder.begin(packed: packed, reset: true, unpackedSize: 1, version: .v29)
        XCTAssertThrowsError(try decoder.fill(&window)) { XCTAssertEqual($0 as? RARError, .tooLarge(.filters)) }
    }

    // MARK: - The commands a member's programs may run

    func testAMembersProgramsEarnCommandsByTheBytesItUnpacksNotTheSizeItDeclares() throws {
        // The member's one byte earns its commands over the first run's, as
        // do the few more that the zero bits padding its last byte decode to.
        let honest = RAR29Decoder()
        XCTAssertEqual(try unpack(rar29Member(programs: 0, codeSize: 0), with: honest, version: .v29, size: 1), Array("A".utf8))
        XCTAssertGreaterThan(honest.commandsLeft, RARVM.commandLimit)
        XCTAssertLessThanOrEqual(honest.commandsLeft, RARVM.commandLimit + 8 * RARVMBudget.commandsPerByte)
        // A header that declares a gigabyte earns nothing by saying so:
        // once it gave the member 512 commands for each byte declared.
        let overstated = RAR29Decoder()
        XCTAssertThrowsError(try unpack(rar29Member(programs: 0, codeSize: 0), with: overstated, version: .v29, size: 1 << 30)) {
            XCTAssertEqual($0 as? RARError, .truncated)
        }
        XCTAssertEqual(overstated.commandsLeft, honest.commandsLeft)
    }

    func testAMemberStartsWithNoCommandsOfItsOwn() throws {
        // Once each member began with a run of 25,000,000 commands, so an
        // archive of 10,000 members of a byte each could run 2.5e11. Now the
        // budget is the archive's: the second member's bytes earn as many
        // commands again, and its start gives none back.
        let decoder = RAR29Decoder()
        let member = rar29Member(programs: 0, codeSize: 0)
        XCTAssertEqual(try unpack(member, with: decoder, version: .v29, size: 1), Array("A".utf8))
        let earnedByOne = decoder.commandsLeft - RARVM.commandLimit
        XCTAssertGreaterThan(earnedByOne, 0)
        XCTAssertEqual(try unpack(member, with: decoder, version: .v29, size: 1), Array("A".utf8))
        XCTAssertEqual(decoder.commandsLeft - RARVM.commandLimit, 2 * earnedByOne)
    }

    // MARK: - Cancellation

    func testADecoderAsksAtEachBlockWhetherItsImportWasCancelled() throws {
        // A block may decode to nothing, so only the decoder can ask.
        let cancellation = ImportCancellation()
        cancellation.cancel()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertThrowsError(try unpack(rar29Member(programs: 0, codeSize: 0), with: RAR29Decoder(), version: .v29, size: 1)) {
                XCTAssertTrue($0 is ImportCancelled, "RAR 2.9: \($0)")
            }
            XCTAssertThrowsError(try unpack(rar20Member(matches: 1), with: RAR20Decoder(), version: .v20, size: 259)) {
                XCTAssertTrue($0 is ImportCancelled, "RAR 2.0: \($0)")
            }
        }
        // Outside a cancelled import the same members unpack.
        XCTAssertEqual(try unpack(rar20Member(matches: 1), with: RAR20Decoder(), version: .v20, size: 259).count, 259)
    }
}
