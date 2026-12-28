import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// What Import Folder does with a folder that holds several books, or one
/// among other files, or a DAISY talking book (FR79).
final class FolderBooksImportTests: XCTestCase {
    private typealias DAISY = DAISYPackageFixtures
    private typealias Publications = PublicationFolderFixtures

    /// Where this test's folders are written, outside the library.
    private var sources: URL!
    /// The library folder the books go into.
    private let folderPath = "FolderBooks-\(UUID().uuidString)"

    override func setUpWithError() throws {
        sources = try makeSandboxDirectory("folder-books")
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    }

    /// Writes `files` into a folder named `name` in this test's sources.
    private func writeFolder(_ files: [String: String], named name: String) throws -> URL {
        try DAISY.writeFolder(files, named: name, in: sources)
    }

    /// Looks through `folder` as Import Folder does.
    private func look(through folder: URL) throws -> FileImportService.FolderBooks? {
        let scratch = try ArchiveExtractionDirectory.make()
        defer { scratch.remove() }
        let unpacking = NestedArchiveUnpacking(
            directory: scratch.nestedDirectory, budget: ArchiveBudget(), depth: 1,
            isCancelled: { false }, progress: nil
        )
        return try FileImportService.folderBooks(in: folder, unpacking: unpacking)
    }

    /// The names of what was found to import, in order.
    private func names(_ found: FileImportService.FolderBooks) -> [String] {
        found.candidates.books.map(\.lastPathComponent)
    }

    /// Every file under `folder`, by its path inside it.
    private func contents(of folder: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted()
    }

    // MARK: - Books in Folders of Their Own

    /// Each book in a folder of its own imports as the book it is, beside the
    /// ordinary files; a picture is passed over, and nothing in the chosen
    /// folder changes.
    func testBooksInTheirOwnFoldersEachImportAsThemselves() throws {
        let shelf = try writeFolder(
            DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac")
                .merging(DAISY.entries(DAISY.silentNavigationBook, inFolder: "Rope Splicing")) { first, _ in first }
                .merging(["Berths.txt": "Berth three is for visitors.", "photo.jpg": "stand-in picture"]) { first, _ in first },
            named: "Shelf"
        )
        let before = try contents(of: shelf)

        let found = try XCTUnwrap(look(through: shelf))
        XCTAssertEqual(names(found), ["Berths.txt", "Rope Splicing", "Tidal Almanac"])
        XCTAssertEqual(found.candidates.failures, [])
        XCTAssertEqual(found.candidates.nonBookFiles.total, 1)

        let result = FileImportService.importFolderBooks(found, toFolder: folderPath)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.books.map(\.format.rawValue).sorted(), ["daisy", "epub", "text"])
        XCTAssertEqual(try contents(of: shelf), before)
    }

    /// A book imported from a folder is known again when the same folder is
    /// chosen a second time.
    func testChoosingTheFolderAgainAddsNothing() throws {
        let shelf = try writeFolder(DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac"), named: "Again")
        let first = FileImportService.importFolderBooks(try XCTUnwrap(look(through: shelf)), toFolder: folderPath)
        let hashes = Set(first.books.map(\.md5Hash))

        let second = FileImportService.importFolderBooks(
            try XCTUnwrap(look(through: shelf)), toFolder: folderPath, existingHashes: hashes
        )

        XCTAssertEqual(first.books.count, 1)
        XCTAssertEqual(second.books.count, 0)
        XCTAssertEqual(second.skippedDuplicates, 1)
    }

    // MARK: - A Book Loose Among Other Files

    /// An unpacked EPUB lying among other files imports with its own files
    /// alone, and the others import as what they are.
    func testALooseBookAmongOtherFilesImportsAlone() throws {
        let downloads = try writeFolder(
            Publications.epub().merging(["Receipt.txt": "Two fenders, paid."]) { first, _ in first },
            named: "Downloads"
        )

        let found = try XCTUnwrap(look(through: downloads))
        XCTAssertEqual(names(found), ["Downloads", "Receipt.txt"])
        let members = try XCTUnwrap(found.loose.values.first?.members)
        XCTAssertFalse(members.contains { $0.localizedCaseInsensitiveContains("receipt") }, "\(members)")

        let result = FileImportService.importFolderBooks(found, toFolder: folderPath)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.books.map(\.format.rawValue).sorted(), ["epub", "text"])
    }

    /// A loose book whose own files can't be told is refused in words, and
    /// the rest of the folder imports.
    func testAnUnsureLooseBookIsRefusedAndTheRestImports() throws {
        let downloads = try writeFolder(
            Publications.wordDocument.merging(["Receipt.txt": "Two fenders, paid."]) { first, _ in first },
            named: "Office Downloads"
        )

        let found = try XCTUnwrap(look(through: downloads))

        XCTAssertEqual(names(found), ["Receipt.txt"])
        XCTAssertEqual(found.candidates.failures.map(\.fileName), ["Office Downloads"])
        XCTAssertEqual(found.candidates.failures.map(\.message), [ImportProgressWording.looseBookUnsure])
    }

    // MARK: - Folders Left as They Were

    /// A folder that is one book, or holds no book folder, is imported as it
    /// always was.
    func testAFolderThatIsOneBookOrHoldsNoBookFolderIsLeftToItsImport() throws {
        let cases: [(String, [String: String])] = [
            ("an EPUB", Publications.epub()),
            ("a Word document", Publications.wordDocument),
            ("a DAISY book", DAISY.silentNavigationBook),
            ("two package files", DAISY.twoBooksFolder),
            ("text files alone", ["One.txt": "One.", "Two.txt": "Two."]),
            ("no book", ["photo.jpg": "stand-in picture"])
        ]
        for (label, files) in cases {
            let folder = try writeFolder(files, named: "Alone \(label)")
            XCTAssertNil(try look(through: folder), label)
        }
    }

    // MARK: - What Is Passed Over

    /// Links, apps, hidden items, and a saved page's own pictures folder are
    /// passed over.
    func testLinksPackagesAndSavedPagePicturesArePassedOver() throws {
        let elsewhere = try writeFolder(["Secret.txt": "Not chosen."], named: "Elsewhere")
        let shelf = try writeFolder(
            DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac").merging([
                "Harbor.html": "<html><body><p>The harbor opens at six.</p></body></html>",
                "Harbor_files/notes.txt": "Part of the saved page.",
                "Tool.app/Contents/readme.txt": "Inside an application."
            ]) { first, _ in first },
            named: "Mixed"
        )
        try FileManager.default.createSymbolicLink(
            at: shelf.appendingPathComponent("Shortcut"), withDestinationURL: elsewhere
        )

        let found = try XCTUnwrap(look(through: shelf))

        XCTAssertEqual(names(found), ["Harbor.html", "Tidal Almanac"])
    }

    /// Looking through a folder stops when the import is cancelled.
    func testLookingThroughAFolderCanBeCancelled() throws {
        let shelf = try writeFolder(DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac"), named: "Stop")
        let cancellation = ImportCancellation()
        cancellation.cancel()

        // The `try` inside makes the closure one that throws.
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertThrowsError(try look(through: shelf)) { XCTAssertTrue($0 is ImportCancelled, "\($0)") }
        }
    }

    // MARK: - Talking Books

    /// A folder that is a DAISY 3 talking book imports as the audiobook it
    /// is, as its ZIP does, and its folder is never offered for removal.
    func testADAISY3TalkingBookFolderImportsAsAnAudiobook() throws {
        let folder = sources.appendingPathComponent("Talking Timetables", isDirectory: true)
        for (path, data) in try DAISYPackageImportTests.talkingBookEntries() {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        let before = try contents(of: folder)

        let imported = try FileImportService.importFolderItem(from: folder, toFolder: folderPath)

        XCTAssertEqual(imported.book.format, .audio)
        XCTAssertTrue(imported.isFromFolder)
        XCTAssertFalse(imported.mayDeleteOriginal)
        XCTAssertEqual(try contents(of: folder), before)
    }

    /// The same for a DAISY 2.02 talking book.
    func testADAISY202TalkingBookFolderImportsAsAnAudiobook() throws {
        let text = DAISY.navigationBook
            .filter { !$0.key.hasPrefix("audio/") }
            .mapValues { $0.replacingOccurrences(of: ".mp3", with: ".wav") }
        let folder = try writeFolder(text, named: "Talking Splices")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("audio"), withIntermediateDirectories: true
        )
        for (name, seconds) in [("part1.wav", 10.0), ("part2.wav", 11.0)] {
            try AudioTestFixtures.writeSilence(to: folder.appendingPathComponent("audio/\(name)"), duration: seconds)
        }

        let imported = try FileImportService.importFolderItem(from: folder, toFolder: folderPath)

        XCTAssertEqual(imported.book.format, .audio)
        XCTAssertEqual(imported.book.title, "Notes on Rope Splicing")
    }

    /// A DAISY book with text and no audio keeps its text import.
    func testADAISYFolderWithoutAudioStaysText() throws {
        let folder = try writeFolder(DAISY.silentNavigationBook, named: "Quiet Splices")

        let imported = try FileImportService.importFolderItem(from: folder, toFolder: folderPath)

        XCTAssertEqual(imported.book.format, .daisy)
        XCTAssertTrue(imported.isFromFolder)
    }
}
