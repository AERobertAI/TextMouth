import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The RAR container reader on archives made or cut by hand (FMT58): where
/// the signature may stand, archives that end early, sizes and counts a
/// hostile archive declares, header fields, and volume names.
final class RARArchiveTests: XCTestCase {

    // MARK: - Helpers

    /// Checks that `work` throws `error`.
    private func assertThrows<Value>(
        _ error: RARError, _ work: @autoclosure () throws -> Value, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try work(), file: file, line: line) { XCTAssertEqual($0 as? RARError, error, file: file, line: line) }
    }

    /// An archive of one stored member, "note.txt", holding `text`.
    private func noteArchive(_ text: String = "a short note") -> [UInt8] {
        RAR5Builder.archive([RAR5Builder.file("note.txt", data: Array(text.utf8))])
    }

    // MARK: - The signature

    func testAHandMadeArchiveReads() throws {
        let archive = try RARSamples.open(volumeBytes: [noteArchive()])
        XCTAssertEqual(archive.members.map(\.name), ["note.txt"])
        XCTAssertEqual(try archive.contents(ofMemberAt: 0, limit: 100), Array("a short note".utf8))
    }

    func testTheSignatureIsFoundBehindASelfExtractingProgram() throws {
        // A program's bytes, among them the start of a marker that is none.
        var program = RARScript.noise(70_000, seed: 11)
        program += Array("Rar!".utf8)
        program += [0x1A, 0x07, 0x05]
        program += RARScript.noise(500, seed: 12)
        let archive = try RARSamples.open(volumeBytes: [program + noteArchive()])
        XCTAssertEqual(try archive.contents(ofMemberAt: 0, limit: 100), Array("a short note".utf8))
        // A RAR 3 archive behind a program is found the same way.
        let old = try RARSamples.open(volumeBytes: [program + RARSamples.bytes("ext_time_rar420.rar")])
        XCTAssertEqual(old.format, .rar4)
        XCTAssertEqual(try old.contents(ofMemberAt: 0, limit: 100).count, 30)
    }

    func testTheSignatureIsLookedForOnlySoFar() {
        let far = [UInt8](repeating: 0x20, count: RARArchive.signatureSearchLimit + 16) + noteArchive()
        assertThrows(.notRAR, try RARSamples.open(volumeBytes: [far]))
    }

    func testFilesThatAreNoArchive() throws {
        assertThrows(.notRAR, try RARSamples.open(volumeBytes: [[]]))
        assertThrows(.notRAR, try RARSamples.open(volumeBytes: []))
        assertThrows(.notRAR, try RARSamples.open(volumeBytes: [Array("PK\u{3}\u{4} a ZIP archive, say".utf8)]))
        assertThrows(.notRAR, try RARSamples.open(volumeBytes: [Array("Rar!".utf8)]))
        // The format before RAR 1.5 is named, not read.
        assertThrows(.unsupported(.oldFormat), try RARSamples.open(volumeBytes: [Array("RE~^".utf8) + [0, 0, 0, 0]]))
        XCTAssertTrue(RARArchive.isRAR(fileAt: try RARSamples.url("stored.rar")))
        XCTAssertFalse(RARArchive.isRAR(fileAt: try requireFile("format-samples/cbz/harbour-notices.cbz")))
        XCTAssertFalse(RARArchive.isRAR(fileAt: URL(fileURLWithPath: "/Users/reader/nothing-here.rar")))
    }

    // MARK: - Archives that end early

    func testAnArchiveCutShortIsRefusedWhereverItIsCut() throws {
        let whole = noteArchive()
        // Inside the signature, the archive header, the file header, the
        // data, and the end block.
        for length in [0, 5, 8, 12, 20, 40, whole.count - 9, whole.count - 1] {
            XCTAssertThrowsError(try RARSamples.open(volumeBytes: [Array(whole.prefix(length))]), "cut at \(length)") {
                XCTAssertTrue($0 is RARError, "cut at \(length): \($0)")
            }
        }
        // A real compressed archive, cut inside its data.
        let sample = try RARSamples.bytes("m3_default.rar")
        assertThrows(.truncated, try RARSamples.open(volumeBytes: [Array(sample.prefix(sample.count / 2))]))
    }

    func testCompressedDataCutShortInsideItsBlockIsTruncated() throws {
        // The headers are whole, and the second half of the data is zeros.
        var sample = try RARSamples.bytes("m3_default.rar")
        let data = try XCTUnwrap(RARSamples.open(volumeBytes: [sample]).members.first?.blocks.first)
        let end = Int(data.offset + data.size)
        XCTAssertLessThanOrEqual(end, sample.count)
        for index in (end - Int(data.size) / 2)..<end where sample.indices.contains(index) { sample[index] = 0 }
        let archive = try RARSamples.open(volumeBytes: [sample])
        XCTAssertThrowsError(try archive.contents(ofMemberAt: 0, limit: 1 << 20)) {
            XCTAssertTrue($0 is RARError)
        }
    }

    func testAChangedByteOfAMembersDataFailsItsChecksum() throws {
        var bytes = noteArchive("a note whose bytes will change")
        let index = try XCTUnwrap(bytes.lastIndex(of: UInt8(ascii: "w")))
        bytes[index] = UInt8(ascii: "W")
        let archive = try RARSamples.open(volumeBytes: [bytes])
        assertThrows(.checksumMismatch, try archive.contents(ofMemberAt: 0, limit: 100))
    }

    // MARK: - What a hostile archive declares

    func testADeclaredSizeFarPastTheDataIsRefusedWithoutBeingAllocated() throws {
        let data = Array("ten bytes!".utf8)
        // A stored member said to unpack to 2^62 bytes.
        let huge = RAR5Builder.archive([RAR5Builder.file("huge.bin", data: data, declaredSize: 1 << 62)])
        let archive = try RARSamples.open(volumeBytes: [huge])
        XCTAssertEqual(archive.members.first?.unpackedSize, 1 << 62)
        assertThrows(.tooLarge(.member), try archive.contents(ofMemberAt: 0, limit: 1 << 20))
        var received = 0
        assertThrows(.truncated, try archive.unpack(memberAt: 0) { received += $0.count })
        XCTAssertEqual(received, data.count)
        // Data said to be longer than the volume.
        let overlong = RAR5Builder.archive([RAR5Builder.file("long.bin", data: data, dataSize: 1 << 40)])
        assertThrows(.truncated, try RARSamples.open(volumeBytes: [overlong]))
        let endless = RAR5Builder.archive([RAR5Builder.file("endless.bin", data: data, dataSize: UInt64.max)])
        XCTAssertThrowsError(try RARSamples.open(volumeBytes: [endless]))
    }

    func testADeclaredDictionaryPastTheLimitIsRefusedWithoutBeingAllocated() throws {
        // Compression flags: method 3, and the dictionary bits at their
        // most, 128 KB shifted left 31 times; the size is not known (flag
        // 0x0008 of the file flags is not set, so a huge size is declared).
        let compression: UInt64 = 3 << 7 | 31 << 10
        let member = RAR5Builder.file("big.bin", data: [1, 2, 3], declaredSize: 1 << 50, compression: compression)
        let archive = try RARSamples.open(volumeBytes: [RAR5Builder.archive([member])])
        XCTAssertEqual(archive.members.first?.dictionarySize, 0x20000 << 31)
        assertThrows(.tooLarge(.dictionary), try archive.unpack(memberAt: 0) { _ in })
        // A dictionary within the format's range and past this device's.
        let twoGigabytes: UInt64 = 3 << 7 | 14 << 10
        let large = RAR5Builder.file("large.bin", data: [1, 2, 3], declaredSize: 1 << 40, compression: twoGigabytes)
        let second = try RARSamples.open(volumeBytes: [RAR5Builder.archive([large])])
        assertThrows(.tooLarge(.dictionary), try second.unpack(memberAt: 0) { _ in })
        // The same dictionary for a member of a few bytes needs a few bytes.
        let small = RAR5Builder.file("small.bin", data: [1, 2, 3], declaredSize: 3, compression: twoGigabytes)
        let third = try RARSamples.open(volumeBytes: [RAR5Builder.archive([small])])
        XCTAssertThrowsError(try third.unpack(memberAt: 0) { _ in }) {
            XCTAssertNotEqual($0 as? RARError, .tooLarge(.dictionary))
        }
    }

    func testAHeaderSizeTooLongToWriteInThreeBytesIsRefused() {
        // A header's size is at most three bytes of number, which is the
        // format's 2 MB limit; this one says 4 MB, in four.
        var bytes = RAR5Builder.signature
        bytes += [0, 0, 0, 0]
        bytes += RAR5Builder.vint(4 << 20)
        bytes += [UInt8](repeating: 0, count: 64)
        assertThrows(.damaged(.header), try RARSamples.open(volumeBytes: [bytes]))
    }

    func testAHeaderWithAWrongChecksumIsRefused() throws {
        var bytes = noteArchive()
        // The first byte after the signature is the archive header's checksum.
        bytes[RAR5Builder.signature.count] ^= 0xFF
        assertThrows(.damaged(.headerChecksum), try RARSamples.open(volumeBytes: [bytes]))
    }

    func testMoreMembersThanTheLimitAreRefused() throws {
        let members = (0..<5).map { RAR5Builder.file("m\($0).txt", data: [UInt8($0)]) }
        let limits = ArchiveReaderLimits(memory: 1 << 20, members: 4, volumes: 4)
        assertThrows(.tooLarge(.count), try RARSamples.open(volumeBytes: [RAR5Builder.archive(members)], limits: limits))
        XCTAssertEqual(try RARSamples.open(volumeBytes: [RAR5Builder.archive(Array(members.prefix(4)))], limits: limits).members.count, 4)
    }

    func testNamesThatHoldMoreBytesTogetherThanTheLimitAreRefused() throws {
        // A name may be as long as a header, 2 MB, so the names of an
        // archive of a gigabyte could hold a gigabyte of memory.
        XCTAssertEqual(ArchiveReaderLimits.standard.names, 1 << 25)
        XCTAssertEqual(TarArchive.largestNames, ArchiveReaderLimits.largestNames)
        // Two names of 6 and 9 bytes, the second with a letter of two.
        let bytes = RAR5Builder.archive([RAR5Builder.file("a/b.md", data: [1]), RAR5Builder.file("caf\u{E9}.txt", data: [2])])
        var limits = ArchiveReaderLimits(memory: 1 << 20, members: 4, volumes: 4)
        limits.names = 15
        XCTAssertEqual(try RARSamples.open(volumeBytes: [bytes], limits: limits).members.map(\.name), ["a/b.md", "caf\u{E9}.txt"])
        limits.names = 14
        assertThrows(.tooLarge(.names), try RARSamples.open(volumeBytes: [bytes], limits: limits))
    }

    func testBlocksOfAMemberMustFollowOneAnother() {
        // Flag 0x0010: the member continues in the next volume. A new member
        // then starts before that one has ended.
        let open = RAR5Builder.file("a.txt", data: [1], flags: 0x0010)
        let next = RAR5Builder.file("b.txt", data: [2])
        assertThrows(.damaged(.fileBlocks), try RARSamples.open(volumeBytes: [RAR5Builder.archive([open, next])]))
        // Flag 0x0008: the block continues a member, and none is open.
        let orphan = RAR5Builder.file("c.txt", data: [3], flags: 0x0008)
        assertThrows(.damaged(.fileBlocks), try RARSamples.open(volumeBytes: [RAR5Builder.archive([next, orphan])]))
    }

    func testAnEncryptionRecordOfAnUnknownVersionRefusesItsMemberOnly() throws {
        // An extra record of type 1 (encryption) whose version is 9.
        let record: [UInt8] = [1, 9, 0]
        let extra = RAR5Builder.vint(UInt64(record.count)) + record
        let locked = RAR5Builder.file("locked.txt", data: [1, 2, 3], extra: extra)
        let archive = try RARSamples.open(volumeBytes: [RAR5Builder.archive([locked, RAR5Builder.file("open.txt", data: [4])])])
        assertThrows(.unsupported(.encryption), try archive.contents(ofMemberAt: 0, limit: 100))
        XCTAssertEqual(try archive.contents(ofMemberAt: 1, limit: 100), [4])
    }

    // MARK: - Header fields

    func testVariableLengthNumbers() throws {
        var reader = RARBytes([0x05, 0x81, 0x01, 0xFF, 0xFF, 0x03][...])
        XCTAssertEqual(reader.uvarint(), 5)
        XCTAssertEqual(reader.uvarint(), 129)
        XCTAssertEqual(reader.uvarint(), 0xFFFF)
        XCTAssertEqual(reader.count, 0)
        // The largest number takes ten bytes.
        reader = RARBytes(RAR5Builder.vint(UInt64.max)[...])
        XCTAssertEqual(reader.uvarint(), UInt64.max)
        // Cut short, a number reads as 0 and takes what is left; so does
        // one past 64 bits, which takes its ten or eleven bytes.
        reader = RARBytes([0x80, 0x80][...])
        XCTAssertEqual(reader.uvarint(), 0)
        XCTAssertEqual(reader.count, 0)
        reader = RARBytes(([UInt8](repeating: 0xFF, count: 9) + [0x02, 0x07])[...])
        XCTAssertEqual(reader.uvarint(), 0)
        XCTAssertEqual(reader.count, 1)
        reader = RARBytes([UInt8](repeating: 0x80, count: 12)[...])
        XCTAssertEqual(reader.uvarint(), 0)
        XCTAssertEqual(reader.count, 1)
        // A size that no array could have is refused.
        reader = RARBytes(RAR5Builder.vint(UInt64.max)[...], shortError: .damaged(.fileHeader))
        XCTAssertThrowsError(try reader.uvarintSize()) { XCTAssertEqual($0 as? RARError, .damaged(.fileHeader)) }
    }

    func testFixedNumbersAndShortReads() throws {
        var reader = RARBytes([0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F][...])
        XCTAssertEqual(try reader.byte(), 0x01)
        XCTAssertEqual(try reader.uint16(), 0x0302)
        XCTAssertEqual(try reader.uint32(), 0x0706_0504)
        XCTAssertEqual(try reader.uint64(), 0x0F0E_0D0C_0B0A_0908)
        XCTAssertThrowsError(try reader.byte()) { XCTAssertEqual($0 as? RARError, .damaged(.header)) }
        XCTAssertThrowsError(try reader.bytes(-1))
        XCTAssertThrowsError(try reader.bytes(Int.max))
    }

    // MARK: - Volume names

    func testTheNextVolumesNameInTheNewerNaming() {
        XCTAssertEqual(RARVolumeNames.nextNew(after: "book.part1.rar"), "book.part2.rar")
        XCTAssertEqual(RARVolumeNames.nextNew(after: "book.part09.rar"), "book.part10.rar")
        XCTAssertEqual(RARVolumeNames.nextNew(after: "book.part99.rar"), "book.part100.rar")
        // A number earlier in the name is not the volume's.
        XCTAssertEqual(RARVolumeNames.nextNew(after: "Volume 2.part001.rar"), "Volume 2.part002.rar")
        // "1 of 3": the first of the two numbers counts.
        XCTAssertEqual(RARVolumeNames.nextNew(after: "book.part1of3.rar"), "book.part2of3.rar")
        XCTAssertNil(RARVolumeNames.nextNew(after: "book.rar"))
        XCTAssertEqual(RARVolumeNames.nextNew(after: "9" + String(repeating: "9", count: 30)), String(repeating: "0", count: 31))
    }

    func testTheNextVolumesNameInTheOlderNaming() {
        XCTAssertEqual(RARVolumeNames.nextOld(after: "book.rar"), "book.r00")
        XCTAssertEqual(RARVolumeNames.nextOld(after: "book.r00"), "book.r01")
        XCTAssertEqual(RARVolumeNames.nextOld(after: "book.r09"), "book.r10")
        XCTAssertEqual(RARVolumeNames.nextOld(after: "book.r99"), "book.s00")
        XCTAssertEqual(RARVolumeNames.nextOld(after: "a.b.rar"), "a.b.r00")
        XCTAssertNil(RARVolumeNames.nextOld(after: "book"))
        XCTAssertNil(RARVolumeNames.nextOld(after: "book."))
        XCTAssertEqual(RARVolumeNames.withArchiveExtension("book.exe"), "book.rar")
        XCTAssertEqual(RARVolumeNames.withArchiveExtension("book"), "book.rar")
        XCTAssertEqual(RARVolumeNames.withArchiveExtension("book.cbr"), "book.cbr")
    }

    func testWhichNamesAreLaterVolumes() {
        // After the number may stand how many there are, or the mark of a copy.
        for later in ["book.r00", "BOOK.R15", "book.s02", "book.part2.rar", "book.part010.RAR", "book.part2of3.rar",
                      "book.part2-1.rar", "book.part2 (1).rar", "Книга.PART2.rar", "كتاب.part٢.part2.rar"] {
            XCTAssertTrue(RARVolumeNames.isLaterVolume(later), later)
        }
        for first in ["book.rar", "book.part1.rar", "book.part001.rar", "book.cbr", "book.r0", "part2.rar", "book.zip", "book.part2.zip",
                      "book.part1of3.rar", "book.part.rar", "book.part2.new.rar", "Volume 2.rar"] {
            XCTAssertFalse(RARVolumeNames.isLaterVolume(first), first)
        }
    }

    /// A later volume names the first of its set, for the refusal of one alone and the search for the rest. Of a set
    /// with ten volumes or more, some programs number the first "1", and RAR "01".
    func testALaterVolumeNamesItsFirst() {
        for (later, firsts) in [
            ("book.part3.rar", ["book.part1.rar"]), ("Book.PART03.rar", ["Book.PART01.rar"]),
            ("book.part12.rar", ["book.part01.rar", "book.part1.rar"]), ("book.part2of3.rar", ["book.part1of3.rar"]),
            ("book.part2-1.rar", ["book.part1-1.rar"]), ("book.r07", ["book.rar"]), ("book.s00", ["book.rar"]),
        ] {
            XCTAssertEqual(RARVolumeNames.firstNames(ofSetWith: later), firsts, later)
        }
    }

    func testLaterVolumesChosenWithTheirFirstAreLeftToIt() {
        /// The sets among files named `names`, in `folder` unless they are paths.
        func sets(_ names: [String]) -> [String: [String]] {
            let urls = names.map { URL(fileURLWithPath: $0.hasPrefix("/") ? $0 : "/Users/reader/Books/" + $0) }
            return RARVolumeNames.laterVolumes(amongFiles: urls).reduce(into: [:]) { sets, set in
                sets[set.key.lastPathComponent] = set.value.map(\.lastPathComponent)
            }
        }
        // A later volume is in no set where its first volume was not chosen: it is refused in words.
        XCTAssertEqual(
            sets(["a.part3.rar", "a.part1.rar", "a.part2.rar", "b.rar", "b.r00", "b.r01", "c.part2.rar", "d.r00", "e.epub"]),
            ["a.part1.rar": ["a.part3.rar", "a.part2.rar"], "b.rar": ["b.r00", "b.r01"]])
        // One past a gap is of the set too, since the archive says whether it is read. Letter case tells no two apart.
        XCTAssertEqual(sets(["A.part1.rar", "a.PART3.rar", "A.part9.rar"]), ["A.part1.rar": ["a.PART3.rar", "A.part9.rar"]])
        XCTAssertEqual(sets(["a.part1of3.rar", "a.part2of3.rar", "a.part2.rar"]), ["a.part1of3.rar": ["a.part2of3.rar"]])
        XCTAssertEqual(sets(["a.rar", "a.part2.rar"]), [:], "a.rar has another naming, and never asks for it")
        // A first volume in another folder is no first volume of this one, but one folder may be spelled in two ways.
        XCTAssertEqual(sets(["/Users/reader/Other/a.part1.rar", "a.part2.rar"]), [:])
        XCTAssertEqual(sets(["/tmp/a.part1.rar", "/private/tmp/a.part2.rar"]), ["a.part1.rar": ["a.part2.rar"]])
        XCTAssertEqual(sets([]), [:])
    }

    /// The archive says which files it was read from. A file that follows by its name alone is none of them: one past the
    /// archive's end, one past a gap, and one of a naming the archive doesn't use.
    func testTheArchiveNamesTheFilesItWasReadFrom() throws {
        XCTAssertEqual(
            try RARSamples.open("solid_multivol.part01.rar").laterFiles.map(\.lastPathComponent),
            (2...6).map { "solid_multivol.part0\($0).rar" })
        XCTAssertEqual(try RARSamples.open("stored.rar").laterFiles, [])

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Three archives of one volume each, whose names make them look like a set.
        for number in 1...3 {
            try Data(noteArchive("tale \(number)")).write(to: folder.appendingPathComponent("Tales.part\(number).rar"))
        }
        XCTAssertEqual(try OwnArchives.open(at: folder.appendingPathComponent("Tales.part1.rar")).laterFiles, [])
        XCTAssertTrue(OwnArchives.standsAlone(at: folder.appendingPathComponent("Tales.part2.rar")))
        XCTAssertFalse(OwnArchives.standsAlone(at: try RARSamples.url("multivol.part2.rar")))
        XCTAssertFalse(OwnArchives.standsAlone(at: folder.appendingPathComponent("Tales.part4.rar")))
    }

    /// A later volume of RAR 3's newer naming that begins with a whole member is refused without its first, and not read
    /// as an archive that lacks what came before. RAR marks the first volume, by the flag 0x0100.
    func testALaterVolumeThatBeginsWithAMemberIsNoArchive() throws {
        /// A RAR 3 archive of one member, whose main header has `flags`.
        func volume(_ flags: UInt16) throws -> [UInt8] {
            var bytes = try RARSamples.bytes("ext_time_rar420.rar")
            // After the marker's 7 bytes: a checksum of 2, the type, the flags, the size, and 6 more bytes.
            (bytes[10], bytes[11]) = (UInt8(flags & 0xFF), UInt8(flags >> 8))
            let check = ArchiveCRC32.checksum(bytes[9..<20])
            (bytes[7], bytes[8]) = (UInt8(truncatingIfNeeded: check), UInt8(truncatingIfNeeded: check >> 8))
            return bytes
        }
        assertThrows(.missingVolume, try RARSamples.open(volumeBytes: [volume(0x0011)]))
        for whole: UInt16 in [0x0111, 0x0001, 0x0010] {
            XCTAssertEqual(try RARSamples.open(volumeBytes: [volume(whole)]).members.count, 1, "flags \(whole)")
        }
    }

    func testVolumesAreFoundBesideTheFirstByName() throws {
        let volumes = RARFileVolumes(first: try RARSamples.url("solid_multivol.part01.rar"))
        _ = try RARArchive(volumes: volumes)
        XCTAssertEqual(volumes.urls.map(\.lastPathComponent), (1...6).map { "solid_multivol.part0\($0).rar" })
        let old = RARFileVolumes(first: try RARSamples.url("stored_multivol_rar300.rar"))
        _ = try RARArchive(volumes: old)
        XCTAssertEqual(old.urls.map(\.pathExtension), ["rar", "r00", "r01", "r02"])
        // A single archive asks for no other file.
        let single = RARFileVolumes(first: try RARSamples.url("stored.rar"))
        _ = try RARArchive(volumes: single)
        XCTAssertEqual(single.urls.count, 1)
    }

    // MARK: - Open files

    /// How many file descriptors the process holds open.
    private func openDescriptorCount() -> Int {
        (0..<Int32(min(getdtablesize(), 4_096))).filter { fcntl($0, F_GETFD) != -1 }.count
    }

    func testAVolumeIsClosedOnceItsHeadersAndDataAreReadAndOpensAgain() throws {
        let before = openDescriptorCount()
        // Six volumes: only the one in use stays open, not all six.
        let archive = try RARSamples.open("solid_multivol.part01.rar")
        XCTAssertLessThanOrEqual(openDescriptorCount() - before, 1)
        _ = try RARSamples.contents(of: archive)
        XCTAssertLessThanOrEqual(openDescriptorCount() - before, 1)
        // A released volume reads again.
        let volume = try ArchiveFileVolume(url: RARSamples.url("stored.rar"))
        let first = try volume.bytes(at: 0, count: 7)
        volume.releaseHandle()
        XCTAssertFalse(volume.isOpen)
        XCTAssertEqual(try volume.bytes(at: 0, count: 7), first)
        XCTAssertTrue(volume.isOpen)
    }
}
