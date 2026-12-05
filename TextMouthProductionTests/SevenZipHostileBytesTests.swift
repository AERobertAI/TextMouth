import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// Random and changed bytes through every byte-level reader of the 7z
/// reader (FMT60). Every 7z file is treated as hostile: whatever the bytes,
/// a reader throws or returns, and never traps, hangs, or allocates what an
/// archive merely declares.
///
/// Each test runs on GitHub's runners only
/// (`TestMachine.skipUnlessGitHubRunner`): an input that found a trap would
/// end the test host, and on the Mac that is a crash report on the user's
/// screen. The inputs come from a seeded generator, the same in every run.
final class SevenZipHostileBytesTests: XCTestCase {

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
    private static let reason = "A byte string that found a trap in the 7z reader would crash the test host"

    /// The samples whose bytes are changed: every coder and filter, solid
    /// folders, links, and encrypted files and headers.
    private static let samples: [(name: String, password: String?)] = [
        ("libarchive-copy_2.7z", nil), ("libarchive-lzma1_lzma2.7z", nil), ("libarchive-bzip2.7z", nil), ("libarchive-deflate.7z", nil),
        ("libarchive-ppmd.7z", nil), ("libarchive-delta4_lzma2.7z", nil), ("libarchive-bcj_lzma1.7z", nil), ("libarchive-bcj2_lzma2_2.7z", nil),
        ("libarchive-lzma2_arm64.7z", nil), ("libarchive-lzma2_arm.7z", nil), ("libarchive-symbolic_name.7z", nil),
        ("libarchive-win_attrib.7z", nil), ("libarchive-packinfo_digests.7z", nil), ("libarchive-encryption.7z", "12345678"),
        ("libarchive-encryption_header.7z", "12345678"), ("libarchive-encryption_partially.7z", "12345678"),
        ("tar-ppmd.7z", nil), ("tar-lzma2.7z", nil), ("tar-bzip2.7z", nil), ("two-books.7z", nil), ("libarchive-zstd.7z", nil)
    ]

    /// Opens `bytes` as an archive and unpacks every member, within small
    /// limits. Every error is an answer; only a trap or a hang is a failure.
    private func read(_ bytes: [UInt8], password: String?) {
        let limits = ArchiveReaderLimits(memory: 8 << 20, members: 2_000, volumes: 1)
        guard let archive = try? SevenZipSamples.open(bytes: bytes, password: password, limits: limits) else { return }
        for index in archive.members.indices where !archive.members[index].isDirectory {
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

    func testArchivesCutAtEveryLengthNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        for sample in Self.samples {
            let bytes = try SevenZipSamples.bytes(sample.name)
            // Every length of a small archive, and many of a large one.
            for length in stride(from: 0, to: bytes.count, by: max(1, bytes.count / 600)) {
                read(Array(bytes.prefix(length)), password: sample.password)
            }
        }
    }

    func testArchivesWithChangedBytesNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0x377A_BCAF)
        for sample in Self.samples {
            let bytes = try SevenZipSamples.bytes(sample.name)
            for round in 0..<150 {
                var changed = bytes
                // One to eight changes; every third round stays in the packed data's start.
                for _ in 0...(round % 8) {
                    let range = round % 3 == 0 ? 32..<min(bytes.count, 300) : 0..<bytes.count
                    guard let index = range.randomElement(using: &generator) else { continue }
                    changed[index] = round % 5 == 0 ? changed[index] ^ (1 << UInt8.random(in: 0..<8, using: &generator))
                        : UInt8.random(in: 0...255, using: &generator)
                }
                read(changed, password: sample.password)
            }
        }
    }

    func testHeadersOfRandomAndChangedBytesNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0x0BAD_5EED)
        // A sound header with its bytes changed, behind a start header that
        // vouches for it: the header's own checksum never shields its reader.
        let folder = SevenZipBuilder.Folder.stored([("one.txt", noise(40, &generator)), ("two/three.txt", noise(9, &generator))])
        let sound = SevenZipBuilder.header([folder], emptyFiles: ["empty"], directories: ["two"])
        for round in 0..<6_000 {
            var header = round % 4 == 0 ? noise(Int.random(in: 0..<200, using: &generator), &generator) : sound
            if round % 4 == 0 {
                // Random bytes behind the IDs of a header and its streams.
                header.insert(contentsOf: [0x01, 0x04, 0x06], at: 0)
            } else {
                for _ in 0...(round % 5) {
                    guard let index = header.indices.randomElement(using: &generator) else { continue }
                    header[index] = round % 2 == 0 ? UInt8.random(in: 0...255, using: &generator) : header[index] ^ (1 << UInt8.random(in: 0..<8, using: &generator))
                }
            }
            read(SevenZipBuilder.archive(header: header, packed: folder.packed), password: round % 7 == 0 ? "password" : nil)
        }
    }

    func testRandomBytesThroughEveryCoderNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0xDEC0_DE77)
        // Each coder, alone and behind a filter, over random packed bytes
        // that claim to unpack to far more.
        let lzma: [UInt8] = [0x5D, 0x00, 0x00, 0x01, 0x00]
        // Zstandard (FMT62), whose random bytes start as a frame does, so the decoder reads past the magic number.
        let zstandard = SevenZipBuilder.Coder.zstandard
        let coders: [[SevenZipBuilder.Coder]] = [
            [.lzma(lzma)], [.lzma2(8)], [SevenZipBuilder.Coder(method: [0x03, 0x04, 0x01], properties: [6, 0, 0, 16, 0])],
            [SevenZipBuilder.Coder(method: [0x04, 0x01, 0x08])], [SevenZipBuilder.Coder(method: [0x04, 0x02, 0x02])],
            [SevenZipBuilder.Coder(method: [0x03, 0x03, 0x01, 0x03]), .lzma(lzma)], [SevenZipBuilder.Coder(method: [0x03], properties: [3]), .lzma2(8)],
            [SevenZipBuilder.Coder(method: [0x0A]), .copy], [SevenZipBuilder.Coder(method: [0x07]), .copy],
            [.aes(SevenZipBuilder.aesProperties(power: 3, salt: [1, 2], iv: [3, 4])), .copy], [.lzma(lzma), .aes([0x03])],
            [zstandard], [SevenZipBuilder.Coder(method: [0x03, 0x03, 0x01, 0x03]), zstandard]
        ]
        for round in 0..<4_000 {
            let chain = coders[round % coders.count]
            var packed = noise(Int.random(in: 1..<500, using: &generator), &generator)
            // A range decoder's first byte is 0, or it stops at once.
            if round % 2 == 0 { packed[0] = 0 }
            if chain.last?.method == zstandard.method {
                var frame = StreamCompression.zstandard.magic
                frame += packed
                packed = frame
            }
            var folder = SevenZipBuilder.Folder(coders: chain, packed: packed, files: [
                SevenZipBuilder.File("a.bin", size: 60_000, checksum: 0), SevenZipBuilder.File("b.bin", size: 40_000, checksum: 0)
            ])
            folder.unpackedSizes = [UInt64](repeating: 100_000, count: chain.count)
            read(SevenZipBuilder.archive([folder]), password: "password")
        }
    }

    func testRandomBytesThroughBCJ2NeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0xBC12_0002)
        for _ in 0..<2_000 {
            // Bytes rich in the opcodes BCJ2 acts on, and three short streams beside them.
            let opcodes: [UInt8] = [0xE8, 0xE9, 0x0F, 0x80]
            let main: [UInt8] = noise(Int.random(in: 0..<300, using: &generator), &generator).map { byte in
                byte < 96 ? opcodes[Int(byte) % opcodes.count] : byte
            }
            let stream = SevenZipBCJ2Stream(
                main: SevenZipMemoryStream(main, step: 7),
                calls: SevenZipMemoryStream(noise(Int.random(in: 0..<40, using: &generator), &generator)),
                jumps: SevenZipMemoryStream(noise(Int.random(in: 0..<40, using: &generator), &generator)),
                bits: SevenZipMemoryStream(noise(Int.random(in: 0..<20, using: &generator), &generator)),
                unpackedSize: Int64.random(in: 0..<2_000, using: &generator))
            XCTAssertLessThanOrEqual((try? sevenZipDrain(stream))?.count ?? 0, 2_000)
        }
    }
}
