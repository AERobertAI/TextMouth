import TextMouthBase
import XCTest
@testable import TextMouth

/// A library index that cannot be used is preserved beside the original,
/// verbatim, without the original ever being changed (TODO S01). Every test
/// works inside a disposable temporary directory.
final class LibraryIndexQuarantineTests: XCTestCase {
    private var directory: URL!
    private var indexURL: URL!
    /// A fixed moment, so copy names are predictable.
    private let moment = Date(timeIntervalSince1970: 1_790_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextMouthIndexQuarantine-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        indexURL = directory.appendingPathComponent("library.json")
    }

    override func tearDownWithError() throws {
        // Tests remove read permission from fixtures; give it back so nothing
        // in the directory resists removal or inspection.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names {
            chmod(directory.appendingPathComponent(name).path, 0o644)
        }
        try? FileManager.default.removeItem(at: directory)
    }

    /// A newer section can hold its own list called books. When the main
    /// list is cut off, keep the arrangement and that whole section (FU132).
    func testANestedBooksKeyDoesNotHideTheReadingList() throws {
        let book = Book(title: "Articles", format: .txt, filePath: "/book", md5Hash: "")
        let shelf = BookFolder(name: "Articles", dateCreated: Date(timeIntervalSince1970: 1_700_000_000))
        var index = Library(books: [book], folders: [shelf], readingList: ReadingList(bookIDs: [book.id]))
        let section = JSONValue.object(["a": .string("]}\\\""), "books": .array([.object(["id": .null])])])
        for key in ["aLater", "zLater"] {
            index.unknownKeys = UnknownKeys([key: .array([section])])
            let file = try LibraryPersistenceService.encodedIndex(index)
            let saved = SalvagedLibraryArrangement.read(from: file.dropLast(4))
            XCTAssertEqual(saved.folders, index.folders)
            XCTAssertEqual(saved.readingList, index.readingList)
            XCTAssertEqual(saved.unknownSections, index.unknownKeys)
        }
    }

    /// A symbolic link has its own identity even after its target goes.
    func testIndexIdentityCanNameTheLinkOrItsTarget() throws {
        let index = try XCTUnwrap(indexURL)
        let link = index.appendingPathExtension("link")
        try Data().write(to: index)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: index)
        let item = try XCTUnwrap(FileIdentity(itemAt: link))
        let file = try XCTUnwrap(FileIdentity(itemAt: index))
        XCTAssertNotEqual(item, file)
        XCTAssertEqual(FileIdentity(of: link), file)
        try FileManager.default.removeItem(at: index)
        XCTAssertEqual(FileIdentity(itemAt: link), item)
        XCTAssertNil(FileIdentity(of: link))
        XCTAssertNil(FileIdentity(itemAt: index))
    }

    /// A link can outlive access to the file it names. Try Again must
    /// not take that for permission to replace it with a fresh index.
    @MainActor
    func testTryAgainProtectsAnIndexLinkWhoseTargetIsAway() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let model = LibraryViewModel(initializeServices: false)
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        model.loadLibraryIndex()

        let files = FileManager.default
        try files.removeItem(at: sandbox.indexURL)
        let away = try XCTUnwrap(directory).appendingPathComponent("away.json")
        try files.createSymbolicLink(at: sandbox.indexURL, withDestinationURL: away)
        defer { try? files.removeItem(at: sandbox.indexURL) }
        let outcome = model.retryLibraryIndex()
        LibraryPersistenceService.flushPendingSave()
        guard case .stillUnreadable = outcome else { return XCTFail(outcome.message) }
        XCTAssertTrue(LibraryPersistenceService.areIndexWritesSuspended)
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: sandbox.indexURL.path), away.path)
        XCTAssertFalse(files.fileExists(atPath: away.path))
    }

    /// Copy names carry a sortable ISO 8601 basic timestamp with no colons,
    /// and a numeric suffix when a second copy is made within the same second.
    /// The time can be read back from either (FR127).
    func testCopyNamesUseSortableColonFreeTimestamps() {
        XCTAssertEqual(
            LibraryIndexQuarantine.copyURL(for: indexURL, at: moment).lastPathComponent,
            "library.json.unreadable-20260921T141320Z"
        )
        XCTAssertEqual(
            LibraryIndexQuarantine.copyURL(for: indexURL, at: moment, attempt: 2).lastPathComponent,
            "library.json.unreadable-20260921T141320Z-2"
        )
        XCTAssertEqual(
            LibraryIndexQuarantine.copyURL(for: indexURL, at: moment).deletingLastPathComponent().path,
            directory.path
        )
        for attempt in 1...2 {
            let name = LibraryIndexQuarantine.copyURL(for: indexURL, at: moment, attempt: attempt).lastPathComponent
            XCTAssertEqual(LibraryIndexQuarantine.date(ofCopyNamed: name), moment)
            XCTAssertNil(LibraryIndexQuarantine.date(ofCopyNamed: name, marker: ".set-aside-"))
        }
        XCTAssertNil(LibraryIndexQuarantine.date(ofCopyNamed: "library.json.unreadable-soon"))
    }

    /// Bytes that were read are written verbatim to an independent sibling
    /// file, and the original is left exactly as it was.
    func testReadableBytesAreCopiedVerbatimBesideTheIndex() throws {
        let bytes = Data(#"{"books":[{"title":"Half a"#.utf8)
        try bytes.write(to: indexURL)
        let originalInode = try inode(of: indexURL)

        let copy = try XCTUnwrap(LibraryIndexQuarantine.preserve(indexURL, bytes: bytes, now: moment))

        XCTAssertEqual(copy, LibraryIndexQuarantine.copyURL(for: indexURL, at: moment))
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertEqual(try Data(contentsOf: indexURL), bytes)
        XCTAssertEqual(try inode(of: indexURL), originalInode)
        XCTAssertNotEqual(try inode(of: copy), originalInode, "the copy must not share the index's storage")
    }

    /// Relaunching or pressing Try Again against the same damaged file reuses
    /// the copy already made instead of piling up duplicates.
    func testIdenticalBytesReuseTheEarlierCopy() throws {
        let bytes = Data("not json".utf8)
        try bytes.write(to: indexURL)

        let first = LibraryIndexQuarantine.preserve(indexURL, bytes: bytes, now: moment)
        let second = LibraryIndexQuarantine.preserve(indexURL, bytes: bytes, now: moment.addingTimeInterval(60))

        XCTAssertNotNil(first)
        XCTAssertEqual(second, first)
        XCTAssertEqual(LibraryIndexQuarantine.existingCopies(of: indexURL), [first].compactMap { $0 })
    }

    /// Different damaged contents get their own copy, and a copy made in the
    /// same second never overwrites the earlier one.
    func testChangedBytesGetANewCopyWithoutOverwritingTheFirst() throws {
        let firstBytes = Data("first damage".utf8)
        let secondBytes = Data("second damage".utf8)
        try firstBytes.write(to: indexURL)
        let first = try XCTUnwrap(LibraryIndexQuarantine.preserve(indexURL, bytes: firstBytes, now: moment))

        try secondBytes.write(to: indexURL)
        let second = try XCTUnwrap(LibraryIndexQuarantine.preserve(indexURL, bytes: secondBytes, now: moment))

        XCTAssertEqual(second, LibraryIndexQuarantine.copyURL(for: indexURL, at: moment, attempt: 2))
        XCTAssertEqual(try Data(contentsOf: first), firstBytes)
        XCTAssertEqual(try Data(contentsOf: second), secondBytes)
        XCTAssertEqual(LibraryIndexQuarantine.existingCopies(of: indexURL), [first, second])
    }

    /// A file that cannot be read is preserved by a hard link, which needs no
    /// read access and keeps the original contents after the index is later
    /// replaced, as Rebuild Library Index does.
    func testUnreadableFileIsPreservedByALinkThatOutlivesReplacement() throws {
        let bytes = Data(#"{"books":[],"folders":[]}"#.utf8)
        try bytes.write(to: indexURL)
        XCTAssertEqual(chmod(indexURL.path, 0o000), 0)
        XCTAssertThrowsError(try Data(contentsOf: indexURL), "the fixture must really be unreadable")

        let link = try XCTUnwrap(LibraryIndexQuarantine.preserve(indexURL, bytes: nil, now: moment))
        let again = LibraryIndexQuarantine.preserve(indexURL, bytes: nil, now: moment.addingTimeInterval(60))

        XCTAssertEqual(again, link, "a second attempt reuses the existing link")
        XCTAssertEqual(try inode(of: link), try inode(of: indexURL))
        try SavedFile.write(Data("rebuilt index".utf8), to: indexURL)
        XCTAssertEqual(chmod(link.path, 0o644), 0)
        XCTAssertEqual(try Data(contentsOf: link), bytes)
    }

    /// A link shares the index's storage, so once the bytes can be read they
    /// are preserved again in an independent copy rather than trusting it.
    func testLinkedCopyDoesNotCountAsPreservingReadableBytes() throws {
        let bytes = Data("damaged but readable later".utf8)
        try bytes.write(to: indexURL)
        XCTAssertEqual(chmod(indexURL.path, 0o000), 0)
        let link = try XCTUnwrap(LibraryIndexQuarantine.preserve(indexURL, bytes: nil, now: moment))
        XCTAssertEqual(chmod(indexURL.path, 0o644), 0)

        let copy = try XCTUnwrap(LibraryIndexQuarantine.preserve(indexURL, bytes: bytes, now: moment))

        XCTAssertNotEqual(copy, link)
        XCTAssertNotEqual(try inode(of: copy), try inode(of: indexURL))
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
    }

    /// A file that vanished before it could be preserved has nothing to keep.
    func testMissingFileHasNothingToPreserve() {
        XCTAssertNil(LibraryIndexQuarantine.preserve(indexURL, bytes: nil, now: moment))
        XCTAssertEqual(LibraryIndexQuarantine.existingCopies(of: indexURL), [])
    }

    /// Only this index's copies are listed, oldest first.
    func testExistingCopiesListsOnlyThisIndexOldestFirst() throws {
        let names = [
            "library.json.unreadable-20260101T000000Z",
            "library.json.unreadable-20250101T000000Z",
            "config.json.unreadable-20250101T000000Z",
            "library.json"
        ]
        for name in names {
            try Data().write(to: directory.appendingPathComponent(name))
        }

        XCTAssertEqual(
            LibraryIndexQuarantine.existingCopies(of: indexURL).map(\.lastPathComponent),
            ["library.json.unreadable-20250101T000000Z", "library.json.unreadable-20260101T000000Z"]
        )
    }

    // MARK: - What Is Written in Its Place (B333)

    /// Whoever owns a file that TextMouth writes over an unreadable one can read and write it, and nobody else can do more with it
    /// than before. The kept copy stays the old file, bytes and permissions. The exact permissions are asked for, so that no
    /// system's `.atomic` passes by itself: 27.2.1 hands the old ones on, and one that doesn't gives those of any new file, which
    /// others may read.
    func testWhatReplacesAnUnreadableFileCanBeReadAndWrittenByItsOwnerAlone() throws {
        for (old, new) in [(0o000, 0o600), (0o200, 0o600), (0o040, 0o640)] as [(mode_t, mode_t)] {
            let file = directory.appendingPathComponent("store \(old).json")
            try Data("old".utf8).write(to: file)
            XCTAssertEqual(chmod(file.path, old), 0)
            let copy = try XCTUnwrap(SavedFile.preserveUnusable(file, bytes: nil))

            try SavedFile.write(Data("new".utf8), to: file)

            XCTAssertEqual(try permissions(of: file), new)
            XCTAssertEqual(try Data(contentsOf: file), Data("new".utf8))
            XCTAssertEqual(try permissions(of: copy), old)
            XCTAssertEqual(chmod(copy.path, 0o600), 0)
            XCTAssertEqual(try Data(contentsOf: copy), Data("old".utf8))
        }
    }

    /// Where the new file can't be made, or can't take its place, the old one stays with its copy, and nothing half-made with them.
    /// What a stop leaves half-made has a name that a move of the library and the sync leave out.
    func testAnUnreadableFileStaysWhereNothingCanReplaceIt() throws {
        try Data("old".utf8).write(to: indexURL)
        XCTAssertEqual(chmod(indexURL.path, 0o000), 0)
        XCTAssertNotNil(SavedFile.preserveUnusable(indexURL, bytes: nil))
        let (before, folder, file) = (try inode(of: indexURL), directory.path, indexURL.path)
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder))

        // A folder nothing can be written in, and a locked file, which only refuses the last step.
        let obstacles: [(put: () -> Int32, remove: () -> Int32)] = [
            ({ chmod(folder, 0o555) }, { chmod(folder, 0o755) }),
            ({ chflags(file, UInt32(UF_IMMUTABLE)) }, { chflags(file, 0) }),
        ]
        for obstacle in obstacles {
            XCTAssertEqual(obstacle.put(), 0)
            XCTAssertThrowsError(try SavedFile.write(Data("new".utf8), to: indexURL))
            XCTAssertEqual(obstacle.remove(), 0)
            XCTAssertEqual(try inode(of: indexURL), before)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder)), names)
        }
        XCTAssertTrue(SaveTemporaryNames.isTemporary(SavedFile.temporaryName()))
    }

    /// The whole story of a library.json that its owner may not read: the launch says so and keeps the file, Rebuild Library Index
    /// writes a new one, and what the listener does from then on is there at the next launch.
    @MainActor
    func testWhatIsSavedOverAnUnreadableLibraryIsThereAtTheNextLaunch() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let bytes = try sandbox.stage(.unreadable, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertTrue(model.showIndexRecoveryOptions, "the launch said nothing")
        let copy = try XCTUnwrap(model.indexRecovery?.failure.quarantineURL)

        let outcome = model.rebuildLibraryIndex()
        guard case .rebuilt = outcome else { return XCTFail(outcome.message) }
        let folders = LibraryLocation(category: .folders, folderPath: "")
        XCTAssertEqual(model.userChangedSort(.choose(.author), at: folders).field, .author)
        LibraryPersistenceService.flushPendingSave()

        let next = LibraryViewModel(initializeServices: false)
        next.loadLibraryIndex()
        XCTAssertNil(next.indexRecovery, "the next launch can't read the new library either")
        XCTAssertEqual(next.sortState(at: folders), model.sortState(at: folders))
        XCTAssertEqual(try permissions(of: sandbox.indexURL), 0o600)
        XCTAssertEqual(chmod(copy.path, 0o600), 0)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
    }

    /// A failed file operation keeps any path it supplied. Even a system
    /// code new to Foundation has a usable error for the caller.
    func testFileErrorsKeepTheirCodeAndPathAndHandleAnUnknownCode() {
        let error = POSIXError(errno: EACCES, userInfo: [NSFilePathErrorKey: "index.json"])
        XCTAssertEqual(error.code, .EACCES)
        XCTAssertEqual((error as NSError).userInfo[NSFilePathErrorKey] as? String, "index.json")
        XCTAssertEqual(POSIXError(errno: .max).code, .EIO)
    }

    /// The permissions of the item at `url`, read without opening it.
    private func permissions(of url: URL) throws -> mode_t {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attributes[.posixPermissions] as? NSNumber).uint16Value
    }

    /// The inode number of the item at `url`, read without opening it.
    private func inode(of url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber).uint64Value
    }
}
