import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// RAR archives in the app (FMT58): the ZIP archive that stands in for one
/// (`ArchiveStandIn`), a comic kept in one (.cbr), a protected one through the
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
        return try archive.entries.filter { $0.type == .file }.map { entry in
            (entry.path, Array(try ArchiveEntryReader.read(entry, in: archive).data))
        }
    }

    /// `bytes` written as `name` in a new sandbox folder.
    private func write(_ bytes: [UInt8], named name: String) throws -> URL {
        let url = try makeSandboxDirectory("RARImport").appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    /// The .cbz sample's comic as a RAR 5 archive named `name`, protected
    /// by the password when `protected`.
    private func comic(named name: String, protected: Bool = false) throws -> URL {
        var blocks: [[UInt8]] = []
        for entry in try sampleComicEntries() {
            if protected {
                blocks.append(try RAR5Builder.encryptedFile(entry.name, data: entry.data, password: password))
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
        let entry = try XCTUnwrap(archive.file(at: path), "no entry \(path)", file: file, line: line)
        let read = try ArchiveEntryReader.read(entry, in: archive)
        XCTAssertEqual(read.checksum, entry.checksum, "the checksum of \(path)", file: file, line: line)
        return Array(read.data)
    }

    /// What is said of an archive's books, and of what it still holds, fits a RAR archive: no word of it is "ZIP" or "unzip".
    func testTheWordsAboutAnArchivesBooksFitEveryArchive() {
        for words in [ArchiveLeftoversWording.notImported(["Ropework.epub"]), LibraryViewModelWording.couldNotOrganizeImportedZIPBooks] {
            XCTAssertFalse(words.localizedCaseInsensitiveContains("zip"), words)
        }
    }

    // MARK: - A Missing Volume (B281)

    /// A set with a volume missing says which: the first, when a later one is opened; else the next after the last found.
    func testAMissingVolumeIsNamed() throws {
        let folder = try makeSandboxDirectory("RARMissing")
        func copy(_ name: String) throws -> URL {
            let url = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) { try FileManager.default.copyItem(at: RARSamples.url(name), to: url) }
            return url
        }
        func refusal(of url: URL) -> RARError? {
            do {
                _ = try OwnArchives.open(at: url)
                return nil
            } catch {
                return error as? RARError
            }
        }
        let first = try copy("solid_multivol.part01.rar")
        XCTAssertEqual(refusal(of: first), .missingVolumeNamed("solid_multivol.part02.rar"))
        _ = try copy("solid_multivol.part02.rar")
        _ = try copy("solid_multivol.part04.rar")
        XCTAssertEqual(refusal(of: first), .missingVolumeNamed("solid_multivol.part03.rar"))
        XCTAssertEqual(refusal(of: try copy("solid_multivol.part04.rar")), .missingVolumeNamed("solid_multivol.part01.rar"))
        let old = try copy("stored_multivol_rar300.rar")
        XCTAssertEqual(refusal(of: old), .missingVolumeNamed("stored_multivol_rar300.r00"))
        let later = try copy("stored_multivol_rar300.r00")
        XCTAssertEqual(refusal(of: later), .missingVolumeNamed("stored_multivol_rar300.rar"))
        XCTAssertTrue(LibraryViewModel.importsAsArchive(later), "an older volume alone is refused as an archive is")
        XCTAssertTrue(RARWording.missingVolume(named: "x.r00").contains("x.r00"))
    }

    /// Volumes under names that don't match their order: none can be named as the missing one, and the words say why, and
    /// what helps on a Mac and an iPhone alike.
    func testRenamedVolumesAreRefusedInWordsThatHelp() throws {
        for (first, second) in [("multivol.part2.rar", "multivol.part3.rar"), ("multivol.part1.rar", "multivol.part3.rar")] {
            let folder = try makeSandboxDirectory("RARRenamed")
            let chosen = folder.appendingPathComponent("Ropework.part1.rar")
            try FileManager.default.copyItem(at: RARSamples.url(first), to: chosen)
            try FileManager.default.copyItem(at: RARSamples.url(second), to: folder.appendingPathComponent("Ropework.part2.rar"))
            XCTAssertThrowsError(try OwnArchives.open(at: chosen), first) {
                XCTAssertEqual($0 as? RARError, .missingVolume, first)
                XCTAssertEqual(
                    $0.localizedDescription,
                    "The RAR archive has several parts, and their names don't match their order. "
                        + "Give the parts their original names, put them all in one folder, then choose them together."
                )
            }
        }
    }

    /// A comic in several volumes is refused, each file of it, and never comes in as the part that one file holds: the
    /// import reads each .cbr alone, though the others lie beside it. Its words don't ask for the files the listener has.
    func testAComicInSeveralVolumesIsRefusedAsOne() throws {
        let folder = try makeSandboxDirectory("RARComicVolumes")
        let volumes = (1...3).map { folder.appendingPathComponent("Strip.part\($0).cbr") }
        for (number, volume) in volumes.enumerated() {
            try FileManager.default.copyItem(at: RARSamples.url("multivol.part\(number + 1).rar"), to: volume)
        }
        for volume in volumes {
            XCTAssertThrowsError(try FileImportService.importFile(from: volume), volume.lastPathComponent) { error in
                XCTAssertTrue(error.localizedDescription.contains(PageImageWording.splitArchive), error.localizedDescription)
            }
        }
    }

    // MARK: - The Stand-In

    func testAStandInHoldsTheArchivesFilesStoredAndChecked() throws {
        let archive = try ArchiveStandIn.temporaryArchive(ofFileAt: RARSamples.url("solid_multivol.part01.rar"))
        XCTAssertEqual(names(in: archive), ["tiny.txt", "bigtext_64k.bin"])
        XCTAssertEqual(try contents(of: "tiny.txt", in: archive).count, 9)
        XCTAssertEqual(try contents(of: "bigtext_64k.bin", in: archive).count, 65_536)
        XCTAssertTrue(archive.allSatisfy { $0.compressedSize == $0.uncompressedSize })
        let stored = try ArchiveStandIn.temporaryArchive(ofFileAt: RARSamples.url("stored.rar"))
        XCTAssertEqual(try contents(of: "hello.txt", in: stored), Array("Hello, RAR 5.0 fixture world.\n".utf8))
    }

    func testTheSameArchiveGivesTheSameStandInEveryTime() throws {
        let folder = try makeSandboxDirectory("ArchiveStandIn")
        let first = folder.appendingPathComponent("first.zip")
        let second = folder.appendingPathComponent("second.zip")
        try ArchiveStandIn.writeStandIn(ofFileAt: RARSamples.url("libarchive_solid.rar"), to: first)
        try ArchiveStandIn.writeStandIn(ofFileAt: RARSamples.url("libarchive_solid.rar"), to: second)
        XCTAssertEqual(try Data(contentsOf: first), try Data(contentsOf: second))
        XCTAssertEqual(try XCTUnwrap(Archive.openedForReading(at: first)).map(\.path).count, 7)
    }

    func testTheBytesUnpackedForAStandInAreHeldToItsLimitEvenWhenTheyAreDropped() throws {
        // Two files of 600 bytes that fail their checks, and a sound one of
        // 10: the stand-in keeps a few hundred bytes, headers and all, but
        // 1,210 are unpacked for it. A file of no declared size that fails
        // is counted by no budget, so once an archive of such files was
        // unpacked file after file, each up to the limit.
        let spoiled = [UInt8](repeating: 0x61, count: 600)
        let source = try write(RAR5Builder.archive([
            RAR5Builder.file("one.bin", data: spoiled, plainData: [1]),
            RAR5Builder.file("two.bin", data: spoiled, plainData: [2]),
            RAR5Builder.file("sound.txt", data: Array("these will".utf8))
        ]), named: "spoiled.rar")
        let folder = try makeSandboxDirectory("ArchiveStandIn")
        let roomy = folder.appendingPathComponent("roomy.zip")
        try ArchiveStandIn.writeStandIn(of: RARArchive(volumes: RARFileVolumes(first: source)), passwordGiven: false, to: roomy, limit: 1_300)
        XCTAssertEqual(try contents(of: "sound.txt", in: try XCTUnwrap(Archive.openedForReading(at: roomy))), Array("these will".utf8))
        XCTAssertLessThan(try Data(contentsOf: roomy).count, 1_000)
        let tight = folder.appendingPathComponent("tight.zip")
        XCTAssertThrowsError(
            try ArchiveStandIn.writeStandIn(of: RARArchive(volumes: RARFileVolumes(first: source)), passwordGiven: false, to: tight, limit: 1_000)
        ) { XCTAssertEqual($0 as? RARError, .tooLarge(.member)) }
    }

    func testFoldersAreKeptAndLinksLeftOut() throws {
        let archive = try ArchiveStandIn.temporaryArchive(ofFileAt: RARSamples.url("flat_links.rar"))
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
        let archive = try ArchiveStandIn.temporaryArchive(ofFileAt: write(bytes, named: "spoiled.rar"))

        let spoiled = try XCTUnwrap(archive.file(at: "spoiled.txt"))
        XCTAssertEqual(spoiled.uncompressedSize, 0, "nothing of a member that failed its check is kept")
        XCTAssertEqual(spoiled.checksum, ArchiveStandIn.failedEntryChecksum)
        XCTAssertNotEqual(try ArchiveEntryReader.read(spoiled, in: archive).checksum, spoiled.checksum)
        XCTAssertEqual(try contents(of: "sound.txt", in: archive), Array("these will".utf8))
    }

    /// The file importer refuses the whole archive and names the first
    /// volume needed, even though log descriptions omit the name (B281).
    func testWhatNoDecoderReadsRefusesTheWholeArchive() throws {
        XCTAssertThrowsError(try ArchiveStandIn.temporaryArchive(ofFileAt: RARSamples.url("algorithm_version_2.rar"))) {
            XCTAssertEqual($0 as? RARError, .unsupported(.compression(version: 2)))
        }
        XCTAssertThrowsError(try ArchiveStandIn.temporaryArchive(ofFileAt: RARSamples.url("multivol.part2.rar"))) {
            let refusal = $0 as? RARError
            XCTAssertEqual(refusal, .missingVolumeNamed("multivol.part1.rar"))
            XCTAssertEqual(refusal?.description, RARError.missingVolume.description)
        }
    }

    func testOnlyAFilesFirstBytesSayWhetherItIsARARArchive() throws {
        XCTAssertTrue(ArchiveStandIn.isRAR(fileAt: try RARSamples.url("stored.rar")))
        XCTAssertTrue(ArchiveStandIn.isRAR(fileAt: try RARSamples.url("ext_time_rar420.rar")))
        XCTAssertFalse(ArchiveStandIn.isRAR(fileAt: try formatSampleURL("cbz/harbour-notices.cbz")))
        XCTAssertFalse(ArchiveStandIn.isRAR(fileAt: URL(fileURLWithPath: "/Users/reader/no-such-file.rar")))
        XCTAssertFalse(ArchiveStandIn.isRAR(fileAt: try write([], named: "empty.rar")))
    }

    func testEveryRefusalHasASentenceAndALogLineWithoutNames() {
        let refusals: [RARError] = [
            .notRAR, .damaged(.header), .truncated, .checksumMismatch, .passwordRequired, .wrongPassword,
            .wrongPasswordOrDamaged, .unsupported(.compression(version: 29)), .tooLarge(.dictionary), .missingVolume,
            .missingVolumeNamed("a.part2.rar")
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
    }

    // MARK: - Protected Archives

    func testAProtectedArchivesStandInNeedsItsPassword() throws {
        let locked = try RARSamples.url("password_aes.rar")
        XCTAssertTrue(ArchiveStandIn.isProtected(fileAt: locked))
        XCTAssertFalse(ArchiveStandIn.isProtected(fileAt: try RARSamples.url("stored.rar")))
        XCTAssertFalse(ArchiveStandIn.isProtected(fileAt: try formatSampleURL("cbz/harbour-notices.cbz")))
        // Encrypted headers hide even the names.
        XCTAssertTrue(ArchiveStandIn.isProtected(fileAt: try RARSamples.url("header_encrypted.rar")))
        XCTAssertTrue(ArchiveStandIn.isProtected(fileAt: try RARSamples.url("header_rar300_password.rar")))

        XCTAssertThrowsError(try ArchiveStandIn.temporaryArchive(ofFileAt: locked)) { XCTAssertEqual($0 as? RARError, .passwordRequired) }
        let plain = try Archive(data: ArchiveStandIn.plainArchive(ofFileAt: locked, password: Secret("password")), accessMode: .read)
        XCTAssertEqual(try contents(of: "hello.txt", in: plain), Array("Hello, RAR 5.0 fixture world.\n".utf8))
        XCTAssertThrowsError(try ArchiveStandIn.plainArchive(ofFileAt: locked, password: Secret("Password"))) {
            XCTAssertEqual($0 as? RARError, .wrongPassword)
        }
        // RAR 3 cannot tell a wrong password from damage, and says so.
        XCTAssertThrowsError(try ArchiveStandIn.plainArchive(ofFileAt: RARSamples.url("header_rar300_password.rar"), password: Secret("wrong"))) {
            XCTAssertEqual($0 as? RARError, .wrongPasswordOrDamaged)
        }
    }

    func testALockedComicIsFoundUnlockedReadAndLetGo() throws {
        let comic = try comic(named: "locked.cbr", protected: true)
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: comic, format: .comic), .ownArchive)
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
        XCTAssertTrue(ArchiveStandIn.isRAR(fileAt: comic))
    }

    func testAWrongPasswordForARAR3ComicSaysItMayBeDamage() throws {
        let comic = try copyOfFormatSample("rar/header_rar300_password.rar", named: "old.cbr")
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: comic, format: .comic), .ownArchive)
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
        let collection = try CollectionArchive(of: rar, questions: nil, isCancelled: { false })
        defer { collection.remove() }
        let standIn = try XCTUnwrap(collection.zipURL)
        XCTAssertEqual(standIn.lastPathComponent, "Two Books.zip")
        XCTAssertEqual(collection.original, rar)

        let result = try FileImportService.importZip(from: standIn)
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.books.map(\.title).sorted(), ["first", "second"])
        XCTAssertEqual(result.nonBookFiles.countsByExtension, ["dat": 1])

        // The stand-in is gone with its folder once the import lets it go.
        collection.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: standIn.path))
    }

    func testAComicsNamesAndPagesUnpackItsRARArchiveOnce() throws {
        let url = try comic(named: "Harbour Notices.cbr")
        let before = ArchiveStandIn.RecentStandIn.madeCount
        // An import reads the comic's names, then its pages.
        _ = try PageImageArchive.metadata(ofArchiveAt: url)
        XCTAssertFalse(try PageImageArchive(url: url).pages.isEmpty)
        XCTAssertEqual(ArchiveStandIn.RecentStandIn.madeCount, before + 1)
        // A file changed since is unpacked again.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3_600)], ofItemAtPath: url.path)
        XCTAssertFalse(try PageImageArchive(url: url).pages.isEmpty)
        XCTAssertEqual(ArchiveStandIn.RecentStandIn.madeCount, before + 2)
    }

    func testAStandInsImportNamesTheRARArchiveNotItsStandIn() throws {
        let rar = try write(RAR5Builder.archive([
            RAR5Builder.file("first.txt", data: Array("The first book.\n".utf8))
        ]), named: "One Book.rar")
        let collection = try CollectionArchive(of: rar, questions: nil, isCancelled: { false })
        defer { collection.remove() }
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
        let plain = try CollectionArchive(of: zip, questions: nil, isCancelled: { false })
        XCTAssertEqual(plain.zipURL, zip)
        XCTAssertNil(plain.original)
        let locked = try copyOfFormatSample("rar/password_aes.rar")
        // With no one to ask for its password, as before FR65.
        XCTAssertThrowsError(try CollectionArchive(of: locked, questions: nil, isCancelled: { false })) {
            XCTAssertEqual($0 as? RARError, .passwordRequired)
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The RAR archive is protected by a password.")
        }
        // A cancelled unpacking stops as a ZIP's extraction does.
        XCTAssertThrowsError(try CollectionArchive(of: copyOfFormatSample("rar/m3_default.rar"), questions: nil, isCancelled: { true })) {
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
