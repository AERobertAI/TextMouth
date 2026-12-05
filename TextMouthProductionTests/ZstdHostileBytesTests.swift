import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// Random and changed bytes through TextMouth's Zstandard decoder (phase 1
/// of Zstandard support). Every stream is treated as hostile: whatever the
/// bytes, the decoder throws or returns, and never traps, hangs, or holds
/// more than the window it allows and one block.
///
/// Each test runs on GitHub's runners only
/// (`TestMachine.skipUnlessGitHubRunner`): an input that found a trap would
/// end the test host, and on the Mac that is a crash report on the user's
/// screen. The inputs come from a seeded generator, the same in every run.
final class ZstdHostileBytesTests: XCTestCase {

    // MARK: - Helpers

    /// A generator that gives the same numbers in every run (SplitMix64).
    private struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ value >> 30) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ value >> 27) &* 0x94D0_49BB_1331_11EB
            return value ^ value >> 31
        }
    }

    /// The reason every test here gives for running on GitHub only.
    private static let reason = "A byte string that found a trap in the Zstandard decoder would crash the test host"

    /// The window limit of these tests: 8 MB, so a changed window descriptor
    /// is refused rather than allocated.
    private static let windowLimit = 8 << 20

    /// The samples whose bytes are changed: every block and literals type,
    /// every sequence mode the encoder chose, windows of 1 KB to 128 MB,
    /// several frames and skippable ones, and the golden files.
    private static let samples = [
        "text-l1.zst", "text-l19.zst", "window-log-10.zst", "window-log-20.zst", "noise.zst", "rows.zst", "rle-blocks.zst",
        "three-frames.zst", "skippable.zst", "one-byte.zst", "golden-rle-first-block.zst", "golden-zeroSeq_2B.zst",
        "golden-compression-http-l19.zst", "golden-compression-huffman-compressed-larger-l19.zst"
    ]

    /// Decodes `bytes` in pieces of 4 KB within the tests' window limit, and
    /// checks the window never outgrows it and a block. Every error is an
    /// answer; only a trap or a hang is a failure.
    private func decode(_ bytes: [UInt8], file: StaticString = #filePath, line: UInt = #line) {
        var decoder = ZstdDecoder(windowLimit: Self.windowLimit)
        var offset = 0
        var produced = 0
        do {
            while true {
                let piece = try decoder.read {
                    let end = min(offset + 4_096, bytes.count)
                    defer { offset = end }
                    return Array(bytes[offset..<end])
                }
                XCTAssertLessThanOrEqual(decoder.windowBytes, Self.windowLimit + ZstdDecoder.maxBlockSize, file: file, line: line)
                if piece.isEmpty { break }
                produced += piece.count
                // A stream may decode to far more than it holds; past 64 MB
                // the test has seen enough.
                if produced > 64 << 20 { break }
            }
        } catch {
            XCTAssertNotNil(error as? ZstdError, "\(error)", file: file, line: line)
        }
    }

    /// `count` bytes from `generator`.
    private func noise(_ count: Int, _ generator: inout Generator) -> [UInt8] {
        (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
    }

    // MARK: - Tests

    func testSamplesCutAtEveryLengthNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        for name in Self.samples {
            let bytes = try ZstdSamples.bytes(name)
            for length in stride(from: 0, to: bytes.count, by: max(1, bytes.count / 400)) {
                decode(Array(bytes.prefix(length)))
            }
        }
    }

    func testSamplesWithChangedBytesNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0x28B5_2FFD)
        for name in Self.samples {
            let bytes = try ZstdSamples.bytes(name)
            for round in 0..<200 {
                var changed = bytes
                // One to eight bytes changed, most often in the headers and
                // tables near a block's start, where a change does the most.
                for _ in 0...(round % 8) {
                    let index = round % 3 == 0 ? Int.random(in: 0..<min(changed.count, 64), using: &generator)
                        : Int.random(in: 0..<changed.count, using: &generator)
                    changed[index] = round % 2 == 0 ? UInt8.random(in: 0...255, using: &generator) : changed[index] ^ (1 << UInt8(round % 8))
                }
                decode(changed)
            }
        }
    }

    func testRandomBytesAfterAFrameHeaderNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0x184D_2A50)
        // A sound header of each kind, then noise: the noise is read as block
        // headers, literals, tables, and sequences.
        let headers = [
            ZstdTestBytes.frameHeader(windowLog: 10), ZstdTestBytes.frameHeader(windowLog: 17, checksum: true),
            ZstdTestBytes.frameHeader(contentSize: 5_000, singleSegment: true)
        ]
        for round in 0..<3_000 {
            var bytes = headers[round % headers.count]
            // A compressed block header half the time, so the noise is a block.
            if round % 2 == 0 { bytes += ZstdTestBytes.littleEndian(UInt64(2 << 1 | (round % 300) << 3), count: 3) }
            bytes += noise(1 + round % 700, &generator)
            decode(bytes)
        }
        // And noise with no header at all.
        for round in 0..<500 { decode(noise(1 + round % 300, &generator)) }
    }
}
