import XCTest
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// The RAR reader on real archives (FMT58): the samples of
/// `TestData/format-samples/rar`, none of them made here. Unpacking a member
/// checks its bytes against the archive's own CRC32 or BLAKE2sp record, and
/// `RARSamples.contents(of:)` checks each size against its header, so every
/// test here that unpacks proves both; most also compare a known content.
final class RARCorpusTests: XCTestCase {
    /// What the samples named hello.txt hold.
    private let greeting = Array("Hello, RAR 5.0 fixture world.\n".utf8)

    /// The sizes of the file members of the sample `name`, by member name.
    private func sizes(_ name: String, password: String? = nil) throws -> [String: Int] {
        try RARSamples.contents(of: RARSamples.open(name, password: password)).mapValues(\.count)
    }

    /// Checks that `work` throws `error`.
    private func assertThrows<Value>(
        _ error: RARError, _ work: @autoclosure () throws -> Value, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try work(), file: file, line: line) { XCTAssertEqual($0 as? RARError, error, file: file, line: line) }
    }

    // MARK: - RAR 5: stored and compressed

    func testStoredMembers() throws {
        let archive = try RARSamples.open("stored.rar")
        XCTAssertEqual(archive.format, .rar5)
        XCTAssertFalse(archive.isSolid)
        XCTAssertEqual(archive.members.map(\.compression), [.stored])
        XCTAssertEqual(try RARSamples.contents(of: archive), ["hello.txt": greeting])
        XCTAssertEqual(try sizes("empty_file.rar"), ["empty.bin": 0])
    }

    func testCompressedMembers() throws {
        let archive = try RARSamples.open("m3_default.rar")
        XCTAssertEqual(archive.members.map(\.compression), [.packed(.v50)])
        let text = try XCTUnwrap(RARSamples.contents(of: archive)["bigtext_64k.bin"])
        XCTAssertEqual(text.count, 65_536)
        // The record the archive keeps is the BLAKE2sp of the bytes unpacked.
        XCTAssertEqual(archive.members.first?.checksum, .blake2sp(RARBlake2sp.digest(text[...])))
    }

    func testEachFilterOfRAR5() throws {
        XCTAssertEqual(try sizes("filter_arm.rar"), ["arm_synthetic.bin": 4_096])
        XCTAssertEqual(try sizes("filter_delta.rar"), ["delta_4ch_ramp.bin": 262_144])
        XCTAssertEqual(try sizes("filter_e8.rar"), ["x86_e8_stream.bin": 196_608])
        XCTAssertEqual(try sizes("filter_e8e9.rar"), ["x86_e8e9_stream.bin": 196_608])
    }

    func testAMatchFromBeforeTheFirstByteReadsZeros() throws {
        let line = Array("zero-fill regression payload ".utf8)
        let expected = [UInt8](repeating: 0, count: 8) + Array(repeatElement(line, count: 8).joined())
        XCTAssertEqual(try RARSamples.contents(of: RARSamples.open("zero_fill_out_of_window.rar")), ["zerofill.bin": expected])
    }

    // MARK: - Solid archives

    func testSolidMembersInOrder() throws {
        let archive = try RARSamples.open("solid.rar")
        XCTAssertTrue(archive.isSolid)
        XCTAssertEqual(archive.members.map(\.isSolid), [false, true])
        let contents = try RARSamples.contents(of: archive)
        XCTAssertEqual(contents["hello.txt"], greeting)
        XCTAssertEqual(contents["tiny.txt"]?.count, 9)
        let sevenMembers = try sizes("libarchive_solid.rar")
        XCTAssertEqual(sevenMembers.count, 7)
        XCTAssertEqual(sevenMembers["test.bin"], 1_200)
        XCTAssertEqual(sevenMembers["test6.bin"], 4_096)
    }

    func testSolidMembersInAnyOrderUnpackTheSame() throws {
        let inOrder = try RARSamples.contents(of: RARSamples.open("libarchive_solid.rar"))
        let archive = try RARSamples.open("libarchive_solid.rar")
        // Last to first, then one in the middle twice: each is unpacked from
        // the start of the run again, and reads the same.
        for index in Array(archive.members.indices.reversed()) + [3, 3, 5, 1] {
            guard archive.members.indices.contains(index) else { return XCTFail("Missing solid member \(index)") }
            let member = archive.members[index]
            XCTAssertEqual(try archive.contents(ofMemberAt: index, limit: 1 << 20), inOrder[member.name], member.name)
        }
    }

    func testAfterAMemberOfASolidRunFailsThoseAfterItAreRefusedWithoutDecodingTheRunAgain() throws {
        var bytes = try RARSamples.bytes("libarchive_solid.rar")
        let sound = try RARSamples.open(volumeBytes: [bytes])
        guard sound.members.count == 7 else { return XCTFail("Expected seven solid members, got \(sound.members.count)") }
        let first = try XCTUnwrap(sound.members[0].blocks.first)
        let second = try XCTUnwrap(sound.members[1].blocks.first)
        // The second member's first block no longer matches its check byte,
        // so the run stops decoding there.
        guard let offset = Int(exactly: second.offset), bytes.indices.dropLast().contains(offset) else {
            return XCTFail("Second block has no check byte at offset \(second.offset) plus one")
        }
        bytes[offset + 1] ^= 0xFF
        let volume = CountingVolume(data: bytes, watching: first.offset)
        let archive = try RARArchive(volumes: RARVolumeList(volumes: [volume]))
        volume.reads = 0
        for index in 1..<7 {
            assertThrows(.damaged(.blockHeader), try archive.contents(ofMemberAt: index, limit: 1 << 20))
        }
        // The first member was decoded once, on the way to the second: each
        // member after it once decoded the run from its start again, to
        // fail where the second did.
        XCTAssertEqual(volume.reads, 1)
        // The members before the failure still unpack.
        XCTAssertEqual(try archive.contents(ofMemberAt: 0, limit: 1 << 20), try sound.contents(ofMemberAt: 0, limit: 1 << 20))
        assertThrows(.damaged(.blockHeader), try archive.contents(ofMemberAt: 6, limit: 1 << 20))
    }

    func testTheMembersUnpackedOnTheWayToASolidOneStopWhenTheImportIsCancelled() throws {
        // A solid member is reached by unpacking the run before it, whose
        // bytes go to no sink that could ask whether to stop.
        let cancellation = ImportCancellation()
        cancellation.cancel()
        /// Unpacks the member at `index` of `archive` in the cancelled import.
        func assertCancelled(_ archive: RARArchive, unpacking index: Int, _ name: String) {
            XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) { try archive.unpack(memberAt: index) { _ in } }) {
                XCTAssertTrue($0 is ImportCancelled, "\(name): \($0)")
            }
        }
        let archive = try RARSamples.open("libarchive_solid.rar")
        guard archive.members.indices.contains(3) else { return XCTFail("Missing fourth solid member") }
        assertCancelled(archive, unpacking: 3, "RAR 5")
        // A cancelled import leaves the archive, and its run, readable.
        XCTAssertEqual(try sizes("libarchive_solid.rar")["test6.bin"], 4_096)
        XCTAssertEqual(try archive.contents(ofMemberAt: 3, limit: 1 << 20).count, Int(try XCTUnwrap(archive.members[3].unpackedSize)))
        // RAR 5's decoder asks at each block too, as RAR 2.0's and 2.9's do,
        // so only a decoder that asks at none shows the run's own loop
        // asking: RAR 1.5's, over the 2,700 bytes of this run's first member.
        let old = try legacyRARArchive("rar15-solid.rar")
        XCTAssertEqual(old.members.map(\.isSolid), [false, true])
        assertCancelled(old, unpacking: 1, "RAR 1.5")
        XCTAssertEqual(try old.contents(ofMemberAt: 1, limit: 1 << 20).count, 2_700)
    }

    func testASolidMemberCopiesFromBytesPastTheDeclaredEndOfTheOneBefore() throws {
        XCTAssertEqual(try sizes("final_match_overrun.rar"), ["first.bin": 1_990, "second.bin": 1_050])
    }

    // MARK: - Volumes

    func testMembersSplitAcrossVolumes() throws {
        XCTAssertEqual(try sizes("multivol.part1.rar"), ["random_4k.bin": 4_096])
        XCTAssertEqual(try sizes("solid_multivol.part01.rar"), ["tiny.txt": 9, "bigtext_64k.bin": 65_536])
        let archive = try RARSamples.open("multivol.part1.rar")
        XCTAssertEqual(archive.members.first?.blocks.map(\.volume), [0, 1, 2])
    }

    func testVolumesWithTheOlderNames() throws {
        let archive = try RARSamples.open("stored_multivol_rar300.rar")
        XCTAssertEqual(archive.format, .rar4)
        XCTAssertEqual(archive.members.first?.blocks.count, 4)
        XCTAssertEqual(try RARSamples.contents(of: archive).mapValues(\.count), ["stored-volume.txt": 3_360])
    }

    func testALaterBlockNamedOtherwiseStillContinuesItsMember() throws {
        let payload = try XCTUnwrap(RARSamples.contents(of: RARSamples.open("renamed_continuation.part01.rar"))["payload.txt"])
        XCTAssertEqual(payload.count, 29_217)
        XCTAssertTrue(String(decoding: payload, as: UTF8.self).hasPrefix("line 0: split continuation fixture payload 0"))
    }

    func testAMissingVolumeIsSaid() throws {
        assertThrows(.missingVolume, try RARSamples.open(volumes: ["multivol.part1.rar"]))
        assertThrows(.missingVolume, try RARSamples.open(volumes: ["multivol.part1.rar", "multivol.part2.rar"]))
        // A later volume given as the first.
        assertThrows(.missingVolume, try RARSamples.open(volumes: ["multivol.part2.rar", "multivol.part3.rar"]))
        assertThrows(.missingVolume, try RARSamples.open(volumes: ["stored_multivol_rar300.r00"]))
        // Volumes out of order.
        assertThrows(.missingVolume, try RARSamples.open(volumes: ["multivol.part1.rar", "multivol.part3.rar", "multivol.part2.rar"]))
    }

    // MARK: - Passwords

    func testAnEncryptedMemberOpensWithItsPasswordOnly() throws {
        XCTAssertEqual(try RARSamples.contents(of: RARSamples.open("password_aes.rar", password: "password")), ["hello.txt": greeting])
        // The names are readable without it, and the bytes are not.
        let locked = try RARSamples.open("password_aes.rar")
        XCTAssertNotNil(locked.members.first?.encryption)
        assertThrows(.passwordRequired, try locked.contents(ofMemberAt: 0, limit: 100))
        // RAR 5's check value says a wrong password is wrong.
        let wrong = try RARSamples.open("password_aes.rar", password: "Password")
        assertThrows(.wrongPassword, try wrong.contents(ofMemberAt: 0, limit: 100))
    }

    func testAZeroedPasswordCheckLeavesTheChecksumToJudge() throws {
        let archive = try RARSamples.open("zeroed_password_check.rar", password: "secret")
        XCTAssertEqual(try RARSamples.contents(of: archive).mapValues(\.count), ["s.txt": 34])
        let wrong = try RARSamples.open("zeroed_password_check.rar", password: "public")
        assertThrows(.wrongPasswordOrDamaged, try wrong.contents(ofMemberAt: 0, limit: 100))
    }

    func testEncryptedHeadersOfRAR5() throws {
        assertThrows(.passwordRequired, try RARSamples.open("header_encrypted.rar"))
        assertThrows(.wrongPassword, try RARSamples.open("header_encrypted.rar", password: "wrong"))
        let archive = try RARSamples.open("header_encrypted.rar", password: "password")
        XCTAssertTrue(archive.headersAreEncrypted)
        XCTAssertEqual(try RARSamples.contents(of: archive), ["hello.txt": greeting])
    }

    func testEncryptedMembersAndHeadersAcrossVolumes() throws {
        XCTAssertEqual(try sizes("encrypted_multivol.part1.rar", password: "password"), ["random_4k.bin": 4_096])
        let stored = try XCTUnwrap(
            RARSamples.contents(of: RARSamples.open("header_encrypted_stored_multivol.part1.rar", password: "password"))["stored_4k.bin"])
        XCTAssertEqual(ArchiveCRC32.checksum(stored[...]), 0xA087_A9AF)
    }

    func testAPlainVolumeSplicedIntoAnEncryptedSetIsRefused() {
        let spliced = ["header_encrypted_stored_multivol.part1.rar", "plaintext_stored_multivol.part2.rar",
                       "header_encrypted_stored_multivol.part3.rar"]
        assertThrows(.damaged(.fileBlocks), try RARSamples.open(volumes: spliced, password: "password"))
    }

    func testEncryptedHeadersOfRAR3() throws {
        assertThrows(.passwordRequired, try RARSamples.open("header_rar300_password.rar"))
        // RAR 3 holds no check value: the first header's own checksum judges.
        assertThrows(.wrongPasswordOrDamaged, try RARSamples.open("header_rar300_password.rar", password: "wrong"))
        let archive = try RARSamples.open("header_rar300_password.rar", password: "password")
        XCTAssertEqual(archive.format, .rar4)
        XCTAssertTrue(archive.headersAreEncrypted)
        XCTAssertEqual(archive.members.map(\.name), ["hello.txt"])
        XCTAssertEqual(archive.members.first?.unpackedSize, 30)
        XCTAssertEqual(archive.members.first?.checksum, .crc32(0xA538_535E))
        // Its member is compressed as RAR 2.9 to 4 compress.
        XCTAssertEqual(archive.members.first?.compression, .packed(.v29))
        let contents = try archive.contents(ofMemberAt: 0, limit: 100)
        XCTAssertEqual(String(decoding: contents, as: UTF8.self), "Hello, RAR 3.x fixture world.\n")
    }

    func testRAR4NamesInUnicodeAndMembersEncryptedOneByOne() throws {
        let archive = try RARSamples.open("rar4_mixed_visible_names_password.rar")
        XCTAssertEqual(archive.members.map(\.name), ["1File.txt", "2中文.txt", "3Sec.txt"])
        XCTAssertEqual(archive.members.map { $0.encryption != nil }, [false, true, true])
        XCTAssertEqual(try archive.contents(ofMemberAt: 0, limit: 100).count, 5)
        assertThrows(.passwordRequired, try archive.contents(ofMemberAt: 1, limit: 100))
        let mixed = try RARSamples.open("per_file_rar4_libarchive_mixed.rar", password: "password")
        XCTAssertEqual(mixed.members.map(\.name), ["a.txt", "b.txt", "c.txt", "d.txt"])
        XCTAssertEqual(try mixed.contents(ofMemberAt: 2, limit: 100).count, 18)
    }

    // MARK: - BLAKE2sp

    func testAMemberCheckedByBLAKE2sp() throws {
        let archive = try RARSamples.open("stored_blake2.rar")
        guard case .blake2sp(let digest)? = archive.members.first?.checksum else { return XCTFail("no BLAKE2sp record") }
        XCTAssertEqual(digest, RARBlake2sp.digest(greeting[...]))
        XCTAssertEqual(try RARSamples.contents(of: archive), ["hello.txt": greeting])
        // BLAKE2sp judges where a CRC32 stands beside it, as in RAR itself.
        XCTAssertEqual(try RARSamples.contents(of: RARSamples.open("crc32_wrong_beside_blake2sp.rar")), ["hello.txt": greeting])
    }

    func testBLAKE2spAcrossVolumesPlainAndUnderTheMAC() throws {
        let plain = try XCTUnwrap(RARSamples.contents(of: RARSamples.open("htb_multivol.part1.rar"))["payload.bin"])
        XCTAssertEqual(plain.count, 5_000)
        XCTAssertEqual(ArchiveCRC32.checksum(plain[...]), 0x7960_34E6)
        // Encrypted, the member's digest is stored under the MAC, which
        // only the right key's checksum key matches.
        let encrypted = try RARSamples.open("htb_multivol_p.part1.rar", password: "password")
        guard case .rar5(_, _, _, _, let masksChecksum)? = encrypted.members.first?.encryption else { return XCTFail("not encrypted") }
        XCTAssertTrue(masksChecksum)
        XCTAssertEqual(try RARSamples.contents(of: encrypted)["payload.bin"]?.count, 5_000)
        let wrong = try RARSamples.open("htb_multivol_p.part1.rar", password: "wrong")
        assertThrows(.wrongPassword, try wrong.contents(ofMemberAt: 0, limit: 10_000))
    }

    // MARK: - What is not unpacked

    func testLinksAndFoldersAreListedAndNeverUnpacked() throws {
        let archive = try RARSamples.open("flat_links.rar")
        XCTAssertEqual(archive.members.filter(\.isFile).map(\.name).sorted(), ["c/target.txt", "local.txt"])
        XCTAssertEqual(archive.members.filter(\.isLink).count, 5)
        XCTAssertEqual(archive.members.filter(\.isDirectory).count, 3)
        let contents = try RARSamples.contents(of: archive)
        XCTAssertEqual(contents["c/target.txt"], Array("target\n".utf8))
        let link = try XCTUnwrap(archive.members.firstIndex(where: \.isLink))
        assertThrows(.damaged(.fileBlocks), try archive.contents(ofMemberAt: link, limit: 100))
        assertThrows(.damaged(.fileBlocks), try archive.contents(ofMemberAt: 99, limit: 100))
        assertThrows(.damaged(.fileBlocks), try archive.contents(ofMemberAt: -1, limit: 100))
    }

    func testServiceBlocksArePassedOver() throws {
        XCTAssertEqual(try sizes("with_all_services.rar"), ["hello.txt": 30, "tiny.txt": 9])
        // A recovery record whose last extra record is a byte short.
        XCTAssertEqual(try sizes("subdata_size_underflow.rar"), ["hello.txt": 30])
        XCTAssertEqual(try sizes("comment_nopsw.rar"), ["FILE1.TXT": 7, "FILE2.TXT": 7])
        XCTAssertEqual(try sizes("ext_time_rar420.rar"), ["hello.txt": 30])
    }

    func testWhatNoDecoderReadsIsRefusedInWords() throws {
        let unknown = try RARSamples.open("algorithm_version_2.rar")
        assertThrows(.unsupported(.compression(version: 2)), try unknown.contents(ofMemberAt: 0, limit: 1 << 20))
        let noTables = try RARSamples.open("first_block_without_tables.rar")
        assertThrows(.damaged(.huffmanCode), try noTables.contents(ofMemberAt: 0, limit: 1 << 20))
        assertThrows(.damaged(.header), try RARSamples.open("zero_head_size.rar"))
    }

    func testAMemberPastTheCallersLimitIsRefusedBeforeItIsUnpacked() throws {
        let archive = try RARSamples.open("m3_default.rar")
        assertThrows(.tooLarge(.member), try archive.contents(ofMemberAt: 0, limit: 65_535))
        XCTAssertEqual(try archive.contents(ofMemberAt: 0, limit: 65_536).count, 65_536)
    }

    func testARAR5MembersPackedBytesAreStreamedNotHeldWithinTheMemoryLimit() throws {
        // random_4k.bin packs to more bytes than it unpacks to, over three
        // volumes: its 4,096-byte window fits a limit its 4,148 (4,160
        // encrypted) packed bytes do not, so it unpacks only if they stream.
        let limits = ArchiveReaderLimits(memory: 4_100, members: 10, volumes: 10)
        let plain = try RARSamples.open("multivol.part1.rar", limits: limits)
        XCTAssertGreaterThan(try XCTUnwrap(plain.members.first).packedSize, limits.memory)
        XCTAssertEqual(try RARSamples.contents(of: plain)["random_4k.bin"]?.count, 4_096)
        let encrypted = try RARSamples.open("encrypted_multivol.part1.rar", password: "password", limits: limits)
        XCTAssertGreaterThan(try XCTUnwrap(encrypted.members.first).packedSize, limits.memory)
        XCTAssertEqual(try RARSamples.contents(of: encrypted)["random_4k.bin"]?.count, 4_096)
    }

    func testAWindowPastTheMemoryLimitIsRefused() throws {
        // The member unpacks to 65,536 bytes, so its window is that large.
        let small = ArchiveReaderLimits(memory: 60_000, members: 10, volumes: 10)
        let archive = try RARSamples.open("m3_default.rar", limits: small)
        assertThrows(.tooLarge(.dictionary), try archive.contents(ofMemberAt: 0, limit: 1 << 20))
        assertThrows(.tooLarge(.count), try RARSamples.open("libarchive_solid.rar", limits: ArchiveReaderLimits(memory: 1 << 20, members: 6, volumes: 10)))
        assertThrows(.tooLarge(.count), try RARSamples.open("multivol.part1.rar", limits: ArchiveReaderLimits(memory: 1 << 20, members: 6, volumes: 2)))
    }
}

/// A volume in memory that counts the reads starting at one offset of it:
/// how often a member's data was read from its start.
private final class CountingVolume: ArchiveVolume {
    private let volume: ArchiveMemoryVolume
    /// The offset whose reads are counted.
    private let watched: Int64
    /// How many reads have started there.
    var reads = 0

    /// `data`, counting the reads that start at `watched`.
    init(data: [UInt8], watching watched: Int64) {
        volume = ArchiveMemoryVolume(data: data)
        self.watched = watched
    }

    var byteCount: Int64 { volume.byteCount }

    func bytes(at offset: Int64, count: Int) throws -> [UInt8] {
        if offset == watched { reads += 1 }
        return try volume.bytes(at: offset, count: count)
    }
}
