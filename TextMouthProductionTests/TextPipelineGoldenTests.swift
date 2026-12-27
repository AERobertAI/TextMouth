import SwiftSoup
import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Golden tests for the text pipeline's performance work (PERF18 to PERF25
/// in TODO-2026-09-04.md). Each change there makes a reading path faster
/// without changing a byte of what it produces, so these tests hold the
/// output recorded on main before the first change (a4d6e10) and compare
/// today's output with it: every content.md the import writes, the reading
/// each book opens to (titles, text, headings, and word counts), and the
/// Markdown and chapters the converters make directly.
///
/// A deliberate change of output (one that bumps the cache format) changes
/// these records too: each failure message shows the digest found, which
/// replaces the one recorded once the new output has been checked.
final class TextPipelineGoldenTests: XCTestCase {

    // MARK: - Every Book Fixture

    /// The books whose caches and readings are recorded: TestData's books
    /// (`TextPipelineFixtures.booksInTestData()`), the review's synthetic books
    /// at sizes a Debug build reads quickly, and the generated EPUBs, by the
    /// name each is recorded under.
    private func goldenBooks() throws -> [(name: String, url: URL)] {
        typealias Fixtures = TextPipelineFixtures
        var books = try Fixtures.booksInTestData()
        books += [
            ("synthetic-256k.txt", try Fixtures.writeText(Fixtures.plainText(bytes: 262_144), named: "Synthetic Prose.txt", for: self)),
            ("synthetic-256k.md", try Fixtures.writeText(Fixtures.markdownWithTables(bytes: 262_144), named: "Synthetic Tables.md", for: self)),
            ("synthetic-128k-inline.html", try Fixtures.writeText(Fixtures.html(bytes: 131_072), named: "Synthetic Inline.html", for: self)),
            ("synthetic-256k-plain.html", try Fixtures.writeText(Fixtures.html(bytes: 262_144, inlineMarkup: false), named: "Synthetic Plain.html", for: self)),
            ("navigation.epub", try Fixtures.writeEPUB(Fixtures.navigationEPUB(), named: "Ferry Timetable.epub", for: self)),
            ("ncx.epub", try Fixtures.writeEPUB(Fixtures.ncxEPUB(), named: "Lock Keeping.epub", for: self)),
            ("converted-12.epub", try Fixtures.writeEPUB(
                Fixtures.convertedBookEPUB(documents: 12, paragraphs: 6, images: 30), named: "Converted Anthology.epub", for: self
            )),
        ]
        return books
    }

    /// What an import made of every golden book, in the books' order: its
    /// content.md and the texts of its chapters. The two comparisons with
    /// replaced code read the same ones, imported once for the class.
    private nonisolated(unsafe) static var importedBooks: [(markdown: String, chapters: [String])] = []

    override class func tearDown() {
        importedBooks = []
        super.tearDown()
    }

    /// `importedBooks`, imported by the first test that asks.
    private func importedGoldenBooks() throws -> [(markdown: String, chapters: [String])] {
        if Self.importedBooks.isEmpty {
            Self.importedBooks = try goldenBooks().map { _, url in
                let book = try TextPipelineFixtures.imported(url, for: self)
                return (
                    try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8),
                    try BookContentAnalysisService.load(book: book).content.chapters.map(\.text)
                )
            }
        }
        return Self.importedBooks
    }

    /// content.md as the import writes it for each golden book, recorded on
    /// main before PERF18: at a4d6e10, and for the two DAISY audio books
    /// that only some checkouts hold, at 6cef1d0 with them present. The
    /// books that gained pages (PG05 to PG08) were recorded again with their
    /// pages; the two audio books last, in a checkout that holds them.
    /// alice.docx was recorded again with B159, which keeps the line breaks
    /// of a Word document, with DR35, which reads its cover's description, and
    /// with FR125, which keeps the two lines drawn between its parts.
    ///
    /// test_book.docx was recorded again when the DOCX reader's emphasis went
    /// through MarkdownEmphasis (its struck sentence is plain text now, and the
    /// quotation marks around two italic phrases stand outside the marks:
    /// the reading text did not change).
    /// With B201 fire-safety-d202-audio.zip was recorded again with its line
    /// breaks, the WIPO treaty with the numbers its sentences begin with, and
    /// the three DAISY 3 books (Lathe, Hyperion, and Are You Ready?) with
    /// their words as the files have them and the numbers of their lists.
    private static let recordedCaches: [String: String] = [
        "alice.docx": "f6980098e06865eb",
        "alice.epub": "7693c954870e8e27",
        "are-you-ready-d3-audio.zip": "9783baedc22b2f4b",
        "converted-12.epub": "65ea3c4fb57ed662",
        "daisy202_test.zip": "73cbd773fe100236",
        "fire-safety-d202-audio.zip": "8fca63ff28f00244",
        "frankenstein.html": "ca20689835e6a4af",
        "hyperion_daisy.zip": "5fa17a0eac64f6e8",
        "lathe_of_heaven_daisy.zip": "a955088a959f39ae",
        "navigation.epub": "81a7213b61c9db3a",
        "ncx.epub": "f7ee1d34be3f7637",
        "pride.txt": "b66f077f6e38e5db",
        "sample.md": "2d9a584acbd95311",
        "synthetic-128k-inline.html": "7112a6c84ea01040",
        "synthetic-256k-plain.html": "f96a6fae58fbd3bf",
        "synthetic-256k.md": "c16d170995d4e3ea",
        "synthetic-256k.txt": "806aeb6f5aae9ae1",
        "test_book.docx": "8e775b2745f139cb",
        "wipo-treaty-d202-text-only.zip": "4e7e9fa5d219e012",
    ]

    /// What each golden book opens to (`TextPipelineFixtures.digest(of:index:)`
    /// of the chapters and index `BookContentAnalysisService.load` returns),
    /// recorded on main before PERF18, as `recordedCaches` was.
    /// navigation.epub was recorded again with B95, which counts its
    /// "日本語です." as three words, not one, and changes nothing else of it,
    /// and alice.docx with B159: 153 of its spaces are the ends of lines,
    /// and with DR35: it begins with "Cover", the description of its cover.
    private static let recordedReadings: [String: String] = [
        "alice.docx": "4a12f591c47ce9fd",
        "alice.epub": "98ad24b7bb26f619",
        "are-you-ready-d3-audio.zip": "6610790ff80afa81",
        "converted-12.epub": "a9fe607222334425",
        "daisy202_test.zip": "62d8163491526652",
        "fire-safety-d202-audio.zip": "48e552dadeeca35d",
        "frankenstein.html": "33e7c31909a348d3",
        "hyperion_daisy.zip": "3767ee59ea3f5f4f",
        "lathe_of_heaven_daisy.zip": "473e4869bbc80966",
        "navigation.epub": "d53e52873599ef05",
        "ncx.epub": "e30260221f303883",
        "pride.txt": "13cc79a1071a228a",
        "sample.md": "29fd3ff8a8da5608",
        "synthetic-128k-inline.html": "9f950f2e3160b6b7",
        "synthetic-256k-plain.html": "786ae6ae01ae07b7",
        "synthetic-256k.md": "aebbd93e18ff88df",
        "synthetic-256k.txt": "9279d920ee2030b6",
        "test_book.docx": "073d8be3776366b6",
        "wipo-treaty-d202-text-only.zip": "c466bbacbbc6eeab",
    ]

    /// content.md as the import wrote it before pages, for the golden books
    /// whose content.md gained page markers, as `recordedCaches` held it
    /// until those commits recorded them again with pages: navigation.epub
    /// (9636b41d, PG05), alice.docx and test_book.docx (94e38ad9, PG07), the
    /// two DAISY books (122509a0, PG08), and the two DAISY audio books only
    /// some checkouts hold (79f74958). hyperion_daisy.zip has no pages: its
    /// words are what changed (B201), and only with pages. alice.docx was
    /// recorded again with the description of its cover (DR35), which a read
    /// without pages gives too.
    private static let recordedCachesBeforePages: [String: String] = [
        "alice.docx": "ae835e1ca182d2f2",
        "are-you-ready-d3-audio.zip": "d1d3f9c2159d5732",
        "fire-safety-d202-audio.zip": "38d5759450e06358",
        "hyperion_daisy.zip": "538946f073739b22",
        "lathe_of_heaven_daisy.zip": "c64cfa237817b844",
        "navigation.epub": "7fb5af1466eab9ab",
        "test_book.docx": "6527183089c8c32c",
        "wipo-treaty-d202-text-only.zip": "8dda044877b014a8",
    ]

    /// Every golden book imports to the content.md recorded for it, and
    /// opens to the recorded chapters, headings, and word counts.
    func testEveryBookKeepsItsRecordedCacheAndReading() throws {
        try compareWithRecordedOutput(try goldenBooks())
    }

    /// Each golden book that gained pages, read again without them
    /// (`includesPages: false`), gives exactly the content.md recorded
    /// before pages: the launch's re-read for pages takes a content.md equal
    /// to that read for TextMouth's own text, and reads it again (PG16).
    /// Each is read as the book read before B26 it was: a read without
    /// pages follows a book's table reading, and an import reads commas.
    func testReadingWithoutPagesGivesTheContentRecordedBeforePages() throws {
        let books = try goldenBooks().filter { Self.recordedCachesBeforePages[$0.name] != nil }
        let everyCheckoutHolds: Set = [
            "alice.docx", "lathe_of_heaven_daisy.zip", "navigation.epub", "test_book.docx", "wipo-treaty-d202-text-only.zip",
        ]
        XCTAssertTrue(everyCheckoutHolds.isSubset(of: Set(books.map(\.name))), "a book that gained pages is missing")
        for (name, url) in books {
            let book = try TextPipelineFixtures.asReadBeforeB26(try TextPipelineFixtures.imported(url, for: self))
            let markdown = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: book, includesPages: false), name)
            XCTAssertEqual(
                TextPipelineFixtures.digest(Data(markdown.utf8)), Self.recordedCachesBeforePages[name],
                "content.md of \(name) read without pages"
            )
        }
    }

    /// A book that cannot be imported fails by name, and so does one whose
    /// output has no record, each with what the comparison found, rather
    /// than as a mismatch with a missing record.
    func testBooksThatCannotBeComparedFailByName() throws {
        let unreadable = try TextPipelineFixtures.writeText("Not a ZIP archive.", named: "Unreadable.epub", for: self)
        let unrecorded = try TextPipelineFixtures.writeText("Words no record names.", named: "Unrecorded.txt", for: self)
        let cases = [
            (name: "unreadable.epub", url: unreadable, failure: "unreadable.epub could not be imported"),
            (name: "unrecorded.txt", url: unrecorded, failure: "unrecorded.txt has no recorded output"),
        ]
        for book in cases {
            let options = XCTExpectedFailure.Options()
            options.issueMatcher = { $0.compactDescription.contains(book.failure) }
            try XCTExpectFailure("\(book.name) fails by name", options: options) {
                try compareWithRecordedOutput([(book.name, book.url)])
            }
        }
    }

    /// Import each of `books` and compare its content.md and reading with
    /// those recorded under its name. A book that cannot be imported, or
    /// whose output has no record, fails by name and the rest are still
    /// compared: an import can fail for a reason the pipeline has no part
    /// in, such as a disk under the import's free-space reserve, and that is
    /// not a change of output.
    private func compareWithRecordedOutput(_ books: [(name: String, url: URL)]) throws {
        for (name, url) in books {
            let book: Book
            do {
                book = try TextPipelineFixtures.imported(url, for: self)
            } catch {
                XCTFail("\(name) could not be imported, so its output was not compared: \(error.localizedDescription)")
                continue
            }
            let opened = try TextPipelineFixtures.goldenReading(of: book, named: name, source: url)
            let cache = TextPipelineFixtures.digest(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)))
            let reading = TextPipelineFixtures.digest(of: opened.content.chapters, index: opened.index)
            guard let recordedCache = Self.recordedCaches[name], let recordedReading = Self.recordedReadings[name] else {
                XCTFail("\(name) has no recorded output (content.md \(cache), reading \(reading)): record both once that output is checked")
                continue
            }
            XCTAssertEqual(cache, recordedCache, "content.md of \(name)")
            XCTAssertEqual(reading, recordedReading, "reading of \(name)")
        }
    }

    // MARK: - EPUB Extraction

    /// The chapters and report the EPUB reader prepares for each generated
    /// EPUB: the digest of each chapter's Markdown in order, the digest of
    /// the chapters themselves, and the report's sentence.
    private static let recordedEPUBExtractions: [String: (markdown: [String], chapters: String, report: String)] = [
        "converted-12.epub": (
            markdown: [
                "e3a6c5c14e55db08",
                "571c607c1fc2bced",
                "0138b8fcaba4dd05",
                "794c5881f58e1c06",
                "881dd55fa878a745",
                "fe792e8aeb5d1596",
                "d2f38994be6e3ae9",
                "683179d269c62715",
                "2ca9d6c3969a51b9",
                "5a2d0cd0ac8ba995",
                "a7af7a8c8525c0f7",
                "e6a3f557e740b058",
            ],
            chapters: "e9fce5faca30b1f7",
            report: "Every chapter was read."
        ),
        "navigation.epub": (
            markdown: [
                "c65f192e68d054e3",
                "058f65047c591628",
                "ba5a0ebb74638753",
                "3c6cb98a64eaf8e7",
                "fc43daeac9c69ca8",
                "77302990b8c5d718",
            ],
            chapters: "a6ddb36bc04099cd",
            report: "3 of 10 chapters could not be read: chapter 6 (“OEBPS/notes.txt”) is a “text/plain” file, which TextMouth cannot read; chapter 7 (“ghost”) has no file listed in this EPUB book; chapter 9 (“OEBPS/text/lost.xhtml”) is missing from this EPUB book."
        ),
        "ncx.epub": (
            markdown: [
                "b22c9de19cf8f824",
                "0e2050414c30df0e",
                "879fd6c13eccde00",
            ],
            chapters: "803241c2eab711ae",
            report: "Every chapter was read."
        ),
    ]

    /// The EPUB reader prepares the recorded Markdown and chapters, and the
    /// recorded report of chapters left out, for each generated EPUB, which
    /// together take every navigation path the reader has.
    func testGeneratedEPUBsPrepareTheRecordedChaptersAndReport() throws {
        typealias Fixtures = TextPipelineFixtures
        let epubs = [
            ("navigation.epub", Fixtures.navigationEPUB()),
            ("ncx.epub", Fixtures.ncxEPUB()),
            ("converted-12.epub", Fixtures.convertedBookEPUB(documents: 12, paragraphs: 6, images: 30)),
        ]
        for (name, entries) in epubs {
            let url = try Fixtures.writeEPUB(entries, named: name, for: self)
            let prepared = try EPUBParser.prepareBook(url: url)
            let recorded = Self.recordedEPUBExtractions[name]
            XCTAssertEqual(prepared.chapters.map { Fixtures.digest($0.markdown) }, recorded?.markdown, "Markdown of \(name)")
            XCTAssertEqual(Fixtures.digest(of: prepared.chapters.map(\.chapter)), recorded?.chapters, "chapters of \(name)")
            XCTAssertEqual(prepared.report.message, recorded?.report, "report of \(name)")
        }
    }

    /// What the generated EPUBs' navigation gives their chapters, named
    /// outright: destinations that only a contents page late in the
    /// reading order names still reach the earlier chapters they lie in,
    /// hidden elements are never read whatever case their attribute is
    /// written in (though a hidden branch of a navigation document's TOC
    /// still names a heading, as EPUB 3.3 asks), the word "hidden" in a
    /// chapter's text is read like any other, an id written with a
    /// character reference is a destination, and a later copy of a member
    /// in the archive is never read.
    func testGeneratedEPUBsKeepEveryDestinationAndLeaveHiddenContentOut() throws {
        typealias Fixtures = TextPipelineFixtures
        let navigation = try EPUBParser.prepareBook(
            url: try Fixtures.writeEPUB(Fixtures.navigationEPUB(), named: "navigation.epub", for: self)
        ).chapters.map(\.chapter)
        let lockKeeping = try EPUBParser.prepareBook(
            url: try Fixtures.writeEPUB(Fixtures.ncxEPUB(), named: "ncx.epub", for: self)
        ).chapters.map(\.chapter)
        let headings = Set((navigation + lockKeeping).flatMap { $0.headings.map(\.text) })
        let text = (navigation + lockKeeping).map(\.text).joined(separator: "\n")

        // Named only by the index at the back of the book.
        for label in ["First mooring", "Second mooring", "Late notes"] {
            XCTAssertTrue(headings.contains(label), label)
        }
        XCTAssertEqual(navigation.last?.title, "Index of places")
        // Named by the navigation document, the NCX, the guide, and a
        // contents page early in the reading order.
        for label in ["Weekday sailings & times", "Night boats", "Fares table", "Signal codes", "The Crossing",
                      "On deck", "Harbor notes", "Moorings", "A hidden branch", "The first lock", "Gates", "Upstream"] {
            XCTAssertTrue(headings.contains(label), label)
        }
        for hidden in ["This paragraph is hidden", "Hidden words", "Mixed-case hidden words", "A hidden item",
                       "A hidden heading", "Capital hidden words", "More capital hidden words",
                       "A contents page that is hidden"] {
            XCTAssertFalse(text.contains(hidden), hidden)
            XCTAssertFalse(headings.contains(hidden), hidden)
        }
        XCTAssertTrue(text.contains("nobody marked it hidden in the markup"))
        XCTAssertTrue(text.contains("Café on the üpper reach"))
        XCTAssertFalse(text.contains("A LATER COPY"))
    }

    /// Markup that never spells "hidden", in any mix of capitals, can give
    /// no element the attribute; markup that does, anywhere, may.
    func testOnlyMarkupSpellingHiddenMayHideAnElement() {
        let mayHide = [
            "<p hidden>a</p>", "<P HIDDEN>a</P>", "<div HiDdEn=\"\">a</div>", "a hidden word in text",
            "hidhidden", "hhidden", "hiddenhidden", "xHIDDEN", "hidden",
        ]
        let cannotHide = [
            "", "<p>plain</p>", "hidde", "idden", "hid den", "hid\u{AD}den", "hid&#100;en",
            "h\u{130}dden", "ｈｉｄｄｅｎ", "<p data-hide=\"1\">a</p>",
        ]
        for markup in mayHide {
            XCTAssertTrue(PublicationSemantics.mayCarryHiddenAttribute(markup), markup)
        }
        for markup in cannotHide {
            XCTAssertFalse(PublicationSemantics.mayCarryHiddenAttribute(markup), markup)
        }
    }

    /// A document's reading-flow rules give, for every element of every
    /// document in the generated EPUBs, exactly the answers the rules for
    /// markup of unknown source give, whether or not its markup can hide.
    func testDocumentReadingFlowAnswersAsTheGeneralRulesDo() throws {
        typealias Fixtures = TextPipelineFixtures
        let documents = (Fixtures.navigationEPUB() + Fixtures.ncxEPUB())
            .filter { entry in [".xhtml", ".html"].contains { entry.path.hasSuffix($0) } }
            .map { String(decoding: $0.data, as: UTF8.self) }
        var checked = 0
        var skipped = 0
        for html in documents {
            let flow = PublicationSemantics.ReadingFlow(source: html)
            if !flow.mayHideElements { skipped += 1 }
            for element in try SwiftSoup.parse(html).getAllElements() {
                XCTAssertEqual(flow.excludes(element), PublicationSemantics.isExcludedFromReadingFlow(element), "\(element)")
                XCTAssertEqual(flow.isHidden(element), PublicationSemantics.isHidden(element), "\(element)")
                checked += 1
            }
        }
        // Both kinds of document were checked.
        XCTAssertGreaterThan(skipped, 0)
        XCTAssertLessThan(skipped, documents.count)
        XCTAssertGreaterThan(checked, 100)
    }

    // MARK: - Word Counts (PERF21)

    /// Every chapter counts the words the split it replaces counted: on the
    /// review's edge strings, five thousand random strings built from pieces
    /// whose neighbors decide where Characters begin, the review's prose,
    /// and the reading text of every TestData book and generated EPUB. A text
    /// with letters of a script that puts no spaces between its words may
    /// count more, never fewer (B95, `WordTallyTests`).
    func testWordCountsMatchTheSplitTheyReplace() throws {
        typealias Fixtures = TextPipelineFixtures
        var texts = Fixtures.edgeTexts + Fixtures.randomTrickyTexts(count: 5_000, seed: 21)
        texts.append(Fixtures.plainText(bytes: 131_072))
        let books = try importedGoldenBooks()
        let chapters = books.flatMap(\.chapters)
        // Every book gave at least one chapter, so none was compared vacuously.
        XCTAssertGreaterThanOrEqual(chapters.count, books.count)
        var unspaced = 0
        for text in texts + chapters {
            let words = Chapter(text: text).wordCount
            let split = TextPipelineBefore.wordCount(text)
            let scalars = text.unicodeScalars.prefix(40).map { String($0.value, radix: 16) }.joined(separator: " ")
            if text.unicodeScalars.contains(where: { WordScript.script(ofLetter: $0) != nil }) {
                unspaced += 1
                XCTAssertGreaterThanOrEqual(words, split, scalars)
            } else {
                XCTAssertEqual(words, split, scalars)
            }
        }
        // The rule for the unspaced scripts excused few texts, so most were compared exactly.
        XCTAssertLessThan(unspaced, texts.count / 3)
    }

    // MARK: - Archive Lookups (PERF20)

    /// Members of an archive whose paths repeat, differ only in case, or
    /// differ only in how an accented letter is encoded, in that order.
    /// Made on each use: `TestZIPEntry` is not `Sendable`, so a static
    /// constant holding it would be shared mutable state.
    private static var lookupEntries: [TestZIPEntry] {
        [
            .folder("Text/"),
            TestZIPEntry("Text/Page.html", Data("first exact".utf8)),
            TestZIPEntry("text/page.HTML", Data("first by case".utf8)),
            TestZIPEntry("Text/Page.html", Data("second exact".utf8)),
            TestZIPEntry("TEXT/PAGE.HTML", Data("second by case".utf8)),
            TestZIPEntry("cafe\u{301}.html", Data("decomposed".utf8)),
            TestZIPEntry("caf\u{E9}.html", Data("composed".utf8)),
        ]
    }

    /// An indexed archive lists every entry in the archive's order, and
    /// finds each path, exactly and without regard to case, as the archive's
    /// own lookups find it: in the archive above, in every archive among
    /// TestData's books, and in the generated EPUBs. Every path is tried as
    /// written, in capitals, and in small letters, with paths no entry has.
    func testIndexedArchiveFindsEveryPathAsTheArchiveDoes() throws {
        typealias Fixtures = TextPipelineFixtures
        var urls = try ["alice.epub", "alice.docx", "test_book.docx", "daisy202_test.zip", "hyperion_daisy.zip",
                        "lathe_of_heaven_daisy.zip", "wipo-treaty-d202-text-only.zip"].map { try requireFile($0) }
        urls.append(try Fixtures.writeEPUB(Self.lookupEntries, named: "lookups.zip", for: self))
        urls.append(try Fixtures.writeEPUB(Fixtures.navigationEPUB(), named: "navigation.epub", for: self))
        urls.append(try Fixtures.writeEPUB(Fixtures.ncxEPUB(), named: "ncx.epub", for: self))
        for url in urls {
            let archive = try Archive(url: url, accessMode: .read)
            let index = IndexedArchive(archive)
            XCTAssertEqual(index.entries.map(\.entry), Array(archive), url.lastPathComponent)
            let paths = index.entries.map(\.path)
            var probes = paths + ["", "missing", "/"]
            probes += paths.map { $0.uppercased() }
            probes += paths.map { $0.lowercased() }
            for path in probes {
                XCTAssertEqual(index[path]?.entry, archive[path], "\(url.lastPathComponent): \(path)")
                let firstFile = archive.first { $0.type == .file && $0.path.lowercased() == path.lowercased() }
                XCTAssertEqual(index.file(matchingCaseInsensitively: path)?.entry, firstFile, "\(url.lastPathComponent): \(path)")
            }
        }
    }

    /// A DAISY book's files are found as the archive finds them: the first
    /// entry at a path wins (paths compare as Swift compares strings, so an
    /// accented letter written either way is one path), and a path no entry
    /// has exactly finds the first file that matches it without regard to
    /// case. Every file is listed, in the archive's order.
    func testArchiveMembersAreFoundAsTheArchiveFindsThem() throws {
        let zip = try makeTemporaryZip(prefix: "TextPipelineLookup", orderedEntries: Self.lookupEntries)
        addTeardownBlock { try? FileManager.default.removeItem(at: zip) }
        let provider = ArchiveFileProvider(archive: try Archive(url: zip, accessMode: .read))

        XCTAssertEqual(try provider.readFile(at: "Text/Page.html"), Data("first exact".utf8))
        XCTAssertEqual(try provider.readFile(at: "text/page.HTML"), Data("first by case".utf8))
        XCTAssertEqual(try provider.readFile(at: "TEXT/page.html"), Data("first exact".utf8))
        XCTAssertEqual(try provider.readFile(at: "caf\u{E9}.html"), Data("decomposed".utf8))
        XCTAssertEqual(try provider.readFile(at: "CAFE\u{301}.HTML"), Data("decomposed".utf8))
        XCTAssertThrowsError(try provider.readFile(at: "Text/Missing.html"))
        XCTAssertEqual(provider.listFiles(), Self.lookupEntries.filter { $0.type == .file }.map(\.path))
    }

    // MARK: - Opening content.md (PERF22)

    /// Cached Markdown that puts the chapter split's every rule to the
    /// test: markers first, last, alone, and in a row; marker lookalikes
    /// that are not whole marker lines (a leading space, words after, a CR
    /// LF line ending, a combining mark after the prefix or the suffix);
    /// titles empty, accented, and holding a comment; sections empty or only
    /// whitespace; and line breaks other than a line feed.
    private static let splitEdgeCases: [String] = [
        "", "\n", "\n\n", "No markers at all.\nSecond line.",
        "<!-- chapter: One -->\nText one.\n<!-- chapter: Two -->\nText two.",
        "Before any marker.\n<!-- chapter: One -->\nText.\n",
        "<!-- chapter: One -->\n<!-- chapter: Two -->\n\n  \t\n<!-- chapter: Three -->\nThree.",
        "<!-- chapter: One -->", "<!-- chapter: One -->\n", "<!-- chapter: Last -->\nEnd without a line feed",
        "<!-- chapter: One -->\r\nCR LF text.\r\n<!-- chapter: Two -->\r\nMore.\r\n",
        "<!-- chapter: One -->\nText.\r\n<!-- chapter: Two -->\nMore.",
        " <!-- chapter: Indented -->\nText.",
        // "<!-- chapter: Words --> after\nText." is not here: ST05b reads a chapter line followed by words as
        // the chapter line and its first line, so the old split no longer matches it; ST05b's own tests pin it.
        "<!-- chapter: \u{301}Mark after the prefix -->\nText.", "<!-- chapter: Mark after the suffix -->\u{301}\nText.",
        "<!-- chapter:  -->\nUntitled.", "<!-- chapter: Caf\u{E9} \u{2014} \u{65E5}\u{672C} -->\nAccented title.",
        "<!-- chapter: Title <!-- old annotation --> kept -->\nText.",
        "<!-- chapter: One -->\n\u{2028}Line separator\u{2028}\n\u{85}\n<!-- chapter: Two -->\n\u{A0}",
        "<!-- chapter: One -->\nA\rB\rC old Mac line ends\n<!-- chapter: Two -->\n\r",
        "<!-- chapter: One -->\n\u{FEFF}\n<!-- chapter: Two -->\n\u{200B}",
    ]

    /// The split finds the chapters the line-array split found, with the
    /// same titles and the same trimmed text, for every golden book's
    /// content.md, the edge cases above, and two thousand random documents
    /// of marker lines and tricky text.
    func testChapterSplitMatchesTheSplitItReplaces() throws {
        typealias Fixtures = TextPipelineFixtures
        var documents = Self.splitEdgeCases
        documents += try importedGoldenBooks().map(\.markdown)
        var random = SeededGenerator(state: 22)
        let markers = ["<!-- chapter: A -->", "<!-- chapter: B c -->", "<!-- chapter:  -->", "<!-- chapter: \u{E9} -->"]
        let lines = markers + Fixtures.randomTrickyTexts(count: 60, maximumPieces: 8, seed: 2_222)
        for _ in 0..<2_000 {
            let count = Int(random.next() % 12)
            documents.append((0..<count).map { _ in lines[Int(random.next() % UInt64(lines.count))] }.joined(separator: "\n"))
        }
        for markdown in documents {
            let split = MarkdownCacheService.splitChapters(markdown)
            let before = TextPipelineBefore.splitChapters(markdown)
            XCTAssertEqual(split.map(\.title), before.map(\.title), markdown.debugDescription)
            XCTAssertEqual(split.map(\.content), before.map(\.content), markdown.debugDescription)
        }
    }

    /// A marker line too short to hold the marker's prefix and suffix apart
    /// (`<!-- chapter: -->`, whose one space both share) names a chapter
    /// with no title. Reading a title there once stopped the app, so a
    /// Markdown book holding that line could not be opened.
    func testAMarkerTooShortForATitleNamesAnUntitledChapter() {
        let sections = MarkdownCacheService.splitChapters("<!-- chapter: -->\nWords.\n<!-- chapter: Two -->\nMore.")
        XCTAssertEqual(sections.map(\.title), ["", "Two"])
        XCTAssertEqual(sections.map(\.content), ["Words.", "More."])
    }

    // MARK: - A Chapter Line Followed by Words (ST05b)

    /// A chapter line with words after it begins its chapter, and the words
    /// are the chapter's first line; an Edit Text change can leave them there.
    func testWordsAfterAChapterLineStayInThatChapter() {
        let sections = MarkdownCacheService.splitChapters(
            "<!-- chapter: Alpha -->\nAlpha words.\n<!-- chapter: Bravo -->Bravo words.\nMore bravo.\n"
        )
        XCTAssertEqual(sections.map(\.title), ["Alpha", "Bravo"])
        XCTAssertEqual(sections.map(\.content), ["Alpha words.", "Bravo words.\nMore bravo."])

        // A space between the marker and the words changes nothing.
        let spaced = MarkdownCacheService.splitChapters("<!-- chapter: Words --> after\nText.")
        XCTAssertEqual(spaced.map(\.title), ["Words"])
        XCTAssertEqual(spaced.map(\.content), ["after\nText."])
    }

    /// A chapter line alone, with nothing or only whitespace after it, splits
    /// as it always has; so does an untitled one with words after it.
    func testAChapterLineAloneSplitsAsBefore() {
        let sections = MarkdownCacheService.splitChapters(
            "<!-- chapter: One -->\nFirst.\n<!-- chapter: Two -->\nSecond.\n"
        )
        XCTAssertEqual(sections.map(\.title), ["One", "Two"])
        XCTAssertEqual(sections.map(\.content), ["First.", "Second."])

        // Trailing whitespace after a chapter line leaves it no marker, as before.
        XCTAssertTrue(MarkdownCacheService.splitChapters("<!-- chapter: A -->  \nText.").isEmpty)

        let untitled = MarkdownCacheService.splitChapters("<!-- chapter: -->Words.\n")
        XCTAssertEqual(untitled.map(\.title), [""])
        XCTAssertEqual(untitled.map(\.content), ["Words."])
    }

    /// An annotation inside the title (caches before format 3.0.5) does not
    /// end the marker early, and the words after the real end are read.
    func testAnAnnotationInTheTitleDoesNotEndAChapterLineBeforeItsWords() {
        let sections = MarkdownCacheService.splitChapters("<!-- chapter: Title <!-- old --> kept -->Words.\n")
        XCTAssertEqual(sections.map(\.title), ["Title  kept"])
        XCTAssertEqual(sections.map(\.content), ["Words."])
    }

    // MARK: - Markdown Literals and Plain-Text Headings (PERF23)

    /// Every scalar of the Basic Multilingual Plane, and every 97th of the
    /// planes above it, in one string.
    private static let manyScalars: String = {
        let values = Array(UInt32(0)...0xFFFF) + Array(stride(from: UInt32(0x10000), through: 0x10FFFF, by: 97))
        return String(String.UnicodeScalarView(values.compactMap(Unicode.Scalar.init)))
    }()

    /// The texts the plain-text comparisons read: the review's edge strings,
    /// random strings of tricky pieces, its prose, every scalar above, and
    /// TestData's Pride and Prejudice and Markdown sample.
    private func plainTextComparisonInputs() throws -> [String] {
        typealias Fixtures = TextPipelineFixtures
        var texts = Fixtures.edgeTexts + Fixtures.randomTrickyTexts(count: 3_000, seed: 23)
        texts.append(Fixtures.plainText(bytes: 131_072))
        texts.append(Self.manyScalars)
        texts.append(try TextFileDecoder.readText(at: try requireFile("pride.txt"), format: .txt))
        texts.append(try TextFileDecoder.readText(at: try requireFile("sample.md"), format: .markdown))
        return texts
    }

    /// Escaping writes exactly what escaping a scalar at a time wrote.
    func testEscapingMatchesTheScalarLoopItReplaces() throws {
        for text in try plainTextComparisonInputs() {
            XCTAssertEqual(MarkdownLiteral.escaped(text), TextPipelineBefore.escaped(text), text.debugDescription.prefix(80).description)
        }
    }

    /// Lines whose capitals, small letters, and line endings put the
    /// plain-text heading rules to the test, a few hundred random ones per
    /// document: all-caps lines with and without other scripts, lines that
    /// uppercasing changes only outside ASCII, titlecase digraphs,
    /// ligatures, sharp s, dotted and dotless i, Greek, Cherokee, Roman
    /// numerals, combining marks, ATX and setext syntax, and lines either
    /// side of 3 and 80 Characters.
    private static func headingTestDocuments(count: Int, seed: UInt64) -> [String] {
        let lines = [
            "CHAPTER ONE", "Chapter one", "chapter one", "\u{C9}COLE", "\u{E9}cole", "STRASSE", "stra\u{DF}e",
            "\u{1E9E}AUS", "\u{1C5}OKTOR", "\u{1C4}OKTOR", "\u{FB01}NAL", "\u{3A3}\u{39F}\u{3A6}\u{399}\u{391}",
            "\u{3C3}\u{3BF}\u{3C6}\u{3B9}\u{3B1}", "\u{130}STANBUL", "\u{131}stanbul", "\u{13A0}\u{13A1}\u{13A2}",
            "\u{AB70}\u{AB71}\u{AB72}", "\u{216B} ROMAN", "\u{217B} roman", "CAFE\u{301}", "cafe\u{301}",
            "\u{65E5}\u{672C}\u{8A9E}", "ABC 123 def", "123 ABC", "A B C", "AB", "ABC", "MIXED case LINE",
            "# Heading #", "###", "####### seven", "## ", "===", "---", "--", "=====", "-----", "", "   ", "\t",
            String(repeating: "A", count: 80), String(repeating: "A", count: 81), "A\u{0}BC", "\u{0}",
            "PART \u{2160}: THE \u{C6}THER", "ONE\u{2028}TWO", "x", "plain prose of an ordinary line",
            // Lines that begin a paragraph (B198), and one wider than a page (B210).
            "\u{3000}\u{65E5}\u{672C}\u{3002}", "\u{300C}\u{65E5}\u{672C}\u{300D}",
            Array(repeating: "prose", count: 40).joined(separator: " "),
        ]
        let separators = ["\n", "\n", "\n", "\r\n", "\r", "\u{2028}", "\u{85}", "\n\n"]
        var random = SeededGenerator(state: seed)
        return (0..<count).map { _ in
            (0..<Int(random.next() % 300)).map { _ in
                lines[Int(random.next() % UInt64(lines.count))] + separators[Int(random.next() % UInt64(separators.count))]
            }.joined()
        }
    }

    /// The line analysis finds the headings and paragraphs it found before:
    /// on every plain-text comparison input, on the plain-text fixture the
    /// parser tests share, and on five hundred documents of lines chosen to
    /// test the heading rules.
    func testPlainTextBlocksMatchTheAnalysisTheyReplace() throws {
        var texts = try plainTextComparisonInputs() + Self.headingTestDocuments(count: 500, seed: 2_323)
        texts.append(PlainTextFixture.combined)
        for text in texts {
            XCTAssertEqual(PlainTextParser.blocks(in: text), TextPipelineBefore.PlainText.blocks(in: text), text.debugDescription.prefix(80).description)
        }
    }

    // MARK: - Markdown Whitespace (PERF25)

    /// Normalizing whitespace writes exactly what the regular expression
    /// wrote: for a line ending in each scalar of the Basic Multilingual
    /// Plane and every 97th above it, alone, doubled, and after a space; for
    /// runs of mixed whitespace and blank lines; and for the other
    /// plain-text inputs, the review's Markdown with tables among them.
    func testWhitespaceNormalizationMatchesTheExpressionItReplaces() throws {
        typealias Fixtures = TextPipelineFixtures
        let scalars = Self.manyScalars.unicodeScalars.filter { $0 != "\n" }
        var texts = [scalars.map { "a\($0)\n\($0)\($0)\nb \($0)\n\($0)" }.joined(separator: "\n")]
        let whitespace = [" ", "\t", "\u{0B}", "\u{0C}", "\r", "\u{85}", "\u{A0}", "\u{2028}", "\u{2029}", "\u{3000}", "\u{200B}", "\n", "\n\n", "x"]
        var random = SeededGenerator(state: 25)
        for _ in 0..<2_000 {
            texts.append((0..<Int(random.next() % 24)).map { _ in whitespace[Int(random.next() % UInt64(whitespace.count))] }.joined())
        }
        texts += try plainTextComparisonInputs()
        texts.append(Fixtures.markdownWithTables(bytes: 131_072))
        for text in texts {
            XCTAssertEqual(
                ParserUtilities.normalizeMarkdownWhitespace(text), TextPipelineBefore.normalizedWhitespace(text),
                text.debugDescription.prefix(80).description
            )
        }
    }

    // MARK: - DAISY Audio (PERF24)

    /// The generated DAISY audio book as a deflated ZIP archive, and as a
    /// folder of loose files, removed when the test ends.
    private func daisyAudioBookCopies(audioBytes: Int) throws -> (files: [String: Data], zip: URL, folder: URL) {
        let files = TextPipelineFixtures.daisyAudioBook(audioBytes: audioBytes)
        let zip = try makeTemporaryZip(
            prefix: "TextPipelineDAISY",
            orderedEntries: files.keys.sorted().map { TestZIPEntry($0, files[$0] ?? Data()) },
            compressionMethod: .deflate
        )
        addTeardownBlock { try? FileManager.default.removeItem(at: zip) }
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        for (path, data) in files {
            try data.write(to: folder.appendingPathComponent(path))
        }
        return (files, zip, folder)
    }

    /// Converting a DAISY audio book copies each audio file byte for byte,
    /// from a ZIP archive and from a folder of loose files, and writes the
    /// same manifest, as a package served from memory converts.
    func testDAISYAudioIsCopiedByteForByte() throws {
        let book = try daisyAudioBookCopies(audioBytes: 300_000)
        let providers: [(String, DAISYFileProvider)] = [
            ("archive", ArchiveFileProvider(archive: try Archive(url: book.zip, accessMode: .read))),
            ("folder", DirectoryFileProvider(baseURL: book.folder)),
            ("memory", InMemoryDAISYPackage(text: [:], binary: book.files)),
        ]
        var manifests: [Data] = []
        for (name, provider) in providers {
            let audio = try TextPipelineFixtures.temporaryFolder(for: self)
            let manifest = try DAISYAudioConverter.convertToAudioBook(from: provider, version: .daisy202, toDirectory: audio)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: audio.path).sorted(), ["extra.mp3", "track.mp3"], name)
            for file in ["extra.mp3", "track.mp3"] {
                XCTAssertEqual(try Data(contentsOf: audio.appendingPathComponent(file)), book.files[file], "\(name): \(file)")
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            manifests.append(try encoder.encode(manifest))
        }
        XCTAssertEqual(Set(manifests).count, 1)
    }

    /// Converting a DAISY audio book from a ZIP archive holds no audio file
    /// whole in memory: the heap grows by far less than the 32 MB audio file
    /// while it is copied, as it grew by more than the whole file when each
    /// file was read into memory before being written out.
    func testDAISYAudioIsCopiedWithoutBeingHeldInMemory() throws {
        let book = try daisyAudioBookCopies(audioBytes: 32 * 1_048_576)
        let provider = ArchiveFileProvider(archive: try Archive(url: book.zip, accessMode: .read))
        let audio = try TextPipelineFixtures.temporaryFolder(for: self)
        let baseline = HeapSampler.heapInUse()
        let sampler = HeapSampler()
        _ = try DAISYAudioConverter.convertToAudioBook(from: provider, version: .daisy202, toDirectory: audio)
        let growth = sampler.stop() - baseline
        XCTAssertLessThan(growth, 8 * 1_048_576, "the heap grew by \(growth / 1_048_576) MB")
        XCTAssertEqual(try Data(contentsOf: audio.appendingPathComponent("track.mp3")), book.files["track.mp3"])
    }

    /// An audio file an import refuses, because it holds more than the
    /// archive records for it, or other bytes than the archive was given, ends
    /// the conversion with the damage it was refused for, and nothing of it is
    /// left behind (B86).
    func testRefusedDAISYAudioLeavesNothingBehind() throws {
        let refusals: [(reason: String, spoil: (URL) throws -> Void)] = [
            (ArchiveEntryOverflow.pastDeclaredSize(path: "track.mp3", declared: 1_000).reason, {
                try setRecordedSize(of: "track.mp3", in: $0, to: 1_000)
            }),
            ("its contents do not match the checksum stored with them", {
                try setRecordedChecksum(of: "track.mp3", in: $0, to: 1)
            }),
        ]
        for refusal in refusals {
            let book = try daisyAudioBookCopies(audioBytes: 300_000)
            try refusal.spoil(book.zip)
            let provider = ArchiveFileProvider(
                archive: try Archive(url: book.zip, accessMode: .read), holdingToDeclaredSizes: true
            )
            let audio = try TextPipelineFixtures.temporaryFolder(for: self)
            XCTAssertThrowsError(
                try DAISYAudioConverter.convertToAudioBook(from: provider, version: .daisy202, toDirectory: audio), refusal.reason
            ) { error in
                XCTAssertEqual(
                    error.localizedDescription,
                    DAISYParserError.malformedXML(file: "track.mp3", reason: refusal.reason).localizedDescription
                )
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: audio.path), [], refusal.reason)
        }
    }

    // MARK: - HTML Conversion (PERF18)

    /// Small documents whose emphasis and links take every branch of the
    /// converter's inline wrapping, with the Markdown recorded for each.
    private static let recordedConversions: [(html: String, markdown: String)] = [
        ("<p>Plain <em>emphasis</em> and <strong>strong</strong> words.</p>", "Plain *emphasis* and **strong** words\\."),
        ("<p><em>outer <strong>inner</strong> outer</em> and <b><i>both</i></b></p>", "*outer inner outer* and **both**"),
        ("<p><em>see <a href=\"x.html\">the link</a> here</em></p>", "*see [the link](<x.html>) here*"),
        ("<p><a href=\"y.html\"><b>bold link</b></a> and <a href=\"z\"><em>a</em> b <em>c</em></a></p>", "[**bold link**](<y.html>) and [*a* b *c*](<z>)"),
        ("<p><em>*star*</em> <i>[bracket]</i> <b>\"quoted\"</b> <em>(paren)</em>.</p>", "\\*star\\* \\[*bracket*\\] \\\"**quoted**\\\" \\(*paren*\\)\\."),
        ("<p><em>path\\</em> <em>a\\*</em> <strong>\\\\</strong></p>", "*path*\\\\ *a*\\\\\\* \\\\\\\\"),
        ("<p>Café <em>naïve façade</em> — “quoted” <a href=\"z\">Ångström</a> 👍🏽</p>", "Café *naïve façade* — “quoted” [Ångström](<z>) 👍🏽"),
        ("<p>x<em> \u{301}mark</em>y and e<em>\u{301}</em>f and 日本<em>語</em>です</p>", "x *\u{301}mark*y and e*\u{301}*f and 日本*語*です"),
        ("<p><em>one</em><em>two</em> <em>three</em><strong>four</strong></p>", "*one*two *three*four"),
        ("<p>a<em></em>b a<em> </em>b a<a href=\"q\"> </a>b</p>", "ab a b a b"),
        ("<p><em><code>code</code> after</em> and <em>before <code>code</code></em></p>", "*`code` after* and before `code`"),
        ("<p><em>line<br>break</em> and <a href=\"l\">link<br>break</a></p>", "line  \nbreak and link  \nbreak"),
        ("<p>a<a href=\"q\"> spaced </a>b and <a href=\"a&lt;b&gt;\\c d\">odd</a></p>", "a [spaced](<q>) b and [odd](<a\\<b\\>\\\\c d>)"),
        ("<p><a href=\"r\"><img alt=\" Alt text \" src=\"i.png\"></a> and <a href=\"\">empty href</a></p>", "[![Alt text](<i.png>)](<r>) and empty href"),
        ("<p><em>— dash</em> <em>dash —</em> <em>“quote”</em> <em>¿qué?</em></p>", "— *dash* *dash* — “*quote*” ¿*qué*\\?"),
        ("<ul><li><em>item</em> one</li><li>two <a href=\"t\">link</a></li></ul><blockquote><p><b>Bold</b> quote</p></blockquote>", "- *item* one\n- two [link](<t>)\n\n> **Bold** quote"),
        ("<h2 id=\"h\"><em>Heading</em> words</h2><p><em>after heading</em></p>", "## Heading words\n\n*after heading*"),
    ]

    /// Each small document converts to the Markdown recorded for it.
    func testInlineMarkupConvertsToTheRecordedMarkdown() throws {
        for (html, markdown) in Self.recordedConversions {
            XCTAssertEqual(try HTMLToMarkdownConverter.convert(html, stripDuplicateNavigation: true), markdown, html)
        }
    }

    /// Converting HTML takes time in proportion to its length, however many
    /// emphases and links it holds. Each one once copied all the Markdown
    /// converted before it (PERF18), so eight times the document took about
    /// forty times as long in a Debug build (and sixty in Release); now it
    /// takes about eight times as long. The bound between the two leaves
    /// room for a busy machine, and each time is the fastest of three runs.
    func testInlineMarkupConversionTimeGrowsInProportionToTheDocument() throws {
        let short = TextPipelineFixtures.html(bytes: 32_768)
        let long = TextPipelineFixtures.html(bytes: 262_144)
        let shortTime = try TextPipelineFixtures.fastestTime(of: 3) { _ = try HTMLToMarkdownConverter.convert(short) }
        let longTime = try TextPipelineFixtures.fastestTime(of: 3) { _ = try HTMLToMarkdownConverter.convert(long) }
        print(String(format: "PERF18 scaling: %.1f ms for 32 KB, %.1f ms for 256 KB", shortTime * 1_000, longTime * 1_000))
        XCTAssertLessThan(
            longTime, shortTime * 20,
            String(format: "%.0f ms for 256 KB against %.0f ms for 32 KB", longTime * 1_000, shortTime * 1_000)
        )
    }

    /// The review's synthetic HTML, with and without inline markup, converts
    /// to the recorded Markdown, by digest.
    private static let recordedSyntheticConversions: [String: String] = [
        "inline-256k": "ef83cc42b1dbbdfb",
        "inline-64k": "0078e5dcc4e8f60d",
        "plain-512k": "deca566528fcc977",
    ]

    /// The review's synthetic HTML converts to the recorded Markdown.
    func testSyntheticHTMLConvertsToTheRecordedMarkdown() throws {
        let documents = [
            ("inline-64k", TextPipelineFixtures.html(bytes: 65_536)),
            ("inline-256k", TextPipelineFixtures.html(bytes: 262_144)),
            ("plain-512k", TextPipelineFixtures.html(bytes: 524_288, inlineMarkup: false)),
        ]
        for (name, html) in documents {
            let markdown = try HTMLToMarkdownConverter.convert(html, stripDuplicateNavigation: true)
            XCTAssertEqual(TextPipelineFixtures.digest(markdown), Self.recordedSyntheticConversions[name], name)
        }
    }
}
