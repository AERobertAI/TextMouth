import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// What an item is on the disk, read without following a link: its kind and mode, its number, its dates, and what it holds.
/// Two looks at one path are equal only when nobody changed, replaced or touched the item between them.
struct ItemOnDisk: Equatable {
    private let facts: [Int64]
    private let content: Data

    init(at path: String) throws {
        var status = stat()
        guard lstat(path, &status) == 0 else { throw CocoaError(.fileReadNoSuchFile) }
        facts = [
            Int64(clamping: status.st_ino), Int64(status.st_mode), Int64(status.st_flags), Int64(status.st_size),
            Int64(status.st_mtimespec.tv_sec), Int64(status.st_mtimespec.tv_nsec),
            Int64(status.st_birthtimespec.tv_sec), Int64(status.st_birthtimespec.tv_nsec),
        ]
        switch status.st_mode & S_IFMT {
        case S_IFREG: content = try Data(contentsOf: URL(fileURLWithPath: path))
        case S_IFLNK: content = Data(try FileManager.default.destinationOfSymbolicLink(atPath: path).utf8)
        default: content = Data()
        }
    }

    /// Every item in `root` by its path from there, and `root` itself by an empty one.
    static func all(in root: URL) throws -> [String: ItemOnDisk] {
        let inside = root.isFolder ? try FileManager.default.subpathsOfDirectory(atPath: root.path) : []
        return try Dictionary(uniqueKeysWithValues: ([""] + inside).map { path in
            (path, try ItemOnDisk(at: path.isEmpty ? root.path : "\(root.path)/\(path)"))
        })
    }
}

extension Book {
    /// The row that this book's record on the disk makes.
    func asStored() throws -> Book {
        Book(
            record: try BookInfo.load(from: tmbDirectory), filePath: filePath, folderPath: folderPath,
            tmbDirectoryName: tmbDirectoryName, home: home
        )
    }
}

/// What the tests of temporary books share (FR131): a folder for the items they open, a library folder for the imports that
/// a temporary book is compared with, and a look at every place where an import could leave something. The listener's index
/// is put back after each test.
class TemporaryBookTestCase: XCTestCase {
    /// The folder for the items to open, outside the library.
    private(set) var sources = URL(fileURLWithPath: "/")
    /// The library folder for the books to compare with.
    let shelf = "Temporary Comparison \(UUID().uuidString.prefix(8))"
    private var sandbox: LibraryIndexSandbox?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(TextMouthRuntime.current.isHostedTest)
        sandbox = try LibraryIndexSandbox.capture()
        sources = try makeSandboxDirectory("TemporaryBook")
    }

    override func tearDownWithError() throws {
        TemporaryBook.waitForRemovals()
        sandbox?.restore()
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(shelf, isDirectory: true))
        try super.tearDownWithError()
    }

    // MARK: Items to open

    /// Writes `text` to a new file at `path` among the sources, with the folders it is in.
    @discardableResult
    func write(_ text: String, to path: String) throws -> URL {
        let file = sources.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file, options: .withoutOverwriting)
        return file
    }

    /// A short text.
    func note(_ path: String = "Harbour Notes.txt") throws -> URL {
        try write("The tide turns at nine.\n\nThe second ferry waits for the mail, and the third one does not.", to: path)
    }

    /// A track of silence at `path` among the sources, `seconds` long, with the folders it is in.
    @discardableResult
    func track(_ path: String, seconds: Double) throws -> URL {
        let file = sources.appendingPathComponent(path)
        try ToneWriting.writeWAVE([.silence(seconds)], to: file, sampleRate: 8_000)
        return file
    }

    /// A folder of two tracks, the second one longer.
    func tracks() throws -> URL {
        try track("Three Evenings/01 First Evening.wav", seconds: 0.5)
        return try track("Three Evenings/02 Second Evening.wav", seconds: 1).deletingLastPathComponent()
    }

    /// A ZIP archive of `entries` among the sources.
    func zip(_ name: String, _ entries: [TestZIPEntry]) throws -> URL {
        let archive = sources.appendingPathComponent(name)
        try FileManager.default.moveItem(at: makeTemporaryZip(prefix: "TemporaryBook", orderedEntries: entries), to: archive)
        return archive
    }

    /// A TextMouth package outside the library, as a listener gets one from another Mac: a text's book, taken out of the
    /// library once `change` has worked on it there.
    func package(_ name: String, changing change: (Book) throws -> Void = { _ in }) throws -> URL {
        let book = try FileImportService.importFile(from: note("Texts for Packages/\(name).txt"), toFolder: shelf)
        try change(book)
        return try takeOut(book, as: name)
    }

    /// Takes the package of `book`, one of a library, out among the sources, as `name`.
    func takeOut(_ book: Book, as name: String) throws -> URL {
        let package = sources.appendingPathComponent("\(name).tmb", isDirectory: true)
        try FileManager.default.moveItem(at: book.tmbDirectory, to: package)
        return package
    }

    /// Changes the record of `book` in its package, with nothing of a library's own rules for such a change.
    func rewriteRecord(of book: Book, _ change: (inout BookInfo) throws -> Void) throws {
        var info = try BookInfo.load(from: book.tmbDirectory)
        try change(&info)
        try info.save(to: book.tmbDirectory)
    }

    // MARK: A book that is open

    /// A temporary book that a test has opened.
    @MainActor
    struct Opened {
        /// The registry that knows it, and nothing else.
        let sessions: TemporaryBookSessions
        let id: UUID
        /// The book's own library.
        let library: LibraryViewModel

        /// The book as its library has it now.
        func book() throws -> Book { try XCTUnwrap(library.bookByID(id)) }
    }

    /// Opens `url` as a temporary book that no reader has open. It goes when the test ends.
    @MainActor
    func open(_ url: URL) throws -> Opened {
        let sessions = TemporaryBookSessions()
        addTeardownBlock { @MainActor in sessions.endAll() }
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: url)))
        return Opened(sessions: sessions, id: id, library: try XCTUnwrap(sessions.library(ofBook: id)))
    }

    /// Runs `work` on a temporary book and checks that it changed nothing of the listener's: each item in the library's folder
    /// and the index are as they were, and the library's writer was handed nothing private.
    @MainActor
    func leavingTheLibraryAlone(_ work: () async throws -> Void) async throws {
        LibraryPersistenceService.flushPendingSave()
        let places = [TextMouthPaths.libraryDir, TextMouthPaths.libraryIndexFile].filter(isThere)
        let before = try places.map(ItemOnDisk.all(in:))
        let refusals = { self.debugLogLines(containing: "Refused private data").count }
        let refusalsBefore = refusals()
        try await work()
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(try places.map(ItemOnDisk.all(in:)), before)
        XCTAssertEqual(refusals(), refusalsBefore)
    }

    // MARK: What is left

    /// The path of everything in the folders where an import builds, unpacks or publishes, each beginning with its folder's
    /// name. A file that only keeps the name of a home that has gone is no trace.
    func traces() -> Set<String> {
        let folders = [
            MachineLocalPaths.temporaryBooks, MachineLocalPaths.importStaging, MachineLocalPaths.archiveExtraction,
            ImportScratchSpace.inLibraryArchiveExtraction, TextMouthPaths.libraryDir,
        ]
        return Set(folders.flatMap { folder in
            ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? [])
                .filter { !onlyKeepsAName(folder.appendingPathComponent($0)) }
                .map { "\(folder.lastPathComponent)/\($0)" }
        })
    }

    /// The private folder of `book`.
    func directory(of book: Book) throws -> URL { try XCTUnwrap(book.home.directory) }

    /// Whether anything is at `url`, a link that leads nowhere included, but not the file that keeps a gone home's name.
    func isThere(_ url: URL) -> Bool { (try? ItemOnDisk(at: url.path)) != nil && !onlyKeepsAName(url) }

    /// Whether the item at `url` is the empty file that keeps the name of a home that has gone (`LibraryHome.remove()`).
    func onlyKeepsAName(_ url: URL) -> Bool {
        url.deletingLastPathComponent().path == MachineLocalPaths.temporaryBooks.path && (try? Data(contentsOf: url))?.isEmpty == true
    }
}
