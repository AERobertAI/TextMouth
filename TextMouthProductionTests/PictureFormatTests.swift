import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// Run the listener's command and export small books from the real readers.
/// The illustrated ones name a picture with words, one needing words and
/// one missing file. The others must export without a picture warning.
final class PictureFormatTests: XCTestCase {
    /// A different image from the one the author described, to catch a
    /// reader following the wrong relationship or counting from zero.
    private func chart() throws -> Data {
        try DrawnPictures.plainPNG(width: 120, height: 90, gray: 0.3)
    }

    /// The author's caption belongs to these bytes, wherever the reader
    /// keeps them, even when it has to recover their address for export.
    private func platformPlan() throws -> Data {
        try DrawnPictures.plainPNG(width: 96, height: 80)
    }

    /// An image as the EPUB reader sees it, including the file that the
    /// picture at this particular place in the text names.
    private struct ExportedImage {
        let words: String
        let file: String
        let bytes: Data
    }

    /// Make a real EPUB. Resolve every address through its own chapter
    /// and count the places Describe Pictures can still visit. The
    /// operation must never write the export's addresses to the source.
    @MainActor
    private func readExport(_ book: Book, missing: Int, silent: Int) throws -> (url: URL, images: [ExportedImage]) {
        let cache = MarkdownCacheService.cacheURL(for: book)
        let saved = try Data(contentsOf: cache)
        // The sheet and the writer see the same unchanged book and a new
        // destination. Each should name exactly the same lost pictures.
        let expected = BookExportService.pictureLosses(
            in: [BookExportService.offer(for: book)],
            convertingWith: TextExportConversion(EPUBExportWriter(), options: NoTextExportOptions()),
            destination: try makeSandboxDirectory("PicturePreview"),
            access: .live, memoryGuard: nil, cancellation: BookExportCancellation()
        )
        let outcome = try exportPictureBook(book, by: EPUBExportWriter())
        XCTAssertEqual(outcome.pictureLosses, expected, "\(book.format)")
        XCTAssertEqual(try Data(contentsOf: cache), saved)
        XCTAssertEqual(outcome.failures, [])
        let url = try XCTUnwrap(outcome.exported.first)
        if missing == 0 {
            XCTAssertEqual(outcome.pictureLosses, [])
        } else {
            XCTAssertEqual(outcome.pictureLosses.map(\.fileName), [url.lastPathComponent])
            guard case .pictures(let omitted)? = outcome.pictureLosses.first?.missing else {
                XCTFail("Expected individual omissions for \(book.format), got \(outcome.pictureLosses)")
                return (url, [])
            }
            XCTAssertEqual(omitted.count, missing, "\(book.format) \(omitted)")
        }
        let prepared = try EPUBParser.prepareBook(url: url)
        let reader = try EPUBPictures(url: url)
        let list = reader.pictures(in: prepared.chapters.map { ($0.markdown, $0.path) })
        XCTAssertEqual(list.missing, 0)
        XCTAssertEqual(list.places.count, silent, "\(book.format)")
        var images: [ExportedImage] = []
        for chapter in prepared.chapters {
            for image in PictureMarkdown.images(in: chapter.markdown) {
                let file = try XCTUnwrap(reader.file(ofPictureAt: image.destination, inDocument: chapter.path))
                let bytes = try XCTUnwrap(reader.bytes(atPath: file))
                images.append(ExportedImage(words: image.alternativeText, file: file, bytes: bytes))
            }
        }
        return (url, images)
    }

    /// The first image can be a caption whose file was never in the
    /// fixture. The second always has the chart and the third is broken.
    /// The same picture can have two different captions and only one file.
    @MainActor
    private func checkExport(_ book: Book, plan: Data?, chart: Data, described: Bool) throws {
        let result = try readExport(book, missing: plan == nil ? 2 : 1, silent: described ? 0 : 1)
        XCTAssertEqual(result.images.map(\.bytes), [plan, chart].compactMap { $0 }, "\(book.format)")
        if let plan {
            XCTAssertEqual(result.images.first?.words, "Platform plan")
            XCTAssertEqual(Set(result.images.map(\.file)).count, plan == chart ? 1 : 2)
        }
        let words = try XCTUnwrap(result.images.last?.words)
        XCTAssertEqual(words.contains("Quarterly sales"), described, words)
        if !described { XCTAssertTrue(words.isEmpty, words) }
    }

    /// Add the two existing files and use the normal reader on the ZIP.
    @MainActor
    private func checkArchive(
        _ entries: [String: Data], folder: String, format: BookFormat, suffix: String
    ) async throws {
        let image = try chart()
        var parts = entries
        let plan = try platformPlan()
        parts[folder + "plan.png"] = plan
        parts[folder + "chart.png"] = image
        let archive = try makeTemporaryZip(prefix: "BookPictures", entries: parts)
        defer { try? FileManager.default.removeItem(at: archive) }
        let book = try makePictureBook(holding: archive, format: format, suffix: suffix)
        try await checkPictures(in: book, image: image, plan: plan)
    }

    /// Confirm that listing, loading and a later cache regeneration agree.
    /// Inspect the package after the command for an extracted picture
    /// under any name, including one in a temporary subfolder.
    @MainActor
    private func checkPictures(in original: Book, image: Data, plan: Data? = nil, namesOnRequest: Bool = false) async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        var book = original
        XCTAssertTrue(LibraryViewModel.canDescribePictures(of: book))
        XCTAssertTrue(PhoneBookActionCommand.commands(for: book).contains(.describePictures))
        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
        let cache = MarkdownCacheService.cacheURL(for: book)
        var before = try String(contentsOf: cache, encoding: .utf8)
        // A standalone Markdown source can omit references, as can an
        // ordinary KFX extraction. Neither has a trustworthy total yet.
        if book.format == .markdown || book.format == .kfx || (book.format == .mobi && namesOnRequest) {
            let count = await BookPictureCount.line(for: book)
            XCTAssertNil(count)
        }
        if namesOnRequest || [.daisy, .doc, .docx, .rtf, .rtfd, .odt, .slides].contains(book.format) {
            // Ordinary imports keep the original words, down to the
            // number of pictures named. The command alone sees all three.
            if namesOnRequest { XCTAssertEqual(PictureMarkdown.images(in: before).map(\.alternativeText), ["Platform plan"]) }
            if book.format == .daisy, !PictureMarkdown.images(in: before).isEmpty {
                XCTAssertTrue(before.contains("../images/chart.png"), before)
            }
            before = try PictureMarkdown.$includeNames.withValue(true) {
                try XCTUnwrap(MarkdownCacheService.extractedText(for: book, includesPages: true)).markdown
            }
        }
        let names = PictureMarkdown.images(in: before)
        XCTAssertEqual(names.count, 3, before)
        XCTAssertEqual(names.first?.alternativeText, "Platform plan")
        let open = try XCTUnwrap(book.format.pictureReader)
        let source = try open(book.bookFileURL)
        if let plan {
            // Only the export needs a file for the authored caption.
            // An ordinary re-read must give back the exact saved text.
            let named = try PictureMarkdown.withExportNames {
                try XCTUnwrap(MarkdownCacheService.extractedText(for: book, includesPages: true)).markdown
            }
            let first = try XCTUnwrap(PictureMarkdown.images(in: named).first)
            XCTAssertEqual(first.alternativeText, "Platform plan")
            let key = try XCTUnwrap(source.reference(first.destination, in: ""), named)
            XCTAssertEqual(source.boundedBytes(at: key), plan, named)
            XCTAssertEqual(try MarkdownCacheService.extractedText(for: book, includesPages: true)?.bytes, try Data(contentsOf: cache))
        }
        let list = source.pictures(in: try book.pictureTexts(in: before))
        XCTAssertEqual(list.missing, 1, before)
        let place = try XCTUnwrap(list.places.first)
        XCTAssertEqual(list.places.count, 1)
        XCTAssertEqual(source.picture(at: place)?.bytes, image)

        // An older library row can have the text without a fingerprint.
        // Nothing has yet asked for or saved the extra picture names.
        try checkExport(original, plan: plan, chart: image, described: false)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let message = await library.describePictures(of: book, describer: PictureFixtures.describer(reader: reader))

        XCTAssertEqual(message, PictureWording.finished(described: 1, left: 0, unreadable: 1))
        XCTAssertEqual(reader.askedCount, 1)
        let saved = try XCTUnwrap(PictureDescriptionStore.read(from: book.tmbDirectory).record)
        XCTAssertEqual(saved.pictures.map(\.digest), [BookPicture.digest(of: image)])
        let after = try String(contentsOf: cache, encoding: .utf8)
        let pictures = PictureMarkdown.images(in: after)
        XCTAssertEqual(pictures.map(\.destination), names.map(\.destination))
        XCTAssertEqual(pictures.first?.alternativeText, "Platform plan")
        XCTAssertTrue(pictures.dropFirst().first?.alternativeText.contains("Quarterly sales") == true, after)
        XCTAssertFalse(pictures.last?.alternativeText.contains("Quarterly sales") == true)
        XCTAssertEqual(try MarkdownCacheService.extractedText(for: book, includesPages: true)?.markdown, after)
        var changed = try XCTUnwrap(library.bookByID(book.id))
        try checkExport(changed, plan: plan, chart: image, described: true)
        try assertNoPictureFile(image, in: book)

        // A saved reading without pictures is authoritative even though
        // the original and its descriptions still hold them.
        _ = try setEdit("Timetable. The weekday service starts at six.", of: &changed)
        XCTAssertTrue(try readExport(changed, missing: 0, silent: 0).images.isEmpty)
    }

    /// The book's own original may hold an image. No file TextMouth
    /// writes beside it may carry an extracted copy into sync.
    private func assertNoPictureFile(_ image: Data, in book: Book) throws {
        for path in try FileManager.default.subpathsOfDirectory(atPath: book.tmbDirectory.path) {
            let file = book.tmbDirectory.appendingPathComponent(path)
            guard file.path != book.bookFileURL.path, !file.path.hasPrefix(book.bookFileURL.path + "/"),
                  try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            XCTAssertNil(try Data(contentsOf: file).range(of: image), path)
        }
    }

    // MARK: - Books without pictures

    /// Start from a file with no pictures at all. Keep the library row
    /// unstamped as it can be for a reading made by an earlier version.
    @MainActor
    private func checkWithoutPictures(_ file: URL, _ format: BookFormat, _ suffix: String) throws {
        let book = try makePictureBook(holding: file, format: format, suffix: suffix)
        XCTAssertTrue(MarkdownCacheService.generateCache(for: book), suffix)
        let text = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        XCTAssertFalse(text.isEmpty, suffix)
        XCTAssertTrue(PictureMarkdown.images(in: text).isEmpty, suffix)
        XCTAssertTrue(try readExport(book, missing: 0, silent: 0).images.isEmpty, suffix)
    }

    /// Single files follow the same import and export as the packages.
    @MainActor
    private func checkWithoutPictures(_ data: Data, _ format: BookFormat, _ suffix: String) throws {
        let file = try makeSandboxDirectory("Unillustrated").appendingPathComponent("Timetable." + suffix)
        try data.write(to: file)
        try checkWithoutPictures(file, format, suffix)
    }

    /// An HTML body or chapter need never have named a file.
    @MainActor
    func testUnillustratedBooksAndWebPages() throws {
        let html = Data("<html><body><p>Timetable</p></body></html>".utf8)
        try checkWithoutPictures(html, .html, "html")
        try checkWithoutPictures(webArchiveBytes(data: html), .webarchive, "webarchive")
        try checkWithoutPictures(Data("Timetable".utf8), .markdown, "md")
        let fiction = "<FictionBook><body><section><p>Timetable</p></section></body></FictionBook>"
        try checkWithoutPictures(Data(fiction.utf8), .fictionBook, "fb2")
        try checkWithoutPictures(writePictureEPUB(chapters: ["<p>Timetable</p>"], pictures: [:]), .epub, "epub")
        let entries = DAISYPackageFixtures.packageBook.mapValues { Data($0.utf8) }
        let daisy = try makeTemporaryZip(prefix: "Timetable", entries: entries)
        defer { try? FileManager.default.removeItem(at: daisy) }
        try checkWithoutPictures(daisy, .daisy, "daisy")
    }

    /// The lack of Kindle resources is ordinary for a book of text.
    @MainActor
    func testUnillustratedKindleBooks() throws {
        var mobi = MOBIFixture()
        mobi.html = "<html><body><p>Timetable</p></body></html>"
        let kf8 = KF8Fixture(body: "<p>Timetable</p>")
        var kfx = KFXTestBook()
        kfx.sections = [("c0", [.text("Timetable")])]
        try checkWithoutPictures(Data(mobi.data()), .mobi, "mobi")
        try checkWithoutPictures(Data(kf8.data()), .mobi, "azw3")
        try checkWithoutPictures(Data(kfx.build()), .kfx, "kfx")
    }

    /// Here there are no drawing relationships, attachments or data streams.
    @MainActor
    func testUnillustratedWordProcessingDocuments() throws {
        var word = WordDocumentBuilder()
        word.paragraphs = [.init("Timetable")]
        try checkWithoutPictures(word.build(), .doc, "doc")
        let xml = """
            <w:wordDocument xmlns:w="http://schemas.microsoft.com/office/word/2003/wordml">
            <w:body><w:p><w:r><w:t>Timetable</w:t></w:r></w:p></w:body></w:wordDocument>
            """
        try checkWithoutPictures(Data(xml.utf8), .wordml, "xml")
        let document = docxDocumentXML(docxParagraph(docxRun("Timetable")))
        try checkWithoutPictures(makeDOCXPackage(document: document), .docx, "docx")
        try checkWithoutPictures(makeODT(body: "<text:p>Timetable</text:p>"), .odt, "odt")
        let richText = Data(#"{\rtf1\ansi Timetable.\par}"#.utf8)
        try checkWithoutPictures(richText, .rtf, "rtf")
        let folder = try makeSandboxDirectory("Timetable").appendingPathComponent("Times.rtfd")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try richText.write(to: folder.appendingPathComponent("TXT.rtf"))
        try checkWithoutPictures(folder, .rtfd, "rtfd")
    }

    /// A title, a paragraph or a table can be the document's only content.
    @MainActor
    func testUnillustratedSlidesAndIWorkDocuments() throws {
        var deck = PPTDeckBuilder()
        deck.slides = [.init(shapes: [.textbox(.init(PPTRawText.otherType, "Timetable"))])]
        try checkWithoutPictures(deck.file(), .slides, "ppt")
        let slides = [pptxSlideXML(pptxTitle("Timetable"))]
        try checkWithoutPictures(makePPTXPackage(slides: slides), .slides, "pptx")
        let content = odpContentXML(odpPage(odpFrame("<text:p>Timetable</text:p>")))
        try checkWithoutPictures(makeODPPackage(content: content), .slides, "odp")
        let pages = [IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, "Timetable")]
        let show = IWorkFixture.show(nodes: [11]) + IWorkFixture.slide(node: 11, title: "Timetable")
        let sheet = IWorkFixture.numbersDocument(drawables: [320])
            + IWorkFixture.table(base: 320, words: [["Timetable", "Morning"]], headerRows: 0)
        try checkWithoutPictures(makeIWorkDocument(named: "Times.pages", objects: pages), .iworkPages, "pages")
        try checkWithoutPictures(makeIWorkDocument(named: "Times.key", objects: show), .iworkKeynote, "key")
        try checkWithoutPictures(makeIWorkDocument(named: "Times.numbers", objects: sheet), .iworkNumbers, "numbers")
    }

    // MARK: - Illustrated books

    /// Both Kindle variants number their resources from one but use
    /// different attributes, encodings and record layouts.
    @MainActor
    func testKindlePictures() async throws {
        let image = try chart()
        let plan = try platformPlan()
        let resources = [Array(plan), Array(image)]
        var mobi = MOBIFixture()
        mobi.html = """
            <html><body><p>Timetable</p><p><img recindex="1" alt="Platform plan"/></p>
            <p><img recindex="00002"/></p><p><img recindex="3"/></p></body></html>
            """
        mobi.resources = resources
        var kf8 = KF8Fixture(body: """
            <p>Timetable</p><p><img src="kindle:embed:0001" alt="Platform plan"/></p>
            <p><img src="kindle:embed:0002?mime=image/png"/></p><p><img src="kindle:embed:0003"/></p>
            """)
        kf8.resources = resources
        for (bytes, suffix) in [(mobi.data(), "mobi"), (kf8.data(), "azw3")] {
            let book = try makePictureBook(holding: writeMOBI(bytes), format: .mobi, suffix: suffix)
            try await checkPictures(in: book, image: image, plan: plan)
            let source = try KindlePictures(url: book.bookFileURL)
            for name in ["recindex:0", "recindex:-1", "recindex:\(Int.max)", "kindle:flow:1?mime=image/svg+xml"] {
                XCTAssertNil(source.bytes(atPath: name))
            }
        }
    }

    /// A KFX file, a Kindle app's .azw and a packaged set use the same
    /// resource metadata. The file itself is named only in that metadata.
    @MainActor
    func testKFXPreservesTheOriginalTextUntilAsked() async throws {
        let image = try chart()
        let plan = try platformPlan()
        var fixture = KFXTestBook()
        fixture.sections = [("c0", [
            .text("Timetable"),
            .raw(.structure([(155, .int(909)), (159, .symbol(271)), (175, .string("plan")), (584, .string("Platform plan"))])),
            .raw(.structure([(155, .int(910)), (159, .symbol(271)), (175, .string("chart"))])),
            .raw(.structure([(155, .int(911)), (159, .symbol(271)), (175, .string("missing"))])),
            .text("Connections"),
        ])]
        let bytes = fixture.build { package in
            for name in ["plan", "chart", "missing"] {
                let raw = "resource/" + name
                package.localSymbols += [name, raw]
                package.add(type: 164, name: name, .structure([(175, .string(name)), (165, .symbol(package.id(of: raw)))]))
                if name != "missing" { package.addResource(name: raw, Array(name == "plan" ? plan : image)) }
            }
        }
        let file = try writeMOBI(bytes, named: "Test.kfx")
        let archive = try makeTemporaryZip(prefix: "BookPictures", entries: ["Test.kfx": Data(bytes)])
        defer { try? FileManager.default.removeItem(at: archive) }
        for (source, format, suffix) in [(file, BookFormat.kfx, "kfx"), (file, .mobi, "azw"), (archive, .kfx, "kfx-zip")] {
            let book = try makePictureBook(holding: source, format: format, suffix: suffix)
            if format == .mobi {
                // The text reader ignores a damaged companion. It must
                // not hide the usable pictures in the main container.
                let folder = book.bookFileURL.deletingPathExtension().appendingPathExtension("sdr")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let cut = Data(bytes.prefix(KFXSignature.prefixLength))
                XCTAssertEqual(KFXSignature.kind(ofPrefix: [UInt8](cut)), .container)
                try cut.write(to: folder.appendingPathComponent("Cut.kfx"))
            }
            try await checkPictures(in: book, image: image, plan: plan, namesOnRequest: true)
        }
    }

    /// Raw KFX media do not spend the Ion value budget. Their index
    /// still has one limit across all containers, including unused files.
    func testKFXRawPictureLimitSpansTheSet() throws {
        var parts: [String: Data] = [:]
        for name in ["one", "two"] {
            var builder = KFXContainerBuilder()
            builder.localSymbols.append(name)
            builder.addResource(name: name, [1])
            parts[name + ".kfx"] = Data(builder.build())
        }
        let zip = try makeTemporaryZip(prefix: "RawMedia", entries: parts)
        defer { try? FileManager.default.removeItem(at: zip) }
        XCTAssertNoThrow(try KFXPictures(at: zip, maximumFiles: 2))
        XCTAssertThrowsError(try KFXPictures(at: zip, maximumFiles: 1))
    }

    /// Both kinds of talking book store pictures relative to their own
    /// content file, one folder below the package entry point.
    @MainActor
    func testDAISYTextPictures() async throws {
        let images = """
            <img src="../images/plan.png" alt="Platform plan"/>
            <img src="../images/chart.png"/><img src="../images/missing.png"/>
            """
        var navigation = DAISYPackageFixtures.navigationBook
        navigation["text/splices.html"] = """
            <html><body><h1 id="t1">Timetable</h1><p id="t2">Morning</p>
            <h1 id="t3">Station</h1><p id="t4">Evening \(images)</p></body></html>
            """
        var package = DAISYPackageFixtures.packageBook
        package["content/timetables.xml"] = """
            <dtbook xmlns="http://www.daisy.org/z3986/2005/dtbook/" version="2005-3">
            <book><bodymatter><level1><h1>Timetable</h1><p>Evening \(images)</p></level1></bodymatter></book></dtbook>
            """
        // A SMIL link to a sentence normally keeps only the words
        // inside it. Describe Pictures must also see its images.
        var sentence = navigation
        sentence["text/splices.html"] = """
            <html><body><h1 id="t1">Timetable</h1><p id="t2">Morning</p>
            <h1 id="t3">Station</h1><p><span id="t4">Evening \(images)</span></p></body></html>
            """
        for files in [navigation, sentence, package] {
            try await checkArchive(files.mapValues { Data($0.utf8) }, folder: "images/", format: .daisy, suffix: "daisy")
        }
    }

    /// Two chapters can spell a reference alike. No link from a book
    /// kept as a folder may select a picture beside that book.
    func testDAISYReferencesStayInsideTheirBook() throws {
        let parent = try makeSandboxDirectory("DAISY pictures")
        let folder = parent.appendingPathComponent("Book")
        let first = folder.appendingPathComponent("one")
        let second = folder.appendingPathComponent("two")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let outside = parent.appendingPathComponent("outside.png")
        try Data([3]).write(to: outside)
        try FileManager.default.createSymbolicLink(at: first.appendingPathComponent("away.png"), withDestinationURL: outside)
        try Data([1]).write(to: first.appendingPathComponent("map.png"))
        try Data([2]).write(to: second.appendingPathComponent("map.png"))
        for directory in [first, second] {
            try Data("<dtbook/>".utf8).write(to: directory.appendingPathComponent("book.xml"))
        }
        try Data([4]).write(to: first.appendingPathComponent("only.png"))
        let source = try DAISYPictures(at: folder)
        let text = PictureMarkdown.$includeNames.withValue(true) {
            ["one/book.xml", "two/book.xml"].map { path in
                PictureMarkdown.$daisyDocument.withValue(path) { PictureMarkdown.image("", source: "map.png") }
            }.joined(separator: "\n")
        }
        let list = source.pictures(in: [(text, "")])
        XCTAssertEqual(list.places.compactMap { source.picture(at: $0)?.bytes }, [Data([1]), Data([2])])
        let edit = try source.pictures(inEditedText: "![](<map.png>) ![](<only.png>)")
        XCTAssertEqual(edit.missing, 1, "The relative address map.png could mean either of two pictures.")
        XCTAssertEqual(edit.places.compactMap { source.picture(at: $0)?.bytes }, [Data([4])])
        XCTAssertNil(source.bytes(atPath: "/one/away.png"))
        XCTAssertNil(source.bytes(atPath: "../outside.png"))
        XCTAssertNil(source.bytes(atPath: "%2e%2e/outside.png"))
    }

    /// Opening Book Settings should not allocate a list that Describe
    /// Pictures itself would reject. Test the bound with small openers.
    func testBookSettingsHonoursThePictureLimit() async throws {
        let file = try makeSandboxDirectory("Limits").appendingPathComponent("page.html")
        try Data("<p>Words.</p>".utf8).write(to: file)
        var book = try makePictureBook(holding: file, format: .html, suffix: "html")
        let image = "![Plan](<plan.png>)"
        try setText(image, of: &book)
        let ordinary = await BookPictureCount.line(for: book)
        XCTAssertEqual(ordinary, PictureWording.count(all: 1, undescribed: 0))
        try setText(image + String(repeating: "![", count: PictureDescriptionRecord.maximumPictures), of: &book)
        let excessive = await BookPictureCount.line(for: book)
        XCTAssertNil(excessive)
    }

    /// A standalone page supplies only its data URLs. The bytes can be
    /// percent-escaped even when the encoding after that step is base64.
    @MainActor
    func testHTMLSuppliesOnlyItsOwnImages() async throws {
        let image = try chart()
        let encoded = image.base64EncodedString().replacingOccurrences(of: "=", with: "%3D")
        let html = """
            <html><body><h1>Timetable</h1><p><img src="plan.png" alt="Platform plan"/></p>
            <p><img src="data:image/png;base64,\(encoded)"/></p>
            <p><img src="data:image/png;base64,?"/></p></body></html>
            """
        let url = try makeSandboxDirectory("Page").appendingPathComponent("test.html")
        try Data(html.utf8).write(to: url)
        let book = try makePictureBook(holding: url, format: .html, suffix: "html")
        try await checkPictures(in: book, image: image)
        XCTAssertEqual(InlinePictures().bytes(atPath: "data:image/png,%89PNG%0D"), Data([137, 80, 78, 71, 13]))
        XCTAssertEqual(InlinePictures().bytes(atPath: "data:image/png;base64,A%09%0D%0A%20Q=="), Data([1]))
        XCTAssertNil(InlinePictures().bytes(atPath: "data:image/png;base64,A%00Q=="))
        XCTAssertNil(InlinePictures().bytes(atPath: "data:image/png;base64,A%1FQ=="))
        for address in ["file:///plan.png", "plan.png", "https://example.org/plan.png"] {
            XCTAssertNil(InlinePictures.path(ofPictureAt: address, inDocument: ""))
            XCTAssertNil(InlinePictures().bytes(atPath: address + ",outside"))
        }
    }

    /// Address resolution must never give a data URL to the book's
    /// archive. In a Markdown book the destination may lack angle brackets.
    @MainActor
    func testAnEmbeddedPageAndMarkdownUseInlinePictures() async throws {
        let image = try chart()
        let data = "data:image/png;base64," + image.base64EncodedString()
        let file = try writePictureEPUB(chapters: [
            """
            <p>Departure times</p><p><img src="../plan.png" alt="Platform plan"/></p>
            <p><img src="\(data)"/></p><p><img src="data:image/png;base64,?"/></p>
            """
        ], pictures: [:])
        try await checkPictures(in: makePictureBook(holding: file, format: .epub, suffix: "epub"), image: image)

        let markdown = """
            Departure times. ![Platform plan](<plan.png>)

            ![](\(data))

            ![](<DATA:image/png;base64,?>)

            `![](data:image/png;base64,?)`
            """
        let url = try makeSandboxDirectory("Page").appendingPathComponent("Times.md")
        try Data(markdown.utf8).write(to: url)
        let book = try makePictureBook(holding: url, format: .markdown, suffix: "md")
        try await checkPictures(in: book, image: image)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), Data(markdown.utf8))
    }

    /// A FictionBook embeds its own base64 files, referred to by ID.
    /// The extension and declared content type need not match the bytes.
    @MainActor
    func testFictionBookPicturesByBinaryID() async throws {
        let image = try chart()
        let plan = try platformPlan()
        let file = try makeSandboxDirectory("FictionBook").appendingPathComponent("Times.fb2")
        let xml = """
            <FictionBook xmlns:l="urn:xlink"><body><section><p>Timetable</p>
            <image l:href="#plan.jpg" alt="Platform plan"/><p>Weekdays</p>
            <image l:href="#chart"/><p>Sunday</p><image l:href="#missing"/><p>End.</p></section></body>
            <binary id="plan.jpg" content-type="image/jpeg">\(plan.base64EncodedString())</binary>
            <binary id="chart" content-type="image/png">\(image.base64EncodedString())</binary></FictionBook>
            """
        try Data(xml.utf8).write(to: file)
        let book = try makePictureBook(holding: file, format: .fictionBook, suffix: "fb2")
        try await checkPictures(in: book, image: image, plan: plan)
    }

    /// The archive stores an absolute URL. Its HTML uses a relative
    /// one and also names an absent resource that must never be fetched.
    @MainActor
    func testWebArchiveLooksUpOnlyTheMatchingSubresource() async throws {
        let image = try chart()
        let html = """
            <html><body><h1>Timetable</h1><p><img src="plan.png" alt="Platform plan"/></p>
            <p><img src="maps/chart.png#section"/></p><p><img src="https://example.org/gone.png"/></p></body></html>
            """
        let plan = try platformPlan()
        let files: [[String: Any]] = [
            ["WebResourceURL": "file:///plan.png", "WebResourceMIMEType": "image/png",
             "WebResourceData": plan],
            ["WebResourceURL": "file:///maps/chart.png", "WebResourceMIMEType": "image/png", "WebResourceData": image],
        ]
        for kind in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
            let data = try webArchiveBytes(data: Data(html.utf8), extra: ["WebSubresources": files], format: kind)
            let url = try makeSandboxDirectory("Web Archive").appendingPathComponent("test.webarchive")
            try data.write(to: url)
            let book = try makePictureBook(holding: url, format: .webarchive, suffix: "webarchive")
            try await checkPictures(in: book, image: image, plan: plan)
        }
    }

    /// An unrelated damaged entry cannot hide a later picture. Two
    /// resources at its address, however, give no safe choice.
    func testWebArchiveSkipsDamageAndRefusesAmbiguousPictures() throws {
        let url = try makeSandboxDirectory("Resources").appendingPathComponent("maps.webarchive")
        let source = WebArchivePictures(at: url)
        let one: [String: Any] = ["WebResourceURL": "file:///caf%C3%A9.png#top", "WebResourceData": Data([1])]
        let two: [String: Any] = ["WebResourceURL": "file:///caf%C3%A9.png", "WebResourceData": Data([2])]
        let address = "caf%C3%A9.png#bottom"
        for kind in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
            let broken: [Any] = ["damaged", one]
            try webArchiveBytes(extra: ["WebSubresources": broken], format: kind).write(to: url)
            XCTAssertEqual(source.bytes(atPath: address), Data([1]))
            try webArchiveBytes(extra: ["WebSubresources": [two, one]], format: kind).write(to: url)
            XCTAssertNil(source.bytes(atPath: address))
            XCTAssertEqual(source.pictures(in: [("![](<\(address)>)", "")]).missing, 1)
        }
    }

    // MARK: - Page pictures

    /// Install a previous text as if the first import had recognized
    /// these exact words. An extraction from the fixture cannot repeat it.
    private func setText(_ text: String, of book: inout Book) throws {
        let cache = MarkdownCacheService.cacheURL(for: book)
        try SavedFile.write(Data(text.utf8), to: cache)
        book.textCacheFingerprint = try TextCacheFingerprint(
            source: XCTUnwrap(FileFingerprint(of: book.bookFileURL, hasher: .md5)),
            cache: XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
        )
        book.cacheFormatVersion = MarkdownCacheService.currentCacheVersion
        book.pageReaderVersion = PageReaderVersions.current(for: book.format)
    }

    /// A multi-page image gives the page reader separate pages like a
    /// comic, though all the frames live inside one file.
    private func twoSheets() throws -> URL {
        let url = try makeSandboxDirectory("PagePictures").appendingPathComponent("Plan.tiff")
        let output = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 2, nil))
        for width in [120, 160] {
            let image = try XCTUnwrap(DrawnPictures.canvas(width: width, height: 90))
            CGImageDestinationAddImage(output, image, nil)
        }
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }

    /// The narrower sheet is first. A retry against a different background
    /// gives the same answer without consuming another sheet's words.
    private struct SheetReading: PageImageTextRecognizer {
        let first: String
        let second: String?

        /// Answer from the two-sheet fixture without invoking Vision.
        func lines(in image: CGImage) -> [RecognizedTextLine] {
            guard let text = image.width == 120 ? first : second else { return [] }
            return [RecognizedTextLine(text: text, normalizedBounds: CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.05))]
        }
    }

    /// Disable both recognition engines. Rebuilding an entire transcript
    /// would lose the first page or return no text for the comic and TIFF.
    @MainActor
    func testDescribePagesKeepsTheTranscriptWithoutRecognition() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        let pdfReader = PDFTextParser.defaultRecognizer, imageReader = PageImageReader.defaultRecognizer
        defer {
            PDFTextParser.defaultRecognizer = pdfReader
            PageImageReader.defaultRecognizer = imageReader
            sandbox.restore()
        }
        PDFTextParser.defaultRecognizer = nil
        PageImageReader.defaultRecognizer = nil
        let first = "<!-- page: 1 -->\n\nA  previously recognized  sentence."
        let twoPages = first + "\n\n<!-- page: 2 -->"
        let comic = try makeTemporaryZip(prefix: "Pages", entries: ["1.png": Data([1]), "2.png": try chart()])
        defer { try? FileManager.default.removeItem(at: comic) }
        let pdf = try illustratedPDF()
        let legacy = try makeTemporaryZip(prefix: "CarriedPDF", entries: [
            "index.xml": Data("<sl:document/>".utf8), "QuickLook/Preview.pdf": try Data(contentsOf: pdf)
        ])
        defer { try? FileManager.default.removeItem(at: legacy) }
        for (url, format, suffix, text) in [
            (pdf, BookFormat.pdf, "pdf", first), (legacy, .iworkPages, "pages", first), (comic, .comic, "cbz", twoPages),
            (try twoSheets(), .picture, "tiff", twoPages)
        ] {
            var book = try makePictureBook(holding: url, format: format, suffix: suffix)
            try setText(text, of: &book)
            // A plain page marker alone is never permission to add the
            // page as a picture or ask either recognition engine again.
            XCTAssertTrue(try readExport(book, missing: 0, silent: 0).images.isEmpty)
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: [book])
            let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
            let describer = PictureFixtures.describer(reader: reader)
            let report = await library.describePictures(of: book, describer: describer)
            XCTAssertEqual(report, PictureWording.finished(described: 1, left: 0))
            let cache = MarkdownCacheService.cacheURL(for: book)
            let after = try String(contentsOf: cache, encoding: .utf8)
            let pages = PageImageText.pageTexts(in: after)
            XCTAssertEqual(pages.count, text == first ? 1 : 2)
            XCTAssertTrue(pages.first?.contains("A  previously recognized  sentence.") == true, after)
            XCTAssertTrue(pages.last?.contains("Quarterly sales") == true, after)
            XCTAssertEqual(PictureMarkdown.images(in: after).count, 1)
            let updated = try XCTUnwrap(library.library.books.first)
            XCTAssertEqual(updated.pageReaderVersion, book.pageReaderVersion)
            let written = try readExport(updated, missing: 0, silent: 0)
            XCTAssertEqual(written.images.count, 1)
            XCTAssertTrue(written.images.first?.words.contains("Quarterly sales") == true)
            _ = await library.describePictures(of: updated, describer: describer)
            XCTAssertEqual(reader.askedCount, 1)
            XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), after)
            if format == .picture {
                // On a later Redo, the caption on the second page must
                // never outweigh the first words found on that page.
                PageImageReader.defaultRecognizer = SheetReading(first: "A previously recognized sentence.", second: "Closed")
                let next = try MarkdownCacheService.newReading(of: updated).reading
                XCTAssertEqual(next.pagesWithLess, 0)
                XCTAssertTrue(next.better.contains("Closed"))
                XCTAssertFalse(next.better.contains("Quarterly sales"))
                // With less on the first page and still nothing on the
                // second, both choices must include the saved caption.
                PageImageReader.defaultRecognizer = SheetReading(first: "Short", second: nil)
                let choice = try MarkdownCacheService.newReading(of: updated).reading
                XCTAssertEqual(choice.pagesWithLess, 1)
                XCTAssertTrue(choice.whole.contains("Short"))
                XCTAssertTrue(choice.better.contains("previously recognized"))
                XCTAssertTrue(choice.whole.contains("Quarterly sales"))
                XCTAssertTrue(choice.better.contains("Quarterly sales"))
                PageImageReader.defaultRecognizer = nil
            }
        }
    }

    /// A PDF can have several captions before its own words. Compare
    /// only the words, preserving the blank line of an outline heading.
    func testRecognizedPageTextOmitsOnlyGeneratedPictureLines() throws {
        let header = "<!-- page: 1 -->"
        let body = "\n\n\n# Café\n\n![Original](<#page-1-3>)"
        let image = PictureMarkdown.weaving("![](<#page-1-1>)") { _ in PictureFixtures.machine("ca", "Entrance.") }
        let first = header + "\n\n" + image + "\n\n![](<#page-1-2>)" + body
        XCTAssertEqual(PageImageText.pdfPageTexts(in: first), PageImageText.pdfPageTexts(in: header + body))
        let page = try XCTUnwrap(PageImageText.pageTexts(in: first).first)
        XCTAssertTrue(page.contains("Entrance"))
        XCTAssertTrue(page.contains("Original"))
    }

    /// A caption and one image on a larger sheet. Its region is
    /// distinguishable from an accidental rendering of the whole page.
    private func illustratedPDF() throws -> URL {
        let url = try makeSandboxDirectory("PagePictures").appendingPathComponent("Plan.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let chart = try XCTUnwrap(DrawnPictures.canvas(width: 120, height: 90) { context in
            context.setFillColor(CGColor(gray: 0.3, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 90))
        })
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        DrawnPictures.draw("Platform plan", at: CGPoint(x: 80, y: 650), size: 16, in: context)
        context.draw(chart, in: CGRect(x: 72, y: 320, width: 120, height: 90))
        context.endPDFPage()
        context.closePDF()
        return url
    }

    /// Even after the reader has unlocked a PDF for this session, its
    /// words must never travel in the package or the descriptions record.
    @MainActor
    func testPasswordProtectionKeepsEvenAnOpenBookOutOfDescribePictures() async throws {
        let pdf = try XCTUnwrap(PDFDocument(url: try illustratedPDF()))
        let file = try makeSandboxDirectory("Protected").appendingPathComponent("Plan.pdf")
        guard pdf.write(to: file, withOptions: [.userPasswordOption: "example", .ownerPasswordOption: "owner"]) else {
            return XCTFail("Could not make a password-protected PDF.")
        }
        let book = try makePictureBook(holding: file, format: .pdf, suffix: "pdf")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let describer = PictureFixtures.describer(reader: reader)
        XCTAssertTrue(book.isPasswordProtected)
        XCTAssertFalse(LibraryViewModel.canDescribePictures(of: book))
        let locked = await library.describePictures(of: book, describer: describer)
        XCTAssertEqual(locked, ProtectionWording.explanation)
        try UnlockedSources.unlock(fileAt: book.bookFileURL, format: .pdf, password: Secret("example"))
        defer { UnlockedSources.release(book.bookFileURL) }
        XCTAssertFalse(book.isLockedForDisplay)
        XCTAssertFalse(LibraryViewModel.canDescribePictures(of: book))
        let open = await library.describePictures(of: book, describer: describer)
        XCTAssertEqual(open, ProtectionWording.explanation)
        XCTAssertEqual(reader.askedCount, 0)
        XCTAssertNil(PictureDescriptionStore.read(from: book.tmbDirectory).record)
        XCTAssertFalse(FileManager.default.fileExists(atPath: MarkdownCacheService.cacheURL(for: book).path))
    }

    /// The source can be reopened on another device. The digest names
    /// the page region independently of how that device writes a PNG.
    func testPDFRendersOnlyTheImageRegion() throws {
        let url = try illustratedPDF()
        let source = try RenderedPictures(at: url, format: .pdf)
        let named = try source.namingPictures(in: "<!-- page: 1 -->\n\nPlatform plan")
        let place = try XCTUnwrap(source.pictures(in: [(named, "")]).places.first)
        XCTAssertEqual(place.path, "#page-1-1")
        let earlier = try source.namingPictures(in: "Platform plan")
        XCTAssertEqual(PictureMarkdown.images(in: earlier).map(\.destination), [place.path])
        XCTAssertTrue(earlier.hasSuffix("Platform plan"))
        let reopened = try RenderedPictures(at: url, format: .pdf)
        let picture = try XCTUnwrap(reopened.picture(at: place))
        let image = try PageImageSource(data: picture.bytes).decodedPage(at: 0).image
        XCTAssertEqual(image.width, 480)
        XCTAssertEqual(image.height, 360)
        XCTAssertNil(source.bytes(atPath: "#page-1-0"))
        XCTAssertNil(source.bytes(atPath: "#page-2-1"))
        XCTAssertNil(source.bytes(atPath: "#page-1-9223372036854775807"))
    }

    #if os(macOS)
    /// An oversized source must be refused before Core Graphics draws
    /// even a small crop. A broken guard could exhaust the test host.
    func testPDFRefusesAnOversizedImageBeforeDrawing() throws {
        try TestMachine.skipUnlessGitHubRunner("A PDF image that must never be decoded")
        var pdf = RawPDF()
        let image = pdf.addStream(
            RawPDF.tinyImage.replacingOccurrences(of: " 2 ", with: " 60000 "), RawPDF.tinyImageData
        )
        let masked = pdf.addStream(RawPDF.tinyImage + " /SMask \(image) 0 R", RawPDF.tinyImageData)
        let loop = pdf.nextObjectNumber
        pdf.addStream(
            "/Type /XObject /Subtype /Form /BBox [0 0 100 100] /Resources << /XObject << /Self \(loop) 0 R >> >>",
            "/Self Do"
        )
        pdf.addPage("q 120 0 0 90 72 320 cm /Map Do Q", entries: "/Resources << /XObject << /Map \(masked) 0 R >> >>")
        pdf.addPage("/Loop Do", entries: "/Resources << /XObject << /Loop \(loop) 0 R >> >>")
        pdf.addPage("q 120 0 0 90 72 320 cm /Map Do Q", entries: "/Resources << /XObject << /Map \(image) 0 R >> >>")
        let url = try PDFFixtures.write(pdf, for: self)
        let source = try RenderedPictures(at: url, format: .pdf)
        let markers = (1...3).map { "<!-- page: \($0) -->" }.joined(separator: "\n\n")
        let named = try source.namingPictures(in: markers)
        let places = source.pictures(in: [(named, "")]).places
        XCTAssertEqual(places.map(\.path), ["#page-1", "#page-2", "#page-3"])
        // Only a refused page has no region number. Never ask for pixels
        // when a regression let an unsafe region pass the first check.
        for place in places where place.path.split(separator: "-").count == 2 {
            XCTAssertNil(source.picture(at: place))
        }
    }
    #endif

    /// A spoken first page, a deleted scan, a picture and a broken
    /// picture. Natural order disagrees with both file and lexical order.
    func testComicPicturesFollowThePagesTheReaderKept() throws {
        let image = try chart()
        let parts = [
            "10.png": Data(), "3.png": image, "2.png": Data([2]), "1.png": Data([1]), ".hidden.png": Data([99]),
            "ComicInfo.xml": Data(#"<ComicInfo><Pages><Page Image="1" Type="Deleted"/></Pages></ComicInfo>"#.utf8)
        ]
        let zip = try makeTemporaryZip(prefix: "ComicPictures", entries: parts)
        defer { try? FileManager.default.removeItem(at: zip) }
        let rar = try makeSandboxDirectory("ComicPictures").appendingPathComponent("Pages.cbr")
        try Data(RAR5Builder.archive(parts.map { RAR5Builder.file($0.key, data: Array($0.value)) })).write(to: rar)
        let markdown = PageImageText.markdown(of: [
            PageImagePageText(title: "First", paragraphs: [["Platform plan"]]),
            PageImagePageText(title: "Second", paragraphs: []),
            PageImagePageText(title: "Third", paragraphs: [])
        ], includesPages: true)
        for url in [zip, rar] {
            let source = try ComicPictures(at: url)
            XCTAssertEqual(source.pageCount, 3)
            let named = try source.namingPictures(in: markdown)
            XCTAssertEqual(PictureMarkdown.images(in: named).map(\.destination), ["#page-2", "#page-3"])
            XCTAssertEqual(try source.namingPictures(in: named), named)
            let list = source.pictures(in: [(named, "")])
            XCTAssertEqual(list.missing, 1)
            XCTAssertEqual(list.places.map(\.digest), [BookPicture.digest(of: image)])
            XCTAssertNil(source.bytes(atPath: "#page-0"))
            XCTAssertNil(source.bytes(atPath: "#page-9223372036854775807"))
            XCTAssertThrowsError(try source.namingPictures(in: "<!-- page: 1 -->"))
        }
    }

    /// All three files contain the very same pages in reverse order.
    /// Neither a 7z nor a tar reader needs a temporary ZIP to find one.
    func testComicPagesAgreeAcrossContainers() throws {
        let zip = try ComicPictures(at: copyOfFormatSample("cbz/harbour-notices.cbz"))
        for name in ["7z/harbour-notices.cb7", "tar/harbour-notices.cbt"] {
            let comic = try ComicPictures(at: copyOfFormatSample(name))
            XCTAssertEqual(comic.pageCount, 2)
            for path in ["#page-1", "#page-2"] {
                XCTAssertEqual(try XCTUnwrap(comic.bytes(atPath: path)), try XCTUnwrap(zip.bytes(atPath: path)))
            }
        }
    }

    /// A text from before the reader kept picture references has no
    /// fingerprint either. Refresh just this book and move both places
    /// with the words beyond the picture, through both writes.
    @MainActor
    func testOldTextIsRefreshedOnlyForTheChosenBook() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let words = "At the far end of the platform there is a second entrance to the station. "
            + "Walk down the stairs and turn left at the ticket office. The tram stops just outside."
        let file = try makeSandboxDirectory("Earlier").appendingPathComponent("Test.html")
        let source = "<html><body><p><img src=\"data:image/png;base64,\(try chart().base64EncodedString())\"/></p>"
            + "<p>\(words)</p></body></html>"
        try Data(source.utf8).write(to: file)
        var chosen = try makePictureBook(holding: file, format: .html, suffix: "html")
        let other = try makePictureBook(holding: file, format: .html, suffix: "html")
        for book in [chosen, other] {
            try SavedFile.write(Data(words.utf8), to: MarkdownCacheService.cacheURL(for: book))
        }
        // No stamp and no reference. The visible words still match the
        // book. An export may recover the picture without a cache rewrite.
        let exported = try readExport(chosen, missing: 0, silent: 1)
        XCTAssertEqual(exported.images.map(\.bytes), [try chart()])
        let returned = try makePictureBook(holding: exported.url, format: .epub, suffix: "epub")
        let imported = LibraryViewModel(initializeServices: false)
        imported.library = Library(books: [returned])
        XCTAssertTrue(MarkdownCacheService.generateCache(for: returned))
        let evidence = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let reported = await imported.describePictures(of: returned, describer: PictureFixtures.describer(reader: evidence))
        XCTAssertEqual(reported, PictureWording.finished(described: 1, left: 0))
        XCTAssertEqual(evidence.askedCount, 1)
        let again = try readExport(XCTUnwrap(imported.bookByID(returned.id)), missing: 0, silent: 0)
        XCTAssertEqual(again.images.first?.bytes, exported.images.first?.bytes)
        XCTAssertTrue(again.images.first?.words.contains("Quarterly sales") == true)
        XCTAssertNil(PictureDescriptionStore.read(from: chosen.tmbDirectory).record)
        let oldPosition = try XCTUnwrap(words.range(of: "stairs")).lowerBound.utf16Offset(in: words)
        let oldBookmark = try XCTUnwrap(words.range(of: "ticket")).lowerBound.utf16Offset(in: words)
        chosen.readingPosition = ReadingPosition(characterOffset: oldPosition)
        chosen.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: oldBookmark)]
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [chosen, other])
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let message = await library.describePictures(of: chosen, describer: PictureFixtures.describer(reader: reader))
        XCTAssertEqual(message, PictureWording.finished(described: 1, left: 0))
        let changed = try XCTUnwrap(library.bookByID(chosen.id))
        let text = try XCTUnwrap(MarkdownCacheService.loadFromCache(for: changed).chapters.first?.text)
        XCTAssertTrue(text.contains("Quarterly sales"))
        XCTAssertEqual(changed.readingPosition?.characterOffset, try XCTUnwrap(text.range(of: "stairs")).lowerBound.utf16Offset(in: text))
        XCTAssertEqual(changed.bookmarks.first?.characterOffset, try XCTUnwrap(text.range(of: "ticket")).lowerBound.utf16Offset(in: text))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: other)), Data(words.utf8))
        XCTAssertNil(library.bookByID(other.id)?.textCacheFingerprint)
    }

    // MARK: - A saved edit

    /// Mark this exact text as one the user saved and sync already carries.
    private func setEdit(_ text: String, of book: inout Book) throws -> EditedTextEnvelope {
        try setText(text, of: &book)
        let digest = try XCTUnwrap(book.textCacheFingerprint?.cache.digest)
        let date = Date(timeIntervalSince1970: 10_000)
        book.editedText = EditedText(cacheDigest: digest, takenAt: date)
        let saved = EditedTextEnvelope(takenAt: date, digest: digest, text: text)
        try EditedTextTravel.write(saved, in: book.tmbDirectory)
        return saved
    }

    /// A saved edit may keep the captioned and uncaptioned appearances
    /// of the same region, as well as a bad reference to a missing page.
    /// It can also remove all page markers. Never infer any more pictures.
    @MainActor
    func testEditedPageReferencesKeepTheirPlacesAndReportAMissingPage() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let comic = try makeTemporaryZip(prefix: "EditedComic", entries: ["1.png": try chart()])
        defer { try? FileManager.default.removeItem(at: comic) }
        for (url, format, suffix, key) in [
            (try illustratedPDF(), BookFormat.pdf, "pdf", "#page-1-1"),
            (comic, .comic, "cbz", "#page-1"), (try twoSheets(), .picture, "tiff", "#page-2")
        ] {
            var book = try makePictureBook(holding: url, format: format, suffix: suffix)
            let image = try XCTUnwrap(book.picturePages()?.bytes(atPath: key))
            let start = "My introduction. ![Platform plan](<\(key)>)\n\n"
            let blank = "![](<\(key)>)"
            let end = "\n\nMissing page. ![](<#page-9000>)\n"
            _ = try setEdit(start + blank + end, of: &book)
            let exported = try readExport(book, missing: 1, silent: 1)
            XCTAssertEqual(exported.images.map(\.words), ["Platform plan", ""])
            XCTAssertEqual(Set(exported.images.map(\.file)).count, 1)
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: [book])
            let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
            let message = await library.describePictures(of: book, describer: PictureFixtures.describer(reader: reader))
            XCTAssertEqual(message, PictureWording.finished(described: 1, left: 0, unreadable: 1))
            XCTAssertEqual(reader.askedCount, 1)
            let saved = try XCTUnwrap(PictureDescriptionStore.read(from: book.tmbDirectory).record?.pictures.first)
            let expected = start + PictureMarkdown.weaving(blank) { _ in saved } + end
            XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), Data(expected.utf8))
            let described = try readExport(XCTUnwrap(library.bookByID(book.id)), missing: 1, silent: 0)
            XCTAssertEqual(described.images.first?.words, "Platform plan")
            XCTAssertTrue(described.images.last?.words.contains("Quarterly sales") == true)
            try assertNoPictureFile(image, in: book)
        }
    }

    /// The editor removed a picture and the chapter line, changed another
    /// picture's note, and kept two copies of one. Only that one is read.
    /// Check what a later sync would send as well as what this reader sees.
    @MainActor
    func testDescribeAnEditedBookKeepsEveryOtherByteAndItsSyncHistory() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let image = try chart()
        let url = try writePictureEPUB(chapters: [
            """
            <p>Original words.</p><img src="../images/deleted.png"/>
            <img src="../images/plan.png"/><img src="../images/chart.png"/>
            """
        ], pictures: [
            "chart.png": image, "deleted.png": try DrawnPictures.plainPNG(width: 90, height: 90),
            "plan.png": try DrawnPictures.plainPNG(width: 100, height: 100)
        ])
        var book = try makePictureBook(holding: url, format: .epub, suffix: "epub")
        let plan = PictureMarkdown.notingUndescribed("![](<../images/plan.png>)", words: { _ in "No words." })
            .markdown.replacingOccurrences(of: "No words", with: "My station plan")
        let chart = "![](<../images/chart.png>)"
        let note = PictureMarkdown.notingUndescribed(chart, words: { _ in "No words." }).markdown
        // A nonconsecutive number, a repeated line and a pasted full
        // comment expose any attempt to regenerate the edited book.
        let term = Equation.token("x", "mi")
        let data = Data(term.mathML.utf8).base64EncodedString()
        let start = "\u{feff}My  own\tintroduction. See x<!-- math: 42 -->.\n\n\(plan)\n\n"
        let end = "\n\nNew ending.  \(term.markdown)\n\n<!-- math 42: \(data) -->\r\n<!-- math 42: \(data) -->\n"
        let before = start + note + " then " + chart + end
        let earlier = try setEdit(before, of: &book)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let describer = PictureFixtures.describer(reader: reader)
        let message = await library.describePictures(of: book, describer: describer)
        XCTAssertEqual(message, PictureWording.finished(described: 1, left: 0))
        XCTAssertEqual(reader.askedCount, 1)
        let record = try XCTUnwrap(PictureDescriptionStore.read(from: book.tmbDirectory).record)
        XCTAssertEqual(record.pictures.map(\.digest), [BookPicture.digest(of: image)])
        let description = try XCTUnwrap(record.pictures.first)
        let made = PictureMarkdown.weaving(chart) { _ in description }
        let expected = start + made + " then " + made + end
        let cache = MarkdownCacheService.cacheURL(for: book)
        XCTAssertEqual(try Data(contentsOf: cache), Data(expected.utf8))
        let updated = try XCTUnwrap(library.library.books.first)
        let working = try ContentMarkdown.cacheText(from: Data(contentsOf: cache), at: cache, tables: updated.tableReading)
        let page = try MarkdownDocParser.parseChapterWithStructure(markdown: working)
        XCTAssertEqual(page.structure.equations.count, 2)
        XCTAssertEqual(updated.totalWordCount, BookContentIndex.build(fromChapters: [page.chapter], format: updated.format).totalWordCount)
        let edit = try XCTUnwrap(updated.editedText)
        // Export reads the saved edit, including its correction, without
        // reviving a deleted picture or disturbing what will travel.
        let exported = try readExport(updated, missing: 0, silent: 0).images
        XCTAssertEqual(exported.count, 3)
        XCTAssertEqual(Set(exported.map(\.file)).count, 2)
        XCTAssertTrue(exported.first?.words.contains("My station plan") == true)
        XCTAssertEqual(exported.dropFirst().map(\.bytes), [image, image])
        XCTAssertTrue(exported.dropFirst().allSatisfy { $0.words.contains("Quarterly sales") })
        XCTAssertEqual(edit.cacheDigest, FileFingerprint(of: cache, hasher: .md5)?.digest)
        XCTAssertEqual(edit.cacheDigest, updated.textCacheFingerprint?.cache.digest)
        XCTAssertEqual(edit.writtenOver?.first, earlier.digest)
        guard case .published = await OffMainWork.run({ EditedTextTravel.reconcile(updated) }) else {
            return XCTFail("The described edit did not travel.")
        }
        let sent = try XCTUnwrap(EditedTextTravel.read(in: book.tmbDirectory))
        XCTAssertEqual(sent.text.map { Data($0.utf8) }, Data(expected.utf8))
        XCTAssertEqual(sent.writtenOver?.first, earlier.digest)
        _ = await library.describePictures(of: updated, describer: describer)
        XCTAssertEqual(library.library.books.first?.editedText, edit)
        XCTAssertEqual(try Data(contentsOf: cache), Data(expected.utf8))
    }

    /// An editor's save may reach content.md ahead of the edit record.
    /// Wait for that save to be taken before doing any work on its links.
    @MainActor
    func testAnUnrecordedSaveCannotSupplyPictures() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let url = try makeSandboxDirectory("Draft").appendingPathComponent("Times.md")
        try Data("Original words.".utf8).write(to: url)
        var book = try makePictureBook(holding: url, format: .markdown, suffix: "md")
        try setText("Original words.", of: &book)
        let bytes = Data("Work in progress. ![](data:image/png;base64,\(try chart().base64EncodedString()))".utf8)
        let cache = MarkdownCacheService.cacheURL(for: book)
        try SavedFile.write(bytes, to: cache)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let message = await library.describePictures(of: book, describer: PictureFixtures.describer(reader: reader))
        XCTAssertEqual(message, PictureWording.failed(EditedTextKept(bookTitle: book.title).localizedDescription))
        XCTAssertEqual(reader.askedCount, 0)
        XCTAssertNil(PictureDescriptionStore.read(from: book.tmbDirectory).record)
        XCTAssertEqual(try Data(contentsOf: cache), bytes)
    }

    /// A file can change under an edit before the request or while its
    /// pictures are read. Never publish captions for the other edition.
    @MainActor
    func testAnEditCannotDescribeAReplacementBook() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let name = "../images/chart.png"
        let first = try writePictureEPUB(chapters: ["<img src=\"\(name)\"/>"], pictures: ["chart.png": try chart()])
        let next = try writePictureEPUB(chapters: ["<p>Second edition</p><img src=\"\(name)\"/>"],
                                        pictures: ["chart.png": try DrawnPictures.plainPNG(width: 150, height: 150)])
        let replacement = try Data(contentsOf: next)
        for beforehand in [true, false] {
            var book = try makePictureBook(holding: first, format: .epub, suffix: "epub")
            let text = "My heading. ![](<\(name)>)\n"
            _ = try setEdit(text, of: &book)
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: [book])
            let url = book.bookFileURL
            if beforehand { try replacement.write(to: url, options: .atomic) }
            let reader = ScriptedEvidenceReader { _, _ in
                if !beforehand { try replacement.write(to: url, options: .atomic) }
                return PictureFixtures.chart
            }
            let result = await library.describePictures(of: book, describer: PictureFixtures.describer(reader: reader))
            XCTAssertEqual(result, PictureWording.failed(PictureWording.tryAgain))
            XCTAssertEqual(reader.askedCount, beforehand ? 0 : 1)
            XCTAssertNil(PictureDescriptionStore.read(from: book.tmbDirectory).record)
            // The export must not pair this edit with a new chart that
            // happens to have the very same relative name.
            let outcome = try exportPictureBook(book, by: EPUBExportWriter())
            XCTAssertEqual(outcome.failures, [])
            XCTAssertEqual(outcome.pictureLosses.map(\.count), [1])
            let exported = try EPUBParser.prepareBook(url: XCTUnwrap(outcome.exported.first))
            let words = exported.chapters.map(\.markdown).joined()
            XCTAssertTrue(words.contains("My heading"))
            XCTAssertTrue(PictureMarkdown.images(in: words).isEmpty)
            XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), Data(text.utf8))
        }
    }

    /// Closing the editor makes a saved text eligible. Deleting all its
    /// pictures must never trigger the old-reader refresh.
    @MainActor
    func testOpenEditorAndADeletionNeverRestorePictures() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let file = try writePictureEPUB(chapters: ["<p>Original</p><img src=\"../images/chart.png\"/>"],
                                        pictures: ["chart.png": try chart()])
        var book = try makePictureBook(holding: file, format: .epub, suffix: "epub")
        let text = "My words alone.\n"
        _ = try setEdit(text, of: &book)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ScriptedEvidenceReader.finding(PictureFixtures.chart)
        let describer = PictureFixtures.describer(reader: reader)
        let files = try XCTUnwrap(book.textCacheFingerprint)
        let sessions = BookTextEditSessions.shared
        let baseline = BookTextBaseline(source: files.source, cache: files.cache)
        sessions.begin(book.id, BookTextEditSessions.Session(baseline: baseline, report: { _, _ in }))
        let active = await library.describePictures(of: book, describer: describer)
        sessions.end(book.id)
        XCTAssertEqual(active, PictureWording.textEdited)
        XCTAssertEqual(active, "Finish editing this book’s text, then try again.")
        let closed = await library.describePictures(of: book, describer: describer)
        XCTAssertEqual(closed, PictureWording.nothingToDescribe)
        XCTAssertEqual(reader.askedCount, 0)
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), Data(text.utf8))
        XCTAssertNil(PictureDescriptionStore.read(from: book.tmbDirectory).record)
    }

    /// Try to add a saved caption to one particular edition of the text.
    @MainActor
    private func rewriteEdit(in model: LibraryViewModel, book: Book, digest: String, picture: String) async -> Bool {
        await withCheckedContinuation { continuation in
            let started = model.rewriteText(
                afterDescribingPicturesOf: book, from: .pictureEdit(digest: digest, references: [0: picture])
            ) { left in
                continuation.resume(returning: !left)
            }
            if !started { continuation.resume(returning: false) }
        }
    }

    /// The command queued a regular re-read, but the user saved and
    /// closed Edit Text before that request reached the writer.
    @MainActor
    func testOrdinaryPictureRewriteCannotDropANewEdit() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let file = try makeSandboxDirectory("InFlight").appendingPathComponent("Test.html")
        try Data("<p>Original words.</p>".utf8).write(to: file)
        var book = try makePictureBook(holding: file, format: .html, suffix: "html")
        let text = "A new paragraph the reader saved."
        let copy = try setEdit(text, of: &book)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let kept = await withCheckedContinuation { continuation in
            let started = library.rewriteText(afterDescribingPicturesOf: book) { left in
                continuation.resume(returning: left)
            }
            if !started { continuation.resume(returning: false) }
        }
        XCTAssertTrue(kept)
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), Data(text.utf8))
        XCTAssertEqual(EditedTextTravel.read(in: book.tmbDirectory), copy)
        XCTAssertEqual(library.bookByID(book.id)?.editedText, book.editedText)
    }

    /// A reader can save through a symbolic link. A caption must not
    /// detach that link, even when it points at the expected bytes.
    @MainActor
    func testPictureRewriteKeepsTheEditorsLink() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let folder = try makeSandboxDirectory("Linked text")
        let file = folder.appendingPathComponent("Test.html")
        try Data("<p>Original</p>".utf8).write(to: file)
        var book = try makePictureBook(holding: file, format: .html, suffix: "html")
        let saved = try setEdit("A draft. ![](<plan.png>)\n", of: &book)
        let digest = try XCTUnwrap(saved.digest)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let target = folder.appendingPathComponent("My draft.md")
        try FileManager.default.moveItem(at: cache, to: target)
        try FileManager.default.createSymbolicLink(at: cache, withDestinationURL: target)
        let description = PictureFixtures.machine("ab", "A crossing.")
        try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [description]), into: book.tmbDirectory)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let result = await rewriteEdit(in: library, book: book, digest: digest, picture: description.digest)
        XCTAssertFalse(result)
        XCTAssertEqual(EditedTextTravel.read(in: book.tmbDirectory), saved)
        let later = Data("New words.".utf8)
        try SavedFile.write(later, to: target)
        XCTAssertEqual(try Data(contentsOf: cache), later)
    }

    /// A failed record write or a listener saving newer words must leave
    /// the user's text, its sync copy, their place and their bookmark intact.
    @MainActor
    func testPictureRewriteRollsBackOrLeavesALaterSaveAlone() async throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let file = try makeSandboxDirectory("PictureEdit").appendingPathComponent("Test.html")
        try Data("<p>Original</p>".utf8).write(to: file)
        for lateSave in [false, true] {
            var book = try makePictureBook(holding: file, format: .html, suffix: "html")
            let text = "My own words. ![](<plan.png>)\n"
            let copy = try setEdit(text, of: &book)
            let digest = try XCTUnwrap(copy.digest)
            book.readingPosition = ReadingPosition(characterOffset: 3)
            book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 4)]
            let description = PictureFixtures.machine("ab", "A crossing.")
            try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [description]), into: book.tmbDirectory)
            let cache = MarkdownCacheService.cacheURL(for: book)
            let latest = lateSave ? text + "A later save." : text
            if lateSave {
                try SavedFile.write(Data(latest.utf8), to: cache)
            } else {
                // Prevent a record commit after the text has been written.
                try FileManager.default.createDirectory(
                    at: TextMouthPaths.bookInfoPath(in: book.tmbDirectory), withIntermediateDirectories: false
                )
            }
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: [book])
            let result = await rewriteEdit(in: library, book: book, digest: digest, picture: description.digest)
            XCTAssertFalse(result)
            XCTAssertEqual(try Data(contentsOf: cache), Data(latest.utf8))
            XCTAssertEqual(EditedTextTravel.read(in: book.tmbDirectory), copy)
            let saved = try XCTUnwrap(library.library.books.first)
            XCTAssertEqual(saved.editedText, book.editedText)
            XCTAssertEqual(saved.readingPosition, book.readingPosition)
            XCTAssertEqual(saved.bookmarks, book.bookmarks)
        }
    }

    // MARK: - Binary Office

    /// A PNG record and its file entry. Word can embed it beside the
    /// drawing. PowerPoint can instead point into the Pictures stream.
    private func officeArt(
        _ data: Data, delayed: Bool, id: [UInt8] = (1...16).map(UInt8.init)
    ) -> (entry: [UInt8], picture: [UInt8]) {
        let payload = (delayed ? id + id : id) + [0xFF] + Array(data)
        let png = PPTDeckBuilder.record(0xF01E, instance: delayed ? 0x6E1 : 0x6E0, payload)
        var header: [UInt8] = [6, 6] + id + [0xFF, 0]
        header += WordDocumentBuilder.le32(png.count) + WordDocumentBuilder.le32(1)
        header += WordDocumentBuilder.le32(delayed ? 0 : 0xFFFF_FFFF) + [0, 0, 0, 0]
        let entry = PPTDeckBuilder.record(0xF007, version: 2, instance: 6, delayed ? header : header + png)
        return (entry, png)
    }

    /// The character at the anchor points at an inline PICF. Its file
    /// entry follows the shape that holds the author's description.
    @MainActor
    func testWord97InlinePictures() async throws {
        let image = try chart()
        var builder = WordDocumentBuilder()
        /// Append a drawing to Data and return the special run that names it.
        func picture(_ words: String?, file: [UInt8]) -> WordDocumentBuilder.Run {
            var run = WordDocumentBuilder.Run("\u{1}")
            run.isSpecial = true
            run.extraModifiers = WordDocumentBuilder.le16(WordSprm.pictureLocation) + WordDocumentBuilder.le32(builder.dataStream.count)
            var shape = PPTDeckBuilder.record(0xF00A, version: 2, instance: 75, [UInt8](repeating: 0, count: 8))
            if let words {
                let text: [UInt8] = words.utf16.flatMap { WordDocumentBuilder.le16(Int($0)) } + [0, 0]
                let attributes = WordDocumentBuilder.le16(0x8381) + WordDocumentBuilder.le32(text.count) + text
                shape += PPTDeckBuilder.record(0xF00B, version: 3, instance: 1, attributes)
            }
            let contents = PPTDeckBuilder.container(0xF004, shape) + file
            let header = WordDocumentBuilder.le32(68 + contents.count) + [68, 0, 100, 0]
            builder.dataStream += header + [UInt8](repeating: 0, count: 60) + contents
            return run
        }
        // Earlier texts used the file's UID, so give each entry its own.
        let map = try platformPlan()
        let plan = picture("Platform plan", file: officeArt(map, delayed: false, id: (17...32).map(UInt8.init)).entry)
        let chart = picture(nil, file: officeArt(image, delayed: false).entry)
        let missing = picture(nil, file: [])
        builder.paragraphs = [.init(runs: [.init("Timetable "), plan, .init(" then "), chart, .init(" then "), missing])]
        let url = try makeSandboxDirectory("Word").appendingPathComponent("Test.doc")
        try builder.build().write(to: url)
        let book = try makePictureBook(holding: url, format: .doc, suffix: "doc")
        try await checkPictures(in: book, image: image, plan: map)
        let earlierName = (1...16).map { String($0, radix: 16) }.joined(separator: "-")
        let source = try OfficeArtPictures(at: url)
        XCTAssertEqual(source.bytes(atPath: earlierName), image)
        XCTAssertNil(source.bytes(atPath: "inline\(Int.max)"))
    }

    /// The slide names the first file by number. A second shape names
    /// a slot beyond the end of the drawing group's store.
    @MainActor
    func testPowerPoint97Pictures() async throws {
        let image = try chart()
        let art = officeArt(image, delayed: true)
        var deck = PPTDeckBuilder()
        let store = PPTDeckBuilder.container(0xF001, instance: 1, art.entry)
        deck.drawingGroup = PPTDeckBuilder.container(0x040B, PPTDeckBuilder.container(0xF000, store))
        let frame = PPTDeckBuilder.record(0xF00A, version: 2, instance: 75, [UInt8](repeating: 0, count: 8))
        let property = PPTDeckBuilder.record(0xF00B, version: 3, instance: 1, [4, 65, 2, 0, 0, 0])
        deck.slides = [.init(shapes: [
            .textbox(.init(PPTRawText.otherType, "Timetable")), .described("Platform plan"),
            .described(nil), .raw(PPTDeckBuilder.container(0xF004, frame + property)),
        ])]
        let built = deck.stream()
        var file = CompoundFileBuilder()
        file.streams = [
            ("PowerPoint Document", built.bytes), ("Current User", deck.currentUser(editOffset: built.layout.editOffset)),
            ("Pictures", art.picture),
        ]
        let url = try makeSandboxDirectory("PowerPoint").appendingPathComponent("Test.ppt")
        try file.build().data.write(to: url)
        let book = try makePictureBook(holding: url, format: .slides, suffix: "ppt")
        try await checkPictures(in: book, image: image, plan: image)
    }

    /// Saved Word XML may still have a .doc extension. Use both names
    /// and require a single embedded binary for each VML reference.
    @MainActor
    func testWord2003XMLPictures() async throws {
        let image = try chart()
        let plan = try platformPlan()
        let folder = try makeSandboxDirectory("Word XML")
        let xml = """
            <w:wordDocument xmlns:w="http://schemas.microsoft.com/office/word/2003/wordml"
                xmlns:v="urn:schemas-microsoft-com:vml">
            <w:body><w:p><w:r><w:t>Timetable </w:t></w:r>
            <w:r><w:pict><w:binData w:name="wordml://map.png">\(plan.base64EncodedString())</w:binData>
            <v:shape alt="Platform plan"><v:imagedata src="wordml://map.png"/></v:shape></w:pict></w:r>
            <w:r><w:t> then </w:t></w:r><w:r><w:pict>
            <w:binData w:name="wordml://01.png">
            <![CDATA[\(image.base64EncodedString())]]>
            </w:binData>
            <v:shape><v:imagedata src="wordml://01.png"/></v:shape></w:pict></w:r>
            <w:r><w:t> then </w:t></w:r><w:r><w:pict>
            <v:shape><v:imagedata src="wordml://02.png"/></v:shape></w:pict></w:r>
            </w:p></w:body></w:wordDocument>
            """
        for (format, suffix) in [(BookFormat.wordml, "xml"), (.doc, "doc")] {
            let file = folder.appendingPathComponent("Test." + suffix)
            try Data(xml.utf8).write(to: file)
            let book = try makePictureBook(holding: file, format: format, suffix: suffix)
            try await checkPictures(in: book, image: image, plan: plan)
        }
        let duplicate = folder.appendingPathComponent("Duplicate.xml")
        let repeated = xml.replacingOccurrences(
            of: "</w:binData>", with: #"</w:binData><w:binData w:name="wordml://01.png">YQ==</w:binData>"#
        )
        try Data(repeated.utf8).write(to: duplicate)
        XCTAssertNil(try WordMLPictures(at: duplicate).bytes(atPath: "wordml://01.png"))
        XCTAssertNil(WordMLPictures.path(ofPictureAt: "file:///elsewhere.png", inDocument: ""))
    }

    // MARK: - Rich Text

    /// RTF writes a picture in pairs of hex digits unless it uses \bin.
    private func pictureHex(_ picture: Data) -> String {
        picture.map { $0.zeroPadded(toDigits: 2, hexadecimal: true) }.joined()
    }

    /// The description in a separate property group contributes no bytes.
    private func richTextPlan(_ plan: Data) -> String {
        #"{\pict{\*\picprop{\sp{\sn wzDescription}{\sv Platform plan}}}\pngblip \#(pictureHex(plan))}"#
    }

    /// A Word picture's description lives in a nested property group.
    /// The second is untagged and the third has no usable bytes.
    @MainActor
    func testRichTextHexAndBinaryPictures() async throws {
        let image = try chart()
        let plan = try platformPlan()
        let prefix = #"{\rtf1\ansi Timetable \#(richTextPlan(plan)) then "#
        let folder = try makeSandboxDirectory("Rich Text")
        for binary in [false, true] {
            let file = folder.appendingPathComponent("Test.rtf")
            var data = Data(prefix.utf8)
            if binary {
                data.append(Data("{\\pict\\pngblip\\bliptag-901\\bin\(image.count) ".utf8))
                data.append(image)
            } else {
                data.append(Data("{\\pict{\\*\\blipuid abcdef}\\pngblip \(pictureHex(image))".utf8))
            }
            data.append(Data(#"} then {\pict\bliptag258\pngblip 0}\par}"#.utf8))
            try data.write(to: file)
            let book = try makePictureBook(holding: file, format: .rtf, suffix: "rtf")
            try await checkPictures(in: book, image: image, plan: plan)
        }
        let cut = folder.appendingPathComponent("Cut.rtf")
        try Data(#"{\rtf1{\pict\bliptag9\bin2147483647 a}"#.utf8).write(to: cut)
        XCTAssertNil(try RichTextPictures(at: cut, format: .rtf).bytes(atPath: "9"))
    }

    /// Word can wrap a picture, put it in a floating shape, or repeat
    /// the tag of another picture. Each group has its own bytes.
    func testRichTextPicturesUseTheDataGroup() throws {
        let file = try makeSandboxDirectory("Shapes").appendingPathComponent("Shapes.rtf")
        let text = #"{\rtf1\ansi Before {\*\shppict{\pict\pngblip 01}} after.\par "#
            + #"{\shp{\*\shpinst{\sp{\sn pib}{\sv {\pict\pngblip 02}}}}} Floating.\par "#
            + #"{\pict\bliptag77 03} Then {\pict\bliptag77 04} End {\pict\bliptag9 05}\par}"#
        try Data(text.utf8).write(to: file)
        let ordinary = try DocumentHTMLReader.extract(from: file, bookFormat: .rtf).markdown
        XCTAssertEqual(PictureMarkdown.images(in: ordinary).map(\.destination), ["", "", "77", "77", "9"])
        let named = try PictureMarkdown.$includeNames.withValue(true) {
            try DocumentHTMLReader.extract(from: file, bookFormat: .rtf).markdown
        }
        let source = try RichTextPictures(at: file, format: .rtf)
        let bytes = PictureMarkdown.images(in: named).compactMap { source.bytes(atPath: $0.destination) }
        XCTAssertEqual(bytes, [Data([1]), Data([2]), Data([3]), Data([4]), Data([5])])
        // An edited book can still use a tag from the ordinary import.
        XCTAssertNil(source.bytes(atPath: "77"))
        XCTAssertEqual(source.bytes(atPath: "9"), Data([5]))
    }

    /// A Cocoa rich text package names an attachment beside TXT.rtf.
    /// A symbolic link outside the package cannot stand in for one.
    @MainActor
    func testRichTextAttachments() async throws {
        let image = try chart()
        let parent = try makeSandboxDirectory("Attachments")
        let folder = parent.appendingPathComponent("Test.rtfd")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let plan = try platformPlan()
        let source = #"{\rtf1\ansi\ansicpg1252 Timetable \#(richTextPlan(plan)) then {{\NeXTGraphic chart.png \width80 }¬} then {{\NeXTGraphic gone.png \width80 }¬}\par}"#
        let pieces = source.components(separatedBy: "¬").map { Data($0.utf8) }
        try Data(pieces.joined(separator: [0xAC])).write(to: folder.appendingPathComponent("TXT.rtf"))
        try image.write(to: folder.appendingPathComponent("chart.png"))
        let book = try makePictureBook(holding: folder, format: .rtfd, suffix: "rtfd")
        try await checkPictures(in: book, image: image, plan: plan)
        let outside = parent.appendingPathComponent("other.png")
        try image.write(to: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("gone.png"), withDestinationURL: outside)
        let pictures = try RichTextPictures(at: folder, format: .rtfd)
        XCTAssertNil(pictures.bytes(atPath: "gone.png"))
        XCTAssertNil(pictures.bytes(atPath: "../other.png"))
    }

    // MARK: - Office

    /// A traversal, a link to another file and two records claiming
    /// the same data ID must never select a plausible but wrong image.
    func testBrokenOfficeReferencesStayBroken() throws {
        let links = """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            <Relationship Id="link" Type="kind/image" Target="media/chart.png" TargetMode="External"/>
            <Relationship Id="up" Type="kind/image" Target="../../word/media/chart.png"/>
            <Relationship Id="text" Type="kind/header" Target="media/chart.png"/>
            </Relationships>
            """
        let metadata = IWorkFixtureObject(900, 11006, [
            .message(4, [.int(1, 56), .string(4, "plan.png")]),
            .message(4, [.int(1, 56), .string(4, "chart.png")]),
            .message(4, [.int(1, 57), .string(4, "../word/media/chart.png")]),
        ])
        let bytes = try chart()
        let file = try makeTemporaryZip(prefix: "BrokenLinks", entries: [
            "word/_rels/document.xml.rels": Data(links.utf8), "word/media/chart.png": bytes,
            "Index/Metadata.iwa": Data(IWorkFixture.iwa([metadata])), "Data/chart.png": bytes, "Data/plan.png": bytes,
        ])
        defer { try? FileManager.default.removeItem(at: file) }
        let word = try OfficePictures(at: file, format: .docx)
        for name in ["link", "up", "text"] { XCTAssertNil(word.bytes(atPath: name)) }
        let pages = try OfficePictures.iWork(at: file)
        for name in ["data56", "data57"] { XCTAssertNil(pages.bytes(atPath: name)) }
        let text = try OfficePictures(at: file, format: .odt)
        XCTAssertNil(text.bytes(atPath: "%2E%2E/Data/chart.png"))
        XCTAssertNil(OfficePictures.path(ofPictureAt: "https://example.org/chart.png", inDocument: ""))
    }

    /// A caption on the drawing belongs to the single picture it wraps.
    /// A note can reuse an ID from the body for another picture.
    func testWordKeepsTheDrawingCaptionWithItsOwnRelationshipForExport() throws {
        var drawing = DOCXDrawing(isVML: false, firstBox: 0)
        drawing.readDrawingML("docPr", attributes: ["descr": "A & B"], extensionOf: nil)
        drawing.readDrawingML("pic", attributes: [:], extensionOf: nil)
        drawing.readDrawingML("cNvPr", attributes: ["descr": "A duplicate"], extensionOf: nil)
        drawing.readDrawingML("blip", attributes: ["r:embed": "rId7"], extensionOf: nil)
        XCTAssertEqual(drawing.words, ["A & B"])
        try PictureMarkdown.withExportNames {
            let words = try XCTUnwrap(drawing.words.first)
            let image = PictureMarkdown.image(of: words, inWordPart: "word/footnotes.xml")
            XCTAssertEqual(image, #"![A \& B](<word/footnotes.xml#rId7>)"#)
            XCTAssertEqual(PictureMarkdown.element(words), #"<img alt="A &amp; B" src="rId7">"#)
        }
        XCTAssertEqual(drawing.words, ["A & B"])
    }

    /// The document and the slide both use relationships, but the slide's
    /// reader has resolved its IDs by the time the command sees its text.
    @MainActor
    func testWordAndPowerPointPictures() async throws {
        let pictures = [("plan", "Platform plan"), ("chart", ""), ("gone", "")]
        let paragraphs = pictures.map { id, words in
            """
            <w:p><w:r><w:drawing><pic:pic><pic:nvPicPr><pic:cNvPr descr="\(words)"/></pic:nvPicPr>\
            <pic:blipFill><a:blip r:embed="\(id)"/></pic:blipFill></pic:pic></w:drawing></w:r></w:p>
            """
        }
        let runs = paragraphs.joined()
        let document = """
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
            xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" \(Self.pptxNamespaces)>\
            <w:body><w:p><w:r><w:t>Timetable</w:t></w:r></w:p>\(runs)</w:body></w:document>
            """
        let links = pptxRelationshipsXML(pictures.map { ($0.0, "image", "media/\($0.0).png") })
        try await checkArchive([
            "word/document.xml": Data(document.utf8), "word/_rels/document.xml.rels": Data(links.utf8),
        ], folder: "word/media/", format: .docx, suffix: "docx")

        // A missing image in a footnote uses the same ID as the body.
        // Both the placeholder and the working image must survive.
        let reference = #"<w:p><w:r><w:footnoteReference w:id="1"/></w:r></w:p>"#
        let empty = try XCTUnwrap(paragraphs.dropFirst().first)
        let withNote = document.replacingOccurrences(of: runs, with: paragraphs.prefix(2).joined() + reference)
        let note = """
            <w:footnotes xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
            xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" \(Self.pptxNamespaces)>\
            <w:footnote w:id="1">\(empty)</w:footnote></w:footnotes>
            """
        let missing = pptxRelationshipsXML([("chart", "image", "media/missing.png")])
        let image = try chart()
        let package = try makeTemporaryZip(prefix: "Footnote", entries: [
            "word/document.xml": Data(withNote.utf8), "word/_rels/document.xml.rels": Data(links.utf8),
            "word/footnotes.xml": Data(note.utf8), "word/_rels/footnotes.xml.rels": Data(missing.utf8),
            "word/media/chart.png": image,
        ])
        defer { try? FileManager.default.removeItem(at: package) }
        let book = try makePictureBook(holding: package, format: .docx, suffix: "docx")
        try await checkPictures(in: book, image: image)
        let ambiguous = try OfficePictures(at: package, format: .docx)
        XCTAssertNil(ambiguous.bytes(atPath: "chart"), "An old edit cannot tell one chart from the other.")

        let shapes = pictures.map { id, words in
            pptxPicture(description: words).replacingOccurrences(
                of: "<p:blipFill/>", with: "<p:blipFill><a:blip r:embed=\"\(id)\"/></p:blipFill>"
            )
        }.joined()
        let slide = pptxSlideXML(pptxTitle("Timetable") + shapes)
        let parts = pptxParts(slides: [slide], overrides: [
            "ppt/slides/_rels/slide1.xml.rels": links.replacingOccurrences(of: "media/", with: "../media/"),
        ])
        try await checkArchive(parts, folder: "ppt/media/", format: .slides, suffix: "pptx")
    }

    /// Text and slides keep a relative URI. Both lead to the same part.
    @MainActor
    func testOpenDocumentPictures() async throws {
        let frames = ["plan", "chart", "gone"].map { name in
            let words = name == "plan" ? "<svg:desc>Platform plan</svg:desc>" : ""
            return """
                <draw:frame xmlns:xlink="http://www.w3.org/1999/xlink">\
                <draw:image xlink:href="./Pictures/\(name).png"/>\(words)</draw:frame>
                """
        }.joined()
        let text = odfContent(body: "<text:p>Timetable</text:p><text:p>\(frames)</text:p>")
        try await checkArchive(["content.xml": Data(text.utf8)], folder: "Pictures/", format: .odt, suffix: "odt")
        let slides = odpContentXML(odpPage(odpFrame("<text:p>Timetable</text:p>") + frames))
        try await checkArchive(["content.xml": Data(slides.utf8)], folder: "Pictures/", format: .slides, suffix: "odp")
    }

    /// A flat OpenDocument keeps the bytes in the frame. An earlier
    /// described frame and split CDATA must not shift the picture key.
    @MainActor
    func testInlineOpenDocumentPictures() async throws {
        let folder = try makeSandboxDirectory("OpenDocument")
        let image = try chart()
        let plan = try platformPlan()
        let encoded = image.base64EncodedString()
        let frames = """
            <draw:frame><draw:image><office:binary-data>\(plan.base64EncodedString())</office:binary-data></draw:image>\
            <svg:desc>Platform plan</svg:desc></draw:frame>\
            <draw:frame><draw:image><office:binary-data>\(encoded.prefix(3)) \
            <![CDATA[\(encoded.dropFirst(3))]]></office:binary-data></draw:image></draw:frame>\
            <draw:frame><draw:image><office:binary-data>**</office:binary-data></draw:image></draw:frame>
            """
        let text = odfContent(body: "<text:p>Timetable</text:p><text:p>\(frames)</text:p>")
        let slides = odpContentXML(odpPage(odpFrame("<text:p>Timetable</text:p>") + frames))
        for (xml, format, suffix) in [(text, BookFormat.odt, "odt"), (slides, .slides, "odp")] {
            let flat = folder.appendingPathComponent("Test.f" + suffix)
            try Data(xml.replacingOccurrences(of: "office:document-content", with: "office:document").utf8).write(to: flat)
            let archive = try makeTemporaryZip(prefix: "Embedded", entries: ["content.xml": Data(xml.utf8)])
            defer { try? FileManager.default.removeItem(at: archive) }
            for (file, ext) in [(flat, "f" + suffix), (archive, suffix)] {
                let book = try makePictureBook(holding: file, format: format, suffix: ext)
                let plain = try XCTUnwrap(MarkdownCacheService.extractedText(for: book, includesPages: true))
                XCTAssertFalse(plain.markdown.contains("#odf-image-"))
                XCTAssertFalse(plain.markdown.contains(String(encoded.prefix(32))))
                try await checkPictures(in: book, image: image, plan: plan)
            }
        }
    }

    /// The same image objects anchored in Pages, on a Keynote slide and
    /// beside a Numbers sheet. The preferred names deliberately disagree.
    @MainActor
    func testPagesKeynoteAndNumbersPictures() async throws {
        let images = [
            IWorkFixtureObject(320, 3005, [.message(1, [.string(8, "Platform plan")]), .reference(11, 56)]),
            IWorkFixtureObject(321, 3005, [.message(1, []), .reference(11, 57)]),
            IWorkFixtureObject(322, 3005, [.message(1, []), .reference(11, 58)]),
        ]
        let metadata = IWorkFixtureObject(900, 11006, [
            .message(4, [.int(1, 56), .string(4, "plan.png")]),
            .message(4, [.int(1, 57), .string(3, "plan.png"), .string(4, "chart.png")]),
            .message(4, [.int(1, 58), .string(4, "gone.png")]),
        ])
        let pages = [
            IWorkFixture.pagesDocument(body: 100),
            IWorkFixture.storage(100, "Timetable\u{FFFC}\u{FFFC}\u{FFFC}", attachments: [(9, 301), (10, 302), (11, 303)]),
            IWorkFixtureObject(301, 2003, [.reference(1, 320)]), IWorkFixtureObject(302, 2003, [.reference(1, 321)]),
            IWorkFixtureObject(303, 2003, [.reference(1, 322)]),
        ]
        let keynote = IWorkFixture.show(nodes: [11]) + IWorkFixture.slide(node: 11, title: "Timetable", drawables: [320, 321, 322])
        let numbers = [
            IWorkFixtureObject(1, 1, [.reference(1, 50)]),
            IWorkFixtureObject(50, 2, [.string(1, "Timetable"), .reference(2, 320), .reference(2, 321), .reference(2, 322)]),
        ]
        for (format, suffix, objects) in [(BookFormat.iworkPages, "pages", pages), (.iworkKeynote, "key", keynote),
                                           (.iworkNumbers, "numbers", numbers)] {
            try await checkArchive([
                "Index/Document.iwa": Data(IWorkFixture.iwa(objects + images)),
                "Index/Metadata.iwa": Data(IWorkFixture.iwa([metadata])),
            ], folder: "Data/", format: format, suffix: suffix)
        }
    }
}
