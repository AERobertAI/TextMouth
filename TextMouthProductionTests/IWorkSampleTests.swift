import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Pages documents, Keynote presentations, and Numbers spreadsheets as
/// books: what each sample of `TestData/format-samples` reads as, block for
/// block, the import of each from a copy, the forms a document's file
/// comes in (a single file, a zipped package, an iWork '09 file with its
/// PDF), and every refusal in the listener's words.
///
/// The samples named `allotment-minutes`, `tide-table-talk`, `plant-sale`,
/// and `locked` are written by `Scripts/make-iwork-samples.py`; `Pages_4`
/// and `Pages_5` are real documents (`samples.tsv` gives their source).
final class IWorkSampleTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
    }

    // MARK: - Helpers

    /// What the document at `url` reads as, each block on a line
    /// (`IWorkFixture.lines`), with the tests' own English words.
    private func lines(of url: URL, expecting kind: IWorkKind) throws -> [String] {
        guard case .objects(let store) = try IWorkPackage.contents(of: url) else {
            XCTFail("\(url.lastPathComponent) holds no objects")
            return []
        }
        var reader = IWorkContentReader(store: store, labels: IWorkFixture.labels)
        return IWorkFixture.lines(try reader.read(expecting: kind).blocks)
    }

    /// `markdown` without the backslashes Markdown puts before a full stop
    /// or another mark that could be read as syntax ("A5 page\."), so that
    /// a test looks for the words a listener hears.
    private func words(of markdown: String) -> String {
        markdown.replacingOccurrences(of: "\\", with: "")
    }

    /// The whole sentence a document that cannot be read is refused with.
    private func unreadable(_ advice: String) -> String {
        "TextMouth could not read the text of this document. " + advice
    }

    /// Asserts that reading `url` as `format` throws an error that says
    /// `sentence`.
    private func assertRefused(
        _ url: URL, as format: BookFormat, saying sentence: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try IWorkDocumentReader.extract(from: url, format: format), file: file, line: line) { error in
            XCTAssertEqual(error.localizedDescription, sentence, file: file, line: line)
        }
    }

    /// Where each of `needles` first stands in `text`, in order: asserts
    /// that every one is there and that they follow one another.
    private func assertInOrder(_ needles: [String], in text: String, file: StaticString = #filePath, line: UInt = #line) {
        var searchFrom = text.startIndex
        for needle in needles {
            guard let found = text.range(of: needle, range: searchFrom..<text.endIndex) else {
                XCTFail("“\(needle)” is missing, or stands before the words expected ahead of it", file: file, line: line)
                return
            }
            searchFrom = found.upperBound
        }
    }

    // MARK: - What Each Sample Reads As

    /// The Pages sample: headings by built-in style and by outline level,
    /// the table where it stands, the deletion left out, the footnote after
    /// the text, then the floating text box and the picture's description.
    func testThePagesSampleReadsInOrderWithItsHeadings() throws {
        XCTAssertEqual(try lines(of: formatSampleURL("pages/allotment-minutes.pages"), expecting: .pages), [
            "H1: Minutes of the Plot Holders",
            "H2: Spring meeting, village hall",
            "H1: Present",
            "P: Nine plot holders came, and the hall kettle worked for once.",
            "H2: Water and the standpipe",
            "P: The standpipe by plot 14 drips. It was agreed to mend it before the dry months.",
            "H2: Rota",
            "P: Week, Watering, Compost",
            "P: One, Ingrid, Tomasz",
            "P: Two, Bashir, Ingrid",
            "H3: Any other business",
            "P: The shed key is still kept behind the notice board.",
            "P: Next meeting on the first Tuesday of June.",
            "P: Nothing more was raised.",
            "P: The plumber quoted for a new washer and an hour of work.",
            "P: Seed swap: bring labelled envelopes.",
            "picture: A hand-drawn map of the plots, numbered one to thirty.",
        ])
    }

    /// The Keynote sample: a page and a heading for each slide shown, the
    /// title first, "Slide 2" for the slide without one, the skipped third
    /// slide left out with its number, the notes after their slide, and
    /// nothing of the master slide or the slide numbers.
    func testTheKeynoteSampleReadsSlideBySlide() throws {
        let expected = [
            "slide 1: Reading a Tide Table",
            "P: High water and low water", "P: Springs and neaps", "P: Why the times drift",
            "notes", "P: Open with the harbour photograph.", "P: Leave time for questions.",
            "slide 2",
            "P: Tuesday", "P: Time, Height", "P: 04:12, 0.8", "P: 10:31, 4.6",
            "P: Heights are in metres above chart datum.",
            "picture: A graph of one day's tide, two peaks and two troughs.",
            "slide 4: Questions", "P: Thank you for listening.",
        ]
        XCTAssertEqual(try lines(of: formatSampleURL("keynote/tide-table-talk.key"), expecting: .keynote), expected)
        // The same talk kept as a zipped package reads the same.
        XCTAssertEqual(try lines(of: formatSampleURL("keynote/tide-table-talk-package.key"), expecting: .keynote), expected)
    }

    /// The Numbers sample: a heading for each sheet shown, one for each
    /// table that shows its name, a paragraph for each row, numbers in
    /// their formats, and nothing of the hidden sheet, row, and column.
    func testTheNumbersSampleReadsSheetBySheet() throws {
        var formatter = IWorkCellFormatter(locale: Locale(identifier: "en_US"))
        let opening = formatter.date(secondsSince2001: 9_259 * 86_400 + 8.5 * 3_600)
        XCTAssertEqual(try lines(of: formatSampleURL("numbers/plant-sale.numbers"), expecting: .numbers), [
            "H1: Stall takings",
            "H2: Saturday",
            "P: Item, Sold, Share, Takings, Checked",
            "P: Tomato seedlings, 24, 40%, £36.00, true",
            "P: Runner beans, 15, 25%, £22.50, false",
            "P: Herb pots, , 12.5%, £18.75, true",
            "P: Total, 39, , £77.25",
            "P: Float counted by Odile before opening.",
            "H1: Rota and times",
            "P: Day, Opens, Shift, Helper",
            "P: May 9, 2026, \(opening), 1h 30m, Odile and Per",
            "H2: Trays",
            "P: Tray, Count",
            "P: A, 12",
            "P: B, 7.5",
            "P: C",
            "P: D, 0.3",
        ])
    }

    /// The repository's real Pages documents: the one of 2013 or later
    /// reads from its own objects, and the iWork '09 one from the PDF of
    /// its pages that it carries.
    func testTheRealPagesDocuments() throws {
        XCTAssertEqual(try lines(of: formatSampleURL("pages/Pages_5.pages"), expecting: .pages), ["P: A5 page."])
        let modern = try IWorkDocumentReader.extract(from: formatSampleURL("pages/Pages_5.pages"), format: .iworkPages)
        XCTAssertTrue(words(of: modern.markdown).contains("A5 page."), modern.markdown)

        guard case .legacy(let preview) = try IWorkPackage.contents(of: formatSampleURL("pages/Pages_4.pages")) else {
            return XCTFail("Pages_4.pages was not read as an iWork '09 document")
        }
        XCTAssertEqual(preview?.prefix(5), Data("%PDF-".utf8))
        let temporary = try makeSandboxDirectory("IWorkPreview")
        let old = try IWorkDocumentReader.$temporaryRoot.withValue(temporary) {
            try IWorkDocumentReader.extract(from: formatSampleURL("pages/Pages_4.pages"), format: .iworkPages)
        }
        XCTAssertTrue(words(of: old.markdown).contains("Document Liberation link."), old.markdown)
        // The PDF written for the PDF reader is gone again.
        XCTAssertEqual(namesOfFiles(in: temporary), [])
    }

    // MARK: - The HTML and the Markdown

    /// The HTML of a Pages or Numbers document: headings and paragraphs,
    /// every text escaped, a line break as `br`, and a picture as every
    /// reader writes one, so that the Pictures setting applies (B258).
    func testTheHTMLOfBlocks() {
        let blocks: [IWorkBlock] = [
            .heading("Tides & <currents>", level: 1), .paragraph("One line\nand another"),
            .heading("Deep", level: 9), .picture("A quay."),
        ]
        XCTAssertEqual(IWorkDocumentReader.html(of: blocks), """
            <!DOCTYPE html>
            <html>
            <head>
            <meta charset="utf-8">
            </head>
            <body>
            <h1>Tides &amp; &lt;currents&gt;</h1>
            <p>One line<br>and another</p>
            <h6>Deep</h6>
            <p><img alt="A quay."></p>
            </body>
            </html>

            """)
    }

    /// A presentation's blocks make the deck every slide reader fills: a
    /// slide for each, what it holds in order, a table's name as a
    /// paragraph, its notes apart, and a picture as a picture (FU16).
    func testAPresentationsBlocksMakeADeck() {
        let blocks: [IWorkBlock] = [
            .slide(number: 1, title: "Tides"), .paragraph("High"), .heading("Times", level: 2), .picture("A graph"),
            .speakerNotes, .paragraph("Say this"), .slide(number: 4, title: ""),
        ]
        XCTAssertEqual(IWorkDocumentReader.deck(of: blocks), SlideDeck(slides: [
            Slide(
                number: 1, title: "Tides",
                blocks: [slideParagraph("High"), slideParagraph("Times"), .picture(description: "A graph")],
                notes: [slideParagraph("Say this")]
            ),
            Slide(number: 4),
        ]))
    }

    /// The Markdown of the Keynote sample marks each slide's page with the
    /// slide's own number, the skipped slide's left out, and holds none
    /// when pages are not wanted.
    func testTheMarkdownOfAPresentationHoldsItsSlidesAsPages() throws {
        let sample = try formatSampleURL("keynote/tide-table-talk.key")
        let markdown = words(of: try IWorkDocumentReader.extract(from: sample, format: .iworkKeynote).markdown)
        // Each marker stands before its slide's own words (where it stands
        // beside the slide's heading is the converter's to say).
        assertInOrder(
            ["<!-- page: 1 -->", "Springs and neaps", "<!-- page: 2 -->", "04:12, 0.8", "<!-- page: 4 -->", "Thank you for listening."],
            in: markdown)
        assertInOrder(["Reading a Tide Table", "Slide 2", "Questions"], in: markdown) // Each after its "Slide N".
        XCTAssertFalse(markdown.contains("<!-- page: 3 -->"), markdown)
        XCTAssertFalse(markdown.contains("Spare slide"), markdown)
        XCTAssertFalse(markdown.contains("Click to edit the title"), markdown)
        let plain = words(of: try IWorkDocumentReader.extract(from: sample, format: .iworkKeynote, includesPages: false).markdown)
        XCTAssertFalse(plain.contains("<!-- page"), plain)
        XCTAssertTrue(plain.contains("Reading a Tide Table"), plain)
    }

    // MARK: - Importing

    /// Each sample is detected by its extension and imports as a book of
    /// its format, titled by its file's name, with its headings at their
    /// levels and its words in order.
    func testEachSampleImportsAsABook() throws {
        XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Users/reader/Report.PAGES")), .iworkPages)
        XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Users/reader/Deck.key")), .iworkKeynote)
        XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Users/reader/Budget.numbers")), .iworkNumbers)
        // A .key file that plainly is no archive is no presentation: a private key is named so too.
        let folder = try makeSandboxDirectory("IWorkDetect")
        let privateKey = folder.appendingPathComponent("server.key")
        try Data("-----BEGIN PRIVATE KEY-----\nnot one\n-----END PRIVATE KEY-----\n".utf8).write(to: privateKey)
        XCTAssertNil(BookFormat.detect(from: privateKey))
        XCTAssertEqual(BookFormat.detect(from: try formatSampleURL("keynote/tide-table-talk.key")), .iworkKeynote)
        let empty = folder.appendingPathComponent("empty.key")
        try Data().write(to: empty)
        XCTAssertEqual(BookFormat.detect(from: empty), .iworkKeynote, "an empty file's name decides, and its import says why it is not read")
        let package = folder.appendingPathComponent("Folder.key", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        XCTAssertEqual(BookFormat.detect(from: package), .iworkKeynote)
        for format in [BookFormat.iworkPages, .iworkKeynote, .iworkNumbers] {
            XCTAssertTrue(format.isIWork)
            XCTAssertTrue(format.isBookAmongOtherFiles)
            XCTAssertFalse(ImportedFileMetadata.readsFile(of: format))
        }
        XCTAssertFalse(BookFormat.docx.isIWork)

        let pages = try importedForTest(copyOfFormatSample("pages/allotment-minutes.pages")).book
        XCTAssertEqual(pages.format, .iworkPages)
        XCTAssertEqual(pages.title, "allotment-minutes")
        XCTAssertEqual(pages.author, Book.unknownAuthor)
        XCTAssertEqual(pages.pageReaderVersion, try XCTUnwrap(PageReaderVersions.current(for: .iworkPages)))
        let pagesContent = try openedContent(of: pages)
        XCTAssertEqual(headingLines(of: pagesContent), [
            "1: Minutes of the Plot Holders", "2: Spring meeting, village hall", "1: Present",
            "2: Water and the standpipe", "2: Rota", "3: Any other business",
        ])
        assertInOrder(
            ["Nine plot holders came", "Week, Watering, Compost", "Two, Bashir, Ingrid", "The shed key is still kept behind",
             "Nothing more was raised.", "The plumber quoted", "Seed swap", "A hand-drawn map"],
            in: allText(of: pagesContent))
        XCTAssertFalse(allText(of: pagesContent).contains("missing"))
        XCTAssertFalse(allText(of: pagesContent).contains("Plot Holders' Society"), "the header is not read")

        let keynote = try importedForTest(copyOfFormatSample("keynote/tide-table-talk.key")).book
        XCTAssertEqual(keynote.format, .iworkKeynote)
        XCTAssertEqual(keynote.title, "tide-table-talk")
        XCTAssertEqual(keynote.pageReaderVersion, try XCTUnwrap(PageReaderVersions.current(for: .iworkKeynote)))
        let keynoteContent = try openedContent(of: keynote)
        XCTAssertEqual(headingLines(of: keynoteContent), ["1: Slide 1: Reading a Tide Table", "1: Slide 2", "1: Slide 4: Questions"])
        XCTAssertEqual(keynoteContent.chapters.flatMap { $0.pages.map(\.label) }, ["1", "2", "4"])
        assertInOrder(
            ["High water and low water", "Speaker notes:", "Open with the harbour photograph.", "Tuesday", "10:31, 4.6", "Thank you for listening."],
            in: allText(of: keynoteContent))

        let numbers = try importedForTest(copyOfFormatSample("numbers/plant-sale.numbers")).book
        XCTAssertEqual(numbers.format, .iworkNumbers)
        XCTAssertEqual(numbers.pageReaderVersion, try XCTUnwrap(PageReaderVersions.current(for: .iworkNumbers)))
        XCTAssertEqual(numbers.title, "plant-sale")
        let numbersContent = try openedContent(of: numbers)
        XCTAssertEqual(headingLines(of: numbersContent), ["1: Stall takings", "2: Saturday", "1: Rota and times", "2: Trays"])
        assertInOrder(
            ["Item, Sold, Share, Takings, Checked", "Herb pots, , 12.5%", "Float counted by Odile", "Day, Opens, Shift, Helper", "Odile and Per", "D, 0.3"],
            in: allText(of: numbersContent))
        XCTAssertFalse(allText(of: numbersContent).contains("Not for reading"), "the hidden sheet is not read")
        XCTAssertFalse(allText(of: numbersContent).contains("Damaged stock"), "the hidden row is not read")
    }

    /// The direct reader gives what the import's cache gives.
    func testTheDirectReaderReadsTheSameBook() throws {
        let sample = try copyOfFormatSample("numbers/plant-sale.numbers")
        let direct = try BookParser.parse(url: sample, format: .iworkNumbers)
        XCTAssertEqual(direct.title, "plant-sale")
        XCTAssertEqual(direct.author, Book.unknownAuthor)
        XCTAssertEqual(headingLines(of: direct), ["1: Stall takings", "2: Saturday", "1: Rota and times", "2: Trays"])
        // The file's name does not decide what a document is: its objects do.
        let renamed = try copyOfFormatSample("numbers/plant-sale.numbers", named: "plant-sale.pages")
        XCTAssertEqual(try lines(of: renamed, expecting: .pages).first, "H1: Stall takings")
    }

    // MARK: - Refusals

    /// A file that cannot be read as a document of its app is refused in
    /// one sentence, with the advice its format had before it was read.
    func testFilesThatCannotBeReadAreRefusedWithAdvice() throws {
        let pagesAdvice = "Export Pages documents from Pages as Word documents or EPUB books, then import those."
        let keynoteAdvice = "Export Keynote presentations from Keynote as PDF files, then import those."
        let numbersAdvice = "Export Numbers spreadsheets from Numbers as PDF files, then import those."
        let folder = try makeSandboxDirectory("IWorkRefused")

        // An iWork '09 presentation: XML, and no PDF of its pages.
        let old = try makeIWorkFile(named: "old.key", entries: [
            TestZIPEntry("index.apxl", Data("<key:presentation/>".utf8)), TestZIPEntry("QuickLook/Thumbnail.jpg", Data([0xFF, 0xD8])),
        ])
        assertRefused(old, as: .iworkKeynote, saying: unreadable(keynoteAdvice))
        // The same with a PDF that is empty.
        let emptyPreview = try makeIWorkFile(named: "old.pages", entries: [
            TestZIPEntry("index.xml", Data("<sl:document/>".utf8)), TestZIPEntry("QuickLook/Preview.pdf", Data()),
        ])
        assertRefused(emptyPreview, as: .iworkPages, saying: unreadable(pagesAdvice))

        // No ZIP archive at all, and an archive of something else.
        let text = folder.appendingPathComponent("plain.numbers")
        try Data("Only text, named as a spreadsheet.".utf8).write(to: text)
        assertRefused(text, as: .iworkNumbers, saying: unreadable(numbersAdvice))
        let other = try makeIWorkFile(named: "other.pages", entries: [TestZIPEntry("mimetype", Data("application/epub+zip".utf8))])
        assertRefused(other, as: .iworkPages, saying: unreadable(pagesAdvice))

        // Object files that are damaged, and objects that are no document.
        let damaged = try makeIWorkFile(named: "damaged.key", entries: [TestZIPEntry("Index/Document.iwa", Data("not objects".utf8))])
        assertRefused(damaged, as: .iworkKeynote, saying: unreadable(keynoteAdvice))
        let rootless = try makeIWorkDocument(named: "rootless.numbers", objects: [IWorkFixture.storage(7, "No document object")])
        assertRefused(rootless, as: .iworkNumbers, saying: unreadable(numbersAdvice))
        // An object file outside the Index folder is not one.
        let misplaced = try makeIWorkFile(named: "misplaced.pages", entries: [
            TestZIPEntry("Elsewhere/Document.iwa", Data(IWorkFixture.iwa([IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, "Text")]))),
        ])
        assertRefused(misplaced, as: .iworkPages, saying: unreadable(pagesAdvice))

        // A package kept as a folder.
        let package = folder.appendingPathComponent("Deck.key", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data().write(to: package.appendingPathComponent("Index.zip"))
        assertRefused(package, as: .iworkKeynote, saying: unreadable(keynoteAdvice))
    }

    /// A document with a password, one without a word, and one past the
    /// size limit are each refused in their own words.
    func testPasswordsEmptyDocumentsAndDocumentsTooLarge() throws {
        XCTAssertThrowsError(try IWorkDocumentReader.extract(from: formatSampleURL("numbers/locked.numbers"), format: .iworkNumbers)) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }
        // The verifier inside a zipped package's inner archive is found too.
        let inner = try makeTemporaryZip(prefix: "IWorkInner", orderedEntries: [
            TestZIPEntry(".iwpv2", Data(count: 104)), TestZIPEntry("Index/Document.iwa", Data([1, 2, 3])),
        ])
        addTeardownBlock { try? FileManager.default.removeItem(at: inner) }
        let lockedPackage = try makeIWorkFile(named: "locked.key", entries: [TestZIPEntry("Deck.key/Index.zip", try Data(contentsOf: inner))])
        XCTAssertThrowsError(try IWorkDocumentReader.extract(from: lockedPackage, format: .iworkKeynote)) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }

        let blank = try makeIWorkDocument(named: "blank.pages", objects: [IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, "\n\n")])
        XCTAssertThrowsError(try IWorkDocumentReader.extract(from: blank, format: .iworkPages)) { error in
            XCTAssertEqual(error.localizedDescription, "This file has no text to read.")
        }

        let small = try makeIWorkDocument(named: "small.pages", objects: [IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, "Some words.")])
        var limits = IWorkLimits.standard
        limits.totalBytes = 10
        try IWorkLimits.$current.withValue(limits) {
            XCTAssertThrowsError(try IWorkDocumentReader.extract(from: small, format: .iworkPages)) { error in
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: 10))
            }
        }
        // An object file past the limit on one entry of an archive.
        try ArchiveEntryLimits.$current.withValue(ArchiveEntryLimits(audio: 256_000_000, text: 8)) {
            XCTAssertThrowsError(try IWorkDocumentReader.extract(from: small, format: .iworkPages)) { error in
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: 8))
            }
        }
        XCTAssertNoThrow(try IWorkDocumentReader.extract(from: small, format: .iworkPages))
    }

    /// An import that fails says the refusal's sentence after the file's
    /// name, and leaves no book behind; a package folder is refused before
    /// anything of it is copied.
    func testAnImportOfAFileThatCannotBeReadFailsInTheSameWords() throws {
        let folderPath = "IWork Import \(UUID().uuidString.prefix(8))"
        let library = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: library) }
        let old = try makeIWorkFile(named: "old.numbers", entries: [TestZIPEntry("index.xml", Data("<ls:document/>".utf8))])
        let package = try makeSandboxDirectory("IWorkPackage").appendingPathComponent("Deck.key", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: package.appendingPathComponent("Index.zip"))

        for (url, kind) in [(old, IWorkKind.numbers), (package, .keynote)] {
            XCTAssertThrowsError(try FileImportService.importFileWithReport(from: url, toFolder: folderPath)) { error in
                let failure = error as? ImportFailure
                XCTAssertEqual(failure?.underlying as? IWorkUnreadableError, IWorkUnreadableError(kind: kind), "\(error)")
                XCTAssertEqual(failure?.fileName, url.lastPathComponent)
                XCTAssertTrue(error.localizedDescription.hasSuffix(unreadable(IWorkWording.advice(for: kind))), error.localizedDescription)
            }
            XCTAssertEqual(namesOfFiles(in: library), [], "nothing is left of \(url.lastPathComponent)")
        }
        // The folder and what it holds are as they were.
        XCTAssertEqual(try String(contentsOf: package.appendingPathComponent("Index.zip"), encoding: .utf8), "kept")
    }

    /// A package folder among other files is one document, not a folder of
    /// object files: it is listed as a book, which then says why it is not read.
    func testAPackageFolderAmongOtherFilesIsOneDocument() throws {
        let folder = try makeSandboxDirectory("IWorkFolder")
        let package = folder.appendingPathComponent("Budget.numbers", isDirectory: true)
        try FileManager.default.createDirectory(at: package.appendingPathComponent("Metadata"), withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: package.appendingPathComponent("Index.zip"))
        try Data("plist".utf8).write(to: package.appendingPathComponent("Metadata/Properties.plist"))
        try FileManager.default.copyItem(
            at: try formatSampleURL("pages/allotment-minutes.pages"), to: folder.appendingPathComponent("allotment-minutes.pages"))
        try Data("not a book".utf8).write(to: folder.appendingPathComponent("notes.dat"))
        let unpacking = NestedArchiveUnpacking(
            directory: try makeSandboxDirectory("IWorkNested"), budget: ArchiveBudget(), depth: 1, isCancelled: { false }, progress: nil
        )
        let found = try FileImportService.importCandidates(in: folder, unpacking: unpacking)
        XCTAssertEqual(found.books.map(\.lastPathComponent), ["allotment-minutes.pages", "Budget.numbers"])
        XCTAssertEqual(found.nonBookFiles.countsByExtension, ["dat": 1])
    }

    // MARK: - The Words

    /// A TRUE cell and a ticked checkbox are said in the interface's
    /// language, by the spreadsheet readers and the Numbers reader alike (FU13).
    func testTrueAndFalseAreSaidInTheInterfacesLanguage() {
        InterfaceLanguage.$scopedLanguage.withValue("es") {
            let formatter = SheetCellFormatter()
            XCTAssertEqual([true, false].map { formatter.text(of: .boolean($0)) }, ["verdadero", "falso"])
            XCTAssertEqual([IWorkWording.labels.trueValue, IWorkWording.labels.falseValue], ["verdadero", "falso"])
        }
    }

    /// The words the reader adds, pinned, and the labels it reads with.
    func testTheWordsTheReaderAdds() {
        XCTAssertEqual(IWorkWording.tableContinues, "The table continues; this reading stops here.")
        XCTAssertEqual(SheetBookWording.trueValue, "true")
        XCTAssertEqual(SheetBookWording.falseValue, "false")
        XCTAssertEqual(IWorkWording.labels.trueValue, SheetBookWording.trueValue, "the words every spreadsheet says (FU13)")
        XCTAssertEqual(IWorkWording.labels.falseValue, SheetBookWording.falseValue)
        XCTAssertEqual(IWorkWording.unreadable, "TextMouth could not read the text of this document.")
        let labels = IWorkWording.labels
        XCTAssertEqual(labels.tableContinues, IWorkWording.tableContinues, "a Pages or Keynote table is no sheet")
        XCTAssertEqual(labels.sheetContinues(10_000), SheetBookWording.rowLimitNotice(rows: 10_000), "a long Numbers table ends as a long sheet does")
        XCTAssertEqual(BookFormat.iworkPages.displayName, "Pages Document")
        XCTAssertEqual(BookFormat.iworkKeynote.displayName, "Keynote Presentation")
        XCTAssertEqual(BookFormat.iworkNumbers.displayName, "Numbers Spreadsheet")
        XCTAssertEqual(BookFormat.iworkNumbers.logName, "Numbers Spreadsheet")
        XCTAssertEqual(IWorkKind(.iworkPages), .pages)
        XCTAssertEqual(IWorkKind(.iworkKeynote), .keynote)
        XCTAssertEqual(IWorkKind(.iworkNumbers), .numbers)
        XCTAssertNil(IWorkKind(.pdf))
    }
}
