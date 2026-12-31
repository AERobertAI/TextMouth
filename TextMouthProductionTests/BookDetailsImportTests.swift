import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthParsers

/// The series and the narrator each way a book comes into the library gives
/// it (FR110, FR114), in its row and in its package's record.
final class BookDetailsImportTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// The library folder this test imports into.
    private let folderPath = "Book Details \(UUID().uuidString)"
    /// Where this test's source files are written, outside the library.
    private var sourceDirectory: URL?

    /// Publish a cleanup target only once the temporary directory exists.
    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        sourceDirectory = try AudioTestFixtures.makeTemporaryDirectory()
    }

    /// XCTest also tears down a failed setup. No import could have run
    /// before the sources were ready, so there is then nothing to remove.
    override func tearDownWithError() throws {
        sandbox?.restore()
        guard let sources = sourceDirectory else { return }
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
        try? FileManager.default.removeItem(at: sources)
    }

    /// What every file here names.
    private static let named = NamedDetails(series: "Harbour Notices", number: "2", narrators: ["Ute Halvorsen"])

    /// An audiobook's tags that name it.
    private static let tags: [TaggedAudioFixtures.Tag] = [
        ("©ART", "Odile Banerjee"), ("NARRATOR", "Ute Halvorsen"), ("SERIES", "Harbour Notices"), ("SERIES-PART", "2"),
    ]

    /// Fails unless `book`'s row and its package's record hold `named`, and
    /// say that the person typed none of it.
    private func assertDetails(of book: Book, are named: NamedDetails, line: UInt = #line) throws {
        XCTAssertEqual(book.details, BookDetails(named), book.title, line: line)
        XCTAssertEqual(book.fieldsEditedByHand, [], book.title, line: line)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.details, BookDetails(named).stored, book.title, line: line)
    }

    /// All thirteen names must reach both the row and the package even
    /// when the file has no series or narrator to save beside them (B390).
    func testAnEPUBWithThirteenAuthorsKeepsEveryName() throws {
        let names = (1...13).map { "Author, \($0)" }
        let creators = names.map { "<dc:creator>\($0)</dc:creator>" }.joined()
        let package = TextPipelineFixtures.packageDocument(metadata: "<dc:title>Contributors</dc:title>" + creators)
        let zipped = try makeTemporaryZip(prefix: "ManyAuthors", orderedEntries: TextPipelineFixtures.minimalEPUB(packageDocument: package))
        let epub = try XCTUnwrap(sourceDirectory).appendingPathComponent("Contributors.epub")
        try FileManager.default.moveItem(at: zipped, to: epub)
        let book = try FileImportService.importFileWithReport(from: epub, toFolder: folderPath).book
        XCTAssertEqual(book.author, names.first)
        XCTAssertEqual(book.authorNames, names)
        try assertDetails(of: book, are: NamedDetails(authors: names))
        XCTAssertFalse(LibraryViewModel.needsMetadataRefresh(book))
    }

    /// A file of each kind keeps what it names, and is stamped with the
    /// reader that reads it, so no launch reads it for them again.
    func testAnImportedFileKeepsWhatItNames() throws {
        let sources = try XCTUnwrap(sourceDirectory)
        let package = TextPipelineFixtures.packageDocument(metadata: """
            <dc:title>Tide Tables</dc:title><dc:creator>Odile Banerjee</dc:creator>
            <dc:contributor id="n">Ute Halvorsen</dc:contributor><meta refines="#n" property="role" scheme="marc:relators">nrt</meta>
            <meta property="belongs-to-collection" id="s">Harbour Notices</meta>
            <meta refines="#s" property="collection-type">series</meta><meta refines="#s" property="group-position">2</meta>
            """)
        let zipped = try makeTemporaryZip(prefix: "BookDetails", orderedEntries: TextPipelineFixtures.minimalEPUB(packageDocument: package))
        let epub = sources.appendingPathComponent("Tide Tables.epub")
        try FileManager.default.moveItem(at: zipped, to: epub)
        let audio = sources.appendingPathComponent("Tide Tables.m4a")
        try TaggedAudioFixtures.writeMPEG4(to: audio, tags: Self.tags)
        for file in [epub, audio] {
            let book = try FileImportService.importFileWithReport(from: file, toFolder: folderPath).book
            XCTAssertEqual(book.author, "Odile Banerjee")
            try assertDetails(of: book, are: Self.named)
            XCTAssertFalse(LibraryViewModel.needsMetadataRefresh(book), file.lastPathComponent)
        }

        let silent = sources.appendingPathComponent("Silence.wav")
        try AudioTestFixtures.writeSilence(to: silent)
        try assertDetails(of: FileImportService.importFileWithReport(from: silent, toFolder: folderPath).book, are: NamedDetails())
    }

    /// An archive of tracks takes its first track's.
    func testAnArchiveOfTracksTakesWhatItsFirstTrackNames() throws {
        let sources = try XCTUnwrap(sourceDirectory)
        let tracks = sources.appendingPathComponent("Tide Tables", isDirectory: true)
        try FileManager.default.createDirectory(at: tracks, withIntermediateDirectories: true)
        try TaggedAudioFixtures.writeMPEG4(to: tracks.appendingPathComponent("Part 2.m4a"), tags: Self.tags)
        try TaggedAudioFixtures.writeMPEG4(to: tracks.appendingPathComponent("Part 10.m4a"), tags: [("NARRATOR", "Somebody Else")])
        let archive = sources.appendingPathComponent("Tide Tables.zip")
        try FileManager.default.zipItem(at: tracks, to: archive, shouldKeepParent: false)

        let book = try FileImportService.importAudioZipWithReport(from: archive, toFolder: folderPath).book

        XCTAssertEqual(book.author, Book.unknownAuthor, "a track's artist may be the narrator, or one author of several")
        try assertDetails(of: book, are: Self.named)
    }

    /// A row that lost its details gets its package's, with their notes, and
    /// one that has its own keeps them; as does one whose details only a
    /// later TextMouth can read.
    func testARepairedRowKeepsItsDetails() throws {
        var packaged = Book(title: "Tide Tables", format: .epub, filePath: "/tmp/tide.epub", md5Hash: "hash")
        var row = packaged
        packaged.details = BookDetails(Self.named)
        packaged.markEditedByHand([.narrator])
        XCTAssertEqual(FileImportService.reconciledLibraryBook(row, with: packaged).details, packaged.details)
        row.details[.narrator] = "Benedikt Vandersloot"
        let repaired = FileImportService.reconciledLibraryBook(row, with: packaged)
        XCTAssertEqual(repaired.details[.narrator], "Benedikt Vandersloot")
        XCTAssertEqual(repaired.details[.series], "Harbour Notices")
        XCTAssertEqual(repaired.fieldsEditedByHand, [])

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(packaged)) as? [String: Any])
        object["details"] = "a later version's"
        let unreadable = try JSONDecoder().decode(Book.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(FileImportService.reconciledLibraryBook(unreadable, with: packaged).hasUnreadableDetails)
    }

    /// A package whose record a removal by an earlier TextMouth deleted has a
    /// marker without details: the book's file names them again.
    func testABookAddedBackWithAnEarlierMarkerTakesWhatItsFileNames() throws {
        let sources = try XCTUnwrap(sourceDirectory)
        let package = sources.appendingPathComponent("Added Back.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try TaggedAudioFixtures.writeMPEG4(to: package.appendingPathComponent("tide.m4a"), tags: Self.tags)
        let marker = RemovedFromLibraryMarker(book: Book(title: "Tide Tables", format: .audio, filePath: "/tmp/tide.m4a", md5Hash: "hash"))
        XCTAssertNil(marker.details)
        let book = try FileImportService.reconstructedBook(inPackage: package, marker: marker, folderPath: "", dateAdded: Date())
        XCTAssertEqual(book.details, BookDetails(Self.named))
    }
}
