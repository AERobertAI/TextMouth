import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// eBraille packages (FMT40): a `.ebrl` file, an unpacked folder, and an EPUB
/// or ZIP that holds one open as the same book, whose package document gives
/// the metadata, the braille systems, the content documents in reading order
/// without the navigation document, and the page list. Every book is made by
/// `EBrailleFixtures` of invented words and written into a sandbox folder.
final class EBraillePackageTests: XCTestCase {

    private let body = "<h1>\(EBrailleFixtures.cells("SALT"))</h1><p>\(EBrailleFixtures.cells("ORSOLYA COUNTED"))</p>"

    // MARK: - Opening

    /// A folder, a packaged `.ebrl`, and a `.zip` of the same files open as
    /// one book: the content document alone in the reading order (the
    /// navigation document the spine lists after it is skipped), the metadata,
    /// and the braille facts.
    func testAFolderAnEbrlFileAndAZipOpenAsTheSameBook() throws {
        let files = EBrailleFixtures.files(body: body)
        let sources = [
            try EBrailleFixtures.folder(files, for: self),
            try EBrailleFixtures.archive(files, for: self),
            try EBrailleFixtures.archive(files, named: "Salt Ledger.zip", for: self),
        ]
        for source in sources {
            let name = source.lastPathComponent
            let package = try EBraillePackage.open(at: source)
            XCTAssertEqual(package.contentPaths, ["ebraille/vol0.html"], name)
            XCTAssertEqual(package.navigationPath, "index.html", name)
            XCTAssertEqual(package.packageDocumentPath, "package.opf", name)
            XCTAssertEqual(package.fields.brailleSystems, ["UEB grade 2"], name)
            XCTAssertEqual(package.fields.formats, ["eBraille 1.0"], name)
            XCTAssertEqual(package.fields.cellType, "6", name)
            XCTAssertEqual(package.fields.language, "en-Brai", name)
            XCTAssertTrue(package.namesEBraille, name)
            let metadata = try package.metadata()
            XCTAssertEqual(metadata.title, "The Salt Ledger", name)
            XCTAssertEqual(metadata.author, "Brandvold, Henrik", name)
            let read = try XCTUnwrap(EBraillePackage.readMetadata(from: source), name)
            XCTAssertEqual(read.title, "The Salt Ledger", name)
            XCTAssertEqual(read.author, "Brandvold, Henrik", name)
        }
    }

    /// The cell type is read under both its names: `a11y:brailleCellType`
    /// since February 2025, and `a11y:cellType` before it, as Treasure Island
    /// still writes it. A book that says none has none.
    func testTheCellTypeIsReadUnderBothOfItsNames() throws {
        var files = EBrailleFixtures.files(body: body)
        let current = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(current.fields.cellType, "6")

        files["package.opf"] = EBrailleFixtures.packageDocument()
            .replacingOccurrences(of: "a11y:brailleCellType", with: "a11y:cellType")
        let old = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(old.fields.cellType, "6")

        files["package.opf"] = EBrailleFixtures.packageDocument(cellType: nil)
        let none = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertNil(none.fields.cellType)
    }

    /// A book may name several braille systems, in its order, and the property
    /// is matched in any letter case.
    func testSeveralBrailleSystemsAreKeptInOrder() throws {
        var files = EBrailleFixtures.files(body: body)
        files["package.opf"] = EBrailleFixtures.packageDocument(systems: ["UEB grade2", "Nemeth no-grade math"])
            .replacingOccurrences(of: "property=\"a11y:brailleSystem\">Nemeth", with: "property=\"A11Y:BrailleSystem\">Nemeth")
        let package = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(package.fields.brailleSystems, ["UEB grade2", "Nemeth no-grade math"])
    }

    /// The package document is the one `META-INF/container.xml` names, when
    /// the package has the container (an EPUB's way), and `package.opf` at the
    /// root otherwise (§4.6: the container is optional).
    func testTheContainerNamesThePackageDocumentWhenThereIsOne() throws {
        var files = EBrailleFixtures.files(body: body)
        let withoutContainer = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(withoutContainer.packageDocumentPath, "package.opf")

        // Moved under a folder of its own, with the container naming it.
        files["book/main.opf"] = files.removeValue(forKey: "package.opf")
        files["book/index.html"] = files.removeValue(forKey: "index.html")
        files["book/ebraille/vol0.html"] = files.removeValue(forKey: "ebraille/vol0.html")
        files["META-INF/container.xml"] = """
        <?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles><rootfile full-path="book/main.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
        """
        let named = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(named.packageDocumentPath, "book/main.opf")
        XCTAssertEqual(named.contentPaths, ["book/ebraille/vol0.html"])
        XCTAssertEqual(named.navigationPath, "book/index.html")
    }

    /// A reference written as a producer on another system might, with a
    /// backslash (as APH's tactile graphic's is), a different letter case, or
    /// percent-encoding, still finds its file.
    func testReferencesFindTheirFilesWhateverTheSpelling() throws {
        var files = EBrailleFixtures.files(body: body)
        files["package.opf"] = EBrailleFixtures.packageDocument(contentFiles: ["Ebraille\\Vol%30.html"])
        let package = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(package.contentPaths, ["ebraille/vol0.html"])
    }

    // MARK: - The Reading Order

    /// The navigation document is skipped wherever the spine lists it: by its
    /// `nav` property, or, in a book that gives none, as the `index.html` its
    /// manifest lists. Its labels are not the book's text.
    func testTheNavigationDocumentIsNeverInTheReadingOrder() throws {
        var files = EBrailleFixtures.files(body: body)
        files["package.opf"] = EBrailleFixtures.packageDocument(navigationProperty: "")
        let byName = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(byName.contentPaths, ["ebraille/vol0.html"])
        XCTAssertEqual(byName.navigationPath, "index.html")

        // Listed first in the spine, and again by its property.
        files["package.opf"] = EBrailleFixtures.packageDocument()
            .replacingOccurrences(of: "<itemref idref=\"file0\"/>\n    <itemref idref=\"nav\"/>", with: "<itemref idref=\"nav\"/>\n    <itemref idref=\"file0\"/>")
        let first = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(first.contentPaths, ["ebraille/vol0.html"])
    }

    /// A book that marks no item `nav` has its navigation document found as
    /// the `index.html` beside its package document, where eBraille requires it
    /// (§4.2, §8.2). A content document named `index.html` in a folder below
    /// stays in the reading order, though its path sorts first.
    func testAnIndexHTMLBelowTheRootIsAContentDocument() throws {
        var files = EBrailleFixtures.files(body: body)
        files["package.opf"] = EBrailleFixtures.packageDocument(contentFiles: ["ebraille/index.html"], navigationProperty: "")
        files["ebraille/index.html"] = files.removeValue(forKey: "ebraille/vol0.html")
        let package = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(package.contentPaths, ["ebraille/index.html"])
        XCTAssertEqual(package.navigationPath, "index.html")
    }

    /// Several content documents are read in the spine's order, each once.
    func testSeveralContentDocumentsKeepTheSpinesOrder() throws {
        var files = EBrailleFixtures.files(body: body)
        files["package.opf"] = EBrailleFixtures.packageDocument(contentFiles: ["ebraille/vol1.html", "ebraille/vol0.html", "ebraille/vol1.html"])
        files["ebraille/vol1.html"] = EBrailleFixtures.contentDocument("<p>\(EBrailleFixtures.cells("SECOND"))</p>")
        let package = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(package.contentPaths, ["ebraille/vol1.html", "ebraille/vol0.html"])
    }

    // MARK: - What Is Refused

    /// A path with no file, a file that is no ZIP archive, a folder with no
    /// package document, and a package document with no reading order are
    /// each refused in words true of an eBraille book (E2): the file system's
    /// for a missing file, as a missing BRF's, eBraille's own for the next two,
    /// and any book's damage sentence for the last; never the EPUB reader's,
    /// which would tell the person their eBraille book is an EPUB.
    func testWhatIsNoPackageIsRefused() throws {
        let missing = try makeSandboxDirectory("EBrailleMissing").appendingPathComponent("none.ebrl")
        XCTAssertThrowsError(try EBraillePackage.open(at: missing)) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadNoSuchFile, "\(error)")
            XCTAssertEqual((error as? CocoaError)?.filePath, missing.path)
        }

        let notAnArchive = try makeSandboxDirectory("EBrailleText").appendingPathComponent("plain.ebrl")
        try Data("not a ZIP archive".utf8).write(to: notAnArchive)
        XCTAssertThrowsError(try EBraillePackage.open(at: notAnArchive)) { error in
            XCTAssertEqual(error as? EBrailleRefusal, .notAZIPArchive, "\(error)")
            XCTAssertEqual(error.localizedDescription, "The eBraille file could not be opened as a ZIP archive.")
        }

        var files = EBrailleFixtures.files(body: body)
        files.removeValue(forKey: "package.opf")
        XCTAssertThrowsError(try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))) { error in
            XCTAssertEqual(error as? EBrailleRefusal, .missingPackageDocument, "\(error)")
            XCTAssertEqual(error.localizedDescription, "The eBraille book is missing its package document (package.opf).")
        }

        var noReadingOrder = EBrailleFixtures.files(body: body)
        noReadingOrder["package.opf"] = EBrailleFixtures.packageDocument()
            .replacingOccurrences(of: "<itemref idref=\"file0\"/>", with: "")
            .replacingOccurrences(of: "<itemref idref=\"nav\"/>", with: "")
        XCTAssertThrowsError(try EBraillePackage.open(at: try EBrailleFixtures.folder(noReadingOrder, for: self))) { error in
            guard case let .damagedFile(file, _)? = error as? EPUBParserError else { return XCTFail("\(error)") }
            XCTAssertEqual(file, "package.opf")
            XCTAssertEqual(
                error.localizedDescription,
                "The file “package.opf” in this book is damaged or incomplete: it lists no reading order. "
                    + "Get a fresh copy of the book, then import it again."
            )
        }
    }

    /// A content document the reading order lists that is not there is named,
    /// and a reading order that lists none refuses the book.
    func testAMissingOrAbsentContentDocumentIsRefusedByName() throws {
        var files = EBrailleFixtures.files(body: body)
        files.removeValue(forKey: "ebraille/vol0.html")
        XCTAssertThrowsError(try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))) { error in
            guard case let .damagedFile(file, _)? = error as? EPUBParserError else { return XCTFail("\(error)") }
            XCTAssertEqual(file, "ebraille/vol0.html")
        }

        // A spine of the navigation document alone.
        var navigationOnly = EBrailleFixtures.files(body: body)
        navigationOnly["package.opf"] = EBrailleFixtures.packageDocument()
            .replacingOccurrences(of: "<itemref idref=\"file0\"/>", with: "")
        XCTAssertThrowsError(try EBraillePackage.open(at: try EBrailleFixtures.folder(navigationOnly, for: self))) { error in
            guard case let .damagedFile(file, _)? = error as? EPUBParserError else { return XCTFail("\(error)") }
            XCTAssertEqual(file, "package.opf")
        }
    }

    /// A text that is not UTF-8 is refused, naming the file, not read as
    /// something else: braille survives no other encoding.
    func testATextThatIsNotUTF8IsRefused() throws {
        let folder = try EBrailleFixtures.folder(EBrailleFixtures.files(body: body), for: self)
        try Data([0xFF, 0xFE, 0x3C, 0x00]).write(to: folder.appendingPathComponent("package.opf"))
        XCTAssertThrowsError(try EBraillePackage.open(at: folder)) { error in
            guard case let .damagedFile(file, _)? = error as? EPUBParserError else { return XCTFail("\(error)") }
            XCTAssertEqual(file, "package.opf")
        }
    }

    // MARK: - Recognizing a Package

    /// What the import asks of a file's name, which opens nothing: a `.ebrl`
    /// file, in any letter case, is an eBraille book, and so is a file named
    /// like an EPUB, which is a braille book only once its package document
    /// has said so (`BookFormat.promotingEBraille(_:at:)`); no other name is.
    func testAnEBrailleSourceIsToldByItsNameAlone() {
        for name in ["Salt Ledger.ebrl", "Salt Ledger.EBRL", "Salt Ledger.epub", "Salt Ledger.EPUB"] {
            XCTAssertTrue(BrailleBookReader.isEBrailleSource(URL(fileURLWithPath: "/Users/reader/\(name)")), name)
        }
        for name in ["Salt Ledger.brf", "Salt Ledger.zip", "Salt Ledger", "Salt Ledger.pef"] {
            XCTAssertFalse(BrailleBookReader.isEBrailleSource(URL(fileURLWithPath: "/Users/reader/\(name)")), name)
        }
        XCTAssertTrue(BrailleBookReader.isNamedLikeAnEPUB(URL(fileURLWithPath: "/Users/reader/A.Epub")))
        XCTAssertFalse(BrailleBookReader.isNamedLikeAnEPUB(URL(fileURLWithPath: "/Users/reader/A.ebrl")))
    }

    /// A folder, `.ebrl`, EPUB, or ZIP whose package document names the format
    /// eBraille is told so by that document alone; a plain EPUB's folder or
    /// file, a book that names another format, a missing path, and a file of
    /// another kind are not.
    func testWhatNamesEBrailleIsToldByItsPackageDocument() throws {
        let files = EBrailleFixtures.files(body: body)
        XCTAssertTrue(EBraillePackage.namesEBraille(at: try EBrailleFixtures.archive(files, for: self)))
        XCTAssertTrue(EBraillePackage.namesEBraille(at: try EBrailleFixtures.folder(files, for: self)))
        XCTAssertTrue(EBraillePackage.namesEBraille(at: try EBrailleFixtures.archive(files, named: "Salt Ledger.epub", for: self)))
        XCTAssertTrue(EBraillePackage.namesEBraille(at: try EBrailleFixtures.archive(files, named: "Salt Ledger.zip", for: self)))

        // Not one: an EPUB's folder and file, another format, a missing path, another kind of file.
        var unnamed = files
        unnamed["package.opf"] = EBrailleFixtures.packageDocument(formats: [])
        XCTAssertFalse(EBraillePackage.namesEBraille(at: try EBrailleFixtures.folder(unnamed, for: self)))
        XCTAssertFalse(EBraillePackage.namesEBraille(at: try EBrailleFixtures.archive(unnamed, named: "Plain.epub", for: self)))
        var other = files
        other["package.opf"] = EBrailleFixtures.packageDocument(formats: ["Unified Braille 9"])
        XCTAssertFalse(EBraillePackage.namesEBraille(at: try EBrailleFixtures.folder(other, for: self)))
        let directory = try makeSandboxDirectory("EBrailleKinds")
        XCTAssertFalse(EBraillePackage.namesEBraille(at: directory.appendingPathComponent("none.ebrl")))
        let text = directory.appendingPathComponent("notes.txt")
        try Data("plain text".utf8).write(to: text)
        XCTAssertFalse(EBraillePackage.namesEBraille(at: text))
        let damaged = directory.appendingPathComponent("damaged.ebrl")
        try Data("not a ZIP archive".utf8).write(to: damaged)
        XCTAssertFalse(EBraillePackage.namesEBraille(at: damaged))
    }

    /// The one test of a `dc:format` serves the reader and the marker files
    /// of an unpacked folder alike, in any letter case.
    func testTheFormatTestIsSharedWithTheFolderMarkers() {
        for format in ["eBraille 1.0", "EBRAILLE", "ebraille 1.1 draft"] {
            XCTAssertTrue(EBraillePackage.namesEBraille(formats: [format]), format)
        }
        XCTAssertFalse(EBraillePackage.namesEBraille(formats: ["application/epub+zip", ""]))
        XCTAssertFalse(EBraillePackage.namesEBraille(formats: []))
    }

    /// The format's name is matched without regard to case or the version
    /// after it ("eBraille 1.0", "EBRAILLE").
    func testTheFormatNameIsMatchedLoosely() throws {
        for format in ["eBraille 1.0", "EBRAILLE", "ebraille 1.1 draft"] {
            var files = EBrailleFixtures.files(body: body)
            files["package.opf"] = EBrailleFixtures.packageDocument(formats: [format])
            let package = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
            XCTAssertTrue(package.namesEBraille, format)
        }
        var files = EBrailleFixtures.files(body: body)
        files["package.opf"] = EBrailleFixtures.packageDocument(formats: ["application/epub+zip"])
        XCTAssertFalse(try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self)).namesEBraille)
    }

    // MARK: - Cost (FU44)

    /// The files of a package are found by path in constant time, as spelled
    /// or else in any letter case; at a spelling, the first listed wins, and
    /// the exact spelling wins over any other case.
    func testTheFileIndexFindsAPathAsSpelledOrInAnyCase() {
        let index = EBraillePackage.FileIndex(["a/Page.html", "a/page.HTML", "b.html", "A/Page.html"])
        XCTAssertEqual(index.file("a/page.HTML"), "a/page.HTML", "the exact spelling wins")
        XCTAssertEqual(index.file("a/PAGE.html"), "a/Page.html", "the first listed in any case")
        XCTAssertEqual(index.file("B.HTML"), "b.html")
        XCTAssertNil(index.file("c.html"))
        XCTAssertNil(EBraillePackage.FileIndex([]).file("b.html"))
    }

    /// String equality accepts either spelling of the accent. The path
    /// passed to the file system must still be the one that was listed.
    func testEquivalentReferenceKeepsTheListedFileName() throws {
        let listed = "cafe\u{301}.html"
        let reference = "caf\u{e9}.html"
        let folder = EBraillePackage.FileIndex([listed])
        XCTAssertEqual(Array(try XCTUnwrap(folder.file(reference)).utf8), Array(listed.utf8))

        var files = EBrailleFixtures.files(body: body)
        let content = try XCTUnwrap(files.removeValue(forKey: "ebraille/vol0.html"))
        files[listed] = content
        files["package.opf"] = EBrailleFixtures.packageDocument(contentFiles: [reference])
        let package = try EBraillePackage.open(at: try EBrailleFixtures.archive(files, for: self))
        XCTAssertEqual(Array(try XCTUnwrap(package.contentPaths.first).utf8), Array(listed.utf8))
    }

    /// A reading order of a thousand and more documents opens, each document
    /// once and in its order, though the spine lists one of them again.
    func testAReadingOrderOfManyDocumentsOpensEachOnceInOrder() throws {
        let names = (0..<1_500).map { "ebraille/vol\($0).html" }
        var files = [
            "package.opf": EBrailleFixtures.packageDocument(contentFiles: names + names.prefix(1)),
            "index.html": EBrailleFixtures.navigationDocument(),
        ]
        for name in names { files[name] = EBrailleFixtures.contentDocument("<p>\(EBrailleFixtures.cells("A"))</p>") }
        let package = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(package.contentPaths, names)
    }

    /// The metadata is read from the package document alone, as the import
    /// asks for it after the book was opened and walked: a reading order that
    /// lists a document that is not there refuses `open(at:)`, but names the
    /// book all the same, so a book is not opened a second time in full.
    func testTheMetadataIsReadFromThePackageDocumentAlone() throws {
        var files = EBrailleFixtures.files(body: body)
        files["package.opf"] = EBrailleFixtures.packageDocument(contentFiles: ["ebraille/missing.html"])
        let source = try EBrailleFixtures.archive(files, for: self)
        XCTAssertThrowsError(try EBraillePackage.open(at: source))
        let read = try XCTUnwrap(EBraillePackage.readMetadata(from: source))
        XCTAssertEqual(read.title, "The Salt Ledger")
        XCTAssertEqual(read.author, "Brandvold, Henrik")
    }

    /// An import's Cancel stops the package's opening and its walk, which
    /// check between their reads; the two reads that only ask whether a book
    /// is eBraille, or what it is called, never take a cancel for an answer
    /// (a cancelled import would read an eBraille book as an EPUB).
    func testAnImportsCancelStopsTheOpeningAndTheWalk() throws {
        let source = try EBrailleFixtures.archive(EBrailleFixtures.files(body: body), for: self)
        let package = try EBraillePackage.open(at: source)
        let cancellation = ImportCancellation()
        cancellation.cancel()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertThrowsError(try EBraillePackage.open(at: source)) { XCTAssertTrue($0 is ImportCancelled, "\($0)") }
            XCTAssertThrowsError(try EBrailleReader.structure(of: package)) { XCTAssertTrue($0 is ImportCancelled, "\($0)") }
            XCTAssertThrowsError(try EBrailleReader.importTable(ofBookAt: source, settingTable: "en-ueb-g2.ctb")) {
                XCTAssertTrue($0 is ImportCancelled, "\($0)")
            }
            XCTAssertTrue(EBraillePackage.namesEBraille(at: source))
            XCTAssertNotNil(EBraillePackage.readMetadata(from: source))
        }
        // Not cancelled, the same reads go through.
        XCTAssertNoThrow(try EBrailleReader.structure(of: package))
    }

    // MARK: - The Page List

    /// The page list's entries give the print page number of each target, by
    /// "path#id" resolved from the navigation document, in the `title` the
    /// specification requires; a link with no title, and the table of contents,
    /// give none.
    func testThePageListGivesEachTargetsPrintPageNumber() throws {
        let files = EBrailleFixtures.files(
            body: body, pageList: [("ebraille/vol0.html#p3", "iii"), ("ebraille/vol0.html#p4", "4"), ("ebraille/vol0.html#p4", "x")]
        )
        let package = try EBraillePackage.open(at: try EBrailleFixtures.folder(files, for: self))
        XCTAssertEqual(try package.pageListTitles(), ["ebraille/vol0.html#p3": "iii", "ebraille/vol0.html#p4": "4"])

        let none = try EBraillePackage.open(at: try EBrailleFixtures.folder(EBrailleFixtures.files(body: body), for: self))
        XCTAssertEqual(try none.pageListTitles(), [:])
    }
}
