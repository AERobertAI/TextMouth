import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Choosing a book's index file with Open Book… (FR79, F2): on the Mac it
/// imports the whole folder, exactly as Import Folder… imports it; where no
/// book is around the file, or the book lies among other files, it is
/// refused in words that say what is wrong;
/// on the iPhone, which is given that one file, it is refused with a
/// sentence that names Import Folder…. Each test imports into a library
/// folder of its own and puts the library index back afterwards.
final class PublicationIndexFileImportTests: XCTestCase {
    private typealias Fixtures = PublicationFolderFixtures

    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox!
    /// The library folder this test imports into.
    private var folderPath: String!
    /// Where this test's unpacked books are written, outside the library.
    private var sources: URL!

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        folderPath = "Index File Import \(UUID().uuidString.prefix(8))"
        sources = try makeSandboxDirectory("index-file-sources")
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
        if let folderPath {
            try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
        }
    }

    // MARK: - Helpers

    /// Imports the file `url` as Open Book… does, and removes the book's
    /// package when the test ends.
    private func openBook(_ url: URL) throws -> ImportedBook {
        let imported = try BraillePreferences.$tableForImports.withValue("en-us-g1.ctb") {
            try FileImportService.importChosenFile(from: url, toFolder: folderPath, observer: nil)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
        return imported
    }

    /// The text of `book`, as its content file holds it.
    private func readText(of book: Book) throws -> String {
        try String(contentsOf: book.tmbDirectory.appendingPathComponent(TextMouthPaths.contentMarkdownFileName), encoding: .utf8)
    }

    /// The names in this test's library folder.
    private func folderEntries() throws -> Set<String> {
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    /// The files of an eBraille book of one line of braille.
    private var eBrailleFiles: [String: String] {
        EBrailleFixtures.files(body: "<p>\(EBrailleFixtures.cells("HELLO"))</p>", systems: ["UEB grade 1"])
    }

    // MARK: - The Whole Folder Imports

    /// Each index file imports its whole folder as the book it holds, known
    /// by the folder's own checksum (so it is the book Import Folder… makes),
    /// recorded as from that folder, never offered for deletion, with the
    /// folder as it was.
    func testEachIndexFileImportsItsWholeFolder() throws {
        let content = odfContent(body: "<text:p>\(Fixtures.textSentence)</text:p>")
        let cases: [(name: String, files: [String: String], index: String, format: BookFormat, packedAs: String, sentence: String?)] = [
            ("EPUB by its container", Fixtures.epub(), "META-INF/container.xml", .epub, "epub", Fixtures.epubSentence),
            ("EPUB by its package document", Fixtures.epub(), "OEBPS/content.opf", .epub, "epub", Fixtures.epubSentence),
            ("EPUB with its package document at the top", Fixtures.epub(packageAtTop: true), "content.opf", .epub, "epub", Fixtures.epubSentence),
            ("Word", Fixtures.wordDocument, "[Content_Types].xml", .docx, "docx", Fixtures.wordSentence),
            ("OpenDocument text",
             Fixtures.openDocument(mediaType: "application/vnd.oasis.opendocument.text", content: content),
             "META-INF/manifest.xml", .odt, "odt", Fixtures.textSentence),
            ("eBraille by its package document", eBrailleFiles, "package.opf", .braille, "ebrl", nil),
            ("eBraille by its index", eBrailleFiles, "index.html", .braille, "ebrl", nil),
        ]
        for (number, example) in cases.enumerated() {
            let folder = try DAISYPackageFixtures.writeFolder(example.files, named: "Book \(number)", in: sources)
            let before = try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted()

            let imported = try openBook(folder.appendingPathComponent(example.index))

            let book = imported.book
            XCTAssertEqual(book.format, example.format, example.name)
            XCTAssertEqual(book.sourceFilePath, folder.path, example.name)
            XCTAssertEqual(book.md5Hash, try PublicationFolder.contentHash(of: folder), example.name)
            XCTAssertEqual(book.filePath, book.tmbDirectory.appendingPathComponent("Book \(number).\(example.packedAs)").path, example.name)
            XCTAssertTrue(imported.isFromFolder, example.name)
            XCTAssertFalse(imported.mayDeleteOriginal, "\(example.name): the index file or its folder must not be offered for deletion")
            if let sentence = example.sentence {
                XCTAssertTrue(try readText(of: book).contains(sentence), example.name)
            }
            XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted(), before, example.name)
        }
    }

    /// An eBraille folder's package document imports the eBraille book, not a
    /// DAISY book (the review of E2).
    func testAnEBrailleBookPackageDocumentIsNotImportedAsDAISY() throws {
        let folder = try DAISYPackageFixtures.writeFolder(eBrailleFiles, named: "Salt Ledger", in: sources)

        let book = try openBook(folder.appendingPathComponent("package.opf")).book

        XCTAssertEqual(book.format, .braille)
        XCTAssertNotEqual(book.format, .daisy)
        XCTAssertEqual(book.title, "The Salt Ledger")
    }

    /// The same folder chosen by its index file and as a folder is one book:
    /// the checksum is the same, so the second is found a duplicate.
    func testAnIndexFileAndItsFolderAreTheSameBook() throws {
        let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Almanac", in: sources)

        let byIndex = try openBook(folder.appendingPathComponent("META-INF/container.xml")).book
        let byFolder = try openBook(folder).book

        XCTAssertEqual(byIndex.md5Hash, byFolder.md5Hash)
        XCTAssertEqual(byIndex.format, byFolder.format)
        XCTAssertEqual(byIndex.title, byFolder.title)
    }

    /// A DAISY 3 package document, and any file that is no index file, import
    /// as they always did.
    func testOtherFilesImportAsTheyAlwaysDid() throws {
        let daisy = try DAISYPackageFixtures.writeFolder(DAISYPackageFixtures.packageBook, named: "Ferry Timetables", in: sources)
        let page = try DAISYPackageFixtures.writeFolder(
            ["index.html": "<html><body><h1>Harbour Office</h1><p>The office opens at nine.</p></body></html>"],
            named: "Page", in: sources
        )

        let daisyBook = try openBook(daisy.appendingPathComponent("book.opf")).book
        let pageBook = try openBook(page.appendingPathComponent("index.html")).book

        XCTAssertEqual(daisyBook.format, .daisy)
        XCTAssertEqual(daisyBook.title, "Ferry Timetables of the Outer Sound")
        XCTAssertEqual(pageBook.format, .html)
    }

    // MARK: - Refusals in Words

    /// A lone package document, with none of its files beside it, and a
    /// container that names a package document that is not there are refused
    /// saying that none of the files they list is there; nothing is added.
    func testAnIndexFileWhoseListedFilesAreMissingIsRefused() throws {
        let lone = try DAISYPackageFixtures.writeFolder(["content.opf": Fixtures.epubPackageDocument()], named: "Lone", in: sources)
        let hollow = try DAISYPackageFixtures.writeFolder(
            ["META-INF/container.xml": Fixtures.epubContainer(packagePath: "OEBPS/content.opf")], named: "Hollow", in: sources
        )

        for file in [lone.appendingPathComponent("content.opf"), hollow.appendingPathComponent("META-INF/container.xml")] {
            XCTAssertThrowsError(try openBook(file), file.lastPathComponent) { error in
                let failure = error as? ImportFailure
                XCTAssertEqual(
                    failure?.underlying as? IndexFileWithoutBookError,
                    IndexFileWithoutBookError(fileName: file.lastPathComponent, refusal: .listedFilesMissing)
                )
                XCTAssertEqual(
                    error.localizedDescription,
                    "Could not import “\(file.lastPathComponent)”. Checking its format failed: “\(file.lastPathComponent)” stands for a book kept unpacked in its folder, but none of the files it lists is there, so there is nothing to import. To add the book, choose the folder that holds all of its files with Import Folder… instead."
                )
            }
        }
        XCTAssertEqual(try folderEntries(), [])
    }

    /// An index file with no book around it is refused saying the book's
    /// other files are missing; nothing is added.
    func testAnIndexFileWithNoBookAroundItIsRefused() throws {
        let loose = try DAISYPackageFixtures.writeFolder(
            ["container.xml": Fixtures.epubContainer(packagePath: "OEBPS/content.opf"), "notes.txt": "Nothing else is here."],
            named: "Loose", in: sources
        )
        let file = loose.appendingPathComponent("container.xml")

        XCTAssertThrowsError(try openBook(file)) { error in
            XCTAssertEqual(
                (error as? ImportFailure)?.underlying as? IndexFileWithoutBookError,
                IndexFileWithoutBookError(fileName: "container.xml", refusal: .noBook)
            )
            XCTAssertEqual(
                error.localizedDescription,
                "Could not import “container.xml”. Checking its format failed: “container.xml” stands for a book kept unpacked in its folder, but no book is there: the rest of the book's files are missing, or are not beside it. To add the book, choose the folder that holds all of its files with Import Folder… instead."
            )
        }
        XCTAssertEqual(try folderEntries(), [])
    }

    /// A book unzipped among other files, as into Downloads, whose own files
    /// are not certain is refused in words that name the folder and another
    /// file and say what to do; nothing is added, and the folder is as it was.
    func testABookAmongOtherFilesIsRefusedSayingWhatToDo() throws {
        var files = Fixtures.wordDocument
        files["Tax Return.pdf"] = "%PDF-1.7"
        let downloads = try DAISYPackageFixtures.writeFolder(files, named: "Downloads", in: sources)
        let before = try FileManager.default.subpathsOfDirectory(atPath: downloads.path).sorted()

        XCTAssertThrowsError(try openBook(downloads.appendingPathComponent("[Content_Types].xml"))) { error in
            XCTAssertEqual(
                (error as? ImportFailure)?.underlying as? IndexFileWithoutBookError,
                IndexFileWithoutBookError(
                    fileName: "[Content_Types].xml", refusal: .holdsOtherFiles(folder: "Downloads", example: "Tax Return.pdf")
                )
            )
            XCTAssertEqual(
                error.localizedDescription,
                "Could not import “[Content_Types].xml”. Checking its format failed: “[Content_Types].xml” stands for a book kept unpacked in its folder, but “Downloads” holds other files too, such as “Tax Return.pdf”. To add the book, put its files in a folder of their own, and choose that folder with Import Folder… instead."
            )
        }
        XCTAssertEqual(try folderEntries(), [])
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: downloads.path).sorted(), before)
    }

    // MARK: - The iPhone

    /// The iPhone, given that one file, refuses every kind of index file, and
    /// reads no other file as one: a DAISY package document, a web page named
    /// `index.html`, and a stray `manifest.xml` import as ever.
    func testThePhoneRefusesAnIndexFileAndNothingElse() throws {
        let epub = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Almanac", in: sources)
        let word = try DAISYPackageFixtures.writeFolder(Fixtures.wordDocument, named: "Winch Care", in: sources)
        let text = try DAISYPackageFixtures.writeFolder(
            Fixtures.openDocument(mediaType: "application/vnd.oasis.opendocument.text", content: ""), named: "Chart Table", in: sources
        )
        let braille = try DAISYPackageFixtures.writeFolder(eBrailleFiles, named: "Salt Ledger", in: sources)
        let others = try DAISYPackageFixtures.writeFolder(
            DAISYPackageFixtures.packageBook.merging([
                "index.html": "<html><body><p>The office opens at nine.</p></body></html>",
                "manifest.xml": "<manifest package=\"com.example.app\"/>",
            ]) { first, _ in first },
            named: "Others", in: sources
        )

        let refused = [
            epub.appendingPathComponent("META-INF/container.xml"), epub.appendingPathComponent("OEBPS/content.opf"),
            word.appendingPathComponent("[Content_Types].xml"), text.appendingPathComponent("META-INF/manifest.xml"),
            braille.appendingPathComponent("package.opf"), braille.appendingPathComponent("index.html"),
        ]
        for file in refused {
            XCTAssertEqual(FileImportService.indexFileAction(for: file, onPhone: true), .refuseChooseTheFolder, file.lastPathComponent)
        }
        for name in ["book.opf", "index.html", "manifest.xml", "content/timetables.xml"] {
            XCTAssertEqual(
                FileImportService.indexFileAction(for: others.appendingPathComponent(name), onPhone: true), .importAsFile, name
            )
        }
        // A folder is never an index file, whatever it is named.
        XCTAssertEqual(FileImportService.indexFileAction(for: epub, onPhone: true), .importAsFile)
        XCTAssertEqual(FileImportService.indexFileAction(for: epub, onPhone: false), .importAsFile)
    }

    /// The refusal names the file and Import Folder…, as the Add to Library
    /// sheet names it, and the failure around it speaks the refusal's sentence.
    func testThePhonesSentenceNamesImportFolder() {
        let sentence = PhoneImportRefusal.indexFile.sentence(naming: "content")

        XCTAssertEqual(
            sentence,
            "“content” stands for a book kept unpacked in its folder, and TextMouth on iPhone can read only the file you choose. To add the book, choose its folder with Import Folder… instead."
        )
        XCTAssertTrue(sentence.contains(AddToLibraryChoice.importFolder.title))
        XCTAssertTrue(PhoneImportRefusal.indexFile.sentence(naming: nil).hasPrefix("This file stands for"))
        XCTAssertEqual(PhoneImportRefusal.indexFile.errorDescription, PhoneImportRefusal.indexFile.sentence(naming: nil))
    }

    // MARK: - The Route and the Panel

    /// The import of a chosen file asks for an index file first, and says the
    /// iPhone is the iPhone in its iOS branch alone; the Mac's queued import
    /// goes through it for an item chosen by itself, while a package file
    /// found inside a folder never leads back to the chosen-file route
    /// (B60, `LibraryViewModel.importPlan(for:)`).
    func testTheRouteAsksAboutIndexFilesFirstAndTheIPhoneSaysSo() throws {
        let service = try source("Services/FileImportService+IndexFiles.swift")
        XCTAssertTrue(service.contains("#if os(iOS)\n        let onPhone = true\n        #else\n        let onPhone = false\n        #endif"))
        XCTAssertTrue(service.contains("#if os(iOS)\n                throw PhoneImportRefusal.indexFile\n                #else"))
        let model = try source("ViewModels/LibraryViewModel+Import.swift")
        XCTAssertTrue(model.contains("captions.isEmpty ? [(url, true)] : captions.map { ($0, false) }"))
        let asks = "if asksIfIndexFile {\n" + String(repeating: " ", count: 24) + "imported = try FileImportService.importChosenFile(from: source,"
        let queued = try XCTUnwrap(model.range(of: asks), "the queued import no longer asks")
        let directly = try XCTUnwrap(model.range(of: "func importSingleFileAsync("))
        XCTAssertLessThan(directly.lowerBound, queued.lowerBound)
    }

    /// Open Book…'s panel offers the files an index can be: package documents,
    /// XML files (a container, a manifest, content types), and HTML files; and
    /// on the Mac a folder named `.epub`, which Books declares a package, by
    /// the type macOS gives such a folder (`com.apple.ibooks.epub` on macOS
    /// 27.2, which Books' `org.idpf.epub-folder` alone did not let the panel
    /// choose), while a plain folder stays unchoosable.
    func testThePanelOffersTheIndexFilesAndAnEPUBFolder() throws {
        let offered = FileImportService.supportedTypes
        for fileExtension in ["opf", "xml", "html"] {
            let type = try XCTUnwrap(UTType(filenameExtension: fileExtension), fileExtension)
            XCTAssertTrue(offered.contains { type.conforms(to: $0) }, "the panel hides .\(fileExtension) files")
        }
        /// The type macOS gives a folder named `name` that holds an EPUB's files.
        func typeOfFolder(named name: String) throws -> UTType {
            let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: name, in: sources)
            return try XCTUnwrap(folder.resourceValues(forKeys: [.contentTypeKey]).contentType, name)
        }
        let epubFolder = try typeOfFolder(named: "Almanac.epub")
        let plainFolder = try typeOfFolder(named: "Almanac")
        try XCTSkipUnless(epubFolder.conforms(to: .package), "this Mac declares no package for a folder named .epub")
        XCTAssertTrue(offered.contains { epubFolder.conforms(to: $0) }, "the panel cannot choose \(epubFolder.identifier)")
        XCTAssertFalse(offered.contains { plainFolder.conforms(to: $0) }, "the panel chooses a plain folder")
    }

    /// An EPUB kept in a folder named `.epub`, chosen as the package it is
    /// listed as, imports as the book it holds.
    func testAFolderNamedLikeAnEPUBChosenInThePanelImports() throws {
        let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Almanac.epub", in: sources)

        let book = try openBook(folder).book

        XCTAssertEqual(book.format, .epub)
        XCTAssertEqual(book.title, "Tidal Almanac for Small Boats")
    }

    /// The text of the app source file at `path`, under the source folder.
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AppSourceFile.folder.appendingPathComponent(path), encoding: .utf8)
    }
}
