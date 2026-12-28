import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// What an unpacked book is (FR79): the folder an EPUB, a Word, PowerPoint,
/// or Excel file, or an OpenDocument file unzips to, told by its marker
/// files and never by its name (`PublicationFolder`), how
/// `BookFormat.detect(from:)` answers for such a folder, and how the folder
/// is packed into its single file.
final class PublicationFolderTests: XCTestCase {
    private typealias Fixtures = PublicationFolderFixtures

    /// Where this test's folders are written, outside the library.
    private var sources: URL!

    override func setUpWithError() throws {
        sources = try makeSandboxDirectory("publication-folders")
    }

    /// Writes `files` into a folder named `name` in this test's sources.
    @discardableResult
    private func writeFolder(_ files: [String: String], named name: String = "Tidal Almanac") throws -> URL {
        try DAISYPackageFixtures.writeFolder(files, named: name, in: sources)
    }

    // MARK: - The Old Mistake

    /// An unzipped EPUB whose package document sits at its top is an EPUB.
    /// It was taken for a DAISY 3 book, since a package document is a DAISY
    /// book's entry file (`DAISYParser.isDAISYDirectory`), and so imported
    /// as one and read by the wrong reader.
    func testAnEPUBFolderWithItsPackageDocumentAtTheTopIsNotADAISYBook() throws {
        let folder = try writeFolder(Fixtures.epub(packageAtTop: true))

        XCTAssertEqual(BookFormat.detect(from: folder), .epub)
    }

    // MARK: - Telling the Kind

    /// Each kind of unpacked book is told by its marker files, with the
    /// format and the extension it packs into.
    func testEachKindOfUnpackedBookIsToldByItsMarkerFiles() throws {
        let slide = Fixtures.officeDocument(
            mainPart: "ppt/presentation.xml", mainType: "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml",
            content: "<p:presentation xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"/>"
        )
        let sheet = Fixtures.officeDocument(
            mainPart: "xl/workbook.xml", mainType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml",
            content: "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"/>"
        )
        let odf = "application/vnd.oasis.opendocument."
        let cases: [(String, [String: String], PublicationFolder.Kind, BookFormat, String)] = [
            ("an EPUB by its container", Fixtures.epub(), .epub, .epub, "epub"),
            ("an EPUB by its mimetype alone", ["mimetype": "application/epub+zip\n"], .epub, .epub, "epub"),
            ("an EPUB by its container alone", Fixtures.epub().filter { $0.key != "mimetype" }, .epub, .epub, "epub"),
            ("an EPUB whose package document of EPUB's namespace stands alone",
             ["content.opf": Fixtures.epubPackageDocument(), "ch1.xhtml": Fixtures.epubChapter], .epub, .epub, "epub"),
            ("a Word document", Fixtures.wordDocument, .wordDocument, .docx, "docx"),
            ("a presentation", slide, .presentation, .slides, "pptx"),
            ("a workbook", sheet, .workbook, .spreadsheet, "xlsx"),
            ("an OpenDocument text file", Fixtures.openDocument(mediaType: odf + "text", content: "<x/>"),
             .openDocumentText, .odt, "odt"),
            ("an OpenDocument text template", Fixtures.openDocument(mediaType: odf + "text-template", content: "<x/>"),
             .openDocumentText, .odt, "odt"),
            ("an OpenDocument presentation", Fixtures.openDocument(mediaType: odf + "presentation", content: "<x/>"),
             .openDocumentPresentation, .slides, "odp"),
            ("an OpenDocument spreadsheet", Fixtures.openDocument(mediaType: odf + "spreadsheet", content: "<x/>"),
             .openDocumentSpreadsheet, .spreadsheet, "ods")
        ]
        for (label, files, kind, format, fileExtension) in cases {
            let folder = try writeFolder(files, named: "Book \(label)")
            let publication = try XCTUnwrap(PublicationFolder.detect(at: folder), label)
            XCTAssertEqual(publication.kind, kind, label)
            XCTAssertEqual(publication.bookFormat, format, label)
            XCTAssertEqual(publication.fileExtension, fileExtension, label)
            XCTAssertEqual(BookFormat.detect(from: folder), format, label)
        }
    }

    /// An eBraille folder is recognized, so no other kind takes it, and it is a
    /// braille book (FMT40) that packs into an `.ebrl` file.
    func testAnEBrailleFolderIsABrailleBook() throws {
        let eBraille = ["package.opf": Fixtures.epubPackageDocument(format: "eBraille 1.0"), "index.html": "<html/>"]
        // An EPUB container that names such a package document does not make it an EPUB.
        var contained = Fixtures.epub()
        contained["OEBPS/content.opf"] = Fixtures.epubPackageDocument(format: "eBraille 1.0")

        for (label, files) in [("at the top", eBraille), ("named by a container", contained)] {
            let folder = try writeFolder(files, named: "Braille \(label)")
            XCTAssertEqual(PublicationFolder.detect(at: folder)?.kind, .eBraille, label)
            XCTAssertEqual(PublicationFolder.detect(at: folder)?.bookFormat, .braille, label)
            XCTAssertEqual(PublicationFolder.detect(at: folder)?.fileExtension, "ebrl", label)
            XCTAssertEqual(BookFormat.detect(from: folder), .braille, label)
        }
    }

    /// A DAISY book, in either version, a folder of audio, a folder of
    /// plain files, a plain file, and a TextMouth package are no unpacked
    /// book: each keeps the route it had.
    func testFoldersThatAreNoUnpackedBookKeepTheirRoute() throws {
        let odf = "application/vnd.oasis.opendocument."
        let daisy2 = try writeFolder(DAISYPackageFixtures.navigationBook, named: "Rope Splicing")
        // A DAISY 2.02 book stays one beside a package document of EPUB's
        // namespace: its navigation file is told before a lone package
        // document, by the design's order.
        var navigationAndPackage = DAISYPackageFixtures.navigationBook
        navigationAndPackage["content.opf"] = Fixtures.epubPackageDocument()
        let daisy2WithPackage = try writeFolder(navigationAndPackage, named: "Rope Splicing with a Package")
        let daisy3 = try writeFolder(DAISYPackageFixtures.packageBook, named: "Ferry Timetables")
        let audio = try writeFolder(["track.mp3": ""], named: "Tracks")
        let notes = try writeFolder(["notes.txt": "Nothing to read here."], named: "Harbor Notes")
        // An unknown OpenDocument kind, and an Office part that is no document.
        let unknown = try writeFolder(Fixtures.openDocument(mediaType: odf + "graphics", content: "<x/>"), named: "Drawing")
        let diagram = try writeFolder(
            Fixtures.officeDocument(mainPart: "visio/document.xml", mainType: "application/xml", content: "<x/>"), named: "Diagram"
        )
        // A TextMouth package is never a publication folder, whatever it holds.
        let package = try writeFolder(Fixtures.epub(), named: "Tidal Almanac.tmb")
        let file = sources.appendingPathComponent("lone.txt")
        try Data("a file".utf8).write(to: file)

        for folder in [daisy2, daisy2WithPackage, daisy3, audio, notes, unknown, diagram, package, file] {
            XCTAssertNil(PublicationFolder.detect(at: folder), folder.lastPathComponent)
        }
        XCTAssertEqual(BookFormat.detect(from: daisy2), .daisy)
        XCTAssertEqual(BookFormat.detect(from: daisy2WithPackage), .daisy)
        XCTAssertEqual(BookFormat.detect(from: daisy3), .daisy)
        XCTAssertNil(BookFormat.detect(from: audio))
        XCTAssertNil(BookFormat.detect(from: notes))
        XCTAssertFalse(FileImportService.isFolderOfTracks(daisy3))
    }

    /// A package document of DAISY 3's namespace, or of none, at the top is a
    /// DAISY book's, as it was; one of EPUB's namespace is EPUB's.
    func testALonePackageDocumentIsToldByItsNamespace() throws {
        let oeb = Fixtures.epubPackageDocument().replacingOccurrences(
            of: PublicationFolder.epubPackageNamespace, with: "http://openebook.org/namespaces/oeb-package/1.0/"
        )
        let bare = Fixtures.epubPackageDocument().replacingOccurrences(
            of: " xmlns=\"\(PublicationFolder.epubPackageNamespace)\"", with: ""
        )

        for (label, document) in [("oeb", oeb), ("bare", bare)] {
            let folder = try writeFolder(["book.opf": document], named: "Namespace \(label)")
            XCTAssertNil(PublicationFolder.detect(at: folder), label)
            XCTAssertEqual(BookFormat.detect(from: folder), .daisy, label)
        }
    }

    /// A book's details kept beside its file (FR79), a package document of
    /// EPUB's namespace listing none of the files beside it, make its folder
    /// no book, neither an EPUB nor a DAISY book.
    func testABooksDetailsRecordIsNoBook() throws {
        let calibre = try writeFolder(["metadata.opf": Fixtures.calibreDetails, "cover.jpg": "art"], named: "Salt Ledger")

        XCTAssertTrue(PublicationFolder.isDetailsRecord(calibre.appendingPathComponent("metadata.opf")))
        XCTAssertNil(PublicationFolder.detect(at: calibre))
        XCTAssertFalse(DAISYParser.isDAISYDirectory(url: calibre))
        XCTAssertNil(BookFormat.detect(from: calibre))
    }

    /// The folder's name never decides: a folder named like one format holds
    /// another's files, and a folder named like a book holds none.
    func testTheFoldersNameDoesNotDecideTheKind() throws {
        let disguised = try writeFolder(Fixtures.wordDocument, named: "Tidal Almanac.epub")
        let empty = try writeFolder(["notes.txt": "Nothing to read here."], named: "Guide.epub")

        XCTAssertEqual(PublicationFolder.detect(at: disguised)?.kind, .wordDocument)
        XCTAssertNil(PublicationFolder.detect(at: empty))
    }

    /// Hidden files are never markers, so a lone package document stays one.
    /// Foundation never lists the `._` copies macOS leaves beside the book's
    /// own files, so the folder also holds hidden files it does list: Finder's
    /// `.DS_Store`, and an editor's lock file, `.#content.opf`, which would
    /// otherwise be a second package document.
    func testHiddenFilesAreNotMarkers() throws {
        let folder = try writeFolder([
            "content.opf": Fixtures.epubPackageDocument(), "ch1.xhtml": Fixtures.epubChapter,
            "._content.opf": "resource fork", ".DS_Store": "finder", ".#content.opf": "an editor's lock"
        ])

        XCTAssertEqual(PublicationFolder.detect(at: folder)?.kind, .epub)
    }

    /// A marker that is a symbolic link, or inside a linked folder, is never
    /// followed, so nothing outside the folder decides what it is.
    func testASymbolicLinkIsNotAMarker() throws {
        let outside = try writeFolder(["mimetype": "application/epub+zip", "container.xml": Fixtures.epubContainer(packagePath: "a.opf")], named: "Outside")
        let linked = try writeFolder(["notes.txt": "Nothing to read here."], named: "Linked")
        try FileManager.default.createSymbolicLink(
            at: linked.appendingPathComponent("mimetype"), withDestinationURL: outside.appendingPathComponent("mimetype")
        )
        try FileManager.default.createSymbolicLink(
            at: linked.appendingPathComponent("META-INF"), withDestinationURL: outside
        )

        XCTAssertNil(PublicationFolder.detect(at: linked))
    }

    /// A container that names its package document outside the folder is
    /// still an EPUB (its reader will refuse it), and the document outside is
    /// never opened to look for eBraille.
    func testAContainerNamingAFileOutsideTheFolderIsStillAnEPUB() throws {
        let outside = sources.appendingPathComponent("outside.opf")
        try Data(Fixtures.epubPackageDocument(format: "eBraille 1.0").utf8).write(to: outside)
        let folder = try writeFolder(["META-INF/container.xml": Fixtures.epubContainer(packagePath: "../outside.opf")])

        XCTAssertEqual(PublicationFolder.detect(at: folder)?.kind, .epub)
    }

    /// The same folders are told the same through a symbolic link to them.
    func testALinkToAnEPUBFolderIsToldByTheFolderItLeadsTo() throws {
        let folder = try writeFolder(Fixtures.epub())
        let link = sources.appendingPathComponent("Link to Almanac")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)

        XCTAssertEqual(PublicationFolder.detect(at: FileImportService.resolvingLinkedFolder(link))?.kind, .epub)
    }

    // MARK: - The Checksum

    /// The same files under the same names are the same book, wherever the
    /// folder is and whatever it is called; a changed file, a new file, or a
    /// renamed one is another. Finder's hidden files change nothing.
    func testTheChecksumIsTheFoldersOwn() throws {
        let first = try writeFolder(Fixtures.epub(), named: "First Copy")
        let copy = try DAISYPackageFixtures.writeFolder(
            Fixtures.epub(), named: "Second Copy", in: sources.appendingPathComponent("Downloads", isDirectory: true)
        )
        var changed = Fixtures.epub()
        changed["OEBPS/ch1.xhtml"] = Fixtures.epubChapter.replacingOccurrences(of: "bilge", with: "bailer")
        let other = try writeFolder(changed, named: "Changed")

        let hash = try PublicationFolder.contentHash(of: first)
        XCTAssertEqual(try PublicationFolder.contentHash(of: copy), hash)
        XCTAssertNotEqual(try PublicationFolder.contentHash(of: other), hash)
        // A hidden file, as browsing in Finder makes, is not read.
        try Data("finder".utf8).write(to: copy.appendingPathComponent(".DS_Store"))
        XCTAssertEqual(try PublicationFolder.contentHash(of: copy), hash)
        // A new file changes it.
        try Data("note".utf8).write(to: copy.appendingPathComponent("notes.txt"))
        XCTAssertNotEqual(try PublicationFolder.contentHash(of: copy), hash)
        // So does a renamed one: the same bytes under another name.
        var renamed = Fixtures.epub()
        let chapter = renamed.removeValue(forKey: "OEBPS/ch1.xhtml")
        renamed["OEBPS/chapter1.xhtml"] = chapter
        XCTAssertNotEqual(try PublicationFolder.contentHash(of: try writeFolder(renamed, named: "Renamed")), hash)
        // And it is the import's checksum.
        XCTAssertEqual(try FileImportService.importHash(of: first), hash)
    }

    // MARK: - Packing

    /// The packed file holds `mimetype` first and stored, then every other
    /// file compressed, in name order; hidden files and links are left out;
    /// the files read back as written; and the folder is as it was.
    func testThePackedFileHoldsTheMimetypeFirstAndStored() throws {
        let folder = try writeFolder(Fixtures.epub())
        try Data("finder".utf8).write(to: folder.appendingPathComponent(".DS_Store"))
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("link.xhtml"), withDestinationURL: folder.appendingPathComponent("OEBPS/ch1.xhtml")
        )
        let before = try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted()
        let packed = sources.appendingPathComponent("packed.epub")

        try XCTUnwrap(PublicationFolder.detect(at: folder)).pack(folder, into: packed)

        let archive = try Archive(url: packed, accessMode: .read)
        let entries = Array(archive).filter { $0.type == .file }
        XCTAssertEqual(entries.map(\.path), ["mimetype", "META-INF/container.xml", "OEBPS/ch1.xhtml", "OEBPS/content.opf"])
        XCTAssertFalse(entries[0].isCompressed)
        XCTAssertTrue(entries.dropFirst().allSatisfy(\.isCompressed))
        for entry in entries {
            var bytes = Data()
            _ = try archive.extract(entry) { bytes.append($0) }
            XCTAssertEqual(bytes, try Data(contentsOf: folder.appendingPathComponent(entry.path)), entry.path)
        }
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted(), before)
    }

    /// Pictures, audio, video, and fonts, which their own formats compress,
    /// are packed stored, whatever the case of their extension, as `mimetype`
    /// is; the book's text and its package documents are deflated.
    func testPicturesAndAudioArePackedStored() throws {
        var files = Fixtures.epub()
        files["OEBPS/audio/chapter1.mp3"] = "ID3 audio frames"
        files["OEBPS/images/Cover.JPG"] = "JPEG picture data"
        files["OEBPS/fonts/serif.woff2"] = "wOF2 font tables"
        let folder = try writeFolder(files)
        let packed = sources.appendingPathComponent("packed.epub")

        try XCTUnwrap(PublicationFolder.detect(at: folder)).pack(folder, into: packed)

        let entries = Array(try Archive(url: packed, accessMode: .read)).filter { $0.type == .file }
        let stored = Set(entries.filter { !$0.isCompressed }.map(\.path))
        XCTAssertEqual(stored, ["mimetype", "OEBPS/audio/chapter1.mp3", "OEBPS/images/Cover.JPG", "OEBPS/fonts/serif.woff2"])
        XCTAssertEqual(entries.count, files.count)
    }

    /// An import's Cancel stops the checksum and the packing at their next
    /// file (`ImportCancellation`), so a large folder's import ends when the
    /// person cancels it, not once every byte has been read and packed. An
    /// import not cancelled reads and packs the same folder.
    func testCancelStopsTheChecksumAndThePacking() throws {
        let folder = try writeFolder(Fixtures.epub())
        let publication = try XCTUnwrap(PublicationFolder.detect(at: folder))
        let cancelled = ImportCancellation()
        cancelled.cancel()

        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancelled) {
            try PublicationFolder.contentHash(of: folder)
        }) { error in
            XCTAssertTrue(error is ImportCancelled, "\(error)")
        }
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancelled) {
            try publication.pack(folder, into: sources.appendingPathComponent("cancelled.epub"))
        }) { error in
            XCTAssertTrue(error is ImportCancelled, "\(error)")
        }

        XCTAssertNoThrow(try PublicationFolder.contentHash(of: folder))
        XCTAssertNoThrow(try publication.pack(folder, into: sources.appendingPathComponent("packed.epub")))
    }

    /// A folder with no `mimetype` packs without one, and the packed file is
    /// named by the folder: with the kind's extension unless it has it.
    func testAFolderWithoutAMimetypePacksWithoutOneAndIsNamedByTheFolder() throws {
        let folder = try writeFolder(Fixtures.wordDocument)
        let publication = try XCTUnwrap(PublicationFolder.detect(at: folder))
        let packed = sources.appendingPathComponent("packed.docx")

        try publication.pack(folder, into: packed)

        let paths = Array(try Archive(url: packed, accessMode: .read)).filter { $0.type == .file }.map(\.path)
        XCTAssertEqual(paths, ["[Content_Types].xml", "_rels/.rels", "word/document.xml"])
        XCTAssertEqual(publication.packedFileName(for: folder), "Tidal Almanac.docx")
        XCTAssertEqual(publication.packedFileName(for: sources.appendingPathComponent("Report.DOCX")), "Report.DOCX")
    }

    /// Hashing and packing refuse an unpacked book whose inner folder can't be
    /// listed, naming that folder, and succeed once its permissions return
    /// (B341). A hidden folder that can't be listed is passed over.
    func testUnlistableInnerFolderFailsChecksumAndPackingByName() throws {
        var files = Fixtures.epub()
        files["OEBPS/illustrations/chart.png"] = "PNG picture bytes"
        files[".Trashes/501/old.txt"] = "leftover"
        let folder = try writeFolder(files)
        let publication = try XCTUnwrap(PublicationFolder.detect(at: folder))
        let illustrations = folder.appendingPathComponent("OEBPS/illustrations", isDirectory: true)
        let trash = folder.appendingPathComponent(".Trashes/501", isDirectory: true)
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

        let packed = sources.appendingPathComponent("packed.epub")
        XCTAssertThrowsError(try PublicationFolder.contentHash(of: folder)) { error in
            XCTAssertTrue(error.localizedDescription.contains("illustrations"), error.localizedDescription)
        }
        XCTAssertThrowsError(try publication.pack(folder, into: packed)) { error in
            XCTAssertTrue(error.localizedDescription.contains("illustrations"), error.localizedDescription)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: packed.path))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: illustrations.path)
        XCTAssertNoThrow(try PublicationFolder.contentHash(of: folder))
        try publication.pack(folder, into: packed)
        let paths = Array(try Archive(url: packed, accessMode: .read)).filter { $0.type == .file }.map(\.path)
        XCTAssertTrue(paths.contains("OEBPS/illustrations/chart.png"), "\(paths)")
        XCTAssertFalse(paths.contains(".Trashes/501/old.txt"), "\(paths)")
    }

    /// An RTFD folder whose inner folder can't be listed throws its checksum
    /// naming that folder and has no stamp, instead of measuring the folder
    /// short, and recovers once permissions return (B341).
    func testRTFDWithUnlistableInnerFolderRefusesChecksumAndStamp() throws {
        let rtfd = try writeFolder(
            ["TXT.rtf": "{\\rtf1 Hello}", "attachments/fig.png": "PNG", ".Trashes/old.txt": "leftover"],
            named: "Notes.rtfd"
        )
        let attachments = rtfd.appendingPathComponent("attachments", isDirectory: true)
        let trash = rtfd.appendingPathComponent(".Trashes", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: attachments.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: trash.path)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: trash.path)
        let readableChecksum = try ContentChecksum.contentChecksum(of: rtfd, format: .rtfd)
        XCTAssertNotNil(FileStamp(of: rtfd))

        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: attachments.path)
        try XCTSkipIf(
            FileManager.default.isReadableFile(atPath: attachments.path),
            "this process lists folders whatever their permissions"
        )

        XCTAssertThrowsError(try ContentChecksum.contentChecksum(of: rtfd, format: .rtfd)) { error in
            XCTAssertTrue(error.localizedDescription.contains("attachments"), error.localizedDescription)
        }
        XCTAssertNil(FileStamp(of: rtfd))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: attachments.path)
        XCTAssertEqual(try ContentChecksum.contentChecksum(of: rtfd, format: .rtfd), readableChecksum)
        XCTAssertNotNil(FileStamp(of: rtfd))
    }
}
