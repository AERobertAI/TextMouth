import CommonCrypto
import CryptoKit
import XCTest
import ZIPFoundation
@testable import TextMouth

/// RAR archives in the app (FMT58): the ZIP archive that stands in for one
/// (`RARStandIn`), a comic kept in one (.cbr), a protected one through the
/// unlock flow, and a RAR archive of books imported as a ZIP of them is.
///
/// The comics here are made by hand from the pages of the .cbz sample
/// (`RAR5Builder`), since TextMouth never runs a RAR program.
final class RARImportTests: XCTestCase {

    // MARK: - Fixtures

    /// The password of the protected archives made here.
    private let password = "harbour-office"

    /// The entries of the .cbz sample, in its order: its two pages and its
    /// ComicInfo.xml.
    private func sampleComicEntries() throws -> [(name: String, data: [UInt8])] {
        let sample = try formatSampleURL("cbz/harbour-notices.cbz")
        let archive = try XCTUnwrap(Archive.openedForReading(at: sample))
        return try archive.filter { $0.type == .file }.map { entry in
            (entry.path, Array(try ArchiveEntryReader.read(entry, in: archive).data))
        }
    }

    /// `bytes` written as `name` in a new sandbox folder.
    private func write(_ bytes: [UInt8], named name: String) throws -> URL {
        let url = try makeSandboxDirectory("RARImport").appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    /// A RAR 5 file block whose data is encrypted with AES-256 under
    /// `password`, with a password check value, as RAR writes one.
    private func encryptedFile(_ name: String, data: [UInt8]) throws -> [UInt8] {
        let salt = [UInt8](1...16)
        let iv = [UInt8](101...116)
        // 2^4 rounds: quick, and the same code path as RAR's 2^15.
        let exponent = 4
        let keys = RARKeys(password: password)
        var check = [UInt8](repeating: 0, count: 8)
        for (index, byte) in try keys.rar5Key(.passwordCheck, salt: salt, exponent: exponent).enumerated() { check[index & 7] ^= byte }
        check += SHA256.hash(data: check).prefix(4)

        // The data, padded with zeros to a whole AES block.
        var padded = data
        padded += [UInt8](repeating: 0, count: (16 - data.count % 16) % 16)
        let key = try keys.rar5Key(.cipher, salt: salt, exponent: exponent)
        var encrypted = [UInt8](repeating: 0, count: padded.count)
        var produced = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), 0, key, key.count, iv,
            padded, padded.count, &encrypted, encrypted.count, &produced)
        guard status == kCCSuccess, produced == padded.count else { throw XCTSkip("CommonCrypto could not encrypt the fixture") }

        // The encryption record: type 1, version 0, flags 1 (a check value
        // follows), the round count's exponent, the salt, the IV, the check.
        var record: [UInt8] = [1, 0, 1, UInt8(exponent)]
        record += salt
        record += iv
        record += check
        var extra = RAR5Builder.vint(UInt64(record.count))
        extra += record
        return RAR5Builder.file(name, data: encrypted, declaredSize: UInt64(data.count), extra: extra, plainData: data)
    }

    /// The .cbz sample's comic as a RAR 5 archive named `name`, protected
    /// by the password when `protected`.
    private func comic(named name: String, protected: Bool = false) throws -> URL {
        var blocks: [[UInt8]] = []
        for entry in try sampleComicEntries() {
            if protected {
                blocks.append(try encryptedFile(entry.name, data: entry.data))
            } else {
                blocks.append(RAR5Builder.file(entry.name, data: entry.data))
            }
        }
        return try write(RAR5Builder.archive(blocks), named: name)
    }

    /// The names of the entries of the ZIP archive `archive`, in order.
    private func names(in archive: Archive) -> [String] {
        archive.map(\.path)
    }

    /// The bytes of the entry at `path` of `archive`, checked against its
    /// recorded CRC32.
    private func contents(of path: String, in archive: Archive, file: StaticString = #filePath, line: UInt = #line) throws -> [UInt8] {
        let entry = try XCTUnwrap(archive[path], "no entry \(path)", file: file, line: line)
        let read = try ArchiveEntryReader.read(entry, in: archive)
        XCTAssertEqual(read.checksum, entry.checksum, "the checksum of \(path)", file: file, line: line)
        return Array(read.data)
    }

    // MARK: - The Stand-In

    func testAStandInHoldsTheArchivesFilesStoredAndChecked() throws {
        let archive = try RARStandIn.temporaryArchive(ofFileAt: RARSamples.url("solid_multivol.part01.rar"))
        XCTAssertEqual(names(in: archive), ["tiny.txt", "bigtext_64k.bin"])
        XCTAssertEqual(try contents(of: "tiny.txt", in: archive).count, 9)
        XCTAssertEqual(try contents(of: "bigtext_64k.bin", in: archive).count, 65_536)
        XCTAssertTrue(archive.allSatisfy { $0.compressedSize == $0.uncompressedSize })
        let stored = try RARStandIn.temporaryArchive(ofFileAt: RARSamples.url("stored.rar"))
        XCTAssertEqual(try contents(of: "hello.txt", in: stored), Array("Hello, RAR 5.0 fixture world.\n".utf8))
    }

    func testTheSameArchiveGivesTheSameStandInEveryTime() throws {
        let folder = try makeSandboxDirectory("RARStandIn")
        let first = folder.appendingPathComponent("first.zip")
        let second = folder.appendingPathComponent("second.zip")
        try RARStandIn.writeStandIn(ofFileAt: RARSamples.url("libarchive_solid.rar"), to: first)
        try RARStandIn.writeStandIn(ofFileAt: RARSamples.url("libarchive_solid.rar"), to: second)
        XCTAssertEqual(try Data(contentsOf: first), try Data(contentsOf: second))
        XCTAssertEqual(try XCTUnwrap(Archive.openedForReading(at: first)).map(\.path).count, 7)
    }

    func testFoldersAreKeptAndLinksLeftOut() throws {
        let archive = try RARStandIn.temporaryArchive(ofFileAt: RARSamples.url("flat_links.rar"))
        let all = names(in: archive)
        XCTAssertEqual(all.filter { !$0.hasSuffix("/") }.sorted(), ["c/target.txt", "local.txt"])
        XCTAssertEqual(all.filter { $0.hasSuffix("/") }.sorted(), ["a/", "b/", "c/"])
        XCTAssertEqual(try contents(of: "local.txt", in: archive), Array("local\n".utf8))
    }

    func testAFileThatFailsItsCheckIsAnEmptyEntryNoReaderTrusts() throws {
        // Two members; a byte of the first one's data is changed after its
        // checksum was recorded.
        var bytes = RAR5Builder.archive([
            RAR5Builder.file("spoiled.txt", data: Array("these bytes will not match".utf8)),
            RAR5Builder.file("sound.txt", data: Array("these will".utf8))
        ])
        let index = try XCTUnwrap(bytes.firstIndex(of: UInt8(ascii: "w")))
        bytes[index] = UInt8(ascii: "W")
        let archive = try RARStandIn.temporaryArchive(ofFileAt: write(bytes, named: "spoiled.rar"))

        let spoiled = try XCTUnwrap(archive["spoiled.txt"])
        XCTAssertEqual(spoiled.uncompressedSize, 0, "nothing of a member that failed its check is kept")
        XCTAssertEqual(spoiled.checksum, RARStandIn.failedEntryChecksum)
        XCTAssertNotEqual(try ArchiveEntryReader.read(spoiled, in: archive).checksum, spoiled.checksum)
        XCTAssertEqual(try contents(of: "sound.txt", in: archive), Array("these will".utf8))
    }

    func testWhatNoDecoderReadsRefusesTheWholeArchive() throws {
        XCTAssertThrowsError(try RARStandIn.temporaryArchive(ofFileAt: RARSamples.url("algorithm_version_2.rar"))) {
            XCTAssertEqual($0 as? RARError, .unsupported(.compression(version: 2)))
        }
        XCTAssertThrowsError(try RARStandIn.temporaryArchive(ofFileAt: RARSamples.url("multivol.part2.rar"))) {
            XCTAssertEqual($0 as? RARError, .missingVolume)
        }
    }

    func testOnlyAFilesFirstBytesSayWhetherItIsARARArchive() throws {
        XCTAssertTrue(RARStandIn.isRAR(fileAt: try RARSamples.url("stored.rar")))
        XCTAssertTrue(RARStandIn.isRAR(fileAt: try RARSamples.url("ext_time_rar420.rar")))
        XCTAssertFalse(RARStandIn.isRAR(fileAt: try formatSampleURL("cbz/harbour-notices.cbz")))
        XCTAssertFalse(RARStandIn.isRAR(fileAt: URL(fileURLWithPath: "/Users/reader/no-such-file.rar")))
        XCTAssertFalse(RARStandIn.isRAR(fileAt: try write([], named: "empty.rar")))
    }

    func testEveryRefusalHasASentenceAndALogLineWithoutNames() {
        let refusals: [RARError] = [
            .notRAR, .damaged(.header), .truncated, .checksumMismatch, .passwordRequired, .wrongPassword,
            .wrongPasswordOrDamaged, .unsupported(.compression(version: 29)), .tooLarge(.dictionary), .missingVolume
        ]
        for refusal in refusals {
            XCTAssertFalse((refusal.errorDescription ?? "").isEmpty, "\(refusal)")
            XCTAssertTrue(refusal.logDescription.hasPrefix("RAR archive: "), "\(refusal)")
        }
        XCTAssertEqual(RARError.truncated.errorDescription, "The RAR archive is damaged or incomplete.")
        XCTAssertEqual(RARError.passwordRequired.errorDescription, "The RAR archive is protected by a password.")
        XCTAssertEqual(RARError.wrongPasswordOrDamaged.errorDescription, "Wrong password, or the archive is damaged.")
        XCTAssertEqual(RARError.unsupported(.oldFormat).errorDescription, "The RAR archive is packed in a way TextMouth can't read.")
        XCTAssertEqual(RARError.tooLarge(.member).errorDescription, "The RAR archive is too large for TextMouth to open.")
        XCTAssertEqual(RARError.missingVolume.errorDescription, "The RAR archive has several parts. Keep them in one folder and import the first.")
    }

    // MARK: - Protected Archives

    func testAProtectedArchivesStandInNeedsItsPassword() throws {
        let locked = try RARSamples.url("password_aes.rar")
        XCTAssertTrue(RARStandIn.isProtected(fileAt: locked))
        XCTAssertFalse(RARStandIn.isProtected(fileAt: try RARSamples.url("stored.rar")))
        XCTAssertFalse(RARStandIn.isProtected(fileAt: try formatSampleURL("cbz/harbour-notices.cbz")))
        // Encrypted headers hide even the names.
        XCTAssertTrue(RARStandIn.isProtected(fileAt: try RARSamples.url("header_encrypted.rar")))
        XCTAssertTrue(RARStandIn.isProtected(fileAt: try RARSamples.url("header_rar300_password.rar")))

        XCTAssertThrowsError(try RARStandIn.temporaryArchive(ofFileAt: locked)) { XCTAssertEqual($0 as? RARError, .passwordRequired) }
        let plain = try Archive(data: RARStandIn.plainArchive(ofFileAt: locked, password: Secret("password")), accessMode: .read)
        XCTAssertEqual(try contents(of: "hello.txt", in: plain), Array("Hello, RAR 5.0 fixture world.\n".utf8))
        XCTAssertThrowsError(try RARStandIn.plainArchive(ofFileAt: locked, password: Secret("Password"))) {
            XCTAssertEqual($0 as? RARError, .wrongPassword)
        }
        // RAR 3 cannot tell a wrong password from damage, and says so.
        XCTAssertThrowsError(try RARStandIn.plainArchive(ofFileAt: RARSamples.url("header_rar300_password.rar"), password: Secret("wrong"))) {
            XCTAssertEqual($0 as? RARError, .wrongPasswordOrDamaged)
        }
    }

    func testALockedComicIsFoundUnlockedReadAndLetGo() throws {
        let comic = try comic(named: "locked.cbr", protected: true)
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: comic, format: .comic), .rar)
        XCTAssertThrowsError(try PageImageArchive(url: comic)) { XCTAssertEqual($0 as? RARError, .passwordRequired) }

        XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: comic, format: .comic, password: Secret("not it"))) {
            XCTAssertEqual($0 as? UnlockFailure, .wrongPassword)
        }
        XCTAssertFalse(UnlockedSources.isUnlocked(comic))

        try UnlockedSources.unlock(fileAt: comic, format: .comic, password: Secret(password))
        let archive = try PageImageArchive(url: comic)
        XCTAssertEqual(archive.pages.map(\.entry.path), ["page-001.png", "page-002.png"])
        XCTAssertEqual(archive.comicInfo?.bookTitle, "The Harbour Office")
        XCTAssertEqual(try archive.decodedPage(at: 1).image.width, 1_224)

        // Let go, it is locked again, and its file never changed.
        UnlockedSources.release(comic)
        XCTAssertFalse(UnlockedSources.isUnlocked(comic))
        XCTAssertThrowsError(try PageImageArchive(url: comic))
        XCTAssertTrue(RARStandIn.isRAR(fileAt: comic))
    }

    func testAWrongPasswordForARAR3ComicSaysItMayBeDamage() throws {
        let comic = try copyOfFormatSample("rar/header_rar300_password.rar", named: "old.cbr")
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: comic, format: .comic), .rar)
        XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: comic, format: .comic, password: Secret("wrong"))) {
            XCTAssertEqual($0 as? UnlockFailure, .wrongPasswordOrDamaged)
        }
    }

    func testRemovingThePasswordLeavesAComicEveryReaderOpens() throws {
        let comic = try comic(named: "unlocked-for-good.cbr", protected: true)
        try UnlockedSources.unlock(fileAt: comic, format: .comic, password: Secret(password))
        defer { UnlockedSources.release(comic) }
        try ProtectionRemoval.removePassword(fromFileAt: comic, format: .comic)
        UnlockedSources.release(comic)

        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: comic, format: .comic))
        XCTAssertEqual(try PageImageArchive(url: comic).pageCount, 2)
        // No password is left to unlock.
        XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: comic, format: .comic, password: Secret(password))) {
            XCTAssertEqual($0 as? UnlockFailure, .notProtected)
        }
    }

    // MARK: - Comics and Batches

    func testAComicInARARArchiveReadsAsTheSameComicInAZIPDoes() throws {
        let comic = try comic(named: "notices.cbr")
        XCTAssertEqual(BookFormat.detect(from: comic), .comic)
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: comic, format: .comic))
        let fromRAR = try PageImageArchive(url: comic)
        let fromZIP = try PageImageArchive(url: copyOfFormatSample("cbz/harbour-notices.cbz"))
        XCTAssertEqual(fromRAR.pages.map(\.entry.path), fromZIP.pages.map(\.entry.path))
        XCTAssertEqual(fromRAR.pages.map(\.title), fromZIP.pages.map(\.title))
        XCTAssertEqual(fromRAR.comicInfo, fromZIP.comicInfo)
        XCTAssertEqual(try fromRAR.decodedPage(at: 0).image.width, try fromZIP.decodedPage(at: 0).image.width)
        let names = try XCTUnwrap(PageImageArchive.metadata(ofArchiveAt: comic))
        XCTAssertEqual(names.title, "The Harbour Office")
    }

    func testAComicNamedCBZThatIsARARArchiveReadsToo() throws {
        let comic = try comic(named: "misnamed.cbz")
        XCTAssertEqual(try PageImageArchive(url: comic).pageCount, 2)
    }

    func testARAROfBooksImportsAsAZIPOfThemDoes() throws {
        let rar = try write(RAR5Builder.archive([
            RAR5Builder.file("Books/first.txt", data: Array("The first book.\n\nIt has two paragraphs.\n".utf8)),
            RAR5Builder.file("Books/second.md", data: Array("# The second book\n\nIt has a heading.\n".utf8)),
            RAR5Builder.file("Books/notes.dat", data: Array("not a book".utf8))
        ]), named: "Two Books.rar")
        let standIn = try XCTUnwrap(RARStandIn.Batch(of: rar, isCancelled: { false }))
        defer { standIn.remove() }
        XCTAssertEqual(standIn.url.lastPathComponent, "Two Books.zip")

        let result = try FileImportService.importZip(from: standIn.url)
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.books.map(\.title).sorted(), ["first", "second"])
        XCTAssertEqual(result.nonBookFiles.countsByExtension, ["dat": 1])

        // The stand-in is gone with its folder once the import lets it go.
        standIn.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: standIn.url.path))
    }

    func testAComicsNamesAndPagesUnpackItsRARArchiveOnce() throws {
        let url = try comic(named: "Harbour Notices.cbr")
        let before = RARStandIn.RecentStandIn.madeCount
        // An import reads the comic's names, then its pages.
        _ = PageImageArchive.metadata(ofArchiveAt: url)
        XCTAssertFalse(try PageImageArchive(url: url).pages.isEmpty)
        XCTAssertEqual(RARStandIn.RecentStandIn.madeCount, before + 1)
        // A file changed since is unpacked again.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3_600)], ofItemAtPath: url.path)
        XCTAssertFalse(try PageImageArchive(url: url).pages.isEmpty)
        XCTAssertEqual(RARStandIn.RecentStandIn.madeCount, before + 2)
    }

    func testAStandInsImportNamesTheRARArchiveNotItsStandIn() throws {
        let rar = try write(RAR5Builder.archive([
            RAR5Builder.file("first.txt", data: Array("The first book.\n".utf8))
        ]), named: "One Book.rar")
        let standIn = try XCTUnwrap(RARStandIn.Batch(of: rar, isCancelled: { false }))
        defer { standIn.remove() }
        // A book imported from the stand-in records the RAR archive as its source.
        let book = try FileImportService.importFileWithReport(
            from: try write(Array("A book.\n".utf8), named: "inside.txt"), checksum: nil, standingInFor: rar).book
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        XCTAssertEqual(book.sourceFilePath, rar.path)
        // A failure names the RAR archive, whichever import met it.
        let unreadable = try write(Array("no archive".utf8), named: "One Book.zip")
        XCTAssertThrowsError(try FileImportService.importZip(from: unreadable, standingInFor: rar)) {
            XCTAssertEqual(($0 as? ImportFailure)?.fileName, "One Book.rar")
        }
        XCTAssertThrowsError(try FileImportService.importAudioZipWithReport(from: unreadable, standingInFor: rar, extraction: nil)) {
            XCTAssertEqual(($0 as? ImportFailure)?.fileName, "One Book.rar")
        }
        XCTAssertThrowsError(try FileImportService.importDAISYAudioZipWithReport(from: unreadable, standingInFor: rar)) {
            XCTAssertEqual(($0 as? ImportFailure)?.fileName, "One Book.rar")
        }
    }

    func testAZIPArchiveNeedsNoStandInAndAProtectedRARIsRefusedInWords() throws {
        let zip = try formatSampleURL("cbz/harbour-notices.cbz")
        XCTAssertNil(try RARStandIn.Batch(of: zip, isCancelled: { false }))
        let locked = try copyOfFormatSample("rar/password_aes.rar")
        XCTAssertThrowsError(try RARStandIn.Batch(of: locked, isCancelled: { false })) {
            XCTAssertEqual($0 as? RARError, .passwordRequired)
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The RAR archive is protected by a password.")
        }
        // A cancelled unpacking stops as a ZIP's extraction does.
        XCTAssertThrowsError(try RARStandIn.Batch(of: copyOfFormatSample("rar/m3_default.rar"), isCancelled: { true })) {
            XCTAssertTrue($0 is ImportCancelled)
        }
    }

    func testARARArchiveInsideAZIPBatchIsUnpackedAsAZIPInsideIs() throws {
        let inner = RAR5Builder.archive([RAR5Builder.file("inside.txt", data: Array("A book inside two archives.\n".utf8))])
        let outer = try makeTemporaryZip(prefix: "RARInZIP", orderedEntries: [
            TestZIPEntry("outside.txt", Data("A book beside the archive.\n".utf8)),
            TestZIPEntry("more.rar", Data(inner))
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
