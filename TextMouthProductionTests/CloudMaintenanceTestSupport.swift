import XCTest
@testable import TextMouth
@testable import TextMouthParsers

// MARK: - A Scripted Cloud

/// An access that holds a maintenance pass on its background thread at its
/// first look at a file, until the test lets it go, so that a test can drop
/// its last reference to the library while the pass is under way and see
/// whether the pass holds the library alive (FU12). Every wait has a limit,
/// so a test that never lets go ends its pass anyway.
///
/// A test waits for the pass to reach its file by asking `isHeld` while it
/// suspends (`eventually(timeout:_:)`), never on a semaphore: the pass runs at
/// utility QoS, as the app's maintenance passes do, so a test's main thread
/// blocked on it waited on lower-priority work, which the Thread Performance
/// Checker reported as a priority inversion (B39).
final class HeldFileAccess: @unchecked Sendable {
    /// Signaled by the test to let the held pass go on.
    private let letGo = DispatchSemaphore(value: 0)
    /// Guards `held`.
    private let lock = NSLock()
    /// Whether a look at a file was held already: only the first is.
    private var held = false

    /// The longest the pass waits for the test, in seconds.
    private static let longestHold = 20.0

    /// The access the pass takes: nothing is in the cloud, and the first
    /// look at a file waits for `release()`.
    var access: MaintenanceFileAccess {
        MaintenanceFileAccess(isDataless: { [self] _ in
            let isFirst = lock.withLock { () -> Bool in
                defer { held = true }
                return !held
            }
            if isFirst {
                _ = letGo.wait(timeout: .now() + Self.longestHold)
            }
            return false
        })
    }

    /// Whether the pass has reached its first file, where it waits for
    /// `release()`.
    var isHeld: Bool {
        lock.withLock { held }
    }

    /// Lets the held pass go on.
    func release() {
        letGo.signal()
    }
}

/// A cloud library scripted by a test (FR02): the items it pretends are
/// dataless, and the items whose reads it refuses with `EDEADLK`, as the
/// system refuses the read of a dataless file while downloads are off.
///
/// Real dataless files cannot be made in a hosted test, since only a sync
/// service makes them, so the maintenance passes take this cloud's
/// `access` in place of the live one. Items are matched by path, with
/// `/private/var` and `/var` taken as one folder, as the system has them.
final class FakeCloudFiles: @unchecked Sendable {
    /// Guards every stored property: the passes ask from background threads.
    private let lock = NSLock()
    /// The paths of the items pretended dataless.
    private var datalessPaths: Set<String> = []
    /// The paths whose reads are refused.
    private var refusedPaths: Set<String> = []
    /// The paths of the reads refused so far, in order.
    private var refusals: [String] = []

    /// Pretends the items at `urls` are dataless.
    func markDataless(_ urls: URL...) {
        lock.withLock { datalessPaths.formUnion(urls.map(Self.key)) }
    }

    /// Refuses every read of the items at `urls`.
    func refuseReads(of urls: URL...) {
        lock.withLock { refusedPaths.formUnion(urls.map(Self.key)) }
    }

    /// The paths whose reads were refused so far, in order.
    var refusedReads: [String] {
        lock.withLock { refusals }
    }

    /// The access the maintenance passes take: this cloud's answers.
    var access: MaintenanceFileAccess {
        MaintenanceFileAccess(
            isDataless: { [self] url in
                lock.withLock { datalessPaths.contains(Self.key(url)) }
            },
            refusesRead: { [self] url in
                lock.withLock {
                    let key = Self.key(url)
                    guard refusedPaths.contains(key) else { return false }
                    refusals.append(key)
                    return true
                }
            }
        )
    }

    /// The path an item is matched by: standardized, with a leading
    /// `/private` removed, since `/var` and `/tmp` lead there.
    static func key(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }
}

// MARK: - Fixtures

/// The test cases of the FR02 maintenance work: each test's books are
/// packages in a library folder of its own in the hosted test root, which is
/// removed when the test ends, and the library index is put back as it was.
class CloudMaintenanceTestCase: XCTestCase {
    /// The library folder this test's packages are in.
    private(set) var folderPath = ""
    /// The cloud this test scripts.
    private(set) var cloud = FakeCloudFiles()
    /// The library index as it was before the test, put back afterwards.
    private var indexSandbox: LibraryIndexSandbox?

    override func setUpWithError() throws {
        try super.setUpWithError()
        indexSandbox = try LibraryIndexSandbox.capture()
        cloud = FakeCloudFiles()
        folderPath = "Cloud Maintenance \(UUID().uuidString.prefix(8))"
        try TextMouthPaths.ensureLibrarySubfolder(folderPath)
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        indexSandbox?.restore()
        if !folderPath.isEmpty {
            try? FileManager.default.removeItem(at: folderURL)
        }
        try super.tearDownWithError()
    }

    /// This test's library folder on disk.
    var folderURL: URL {
        TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
    }

    /// A Markdown book in a package of its own in this test's folder,
    /// holding only its source, `source.md`, and recorded with a text cache
    /// format older than the current one, as a library is after a cache
    /// format change.
    func makePackagedBook(
        title: String = "Field Notes",
        text: String = "# Opening\n\nSome words.",
        cacheFormatVersion: String? = "3.0.3"
    ) throws -> Book {
        let packageName = "\(title)-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: folderPath, tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let source = package.appendingPathComponent("source.md")
        try text.write(to: source, atomically: true, encoding: .utf8)
        return Book(
            title: title,
            format: .markdown,
            filePath: source.path,
            md5Hash: UUID().uuidString,
            folderPath: folderPath,
            tmbDirectoryName: packageName,
            cacheFormatVersion: cacheFormatVersion
        )
    }

    /// A book of `format` in a package of its own in this test's folder,
    /// whose file, with the extension `fileExtension`, `write` puts at the
    /// address it is given; not read yet. Its title begins with `name` and is
    /// its own, so the debug log's lines that name it are this test's.
    func makePackagedFile(_ name: String, format: BookFormat, fileExtension: String, _ write: (URL) throws -> Void) throws -> Book {
        let title = "\(name) \(UUID().uuidString.prefix(8))"
        let package = TextMouthPaths.tmbPath(folderPath: folderPath, tmbName: "\(title).tmb")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let file = package.appendingPathComponent("\(title).\(fileExtension)")
        try write(file)
        return Book(
            title: title, format: format, filePath: file.path, md5Hash: UUID().uuidString, folderPath: folderPath,
            tmbDirectoryName: "\(title).tmb", sourceFilePath: "/Users/reader/Documents/\(title).\(fileExtension)", cacheFormatVersion: "3.0.3"
        )
    }

    /// The Office file at `url` locked with the password "secret", as a book
    /// of `format` in a package of its own.
    func makeLockedBook(of url: URL, format: BookFormat) throws -> Book {
        let made = TestOfficeEncryptor.agile(
            package: try Data(contentsOf: url), password: "secret", hash: "SHA512", spinCount: 100, padInfoTo: 4200, padPackageTo: 4200
        )
        let locked = TestCompoundFileWriter.file(
            streams: [("EncryptionInfo", Data(made.info)), ("EncryptedPackage", Data(made.package))]
        )
        let book = try makePackagedFile("Locked", format: format, fileExtension: url.pathExtension) { try locked.write(to: $0) }
        XCTAssertTrue(book.isPasswordProtected, "the file needs no password")
        return book
    }

    /// Writes `book`'s text cache, index, and fingerprints as the cache
    /// batch does, and returns the book as its package now records it:
    /// current, fingerprinted, and analyzed.
    func commitCache(of book: Book) throws -> Book {
        var cached = book
        let index = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &cached))
        return try XCTUnwrap(LibraryPersistenceService.saveContentAnalysis(
            for: cached,
            index: index,
            cacheFormatVersion: cached.cacheFormatVersion
        ))
    }

    /// A library listing `books` and any folder rows the test needs, without the app's services.
    @MainActor
    func makeModel(with books: [Book], folders: [BookFolder] = []) -> LibraryViewModel {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: books, folders: folders)
        return model
    }

    /// The bytes of the file at `url`, or nil when there is none.
    func contents(of url: URL) -> Data? {
        try? Data(contentsOf: url)
    }

    /// The `MAINTENANCE_SKIPPED_IN_CLOUD` line `pass` writes when it skipped
    /// `count` books, up to the words after the count, so a search finds
    /// exactly that count.
    func skipLine(_ pass: MaintenancePass, count: Int) -> String {
        let books = count == 1 ? "book whose" : "books whose"
        return "MAINTENANCE_SKIPPED_IN_CLOUD: \(pass.rawValue): skipped \(count) \(books) "
    }

    /// How many lines of the debug log hold `text`, read after every queued
    /// log write.
    func logLineCount(_ text: String) -> Int {
        debugLogLines(containing: text).count
    }

    /// A directory named `name` in `folder`, holding a file, as an
    /// interrupted import leaves one. Removed when the test ends.
    func makeLeftover(named name: String, in folder: URL) throws -> URL {
        let leftover = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try Data("left".utf8).write(to: leftover.appendingPathComponent("book.txt"))
        addTeardownBlock { try? FileManager.default.removeItem(at: leftover) }
        return leftover
    }
}

/// Writes the sync's record of a book's files into its `package`: the files
/// at `away`, by their paths in it, are only in the sync folder, and those at
/// `here` are on this device too (FR43).
func writeStorePointer(for bookID: UUID = UUID(), away: [String] = [], here: [String] = [], in package: URL) throws {
    let files = (away + here).map { path in
        StorePointer.File(
            path: path, sha256: String(repeating: "a", count: 64), size: 1, modified: 0, onThisDevice: here.contains(path)
        )
    }
    try StoreFetch.write(StorePointer(
        formatVersion: SyncFormats.currentVersion, storeID: UUID(), bookID: bookID, manifest: "m.json", uploaded: "m.json", files: files
    ), in: package)
}

extension Book {
    /// `writeStorePointer` for this book and its package.
    func writeSyncPointer(away: [String], here: [String] = []) throws {
        try writeStorePointer(for: id, away: away, here: here, in: tmbDirectory)
    }

    /// Leaves this book as Remove Download does: its own file is only in the
    /// sync folder, and its text, its record and the rest stay (FR46).
    func freeDownload() throws {
        try writeSyncPointer(away: [bookFileURL.lastPathComponent])
        try FileManager.default.removeItem(at: bookFileURL)
    }
}

/// The IDs of the books a cache generation was told about
/// (`MarkdownCacheService.extractionObserver`), recorded from whichever
/// thread generates.
final class BookIDRecorder: @unchecked Sendable {
    /// Guards `ids`.
    private let lock = NSLock()
    /// The IDs recorded so far.
    private var ids: Set<UUID> = []

    /// Records `id`.
    func record(_ id: UUID) {
        lock.withLock { _ = ids.insert(id) }
    }

    /// Whether `id` was recorded.
    func contains(_ id: UUID) -> Bool {
        lock.withLock { ids.contains(id) }
    }
}
