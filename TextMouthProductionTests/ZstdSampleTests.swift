import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// TextMouth's Zstandard decoder on the samples of
/// `TestData/format-samples/zstd` (phase 1 of Zstandard support): frames
/// Python's compression.zstd (zstd 1.5.7) wrote at levels 1 to 22, with and
/// without checksums and content sizes, with windows of 1 KB to 2 GB; and
/// zstd's own golden files. Each decodes, in pieces of any size, to the size
/// and SHA-256 that `streams.tsv` records, or meets the refusal it names.
final class ZstdSampleTests: XCTestCase {

    // MARK: - Helpers

    private typealias Bytes = ZstdTestBytes

    /// The rows of the samples that decode.
    private func decodableRows() throws -> [ZstdSamples.Row] {
        try ZstdSamples.rows().filter { $0.expect == "decodes" }
    }

    /// The largest window a sample's frames need: each frame's window, or its
    /// content size if smaller, from the frame headers.
    private func neededWindow(_ bytes: [UInt8]) throws -> Int {
        try Bytes.layout(of: bytes).compactMap(\.header).map { Int(min($0.windowSize, $0.contentSize ?? .max)) }.max() ?? 0
    }

    // MARK: - Tests

    func testEverySampleDecodesToItsSizeAndHashWhateverThePieces() throws {
        let rows = try decodableRows()
        XCTAssertGreaterThanOrEqual(rows.count, 22, "the samples that decode")
        var failures: [String] = []
        for row in rows {
            let bytes = try ZstdSamples.bytes(row.name)
            // Every sample whole and in pieces of 7, 4,096, and 65,536 bytes,
            // and the smaller ones a byte at a time.
            var pieceSizes = [7, 4_096, 65_536, bytes.count + 1]
            if bytes.count <= 40_000 { pieceSizes.append(1) }
            for pieceSize in pieceSizes {
                do {
                    let (output, _) = try Bytes.decodeInPieces(bytes, pieceSize: pieceSize)
                    if output.count != row.size || ZstdSamples.sha256(output) != row.sha256 {
                        failures.append("\(row.name) in pieces of \(pieceSize): \(output.count) bytes, \(ZstdSamples.sha256(output).prefix(12))")
                    }
                } catch {
                    failures.append("\(row.name) in pieces of \(pieceSize): \(error)")
                }
            }
        }
        XCTAssertEqual(failures, [])
    }

    func testEveryRefusedSampleMeetsItsRefusal() throws {
        let rows = try ZstdSamples.rows().filter { $0.expect != "decodes" }
        XCTAssertEqual(rows.map(\.name).sorted(), [
            "dictionary.zst", "golden-error-off0.bin.zst", "golden-error-truncated_huff_state.zst",
            "golden-error-zeroSeq_extraneous.zst", "window-log-31.zst"
        ])
        for row in rows {
            let error = try XCTUnwrap(ZstdSamples.error(named: row.expect), "the refusal \(row.expect)")
            for limit in [Bytes.macWindowLimit, Bytes.phoneWindowLimit] {
                Bytes.assertThrows(error, try Bytes.decode(ZstdSamples.bytes(row.name), windowLimit: limit), "\(row.name) within \(limit)")
            }
        }
        // The 2 GB window decodes when the limit allows it, and holds only
        // what the frame writes.
        let wide = try ZstdSamples.rows().first { $0.name == "window-log-31.zst" }
        let (output, largestWindow) = try Bytes.decodeInPieces(ZstdSamples.bytes("window-log-31.zst"), pieceSize: 4_096, windowLimit: 1 << 31)
        XCTAssertEqual(output.count, wide?.size)
        XCTAssertEqual(ZstdSamples.sha256(output), wide?.sha256)
        XCTAssertLessThanOrEqual(largestWindow, ZstdDecoder.maxBlockSize, "a 2 GB window that holds 1,100 bytes")
    }

    func testSamplesDecodeToTheirKnownContents() throws {
        XCTAssertEqual(try Bytes.decode(ZstdSamples.bytes("golden-zeroSeq_2B.zst")), Array("Hello World!\n".utf8))
        XCTAssertEqual(try Bytes.decode(ZstdSamples.bytes("golden-block-128k.zst")), [UInt8](repeating: 0, count: 131_068),
                       "a compressed block of exactly 128 KB, which zstd before 1.5.2 refused")
        XCTAssertEqual(try Bytes.decode(ZstdSamples.bytes("golden-rle-first-block.zst")), [UInt8](repeating: 0, count: 1 << 20))
        XCTAssertEqual(try Bytes.decode(ZstdSamples.bytes("golden-empty-block.zst")), [])
        XCTAssertEqual(try Bytes.decode(ZstdSamples.bytes("empty.zst")), [])
        XCTAssertEqual(try Bytes.decode(ZstdSamples.bytes("one-byte.zst")), Array("Q".utf8))
        let text = try Bytes.decode(ZstdSamples.bytes("text-l3.zst"))
        XCTAssertEqual(Array(text.prefix(30)), Array("copper pump cabinet ribbon orc".utf8))
        let rows = try Bytes.decode(ZstdSamples.bytes("rows.zst"))
        let line = Array("Row 0042: the same entry again, and again, and again.\n".utf8)
        XCTAssertEqual(Array(rows.prefix(line.count * 2)), line + line)
        let noise = try Bytes.decode(ZstdSamples.bytes("noise.zst"))
        XCTAssertEqual(Array(noise.prefix(4)), [0xDE, 0x76, 0x7D, 0x79])
        let runs = try Bytes.decode(ZstdSamples.bytes("rle-blocks.zst"))
        XCTAssertEqual(Array(runs.prefix(14)), Array("granite . hing".utf8))
        XCTAssertEqual(runs[2_000..<302_000].allSatisfy { $0 == 0 }, true, "300,000 zero bytes, as RLE blocks")
        XCTAssertEqual(Array(runs.suffix(3)), Array("end".utf8))
    }

    func testTheWindowIsNeverLargerThanTheFrameNeedsNorTheLimit() throws {
        for row in try decodableRows() {
            let bytes = try ZstdSamples.bytes(row.name)
            let needed = try neededWindow(bytes)
            // Within both caps the window is the frame's and one block at most.
            for limit in [Bytes.macWindowLimit, Bytes.phoneWindowLimit] {
                let (_, largestWindow) = try Bytes.decodeInPieces(bytes, pieceSize: 65_536, windowLimit: limit)
                XCTAssertLessThanOrEqual(largestWindow, needed + ZstdDecoder.maxBlockSize, "\(row.name) within \(limit)")
            }
            // A limit of exactly the window it needs is enough; one byte less
            // is refused.
            guard needed > 0 else { continue }
            XCTAssertEqual(try ZstdSamples.sha256(Bytes.decode(bytes, windowLimit: needed)), row.sha256, "\(row.name) within \(needed)")
            Bytes.assertThrows(.tooLarge(.window), try Bytes.decode(bytes, windowLimit: needed - 1), "\(row.name) within \(needed - 1)")
        }
        // The 1 KB window holds a window and a block, 2 KB, however long the stream.
        let (_, small) = try Bytes.decodeInPieces(ZstdSamples.bytes("window-log-10.zst"), pieceSize: 1_000)
        XCTAssertLessThanOrEqual(small, 2_048)
    }

    func testDecodingSpeedOn100MBOfMixedText() throws {
        // The four text samples (levels 1, 3, 19, and 22) one after another,
        // again and again, as one stream of 100 MB of mixed text, fed and
        // drained in pieces of 64 KB. The figure is reported, not checked:
        // the hosted tests are built without optimization, so the app's own
        // decoder is several times faster.
        let frames = try ["text-l1.zst", "text-l3.zst", "text-l19.zst", "text-l22.zst"].map(ZstdSamples.bytes)
        let target = 100 << 20
        var decoder = ZstdDecoder(windowLimit: Bytes.macWindowLimit)
        var frameIndex = 0
        var offset = 0
        var produced = 0
        let started = ContinuousClock.now
        while produced < target {
            let piece = try decoder.read {
                if offset == frames[frameIndex].count {
                    frameIndex = (frameIndex + 1) % frames.count
                    offset = 0
                }
                let end = min(offset + (1 << 16), frames[frameIndex].count)
                defer { offset = end }
                return Array(frames[frameIndex][offset..<end])
            }
            XCTAssertFalse(piece.isEmpty, "the stream never ends here")
            if piece.isEmpty { break }
            produced += piece.count
        }
        let elapsed = (ContinuousClock.now - started).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        let rate = Double(produced) / 1_000_000 / max(seconds, 1e-9)
        // The line goes to the run's log, where a train's result can be read for it.
        print(String(format: "ZSTD_SPEED %.1f MB/s: %d MB of mixed text in %.2f s", rate, produced >> 20, seconds))
        XCTAssertGreaterThanOrEqual(produced, target)
    }
}
