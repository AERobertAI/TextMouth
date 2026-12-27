import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// RTF, RTFD, Word 97-2003, OpenDocument text, and Word 2003 XML documents
/// import as books (FMT13): each format sample, imported from a copy in a
/// folder of the test's own, opens with its headings and text; refusals say
/// what is wrong in the listener's words and leave nothing behind.
final class RichDocumentImportTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// The library folder the refusal tests import into; each test has its own.
    private let folderPath = "Rich Document Import \(UUID().uuidString.prefix(8))"
    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
    }

    // MARK: - Helpers

    /// What one sample should import as and show.
    private struct Expectation {
        /// The sample's path inside `TestData/format-samples`.
        var sample: String
        /// The name the copy is given, or nil to keep the sample's own.
        var copyName: String?
        var format: BookFormat
        /// The title and author the book is listed under.
        var title: String
        var author: String = Book.unknownAuthor
        /// Every heading the reader shows, as "level: text", in order.
        var headings: [String]
        /// Words that must be in the text, and words that must not.
        var contains: [String] = []
        var excludes: [String] = []
    }

    /// Imports a copy of the sample `expected` names and asserts everything
    /// it says: the format, the title and author, every heading with its
    /// level, and the words present and absent.
    private func assertImports(_ expected: Expectation, file: StaticString = #filePath, line: UInt = #line) throws {
        let copy = try copyOfFormatSample(expected.sample, named: expected.copyName)
        let imported = try importedForTest(copy)
        let book = imported.book
        let label = expected.sample

        XCTAssertEqual(book.format, expected.format, label, file: file, line: line)
        XCTAssertEqual(book.title, expected.title, label, file: file, line: line)
        XCTAssertEqual(book.author, expected.author, label, file: file, line: line)

        let content = try openedContent(of: book)
        XCTAssertEqual(headingLines(of: content), expected.headings, label, file: file, line: line)
        let text = allText(of: content)
        for word in expected.contains {
            XCTAssertTrue(text.contains(word), "\(label) lacks “\(word)”", file: file, line: line)
        }
        for word in expected.excludes {
            XCTAssertFalse(text.contains(word), "\(label) holds “\(word)”", file: file, line: line)
        }
    }

    /// Every name in this test's library folder, hidden ones included; none
    /// when the folder does not exist. A refused import leaves it empty.
    private func folderEntries() throws -> Set<String> {
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    /// Asserts that importing `url` into this test's library folder fails
    /// with exactly `sentence` (the import's own words, including the file's
    /// name), leaving nothing in the library.
    private func assertRefused(
        _ url: URL, saying sentence: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: url, toFolder: folderPath), file: file, line: line) {
            XCTAssertEqual($0.localizedDescription, sentence, file: file, line: line)
        }
        XCTAssertEqual((try? folderEntries()) ?? ["unreadable"], [], file: file, line: line)
    }

    /// A file named `name` in a new folder of this test's own, holding `bytes`.
    private func file(named name: String, holding bytes: Data) throws -> URL {
        let url = try makeSandboxDirectory("RichDocumentImport").appendingPathComponent(name)
        try bytes.write(to: url)
        return url
    }

    // MARK: - Samples: Rich Text

    func testRichTextSamplesImportWithTheirHeadings() throws {
        try assertImports(Expectation(
            sample: "rtf/headings.rtf", format: .rtf, title: "headings", author: "A. Sample",
            headings: ["1: Harbour Notes", "2: Morning Tides", "2: Timetable"],
            contains: ["Bread from the bakery on Rue Ménard", "Departs"]
        ))
        try assertImports(Expectation(
            sample: "rtf/word-styles.rtf", format: .rtf, title: "Word Styles Sample", author: "A. Sample",
            // The paragraph with outline level 3 but no heading style is a heading too.
            headings: [
                "1: Chapter One: The Quay", "2: Morning Tides",
                "3: A paragraph with outline level 3 but no heading style", "3: A third-level heading",
            ],
            contains: ["The last paragraph is plain."]
        ))
        try assertImports(Expectation(
            sample: "rtf/word-list-table.rtf", format: .rtf, title: "List and Table", author: "A. Sample",
            headings: ["1: Shopping and Timetable", "2: Shopping", "2: Timetable"],
            contains: ["Bread from the bakery", "After the table."]
        ))
    }

    func testRichTextWithAttachmentsImportsAndKeepsItsFolder() throws {
        try assertImports(Expectation(
            sample: "rtfd/headings.rtfd", format: .rtfd, title: "headings", author: "A. Sample",
            headings: ["1: Harbour Notes", "2: Morning Tides", "2: Timetable"],
            contains: ["Bread from the bakery on Rue Ménard"]
        ))
        try assertImports(Expectation(
            sample: "rtfd/with-image.rtfd", format: .rtfd, title: "with-image",
            headings: ["1: The Pier"],
            contains: ["After the picture, the text goes on."],
            excludes: ["Attachment"]
        ))

        // The package holds the .rtfd folder whole, picture and all.
        let book = try importedForTest(try copyOfFormatSample("rtfd/with-image.rtfd")).book
        var isFolder: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path, isDirectory: &isFolder))
        XCTAssertTrue(isFolder.boolValue)
        XCTAssertEqual(book.bookFileURL.lastPathComponent, "with-image.rtfd")
        XCTAssertEqual(
            Set(try FileManager.default.contentsOfDirectory(atPath: book.bookFileURL.path)),
            Set(try FileManager.default.contentsOfDirectory(atPath: try formatSampleURL("rtfd/with-image.rtfd").path))
        )
    }

    // MARK: - Samples: Word and OpenDocument

    func testWordSamplesImportAsDocWhateverTheirTemplateBit() throws {
        let harbour = ["1: Harbour Notes", "2: Morning Tides", "2: Timetable"]
        for sample in ["doc/headings.doc", "dot/headings-synthetic.dot"] {
            try assertImports(Expectation(
                sample: sample, format: .doc, title: String(sample.dropFirst(4).dropLast(4)), author: "A. Sample",
                headings: harbour,
                contains: ["Bread from the bakery on Rue Ménard", "A newspaper already a day old"],
                excludes: ["•"]
            ))
        }
        try assertImports(Expectation(
            sample: "dot/libreoffice-tdf120761_zOrder.dot", format: .doc, title: "libreoffice-tdf120761_zOrder",
            headings: [], contains: ["Blah blah blah"]
        ))
        try assertImports(Expectation(
            sample: "doc/libreoffice-tdf104239_chapterNumbering.doc", format: .doc,
            title: "libreoffice-tdf104239_chapterNumbering",
            headings: ["1: Heading 1", "2: Heading 2", "3: Heading 3", "4: Heading 4", "5: Heading 5", "6: Heading 6"]
        ))
    }

    /// The author is the document's own (`dc:creator`).
    func testOpenDocumentSamplesImportAsODTWhateverTheirTemplateName() throws {
        let harbour = ["1: Harbour Notes", "2: Morning Tides", "2: Timetable"]
        try assertImports(Expectation(
            sample: "odt/handwritten.odt", format: .odt, title: "Harbour Notes", author: "A. Sample", headings: harbour,
            contains: ["Bread from the bakery on Rue Ménard"]
        ))
        try assertImports(Expectation(
            sample: "odt/headings.odt", format: .odt, title: "headings", author: "A. Sample", headings: harbour,
            contains: ["A newspaper already a day old"]
        ))
        try assertImports(Expectation(
            sample: "ott/handwritten.ott", format: .odt, title: "Harbour Notes", author: "A. Sample", headings: harbour
        ))
    }

    /// A WordML file is an .xml file, known by its root element: what the
    /// reader shows for the sample is pinned as it is.
    ///
    /// The sample's "Boat" and "Departs" are bold paragraphs in the file
    /// itself, not cells: the program that wrote the sample flattened the
    /// table, so the heading rule takes them for headings.
    /// A real WordML table is pinned by
    /// `testACellOfAWordMLTableIsNeverAHeading`.
    func testWordMLImportsUnderAnXMLName() throws {
        try assertImports(Expectation(
            sample: "wordml/headings.wordml", copyName: "headings.xml", format: .wordml, title: "headings",
            author: "A. Sample",
            headings: ["1: Harbour Notes", "2: Morning Tides", "2: Timetable", "3: Boat", "3: Departs"],
            contains: ["Bread from the bakery on Rue Ménard"], excludes: ["•"]
        ))
    }

    /// A WordML file with a real table (`w:tbl`): its header cells are bold,
    /// as a header row's are, and still never headings. The text of every
    /// cell is read, and only the title above the table is a heading. The
    /// file is made by hand, because the WordML sample has no table.
    func testACellOfAWordMLTableIsNeverAHeading() throws {
        func cell(_ text: String, bold: Bool = false) -> String {
            "<w:tc><w:p><w:r>\(bold ? "<w:rPr><w:b/></w:rPr>" : "")<w:t>\(text)</w:t></w:r></w:p></w:tc>"
        }
        func row(_ cells: String...) -> String { "<w:tr>\(cells.joined())</w:tr>" }
        let wordML = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <?mso-application progid="Word.Document"?>
            <w:wordDocument xmlns:w="http://schemas.microsoft.com/office/word/2003/wordml" \
            xmlns:wx="http://schemas.microsoft.com/office/word/2003/auxHint"><w:body><wx:sect>
            <w:p><w:r><w:rPr><w:sz w:val="48"/><w:b/></w:rPr><w:t>Harbour Notes</w:t></w:r></w:p>
            <w:p><w:r><w:t>The ferry leaves at seven, and the cafe tables fill early with people who read the news.</w:t></w:r></w:p>
            <w:p><w:r><w:t>Gulls argue over crusts while the crane operators wave from their cabs above the quay.</w:t></w:r></w:p>
            <w:tbl><w:tblPr/><w:tblGrid><w:gridCol w:w="2000"/><w:gridCol w:w="2000"/></w:tblGrid>
            \(row(cell("Boat", bold: true), cell("Departs", bold: true)))
            \(row(cell("Ferry"), cell("07:00")))
            \(row(cell("Launch"), cell("09:30")))
            </w:tbl>
            <w:p><w:r><w:t>Prices are posted by the quay.</w:t></w:r></w:p>
            </wx:sect></w:body></w:wordDocument>
            """
        let folder = try makeSandboxDirectory("WordMLTable")
        let file = folder.appendingPathComponent("table.xml")
        try Data(wordML.utf8).write(to: file)

        let imported = try importedForTest(file)
        XCTAssertEqual(imported.book.format, .wordml)
        let content = try openedContent(of: imported.book)
        XCTAssertEqual(headingLines(of: content), ["1: Harbour Notes"])
        let text = allText(of: content)
        for word in ["Boat", "Departs", "Ferry", "07:00", "Launch", "09:30", "Prices are posted"] {
            XCTAssertTrue(text.contains(word), word)
        }
    }

    /// Some real Word files hold NUL characters as their title and author: the listener meets the file's name and an unknown author,
    /// or the part of the author that is text, never control characters.
    func testControlCharactersInAWordDocumentsMetadataAreDropped() throws {
        let nulTitle = try copyOfFormatSample("dot/libreoffice-tdf120761_zOrder.dot")
        let none = try TextutilDocumentReader.readMetadata(from: nulTitle, bookFormat: .doc)
        XCTAssertEqual(none.title, "")
        XCTAssertEqual(none.author, "")
        let parsed = try TextutilDocumentReader.parse(url: nulTitle, bookFormat: .doc)
        XCTAssertEqual(parsed.title, "libreoffice-tdf120761_zOrder")
        XCTAssertEqual(parsed.author, Book.unknownAuthor)

        let nulAuthor = try copyOfFormatSample("doc/libreoffice-tdf81705_outlineLevel.doc")
        let user = try TextutilDocumentReader.readMetadata(from: nulAuthor, bookFormat: .doc)
        XCTAssertEqual(user.title, "")
        XCTAssertEqual(user.author, "user")
    }

    /// An RTF file named .doc imports as a .doc and reads as the RTF does.
    func testRTFNamedDocReadsAsRTF() throws {
        try assertImports(Expectation(
            sample: "rtf/headings.rtf", copyName: "notes.doc", format: .doc, title: "notes", author: "A. Sample",
            headings: ["1: Harbour Notes", "2: Morning Tides", "2: Timetable"],
            contains: ["Bread from the bakery on Rue Ménard", "Departs"]
        ))
    }

    // MARK: - A Web Page or WordML Named .doc

    /// Word's "Web Page" format keeps the name .doc. It is read as the web
    /// page it is, by TextMouth's own HTML reader, and the book stays a .doc:
    /// it takes the title and author the page names.
    func testAWebPageNamedDocImportsAsAWebPage() throws {
        let copy = try copyOfFormatSample("rtf/headings-source.html", named: "page.doc")
        let imported = try importedForTest(copy)
        XCTAssertEqual(imported.book.format, .doc)
        XCTAssertEqual(imported.book.title, "Harbour Notes")
        XCTAssertEqual(imported.book.author, "A. Sample")

        let content = try openedContent(of: imported.book)
        XCTAssertEqual(headingLines(of: content), ["1: Harbour Notes", "2: Morning Tides", "2: Timetable"])
        XCTAssertTrue(allText(of: content).contains("Bread from the bakery on Rue Ménard"))
    }

    /// The same page named .rtf or .odt is a web page too, and the direct
    /// reader reads it as the cache does.
    func testAWebPageNamedAnyDocumentFormatReadsAsAWebPage() throws {
        for name in ["page.rtf", "page.odt", "page.dot"] {
            let copy = try copyOfFormatSample("rtf/headings-source.html", named: name)
            let format = try XCTUnwrap(BookFormat.detect(from: copy), name)
            let parsed = try TextutilDocumentReader.parse(url: copy, bookFormat: format)
            XCTAssertEqual(parsed.title, "Harbour Notes", name)
            XCTAssertEqual(parsed.author, "A. Sample", name)
            XCTAssertEqual(headingLines(of: parsed), ["1: Harbour Notes", "2: Morning Tides", "2: Timetable"], name)
            let named = try TextutilDocumentReader.readMetadata(from: copy, bookFormat: format)
            XCTAssertEqual(named.title, "Harbour Notes", name)
            XCTAssertEqual(named.author, "A. Sample", name)
        }
    }

    /// A page past the byte limit is refused before it is read, as a
    /// document is, and a web page with nothing in it is refused as empty.
    func testAWebPageNamedDocIsHeldToTheLimitAndRefusedWhenEmpty() throws {
        let copy = try copyOfFormatSample("rtf/headings-source.html", named: "big.doc")
        XCTAssertThrowsError(
            try DocumentByteLimit.$current.withValue(100) {
                try FileImportService.importFileWithReport(from: copy, toFolder: folderPath)
            }
        ) {
            XCTAssertEqual(
                $0.localizedDescription,
                "Could not import “big.doc”. Reading its text failed: "
                    + "This document holds more than 100 bytes, the most TextMouth reads from one document."
            )
        }
        XCTAssertEqual(try folderEntries(), [])

        let blank = try file(named: "blank.doc", holding: Data("<html><body> </body></html>".utf8))
        try assertRefused(blank, saying: "Could not import “blank.doc”. Reading its text failed: This file has no text to read.")
    }

    /// A web page named .doc honors `includesPages` as an .html file does: its
    /// page-break element is a page marker when pages are included, and the
    /// page as it was read before pages (no marker, the element's text read)
    /// when they are not, which the launch re-read's compare depends on.
    func testAWebPageNamedDocHonorsIncludesPages() throws {
        let page = "<html><head><title>Harbour</title></head><body><p>One <span role=\"doc-pagebreak\" aria-label=\"12\">12</span>two</p></body></html>"
        let url = try file(named: "page.doc", holding: Data(page.utf8))
        let with = try TextutilDocumentReader.extract(from: url, bookFormat: .doc, includesPages: true).markdown
        XCTAssertTrue(with.contains("<!-- page: 12 -->"), with)
        let without = try TextutilDocumentReader.extract(from: url, bookFormat: .doc, includesPages: false).markdown
        XCTAssertFalse(without.contains("<!--"), without)
        XCTAssertTrue(without.contains("One 12two"), without)
    }

    /// A Word 2003 XML document named .doc is read as WordML, whatever its
    /// name says: it imports as the same text the .xml copy does, and the
    /// book is a .doc.
    func testWordMLNamedDocReadsAsWordML() throws {
        let asXML = try importedForTest(try copyOfFormatSample("wordml/headings.wordml", named: "headings.xml")).book
        let expected = try openedContent(of: asXML)
        XCTAssertFalse(headingLines(of: expected).isEmpty)

        let imported = try importedForTest(try copyOfFormatSample("wordml/headings.wordml", named: "notes.doc"))
        XCTAssertEqual(imported.book.format, .doc)
        XCTAssertEqual(imported.book.title, "notes")
        XCTAssertEqual(imported.book.author, "A. Sample")
        let content = try openedContent(of: imported.book)
        XCTAssertEqual(headingLines(of: content), headingLines(of: expected))
        XCTAssertEqual(allText(of: content), allText(of: expected))
    }

    // MARK: - One Reading per Import

    /// The reading that makes the text names the title and author, which the
    /// book is listed under, and its package's record keeps.
    func testAnImportTakesTheNamesFromTheDocument() throws {
        let cases: [(sample: String, title: String, author: String)] = [
            ("rtf/word-styles.rtf", "Word Styles Sample", "A. Sample"),
            ("odt/handwritten.odt", "Harbour Notes", "A. Sample"),
            // A document that names no title is listed by its file name.
            ("rtf/headings.rtf", "headings", "A. Sample"),
        ]
        for expected in cases {
            let book = try importedForTest(try copyOfFormatSample(expected.sample)).book
            XCTAssertEqual(book.title, expected.title, expected.sample)
            XCTAssertEqual(book.author, expected.author, expected.sample)

            // The record the package keeps holds the same names.
            let record = try BookInfo.load(from: book.tmbDirectory)
            XCTAssertEqual(record.metadata.title, expected.title, expected.sample)
            XCTAssertEqual(record.metadata.author, expected.author, expected.sample)
        }
    }

    /// The launch refresh reads a document's names; an import's own reading
    /// of the metadata, before the file is staged, reads none.
    func testOnlyTheRefreshReadsADocumentsNamesApartFromTheText() throws {
        let copy = try copyOfFormatSample("rtf/word-styles.rtf")
        let read = ImportedFileMetadata.read(from: copy, format: .rtf)
        XCTAssertEqual(read.title, "Word Styles Sample")
        XCTAssertEqual(read.author, "A. Sample")

        let named = ImportedFileMetadata.read(from: copy, format: .rtf, readingDocumentNames: false)
        XCTAssertEqual(named.title, "word-styles")
        XCTAssertEqual(named.author, Book.unknownAuthor)
    }

    /// The reader that reads a book for the player gives the words the cache
    /// does, so that a place saved in one is the same place in the other,
    /// and the words either side of a page break stay apart (B13).
    func testTheDirectReaderReadsTheSameWordsAsTheCache() throws {
        let copy = try copyOfFormatSample("rtf/page-breaks.rtf")
        let content = try TextutilDocumentReader.parse(url: copy, bookFormat: .rtf)
        let markdown = try TextutilDocumentReader.extractMarkdown(from: copy, bookFormat: .rtf)
        let cached = try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)
        XCTAssertEqual(content.chapters.count, 1)
        guard let chapter = content.chapters.first else { return }
        XCTAssertTrue(chapter.text.contains("runs on and continues here."), chapter.text)
        XCTAssertEqual(chapter.text, cached.text)
        XCTAssertEqual(content.pages, BookPages.none)
    }

    // MARK: - An Import's Cancel

    /// An import cancelled while it waits behind another ends cancelled as
    /// soon as its turn comes, and leaves nothing in the library.
    func testAnImportCancelledWhileItWaitsImportsNothing() throws {
        let copy = try copyOfFormatSample("rtf/headings.rtf")
        let queue = SerialImportQueue()
        let thrown = LockedValue<(any Error)?>(nil)
        let folderPath = folderPath

        // A first import holds the queue until the test lets it go.
        let gate = DispatchSemaphore(value: 0)
        let firstEnded = expectation(description: "the first import ended")
        queue.enqueue {
            gate.wait()
            firstEnded.fulfill()
        }
        let ended = expectation(description: "the import ended")
        queue.enqueue {
            do {
                _ = try FileImportService.importFileWithReport(from: copy, toFolder: folderPath)
            } catch {
                thrown.value = error
            }
            ended.fulfill()
        }
        queue.cancelEnqueued()
        gate.signal()
        wait(for: [firstEnded, ended], timeout: 5)

        XCTAssertTrue(thrown.value is ImportCancelled, "\(String(describing: thrown.value))")
        XCTAssertEqual(try folderEntries(), [])
    }

    /// A ZIP batch whose book is cancelled mid-conversion stops there, as it
    /// stops between books: the cancelled book is no failure, and the
    /// books before it are kept.
    func testABatchStopsWhereABookWasCancelledMidConversion() throws {
        let files = [URL(fileURLWithPath: "/tmp/one.rtf"), URL(fileURLWithPath: "/tmp/two.rtf"), URL(fileURLWithPath: "/tmp/three.rtf")]
        let result = FileImportService.importSupportedFiles(
            files,
            toFolder: "",
            checksum: { $0.lastPathComponent },
            importer: { url, _, _, _ in
                // The second book is the one the cancel catches.
                if url.lastPathComponent == "two.rtf" { throw ImportCancelled() }
                return ImportedBook(book: Book(title: url.lastPathComponent, format: .rtf, filePath: url.path, md5Hash: url.lastPathComponent))
            }
        )
        XCTAssertEqual(result.books.map(\.title), ["one.rtf"])
        XCTAssertEqual(result.failures.count, 0)
        XCTAssertEqual(result.cancellation, .afterBooks(completed: 1, total: 3))
    }

    /// An import the reader cancelled raises no alert, and one that failed does.
    @MainActor
    func testACancelledImportRaisesNoAlertButAFailedOneDoes() throws {
        let copy = try copyOfFormatSample("rtf/headings.rtf")
        let model = LibraryViewModel(initializeServices: false)
        let queue = model.importOperationQueue
        // The import fails (or is cancelled) as it begins to copy the file.
        let failure = LockedValue<(any Error)?>(ImportCancelled())
        queue.stepObserver = { step, _ in
            if step == .copying, let error = failure.value { throw error }
        }
        addTeardownBlock { queue.stepObserver = nil }

        model.importSingleFileAsync(from: copy, toFolder: folderPath)
        waitForQueuedImports(in: model, timeout: 10)
        XCTAssertFalse(model.showError)

        failure.value = FileImportError.noTextToRead
        model.importSingleFileAsync(from: copy, toFolder: folderPath)
        waitForQueuedImports(in: model, timeout: 10)
        XCTAssertTrue(model.showError)
        XCTAssertTrue((model.errorMessage ?? "").contains("This file has no text to read."), model.errorMessage ?? "nil")
    }

    // MARK: - Refusals

    /// Every sentence is what the listener hears: the import's own words,
    /// the file's name, the step, then the reason.
    func testRefusalsReadWordForWord() throws {
        // A Word document with the encrypted bit set.
        let word = try copyOfFormatSample("doc/headings.doc")
        let offset = try fibOffset(of: word)
        try setFibFlags(try fibFlags(of: word, at: offset) | 0x0100, of: word, at: offset)
        let password = "This document is protected by a password. Save a copy without the password, then import that copy."
        try assertRefused(word, saying: "Could not import “headings.doc”. Reading its text failed: \(password)")

        // An OpenDocument text file with encryption data in its manifest.
        let open = try copyOfFormatSample("odt/handwritten.odt")
        try replaceManifest(in: open, with: encryptedManifest)
        try assertRefused(open, saying: "Could not import “handwritten.odt”. Reading its text failed: \(password)")

        // Random bytes named .doc.
        let random = try file(named: "random.doc", holding: Data((0..<2_000).map { UInt8(truncatingIfNeeded: $0 &* 131 &+ 7) }))
        try assertRefused(random, saying: "Could not import “random.doc”. Reading its text failed: "
            + "This file could not be read as a Word 97-2003 document. It may be damaged, or another kind of file.")

        // Nothing, and only white space.
        let noText = "Reading its text failed: This file has no text to read."
        try assertRefused(try file(named: "empty.rtf", holding: Data()), saying: "Could not import “empty.rtf”. \(noText)")
        try assertRefused(
            try file(named: "blank.rtf", holding: Data(#"{\rtf1\ansi \par \par }"#.utf8)),
            saying: "Could not import “blank.rtf”. \(noText)"
        )
    }

    func testAnRTFPastTheByteLimitIsRefused() throws {
        let copy = try copyOfFormatSample("rtf/headings.rtf")
        XCTAssertThrowsError(
            try DocumentByteLimit.$current.withValue(100) {
                try FileImportService.importFileWithReport(from: copy, toFolder: folderPath)
            }
        ) {
            XCTAssertEqual(
                $0.localizedDescription,
                "Could not import “headings.rtf”. Reading its text failed: "
                    + "This document holds more than 100 bytes, the most TextMouth reads from one document."
            )
        }
        XCTAssertEqual(try folderEntries(), [])
    }

    // MARK: - Reading Again

    /// Regenerating the text of an imported RTF and of an imported RTFD
    /// gives the same headings.
    func testRegeneratingTheTextOfRTFAndRTFDKeepsTheirHeadings() throws {
        for sample in ["rtf/headings.rtf", "rtfd/headings.rtfd"] {
            let book = try importedForTest(try copyOfFormatSample(sample)).book
            let before = headingLines(of: try openedContent(of: book))
            XCTAssertFalse(before.isEmpty, sample)

            try FileManager.default.removeItem(at: MarkdownCacheService.cacheURL(for: book))
            let regenerated = try BookContentAnalysisService.load(book: book, regenerateTextCache: true).content
            XCTAssertEqual(headingLines(of: regenerated), before, sample)
            XCTAssertTrue(MarkdownCacheService.cacheExists(for: book), sample)
        }
    }

    /// A book a much older TextMouth read with Apple's textutil has, in its
    /// package's record, no page reader's version. The record opens, and the
    /// book is then one TextMouth's own reader reads again.
    func testABookReadByAnEarlierTextMouthOpensAndIsReadByTheOwnReader() throws {
        let book = try importedForTest(try copyOfFormatSample("rtf/headings.rtf")).book
        let url = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var state = try XCTUnwrap(record["state"] as? [String: Any])
        state.removeValue(forKey: "pageReaderVersion")
        record["state"] = state
        try JSONSerialization.data(withJSONObject: record).write(to: url)

        XCTAssertNil(try BookInfo.load(from: book.tmbDirectory).state.pageReaderVersion)
        XCTAssertTrue(PageReaderVersions.isOutdated(format: .rtf, stored: nil, tables: nil))
        let again = try BookContentAnalysisService.load(book: book, regenerateTextCache: true).content
        XCTAssertEqual(headingLines(of: again), ["1: Harbour Notes", "2: Morning Tides", "2: Timetable"])
    }

    // MARK: - The Cases

    func testTheNewFormatsKeepTheirRawValuesAndNames() {
        XCTAssertEqual(BookFormat(rawValue: "rtf"), .rtf)
        XCTAssertEqual(BookFormat(rawValue: "rtfd"), .rtfd)
        XCTAssertEqual(BookFormat(rawValue: "doc"), .doc)
        XCTAssertEqual(BookFormat(rawValue: "odt"), .odt)
        XCTAssertEqual(BookFormat(rawValue: "wordml"), .wordml)

        XCTAssertEqual(BookFormat.rtf.displayName, "Rich Text")
        XCTAssertEqual(BookFormat.rtfd.displayName, "Rich Text with Attachments")
        XCTAssertEqual(BookFormat.doc.displayName, "Word 97-2003 Document")
        XCTAssertEqual(BookFormat.odt.displayName, "OpenDocument Text")
        XCTAssertEqual(BookFormat.wordml.displayName, "Word 2003 XML")

        XCTAssertEqual(BookFormat.doc.fileExtensions, ["doc", "dot"])
        XCTAssertEqual(BookFormat.odt.fileExtensions, ["odt", "ott", "fodt"])
        XCTAssertEqual(BookFormat.wordml.fileExtensions, [])
    }

    func testABookOfEachNewFormatEncodesAndDecodesWithItsFormat() throws {
        for format in [BookFormat.rtf, .rtfd, .doc, .odt, .wordml] {
            let book = Book(title: "Pier", format: format, filePath: "/tmp/pier", md5Hash: "hash")
            let data = try JSONEncoder().encode(book)
            XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"\(format.rawValue)\""), format.rawValue)
            XCTAssertEqual(try JSONDecoder().decode(Book.self, from: data).format, format)
        }
    }

    func testEachExtensionIsDetectedAndAnXMLFileIsKnownByItsRoot() throws {
        for (name, format) in [("a.rtf", BookFormat.rtf), ("a.RTFD", .rtfd), ("a.doc", .doc), ("a.dot", .doc),
                               ("a.odt", .odt), ("a.ott", .odt), ("a.fodt", .odt)] {
            XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/tmp/\(name)")), format, name)
        }
        XCTAssertEqual(BookFormat.detect(from: try copyOfFormatSample("wordml/headings.wordml", named: "headings.xml")), .wordml)
        XCTAssertEqual(BookFormat.detect(from: try copyOfFormatSample("dtbook/harbour-standalone.xml")), .daisy)
        // WordML under its own name has no extension that says what it is.
        XCTAssertNil(BookFormat.detect(from: try copyOfFormatSample("wordml/headings.wordml")))
    }

    // MARK: - The Checksum of a Folder

    /// An RTFD's checksum is that of its files: stable, changed by a change
    /// in its text, unchanged by a hidden file, and never a thrown error.
    func testAnRTFDChecksumIsStableAndFollowsItsFiles() throws {
        let copy = try copyOfFormatSample("rtfd/with-image.rtfd")
        let first = try FileImportService.importHash(of: copy)
        XCTAssertEqual(try FileImportService.importHash(of: copy), first)
        XCTAssertEqual(first.count, 32)

        // Finder's mark of a visit changes nothing.
        try Data("x".utf8).write(to: copy.appendingPathComponent(".DS_Store"))
        XCTAssertEqual(try FileImportService.importHash(of: copy), first)

        // A change in the text does.
        let text = copy.appendingPathComponent("TXT.rtf")
        try (try Data(contentsOf: text) + Data(" ".utf8)).write(to: text)
        XCTAssertNotEqual(try FileImportService.importHash(of: copy), first)
    }

    /// The checksum recorded for an imported RTFD is the one of its file
    /// in the package, which a package import compares.
    func testAnImportedRTFDIsKnownByTheChecksumOfItsFolder() throws {
        let book = try importedForTest(try copyOfFormatSample("rtfd/headings.rtfd")).book
        XCTAssertEqual(try FileImportService.importHash(of: book.bookFileURL), book.md5Hash)
    }

    /// A folder never reaches `FileHandle`, whose legacy read raises an
    /// exception that cannot be caught: every reader of a book's file
    /// refuses or skips one. The one folder that is a book's file, an RTFD,
    /// is measured and digested as a folder instead (`FileStamp`,
    /// `FingerprintHasher.md5`); any other folder is still refused.
    func testNoReaderOfABookFileRaisesOnAFolder() throws {
        let folder = try copyOfFormatSample("rtfd/headings.rtfd")
        XCTAssertThrowsError(try FileImportService.md5Hash(of: folder))
        XCTAssertThrowsError(try ContentFingerprint(of: folder))
        XCTAssertNotNil(FileStamp(of: folder))
        XCTAssertNotNil(FileFingerprint(of: folder, hasher: .md5))
        XCTAssertEqual(try FingerprintHasher.md5.digestOfFile(folder), try FileImportService.importHash(of: folder))

        let other = try copyOfFormatSample("rtfd/headings.rtfd", named: "headings-folder")
        XCTAssertNil(FileStamp(of: other))
        XCTAssertNil(FileFingerprint(of: other, hasher: .md5))
        XCTAssertThrowsError(try FingerprintHasher.md5.digestOfFile(other))
    }

    /// A plain file named .rtfd is hashed as a file, not walked as a folder.
    func testAFileNamedRTFDIsHashedAsAFile() throws {
        let plain = try file(named: "plain.rtfd", holding: Data("not a folder".utf8))
        XCTAssertEqual(try FileImportService.importHash(of: plain), try FileImportService.md5Hash(of: plain))
    }
}
