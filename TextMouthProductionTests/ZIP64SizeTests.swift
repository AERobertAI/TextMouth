import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The sizes a crafted ZIP64 archive declares (B61): an entry may say it holds
/// 2^63 bytes or more, which an `Int64` cannot count, and a package's entries
/// may say so many together that their sum passes what 64 bits hold. The
/// readers that ask an archive for its sizes (the DAISY provider, and with it
/// the BARD braille and eBraille readers) must refuse such a book, never trap;
/// so must the reads ZIPFoundation 0.9.20 would trap on (`ArchiveEntryReader`,
/// `KFXPackage`), and the password-protected ZIP reader's map of its entries.
/// ZIPFoundation 0.9.21 (B65) guards the rest itself, in its own listing and
/// in `Archive.remove`, and the tests of "ZIPFoundation Refuses What It Cannot
/// Read" call it directly, with no guard of TextMouth's in front, to prove it.
///
/// A test whose code under test would trap if it were broken (a conversion or
/// a sum of sizes that overflows) calls `TestMachine.skipUnlessGitHubRunner`
/// first, so it runs only on GitHub, where a trap is a failed run; the rest
/// run everywhere. Each archive is made in the temporary folder and holds ten
/// bytes of invented data: only its recorded sizes are huge.
final class ZIP64SizeTests: XCTestCase {

    /// The path of the one file the archives hold.
    private let member = "Harbor/notice.xhtml"
    /// A second file, for the tests of sums.
    private let other = "Harbor/second.xhtml"

    // MARK: - Helpers

    /// An archive of `entries` (by default `member` and `other`, ten bytes
    /// each), stored or compressed by `method`, whose central directory
    /// declares the ZIP64 sizes `sizes` (uncompressed) and `compressed` give
    /// (path → size) for the files they name, and the local header offsets
    /// and data descriptors `offsets` and `dataDescriptors` name. It is
    /// removed after the test.
    private func craftedArchive(
        of entries: [TestZIPEntry]? = nil,
        declaring sizes: [String: UInt64] = [:],
        compressed: [String: UInt64] = [:],
        offsets: [String: UInt64] = [:],
        dataDescriptors: Set<String> = [],
        method: CompressionMethod = .none
    ) throws -> URL {
        let zip = try makeTemporaryZip(
            prefix: "ZIP64SizeTests",
            orderedEntries: entries ?? [member, other].map { TestZIPEntry($0, Data(count: 10)) },
            compressionMethod: method
        )
        addTeardownBlock { try? FileManager.default.removeItem(at: zip) }
        try setRecordedZIP64Values(sizes: sizes, compressed: compressed, offsets: offsets, dataDescriptors: dataDescriptors, in: zip)
        return zip
    }

    /// A provider of an archive holding `member` and `other`, ten bytes each,
    /// stored or compressed by `method`, whose central directory declares the
    /// ZIP64 sizes `sizes` and `compressed` give for the files they name.
    private func archiveProvider(
        declaring sizes: [String: UInt64],
        compressed: [String: UInt64] = [:],
        method: CompressionMethod = .none
    ) throws -> ArchiveFileProvider {
        let zip = try craftedArchive(declaring: sizes, compressed: compressed, method: method)
        return ArchiveFileProvider(archive: try Archive(url: zip, accessMode: .read))
    }

    /// A temporary path for an archive or a copy, removed after the test.
    private func temporaryFile(_ suffix: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ZIP64SizeTests-\(UUID().uuidString).\(suffix)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Checks that reading and copying `member` from `provider` are both
    /// refused as a damaged file for `reason`, in the sentence a damaged file
    /// of a book gets, that the refused copy leaves nothing behind, and that
    /// `other`, the file beside it, still reads.
    /// - Parameter copyReason: Why the copy is refused, when that is another
    ///   reason: a copy is held to no limit for its kind of file (B190).
    private func assertMemberRefusedAsDamaged(
        in provider: ArchiveFileProvider,
        for reason: String,
        copiedFor copyReason: String? = nil,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try provider.readFile(at: member), label, file: file, line: line) { error in
            guard case let .malformedXML(path, why)? = error as? DAISYParserError else {
                return XCTFail("Expected a damaged file, got \(error) (\(label))", file: file, line: line)
            }
            XCTAssertEqual(path, member, label, file: file, line: line)
            XCTAssertEqual(why, reason, label, file: file, line: line)
        }
        let copy = temporaryFile("xhtml")
        XCTAssertThrowsError(try provider.copyFile(at: member, to: copy), label, file: file, line: line) { error in
            // The sentence of a damaged file of a book, as a read of it gives.
            XCTAssertEqual(
                error.localizedDescription,
                DAISYParserError.malformedXML(file: member, reason: copyReason ?? reason).localizedDescription,
                label, file: file, line: line
            )
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "the refused copy left a file (\(label))", file: file, line: line)
        XCTAssertEqual(try provider.readFile(at: other), Data(count: 10), "the file beside it still reads (\(label))", file: file, line: line)
    }

    /// A provider that knows only the sizes it is given, as a folder or an
    /// archive does, for the tests of sums.
    private struct SizedProvider: DAISYFileProvider {
        /// Each path's size.
        let sizes: [String: Int64]
        func listFiles() -> [String] { Array(sizes.keys) }
        func readFile(at path: String) throws -> Data { throw DAISYParserError.missingContent(path) }
        func byteCount(of path: String) -> Int64? { sizes[path] }
    }

    // MARK: - Making the ZIP64 Fixtures

    /// The last header lacks one byte of its fixed fields, name, extra
    /// field, or comment. It may never borrow that byte from the end record.
    func testShortDirectoryHeadersAreRefusedWithoutRewritingTheArchive() throws {
        try TestMachine.skipUnlessGitHubRunner("A slice past a short header could trap the host")
        let zip = temporaryFile("zip")
        for lengthField in [0, 28, 30, 32] {
            // Zero selects a short fixed header. Otherwise record a length
            // of one at the chosen offset and leave out the byte it promises.
            let count = lengthField == 0 ? 45 : 46
            let header = ZIPHeaderKind.central.signature + (4..<count).map { UInt8($0 == lengthField ? 1 : 0) }
            let size = try XCTUnwrap(UInt8(exactly: header.count))
            let end: [UInt8] = [0x50, 0x4B, 5, 6, 0, 0, 0, 0, 1, 0, 1, 0, size, 0, 0, 0, 0, 0, 0, 0, 0, 0]
            let original = Data(header + end)
            try original.write(to: zip)
            XCTAssertThrowsError(try setRecordedZIP64Values(in: zip), "field \(lengthField)") {
                XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadCorruptFile)
            }
            XCTAssertEqual(try Data(contentsOf: zip), original)
        }
    }

    /// The two sizes and their four-byte prefix may fill the last 20
    /// bytes of the extra field exactly. One more would wrap its length.
    func testZIP64ExtraFieldMustFitInTheRecordedLength() throws {
        let space = Int(UInt16.max) - 20
        for count in [space, space + 1] {
            let zip = try craftedArchive(of: [TestZIPEntry(member, Data())])
            try rewriteNames(in: zip) { name in
                StoredZIPName(bytes: Array(name.utf8), extra: Array(repeating: 0, count: count))
            }
            let original = try Data(contentsOf: zip)
            if count == space {
                try setRecordedZIP64Values(sizes: [member: 10], in: zip)
                XCTAssertEqual(try Data(contentsOf: zip).count, original.count + 20)
                // The recorded length must still lead to the end record.
                XCTAssertNoThrow(try setRecordedZIP64Values(in: zip))
            } else {
                XCTAssertThrowsError(try setRecordedZIP64Values(sizes: [member: 10], in: zip)) {
                    XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadCorruptFile)
                }
                XCTAssertEqual(try Data(contentsOf: zip), original)
            }
        }
    }

    // MARK: - The Size of One Entry

    /// A size of 2^63 bytes or more, which an `Int64` cannot hold, is counted
    /// as the most an `Int64` holds, which no limit allows; it never traps
    /// (`Int64(_:)` did). A size an `Int64` holds is exact.
    func testASizeBeyondWhatAnInt64HoldsIsCountedAsItsMostAndNeverTraps() throws {
        try TestMachine.skipUnlessGitHubRunner("A conversion that traps on 2^63 would end the host")
        for declared: UInt64 in [1 << 63, (1 << 63) + 12_345, .max] {
            let provider = try archiveProvider(declaring: [member: declared])
            XCTAssertEqual(provider.byteCount(of: member), Int64.max, "a size of \(declared)")
            XCTAssertEqual(provider.byteCount(of: other), 10, "the file beside it")
        }
        let largest = try archiveProvider(declaring: [member: UInt64(Int64.max)])
        XCTAssertEqual(largest.byteCount(of: member), Int64.max, "the most an Int64 holds is held exactly")
    }

    /// A ZIP64 size an `Int64` holds is read as it was written, so a book
    /// whose sizes are large and honest is still counted right.
    func testAZIP64SizeThatAnInt64HoldsIsCountedExactly() throws {
        let provider = try archiveProvider(declaring: [member: 1 << 62, other: 5_000_000_000])
        XCTAssertEqual(provider.byteCount(of: member), 1 << 62)
        XCTAssertEqual(provider.byteCount(of: other), 5_000_000_000)
    }

    /// A file declaring more than an `Int64` holds is refused when it is read
    /// or copied, in the sentence a damaged file gets: named, with the limit it
    /// passes when it is read, and nothing is left behind by the copy.
    func testAFileDeclaringMoreThanAnInt64HoldsIsRefusedAsDamaged() throws {
        try TestMachine.skipUnlessGitHubRunner("An unchecked size conversion during the read or copy would trap the host")
        let provider = try archiveProvider(declaring: [member: 1 << 63])
        let reason = ArchiveEntryOverflow.pastLimit(path: member, limit: ArchiveEntryLimits.standard.text).reason
        assertMemberRefusedAsDamaged(
            in: provider, for: reason, copiedFor: "its data could not be read", "an uncompressed size of 2^63"
        )
    }

    // MARK: - Sizes ZIPFoundation Cannot Read

    /// A compressed file whose archive records a compressed size of 2^63 or
    /// more, and its true size uncompressed, passes every limit, which count
    /// the uncompressed size; ZIPFoundation 0.9.20 traps on such a file when
    /// it reads it (`Int64(size)` behind a guard that never refuses). It is
    /// refused before the read, in the sentence a damaged file gets
    /// (`ArchiveEntry.recordsSizePastInt64`), and the file beside it still reads.
    func testACompressedSizeBeyondWhatAnInt64HoldsIsRefusedAsDamagedNeverTrapped() throws {
        try TestMachine.skipUnlessGitHubRunner("ZIPFoundation's read of such a size would trap the host")
        for declared: UInt64 in [1 << 63, .max] {
            let provider = try archiveProvider(declaring: [:], compressed: [member: declared], method: .deflate)
            assertMemberRefusedAsDamaged(
                in: provider, for: "its compressed data could not be decoded", "a compressed size of \(declared)"
            )
        }
    }

    /// A Kindle set's member that records a compressed size of 2^63 or more
    /// is not looked into, as a member that does not inflate is not: the
    /// set's kind and its containers are read without a trap, and the member
    /// counts as no container. The same member with its true sizes is one.
    func testAKindleSetMemberRecordingACompressedSizeBeyondAnInt64IsNotLookedInto() throws {
        try TestMachine.skipUnlessGitHubRunner("ZIPFoundation's read of such a size would trap the host")
        // A version 1 container's signature, then invented bytes.
        let container = [TestZIPEntry("book.kfx", Data(KFXSignature.containerMagic + [1, 0, 0, 0, 0, 0, 0, 0]))]
        let honest = try craftedArchive(of: container, method: .deflate)
        XCTAssertEqual(try KFXPackage.kind(ofArchiveAt: honest), .containers, "the member with its true sizes is a container")

        let crafted = try craftedArchive(of: container, compressed: ["book.kfx": 1 << 63], method: .deflate)
        XCTAssertEqual(try KFXPackage.kind(ofArchiveAt: crafted), .other)
        XCTAssertEqual(try KFXPackage.containers(inArchiveAt: crafted).count, 0)
    }

    // MARK: - ZIPFoundation Refuses What It Cannot Read (B65)

    /// The values a crafted ZIP64 record can hold that no `Int64` holds, and
    /// the one it holds exactly: ZIPFoundation 0.9.20 trapped on each of the
    /// first three (`off_t(x)` or `Int64(x)` behind a guard that compared
    /// with `UInt64.max`).
    private static let valuesPastAnInt64: [UInt64] = [1 << 63, (1 << 63) + 12_345, .max]

    /// A member whose local header the central directory puts at 2^63 or
    /// more cannot be read, so the archive's listing ends before it, never
    /// trapping (`Data.readStruct`'s `off_t(offset)` did). Every import of a
    /// ZIP lists it (`IndexedArchive`, `PackageGuard`, `for entry in archive`);
    /// the member before it is still listed, and one at an offset an
    /// `Int64` holds but the file does not reaches is not listed either.
    func testAnEntryStartingAt2To63OrMoreEndsTheListingNeverTraps() throws {
        try TestMachine.skipUnlessGitHubRunner("ZIPFoundation 0.9.20 traps on such an offset")
        for offset in Self.valuesPastAnInt64 + [UInt64(Int64.max)] {
            let zip = try craftedArchive(offsets: [other: offset])
            let archive = try Archive(url: zip, accessMode: .read)
            XCTAssertEqual(archive.map(\.path), [member], "an offset of \(offset)")
            XCTAssertEqual(IndexedArchive(archive).entries.map(\.path), [member], "the index, for an offset of \(offset)")
        }
    }

    /// An offset an `Int64` holds, as an honest ZIP64 archive records one,
    /// still lists both members: the guard refuses only what cannot be read.
    func testAnOffsetThatAnInt64HoldsAndTheFileReachesStillLists() throws {
        // The first member starts at 0, which ZIP64 may record as an 8-byte field.
        let zip = try craftedArchive(offsets: [member: 0])
        let archive = try Archive(url: zip, accessMode: .read)
        XCTAssertEqual(archive.map(\.path), [member, other])
    }

    /// A member that says a data descriptor follows its data, whose recorded
    /// size puts the descriptor's place past what 64 bits hold or what an
    /// `Int64` holds, is listed without a descriptor, never a trap: the place
    /// is the entry's offset plus its header plus its size, and `+` overflowed
    /// (a sum) or `off_t(x)` trapped (a position).
    func testADataDescriptorPlacedPast2To63IsLeftOutNeverTraps() throws {
        try TestMachine.skipUnlessGitHubRunner("ZIPFoundation 0.9.20 traps on such a position")
        for size in Self.valuesPastAnInt64 {
            let zip = try craftedArchive(compressed: [member: size], dataDescriptors: [member])
            let archive = try Archive(url: zip, accessMode: .read)
            XCTAssertEqual(archive.map(\.path), [member, other], "a compressed size of \(size)")
        }
    }

    /// `Archive.remove` (which Edit Book Info's save into an EPUB ends in)
    /// copies each member it keeps by its recorded size: one recording 2^63
    /// bytes or more is refused with ZIPFoundation's own error, never a trap
    /// (`Int64(localSize)` did), and the archive stays as it was. The test
    /// calls it with no guard of TextMouth's in front: `EPUBParser`'s refusal
    /// of such a book is tried in `EPUBMetadataKeptBytesTests`.
    func testRemovingAnEntryFromAnArchiveHoldingASizeBeyondAnInt64IsRefusedNeverTrapped() throws {
        try TestMachine.skipUnlessGitHubRunner("ZIPFoundation 0.9.20 traps on such a size")
        for size in Self.valuesPastAnInt64 {
            let zip = try craftedArchive(compressed: [other: size], method: .deflate)
            let bytesBefore = try Data(contentsOf: zip)
            let archive = try Archive(url: zip, accessMode: .update)
            let kept = try XCTUnwrap(archive[member], "the member to remove")

            XCTAssertThrowsError(try archive.remove(kept), "a compressed size of \(size)") {
                XCTAssertEqual($0 as? Archive.ArchiveError, .invalidLocalHeaderSize, "\($0)")
            }
            XCTAssertEqual(try Data(contentsOf: zip), bytesBefore, "the refused removal left the archive as it was (\(size))")
        }
    }

    // MARK: - The Decryptor's Map of Its Entries

    /// The file limit is checked before a read. One byte past it was
    /// reported as damage even though the reader had looked at no data.
    func testProtectedBookLargerThanTheMemoryLimitIsNotDamage() throws {
        XCTAssertEqual(ZipDecryptor.largestArchive, 512_000_000)
        let file = try makeSandboxDirectory("ProtectedSize").appendingPathComponent("Large.cbz")
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        // A sparse file occupies no book's worth of disk or memory.
        try handle.truncate(atOffset: 512_000_001)
        try handle.close()
        XCTAssertThrowsError(try ZipDecryptor.decrypt(archiveAt: file, password: Secret("unused"))) {
            XCTAssertEqual($0 as? ZipDecryptor.Failure, .tooLarge)
        }
    }

    /// The other size check is on the contents. A tiny test ZIP with
    /// an oversized declared entry reaches the same refusal in the app,
    /// before it needs a password. The reader and import use these words.
    func testProtectedBookWithOversizedContentsSaysWhyAndStaysLocked() throws {
        let file = try craftedArchive(declaring: [member: 512_000_001])
        try markEncrypted([member], in: file)
        let before = try Data(contentsOf: file)
        XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: file, format: .epub, password: Secret("unused"))) {
            let failure = $0 as? UnlockFailure
            XCTAssertEqual(failure, .tooLarge)
            XCTAssertEqual(failure?.words, "The file is too large for TextMouth to open.")
        }
        XCTAssertFalse(UnlockedSources.isUnlocked(file))
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    /// A password-protected archive's entry whose ZIP64 compressed size or
    /// offset puts its end past what 64 bits hold is damage, found before
    /// anything is decrypted, never a trap: the decryptor adds each entry's
    /// offset, its 30-byte header, and its compressed size to find where the
    /// next may start, and `30 + size` trapped for a size within 30 of
    /// 2^64.
    func testAnEntryEndingPastWhat64BitsHoldIsDamageToTheDecryptor() throws {
        try TestMachine.skipUnlessGitHubRunner("A sum of sizes that overflows would trap the host")
        /// A protected, stored entry ten bytes long, at `offset`, recording
        /// `compressed` bytes of data.
        func entry(offset: UInt64 = 0, compressed: UInt64) -> ZipDirectoryRecord {
            ZipDirectoryRecord(
                name: member, versionMadeBy: 45, modTime: 0, modDate: 0, externalAttributes: 0, flags: 1, method: 0, checksum: 0,
                compressedSize: compressed, uncompressedSize: 10, localHeaderOffset: offset, extra: Data()
            )
        }
        let cases: [(ZipDirectoryRecord, String)] = [
            (entry(compressed: .max), "a compressed size of 2^64 - 1"),
            (entry(compressed: .max - 29), "a compressed size that reaches 2^64 with its header"),
            (entry(offset: .max - 10, compressed: 10), "an offset 10 bytes short of 2^64"),
        ]
        for (record, label) in cases {
            XCTAssertThrowsError(try ZipDecryptor.decrypt(archive: Data(), records: [record], password: Secret("x")), label) {
                XCTAssertEqual($0 as? ZipDecryptor.Failure, .damaged, label)
            }
        }
    }

    // MARK: - The Sum of Many

    /// The sizes of the files asked for are added, a file whose size is not
    /// known counting nothing.
    func testTheTotalAddsTheKnownSizes() {
        let provider = SizedProvider(sizes: ["a.brf": 1_000, "b.brf": 2_500])
        XCTAssertEqual(provider.totalByteCount(of: ["a.brf", "b.brf"]), 3_500)
        XCTAssertEqual(provider.totalByteCount(of: ["a.brf", "missing.brf", "b.brf"]), 3_500)
        XCTAssertEqual(provider.totalByteCount(of: []), 0)
    }

    /// Sizes that together pass what 64 bits hold give the most an `Int64`
    /// holds, never a trap and never a negative or small number that a limit
    /// would let through.
    func testATotalPastWhatAnInt64HoldsIsItsMostAndNeverTraps() throws {
        try TestMachine.skipUnlessGitHubRunner("A sum that overflows would trap the host")
        let provider = SizedProvider(sizes: ["a": 1 << 62, "b": 1 << 62, "c": .max, "d": 1])
        XCTAssertEqual(provider.totalByteCount(of: ["a", "b"]), Int64.max, "two sizes of 2^62 add to 2^63")
        XCTAssertEqual(provider.totalByteCount(of: ["c", "d"]), Int64.max)
        XCTAssertEqual(provider.totalByteCount(of: ["a", "b", "c", "d", "a", "b"]), Int64.max)
        XCTAssertEqual(provider.totalByteCount(of: ["a", "d"]), (1 << 62) + 1, "a sum an Int64 holds is exact")
    }
}
