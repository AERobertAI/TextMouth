@testable import TextMouthParsers
import XCTest

/// A text as a book of it reads with its tables read one way, for the tests of
/// what is said before a table's cells (FR25).
struct TableNamesReading {
    /// The text's content.md, with the lines that say how its tables read.
    let markdown: String
    let chapter: Chapter

    /// The Markdown that `extract` makes, read as `reading` says. As for a
    /// book, it says of its kind whether it may have Markdown tables, and
    /// whether it is a Markdown file.
    init(
        _ reading: TableReading, mayContainPipeTables: Bool = false, isMarkdownFile: Bool = false, _ extract: () throws -> String
    ) throws {
        let extraction = TableExtraction(reading: reading)
        markdown = try TableExtraction.$current.withValue(extraction) {
            extraction.marked(try extract(), mayContainPipeTables: mayContainPipeTables, isMarkdownFile: isMarkdownFile)
        }
        let content = try ContentMarkdown.parseMultiChapterMarkdownRefusing(markdown, bookTitle: "", bookAuthor: "")
        chapter = try XCTUnwrap(content.chapters.first)
    }

    /// The paragraphs of the text, but for its headings.
    var rows: [String] {
        let headings = Set(chapter.headings.map(\.text))
        return chapter.text.components(separatedBy: "\n\n").filter { !headings.contains($0) }
    }

    /// The text without the names that it says of itself.
    var textWithoutNames: String {
        let text = NSMutableString(string: chapter.text)
        for name in chapter.columnNames.reversed() { text.deleteCharacters(in: NSRange(name)) }
        return text as String
    }

    /// The lines of its Markdown tables, as an export has them.
    var pipeTableLines: [String] {
        ColumnNameMark.removed(from: markdown).components(separatedBy: "\n").filter { $0.hasPrefix("|") }
    }
}
