import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// FMT66. A Markdown mark is silent, as in a Word document. The paragraph
/// at the other end is the author's, including its emphasis and further lines.
final class MarkdownFootnoteTests: XCTestCase {
    /// Read the same source as a new import, a book in the library and the
    /// page of Formatted Text. An observer must never change the words.
    private func reading(_ source: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let direct = try MarkdownDocParser.parseChapter(markdown: source)
        let saved = ContentMarkdown.parseMultiChapterMarkdown(source, bookTitle: "Notes", bookAuthor: "")
        let page = try XCTUnwrap(ContentMarkdown.chapterWithStructure(in: source, at: 0, bookTitle: "Notes"))
        XCTAssertEqual(saved.chapters.first?.text, direct.text, file: file, line: line)
        XCTAssertEqual(page.chapter.text, direct.text, file: file, line: line)
        return direct.text
    }

    /// The two lines the iPhone tree read with brackets, and the single
    /// word CommonMark would otherwise swallow as a link destination.
    func testSpokenTextOmitsBothMarksButNeverTheWords() throws {
        XCTAssertEqual(try reading("A line with a note.[^1]\n\n[^1]: The note's own words."),
                       "A line with a note.\n\nThe note’s own words.")
        XCTAssertEqual(try reading("Read![^a]\n[^a]: Again"), "Read!\n\nAgain")
        XCTAssertEqual(try reading("Before[^a], after.\n\n[^a]: *First* line\n    and **second**.\n\n    Third line."),
                       "Before, after.\n\nFirst line and second.\n\nThird line.")
    }

    /// A definition can come first. Labels, even digits, don't dictate
    /// numbers. A second mark goes to the same words, which appear once.
    func testOrderOfTheFileAndRepeatedMarks() throws {
        let text = "[^9]: First on paper.\n\nOne[^smith] and two[^9] and one again[^smith].\n\n[^smith]: Later."
        XCTAssertEqual(try reading(text), "First on paper.\n\nOne and two and one again.\n\nLater.")
        let heading = try MarkdownDocParser.parseChapter(markdown: "# Tickets[^name]\n\n[^name]: On sale.")
        XCTAssertEqual(heading.headings.first?.text, "Tickets")
        XCTAssertEqual(heading.title, "Tickets")
    }

    /// Never hide a stray definition, even one whose body is a single word.
    /// The first definition wins. The second stays readable as written.
    func testStrayDuplicateAndUnfinishedNotes() throws {
        XCTAssertEqual(try reading("Alone[^missing] and [^"), "Alone[^missing] and [^")
        XCTAssertEqual(try reading("In front.\n\n[^loose]: Only"), "In front.\n\n[^loose]: Only")
        XCTAssertEqual(try reading("Line.[^n]\n\n[^n]: One.\n\n[^n]: Two."),
                       "Line.\n\nOne.\n\n[^n]: Two.")
        XCTAssertEqual(try reading("No body[^n].\n\n[^n]:"), "No body[^n].\n\n[^n]:")
    }

    /// Both fenced and indented code, escaped brackets, and link or
    /// picture text stay literal even when the label also has a real use.
    func testOnlyProseMakesAMark() throws {
        let source = #"""
        Real[^n]. \[^n] `[^n]` [inside [^n]](https://example.org) ![alt [^n]](photo.png)

        ~~~
        [^n]: Code
        ~~~

            [^n]

        [^n]: Prose
        """#
        let lines = try reading(source).split(whereSeparator: \.isNewline).map(String.init)
        XCTAssertEqual(lines, ["Real. [^n] [^n] inside [^n] alt [^n]", "[^n]: Code", "[^n]", "Prose"])
    }

    /// These writers have no note part. Each must retain a note and its
    /// continuation once, where written, between the two body paragraphs.
    func testFourExportsKeepTheWordsInPlace() throws {
        let source = "Tickets[^a].\n\n[^a]: **Booking** closes\n    at noon.\n\nReceipts."
        let book = ExportBookDetails(title: "Notes")
        let document = try ExportDocumentWalker.document(fromMarkdown: source, book: book)
        let markdown = try MarkdownExportWriter.markdown(of: document)
        let html = try HTMLExportWriter.page(of: document)
        XCTAssertTrue(markdown.contains("1. **Booking**"), markdown)
        XCTAssertTrue(html.contains("<ol"), html)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let epub = folder.appendingPathComponent("notes.epub")
        let word = folder.appendingPathComponent("notes.docx")
        let structured = try ExportDocumentWalker.document(fromMarkdown: source, book: book, options: .bookStructure)
        try EPUBExportWriter().write(structured, options: NoTextExportOptions(), to: epub, cancellation: BookExportCancellation())
        try DOCXExportWriter().write(document, options: NoTextExportOptions(), to: word, cancellation: BookExportCancellation())
        let epubText = try EPUBParser.parse(url: epub).chapters.map(\.text).joined(separator: "\n")
        let wordText = try DOCXParser.parse(url: word).chapters.map(\.text).joined(separator: "\n")
        for output in [markdown, html, epubText, wordText] {
            XCTAssertFalse(output.contains("[^"), output)
            XCTAssertFalse(output.contains("tmfn"), output)
            XCTAssertEqual(output.components(separatedBy: "Booking").count, 2, output)
            var rest = output[...]
            for word in ["Tickets", "Booking", "closes", "at noon", "Receipts"] {
                let match = try XCTUnwrap(rest.range(of: word), "Missing or misplaced \(word) in \(output)")
                rest = rest[match.upperBound...]
            }
        }
    }
}
