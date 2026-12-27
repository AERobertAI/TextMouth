import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The RAR 1.5, 2.0, and 2.9 decoders on real archives (FMT58): the samples
/// in `TestData/format-samples/rar-legacy`, from rars, libarchive, and
/// SharpCompress (its README names each one's source and licence). Every
/// member must unpack to the size and the CRC32 its archive records.
final class RARLegacyCorpusTests: XCTestCase {

    // MARK: - The samples

    /// A sound sample: how many file members it holds, and the first bytes
    /// of one of them.
    private struct Sample {
        let name: String
        let memberCount: Int
        let knownMember: Int
        let start: [UInt8]

        init(_ name: String, members: Int, member: Int = 0, starts text: String) {
            self.init(name, members: members, member: member, startsWith: Array(text.utf8))
        }

        init(_ name: String, members: Int, member: Int = 0, startsWith start: [UInt8]) {
            self.name = name
            memberCount = members
            knownMember = member
            self.start = start
        }
    }

    /// Every sound sample.
    private static let samples: [Sample] = [
        Sample("filter-delta-64-channels.rar", members: 1, startsWith: [0, 7, 14, 21, 28]),
        Sample("filter-solid-e8-offset.rar", members: 2, starts: "prefix member to make solid stream offset"),
        Sample("final-match-overrun-rar15.rar", members: 2, member: 1, startsWith: [0xF2, 0x89, 0xB3, 0x49]),
        Sample("final-match-overrun-rar20.rar", members: 2, member: 1, startsWith: [0xF2, 0x89, 0xB3, 0x49]),
        Sample("final-match-overrun-rar29.rar", members: 2, member: 1, startsWith: [0xF2, 0x89, 0xB3, 0x49]),
        Sample("libarchive-compress-best.rar", members: 4, member: 2, starts: "test text document\r\n"),
        Sample("libarchive-filter-incomplete-block.rar", members: 1, startsWith: [0, 0, 0, 0, 1, 0, 0, 0, 2, 1]),
        Sample("libarchive-filter.rar", members: 1, starts: "MZ"),
        Sample("libarchive-lowdist-reset.rar", members: 1, startsWith: [0, 1, 2, 3, 4, 5]),
        Sample("libarchive-multi-lzss-blocks.rar", members: 1, starts: "<!DOCTYPE HTML PUBLIC"),
        Sample("ppmd-embedded-filter.rar", members: 1, starts: "Lorem ipsum dolor sit amet"),
        Sample("ppmd-lorem-rar300.rar", members: 1, starts: "incididunt ut ipsum"),
        Sample("ppmd-lz-match-rar300.rar", members: 1, starts: "alpha beta gamma delta epsilon zeta eta theta\n"),
        Sample("ppmd-lz-repeat-rar3.cbr", members: 2, member: 1, startsWith: [0x89, 0x50, 0x4E, 0x47]),
        Sample("ppmd-solid-rar300.rar", members: 2, member: 1, starts: "ipsum dolor dolor tempor"),
        Sample("ppmd-solid-restarts-rar393.rar", members: 8, member: 7, starts: "16909 lostrtaso"),
        Sample("rar15-solid.rar", members: 2, member: 1, starts: "the quick brown fox jumps over the lazy dog."),
        Sample("rar154-readme.rar", members: 1, starts: "# RAR Format & Implementation Docs"),
        Sample("rar20-keep-tables.rar", members: 2, member: 1, starts: "Synthetic keep-tables fixture for rars."),
        Sample("rar20-multiblock.rar", members: 1, starts: "lorem ipsum dolor sit amet"),
        Sample("rar250-audio.rar", members: 1, startsWith: [0x00, 0x00, 0x4E, 0x31]),
        Sample("rar250-biglz.rar", members: 1, starts: "0000: unpack20 block refresh fixture"),
        Sample("rar250-solid.rar", members: 2, member: 1, starts: "RAR 2.50 solid dictionary carry-over line"),
        Sample("sharpcompress-rar15.rar", members: 3, member: 2, starts: "using System;\r\n"),
        Sample("sharpcompress-rar2.rar", members: 3, member: 2, starts: "using System;\r\n"),
        Sample("solid-rar300.rar", members: 3, starts: "Hello, RAR 3.x fixture world.\n"),
        Sample("vm-generic-delta.rar", members: 1, startsWith: [0, 0, 0, 0, 0, 0x42, 0xD1, 0x48]),
        Sample("vm-static-data-call-ret.rar", members: 1, startsWith: [0x08, 0xE4, 0x6E, 0xE3]),
        Sample("zero-fill-rar20.rar", members: 1, startsWith: [0, 0, 0, 0, 0, 0, 0, 0, 0x7A, 0x65, 0x72, 0x6F]),
        Sample("zero-fill-rar29.rar", members: 1, startsWith: [0, 0, 0, 0, 0, 0, 0, 0, 0x7A, 0x65, 0x72, 0x6F])
    ]

    /// The samples whose streams carry filters, with the programs each
    /// defines, in order: a standard one, or nil for one of the stream's
    /// own.
    private static let filtered: [(name: String, programs: [RAR3Filter.Standard?])] = [
        ("filter-delta-64-channels.rar", [.delta]),
        ("filter-solid-e8-offset.rar", [.delta, .e8]),
        ("libarchive-filter-incomplete-block.rar", [.delta]),
        ("libarchive-filter.rar", [.e8e9, .delta]),
        ("ppmd-embedded-filter.rar", [.e8, .delta]),
        ("vm-generic-delta.rar", [nil]),
        ("vm-static-data-call-ret.rar", [nil])
    ]

    /// Samples damaged on purpose, which no reader may trap on.
    private static let damaged = [
        "libarchive-damaged-invalid1.rar",
        "libarchive-damaged-unbound-staticdata.rar",
        "ppmd-damaged-cut-mid-symbol.rar",
        "ppmd-damaged-escape-past-root.rar"
    ]

    // MARK: - Helpers

    /// Checks each member's unpacked bytes against its archive's record.
    private func assertMatchRecords(
        _ results: [Result<[UInt8], Error>],
        of members: [RARLegacySampleMember],
        in name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(results.count, members.count, name, file: file, line: line)
        for (member, result) in zip(members, results) {
            let label = "\(name), \(member.name)"
            switch result {
            case .failure(let error):
                XCTFail("\(label): \(error)", file: file, line: line)
            case .success(let bytes):
                XCTAssertEqual(bytes.count, member.unpackedSize, label, file: file, line: line)
                XCTAssertEqual(RARLegacySamples.checksum(bytes), member.checksum, label, file: file, line: line)
            }
        }
    }

    /// Unpacks a sample's members with RAR 2.9 decoders made by `make`, and
    /// returns the results with the decoders that were made.
    private func unpack(
        _ members: [RARLegacySampleMember], with make: @escaping () -> RAR29Decoder
    ) -> (results: [Result<[UInt8], Error>], decoders: [RAR29Decoder]) {
        var decoders: [RAR29Decoder] = []
        let results = RARLegacySamples.unpack(members) { _ in
            let decoder = make()
            // Only these known samples need a trace of every definition.
            decoder.definedFilters = []
            decoders.append(decoder)
            return decoder
        }
        return (results, decoders)
    }

    // MARK: - Sound archives

    func testEveryMemberOfEverySampleUnpacksToItsRecordedSizeAndCRC() throws {
        var versions = Set<Int>()
        for sample in Self.samples {
            let members = try legacyRARMembers(sample.name)
            XCTAssertEqual(members.count, sample.memberCount, sample.name)
            versions.formUnion(members.filter { !$0.isStored }.map(\.version))
            let results = RARLegacySamples.unpack(members)
            assertMatchRecords(results, of: members, in: sample.name)

            guard sample.knownMember < results.count, case .success(let bytes) = results[sample.knownMember] else {
                XCTFail("\(sample.name) has no member \(sample.knownMember)")
                continue
            }
            XCTAssertEqual(Array(bytes.prefix(sample.start.count)), sample.start, sample.name)
        }
        XCTAssertEqual(versions, [15, 20, 29], "the samples use every legacy version")
    }

    func testEverySampleOpensThroughTheContainerWithItsRecordsChecked() throws {
        // `RARArchive` reads the headers, picks the decoder, carries a
        // solid run, and refuses a member whose CRC32 fails; so a member
        // that comes back is whole.
        for sample in Self.samples {
            let archive = try legacyRARArchive(sample.name)
            XCTAssertEqual(archive.format, .rar4, sample.name)
            // Everything but folders. One sample holds a link, which the
            // container lists and does not unpack.
            let entries = archive.members.indices.filter { !archive.members[$0].isDirectory }
            XCTAssertEqual(entries.count, sample.memberCount, sample.name)
            for (order, index) in entries.enumerated() where archive.members[index].isFile {
                let member = archive.members[index]
                let bytes = try archive.contents(ofMemberAt: index, limit: 1 << 25)
                XCTAssertEqual(Int64(bytes.count), member.unpackedSize, "\(sample.name), \(member.name)")
                if order == sample.knownMember {
                    XCTAssertEqual(Array(bytes.prefix(sample.start.count)), sample.start, sample.name)
                }
            }
        }
    }

    func testTheFactoryMakesEachLegacyVersionsDecoder() throws {
        XCTAssertTrue(try RARDecoders.make(for: .v15) is RAR15Decoder)
        XCTAssertTrue(try RARDecoders.make(for: .v20) is RAR20Decoder)
        XCTAssertTrue(try RARDecoders.make(for: .v29) is RAR29Decoder)
    }

    func testASolidRunCarriesItsWindowAndTablesFromMemberToMember() throws {
        // Each of these has a later member far smaller packed than it
        // could be alone: 46 bytes for 2,700 in the RAR 1.5 one.
        for name in ["rar15-solid.rar", "rar250-solid.rar", "solid-rar300.rar", "ppmd-solid-rar300.rar"] {
            let members = try legacyRARMembers(name)
            XCTAssertTrue(members.dropFirst().allSatisfy(\.isSolid), name)
            XCTAssertEqual(members.first?.isSolid, false, name)
            assertMatchRecords(RARLegacySamples.unpack(members), of: members, in: name)
        }
        let later = try XCTUnwrap(try legacyRARMembers("rar15-solid.rar").last)
        XCTAssertEqual(later.packed.count, 46)
        XCTAssertEqual(later.unpackedSize, 2_700)
    }

    func testEveryDecoderOfAnArchiveDrawsOnItsOneBudgetOfCommands() throws {
        // The archive's three compressed files are not solid, so each has a
        // decoder of its own. Each draws on the archive's one budget, which
        // their bytes earn 512 commands each, and RAR's standard programs,
        // run as Swift, spend none of it. Once each decoder had a budget of
        // its own, and each member began it again with a full run.
        let archive = try legacyRARArchive("libarchive-compress-best.rar")
        XCTAssertEqual(archive.programCommandsLeft, RARVM.commandLimit)
        var unpacked = 0
        for (index, member) in archive.members.enumerated() where member.isFile {
            guard case .packed = member.compression else { continue }
            unpacked += try archive.contents(ofMemberAt: index, limit: 1 << 20).count
        }
        XCTAssertEqual(unpacked, 40_242, "the page twice, and the text")
        XCTAssertGreaterThanOrEqual(archive.programCommandsLeft, RARVM.commandLimit + unpacked * RARVMBudget.commandsPerByte)
    }

    // MARK: - Filters

    func testRARsStandardProgramsAreKnownInRealArchives() throws {
        for (name, programs) in Self.filtered {
            let members = try legacyRARMembers(name)
            let (results, decoders) = unpack(members) { RAR29Decoder() }
            assertMatchRecords(results, of: members, in: name)
            XCTAssertEqual(decoders.flatMap { $0.definedFilters ?? [] }, programs, name)
        }
    }

    func testTheMachineRunsRARsOwnProgramsToTheSameBytes() throws {
        // With the standard programs' Swift switched off, the machine runs
        // RAR's real delta, E8, and E8E9 code, and the archives' CRCs
        // still hold.
        for (name, programs) in Self.filtered {
            let members = try legacyRARMembers(name)
            let (results, decoders) = unpack(members) { RAR29Decoder(recognizesStandardFilters: false) }
            assertMatchRecords(results, of: members, in: name)
            XCTAssertEqual(decoders.flatMap { $0.definedFilters ?? [] }, programs.map { _ in nil }, name)
        }
    }

    // MARK: - Limits

    func testAPPMdBlockThatDeclaresMoreMemoryThanTheLimitIsRefused() throws {
        // A block header by hand: the PPMd bit, "reset" with order 2, then
        // the memory in megabytes less one, then bytes for the decoder.
        let rest = [UInt8](repeating: 0x5A, count: 32)
        var packed: [UInt8] = [0b1010_0001, 16]
        packed += rest
        let refusing = RARUnpacker(
            decoder: RAR29Decoder(ppmMemoryLimitMegabytes: 16), version: .v29, windowSize: 0, solidArchive: false
        )
        XCTAssertThrowsError(
            try refusing.unpack(packed: packed, version: .v29, solid: false, unpackedSize: 10, limit: 100) { _ in }
        ) {
            XCTAssertEqual($0 as? RARError, .tooLarge(.dictionary))
        }

        // One megabyte less is within the limit: whatever the model then
        // makes of these bytes, which are no PPMd stream, it is not that
        // refusal.
        packed = [0b1010_0001, 15]
        packed += rest
        let accepting = RARUnpacker(
            decoder: RAR29Decoder(ppmMemoryLimitMegabytes: 16), version: .v29, windowSize: 0, solidArchive: false
        )
        do {
            try accepting.unpack(packed: packed, version: .v29, solid: false, unpackedSize: 10, limit: 100) { _ in }
        } catch {
            XCTAssertNotEqual(error as? RARError, .tooLarge(.dictionary))
        }
    }

    func testAMemberWithNoPackedBytesEndsAsTruncated() throws {
        for version in [RARDecoderVersion.v15, .v20, .v29] {
            let unpacker = try RARUnpacker(version: version, windowSize: 0, solidArchive: false)
            XCTAssertThrowsError(
                try unpacker.unpack(packed: [], version: version, solid: false, unpackedSize: 5, limit: 100) { _ in },
                "\(version)"
            ) {
                XCTAssertEqual($0 as? RARError, .truncated, "\(version)")
            }
        }
    }

    // MARK: - Damaged archives (GitHub only)

    func testDamagedSamplesAreRefusedOrReadWithoutATrap() throws {
        try TestMachine.skipUnlessGitHubRunner("A damaged RAR stream may trap a broken decoder")
        for name in Self.damaged {
            let members = try legacyRARMembers(name)
            for (member, result) in zip(members, RARLegacySamples.unpack(members)) {
                switch result {
                case .failure(let error):
                    XCTAssertNotNil(error as? RARError, "\(name), \(member.name): \(error)")
                case .success(let bytes):
                    XCTAssertEqual(bytes.count, member.unpackedSize, "\(name), \(member.name)")
                }
            }
        }
        // The two PPMd ones lose their first member, and with it the model
        // every later member needs.
        for name in Self.damaged.filter({ $0.hasPrefix("ppmd-") }) {
            let members = try legacyRARMembers(name)
            let refused = RARLegacySamples.unpack(members).filter {
                if case .failure = $0 { return true }
                return false
            }
            XCTAssertEqual(refused.count, members.count, name)
        }
    }

    func testDamagedSamplesThroughTheContainerEndInAnErrorOfItsOwn() throws {
        try TestMachine.skipUnlessGitHubRunner("A damaged RAR archive may trap a broken reader")
        for name in Self.damaged {
            do {
                let archive = try legacyRARArchive(name)
                for index in archive.members.indices where archive.members[index].isFile {
                    _ = try archive.contents(ofMemberAt: index, limit: 1 << 20)
                }
            } catch {
                XCTAssertNotNil(error as? RARError, "\(name): \(error)")
            }
        }
    }

    func testAMemberCutShortNeverComesOutWhole() throws {
        try TestMachine.skipUnlessGitHubRunner("A cut RAR stream may trap a broken decoder")
        for sample in Self.samples {
            let members = try legacyRARMembers(sample.name)
            guard let first = members.first, !first.isStored, first.packed.count > 8 else { continue }
            // Not the last few bytes: a stream's end may hold only padding.
            for keep in [1, 2, first.packed.count / 4, first.packed.count / 2] {
                var cut = first
                cut.packed = Array(first.packed.prefix(keep))
                guard let result = RARLegacySamples.unpack([cut]).first else { continue }
                switch result {
                case .failure(let error):
                    XCTAssertNotNil(error as? RARError, "\(sample.name) cut to \(keep): \(error)")
                case .success(let bytes):
                    // Bytes may come out, but never the whole member's.
                    XCTAssertNotEqual(
                        RARLegacySamples.checksum(bytes), first.checksum, "\(sample.name) cut to \(keep) of \(first.packed.count)"
                    )
                }
            }
        }
    }

    func testChangedBytesNeverTrapADecoder() throws {
        try TestMachine.skipUnlessGitHubRunner("A changed RAR stream may trap a broken decoder")
        for sample in Self.samples {
            let members = try legacyRARMembers(sample.name)
            // The large samples would only repeat what the small ones show.
            guard members.reduce(0, { $0 + $1.unpackedSize }) <= 300_000 else { continue }
            let packedCount = members.reduce(0) { $0 + $1.packed.count }
            for trial in 0..<24 {
                // One byte changed, at a place and by a value the trial
                // number fixes, in whichever member holds that place.
                var changed = members
                var place = (trial * 7_919 + 13) % max(packedCount, 1)
                for index in changed.indices {
                    if place < changed[index].packed.count {
                        let bit: UInt8 = 1 << UInt8(trial % 8)
                        changed[index].packed[place] ^= bit | UInt8(trial % 3)
                        break
                    }
                    place -= changed[index].packed.count
                }
                for (member, result) in zip(changed, RARLegacySamples.unpack(changed)) {
                    switch result {
                    case .failure(let error):
                        XCTAssertNotNil(error as? RARError, "\(sample.name), trial \(trial): \(error)")
                    case .success(let bytes):
                        XCTAssertEqual(bytes.count, member.unpackedSize, "\(sample.name), trial \(trial)")
                    }
                }
            }
        }
    }
}
