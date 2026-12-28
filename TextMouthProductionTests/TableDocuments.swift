import XCTest
@testable import TextMouthParsers

// MARK: - The Same Table in Every Kind of Document

/// The kinds of document in which a table can declare a header (FR25), each in
/// a way of its own, for tests that write the same tables in all of them.
enum TableDocument: String, CaseIterable {
    case word, wordXML, oldWord, openDocument, richText, markdown, dtbook, fictionBook, powerPoint, openSlides, pages, keynote

    /// Those that say how many columns and rows a cell covers.
    static let withSpans: [TableDocument] = [.word, .openDocument, .richText, .dtbook, .fictionBook, .powerPoint, .openSlides]

    /// A table, whose first rows may be declared as its header. PowerPoint can
    /// declare only the first, and Markdown always does.
    struct Table {
        var rows: [[Cell]]
        var headerRows = 1
    }

    /// A cell of a table: its words, how many columns it covers, whether it
    /// covers the row below too, and the tables in it, after the words.
    struct Cell: ExpressibleByStringLiteral {
        var words: String
        var width = 1
        var reachesDown = false
        var isCovered = false
        var tables: [Table] = []

        init(_ words: String, width: Int = 1, reachesDown: Bool = false, tables: [Table] = []) {
            self.words = words
            self.width = width
            self.reachesDown = reachesDown
            self.tables = tables
        }

        init(stringLiteral words: String) { self.init(words) }

        /// The place in a row that a cell of the row above reaches down to.
        static var covered: Cell {
            var cell = Cell("")
            cell.isCovered = true
            return cell
        }
    }

    /// What a document is made of.
    enum Part {
        case heading(String)
        case table(Table)
    }

    /// The tables of `parts` under each heading, and those before any under none.
    fileprivate static func sections(_ parts: [Part]) -> [(heading: String?, tables: [Table])] {
        parts.reduce(into: []) { sections, part in
            switch part {
            case .heading(let words): sections.append((words, []))
            case .table(let table):
                if sections.isEmpty { sections.append((nil, [])) }
                sections[sections.count - 1].tables.append(table)
            }
        }
    }

    var format: BookFormat {
        switch self {
        case .word: return .docx
        case .wordXML: return .wordml
        case .oldWord: return .doc
        case .openDocument: return .odt
        case .richText: return .rtf
        case .markdown: return .markdown
        case .dtbook: return .daisy
        case .fictionBook: return .fictionBook
        case .powerPoint, .openSlides: return .slides
        case .pages: return .iworkPages
        case .keynote: return .iworkKeynote
        }
    }

    var fileExtension: String {
        switch self {
        case .word: return "docx"
        case .wordXML, .dtbook: return "xml"
        case .oldWord: return "doc"
        case .openDocument: return "odt"
        case .richText: return "rtf"
        case .markdown: return "md"
        case .fictionBook: return "fb2"
        case .powerPoint: return "pptx"
        case .openSlides: return "odp"
        case .pages: return "pages"
        case .keynote: return "key"
        }
    }

    /// Whether each heading begins a slide, whose number is read before it.
    var hasSlides: Bool { format == .slides || format == .iworkKeynote }

    /// Whether an empty cell keeps its place between two commas, as in a sheet.
    var keepsEmptyCells: Bool { self == .pages || self == .keynote }

    /// Whether the text says in its first lines that commas join its tables'
    /// cells. Those of a deck, a Pages and a Keynote document always did.
    var saysItHasCommas: Bool { !hasSlides && self != .pages }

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
                let width = cell.width > 1 ? "<w:gridSpan w:val=\"\(cell.width)\"/>" : ""
                let height = cell.reachesDown ? "<w:vMerge w:val=\"restart\"/>" : cell.isCovered ? "<w:vMerge/>" : ""
                return "<w:tc><w:tcPr>\(width)\(height)</w:tcPr><w:p><w:r><w:t>\(cell.words)</w:t></w:r></w:p>\(cell.tables.map { wordMarkup($0) }.joined())</w:tc>"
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
                if cell.isCovered { return "<table:covered-table-cell/>" }
                let width = (cell.width > 1 ? " table:number-columns-spanned=\"\(cell.width)\"" : "")
                    + (cell.reachesDown ? " table:number-rows-spanned=\"2\"" : "")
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
            let edges = row.indices.map { place in
                (row[place].reachesDown ? #"\clvmgf"# : row[place].isCovered ? #"\clvmrg"# : "")
                    + #"\cellx\#(row[...place].reduce(0) { $0 + $1.width } * 2_000)"#
            }.joined()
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

    /// `table` in the elements that DTBook and FictionBook share with HTML.
    private static func markup(_ table: Table) -> String {
        let rows = table.rows.enumerated().map { index, row -> String in
            let tag = index < table.headerRows ? "th" : "td"
            let cells = row.filter { !$0.isCovered }.map { cell -> String in
                let spans = (cell.width > 1 ? " colspan=\"\(cell.width)\"" : "") + (cell.reachesDown ? " rowspan=\"2\"" : "")
                return "<\(tag)\(spans)>\(cell.words)\(cell.tables.map(markup).joined())</\(tag)>"
            }
            return "<tr>\(cells.joined())</tr>"
        }
        return "<table>\(rows.joined())</table>"
    }

    /// `parts` as a DTBook file, each heading of the first level.
    static func dtbook(_ parts: [Part]) -> String {
        let levels = sections(parts).map { section -> String in
            let heading = section.heading.map { "<h1>\($0)</h1>" } ?? ""
            return "<level1>\(heading)\(section.tables.map(markup).joined())</level1>"
        }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><dtbook xmlns=\"http://www.daisy.org/z3986/2005/dtbook/\" version=\"2005-3\">"
            + "<book><bodymatter>\(levels.joined())</bodymatter></book></dtbook>"
    }

    /// `parts` as a FictionBook of one section, whose headings are subtitles,
    /// so that all of it is one chapter.
    static func fictionBook(_ parts: [Part]) -> String {
        let content = parts.map { part -> String in
            switch part {
            case .heading(let words): return "<subtitle>\(words)</subtitle>"
            case .table(let table): return markup(table)
            }
        }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><FictionBook xmlns=\"http://www.gribuser.ru/xml/fictionbook/2.0\">"
            + "<body><section>\(content.joined())</section></body></FictionBook>"
    }

    /// `table` as a PowerPoint slide holds it.
    fileprivate static func powerPointMarkup(_ table: Table) -> String {
        /// A cell that says `words`, with `attributes`.
        func cell(_ words: String, _ attributes: String) -> String {
            let run = words.isEmpty ? "" : "<a:r><a:t>\(words)</a:t></a:r>"
            return "<a:tc\(attributes)><a:txBody><a:bodyPr/><a:p>\(run)</a:p></a:txBody><a:tcPr/></a:tc>"
        }
        let rows = table.rows.map { row -> String in
            let cells = row.map { made -> String in
                let spans = (made.width > 1 ? " gridSpan=\"\(made.width)\"" : "") + (made.reachesDown ? " rowSpan=\"2\"" : "")
                let merged = String(repeating: cell("", " hMerge=\"1\""), count: made.width - 1)
                return cell(made.words, made.isCovered ? " vMerge=\"1\"" : spans) + merged
            }
            return "<a:tr>\(cells.joined())</a:tr>"
        }
        return "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"4\" name=\"Table\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>"
            + "<a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/table\">"
            + "<a:tbl><a:tblPr firstRow=\"\(table.headerRows > 0 ? 1 : 0)\" bandRow=\"1\"/>\(rows.joined())</a:tbl></a:graphicData></a:graphic></p:graphicFrame>"
    }

    /// `parts` as a Pages document's objects, its tables between the paragraphs.
    fileprivate static func pages(_ parts: [Part]) -> [IWorkFixtureObject] {
        var text = "", styles: [(Int, UInt64?)] = [], anchors: [(Int, UInt64?)] = [], tables: [IWorkFixtureObject] = []
        for (number, part) in parts.enumerated() {
            let place = text.utf16.count
            switch part {
            case .heading(let words):
                styles.append((place, 200))
                text += words + "\n"
            case .table(let table):
                let anchor = UInt64(1_000 + number * 100)
                styles.append((place, 201))
                anchors.append((place, anchor))
                text += "\u{FFFC}\n"
                tables += [IWorkFixtureObject(anchor, 2003, [.reference(1, anchor + 1)])] + objects(of: table, from: anchor + 1)
            }
        }
        return [
            IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, text, styles: styles, attachments: anchors),
            IWorkFixture.paragraphStyle(200, styleIdentifier: "text-11-paragraphstyle-Heading 1"),
            IWorkFixture.paragraphStyle(201, styleIdentifier: "text-20-paragraphstyle-Body 1"),
        ] + tables
    }

    /// `parts` as a Keynote presentation's objects, each heading a slide's title.
    fileprivate static func keynote(_ parts: [Part]) -> [IWorkFixtureObject] {
        let sections = sections(parts), nodes = sections.indices.map { UInt64(11 + $0) }
        return IWorkFixture.show(nodes: nodes) + zip(nodes, sections).flatMap { node, section in
            let bases = section.tables.indices.map { node * 1_000 + UInt64($0 * 100) }
            return IWorkFixture.slide(node: node, title: section.heading ?? "", drawables: bases)
                + zip(bases, section.tables).flatMap { objects(of: $1, from: $0) }
        }
    }

    /// The objects of `table` in a Pages or a Keynote document, numbered from `base`.
    private static func objects(of table: Table, from base: UInt64) -> [IWorkFixtureObject] {
        IWorkFixture.table(base: base, words: table.rows.map { $0.map(\.words) }, headerRows: table.headerRows)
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
        case .dtbook: bytes = Data(TableDocument.dtbook(parts).utf8)
        case .fictionBook: bytes = Data(TableDocument.fictionBook(parts).utf8)
        case .powerPoint:
            return try makePPTXPackage(slides: TableDocument.sections(parts).map { section -> String in
                pptxSlideXML((section.heading.map(pptxTitle) ?? "") + section.tables.map(TableDocument.powerPointMarkup).joined())
            })
        case .openSlides:
            let pages = TableDocument.sections(parts).map { section -> String in
                let title = section.heading.map { odpFrame("<text:p>\($0)</text:p>", class: "title") } ?? ""
                let tables = section.tables.map { "<draw:frame>\(TableDocument.openMarkup([.table($0)]))</draw:frame>" }
                return odpPage(title + tables.joined())
            }
            return try makeODPPackage(content: odpContentXML(pages.joined()))
        case .pages: return try makeIWorkDocument(named: "Table.pages", objects: TableDocument.pages(parts))
        case .keynote: return try makeIWorkDocument(named: "Table.key", objects: TableDocument.keynote(parts))
        }
        let file = try makeSandboxDirectory("TableDocument").appendingPathComponent("Table." + kind.fileExtension)
        try bytes.write(to: file)
        return file
    }
}
