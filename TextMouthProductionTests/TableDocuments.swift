import XCTest
@testable import TextMouthParsers

// MARK: - The Same Table in Every Kind of Document

/// The kinds of document in which a table can declare a header (FR25), each in
/// a way of its own, for tests that write the same tables in all of them.
enum TableDocument: String, CaseIterable {
    case word, wordXML, oldWord, openDocument, richText, markdown

    /// A table, whose first rows may be declared as its header.
    struct Table {
        var rows: [[Cell]]
        var headerRows = 1
    }

    /// A cell of a table: its words, how many columns it covers, and the
    /// tables in it, after the words.
    struct Cell: ExpressibleByStringLiteral {
        var words: String
        var width = 1
        var tables: [Table] = []

        init(_ words: String, width: Int = 1, tables: [Table] = []) {
            self.words = words
            self.width = width
            self.tables = tables
        }

        init(stringLiteral words: String) { self.init(words) }
    }

    /// What a document is made of.
    enum Part {
        case heading(String)
        case table(Table)
    }

    var format: BookFormat {
        switch self {
        case .word: return .docx
        case .wordXML: return .wordml
        case .oldWord: return .doc
        case .openDocument: return .odt
        case .richText: return .rtf
        case .markdown: return .markdown
        }
    }

    var fileExtension: String {
        switch self {
        case .word: return "docx"
        case .wordXML: return "xml"
        case .oldWord: return "doc"
        case .openDocument: return "odt"
        case .richText: return "rtf"
        case .markdown: return "md"
        }
    }

    // MARK: The Markup of Each

    /// `parts` in the elements that Word's `.docx` and its XML of 2003 share.
    static func wordMarkup(_ parts: [Part]) -> String {
        parts.map { part in
            switch part {
            case .heading(let words): return "<w:p><w:pPr><w:outlineLvl w:val=\"0\"/></w:pPr><w:r><w:t>\(words)</w:t></w:r></w:p>"
            case .table(let table): return wordMarkup(table)
            }
        }.joined()
    }

    /// `table` in Word's elements, with `properties` as those of the table.
    static func wordMarkup(_ table: Table, properties: String = "") -> String {
        let rows = table.rows.enumerated().map { index, row -> String in
            let cells = row.map { cell -> String in
                let width = cell.width > 1 ? "<w:tcPr><w:gridSpan w:val=\"\(cell.width)\"/></w:tcPr>" : ""
                return "<w:tc>\(width)<w:p><w:r><w:t>\(cell.words)</w:t></w:r></w:p>\(cell.tables.map { wordMarkup($0) }.joined())</w:tc>"
            }
            return "<w:tr>\(index < table.headerRows ? "<w:trPr><w:tblHeader/></w:trPr>" : "")\(cells.joined())</w:tr>"
        }
        return "<w:tbl><w:tblPr>\(properties)</w:tblPr>\(rows.joined())</w:tbl>"
    }

    /// `parts` in OpenDocument's elements.
    static func openMarkup(_ parts: [Part]) -> String {
        parts.map { part in
            switch part {
            case .heading(let words): return "<text:h text:outline-level=\"1\">\(words)</text:h>"
            case .table(let table): return openMarkup(table)
            }
        }.joined()
    }

    /// `table` in OpenDocument's elements.
    private static func openMarkup(_ table: Table) -> String {
        let rows = table.rows.map { row -> String in
            let cells = row.map { cell -> String in
                let width = cell.width > 1 ? " table:number-columns-spanned=\"\(cell.width)\"" : ""
                let covered = String(repeating: "<table:covered-table-cell/>", count: cell.width - 1)
                return "<table:table-cell\(width)><text:p>\(cell.words)</text:p>\(cell.tables.map(openMarkup).joined())</table:table-cell>" + covered
            }
            return "<table:table-row>\(cells.joined())</table:table-row>"
        }
        let header = rows.prefix(table.headerRows).joined()
        return "<table:table>" + (header.isEmpty ? "" : "<table:table-header-rows>\(header)</table:table-header-rows>")
            + rows.dropFirst(table.headerRows).joined() + "</table:table>"
    }

    /// `parts` as a rich text file.
    static func richText(_ parts: [Part]) -> String {
        #"{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0 Helvetica;}}"# + parts.map { part in
            switch part {
            case .heading(let words): return #"\pard\plain\outlinelevel0 "# + words + #"\par"# + "\n"
            case .table(let table): return richText(table, depth: 1) + #"\pard\plain "#
            }
        }.joined() + "}"
    }

    /// `table` in rich text, `depth` deep in others: 1 for one in none.
    private static func richText(_ table: Table, depth: Int) -> String {
        let paragraph = #"\pard\intbl\itap\#(depth) "#
        return table.rows.enumerated().map { index, row in
            let edges = row.indices.map { #"\cellx\#(row[...$0].reduce(0) { $0 + $1.width } * 2_000)"# }.joined()
            let definition = #"\trowd"# + (index < table.headerRows ? #"\trhdr"# : "") + edges
            let cells = row.map { cell in
                let tables = cell.tables.map { #"\par"# + "\n" + richText($0, depth: depth + 1) + paragraph }.joined()
                return paragraph + cell.words + tables + (depth == 1 ? #"\cell"# : #"\nestcell"#) + "\n"
            }.joined()
            return depth == 1 ? definition + "\n" + cells + #"\row"# + "\n"
                : cells + paragraph + #"{\*\nesttableprops"# + definition + #"\nestrow}"# + "\n"
        }.joined()
    }

    /// `parts` as a Markdown file, in which a table's first row is its header.
    static func markdown(_ parts: [Part]) -> String {
        /// `cells` between bars.
        func line(_ cells: [String]) -> String { "| " + cells.joined(separator: " | ") + " |" }
        return parts.map { part in
            switch part {
            case .heading(let words): return "# " + words
            case .table(let table):
                var lines = table.rows.map { line($0.map(\.words)) }
                lines.insert(line((lines.isEmpty ? [] : table.rows[0]).map { _ in "---" }), at: min(1, lines.count))
                return lines.joined(separator: "\n")
            }
        }.joined(separator: "\n\n") + "\n"
    }

    /// `parts` as a document of Word 97 to 2003, in which a cell says nothing
    /// of how many columns it covers.
    static func oldWord(_ parts: [Part]) -> Data {
        typealias Paragraph = WordDocumentBuilder.Paragraph
        let inTable = WordDocumentBuilder.modifier(WordSprm.inTable, 1)
        let rowEnd = inTable + WordDocumentBuilder.modifier(WordSprm.rowEnd, 1)
        var document = WordDocumentBuilder()
        document.paragraphs = parts.flatMap { part -> [Paragraph] in
            switch part {
            case .heading(let words): return [Paragraph(words, style: 1)]
            case .table(let table):
                return table.rows.enumerated().flatMap { index, row -> [Paragraph] in
                    let end = index < table.headerRows ? rowEnd + WordDocumentBuilder.modifier(WordSprm.headerRow, 1) : rowEnd
                    return row.map { Paragraph($0.words, modifiers: inTable, mark: 0x07) } + [Paragraph("", modifiers: end, mark: 0x07)]
                }
            }
        }
        return document.build()
    }
}

// MARK: - Its File

extension XCTestCase {
    /// The file of a document of `kind` that `parts` make, which goes with the test.
    func makeTableDocument(_ parts: [TableDocument.Part], as kind: TableDocument) throws -> URL {
        let bytes: Data
        switch kind {
        case .word: return try makeDOCXPackage(document: docxDocumentXML(TableDocument.wordMarkup(parts)))
        case .openDocument: return try makeODT(body: TableDocument.openMarkup(parts))
        case .wordXML:
            bytes = Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
                + "<w:wordDocument xmlns:w=\"http://schemas.microsoft.com/office/word/2003/wordml\">"
                + "<w:body>\(TableDocument.wordMarkup(parts))</w:body></w:wordDocument>").utf8)
        case .oldWord: bytes = TableDocument.oldWord(parts)
        case .richText: bytes = Data(TableDocument.richText(parts).utf8)
        case .markdown: bytes = Data(TableDocument.markdown(parts).utf8)
        }
        let file = try makeSandboxDirectory("TableDocument").appendingPathComponent("Table." + kind.fileExtension)
        try bytes.write(to: file)
        return file
    }
}
