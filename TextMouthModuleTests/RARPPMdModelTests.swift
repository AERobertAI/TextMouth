import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The PPMd variant H model behind RAR 3 and 4's text compression (FMT58):
/// its allocator's tables and checked heap, the limits on what a stream may
/// declare, and what it makes of streams that are not PPMd at all. Real
/// PPMd archives, checked by their CRC32, are in `RARLegacyCorpusTests`.
final class RARPPMdModelTests: XCTestCase {

    // MARK: - Helpers

    /// A model started on `stream` with a reset, as a block's header would.
    private func startedModel(
        on reader: inout RARBitReader,
        order: Int = 6,
        megabytes: Int = 1,
        limit: Int = PPMd.memoryLimitMegabytes
    ) throws -> PPMdModel<RARRangeDecoder> {
        var model = PPMdModel<RARRangeDecoder>(memoryLimitMegabytes: limit)
        try model.start(from: &reader, reset: true, maxOrder: order, megabytes: megabytes)
        return model
    }

    /// Decodes up to `limit` bytes of `stream` and returns them with the
    /// error that ended the decoding, if one did.
    private func decode(_ stream: [UInt8], order: Int = 6, limit: Int) -> (bytes: [UInt8], error: RARError?) {
        var reader = RARBitReader(stream)
        var bytes: [UInt8] = []
        do {
            var model = try startedModel(on: &reader, order: order)
            while bytes.count < limit {
                bytes.append(try model.decodeByte(from: &reader))
            }
            return (bytes, nil)
        } catch {
            return (bytes, error as? RARError)
        }
    }

    // MARK: - The allocator

    func testTheBlockSizesStepByOneTwoThreeAndFourUnits() {
        let sizes = RARPPMdTables.indexToUnits
        XCTAssertEqual(sizes.count, RARPPMdTables.indexCount)
        XCTAssertEqual(Array(sizes.prefix(14)), [0, 1, 2, 3, 4, 6, 8, 10, 12, 15, 18, 21, 24, 28])
        XCTAssertEqual(sizes.last, 128)
        // Every unit count goes to the smallest block that holds it.
        for units in 1...RARPPMdTables.largestBlockUnits {
            let index = RARPPMdTables.unitsToIndex[units]
            XCTAssertGreaterThanOrEqual(sizes[index], units)
            XCTAssertLessThan(sizes[index - 1], units)
        }
    }

    func testAHeapAccessOutsideItsBytesReadsZeroAndMarksDamage() throws {
        let heap = try XCTUnwrap(RARPPMdHeap(byteCount: 64))
        heap.setLong(-2, at: 60)
        heap.setWord(0xBEEF, at: 0)
        XCTAssertEqual(heap.long(at: 60), -2)
        XCTAssertEqual(heap.word(at: 0), 0xBEEF)
        XCTAssertEqual(heap.byte(at: 1), 0xBE)
        XCTAssertFalse(heap.isDamaged)

        // One byte past the end, far past it, and before the start.
        heap.setLong(7, at: 61)
        XCTAssertTrue(heap.isDamaged)
        XCTAssertEqual(heap.long(at: 60), -2, "nothing was written")
        XCTAssertEqual(heap.byte(at: 64), 0)
        XCTAssertEqual(heap.word(at: .max - 1), 0)
        XCTAssertEqual(heap.long(at: -4), 0)
        heap.move(from: 0, to: 60, count: 8)
        heap.clear(at: -1, count: 2)
        XCTAssertEqual(heap.word(at: 0), 0xBEEF)
        XCTAssertNil(RARPPMdHeap(byteCount: 0))
    }

    func testAnAllocatorHandsOutContextsUntilItsMemoryIsSpent() throws {
        var allocator = try XCTUnwrap(PPMdAllocator(megabytes: 1))
        let root = allocator.newContext(stateCount: 256)
        XCTAssertGreaterThan(root, 0)
        XCTAssertEqual(allocator.stateCount(root), 256)
        XCTAssertEqual(allocator.states(root).count, 256)

        // 1 MB holds fewer than 100,000 contexts of 12 bytes: the loop
        // must end with "none left", never with a trap or a repeat.
        var seen = Set<Int>()
        var made = 0
        while made < 200_000 {
            let context = allocator.newContext(RARPPMdState(symbol: 1, frequency: 2, successor: 0), suffix: root)
            if context == 0 { break }
            XCTAssertTrue(seen.insert(context).inserted, "a context is handed out once")
            made += 1
        }
        XCTAssertGreaterThan(made, 50_000)
        XCTAssertLessThan(made, 100_000)
        XCTAssertFalse(allocator.heap.isDamaged)
        XCTAssertNil(PPMdAllocator(megabytes: 0))
        XCTAssertNil(PPMdAllocator(megabytes: 257))
    }

    // MARK: - What a stream may declare

    func testAMemoryDeclarationOverTheLimitIsRefusedBeforeAnyIsAllocated() throws {
        var reader = RARBitReader([UInt8](repeating: 0x55, count: 64))
        var model = PPMdModel<RARRangeDecoder>(memoryLimitMegabytes: 8)
        XCTAssertThrowsError(try model.start(from: &reader, reset: true, maxOrder: 6, megabytes: 9)) {
            XCTAssertEqual($0 as? RARError, .tooLarge(.dictionary))
        }
        XCTAssertEqual(model.megabytes, 0, "no memory was made")
        XCTAssertThrowsError(try model.start(from: &reader, reset: true, maxOrder: 6, megabytes: 0)) {
            XCTAssertEqual($0 as? RARError, .tooLarge(.dictionary))
        }
        // At the limit it starts.
        XCTAssertNoThrow(try model.start(from: &reader, reset: true, maxOrder: 6, megabytes: 8))
        XCTAssertEqual(model.megabytes, 8)
    }

    func testTheFormatsLargestModelCostsOnlyThePagesItTouches() throws {
        // 256 MB declared, a few kilobytes decoded: the heap is untouched
        // zero pages but for the root context and the text so far.
        var reader = RARBitReader(RARScript.noise(4_096, seed: 9))
        var model = try startedModel(on: &reader, megabytes: 256)
        XCTAssertEqual(model.megabytes, 256)
        var decoded = 0
        while decoded < 2_000, (try? model.decodeByte(from: &reader)) != nil { decoded += 1 }
        XCTAssertGreaterThan(decoded, 0)
    }

    func testAnOrderOfOneIsRefused() {
        var reader = RARBitReader([UInt8](repeating: 0, count: 16))
        XCTAssertThrowsError(try startedModel(on: &reader, order: 1)) {
            XCTAssertEqual($0 as? RARError, .damaged(.ppmModel))
        }
    }

    func testABlockThatDoesNotResetAModelNoBlockHasSizedUsesTheDefault() throws {
        var reader = RARBitReader(RARScript.noise(64, seed: 3))
        var model = PPMdModel<RARRangeDecoder>()
        try model.start(from: &reader, reset: false, maxOrder: 0, megabytes: 0)
        _ = try model.decodeByte(from: &reader)
        XCTAssertEqual(model.megabytes, PPMd.defaultMegabytes)
    }

    // MARK: - Streams

    func testAStreamShorterThanTheDecodersFirstBytesEndsTheInput() {
        let result = decode([1, 2, 3], limit: 10)
        XCTAssertEqual(result.bytes, [])
        XCTAssertEqual(result.error, .endOfInput)
    }

    func testAStreamOfZerosDecodesTheFirstSymbolForEver() {
        // Code 0 always falls in the first state's share: byte 0, then the
        // same again from every context it makes.
        let result = decode([UInt8](repeating: 0, count: 600), limit: 5_000)
        XCTAssertEqual(result.bytes, [UInt8](repeating: 0, count: 5_000))
        XCTAssertNil(result.error)
    }

    func testTheSameStreamAlwaysDecodesToTheSameBytes() {
        // Noise is no PPMd stream, but the model must make the same thing
        // of it every time, and end with an error of its own.
        let stream = RARScript.noise(3_000, seed: 21)
        let first = decode(stream, limit: 200_000)
        let second = decode(stream, limit: 200_000)
        XCTAssertEqual(first.bytes, second.bytes)
        XCTAssertEqual(first.error, second.error)
        XCTAssertGreaterThan(first.bytes.count, 100)
        XCTAssertTrue(
            [RARError.endOfInput, .damaged(.ppmModel)].contains { $0 == first.error },
            "ended with \(String(describing: first.error))"
        )
    }

    func testRandomStreamsNeverTrapTheModel() throws {
        try TestMachine.skipUnlessGitHubRunner("A random PPMd stream may trap a broken model")
        for seed in 1...300 {
            let stream = RARScript.noise(96 + seed * 7, seed: UInt32(seed))
            // Every order the format can name: 2 to 16, then by threes.
            let order = [2, 3, 5, 8, 16, 19, 40, 64][seed % 8]
            let result = decode(stream, order: order, limit: 20_000)
            XCTAssertLessThanOrEqual(result.bytes.count, 20_000)
            if let error = result.error {
                XCTAssertTrue(error == .endOfInput || error == .damaged(.ppmModel), "seed \(seed): \(error)")
            }
        }
    }
}
