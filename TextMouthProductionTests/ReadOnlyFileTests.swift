import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// A file on a CD, a disk image or a locked share is read-only, and its copy in the library was so too (B340): the system
/// refuses to replace such a file, and nothing in a read-only folder can be deleted. An import makes its copies writable, and
/// what an earlier version copied becomes writable when TextMouth replaces or deletes it. The listener's own files keep their
/// permissions. The tests of the sync, of the conversions and of Recently Deleted have a read-only case each.
final class ReadOnlyFileTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// The library folder this test imports into, by its name and on the disk.
    private let folderPath = "Read-Only Files \(UUID().uuidString.prefix(8))"
    private var library: URL { TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true) }
    /// Where the listener's own files are, outside the library. Set-up makes it.
    private var sources = URL(fileURLWithPath: "/nonexistent", isDirectory: true)

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        sources = try makeSandboxDirectory("read-only-sources")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        // This runs before the block that removes `sources`. Whatever TextMouth does with a read-only folder, none stays.
        addTeardownBlock { [library, sources] in
            [library, sources].forEach(Self.makeDeletable)
            try? FileManager.default.removeItem(at: library)
        }
    }

    override func tearDownWithError() throws {
        // Nil when set-up failed at once.
        sandbox?.restore()
    }

    // MARK: - Helpers

    /// Gives everything in `folder` the permissions that let it be deleted.
    private static func makeDeletable(_ folder: URL) {
        FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.forEach {
            if let item = $0 as? URL { setPermissions(0o755, of: item) }
        }
    }

    /// Gives the item at `url` itself, not what a link there leads to, the permissions `mode`.
    private static func setPermissions(_ mode: mode_t, of url: URL) {
        XCTAssertEqual(lchmod(url.path, mode), 0, url.lastPathComponent)
    }

    /// Gives `folder` and everything in it the permissions that they have on many a CD.
    private func makeAllReadOnly(_ folder: URL) throws {
        for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path) + [""] {
            Self.setPermissions(0o555, of: folder.appendingPathComponent(path))
        }
    }

    /// The permissions of the item at `url` itself, such as 0o444.
    private func permissions(of url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    /// The paths of what is in `folder` and can't be changed.
    private func readOnlyPaths(in folder: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { path in
            try permissions(of: folder.appendingPathComponent(path)) & 0o200 == 0
        }
    }

    /// A folder of the listener's on a CD, with two tracks.
    private func makeTapes() throws -> URL {
        let folder = try DAISYPackageFixtures.writeFolder(["Side A/01.mp3": "one", "Side A/02.mp3": "two"], named: "Tapes", in: sources)
        try makeAllReadOnly(folder)
        return folder
    }

    /// A rich text package of the listener's, which is a folder in its book's package too.
    private func makeRichTextPackage() throws -> URL {
        let package = sources.appendingPathComponent("Harbour Notes.rtfd", isDirectory: true)
        try FileManager.default.copyItem(at: formatSampleURL("rtfd/headings.rtfd"), to: package)
        return package
    }

    /// Whether the system itself puts a file with the permissions `new` over one with `old`, tried in `folder`.
    /// - Parameter tagged: whether the old one has a tag, which the system gives to the new one.
    static func systemReplaces(
        _ old: mode_t = 0o444, by new: mode_t = 0o644, tagged: Bool = false,
        options: FileManager.ItemReplacementOptions = [], in folder: URL
    ) throws -> Bool {
        let trial = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: trial, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: trial) }
        let there = trial.appendingPathComponent("old"), coming = trial.appendingPathComponent("new")
        for file in [there, coming] { try Data(file.lastPathComponent.utf8).write(to: file) }
        if tagged { XCTAssertEqual(setxattr(there.path, "com.textmouth.test", "red", 3, 0, 0), 0) }
        setPermissions(old, of: there)
        setPermissions(new, of: coming)
        _ = try? FileManager.default.replaceItemAt(there, withItemAt: coming, options: options)
        return try Data(contentsOf: there) == Data("new".utf8)
    }

    // MARK: - Imports

    /// A single file comes into the library writable.
    func testAReadOnlyFileIsWritableInTheLibrary() throws {
        for mode in [mode_t(0o444), 0o555] {
            let file = sources.appendingPathComponent("Crossing \(mode).txt")
            try Data("The ferry leaves from pier \(mode).".utf8).write(to: file)
            Self.setPermissions(mode, of: file)

            let book = try FileImportService.importFileWithReport(from: file, toFolder: folderPath).book

            XCTAssertEqual(try readOnlyPaths(in: book.tmbDirectory), [])
            XCTAssertEqual(try permissions(of: file), Int(mode))
        }
    }

    /// So do the files of a talking book, which its CD holds in folders.
    func testATalkingBookOnACDIsWritableInTheLibrary() throws {
        let disc = try DAISYPackageFixtures.writeFolder(DAISYPackageFixtures.navigationBook, named: "Rope Splicing", in: sources)
        try makeAllReadOnly(disc)

        let book = try FileImportService.importFileWithReport(from: disc, toFolder: folderPath).book

        XCTAssertEqual(book.format, .daisy)
        XCTAssertEqual(try readOnlyPaths(in: book.tmbDirectory), [])
        XCTAssertEqual(try readOnlyPaths(in: disc), try FileManager.default.subpathsOfDirectory(atPath: disc.path))
    }

    /// A rich text package is copied as one folder. With a link in it, it couldn't come from a CD at all: the link is taken out
    /// of the copy, and nothing can be taken out of a read-only folder.
    func testARichTextPackageOnACDIsWritableInTheLibrary() throws {
        let outside = sources.appendingPathComponent("Outside.txt"), package = try makeRichTextPackage()
        try Data("Not part of the book.".utf8).write(to: outside)
        Self.setPermissions(0o444, of: outside)
        try FileManager.default.createSymbolicLink(at: package.appendingPathComponent("Outside.txt"), withDestinationURL: outside)
        try makeAllReadOnly(package)

        let book = try FileImportService.importFileWithReport(from: package, toFolder: folderPath).book

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: book.filePath), ["TXT.rtf"])
        XCTAssertEqual(try readOnlyPaths(in: book.tmbDirectory), [])
        XCTAssertEqual(try permissions(of: outside), 0o444)
    }

    /// The tracks of an audiobook, and what is in a TextMouth package, are copied by steps of their own.
    func testTracksAndPackagesOnACDAreWritableInTheLibrary() throws {
        let tapes = try makeTapes(), tracks = library.appendingPathComponent("Tracks.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: tracks, withIntermediateDirectories: true)
        let staging = try ImportStaging.makeEmpty(publishingTo: library.appendingPathComponent("Package.tmb", isDirectory: true))

        try FileImportService.copyTracks([("Side A/01.mp3", tapes.appendingPathComponent("Side A/01.mp3"))], into: tracks)
        try staging.copyContents(of: tapes)

        for (copy, count) in [(tracks, 2), (staging.directory, 3)] {
            XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: copy.path).count, count)
            XCTAssertEqual(try readOnlyPaths(in: copy), [])
        }
        XCTAssertEqual(try readOnlyPaths(in: tapes).count, 3)
        staging.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.directory.path))
    }

    /// An archive records the permissions of what is in it. None of them reaches the unpacked files.
    func testUnpackedFilesAreWritable() throws {
        let archive = sources.appendingPathComponent("Tapes.zip"), unpacked = sources.appendingPathComponent("Unpacked", isDirectory: true)
        try FileManager.default.zipItem(at: makeTapes(), to: archive)
        let recorded = try Archive(url: archive, accessMode: .read).map { ($0.fileAttributes[.posixPermissions] as? NSNumber)?.intValue }
        XCTAssertEqual(Set(recorded), [0o555])

        try ArchiveExtractor.extract(archiveAt: archive, into: unpacked, budget: ArchiveBudget())

        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: unpacked.path).count, 4)
        XCTAssertEqual(try readOnlyPaths(in: unpacked), [])
    }

    // MARK: - Books That an Earlier Version Copied

    /// Saves `title` as the title of `book`, the one book of a library, in its file, as the details' editor does.
    @MainActor
    private func save(title: String, of book: Book) throws -> EPUBMetadataSave {
        let opened = try EPUBParser.readMetadata(url: book.bookFileURL)
        var edited = opened
        edited.title = title
        return PhoneLibraryFixture.model(books: [book]).saveEPUBMetadata(edited, openedAs: opened, for: book, writingToFile: true)
    }

    /// The details of a book are written into its read-only file.
    @MainActor
    func testDetailsAreWrittenIntoAReadOnlyBook() throws {
        let book = try FileImportService.importFileWithReport(from: requireFile("alice.epub"), toFolder: folderPath).book
        Self.setPermissions(0o444, of: book.bookFileURL)

        let result = try save(title: "Down the Rabbit Hole", of: book)

        guard case .saved = result else { return XCTFail(result.message) }
        XCTAssertEqual(try EPUBParser.readMetadata(url: book.bookFileURL).title, "Down the Rabbit Hole")
    }

    /// A book can be a file of the listener's own, outside the library. One that they protected is replaced only where the
    /// system itself does that, and keeps its permissions.
    @MainActor
    func testAProtectedFileOutsideTheLibraryStaysProtected() throws {
        let file = sources.appendingPathComponent("Alice.epub")
        try FileManager.default.copyItem(at: requireFile("alice.epub"), to: file)
        let bytes = try Data(contentsOf: file)
        Self.setPermissions(0o444, of: file)
        let book = Book(
            title: "Alice", format: .epub, filePath: file.path, md5Hash: "alice", folderPath: folderPath, tmbDirectoryName: "Alice.tmb"
        )

        _ = try save(title: "Down the Rabbit Hole", of: book)

        XCTAssertEqual(try permissions(of: file), 0o444)
        XCTAssertEqual(try Data(contentsOf: file) == bytes, try !Self.systemReplaces(in: sources))
    }

    /// A book is deleted though its text is in a read-only folder.
    @MainActor
    func testABookInAReadOnlyFolderIsDeleted() throws {
        // Never into the listener's own Trash.
        let config = ConfigService.shared, previous = config.config.moveToTrashInsteadOfDeleting
        config.config.moveToTrashInsteadOfDeleting = false
        defer { config.config.moveToTrashInsteadOfDeleting = previous }
        let book = try FileImportService.importFileWithReport(from: makeRichTextPackage(), toFolder: folderPath).book
        try makeAllReadOnly(book.bookFileURL)

        try FileImportService.deleteBookPackage(book)

        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
    }

    // MARK: - The System

    /// Writes down what this system does itself with a read-only file that is to be replaced, and fails for no answer. macOS
    /// 27.2.1 refuses each of these.
    func testWhatThisSystemDoesWithReadOnlyFiles() throws {
        let cases: [(what: String, isReplaced: Bool)] = try [
            ("an old file 444", Self.systemReplaces(in: sources)),
            ("an old file 555", Self.systemReplaces(0o555, in: sources)),
            ("an old file 444, with new metadata only", Self.systemReplaces(options: .usingNewMetadataOnly, in: sources)),
            ("a new file 444 over one with a tag", Self.systemReplaces(0o644, by: 0o444, tagged: true, in: sources))
        ]
        for item in cases {
            print("READ_ONLY_REPLACED \(ProcessInfo.processInfo.operatingSystemVersionString): \(item.what): \(item.isReplaced ? "yes" : "refused")")
        }
    }
}
