import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

/// Random and changed bytes through every byte-level reader of the RAR
/// reader (FMT58). Every RAR file is treated as hostile: whatever the bytes,
/// a reader throws or returns, and never traps, hangs, or allocates what an
/// archive merely declares.
///
/// Each test runs on GitHub's runners only
/// (`TestMachine.skipUnlessGitHubRunner`): an input that found a trap would
/// end the test host, and on the Mac that is a crash report on the user's
/// screen. The inputs come from a seeded generator, the same in every run.
final class RARHostileBytesTests: XCTestCase {

    // MARK: - Helpers

    /// A generator that gives the same numbers in every run.
    private struct Generator: RandomNumberGenerator {
        /// The generator's state.
        var state: UInt64

        mutating func next() -> UInt64 {
            // SplitMix64.
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ value >> 30) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ value >> 27) &* 0x94D0_49BB_1331_11EB
            return value ^ value >> 31
        }
    }

    /// The reason every test here gives for running on GitHub only.
    private static let reason = "A byte string that found a trap in the RAR reader would crash the test host"

    /// The samples whose bytes are changed: each format, stored and
    /// compressed, solid, filters, encrypted members and headers.
    private static let samples: [(name: String, password: String?)] = [
        ("stored.rar", nil), ("m3_default.rar", nil), ("solid.rar", nil), ("filter_delta.rar", nil),
        ("filter_e8e9.rar", nil), ("filter_arm.rar", nil), ("stored_blake2.rar", nil), ("flat_links.rar", nil),
        ("with_all_services.rar", nil), ("password_aes.rar", "password"), ("header_encrypted.rar", "password"),
        ("ext_time_rar420.rar", nil), ("comment_nopsw.rar", nil), ("rar4_mixed_visible_names_password.rar", "known-pass"),
        ("header_rar300_password.rar", "password"), ("zero_fill_out_of_window.rar", nil)
    ]

    /// Opens `bytes` as an archive and unpacks every member, within small
    /// limits. Every error is an answer; only a trap or a hang is a failure.
    private func read(_ bytes: [UInt8], password: String?) {
        let limits = ArchiveReaderLimits(memory: 8 << 20, members: 2_000, volumes: 4)
        guard let archive = try? RARSamples.open(volumeBytes: [bytes], password: password, limits: limits) else { return }
        for index in archive.members.indices where archive.members[index].isFile {
            var count = 0
            try? archive.unpack(memberAt: index, limit: 4 << 20) { count += $0.count }
            XCTAssertLessThanOrEqual(count, 16 << 20)
        }
    }

    // MARK: - Tests

    func testArchivesCutAtEveryLengthNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        for sample in Self.samples {
            let bytes = try RARSamples.bytes(sample.name)
            // Every length of a small archive, and many of a large one.
            let step = max(1, bytes.count / 1_500)
            for length in stride(from: 0, to: bytes.count, by: step) {
                read(Array(bytes.prefix(length)), password: sample.password)
            }
        }
    }

    // Copies of the samples with one to eight of their bytes changed, a quarter of the copies in each of four tests.
    func testArchivesWithChangedBytesNeverTrapFirstQuarter() throws { try readChangedCopies(quarter: 0) }
    func testArchivesWithChangedBytesNeverTrapSecondQuarter() throws { try readChangedCopies(quarter: 1) }
    func testArchivesWithChangedBytesNeverTrapThirdQuarter() throws { try readChangedCopies(quarter: 2) }
    func testArchivesWithChangedBytesNeverTrapFourthQuarter() throws { try readChangedCopies(quarter: 3) }

    /// Reads a quarter of the 6,400 changed copies, 400 of each sample.
    ///
    /// Read by one test, they took 76 to 83 seconds on GitHub's Macs, and
    /// more than the two minutes a test may take where the hosted tests ran
    /// beside it. Each quarter makes every copy, so that each is what it was
    /// in the one test, and reads one in four: together the quarters read
    /// them all.
    private func readChangedCopies(quarter: Int) throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0x5241_5221)
        for sample in Self.samples {
            let bytes = try RARSamples.bytes(sample.name)
            for round in 0..<400 {
                var changed = bytes
                // One to eight changes; the early rounds stay in the headers.
                for _ in 0...(round % 8) {
                    let range = round % 3 == 0 ? 0..<min(bytes.count, 200) : 0..<bytes.count
                    guard let index = range.randomElement(using: &generator) else { continue }
                    changed[index] = round % 5 == 0 ? changed[index] ^ (1 << UInt8.random(in: 0..<8, using: &generator))
                        : UInt8.random(in: 0...255, using: &generator)
                }
                if round % 4 == quarter { read(changed, password: sample.password) }
            }
        }
    }

    func testRandomBytesAfterASignatureNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0x0BAD_5EED)
        let rar4: [UInt8] = Array("Rar!".utf8) + [0x1A, 0x07, 0x00]
        for round in 0..<3_000 {
            var bytes = round % 2 == 0 ? RAR5Builder.signature : rar4
            bytes += (0..<Int.random(in: 0..<600, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }
            read(bytes, password: round % 4 == 0 ? "password" : nil)
        }
    }

    func testRandomBytesThroughTheDecoderNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0xDEC0_DE50)
        // Compression flags: method 3 and the smallest dictionary; RAR 5's
        // algorithm in even rounds and RAR 7's in odd ones.
        for round in 0..<3_000 {
            let packed = (0..<Int.random(in: 1..<400, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }
            let compression: UInt64 = 3 << 7 | UInt64(round % 2)
            let member = RAR5Builder.file("noise.bin", data: packed, declaredSize: 100_000, compression: compression)
            read(RAR5Builder.archive([member, member], archiveFlags: round % 3 == 0 ? 0x0004 : 0), password: nil)
        }
    }

    func testRandomBitsThroughTheSharedDecodeCoreNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        var generator = Generator(state: 0xB175_B175)
        for _ in 0..<2_000 {
            let noise = (0..<Int.random(in: 0..<300, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }
            var reader = RARBitReader(noise)
            if Bool.random(using: &generator) { reader.setBitLimit(Int.random(in: -8..<3_000, using: &generator)) }
            var lengths = [UInt8](repeating: 0, count: Int.random(in: 0..<500, using: &generator))
            _ = try? RARCodeLengths.read(into: &lengths, from: &reader, addingToOld: Bool.random(using: &generator))
            let table = RARHuffman(codeLengths: lengths[...])
            for _ in 0..<50 {
                _ = try? table.readSymbol(&reader)
                _ = try? reader.readRAR3UInt32()
                _ = try? reader.readBits(Int.random(in: -2..<70, using: &generator))
                reader.unreadBits(Int.random(in: -2..<70, using: &generator))
            }
            var bytes = noise
            RARFilters.delta(channels: Int.random(in: -1..<40, using: &generator), &bytes)
            RARFilters.x86(alsoJumps: true, wrapsPosition: Bool.random(using: &generator), &bytes, position: Int64.random(in: .min ... .max, using: &generator))
            RARFilters.arm(&bytes, position: Int64.random(in: .min ... .max, using: &generator))
            XCTAssertEqual(bytes.count, noise.count)
        }
    }
}
