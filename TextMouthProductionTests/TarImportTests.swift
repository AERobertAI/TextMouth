#if os(macOS)
import XCTest
import ZIPFoundation
@testable import TextMouth

/// tar archives and compressed files in the app (FMT61), on the paths RAR
/// and 7z archives take (FMT58, FMT60, FR66): the ZIP archive that stands
/// in for one (`ArchiveStandIn`), a comic kept in one (.cbt), a compressed
/// tar of books imported as a ZIP of them is and of tracks as one
/// audiobook, a large one extracted straight to disk, and a file compressed
/// alone imported as the book it holds, at the top and inside a batch.
final class TarImportTests: XCTestCase {

    // MARK: - Helpers

    /// The bytes of the entry at `path` of `archive`, checked against its
    /// recorded CRC32.
    private func contents(of path: String, in archive: Archive, file: StaticString = #filePath, line: UInt = #line) throws -> [UInt8] {
        let entry = try XCTUnwrap(archive[path], "no entry \(path)", file: file, line: line)
        let read = try ArchiveEntryReader.read(entry, in: archive)
        XCTAssertEqual(read.checksum, entry.checksum, "the checksum of \(path)", file: file, line: line)
        return Array(read.data)
    }

    /// Imports `collection`, made from `url`, as the library does, and
    /// gives the titles of the books a batch brought, each removed when the
    /// test ends.
    private func batchTitles(importing collection: CollectionArchive, chosen url: URL, file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        let imported = try FileImportService.importCollection(
            collection, chosen: url, toFolder: "", observers: CollectionImportObservers(),
            existingBooks: { ([], []) }, isCancelled: { false })
        guard case .batch(let result) = imported else {
            XCTFail("one book, not a batch", file: file, line: line)
            return []
        }
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)", file: file, line: line)
        XCTAssertEqual(result.nonBookFiles.countsByExtension, ["dat": 1], file: file, line: line)
        return result.books.map(\.title).sorted()
    }

    // MARK: - The Stand-In

    func testAStandInHoldsThePlainArchivesFilesAndFoldersAndNoLinks() throws {
        let archive = try ArchiveStandIn.temporaryArchive(ofFileAt: TarSamples.url("ustar.tar"))
        let deep = "Notices/" + String(repeating: "a-folder-named-at-length-for-the-ustar-prefix-", count: 2) + "/deep.txt"
        // The links, the FIFO, and the devices are left out.
        XCTAssertEqual(archive.map(\.path), ["Notices/", "Notices/first.txt", "Notices/second.md", "Notices/empty.txt", deep])
        XCTAssertEqual(try contents(of: "Notices/second.md", in: archive), Array("# The second book\n\nIt has a heading.\n".utf8))
        XCTAssertEqual(try contents(of: deep, in: archive), Array("Deep notice".utf8))
        XCTAssertTrue(archive.allSatisfy { $0.compressedSize == $0.uncompressedSize })
    }

    func testAStandInOfACompressedArchiveHoldsItsFilesCheckedAsTheyAreDecoded() throws {
        for name in ["books.tar.gz", "books.tar.bz2", "books.tar.xz", "two-members.tar.gz", "two-streams.tar.xz"] {
            let archive = try ArchiveStandIn.temporaryArchive(ofFileAt: TarSamples.url(name))
            XCTAssertEqual(archive.map(\.path), ["Books/", "Books/first.txt", "Books/second.md", "Books/readme.dat"], name)
            XCTAssertEqual(try contents(of: "Books/first.txt", in: archive), Array("The first book.\n\nIt has two paragraphs.\n".utf8), name)
        }
    }

    func testAMemberChangedSinceItWasListedIsAnEmptyEntryNoReaderTrusts() throws {
        let url = try copyOfFormatSample("tar/books.tar.gz")
        let archive = try TarArchive(fileAt: url)
        try Data(try TarSamples.bytes("books-changed.tar.gz")).write(to: url)
        let file = try makeSandboxDirectory("TarStandIn").appendingPathComponent("books.zip")
        try ArchiveStandIn.writeStandIn(of: archive, passwordGiven: false, to: file)
        let standIn = try Archive(url: file, accessMode: .read)
        let changed = try XCTUnwrap(standIn["Books/first.txt"])
        XCTAssertEqual(changed.uncompressedSize, 0, "nothing of a member that failed its check is kept")
        XCTAssertEqual(changed.checksum, ArchiveStandIn.failedEntryChecksum)
        // The member after it is still sound.
        XCTAssertEqual(try contents(of: "Books/second.md", in: standIn), Array("# The second book\n\nIt has a heading.\n".utf8))
    }

    // MARK: - Comics

    func testAComicInATarArchiveReadsItsPagesInOrder() throws {
        let comic = try copyOfFormatSample("tar/harbour-notices.cbt")
        XCTAssertEqual(BookFormat.detect(from: comic), .comic)
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: comic, format: .comic))
        XCTAssertFalse(ArchiveStandIn.isProtected(fileAt: comic))
        // The archive holds page 2 before page 1: their names put them right.
        XCTAssertEqual(try TarSamples.open("harbour-notices.cbt").members.map(\.name), ["page-002.png", "ComicInfo.xml", "page-001.png"])
        let fromTar = try PageImageArchive(url: comic)
        let fromZIP = try PageImageArchive(url: copyOfFormatSample("cbz/harbour-notices.cbz"))
        XCTAssertEqual(fromTar.pages.map(\.entry.path), ["page-001.png", "page-002.png"])
        XCTAssertEqual(fromTar.pages.map(\.title), fromZIP.pages.map(\.title))
        XCTAssertEqual(fromTar.comicInfo, fromZIP.comicInfo)
        XCTAssertEqual(try fromTar.decodedPage(at: 1).image.width, try fromZIP.decodedPage(at: 1).image.width)
        XCTAssertEqual(try XCTUnwrap(PageImageArchive.metadata(ofArchiveAt: comic)).title, "The Harbour Office")
    }

    // MARK: - Collections

    func testACompressedTarOfBooksImportsAsAZIPOfThemDoes() throws {
        for (sample, name) in [("books.tar.gz", "Two Books.tar.gz"), ("books.tar.gz", "Two Books.tgz"), ("books.tar.bz2", "Two Books.tbz2"),
                               ("books.tar.xz", "Two Books.tar.xz"), ("two-streams.tar.bz2", "Two Books.tar.bz2")] {
            let batch = try copyOfFormatSample("tar/\(sample)", named: name)
            XCTAssertTrue(ArchiveInspection.isArchive(named: name), name)
            let collection = try CollectionArchive(of: batch, questions: nil, isCancelled: { false })
            defer { collection.remove() }
            // The stand-in is named for the archive, less both its extensions.
            XCTAssertEqual(try XCTUnwrap(collection.zipURL).lastPathComponent, "Two Books.zip", name)
            XCTAssertEqual(collection.original, batch)
            XCTAssertEqual(try batchTitles(importing: collection, chosen: batch), ["first", "second"], name)
        }
        // A cancelled unpacking stops as a ZIP's extraction does.
        let batch = try copyOfFormatSample("tar/books.tar.xz")
        XCTAssertThrowsError(try CollectionArchive(of: batch, questions: nil, isCancelled: { true })) {
            XCTAssertTrue($0 is ImportCancelled, "\($0)")
        }
    }

    func testACompressedTarOfTracksImportsAsOneAudiobook() throws {
        let url = try copyOfFormatSample("tar/tracks.tar.gz", named: "Harbour Talks.tar.gz")
        let collection = try CollectionArchive(of: url, questions: nil, isCancelled: { false })
        defer { collection.remove() }
        let imported = try FileImportService.importCollection(
            collection, chosen: url, toFolder: "", observers: CollectionImportObservers(),
            existingBooks: { ([], []) }, isCancelled: { false })
        guard case .book(let book) = imported else { return XCTFail("the tracks are one audiobook") }
        addTeardownBlock { try? FileManager.default.removeItem(at: book.book.tmbDirectory) }
        XCTAssertEqual(book.book.title, "Harbour Talks")
        XCTAssertEqual(book.book.format, .audio)
        XCTAssertEqual(book.book.sourceFilePath, url.path)
    }

    func testALargeCompressedTarAsksHowToImportItAndIsExtractedStraightToDisk() throws {
        let url = try copyOfFormatSample("tar/books.tar.gz", named: "Big Shelf.tar.gz")
        let questions = ScriptedCollectionQuestions(passwords: [], handling: .separateBooks)
        // A limit below the archive's size makes it large without gigabytes.
        let collection = try CollectionArchive(of: url, questions: questions, standInLimit: 64, isCancelled: { false })
        defer { collection.remove() }
        XCTAssertNil(collection.zipURL)
        // Its three files' bytes: 40, 37, and 10.
        XCTAssertEqual(questions.largeQuestions.map(\.size), [87])
        XCTAssertEqual(questions.largeQuestions.map(\.suggested), [.separateBooks])
        XCTAssertEqual(try batchTitles(importing: collection, chosen: url), ["first", "second"])
    }

    func testAnArchiveWhoseNameClimbsOutIsRefusedAsAZIPsIs() throws {
        let url = try copyOfFormatSample("tar/escape.tar")
        let collection = try CollectionArchive(of: url, questions: nil, isCancelled: { false })
        defer { collection.remove() }
        XCTAssertThrowsError(try FileImportService.importCollection(
            collection, chosen: url, toFolder: "", observers: CollectionImportObservers(),
            existingBooks: { ([], []) }, isCancelled: { false })) { error in
            guard case .archivePathOutside? = (error as? ImportFailure)?.underlying as? FileImportError else {
                return XCTFail("refused for a path outside the archive, not \(error)")
            }
        }
    }

    // MARK: - A File Compressed Alone

    func testAFileCompressedAloneImportsAsTheBookItHolds() throws {
        let text = try TarSamples.decoded(TarSamples.bytes("story.txt.gz")).bytes
        let plain = try makeSandboxDirectory("TarPlainStory").appendingPathComponent("story.txt")
        try Data(text).write(to: plain)
        for name in ["story.txt.gz", "story.txt.bz2", "story.txt.xz", "check-sha256.txt.xz"] {
            let source = try copyOfFormatSample("tar/\(name)", named: name.hasPrefix("story") ? name : "story.txt.xz")
            XCTAssertFalse(ArchiveInspection.isArchive(named: source.lastPathComponent), name)
            XCTAssertTrue(FileImportService.isCompressedFile(source), name)
            let imported = try importedForTest(source)
            XCTAssertEqual(imported.book.title, "story", name)
            XCTAssertEqual(imported.book.format, .txt, name)
            // The book's source is the compressed file, and it is known by the text's own checksum.
            XCTAssertEqual(imported.book.sourceFilePath, source.path, name)
            XCTAssertEqual(imported.book.md5Hash, try FileImportService.md5Hash(of: plain), name)
        }
        // A file only named so is imported, or refused, as itself.
        let misnamed = try makeSandboxDirectory("TarMisnamed").appendingPathComponent("notes.txt.gz")
        try Data("Plain text under a compressed name.\n".utf8).write(to: misnamed)
        XCTAssertFalse(FileImportService.isCompressedFile(misnamed))
    }

    func testADamagedFileCompressedAloneIsRefusedInWords() throws {
        var bytes = try TarSamples.bytes("story.txt.gz")
        bytes[bytes.count - 8] ^= 0x01
        let source = try makeSandboxDirectory("TarDamaged").appendingPathComponent("story.txt.gz")
        try Data(bytes).write(to: source)
        XCTAssertThrowsError(try importedForTest(source)) { error in
            let failure = error as? ImportFailure
            XCTAssertEqual(failure?.underlying as? TarError, .damaged(.gzip), "\(error)")
            XCTAssertEqual(failure?.fileName, "story.txt.gz")
        }
    }

    func testAFileCompressedAloneOrATarInsideAZIPBatchIsUnpackedAsAnArchiveInsideIs() throws {
        let outer = try makeTemporaryZip(prefix: "TarInZIP", orderedEntries: [
            TestZIPEntry("outside.txt", Data("A book beside the archives.\n".utf8)),
            TestZIPEntry("notes.txt.xz", Data(try TarSamples.bytes("story.txt.xz"))),
            TestZIPEntry("more.tar.gz", Data(try TarSamples.bytes("books.tar.gz")))
        ])
        addTeardownBlock { try? FileManager.default.removeItem(at: outer) }
        let result = try FileImportService.importZip(from: outer)
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.books.map(\.title).sorted(), ["first", "notes", "outside", "second"])
    }
}
#endif
