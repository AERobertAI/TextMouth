import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// A book kept unpacked in a folder imports as the book it is (FR79): the
/// folder is packed into the single file it unzips from, which is read as
/// any file of its format is and kept in the book's package; the book is
/// known by the folder's own checksum, so the same folder again is a
/// duplicate; the folder is never changed, deleted, or offered for deletion.
/// Each test imports into a library folder of its own and puts the library
/// index back afterwards.
final class PublicationFolderImportTests: XCTestCase {
    private typealias Fixtures = PublicationFolderFixtures

    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox!
    /// The library folder this test imports into.
    private var folderPath: String!
    /// Where this test's unpacked books are written, outside the library.
    private var sources: URL!

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        folderPath = "Publication Folder Import \(UUID().uuidString.prefix(8))"
        sources = try makeSandboxDirectory("publication-folder-sources")
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
        if let folderPath {
            try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
        }
    }

    // MARK: - Each Kind

    /// An unzipped EPUB imports as an EPUB: its title and author read from
    /// its package document, its text read in full, its file in the book's
    /// package the one it zips to, with `mimetype` first and stored, and its
    /// folder as it was.
    func testAnEPUBFolderImportsAsAnEPUB() throws {
        for packageAtTop in [false, true] {
            let folder = try DAISYPackageFixtures.writeFolder(
                Fixtures.epub(packageAtTop: packageAtTop), named: packageAtTop ? "Almanac at Top" : "Almanac", in: sources
            )
            let before = try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted()

            let imported = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath)

            let book = imported.book
            XCTAssertEqual(book.format, .epub, folder.lastPathComponent)
            XCTAssertEqual(book.title, "Tidal Almanac for Small Boats")
            XCTAssertEqual(book.author, "Nkechi Valdivia")
            XCTAssertEqual(book.sourceFilePath, folder.path)
            XCTAssertEqual(book.filePath, book.tmbDirectory.appendingPathComponent("\(folder.lastPathComponent).epub").path)
            XCTAssertEqual(book.md5Hash, try PublicationFolder.contentHash(of: folder))
            XCTAssertTrue(try readText(of: book).contains(Fixtures.epubSentence), folder.lastPathComponent)
            let archive = try Archive(url: URL(fileURLWithPath: book.filePath), accessMode: .read)
            let first = try XCTUnwrap(Array(archive).first)
            XCTAssertEqual(first.path, "mimetype")
            XCTAssertFalse(first.isCompressed)
            XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted(), before)
        }
    }

    /// A Word document unzipped imports as a Word document, and an
    /// OpenDocument text file unzipped as one, each read in full.
    func testAWordFolderAndAnOpenDocumentFolderImport() throws {
        let book = try checkImport(of: Fixtures.wordDocument, as: .docx, inFile: "Winch Care.docx", holding: Fixtures.wordSentence)
        // `_rels/.rels` is hidden by its name, yet names the main part: it is packed.
        let packedPaths = Array(try Archive(url: URL(fileURLWithPath: book.filePath), accessMode: .read)).map(\.path)
        XCTAssertTrue(packedPaths.contains("_rels/.rels"), "\(packedPaths)")

        let content = odfContent(body: "<text:p>\(Fixtures.textSentence)</text:p>")
        try checkImport(
            of: Fixtures.openDocument(mediaType: "application/vnd.oasis.opendocument.text", content: content),
            as: .odt, inFile: "Chart Table.odt", holding: Fixtures.textSentence
        )
    }

    /// A PowerPoint deck unzipped imports as a deck, its slide read (FU39).
    func testAPowerPointFolderImports() throws {
        try checkImport(of: powerPointFolderFiles(), as: .slides, inFile: "Deck Drill.pptx", holding: Fixtures.deckSentence)
    }

    /// An Excel workbook unzipped imports as a spreadsheet, its cell read (FU39).
    func testAnExcelFolderImports() throws {
        try checkImport(of: excelFolderFiles(), as: .spreadsheet, inFile: "Tide Tables.xlsx", holding: Fixtures.workbookSentence)
    }

    /// A folder named `.epub`, as Books keeps an EPUB it unzipped
    /// (`org.idpf.epub-folder`), imports instead of failing at reading, and
    /// its packed file keeps its name, not "…epub.epub".
    func testAFolderNamedEPUBImports() throws {
        let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Tidal Almanac.epub", in: sources)

        let book = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath).book

        XCTAssertEqual(book.format, .epub)
        XCTAssertEqual(book.filePath, book.tmbDirectory.appendingPathComponent("Tidal Almanac.epub").path)
        XCTAssertTrue(try readText(of: book).contains(Fixtures.epubSentence))
    }

    /// `importSources(for:)` gives an unpacked book as one source, even with
    /// several package files at its top, which would be several DAISY books.
    func testAnUnpackedBookIsOneImportSource() throws {
        var files = Fixtures.epub(packageAtTop: true)
        files["other.opf"] = Fixtures.epubPackageDocument()
        let folder = try DAISYPackageFixtures.writeFolder(files, named: "Almanac", in: sources)
        let books = try DAISYPackageFixtures.writeFolder(
            ["a.opf": "<package/>", "b.opf": "<package/>"], named: "Two DAISY books", in: sources
        )

        XCTAssertEqual(LibraryViewModel.importSources(for: folder), [folder])
        XCTAssertEqual(LibraryViewModel.importSources(for: books).count, 2)
    }

    /// Only an item chosen by itself is asked whether it is a book's index
    /// file (B60): a folder, a file, and an unpacked book's folder are; each
    /// package file found in a folder that holds several, which the folder
    /// check turned down as one book, is not, or Import Folder… would send
    /// every one of them to the folder's import, or, on the iPhone, tell
    /// someone who chose a folder to choose a folder.
    func testOnlyAnItemChosenByItselfIsAskedIfItIsAnIndexFile() throws {
        let epubBooks = try DAISYPackageFixtures.writeFolder(
            ["a.opf": Fixtures.epubPackageDocument(), "b.opf": Fixtures.epubPackageDocument(), "ch1.xhtml": Fixtures.epubChapter],
            named: "Two EPUB package files", in: sources
        )
        let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Almanac", in: sources)
        let single = epubBooks.appendingPathComponent("a.opf")

        XCTAssertEqual(LibraryViewModel.importPlan(for: epubBooks).map(\.source.lastPathComponent), ["a.opf", "b.opf"])
        XCTAssertEqual(LibraryViewModel.importPlan(for: epubBooks).map(\.asksIfIndexFile), [false, false])
        XCTAssertEqual(LibraryViewModel.importPlan(for: single).map(\.source), [single])
        XCTAssertEqual(LibraryViewModel.importPlan(for: single).map(\.asksIfIndexFile), [true])
        XCTAssertEqual(LibraryViewModel.importPlan(for: folder).map(\.source), [folder])
        XCTAssertEqual(LibraryViewModel.importPlan(for: folder).map(\.asksIfIndexFile), [true])
    }

    // MARK: - Refusals

    /// The ZIP reader's guard used to come after hashing and packing the
    /// whole folder. Both bounds must hold even for a checksum alone.
    func testFolderLimitsApplyBeforeHashingAndBeforeCreatingTheArchive() throws {
        let files = Fixtures.epub()
        let folder = try DAISYPackageFixtures.writeFolder(files, named: "Book", in: sources)
        let publication = try XCTUnwrap(PublicationFolder.detect(at: folder))
        let packed = sources.appendingPathComponent("Book.epub")
        let bytes = files.values.reduce(Int64(0)) { $0 + Int64($1.utf8.count) }
        let exact = PackageLimits(maximumEntries: files.count, maximumInflatedBytes: bytes)
        // A hidden file and a link contribute neither entries nor bytes.
        try Data([1]).write(to: folder.appendingPathComponent(".ignored"))
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("link"), withDestinationURL: folder.appendingPathComponent("mimetype")
        )
        try PackageLimits.$current.withValue(exact) {
            XCTAssertEqual(try PublicationFolder.contentHash(of: folder), try FileImportService.importHash(of: folder))
        }
        let cases: [(PackageLimits, PackageGuardRefusal)] = [
            (PackageLimits(maximumEntries: files.count - 1, maximumInflatedBytes: bytes), .tooManyEntries(limit: files.count - 1)),
            (PackageLimits(maximumEntries: files.count, maximumInflatedBytes: bytes - 1), .expandsPastLimit(limit: bytes - 1))
        ]
        for (limits, refusal) in cases {
            try PackageLimits.$current.withValue(limits) {
                XCTAssertThrowsError(try FileImportService.importHash(of: folder)) { error in
                    XCTAssertEqual(error as? PackageGuardRefusal, refusal)
                }
                XCTAssertThrowsError(try publication.pack(folder, into: packed)) { error in
                    XCTAssertEqual(error as? PackageGuardRefusal, refusal)
                }
                XCTAssertFalse(FileManager.default.fileExists(atPath: packed.path))
                XCTAssertThrowsError(try FileImportService.importFileWithReport(from: folder, toFolder: folderPath)) { error in
                    let failure = error as? ImportFailure
                    XCTAssertEqual(failure?.step, .readingSource)
                    XCTAssertEqual(failure?.underlying as? PackageGuardRefusal, refusal)
                }
            }
        }
    }

    /// The two EPUB indexes in each folder used to give two DAISY errors.
    /// Refuse them once, still importing a real DAISY book beside them.
    @MainActor
    func testLooseEPUBPackagesGiveOneFolderExplanationAndLeaveDAISYAlone() throws {
        for hasDAISY in [false, true] {
            var files = hasDAISY ? DAISYPackageFixtures.packageBook : [:]
            files["a.opf"] = Fixtures.epubPackageDocument()
            files["other.OPF"] = Fixtures.epubPackageDocument()
            files["page.html"] = "<p>This page belongs to neither book.</p>"
            let name = hasDAISY ? "Mixed books" : "Loose books"
            let folder = try DAISYPackageFixtures.writeFolder(files, named: name, in: sources)
            let before = try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted()
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library()
            model.listenerPlace = { .library }
            model.isScreenCovered = { false }
            var refused: [[URL]] = []
            model.importEnded = { sources, books in
                if books == nil { refused.append(sources) }
                return []
            }

            model.importDAISYFolders([folder], toFolder: folderPath)
            waitForQueuedImports(in: model)

            XCTAssertEqual(refused, [[folder]])
            XCTAssertTrue(model.showError)
            XCTAssertEqual(model.errorMessage, "TextMouth can't tell which files go with each .opf file in “\(name)”. "
                + "Put each book's files in a separate folder, then import that folder.")
            XCTAssertEqual(model.library.books.map(\.format), hasDAISY ? [.daisy] : [])
            XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted(), before)
        }
    }

    /// A folder that holds no unpacked book fails while its format is checked,
    /// saying in words what is wrong, and leaves nothing behind.
    func testFolderWithoutABookFailsSayingSo() throws {
        let folder = try DAISYPackageFixtures.writeFolder(["notes.txt": "Nothing to read here."], named: "Harbor Notes", in: sources)

        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: folder, toFolder: folderPath)) { error in
            XCTAssertEqual((error as? ImportFailure)?.step, .checkingFormat)
            XCTAssertEqual(
                error.localizedDescription,
                "Could not import “Harbor Notes”. Checking its format failed: “Harbor Notes” holds no unpacked book "
                    + "and no audio tracks to import as one book. It holds 1 .txt file."
            )
        }
        XCTAssertEqual(try folderEntries(), [])
    }

    /// A folder in another book format is never taken for a DAISY package,
    /// even with a package file at its top: an unpacked EPUB named like one
    /// is an EPUB (FR79), packed and read by the EPUB reader, which refuses
    /// this one, whose package file is a DAISY book's and which has no
    /// container; nothing of it is copied.
    func testFolderInAnotherFormatIsNeverTakenForADAISYPackage() throws {
        let folder = try DAISYPackageFixtures.writeFolder(
            ["content.opf": DAISYPackageFixtures.packageBook["book.opf", default: ""], "mimetype": "application/epub+zip"],
            named: "Harbor Guide.epub",
            in: sources
        )

        XCTAssertEqual(BookFormat.detect(from: folder), .epub)
        XCTAssertNoThrow(try FileImportService.importHash(of: folder))
        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: folder, toFolder: folderPath)) { error in
            XCTAssertEqual((error as? ImportFailure)?.step, .readingText)
            XCTAssertEqual(
                error.localizedDescription,
                "Could not import “Harbor Guide.epub”. Reading its text failed: The EPUB is missing META-INF/container.xml."
            )
        }
        XCTAssertEqual(try folderEntries(), [])
    }

    /// A folder named like a book that holds none is refused as any folder
    /// with no book is, not failed at reading, and nothing is copied. So is
    /// one named like an eBraille book (FMT40), which holds none either; an
    /// eBraille folder that holds a book imports (`EBrailleImportTests`).
    func testAFolderWithNoBookInItIsRefused() throws {
        let named = try DAISYPackageFixtures.writeFolder(["notes.txt": "Nothing to read here."], named: "Guide.epub", in: sources)
        let nameOfEBraille = try DAISYPackageFixtures.writeFolder(["notes.txt": "Nothing to read here."], named: "Guide.ebrl", in: sources)

        for folder in [named, nameOfEBraille] {
            XCTAssertThrowsError(try FileImportService.importFileWithReport(from: folder, toFolder: folderPath)) { error in
                let failure = error as? ImportFailure
                XCTAssertEqual(failure?.step, .checkingFormat, folder.lastPathComponent)
                XCTAssertEqual((failure?.underlying as? FolderWithoutBookError)?.folderName, folder.lastPathComponent)
            }
        }
        XCTAssertEqual(try folderEntries(), [])
    }

    /// A damaged unpacked book is refused by its format's own reader, in the
    /// words the same damage in its single file is refused with
    /// (`EPUBStructureFailureTests`), naming the folder: an EPUB whose
    /// container names a package document the folder lacks. Nothing is
    /// copied, and the folder is as it was.
    func testADamagedEPUBFolderIsRefusedByTheEPUBReader() throws {
        var files = Fixtures.epub()
        files["META-INF/container.xml"] = Fixtures.epubContainer(packagePath: "OEBPS/missing.opf")
        let folder = try DAISYPackageFixtures.writeFolder(files, named: "Damaged Almanac", in: sources)
        let before = try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted()

        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: folder, toFolder: folderPath)) { error in
            XCTAssertEqual((error as? ImportFailure)?.step, .readingText)
            XCTAssertEqual(
                error.localizedDescription,
                "Could not import “Damaged Almanac”. Reading its text failed: The EPUB package document could not be parsed."
            )
        }
        XCTAssertEqual(try folderEntries(), [])
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted(), before)
    }

    /// An unpacked EPUB with an inner folder whose permissions prevent listing
    /// is refused by name instead of being imported short, and imports in full
    /// once its permissions return (B341). A hidden folder that can't be listed
    /// is passed over as before.
    func testAnUnpackedEPUBWithAnUnlistableInnerFolderIsRefusedByName() throws {
        var files = Fixtures.epub()
        files["OEBPS/illustrations/chart.png"] = "PNG picture bytes"
        files[".Trashes/501/old.txt"] = "leftover"
        let folder = try DAISYPackageFixtures.writeFolder(files, named: "Charted Almanac", in: sources)
        let illustrations = folder.appendingPathComponent("OEBPS/illustrations", isDirectory: true)
        let trash = folder.appendingPathComponent(".Trashes/501", isDirectory: true)
        // Restore permissions before teardown removes the sandbox directory.
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: illustrations.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: trash.path)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: trash.path)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: illustrations.path)
        try XCTSkipIf(
            FileManager.default.isReadableFile(atPath: illustrations.path),
            "this process lists folders whatever their permissions"
        )

        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: folder, toFolder: folderPath)) { error in
            XCTAssertEqual((error as? ImportFailure)?.step, .readingSource)
            XCTAssertTrue(error.localizedDescription.contains("illustrations"), error.localizedDescription)
        }
        XCTAssertEqual(try folderEntries(), [])

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: illustrations.path)
        let book = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath).book
        XCTAssertEqual(book.format, .epub)
        XCTAssertTrue(try readText(of: book).contains(Fixtures.epubSentence))
        let entries = Array(try Archive(url: URL(fileURLWithPath: book.filePath), accessMode: .read)).map(\.path)
        XCTAssertTrue(entries.contains("OEBPS/illustrations/chart.png"), "\(entries)")
        XCTAssertFalse(entries.contains(".Trashes/501/old.txt"), "\(entries)")
    }

    // MARK: - The Working Copy

    /// The packed file is a working copy: the extraction directory it is
    /// made in is removed once the import ends, whether it succeeds or fails.
    func testThePackedFileIsRemovedWhenTheImportEnds() throws {
        let good = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Almanac", in: sources)
        var files = Fixtures.epub()
        files["META-INF/container.xml"] = Fixtures.epubContainer(packagePath: "OEBPS/missing.opf")
        let bad = try DAISYPackageFixtures.writeFolder(files, named: "Damaged Almanac", in: sources)
        let before = extractionDirectoryNames()

        _ = try FileImportService.importFileWithReport(from: good, toFolder: folderPath)
        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: bad, toFolder: folderPath))

        XCTAssertEqual(extractionDirectoryNames(), before)
    }

    /// A folder too big for the disk is refused before anything is packed,
    /// in the words of a full disk, and nothing is left behind: no working
    /// copy, no package. With room for its files, the same folder imports.
    func testAFolderTooBigForTheDiskIsRefusedBeforeItIsPacked() throws {
        let files = Fixtures.epub()
        let folder = try DAISYPackageFixtures.writeFolder(files, named: "Almanac", in: sources)
        // The bytes of its files, each written as its text's UTF-8.
        let bytes = files.values.reduce(Int64(0)) { $0 + Int64($1.utf8.count) }
        /// Imports the folder on a disk with `space` bytes free.
        func book(withFree space: Int64) throws -> Book {
            let limits = ArchiveBudgetTests.limits(audio: .max, other: .max, entries: 10_000, freeSpace: { _ in space })
            return try ArchiveLimits.$current.withValue(limits) {
                try FileImportService.importFileWithReport(from: folder, toFolder: folderPath).book
            }
        }
        let before = extractionDirectoryNames()

        XCTAssertThrowsError(try book(withFree: bytes - 1)) { error in
            let failure = error as? ImportFailure
            XCTAssertEqual(failure?.step, .copying)
            XCTAssertEqual(failure?.reason, "Copying it into the library failed: There isn’t enough free space on the disk.")
        }
        XCTAssertEqual(try folderEntries(), [])
        XCTAssertEqual(extractionDirectoryNames(), before)

        XCTAssertEqual(try book(withFree: bytes).format, .epub)
    }

    // MARK: - The Book's Own Package

    /// The package an unpacked book was imported into checks out against its
    /// record, as opening a .tmb package from the Finder or importing a copy
    /// of it requires (`identifyTMBPackage(at:)`): the record keeps the
    /// folder's checksum, which the packed file's entries give again. A copy
    /// of the package imports with the same checksum, while a copy whose
    /// packed file holds a changed chapter is refused.
    func testTheBooksOwnPackageChecksOutAgainstItsRecord() throws {
        let epub = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Almanac", in: sources)
        let word = try DAISYPackageFixtures.writeFolder(Fixtures.wordDocument, named: "Winch Care", in: sources)
        var books: [Book] = []

        for folder in [epub, word] {
            let book = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath).book
            books.append(book)
            let label = folder.lastPathComponent
            XCTAssertEqual(try FileImportService.inspectTMBPackage(at: book.tmbDirectory).info.metadata.md5Hash, book.md5Hash, label)
            let source = try FileImportService.identifyTMBPackage(at: book.tmbDirectory)
            XCTAssertEqual(source.md5Hash, book.md5Hash, label)
            // Changing a copy of the inspection must not change the record
            // that identified this package for the duplicate check.
            var record = try XCTUnwrap(source.inspection).info
            record.metadata.title += " revised"
            XCTAssertNotEqual(record.metadata.title, source.title, label)
            XCTAssertEqual(source.inspection?.info.metadata.title, book.title, label)
            XCTAssertEqual(source.title, book.title, label)
            XCTAssertEqual(source.bookID, book.id, label)

            let copy = try FileImportService.importTMBPackageWithReport(from: try copyOfPackage(book, into: "Exported \(label)")).book
            addTeardownBlock { try? FileManager.default.removeItem(at: copy.tmbDirectory) }
            XCTAssertEqual(copy.md5Hash, book.md5Hash, label)
        }

        let epubBook = try XCTUnwrap(books.first)
        let tampered = try copyOfPackage(epubBook, into: "Tampered")
        try replaceEntry(
            "OEBPS/ch1.xhtml",
            ofFileAt: tampered.appendingPathComponent(URL(fileURLWithPath: epubBook.filePath).lastPathComponent),
            with: Data(Fixtures.epubChapter.replacingOccurrences(of: "bilge", with: "bailer").utf8)
        )
        XCTAssertThrowsError(try FileImportService.inspectTMBPackage(at: tampered)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                TMBPackageImportError.invalidPackage("the content hash does not match bookInfo.json").localizedDescription
            )
        }
    }

    // MARK: - Duplicates and the Original

    /// Remove from Library Only deletes the record. Identification and
    /// rebuilding from the marker must both recover the folder checksum,
    /// including when another copy is selected from a different path.
    @MainActor
    func testRestoredPublicationStillRecognizesItsFolder() throws {
        let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Accounts", in: sources)
        let other = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Copy", in: sources)
        let book = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath).book
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        model.removeBooksFromLibraryOnly([book])
        LibraryPersistenceService.flushPendingSave()
        XCTAssertFalse(FileManager.default.fileExists(atPath: TextMouthPaths.bookInfoPath(in: book.tmbDirectory).path))
        let identified = try FileImportService.identifyTMBPackage(at: book.tmbDirectory)
        XCTAssertEqual(identified.md5Hash, book.md5Hash)
        XCTAssertNil(identified.inspection)
        XCTAssertEqual(identified.bookID, book.id)
        XCTAssertEqual(identified.title, book.title)
        XCTAssertEqual(identified.author, book.author)
        let restored = try FileImportService.importTMBPackage(identified)
        XCTAssertEqual(restored.book.md5Hash, try FileImportService.importHash(of: other))
        model.library = Library(books: [restored.book])
        let copy = try FileImportService.importFileWithReport(from: other, toFolder: folderPath)
        XCTAssertEqual(model.duplicateMatch(for: copy.book)?.id, book.id)
    }

    /// A marker is no proof. A replacement file must not pass for the
    /// previous folder, and a ZIP imported as one file keeps its own hash.
    func testRemovalChecksumHasToMatchTheRetainedContent() throws {
        let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Accounts", in: sources)
        let book = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath).book
        let file = book.bookFileURL
        let packed = try FileImportService.md5Hash(of: file)
        XCTAssertNotEqual(packed, book.md5Hash)
        XCTAssertEqual(try FileImportService.contentHash(of: file, bookID: book.id), packed, "Legacy marker")
        XCTAssertEqual(try FileImportService.contentHash(of: file, bookID: book.id, recorded: packed), packed)
        try replaceEntry("OEBPS/ch1.xhtml", ofFileAt: file, with: Data("A different chapter".utf8))
        let actual = try FileImportService.contentHash(of: file, bookID: book.id, recorded: book.md5Hash)
        XCTAssertEqual(actual, try FileImportService.md5Hash(of: file))
        XCTAssertNotEqual(actual, book.md5Hash)
    }

    /// A second package can be the same publication under a different ID.
    /// Never take over a package whose text or packed entries have changed.
    @MainActor
    func testAnotherPackageFindsTheRetainedFolderOnlyWhileItStillMatches() throws {
        let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Accounts", in: sources)
        let book = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath).book
        let second = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath).book
        let source = try FileImportService.identifyTMBPackage(at: copyOfPackage(second, into: "Other"))
        XCTAssertNotEqual(book.id, source.bookID)
        let retired = try LibraryPersistenceService.retirePackage(of: book)
        XCTAssertNil(retired.recordDeletionError)
        XCTAssertTrue(retired.isPackageMarked)

        /// Limit matching to this test's library folder.
        func match() throws -> URL? {
            try FileImportService.retainedPackage(matching: source, libraryDirectory: book.tmbDirectory.deletingLastPathComponent())
        }
        XCTAssertEqual(try match()?.standardizedFileURL.path, book.tmbDirectory.standardizedFileURL.path)
        let cancellation = ImportCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) { try match() }) {
            XCTAssertTrue($0 is ImportCancelled)
        }

        let cache = TextMouthPaths.contentMarkdownPath(in: book.tmbDirectory)
        let saved = try Data(contentsOf: cache)
        try Data("A note in the retained copy.".utf8).write(to: cache)
        XCTAssertNil(try match())
        try saved.write(to: cache)
        try replaceEntry("OEBPS/ch1.xhtml", ofFileAt: book.bookFileURL, with: Data("Another chapter".utf8))
        XCTAssertNil(try match())
    }

    /// The same folder again, here from a copy elsewhere, has the same
    /// checksum, which `importHash(of:)` computes before anything is copied:
    /// the library recognizes it as a duplicate and asks, and never offers
    /// to delete the folder.
    @MainActor
    func testTheSameFolderAgainIsRecognizedAsADuplicate() throws {
        let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Almanac", in: sources)
        let copy = try DAISYPackageFixtures.writeFolder(
            Fixtures.epub(), named: "Almanac", in: sources.appendingPathComponent("Downloads", isDirectory: true)
        )

        let first = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath)
        let second = try FileImportService.importFileWithReport(from: copy, toFolder: folderPath)

        XCTAssertEqual(try FileImportService.importHash(of: folder), first.book.md5Hash)
        XCTAssertEqual(second.book.md5Hash, first.book.md5Hash)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [first.book])
        model.completeSingleImportedBook(second, originalURL: copy)

        let duplicate = try XCTUnwrap(model.importDecisions.current?.duplicate)
        XCTAssertEqual(duplicate.existing.id, first.book.id)
        XCTAssertNil(duplicate.originalURL)
    }

    /// The folder is never deleted after its import, nor offered for
    /// deletion, whatever the "After Importing a Book" preference says.
    @MainActor
    func testTheFolderIsNeverDeletedOrOfferedForDeletion() throws {
        let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(), named: "Almanac", in: sources)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let imported = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath)

        let config = ConfigService.shared
        let previous = config.config.importDeleteBehavior
        config.config.importDeleteBehavior = .deleteAfterImport
        defer { config.config.importDeleteBehavior = previous }
        model.completeSingleImportedBook(imported, originalURL: folder)

        XCTAssertTrue(imported.isFromFolder)
        XCTAssertFalse(imported.mayDeleteOriginal)
        XCTAssertTrue(model.library.books.contains { $0.id == imported.book.id })
        XCTAssertTrue(model.importDecisions.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("mimetype").path))
    }

    // MARK: - Helpers

    /// Imports a folder that holds `files` and has the name of `file` without
    /// its extension, and checks that the book is of `format`, that its
    /// package keeps it as `file`, and that its text holds `sentence`.
    @discardableResult
    private func checkImport(
        of files: [String: String], as format: BookFormat, inFile file: String, holding sentence: String
    ) throws -> Book {
        let folder = try DAISYPackageFixtures.writeFolder(files, named: (file as NSString).deletingPathExtension, in: sources)

        let book = try FileImportService.importFileWithReport(from: folder, toFolder: folderPath).book

        XCTAssertEqual(book.format, format)
        XCTAssertEqual(book.filePath, book.tmbDirectory.appendingPathComponent(file).path)
        XCTAssertTrue(try readText(of: book).contains(sentence), file)
        return book
    }

    /// The text TextMouth read from `book`, from the cache its package keeps.
    private func readText(of book: Book) throws -> String {
        try String(contentsOf: book.tmbDirectory.appendingPathComponent(TextMouthPaths.contentMarkdownFileName), encoding: .utf8)
    }

    /// A copy of `book`'s package in the folder `folder` of this test's
    /// sources, as a package taken to another library is.
    private func copyOfPackage(_ book: Book, into folder: String) throws -> URL {
        let parent = sources.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let copy = parent.appendingPathComponent(book.tmbDirectoryName, isDirectory: true)
        try FileManager.default.copyItem(at: book.tmbDirectory, to: copy)
        return copy
    }

    /// Puts `bytes` in the place of the entry `path` of the ZIP archive at
    /// `file`. The archive is closed when this returns, which writes its last
    /// bytes, so a reader that opens the file next finds every entry.
    private func replaceEntry(_ path: String, ofFileAt file: URL, with bytes: Data) throws {
        let archive = try Archive(url: file, accessMode: .update)
        try archive.remove(try XCTUnwrap(archive[path]))
        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count)) { position, size in
            // The range is kept within the bytes, so no read past them can trap.
            let start = min(Int(position), bytes.count)
            return bytes.subdata(in: start..<min(start + size, bytes.count))
        }
    }

    /// Every name in this test's library folder, hidden ones included; none
    /// when the folder does not exist.
    private func folderEntries() throws -> Set<String> {
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    /// Every name in the folder imports make their working directories in,
    /// where an unpacked book is packed (`ArchiveExtractionDirectory`); none
    /// when the folder does not exist.
    private func extractionDirectoryNames() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: ArchiveExtractionDirectory.defaultParent.path)) ?? [])
    }
}
