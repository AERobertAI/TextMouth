import os
import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// An import's archives are measured from their central directories before
/// anything is extracted, and held to documented limits on their declared
/// total, their entries, and the disk's free space; what extraction then
/// writes is charged against what they declared (TODO I05). Tests use tiny
/// limits and a free-space figure of their own.
final class ArchiveBudgetTests: XCTestCase {

    // MARK: - Limits

    /// Each automatic attempt opens a new reader. Resetting the allowance
    /// at that boundary would make a long list of remembered passwords
    /// multiply the work for one book.
    func testReopeningAnArchiveKeepsTheWorkAlreadySpent() throws {
        let rar = ArchiveKeyBudget(rounds: 1)
        try rar.sharing {
            _ = try RARKeys(password: "a").rar5Key(.cipher, salt: [1], exponent: 0)
        }
        XCTAssertThrowsError(try rar.sharing {
            try RARKeys(password: "b").rar5Key(.cipher, salt: [1], exponent: 0)
        }) { XCTAssertEqual($0 as? RARError, .tooLarge(.keyDerivations)) }
        XCTAssertTrue(rar.refused)

        let seven = ArchiveKeyBudget(rounds: 1)
        try seven.sharing { _ = try SevenZipKeys(password: "a").cipher(forProperties: [0]) }
        XCTAssertThrowsError(try seven.sharing {
            try SevenZipKeys(password: "b").cipher(forProperties: [0])
        }) { XCTAssertEqual($0 as? SevenZipError, .tooLarge(.keyDerivations)) }
        XCTAssertTrue(seven.refused)
        // A new decision by the listener starts a fresh allowance.
        XCTAssertNoThrow(try SevenZipKeys(password: "b").cipher(forProperties: [0]))
    }

    /// Swift compares the two spellings as equal. A file can distinguish
    /// their encoded bytes, and both spellings share one work allowance.
    func testArchiveUnicodeFormsShareOneAllowance() throws {
        let typed = "café"
        let decomposed = Array(typed.decomposedStringWithCanonicalMapping.utf8)
        let budget = ArchiveKeyBudget(rounds: 1)
        var attempts: [[UInt8]] = []
        let allowedAgain = try budget.sharing {
            try ArchiveStandIn.withEachForm(of: Secret(typed)) { form -> Bool in
                attempts.append(Array(form.utf8))
                let allowed = ArchiveKeyBudget.forAttempt().spend(1)
                guard form.utf8.elementsEqual(decomposed) else { throw RARError.wrongPassword }
                return allowed
            }
        }
        XCTAssertEqual(attempts, [Array(typed.utf8), decomposed])
        XCTAssertFalse(allowedAgain)
        XCTAssertTrue(budget.refused)
    }

    /// The 7z reader must forget its own encoded password with its cache.
    /// An intentionally empty password still differs from a cleared one.
    func testClearingSevenZipKeysAlsoForgetsThePassword() throws {
        let keys = SevenZipKeys(password: "", roundBudget: 4)
        _ = try keys.cipher(forProperties: [0])
        keys.wipe()
        XCTAssertThrowsError(try keys.cipher(forProperties: [0])) { XCTAssertEqual($0 as? SevenZipError, .passwordRequired) }
        XCTAssertThrowsError(try keys.cipher(forProperties: [1])) { XCTAssertEqual($0 as? SevenZipError, .passwordRequired) }
    }

    /// Even a one-byte file must fit with its ZIP headers and directory.
    /// Shrink the allowance instead of creating a large protected book.
    func testProtectedStandInIncludesTheDirectoryInItsMemoryLimit() throws {
        #if os(iOS)
        XCTAssertEqual(ArchiveStandIn.largestInMemory, 256 << 20)
        #else
        XCTAssertEqual(ArchiveStandIn.largestInMemory, 512_000_000)
        #endif
        let bytes = RAR5Builder.archive([RAR5Builder.file("x", data: [1])])
        let archive = try RARSamples.open(volumeBytes: [bytes])
        // Header and name, data, descriptor, directory and name, end record.
        let exact: Int64 = 31 + 1 + 16 + 47 + 22
        XCTAssertTrue(ArchiveStandIn.fits(archive, limit: exact))
        XCTAssertFalse(ArchiveStandIn.fits(archive, limit: exact - 1))
        XCTAssertEqual(try ArchiveStandIn.plainArchive(of: archive, limit: exact).count, Int(exact))
        XCTAssertThrowsError(try ArchiveStandIn.plainArchive(of: archive, limit: exact - 1)) {
            XCTAssertEqual($0 as? RARError, .tooLarge(.member))
        }
    }

    /// The estimate decides whether to extract directly. A folder needs a
    /// slash in each header, and even a ZIP without entries has an end record.
    func testStandInCountsEachFolderSlashAndTheEmptyDirectory() throws {
        let empty = try RARSamples.open(volumeBytes: [RAR5Builder.archive([])])
        XCTAssertTrue(ArchiveStandIn.fits(empty, limit: 22))
        XCTAssertFalse(ArchiveStandIn.fits(empty, limit: 21))
        for name in ["café", "café/"] {
            let entry = RAR5Builder.file(name, data: [], isDirectory: true)
            let archive = try RARSamples.open(volumeBytes: [RAR5Builder.archive([entry])])
            let exact = Int64(try ArchiveStandIn.plainArchive(of: archive).count)
            XCTAssertEqual(exact, 126)
            XCTAssertTrue(ArchiveStandIn.fits(archive, limit: exact))
            XCTAssertFalse(ArchiveStandIn.fits(archive, limit: exact - 1))
        }
    }

    /// Count a waiting program's global data with a small window and
    /// simulated lengths. A solid member inherits both queue and charge.
    func testRARFiltersCanHoldOnlyOneWindowOfGlobalData() throws {
        var window = RARWindow(size: 0)
        let block = 4_096
        let noChange: RARFilter = { _, _ in }
        for _ in 0..<(window.size / block) {
            try window.queueFilter(offset: 0, length: 1, globalBytes: block, apply: noChange)
        }
        window.startMember(reset: false)
        XCTAssertThrowsError(try window.queueFilter(offset: 0, length: 1, globalBytes: 1, apply: noChange)) {
            XCTAssertEqual($0 as? RARError, .tooLarge(.filters))
        }
        // A program without global data still fits. Consuming one entry
        // makes room for exactly the bytes it held.
        try window.queueFilter(offset: 0, length: 1, apply: noChange)
        window.removeNextFilter()
        try window.queueFilter(offset: 0, length: 1, globalBytes: block, apply: noChange)
        XCTAssertThrowsError(try window.queueFilter(offset: 0, length: 1, globalBytes: 1, apply: noChange))
        window.startMember(reset: true)
        try window.queueFilter(offset: 0, length: 1, globalBytes: block, apply: noChange)
    }

    /// A stream may define and discard programs throughout a solid run.
    /// The app's decoder must never build a list of past definitions.
    func testRARFilterRecordingIsOffByDefault() {
        XCTAssertNil(RAR29Decoder().definedFilters)
    }

    /// With no declared size a filter can leave the output exactly at
    /// the limit. A later byte must still count after the empty piece.
    func testEmptyFilteredOutputDoesNotExceedTheRARLimit() throws {
        /// Discard the second byte of a member whose first byte fills the limit.
        func unpack(_ bytes: [UInt8]) throws -> [UInt8] {
            let decoder = ScriptedRARDecoder(members: [[
                .filter(offset: 1, length: 1) { stretch, _ in stretch.removeAll() },
                .literal(bytes)
            ]])
            let unpacker = RARUnpacker(decoder: decoder, version: .v50, windowSize: 0, solidArchive: false)
            return try RARScript.unpack(unpacker, unpackedSize: nil, limit: 1)
        }
        XCTAssertEqual(try unpack([7, 8]), [7])
        XCTAssertThrowsError(try unpack([7, 8, 9])) { XCTAssertEqual($0 as? RARError, .tooLarge(.member)) }
    }

    /// A failed read is temporary, whether it happens in the header or
    /// later in the packed bytes. A real end of file still means damage.
    func testASevenZipReadFailureNamesTheArchiveAndCanBeRetried() throws {
        /// A source whose length is known but whose reads fail.
        struct Unavailable: ArchiveVolume {
            let byteCount: Int64 = 100

            /// Only the file system fails. No malformed bytes are involved.
            func bytes(at offset: Int64, count: Int) throws -> [UInt8] { throw CocoaError(.fileReadNoPermission) }
        }
        let source = Unavailable()
        let stream = SevenZipPackStream(volume: source, offset: 32, size: 1)
        let reads: [() throws -> Void] = [{ _ = try SevenZipArchive(volume: source) }, { _ = try stream.read() }]
        for read in reads {
            XCTAssertThrowsError(try read()) { error in
                XCTAssertTrue(error.localizedDescription.contains("7z"))
                XCTAssertTrue(error.localizedDescription.contains(CocoaError(.fileReadNoPermission).localizedDescription))
                XCTAssertFalse(ReaderRefusal.isLasting(error))
                XCTAssertFalse(ReaderRefusal.canMeanMissing(error))
                if let failure = error as? SevenZipError {
                    XCTAssertEqual(UnlockFailure(archive: failure).words, SevenZipWording.readFailed)
                } else {
                    XCTFail("A 7z read failed without a 7z refusal")
                }
            }
        }
        let cut = SevenZipPackStream(volume: ArchiveMemoryVolume(data: []), offset: 0, size: 1)
        XCTAssertThrowsError(try cut.read()) { XCTAssertEqual($0 as? SevenZipError, .truncated) }
        let missing = try makeSandboxDirectory("missing-7z").appendingPathComponent("absent.7z")
        XCTAssertThrowsError(try SevenZipArchive(fileAt: missing)) { error in
            XCTAssertTrue(ReaderRefusal.canMeanMissing(error))
            XCTAssertFalse(ReaderRefusal.isLasting(error))
            XCTAssertTrue(error.localizedDescription.contains("7z"))
        }
    }

    /// RAR can list a name too long for a ZIP record. The temporary ZIP
    /// cannot represent it, even though another copy would read the same.
    func testANameTheTemporaryZIPCannotHoldIsNotDamage() throws {
        let reason = "A file name in this archive is empty or too long for TextMouth to use."
        // A trailing slash in the ZIP must not supply a missing folder name.
        for (name, folder) in [("", false), ("", true), (String(repeating: "é", count: 32_768), false)] {
            let bytes = RAR5Builder.archive([RAR5Builder.file(name, data: folder ? [] : [1], isDirectory: folder)])
            let archive = try RARSamples.open(volumeBytes: [bytes])
            let file = try makeSandboxDirectory("stand-in-name").appendingPathComponent("copy.zip")
            XCTAssertThrowsError(try ArchiveStandIn.writeStandIn(of: archive, passwordGiven: false, to: file)) {
                XCTAssertEqual(($0 as? RARError)?.errorDescription, reason)
            }
        }
        XCTAssertEqual(UnlockFailure(archive: SevenZipError.unusableName).words, reason)
        XCTAssertEqual(TarError.unusableName.errorDescription, reason)
    }

    /// Only a comic uses the single-book RAR password panel. Collecting
    /// its missing volumes would still leave an unreadable split comic.
    func testUnlockKeepsAnArchivesReasonForRefusing() {
        XCTAssertEqual(UnlockFailure(archive: RARError.tooLarge(.member)), .tooLarge)
        XCTAssertEqual(UnlockFailure(archive: SevenZipError.tooLarge(.dictionary)).words, TarWording.tooLarge)
        XCTAssertEqual(UnlockFailure(archive: RARError.missingVolume).words, PageImageWording.splitArchive)
        XCTAssertEqual(UnlockFailure(archive: RARError.missingVolumeNamed("part2.rar")).words, PageImageWording.splitArchive)
        XCTAssertEqual(UnlockFailure(archive: RARError.unsupported(.oldFormat)), .unsupported)
    }

    /// Two entries that would land on the same file stop a direct import.
    /// The first file is untouched and the message names what collided.
    func testDirectExtractionNamesTheRepeatedFile() throws {
        let bytes = RAR5Builder.archive([RAR5Builder.file("note.txt", data: [1]), RAR5Builder.file("note.txt", data: [2])])
        let archive = try RARSamples.open(volumeBytes: [bytes])
        let folder = try makeSandboxDirectory("archive-repeated-file")
        XCTAssertThrowsError(try ArchiveExtractor.extract(ownArchive: archive, into: folder, budget: ArchiveBudget(limits: Self.limits()))) {
            XCTAssertEqual(($0 as? FileImportError)?.errorDescription, "Two items in the archive have the same name, “note.txt”.")
        }
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("note.txt")), Data([1]))
    }

    /// A path in the next entry may need the first file as its folder.
    /// The listener needs the conflicting name, not the name inside it.
    func testAnEntryNeedsAnExistingFileAsItsFolder() throws {
        try checkFolderCollision(at: "notes/page.txt")
        try checkFolderCollision(at: "notes/section/one/page.txt")
    }

    /// An intervening folder must not hide the file in the way.
    private func checkFolderCollision(at path: String) throws {
        let entries = [("notes", Data([1])), (path, Data([2]))]
        let zip = try makeTemporaryZip(prefix: "ArchiveFolder", orderedEntries: entries.map { TestZIPEntry($0.0, $0.1) })
        defer { try? FileManager.default.removeItem(at: zip) }
        let bytes = RAR5Builder.archive(entries.map { RAR5Builder.file($0.0, data: Array($0.1)) })
        let rar = try RARSamples.open(volumeBytes: [bytes])
        let folder = try makeSandboxDirectory("archive-folder")
        /// Exercise each extractor in its own empty folder.
        func check(_ kind: String, extract: (URL, ArchiveBudget) throws -> Void) throws {
            let destination = folder.appendingPathComponent(kind, isDirectory: true)
            XCTAssertThrowsError(try extract(destination, ArchiveBudget(limits: Self.limits())), kind) {
                XCTAssertEqual(($0 as? FileImportError)?.errorDescription, "Two items in the archive have the same name, “notes”.", "\(kind) \(path)")
            }
            XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("notes")), Data([1]), kind)
        }
        try check("ZIP") { try ArchiveExtractor.extract(archiveAt: zip, into: $0, budget: $1) }
        try check("RAR") { try ArchiveExtractor.extract(ownArchive: rar, into: $0, budget: $1) }
    }

    /// While making the plain copy, the limit also applies to a later
    /// track, even a plain member beside a protected one. Only its size
    /// matters, so a plain ZIP exercises admission on both platforms.
    func testAProtectedCollectionsPlainCopyReportsTheTrackLimit() throws {
        let zip = try makeTemporaryZip(prefix: "TrackLimit", orderedEntries: [
            TestZIPEntry("ncc.html", Data(count: 1)), TestZIPEntry("track.mp3", Data(count: 5))
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        let file = try makeSandboxDirectory("TrackLimit").appendingPathComponent("copy.zip")
        let limits = ArchiveEntryLimits(audio: 4, text: 10)
        XCTAssertThrowsError(try ArchiveEntryLimits.$current.withValue(limits) {
            try ZipDecryptor.writePlainArchive(ofFileAt: zip, password: Secret("unused"), to: file)
        }) { error in
            XCTAssertEqual(error as? ZipDecryptor.Failure, .tooLarge)
        }
    }

    /// The documented limits: 8 GB for archives holding audio or other
    /// archives, 2 GB for the rest, 10,000 entries, one level of archives
    /// inside the archive, and 1 GB kept free.
    func testStandardLimitsAreTheDocumentedOnes() {
        let limits = ArchiveLimits.standard

        XCTAssertEqual(limits.audioArchiveExpansion, 8_000_000_000)
        XCTAssertEqual(limits.otherArchiveExpansion, 2_000_000_000)
        XCTAssertEqual(limits.maximumEntries, 10_000)
        XCTAssertEqual(limits.maximumNestingDepth, 1)
        XCTAssertEqual(limits.freeSpaceReserve, 1_000_000_000)
        XCTAssertEqual(ArchiveFigures.size(limits.audioArchiveExpansion), ArchiveFigures.size(8_000_000_000))
    }

    /// Free space is reported for a location that does not exist yet, from
    /// the volume of its nearest existing folder.
    func testFreeSpaceIsReportedForALocationNotYetMade() throws {
        let existing = try makeSandboxDirectory("archive-budget-free-space")
        let notYetMade = existing.appendingPathComponent("extract/archive/inner", isDirectory: true)

        let free = try XCTUnwrap(ArchiveLimits.volumeFreeSpace(at: notYetMade))

        XCTAssertGreaterThan(free, 0)
        XCTAssertNotNil(ArchiveLimits.standard.freeSpace(notYetMade))
    }

    // MARK: - Reclaiming temporary archive space at launch (B46)

    /// The name an earlier launch left in the temporary folder.
    private func standInFile(in folder: URL) -> URL {
        folder.appendingPathComponent("rar-\(UUID().uuidString).zip")
    }

    /// Exercise the library's background startup sweep in the hosted
    /// sandbox, without starting unrelated library maintenance.
    @MainActor
    func testStartupRemovesAnAbandonedStandIn() throws {
        let file = standInFile(in: HostedTestSandbox.home)
        try FileManager.default.createDirectory(at: HostedTestSandbox.home, withIntermediateDirectories: true)
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        LibraryViewModel(initializeServices: false).removeLeftoverArchiveExtractions()

        XCTAssertTrue(eventually(within: 20) { !FileManager.default.fileExists(atPath: file.path) },
                      "The startup sweep left \(file.lastPathComponent) behind")
    }

    /// Each stand-in the sweep removes is logged once, by TextMouth's own
    /// name for it and its size, as the extraction directories' sweep logs
    /// each of its own; one it keeps is not logged.
    func testStandInSweepLogsWhatItRemoves() throws {
        let folder = try makeSandboxDirectory("stand-in-log")
        let abandoned = standInFile(in: folder)
        try Data(count: 3).write(to: abandoned)
        let writing = standInFile(in: folder)
        let output = try FileArchiveOutput(creatingLockedFileAt: writing)
        defer { output.close() }

        ArchiveStandIn.removeLeftovers(in: folder)

        XCTAssertEqual(
            debugLogLines(containing: "ARCHIVE_STAND_IN_REMOVED: \(abandoned.lastPathComponent): 3 bytes left by an earlier launch").count,
            1
        )
        XCTAssertEqual(debugLogLines(containing: writing.lastPathComponent), [], "a stand-in being written was logged")
        XCTAssertEqual(debugLogLines(containing: folder.path), [], "the log named the temporary folder by its absolute path")
    }

    /// A ZIP of another name, a lookalike folder and a link are never
    /// stand-ins. A matching file inside the folder is outside the sweep.
    func testStandInSweepKeepsOtherTemporaryItems() throws {
        let folder = try makeSandboxDirectory("stand-ins")
        let manager = FileManager.default
        let id = UUID().uuidString
        let otherNames = ["rar-not-a-uuid.zip", "rar-\(id).zip.bak", "book-\(id).zip", "rar-\(id).ZIP", "rar-\(id).zip.making"]
        for name in otherNames { try Data([1]).write(to: folder.appendingPathComponent(name)) }
        let directory = standInFile(in: folder)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        let nested = standInFile(in: directory)
        try Data([2]).write(to: nested)
        let link = standInFile(in: folder)
        try manager.createSymbolicLink(at: link, withDestinationURL: nested)
        let abandoned = standInFile(in: folder)
        try Data().write(to: abandoned)

        ArchiveStandIn.removeLeftovers(in: folder)

        let expected = otherNames + [directory.lastPathComponent, link.lastPathComponent]
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), expected.sorted())
        XCTAssertEqual(try Data(contentsOf: nested), Data([2]))
    }

    /// A stop between a stand-in's making and its renaming leaves it under its
    /// first name (B89). The sweep clears it once it is an hour old: the writer
    /// of a newer one may be about to lock it, and one that is locked is in use.
    func testAStandInStoppedBeforeItsRenamingIsClearedOnceItIsOld() throws {
        let folder = try makeSandboxDirectory("stand-in-stopped")
        let manager = FileManager.default
        /// A file under the first name of `standIn`, last written `age` seconds ago.
        func making(_ standIn: String, age: TimeInterval) throws -> String {
            let file = folder.appendingPathComponent(standIn).appendingPathExtension(FileArchiveOutput.makingExtension)
            try Data().write(to: file)
            try manager.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: file.path)
            return file.lastPathComponent
        }
        let old = try making(standInFile(in: folder).lastPathComponent, age: 3_700)
        let inUse = try making(standInFile(in: folder).lastPathComponent, age: 3_700)
        let kept = try [
            inUse, making(standInFile(in: folder).lastPathComponent, age: 0), making(standInFile(in: folder).lastPathComponent, age: 3_500),
            // The clock was set back since.
            making(standInFile(in: folder).lastPathComponent, age: -3_700), making("rar-not-a-uuid.zip", age: 3_700),
        ]
        let descriptor = open(folder.appendingPathComponent(inUse).path, O_RDONLY | O_EXLOCK | O_NONBLOCK)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        defer { close(descriptor) }

        ArchiveStandIn.removeLeftovers(in: folder)

        // An iPhone goes by no lock, and clears an old one though it is held (`FileLocks`).
        let expected = kept.filter { FileLocks.areTaken || $0 != inUse }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), expected.sorted(), "\(old) should be cleared")
    }

    /// A writer owns its file even before the first byte and before it can
    /// enter the cache. Closing without unlinking simulates a quick quit.
    func testStandInSweepSkipsAWriterUntilItCloses() throws {
        let folder = try makeSandboxDirectory("stand-in-writer")
        let file = standInFile(in: folder)
        let output = try FileArchiveOutput(creatingLockedFileAt: file)
        ArchiveStandIn.removeLeftovers(in: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "Removed a ZIP being written")
        output.close()
        ArchiveStandIn.removeLeftovers(in: folder)
        // A Mac's lock ended with the handle; an iPhone's one process still has the file.
        XCTAssertEqual(FileManager.default.fileExists(atPath: file.path), !FileLocks.areTaken, "the sweep after the writer closed")
    }

    /// An iPhone takes no lock, so its sweep leaves what this process made,
    /// and only that: a stand-in an earlier launch left goes (B271).
    func testAStandInSweepWithoutLocksKeepsThisProcessesAlone() throws {
        let folder = try makeSandboxDirectory("stand-in-unlocked")
        let made = standInFile(in: folder)
        let output = try FileArchiveOutput(creatingLockedFileAt: made)
        output.close()
        let abandoned = standInFile(in: folder)
        try Data().write(to: abandoned)

        ArchiveStandIn.removeLeftovers(in: folder, locked: false)

        XCTAssertTrue(FileManager.default.fileExists(atPath: made.path), "removed a stand-in this process made")
        XCTAssertFalse(FileManager.default.fileExists(atPath: abandoned.path), "kept a stand-in an earlier launch left")
    }

    /// Another copy's launch sweep can run at any instant, also between the
    /// making of a stand-in's file and its lock (B89). A race, so it is run
    /// many times: made under the swept name, about 1 in 4,000 was refused or
    /// removed.
    func testAStandInIsNeverSweptAwayWhileItIsMade() throws {
        let folder = try makeSandboxDirectory("stand-in-race")
        let stop = OSAllocatedUnfairLock(initialState: false)
        let stopped = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            while !stop.withLock({ $0 }) { ArchiveStandIn.removeLeftovers(in: folder) }
            stopped.signal()
        }
        defer {
            stop.withLock { $0 = true }
            XCTAssertEqual(stopped.wait(timeout: .now() + 10), .success, "the sweep did not stop")
        }
        var lost = 0
        for _ in 0..<10_000 {
            let file = standInFile(in: folder)
            do {
                let output = try FileArchiveOutput(creatingLockedFileAt: file)
                if !FileManager.default.fileExists(atPath: file.path) { lost += 1 }
                try? FileManager.default.removeItem(at: file)
                output.close()
            } catch {
                lost += 1
            }
        }
        XCTAssertEqual(lost, 0, "stand-ins refused or removed as they were made")
    }

    /// The lock must survive the handoff from the writer to the cache.
    /// Reopen by name as the second read of a comic does. An already open
    /// descriptor would still work after an erroneous removal.
    func testStandInSweepKeepsTheArchiveAnImportWillReopen() throws {
        for sample in ["rar/stored.rar", "7z/tar-ppmd.7z", "tar/ustar.tar", "tar/books.tar.gz"] {
            let url = try copyOfFormatSample(sample)
            let source = try XCTUnwrap(ArchiveStandIn.RecentStandIn.Source(of: url))
            _ = try ArchiveStandIn.temporaryArchive(ofFileAt: url)
            ArchiveStandIn.removeLeftovers()
            XCTAssertNotNil(ArchiveStandIn.RecentStandIn.reopen(made: source), sample)
        }
    }

    // MARK: - Inspection

    /// Inspection counts every entry, folders included, and adds up the
    /// sizes they declare, without extracting anything.
    func testInspectionCountsEntriesAndDeclaredSizes() throws {
        let archive = try openArchive([
            .folder("Ferry/"),
            TestZIPEntry("Ferry/timetable.txt", Data(count: 100)),
            TestZIPEntry("Ferry/fares.txt", Data(count: 200)),
            TestZIPEntry("notes.txt", Data(count: 300))
        ])

        XCTAssertEqual(
            ArchiveInspection(of: archive),
            ArchiveInspection(entryCount: 4, declaredSize: 600, holdsAudioOrArchives: false)
        )
    }

    /// An archive holding an audio file, or another archive, which may hold
    /// audio, is recognized as such, whatever the case of its extension.
    func testInspectionNoticesAudioAndArchivesInside() throws {
        let cases: [(entries: [String], holdsAudioOrArchives: Bool)] = [
            (["notes.txt", "Tide Tables/part1.MP3"], true),
            (["notes.txt", "Collection.ZIP"], true),
            (["notes.txt", "chapter.xhtml"], false)
        ]
        for (names, expected) in cases {
            let archive = try openArchive(names.map { TestZIPEntry($0, Data(count: 10)) })
            XCTAssertEqual(ArchiveInspection(of: archive).holdsAudioOrArchives, expected, "\(names)")
        }
    }

    // MARK: - Sizes Past 64 Bits

    /// Declared sizes add up without trapping (audit U19): a sum past what
    /// 64 bits can count is the largest size, which no limit allows. The
    /// archives add sizes with Base's `clampedPlus`, the one saturating add.
    func testASizeSumPastSixtyFourBitsIsTheLargestSize() {
        XCTAssertEqual(Int64.max.clampedPlus(1), .max)
        XCTAssertEqual(Int64.max.clampedPlus(.max), .max)
    }

    /// A sum that fits is exact, up to the largest size itself.
    func testASizeSumThatFitsIsExact() {
        XCTAssertEqual(Int64(0).clampedPlus(0), 0)
        XCTAssertEqual(Int64(5).clampedPlus(7), 12)
        XCTAssertEqual((Int64.max - 1).clampedPlus(1), .max)
    }

    /// The helper's other directions, for `Int` and `Int64` alike: a sum or
    /// difference past the smallest value is held there.
    func testClampedArithmeticHoldsBothEndsForBothWidths() {
        XCTAssertEqual(Int64.min.clampedPlus(-1), .min)
        XCTAssertEqual(Int64.min.clampedMinus(1), .min)
        XCTAssertEqual(Int64.max.clampedMinus(-1), .max)
        XCTAssertEqual(Int.max.clampedPlus(1), .max)
        XCTAssertEqual(Int.min.clampedPlus(-1), .min)
        XCTAssertEqual(Int(10).clampedMinus(4), 6)
    }

    /// An archive whose entries each declare 0xFFFFFFFF bytes, the most a
    /// ZIP size field holds without ZIP64 (written into its headers, as a
    /// crafted archive declares it), is refused by the standard size limit
    /// with the total and the limit, before anything is extracted.
    func testEntriesDeclaringTheLargestPlainSizeAreRefusedBeforeExtraction() throws {
        let names = ["Ferry/timetable.txt", "Ferry/fares.txt", "notes.txt"]
        let made = try makeTemporaryZip(
            prefix: "ArchiveBudgetTests", orderedEntries: names.map { TestZIPEntry($0, Data(count: 10)) }
        )
        addTeardownBlock { try? FileManager.default.removeItem(at: made) }
        let sandbox = try makeSandboxDirectory("archive-budget-largest-size")
        let zip = sandbox.appendingPathComponent("Ferry Papers.zip")
        try FileManager.default.moveItem(at: made, to: zip)
        for name in names {
            try setRecordedSize(of: name, in: zip, to: 0xFFFF_FFFF)
        }
        let declared = Int64(names.count) * 0xFFFF_FFFF
        let limit = ArchiveLimits.standard.otherArchiveExpansion
        XCTAssertEqual(
            ArchiveInspection(of: try Archive(url: zip, accessMode: .read)),
            ArchiveInspection(entryCount: names.count, declaredSize: declared, holdsAudioOrArchives: false)
        )
        let destination = sandbox.appendingPathComponent("Extracted", isDirectory: true)

        XCTAssertThrowsError(
            try ArchiveExtractor.extract(archiveAt: zip, into: destination, budget: ArchiveBudget(limits: .standard))
        ) { error in
            XCTAssertEqual(
                error as? ArchiveBudgetError,
                .expandsPastLimit(declared: declared, limit: limit, holdsAudioOrArchives: false, withNestedArchives: false)
            )
            XCTAssertEqual(
                error.localizedDescription,
                "The archive expands to \(ArchiveFigures.size(declared)), more than the "
                    + "\(ArchiveFigures.size(limit)) TextMouth extracts from archives without audio."
            )
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path), "nothing may be extracted")
    }

    // MARK: - Admission

    /// An archive within every limit is admitted, and its figures counted.
    func testArchiveWithinEveryLimitIsAdmitted() throws {
        let budget = ArchiveBudget(limits: Self.limits())

        try budget.admit(Self.inspection(entries: 3, size: 900), extractingInto: Self.destination)

        XCTAssertEqual(budget.entryTotal, 3)
        XCTAssertEqual(budget.declaredTotal, 900)
        XCTAssertEqual(budget.admittedArchives, 1)
    }

    /// An archive declaring more than the limit is refused, the message
    /// stating its total and the limit.
    func testDeclaredTotalPastTheLimitIsRefusedWithTheFigures() {
        let budget = ArchiveBudget(limits: Self.limits(other: 1_000))

        XCTAssertThrowsError(try budget.admit(Self.inspection(size: 1_500), extractingInto: Self.destination)) { error in
            XCTAssertEqual(
                error as? ArchiveBudgetError,
                .expandsPastLimit(declared: 1_500, limit: 1_000, holdsAudioOrArchives: false, withNestedArchives: false)
            )
            XCTAssertEqual(
                error.localizedDescription,
                "The archive expands to \(ArchiveFigures.size(1_500)), more than the "
                    + "\(ArchiveFigures.size(1_000)) TextMouth extracts from archives without audio."
            )
        }
    }

    /// An archive holding audio or archives is held to the larger limit.
    func testArchiveHoldingAudioIsHeldToTheAudioLimit() throws {
        let limits = Self.limits(audio: 2_000, other: 1_000)

        try ArchiveBudget(limits: limits).admit(
            Self.inspection(size: 1_500, holdsAudioOrArchives: true),
            extractingInto: Self.destination
        )
        XCTAssertThrowsError(
            try ArchiveBudget(limits: limits).admit(
                Self.inspection(size: 2_500, holdsAudioOrArchives: true),
                extractingInto: Self.destination
            )
        ) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "The archive expands to \(ArchiveFigures.size(2_500)), more than the "
                    + "\(ArchiveFigures.size(2_000)) TextMouth extracts from archives holding audio or other archives."
            )
        }
    }

    /// An archive holding more entries than the limit is refused, the
    /// message stating its count and the limit.
    func testEntryCountPastTheLimitIsRefusedWithTheFigures() {
        let budget = ArchiveBudget(limits: Self.limits(entries: 3))

        XCTAssertThrowsError(try budget.admit(Self.inspection(entries: 4), extractingInto: Self.destination)) { error in
            XCTAssertEqual(error as? ArchiveBudgetError, .tooManyEntries(count: 4, limit: 3, withNestedArchives: false))
            XCTAssertEqual(
                error.localizedDescription,
                "The archive holds 4 files and folders, more than the 3 TextMouth extracts in one import."
            )
        }
    }

    /// Archives found inside the archive count toward the same totals, and
    /// a refusal then says so.
    func testArchivesInsideCountTowardTheSameTotals() throws {
        let budget = ArchiveBudget(limits: Self.limits(other: 1_000, entries: 5))
        try budget.admit(Self.inspection(entries: 2, size: 600), extractingInto: Self.destination)

        XCTAssertThrowsError(
            try budget.admit(Self.inspection(entries: 2, size: 600), extractingInto: Self.destination, nestedArchive: "Inner.zip")
        ) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "Together with the archives inside it, the archive expands to \(ArchiveFigures.size(1_200)), "
                    + "more than the \(ArchiveFigures.size(1_000)) TextMouth extracts from archives without audio."
            )
        }
        XCTAssertThrowsError(
            try budget.admit(Self.inspection(entries: 4, size: 10), extractingInto: Self.destination, nestedArchive: "Inner.zip")
        ) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "Together with the archives inside it, the archive holds 6 files and folders, "
                    + "more than the 5 TextMouth extracts in one import."
            )
        }
    }

    /// An archive inside that holds audio or archives raises the import's
    /// limit to the audio one.
    func testArchiveInsideHoldingAudioRaisesTheLimit() throws {
        let budget = ArchiveBudget(limits: Self.limits(audio: 2_000, other: 1_000))
        try budget.admit(Self.inspection(size: 600), extractingInto: Self.destination)

        try budget.admit(
            Self.inspection(size: 900, holdsAudioOrArchives: true),
            extractingInto: Self.destination,
            nestedArchive: "Lectures.zip"
        )

        XCTAssertEqual(budget.declaredTotal, 1_500)
        XCTAssertTrue(budget.holdsAudioOrArchives)
    }

    /// An archive that would leave less than the reserve free on the disk it
    /// extracts to is refused, the message stating what it needs, what is
    /// free, and the reserve; the disk is asked about the destination.
    func testShortageOfFreeSpaceIsRefusedWithTheFigures() {
        let destination = Self.destination
        let budget = ArchiveBudget(limits: Self.limits(reserve: 1_000, freeSpace: { $0 == destination ? 1_500 : nil }))

        XCTAssertThrowsError(try budget.admit(Self.inspection(size: 600), extractingInto: destination)) { error in
            XCTAssertEqual(
                error as? ArchiveBudgetError,
                .notEnoughSpace(nestedArchive: nil, needed: 600, available: 1_500, reserve: 1_000)
            )
            XCTAssertEqual(
                error.localizedDescription,
                "The archive expands to \(ArchiveFigures.size(600)), but the disk holding the TextMouth library "
                    + "has only \(ArchiveFigures.size(1_500)) free, and TextMouth keeps "
                    + "\(ArchiveFigures.size(1_000)) of it free. Free up space, then import it again."
            )
        }
        XCTAssertNoThrow(try budget.admit(Self.inspection(size: 500), extractingInto: destination))
    }

    /// A shortage met by an archive found inside the archive names it.
    func testShortageOfFreeSpaceForAnArchiveInsideNamesIt() throws {
        let budget = ArchiveBudget(limits: Self.limits(reserve: 100, freeSpace: { _ in 500 }))
        try budget.admit(Self.inspection(size: 300), extractingInto: Self.destination)

        XCTAssertThrowsError(
            try budget.admit(Self.inspection(size: 450), extractingInto: Self.destination, nestedArchive: "Inner.zip")
        ) { error in
            XCTAssertTrue(
                error.localizedDescription.hasPrefix("The archive “Inner.zip” inside it expands to "),
                error.localizedDescription
            )
        }
    }

    /// When the system cannot say how much space is free, nothing is refused
    /// for lack of it.
    func testUnknownFreeSpaceRefusesNothing() {
        let budget = ArchiveBudget(limits: Self.limits(freeSpace: { _ in nil }))

        XCTAssertNoThrow(try budget.admit(Self.inspection(size: 900), extractingInto: Self.destination))
    }

    /// A refused archive changes nothing: a smaller one is still admitted
    /// against the same totals.
    func testRefusalLeavesTheBudgetUnchanged() throws {
        let budget = ArchiveBudget(limits: Self.limits(other: 1_000))
        try budget.admit(Self.inspection(entries: 1, size: 400), extractingInto: Self.destination)

        XCTAssertThrowsError(try budget.admit(Self.inspection(entries: 1, size: 700), extractingInto: Self.destination))
        XCTAssertEqual(budget.declaredTotal, 400)
        XCTAssertEqual(budget.entryTotal, 1)

        XCTAssertNoThrow(try budget.admit(Self.inspection(entries: 1, size: 600), extractingInto: Self.destination))
        XCTAssertEqual(budget.declaredTotal, 1_000)
    }

    // MARK: - Charging

    /// Extraction may write what the admitted archives declare and no more:
    /// the first byte past it stops extraction.
    func testChargesPastTheDeclaredTotalAreRefused() throws {
        let budget = ArchiveBudget(limits: Self.limits())
        try budget.admit(Self.inspection(size: 100), extractingInto: Self.destination)

        try budget.charge(60)
        try budget.charge(40)
        XCTAssertThrowsError(try budget.charge(1)) { error in
            XCTAssertEqual(error as? ArchiveBudgetError, .extractedPastDeclaredSize(declared: 100))
            XCTAssertEqual(
                error.localizedDescription,
                "The archive holds more than the \(ArchiveFigures.size(100)) it declares, so extraction stopped. "
                    + "Get a fresh copy of the archive, then import it again."
            )
        }
    }

    /// A budget made without limits takes the current ones, which a test
    /// can bind.
    func testBudgetTakesTheCurrentLimits() {
        let limits = Self.limits(entries: 7)

        let budget = ArchiveLimits.$current.withValue(limits) { ArchiveBudget() }

        XCTAssertEqual(budget.limits.maximumEntries, 7)
        XCTAssertEqual(ArchiveBudget().limits.maximumEntries, ArchiveLimits.standard.maximumEntries)
    }

    // MARK: - Fixtures

    /// Where admitted archives are said to extract to.
    private static let destination = URL(fileURLWithPath: "/private/tmp/archive-budget-tests", isDirectory: true)

    /// Small limits for a test: `audio` and `other` expansion limits, an
    /// entry limit, one level of nesting, a reserve, and the free space the
    /// disk reports, plenty unless a test says otherwise.
    static func limits(
        audio: Int64 = 10_000,
        other: Int64 = 5_000,
        entries: Int = 100,
        depth: Int = 1,
        reserve: Int64 = 0,
        freeSpace: @escaping @Sendable (URL) -> Int64? = { _ in 1_000_000 }
    ) -> ArchiveLimits {
        ArchiveLimits(
            audioArchiveExpansion: audio,
            otherArchiveExpansion: other,
            maximumEntries: entries,
            maximumNestingDepth: depth,
            freeSpaceReserve: reserve,
            freeSpace: freeSpace
        )
    }

    /// An archive's figures as inspection would report them.
    private static func inspection(entries: Int = 1, size: Int64 = 10, holdsAudioOrArchives: Bool = false) -> ArchiveInspection {
        ArchiveInspection(entryCount: entries, declaredSize: size, holdsAudioOrArchives: holdsAudioOrArchives)
    }

    /// An archive holding `entries` in order, opened for reading. Its file
    /// is removed when the test ends.
    private func openArchive(_ entries: [TestZIPEntry]) throws -> Archive {
        let url = try makeTemporaryZip(prefix: "ArchiveBudgetTests", orderedEntries: entries)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return try Archive(url: url, accessMode: .read)
    }
}
