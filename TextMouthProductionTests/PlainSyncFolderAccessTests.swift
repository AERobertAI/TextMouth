import XCTest
@testable import TextMouth

/// The Mac's access to the sync folder (FR43), on real files in the test's
/// sandbox: the folder found by its bookmark, listing that never downloads,
/// writes that never go over a file but `device.json`'s, and the states of a
/// plain local folder, which reports no upload state at all.
final class PlainSyncFolderAccessTests: XCTestCase {
    /// How long a read or a fetch of a local file may take here and in `PhoneSyncFolderAccessTests`, whose
    /// access wraps this one: as long as the app's own read of the store (`SyncCenter`, 30 seconds). Such a
    /// read returns as soon as the file coordinator lets it, at once on a calm machine, but a newly booted
    /// iPhone simulator, busy with its first minutes, took more than a second (run 46762766059:
    /// `testFetchCopiesAFileOut` 5.4 minutes after the boot failed with `notDownloaded`, and
    /// `testNothingHalfMadeIsLeftBeside`, whose two writes are coordinated within the app's own 30 seconds,
    /// took 21.7). These tests check what the access reads and copies; SyncFolderIOTests checks the limits
    /// themselves: a coordinated call cancelled at its limit, in real time, and the wait for a download, on
    /// virtual time.
    static let readLimit = Duration.seconds(30)

    /// An access to a new sandbox folder, and the folder.
    private func makeAccess() throws -> (access: PlainSyncFolderAccess, folder: URL) {
        let folder = try makeSandboxDirectory("plain-access").appendingPathComponent("TextMouth Sync", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bookmark = try XCTUnwrap(DataDirectoryPreferences.makeBookmark(of: folder))
        return (PlainSyncFolderAccess(bookmark: bookmark), folder)
    }

    /// The bookmark leads to the folder, and the body gets its URL.
    func testWithFolderFindsTheFolder() async throws {
        let (access, folder) = try makeAccess()
        let found = try await access.withFolder { $0.standardizedFileURL.path }
        XCTAssertEqual(found, folder.standardizedFileURL.path)
    }

    /// A bookmark that leads nowhere, or whose folder is gone, is a missing folder.
    func testAMissingFolderIsSaid() async throws {
        let broken = PlainSyncFolderAccess(bookmark: Data("not a bookmark".utf8))
        do {
            _ = try await broken.withFolder { $0 }
            XCTFail("no folder")
        } catch { XCTAssertEqual(error as? SyncProblem, .folderMissing) }
    }

    /// Listing names the files with their sizes, leaves hidden files out, and says each is here.
    func testListNamesFilesAndSkipsHiddenOnes() throws {
        let (access, folder) = try makeAccess()
        try Data("abc".utf8).write(to: folder.appendingPathComponent("a.json"))
        try Data("x".utf8).write(to: folder.appendingPathComponent(".DS_Store"))
        let items = try access.list(folder)
        XCTAssertEqual(items, [SyncFolderItem(name: "a.json", size: 3, isOnThisDevice: true)])
    }

    /// A file written is read back; one that is there is not written over, except when replacing is asked for.
    func testWriteNeverGoesOverAFileUnlessAskedTo() async throws {
        let (access, folder) = try makeAccess()
        let file = folder.appendingPathComponent("Devices/d/device.json")
        try access.write(Data("one".utf8), to: file, replacing: false)
        XCTAssertThrowsError(try access.write(Data("two".utf8), to: file, replacing: false)) {
            XCTAssertEqual($0 as? SyncProblem, .exists)
        }
        let kept = try await access.read(file, within: Self.readLimit)
        XCTAssertEqual(kept, Data("one".utf8))
        try access.write(Data("two".utf8), to: file, replacing: true)
        let replaced = try await access.read(file, within: Self.readLimit)
        XCTAssertEqual(replaced, Data("two".utf8))
    }

    /// A write is made whole under a hidden name and moved in: nothing half-made is left beside it.
    func testNothingHalfMadeIsLeftBeside() throws {
        let (access, folder) = try makeAccess()
        try access.write(Data("x".utf8), to: folder.appendingPathComponent("a.json"), replacing: false)
        let source = folder.deletingLastPathComponent().appendingPathComponent("s.bin")
        try Data("y".utf8).write(to: source)
        try access.copyIn(source, to: folder.appendingPathComponent("b.bin"))
        let raw = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(raw, ["a.json", "b.bin"])
    }

    /// A file gets its name only once it is on the disk (B174): nothing writes over one that is there, so one a power
    /// cut left empty would never be right again. One that can't be put there leaves nothing.
    func testAFileNotOnTheDiskGetsNoName() throws {
        let (_, folder) = try makeAccess()
        let file = folder.appendingPathComponent("a.bin")
        XCTAssertThrowsError(try SyncFolderIO.stagedPlace(at: file, replacing: false) { staged in
            try Data("x".utf8).write(to: staged)
            XCTAssertEqual(chmod(staged.path, 0o000), 0)
        })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])

        // A write at quit can fill the disk before it even reaches the flush. The previous version
        // stays whole throughout the attempt and the unfinished copy gives back its space (B299).
        let saved = Data("previous version".utf8)
        try saved.write(to: file)
        XCTAssertThrowsError(try SyncFolderIO.stagedPlace(at: file, replacing: true) { staged in
            try Data("unfinished".utf8).write(to: staged)
            XCTAssertEqual(try Data(contentsOf: file), saved)
            throw SyncProblem.outOfSpace
        }) { XCTAssertEqual($0 as? SyncProblem, .outOfSpace) }
        XCTAssertEqual(try Data(contentsOf: file), saved)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [file.lastPathComponent])
    }

    /// The copy of a book from a CD could be read-only here too (B340). One that is damaged is replaced all the same.
    func testAReadOnlyCopyIsReplaced() throws {
        let (access, folder) = try makeAccess()
        let copy = folder.appendingPathComponent("a.bin"), whole = folder.deletingLastPathComponent().appendingPathComponent("whole.bin")
        try Data("dam".utf8).write(to: copy)
        try Data("whole".utf8).write(to: whole)
        XCTAssertEqual(chmod(copy.path, 0o444), 0)

        try access.copyIn(whole, to: copy, replacing: true)

        XCTAssertEqual(try Data(contentsOf: copy), Data("whole".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [copy.lastPathComponent])
    }

    /// What counts as a deleted folder, and that the access reports one as missing.
    func testAFolderInATrashIsMissing() async throws {
        XCTAssertTrue(SyncFolderIO.isDeleted(URL(fileURLWithPath: "/Users/reader/.Trash/TextMouth Sync")))
        XCTAssertTrue(SyncFolderIO.isDeleted(URL(fileURLWithPath: "/private/var/mobile/Recently Deleted/TextMouth Sync")))
        XCTAssertFalse(SyncFolderIO.isDeleted(URL(fileURLWithPath: "/Users/reader/Documents/TextMouth Sync")))
        let trashed = try makeSandboxDirectory("plain-trash").appendingPathComponent(".Trash/TextMouth Sync", isDirectory: true)
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)
        let access = PlainSyncFolderAccess(bookmark: try XCTUnwrap(DataDirectoryPreferences.makeBookmark(of: trashed)))
        do {
            _ = try await access.withFolder { $0 }
            XCTFail("in a trash")
        } catch { XCTAssertEqual(error as? SyncProblem, .folderMissing) }
    }

    /// The shared helper sweeps old half-made files and leaves every other file, and a recent half-made copy too, whose
    /// content has the date of the old file it copies (FU87). No file can be given an old date of its making.
    func testSweepingPartialFiles() throws {
        let (access, folder) = try makeAccess()
        let partial = folder.appendingPathComponent(".partial-copy")
        let kept = folder.appendingPathComponent("a.json")
        for url in [partial, kept] { try Data("x".utf8).write(to: url) }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7_200)], ofItemAtPath: partial.path)
        access.sweepPartialFiles(in: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: partial.path))
        access.sweepPartialFiles(in: folder, olderThan: 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    }

    /// A copy in makes the folders above it, and is refused over a file.
    func testCopyInMakesFoldersAndRefusesOverAFile() throws {
        let (access, folder) = try makeAccess()
        let source = folder.deletingLastPathComponent().appendingPathComponent("source.bin")
        try Data("blob".utf8).write(to: source)
        let target = folder.appendingPathComponent("Books/b/blob.bin")
        try access.copyIn(source, to: target)
        XCTAssertEqual(try Data(contentsOf: target), Data("blob".utf8))
        XCTAssertThrowsError(try access.copyIn(source, to: target)) {
            XCTAssertEqual($0 as? SyncProblem, .exists)
        }
        // Only a damaged blob's place is taken, in one step (B259).
        try Data("bl".utf8).write(to: target)
        try access.copyIn(source, to: target, replacing: true)
        XCTAssertEqual(try Data(contentsOf: target), Data("blob".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path), ["blob.bin"])
    }

    /// The hidden stand-in of a file that is in the cloud is listed by the file's name, and without a size: its own is not
    /// the file's, which would pass for a damaged one (B259).
    func testAStandInIsListedWithoutASize() throws {
        let (access, folder) = try makeAccess()
        try Data("a stand-in".utf8).write(to: folder.appendingPathComponent(".blob.bin.icloud"))
        try Data("blob".utf8).write(to: folder.appendingPathComponent("here.bin"))
        XCTAssertEqual(try access.list(folder).sorted { $0.name < $1.name }, [
            SyncFolderItem(name: "blob.bin", size: nil, isOnThisDevice: false),
            SyncFolderItem(name: "here.bin", size: 4, isOnThisDevice: true),
        ])
    }

    /// iCloud Drive can report 0 as the size of a file that is only in the cloud (FR02). Such a file is listed without a size,
    /// or each copy that TextMouth had evicted would pass for a damaged one and be downloaded (B259). A file that is here
    /// and empty is empty, and a size above 0 is the file's.
    func testAFileInTheCloudOfSize0IsListedWithoutASize() throws {
        let (plain, folder) = try makeAccess()
        for (name, text) in [("away.bin", ""), ("coming.bin", ""), ("cut.bin", "bl"), ("empty.bin", "")] {
            try Data(text.utf8).write(to: folder.appendingPathComponent(name))
        }
        var access = plain
        access.items = UbiquitousItemStatusProvider(readMetadata: { url, _ in
            let name = url.lastPathComponent
            return .init(isUbiquitousItem: true, isDownloading: name == "coming.bin", isDataless: name != "empty.bin")
        })
        XCTAssertEqual(try access.list(folder).sorted { $0.name < $1.name }, [
            SyncFolderItem(name: "away.bin", size: nil, isOnThisDevice: false),
            SyncFolderItem(name: "coming.bin", size: nil, isOnThisDevice: true),
            SyncFolderItem(name: "cut.bin", size: 2, isOnThisDevice: false),
            SyncFolderItem(name: "empty.bin", size: 0, isOnThisDevice: true),
        ])
    }

    /// A fetch copies a file out, leaving the original in place.
    func testFetchCopiesAFileOut() async throws {
        let (access, folder) = try makeAccess()
        let file = folder.appendingPathComponent("blob.bin")
        try Data("blob".utf8).write(to: file)
        let destination = folder.deletingLastPathComponent().appendingPathComponent("out/blob.bin")
        try await access.fetch(file, to: destination, within: Self.readLimit)
        XCTAssertEqual(try Data(contentsOf: destination), Data("blob".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    /// A plain local folder reports no upload state, so a copy counts as sent.
    func testALocalFolderReportsNoUploadState() throws {
        let (access, folder) = try makeAccess()
        let file = folder.appendingPathComponent("a.json")
        try Data("a".utf8).write(to: file)
        XCTAssertEqual(access.uploadState(of: file), .notReported)
    }
}
