import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Use the host's test sandbox on both platforms. Even a failed test must put
/// back the old index and journal and remove only its own packages.
final class TemporaryLibraryTests: XCTestCase {
    private typealias Writer = LibraryPersistenceService
    private let sync = SyncLocalFiles(dataDirectory: TextMouthPaths.root, storeID: UUID())
    private var sandbox: LibraryIndexSandbox?
    private var listener = Library()
    private var folders: [URL] = []

    /// Two real packages and a nonempty baseline make leaks and lost files visible.
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(TextMouthRuntime.current.isHostedTest)
        sandbox = try LibraryIndexSandbox.capture()
        listener = LibraryIndexSandbox.sampleLibrary()
        let first = try XCTUnwrap(listener.books.first)
        try TextMouthPaths.ensureLibrarySubfolder(first.folderPath)
        folders.append(first.tmbDirectory.deletingLastPathComponent())
        for index in listener.books.indices {
            let package = listener.books[index].tmbDirectory
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
            let file = package.appendingPathComponent(listener.books[index].bookFileURL.lastPathComponent)
            listener.books[index].filePath = file.path
            try Data("From the library".utf8).write(to: file)
            try listener.books[index].saveBookInfoThrowing()
        }
        XCTAssertTrue(Writer.saveAndWait(listener))
        folders.append(sync.root)
        try sync.saveBaseline(.of(listener, contents: [:]))
        let journal = ["books": [UUID()]]
        try JSONEncoder().encode(journal).write(to: TextMouthPaths.readingCheckpointsFile)
    }

    /// Drain any mistaken shared saves before removing the test folders.
    override func tearDownWithError() throws {
        sandbox?.restore()
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        try super.tearDownWithError()
    }

    /// Keep the same ID and original path as a real book to catch ID-only lookups.
    private func privateBook() throws -> Book {
        let home = try LibraryHome.temporary()
        folders.append(try XCTUnwrap(home.directory))
        let source = try XCTUnwrap(listener.books.first)
        let book = Book(
            id: source.id, title: "Private", format: .txt, filePath: source.filePath,
            md5Hash: source.md5Hash, folderPath: source.folderPath, tmbDirectoryName: source.tmbDirectoryName, home: home
        )
        XCTAssertNotEqual(book.bookFileURL, source.bookFileURL)
        try Data("From the temporary reader".utf8).write(to: book.bookFileURL, options: .withoutOverwriting)
        return book
    }

    /// Compare bytes, including any file added to or removed from a package.
    private func snapshot() throws -> [String: Data] {
        var files = [TextMouthPaths.libraryIndexFile, TextMouthPaths.readingCheckpointsFile, sync.baselineURL]
        for book in listener.books {
            for name in try FileManager.default.subpathsOfDirectory(atPath: book.tmbDirectory.path) {
                let file = book.tmbDirectory.appendingPathComponent(name)
                if !file.isFolder { files.append(file) }
            }
        }
        var bytes: [String: Data] = [:]
        for file in files { bytes[file.path] = try Data(contentsOf: file) }
        return bytes
    }

    /// Backup exclusion and owner-only access are conditions of opening a home.
    func testHomeIsLocalAndPrivateOrCreationFails() throws {
        let book = try privateBook()
        let directory = try XCTUnwrap(book.home.directory)
        let files = FileManager.default
        for url in [directory.deletingLastPathComponent(), directory, book.tmbDirectory] {
            let attributes = try files.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.posixPermissions] as? NSNumber, 0o700)
            XCTAssertEqual(attributes[.ownerAccountID] as? NSNumber, NSNumber(value: geteuid()))
        }
        XCTAssertTrue(directory.path.hasPrefix(MachineLocalPaths.temporaryBooks.path + "/"))
        XCTAssertFalse(files.isUbiquitousItem(at: directory))
        let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey, .volumeIsLocalKey])
        XCTAssertEqual(values.volumeIsLocal, true)
        XCTAssertEqual(values.isExcludedFromBackup, true)
        var refused: URL?
        XCTAssertThrowsError(try LibraryHome.temporary { url in
            refused = url
            throw CocoaError(.fileWriteNoPermission)
        })
        XCTAssertFalse(files.fileExists(atPath: try XCTUnwrap(refused).path))
    }

    /// Changing a copy or supplying the listener's root cannot relocate the source.
    func testPackageAndSourceTravelWithTheRow() throws {
        let before = try snapshot()
        let original = try privateBook()
        let real = try XCTUnwrap(listener.books.first)
        let package = try XCTUnwrap(original.home.package)
        var copy = original
        copy.title = "Copy"
        copy.fileLocation = real.fileLocation
        copy.filePath = "../../outside.txt"
        XCTAssertEqual(copy.home, original.home)
        XCTAssertEqual(copy.tmbDirectory, package)
        XCTAssertEqual(copy.fileLocation.packageDirectory(inDataDirectory: TextMouthPaths.root), package)
        XCTAssertEqual(BookPackage(copy).url, package)
        XCTAssertEqual(copy.bookFileURL, package.appendingPathComponent("outside.txt"))
        XCTAssertEqual(original.bookFileURL.deletingLastPathComponent().path, package.path)
        for url in [
            TextMouthPaths.bookInfoPath(in: copy.tmbDirectory), TextMouthPaths.contentIndexPath(in: copy.tmbDirectory),
            TextMouthPaths.contentMarkdownPath(in: copy.tmbDirectory), TextMouthPaths.transcriptPath(in: copy.tmbDirectory),
            TextMouthPaths.pictureDescriptionsPath(in: copy.tmbDirectory), TextMouthPaths.cachedAudioDir(in: copy.tmbDirectory),
        ] {
            XCTAssertTrue(url.path.hasPrefix(package.path + "/"))
        }
        XCTAssertThrowsError(try copy.saveBookInfoThrowing(inPackageAt: real.tmbDirectory))
        try original.saveBookInfoThrowing()
        XCTAssertEqual(try BookInfo.load(from: package).metadata.title, original.title)
        XCTAssertEqual(try snapshot(), before)
    }

    /// Exercise the writer directly, without a model to route calls correctly.
    func testSharedWriterRejectsEmptyPrivateAndMixedSnapshots() throws {
        let before = try snapshot()
        let book = try privateBook()
        let real = try XCTUnwrap(listener.books.first)
        var mixed = listener
        mixed.books.append(book)
        for value in [Library(home: book.home), Library(books: [book], home: book.home), mixed] {
            Writer.save(value)
            Writer.saveReadingCheckpoint(value, of: book.id)
            Writer.saveAllBookInfos(value)
            XCTAssertFalse(Writer.saveAndWait(value))
            XCTAssertThrowsError(try Writer.encodedIndex(value))
            XCTAssertThrowsError(try Writer.replaceUnreadableIndex(with: value))
        }
        XCTAssertThrowsError(try JSONEncoder().encode(book))
        Writer.saveBookInfo(for: book)
        Writer.saveBookInfo(for: book, asMerged: true)
        Writer.saveBookInfo(for: book, decidingReadingChoices: true)
        XCTAssertThrowsError(try Writer.retirePackage(of: book))
        XCTAssertThrowsError(try Writer.reinstatePackage(of: book))
        XCTAssertNotNil(Writer.leaveSharedPackage(of: book).recordDeletionError)
        Writer.flushPendingSave()
        XCTAssertNil(book.storedBookInfo())
        XCTAssertNotNil(real.storedBookInfo())
        XCTAssertEqual(try snapshot(), before)
    }

    /// Neither an empty index nor a record keyed by the same ID may steal a save.
    func testRefusalDoesNotCancelAPendingRealWrite() throws {
        let book = try privateBook()
        var real = try XCTUnwrap(listener.books.first)
        real.title = "The waiting change"
        listener.books = [real]
        Writer.saveReadingCheckpoint(listener, of: real.id, writingWithin: 600)
        Writer.saveBookInfo(for: real)
        let empty = Library(home: book.home)
        Writer.save(empty)
        Writer.saveReadingCheckpoint(empty, of: UUID())
        Writer.saveBookInfo(for: book)
        Writer.forgetDeletedBook(book)
        XCTAssertFalse(Writer.saveAndWait(empty))
        Writer.flushPendingSave()
        let bytes = try Data(contentsOf: TextMouthPaths.libraryIndexFile)
        XCTAssertEqual(try Writer.decodeIndex(from: bytes).books.first?.title, real.title)
        XCTAssertEqual(try BookInfo.load(from: real.tmbDirectory).metadata.title, real.title)
        XCTAssertNil(book.storedBookInfo())
    }
}
