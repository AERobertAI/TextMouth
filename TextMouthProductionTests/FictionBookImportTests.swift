import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// FictionBooks (`.fb2`, FMT26) imported end to end, as Open Book and an
/// archive of books import them on both apps. What the reader makes of the
/// markup is `FictionBookReaderTests`'.
final class FictionBookImportTests: XCTestCase {

    /// Imports the archive at `url` as a batch of books, whose packages are
    /// removed when the test ends.
    private func importedBatch(_ url: URL) throws -> ZipImportResult {
        let result = try FileImportService.importZip(from: url)
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        return result
    }

    /// The sample imports as a FictionBook under its own names, keeps the
    /// other details its description gives, and opens with its headings and
    /// words; and the direct reader reads what the cache holds.
    func testAFictionBookImportsAsABook() throws {
        let copy = try copyOfFormatSample("fb2/tariff-office.fb2")
        XCTAssertEqual(BookFormat.detect(from: copy), .fictionBook)
        let imported = try importedForTest(copy)
        let book = imported.book
        XCTAssertTrue(imported.report.isComplete)
        XCTAssertEqual(book.format, .fictionBook)
        XCTAssertEqual(book.title, "The Tariff Office")
        let authors = ["Odile P. Banerjee", "Quayside"]
        XCTAssertEqual(book.author, authors.first)
        XCTAssertEqual(book.authorNames, authors)
        XCTAssertEqual(book.epubLanguage, "en")
        XCTAssertEqual(book.epubPublisher, "Pierhead Press")
        XCTAssertEqual(book.epubPublicationDate, "2026")
        XCTAssertEqual(book.epubISBN, "978-0-00-000000-2")
        var details = NamedDetails(series: "Harbour Tales", number: "2", authors: authors)
        details.translators = ["Bram Oyelaran"]
        details.subjects = ["prose_contemporary"]
        details.bookDescription = "Two clerks and a crate that nobody will sign for."
        XCTAssertEqual(book.details, BookDetails(details))
        XCTAssertTrue(SemanticVersion.isOutdated(stored: "1.2.0", current: ImportedFileMetadata.readerVersion(for: .fictionBook)))

        let cached = try openedContent(of: book)
        XCTAssertEqual(headingLines(of: cached), [
            "1: Odile P. Banerjee. The Tariff Office",
            "1: Part One. Inward", "2: 1", "2: 2. Who Signs?", "3: The rates",
            "1: Part Two. Outward", "2: 3", "3: The Clerk's Round",
            "1: Notes", "2: The office staff",
        ])
        let text = allText(of: cached)
        for words in ["with no papers. Pilar read", "Lamp oil, sealed, 9", "nobody will open.", "still unweighed."] {
            XCTAssertTrue(text.contains(words), "no “\(words)” in \(text)")
        }
        // A note's mark, a picture's data, the blurb, the series, the translator, the original's series, and the style sheet.
        for words in ["[1]", "iVBOR", "Two clerks and a crate", "Harbour Tales", "Oyelaran", "Contes", "margin"] {
            XCTAssertFalse(text.contains(words), "“\(words)” is read")
        }

        // An import reads a table's cells with commas (B26), so the direct reader is asked to.
        let direct = try TableExtraction.$current.withValue(TableExtraction()) { try BookParser.parse(url: copy, format: .fictionBook) }
        XCTAssertEqual(direct.title, book.title)
        XCTAssertEqual(direct.author, book.authorNames.joined(separator: ", "))
        XCTAssertEqual(direct.chapters.map(\.text), cached.chapters.map(\.text))
    }

    /// On both platforms the command can find the same embedded picture by
    /// two names, describe it once and use those words at both places. The
    /// author's caption and unreadable or external sources are left alone.
    func testDescribePicturesReadsEmbeddedFictionBookPictures() throws {
        let file = try makeSandboxDirectory("FictionBook pictures").appendingPathComponent("Charts.fb2")
        let xml = """
        <FictionBook xmlns:l="urn:xlink"><body><section>
        <p>One.</p><image l:href="#chart" alt="The account totals"/>
        <image l:href="#chart"/><p>Two.</p><image l:href="#copy"/>
        <image l:href="#missing"/><image l:href="other#chart"/><image l:href="#bad"/>
        <p>End.</p></section></body>
        <binary id="chart" content-type="image/png">QU
        JD</binary><binary id="copy"><![CDATA[QUJD]]></binary>
        <binary id="bad">QU!JD</binary><binary id="unused">QUJE</binary>
        <binary id="twice">QUJE</binary><binary id="twice">QUJF</binary></FictionBook>
        """
        try Data(xml.utf8).write(to: file)
        let book = try importedForTest(file).book
        XCTAssertTrue(LibraryViewModel.canDescribePictures(of: book))
        let before = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: book, includesPages: true))
        XCTAssertFalse(before.contains("picture: machine"))

        // Bytes are a stand-in. As in the EPUB tests, no recognition runs.
        let bytes = Data("ABC".utf8)
        let prepared = try FictionBookParser.bookAndPictures(url: file)
        let places = prepared.pictures.placesOfPicturesWithoutAlternativeText(in: prepared.book.chapters)
        let place = try XCTUnwrap(places.first)
        XCTAssertEqual(places.map(\.digest), [BookPicture.digest(of: bytes)])
        XCTAssertEqual(prepared.pictures.picture(at: place)?.bytes, bytes)
        XCTAssertNil(prepared.pictures.bytes(atPath: "bad"))
        XCTAssertNil(prepared.pictures.bytes(atPath: "twice"))
        let line = PictureDescription(digest: place.digest, mark: "Image.", text: "Three columns.", createdAt: Date())
        try PictureDescriptionStore.write(PictureDescriptionRecord(pictures: [line]), into: book.tmbDirectory)
        let after = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: book, includesPages: true))
        XCTAssertEqual(after.components(separatedBy: "<!-- picture: machine ").count - 1, 2)
        XCTAssertEqual(after.components(separatedBy: MarkdownLiteral.escaped(line.text)).count - 1, 2)
        XCTAssertTrue(after.contains("The account totals"))
        XCTAssertTrue(after.contains("picture: none"))

        // A replacement at the same address cannot inherit a description.
        let replaced = xml.replacingOccurrences(of: "QU\nJD", with: "QUJE").replacingOccurrences(of: "QUJD", with: "QUJE")
        try Data(replaced.utf8).write(to: file)
        XCTAssertNil(try FictionBookParser.pictures(at: file).picture(at: place))
    }

    /// With the first part's end missing in the sample, the old cache put
    /// Part Two at level two and its first chapter at level three.
    func testAGroupWithoutItsEndKeepsLaterPartsInTheCachedContents() throws {
        let file = try copyOfFormatSample("fb2/tariff-office.fb2")
        let source = try String(contentsOf: file, encoding: .utf8)
        let boundary = "</section>\n<section>\n<title><p>Part Two"
        let range = try XCTUnwrap(source.range(of: boundary))
        let broken = source.replacingCharacters(in: range, with: String(boundary.dropFirst("</section>".count)))
        try Data(broken.utf8).write(to: file)
        let book = try importedForTest(file).book
        let saved = try openedContent(of: book)
        XCTAssertTrue(headingLines(of: saved).contains("1: Part Two. Outward"))
        XCTAssertTrue(headingLines(of: saved).contains("2: 3"))
        XCTAssertTrue(allText(of: saved).contains("still unweighed."))
    }

    /// A FictionBook named like a generic XML file used to be turned away
    /// before its text or its title could be read.
    func testAFictionBookNamedXMLImportsByItsRoot() throws {
        let folder = try makeSandboxDirectory("FictionBook XML")
        let file = folder.appendingPathComponent("Tales.XML")
        try FileManager.default.copyItem(at: formatSampleURL("fb2/harbour-utf8.fb2"), to: file)
        XCTAssertEqual(BookFormat.detect(from: file), .fictionBook)
        let book = try importedForTest(file).book
        XCTAssertEqual(book.format, .fictionBook)
        XCTAssertEqual(book.title, "Harbour Notes")
        XCTAssertFalse(allText(of: try openedContent(of: book)).isEmpty)

        // The element's local name decides, as it does in a .fb2. A title,
        // nested element or comment that happens to name it cannot decide.
        for root in ["<FictionBook/>", "<b:FictionBook xmlns:b='urn:fb2'/>"] {
            XCTAssertEqual(XMLDocumentSniffer.rootKind(of: Data(root.utf8)), .fictionBook)
        }
        XCTAssertEqual(XMLDocumentSniffer.rootKind(of: Data("<!-- FictionBook --><catalog><FictionBook/></catalog>".utf8)), .other)
    }

    /// The other name for a zipped FictionBook used to miss both the
    /// archive branch of Open Book and the list its pickers offer.
    func testFBZOpensAsAZippedFictionBook() throws {
        let file = try makeSandboxDirectory("FictionBook ZIP").appendingPathComponent("Harbour.FBZ")
        try FileManager.default.copyItem(at: formatSampleURL("fb2/harbour-utf8.fb2.zip"), to: file)
        XCTAssertTrue(LibraryViewModel.importsAsArchive(file))
        let result = try importedBatch(file)
        XCTAssertEqual(result.books.map(\.format), [.fictionBook])
        XCTAssertEqual(result.books.map(\.title), ["Harbour Notes"])

        let type = try XCTUnwrap(UTType("com.textmouth.fbz"))
        XCTAssertTrue(type.isDeclared)
        XCTAssertTrue(type.conforms(to: .zip))
        XCTAssertEqual(type.tags[.filenameExtension], ["fbz"])
        XCTAssertTrue(FileImportService.supportedTypes.contains(type))
        let preferred = try XCTUnwrap(UTType(filenameExtension: "fbz"))
        XCTAssertTrue(FileImportService.supportedTypes.contains(preferred))
    }

    /// A zipped book (`.fb2.zip`), as most FictionBooks come, opens as an
    /// archive of one book, and those among an archive's other files are
    /// books of the batch, whatever the capitals of their extension and
    /// whichever encoding they are in.
    func testAZippedFictionBookIsABook() throws {
        let one = try importedBatch(copyOfFormatSample("fb2/harbour-utf8.fb2.zip"))
        XCTAssertEqual(one.books.map(\.format), [.fictionBook])
        XCTAssertEqual(one.books.map(\.title), ["Harbour Notes"])

        let archive = try makeTemporaryZip(prefix: "FictionBookArchive", orderedEntries: [
            TestZIPEntry("Books/harbour.FB2", try Data(contentsOf: formatSampleURL("fb2/harbour-windows-1251.fb2"))),
            TestZIPEntry("Books/tariff.fb2", try Data(contentsOf: formatSampleURL("fb2/tariff-office.fb2"))),
            TestZIPEntry("Books/notes.dat", Data("not a book".utf8)),
        ])
        addTeardownBlock { try? FileManager.default.removeItem(at: archive) }
        let several = try importedBatch(archive)
        XCTAssertEqual(several.books.map(\.title), ["Записки о порте", "The Tariff Office"])
        XCTAssertEqual(several.nonBookFiles.countsByExtension, ["dat": 1])
        let russian = try XCTUnwrap(several.books.first)
        XCTAssertEqual(russian.author, "А. Примеров")
        XCTAssertEqual(russian.epubLanguage, "ru")
        let text = allText(of: try openedContent(of: russian))
        XCTAssertTrue(text.contains("Паром отходит в семь. В кафе столики занимают рано."), text)
    }

    /// Among a batch's files it is a book, but beside an audiobook's tracks,
    /// where it is often the book's own text, the archive is still one
    /// audiobook, as it was before TextMouth read the format.
    func testAFictionBookBesideTracksLeavesThemOneAudiobook() {
        XCTAssertTrue(BookFormat.fictionBook.isBookAmongOtherFiles)
        XCTAssertTrue(LibraryViewModel.holdsOnlyTracks(["Tales/01.mp3", "Tales/02.mp3", "Tales/tales.fb2"]))
        XCTAssertFalse(LibraryViewModel.holdsOnlyTracks(["Tales/tales.fb2"]))
    }

    /// The type the app declares for the extension is XML under its own MIME
    /// type, and Open Book, whose list the iPhone's picker offers too, offers
    /// it, with any other type this system gives such a file.
    func testOpenBookOffersFictionBooks() throws {
        let type = try XCTUnwrap(UTType("com.textmouth.fb2"))
        XCTAssertTrue(type.isDeclared)
        XCTAssertTrue(type.conforms(to: .xml))
        XCTAssertEqual(type.tags[.filenameExtension], ["fb2"])
        XCTAssertEqual(type.preferredMIMEType, "application/x-fictionbook+xml")
        XCTAssertTrue(FileImportService.supportedTypes.contains(type))
        let given = try XCTUnwrap(UTType(filenameExtension: "fb2"))
        XCTAssertTrue(FileImportService.supportedTypes.contains(given), given.identifier)
    }

    /// A file under the name that is damaged, or another kind of file, is
    /// refused with what is wrong with it, an unsafe one in the words a file
    /// inside an EPUB is, and one without words in the words a blank document
    /// is, with nothing left behind, though its description named a book.
    @MainActor
    func testAFictionBookThatCannotBeReadIsRefused() throws {
        let folder = try makeSandboxDirectory("FictionBookRefused")
        let sample = try String(contentsOf: formatSampleURL("fb2/harbour-utf8.fb2"), encoding: .utf8)
        let description = try XCTUnwrap(sample.range(of: "</description>")).upperBound
        let doctype = "<!DOCTYPE FictionBook [<!ENTITY a \"ha\">]>\n<FictionBook "
        for (name, text, sentence) in [
            ("Feed.fb2", "<?xml version=\"1.0\"?><rss><channel/></rss>",
             "This FictionBook is damaged or incomplete: its first element is “rss”, not “FictionBook”. "
                + "Get a fresh copy, then import it again."),
            ("Entities.fb2", sample.replacingOccurrences(of: "<FictionBook ", with: doctype),
             "TextMouth can't safely read the file “Entities.fb2” in this book, because it defines entities of its own. "
                + "Open the book in the program that made it, save it again, then import it again."),
            ("Blank.fb2", String(sample[..<description]) + "<body><section/></body></FictionBook>", "This file has no text to read."),
        ] {
            let url = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            try assertImportRefused(url, saying: sentence)
        }

        // A download that broke off is refused for the reason the XML parser gives.
        let cut = folder.appendingPathComponent("Cut.fb2")
        try Data(sample.utf8.dropLast(200)).write(to: cut)
        var refusal: String?
        XCTAssertThrowsError(try FictionBookParser.prepareBook(url: cut)) { refusal = $0.localizedDescription }
        let sentence = try XCTUnwrap(refusal)
        XCTAssertTrue(sentence.hasPrefix("This FictionBook is damaged or incomplete: "), sentence)
        try assertImportRefused(cut, saying: sentence)
    }
}
