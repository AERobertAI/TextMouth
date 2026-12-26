import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// 7z archives in the app (FMT60), on the paths RAR archives take (FMT58,
/// FR65, FR66): the ZIP archive that stands in for one (`ArchiveStandIn`), a
/// comic kept in one (.cb7), a protected one through the unlock flow, a 7z
/// archive of books imported as a ZIP of them is, a protected collection
/// after one password prompt, and a large one extracted straight to disk.
///
/// The comic and the batch are samples macOS's tar wrote; the protected
/// archives are made by hand (`SevenZipBuilder`), since TextMouth never
/// runs 7-Zip.
final class SevenZipImportTests: XCTestCase {

    // MARK: - Fixtures

    /// The password of the protected archives made here.
    private let password = "harbour-seven"

    /// The credential store put back when the test ends, and the store this
    /// test's passwords are remembered in.
    private var restoreStore: (() -> Void)?
    private let store = InMemoryCredentialStore()

    override func setUp() {
        super.setUp()
        restoreStore = CredentialStores.use(store)
    }

    override func tearDown() {
        restoreStore?()
        super.tearDown()
    }

    /// Two text books and a file that is none, as a collection holds them.
    private let twoBooks: [(name: String, data: [UInt8])] = [
        ("Books/first.txt", Array("The first book.\n\nIt has two paragraphs.\n".utf8)),
        ("Books/second.md", Array("# The second book\n\nIt has a heading.\n".utf8))
    ]

    /// The entries of the .cbz sample, in its order: its two pages and its
    /// ComicInfo.xml.
    private func sampleComicEntries() throws -> [(name: String, data: [UInt8])] {
        let sample = try formatSampleURL("cbz/harbour-notices.cbz")
        let archive = try XCTUnwrap(Archive.openedForReading(at: sample))
        return try archive.entries.filter { $0.type == .file }.map { entry in
            (entry.path, Array(try ArchiveEntryReader.read(entry, in: archive).data))
        }
    }

    /// `bytes` written as `name` in a new sandbox folder.
    private func write(_ bytes: [UInt8], named name: String) throws -> URL {
        let url = try makeSandboxDirectory("SevenZipImport").appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    /// A 7z archive named `name` of `files`, encrypted with the password,
    /// its header too when `hidingNames`.
    private func locked(_ files: [(name: String, data: [UInt8])], named name: String, hidingNames: Bool = false) throws -> URL {
        let folder = try SevenZipBuilder.Folder.encrypted(files, password: password)
        return try write(hidingNames ? SevenZipBuilder.archive([folder], packingHeaderWith: password) : SevenZipBuilder.archive([folder]), named: name)
    }

    /// A choice in the password panel of `text`.
    private func typed(_ text: String) -> UnlockChoice {
        UnlockChoice(password: Secret(text), remember: false, removePassword: false)
    }

    /// The bytes of the entry at `path` of `archive`, checked against its
    /// recorded CRC32.
    private func contents(of path: String, in archive: Archive, file: StaticString = #filePath, line: UInt = #line) throws -> [UInt8] {
        let entry = try XCTUnwrap(archive.file(at: path), "no entry \(path)", file: file, line: line)
        let read = try ArchiveEntryReader.read(entry, in: archive)
        XCTAssertEqual(read.checksum, entry.checksum, "the checksum of \(path)", file: file, line: line)
        return Array(read.data)
    }

    /// Imports `collection`, made from `url`, as the library does
    /// (`importedBatch`), and gives the titles of the books the batch brought.
    private func batchTitles(importing collection: CollectionArchive, chosen url: URL, file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        try importedBatch(collection, chosen: url, file: file, line: line)?.books.map(\.title).sorted() ?? []
    }

    // MARK: - Telling a 7z Archive

    func testOnlyAFilesFirstBytesSayWhatKindOfArchiveItIs() throws {
        XCTAssertEqual(OwnArchives.kind(ofFileAt: try SevenZipSamples.url("tar-lzma2.7z")), .sevenZip)
        XCTAssertEqual(OwnArchives.kind(ofFileAt: try SevenZipSamples.url("harbour-notices.cb7")), .sevenZip)
        XCTAssertEqual(OwnArchives.kind(ofFileAt: try RARSamples.url("stored.rar")), .rar)
        XCTAssertNil(OwnArchives.kind(ofFileAt: try formatSampleURL("cbz/harbour-notices.cbz")))
        XCTAssertNil(OwnArchives.kind(ofFileAt: URL(fileURLWithPath: "/Users/reader/no-such-file.7z")))
        XCTAssertNil(OwnArchives.kind(ofFileAt: try write([], named: "empty.7z")))
        // A file that only starts with the signature is a 7z archive by kind, and refused when opened.
        XCTAssertEqual(OwnArchives.kind(ofFileAt: try write(SevenZipArchive.signature, named: "start.7z")), .sevenZip)
        // The names the library goes by.
        XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Users/reader/Notices.cb7")), .comic)
        XCTAssertTrue(ArchiveInspection.archiveExtensions.contains("7z"))
    }

    // MARK: - The Stand-In

    func testAStandInHoldsTheArchivesFilesStoredAndChecked() throws {
        let archive = try ArchiveStandIn.temporaryArchive(ofFileAt: SevenZipSamples.url("tar-ppmd.7z"))
        XCTAssertEqual(archive.map(\.path), ["alpha.txt", "beta.txt", "sub/gamma.bin", "sub/delta.txt", "empty.txt", "sub/"])
        XCTAssertEqual(try contents(of: "alpha.txt", in: archive).count, 5_000)
        XCTAssertEqual(try contents(of: "sub/delta.txt", in: archive), Array(String(repeating: "Line one\nLine two\n", count: 40).utf8))
        XCTAssertEqual(try contents(of: "empty.txt", in: archive), [])
        XCTAssertTrue(archive.allSatisfy { $0.compressedSize == $0.uncompressedSize })
        // A link is left out, as a RAR archive's is.
        let links = try ArchiveStandIn.temporaryArchive(ofFileAt: SevenZipSamples.url("libarchive-symbolic_name.7z"))
        XCTAssertEqual(links.map(\.path), ["file1"])
    }

    func testAFileThatFailsItsCheckIsAnEmptyEntryNoReaderTrusts() throws {
        var bytes = SevenZipBuilder.archive([.stored([
            ("spoiled.txt", Array("these bytes will not match".utf8)), ("sound.txt", Array("these will".utf8))
        ])])
        // The "w" of "will", twelve bytes into the first file, which follows the 32-byte start.
        XCTAssertEqual(bytes[32 + 12], UInt8(ascii: "w"))
        bytes[32 + 12] = UInt8(ascii: "W")
        let archive = try ArchiveStandIn.temporaryArchive(ofFileAt: write(bytes, named: "spoiled.7z"))

        let spoiled = try XCTUnwrap(archive["spoiled.txt"])
        XCTAssertEqual(spoiled.uncompressedSize, 0, "nothing of a member that failed its check is kept")
        XCTAssertEqual(spoiled.checksum, ArchiveStandIn.failedEntryChecksum)
        // The file after it in the same folder is still sound.
        XCTAssertEqual(try contents(of: "sound.txt", in: archive), Array("these will".utf8))
    }

    func testZstandardMembersStandInAndWhatNoDecoderReadsRefusesTheWholeArchiveByName() throws {
        // Zstandard is read (FMT62): the stand-in holds every file of 7-Zip-zstd's archive, checked.
        let zstandard = try ArchiveStandIn.temporaryArchive(ofFileAt: SevenZipSamples.url("libarchive-zstd.7z"))
        XCTAssertEqual(zstandard.filter { $0.type == .file }.map(\.path).sorted(), ["dir1/file1", "file2", "file3", "file4"])
        XCTAssertEqual(try contents(of: "file4", in: zstandard), Array("aaaaaaaaaaaa\nbbbbbbbbbbbb\ncccccccccccc\ndddddddddddd\n".utf8))
        // LZ4, which no decoder here reads, refuses the whole archive by name.
        var lz4 = SevenZipBuilder.Folder.stored([("lz4.txt", Array("Packed with LZ4.".utf8))])
        lz4.coders = [SevenZipBuilder.Coder(method: [0x04, 0xF7, 0x11, 0x04])]
        XCTAssertThrowsError(try ArchiveStandIn.temporaryArchive(ofFileAt: write(SevenZipBuilder.archive([lz4]), named: "lz4.7z"))) {
            XCTAssertEqual($0 as? SevenZipError, .unsupported(.method("LZ4")))
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The 7z archive is packed with LZ4, which TextMouth can't read.")
        }
        // A file that only starts as a 7z archive is refused as damaged, in a ZIP reader's hands too.
        var cut = SevenZipArchive.signature
        cut += [0, 4, 1, 2, 3]
        XCTAssertThrowsError(try ArchiveExtractor.open(write(cut, named: "cut.7z"))) {
            XCTAssertEqual($0 as? SevenZipError, .truncated)
        }
    }

    func testEveryRefusalHasASentenceAndALogLineWithoutNames() {
        let refusals: [SevenZipError] = [
            .notSevenZip, .damaged(.header), .truncated, .checksumMismatch, .passwordRequired, .wrongPasswordOrDamaged,
            .unsupported(.method("LZ4")), .unsupported(.coderLayout), .unsupported(.formatVersion), .tooLarge(.dictionary)
        ]
        for refusal in refusals {
            XCTAssertFalse((refusal.errorDescription ?? "").isEmpty, "\(refusal)")
            XCTAssertTrue(refusal.logDescription.hasPrefix("7z archive: "), "\(refusal)")
        }
        XCTAssertEqual(SevenZipError.truncated.errorDescription, "The 7z archive is damaged or incomplete.")
        XCTAssertEqual(SevenZipError.passwordRequired.errorDescription, "The 7z archive is protected by a password.")
        XCTAssertEqual(SevenZipError.wrongPasswordOrDamaged.errorDescription, "Wrong password, or the archive is damaged.")
        XCTAssertEqual(SevenZipError.unsupported(.coderLayout).errorDescription, "The 7z archive is packed in a way TextMouth can't read.")
        XCTAssertEqual(SevenZipError.tooLarge(.member).errorDescription, "The 7z archive is too large for TextMouth to open.")
        // What each comes to for an import.
        XCTAssertEqual(refusals.map(\.refusal), [
            .damaged, .damaged, .damaged, .damaged, .passwordRequired, .wrongPasswordOrDamaged, .unsupported, .unsupported, .unsupported, .tooLarge
        ])
    }

    // MARK: - Comics

    func testAComicInA7zArchiveReadsItsPagesInOrder() throws {
        let comic = try copyOfFormatSample("7z/harbour-notices.cb7")
        XCTAssertEqual(BookFormat.detect(from: comic), .comic)
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: comic, format: .comic))
        // The archive holds page 2 before page 1: their names put them right.
        XCTAssertEqual(try SevenZipSamples.open("harbour-notices.cb7").members.map(\.name), ["page-002.png", "ComicInfo.xml", "page-001.png"])
        let from7z = try PageImageArchive(url: comic)
        let fromZIP = try PageImageArchive(url: copyOfFormatSample("cbz/harbour-notices.cbz"))
        XCTAssertEqual(from7z.pages.map(\.entry.path), ["page-001.png", "page-002.png"])
        XCTAssertEqual(from7z.pages.map(\.title), fromZIP.pages.map(\.title))
        XCTAssertEqual(from7z.comicInfo, fromZIP.comicInfo)
        XCTAssertEqual(try from7z.decodedPage(at: 1).image.width, try fromZIP.decodedPage(at: 1).image.width)
        XCTAssertEqual(try XCTUnwrap(PageImageArchive.metadata(ofArchiveAt: comic)).title, "The Harbour Office")
        // Whatever it is named.
        XCTAssertEqual(try PageImageArchive(url: copyOfFormatSample("7z/harbour-notices.cb7", named: "misnamed.cbz")).pageCount, 2)
    }

    func testALockedComicIsFoundUnlockedReadAndLetGo() throws {
        for hidingNames in [false, true] {
            let comic = try locked(sampleComicEntries(), named: "locked.cb7", hidingNames: hidingNames)
            XCTAssertTrue(ArchiveStandIn.isProtected(fileAt: comic))
            XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: comic, format: .comic), .ownArchive)
            XCTAssertThrowsError(try PageImageArchive(url: comic)) { XCTAssertEqual($0 as? SevenZipError, .passwordRequired) }

            // 7z cannot tell a wrong password from damage, and says so.
            XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: comic, format: .comic, password: Secret("not it"))) {
                XCTAssertEqual($0 as? UnlockFailure, .wrongPasswordOrDamaged)
            }
            XCTAssertFalse(UnlockedSources.isUnlocked(comic))

            try UnlockedSources.unlock(fileAt: comic, format: .comic, password: Secret(password))
            let archive = try PageImageArchive(url: comic)
            XCTAssertEqual(archive.pages.map(\.entry.path), ["page-001.png", "page-002.png"])
            XCTAssertEqual(archive.comicInfo?.bookTitle, "The Harbour Office")

            // Let go, it is locked again, and its file never changed.
            UnlockedSources.release(comic)
            XCTAssertFalse(UnlockedSources.isUnlocked(comic))
            XCTAssertThrowsError(try PageImageArchive(url: comic))
            XCTAssertEqual(OwnArchives.kind(ofFileAt: comic), .sevenZip)
        }
    }

    func testRemovingThePasswordLeavesAComicEveryReaderOpens() throws {
        let comic = try locked(sampleComicEntries(), named: "unlocked-for-good.cb7")
        try UnlockedSources.unlock(fileAt: comic, format: .comic, password: Secret(password))
        defer { UnlockedSources.release(comic) }
        try ProtectionRemoval.removePassword(fromFileAt: comic, format: .comic)
        UnlockedSources.release(comic)
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: comic, format: .comic))
        XCTAssertEqual(try PageImageArchive(url: comic).pageCount, 2)
    }

    // MARK: - Collections

    func testA7zOfBooksImportsAsAZIPOfThemDoes() throws {
        let batch = try copyOfFormatSample("7z/two-books.7z", named: "Two Books.7z")
        let collection = try CollectionArchive(of: batch, questions: nil, isCancelled: { false })
        defer { collection.remove() }
        let standIn = try XCTUnwrap(collection.zipURL)
        XCTAssertEqual(standIn.lastPathComponent, "Two Books.zip")
        XCTAssertEqual(collection.original, batch)

        let result = try FileImportService.importZip(from: standIn, standingInFor: batch)
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.books.map(\.title).sorted(), ["first", "second"])
        XCTAssertEqual(result.nonBookFiles.countsByExtension, ["dat": 1])
        // The stand-in is gone with its folder once the import lets it go.
        collection.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: standIn.path))
        // A cancelled unpacking stops as a ZIP's extraction does.
        XCTAssertThrowsError(try CollectionArchive(of: batch, questions: nil, isCancelled: { true })) {
            XCTAssertTrue($0 is ImportCancelled)
        }
    }

    func testAProtected7zBatchImportsAfterOnePasswordPrompt() throws {
        for hidingNames in [false, true] {
            let url = try locked(twoBooks, named: "Locked Books.7z", hidingNames: hidingNames)
            let questions = ScriptedCollectionQuestions(passwords: [typed("wrong"), typed(password)])
            let collection = try CollectionArchive(of: url, questions: questions, isCancelled: { false })
            defer { collection.remove() }
            // One panel, which says a wrong password may be damage, closed once as unlocked.
            XCTAssertEqual(questions.failuresShown, [nil, RARWording.wrongPasswordOrDamaged])
            XCTAssertEqual(questions.finishedCalls, [true])
            XCTAssertEqual(try XCTUnwrap(collection.zipURL).lastPathComponent, "Locked Books.zip")
            XCTAssertEqual(try batchTitles(importing: collection, chosen: url), ["first", "second"])
        }
    }

    func testAProtected7zSampleOpensWithItsPasswordAndIsRefusedInWordsWithNoOneToAsk() throws {
        // A sample 7-Zip itself wrote, with its header encrypted too; its password is "12345678".
        let locked = try copyOfFormatSample("7z/libarchive-encryption_header.7z")
        XCTAssertThrowsError(try CollectionArchive(of: locked, questions: nil, isCancelled: { false })) {
            XCTAssertEqual($0 as? SevenZipError, .passwordRequired)
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The 7z archive is protected by a password.")
        }
        XCTAssertThrowsError(try ArchiveExtractor.open(locked)) { XCTAssertEqual($0 as? SevenZipError, .passwordRequired) }
        let questions = ScriptedCollectionQuestions(passwords: [typed("12345678")])
        let collection = try CollectionArchive(of: locked, questions: questions, isCancelled: { false })
        defer { collection.remove() }
        XCTAssertEqual(questions.failuresShown, [nil])
        XCTAssertEqual(try batchTitles(importing: collection, chosen: locked), ["bar"])
        // Cancel in the panel adds nothing.
        XCTAssertThrowsError(try CollectionArchive(of: locked, questions: ScriptedCollectionQuestions(passwords: [nil]), isCancelled: { false })) {
            XCTAssertEqual($0 as? CollectionImportDeclined, CollectionImportDeclined())
        }
    }

    func testALarge7zAsksHowToImportItAndIsExtractedStraightToDisk() throws {
        let url = try copyOfFormatSample("7z/two-books.7z", named: "Big Shelf.7z")
        let questions = ScriptedCollectionQuestions(passwords: [], handling: .separateBooks)
        // A limit below the archive's size makes it large without gigabytes.
        let collection = try CollectionArchive(of: url, questions: questions, standInLimit: 64, isCancelled: { false })
        defer { collection.remove() }
        // No stand-in is written: the archive itself is read.
        XCTAssertNil(collection.zipURL)
        // Its three files' bytes: 10, 40, and 37.
        XCTAssertEqual(questions.largeQuestions.map(\.size), [87])
        XCTAssertEqual(questions.largeQuestions.map(\.suggested), [.separateBooks])
        XCTAssertEqual(try batchTitles(importing: collection, chosen: url), ["first", "second"])
    }

    func testAStandInFitsByItsDeclaredSizesAndThePasswordIsProvenByTheQuickestFile() throws {
        let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([.stored(twoBooks)]))
        // Every entry costs its bytes, two headers, a descriptor, and its name twice plus one; the end record 22 bytes.
        // In steps: Xcode 26.0.1 on GitHub times out type-checking it as one expression.
        var exact: Int64 = 22
        for book in twoBooks {
            let headers: Int = 30 + 46 + 16 + 1
            let names: Int = 2 * book.name.utf8.count
            exact += Int64(headers + names + book.data.count)
        }
        XCTAssertTrue(ArchiveStandIn.fits(archive, limit: exact))
        XCTAssertFalse(ArchiveStandIn.fits(archive, limit: exact - 1))
        XCTAssertEqual(archive.inspection, ArchiveInspection(
            entryCount: 2, declaredSize: Int64(twoBooks[0].data.count + twoBooks[1].data.count), holdsAudioOrArchives: false))
        // Nothing encrypted, nothing to prove a password by.
        XCTAssertNil(archive.quickestProof)
        // In one folder a file costs the files before it too: of a large
        // file alone (500 bytes), and a file of 10 bytes followed by one of
        // 2 (12 to reach), the file of 10 is the quickest, not the smallest.
        let long = [UInt8](repeating: 7, count: 500)
        let mixed = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([
            try .encrypted([("long.bin", long)], password: password),
            try .encrypted([("ten.bin", Array(long.prefix(10))), ("two.bin", Array(long.prefix(2)))], password: password)
        ]), password: password)
        XCTAssertEqual(mixed.quickestProof, 1)
        let locked = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([try .encrypted(twoBooks, password: password)]), password: "not it")
        XCTAssertThrowsError(try locked.provePassword()) { XCTAssertEqual($0 as? SevenZipError, .wrongPasswordOrDamaged) }
        XCTAssertNoThrow(try SevenZipSamples.open(bytes: SevenZipBuilder.archive([try .encrypted(twoBooks, password: password)]), password: password).provePassword())
    }

    func testA7zArchiveInsideAZIPBatchIsUnpackedAsAZIPInsideIs() throws {
        let inner = SevenZipBuilder.archive([.stored([("inside.txt", Array("A book inside two archives.\n".utf8))])])
        let outer = try makeTemporaryZip(prefix: "7zInZIP", orderedEntries: [
            TestZIPEntry("outside.txt", Data("A book beside the archive.\n".utf8)),
            TestZIPEntry("more.7z", Data(inner))
        ])
        addTeardownBlock { try? FileManager.default.removeItem(at: outer) }
        let result = try FileImportService.importZip(from: outer)
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.books.map(\.title).sorted(), ["inside", "outside"])
    }
}

extension PhoneSentFilesTests {
    /// Exercise the shared Inbox checks with the Mac test bundle's 7z writer.
    func testSentSevenZipKeepsFilesBesideSkippedBooks() throws {
        try verifySentArchive(named: "Notes.7z") { entries in
            SevenZipBuilder.archive([.stored(entries)])
        }
    }
}
