import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// TextMouth's Zstandard decoder on frames built by hand (phase 1 of
/// Zstandard support): every block type, every literals section, and every
/// sequence mode, including those Python's encoder never chooses; the
/// repeated offsets against the format's own table; and the refusals, each
/// before anything of the size a frame declares is allocated.
final class ZstdFrameTests: XCTestCase {

    // MARK: - Helpers

    private typealias Bytes = ZstdTestBytes

    /// The codes of the format's example tree (RFC 8878 4.2.1.1): A 1, B 01,
    /// C 001, E 0000, F 0001, as symbols 65 to 70; D has none.
    private static let exampleCodes: [UInt8: (value: Int, width: Int)] = [65: (1, 1), 66: (1, 2), 67: (1, 3), 69: (0, 4), 70: (1, 4)]

    /// The example tree's description: weights for symbols 0 to 69, with F's
    /// implied.
    private static let exampleTree = ZstdTestBytes.directWeights([UInt8](repeating: 0, count: 65) + [4, 3, 2, 0, 1])

    /// The Huffman stream of `literals`, which use only the example's codes.
    private func exampleStream(_ literals: [UInt8]) -> [UInt8] {
        Bytes.backwardStream(literals.compactMap { Self.exampleCodes[$0] })
    }

    /// Four Huffman streams of `literals` after their jump table: a quarter
    /// each, rounded up, and the rest in the fourth.
    private func fourStreams(_ literals: [UInt8]) -> [UInt8] {
        let segment = (literals.count + 3) / 4
        let streams = (0..<4).map { index in
            exampleStream(Array(literals[min(index * segment, literals.count)..<min((index + 1) * segment, literals.count)]))
        }
        var bytes: [UInt8] = []
        for stream in streams.prefix(3) { bytes += Bytes.littleEndian(UInt64(stream.count), count: 2) }
        for stream in streams { bytes += stream }
        return bytes
    }

    /// What literals and sequences make when carried out plainly, byte by
    /// byte: an independent model of sequence execution for the expected
    /// bytes. Each sequence is a literal length, an offset, and a match length.
    private func carriedOut(before: [UInt8], literals: [UInt8], sequences: [(literals: Int, offset: Int, match: Int)]) -> [UInt8] {
        var output = before
        var next = 0
        for sequence in sequences {
            output += literals[next..<(next + sequence.literals)]
            next += sequence.literals
            for _ in 0..<sequence.match { output.append(output[output.count - sequence.offset]) }
        }
        output += literals[next...]
        return output
    }

    /// The state of `table` that decodes to `symbol` (its first).
    private func state(of symbol: UInt8, in table: ZstdFSETable) throws -> Int {
        try XCTUnwrap(table.entries.firstIndex { $0.symbol == symbol }, "no state of symbol \(symbol)")
    }

    /// Where each frame's header and blocks end in `bytes`, and where each
    /// frame ends: the places a stream may be cut, and those where a cut
    /// leaves whole frames.
    private func boundaries(of bytes: [UInt8]) throws -> (places: [Int], frameEnds: Set<Int>) {
        let frames = try Bytes.layout(of: bytes)
        var places: [Int] = []
        for frame in frames {
            places += frame.places
            places.append(frame.end)
        }
        return (places, Set(frames.map(\.end)))
    }

    /// A frame with a 1 KB window: `before` in raw blocks of 1,000 bytes at
    /// most, then a compressed block of `literals` and one sequence in RLE
    /// modes, which takes all the literals and then a match whose offset code
    /// reads `offsetBits` and whose length code reads `matchBits`.
    private func frameWithOneMatch(
        after before: [UInt8], literals: [UInt8] = [], offsetCode: UInt8, offsetBits: (value: Int, width: Int),
        matchCode: UInt8 = 0, matchBits: (value: Int, width: Int) = (0, 0)
    ) -> [UInt8] {
        var section = Bytes.rawLiterals(literals)
        section += Bytes.sequencesHeader(count: 1, literalLength: 1, offset: 1, matchLength: 1)
        section += [UInt8(literals.count), offsetCode, matchCode]
        section += Bytes.backwardStream([offsetBits, matchBits])
        var bytes = Bytes.frameHeader(windowLog: 10)
        for start in stride(from: 0, to: before.count, by: 1_000) {
            bytes += Bytes.block(type: 0, last: false, Array(before[start..<min(start + 1_000, before.count)]))
        }
        bytes += Bytes.block(type: 2, last: true, section)
        return bytes
    }

    // MARK: - Blocks

    func testRawAndRLEBlocksMakeTheirBytes() throws {
        var frame = Bytes.frameHeader(windowLog: 10)
        frame += Bytes.block(type: 1, last: false, [UInt8(ascii: "-")], size: 1_024)
        frame += Bytes.block(type: 0, last: false, Array("Hello, ".utf8))
        frame += Bytes.block(type: 1, last: false, [UInt8(ascii: "z")], size: 5)
        frame += Bytes.block(type: 0, last: false, [])
        frame += Bytes.block(type: 0, last: true, Array("!".utf8))
        var expected = [UInt8](repeating: UInt8(ascii: "-"), count: 1_024)
        expected += Array("Hello, zzzzz!".utf8)
        XCTAssertEqual(try Bytes.decode(frame), expected)
        // A block over the window's 1 KB block maximum is refused by its header.
        var over = Bytes.frameHeader(windowLog: 10)
        over += Bytes.block(type: 1, last: true, [0], size: 1_025)
        Bytes.assertThrows(.damaged(.blockHeader), try Bytes.decode(over))
        // Block type 3 is reserved.
        var reserved = Bytes.frameHeader(windowLog: 10)
        reserved += Bytes.block(type: 3, last: true, [0, 0])
        Bytes.assertThrows(.damaged(.blockHeader), try Bytes.decode(reserved))
    }

    func testEveryLiteralsSectionWithNoSequences() throws {
        var frame = Bytes.frameHeader(windowLog: 17)
        var expected: [UInt8] = []
        // Raw literals with headers of 1, 2, and 3 bytes.
        for count in [5, 100, 5_000] {
            let literals = (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 7) }
            var section = Bytes.rawLiterals(literals)
            section.append(0)
            frame += Bytes.block(type: 2, last: false, section)
            expected += literals
        }
        // RLE literals.
        var rle = Bytes.simpleLiteralsHeader(type: 1, count: 40)
        rle += [UInt8(ascii: "x"), 0]
        frame += Bytes.block(type: 2, last: false, rle)
        expected += [UInt8](repeating: UInt8(ascii: "x"), count: 40)
        // Huffman literals in one stream, with the example tree.
        let oneStream = Array("ABCEFFECBAAB".utf8)
        var huffman = Bytes.huffmanLiterals(count: oneStream.count, tree: Self.exampleTree, stream: exampleStream(oneStream))
        huffman.append(0)
        frame += Bytes.block(type: 2, last: false, huffman)
        expected += oneStream
        // Treeless: the same tree, not sent again.
        let reused = Array("FACE".utf8)
        var treeless = Bytes.huffmanLiterals(count: reused.count, tree: nil, stream: exampleStream(reused))
        treeless.append(0)
        frame += Bytes.block(type: 2, last: false, treeless)
        expected += reused
        // Four streams, with headers of fields of 10, 14, and 18 bits.
        let letters = Array("ABCEF".utf8)
        for (sizeFormat, count) in [(1, 18), (2, 2_000), (3, 20_000)] {
            let literals = (0..<count).map { letters[($0 * 3 + $0 / 7) % letters.count] }
            let streams = fourStreams(literals)
            var section = Bytes.huffmanLiteralsHeader(type: 2, sizeFormat: sizeFormat, count: count, codedSize: Self.exampleTree.count + streams.count)
            section += Self.exampleTree
            section += streams
            section.append(0)
            frame += Bytes.block(type: 2, last: false, section)
            expected += literals
        }
        // "0 sequences" in the two-byte form ends the section too.
        var twoByteZero = Bytes.rawLiterals(Array("end".utf8))
        twoByteZero += [0x80, 0x00]
        frame += Bytes.block(type: 2, last: true, twoByteZero)
        expected += Array("end".utf8)
        XCTAssertEqual(try Bytes.decode(frame), expected)
    }

    func testLiteralsSectionsTheFormatRefuses() {
        /// A frame of one compressed block of `section`.
        func frame(_ section: [UInt8]) -> [UInt8] {
            var bytes = Bytes.frameHeader(windowLog: 17)
            bytes += Bytes.block(type: 2, last: true, section)
            return bytes
        }
        // Treeless literals with no tree before them.
        var treeless = Bytes.huffmanLiterals(count: 4, tree: nil, stream: exampleStream(Array("FACE".utf8)))
        treeless.append(0)
        Bytes.assertThrows(.damaged(.literals), try Bytes.decode(frame(treeless)), "treeless first")
        // Four streams of fewer than 6 literals.
        let five = fourStreams(Array("ABCEF".utf8))
        var fewFour = Bytes.huffmanLiteralsHeader(type: 2, sizeFormat: 1, count: 5, codedSize: Self.exampleTree.count + five.count)
        fewFour += Self.exampleTree
        fewFour += five
        fewFour.append(0)
        Bytes.assertThrows(.damaged(.literals), try Bytes.decode(frame(fewFour)), "5 literals in four streams")
        // A jump table that leaves the fourth stream no byte.
        var streams = fourStreams(Array("ABCEFA".utf8))
        let firstThree = (0..<3).map { Int(streams[$0 * 2]) | Int(streams[$0 * 2 + 1]) << 8 }
        streams = Array(streams.prefix(6 + firstThree.reduce(0, +)))
        var noFourth = Bytes.huffmanLiteralsHeader(type: 2, sizeFormat: 1, count: 6, codedSize: Self.exampleTree.count + streams.count)
        noFourth += Self.exampleTree
        noFourth += streams
        noFourth.append(0)
        Bytes.assertThrows(.damaged(.literals), try Bytes.decode(frame(noFourth)), "no fourth stream")
        // Raw literals past the block's end, a block with no sequences
        // section, and an empty compressed block.
        Bytes.assertThrows(.damaged(.literals), try Bytes.decode(frame([5 << 3, 1, 2])), "5 literals, 2 there")
        Bytes.assertThrows(.damaged(.sequences), try Bytes.decode(frame([0])), "no sequences section")
        Bytes.assertThrows(.damaged(.literals), try Bytes.decode(frame([])), "an empty compressed block")
        // Literals past the block maximum (1 KB for this window).
        var big = Bytes.frameHeader(windowLog: 10)
        var section = Bytes.simpleLiteralsHeader(type: 1, count: 1_025)
        section += [0, 0]
        big += Bytes.block(type: 2, last: true, section)
        Bytes.assertThrows(.damaged(.literals), try Bytes.decode(big), "1,025 RLE literals in a 1 KB block")
    }

    // MARK: - Sequences

    func testPredefinedModeAndTheOrderOfTheFirstStatesAndExtraBits() throws {
        // One sequence with the predefined tables: literal length state 3
        // (code 3), offset state 14 (code 2), match length state 1 (code 1, a
        // length of 4); then the offset's 2 extra bits, 2: offset value 6,
        // offset 3.
        var section = Bytes.rawLiterals(Array("abc".utf8))
        section += Bytes.sequencesHeader(count: 1, literalLength: 0, offset: 0, matchLength: 0)
        section += Bytes.backwardStream([(3, 6), (14, 5), (1, 6), (2, 2)])
        var frame = Bytes.frameHeader(windowLog: 10)
        frame += Bytes.block(type: 2, last: true, section)
        XCTAssertEqual(try Bytes.decode(frame), Array("abcabca".utf8))
    }

    func testRLEModeAndTheRepeatCodesOfAnOffset() throws {
        // Three sequences of literal length 1 and match length 3 (RLE codes 1
        // and 0), whose offset code 1 reads one bit: values 3, 2, 3 name the
        // third, second, and third repeated offsets, from 1, 4, 8.
        let before = Array("abcdefgh".utf8)
        let literals = Array("0123456789".utf8)
        var section = Bytes.rawLiterals(literals)
        section += Bytes.sequencesHeader(count: 3, literalLength: 1, offset: 1, matchLength: 1)
        section += [1, 1, 0]
        section += Bytes.backwardStream([(1, 1), (0, 1), (1, 1)])
        var frame = Bytes.frameHeader(windowLog: 10)
        frame += Bytes.block(type: 0, last: false, before)
        frame += Bytes.block(type: 2, last: true, section)
        // Offsets: 8 (the third), then 1 (now the second), then 4 (now the third).
        let expected = carriedOut(before: before, literals: literals, sequences: [(1, 8, 3), (1, 1, 3), (1, 4, 3)])
        XCTAssertEqual(try Bytes.decode(frame), expected)
        // An RLE symbol past its code's highest is damage: 36 for a literal length.
        var past = Bytes.rawLiterals(literals)
        past += Bytes.sequencesHeader(count: 1, literalLength: 1, offset: 1, matchLength: 1)
        past += [36, 1, 0, 0x02]
        var pastFrame = Bytes.frameHeader(windowLog: 10)
        pastFrame += Bytes.block(type: 2, last: true, past)
        Bytes.assertThrows(.damaged(.sequences), try Bytes.decode(pastFrame))
    }

    func testFSEModeThenRepeatModeAndTheOrderOfTheStateUpdates() throws {
        // Each table has one symbol of count 1, whose one state reads all 5
        // bits of its update and so reaches any state, and one of count 31.
        let literalCounts = [0, 31, 0, 1]
        let offsetCounts = [0, 0, 31, 1]
        let matchCounts = [0, 0, 0, 1, 31]
        let literalTable = try ZstdFSETable(counts: literalCounts.map(Int16.init), accuracyLog: 5)
        let offsetTable = try ZstdFSETable(counts: offsetCounts.map(Int16.init), accuracyLog: 5)
        let matchTable = try ZstdFSETable(counts: matchCounts.map(Int16.init), accuracyLog: 5)
        let before = Array("0123456789".utf8)
        let literals = Array("ABCDEFGH".utf8)
        // Sequence 1: literal length 3 (code 3), offset code 3 with 3 extra
        // bits of 2 (value 10, offset 7), match length 6 (code 3). Its
        // updates, in the order literal length, match length, offset, move
        // each state to one of the other symbol. Sequence 2: literal length
        // 1, offset code 2 with 2 extra bits of 3 (value 7, offset 4), match
        // length 7 (code 4), and no update after it.
        var reads: [(value: Int, width: Int)] = []
        reads.append((try state(of: 3, in: literalTable), 5))
        reads.append((try state(of: 3, in: offsetTable), 5))
        reads.append((try state(of: 3, in: matchTable), 5))
        reads.append((2, 3))
        reads.append((try state(of: 1, in: literalTable), 5))
        reads.append((try state(of: 4, in: matchTable), 5))
        reads.append((try state(of: 2, in: offsetTable), 5))
        reads.append((3, 2))
        var section = Bytes.rawLiterals(literals)
        section += Bytes.sequencesHeader(count: 2, literalLength: 2, offset: 2, matchLength: 2)
        section += Bytes.fseDescription(accuracyLog: 5, counts: literalCounts)
        section += Bytes.fseDescription(accuracyLog: 5, counts: offsetCounts)
        section += Bytes.fseDescription(accuracyLog: 5, counts: matchCounts)
        section += Bytes.backwardStream(reads)
        // The next block repeats all three tables: one sequence from the
        // states of the count-31 symbols; offset value 4 is offset 1.
        let more = Array("xyz".utf8)
        var repeatReads: [(value: Int, width: Int)] = []
        repeatReads.append((try state(of: 1, in: literalTable), 5))
        repeatReads.append((try state(of: 2, in: offsetTable), 5))
        repeatReads.append((try state(of: 4, in: matchTable), 5))
        repeatReads.append((0, 2))
        var repeated = Bytes.rawLiterals(more)
        repeated += Bytes.sequencesHeader(count: 1, literalLength: 3, offset: 3, matchLength: 3)
        repeated += Bytes.backwardStream(repeatReads)
        var frame = Bytes.frameHeader(windowLog: 10)
        frame += Bytes.block(type: 0, last: false, before)
        frame += Bytes.block(type: 2, last: false, section)
        frame += Bytes.block(type: 2, last: true, repeated)
        let first = carriedOut(before: before, literals: literals, sequences: [(3, 7, 6), (1, 4, 7)])
        XCTAssertEqual(try Bytes.decode(frame), carriedOut(before: first, literals: more, sequences: [(1, 1, 7)]))
    }

    func testThreeByteSequenceCounts() throws {
        // 33,000 sequences, past the two-byte form's 32,511: each copies 3
        // bytes from 1 back (literal length 0, offset value 4, match length 3).
        let count = 33_000
        var section: [UInt8] = [0]
        section += Bytes.sequencesHeader(count: count, literalLength: 1, offset: 1, matchLength: 1)
        section += [0, 2, 0]
        section += Bytes.backwardStream([(value: Int, width: Int)](repeating: (0, 2), count: count))
        var frame = Bytes.frameHeader(windowLog: 17)
        frame += Bytes.block(type: 0, last: false, Array("a".utf8))
        frame += Bytes.block(type: 2, last: true, section)
        XCTAssertEqual(try Bytes.decode(frame), [UInt8](repeating: UInt8(ascii: "a"), count: 1 + 3 * count))
    }

    func testSequencesSectionsTheFormatRefuses() {
        /// A frame of 10 raw bytes, then one compressed block of the literals
        /// "abc" and `sequences`.
        func frame(_ sequences: [UInt8]) -> [UInt8] {
            var section = Bytes.rawLiterals(Array("abc".utf8))
            section += sequences
            var bytes = Bytes.frameHeader(windowLog: 10)
            bytes += Bytes.block(type: 0, last: false, Array("0123456789".utf8))
            bytes += Bytes.block(type: 2, last: true, section)
            return bytes
        }
        /// One sequence in RLE mode, of literal length code `literalLength`,
        /// offset code `offsetCode`, and match length code `matchLength`,
        /// whose stream holds `reads`.
        func one(literalLength: UInt8 = 0, offsetCode: UInt8, matchLength: UInt8 = 0, reads: [(value: Int, width: Int)]) -> [UInt8] {
            var bytes = Bytes.sequencesHeader(count: 1, literalLength: 1, offset: 1, matchLength: 1)
            bytes += [literalLength, offsetCode, matchLength]
            bytes += Bytes.backwardStream(reads)
            return bytes
        }
        // The modes byte's reserved bits: one sequence, predefined modes, and bit 0 set.
        var reserved: [UInt8] = [1, 0x01]
        reserved += Bytes.backwardStream([(3, 6), (14, 5), (1, 6), (2, 2)])
        Bytes.assertThrows(.damaged(.sequences), try Bytes.decode(frame(reserved)), "reserved bits")
        // Repeat mode in the first compressed block.
        var repeatFirst = Bytes.sequencesHeader(count: 1, literalLength: 3, offset: 0, matchLength: 0)
        repeatFirst.append(0x01)
        Bytes.assertThrows(.damaged(.sequences), try Bytes.decode(frame(repeatFirst)), "repeat with no table")
        // Bytes after "0 sequences".
        Bytes.assertThrows(.damaged(.sequences), try Bytes.decode(frame([0, 0])), "a byte after 0 sequences")
        // A literal length past the literals: 4 of 3. (Offset code 2 with 2
        // extra bits of 0 is offset value 4, offset 1.)
        Bytes.assertThrows(.damaged(.sequences), try Bytes.decode(frame(one(literalLength: 4, offsetCode: 2, reads: [(0, 2)]))))
        // A stream with a bit to spare, and one a bit short.
        Bytes.assertThrows(.damaged(.sequences), try Bytes.decode(frame(one(offsetCode: 2, reads: [(0, 3)]))), "a bit to spare")
        Bytes.assertThrows(.damaged(.sequences), try Bytes.decode(frame(one(offsetCode: 2, reads: [(0, 1)]))), "a bit short")
        // Offset 0: value 3 after a literal length of 0, with the most recent
        // offset 1 (golden-error-off0.bin.zst is the same refusal).
        Bytes.assertThrows(.damaged(.offset), try Bytes.decode(frame(one(offsetCode: 1, reads: [(1, 1)]))), "offset 0")
        // The match comes before any literal (its length is 0), so 10 bytes
        // are there: offset code 3 with 3 extra bits gives values 8 to 15,
        // offsets 5 to 12. Offset 11 is past them; offset 10 is fine.
        Bytes.assertThrows(.damaged(.offset), try Bytes.decode(frame(one(offsetCode: 3, reads: [(6, 3)]))), "offset 11 of 10 bytes")
        XCTAssertNoThrow(try Bytes.decode(frame(one(offsetCode: 3, reads: [(5, 3)]))), "offset 10 of 10 bytes")
        // A match past the block maximum, 1 KB in this window: match length
        // code 52 with 16 extra bits of 0 is 65,539.
        Bytes.assertThrows(.damaged(.blockSize), try Bytes.decode(frame(one(offsetCode: 2, matchLength: 52, reads: [(0, 2), (0, 16)]))))
    }

    func testRepeatedOffsetsFollowTheFormatsTable() throws {
        // RFC 8878 3.1.1.5's table, its errata applied (format 0.4.3).
        let steps: [(value: Int, literalLength: Int, after: [Int])] = [
            (1114, 11, [1111, 1, 4]), (1, 22, [1111, 1, 4]), (2225, 22, [2222, 1111, 1]),
            (1114, 111, [1111, 2222, 1111]), (3336, 33, [3333, 1111, 2222]), (2, 22, [1111, 3333, 2222]),
            (3, 33, [2222, 1111, 3333]), (3, 0, [2221, 2222, 1111]), (1, 0, [2222, 2221, 1111])
        ]
        var repeated = (1, 4, 8)
        for (index, step) in steps.enumerated() {
            let offset = try ZstdBlockDecoder.resolveOffset(step.value, literalLength: step.literalLength, &repeated)
            XCTAssertEqual([repeated.0, repeated.1, repeated.2], step.after, "after step \(index)")
            XCTAssertEqual(offset, repeated.0, "the offset used is the most recent one, at step \(index)")
        }
        // Offset value 3 after a literal length of 0 is the most recent less
        // one, which may not come to 0.
        var ones = (1, 4, 8)
        Bytes.assertThrows(.damaged(.offset), try ZstdBlockDecoder.resolveOffset(3, literalLength: 0, &ones))
    }

    // MARK: - Windows and Offsets

    func testAnOffsetMayReachTheWholeWindowButNoFurther() throws {
        // A 1 KB window: 1,100 bytes before, then a match from 1,024 back is
        // fine, and one from 1,025 back is past the window. The buffer, a
        // window and a block, wraps before the match, which starts in the
        // stretch before the wrap.
        let before = (0..<1_100).map { UInt8(truncatingIfNeeded: $0 &* 13) }
        /// The 1,100 bytes, then a block whose one sequence copies `literals`
        /// (its literal length code is their count) and then matches 3 bytes
        /// (match length code 0) from `offset` back.
        func frame(offset: Int, literals: [UInt8] = []) -> [UInt8] {
            // Offset code 10 reads 10 bits: value 1,024 plus them, offset the value less 3.
            frameWithOneMatch(after: before, literals: literals, offsetCode: 10, offsetBits: (offset + 3 - 1_024, 10))
        }
        XCTAssertEqual(try Bytes.decode(frame(offset: 1_024)), carriedOut(before: before, literals: [], sequences: [(0, 1_024, 3)]))
        Bytes.assertThrows(.damaged(.offset), try Bytes.decode(frame(offset: 1_025)))
        // After 3 literals in the same block the window still reaches 1,024
        // bytes, though 1,103 have been written.
        let abc = Array("abc".utf8)
        XCTAssertEqual(try Bytes.decode(frame(offset: 1_024, literals: abc)), carriedOut(before: before, literals: abc, sequences: [(3, 1_024, 3)]))
        Bytes.assertThrows(.damaged(.offset), try Bytes.decode(frame(offset: 1_025, literals: abc)), "a match after literals, 1,025 back")
    }

    func testAWindowOverTheLimitIsRefusedBeforeAnythingIsAllocated() throws {
        /// Feeds `header` and a block to a decoder with `limit`, and checks
        /// the refusal and that the window holds nothing.
        func refuse(_ header: [UInt8], limit: Int, _ message: String) {
            var decoder = ZstdDecoder(windowLimit: limit)
            decoder.feed(header)
            decoder.feed(Bytes.block(type: 0, last: true, Array("x".utf8)))
            Bytes.assertThrows(.tooLarge(.window), try decoder.next(), message)
            XCTAssertEqual(decoder.windowBytes, 0, "nothing allocated: \(message)")
        }
        // A 2 GB window over the Mac's 1 GB, and a 512 MB one over the
        // iPhone's 256 MB.
        refuse(Bytes.frameHeader(windowLog: 31), limit: Bytes.macWindowLimit, "2 GB")
        refuse(Bytes.frameHeader(windowLog: 29), limit: Bytes.phoneWindowLimit, "512 MB")
        // A single segment's window is its content size: here 2^40 bytes.
        refuse(Bytes.frameHeader(contentSize: 1 << 40, singleSegment: true), limit: Bytes.macWindowLimit, "a huge content size")
        // The largest window the descriptor allows: 3.75 TB.
        refuse(Bytes.frameHeader(windowLog: 41, windowMantissa: 7), limit: Bytes.macWindowLimit, "3.75 TB")
        // Under the limit, the window grows only as far as the frame writes.
        var decoder = ZstdDecoder(windowLimit: Bytes.phoneWindowLimit)
        decoder.feed(Bytes.frameHeader(windowLog: 27))
        decoder.feed(Bytes.block(type: 1, last: true, [7], size: 100))
        XCTAssertEqual(try decoder.next(), [UInt8](repeating: 7, count: 100))
        XCTAssertLessThanOrEqual(decoder.windowBytes, ZstdDecoder.maxBlockSize, "a 128 MB window that holds 100 bytes")
        // A huge content size in a frame with a small window allocates
        // nothing for it, and is refused when the frame ends short of it.
        var short = ZstdDecoder(windowLimit: Bytes.macWindowLimit)
        short.feed(Bytes.frameHeader(windowLog: 10, contentSize: 1 << 40))
        short.feed(Bytes.block(type: 0, last: true, Array("five!".utf8)))
        Bytes.assertThrows(.damaged(.contentSize), try short.next())
        XCTAssertLessThanOrEqual(short.windowBytes, 2_048, "the window and one block of 1 KB")
    }

    func testALimitOfEveryByteNeverOverflowsTheBuffersSize() throws {
        // A caller may pass Int.max for "no limit". The buffer is a window
        // and a block, so a single segment that declares a content size
        // within a block of 2^63 would overflow that sum: the limit is kept a
        // block lower, and such a frame is refused with nothing allocated.
        var huge = ZstdDecoder(windowLimit: .max)
        XCTAssertEqual(huge.windowLimit, Int.max - ZstdDecoder.maxBlockSize)
        huge.feed(Bytes.frameHeader(contentSize: UInt64(Int.max), singleSegment: true))
        huge.feed(Bytes.block(type: 0, last: true, Array("x".utf8)))
        Bytes.assertThrows(.tooLarge(.window), try huge.next(), "a single segment of 2^63 - 1 bytes")
        XCTAssertEqual(huge.windowBytes, 0, "nothing allocated")
        // The largest size the limit allows: the buffer's size is Int.max
        // exactly, it grows only as the frame writes, and the frame is
        // refused when it ends short of what it declares.
        var most = ZstdDecoder(windowLimit: .max)
        most.feed(Bytes.frameHeader(contentSize: UInt64(Int.max - ZstdDecoder.maxBlockSize), singleSegment: true))
        most.feed(Bytes.block(type: 0, last: true, Array("five!".utf8)))
        Bytes.assertThrows(.damaged(.contentSize), try most.next())
        XCTAssertLessThanOrEqual(most.windowBytes, ZstdDecoder.maxBlockSize, "one block at most for 5 bytes")
        // A limit below 0 allows no window at all.
        XCTAssertEqual(ZstdDecoder(windowLimit: -5).windowLimit, 0)
    }

    func testABufferPastTheLargestStepTakesItsWholeCapacityAtOnce() throws {
        // A window of 80 MB (2^26 and two eighths of it) and no content
        // size, so the buffer may hold the window and a block. Each RLE block
        // writes 128 KB of its own number, one block past the largest step.
        let blockSize = ZstdDecoder.maxBlockSize
        let step = ArchiveWindowGrowth.largestStep
        let blocks = step / blockSize + 1
        var frame = Bytes.frameHeader(windowLog: 26, windowMantissa: 2)
        for index in 0..<blocks {
            frame += Bytes.block(type: 1, last: index == blocks - 1, [UInt8(truncatingIfNeeded: index)], size: blockSize)
        }
        var decoder = ZstdDecoder(windowLimit: Bytes.macWindowLimit)
        decoder.feed(frame)
        // The buffer's size after each block.
        var sizes: [Int] = []
        while let block = try decoder.next() {
            let number = UInt8(truncatingIfNeeded: sizes.count)
            XCTAssertTrue(block.count == blockSize && block.allSatisfy { $0 == number }, "block \(sizes.count): \(block.count) bytes")
            sizes.append(decoder.windowBytes)
        }
        XCTAssertEqual(sizes.count, blocks)
        guard sizes.count == blocks else { return }
        // Up to the step the buffer doubles as it is written.
        XCTAssertEqual(sizes[0], blockSize)
        XCTAssertEqual(sizes[2], 4 * blockSize, "three blocks in a buffer doubled twice")
        XCTAssertEqual(sizes[blocks - 2], step)
        // Past it the buffer takes the window and a block at once, rather
        // than doubling to 64 MB beside the 32 MB it held: a buffer that
        // doubled to the iPhone's cap would hold half as much again for a
        // moment, and a zeroed copy of the bytes added beside the two.
        XCTAssertEqual(sizes[blocks - 1], (80 << 20) + blockSize)
    }

    func testAStreamOfKnownSizeNeedsNoLargerWindowAndMayNotPassIt() throws {
        // A 7z coder declares the size its stream decodes to (FMT62). Two
        // frames whose windows, 2 GB and 512 MB, are over the iPhone's cap
        // and declare no content size.
        let first = Array("The first frame's bytes.".utf8)
        let second = Array(" Then the second's.".utf8)
        var stream = Bytes.frameHeader(windowLog: 31)
        stream += Bytes.block(type: 0, last: true, first)
        stream += Bytes.frameHeader(windowLog: 29)
        stream += Bytes.block(type: 0, last: true, second)
        let size = first.count + second.count

        /// Decodes `stream` whole through a decoder of `decodedSize`.
        func decoded(knowing decodedSize: Int?) throws -> (bytes: [UInt8], window: Int) {
            var decoder = ZstdDecoder(windowLimit: Bytes.phoneWindowLimit, decodedSize: decodedSize)
            decoder.feed(stream)
            var bytes: [UInt8] = []
            while let piece = try decoder.next() { bytes += piece }
            try decoder.finish()
            return (bytes, decoder.windowBytes)
        }
        // Knowing the size, no window larger than it is needed, and the
        // buffer holds the size and a block at most.
        let known = try decoded(knowing: size)
        XCTAssertEqual(known.bytes, first + second)
        XCTAssertLessThanOrEqual(known.window, size + ZstdDecoder.maxBlockSize)
        // Unknown, the first window is over the cap.
        Bytes.assertThrows(.tooLarge(.window), try decoded(knowing: nil), "no size known")
        // A stream that decodes past the size it is known by is damaged: the
        // second frame's block, here, before any of it is given.
        var decoder = ZstdDecoder(windowLimit: Bytes.phoneWindowLimit, decodedSize: size - 1)
        decoder.feed(stream)
        XCTAssertEqual(try decoder.next(), first)
        Bytes.assertThrows(.damaged(.contentSize), try decoder.next(), "one byte past the size")
        // A size below 0 is no bytes at all.
        XCTAssertEqual(ZstdDecoder(windowLimit: 1 << 20, decodedSize: -1).decodedSize, 0)
    }

    func testAStreamOfKnownSizeEndsWithTheFrameOfItsLastByte() throws {
        // An encrypted 7z folder's AES stage hands on the zeros that pad its
        // last block (FMT62): after the frame that decodes the known size's
        // last byte, they are not the stream's, and are never read.
        let text = Array("Twenty-two bytes of it".utf8)
        var frame = Bytes.frameHeader(checksum: true)
        frame += Bytes.block(type: 0, last: false, text)
        // A last block of no bytes, which the size must not end before.
        frame += Bytes.block(type: 0, last: true, [])
        var hash = ZstdXXHash64()
        text.withUnsafeBytes { hash.update($0) }
        frame += Bytes.littleEndian(hash.digest(), count: 4)

        /// Decodes `stream` through the pulling form, a piece of `pieceSize`
        /// at a time, as a stream of `size` bytes; with how many bytes of
        /// `stream` were asked for.
        func decoded(_ stream: [UInt8], knowing size: Int?, pieceSize: Int) throws -> (bytes: [UInt8], taken: Int) {
            var decoder = ZstdDecoder(windowLimit: Bytes.phoneWindowLimit, decodedSize: size)
            var bytes: [UInt8] = []
            var offset = 0
            while true {
                let piece = try decoder.read {
                    let end = min(offset + pieceSize, stream.count)
                    defer { offset = end }
                    return Array(stream[offset..<end])
                }
                if piece.isEmpty {
                    XCTAssertEqual(decoder.hasReachedKnownEnd, size != nil)
                    return (bytes, offset)
                }
                bytes += piece
            }
        }
        for padding in [1, 3, 4, 15] {
            var padded = frame
            padded += [UInt8](repeating: 0, count: padding)
            let whole = try decoded(padded, knowing: text.count, pieceSize: padded.count)
            XCTAssertEqual(whole.bytes, text, "\(padding) bytes of padding")
            // Of a long tail, nothing past the frame's end is asked for.
            var long = frame
            long += [UInt8](repeating: 0, count: 4_096)
            let pieces = try decoded(long, knowing: text.count, pieceSize: 7)
            XCTAssertEqual(pieces.bytes, text)
            XCTAssertLessThan(pieces.taken, frame.count + 7)
            // With no size known, the same bytes are a tail, refused.
            XCTAssertThrowsError(try decoded(padded, knowing: nil, pieceSize: padded.count), "\(padding) bytes, no size known")
        }
        // The frame's end is still read, and checked: a wrong checksum, and
        // a stream cut before it, are refused though every byte is decoded.
        var wrong = frame
        wrong[wrong.count - 1] ^= 0x01
        wrong += [0, 0, 0, 0, 0]
        Bytes.assertThrows(.checksumMismatch, try decoded(wrong, knowing: text.count, pieceSize: 7), "a wrong checksum")
        Bytes.assertThrows(.truncated, try decoded(Array(frame.dropLast(2)), knowing: text.count, pieceSize: 7), "cut in the checksum")
        // A stream that ends before its known size has not reached its end.
        var short = ZstdDecoder(windowLimit: Bytes.phoneWindowLimit, decodedSize: text.count + 1)
        short.feed(frame)
        XCTAssertEqual(try short.next(), text)
        XCTAssertNil(try short.next())
        XCTAssertFalse(short.hasReachedKnownEnd)
        // Nor has a decoder that has read no frame, even of a size of 0.
        XCTAssertFalse(ZstdDecoder(windowLimit: 1 << 20, decodedSize: 0).hasReachedKnownEnd)
    }

    func testAMatchMayBeginBeforeTheBufferWrapsAndGoOnAfter() throws {
        // A 1 KB window, whose buffer is 2,048 bytes: after 1,100 bytes the
        // next block starts again at the buffer's first byte, and the stretch
        // before the wrap stays for its matches.
        let before = (0..<1_100).map { UInt8(truncatingIfNeeded: $0 &* 29 &+ 7) }
        // A match 5 back and 40 long, first in the block: its first 5 bytes
        // are the last 5 before the wrap, and the other 35 repeat what it has
        // just written. Offset code 3 is value 8 and up (offset 5 and up);
        // match length code 34 is 39 plus one bit.
        let astride = frameWithOneMatch(after: before, offsetCode: 3, offsetBits: (0, 3), matchCode: 34, matchBits: (1, 1))
        XCTAssertEqual(try Bytes.decode(astride), carriedOut(before: before, literals: [], sequences: [(0, 5, 40)]))
        // After 2 literals, a match 1,024 back and 300 long: it copies bytes
        // 78 to 377 of the stretch before the wrap over bytes 2 to 301 of the
        // buffer, so what it reads and what it writes overlap, and each byte
        // must be read before the match writes over it. Offset code 10 is
        // value 1,024 and up; match length code 44 is 259 plus 8 bits.
        let xy = Array("xy".utf8)
        let overlapping = frameWithOneMatch(after: before, literals: xy, offsetCode: 10, offsetBits: (3, 10), matchCode: 44, matchBits: (41, 8))
        XCTAssertEqual(try Bytes.decode(overlapping), carriedOut(before: before, literals: xy, sequences: [(2, 1_024, 300)]))
        // One byte further back is past the window, wherever the buffer is.
        let past = frameWithOneMatch(after: before, literals: xy, offsetCode: 10, offsetBits: (4, 10), matchCode: 44, matchBits: (41, 8))
        Bytes.assertThrows(.damaged(.offset), try Bytes.decode(past))
    }

    func testAFrameThatNeedsADictionaryIsRefused() throws {
        var named = Bytes.frameHeader(dictionaryID: 0x8000_1234)
        named += Bytes.block(type: 0, last: true, Array("x".utf8))
        Bytes.assertThrows(.needsDictionary, try Bytes.decode(named))
        // A dictionary ID of 0 names no dictionary.
        var none = Bytes.frameHeader(dictionaryID: 0)
        none += Bytes.block(type: 0, last: true, Array("x".utf8))
        XCTAssertEqual(try Bytes.decode(none), Array("x".utf8))
    }

    // MARK: - Frames and Streams

    func testContentSizesAndChecksumsAreChecked() throws {
        // XXH64 of "abc" is 0x44BC2CF5AD770999; a frame keeps its low 32 bits.
        let checksum = Bytes.littleEndian(0xAD77_0999, count: 4)
        let block = Bytes.block(type: 0, last: true, Array("abc".utf8))
        /// `header`, the block of "abc", and `trailer`.
        func frame(_ header: [UInt8], _ trailer: [UInt8] = []) -> [UInt8] {
            var bytes = header
            bytes += block
            bytes += trailer
            return bytes
        }
        XCTAssertEqual(try Bytes.decode(frame(Bytes.frameHeader(contentSize: 3, singleSegment: true, checksum: true), checksum)), Array("abc".utf8))
        let wrong = Bytes.littleEndian(0xAD77_0998, count: 4)
        Bytes.assertThrows(.checksumMismatch, try Bytes.decode(frame(Bytes.frameHeader(checksum: true), wrong)))
        // A declared size of 4 for 3 bytes, of 2 (which the raw block of 3
        // passes at once), and of 300 in a frame with a window descriptor.
        Bytes.assertThrows(.damaged(.contentSize), try Bytes.decode(frame(Bytes.frameHeader(contentSize: 4, singleSegment: true))))
        Bytes.assertThrows(.damaged(.contentSize), try Bytes.decode(frame(Bytes.frameHeader(windowLog: 10, contentSize: 2))))
        Bytes.assertThrows(.damaged(.contentSize), try Bytes.decode(frame(Bytes.frameHeader(windowLog: 10, contentSize: 300))))
        // A single segment of 2 bytes has a block maximum of 2, which the
        // block's header passes.
        Bytes.assertThrows(.damaged(.blockHeader), try Bytes.decode(frame(Bytes.frameHeader(contentSize: 2, singleSegment: true))))
        // A frame header's reserved bit is damage; its unused bit is not read.
        Bytes.assertThrows(.damaged(.frameHeader), try Bytes.decode(frame(Bytes.frameHeader(descriptorBits: 0x08))))
        XCTAssertEqual(try Bytes.decode(frame(Bytes.frameHeader(descriptorBits: 0x10))), Array("abc".utf8))
    }

    func testWhatIsAndIsNotAZstandardStream() throws {
        var frame = Bytes.frameHeader()
        frame += Bytes.block(type: 0, last: true, Array("abc".utf8))
        let skippable: [UInt8] = [0x5F, 0x2A, 0x4D, 0x18, 2, 0, 0, 0, 0xEE, 0xEE]
        var framed = skippable
        framed += frame
        framed += skippable
        XCTAssertEqual(try Bytes.decode(framed), Array("abc".utf8))
        XCTAssertEqual(try Bytes.decode(skippable), [], "a stream of a skippable frame only")
        Bytes.assertThrows(.truncated, try Bytes.decode([]), "no frame at all")
        Bytes.assertThrows(.notZstandard, try Bytes.decode(Array("PK\u{3}\u{4} not zstd".utf8)))
        var old: [UInt8] = [0x27, 0xB5, 0x2F, 0xFD]
        old += frame.dropFirst(4)
        Bytes.assertThrows(.oldFormat, try Bytes.decode(old), "Zstandard 0.7's magic number")
        var trailing = frame
        trailing += [0x00, 0x01, 0x02, 0x03]
        Bytes.assertThrows(.damaged(.trailingData), try Bytes.decode(trailing))
        var cutMagic = frame
        cutMagic += [0x28, 0xB5]
        Bytes.assertThrows(.truncated, try Bytes.decode(cutMagic), "a magic number cut short")
        Bytes.assertThrows(.truncated, try Bytes.decode(Array(skippable.dropLast())), "a skippable frame cut short")
        // A one-shot decode stops at its output limit.
        var twice = frame
        twice += frame
        Bytes.assertThrows(.tooLarge(.output), try ZstdDecoder.decode(twice, windowLimit: 1 << 20, outputLimit: 5))
    }

    func testTruncationAtEveryBlockBoundaryIsRefused() throws {
        for name in ["text-l3.zst", "window-log-10.zst", "three-frames.zst", "skippable.zst", "rle-blocks.zst"] {
            let bytes = try ZstdSamples.bytes(name)
            let (places, frameEnds) = try boundaries(of: bytes)
            XCTAssertEqual(places.last, bytes.count, "\(name)'s boundaries reach its end")
            // A cut at a frame's end leaves whole frames; any other cut, just
            // after a header, a block, or a checksum, or a byte or two later,
            // is refused.
            for place in places {
                for cut in [place, place + 1, place + 2] where cut < bytes.count && !frameEnds.contains(cut) {
                    Bytes.assertThrows(.truncated, try Bytes.decode(Array(bytes.prefix(cut))), "\(name) cut at \(cut) of \(bytes.count)")
                }
            }
        }
        // Every length of a small hand-built frame with a checksum.
        var frame = Bytes.frameHeader(contentSize: 3, singleSegment: true, checksum: true)
        frame += Bytes.block(type: 0, last: true, Array("abc".utf8))
        frame += Bytes.littleEndian(0xAD77_0999, count: 4)
        for length in 0..<frame.count {
            Bytes.assertThrows(.truncated, try Bytes.decode(Array(frame.prefix(length))), "cut at \(length)")
        }
        XCTAssertEqual(try Bytes.decode(frame), Array("abc".utf8))
    }
}
