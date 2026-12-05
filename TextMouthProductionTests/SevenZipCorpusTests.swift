import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The 7z reader on real archives (FMT60): the samples of
/// `TestData/format-samples/7z` that 7-Zip wrote (libarchive's tests) and
/// that macOS's tar wrote. `SevenZipSamples.contents(of:)` unpacks every
/// file, which checks its bytes against the archive's own CRC32, and
/// compares each size with its header's, so every test here that unpacks
/// proves both; most also compare a known content.
final class SevenZipCorpusTests: XCTestCase {

    /// The sizes of the file members of the sample `name`, by member name.
    private func sizes(_ name: String, password: String? = nil) throws -> [String: Int] {
        try SevenZipSamples.contents(of: SevenZipSamples.open(name, password: password)).mapValues(\.count)
    }

    /// Checks that `work` throws `error`.
    private func assertThrows<Value>(
        _ error: SevenZipError, _ work: @autoclosure () throws -> Value, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try work(), file: file, line: line) { XCTAssertEqual($0 as? SevenZipError, error, file: file, line: line) }
    }

    // MARK: - Every Method, as macOS's tar Packs It

    func testTheSameFilesUnpackFromEveryMethod() throws {
        let lines = Array(String(repeating: "Line one\nLine two\n", count: 40).utf8)
        var packed: [String: [String: [UInt8]]] = [:]
        for method in ["copy", "deflate", "bzip2", "lzma1", "lzma2", "ppmd"] {
            let archive = try SevenZipSamples.open("tar-\(method).7z")
            // The folder sub is listed, and holds nothing to unpack.
            XCTAssertEqual(archive.members.filter(\.isDirectory).map(\.name), ["sub"], method)
            let contents = try SevenZipSamples.contents(of: archive)
            XCTAssertEqual(contents.mapValues(\.count), [
                "alpha.txt": 5_000, "beta.txt": 40_000, "empty.txt": 0, "sub/gamma.bin": 3_000, "sub/delta.txt": 720
            ], method)
            XCTAssertEqual(contents["sub/delta.txt"], lines, method)
            packed[method] = contents
        }
        // Each method gives the very bytes the stored archive holds.
        for (method, contents) in packed { XCTAssertEqual(contents, packed["copy"], method) }
    }

    // MARK: - Archives 7-Zip Wrote

    func testStoredAndCompressedArchives() throws {
        XCTAssertEqual(try sizes("libarchive-copy.7z"), ["file1": 60])
        XCTAssertEqual(try sizes("libarchive-copy_2.7z"), ["dir1/file1": 13, "file2": 26, "file3": 39, "file4": 52])
        for name in ["lzma1", "lzma2", "bzip2", "deflate"] {
            let contents = try SevenZipSamples.contents(of: SevenZipSamples.open("libarchive-\(name).7z"))
            XCTAssertEqual(contents.mapValues(\.count), ["file1": 2_844], name)
            XCTAssertEqual(contents["file1"].map { Array($0.prefix(8)) }, Array("The liba".utf8), name)
        }
        XCTAssertEqual(try sizes("libarchive-lzma1_2.7z"), ["dir1/file1": 13, "file2": 26, "file3": 39, "file4": 52])
        // Two folders in one archive, one packed with LZMA and one with LZMA2.
        XCTAssertEqual(try sizes("libarchive-lzma1_lzma2.7z").values.reduce(0, +), 260)
        XCTAssertEqual(try sizes("libarchive-ppmd.7z"), ["ppmd_test.txt": 102_400])
        XCTAssertEqual(try sizes("libarchive-packinfo_digests.7z").values.reduce(0, +), 8)
    }

    func testEmptyArchivesAndEmptyFiles() throws {
        XCTAssertTrue(try SevenZipSamples.open("libarchive-empty_archive.7z").members.isEmpty)
        XCTAssertEqual(try sizes("libarchive-empty_file.7z"), ["empty": 0])
    }

    func testEachFilterOverEachCoder() throws {
        // An x86 program through BCJ, and through BCJ2's four streams.
        for name in ["bcj_lzma1", "bcj_lzma2", "bcj_copy", "bcj2_lzma1_1", "bcj2_lzma2_2", "bcj2_copy_1", "bcj2_deflate", "bcj2_bzip2"] {
            let contents = try SevenZipSamples.contents(of: SevenZipSamples.open("libarchive-\(name).7z"))
            XCTAssertEqual(contents.count, 1, name)
            // Every one is an ELF program.
            XCTAssertEqual(contents.values.first.map { Array($0.prefix(4)) }, [0x7F, 0x45, 0x4C, 0x46], name)
        }
        // ARM and ARM64 programs.
        for name in ["lzma2_arm", "lzma2_arm64", "deflate_arm64"] {
            let contents = try SevenZipSamples.contents(of: SevenZipSamples.open("libarchive-\(name).7z"))
            XCTAssertEqual(contents.values.first.map { Array($0.prefix(4)) }, [0x7F, 0x45, 0x4C, 0x46], name)
        }
        // The delta filter at distances 1 and 4.
        XCTAssertEqual(try sizes("libarchive-delta_lzma1.7z").values.reduce(0, +), 27_627)
        XCTAssertEqual(try sizes("libarchive-delta4_lzma2.7z").values.reduce(0, +), 27_627)
    }

    func testASolidArchivesSecondFileIsReadPastTheFirst() throws {
        let archive = try SevenZipSamples.open("libarchive-extract_second.7z")
        XCTAssertEqual(archive.members.count, 2)
        var second: [UInt8] = []
        try archive.unpack(memberAt: 1) { second += $0 }
        XCTAssertEqual(Int64(second.count), archive.members[1].size)
        XCTAssertEqual(ArchiveCRC32.checksum(second[...]), archive.members[1].checksum)
        // And the first after it, from the folder's start.
        XCTAssertEqual(try sizes("libarchive-extract_second.7z").values.reduce(0, +), 65_559)
    }

    func testLinksAndWindowsAttributes() throws {
        let links = try SevenZipSamples.open("libarchive-symbolic_name.7z")
        XCTAssertEqual(links.members.map(\.name), ["file1", "symlinkfile"])
        XCTAssertEqual(links.members.map(\.isLink), [false, true])
        XCTAssertEqual(links.members.map(\.isFile), [true, false])
        let attributes = try SevenZipSamples.open("libarchive-win_attrib.7z")
        XCTAssertEqual(attributes.members.filter(\.isDirectory).map(\.name), ["hidden_dir", "readonly_dir", "regular_dir", "system_dir"])
        XCTAssertEqual(try SevenZipSamples.contents(of: attributes)["hidden_file.txt"], Array("hidden".utf8))
    }

    // MARK: - Passwords

    func testEncryptedFilesAndHeaders() throws {
        let password = "12345678"
        // Encrypted contents, with the names in the clear.
        let data = try SevenZipSamples.open("libarchive-encryption.7z", password: password)
        XCTAssertFalse(data.headersAreEncrypted)
        XCTAssertEqual(data.members.map(\.isEncrypted), [true])
        XCTAssertEqual(try SevenZipSamples.contents(of: data), ["bar.txt": Array("foo\n".utf8)])
        assertThrows(.passwordRequired, try sizes("libarchive-encryption.7z"))
        assertThrows(.wrongPasswordOrDamaged, try sizes("libarchive-encryption.7z", password: "1234567"))

        // Encrypted headers: nothing is listed without the password.
        assertThrows(.passwordRequired, try SevenZipSamples.open("libarchive-encryption_header.7z"))
        assertThrows(.wrongPasswordOrDamaged, try SevenZipSamples.open("libarchive-encryption_header.7z", password: "wrong"))
        let header = try SevenZipSamples.open("libarchive-encryption_header.7z", password: password)
        XCTAssertTrue(header.headersAreEncrypted)
        XCTAssertEqual(try SevenZipSamples.contents(of: header), ["bar.txt": Array("foo\n".utf8)])

        // One plain file and one encrypted: the plain one needs no password.
        let partly = try SevenZipSamples.open("libarchive-encryption_partially.7z")
        XCTAssertEqual(partly.members.map(\.isEncrypted), [false, true])
        var plain: [UInt8] = []
        try partly.unpack(memberAt: 0) { plain += $0 }
        XCTAssertEqual(plain, Array("foo\n".utf8))
        assertThrows(.passwordRequired, try partly.unpack(memberAt: 1) { _ in })
        XCTAssertEqual(try sizes("libarchive-encryption_partially.7z", password: password), ["bar_unencrypted.txt": 4, "bar_encrypted.txt": 4])
    }

    // MARK: - Zstandard, and What Is Not Read

    func testZstandardMembersDecodeAndFuzzedArchivesAreRefusedInWords() throws {
        // 7-Zip-zstd's method, 04 F7 11 01 (FMT62): four files, each a folder of its own, whose stream is an empty
        // frame, a skippable frame holding the next frame's size, and the file's frame.
        let archive = try SevenZipSamples.open("libarchive-zstd.7z")
        // Each file holds one more line than the one before: twelve a's, then twelve b's, and so on.
        let lines = ["a", "b", "c", "d"].map { String(repeating: $0, count: 12) + "\n" }
        let expected = (1...lines.count).map { Array(lines.prefix($0).joined().utf8) }
        XCTAssertEqual(archive.members.filter(\.isDirectory).map(\.name), ["dir1"])
        XCTAssertEqual(try SevenZipSamples.contents(of: archive),
                       Dictionary(uniqueKeysWithValues: zip(["dir1/file1", "file2", "file3", "file4"], expected)))
        // libarchive's fuzzing finds: refused, whatever the words.
        for name in ["libarchive-malformed.7z", "libarchive-malformed2.7z"] {
            XCTAssertThrowsError(try sizes(name), name) { XCTAssertTrue($0 is SevenZipError, "\($0)") }
        }
    }
}
