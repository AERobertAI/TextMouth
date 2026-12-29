import Foundation
import TextMouthBase
import XCTest
import ZIPFoundation
@testable import TextMouthExport
@testable import TextMouthParsers

/// What the tests of the Word (.docx, .doc) and OpenDocument text writers share (FMT29, FR47): a document made from Markdown as an
/// export makes it, the parts of the file a writer makes of it, and what a listener gets of a document's blocks.
enum WordProcessorExportTestSupport {
    /// The date the tests' files carry: May 28, 2026, 20:26:40 UTC.
    static let date = Date(timeIntervalSince1970: 1_780_000_000)

    /// A pair of spaces straddles a piece boundary. The second is
    /// followed by a change of direction and a combining accent.
    static let longParagraph = String(repeating: "x", count: 4_095) + "  שלום e\u{301}" + String(repeating: "z", count: 5_000)

    /// A title followed by one long quotation containing text and code.
    /// With the entire quotation in one piece, either writer would have
    /// to build more than 128 KiB before the ZIP could take a byte.
    static var longQuotation: ExportDocument {
        let title = ExportHeading(level: 1, runs: [ExportRun("Unique title")], id: "unique")
        let code = String(repeating: "  a\tb\n", count: 4_096)
        return ExportDocument(
            book: ExportBookDetails(title: "Unique title", language: "en"), titleHeading: title,
            blocks: [.blockQuote([.paragraph([ExportRun(longParagraph)]), .codeBlock(code)])]
        )
    }

    /// Either container alone would produce more than 128 KiB of markup
    /// if a writer made a single piece of all its items or rows.
    static var longListAndTable: ExportDocument {
        let words = String(repeating: "Test words. ", count: 44)
        let items = (1...512).map { ExportListItem(blocks: [.paragraph([ExportRun("Entry \($0) \(words)")])]) }
        let rows = (1...512).map { ["Row \($0) \(words)", "2"] }
        return ExportDocument(book: ExportBookDetails(title: "Reference", language: "en"), blocks: [
            .list(ExportList(isOrdered: true, start: 17, depth: 0, items: items)),
            .table(ExportTable(rows: rows, hasHeaderRow: true)),
        ])
    }

    /// Check the size of each piece handed to the ZIP. Limit the number
    /// requested so a writer that never finishes also fails the test.
    static func checkPieces<Body: IteratorProtocol<String>>(
        _ body: Body, file: StaticString = #filePath, line: UInt = #line
    ) {
        var pieces = body
        for _ in 0..<4_096 {
            guard let part = pieces.next() else { return }
            XCTAssertLessThan(part.utf8.count, 128 * 1_024, file: file, line: line)
        }
        XCTFail("Body did not end", file: file, line: line)
    }

    /// The document an export makes of `markdown`.
    static func document(
        _ markdown: String, title: String = "Tide Tables", author: String? = "O. Brennick", language: String? = "en"
    ) throws -> ExportDocument {
        try ExportDocumentWalker.document(
            fromMarkdown: markdown, book: ExportBookDetails(title: title, author: author, language: language)
        )
    }

    /// Writes `document` with `writer` to a new file, hands it to `body`, and removes it.
    static func withFile<Writer: TextExportFileWriter, Result>(
        of document: ExportDocument, by writer: Writer, _ body: (URL) throws -> Result
    ) throws -> Result where Writer.Options == NoTextExportOptions {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("WordProcessorExport-\(UUID().uuidString).\(writer.fileExtension)")
        defer { try? FileManager.default.removeItem(at: url) }
        try writer.write(document, options: NoTextExportOptions(), to: url, cancellation: BookExportCancellation())
        return try body(url)
    }

    /// The parts of the ZIP file `writer` makes of `document`, in the file's order.
    static func parts<Writer: TextExportFileWriter>(
        of document: ExportDocument, by writer: Writer
    ) throws -> [(path: String, text: String)] where Writer.Options == NoTextExportOptions {
        try withFile(of: document, by: writer) { url in
            let archive = try Archive(url: url, accessMode: .read)
            return try archive.map { entry in
                var data = Data()
                _ = try archive.extract(entry) { data.append($0) }
                return (entry.path, String(decoding: data, as: UTF8.self))
            }
        }
    }

    #if os(macOS)
    /// The text of the part at `path`, checked to be XML by a parser that iOS doesn't have.
    static func part<Writer: TextExportFileWriter>(
        _ path: String, of document: ExportDocument, by writer: Writer, file: StaticString = #filePath, line: UInt = #line
    ) throws -> String where Writer.Options == NoTextExportOptions {
        let text = try XCTUnwrap(try parts(of: document, by: writer).first { $0.path == path }?.text, path, file: file, line: line)
        XCTAssertNoThrow(try XMLDocument(xmlString: text), path, file: file, line: line)
        return text
    }
    #endif

    /// What a listener gets of `blocks`, one line for each heading, paragraph, and table row: "H2 Harbours", "1. Ropes",
    /// "* Ropes" for a list's item, and the words alone for the rest.
    static func outline(of blocks: [ExportBlock]) -> [String] {
        var lines: [String] = []
        for block in blocks {
            switch block {
            case .heading(let heading): lines.append("H\(heading.level) \(heading.plainText)")
            case .paragraph(let runs): lines.append(runs.plainText)
            case .codeBlock(let code): lines.append(code)
            case .blockQuote(let quoted): lines += outline(of: quoted)
            case .table(let table): lines += table.rows.map { $0.joined(separator: " | ") }
            case .list(let list):
                for (item, number) in zip(list.items, list.numbers) {
                    var inner = outline(of: item.blocks)
                    let mark = list.isOrdered ? "\(number). " : "* "
                    if inner.isEmpty { inner = [""] }
                    inner[0] = mark + inner[0]
                    lines += inner
                }
            case .thematicBreak, .pageBreak, .navigationTarget: break
            }
        }
        return lines
    }

    /// `document` as its writer's own title and blocks: the outline a file made of it must read back as.
    static func outline(of document: ExportDocument) -> [String] {
        outline(of: (document.titleHeading.map { [.heading($0)] } ?? []) + document.blocks)
    }

    /// Lists whose numbers don't begin at 1, count backwards, or begin again after a paragraph.
    static let numberedLists = [
        "5. Five\n6. Six\n7. Seven", "3. Three\n\n<!-- -->\n\n2. Two\n\n<!-- -->\n\n1. One", "1. One\n2. Two\n\nText.\n\n1. One again",
    ]

    /// A book with something of everything the walk of a book makes.
    static let everything = """
        # The Harbour

        A paragraph with *emphasis*, **strong words**, ***both***, `code`, and [a link](https://example.com/tides?a=1&b=2).

        ## Ropes & Knots

        1. First rope
        2. Second rope

           - A knot inside
           - Another knot

        3. Third rope

        ### Lengths

        | Rope | Length |
        | --- | --- |
        | Hawser | 40 < 50 |
        | Line | 12 |

        #### Said

        > A quoted line.
        >
        > Its second paragraph.

        ##### Plain

        ```
        tie --twice
        and pull
        ```

        ###### Last

        The end.
        """
}
