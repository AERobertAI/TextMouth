import XCTest
import UniformTypeIdentifiers
@testable import TextMouth
@testable import TextMouthParsers

/// A slide deck imported as a book (FMT33, FMT36), from end to end: the
/// format its file is taken for, the title and author the book is listed
/// by, the headings and pages a listener moves by, the words read and not
/// read, and the sentences of a deck that is refused.
final class SlideImportTests: XCTestCase {

    // MARK: - The Format

    /// Every deck's extension is the Presentation format, in any capitals.
    func testEveryDecksExtensionIsThePresentationFormat() {
        XCTAssertEqual(BookFormat.slides.rawValue, "slides")
        XCTAssertEqual(BookFormat.slides.displayName, "Presentation")
        XCTAssertEqual(BookFormat.slides.logName, "Presentation")
        XCTAssertEqual(
            BookFormat.slides.fileExtensions,
            // PowerPoint's and OpenDocument's, then PowerPoint 97-2003's (FMT57).
            ["pptx", "ppsx", "potx", "pptm", "ppsm", "potm", "odp", "otp", "fodp", "ppt", "pps", "pot"]
        )
        for name in ["a.pptx", "a.PPSX", "a.potx", "a.pptm", "a.ppsm", "a.potm", "a.odp", "a.otp", "a.Fodp"] {
            XCTAssertEqual(BookFormat.detect(from: URL(fileURLWithPath: "/Users/reader/\(name)")), .slides, name)
        }
        XCTAssertTrue(BookFormat.slides.isBookAmongOtherFiles)
        XCTAssertNil(RefusedFormatAdvice.advice(forExtension: "pptx"), "a format that is read has no advice for its refusal")
        XCTAssertNil(RefusedFormatAdvice.advice(forExtension: "odp"))
    }

    /// A deck has pages from its first reading (a slide is a page), reads
    /// its own title and author, and is refused when it holds no text.
    func testTheFormatsPlaceInTheImport() {
        XCTAssertNotNil(PageReaderVersions.current(for: .slides))
        XCTAssertTrue(ImportedFileMetadata.readsFile(of: .slides))
        XCTAssertFalse(BookFormat.slides.isAudio)
    }

    /// The file panels offer every deck: the system's types for PowerPoint
    /// and OpenDocument presentations, and the app's own for a flat one.
    func testTheFilePanelsOfferDecks() throws {
        let offered = Set(FileImportService.supportedTypes.map(\.identifier))
        for identifier in [
            "org.openxmlformats.presentationml.presentation", "org.openxmlformats.presentationml.slideshow",
            "org.oasis-open.opendocument.presentation", "com.textmouth.fodp",
        ] {
            XCTAssertTrue(offered.contains(identifier), identifier)
        }
        for (name, identifier) in [
            ("PowerPoint Presentation (PPTX)", "org.openxmlformats.presentationml.presentation"),
            ("OpenDocument Presentation (ODP)", "org.oasis-open.opendocument.presentation"),
        ] {
            let type = try XCTUnwrap(documentType(listingContentType: identifier), identifier)
            XCTAssertEqual(type["CFBundleTypeName"] as? String, name)
            XCTAssertEqual(type["CFBundleTypeRole"] as? String, "Viewer")
            XCTAssertEqual(type["LSHandlerRank"] as? String, "Alternate")
        }
    }

    // MARK: - Importing

    /// The headings of the sample deck's book: a heading for each shown
    /// slide, its number and its title when it has one.
    private let harbourHeadings = [
        "1: Slide 1: Harbour Pilot Briefing", "1: Slide 2: Tide Windows", "1: Slide 4: Berths", "1: Slide 5",
    ]

    /// Imports a copy of `sample` and asserts what every form of the sample
    /// deck gives: the format, the names, the headings, a page for each
    /// shown slide labelled with its number in the deck, and the words.
    private func assertHarbourImports(
        _ sample: String, containing words: [String], file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let book = try importedForTest(try copyOfFormatSample(sample)).book
        XCTAssertEqual(book.format, .slides, sample, file: file, line: line)
        XCTAssertEqual(book.title, "Harbour Pilot Briefing", sample, file: file, line: line)
        XCTAssertEqual(book.author, "A. Sample", sample, file: file, line: line)
        XCTAssertEqual(book.pageReaderVersion, try XCTUnwrap(PageReaderVersions.current(for: .slides)), sample, file: file, line: line)

        let content = try openedContent(of: book)
        XCTAssertEqual(headingLines(of: content), harbourHeadings, sample, file: file, line: line)
        // The hidden third slide has no page: Go to Page 4 is the lecturer's slide 4.
        XCTAssertEqual(content.pages.breaks.map(\.label), ["1", "2", "4", "5"], sample, file: file, line: line)
        let text = allText(of: content)
        let common = [
            "Morning tide, berth nine", "High water at 06:40", "Slack lasts twenty minutes",
            "Check the gauge before leaving the quay.", "Chart of the channel with the dredged lane marked",
            "Speaker notes:", "Remind the crew that the gauge reads in metres.",
            "Berth table", "Berth, Depth, Crane", "Nine, 11 metres, Yes", "Twelve, 8 metres", "Closed for dredging",
            "North quay", "South quay", "Questions for the harbour master", "Pilot ladder side",
        ]
        for expected in common + words {
            XCTAssertTrue(text.contains(expected), "\(sample) lacks “\(expected)”", file: file, line: line)
        }
        for unread in ["Old Schedule", "Do not read this slide", "Port Authority", "1 March", "Draft only", "Ribbon", "Fallback"] {
            XCTAssertFalse(text.contains(unread), "\(sample) holds “\(unread)”", file: file, line: line)
        }
    }

    /// The PowerPoint sample imports as a book of its shown slides.
    func testAPowerPointDeckImportsAsABook() throws {
        try assertHarbourImports("pptx/harbour.pptx", containing: ["Signal", "Approach", "Moor", "Wind limit: 25 knots"])
    }

    /// The OpenDocument sample imports the same, from its package and from
    /// its flat document.
    func testAnOpenDocumentDeckImportsAsABook() throws {
        try assertHarbourImports("odp/harbour.odp", containing: [])
        try assertHarbourImports("fodp/harbour.fodp", containing: [])
    }

    /// The deck pandoc wrote imports under the title and author of its own
    /// properties, a heading to a slide, its table a row at a time, and its
    /// notes after the slide they belong to.
    func testThePandocDeckImports() throws {
        let book = try importedForTest(try copyOfFormatSample("pptx/tides.pptx")).book
        XCTAssertEqual(book.format, .slides)
        XCTAssertEqual(book.title, "Tide Tables for Beginners")
        XCTAssertEqual(book.author, "Odile Banerjee")
        let content = try openedContent(of: book)
        XCTAssertEqual(
            headingLines(of: content),
            [
                "1: Slide 1: Tide Tables for Beginners", "1: Slide 2: Welcome to the tide tables",
                "1: Slide 3: Reading the chart", "1: Slide 4: Questions",
            ]
        )
        XCTAssertEqual(content.pages.breaks.map(\.label), ["1", "2", "3", "4"])
        let text = allText(of: content)
        XCTAssertTrue(text.contains("Port, High, Low"), text)
        XCTAssertTrue(text.contains("Alder Quay, 4.2, 0.6"), text)
        let notes = try XCTUnwrap(text.range(of: "Speaker notes:"))
        let chart = try XCTUnwrap(text.range(of: "Dunmere, 3.8, 0.4"))
        let questions = try XCTUnwrap(text.range(of: "Ask now, or write to the harbour office."))
        XCTAssertTrue(chart.upperBound <= notes.lowerBound && notes.upperBound <= questions.lowerBound, "the notes follow their slide")
    }

    /// What the direct reader makes of a deck is what the cache holds: the
    /// same title, author, headings, and words.
    func testTheDirectReaderReadsWhatTheCacheHolds() throws {
        let copy = try copyOfFormatSample("pptx/harbour.pptx")
        let direct = try BookParser.parse(url: copy, format: .slides)
        XCTAssertEqual(direct.title, "Harbour Pilot Briefing")
        XCTAssertEqual(direct.author, "A. Sample")
        XCTAssertEqual(headingLines(of: direct), harbourHeadings)
        let cached = try openedContent(of: try importedForTest(copy).book)
        XCTAssertEqual(direct.chapters.map(\.text), cached.chapters.map(\.text))
    }

    /// A deck whose properties hold only PowerPoint's own stand-in title,
    /// and one with no properties, are listed by their file's name and an
    /// unknown author.
    func testADeckWithoutANameOfItsOwnIsListedByItsFile() throws {
        let core = """
            <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
            xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>PowerPoint Presentation</dc:title>\
            <dc:creator> </dc:creator></cp:coreProperties>
            """
        let slides = [pptxSlideXML(pptxTitle("Quay Rota") + pptxShape(pptxParagraph("Monday: north quay")))]
        for (name, overrides) in [
            ("Stand-in.pptx", ["docProps/core.xml": core]), ("Bare.pptx", [:]), ("Damaged.pptx", ["docProps/core.xml": "<cp:coreProperties"]),
        ] as [(String, [String: String?])] {
            let book = try importedForTest(try makePPTXPackage(slides: slides, overrides: overrides, named: name)).book
            XCTAssertEqual(book.title, (name as NSString).deletingPathExtension, name)
            XCTAssertEqual(book.author, Book.unknownAuthor, name)
            XCTAssertEqual(headingLines(of: try openedContent(of: book)), ["1: Slide 1: Quay Rota"], name)
        }
    }

    // MARK: - Refusals

    /// A deck that cannot be read is refused in a sentence that says what
    /// it was read as, and leaves nothing behind.
    @MainActor
    func testADamagedDeckIsRefusedByName() throws {
        let unreadable = "This file could not be read as a presentation. It may be damaged, or another kind of file."
        XCTAssertEqual(SlideDeckError.unreadable.localizedDescription, unreadable)
        let cut = String(pptxSlideXML(pptxTitle("Cut short")).dropLast(25))
        try assertImportRefused(try makePPTXPackage(slides: [cut]), saying: unreadable)
        try assertImportRefused(try makeSlideFile("Minutes of the harbour board", named: "Minutes.fodp"), saying: unreadable)
    }

    /// A deck with no slide to read, an empty one or one whose slides are
    /// all hidden, would be a silent book, and is refused as one.
    @MainActor
    func testADeckWithNoSlideToReadIsRefused() throws {
        let hidden = try makePPTXPackage(slides: [pptxSlideXML(pptxTitle("Unseen"), attributes: " show=\"0\"")], named: "Hidden.pptx")
        try assertImportRefused(hidden, saying: "This file has no text to read.")
        let empty = try makeODPPackage(content: odpContentXML(""), named: "Empty.odp")
        try assertImportRefused(empty, saying: "This file has no text to read.")
    }

    /// A deck whose package is locked with a password: the reader refuses
    /// it in the words that say so, the library knows it for a protected
    /// book, and the import takes it as a locked book, as it takes any book
    /// with a password (FR41): listed by its file's name, none of its text
    /// read until it is unlocked.
    func testADeckLockedWithAPasswordIsALockedBook() throws {
        let locked = try makePPTXPackage(slides: [pptxSlideXML(pptxTitle("Secret"))], named: "Locked.pptx")
        try markEncrypted(["ppt/slides/slide1.xml"], in: locked)
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: locked, format: .slides), .zip)
        assertDeckRefused(locked, with: PasswordProtectedDocument(), "a locked package")
        XCTAssertEqual(
            PasswordProtectedDocument().localizedDescription,
            "This document is protected by a password. Save a copy without the password, then import that copy."
        )
        let book = try importedForTest(locked).book
        XCTAssertEqual(book.format, .slides)
        XCTAssertEqual(book.title, "Locked")
        XCTAssertEqual(book.totalWordCount ?? 0, 0, "nothing of a locked deck is read at import")
    }
}
