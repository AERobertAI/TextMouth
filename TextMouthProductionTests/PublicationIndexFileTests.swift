import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The files that stand for a book kept unpacked in its folder (FR79, F2):
/// what `PublicationIndexFile` takes for one, by name and by what the file
/// holds, and the folder or the refusal each leads to. Every folder is made
/// by the test.
final class PublicationIndexFileTests: XCTestCase {
    private typealias Fixtures = PublicationFolderFixtures

    /// Where this test's folders are written, outside the library.
    private var sources: URL!

    override func setUpWithError() throws {
        sources = try makeSandboxDirectory("publication-index-files")
    }

    /// Writes `files` into a folder named `name` in this test's sources.
    @discardableResult
    private func writeFolder(_ files: [String: String], named name: String = "Tidal Almanac") throws -> URL {
        try DAISYPackageFixtures.writeFolder(files, named: name, in: sources)
    }

    /// The file at `path` below `folder`.
    private func file(_ path: String, in folder: URL) -> URL {
        folder.appendingPathComponent(path)
    }

    /// The folder and kind `resolution` leads to, or nil for a refusal or no index file.
    private func book(_ resolution: PublicationIndexFile.Resolution?) -> (folder: URL, kind: PublicationFolder.Kind)? {
        guard case let .folder(folder, publication)? = resolution else { return nil }
        return (folder, publication.kind)
    }

    /// An eBraille book's files, with its package document beside its navigation document.
    private var eBrailleFiles: [String: String] {
        EBrailleFixtures.files(body: "<p>\(EBrailleFixtures.cells("HELLO"))</p>")
    }

    // MARK: - Each Index File Leads to Its Folder

    /// An EPUB's container stands for the folder its `META-INF` is in, whether
    /// its package document is in `OEBPS` or at the top.
    func testAnEPUBContainerStandsForItsFolder() throws {
        for packageAtTop in [false, true] {
            let folder = try writeFolder(Fixtures.epub(packageAtTop: packageAtTop), named: packageAtTop ? "Top" : "Nested")
            let container = file("META-INF/container.xml", in: folder)

            XCTAssertEqual(PublicationIndexFile.role(ofFileAt: container), .epubContainer)
            let found = try XCTUnwrap(book(PublicationIndexFile.resolve(container)), "packageAtTop \(packageAtTop)")
            XCTAssertEqual(found.folder.standardizedFileURL, folder.standardizedFileURL)
            XCTAssertEqual(found.kind, .epub)
        }
    }

    /// An EPUB's package document stands for the EPUB, not for the folder it
    /// is in: `OEBPS/content.opf` leads to the folder above `META-INF`, found
    /// by the container that names it, and one at the top to its own folder.
    func testAnEPUBPackageDocumentStandsForTheEPUB() throws {
        let nested = try writeFolder(Fixtures.epub(), named: "Nested")
        let atTop = try writeFolder(Fixtures.epub(packageAtTop: true), named: "Top")
        // A package document two folders down, as `EPUB/text/content.opf` is.
        var deep = Fixtures.epub()
        deep["OEBPS/content.opf"] = nil
        deep["OEBPS/ch1.xhtml"] = nil
        deep["META-INF/container.xml"] = Fixtures.epubContainer(packagePath: "EPUB/text/content.opf")
        deep["EPUB/text/content.opf"] = Fixtures.epubPackageDocument()
        deep["EPUB/text/ch1.xhtml"] = Fixtures.epubChapter
        let deeper = try writeFolder(deep, named: "Deep")

        for (folder, path) in [(nested, "OEBPS/content.opf"), (atTop, "content.opf"), (deeper, "EPUB/text/content.opf")] {
            let package = file(path, in: folder)
            XCTAssertEqual(PublicationIndexFile.role(ofFileAt: package), .packageDocument, path)
            let found = try XCTUnwrap(book(PublicationIndexFile.resolve(package)), path)
            XCTAssertEqual(found.folder.standardizedFileURL, folder.standardizedFileURL, path)
            XCTAssertEqual(found.kind, .epub, path)
        }
    }

    /// An eBraille folder's `package.opf` leads to an eBraille book, not to a
    /// DAISY book, which is what a package document was taken for (the review
    /// of E2, ebrlcheck): the file's extension names DAISY, its namespace and
    /// `dc:format` say otherwise.
    func testAnEBrailleBookPackageDocumentLeadsToTheEBrailleBook() throws {
        let folder = try writeFolder(eBrailleFiles, named: "Salt Ledger")
        let package = file("package.opf", in: folder)

        XCTAssertEqual(BookFormat.detect(from: package), .daisy, "the extension alone names DAISY")
        XCTAssertEqual(PublicationIndexFile.role(ofFileAt: package), .packageDocument)
        let found = try XCTUnwrap(book(PublicationIndexFile.resolve(package)))
        XCTAssertEqual(found.kind, .eBraille)
        XCTAssertEqual(found.folder.standardizedFileURL, folder.standardizedFileURL)
    }

    /// An eBraille book's `index.html` stands for its folder, and so does the
    /// container its folder may have.
    func testAnEBrailleBookIndexAndContainerStandForItsFolder() throws {
        var files = eBrailleFiles
        files["META-INF/container.xml"] = Fixtures.epubContainer(packagePath: "package.opf")
        let folder = try writeFolder(files, named: "Salt Ledger")

        for path in ["index.html", "META-INF/container.xml"] {
            let found = try XCTUnwrap(book(PublicationIndexFile.resolve(file(path, in: folder))), path)
            XCTAssertEqual(found.kind, .eBraille, path)
            XCTAssertEqual(found.folder.standardizedFileURL, folder.standardizedFileURL, path)
        }
    }

    /// A Word folder's `[Content_Types].xml` leads to the Word document.
    func testContentTypesStandForTheOfficeFolder() throws {
        let folder = try writeFolder(Fixtures.wordDocument, named: "Winch Care")
        let types = file("[Content_Types].xml", in: folder)

        XCTAssertEqual(PublicationIndexFile.role(ofFileAt: types), .contentTypes)
        let found = try XCTUnwrap(book(PublicationIndexFile.resolve(types)))
        XCTAssertEqual(found.kind, .wordDocument)
        XCTAssertEqual(found.folder.standardizedFileURL, folder.standardizedFileURL)
    }

    /// An OpenDocument folder's `META-INF/manifest.xml` leads to the folder
    /// above `META-INF`.
    func testAnOpenDocumentManifestStandsForItsFolder() throws {
        let folder = try writeFolder(
            Fixtures.openDocument(mediaType: "application/vnd.oasis.opendocument.text", content: "<office:document-content/>"),
            named: "Chart Table"
        )
        let manifest = file("META-INF/manifest.xml", in: folder)

        XCTAssertEqual(PublicationIndexFile.role(ofFileAt: manifest), .openDocumentManifest)
        let found = try XCTUnwrap(book(PublicationIndexFile.resolve(manifest)))
        XCTAssertEqual(found.kind, .openDocumentText)
        XCTAssertEqual(found.folder.standardizedFileURL, folder.standardizedFileURL)
    }

    // MARK: - Files That Are No Index

    /// A DAISY 3 package document keeps its own route: it is no index file.
    func testADAISYPackageDocumentIsNoIndexFile() throws {
        for namespace in ["http://openebook.org/namespaces/oeb-package/1.0/", nil] {
            let declaration = namespace.map { " xmlns=\"\($0)\"" } ?? ""
            let folder = try writeFolder(
                ["book.opf": "<?xml version=\"1.0\"?><package\(declaration)><metadata/></package>"],
                named: "Daisy \(namespace == nil ? "None" : "OEB")"
            )
            let package = file("book.opf", in: folder)

            XCTAssertNil(PublicationIndexFile.role(ofFileAt: package), "namespace \(namespace ?? "none")")
            XCTAssertNil(PublicationIndexFile.resolve(package), "namespace \(namespace ?? "none")")
        }
    }

    /// A file with an index file's name that holds something else is no index
    /// file, and an ordinary `index.html` is a web page: it imports as the
    /// file it is.
    func testAFileWithAnIndexNameThatHoldsSomethingElseIsNoIndexFile() throws {
        let folder = try writeFolder([
            "container.xml": "<?xml version=\"1.0\"?><manifest><item/></manifest>",
            "manifest.xml": "<?xml version=\"1.0\"?><manifest package=\"com.example.app\"/>",
            "[Content_Types].xml": "<Types/>",
            "index.html": "<html><body><p>Welcome to the harbour office.</p></body></html>",
            "notes.opf": "this is not XML",
        ], named: "Stray Files")

        for name in ["container.xml", "manifest.xml", "[Content_Types].xml", "index.html", "notes.opf"] {
            XCTAssertNil(PublicationIndexFile.role(ofFileAt: file(name, in: folder)), name)
            XCTAssertNil(PublicationIndexFile.resolve(file(name, in: folder)), name)
        }
        // Other names are never opened.
        XCTAssertFalse(PublicationIndexFile.hasIndexFileName(file("chapter.xhtml", in: folder)))
        XCTAssertNil(PublicationIndexFile.role(ofFileAt: file("chapter.xhtml", in: folder)))
    }

    /// An `index.html` is an eBraille book's navigation document when it
    /// links its publication, or is an EPUB navigation document written in
    /// braille, wherever it is; the iPhone, which sees no folder, asks this.
    func testAnEBrailleNavigationDocumentIsToldByItsContent() throws {
        let linked = try writeFolder([
            "index.html": "<html><head><link rel=\"publication\" href=\"package.opf\"/></head><body/></html>"
        ], named: "Linked")
        let braille = try writeFolder(["index.html": EBrailleFixtures.navigationDocument()], named: "Braille")
        // An EPUB navigation document in print is not eBraille's.
        let print = try writeFolder([
            "index.html": "<html xmlns:epub=\"http://www.idpf.org/2007/ops\"><body><nav epub:type=\"toc\"><ol><li>One</li></ol></nav></body></html>"
        ], named: "Print")

        XCTAssertEqual(PublicationIndexFile.role(ofFileAt: file("index.html", in: linked)), .eBrailleNavigation)
        XCTAssertEqual(PublicationIndexFile.role(ofFileAt: file("index.html", in: braille)), .eBrailleNavigation)
        XCTAssertNil(PublicationIndexFile.role(ofFileAt: file("index.html", in: print)))
    }

    // MARK: - Where No Book Is

    /// A lone package document, with none of the files it lists beside it, has
    /// no content to import: it is told so, not packed into an empty book.
    func testALonePackageDocumentWithNoContentIsRefused() throws {
        let folder = try writeFolder(["content.opf": Fixtures.epubPackageDocument()], named: "Lone")
        XCTAssertEqual(PublicationIndexFile.resolve(file("content.opf", in: folder)), .listedFilesMissing)

        // The same file with its chapter beside it is a book.
        let withChapter = try writeFolder(
            ["content.opf": Fixtures.epubPackageDocument(), "ch1.xhtml": Fixtures.epubChapter], named: "With Chapter"
        )
        XCTAssertEqual(book(PublicationIndexFile.resolve(file("content.opf", in: withChapter)))?.kind, .epub)

        // One that lists nothing at all has no content either.
        let empty = try writeFolder([
            "content.opf": "<?xml version=\"1.0\"?><package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\"><metadata/><manifest/></package>"
        ], named: "Empty")
        XCTAssertEqual(PublicationIndexFile.resolve(file("content.opf", in: empty)), .listedFilesMissing)
    }

    /// A container that names a package document that is not there leads to
    /// no content either.
    func testAContainerNamingAMissingPackageDocumentIsRefused() throws {
        let folder = try writeFolder(["META-INF/container.xml": Fixtures.epubContainer(packagePath: "OEBPS/content.opf")], named: "Hollow")

        XCTAssertEqual(PublicationIndexFile.resolve(file("META-INF/container.xml", in: folder)), .listedFilesMissing)
    }

    /// A container outside any EPUB, a manifest or content-types file with no
    /// book around it, and an eBraille index with no package are refused as
    /// files whose book is not there.
    func testAnIndexFileOutsideAnyBookIsRefused() throws {
        let loose = try writeFolder([
            "container.xml": Fixtures.epubContainer(packagePath: "OEBPS/content.opf"),
            "[Content_Types].xml": Fixtures.wordDocument["[Content_Types].xml"] ?? "",
            "index.html": EBrailleFixtures.navigationDocument(),
        ], named: "Loose")
        // A manifest in a folder that is not META-INF, and one in a META-INF
        // whose folder holds no OpenDocument file.
        let misplaced = try writeFolder([
            "Spare/manifest.xml": Fixtures.openDocument(mediaType: "application/vnd.oasis.opendocument.text", content: "")["META-INF/manifest.xml"] ?? "",
            "META-INF/manifest.xml": Fixtures.openDocument(mediaType: "application/vnd.oasis.opendocument.text", content: "")["META-INF/manifest.xml"] ?? "",
        ], named: "Misplaced")

        for path in ["container.xml", "[Content_Types].xml", "index.html"] {
            XCTAssertEqual(PublicationIndexFile.resolve(file(path, in: loose)), .noBook, path)
        }
        for path in ["Spare/manifest.xml", "META-INF/manifest.xml"] {
            XCTAssertEqual(PublicationIndexFile.resolve(file(path, in: misplaced)), .noBook, path)
        }
    }
}
