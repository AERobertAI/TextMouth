import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The tar reader's archives (FMT61): ustar, pax, GNU, and v7 headers, each
/// header's checksum, base-256 sizes, links, devices, FIFOs and sparse files
/// left out and reported, the archive's end, and the limits that refuse a
/// hostile archive before anything is allocated. The samples are Python's
/// tarfile's, and headers made by hand (`Scripts/make-tar-samples.py`).
final class TarArchiveTests: XCTestCase {

    // MARK: - Helpers

    /// The members of `archive` as "name kind size", one string each, so a
    /// mismatch shows the whole listing.
    private func listing(_ archive: TarArchive) -> [String] {
        archive.members.map { "\($0.name) \($0.kind) \($0.size)" }
    }

    /// The members `archive` left out, as "name kind".
    private func skipped(_ archive: TarArchive) -> [String] {
        archive.skipped.map { "\($0.name) \($0.kind)" }
    }

    // MARK: - Formats

    func testAUstarArchiveListsItsMembersAndLeavesOutDevicesAndFIFOs() throws {
        let archive = try TarSamples.open("ustar.tar")
        let deep = "Notices/" + String(repeating: "a-folder-named-at-length-for-the-ustar-prefix-", count: 2) + "/deep.txt"
        XCTAssertEqual(listing(archive), [
            "Notices/ directory 0", "Notices/first.txt file 40", "Notices/second.md file 37", "Notices/empty.txt file 0",
            "Notices/link-to-first link 0", "Notices/hard-first link 0", "\(deep) file 11"
        ])
        // Reported, never followed or unpacked.
        XCTAssertEqual(skipped(archive), ["Notices/pipe fifo", "Notices/tty device", "Notices/disk device"])
        XCTAssertEqual(archive.layout, .tar)
        XCTAssertNil(archive.compression)
        let contents = try TarSamples.contents(of: archive)
        XCTAssertEqual(contents["Notices/first.txt"], Array("The first book.\n\nIt has two paragraphs.\n".utf8))
        XCTAssertEqual(contents[deep], Array("Deep notice".utf8), "the prefix field continues the name")
        XCTAssertEqual(contents["Notices/empty.txt"], [])
        // A plain archive keeps no check of its members' bytes.
        XCTAssertTrue(archive.members.allSatisfy { $0.checksum == nil })
    }

    func testPaxRecordsNameAndSizeTheirMemberAndSparseFilesAreLeftOut() throws {
        let archive = try TarSamples.open("pax.tar")
        let wide = "Harbour/" + String(repeating: "Ünter dem Leuchtfeuer, ein Bericht des Hafenamts ", count: 3) + ".txt"
        // The global header names nothing; the path, linkpath, and size records name their member.
        XCTAssertEqual(listing(archive), ["\(wide) file 14", "Harbour/far-link link 0", "Harbour/sized.txt file 10"])
        XCTAssertEqual(skipped(archive), ["Harbour/sparse.bin sparse"])
        let contents = try TarSamples.contents(of: archive)
        XCTAssertEqual(contents[wide], Array("Long and wide.".utf8))
        XCTAssertEqual(contents["Harbour/sized.txt"], Array("Ten bytes.".utf8))
    }

    func testGNULongNamesAndTheOldSparseKind() throws {
        let archive = try TarSamples.open("gnu.tar")
        let long = "Ledger/" + String(repeating: "a-long-name-of-the-gnu-kind-", count: 5) + ".txt"
        XCTAssertEqual(listing(archive), ["\(long) file 9", "Ledger/long-link link 0", "Ledger/after.txt file 5"])
        // The old sparse member's map goes on in a block of its own, which is passed over with its bytes.
        XCTAssertEqual(skipped(archive), ["Ledger/sparse.img sparse"])
        let contents = try TarSamples.contents(of: archive)
        XCTAssertEqual(contents[long], Array("Long name".utf8))
        XCTAssertEqual(contents["Ledger/after.txt"], Array("After".utf8))
    }

    func testAV7HeaderAndAFolderByItsTrailingSlash() throws {
        let archive = try TarSamples.open("v7.tar")
        // The folder's size of 1 is no bytes of it: none follow a folder.
        XCTAssertEqual(listing(archive), ["v7dir/ directory 0", "v7dir/old.txt file 7"])
        XCTAssertEqual(try TarSamples.contents(of: archive)["v7dir/old.txt"], Array("Old one".utf8))
    }

    func testABase256SizeIsReadAsGNUTarWritesIt() throws {
        let archive = try TarSamples.open("base256.tar")
        XCTAssertEqual(listing(archive), ["big-size.txt file 5"])
        XCTAssertEqual(try TarSamples.contents(of: archive)["big-size.txt"], Array("HELLO".utf8))
        // A size past 8 GB, as a header alone: the archive is cut short, refused without allocating.
        let bytes = try TarSamples.bytes("base256.tar")
        let huge = try TarHeaderEdits.rewritingHeader(at: 0, of: bytes) { $0.replaceSubrange(124..<136, with: TarHeaderEdits.base256Field(9 << 30)) }
        assertTarError(.damaged(.truncated), try TarSamples.open(bytes: huge))
        // A negative base-256 number is no size.
        let negative = try TarHeaderEdits.rewritingHeader(at: 0, of: bytes) { $0.replaceSubrange(124..<125, with: [0xFF]) }
        assertTarError(.damaged(.header), try TarSamples.open(bytes: negative))
    }

    func testTheLastMemberOfANameIsTheOneListed() throws {
        let archive = try TarSamples.open("appended.tar")
        XCTAssertEqual(listing(archive), ["other.txt file 5", "notes.txt file 3"])
        XCTAssertEqual(try TarSamples.contents(of: archive)["notes.txt"], Array("new".utf8))
    }

    // MARK: - Checks and Ends

    func testEveryHeadersChecksumIsChecked() throws {
        var bytes = try TarSamples.bytes("ustar.tar")
        let second = try TarHeaderEdits.headerOffset(named: "Notices/first.txt", in: bytes)
        // A name changed and its checksum left as it was.
        bytes[second + 8] = UInt8(ascii: "F")
        assertTarError(.damaged(.header), try TarSamples.open(bytes: bytes))
        // A checksum that old writers took over signed bytes still matches:
        // the base-256 size field's 0x80 makes the two sums differ.
        var signed = try TarSamples.bytes("base256.tar")
        let sum = signed[0..<512].enumerated().reduce(0) { total, item in
            total + ((148..<156).contains(item.offset) ? 0x20 : Int(Int8(bitPattern: item.element)))
        }
        signed.replaceSubrange(148..<156, with: TarHeaderEdits.octal(Int64(sum), digits: 6) + [0, 0x20])
        XCTAssertEqual(listing(try TarSamples.open(bytes: signed)), ["big-size.txt file 5"])
    }

    func testAnArchiveEndsAtAZeroBlockOrAtTheEndOfItsBytesBetweenMembers() throws {
        // What follows the first zero block is not read: a second archive, or garbage.
        XCTAssertEqual(listing(try TarSamples.open("libarchive-test_read_format_tar_concatenated.tar")), ["file1 file 0"])
        var books = try TarSamples.bytes("v7.tar")
        books += Array("trailing garbage that is no header".utf8)
        XCTAssertEqual(listing(try TarSamples.open(bytes: books)).count, 2)
        // An archive with no end blocks ends where its bytes do, between members.
        let unended = Array(try TarSamples.bytes("v7.tar").prefix(3 * 512))
        XCTAssertEqual(listing(try TarSamples.open(bytes: unended)), ["v7dir/ directory 0", "v7dir/old.txt file 7"])
        // An empty archive: two zero blocks, or no bytes at all.
        XCTAssertTrue(try TarSamples.open(bytes: [UInt8](repeating: 0, count: 1024)).members.isEmpty)
        XCTAssertTrue(try TarSamples.open(bytes: []).members.isEmpty)
    }

    func testATruncatedMemberOrHeaderIsRefused() throws {
        let bytes = try TarSamples.bytes("ustar.tar")
        let first = try TarHeaderEdits.headerOffset(named: "Notices/first.txt", in: bytes)
        // Inside first.txt's 40 bytes, and inside the next header.
        assertTarError(.damaged(.truncated), try TarSamples.open(bytes: Array(bytes.prefix(first + 512 + 20))))
        assertTarError(.damaged(.truncated), try TarSamples.open(bytes: Array(bytes.prefix(first + 1024 + 100))))
    }

    func testAMemberItsFileLostOrChangedSinceItWasListedIsRefusedWhenUnpacked() throws {
        // A plain archive cut short after it was opened.
        let plain = try copyOfFormatSample("tar/ustar.tar")
        let archive = try TarArchive(fileAt: plain)
        let first = try TarHeaderEdits.headerOffset(named: "Notices/first.txt", in: TarSamples.bytes("ustar.tar"))
        let handle = try FileHandle(forWritingTo: plain)
        try handle.truncate(atOffset: UInt64(first + 512 + 10))
        try handle.close()
        let index = try XCTUnwrap(archive.members.firstIndex { $0.name == "Notices/first.txt" })
        assertTarError(.damaged(.truncated), try archive.unpack(memberAt: index, limit: .max) { _ in })
        // A compressed one whose bytes are another's of the same size: first.txt
        // no longer matches the CRC32 its listing took; second.md still does.
        let compressed = try copyOfFormatSample("tar/books.tar.gz")
        let books = try TarArchive(fileAt: compressed)
        try Data(try TarSamples.bytes("books-changed.tar.gz")).write(to: compressed)
        let changed = try XCTUnwrap(books.members.firstIndex { $0.name == "Books/first.txt" })
        assertTarError(.damaged(.changedMember), try books.unpack(memberAt: changed, limit: .max) { _ in })
        let sound = try XCTUnwrap(books.members.firstIndex { $0.name == "Books/second.md" })
        var second: [UInt8] = []
        try books.unpack(memberAt: sound, limit: .max) { second += $0 }
        XCTAssertEqual(second, Array("# The second book\n\nIt has a heading.\n".utf8))
    }

    // MARK: - Limits

    func testLimitsRefuseBeforeAnythingIsAllocated() throws {
        let bytes = try TarSamples.bytes("ustar.tar")
        // More members than the limits list: the members and those left out count.
        let three = ArchiveReaderLimits(memory: 1 << 20, members: 3, volumes: 1)
        assertTarError(.tooLarge(.count), try TarSamples.open(bytes: bytes, limits: three))
        // A size of nearly 8 GB with forty bytes behind it is never read, only refused.
        let first = try TarHeaderEdits.headerOffset(named: "Notices/first.txt", in: bytes)
        let lying = try TarHeaderEdits.rewritingHeader(at: first, of: bytes) { $0.replaceSubrange(124..<136, with: TarHeaderEdits.octalField(0o77777777777)) }
        assertTarError(.damaged(.truncated), try TarSamples.open(bytes: lying))
        // An extension past 2 MB is refused before its bytes are read.
        // (The first pax header is the global one, passed over unread; the second extends a member.)
        let pax = try TarSamples.bytes("pax.tar")
        let extended = try XCTUnwrap(TarHeaderEdits.headerOffsets(named: "././@PaxHeader", in: pax).dropFirst().first)
        let huge = try TarHeaderEdits.rewritingHeader(at: extended, of: pax) { $0.replaceSubrange(124..<136, with: TarHeaderEdits.octalField(Int64(TarArchive.largestExtendedHeader) + 1)) }
        assertTarError(.tooLarge(.header), try TarSamples.open(bytes: huge))
        // A member past what a reader takes from one entry.
        let archive = try TarSamples.open(bytes: bytes)
        let index = try XCTUnwrap(archive.members.firstIndex { $0.name == "Notices/first.txt" })
        assertTarError(.tooLarge(.member), try archive.unpack(memberAt: index, limit: 39) { _ in })
        // No member at an index no member has.
        assertTarError(.damaged(.header), try archive.unpack(memberAt: archive.members.count, limit: .max) { _ in })
    }

    func testTheNamesAnArchiveListsAreHeldToALimitTogether() throws {
        // Each name may be as long as an extended header (2 MB), and a
        // compressed archive's headers cost its file almost nothing: without
        // a limit on their sum, a small file lists names that fill the memory.
        let bytes = try TarSamples.bytes("ustar.tar")
        let archive = try TarSamples.open(bytes: bytes)
        // Every name counts: the members' and those of the members left out.
        let total = (archive.members.map(\.name) + archive.skipped.map(\.name)).reduce(0) { $0 + $1.utf8.count }
        XCTAssertEqual(listing(try TarSamples.open(bytes: bytes, nameLimit: total)), listing(archive))
        assertTarError(.tooLarge(.names), try TarSamples.open(bytes: bytes, nameLimit: total - 1))
        // A GNU long name counts as its header's name does: 151 bytes here.
        assertTarError(.tooLarge(.names), try TarSamples.open(bytes: TarSamples.bytes("gnu.tar"), nameLimit: 150))
        // In a compressed archive too.
        assertTarError(.tooLarge(.names), try TarSamples.open(bytes: TarSamples.bytes("books.tar.gz"), named: "books.tar.gz", nameLimit: 10))
        XCTAssertEqual(TarError.tooLarge(.names).errorDescription, "The file is too large for TextMouth to open.")
        XCTAssertEqual(TarError.tooLarge(.names).refusal, .tooLarge)
    }

    func testAMemberWithNoNameIsLeftOutWithTheBytesItsTypeHas() throws {
        // A folder's size is no bytes of it, with a name or without: the
        // first header here is the folder's, its name blanked and its size
        // made 1. Were that size taken for bytes, the next member's header
        // would be passed over as the folder's.
        let bytes = try TarSamples.bytes("ustar.tar")
        let nameless = try TarHeaderEdits.rewritingHeader(at: 0, of: bytes) { header in
            header.replaceSubrange(0..<100, with: [UInt8](repeating: 0, count: 100))
            header.replaceSubrange(124..<136, with: TarHeaderEdits.octalField(1))
        }
        let archive = try TarSamples.open(bytes: nameless)
        XCTAssertEqual(listing(archive).first, "Notices/first.txt file 40")
        XCTAssertEqual(skipped(archive).first, " other")
        XCTAssertEqual(try TarSamples.contents(of: archive)["Notices/first.txt"], Array("The first book.\n\nIt has two paragraphs.\n".utf8))
    }

    func testNamesComeAsWrittenForTheImportsContainedDestinationCheck() throws {
        let archive = try TarSamples.open("escape.tar")
        XCTAssertEqual(listing(archive), ["inside.txt file 6", "../escape.txt file 6"])
        let folder = URL(fileURLWithPath: "/Users/reader/Extraction", isDirectory: true)
        XCTAssertNil(ArchiveExtractor.containedDestination(of: "../escape.txt", in: folder))
        XCTAssertNotNil(ArchiveExtractor.containedDestination(of: "inside.txt", in: folder))
    }

    // MARK: - Telling and Naming

    func testOnlyAFilesFirstBytesSayItIsATarArchiveOrACompressedFile() throws {
        for name in ["ustar.tar", "pax.tar", "gnu.tar", "v7.tar", "harbour-notices.cbt", "books.tar.gz", "books.tar.bz2",
                     "books.tar.xz", "story.txt.gz", "libarchive-test_compat_zstd_1.tar.zst", "two-frames.tar.zst", "story.txt.zst"] {
            XCTAssertEqual(OwnArchives.kind(ofFileAt: try TarSamples.url(name)), .tar, name)
        }
        XCTAssertNil(OwnArchives.kind(ofFileAt: try formatSampleURL("cbz/harbour-notices.cbz")))
        XCTAssertNil(OwnArchives.kind(ofFileAt: URL(fileURLWithPath: "/Users/reader/no-such-file.tar")))
        // An empty archive's two zero blocks are a tar archive's start; one zero block is not.
        XCTAssertTrue(TarArchive.startsPlainArchive([UInt8](repeating: 0, count: 1024)))
        XCTAssertFalse(TarArchive.startsPlainArchive([UInt8](repeating: 0, count: 512)))
        XCTAssertFalse(TarArchive.startsPlainArchive(Array("plain text, no header".utf8)))
        // The names the library goes by.
        XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Users/reader/Notices.cbt")), .comic)
    }

    func testACompressedFileHoldsOneFileUnlessItsNameIsATarArchives() {
        XCTAssertEqual(TarArchive.singleFileName(of: "book.epub.gz"), "book.epub")
        XCTAssertEqual(TarArchive.singleFileName(of: "Notes.TXT.XZ"), "Notes.TXT")
        XCTAssertEqual(TarArchive.singleFileName(of: "story.bz2"), "story")
        XCTAssertEqual(TarArchive.singleFileName(of: "books.zip.gz"), "books.zip")
        // Zstandard's .zst too (FMT62).
        XCTAssertEqual(TarArchive.singleFileName(of: "Notes.txt.ZST"), "Notes.txt")
        for archive in ["books.tar.gz", "books.TAR.bz2", "books.tgz", "books.txz", "books.tbz2", "books.tar", "book.epub",
                        "books.tar.zst", "books.tzst"] {
            XCTAssertNil(TarArchive.singleFileName(of: archive), archive)
        }
        // Which an import unpacks as a collection, and which a batch unpacks as it finds them.
        for archive in ["books.tar", "books.tgz", "books.tar.gz", "books.tar.xz", "books.tbz", "books.zip.gz", "books.7z.bz2",
                        "books.tar.zst", "books.tzst", "books.zip.zst"] {
            XCTAssertTrue(ArchiveInspection.isArchive(named: archive), archive)
        }
        for single in ["book.epub.gz", "notes.txt.xz", "story.bz2", "book.epub", "notes.txt.zst"] {
            XCTAssertFalse(ArchiveInspection.isArchive(named: single), single)
        }
        XCTAssertEqual(ArchiveInspection.baseName(ofArchive: URL(fileURLWithPath: "/Users/reader/Talks.tar.zst")), "Talks")
        XCTAssertEqual(ArchiveInspection.baseName(ofArchive: URL(fileURLWithPath: "/Users/reader/Talks.tzst")), "Talks")
        XCTAssertTrue(ArchiveInspection.isArchiveOrCompressedFile(named: "book.epub.gz"))
        XCTAssertFalse(ArchiveInspection.isArchiveOrCompressedFile(named: "book.epub"))
        XCTAssertTrue(ArchiveInspection.holdsAudioOrArchive(atPath: "Talks/chapter.mp3.gz"))
    }

    // MARK: - Words

    func testEveryRefusalHasASentenceAndALogLineWithoutNames() {
        let refusals: [TarError] = [
            .damaged(.header), .damaged(.extendedHeader), .damaged(.truncated), .damaged(.changedMember), .damaged(.gzip),
            .damaged(.bzip2), .damaged(.xz), .damaged(.lzma2), .damaged(.xzCheck), .damaged(.zstandard), .damaged(.zstandardChecksum),
            .damaged(.truncatedStream), .unsupported(.method("SPARC")), .unsupported(.zstandard(.needsDictionary)),
            .unsupported(.zstandard(.oldFormat)), .tooLarge(.header), .tooLarge(.dictionary), .tooLarge(.stream)
        ]
        for refusal in refusals {
            XCTAssertFalse((refusal.errorDescription ?? "").isEmpty, "\(refusal)")
            XCTAssertTrue(refusal.logDescription.hasPrefix("tar or compressed file: "), "\(refusal)")
        }
        XCTAssertEqual(TarError.damaged(.truncated).errorDescription, "The tar archive is damaged or incomplete.")
        XCTAssertEqual(TarError.damaged(.gzip).errorDescription, "The compressed file is damaged or incomplete.")
        XCTAssertEqual(TarError.damaged(.zstandardChecksum).errorDescription, "The compressed file is damaged or incomplete.")
        XCTAssertEqual(TarError.unsupported(.method("SPARC")).errorDescription, "The file is compressed with SPARC, which TextMouth can't read.")
        XCTAssertEqual(TarError.unsupported(.zstandard(.needsDictionary)).errorDescription, ZstdWording.needsDictionary)
        XCTAssertEqual(TarError.unsupported(.zstandard(.oldFormat)).errorDescription, ZstdWording.oldFormat)
        XCTAssertEqual(TarError.tooLarge(.count).errorDescription, "The file is too large for TextMouth to open.")
        // What each comes to for an import.
        var expected = [OwnArchiveRefusal](repeating: .damaged, count: 12)
        expected += [.unsupported, .unsupported, .unsupported, .tooLarge, .tooLarge, .tooLarge]
        XCTAssertEqual(refusals.map(\.refusal), expected)
    }

    func testEachZstandardRefusalComesToATarErrorOfItsKind() {
        // As the xz reader takes the 7z stages' errors (FMT62): damage as a compressed file's, a cut as a stream
        // cut short, a window as a dictionary, and what only Zstandard refuses in its own words.
        let pairs: [(ZstdError, TarError)] = [
            (.notZstandard, .damaged(.zstandard)), (.damaged(.offset), .damaged(.zstandard)),
            (.damaged(.trailingData), .damaged(.zstandard)), (.checksumMismatch, .damaged(.zstandardChecksum)),
            (.truncated, .damaged(.truncatedStream)), (.needsDictionary, .unsupported(.zstandard(.needsDictionary))),
            (.oldFormat, .unsupported(.zstandard(.oldFormat))), (.tooLarge(.window), .tooLarge(.dictionary)),
            (.tooLarge(.output), .tooLarge(.stream))
        ]
        for (refusal, expected) in pairs {
            XCTAssertEqual(TarError(zstandard: refusal), expected, "\(refusal)")
        }
    }
}
