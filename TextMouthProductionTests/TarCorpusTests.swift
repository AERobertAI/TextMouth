import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// libarchive's own tar samples (FMT61; BSD-2-Clause, version 3.7.7), which
/// GNU tar, star, Solaris tar, Perl's Archive::Tar, plexus-archiver, zstd
/// (FMT62), and old writers made: every one is listed as its test
/// (`libarchive/test/*.c`) says, every file unpacked whole and checked
/// against the CRC32 Python's tarfile reads for it, and the one fuzzing find
/// refused. Gathered by `Scripts/make-tar-samples.py`.
final class TarCorpusTests: XCTestCase {

    /// One sample, and what it lists: each member as "name kind size", the
    /// members left out as "name kind", and each file's CRC32.
    private struct Expected {
        let name: String
        let members: [String]
        var skipped: [String] = []
        let checksums: [String: UInt32]
    }

    /// The six three-byte files libarchive compresses in each of gzip, bzip2, xz, and Zstandard.
    private static let sixFiles = ["f1 file 3", "f2 file 3", "f3 file 3", "d1/f1 file 3", "d1/f2 file 3", "d1/f3 file 3"]
    private static let sixChecksums: [String: UInt32] = [
        "f1": 0x9593_802C, "f2": 0xBEBE_D3EF, "f3": 0xA7A5_E2AE, "d1/f1": 0x9593_802C, "d1/f2": 0xBEBE_D3EF, "d1/f3": 0xA7A5_E2AE
    ]

    private static let samples: [Expected] = [
        Expected(name: "libarchive-test_compat_gtar_1.tar", members: [
            String(repeating: "1234567890", count: 20) + " file 0", String(repeating: "abcdefghij", count: 20) + " link 0"
        ], checksums: [:]),
        Expected(name: "libarchive-test_compat_gtar_2.tar", members: ["file_with_big_uid_gid file 119"],
                 checksums: ["file_with_big_uid_gid": 0x016F_C809]),
        // The hard link gives its file's size but no bytes: the end of the file follows it.
        Expected(name: "libarchive-test_compat_tar_hardlink_1.tar", members: ["xmcd-3.3.2/docs_d/READMf file 321", "xmcd-3.3.2/README link 0"],
                 checksums: ["xmcd-3.3.2/docs_d/READMf": 0xC53E_ECAC]),
        Expected(name: "libarchive-test_read_format_tar_empty_filename.tar", members: [], skipped: [" other"], checksums: [:]),
        Expected(name: "libarchive-test_compat_tar_directory_1.tar", members: ["directory1/ directory 0", "directory2/ directory 0"], checksums: [:]),
        Expected(name: "libarchive-test_compat_perl_archive_tar.tar", members: ["file1 file 5"], checksums: ["file1": 0x588A_A4AC]),
        Expected(name: "libarchive-test_compat_plexus_archiver_tar.tar", members: ["commons-logging-1.2/NOTICE.txt file 177"],
                 checksums: ["commons-logging-1.2/NOTICE.txt": 0x8D35_35F6]),
        Expected(name: "libarchive-test_read_format_tar_concatenated.tar", members: ["file1 file 0"], checksums: [:]),
        // Solaris's ACL records (type A) are left out; each names the member after it.
        Expected(name: "libarchive-test_compat_solaris_tar_acl.tar", members: [
            "file-with-posix-acls file 0", "dir-with-posix-acls/ directory 0", "file-with-nfsv4-acls file 0", "dir-with-nfsv4-acls/ directory 0"
        ], skipped: [
            "file-with-posix-acls other", "dir-with-posix-acls/ other", "file-with-nfsv4-acls other", "dir-with-nfsv4-acls/ other"
        ], checksums: [:]),
        Expected(name: "libarchive-test_compat_star_acl_posix1e.tar", members: ["file1 file 0", "file2 file 0", "dir1/ directory 0"], checksums: [:]),
        Expected(name: "libarchive-test_compat_gzip_1.tgz", members: sixFiles, checksums: sixChecksums),
        Expected(name: "libarchive-test_compat_gzip_2.tgz", members: sixFiles, checksums: sixChecksums),
        Expected(name: "libarchive-test_compat_bzip2_1.tbz", members: sixFiles, checksums: sixChecksums),
        Expected(name: "libarchive-test_compat_bzip2_2.tbz", members: sixFiles, checksums: sixChecksums),
        Expected(name: "libarchive-test_compat_xz_1.txz", members: sixFiles, checksums: sixChecksums),
        // Three frames, each with its checksum, and a skippable frame before the third (FMT62).
        Expected(name: "libarchive-test_compat_zstd_1.tar.zst", members: sixFiles, checksums: sixChecksums)
    ]

    func testEverySampleListsAndUnpacksAsItsTestSays() throws {
        for sample in Self.samples {
            let archive = try TarSamples.open(sample.name)
            XCTAssertEqual(archive.members.map { "\($0.name) \($0.kind) \($0.size)" }, sample.members, sample.name)
            XCTAssertEqual(archive.skipped.map { "\($0.name) \($0.kind)" }, sample.skipped, sample.name)
            let contents = try TarSamples.contents(of: archive)
            for (name, bytes) in contents where !bytes.isEmpty {
                XCTAssertEqual(ArchiveCRC32.checksum(bytes[...]), sample.checksums[name], "\(sample.name): \(name)")
            }
            XCTAssertEqual(Set(contents.filter { !$0.value.isEmpty }.keys), Set(sample.checksums.keys), sample.name)
        }
    }

    func testTheCompressedSamplesKeepTheirMembersChecksums() throws {
        for name in ["libarchive-test_compat_gzip_1.tgz", "libarchive-test_compat_bzip2_1.tbz", "libarchive-test_compat_xz_1.txz",
                     "libarchive-test_compat_zstd_1.tar.zst"] {
            let archive = try TarSamples.open(name)
            XCTAssertNotNil(archive.compression, name)
            XCTAssertTrue(archive.members.allSatisfy { $0.kind != .file || $0.checksum != nil }, name)
        }
    }

    func testAPaxSizeRecordThatIsNoSizeIsRefused() throws {
        // A fuzzing find: a pax size record of a large negative value.
        assertTarError(.damaged(.extendedHeader), try TarSamples.open("libarchive-test_read_format_tar_invalid_pax_size.tar"))
    }
}
