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

    /// The role of an `index.html` holding `html`, in a folder of its own.
    private func roleOfEntryPage(_ html: String, named name: String = "index.html") throws -> PublicationIndexFile? {
        PublicationIndexFile.role(ofFileAt: file(name, in: try writeFolder([name: html], named: "Page \(UUID().uuidString)")))
    }

    /// An `index.html` is an eBraille book's primary entry page, wherever it
    /// is, by the mark eBraille 1.0 requires of one (§8.2): a `link` whose
    /// `rel` holds `publication` and which names the package document by its
    /// media type, or by its `.opf` name. HTML's own rules read the tag, as
    /// a reading system does. The iPhone, which sees no folder, asks this.
    func testAnEBrailleEntryPageIsToldByItsLinkToThePackage() throws {
        let entryPages = [
            "the fixture, as APH writes one": EBrailleFixtures.navigationDocument(),
            "HTML, unquoted, with no type": "<!DOCTYPE html><html><head><link rel=publication href=package.opf></head><body></body></html>",
            "among other words, in capitals": "<html><head><LINK REL=\"Alternate Publication\" href=\"package.opf\" type=\"application/oebps-package+xml\"></head></html>",
        ]
        for (name, html) in entryPages {
            XCTAssertEqual(try roleOfEntryPage(html), .eBrailleNavigation, name)
        }
    }

    /// No other page is an eBraille entry page: one that links a W3C
    /// publication's JSON manifest with the same `rel` (Publication Manifest
    /// §6.1, as an audiobook's entry page does), an EPUB navigation document
    /// in braille or in print without the link, a page that only mentions
    /// the link in its text, and a page with the link not named `index.html`,
    /// the one name eBraille gives its entry page (§4.2).
    func testOtherPagesAreNoEBrailleEntryPage() throws {
        let link = "<link rel=\"publication\" href=\"package.opf\" type=\"application/oebps-package+xml\"/>"
        let pages = [
            "a W3C manifest": "<html><head><link rel=\"publication\" href=\"publication.json\" type=\"application/ld+json\"/></head></html>",
            "braille without the link": EBrailleFixtures.navigationDocument().replacingOccurrences(of: link, with: ""),
            "print without the link": "<html xmlns:epub=\"http://www.idpf.org/2007/ops\"><body><nav epub:type=\"toc\"><ol><li>One</li></ol></nav></body></html>",
            "the link only as text": "<html><body><pre>&lt;link rel=\"publication\" href=\"package.opf\"/&gt;</pre></body></html>",
        ]
        for (name, html) in pages {
            XCTAssertNil(try roleOfEntryPage(html), name)
        }
        for name in ["index.htm", "index.xhtml", "nav.html"] {
            XCTAssertNil(try roleOfEntryPage("<html><head>\(link)</head></html>", named: name), name)
        }
    }

    /// A long entry page is told by its link though the read of its start
    /// ends inside a braille cell's bytes, which a strict UTF-8 reading of
    /// that start refuses.
    func testALongEntryPageCutInsideABrailleCellIsStillTold() throws {
        let head = "<html><head><link rel=\"publication\" href=\"package.opf\" type=\"application/oebps-package+xml\"/></head><body><p>"
        // Spaces put the read's end one byte into a three-byte cell.
        let padding = String(repeating: " ", count: (PublicationFolder.markerReadLimit - head.utf8.count - 1) % 3)
        let page = head + padding + String(repeating: EBrailleFixtures.cells("HARBOUR"), count: 6_000) + "</p></body></html>"
        XCTAssertNil(String(data: Data(page.utf8.prefix(PublicationFolder.markerReadLimit)), encoding: .utf8), "the read ends between whole characters")

        XCTAssertEqual(try roleOfEntryPage(page), .eBrailleNavigation)
    }

    // MARK: - A Book Among Other Files

    /// A book unzipped into a folder that holds other files too, as an
    /// archive unzipped into Downloads leaves one, comes in limited to its own
    /// files when they are certain, as Import Folder brings it in; importing
    /// the folder would pack every file in it into the book.
    func testABookAmongOtherFilesIsLimitedToItsOwn() throws {
        let otherFiles = ["Tax Return.pdf": "%PDF-1.7", "Photos/beach.jpg": "not a photograph"]
        let downloads = try writeFolder(Fixtures.epub().merging(otherFiles) { kept, _ in kept }, named: "Certain/Downloads")

        let found = try XCTUnwrap(book(PublicationIndexFile.resolve(file("OEBPS/content.opf", in: downloads))))

        XCTAssertEqual(found.kind, .epub)
        let resolution = PublicationIndexFile.resolve(file("META-INF/container.xml", in: downloads))
        guard case let .folder(_, limited)? = resolution else { return XCTFail("\(String(describing: resolution))") }
        XCTAssertEqual(limited.members, ["mimetype", "META-INF/container.xml", "OEBPS/content.opf", "OEBPS/ch1.xhtml"])
    }

    /// Where the book's own files are not certain, each of its index files is
    /// refused, naming the folder and the first other name.
    func testABookAmongOtherFilesIsRefusedWhenItsOwnAreUnsure() throws {
        var missingChapter = Fixtures.epub()
        missingChapter["OEBPS/ch1.xhtml"] = nil
        let examples: [(name: String, files: [String: String], indexFile: String)] = [
            ("EPUB missing a file", missingChapter, "META-INF/container.xml"),
            ("Word", Fixtures.wordDocument, "[Content_Types].xml"),
        ]
        let otherFiles = ["Tax Return.pdf": "%PDF-1.7", "Photos/beach.jpg": "not a photograph"]
        for example in examples {
            let downloads = try writeFolder(example.files.merging(otherFiles) { kept, _ in kept }, named: "\(example.name)/Downloads")
            XCTAssertEqual(
                PublicationIndexFile.resolve(file(example.indexFile, in: downloads)),
                .refused(.holdsOtherFiles(folder: "Downloads", example: "Photos")), example.name
            )
        }
    }

    /// What a real book's folder holds besides the book's listed files is
    /// not taken for other files: a folder its package document reaches
    /// with `..`, written in other capitals and with a percent escape, a
    /// second rendition its container names, the folder macOS's archives
    /// leave, Books' details, hidden files, and the parts a Word document's
    /// content types and an OpenDocument manifest list.
    func testABooksOwnFilesAreNoOtherFiles() throws {
        var epub = Fixtures.epub()
        epub["OEBPS/content.opf"] = Fixtures.epubPackageDocument(chapterHref: "../Harbour%20CHARTS/ch1.xhtml")
        epub["OEBPS/ch1.xhtml"] = nil
        epub["harbour charts/ch1.xhtml"] = Fixtures.epubChapter
        epub["META-INF/container.xml"] = Fixtures.epubContainer(packagePath: "OEBPS/content.opf").replacingOccurrences(
            of: "</rootfiles>", with: "<rootfile full-path=\"LargePrint/content.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles>"
        )
        epub["LargePrint/content.opf"] = Fixtures.epubPackageDocument()
        epub["LargePrint/ch1.xhtml"] = Fixtures.epubChapter
        epub["__MACOSX/._mimetype"] = "AppleDouble"
        epub["iTunesMetadata.plist"] = "<plist version=\"1.0\"><dict/></plist>"
        epub[".DS_Store"] = "Finder's view settings"

        var word = Fixtures.wordDocument
        word["[Content_Types].xml"] = word["[Content_Types].xml"]?.replacingOccurrences(
            of: "</Types>",
            with: "<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/></Types>"
        )
        word["docProps/core.xml"] = "<?xml version=\"1.0\"?><cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\"/>"

        var openDocument = Fixtures.openDocument(mediaType: "application/vnd.oasis.opendocument.text", content: "<office:document-content/>")
        openDocument["META-INF/manifest.xml"] = openDocument["META-INF/manifest.xml"]?.replacingOccurrences(
            of: "</manifest:manifest>",
            with: "<manifest:file-entry manifest:full-path=\"Thumbnails/thumbnail.png\" manifest:media-type=\"image/png\"/></manifest:manifest>"
        )
        openDocument["Thumbnails/thumbnail.png"] = "not a picture"

        let examples: [(name: String, files: [String: String], indexFiles: [String])] = [
            ("EPUB", epub, ["META-INF/container.xml", "OEBPS/content.opf"]),
            ("Word", word, ["[Content_Types].xml"]),
            ("OpenDocument", openDocument, ["META-INF/manifest.xml"]),
        ]
        for example in examples {
            let folder = try writeFolder(example.files, named: example.name)
            for path in example.indexFiles {
                let found = try XCTUnwrap(book(PublicationIndexFile.resolve(file(path, in: folder))), "\(example.name): \(path)")
                XCTAssertEqual(found.folder.standardizedFileURL, folder.standardizedFileURL, "\(example.name): \(path)")
            }
        }
    }

    // MARK: - Where No Book Is

    /// A lone package document, with none of the files it lists beside it, has
    /// no content to import: it is told so, not packed into an empty book.
    func testALonePackageDocumentWithNoContentIsRefused() throws {
        let folder = try writeFolder(["content.opf": Fixtures.epubPackageDocument()], named: "Lone")
        XCTAssertEqual(PublicationIndexFile.resolve(file("content.opf", in: folder)), .refused(.listedFilesMissing))

        // The same file with its chapter beside it is a book.
        let withChapter = try writeFolder(
            ["content.opf": Fixtures.epubPackageDocument(), "ch1.xhtml": Fixtures.epubChapter], named: "With Chapter"
        )
        XCTAssertEqual(book(PublicationIndexFile.resolve(file("content.opf", in: withChapter)))?.kind, .epub)

        // One that lists nothing at all has no content either.
        let empty = try writeFolder([
            "content.opf": "<?xml version=\"1.0\"?><package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\"><metadata/><manifest/></package>"
        ], named: "Empty")
        XCTAssertEqual(PublicationIndexFile.resolve(file("content.opf", in: empty)), .refused(.listedFilesMissing))
    }

    /// A container that names a package document that is not there leads to
    /// no content either.
    func testAContainerNamingAMissingPackageDocumentIsRefused() throws {
        let folder = try writeFolder(["META-INF/container.xml": Fixtures.epubContainer(packagePath: "OEBPS/content.opf")], named: "Hollow")

        XCTAssertEqual(PublicationIndexFile.resolve(file("META-INF/container.xml", in: folder)), .refused(.listedFilesMissing))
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
            XCTAssertEqual(PublicationIndexFile.resolve(file(path, in: loose)), .refused(.noBook), path)
        }
        for path in ["Spare/manifest.xml", "META-INF/manifest.xml"] {
            XCTAssertEqual(PublicationIndexFile.resolve(file(path, in: misplaced)), .refused(.noBook), path)
        }
    }
}
