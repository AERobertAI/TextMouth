import PDFKit
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A test of scans that are read again (B225, FU98): a scanned PDF of four
/// pages in the library, whose pages read as the test says, never by Vision.
class ScanReadingTestCase: CloudMaintenanceTestCase {
    /// What the scan's pages say when it is added.
    static let words = [
        "Notice", "The ferry timetable changes on Monday", "Tickets are sold on the quay beside the crane",
        "The gates close early on Sunday evening",
    ]
    /// A later reading, of which the second and the fourth page have less text than that, and the first more.
    static let poorer = ["Notice of works at the harbour", "The ferry", words[2], "The gates"]
    /// The better pages of both.
    static let better = [poorer[0], words[1], words[2], words[3]]

    /// The recognizer to put back when the test ends.
    private var previous: (any PDFPageTextRecognizer)?

    override func setUpWithError() throws {
        try super.setUpWithError()
        previous = PDFTextParser.defaultRecognizer
    }

    override func tearDownWithError() throws {
        PDFTextParser.defaultRecognizer = previous
        try super.tearDownWithError()
    }

    /// Has every scan's pages read as `pages` from now on; recognition fails
    /// on a page given as nil. `asked` hears each page's number as it is read.
    /// - Returns: The recognizer, which knows the pages it was asked for.
    @discardableResult
    func recognize(_ pages: [String?], asked: @escaping (Int) -> Void = { _ in }) -> ScriptedTextRecognizer {
        let recognizer = ScriptedTextRecognizer { request in
            asked(request.pageNumber)
            guard let words = pages[request.pageNumber - 1] else { throw PDFTextRecognitionError.failed("the model gave up") }
            return [PDFFixtures.line(words, at: request.region)]
        }
        PDFTextParser.defaultRecognizer = recognizer
        return recognizer
    }

    /// content.md of the scan whose pages read as `pages`: its outline puts a heading on the last two.
    func markdown(_ pages: [String]) -> String {
        zip(1..., pages).map { page, words in
            // Outline headings start with their own newline after the marker.
            let heading = page == 3 ? "\n# Fares\n\n" : page == 4 ? "\n# Gates\n\n" : ""
            return "<!-- page: \(page) -->\n\n\(heading)\(words)"
        }.joined(separator: "\n\n")
    }

    /// What the scan's content.md holds now.
    func text(of book: Book) throws -> String {
        try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
    }

    /// Adds the scan to a library folder, read as `pages`, and gives it a
    /// place of every kind: the reading position at "quay", bookmarks at
    /// "Monday" and "crane", and its last heading, Gates, skipped. Its record
    /// names the page reader `stamp`, or the one of now.
    func makeScan(
        _ title: String = "Harbour Notice", stamped stamp: String? = PageReaderVersions.current(for: .pdf),
        pages: [String] = words
    ) throws -> Book {
        let outline = PDFFixtures.outline([("Fares", 2), ("Gates", 3)])
        let pdf = try PDFFixtures.makePDF(
            for: self, pages: 4, named: "\(title) \(UUID().uuidString.prefix(8)).pdf", outline: outline
        ) { _, _ in }
        recognize(pages)
        var book = try FileImportService.importFileWithReport(from: pdf).book
        let package = book.tmbDirectory, id = book.id
        addTeardownBlock {
            try? FileManager.default.removeItem(at: package)
            HeldTextReadings.remove(id)
        }
        XCTAssertEqual(try text(of: book), markdown(pages))
        book.pageReaderVersion = stamp
        let content = try MarkdownCacheService.loadFromCache(for: book)
        let offset = { try self.offset(of: $0, in: content) }
        book.readingPosition = ReadingPosition(characterOffset: try offset("quay"), globalCharacterOffset: try offset("quay"))
        book.bookmarks = [
            Bookmark(number: 1, chapterIndex: 0, characterOffset: try offset("Monday")),
            Bookmark(number: 2, chapterIndex: 0, characterOffset: try offset("crane")),
        ]
        book.setSkippedHeadings([SkippedHeading(try XCTUnwrap(content.allHeadings.first { $0.text == "Gates" }))])
        try book.saveBookInfoThrowing(contentIndex: try XCTUnwrap(book.storedBookInfo()?.contentIndex))
        return try recordedBook(like: book)
    }

    /// Where `word` begins in the scan's one chapter.
    func offset(of word: String, in content: DocumentContent) throws -> Int {
        let range = (try XCTUnwrap(content.chapters.first).text as NSString).range(of: word)
        return try XCTUnwrap(range.location == NSNotFound ? nil : range.location, "no \(word)")
    }

    /// Checks that the position, the second bookmark, and the skipped heading
    /// of `book` are at their words in the text it has now, and its first
    /// bookmark too while the text still has "Monday".
    func assertPlacesFollowTheirWords(in book: Book, expectsMonday: Bool = true, file: StaticString = #filePath, line: UInt = #line) throws {
        let content = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(book.readingPosition?.characterOffset, try offset(of: "quay", in: content), "position", file: file, line: line)
        XCTAssertEqual(book.bookmarks.count, 2, file: file, line: line)
        XCTAssertEqual(book.bookmarks.last?.characterOffset, try offset(of: "crane", in: content), "bookmark", file: file, line: line)
        // The whole new reading loses Monday. XCTUnwrap would record a
        // failure even if the thrown error were swallowed by try?.
        if expectsMonday {
            let monday = try offset(of: "Monday", in: content)
            XCTAssertEqual(book.bookmarks.first?.characterOffset, monday, "bookmark", file: file, line: line)
        }
        let gates = content.allHeadings.first { $0.text == "Gates" }
        XCTAssertEqual(book.skippedHeadingIDs, gates.map { [$0.id] } ?? [], "skipped heading", file: file, line: line)
    }
}
