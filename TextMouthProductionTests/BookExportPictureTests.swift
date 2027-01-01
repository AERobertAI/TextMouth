import os
import UniformTypeIdentifiers
import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

// MARK: - A Book With Pictures

/// EPUBs made for the tests of an export's pictures (DR22) and of the pictures in tables (B171).
enum PictureBookFixtures {
    /// A broken TIFF with a good signature but no image.
    static let tiff = Data([0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])

    /// An EPUB read in the order of `documents`, each the path of a document in the archive and the markup of its body,
    /// with the `files` beside them. Each document has a heading before its markup and a paragraph after it, so that it is
    /// a chapter; without `addingWords` it holds its markup alone. The caller removes the file.
    static func makeEPUB(
        documents: [(path: String, body: String)], files: [(path: String, data: Data)], addingWords: Bool = true
    ) throws -> URL {
        let container = """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>\
        <rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
        """
        let items = documents.indices.map {
            "<item id=\"c\($0)\" href=\"\(documents[$0].path)\" media-type=\"application/xhtml+xml\"/>"
        }
        let order = documents.indices.map { "<itemref idref=\"c\($0)\"/>" }
        let package = """
        <?xml version="1.0"?>
        <package version="3.0" xmlns="http://www.idpf.org/2007/opf" unique-identifier="id">\
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">pictures</dc:identifier>\
        <dc:title>Soundings</dc:title><dc:language>en</dc:language></metadata>\
        <manifest>\(items.joined())</manifest><spine>\(order.joined())</spine></package>
        """
        var entries = [
            TestZIPEntry("mimetype", Data("application/epub+zip".utf8)),
            TestZIPEntry("META-INF/container.xml", Data(container.utf8)),
            TestZIPEntry("book.opf", Data(package.utf8)),
        ]
        for (number, document) in documents.enumerated() {
            let part = "Part \(number + 1)"
            let body = addingWords ? "<h1>\(part)</h1>\(document.body)<p>Words of part \(number + 1).</p>" : document.body
            let page = """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>\(part)</title></head><body>\(body)</body></html>
            """
            entries.append(TestZIPEntry(document.path, Data(page.utf8)))
        }
        entries += files.map { TestZIPEntry($0.path, $0.data) }
        return try makeTemporaryZip(prefix: "PictureBook", orderedEntries: entries)
    }
}

extension XCTestCase {
    /// `book`'s text exported by `writer` into a folder of the test's own.
    @MainActor
    func exportPictureBook<Writer: TextExportFileWriter>(
        _ book: Book, by writer: Writer, access: MaintenanceFileAccess = .live
    ) throws -> BookExportOutcome where Writer.Options == NoTextExportOptions {
        BookExportService.export(
            [BookExportService.offer(for: book)],
            kinds: [.markdown],
            conversions: [.markdown: .text(TextExportConversion(writer, options: NoTextExportOptions()))],
            to: try makeSandboxDirectory("PictureExport"),
            access: access
        )
    }
}

// MARK: - The Tests

/// The pictures an export finds in a book's own file (DR22): which file each source of the text means, what is left out
/// and how it is named, and a book exported as an EPUB from its package, as both apps do it.
@MainActor
final class BookExportPictureTests: XCTestCase {
    private typealias Fixtures = PictureBookFixtures

    // MARK: Helpers

    /// Where the pictures of an EPUB of `documents` and `files` are, in a package folder of the test's own.
    private func makeSource(
        documents: [(path: String, body: String)], files: [(path: String, data: Data)]
    ) throws -> BookExportPictureSource {
        let made = try Fixtures.makeEPUB(documents: documents, files: files)
        defer { try? FileManager.default.removeItem(at: made) }
        let package = try makeSandboxDirectory("PicturePackage")
        let file = package.appendingPathComponent("book.epub")
        try FileManager.default.copyItem(at: made, to: file)
        return source(.epub, at: file)
    }

    /// A standalone test package without a library row or reading cache.
    private func source(_ format: BookFormat, at file: URL) -> BookExportPictureSource {
        let package = file.deletingLastPathComponent()
        let book = Book(
            title: "Soundings", format: format, filePath: file.path, md5Hash: "", tmbDirectoryName: package.lastPathComponent
        )
        return BookExportPictureSource(book: book, package: package)
    }

    /// A finder of the pictures at `source`, with its maps in a folder of the test's own.
    private func finder(
        of source: BookExportPictureSource, access: MaintenanceFileAccess = .live,
        cancellation: BookExportCancellation = BookExportCancellation()
    ) throws -> BookExportPictures {
        BookExportPictures(
            of: source, access: access, cancellation: cancellation,
            maps: FormattedDocumentMapCache(folder: try makeSandboxDirectory("PictureMaps"))
        )
    }

    /// The place `source` stands at in chapter `chapter` of `count`.
    private func place(_ source: String, chapter: Int = 0, of count: Int = 1) -> ExportPicturePlace {
        ExportPicturePlace(source: source, chapter: chapter, chapterCount: count)
    }

    /// The names of the pictures in `missing`, in order; nil when it is not a list of pictures.
    private func names(in missing: BookExportPictureLoss.Missing?) -> [String]? {
        guard case .pictures(let pictures)? = missing else { return nil }
        return pictures.map(\.name)
    }

    // MARK: - Which File a Source Means

    /// The plan keeps the format and file of every book the describer
    /// supports. A book without a package cannot supply a reading text.
    func testThePlanKeepsEachPictureReader() {
        for format in BookFormat.allCases where format.pictureReader != nil {
            var book = Book(title: "Soundings", format: format, filePath: "/Users/reader/Soundings", md5Hash: "")
            XCTAssertNil(BookExportPictureSource(book), format.rawValue)
            book.tmbDirectoryName = "Soundings.tmb"
            XCTAssertEqual(BookExportPictureSource(book)?.book.format, format)
            XCTAssertEqual(BookExportPictureSource(book)?.file, book.bookFileURL)
        }
    }

    /// A source is read from its document's folder, its percent escapes undone, and a file spelled in another case is
    /// found. One file is one picture, however its sources write it; the next is the next number.
    func testAPictureIsFoundByItsSource() throws {
        let source = try makeSource(
            documents: [("text/one.xhtml", "")],
            files: [("images/Low Tide.PNG", ExportPictureFixtures.png), ("text/spray.gif", ExportPictureFixtures.gif)]
        )
        let pictures = try finder(of: source)

        let tide = try XCTUnwrap(pictures.picture(at: place("../images/Low%20Tide.png")))
        let again = try XCTUnwrap(pictures.picture(at: place("../images/./Low Tide.PNG")))
        let spray = try XCTUnwrap(pictures.picture(at: place("spray.gif")))

        XCTAssertEqual([tide.number, again.number, spray.number], [1, 1, 2])
        XCTAssertEqual(tide.address, "images/picture-1.png")
        XCTAssertEqual(tide.bytes(), ExportPictureFixtures.png)
        XCTAssertEqual(spray.kind, .gif)
        XCTAssertFalse(spray.isStill)
        XCTAssertNil(pictures.missing)
    }

    /// Two folders of documents each hold a "figure" of one name: each chapter's is its own document's. A text that no
    /// longer has the book's chapters can't say which is meant, so the picture is left out and named, never guessed; a
    /// source only one folder answers is still found.
    func testASourceSeveralFoldersAnswerIsItsOwnChapters() throws {
        let source = try makeSource(
            documents: [("a/one.xhtml", ""), ("b/two.xhtml", "")],
            files: [
                ("a/figure.png", ExportPictureFixtures.png), ("b/figure.png", ExportPictureFixtures.jpeg),
                ("b/only.gif", ExportPictureFixtures.gif),
            ]
        )
        let pictures = try finder(of: source)
        XCTAssertEqual(pictures.picture(at: place("figure.png", chapter: 1, of: 2))?.kind, .jpeg)
        XCTAssertEqual(pictures.picture(at: place("figure.png", chapter: 0, of: 2))?.kind, .png)
        XCTAssertNil(pictures.missing)
        // Only the second chapter has this file. It cannot stand in
        // for a missing file referenced by the first chapter.
        XCTAssertNil(pictures.picture(at: place("only.gif", chapter: 0, of: 2)))
        XCTAssertEqual(pictures.picture(at: place("only.gif", chapter: 1, of: 2))?.kind, .gif)
        XCTAssertEqual(names(in: pictures.missing), ["only.gif"])

        let edited = try finder(of: source)
        XCTAssertNil(edited.picture(at: place("figure.png", chapter: 1, of: 3)))
        XCTAssertEqual(edited.picture(at: place("only.gif", chapter: 2, of: 3))?.kind, .gif)
        XCTAssertEqual(names(in: edited.missing), ["figure.png"])
    }

    /// A file converted in Terminal has no package: its pictures are found in it alone, and nothing of it is kept on this
    /// Mac, not even which document each chapter is (FU141).
    func testAFileOpenedByItselfKeepsItsPicturesAndLeavesNoMap() throws {
        let file = try Fixtures.makeEPUB(
            documents: [("a/one.xhtml", ""), ("b/two.xhtml", "")],
            files: [("a/figure.png", ExportPictureFixtures.png), ("b/figure.png", ExportPictureFixtures.gif)]
        )
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let maps = try makeSandboxDirectory("PictureMaps")
        let pictures = BookExportPictures(
            of: BookExportPictureSource(openedFile: file, as: .epub), maps: FormattedDocumentMapCache(folder: maps)
        )
        XCTAssertEqual(pictures.picture(at: place("figure.png", chapter: 1, of: 2))?.kind, .gif)
        XCTAssertEqual(pictures.picture(at: place("figure.png", chapter: 0, of: 2))?.kind, .png)
        XCTAssertNil(pictures.missing)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: maps.path), [])
    }

    /// A missing file is relative to its own document too. Two spellings
    /// can name one missing file, and two folders can each lack a plan.
    func testMissingPicturesAreCountedByTheirPathsInTheBook() throws {
        let source = try makeSource(documents: [("a/one.xhtml", ""), ("b/two.xhtml", "")], files: [])
        let pictures = try finder(of: source)
        XCTAssertNil(pictures.picture(at: place("plan.png", chapter: 0, of: 2)))
        XCTAssertNil(pictures.picture(at: place("plan.png", chapter: 1, of: 2)))
        XCTAssertEqual(names(in: pictures.missing), ["plan.png", "plan.png"])
        XCTAssertNil(pictures.picture(at: place("../images/stop%201.png", chapter: 0, of: 2)))
        XCTAssertNil(pictures.picture(at: place("../images/./stop 1.png#key", chapter: 1, of: 2)))
        XCTAssertEqual(pictures.loss(in: source.file)?.count, 3)
    }

    /// A book with a folder for each of its many chapters is read by its chapters' documents.
    func testABookOfManyFoldersIsReadByItsChapters() throws {
        let count = BookExportPictures.maximumFolderCount + 1
        let source = try makeSource(
            documents: (0..<count).map { ("part\($0)/text.xhtml", "") },
            files: (0..<count).map { ("part\($0)/figure", $0 == 20 ? ExportPictureFixtures.gif : ExportPictureFixtures.png) }
        )
        let pictures = try finder(of: source)

        XCTAssertEqual(pictures.picture(at: place("figure", chapter: 20, of: count))?.kind, .gif)
        XCTAssertEqual(pictures.picture(at: place("figure", chapter: 21, of: count))?.kind, .png)
        XCTAssertNil(pictures.missing)
    }

    /// A Kindle book's pictures are records, found by their numbers from any chapter, however the source writes the type.
    /// One of a kind reading apps can't show, one the file does not hold, and an SVG picture, which is a part of the
    /// book's text, are named by their numbers.
    func testAKindlePictureIsFoundByItsNumber() throws {
        var fixture = KF8Fixture(body: "<p>Words.</p>")
        fixture.resources = [Array(ExportPictureFixtures.jpeg), Array("BM, a bitmap".utf8)]
        let package = try makeSandboxDirectory("KindlePackage")
        let file = package.appendingPathComponent("book.azw3")
        try Data(fixture.data()).write(to: file)
        let pictures = try finder(of: source(.mobi, at: file))

        let tide = try XCTUnwrap(pictures.picture(at: place("kindle:embed:0001?mime=image/jpg", chapter: 3, of: 9)))
        XCTAssertEqual(tide.address, "images/picture-1.jpg")
        XCTAssertEqual(tide.bytes(), ExportPictureFixtures.jpeg)
        XCTAssertEqual(pictures.picture(at: place("kindle:embed:0001?mime=image/jpeg"))?.number, 1)
        XCTAssertNil(pictures.picture(at: place("images/tide.png")), "an address names nothing in a Kindle book")
        XCTAssertEqual(names(in: pictures.missing), ["tide.png"])

        XCTAssertNil(pictures.picture(at: place("kindle:embed:0002?mime=image/bmp")))
        XCTAssertNil(pictures.picture(at: place("kindle:embed:0009?mime=image/jpeg")))
        XCTAssertNil(pictures.picture(at: place("kindle:embed:9?mime=image/gif")))
        XCTAssertNil(pictures.picture(at: place("recindex:00009")))
        XCTAssertNil(pictures.picture(at: place("kindle:flow:0002?mime=image/svg+xml")))
        XCTAssertEqual(names(in: pictures.missing), ["tide.png", "0002.bmp", "0009.jpeg", "0002.svg"])

        // The text alone can identify these aliases, even with the
        // original away and no bytes to compare.
        let cloud = try finder(of: source(.mobi, at: file), access: MaintenanceFileAccess(isDataless: { $0 == file }))
        XCTAssertNil(cloud.picture(at: place("kindle:embed:000A?mime=image/jpeg")))
        XCTAssertNil(cloud.picture(at: place("recindex:10")))
        XCTAssertEqual(cloud.loss(in: file)?.count, 1)
    }

    // MARK: - What Is Left Out

    /// A picture the book does not hold, one whose data is damaged, and an incomplete TIFF are left
    /// out, each named once by its file's name, in the order the text has them.
    func testPicturesLeftOutAreEachNamedOnce() throws {
        let source = try makeSource(
            documents: [("one.xhtml", "")],
            files: [("images/torn.png", ExportPictureFixtures.png), ("images/plan.tif", Fixtures.tiff)]
        )
        try damageData(of: "images/torn.png", in: source.file)
        let pictures = try finder(of: source)

        for _ in 1...2 {
            XCTAssertNil(pictures.picture(at: place("images/gone.png")))
            XCTAssertNil(pictures.picture(at: place("images/torn.png")))
            XCTAssertNil(pictures.picture(at: place("images/plan.tif")))
        }

        XCTAssertEqual(names(in: pictures.missing), ["gone.png", "torn.png", "plan.tif"])
        let log = try XCTUnwrap(pictures.missing).logDescription
        XCTAssertTrue(log.hasPrefix("3 picture(s) left out: gone.png (the book's file holds no such picture file"), log)
    }

    /// Good signatures alone cannot make a damaged picture readable.
    /// Inflate no bytes of an entry that exceeds the limit on disk.
    func testDamagedAndOversizedPicturesAreCountedWithoutLosingTheNext() throws {
        let source = try makeSource(documents: [("text.xhtml", "")], files: [
            ("broken.png", Data(ExportPictureFixtures.png.prefix(16))),
            ("cut.jpg", Data(ExportPictureFixtures.jpeg.prefix(12))),
            ("large.jpg", ExportPictureFixtures.jpeg), ("next.jpg", ExportPictureFixtures.png),
            ("drawing.emf", Data([1, 0, 0, 0])), ("drawing.wmf", Data([0xD7, 0xCD, 0xC6, 0x9A]))
        ])
        try setRecordedSize(of: "large.jpg", in: source.file, to: UInt32(clamping: EPUBPictures.maximumPictureBytes + 1))
        let pictures = try finder(of: source)
        let omitted = ["broken.png", "cut.jpg", "large.jpg", "drawing.emf", "drawing.wmf"]
        for path in omitted {
            XCTAssertNil(pictures.picture(at: place(path)), path)
        }
        XCTAssertEqual(names(in: pictures.missing), omitted)
        XCTAssertEqual(pictures.picture(at: place("next.jpg"))?.address, "images/picture-1.png")
    }

    /// Use a misleading extension on every member. The TIFF and bitmap
    /// must become real PNGs, the JPEG must keep all its original bytes,
    /// and the manifest and alternative text must agree with the pages.
    func testNonCorePicturesBecomeReadablePNGs() throws {
        let image = try XCTUnwrap(DrawnPictures.canvas(width: 32, height: 24))
        let tiff = try XCTUnwrap(DrawnPictures.encoded(image, as: .tiff))
        // A 54-byte BMP header and 24 rows of 32 BGR triples. A phone
        // need only read a bitmap to run the test, not have a BMP encoder.
        let bmp = Data([
            0x42, 0x4D, 0x36, 9, 0, 0, 0, 0, 0, 0, 54, 0, 0, 0,
            40, 0, 0, 0, 32, 0, 0, 0, 24, 0, 0, 0, 1, 0, 24, 0,
        ]) + Data(count: 24 + 32 * 24 * 3)
        let book = try makeBook(documents: [("chapter.xhtml", """
            <p><img src="photo.jpg" alt="Floor plan"/></p><p><img src="drawing.gif" alt="Stairs"/></p>
            <p><img src="label.png" alt="Lift"/></p><p><img src="photo.jpg" alt="Floor plan again"/></p>
            """)], files: [("photo.jpg", tiff), ("drawing.gif", bmp), ("label.png", ExportPictureFixtures.jpeg)])
        let outcome = try exportPictureBook(book, by: EPUBExportWriter())
        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.pictureLosses, [])
        let made = try XCTUnwrap(outcome.exported.first)
        let manifest = String(decoding: try XCTUnwrap(member("OEBPS/content.opf", of: made)), as: UTF8.self)
        for number in 1...2 {
            let path = "images/picture-\(number).png"
            let png = try XCTUnwrap(member("OEBPS/" + path, of: made))
            XCTAssertEqual(ExportPictureKind(of: png), .png)
            let page = try PageImageSource(data: png).decodedPage(at: 0)
            XCTAssertEqual(page.image.width, 32)
            XCTAssertEqual(page.image.height, 24)
            XCTAssertTrue(manifest.contains("href=\"\(path)\" media-type=\"image/png\""), manifest)
        }
        XCTAssertEqual(try member("OEBPS/images/picture-3.jpg", of: made), ExportPictureFixtures.jpeg)
        XCTAssertTrue(manifest.contains("href=\"images/picture-3.jpg\" media-type=\"image/jpeg\""), manifest)
        let text = try XCTUnwrap(EPUBParser.prepareBook(url: made).chapters.first).markdown
        XCTAssertEqual(PictureMarkdown.images(in: text).map(\.alternativeText), ["Floor plan", "Stairs", "Lift", "Floor plan again"])
    }

    /// Use the book reader's sample to exercise a real HEIC without
    /// depending on the device having an HEIC encoder.
    func testHEICBecomesPNG() throws {
        let heic = try Data(contentsOf: copyOfFormatSample("heic/page-one.heic"))
        let source = try makeSource(documents: [("chapter.xhtml", "")], files: [("label.heic", heic)])
        let pictures = try finder(of: source)
        let picture = try XCTUnwrap(pictures.picture(at: place("label.heic")))
        XCTAssertEqual(picture.kind, .png)
        let bytes = try XCTUnwrap(picture.bytes())
        XCTAssertEqual(ExportPictureKind(of: bytes), .png)
        XCTAssertGreaterThan(try PageImageSource(data: bytes).decodedPage(at: 0).image.width, 0)
    }

    /// A remote address and an escaped address are counted, even when
    /// they happen to end like a real file. An address that climbs past
    /// the top folder stays there (EPUB 3.3). An inline picture needs no
    /// archive member. Its payload and a web query stay out of the log.
    func testOnlyPicturesInsideTheBookAreWritten() throws {
        let source = try makeSource(
            documents: [("text/chapter.xhtml", "")], files: [("near.png", ExportPictureFixtures.png)]
        )
        let pictures = try finder(of: source)
        let inline = "data:image/bmp;base64," + ExportPictureFixtures.png.base64EncodedString()
        XCTAssertEqual(pictures.picture(at: place(inline))?.kind, .png)
        for inside in ["../near.png", "../../near.png", "%2e%2e/%2e%2e/near.png"] {
            XCTAssertEqual(pictures.picture(at: place(inside))?.number, 1, inside)
        }
        let reader = try EPUBPictures(url: source.file)
        let text = "![](<//near.png>) ![](<../../near.png>) ![](<../near.png>)"
        let places = reader.pictures(in: [(text, "text/chapter.xhtml")]).places
        XCTAssertEqual(places.count, 1)
        XCTAssertEqual(places.first?.order, 1)
        XCTAssertNil(EPUBPictures.path(ofPictureAt: "//near.png", inDocument: "text/chapter.xhtml"))
        for address in [
            "https://example.org/far.png?query=private", "file:///near.png", "//near.png",
            "data:image/png;base64,AAAA", "  DATA:image/png;base64,private"
        ] {
            XCTAssertNil(pictures.picture(at: place(address)), address)
        }
        let missing = try XCTUnwrap(pictures.missing)
        XCTAssertEqual(names(in: missing)?.count, 5, missing.logDescription)
        XCTAssertFalse(missing.logDescription.contains("private"))
        XCTAssertFalse(missing.logDescription.contains("AAAA"))
    }

    /// Name a file as a listener would read it. A web address with no
    /// path has no file name. Its account details never supply one.
    func testOmissionNamesExcludeAccountsAndDecodeTheLastComponent() throws {
        let source = try makeSource(documents: [("chapter.xhtml", "")], files: [])
        let pictures = try finder(of: source)
        for address in [
            "https://reader:private@example.org", "//reader:private@example.org/",
            "https://reader:private@example.org/signs/arr%C3%AAt%202.png?query=private",
            "stops/a%23b.png#key"
        ] {
            XCTAssertNil(pictures.picture(at: place(address)))
        }
        let missing = try XCTUnwrap(pictures.missing)
        XCTAssertEqual(names(in: missing), [BookExportWording.untitled, BookExportWording.untitled, "arrêt 2.png", "a#b.png"])
        XCTAssertFalse(missing.logDescription.contains("private"))
        XCTAssertFalse(missing.logDescription.contains("example.org"))
    }

    /// Two relationships in one Word part need distinct names.
    func testMissingWordPicturesAreNamedByTheirRelationships() throws {
        let file = try makeDOCXPackage(document: docxDocumentXML(""))
        let pictures = try finder(of: source(.docx, at: file))
        XCTAssertNil(pictures.picture(at: place("word/document.xml#rId7")))
        XCTAssertNil(pictures.picture(at: place("word/document.xml#rId8")))
        XCTAssertEqual(names(in: pictures.missing), ["rId7", "rId8"])
    }

    /// A book's file that is only in the cloud, or goes there as it is read, is never downloaded; one that is no EPUB,
    /// or that is gone, can't be read, unless Remove Download took it away. Every picture is then missing, for one reason.
    func testABooksFileThatCannotBeReadSaysWhy() throws {
        let source = try makeSource(documents: [("one.xhtml", "")], files: [("tide.png", ExportPictureFixtures.png)])
        let file = source.file
        let away = try finder(of: source, access: MaintenanceFileAccess(isDataless: { $0 == file }))
        XCTAssertNil(away.picture(at: place("tide.png")))
        XCTAssertEqual(away.missing, .allInCloud)
        let leaving = try finder(
            of: source, access: MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { $0 == file })
        )
        XCTAssertNil(leaving.picture(at: place("tide.png")))
        XCTAssertEqual(leaving.missing, .allInCloud)

        try Data("no archive".utf8).write(to: file)
        let damaged = try finder(of: source)
        XCTAssertNil(damaged.picture(at: place("tide.png")))
        guard case .allUnreadable(let reason)? = damaged.missing else { return XCTFail("\(String(describing: damaged.missing))") }
        XCTAssertFalse(reason.isEmpty)

        try FileManager.default.removeItem(at: file)
        let gone = try finder(of: source)
        XCTAssertNil(gone.picture(at: place("tide.png")))
        guard case .allUnreadable? = gone.missing else { return XCTFail("\(String(describing: gone.missing))") }
        // The note the sync leaves in the package of a book whose file it can bring back.
        try StoreFetch.write(StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: UUID(), bookID: source.book.id, manifest: "manifest",
            uploaded: nil, files: []
        ), in: XCTUnwrap(source.package))
        let freed = try finder(of: source)
        XCTAssertNil(freed.picture(at: place("tide.png")))
        XCTAssertEqual(freed.missing, .allInCloud)
    }

    /// A picture that was found, and whose book is in the cloud by the time it is written, is not read, let alone
    /// downloaded: it is named with those left out. One that was read again before is not.
    func testAPictureLostBeforeItIsWrittenIsNamed() throws {
        let source = try makeSource(
            documents: [("one.xhtml", "")],
            files: [("tide.png", ExportPictureFixtures.png), ("spray.gif", ExportPictureFixtures.gif)]
        )
        let isAway = OSAllocatedUnfairLock(initialState: false)
        let pictures = try finder(of: source, access: MaintenanceFileAccess(
            isDataless: { _ in false }, refusesRead: { _ in isAway.withLock { $0 } }
        ))
        let spray = try XCTUnwrap(pictures.picture(at: place("spray.gif")))
        let tide = try XCTUnwrap(pictures.picture(at: place("tide.png")))
        XCTAssertEqual(spray.bytes(), ExportPictureFixtures.gif)
        XCTAssertNil(pictures.missing)

        isAway.withLock { $0 = true }

        XCTAssertNil(tide.bytes())
        XCTAssertEqual(names(in: pictures.missing), ["tide.png"])
    }

    /// Stop ends the reading at the next picture, in the middle of a chapter too, and nothing is said to be missing.
    func testNoPictureIsReadOnceTheExportIsStopped() throws {
        let source = try makeSource(
            documents: [("one.xhtml", "")],
            files: [("tide.png", ExportPictureFixtures.png), ("spray.gif", ExportPictureFixtures.gif)]
        )
        let cancellation = BookExportCancellation()
        let pictures = try finder(of: source, cancellation: cancellation)
        XCTAssertNotNil(pictures.picture(at: place("tide.png")))

        cancellation.cancel()

        XCTAssertNil(pictures.picture(at: place("spray.gif")))
        XCTAssertNil(pictures.missing)
    }

    /// If a preview stops while opening an old book, it must not read
    /// that book again for the addresses of its pictures.
    func testCancellingDuringOpenPreventsASecondReadingForNames() throws {
        var fixture = MOBIFixture()
        fixture.html = #"<html><body><p>Before <img recindex="1" alt="Plan"/> after.</p></body></html>"#
        fixture.resources = [Array(ExportPictureFixtures.png)]
        let book = try makePictureBook(holding: writeMOBI(fixture.data()), format: .mobi, suffix: "mobi")
        let saved = Data("Before ![Plan](<>) after.".utf8)
        try SavedFile.write(saved, to: MarkdownCacheService.cacheURL(for: book))
        let file = book.bookFileURL
        let cancellation = BookExportCancellation()
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { url in
            if url == file {
                reads.withLock { $0 += 1 }
                cancellation.cancel()
            }
            return false
        })
        let pictures = try finder(of: XCTUnwrap(BookExportPictureSource(book)), access: access, cancellation: cancellation)
        XCTAssertEqual(pictures.namingPictures(in: saved), saved)
        XCTAssertEqual(reads.withLock { $0 }, 1)
        XCTAssertNil(pictures.missing)
    }

    /// A picture TextMouth found nothing to say of is known by the package's descriptions, so that the export does not
    /// claim words for it.
    func testAPictureNothingWasSaidOfIsKnown() throws {
        let source = try makeSource(
            documents: [("one.xhtml", "")],
            files: [("tide.png", ExportPictureFixtures.png), ("spray.gif", ExportPictureFixtures.gif)]
        )
        let records = [(ExportPictureFixtures.png, ""), (ExportPictureFixtures.gif, "A chart.")].map { bytes, text in
            PictureDescription(
                digest: BookPicture.digest(of: bytes), chapter: 0, order: 0, source: .machine, mark: "Image", text: text,
                language: "en", tier: .facts, engine: "Vision", system: "macOS", createdAt: Date(timeIntervalSince1970: 0)
            )
        }
        try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: records), into: XCTUnwrap(source.package))
        let pictures = try finder(of: source)

        XCTAssertEqual(pictures.picture(at: place("tide.png"))?.isUndescribed, true)
        XCTAssertEqual(pictures.picture(at: place("spray.gif"))?.isUndescribed, false)
    }

    // MARK: - A Book Exported

    /// A book in a package of the test library holding an EPUB of `documents` and `files`, with the text TextMouth reads
    /// from it, as an import leaves it.
    private func makeBook(
        documents: [(path: String, body: String)], files: [(path: String, data: Data)]
    ) throws -> Book {
        let made = try Fixtures.makeEPUB(documents: documents, files: files)
        defer { try? FileManager.default.removeItem(at: made) }
        return try makeBook(.epub, holding: Data(contentsOf: made), named: "Soundings.epub")
    }

    /// A book of `format`, in English, in a package of the test library whose own file, `fileName`, holds `bytes`, with
    /// the text TextMouth reads from it.
    private func makeBook(_ format: BookFormat, holding bytes: Data, named fileName: String) throws -> Book {
        try TextMouthPaths.ensureDirectoryStructure()
        let name = "ExportPictures-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        let file = package.appendingPathComponent(fileName)
        try bytes.write(to: file)
        var book = Book(title: "Soundings", format: format, filePath: file.path, md5Hash: "", tmbDirectoryName: name)
        // The paragraphs of a book that names no language are written with `dir="auto"`; these are plain ones.
        book.epubLanguage = "en"
        XCTAssertTrue(MarkdownCacheService.generateCache(for: book), "the book has no text")
        return book
    }

    /// The file at `path` of the archive at `url`; nil when it holds none.
    private func member(_ path: String, of url: URL) throws -> Data? {
        let archive = try Archive(url: url, accessMode: .read)
        guard let entry = archive.file(at: path) else { return nil }
        return try ArchiveEntryReader.read(entry, in: archive).data
    }

    /// A book exported as an EPUB keeps its pictures: the author's words name one, a picture without words is there
    /// without a name, each file is the book's own bytes, and nothing is said to be missing.
    func testABookExportedAsAnEPUBKeepsItsPictures() throws {
        let book = try makeBook(
            documents: [
                ("text/one.xhtml", "<p><img src=\"../images/tide.png\" alt=\"The low tide\"/></p>"),
                ("text/two.xhtml", "<p>A <img src=\"../images/spray.jpg\" alt=\"\"/> wave.</p>"),
            ],
            files: [("images/tide.png", ExportPictureFixtures.png), ("images/spray.jpg", ExportPictureFixtures.jpeg)]
        )

        let outcome = try exportPictureBook(book, by: EPUBExportWriter())

        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.pictureLosses, [])
        let made = try XCTUnwrap(outcome.exported.first)
        XCTAssertEqual(try member("OEBPS/images/picture-1.png", of: made), ExportPictureFixtures.png)
        XCTAssertEqual(try member("OEBPS/images/picture-2.jpg", of: made), ExportPictureFixtures.jpeg)
        let first = String(decoding: try XCTUnwrap(member("OEBPS/chapter-1.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(first.contains("<img src=\"images/picture-1.png\" alt=\"The low tide\""), first)
        let second = String(decoding: try XCTUnwrap(member("OEBPS/chapter-2.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(second.contains("A <img src=\"images/picture-2.jpg\" alt=\"\""), second)
        XCTAssertEqual(
            BookExportWording.finished(outcome, folderName: "Documents"), "Exported 1 item to Documents.",
            "nothing is missing, so nothing more is said"
        )
    }

    /// A Kindle book in the KF8 format keeps its pictures too, each found by its number; one its file does not hold is
    /// named by that number.
    func testAKindleBookExportedAsAnEPUBKeepsItsPictures() throws {
        var fixture = KF8Fixture(body: """
        <h1>One</h1><p><img alt="The low tide" src="kindle:embed:0002?mime=image/png"/></p><p>Words of part 1.</p>\
        <p><img alt="The pilot" src="kindle:embed:0009?mime=image/jpeg"/></p>
        """)
        fixture.resources = [Array("FONT".utf8), Array(ExportPictureFixtures.png)]
        let book = try makeBook(.mobi, holding: Data(fixture.data()), named: "Soundings.azw3")

        let outcome = try exportPictureBook(book, by: EPUBExportWriter())

        XCTAssertEqual(outcome.failures, [])
        let made = try XCTUnwrap(outcome.exported.first)
        XCTAssertEqual(try member("OEBPS/images/picture-1.png", of: made), ExportPictureFixtures.png)
        let page = String(decoding: try XCTUnwrap(member("OEBPS/chapter-1.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(page.contains("<img src=\"images/picture-1.png\" alt=\"The low tide\""), page)
        XCTAssertTrue(page.contains("<p>The pilot</p>"), page)
        XCTAssertEqual(
            BookExportWording.picturesLeftOut(outcome.pictureLosses),
            ["Left 1 picture out of \(made.lastPathComponent): 0009.jpeg."]
        )
    }

    /// Neither a neighbour of an HTML file nor a web address is in the
    /// book. Only a writer that carries pictures reports the omissions.
    func testAnHTMLPageReportsEachOutsidePicture() throws {
        let page = "<html lang=\"en\"><body><h1>One</h1>%@<p>Words of part 1.</p></body></html>"
        let shown = "<p><img src=\"tide.png\" alt=\"The low tide\"></p><p><img src=\"https://example.com/pilot.png\" alt=\"The pilot\"></p>"
        let pictured = try makeBook(.html, holding: Data(page.replacingOccurrences(of: "%@", with: shown).utf8), named: "Soundings.html")
        let plain = try makeBook(.html, holding: Data(page.replacingOccurrences(of: "%@", with: "").utf8), named: "Soundings.html")

        let outcome = try exportPictureBook(pictured, by: EPUBExportWriter())

        let made = try XCTUnwrap(outcome.exported.first)
        XCTAssertEqual(
            BookExportWording.picturesLeftOut(outcome.pictureLosses),
            ["Left 2 pictures out of \(made.lastPathComponent): tide.png and pilot.png."]
        )
        let chapter = String(decoding: try XCTUnwrap(member("OEBPS/chapter-1.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(chapter.contains("The low tide") && chapter.contains("The pilot"), chapter)
        XCTAssertFalse(chapter.contains("<img"), chapter)
        XCTAssertEqual(try exportPictureBook(plain, by: EPUBExportWriter()).pictureLosses, [])
        XCTAssertEqual(try exportPictureBook(pictured, by: HTMLExportWriter()).pictureLosses, [])

        // The older wording remains for a format without any picture reader.
        let pictures = try finder(of: source(.txt, at: pictured.bookFileURL))
        XCTAssertNil(pictures.missing)
        XCTAssertNil(pictures.picture(at: place("")))
        XCTAssertEqual(pictures.missing, .allOfTheirKind)
    }

    /// A MOBI 6 reading text can name one record with different amounts of
    /// padding. Keep the two descriptions, write the picture only once and
    /// leave a missing record's description in the same paragraph.
    func testAnOlderKindleBookKeepsItsPictures() throws {
        var fixture = MOBIFixture()
        fixture.html = """
        <html><body><p>Before <img recindex="1" alt="North entrance"/> after.</p>
        <p><img recindex="00001" alt="Entrance again"/></p><p><img recindex="2" alt="Lift"/></p></body></html>
        """
        fixture.resources = [Array(ExportPictureFixtures.png)]
        let book = try makeBook(.mobi, holding: Data(fixture.data()), named: "Stops.mobi")
        let outcome = try exportPictureBook(book, by: EPUBExportWriter())
        XCTAssertEqual(outcome.failures, [])
        let made = try XCTUnwrap(outcome.exported.first)
        XCTAssertEqual(try member("OEBPS/images/picture-1.png", of: made), ExportPictureFixtures.png)
        XCTAssertNil(try member("OEBPS/images/picture-2.png", of: made))
        let read = try EPUBParser.prepareBook(url: made)
        let text = read.chapters.map(\.markdown).joined(separator: "\n")
        let pictures = PictureMarkdown.images(in: text)
        XCTAssertEqual(pictures.map(\.alternativeText), ["North entrance", "Entrance again"], text)
        XCTAssertEqual(pictures.map(\.destination), Array(repeating: "images/picture-1.png", count: 2))
        XCTAssertTrue(text.contains("Lift"), text)
        XCTAssertEqual(names(in: outcome.pictureLosses.first?.missing)?.count, 1)
    }

    /// An unstamped MOBI reading from before the record numbers were
    /// written has places and words but empty addresses. Restore only
    /// the addresses in the exported file.
    func testAnEarlierKindleTextCanRecoverItsRecordNumbers() throws {
        var fixture = MOBIFixture()
        fixture.html = #"<html><body><p>Before <img recindex="1" alt="Platform plan"/> after.</p></body></html>"#
        fixture.resources = [Array(ExportPictureFixtures.png)]
        let file = try writeMOBI(fixture.data())
        let book = try makePictureBook(holding: file, format: .mobi, suffix: "mobi")
        let cache = MarkdownCacheService.cacheURL(for: book)
        let saved = Data("Before ![Platform plan](<>) after.".utf8)
        try SavedFile.write(saved, to: cache)
        let result = try exportPictureBook(book, by: EPUBExportWriter())
        let made = try XCTUnwrap(result.exported.first)
        XCTAssertEqual(result.pictureLosses, [])
        XCTAssertEqual(try member("OEBPS/images/picture-1.png", of: made), ExportPictureFixtures.png)
        let markup = String(decoding: try XCTUnwrap(member("OEBPS/chapter-1.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(markup.contains(#"Before <img src="images/picture-1.png" alt="Platform plan""#), markup)
        XCTAssertEqual(try Data(contentsOf: cache), saved)
    }

    /// A saved reading with complete picture names can go directly to
    /// the walk. Detect even an attempt to open the original for names.
    func testCurrentPictureNamesNeedNoSecondExtraction() throws {
        let package = try makeSandboxDirectory("NamedPictures")
        let file = package.appendingPathComponent("Timetable")
        let cache = package.appendingPathComponent("content.md")
        try Data("Original".utf8).write(to: file)
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { url in
            if url == file { reads.withLock { $0 += 1 } }
            return true
        })
        let samples: [(BookFormat, String)] = [
            (.docx, "word/footnotes.xml#rId4"), (.doc, "inline720"), (.wordml, "wordml://map.png"),
            (.rtf, "pict123"), (.rtfd, "map.png"), (.odt, "Pictures/map.png"), (.slides, "ppt/media/map.png"),
            (.iworkPages, "data1"), (.iworkKeynote, "data2"), (.iworkNumbers, "data3"), (.kfx, "kfx:map"),
        ]
        for (format, name) in samples {
            let saved = Data("Connections. ![街道](<\(name)>)".utf8)
            try saved.write(to: cache)
            var book = source(format, at: file).book
            book.textCacheFingerprint = try TextCacheFingerprint(
                source: XCTUnwrap(FileFingerprint(of: file, hasher: .md5)),
                cache: XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
            )
            let pictures = try finder(of: BookExportPictureSource(book: book, package: package), access: access)
            XCTAssertEqual(pictures.namingPictures(in: saved), saved, format.rawValue)
            XCTAssertEqual(reads.withLock { $0 }, 0, format.rawValue)
        }
    }

    /// A reading without a fingerprint may be from another edition. It
    /// takes no address from the same caption beside different words.
    func testAnEarlierReadingCannotBorrowAPictureByCaptionAlone() throws {
        var fixture = MOBIFixture()
        fixture.html = #"<html><body><p>Bus <img recindex="1" alt="Plan"/> at the station.</p></body></html>"#
        fixture.resources = [Array(ExportPictureFixtures.png)]
        let book = try makePictureBook(holding: writeMOBI(fixture.data()), format: .mobi, suffix: "mobi")
        let saved = Data("Tram ![Plan](<>) on the quay.".utf8)
        let cache = MarkdownCacheService.cacheURL(for: book)
        try SavedFile.write(saved, to: cache)
        let outcome = try exportPictureBook(book, by: EPUBExportWriter())
        XCTAssertEqual(outcome.pictureLosses.map(\.count), [1])
        let made = try XCTUnwrap(outcome.exported.first)
        let page = String(decoding: try XCTUnwrap(member("OEBPS/chapter-1.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(page.contains("Tram Plan on the quay."), page)
        XCTAssertFalse(page.contains("<img"), page)
        XCTAssertEqual(try Data(contentsOf: cache), saved)
    }

    /// An empty address invites recovery. A different record number
    /// beside it warns that even matching words name another picture.
    func testMissingAddressCannotReplaceAnExplicitRecordNumber() throws {
        var fixture = MOBIFixture()
        fixture.html = #"<html><body><p><img recindex="1" alt="Plan"/> <img recindex="2" alt="Key"/></p></body></html>"#
        fixture.resources = [Array(ExportPictureFixtures.png)]
        let book = try makePictureBook(holding: writeMOBI(fixture.data()), format: .mobi, suffix: "mobi")
        let cache = MarkdownCacheService.cacheURL(for: book)
        let saved = Data("![Plan](<recindex:9>) ![Key](<>)".utf8)
        try SavedFile.write(saved, to: cache)
        let result = try exportPictureBook(book, by: EPUBExportWriter())
        XCTAssertEqual(result.pictureLosses.map(\.count), [2])
        let made = try XCTUnwrap(result.exported.first)
        XCTAssertNil(try member("OEBPS/images/picture-1.png", of: made))
        XCTAssertEqual(try Data(contentsOf: cache), saved)
    }

    /// A different link can have exactly the same spoken words. Recovering
    /// a missing picture must not change the destination of that link.
    func testRecoveringAPictureCannotReplaceALinkInAnEarlierReading() throws {
        let file = try makeSandboxDirectory("OldReading").appendingPathComponent("Routes.html")
        let html = """
            <html><body><p><img src="data:image/png;base64,\(ExportPictureFixtures.png.base64EncodedString())"/></p>
            <p><a href="https://example.org/bus">More</a></p></body></html>
            """
        try Data(html.utf8).write(to: file)
        let book = try makePictureBook(holding: file, format: .html, suffix: "html")
        let cache = MarkdownCacheService.cacheURL(for: book)
        let saved = Data("[More](<https://example.org/tram>)".utf8)
        try SavedFile.write(saved, to: cache)
        let outcome = try exportPictureBook(book, by: EPUBExportWriter())
        XCTAssertEqual(outcome.pictureLosses, [])
        let made = try XCTUnwrap(outcome.exported.first)
        let page = String(decoding: try XCTUnwrap(member("OEBPS/chapter-1.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(page.contains("https://example.org/tram"), page)
        XCTAssertFalse(page.contains("https://example.org/bus"), page)
        XCTAssertFalse(page.contains("<img"), page)
        XCTAssertEqual(try Data(contentsOf: cache), saved)
    }

    /// Earlier text may lack the literal writer's escapes. A heading,
    /// a caption and even an identical number of images are significant.
    func testRecoveringExtraPicturesRequiresTheSameMarkup() {
        let named = "![](<kfx:1>)\n\n台北\\. ![路線](<kfx:2>)"
        /// Try the same book against each of its possible earlier readings.
        func matches(_ reading: String) -> Bool {
            PictureMarkdown.sameMarkup(addingPicturesTo: reading, from: named, format: .kfx)
        }
        XCTAssertTrue(matches("台北. 路線"))
        XCTAssertTrue(matches("台北\\. ![路線](<>)"))
        XCTAssertTrue(matches("台北\\. ![路線](<kfx:2>)"))
        XCTAssertFalse(matches("台北\\. ![路線](<kfx:9>)"))
        XCTAssertFalse(matches("# 台北\\. 路線"))
        XCTAssertFalse(matches("台北\\. 時間"))
        XCTAssertFalse(matches(named))
        XCTAssertFalse(PictureMarkdown.sameMarkup(addingPicturesTo: "", from: "", format: .kfx))
    }

    /// Only a short name of the right format may gain a part or offset.
    func testQualifyingOldAddressesPreservesThePicture() {
        /// Try an earlier and a current address beside the same words.
        func recovers(_ format: BookFormat, _ old: String, _ new: String) -> Bool {
            let named = "![Plan](<\(new)>)"
            return PictureMarkdown.restoringAddresses(in: "![Plan](<\(old)>)", from: named, format: format) == named
        }
        XCTAssertTrue(recovers(.docx, "rId7", "word/footnotes.xml#rId7"))
        XCTAssertFalse(recovers(.docx, "rId7", "word/footnotes.xml#rId9"))
        XCTAssertFalse(recovers(.docx, "word/document.xml#rId7", "word/footnotes.xml#rId7"))
        XCTAssertTrue(recovers(.rtf, "-10", "pict501"))
        XCTAssertFalse(recovers(.rtfd, "Map.png", "pict501"))
        XCTAssertTrue(recovers(.doc, "a-b-c-d-e-f-1-2-3-4-5-6-7-8-9-0", "inline3717"))
        XCTAssertFalse(recovers(.doc, "blip9", "inline3717"))
        XCTAssertTrue(recovers(.daisy, "../images/路線.png", "/images/%E8%B7%AF%E7%B7%9A.png"))
        XCTAssertFalse(recovers(.daisy, "Plan.png", "/images/Key.png"))
        XCTAssertFalse(recovers(.daisy, "/east/Plan.png", "/west/Plan.png"))
        XCTAssertFalse(recovers(.mobi, "recindex:9", "recindex:1"))
    }

    /// The description Describe Pictures wrote is the picture's name in the exported book, as TextMouth reads it.
    func testADescriptionIsThePicturesName() throws {
        let book = try makeBook(
            documents: [("one.xhtml", "<p><img src=\"tide.png\"/></p>")], files: [("tide.png", ExportPictureFixtures.png)]
        )
        let description = PictureDescription(
            digest: BookPicture.digest(of: ExportPictureFixtures.png), chapter: 0, order: 0, source: .machine,
            mark: "Image, described by the computer:", text: "A chart.", language: "en", tier: .facts, engine: "Vision",
            system: "macOS", createdAt: Date(timeIntervalSince1970: 0)
        )
        try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [description]), into: book.tmbDirectory)
        XCTAssertTrue(MarkdownCacheService.generateCache(for: book))

        let made = try XCTUnwrap(exportPictureBook(book, by: EPUBExportWriter()).exported.first)

        let page = String(decoding: try XCTUnwrap(member("OEBPS/chapter-1.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(page.contains("alt=\"Image, described by the computer: A chart.\""), page)
        XCTAssertFalse(page.contains("<!--"), "the text's own marks are left out: \(page)")
    }

    /// The author named the first copy of a map. The listener corrected
    /// the second one. Both names must stay where they were, including
    /// in the structure a screen reader uses to navigate the PDF.
    func testARepeatedMapKeepsTheAuthorsWordsAndTheListenersCorrection() throws {
        let map = try DrawnPictures.plainPNG(width: 240, height: 120)
        let source = "data:image/png;base64," + map.base64EncodedString()
        let html = """
            <html><body><p>Timetable</p><p><img src="\(source)" alt="Station entrances"/></p>
            <p>Step-free access</p><p><img src="\(source)"/></p>
            <p><img src="missing.png" alt="Ticket office"/></p></body></html>
            """
        let book = try makeBook(.html, holding: Data(html.utf8), named: "Stations.html")
        let description = PictureDescription(
            digest: BookPicture.digest(of: map), chapter: 0, order: 1, source: .edited,
            mark: "", text: "Lift beside platform three", language: "en", tier: .facts, engine: "Vision",
            system: "macOS", createdAt: Date(timeIntervalSince1970: 0), editedAt: Date(timeIntervalSince1970: 1)
        )
        try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [description]), into: book.tmbDirectory)
        XCTAssertTrue(MarkdownCacheService.generateCache(for: book))
        let captions = ["Station entrances", description.text]

        let epub = try exportPictureBook(book, by: EPUBExportWriter())
        XCTAssertEqual(epub.pictureLosses.map(\.count), [1])
        let made = try XCTUnwrap(epub.exported.first)
        let text = try XCTUnwrap(EPUBParser.prepareBook(url: made).chapters.first).markdown
        let images = PictureMarkdown.images(in: text)
        XCTAssertEqual(images.map(\.alternativeText), captions)
        XCTAssertEqual(Set(images.map(\.destination)).count, 1)
        XCTAssertTrue(text.contains("Ticket office"), text)
        XCTAssertEqual(try member("OEBPS/images/picture-1.png", of: made), map)
        XCTAssertNil(try member("OEBPS/images/picture-2.png", of: made))

        let printed = try exportPictureBook(book, by: PDFExportWriter())
        XCTAssertEqual(printed.pictureLosses.map(\.count), [1])
        let pdf = try PDFStructureReader(contentsOf: XCTUnwrap(printed.exported.first))
        XCTAssertEqual(pdf.problems, [])
        XCTAssertEqual(pdf.document.all.filter { $0.role == "Figure" }.compactMap(\.alternativeText), captions)
        XCTAssertTrue(pdf.document.text.contains("Ticket office"), pdf.document.text)
    }

    /// A picture that can't be kept leaves its alternative text as text, and the export's report names it. The dialog
    /// then stays, so the words can be read again.
    func testAPictureLeftOutLeavesItsWordsAndIsInTheReport() throws {
        let book = try makeBook(
            documents: [("one.xhtml", """
            <p><img src="tide.png" alt="The low tide"/></p><p><img src="plan.tif" alt="The harbour plan"/></p>\
            <p><img src="gone.png" alt="The pilot"/></p>
            """)],
            files: [("tide.png", ExportPictureFixtures.png), ("plan.tif", Fixtures.tiff)]
        )

        let outcome = try exportPictureBook(book, by: EPUBExportWriter())

        XCTAssertEqual(outcome.failures, [])
        let made = try XCTUnwrap(outcome.exported.first)
        let page = String(decoding: try XCTUnwrap(member("OEBPS/chapter-1.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(page.contains("<p>The harbour plan</p>"), page)
        XCTAssertTrue(page.contains("<p>The pilot</p>"), page)
        XCTAssertEqual(page.components(separatedBy: "<img").count - 1, 1)
        XCTAssertEqual(
            BookExportWording.finished(outcome, folderName: "Documents"),
            "Exported 1 item to Documents. Left 2 pictures out of \(made.lastPathComponent): plan.tif and gone.png."
        )
        XCTAssertFalse(BookExportModel.didEverything(outcome))
    }

    /// A picture that can't be read a second time, to be written, never stops the export: the book and its other picture
    /// are there, the lost one's words are text, and the report names it.
    func testAPictureLostDuringTheExportIsInTheReport() throws {
        let book = try makeBook(
            documents: [("one.xhtml", """
            <p><img src="tide.png" alt="The low tide"/></p><p><img src="spray.gif" alt="The spray"/></p>
            """)],
            files: [("tide.png", ExportPictureFixtures.png), ("spray.gif", ExportPictureFixtures.gif)]
        )
        // The export reads the book's file to open it, for each picture as it walks the text, and for each again as it
        // writes: the fourth reading, the first picture's second, is refused.
        let file = book.bookFileURL
        let readings = OSAllocatedUnfairLock(initialState: 0)
        let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { url in
            guard url == file else { return false }
            return readings.withLock { count in
                count += 1
                return count == 4
            }
        })

        let outcome = try exportPictureBook(book, by: EPUBExportWriter(), access: access)

        XCTAssertEqual(outcome.failures, [])
        let made = try XCTUnwrap(outcome.exported.first)
        let page = String(decoding: try XCTUnwrap(member("OEBPS/chapter-1.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(page.contains("<p>The low tide</p>"), page)
        XCTAssertTrue(page.contains("<img src=\"images/picture-2.gif\" alt=\"The spray\""), page)
        XCTAssertEqual(try member("OEBPS/images/picture-2.gif", of: made), ExportPictureFixtures.gif)
        XCTAssertEqual(
            BookExportWording.picturesLeftOut(outcome.pictureLosses), ["Left 1 picture out of \(made.lastPathComponent): tide.png."]
        )
    }

    /// An ordinary reading also belongs to a particular edition. A new
    /// drawing with the old name must never take the old caption.
    func testAReplacementEditionCannotSupplyPicturesToAnUneditedReading() throws {
        var book = try makeBook(
            documents: [("one.xhtml", #"<p><img src="plan.png" alt="Entrée sud"/></p>"#)],
            files: [("plan.png", ExportPictureFixtures.png)]
        )
        let cache = MarkdownCacheService.cacheURL(for: book)
        let saved = try Data(contentsOf: cache)
        book.textCacheFingerprint = try TextCacheFingerprint(
            source: XCTUnwrap(FileFingerprint(of: book.bookFileURL, hasher: .md5)),
            cache: XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
        )
        XCTAssertNil(book.editedText)
        let replacement = try Fixtures.makeEPUB(
            documents: [("one.xhtml", #"<p>New route</p><p><img src="plan.png" alt="North entrance"/></p>"#)],
            files: [("plan.png", ExportPictureFixtures.jpeg)]
        )
        defer { try? FileManager.default.removeItem(at: replacement) }
        try Data(contentsOf: replacement).write(to: book.bookFileURL, options: .atomic)

        let preview = BookExportService.pictureLosses(
            in: [BookExportService.offer(for: book)],
            convertingWith: TextExportConversion(EPUBExportWriter(), options: NoTextExportOptions()),
            destination: try makeSandboxDirectory("ChangedBook"), access: .live, memoryGuard: nil,
            cancellation: BookExportCancellation()
        )
        let outcome = try exportPictureBook(book, by: EPUBExportWriter())
        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.pictureLosses, preview)
        XCTAssertEqual(outcome.pictureLosses.map(\.count), [1])
        let made = try XCTUnwrap(outcome.exported.first)
        let page = String(decoding: try XCTUnwrap(member("OEBPS/chapter-1.xhtml", of: made)), as: UTF8.self)
        XCTAssertTrue(page.contains("Entrée sud"), page)
        XCTAssertFalse(page.contains("<img"), page)
        XCTAssertNil(try member("OEBPS/images/picture-1.jpg", of: made))
        XCTAssertEqual(try Data(contentsOf: cache), saved)
    }

    /// A book whose own file is only in the cloud is exported from its text, with its pictures' words, and the report
    /// says why it has none.
    func testABookWhoseFileIsInTheCloudIsExportedWithoutPictures() throws {
        let book = try makeBook(
            documents: [("one.xhtml", "<p><img src=\"tide.png\" alt=\"The low tide\"/></p>")],
            files: [("tide.png", ExportPictureFixtures.png)]
        )
        let file = book.bookFileURL

        let outcome = try exportPictureBook(book, by: EPUBExportWriter(), access: MaintenanceFileAccess(isDataless: { $0 == file }))

        XCTAssertEqual(outcome.booksInCloud, [], "the text itself is here")
        let made = try XCTUnwrap(outcome.exported.first)
        XCTAssertNil(try member("OEBPS/images/picture-1.png", of: made))
        XCTAssertEqual(
            BookExportWording.picturesLeftOut(outcome.pictureLosses),
            ["Left the pictures out of \(made.lastPathComponent): the book's own file isn't downloaded."]
        )
    }

    /// HTML, Markdown and Word keep the words alone. A book without
    /// pictures never has its EPUB file opened, even for an EPUB.
    func testTheBooksFileIsOpenedOnlyForAPictureToKeep() throws {
        let pictured = try makeBook(
            documents: [("one.xhtml", "<p><img src=\"tide.png\" alt=\"The low tide\"/></p>")],
            files: [("tide.png", ExportPictureFixtures.png)]
        )
        let plain = try makeBook(documents: [("one.xhtml", "<p>No picture.</p>")], files: [])
        // Reading either book's own file is refused, so an export that opened it would say so.
        let files = [pictured.bookFileURL, plain.bookFileURL]
        let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { files.contains($0) })

        let page = try exportPictureBook(pictured, by: HTMLExportWriter(), access: access)
        XCTAssertEqual(page.pictureLosses, [])
        let html = try String(contentsOf: XCTUnwrap(page.exported.first), encoding: .utf8)
        XCTAssertTrue(html.contains("The low tide"))
        XCTAssertFalse(html.contains("<img"))
        let markdown = try exportPictureBook(pictured, by: MarkdownExportWriter(), access: access)
        XCTAssertEqual(markdown.pictureLosses, [])
        let words = try String(contentsOf: XCTUnwrap(markdown.exported.first), encoding: .utf8)
        XCTAssertTrue(words.contains("The low tide"))
        XCTAssertFalse(words.contains("tide.png"))
        let word = try exportPictureBook(pictured, by: DOCXExportWriter(), access: access)
        XCTAssertEqual(word.pictureLosses, [])
        let document = try XCTUnwrap(member("word/document.xml", of: XCTUnwrap(word.exported.first)))
        XCTAssertTrue(String(decoding: document, as: UTF8.self).contains("The low tide"))
        XCTAssertEqual(try exportPictureBook(plain, by: EPUBExportWriter(), access: access).pictureLosses, [])
        XCTAssertEqual(try exportPictureBook(pictured, by: EPUBExportWriter(), access: access).pictureLosses.map(\.missing), [.allInCloud])
    }

    // MARK: - The Report's Words

    /// Hold the preview's first read until the export has finished. No
    /// warning from that cancelled check may arrive after the summary.
    func testExportCanFinishWhileThePictureCheckIsWaitingForItsText() async throws {
        let book = try makeBook(documents: [("one.xhtml", #"<p><img src="lost.png" alt="Ticket desk"/></p>"#)], files: [])
        let cache = MarkdownCacheService.cacheURL(for: book)
        let file = book.bookFileURL
        let reads = OSAllocatedUnfairLock(initialState: (text: 0, source: 0, timedOut: false))
        let release = DispatchSemaphore(value: 0)
        let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { url in
            if url == file { reads.withLock { $0.source += 1 } }
            guard url == cache else { return false }
            let first = reads.withLock { counts in
                counts.text += 1
                return counts.text == 1
            }
            if first, release.wait(timeout: .now() + 20) == .timedOut {
                reads.withLock { $0.timedOut = true }
            }
            return false
        })
        let model = BookExportModel(books: [book], destination: try makeSandboxDirectory("WaitingPreview"), access: access)
        let announcements = AnnouncementCapture()
        defer { release.signal(); model.screenClosed(); announcements.stop() }
        await model.load()
        model.checked = [.markdown]
        model.setConversionID("epub", for: .markdown)
        let waiting = await eventually { reads.withLock { $0.text == 1 } }
        XCTAssertTrue(waiting)
        XCTAssertTrue(model.canExport)
        XCTAssertNil(model.notice)
        XCTAssertTrue(announcements.messages.isEmpty)

        let exported = await model.export()
        XCTAssertFalse(reads.withLock { $0.timedOut })
        XCTAssertEqual(exported?.pictureLosses.map(\.count), [1])
        XCTAssertTrue(model.summary?.contains("lost.png") == true)
        release.signal()
        let idle = await eventually { !BookExportModel.booksBeingExported.contains(book.id) }
        XCTAssertTrue(idle)
        XCTAssertEqual(reads.withLock { $0.source }, 1, "Only the export should have reached the original.")
        XCTAssertEqual(announcements.messages, [try XCTUnwrap(model.finishedWords)])
    }

    /// Spend the entire preview budget during one picture read. The
    /// earlier omission must not be announced as the whole result, nor
    /// should another picture or book be read until Export is pressed.
    func testExpiredPictureCheckDiscardsPartialResultsAndLeavesExportAlone() async throws {
        let first = try makeBook(documents: [("one.xhtml", """
            <p><img src="absent.png" alt="First"/></p><p><img src="plan.png" alt="Plan"/></p>
            <p><img src="key.gif" alt="Key"/></p>
            """)], files: [("plan.png", ExportPictureFixtures.png), ("key.gif", ExportPictureFixtures.gif)])
        let second = try makeBook(documents: [("two.xhtml", #"<p><img src="gone.png" alt="Second"/></p>"#)], files: [])
        let start = ContinuousClock.now
        let firstFile = first.bookFileURL
        let secondText = MarkdownCacheService.cacheURL(for: second)
        let reads = OSAllocatedUnfairLock(initialState: (firstFile: 0, secondText: 0))
        let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { url in
            reads.withLock {
                if url == firstFile { $0.firstFile += 1 }
                if url == secondText { $0.secondText += 1 }
            }
            return false
        })
        let model = BookExportModel(
            books: [first, second], destination: try makeSandboxDirectory("ShortPreview"), access: access,
            pictureCheckLimit: .seconds(2), pictureCheckNow: {
                // Opening the EPUB takes one read. The first file in it
                // uses up the time, without any delay in the test.
                reads.withLock { $0.firstFile < 2 ? start : start + .seconds(2) }
            }
        )
        let announcements = AnnouncementCapture()
        defer { model.screenClosed(); announcements.stop() }
        await model.load()
        model.checked = [.markdown]
        model.setConversionID("epub", for: .markdown)
        let done = await eventually {
            reads.withLock { $0.firstFile >= 2 } && !BookExportModel.booksBeingExported.contains(first.id)
        }
        XCTAssertTrue(done)
        XCTAssertEqual(reads.withLock { $0.firstFile }, 2)
        XCTAssertEqual(reads.withLock { $0.secondText }, 0)
        XCTAssertNil(model.notice)
        XCTAssertTrue(announcements.messages.isEmpty)
        XCTAssertTrue(model.canExport)

        let exported = await model.export()
        let outcome = try XCTUnwrap(exported)
        XCTAssertEqual(outcome.exported.count, 2)
        XCTAssertEqual(outcome.pictureLosses.flatMap { names(in: $0.missing) ?? [] }, ["absent.png", "gone.png"])
        XCTAssertTrue(model.summary?.contains("absent.png") == true)
        XCTAssertTrue(model.summary?.contains("gone.png") == true)
        XCTAssertEqual(announcements.messages, [try XCTUnwrap(model.finishedWords)])
    }

    /// The two apps use this same sheet model. No destination file
    /// exists when the first warning is spoken. The final report is
    /// from the actual write, including anything lost in the meantime.
    func testSheetReportsMissingPicturesBeforeAndAfterExport() async throws {
        let html = """
            <html><body><h1>Stations</h1><p><img src="absent.png" alt="Route map"/></p>
            <p><img src="absent.png" alt="Return route"/></p>
            <p><img src="data:image/png;base64,\(ExportPictureFixtures.png.base64EncodedString())"/></p></body></html>
            """
        let book = try makeBook(.html, holding: Data(html.utf8), named: "Stations.html")
        let target = try makeSandboxDirectory("ExportCheck")
        let model = BookExportModel(books: [book], destination: target)
        let announcements = AnnouncementCapture()
        defer { model.screenClosed(); announcements.stop() }
        await model.load()
        model.checked = [.markdown]
        XCTAssertNil(model.notice)
        model.setConversionID("epub", for: .markdown)
        XCTAssertTrue(model.canExport)
        XCTAssertNil(model.notice)
        let ready = await eventually(timeout: 10) { model.notice != nil }
        XCTAssertTrue(ready)
        let warning = try XCTUnwrap(model.notice)
        XCTAssertTrue(warning.contains("Left 1 picture out of") && warning.contains("absent.png"), warning)
        XCTAssertEqual(announcements.messages, [warning])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])

        let exported = await model.export()
        let outcome = try XCTUnwrap(exported)
        XCTAssertEqual(outcome.pictureLosses.first?.count, 1)
        XCTAssertEqual(BookExportWording.picturesLeftOut(outcome.pictureLosses), [warning])
        XCTAssertTrue(model.summary?.contains(warning) == true)
        XCTAssertEqual(announcements.messages.last, model.finishedWords)
        XCTAssertNil(model.notice, "The notice must not repeat the summary.")
        XCTAssertFalse(BookExportModel.booksBeingExported.contains(book.id))
    }

    /// Changing format, unchecking the kind and closing the sheet each
    /// cancel a pending warning. The PDF choice uses the same check as EPUB.
    func testOnlyTheCurrentPictureChoiceCanGiveANotice() async throws {
        let book = try makeBook(documents: [("one.xhtml", "<p><img src=\"gone.png\"/></p>")], files: [])
        let target = try makeSandboxDirectory("ExportChoices")
        let model = BookExportModel(books: [book], destination: target)
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await model.load()
        model.checked = [.markdown]
        model.setConversionID("epub", for: .markdown)
        model.setConversionID("html", for: .markdown)
        XCTAssertTrue(model.canExport)
        XCTAssertNil(model.notice)
        model.setConversionID("pdf", for: .markdown)
        model.setChecked(false, for: .markdown)
        XCTAssertNil(model.notice)
        model.setChecked(true, for: .markdown)
        let ready = await eventually(timeout: 10) { model.notice != nil }
        XCTAssertTrue(ready)
        let warning = try XCTUnwrap(model.notice)
        XCTAssertTrue(warning.contains(".pdf") && warning.contains("gone.png"), warning)
        XCTAssertEqual(announcements.messages, [warning])
        model.setConversionID("epub", for: .markdown)
        model.screenClosed()
        await Task.yield()
        XCTAssertEqual(announcements.messages, [warning])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }

    /// A local reading can name several pictures in a cloud original.
    /// Neither the preview nor the writer may even attempt a read of it.
    func testCloudPictureCheckCountsDistinctReferencesWithoutDownloading() async throws {
        let book = try makeBook(documents: [("one.xhtml", """
            <p><img src="a.png" alt="First"/><img src="b.png" alt="Second"/><img src="a.png" alt="Again"/></p>
            """)], files: [])
        let original = book.bookFileURL
        let attempts = OSAllocatedUnfairLock(initialState: 0)
        let access = MaintenanceFileAccess(isDataless: { $0 == original }, refusesRead: { url in
            if url == original { attempts.withLock { $0 += 1 } }
            return url == original
        })
        let model = BookExportModel(books: [book], destination: try makeSandboxDirectory("CloudPictures"), access: access)
        let announcements = AnnouncementCapture()
        defer { model.screenClosed(); announcements.stop() }
        await model.load()
        model.checked = [.markdown]
        model.setConversionID("epub", for: .markdown)
        let ready = await eventually(timeout: 10) { !announcements.messages.isEmpty }
        XCTAssertTrue(ready)
        let warning = try XCTUnwrap(announcements.messages.first)
        XCTAssertTrue(model.notice?.contains(warning) == true)
        let exported = await model.export()
        let outcome = try XCTUnwrap(exported)
        XCTAssertEqual(outcome.pictureLosses.map(\.missing), [.allInCloud])
        XCTAssertEqual(outcome.pictureLosses.first?.count, 2)
        XCTAssertTrue(outcome.pictureLosses.first?.logDescription.contains("2 picture(s)") == true)
        XCTAssertEqual(BookExportWording.picturesLeftOut(outcome.pictureLosses), [warning])
        XCTAssertEqual(attempts.withLock { $0 }, 0)
    }

    /// One file's pictures are named, three at most and the rest counted; past three files, the files are named instead.
    func testTheReportNamesAFewAndCountsTheRest() {
        func loss(_ file: String, _ names: [String]) -> BookExportPictureLoss {
            BookExportPictureLoss(
                fileName: file, missing: .pictures(names.map { BookExportPictureLoss.Picture(name: $0, logReason: "torn") })
            )
        }
        XCTAssertEqual(BookExportWording.picturesLeftOut([]), [])
        XCTAssertEqual(
            BookExportWording.picturesLeftOut([
                loss("A.epub", ["map.tif"]),
                loss("B.epub", ["a.png", "b.png", "c.png", "d.png", "e.png"]),
                BookExportPictureLoss(fileName: "C.epub", missing: .allUnreadable(logReason: "torn")),
            ]),
            [
                "Left 1 picture out of A.epub: map.tif.",
                "Left 5 pictures out of B.epub: a.png, b.png, c.png, and 2 more.",
                "Left the pictures out of C.epub: the book's own file couldn't be read.",
            ]
        )
        XCTAssertEqual(
            BookExportWording.picturesLeftOut(["A.epub", "B.epub", "C.epub", "D.epub"].map { loss($0, ["map.tif"]) }),
            ["Left pictures out of A.epub, B.epub, C.epub, and 1 more."]
        )
        let many = loss("A.epub", (1...12).map { "\($0).tif" }).missing.logDescription
        XCTAssertTrue(many.hasSuffix("10.tif (torn), and 2 more"), many)
    }

    /// The report says what was exported first, then the pictures left out, and an export that left one out did not do
    /// everything asked: the dialog stays, so the words can be read again.
    func testTheReportSaysWhatWasExportedFirst() {
        var outcome = BookExportOutcome(destination: URL(fileURLWithPath: "/Users/reader/Exports"))
        outcome.exported = [URL(fileURLWithPath: "/Users/reader/Exports/A.epub")]
        XCTAssertTrue(BookExportModel.didEverything(outcome))

        outcome.pictureLosses = [BookExportPictureLoss(fileName: "A.epub", missing: .allInCloud)]
        XCTAssertEqual(
            BookExportWording.finished(outcome, folderName: "Exports"),
            "Exported 1 item to Exports. Left the pictures out of A.epub: the book's own file isn't downloaded."
        )
        XCTAssertFalse(BookExportModel.didEverything(outcome))
    }
}
