import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Flat OpenDocument text (`.fodt`, FMT59) imported end to end, as Open Book
/// and an archive of books import it on both apps. What the reader makes of
/// the markup is `FlatODTReaderTests`'.
final class FlatODTImportTests: XCTestCase {

    /// The headings of the flat sample, as its package has them.
    private let harbourHeadings = ["1: Harbour Notes", "2: Morning Tides", "2: Timetable"]

    /// What stands around the flat sample's text and is never read: a
    /// header and the comment in it, a comment in the text, a picture's bytes.
    private let unread = ["Draft of", "Header Editor", "Take the header out", "Second Reader", "Check the hour", "iVBOR"]

    /// Asserts that `content` is the flat sample's reading and nothing else.
    private func assertHarbour(_ content: DocumentContent, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(headingLines(of: content), harbourHeadings, label, file: file, line: line)
        let text = allText(of: content)
        for words in ["The ferry leaves at seven. Café tables fill early", "Smoked fish, naïve prices", "Ferry, 07:00", "posted by the quay."] {
            XCTAssertTrue(text.contains(words), "\(label) lacks “\(words)”: \(text)", file: file, line: line)
        }
        for words in unread {
            XCTAssertFalse(text.contains(words), "\(label) holds “\(words)”", file: file, line: line)
        }
    }

    /// The flat sample imports as an OpenDocument text book, under its own
    /// title and author, with its headings and its words; and the direct
    /// reader reads what the cache holds.
    func testAFlatDocumentImportsAsABook() throws {
        let copy = try copyOfFormatSample("fodt/harbour.fodt")
        XCTAssertEqual(BookFormat.detect(from: copy), .odt)
        let book = try importedForTest(copy).book
        XCTAssertEqual(book.format, .odt)
        XCTAssertEqual(book.title, "Harbour Notes")
        XCTAssertEqual(book.author, "A. Sample")
        let cached = try openedContent(of: book)
        assertHarbour(cached, "the import")

        // An import reads a table's cells with commas (B26), so the direct reader is asked to.
        let direct = try TableExtraction.$current.withValue(TableExtraction()) { try BookParser.parse(url: copy, format: .odt) }
        XCTAssertEqual(direct.title, "Harbour Notes")
        XCTAssertEqual(direct.author, "A. Sample")
        // The stored text alone says that the picture the sample ends with has no description (FR62).
        var expected = direct.chapters.map(\.text)
        expected[expected.count - 1] += "\n\n" + PictureWording.noDescription
        XCTAssertEqual(cached.chapters.map(\.text), expected)
    }

    /// A flat document among an archive's files is a book of the batch, as a
    /// package is, whatever the capitals of its extension.
    func testAFlatDocumentInAZIPIsABook() throws {
        let archive = try makeTemporaryZip(prefix: "FlatODTArchive", orderedEntries: [
            TestZIPEntry("Books/harbour.FODT", try Data(contentsOf: formatSampleURL("fodt/harbour.fodt"))),
            TestZIPEntry("Books/handwritten.odt", try Data(contentsOf: formatSampleURL("odt/handwritten.odt"))),
            TestZIPEntry("Books/notes.dat", Data("not a book".utf8)),
        ])
        addTeardownBlock { try? FileManager.default.removeItem(at: archive) }
        let result = try FileImportService.importZip(from: archive)
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.books.map(\.format), [.odt, .odt])
        XCTAssertEqual(result.nonBookFiles.countsByExtension, ["dat": 1])
        for book in result.books {
            assertHarbour(try openedContent(of: book), book.title)
        }
    }

    /// The type the app declares for the extension is XML under its own MIME
    /// type, and Open Book, whose list the iPhone's picker offers too, offers
    /// it, with any other type this system gives such a file.
    func testOpenBookOffersFlatDocuments() throws {
        let type = try XCTUnwrap(UTType("com.textmouth.fodt"))
        XCTAssertTrue(type.isDeclared)
        XCTAssertTrue(type.conforms(to: .xml))
        XCTAssertEqual(type.tags[.filenameExtension], ["fodt"])
        XCTAssertEqual(type.preferredMIMEType, "application/vnd.oasis.opendocument.text-flat-xml")
        XCTAssertTrue(FileImportService.supportedTypes.contains(type))
        let given = try XCTUnwrap(UTType(filenameExtension: "fodt"))
        XCTAssertTrue(FileImportService.supportedTypes.contains(given), given.identifier)
    }

    /// A file under the name that is damaged, or another kind of file, is
    /// refused in the words an .odt is, and one without words in the words a
    /// blank document is, with nothing left behind.
    @MainActor
    func testAFlatDocumentThatCannotBeReadIsRefused() throws {
        let folder = try makeSandboxDirectory("FlatODTRefused")
        let sample = try String(contentsOf: formatSampleURL("fodt/harbour.fodt"), encoding: .utf8)
        let unreadable = "This file could not be read as an OpenDocument text document. It may be damaged, or another kind of file."
        let noText = "This file has no text to read."
        let start = try XCTUnwrap(sample.range(of: "<office:text>")).upperBound
        let end = try XCTUnwrap(sample.range(of: "</office:text>")).lowerBound
        for (name, text, sentence) in [
            ("Cut.fodt", String(sample.dropLast(60)), unreadable),
            ("Sheet.fodt", sample.replacingOccurrences(of: "office:text>", with: "office:spreadsheet>"), unreadable),
            ("Words.fodt", "Minutes of the harbour board", unreadable),
            ("Blank.fodt", String(sample[..<start] + sample[end...]), noText),
        ] {
            let url = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            try assertImportRefused(url, saying: sentence)
        }
    }
}
