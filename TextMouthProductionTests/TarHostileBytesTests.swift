import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// Random and changed bytes through every byte-level reader of the tar
/// reader and its compressions (FMT61), Zstandard's too (FMT62), as an
/// import opens and unpacks them. Every such file is treated as
/// hostile: whatever the bytes, a reader throws or returns, and never
/// traps, hangs, or allocates what a file merely declares.
///
/// Each test runs on GitHub's runners only
/// (`TestMachine.skipUnlessGitHubRunner`): an input that found a trap would
/// end the test host, and on the Mac that is a crash report on the user's
/// screen. The inputs come from a seeded generator, the same in every run.
final class TarHostileBytesTests: XCTestCase {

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
    private static let reason = "A byte string that found a trap in the tar reader would crash the test host"

    /// The samples whose bytes are changed, each with the name it is read
    /// by: every header kind, each compression and its multi-stream form,
    /// each xz check and filter, Zstandard's frames with and without their
    /// sizes and after skippable frames, and a file compressed alone.
    private static let samples: [(sample: String, name: String)] = [
        ("ustar.tar", "a.tar"), ("pax.tar", "a.tar"), ("gnu.tar", "a.tar"), ("v7.tar", "a.tar"), ("base256.tar", "a.tar"),
        ("books.tar.gz", "a.tar.gz"), ("books.tar.bz2", "a.tar.bz2"), ("books.tar.xz", "a.tar.xz"), ("two-members.tar.gz", "a.tgz"),
        ("two-streams.tar.bz2", "a.tbz2"), ("two-streams.tar.xz", "a.txz"), ("check-sha256.txt.xz", "a.txt.xz"),
        ("x86.bin.xz", "a.bin.xz"), ("arm64.bin.xz", "a.bin.xz"), ("delta.bin.xz", "a.bin.xz"), ("sized.txt.xz", "a.txt.xz"),
        ("fields.txt.gz", "a.txt.gz"), ("story.txt.bz2", "a.txt.bz2"), ("books.tar.zst", "a.tar.zst"), ("two-frames.tar.zst", "a.tzst"),
        ("tracks.tzst", "a.tzst"), ("story.txt.zst", "a.txt.zst")
    ]

    /// Opens `bytes` as an archive named `name` and unpacks every member,
    /// within small limits. Every error is an answer; only a trap or a hang
    /// is a failure.
    private func read(_ bytes: [UInt8], named name: String) {
        let limits = ArchiveReaderLimits(memory: 8 << 20, members: 2_000, volumes: 1)
        guard let archive = try? TarSamples.open(bytes: bytes, named: name, limits: limits, streamLimit: 16 << 20) else { return }
        for index in archive.members.indices {
            var count = 0
            try? archive.unpack(memberAt: index, limit: 4 << 20) { count += $0.count }
            XCTAssertLessThanOrEqual(count, 4 << 20)
        }
    }

    /// `count` bytes from `generator`.
    private func noise(_ count: Int, _ generator: inout Generator) -> [UInt8] {
        (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
    }

    // MARK: - Tests

    func testFilesCutAtEveryLengthNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        for sample in Self.samples {
            let bytes = try TarSamples.bytes(sample.sample)
            for length in stride(from: 0, to: bytes.count, by: max(1, bytes.count / 600)) {
                read(Array(bytes.prefix(length)), named: sample.name)
            }
        }
    }

    func testFilesWithChangedBytesNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0x7A_2026_1129)
        for sample in Self.samples {
            let bytes = try TarSamples.bytes(sample.sample)
            for round in 0..<150 {
                var changed = bytes
                // One to eight changes; every third round stays in the first headers.
                for _ in 0...(round % 8) {
                    let range = round % 3 == 0 ? 0..<min(bytes.count, 1_536) : 0..<bytes.count
                    guard let index = range.randomElement(using: &generator) else { continue }
                    changed[index] = round % 5 == 0 ? changed[index] ^ (1 << UInt8.random(in: 0..<8, using: &generator))
                        : UInt8.random(in: 0...255, using: &generator)
                }
                read(changed, named: sample.name)
            }
        }
    }

    func testHeadersOfRandomFieldsNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0x0BAD_7A12)
        let sound = try TarSamples.bytes("pax.tar")
        for round in 0..<3_000 {
            // A sound header's fields filled with noise, its checksum then made
            // to match, so the noise is read rather than refused at once.
            var header = Array(sound.prefix(512))
            let field = [0..<100, 124..<136, 156..<157, 157..<257, 257..<265, 345..<500][round % 6]
            header.replaceSubrange(field, with: noise(field.count, &generator))
            guard let fixed = try? TarHeaderEdits.rewritingHeader(at: 0, of: header, { _ in }) else { continue }
            var bytes = fixed
            bytes += noise(Int.random(in: 0..<2_000, using: &generator), &generator)
            read(bytes, named: "a.tar")
        }
    }

    func testRandomPaxRecordsNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0x9A_5EC0_2D5)
        let keys = ["path", "linkpath", "size", "GNU.sparse.map", "", "=", "size=", "path=path"]
        for round in 0..<3_000 {
            var extensions = TarExtensions()
            var data: [UInt8] = []
            for _ in 0..<(round % 6) {
                let key = keys[Int.random(in: 0..<keys.count, using: &generator)]
                let value = noise(Int.random(in: 0..<30, using: &generator), &generator)
                var record = Array("\(key)=".utf8)
                record += value
                record += [0x0A]
                // The length is right, wrong, or noise.
                let length = round % 3 == 0 ? record.count + 3 : Int.random(in: 0..<80, using: &generator)
                data += Array("\(length) ".utf8)
                data += record
            }
            if round % 7 == 0 { data = noise(Int.random(in: 0..<200, using: &generator), &generator) }
            try? extensions.takePaxRecords(data)
        }
    }

    func testRandomBytesThroughEachDecoderNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0xDEC0_DE61)
        // Each compression's start, then noise: what every decoder meets first.
        // (In steps: GitHub's Xcode 26.0.1 is slow to type-check long sums of arrays.)
        var gzipStart = StreamCompression.gzip.magic
        gzipStart += [0x08, 0x00]
        var bzip2Start = StreamCompression.bzip2.magic
        bzip2Start += [0x39]
        var xzStart = StreamCompression.xz.magic
        xzStart += [0x00, 0x01, 0x69, 0x22, 0xDE, 0x36]
        // A Zstandard frame with a checksum and a 2 MB window, and a skippable frame first.
        var zstandardStart = StreamCompression.zstandard.magic
        zstandardStart += [0x04, 0x58]
        var skippableStart: [UInt8] = [0x5E, 0x2A, 0x4D, 0x18, 0x10, 0x00, 0x00, 0x00]
        skippableStart += [UInt8](repeating: 0, count: 16)
        skippableStart += zstandardStart
        let starts = [gzipStart, bzip2Start, xzStart, zstandardStart, skippableStart]
        let limits = ArchiveReaderLimits(memory: 8 << 20, members: 100, volumes: 1)
        for round in 0..<4_000 {
            var bytes = starts[round % starts.count]
            bytes += noise(Int.random(in: 0..<600, using: &generator), &generator)
            let decoded = try? TarSamples.decoded(bytes, limits: limits)
            XCTAssertLessThan(decoded?.bytes.count ?? 0, 64 << 20)
        }
    }
}
