import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The 7z reader's decoders on their own (FMT60): LZMA and LZMA2 against
/// streams Python's lzma module wrote (`raw/streams.tsv` gives each one's
/// size and CRC32), the filters against the same and against bytes worked
/// by hand, and the refusals of streams no writer makes.
final class SevenZipDecoderTests: XCTestCase {

    // MARK: - Helpers

    /// The stage that decodes `stream`'s sample, fed `step` bytes at a time.
    private func stage(for stream: SevenZipSamples.RawStream, step: Int, memoryLimit: Int64 = 1 << 30) throws -> any SevenZipStream {
        let source = SevenZipMemoryStream(try SevenZipSamples.bytes("raw/\(stream.name)"), step: step)
        var stage: any SevenZipStream
        switch stream.coders.last {
        case "lzma":
            stage = try LZMAStream(source: source, properties: stream.properties, unpackedSize: stream.size, memoryLimit: memoryLimit)
        default:
            stage = try LZMA2Stream(source: source, properties: stream.properties, unpackedSize: stream.size, memoryLimit: memoryLimit)
        }
        switch stream.coders.first {
        case "x86": stage = SevenZipFilterStream(source: stage, filter: SevenZipX86Filter())
        case "arm": stage = SevenZipFilterStream(source: stage, filter: SevenZipARMFilter())
        case "delta3": stage = SevenZipFilterStream(source: stage, filter: SevenZipDeltaFilter(property: 2))
        default: break
        }
        return stage
    }

    /// An LZMA2 stream of `chunks`, each a control byte and what follows
    /// it, with the end mark.
    private func lzma2(_ chunks: [[UInt8]], unpackedSize: Int64 = 1 << 20) throws -> [UInt8] {
        var bytes: [UInt8] = []
        for chunk in chunks { bytes += chunk }
        bytes.append(0)
        return try sevenZipDrain(LZMA2Stream(source: SevenZipMemoryStream(bytes, step: 3), properties: [0], unpackedSize: unpackedSize, memoryLimit: 1 << 20))
    }

    /// A stored chunk of `data`, which resets the dictionary when `reset`.
    private func storedChunk(_ data: [UInt8], reset: Bool) -> [UInt8] {
        var chunk: [UInt8] = [reset ? 1 : 2, UInt8((data.count - 1) >> 8), UInt8((data.count - 1) & 0xFF)]
        chunk += data
        return chunk
    }

    /// Checks that `work` throws `error`.
    private func assertThrows<Value>(
        _ error: SevenZipError, _ work: @autoclosure () throws -> Value, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try work(), file: file, line: line) { XCTAssertEqual($0 as? SevenZipError, error, file: file, line: line) }
    }

    // MARK: - Streams Another Writer Made

    func testEveryRawStreamUnpacksToItsSizeAndChecksumWhateverThePieces() throws {
        let streams = try SevenZipSamples.rawStreams()
        // LZMA with three sets of properties, and far matches; LZMA2 with
        // every kind of chunk; and the x86, ARM, and delta filters.
        XCTAssertEqual(streams.count, 9)
        for stream in streams {
            // The long stream is read once; the rest a byte, a few, and many at a time.
            for step in stream.size > 1 << 20 ? [4_099] : [1, 7, 1 << 16] {
                var checksum = ArchiveCRC32()
                var size: Int64 = 0
                let stage = try stage(for: stream, step: step)
                while true {
                    let piece = try stage.read()
                    if piece.isEmpty { break }
                    checksum.update(piece[...])
                    size += Int64(piece.count)
                }
                XCTAssertEqual(size, stream.size, "\(stream.name), \(step) at a time")
                XCTAssertEqual(checksum.value, stream.checksum, "\(stream.name), \(step) at a time")
            }
        }
    }

    func testTheLongLZMA2SampleHoldsEveryKindOfChunk() throws {
        // What the tests above read, said of the samples themselves: the
        // control bytes of each chunk, with the size bits masked off.
        func controls(_ name: String) throws -> [UInt8] {
            let bytes = try SevenZipSamples.bytes("raw/\(name)")
            var controls: [UInt8] = []
            var index = 0
            while index + 5 < bytes.count, bytes[index] != 0 {
                let control = bytes[index]
                if control < 0x80 {
                    controls.append(control)
                    index += 3 + (Int(bytes[index + 1]) << 8 | Int(bytes[index + 2])) + 1
                } else {
                    controls.append(control & 0xE0)
                    index += 5 + (control >= 0xC0 ? 1 : 0) + (Int(bytes[index + 3]) << 8 | Int(bytes[index + 4])) + 1
                }
            }
            return controls
        }
        // LZMA with everything reset, stored, LZMA with the state reset, LZMA with nothing reset.
        XCTAssertEqual(try controls("lzma2-every-chunk.bin"), [0xE0, 0x02, 0xA0, 0x80])
        // Stored with the dictionary reset, then LZMA with new properties.
        XCTAssertEqual(try controls("lzma2-stored-first.bin"), [0x01, 0xC0])
    }

    // MARK: - LZMA2's Chunks

    func testStoredChunksPassThroughAndTheDictionaryNeverOutgrowsItsOutput() throws {
        let first = Array("stored once, ".utf8)
        let second = Array("and again.".utf8)
        XCTAssertEqual(try lzma2([storedChunk(first, reset: true), storedChunk(second, reset: false)]), first + second)
        // A stream of one byte needs a dictionary of one byte: the ring turns at every byte.
        XCTAssertEqual(try lzma2([storedChunk(first, reset: true)], unpackedSize: 1), first)
        XCTAssertEqual(try lzma2([]), [])
    }

    func testChunksNoWriterMakesAreRefused() {
        let data = Array("abc".utf8)
        // The first chunk must reset the dictionary.
        assertThrows(.damaged(.lzma2), try lzma2([storedChunk(data, reset: false)]))
        // Control bytes 3 to 0x7F mean nothing.
        let unknownControl: [UInt8] = [0x03, 0, 0, 0]
        assertThrows(.damaged(.lzma2), try lzma2([unknownControl]))
        // An LZMA chunk before any properties: 0x80 resets nothing.
        let nothingReset: [UInt8] = [0x80, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0]
        assertThrows(.damaged(.lzma2), try lzma2([storedChunk(data, reset: true), nothingReset]))
        // After a stored chunk resets the dictionary, an LZMA chunk must set
        // new properties: 0xA0 resets the state only. The first chunk sets
        // properties 0 and codes one zero byte in six packed bytes, as the
        // last would if it were let through.
        let sixZeros = [UInt8](repeating: 0, count: 6)
        var everythingReset: [UInt8] = [0xE0, 0, 0, 0, 5, 0]
        everythingReset += sixZeros
        var stateReset: [UInt8] = [0xA0, 0, 0, 0, 5]
        stateReset += sixZeros
        XCTAssertEqual(try lzma2([everythingReset]), [0])
        assertThrows(.damaged(.lzma2), try lzma2([everythingReset, storedChunk(data, reset: true), stateReset]))
        // Properties with lc + lp over 4 (byte 0x6F is lc 3, lp 2, pb 2).
        let wideLiterals: [UInt8] = [0xE0, 0, 0, 0, 5, 0x6F, 0, 0, 0, 0, 0, 0]
        assertThrows(.damaged(.coderProperties), try lzma2([wideLiterals]))
        // A stream cut inside a chunk.
        assertThrows(.truncated, try sevenZipDrain(LZMA2Stream(
            source: SevenZipMemoryStream([1, 0, 9, 65, 66]), properties: [0], unpackedSize: 10, memoryLimit: 1 << 20)))
    }

    func testAnLZMAChunkMustEndWhereItsHeaderSays() throws {
        // The sample's first chunk, its packed size raised by one: the
        // chunk's bytes then end one short of where the header says.
        var bytes = try SevenZipSamples.bytes("raw/x86-lzma2.bin")
        XCTAssertGreaterThan(bytes.count, 5)
        guard bytes.count > 5 else { return }
        XCTAssertEqual(bytes[0] & 0xE0, 0xE0)
        XCTAssertNotEqual(bytes[4], 0xFF)
        bytes[4] += 1
        assertThrows(.damaged(.lzma2), try sevenZipDrain(LZMA2Stream(
            source: SevenZipMemoryStream(bytes), properties: [8], unpackedSize: 40_000, memoryLimit: 1 << 20)))
    }

    // MARK: - LZMA's Refusals

    func testDeclaredSizesPropertiesAndDictionariesAreChecked() throws {
        let stream = try XCTUnwrap(SevenZipSamples.rawStreams().first { $0.name == "lzma-text.bin" })
        let packed = try SevenZipSamples.bytes("raw/\(stream.name)")
        // A properties byte past 224, and too few bytes of them.
        assertThrows(.damaged(.coderProperties), try LZMAStream(
            source: SevenZipMemoryStream(packed), properties: [225, 0, 0, 1, 0], unpackedSize: 10, memoryLimit: 1 << 20))
        assertThrows(.damaged(.coderProperties), try LZMAStream(
            source: SevenZipMemoryStream(packed), properties: [0x5D], unpackedSize: 10, memoryLimit: 1 << 20))
        assertThrows(.damaged(.coderProperties), try LZMA2Stream(
            source: SevenZipMemoryStream(packed), properties: [41], unpackedSize: 10, memoryLimit: 1 << 20))
        // A stream cut short runs out of packed bytes.
        assertThrows(.truncated, try sevenZipDrain(LZMAStream(
            source: SevenZipMemoryStream(Array(packed.prefix(packed.count / 2))), properties: stream.properties, unpackedSize: stream.size,
            memoryLimit: 1 << 30)))
        // A stream that declares more than it holds meets its end marker first (liblzma writes one).
        assertThrows(.damaged(.lzma), try sevenZipDrain(LZMAStream(
            source: SevenZipMemoryStream(packed), properties: stream.properties, unpackedSize: stream.size + 10, memoryLimit: 1 << 30)))
        // A first byte that is not 0 starts no range decoder.
        var changed = packed
        changed[0] = 1
        assertThrows(.damaged(.lzma), try sevenZipDrain(LZMAStream(
            source: SevenZipMemoryStream(changed), properties: stream.properties, unpackedSize: stream.size, memoryLimit: 1 << 30)))
    }

    func testADictionaryIsNeverLargerThanTheBytesItServesNorThanTheLimit() throws {
        // 4 GB declared for ten bytes of output: a ring of ten bytes.
        XCTAssertEqual(try LZMAStream.windowSize(dictionary: Int64(UInt32.max), unpackedSize: 10, memoryLimit: 1 << 20), 10)
        XCTAssertEqual(try LZMAStream.windowSize(dictionary: 1 << 16, unpackedSize: 1 << 30, memoryLimit: 1 << 20), 1 << 16)
        XCTAssertEqual(try LZMAStream.windowSize(dictionary: 1 << 16, unpackedSize: 0, memoryLimit: 1 << 20), 1)
        // Past the limit, a stream long enough to use it all is refused before anything is made.
        assertThrows(.tooLarge(.dictionary), try LZMAStream.windowSize(dictionary: 1 << 31, unpackedSize: 1 << 32, memoryLimit: 1 << 30))
        assertThrows(.tooLarge(.dictionary), try LZMA2Stream(
            source: SevenZipMemoryStream([]), properties: [40], unpackedSize: 1 << 40, memoryLimit: 1 << 30))
        // A ring smaller than the output turns as it fills: 4,096 bytes of dictionary for 18,598 of output.
        let stream = try XCTUnwrap(SevenZipSamples.rawStreams().first { $0.name == "lzma-lc0-lp2-pb0.bin" })
        XCTAssertEqual(ArchiveCRC32.checksum(try sevenZipDrain(stage(for: stream, step: 5))[...]), stream.checksum)
    }

    func testADistancePastWhatTheDictionaryHoldsIsDamage() throws {
        // The sample's second half copies its first, 6,000 bytes back. Read
        // as its properties say, with 64 KB of dictionary, it is sound...
        let stream = try XCTUnwrap(SevenZipSamples.rawStreams().first { $0.name == "lzma-far-match.bin" })
        let packed = try SevenZipSamples.bytes("raw/\(stream.name)")
        XCTAssertEqual(ArchiveCRC32.checksum(try sevenZipDrain(stage(for: stream, step: 64))[...]), stream.checksum)
        // ...and read with 4,096 bytes declared, each of those matches
        // reaches past the dictionary: refused, and nothing read from outside it.
        assertThrows(.damaged(.lzma), try sevenZipDrain(LZMAStream(
            source: SevenZipMemoryStream(packed), properties: [0x5D, 0x00, 0x10, 0x00, 0x00], unpackedSize: stream.size, memoryLimit: 1 << 30)))
    }

    // MARK: - Filters

    func testTheDeltaFilterAddsEachByteToTheOneItsDistanceBack() {
        var filter = SevenZipDeltaFilter(property: 1)
        var bytes: [UInt8] = [1, 10, 1, 10, 1, 10, 255]
        XCTAssertEqual(filter.convert(&bytes), 7)
        XCTAssertEqual(bytes, [1, 10, 2, 20, 3, 30, 2])
        // Its history carries from one buffer to the next.
        var more: [UInt8] = [5, 5]
        XCTAssertEqual(filter.convert(&more), 2)
        XCTAssertEqual(more, [35, 7])
    }

    func testTheX86FilterMakesACallsAddressRelativeAgain() {
        // E8 with the absolute address 0x1005 at position 0: relative, 0x1000.
        var filter = SevenZipX86Filter()
        var bytes: [UInt8] = [0xE8, 0x05, 0x10, 0x00, 0x00, 0x90, 0x90, 0x90, 0x90, 0x90]
        let done = filter.convert(&bytes)
        XCTAssertEqual(Array(bytes.prefix(5)), [0xE8, 0x00, 0x10, 0x00, 0x00])
        // The last four bytes wait for more: an opcode there would need them.
        XCTAssertEqual(done, 6)
        // Fewer than five bytes are never touched.
        var short: [UInt8] = [0xE8, 1, 2, 3]
        XCTAssertEqual(filter.convert(&short), 0)
        XCTAssertEqual(short, [0xE8, 1, 2, 3])
    }

    func testTheARMFiltersUndoABranchsAbsoluteTarget() {
        // BL at position 4, stored with the absolute word target 3: relative, 3 - (4 + 8) / 4 = 0.
        var arm = SevenZipARMFilter()
        var bytes: [UInt8] = [0, 0, 0, 0, 3, 0, 0, 0xEB, 9, 9]
        XCTAssertEqual(arm.convert(&bytes), 8)
        XCTAssertEqual(bytes, [0, 0, 0, 0, 0, 0, 0, 0xEB, 9, 9])
        // ARM64's BL (0x94000000) at position 8 with the absolute word target 5: relative, 5 - 8 / 4 = 3.
        var arm64 = SevenZipARM64Filter()
        var words: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0x94]
        XCTAssertEqual(arm64.convert(&words), 12)
        XCTAssertEqual(Array(words.suffix(4)), [3, 0, 0, 0x94])
    }

    func testAFilterStagePassesOnATailTooShortToChange() throws {
        let tail: [UInt8] = [1, 2, 0xE8]
        XCTAssertEqual(try sevenZipDrain(SevenZipFilterStream(source: SevenZipMemoryStream(tail, step: 1), filter: SevenZipX86Filter())), tail)
        XCTAssertEqual(try sevenZipDrain(SevenZipFilterStream(source: SevenZipMemoryStream([], step: 1), filter: SevenZipARMFilter())), [])
    }

    // MARK: - Reading Bytes

    func testTheByteReaderCountsWhatItReadsAcrossPieces() throws {
        var reader = SevenZipByteReader(SevenZipMemoryStream(Array(0..<10), step: 3))
        XCTAssertEqual(try reader.readByte(), 0)
        XCTAssertEqual(try reader.read(5), [1, 2, 3, 4, 5])
        XCTAssertEqual(reader.consumed, 6)
        XCTAssertEqual(try reader.read(4), [6, 7, 8, 9])
        XCTAssertNil(try reader.nextByte())
        assertThrows(.truncated, try reader.readByte())
        assertThrows(.truncated, try reader.read(1))
    }

    func testThePPMdCoderChecksItsPropertiesBeforeItMakesAnything() {
        let source = SevenZipMemoryStream([])
        // An order of 1, a memory of 1 KB, and a memory past the limit.
        assertThrows(.damaged(.coderProperties), try SevenZipPPMdStream(source: source, properties: [1, 0, 0, 0, 1], unpackedSize: 1, memoryLimit: 1 << 30))
        assertThrows(.damaged(.coderProperties), try SevenZipPPMdStream(source: source, properties: [6, 0, 4, 0, 0], unpackedSize: 1, memoryLimit: 1 << 30))
        assertThrows(.damaged(.coderProperties), try SevenZipPPMdStream(source: source, properties: [6, 0], unpackedSize: 1, memoryLimit: 1 << 30))
        assertThrows(.tooLarge(.dictionary), try SevenZipPPMdStream(source: source, properties: [6, 0, 0, 0, 0x40], unpackedSize: 1, memoryLimit: 1 << 28))
        // A stream with nothing in it ends before its range decoder starts.
        assertThrows(.truncated, try sevenZipDrain(SevenZipPPMdStream(source: source, properties: [6, 0, 0, 16, 0], unpackedSize: 1, memoryLimit: 1 << 30)))
    }
}
