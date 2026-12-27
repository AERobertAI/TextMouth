import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthExport
@testable import TextMouthParsers

/// Writing Book Settings' details into an EPUB file with the writer that keeps
/// the package's bytes (FR90, `EPUBPackageWriter.keepingBytes`), on a whole
/// file: `mimetype` stays first and stored, every entry but the package
/// document keeps its bytes and its place, the package document changes only
/// in the values typed, and a write that fails leaves the file as it was.
/// The iPhone's unit bundle shares this file, since this is the writer the
/// iPhone uses. What the two writers share, the ZIP step, is tried with each
/// writer the platform has (`writers`).
final class EPUBMetadataKeptBytesTests: XCTestCase {
    /// The Alice fixture's package document, by its path in the archive.
    private static let alicePackagePath = "OEBPS/content.opf"

    /// The writers this platform has: the one that keeps the package's
    /// bytes, and on the Mac the one that rebuilds it from Foundation's tree.
    private static var writers: [EPUBPackageWriter] {
#if os(macOS)
        [.keepingBytes, .rebuildingTree]
#else
        [.keepingBytes]
#endif
    }

    // MARK: - Helpers

    /// The container of an EPUB made here, whose package document is
    /// `OPS/package.opf`.
    private static let container = """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="OPS/package.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """

    /// One entry of a ZIP archive: where it is, how it is stored, and what
    /// it holds.
    private struct Member: Equatable {
        let path: String
        let isCompressed: Bool
        let checksum: UInt32
        let compressedSize: UInt64
        let data: Data
    }

    /// The entries of the archive at `url`, in the archive's order.
    private func members(of url: URL) throws -> [Member] {
        let archive = try Archive(url: url, accessMode: .read)
        return try archive.map { entry in
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            return Member(
                path: entry.path, isCompressed: entry.isCompressed, checksum: entry.checksum,
                compressedSize: entry.compressedSize, data: data
            )
        }
    }

    /// A new folder for one test's files, removed when the test ends.
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KeptBytes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A copy of the Alice EPUB, alone in a folder of its own.
    private func makeAliceCopy() throws -> URL {
        let copy = try makeFolder().appendingPathComponent("alice.epub")
        try FileManager.default.copyItem(at: requireFile("alice.epub"), to: copy)
        return copy
    }

    /// An EPUB, alone in a folder of its own, whose package document is
    /// `package`: `mimetype` first and stored, then the container, the
    /// package document (deflated, or stored when `packageMethod` says so),
    /// and a chapter at each of `chapters` (one by default), each deflated.
    private func makeEPUB(
        package: String, packageMethod: CompressionMethod = .deflate, chapters: [String] = ["OPS/nav.xhtml"]
    ) throws -> URL {
        let url = try makeFolder().appendingPathComponent("book.epub")
        let archive = try Archive(url: url, accessMode: .create)
        let chapter = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h1>One</h1><p>The kiln was lit at dawn.</p></body></html>"
        var entries: [(path: String, text: String, method: CompressionMethod)] = [
            ("mimetype", "application/epub+zip", .none),
            ("META-INF/container.xml", Self.container, .deflate),
            ("OPS/package.opf", package, packageMethod),
        ]
        entries += chapters.map { (path: $0, text: chapter, method: CompressionMethod.deflate) }
        for entry in entries {
            let data = Data(entry.text.utf8)
            try archive.addEntry(
                with: entry.path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: entry.method
            ) { position, size in
                data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
            }
        }
        return url
    }

    // MARK: - A Write That Succeeds

    /// On a real EPUB, the package document is the only entry that changes,
    /// and it changes only in the title typed: `mimetype` is still first and
    /// stored, every other entry has its bytes, its checksum, its compressed
    /// size, and its place, and the package document is deflated as it was.
    func testOnlyTheTitleInThePackageDocumentChanges() throws {
        let file = try makeAliceCopy()
        let before = try members(of: file)
        var metadata = try EPUBParser.readMetadata(url: file)
        metadata.title = "Alice & the \"Looking-Glass\" <Annotated>"

        let hash = try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes)

        let after = try members(of: file)
        let first = try XCTUnwrap(after.first)
        XCTAssertEqual(first.path, "mimetype")
        XCTAssertFalse(first.isCompressed, "mimetype must stay stored")
        XCTAssertEqual(first.data, Data("application/epub+zip".utf8))

        func others(_ members: [Member]) -> [Member] { members.filter { $0.path != Self.alicePackagePath } }
        XCTAssertEqual(others(after), others(before), "an entry other than the package document changed")
        XCTAssertEqual(after.count, before.count)

        let oldPackage = try XCTUnwrap(before.first { $0.path == Self.alicePackagePath })
        let newPackage = try XCTUnwrap(after.first { $0.path == Self.alicePackagePath })
        XCTAssertEqual(newPackage.isCompressed, oldPackage.isCompressed)
        let oldText = try XCTUnwrap(String(data: oldPackage.data, encoding: .utf8))
        XCTAssertEqual(oldText.components(separatedBy: ">Alice's Adventures in Wonderland<").count, 2)
        XCTAssertEqual(
            String(data: newPackage.data, encoding: .utf8),
            oldText.replacingOccurrences(
                of: ">Alice's Adventures in Wonderland<", with: ">Alice &amp; the \"Looking-Glass\" &lt;Annotated&gt;<"
            )
        )

        XCTAssertEqual(hash, try ContentChecksum.md5Hash(of: file))
        XCTAssertEqual(try EPUBParser.readMetadata(url: file).title, "Alice & the \"Looking-Glass\" <Annotated>")
        XCTAssertEqual(namesOfFiles(in: file.deletingLastPathComponent()), ["alice.epub"], "the prepared copy was left behind")
    }

    /// A publisher the book lacks is added to the package document, and the
    /// rest of the file is kept, in an EPUB 3 made here.
    func testAnAddedPublisherKeepsTheRestOfAnEPUB3() throws {
        let file = try makeEPUB(package: EPUBPackageEditorTests.epub3)
        let before = try members(of: file)
        var metadata = try EPUBParser.readMetadata(url: file)
        XCTAssertEqual(metadata.author, "Oskar Lindqvist")
        metadata.publisher = "Kvarn & Co"

        _ = try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes)

        let after = try members(of: file)
        XCTAssertEqual(after.map(\.path), ["mimetype", "META-INF/container.xml", "OPS/nav.xhtml", "OPS/package.opf"])
        XCTAssertEqual(after.first?.isCompressed, false)
        XCTAssertEqual(Array(after.prefix(3)), before.filter { $0.path != "OPS/package.opf" })
        XCTAssertEqual(after.last?.isCompressed, true, "the package document was deflated, and stays so")
        XCTAssertEqual(
            after.last.flatMap { String(data: $0.data, encoding: .utf8) },
            EPUBPackageEditorTests.epub3.replacingOccurrences(
                of: "</meta>\n  </metadata>", with: "</meta>\n    <dc:publisher>Kvarn &amp; Co</dc:publisher>\n  </metadata>"
            )
        )
        let read = try EPUBParser.readMetadata(url: file)
        XCTAssertEqual(read.publisher, "Kvarn & Co")
        XCTAssertEqual(read.author, "Oskar Lindqvist")
    }

    /// A save that changes nothing in the package document does not rewrite
    /// the file at all, and returns the hash the file has.
    func testASaveThatChangesNothingLeavesTheFileUntouched() throws {
        let file = try makeAliceCopy()
        let bytesBefore = try Data(contentsOf: file)

        let hash = try EPUBParser.writeMetadata(try EPUBParser.readMetadata(url: file), to: file, packageWriter: .keepingBytes)

        XCTAssertEqual(try Data(contentsOf: file), bytesBefore)
        XCTAssertEqual(hash, try ContentChecksum.md5Hash(of: file))
    }

    /// Each writer leaves `mimetype` first and stored and every entry but
    /// the package document with its bytes, its checksum, its compressed
    /// size, and its place, and writes the package document last, deflated
    /// when the book's maker deflated it and stored when they stored it. (It
    /// was always stored before FR90.)
    func testEachWriterKeepsTheOtherEntriesAndHowThePackageWasStored() throws {
        for writer in Self.writers {
            for method in [CompressionMethod.deflate, .none] {
                let file = try makeEPUB(package: EPUBPackageEditorTests.epub3, packageMethod: method)
                let before = try members(of: file)
                var metadata = try EPUBParser.readMetadata(url: file)
                metadata.title = "Kartritarna i Lund"
                metadata.publisher = "Kvarn & Co"

                _ = try EPUBParser.writeMetadata(metadata, to: file, packageWriter: writer)

                let what = "\(writer), package \(method == .deflate ? "deflated" : "stored")"
                let after = try members(of: file)
                XCTAssertEqual(after.map(\.path), ["mimetype", "META-INF/container.xml", "OPS/nav.xhtml", "OPS/package.opf"], what)
                XCTAssertEqual(after.first?.isCompressed, false, "mimetype must stay stored: \(what)")
                XCTAssertEqual(Array(after.prefix(3)), before.filter { $0.path != "OPS/package.opf" }, what)
                XCTAssertEqual(after.last?.isCompressed, method == .deflate, what)
                let read = try EPUBParser.readMetadata(url: file)
                XCTAssertEqual([read.title, read.author, read.publisher], ["Kartritarna i Lund", "Oskar Lindqvist", "Kvarn & Co"], what)
            }
        }
    }

    /// Saving into a large EPUB, 48 MB made here, keeps every other entry and
    /// reads back, and says how long the save took: it runs on the main
    /// thread on both apps, so the time is how long the sheet stands still.
    /// The time is printed for the run's log (`FR90-SAVE-TIMING`), never
    /// compared: a runner's speed is not the app's.
    func testSavingIntoALargeEPUBKeepsItAndSaysHowLongItTook() throws {
        let megabyte = 1 << 20
        let chunks = 6
        let chunk = Data(count: 8 * megabyte)
        var entries = [
            TestZIPEntry("mimetype", Data("application/epub+zip".utf8)),
            TestZIPEntry("META-INF/container.xml", Data(Self.container.utf8)),
            TestZIPEntry("OPS/package.opf", Data(EPUBPackageEditorTests.epub3.utf8)),
        ]
        entries += (1...chunks).map { TestZIPEntry("OPS/audio/part-\($0).bin", chunk) }
        let file = try makeTemporaryZip(prefix: "KeptBytesLarge", orderedEntries: entries)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        // Each entry by its path, its checksum, and its size, without
        // holding 48 MB twice.
        func summary(of url: URL) throws -> [String] {
            try Archive(url: url, accessMode: .read).map { "\($0.path) \($0.checksum) \($0.uncompressedSize)" }
        }
        let before = try summary(of: file)
        var metadata = try EPUBParser.readMetadata(url: file)
        metadata.title = "Kartritarna i Lund"

        let clock = ContinuousClock()
        let took = try clock.measure {
            _ = try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes)
        }

        let seconds = Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
        print("FR90-SAVE-TIMING | \(chunks * 8) MB | \(String(format: "%.3f", seconds)) s")
        let after = try summary(of: file)
        XCTAssertEqual(after.first, before.first)
        XCTAssertEqual(Set(after.dropLast()), Set(before.filter { !$0.hasPrefix("OPS/package.opf ") }))
        XCTAssertEqual(try EPUBParser.readMetadata(url: file).title, "Kartritarna i Lund")
    }

    // MARK: - A Write That Fails

    /// A write refused at its last step, the replacement, leaves the file
    /// byte for byte as it was, and nothing else in its folder.
    func testARefusedReplacementLeavesTheFileAsItWas() throws {
        let file = try makeAliceCopy()
        let bytesBefore = try Data(contentsOf: file)
        var metadata = try EPUBParser.readMetadata(url: file)
        metadata.title = "Prepared but Never Installed"
        struct Refused: Error {}

        XCTAssertThrowsError(
            try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes, replacingWith: { _, _ in throw Refused() })
        ) { XCTAssertTrue($0 is Refused, "\($0)") }

        XCTAssertEqual(try Data(contentsOf: file), bytesBefore)
        XCTAssertEqual(namesOfFiles(in: file.deletingLastPathComponent()), ["alice.epub"])
    }

    /// A package document that is not well-formed is refused before anything
    /// is written, and the file stays as it was.
    func testAPackageThatCannotBeReadIsRefusedAndTheFileStays() throws {
        let broken = EPUBPackageEditorTests.epub3.replacingOccurrences(of: "</dc:language>", with: "</dc:lang>")
        let file = try makeEPUB(package: broken)
        let bytesBefore = try Data(contentsOf: file)
        let metadata = EPUBMetadata(
            title: "Kiln", author: "Dagny Holt", publisher: "", publicationDate: "",
            isbn: "", language: "", identifier: "", epubVersion: ""
        )

        XCTAssertThrowsError(try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes))

        XCTAssertEqual(try Data(contentsOf: file), bytesBefore)
        XCTAssertEqual(namesOfFiles(in: file.deletingLastPathComponent()), ["book.epub"])
    }

    /// Checks that each writer refuses, as damage in `OPS/huge.bin`, to save
    /// into a crafted EPUB whose archive records `recorded(fileBytes)` as
    /// that entry's compressed size, where `fileBytes` is the size of the
    /// whole file, and that the file stays as it was. Every file of the book
    /// is stored with `method`, and `OPS/huge.bin` keeps its own size true.
    private func assertEachWriterRefuses(
        compressedSize recorded: (UInt64) -> UInt64,
        method: CompressionMethod = .deflate,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let metadata = EPUBMetadata(
            title: "Kiln", author: "Dagny Holt", publisher: "", publicationDate: "",
            isbn: "", language: "", identifier: "", epubVersion: ""
        )
        for writer in Self.writers {
            let book = try makeTemporaryZip(
                prefix: "KeptBytes",
                orderedEntries: [
                    TestZIPEntry("mimetype", Data("application/epub+zip".utf8)),
                    TestZIPEntry("META-INF/container.xml", Data(Self.container.utf8)),
                    TestZIPEntry("OPS/package.opf", Data(EPUBPackageEditorTests.epub3.utf8)),
                    TestZIPEntry("OPS/huge.bin", Data(count: 10)),
                ],
                compressionMethod: method
            )
            addTeardownBlock { try? FileManager.default.removeItem(at: book) }
            // The helper adds 20 bytes to the file, which are counted here
            // so the size recorded is past the file as it will be.
            let bookBytes = try Data(contentsOf: book).count
            let size = recorded(UInt64(bookBytes) + 20)
            try setRecordedZIP64Values(compressed: ["OPS/huge.bin": size], in: book)
            let bytesBefore = try Data(contentsOf: book)
            let what = "\(writer), \(size)"

            XCTAssertThrowsError(try EPUBParser.writeMetadata(metadata, to: book, packageWriter: writer), what, file: file, line: line) { error in
                guard case EPUBParserError.damagedFile(let member, _) = error else {
                    return XCTFail("Expected a damaged file for \(what), got \(error)", file: file, line: line)
                }
                XCTAssertEqual(member, "OPS/huge.bin", file: file, line: line)
            }
            XCTAssertEqual(try Data(contentsOf: book), bytesBefore, what, file: file, line: line)
        }
    }

    /// A crafted EPUB that records more for one of its files than the whole
    /// book holds, here by one byte, is refused before the archive is
    /// rewritten, by each writer, and the file stays as it was. Without the
    /// refusal this size is copied, harmlessly, so the test runs everywhere;
    /// the sizes that stop or end the app are tried below, on GitHub only.
    func testAnEntryRecordingMoreThanTheFileHoldsIsRefusedNeverCopied() throws {
        try assertEachWriterRefuses(compressedSize: { $0 + 1 })
    }

    /// The same for a stored entry, which ZIPFoundation 0.9.21 copies by its
    /// compressed size, as it copies every entry, where 0.9.20 copied it by
    /// its own size: a stored file recording a compressed size one byte past
    /// the whole book, its own size true, is refused naming it, by each
    /// writer, and the file stays as it was. While the refusal looked only
    /// at a stored entry's own size, the save went through: ZIPFoundation
    /// 0.9.21 copied the entry on through the end of the file, as its copy
    /// stops only at a read that finds nothing, so the saved book carried
    /// the old book's directory inside that entry (B65 check).
    func testAStoredEntryRecordingMoreThanTheFileHoldsIsRefusedNeverCopied() throws {
        try assertEachWriterRefuses(compressedSize: { $0 + 1 }, method: .none)
    }

    /// The same for the sizes that did harm: ZIPFoundation 0.9.20 copies an
    /// entry by its recorded size in steps that read nothing past the end of
    /// the file, so 2^44 kept the save, and the interface with it, going for
    /// about two minutes and 2^62 for good; and it trapped on a size of 2^63
    /// or more (B65's own case, b61check's B10), on one just under it, and
    /// on the largest a ZIP can record, which ended the app.
    func testAnEntryRecordingASizeNear2To63IsRefusedNeverCopied() throws {
        try TestMachine.skipUnlessGitHubRunner("ZIPFoundation's copy of such an entry would stop or trap the host")
        for recorded: UInt64 in [1 << 44, 1 << 62, UInt64(Int64.max) - 1_000, 1 << 63, .max] {
            try assertEachWriterRefuses(compressedSize: { _ in recorded })
        }
    }

    // MARK: - A Listing That Ends Early (B65)

    /// The chapters of the books the listing tests make, after `mimetype`,
    /// the container, and the package document; the middle one is the one
    /// damaged.
    private static let listingChapters = ["OPS/nav.xhtml", "OPS/notes.xhtml", "OPS/back.xhtml"]

    /// The damaged member of those books.
    private static let damagedChapter = "OPS/notes.xhtml"

    /// The metadata the listing tests save: the books' own, from the
    /// package document they share, under a title they do not have, so
    /// every writer rewrites the archive.
    private func listingMetadata() throws -> EPUBMetadata {
        var metadata = try EPUBParser.parseMetadata(EPUBPackageEditorTests.epub3, file: "OPS/package.opf")
        metadata.title = "Kiln"
        return metadata
    }

    /// Checks that saving `listingMetadata()` into `book` with `writer` is
    /// refused, checking the refusal with `check`, and that the file stays
    /// byte for byte as it was, with nothing left beside it.
    private func assertSaveIsRefused(
        into book: URL,
        by writer: EPUBPackageWriter,
        _ what: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        check: (Error) -> Void
    ) throws {
        let metadata = try listingMetadata()
        let bytesBefore = try Data(contentsOf: book)
        XCTAssertThrowsError(
            try EPUBParser.writeMetadata(metadata, to: book, packageWriter: writer), what, file: file, line: line, check
        )
        XCTAssertEqual(try Data(contentsOf: book), bytesBefore, what, file: file, line: line)
        XCTAssertEqual(namesOfFiles(in: book.deletingLastPathComponent()), ["book.epub"], what, file: file, line: line)
    }

    /// Checks that `error` refuses a book as damage in `damagedChapter`, the
    /// first member its listing left out (`ArchiveListing`).
    private func assertDamagedChapterLeftOut(_ error: Error, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard case let EPUBParserError.damagedFile(member, reason) = error else {
            return XCTFail("Expected the damaged chapter for \(what), got \(error)", file: file, line: line)
        }
        XCTAssertEqual(member, Self.damagedChapter, what, file: file, line: line)
        XCTAssertEqual(reason, ArchiveListing.leftOutReason, what, file: file, line: line)
    }

    /// A book whose listing ends early, at a member in the middle whose local
    /// header is damaged, is refused before anything is written, by each
    /// writer, naming that member, and the file stays as it was. Without the
    /// refusal the save copied only the members listed before it, so the
    /// saved book lost it and every member after it, and said nothing (B65;
    /// ZIPFoundation 0.9.20 and 0.9.21 list such a book alike, so the test
    /// runs everywhere). The same book undamaged saves and keeps every member.
    func testABookWhoseListingEndsAtADamagedMemberIsRefusedAndTheFileStays() throws {
        for writer in Self.writers {
            let sound = try makeEPUB(package: EPUBPackageEditorTests.epub3, chapters: Self.listingChapters)
            _ = try EPUBParser.writeMetadata(try listingMetadata(), to: sound, packageWriter: writer)
            XCTAssertEqual(
                try members(of: sound).map(\.path),
                ["mimetype", "META-INF/container.xml"] + Self.listingChapters + ["OPS/package.opf"],
                "\(writer): the sound book keeps every member"
            )
            XCTAssertEqual(try EPUBParser.readMetadata(url: sound).title, "Kiln", "\(writer)")

            let damaged = try makeEPUB(package: EPUBPackageEditorTests.epub3, chapters: Self.listingChapters)
            try damageHeader(.local, of: Self.damagedChapter, in: damaged)
            XCTAssertEqual(
                try Archive(url: damaged, accessMode: .read).map(\.path),
                ["mimetype", "META-INF/container.xml", "OPS/package.opf", "OPS/nav.xhtml"],
                "\(writer): the listing ends before the damaged member"
            )
            try assertSaveIsRefused(into: damaged, by: writer, "\(writer)") {
                assertDamagedChapterLeftOut($0, "\(writer)")
            }
        }
    }

    /// A book whose central directory is damaged at a member in the middle
    /// lists only the members before it, and TextMouth's own reading of the
    /// directory cannot name the member left out: the save is refused as an
    /// archive that is damaged, and the file stays as it was.
    func testABookWhoseDirectoryIsDamagedInTheMiddleIsRefusedAndTheFileStays() throws {
        for writer in Self.writers {
            let book = try makeEPUB(package: EPUBPackageEditorTests.epub3, chapters: Self.listingChapters)
            try damageHeader(.central, of: Self.damagedChapter, in: book)
            try assertSaveIsRefused(into: book, by: writer, "\(writer)") { error in
                guard case FileImportError.unreadableArchive = error else {
                    return XCTFail("Expected a damaged archive for \(writer), got \(error)")
                }
            }
        }
    }

    /// A book whose central directory puts a member's local header at 2^63
    /// or more, B65's own case: ZIPFoundation 0.9.21 ends its listing there,
    /// where 0.9.20 trapped, and the save is refused, naming the member,
    /// before anything is written.
    func testABookWhoseMemberStartsPast2To63IsRefusedNeverCutShort() throws {
        try TestMachine.skipUnlessGitHubRunner("ZIPFoundation 0.9.20 traps on such an offset")
        for writer in Self.writers {
            for offset: UInt64 in [1 << 63, .max] {
                let book = try makeEPUB(package: EPUBPackageEditorTests.epub3, chapters: Self.listingChapters)
                try setRecordedZIP64Values(offsets: [Self.damagedChapter: offset], in: book)
                try assertSaveIsRefused(into: book, by: writer, "\(writer), an offset of \(offset)") {
                    assertDamagedChapterLeftOut($0, "\(writer), an offset of \(offset)")
                }
            }
        }
    }

    // MARK: - A Directory Size That Is Wrong (B65)

    /// A book whose end record states a size for its central directory that
    /// is not the directory's (none; nearly 4 GiB, far past the file; and in
    /// a ZIP64 end record 2^63 and the largest it holds) saves, by each
    /// writer, keeping every member, and the saved book states its
    /// directory's own size. ZIPFoundation 0.9.21's `Archive.remove` writes
    /// the end record from the directory it wrote. 0.9.20 took the record
    /// it removed from the size stated, which trapped when the size was
    /// smaller, and then read that many bytes to add the new package
    /// document, which ended the app from 2^63 on (B65's central directory
    /// size, which its builder left untested).
    func testABookStatingAWrongDirectorySizeSavesWithItsOwn() throws {
        try TestMachine.skipUnlessGitHubRunner("ZIPFoundation 0.9.20 traps on such a size")
        let expected = ["mimetype", "META-INF/container.xml"] + Self.listingChapters + ["OPS/package.opf"]
        for writer in Self.writers {
            for stated: UInt64 in [0, 0xFFFF_FFFE, 1 << 63, .max] {
                let book = try makeEPUB(package: EPUBPackageEditorTests.epub3, chapters: Self.listingChapters)
                try setRecordedDirectorySize(stated, in: book)
                let what = "\(writer), a size of \(stated)"

                _ = try EPUBParser.writeMetadata(try listingMetadata(), to: book, packageWriter: writer)

                XCTAssertEqual(try members(of: book).map(\.path), expected, what)
                XCTAssertEqual(
                    ZipCentralDirectory.records(ofFileAt: book)?.map(\.name), expected,
                    "\(what): TextMouth's own reading of the directory, which needs its size, finds every member"
                )
                XCTAssertEqual(try EPUBParser.readMetadata(url: book).title, "Kiln", what)
            }
        }
    }

    // MARK: - A Save That Was Stopped (B182)

    /// The name that a save gave its copy before 0.6.11.
    private static let olderName = "0B5F0C3E-6D0A-4A58-9C1B-2F1D7C9E5A11.epub"
    /// The limit of a launch now: a copy that changed since may still be needed.
    private static var anHourAgo: Date { Date(timeIntervalSinceNow: -3_600) }

    /// The copy that a save prepares has a hidden name, which nothing takes for the book and no sync sends. While a save
    /// may need it, it stays, however old the book is. One that a stop left goes later.
    func testACopyThatAStoppedSaveLeftIsHiddenAndGoes() throws {
        let file = try makeAliceCopy(), folder = file.deletingLastPathComponent()
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000_000)], ofItemAtPath: file.path)
        var metadata = try EPUBParser.readMetadata(url: file)
        metadata.title = "Stopped Before It Was Saved"
        struct Stopped: Error {}
        var copy = file
        XCTAssertThrowsError(try EPUBParser.writeMetadata(metadata, to: file, packageWriter: .keepingBytes, replacingWith: { _, prepared in
            copy = prepared
            XCTAssertEqual(try self.removeLeftovers(besideBookAt: file, changedBefore: Self.anHourAgo), [])
            XCTAssertEqual(try EPUBParser.readMetadata(url: prepared).title, metadata.title, "the save still has its copy")
            throw Stopped()
        })) { XCTAssertTrue($0 is Stopped, "\($0)") }
        XCTAssertEqual(namesOfFiles(in: folder), ["alice.epub"])
        XCTAssertFalse(PackageFileNames.isPackageContentName(copy.lastPathComponent), copy.lastPathComponent)
        XCTAssertTrue(StoreBackup.isLeftOut(copy.lastPathComponent), copy.lastPathComponent)

        // What a stop leaves at the save's first step: the book, with its old date.
        try FileManager.default.copyItem(at: file, to: copy)
        XCTAssertEqual(try removeLeftovers(besideBookAt: file, changedBefore: Self.anHourAgo), [])
        XCTAssertEqual(try removeLeftovers(besideBookAt: file), [copy.lastPathComponent])
        XCTAssertEqual(namesOfFiles(in: folder), ["alice.epub"])
    }

    /// Removes what stopped saves left beside the book at `file`, as the library's pass at launch does, and returns the
    /// names of these files.
    private func removeLeftovers(besideBookAt file: URL, changedBefore limit: Date = .distantFuture) throws -> [String] {
        let names = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        return EPUBParser.removeLeftovers(among: names, ofSavesOf: file, changedBefore: limit)
    }

    /// Whether the removal deletes a copy of the book at `file`, and nothing else, that is beside it under `name` and
    /// that `change` has changed. Nothing of it stays for the next one.
    private func removes(
        _ name: String, besideBookAt file: URL, changedBefore limit: Date = .distantFuture, _ change: (URL) throws -> Void = { _ in }
    ) throws -> Bool {
        let copy = file.deletingLastPathComponent().appendingPathComponent(name)
        try FileManager.default.copyItem(at: file, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        try change(copy)
        let removed = try removeLeftovers(besideBookAt: file, changedBefore: limit)
        let isGone = !FileManager.default.fileExists(atPath: copy.path)
        XCTAssertEqual(removed, isGone ? [name] : [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        return isGone
    }

    /// Before 0.6.11 the copy had a plain name, a UUID and ".epub". One goes in each state that a stop could leave it in:
    /// as the book was, without its package document, and with the new one. Until then, a removed book's package can be
    /// added back all the same.
    func testACopyThatAnOlderSaveLeftGoes() throws {
        let file = try makeEPUB(package: EPUBPackageEditorTests.epub3, chapters: Self.listingChapters)
        XCTAssertTrue(try removes(Self.olderName, besideBookAt: file) { _ in
            XCTAssertEqual(try FileImportService.retainedContentURL(in: file.deletingLastPathComponent()).lastPathComponent, "book.epub")
        })
        XCTAssertTrue(try removes(Self.olderName, besideBookAt: file) { copy in
            let archive = try Archive(url: copy, accessMode: .update)
            try archive.remove(try XCTUnwrap(archive["OPS/package.opf"]))
        })
        XCTAssertTrue(try removes(Self.olderName, besideBookAt: file) { copy in
            _ = try EPUBParser.writeMetadata(try listingMetadata(), to: copy)
        })
        XCTAssertFalse(try removes(Self.olderName, besideBookAt: file, changedBefore: Self.anHourAgo), "another TextMouth may be saving")

        // Names with accents are read by the same rule on both sides, however the book's maker stored them (B188).
        for naming in ZIPNaming.allCases {
            let accented = try makeEPUB(package: EPUBPackageEditorTests.epub3, chapters: ["OPS/café.xhtml", "OPS/nav.xhtml"])
            try naming.repack(accented)
            XCTAssertTrue(try removes(Self.olderName, besideBookAt: accented), "\(naming)")
        }
    }

    /// A listener's own file can have such a name, so one that holds anything the book doesn't stays, and one that can't
    /// be read whole. So does every EPUB with another name, and a folder with the very name of a copy.
    func testAnEPUBThatMayBeTheListenersStays() throws {
        let file = try makeEPUB(package: EPUBPackageEditorTests.epub3, chapters: Self.listingChapters), chapter = Self.damagedChapter
        let changes: [(what: String, change: (URL) throws -> Void)] = [
            ("another chapter", { try setRecordedChecksum(of: chapter, in: $0, to: 1) }),
            ("a chapter of another length", { try setRecordedSize(of: chapter, in: $0, to: 1) }),
            ("a chapter that the book lacks", { copy in
                try Archive(url: copy, accessMode: .update)
                    .addEntry(with: "OPS/more.xhtml", type: .file, uncompressedSize: Int64(4)) { _, _ in Data("More".utf8) }
            }),
            ("damaged in the middle", { try damageHeader(.local, of: chapter, in: $0) }),
            ("cut short", { try Data(contentsOf: $0).prefix(400).write(to: $0) })
        ]
        for (what, change) in changes {
            XCTAssertFalse(try removes(Self.olderName, besideBookAt: file, change), what)
        }
        let identifier = UUID().uuidString
        for name in [Self.olderName.lowercased(), "Harbour.epub", "." + Self.olderName, ".\(identifier) my notes.saving.epub"] {
            XCTAssertFalse(try removes(name, besideBookAt: file), name)
        }
        let folder = file.deletingLastPathComponent().appendingPathComponent(".\(identifier).saving.epub", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(try removeLeftovers(besideBookAt: file), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

    /// A book locked in the Finder stays as it is, and the refused save leaves no copy, which would be locked too. One
    /// that such a save left before 0.6.11 goes, lock and all.
    func testARefusedSaveIntoALockedBookLeavesNoCopy() throws {
        let file = try makeAliceCopy(), folder = file.deletingLastPathComponent()
        let bytesBefore = try Data(contentsOf: file)
        var metadata = try EPUBParser.readMetadata(url: file)
        metadata.title = "Refused by the Lock"
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        defer {
            // Whatever is left has to go with the folder.
            for name in namesOfFiles(in: folder) {
                try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: folder.appendingPathComponent(name).path)
            }
        }
        for writer in Self.writers {
            XCTAssertThrowsError(try EPUBParser.writeMetadata(metadata, to: file, packageWriter: writer), "\(writer)")
            XCTAssertEqual(namesOfFiles(in: folder), ["alice.epub"], "\(writer)")
        }
        XCTAssertEqual(try Data(contentsOf: file), bytesBefore)

        try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(Self.olderName))
        XCTAssertEqual(try removeLeftovers(besideBookAt: file), [Self.olderName])
        XCTAssertEqual(namesOfFiles(in: folder), ["alice.epub"])
    }

    /// Of two books named so, neither can be told for the copy, and a book with such a name itself stays.
    func testABookNamedLikeACopyStays() throws {
        let file = try makeEPUB(package: EPUBPackageEditorTests.epub3), folder = file.deletingLastPathComponent()
        let named = folder.appendingPathComponent("7A3D9E51-0F42-4C7B-8D15-93B6E2A4F08C.epub")
        try FileManager.default.moveItem(at: file, to: named)
        XCTAssertFalse(try removes(Self.olderName, besideBookAt: named))

        // Imported by hand, to rescue what a stopped save left.
        let rescued = folder.appendingPathComponent(".7A3D9E51-0F42-4C7B-8D15-93B6E2A4F08C.saving.epub")
        try FileManager.default.moveItem(at: named, to: rescued)
        XCTAssertEqual(try removeLeftovers(besideBookAt: rescued), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: rescued.path))
    }

    /// Beside a damaged book its copy may be the only good one, under whichever name. Most damage leaves the archive's
    /// directory as it was, so only reading every file of the book finds it.
    func testNoCopyGoesWhileTheBookIsDamaged() throws {
        let file = try makeEPUB(package: EPUBPackageEditorTests.epub3, chapters: Self.listingChapters), chapter = Self.damagedChapter
        let whole = try Data(contentsOf: file)
        let damages: [(what: String, damage: () throws -> Void)] = [
            ("cut short", { try whole.prefix(400).write(to: file) }),
            ("gone", { try Data().write(to: file) }),
            ("a chapter damaged", { try damageData(of: chapter, in: file) }),
            ("the package document damaged", { try damageData(of: "OPS/package.opf", in: file) }),
            ("a chapter that can't be found", { try damageHeader(.local, of: chapter, in: file) }),
            ("a directory damaged in the middle", { try damageHeader(.central, of: chapter, in: file) }),
            ("a chapter without its checksum", { try setRecordedChecksum(of: chapter, in: file, to: 0) }),
            ("one that can't be read", { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path) })
        ]
        for name in [Self.olderName, ".\(UUID().uuidString).saving.epub"] {
            for (what, damage) in damages {
                XCTAssertFalse(try removes(name, besideBookAt: file) { _ in try damage() }, "\(name), \(what)")
                try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
                try whole.write(to: file)
            }
            XCTAssertTrue(try removes(name, besideBookAt: file), name)
        }
    }

    /// Which file is the book's own, for the sync and for a removed book added again. An older save's copy is told by its
    /// name, until it is here: a listener's own edition can have such a name, and it stays the book's.
    func testOnlyACopyIsPassedOver() throws {
        let file = try makeEPUB(package: EPUBPackageEditorTests.epub3, chapters: Self.listingChapters)
        let folder = file.deletingLastPathComponent(), copy = folder.appendingPathComponent(Self.olderName)
        let both = [Self.olderName, "book.epub"], chapter = Self.damagedChapter
        XCTAssertEqual(EPUBParser.withoutStrays(both, in: nil), ["book.epub"])
        XCTAssertEqual(EPUBParser.withoutStrays(both, in: folder), ["book.epub"], "neither is here yet")
        XCTAssertEqual(EPUBParser.withoutStrays([Self.olderName], in: folder), [Self.olderName], "the only one")

        let whole = try Data(contentsOf: file)
        let states: [(what: String, own: [String], change: () throws -> Void)] = [
            ("a copy as it was", ["book.epub"], {}),
            ("a copy with new metadata", ["book.epub"], { _ = try EPUBParser.writeMetadata(try self.listingMetadata(), to: copy) }),
            ("half a copy", ["book.epub"], { try whole.prefix(400).write(to: copy) }),
            ("a copy damaged in the middle", ["book.epub"], { try damageHeader(.local, of: chapter, in: copy) }),
            ("another edition", both, { try setRecordedChecksum(of: chapter, in: copy, to: 1) }),
            ("a copy of a book that is damaged", both, { try whole.prefix(400).write(to: file) })
        ]
        for (what, own, change) in states {
            try whole.write(to: copy)
            try change()
            XCTAssertEqual(EPUBParser.withoutStrays(both, in: folder), own, what)
            try whole.write(to: file)
        }
    }

    // MARK: - EPUB's Validator (the Mac)

#if os(macOS)
    /// A book TextMouth exported, which EPUB's validator accepts, still
    /// opens in TextMouth and still passes the validator after each writer
    /// has saved a title, an author, a publisher, and a date into it, with
    /// `&`, `<`, quotes, and a character outside the Basic Multilingual
    /// Plane among them. Where `epubcheck` is not installed, the book is
    /// still opened and read.
    func testASavedExportStillOpensAndPassesEPUBCheck() throws {
        for writer in Self.writers {
            let folder = try makeFolder()
            let file = try EPUBRoundTrip.export(
                "# One\n\nThe kiln was lit at dawn.", title: "Harbour Notes", in: folder, writer: EPUBExportWriterTests.writer()
            )
            var metadata = try EPUBParser.readMetadata(url: file)
            metadata.title = "Harbour & \"Kiln\" <Notes> \u{1F3FA}"
            metadata.author = "Dagny Holt"
            metadata.publisher = "Fen & Co"
            metadata.publicationDate = "2021-03-04"

            _ = try EPUBParser.writeMetadata(metadata, to: file, packageWriter: writer)

            let read = try EPUBParser.readMetadata(url: file)
            XCTAssertEqual(
                [read.title, read.author, read.publisher, read.publicationDate],
                [metadata.title, metadata.author, metadata.publisher, metadata.publicationDate],
                "\(writer)"
            )
            let content = try EPUBParser.parse(url: file)
            XCTAssertTrue(content.chapters.contains { $0.text.contains("The kiln was lit at dawn.") }, "\(writer): the saved book lost its text")
            let verdict = EPUBCheck.run(on: file, in: folder)
            XCTAssertTrue(verdict.isAcceptable, "\(writer): epubcheck: \(verdict.summary)")
        }
    }
#endif
}
