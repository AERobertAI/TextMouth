import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// eBraille books in the library (FMT40, E2): a `.ebrl` file, an eBraille
/// book saved as `.epub`, and an unpacked eBraille folder each import as a
/// braille book that keeps its package's table, its title and author, and a
/// guess's mark; they read again with another table as any braille book does,
/// offer no braille file characters, are offered by Open Book's panel, and are
/// refused in words when the book cannot be read. Every book here is made by
/// the test (`EBrailleFixtures`), with braille TextMouth's own translation
/// wrote from invented words, and imported into the hosted tests' library,
/// which is put back after each test.
final class EBrailleImportTests: XCTestCase {
    private typealias Fixtures = EBrailleFixtures

    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// The library folder this test imports into.
    private let folderPath = "EBraille Import \(UUID().uuidString.prefix(8))"

    /// The Grade 1 table, the Grade 2 table, and a table no package here names.
    private let grade1 = "en-ueb-g1.ctb"
    private let grade2 = "en-ueb-g2.ctb"
    private let setting = "en-us-g1.ctb"

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
    }

    // MARK: - Helpers

    /// The files of a book of the invented print, written in `table`'s braille,
    /// whose package names `systems`.
    private func files(table: String, systems: [String]) throws -> [String: String] {
        var files = Fixtures.files(body: try Fixtures.body(translatedWith: table, for: self), systems: systems)
        files["package.opf"] = Fixtures.packageDocument(systems: systems)
        return files
    }

    /// Imports `source` into this test's library folder with the Braille
    /// setting at `setting`, as Open Book does, and removes the book's package
    /// when the test ends.
    private func imported(_ source: URL) throws -> ImportedBook {
        let result = try BraillePreferences.$tableForImports.withValue(setting) {
            try FileImportService.importFileWithReport(from: source, toFolder: folderPath)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: result.book.tmbDirectory) }
        return result
    }

    /// The text the reader shows for `book`, in one string.
    private func text(of book: Book) throws -> String {
        allText(of: try openedContent(of: book))
    }

    /// What the invented book's first paragraph reads as.
    private let firstSentence = "Orsolya counted the barrels twice"

    // MARK: - The Book a File Makes

    /// A real queued import must tell the overlay when the package
    /// document overrides .epub. Stop just before reading the staged text.
    @MainActor
    func testCancelOfBrailleNamedEPUBStopsThisBook() throws {
        let source = try Fixtures.archive(try files(table: grade2, systems: ["UEB grade 2"]), named: "Reports.epub", for: self)
        let model = LibraryViewModel(initializeServices: false)
        let queue = model.importOperationQueue
        let stop = queue.currentCancellation
        queue.stepObserver = { step, _ in
            guard step == .readingText else { return }
            // The step has been queued on main. Observe it there before
            // the end of this import, then drain both in waitForQueuedImports.
            DispatchQueue.main.async {
                XCTAssertEqual(model.importProgress.state.cancelEffect, .stopsNow)
            }
            stop.cancel()
        }
        defer { queue.stepObserver = nil }
        model.importSingleFileAsync(from: source, toFolder: folderPath)
        waitForQueuedImports(in: model)
        XCTAssertTrue(stop.isCancelled)
        XCTAssertFalse(model.showError)
        XCTAssertTrue(model.library.books.isEmpty)
    }

    /// A packaged `.ebrl` file imports as a braille book titled and written by
    /// its package, read with the table the package names rather than the
    /// Braille setting's, with no braille file characters, and offered the
    /// choice of a table but not of file characters. Its file keeps its name
    /// and its headings are the book's.
    func testAnEBRLFileImportsAsABrailleBook() throws {
        let source = try Fixtures.archive(try files(table: grade2, systems: ["UEB grade 2"]), for: self)

        let book = try imported(source).book

        XCTAssertEqual(book.format, .braille)
        XCTAssertEqual(book.title, "The Salt Ledger")
        XCTAssertEqual(book.author, "Brandvold, Henrik")
        XCTAssertEqual(book.epubLanguage, "en-Brai")
        XCTAssertEqual(book.brailleTable, grade2)
        XCTAssertNil(book.brailleTableOrigin)
        XCTAssertNil(book.brailleFileCode)
        XCTAssertEqual(book.brailleTableVersion, BrailleTableCatalog.versionToRecord(forTable: grade2))
        XCTAssertEqual(book.filePath, book.tmbDirectory.appendingPathComponent("Salt Ledger.ebrl").path)
        XCTAssertEqual(book.brailleCodeDescription, "Unified English Braille, contracted (Grade 2)")
        XCTAssertTrue(book.offersBrailleTableChoice)
        XCTAssertFalse(book.offersBrailleFileCodeChoice)
        XCTAssertNil(book.brailleFileCodeDescription)
        let content = try openedContent(of: book)
        XCTAssertTrue(allText(of: content).contains(firstSentence))
        XCTAssertTrue(headingLines(of: content).contains("1: The Salt Ledger"), "\(headingLines(of: content))")
        XCTAssertTrue(headingLines(of: content).contains("2: The Pier"), "\(headingLines(of: content))")
    }

    /// A package that names no grade is guessed from its braille, and Book
    /// Information says so as it says it for a BRF: the code, then "guessed".
    /// Contracted braille is read as contracted and uncontracted as not; a
    /// package that states its grade is never said to be guessed.
    func testAGradelessPackageIsGuessedAndSaysSo() throws {
        let cases: [(table: String, expected: String, description: String)] = [
            (grade2, grade2, "Unified English Braille, contracted (Grade 2), guessed"),
            (grade1, grade1, "Unified English Braille, uncontracted (Grade 1), guessed"),
        ]
        for (table, expected, description) in cases {
            let source = try Fixtures.archive(try files(table: table, systems: ["UEB"]), named: "Guess \(table).ebrl", for: self)

            let book = try imported(source).book

            XCTAssertEqual(book.brailleTable, expected, table)
            XCTAssertEqual(book.brailleTableOrigin, .guessed, table)
            XCTAssertEqual(book.brailleCodeDescription, description, table)
            XCTAssertTrue(try text(of: book).contains(firstSentence), table)
        }
    }

    /// The guess already checked and walked every document. An unchanged
    /// staged copy can be translated with no second ZIP walk, even when
    /// another open would be refused.
    func testGradedCellsSupplyTheCacheWithoutOpeningThePackageAgain() throws {
        let source = try Fixtures.archive(try files(table: grade2, systems: ["UEB"]), for: self)
        let chosen = try EBrailleReader.importTable(ofBookAt: source, settingTable: setting)
        let structure = try XCTUnwrap(chosen.structure)
        let book = try imported(source).book
        let digest = try FileImportService.md5Hash(of: source)
        let noRead = PackageLimits(maximumEntries: 0, maximumInflatedBytes: 0)
        try PackageLimits.$current.withValue(noRead) {
            XCTAssertThrowsError(try EBrailleReader.read(at: book.bookFileURL))
            let cache = try MarkdownCacheService.generateReportedCacheContent(
                for: book, from: .gradedBraille(structure, sourceDigest: digest), decidingEncoding: true
            )
            let content = try XCTUnwrap(cache?.content)
            XCTAssertTrue(allText(of: content).contains(firstSentence))
        }
    }

    /// The book can change between the grade decision and the cache.
    /// Never write the earlier cells beside a different staged file.
    func testAChangedStagedCopyCannotUseTheEarlierGradeOrCells() throws {
        let source = try Fixtures.archive(try files(table: grade2, systems: ["UEB"]), for: self)
        let other = try Fixtures.archive(try files(table: grade1, systems: ["UEB"]), for: self)
        let original = try Data(contentsOf: source)
        let replacement = try Data(contentsOf: other)
        XCTAssertNotEqual(original, replacement)
        let change: ImportStepObserver = { step, folder in
            guard step == .readingText else { return }
            try replacement.write(to: folder.appendingPathComponent(source.lastPathComponent), options: .atomic)
        }
        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: source, toFolder: folderPath, observer: change)) { error in
            XCTAssertTrue((error as? ImportFailure)?.underlying is OriginalFileChanged, "\(error)")
        }
        XCTAssertEqual(try libraryEntries(), [])
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    /// The duplicate check saw the first version. The grade walk sees
    /// another. Even putting the first version back before copying it
    /// must not let the other version's cells through the cache check.
    func testAnEarlierBatchChecksumCannotVouchForLaterCells() throws {
        let source = try Fixtures.archive(try files(table: grade2, systems: ["UEB"]), for: self)
        let first = try Fixtures.archive(try files(table: grade1, systems: ["UEB"]), for: self)
        let original = try Data(contentsOf: first)
        let batchChecksum = try FileImportService.importHash(of: first)
        XCTAssertNotEqual(try FileImportService.importHash(of: source), batchChecksum)
        let restore: ImportStepObserver = { step, _ in
            if step == .copying { try original.write(to: source, options: .atomic) }
        }
        XCTAssertThrowsError(try FileImportService.importFileWithReport(
            from: source, checksum: batchChecksum, toFolder: folderPath, observer: restore
        )) { error in
            XCTAssertTrue((error as? ImportFailure)?.underlying is OriginalFileChanged, "\(error)")
        }
        XCTAssertEqual(try libraryEntries(), [])
    }

    /// The note under Book Information's Braille Code pop-up of an eBraille
    /// book whose grade was guessed says the grade was guessed and to choose
    /// another grade, never a BRF's advice to choose Unified English Braille,
    /// which the book is read in already. A BRF's guess keeps its own note.
    @MainActor
    func testAGuessedGradeSaysToChooseAnotherGrade() throws {
        let source = try Fixtures.archive(try files(table: grade2, systems: ["UEB"]), named: "Guess Note.ebrl", for: self)
        let book = try imported(source).book
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])

        let model = BrailleCodeChoiceModel(book: book, library: library)

        XCTAssertEqual(book.brailleTableOrigin, .guessed)
        XCTAssertEqual(
            model.guessNote,
            "The book names its braille code but not its grade, so the grade was guessed. "
                + "If it reads wrongly, choose another grade in Braille Code."
        )
        let brf = FileManager.default.temporaryDirectory.appendingPathComponent("Ledger.brf")
        XCTAssertEqual(BrailleCodeWording.guessedRecovery(forBookAt: brf), BrailleCodeWording.guessedRecovery)
    }

    /// A package that names no braille system at all is read with the Braille
    /// setting's table, which is not a guess.
    func testAPackageNamingNoSystemIsReadWithTheSetting() throws {
        let source = try Fixtures.archive(try files(table: grade1, systems: []), for: self)

        let book = try imported(source).book

        XCTAssertEqual(book.brailleTable, setting)
        XCTAssertNil(book.brailleTableOrigin)
    }

    /// An eBraille book saved as `.epub`, which the specification warns may
    /// not be recognized, imports as a braille book, and its file is staged
    /// as `.ebrl`, so every eBraille book's file has the one extension; the
    /// source keeps its name. An ordinary EPUB stays an EPUB.
    func testAnEBrailleBookSavedAsEPUBImportsAsABrailleBook() throws {
        let source = try Fixtures.archive(try files(table: grade2, systems: ["UEB grade 2"]), named: "Salt Ledger.epub", for: self)

        let book = try imported(source).book

        XCTAssertEqual(BookFormat.detect(from: source), .epub, "detect never opens an EPUB")
        XCTAssertEqual(BookFormat.promotingEBraille(.epub, at: source), .braille)
        XCTAssertEqual(book.format, .braille)
        XCTAssertEqual(book.title, "The Salt Ledger")
        XCTAssertEqual(book.filePath, book.tmbDirectory.appendingPathComponent("Salt Ledger.ebrl").path)
        XCTAssertEqual(book.sourceFilePath, source.path)
        XCTAssertEqual(book.brailleTable, grade2)
        XCTAssertTrue(try text(of: book).contains(firstSentence))

        // A plain EPUB is no eBraille book, and imports as an EPUB.
        let folder = try DAISYPackageFixtures.writeFolder(
            PublicationFolderFixtures.epub(), named: "Almanac", in: try makeSandboxDirectory("EBrailleEPUB")
        )
        let plain = folder.deletingLastPathComponent().appendingPathComponent("Almanac.epub")
        try XCTUnwrap(PublicationFolder.detect(at: folder)).pack(folder, into: plain)
        XCTAssertEqual(BookFormat.promotingEBraille(.epub, at: plain), .epub)
        XCTAssertEqual(try imported(plain).book.format, .epub)
    }

    /// A braille book named like an EPUB is staged as `.ebrl`, in any letter
    /// case of the extension; one named `.ebrl` or anything else keeps its name,
    /// and so does a book of another format named like an EPUB.
    func testOnlyABrailleBookNamedLikeAnEPUBIsStagedAsEBRL() {
        let epub = URL(fileURLWithPath: "/Users/reader/Salt Ledger.EPUB")
        XCTAssertEqual(FileImportService.stagedFileName(for: epub, format: .braille), "Salt Ledger.ebrl")
        XCTAssertEqual(FileImportService.stagedFileName(for: epub, format: .epub), "Salt Ledger.EPUB")
        XCTAssertEqual(FileImportService.stagedFileName(for: epub), "Salt Ledger.EPUB")
        let ebrl = URL(fileURLWithPath: "/Users/reader/Salt Ledger.ebrl")
        XCTAssertEqual(FileImportService.stagedFileName(for: ebrl, format: .braille), "Salt Ledger.ebrl")
        let brf = URL(fileURLWithPath: "/Users/reader/Salt Ledger.brf")
        XCTAssertEqual(FileImportService.stagedFileName(for: brf, format: .braille), "Salt Ledger.brf")
    }

    /// The title and author of an eBraille book come from its package
    /// document, found by the book's name alone, for a `.ebrl` file and for
    /// the `.epub` it was saved as, and a `.brf` is read as a BRF is, never
    /// as a package.
    func testTheMetadataOfAnEBrailleBookIsReadByItsName() throws {
        for name in ["Salt Ledger.ebrl", "Salt Ledger.epub"] {
            let source = try Fixtures.archive(try files(table: grade2, systems: ["UEB grade 2"]), named: name, for: self)
            let metadata = ImportedFileMetadata.read(
                from: source, format: .braille, brailleReading: (table: grade2, fileCode: nil)
            )
            XCTAssertEqual(metadata.title, "The Salt Ledger", name)
            XCTAssertEqual(metadata.author, "Brandvold, Henrik", name)
            XCTAssertEqual(metadata.epub?.title, "The Salt Ledger", name)
        }
    }

    /// An eBraille book saved as `.epub` whose reading order lists a document
    /// it does not hold is still the eBraille book its package document says
    /// it is: it is refused naming the missing document, and never imported as
    /// an EPUB, whose reader would read its braille as print.
    func testADamagedEBrailleBookSavedAsEPUBIsRefusedNotReadAsAnEPUB() throws {
        var damaged = try files(table: grade2, systems: ["UEB grade 2"])
        damaged["package.opf"] = Fixtures.packageDocument(
            systems: ["UEB grade 2"], contentFiles: ["ebraille/vol0.html", "ebraille/vol1.html"]
        )
        let source = try Fixtures.archive(damaged, named: "Damaged Ledger.epub", for: self)

        XCTAssertEqual(BookFormat.promotingEBraille(.epub, at: source), .braille)
        XCTAssertThrowsError(try imported(source)) { error in
            guard case let .damagedFile(file, _)? = (error as? ImportFailure)?.underlying as? EPUBParserError else {
                return XCTFail("\(error)")
            }
            XCTAssertEqual(file, "ebraille/vol1.html")
        }
        XCTAssertEqual(try libraryEntries(), [])
    }

    // MARK: - Detection

    /// An `.ebrl` file and an eBraille folder are braille books, found before
    /// the DAISY test that would take the folder's package document for a
    /// DAISY 3 book's; `.ebrl` is a braille extension, no BRF's code applies
    /// to such a file, and a PEF's and a BRF's still do.
    func testAnEBrailleBookIsFoundByItsExtensionAndItsFolder() throws {
        let book = try files(table: grade2, systems: ["UEB grade 2"])
        let archive = try Fixtures.archive(book, for: self)
        let folder = try Fixtures.folder(book, for: self)

        XCTAssertEqual(BookFormat.detect(from: archive), .braille)
        XCTAssertEqual(BookFormat.detect(from: folder), .braille)
        XCTAssertNotEqual(BookFormat.detect(from: folder), .daisy)
        XCTAssertTrue(BookFormat.braille.fileExtensions.contains("ebrl"))
        XCTAssertTrue(BrailleBookReader.isEBraille(archive))
        XCTAssertFalse(BrailleBookReader.usesFileCode(archive))
        for name in ["Book.brf", "Book.brl"] {
            XCTAssertTrue(BrailleBookReader.usesFileCode(URL(fileURLWithPath: "/Users/reader/\(name)")), name)
        }
        XCTAssertFalse(BrailleBookReader.usesFileCode(URL(fileURLWithPath: "/Users/reader/Book.pef")))
    }

    /// Open Book's panel offers `.ebrl`: the app imports a type for it,
    /// declares it for both apps' document types, and tags its extension and
    /// its media type, which the specification gives (the type's identifier is
    /// TextMouth's own, the specification naming none).
    func testTheEBRLTypeIsOfferedAndDeclared() throws {
        XCTAssertTrue(FileImportService.supportedTypes.contains { $0.identifier == "org.daisy.ebraille" })
        let declarations = Bundle.main.infoDictionary?["UTImportedTypeDeclarations"] as? [[String: Any]] ?? []
        let declared = try XCTUnwrap(declarations.first { $0["UTTypeIdentifier"] as? String == "org.daisy.ebraille" })
        let tags = try XCTUnwrap(declared["UTTypeTagSpecification"] as? [String: Any])
        XCTAssertEqual(tags["public.filename-extension"] as? [String], ["ebrl"])
        XCTAssertEqual(tags["public.mime-type"] as? [String], ["application/ebrl+zip"])
        XCTAssertEqual(declared["UTTypeConformsTo"] as? [String], ["public.zip-archive"])
        let type = try XCTUnwrap(documentType(listing: "ebrl"))
        XCTAssertEqual(type["LSItemContentTypes"] as? [String], ["org.daisy.ebraille"])
    }

    // MARK: - Folders

    /// An unpacked eBraille folder imports through Import Folder as a braille
    /// book packed into its `.ebrl` file, as an unpacked EPUB imports as an
    /// EPUB: its package keeps the file, the folder's checksum names the book
    /// (and checks out against the package's record), the folder is left as it
    /// was, and importing the folder again is found a duplicate.
    func testAnEBrailleFolderImportsPackedAsAnEBRLFile() throws {
        let folder = try Fixtures.folder(try files(table: grade2, systems: ["UEB grade 2"]), named: "Salt Ledger", for: self)
        let before = try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted()

        let result = try imported(folder)
        let book = result.book

        XCTAssertEqual(book.format, .braille)
        XCTAssertEqual(book.title, "The Salt Ledger")
        XCTAssertEqual(book.sourceFilePath, folder.path)
        XCTAssertEqual(book.filePath, book.tmbDirectory.appendingPathComponent("Salt Ledger.ebrl").path)
        XCTAssertEqual(book.md5Hash, try PublicationFolder.contentHash(of: folder))
        XCTAssertEqual(try FileImportService.importHash(of: folder), book.md5Hash)
        XCTAssertEqual(try FileImportService.inspectTMBPackage(at: book.tmbDirectory).info.metadata.md5Hash, book.md5Hash)
        XCTAssertTrue(result.isFromFolder)
        XCTAssertFalse(result.mayDeleteOriginal)
        XCTAssertTrue(try text(of: book).contains(firstSentence))
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted(), before)
    }

    /// An eBraille folder whose package document is named by a container, as an
    /// EPUB's is, imports the same. A grade guess checks the packed file,
    /// while the duplicate check still knows the folder by its own hash.
    func testAnEBrailleFolderWithAContainerImports() throws {
        var fileSet = try files(table: grade2, systems: ["UEB"])
        fileSet["META-INF/container.xml"] = PublicationFolderFixtures.epubContainer(packagePath: "package.opf")
        let folder = try Fixtures.folder(fileSet, named: "Salt Ledger with Container", for: self)

        let book = try imported(folder).book

        XCTAssertEqual(book.format, .braille)
        XCTAssertEqual(book.brailleTable, grade2)
        XCTAssertEqual(book.brailleTableOrigin, .guessed)
        XCTAssertEqual(book.md5Hash, try PublicationFolder.contentHash(of: folder))
        XCTAssertTrue(try text(of: book).contains(firstSentence))
    }

    // MARK: - Refusals

    /// A package naming only a braille code TextMouth has no table for is
    /// refused naming it as the code the book is written in, and nothing is
    /// left in the library.
    func testACodeWithNoTableIsRefusedByName() throws {
        let source = try Fixtures.archive(try files(table: grade2, systems: ["Klingon grade2"]), for: self)

        XCTAssertThrowsError(try imported(source)) { error in
            XCTAssertEqual((error as? ImportFailure)?.underlying as? EBrailleRefusal, .unknownBrailleCode("Klingon grade2"))
        }
        XCTAssertEqual(try libraryEntries(), [])
    }

    /// A book of eight-dot braille, a `.ebrl` that is no ZIP archive, a ZIP
    /// that holds no package document, and a book of print given an eBraille
    /// name are refused, each in words that say what the file is and never
    /// that it is an EPUB, and nothing is left in the library.
    func testABookTextMouthCannotReadIsRefused() throws {
        var eightDot = try files(table: grade2, systems: ["UEB grade 2"])
        eightDot["ebraille/vol0.html"] = Fixtures.contentDocument("<p>\(Fixtures.cells("AB"))\u{2840}</p>")
        let notZip = try makeSandboxDirectory("EBrailleNotZip").appendingPathComponent("Plain.ebrl")
        try Data("This is not a ZIP archive.".utf8).write(to: notZip)
        var noPackage = try files(table: grade2, systems: ["UEB grade 2"])
        noPackage.removeValue(forKey: "package.opf")
        var printOnly = try files(table: grade2, systems: ["UEB grade 2"])
        printOnly["ebraille/vol0.html"] = Fixtures.contentDocument("<h1>The Salt Ledger</h1><p>Print, not braille.</p>")
        let cases: [(source: URL, sentence: String)] = [
            (try Fixtures.archive(eightDot, named: "Eight.ebrl", for: self), "This file is eight-dot braille, which TextMouth does not read."),
            (notZip, "The eBraille file could not be opened as a ZIP archive."),
            (try Fixtures.archive(noPackage, named: "No Package.ebrl", for: self), "The eBraille book is missing its package document (package.opf)."),
            (try Fixtures.archive(printOnly, named: "Print.ebrl", for: self), "This eBraille book holds no braille to read."),
        ]

        for (source, sentence) in cases {
            XCTAssertThrowsError(try imported(source), source.lastPathComponent) { error in
                let reason = ImportFailure.reason(for: error)
                XCTAssertTrue(reason.hasSuffix(sentence), "\(source.lastPathComponent): \(reason)")
                XCTAssertFalse(reason.contains("EPUB"), "\(source.lastPathComponent): \(reason)")
            }
        }
        XCTAssertEqual(try libraryEntries(), [])
    }

    // MARK: - Reading Again

    /// Both reading paths read the imported book alike: the direct parse and
    /// the Markdown cache, which Redo Text Extraction and Book Information's
    /// Braille Code pop-up use, give the same words, and a table chosen later
    /// reads the same braille as the other words it makes of it.
    func testTheBookIsReadAgainWithAnotherTable() throws {
        let source = try Fixtures.archive(try files(table: grade2, systems: ["UEB grade 2"]), for: self)
        let book = try imported(source).book

        let direct = try BookParser.parse(url: book.bookFileURL, format: .braille, brailleTable: grade2)
        let cached = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: book, includesPages: true))

        XCTAssertTrue(direct.allText.contains(firstSentence))
        XCTAssertTrue(cached.contains(firstSentence))
        // Grade 1's table reads the contracted braille as other words ("the"
        // is one cell in it); an uncontracted book read with Grade 2's table
        // reads the same words, which is why this book is the contracted one.
        let other = try BookParser.parse(url: book.bookFileURL, format: .braille, brailleTable: grade1)
        XCTAssertFalse(other.allText.contains(firstSentence))
    }

    // MARK: - Library Folder

    /// Every name in this test's library folder; none when it does not exist.
    private func libraryEntries() throws -> Set<String> {
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        return Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }
}
