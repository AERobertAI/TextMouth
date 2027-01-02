import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Look of a Word Processor's Document (FMT29)

extension ExportBookDetails {
    /// Word processors have just one Subject field. A comma can be
    /// part of a subject, so separate entries with a semicolon.
    var subjectLine: String? { named.subjects?.joined(separator: "; ").nonBlank }
}

/// The sizes and indents that the RTF, Word (.docx), and OpenDocument text
/// writers share, so a book looks the same in all three.
///
/// Lengths are in twips, a twentieth of a point, and sizes of type in
/// half-points, as RTF and Word count them.
package enum WordProcessorLook {
    /// The body's size in half-points: 12 points.
    package static let bodySize = 24
    /// The sizes of headings of levels 1 to 6, in half-points: each larger
    /// than the body and than the next level, so a reader that ignores
    /// styles ranks them as levels 1 to 6.
    package static let headingSizes = [44, 38, 34, 30, 28, 26]
    /// The typeface of the text.
    package static let textFont = "Helvetica" // l10n: no (a typeface's name)
    /// The typeface of code.
    package static let codeFont = "Courier New" // l10n: no (a typeface's name)

    /// The space after a paragraph.
    package static let paragraphSpace = 120
    /// The space after a paragraph of a list.
    package static let listParagraphSpace = 60
    /// The space before a heading.
    package static let headingSpace = 240
    /// The space a list adds for each level of nesting, and the width of an
    /// item's mark.
    package static let listStep = 360
    /// The space a block quote adds.
    package static let quoteStep = 720
    /// The width of the text between the margins (6.5 inches).
    package static let textWidth = 9360
    /// The most columns Word accepts in a table. A wider one is written as a
    /// paragraph for each row, its cells apart by tabs.
    package static let mostTableColumns = 63

    /// `level` kept within the levels there are, 1 to 6, since a writer
    /// trusts no caller.
    package static func headingLevel(_ level: Int) -> Int {
        min(max(level, 1), headingSizes.count)
    }

    /// The element `name` of a document's properties, holding `text`; nothing
    /// for a text with no visible words, which is no title and no author.
    package static func property(_ name: String, _ text: String?) -> String {
        guard let text, XMLEscaping.hasVisibleText(text) else { return "" }
        return "<\(name)>\(XMLEscaping.text(text))</\(name)>\n"
    }

    /// Both Word 97 and RTF expect a Windows LCID for the document
    /// language. Try the most specific spelling, then language and region.
    static func windowsLanguageID(for tag: String) -> UInt16? {
        let maximal = Locale.Language(identifier: tag).maximalIdentifier
        let parts = Locale.Language.Components(identifier: maximal)
        let langRegion = [parts.languageCode?.identifier, parts.region?.identifier].compactMap { $0 }.joined(separator: "_")
        for candidate in [maximal.replacingOccurrences(of: "-", with: "_"), langRegion] {
            if let code = Locale.windowsLocaleCode(fromIdentifier: candidate), code >= 0x0400, code <= Int(UInt16.max) {
                return UInt16(code)
            }
        }
        return nil
    }

    /// The mark of the item `number` of `list`, as text.
    package static func mark(of number: Int, in list: ExportList) -> String {
        list.isOrdered ? (list.style?.label(number) ?? String(number)) + "." : "\u{2022}"
    }

    /// How far in a block is set, in twips: the part from the block quotes
    /// that hold it and the part from the list item that holds it. They are
    /// kept apart because a list's depth already counts the lists holding
    /// it, so a list adds its own indent to the quotes' only.
    package struct Indent {
        /// The indent from block quotes.
        package private(set) var quotes = 0
        /// The indent from the item of a list, 0 outside every list.
        package private(set) var list = 0

        /// No indent.
        package init() {}

        /// All of it.
        package var total: Int { quotes + list }

        /// The indent of a block quote's blocks here.
        package var inQuote: Indent {
            var indent = self
            indent.quotes += quoteStep
            return indent
        }

        /// The indent of the items of `list` here.
        package func inItems(of list: ExportList) -> Indent {
            var indent = self
            indent.list = listStep * (WordProcessorLook.listLevel(list) + 1)
            return indent
        }
    }

    /// How deep `list` lies in other lists, from 0, kept within the nesting
    /// the walk allows.
    package static func listLevel(_ list: ExportList) -> Int {
        min(max(list.depth, 0), ExportDocument.maximumNesting)
    }
}

/// The input to both XML body writers. Each ZIP pass gets its own
/// position in the same book, without copying the blocks to add a title
/// or building one XML string for a quotation of many paragraphs.
struct WordProcessorBlocks: IteratorProtocol {
    typealias Indent = WordProcessorLook.Indent

    /// What to resume after a nested block, a list item or a table row.
    /// Slices and indices keep the original book, one position per level.
    private enum Pending {
        case blocks(ArraySlice<ExportBlock>, Indent)
        case items(ExportList, numbers: [Int], index: Int, Indent)
        case endItem
        case rows(ExportTable, columns: Int, index: Int, Indent)
    }

    /// The opening paragraph of an item and the number on it. The rest
    /// of the item's blocks, including nested lists, follow separately.
    struct Item {
        let list: ExportList
        let number: Int
        let isFirst: Bool
        let restarts: Bool
        let indent: Indent
        let heading: ExportHeading?
        let runs: [ExportRun]
    }

    /// One row of a rectangular table. A wide table has already been
    /// turned into paragraphs with tabs by the time the writer sees it.
    struct Row {
        let cells: [String]
        let indent: Indent
        let isFirst: Bool
        let isHeader: Bool
        let isLast: Bool
    }

    /// The smallest parts that both formats can write independently.
    enum Piece {
        case heading(ExportHeading, Indent)
        case paragraph([ExportRun], Indent)
        case code(String, Indent)
        case opening(String, isCode: Bool, Indent)
        case words(String, last: Bool)
        case line
        case list(ExportList, Indent)
        case item(Item)
        case endItem
        case endList
        case row(Row)
    }

    private var title: ExportHeading?
    private var pending: [Pending]
    private var remaining: Substring = ""

    /// A few thousand characters bound the work between cancellation
    /// checks even when every tab or newline expands into an XML element.
    private static let pieceLength = 4_096

    /// Start at the optional book title, then walk the original blocks.
    init(_ document: ExportDocument) {
        title = document.titleHeading
        pending = [.blocks(document.blocks[...], .init())]
    }

    /// Visit a block's children before the block that follows it. Splitting
    /// at item and row boundaries keeps lists and tables out of a single
    /// growing XML string, even when they fill the entire book.
    mutating func next() -> Piece? {
        if !remaining.isEmpty {
            let part = remaining.prefix(Self.pieceLength)
            remaining = remaining[part.endIndex...]
            if remaining.isEmpty { remaining = "" }
            return .words(String(part), last: remaining.isEmpty)
        }
        if let title = title.take(), XMLEscaping.hasVisibleText(title.plainText) { return .heading(title, .init()) }
        while let operation = pending.popLast() {
            switch operation {
            case let .blocks(blocks, indent):
                guard let block = blocks.first else { continue }
                if blocks.count > 1 { pending.append(.blocks(blocks.dropFirst(), indent)) }
                if let piece = begin(block, indent: indent) { return piece }
            case let .items(list, numbers, index, indent):
                guard index < list.items.count else { return .endList }
                let marked = list.items[index].markedBlocks
                pending.append(.items(list, numbers: numbers, index: index + 1, indent))
                pending.append(.endItem)
                if !marked.rest.isEmpty { pending.append(.blocks(marked.rest, indent)) }
                // Match the wrapping count used by ExportList.numbers.
                let expected = index == 0 ? 1 : numbers[index - 1] &+ 1
                return .item(Item(list: list, number: numbers[index], isFirst: index == 0, restarts: numbers[index] != expected,
                                  indent: indent, heading: marked.heading, runs: marked.runs))
            case .endItem:
                return .endItem
            case let .rows(table, columns, index, indent):
                let last = index + 1 == table.rows.count
                if !last { pending.append(.rows(table, columns: columns, index: index + 1, indent)) }
                let cells = table.rows[index]
                if columns > WordProcessorLook.mostTableColumns {
                    return paragraph([ExportRun(cells.joined(separator: "\t"))], indent: indent)
                }
                return .row(Row(cells: ExportTable.cells(of: cells, columns: columns), indent: indent,
                                isFirst: index == 0, isHeader: index == 0 && table.hasHeaderRow, isLast: last))
            }
        }
        return nil
    }

    /// Enter a container or hand its first piece to the writer. A page
    /// marker would be spoken in the text, so neither format writes one.
    private mutating func begin(_ block: ExportBlock, indent: Indent) -> Piece? {
        switch block {
        case let .heading(heading):
            return XMLEscaping.hasVisibleText(heading.plainText) ? .heading(heading, indent) : nil
        case let .paragraph(runs):
            return paragraph(runs, indent: indent)
        case let .codeBlock(code):
            if code.utf8.count <= Self.pieceLength { return .code(code, indent) }
            remaining = code[...]
            return .opening(code, isCode: true, indent)
        case .thematicBreak:
            return .line
        case let .blockQuote(quoted):
            pending.append(.blocks(quoted[...], indent.inQuote))
        case let .list(list):
            pending.append(.items(list, numbers: list.numbers, index: 0, indent.inItems(of: list)))
            return .list(list, indent)
        case let .table(table):
            let columns = table.columnCount
            if columns > 0 { pending.append(.rows(table, columns: columns, index: 0, indent)) }
        case .pageBreak, .navigationTarget:
            break
        }
        return nil
    }

    /// A single plain run can span an entire book. Keep its style,
    /// direction and whitespace across pieces, splitting between characters.
    private mutating func paragraph(_ runs: [ExportRun], indent: Indent) -> Piece {
        guard runs.count == 1, let run = runs.first, run.text.utf8.count > Self.pieceLength,
              !run.isStrong, !run.isEmphasis, !run.isCode, run.link == nil else { return .paragraph(runs, indent) }
        remaining = run.text[...]
        return .opening(run.text, isCode: false, indent)
    }
}

extension ExportListItem {
    /// A number stands on the first paragraph or heading. For an item
    /// starting with anything else, give it an empty paragraph of its own.
    var markedBlocks: (heading: ExportHeading?, runs: [ExportRun], rest: ArraySlice<ExportBlock>) {
        switch blocks.first {
        case let .paragraph(runs): (nil, runs, blocks.dropFirst())
        case let .heading(heading) where XMLEscaping.hasVisibleText(heading.plainText):
            (heading, heading.runs, blocks.dropFirst())
        default: (nil, [], blocks[...])
        }
    }
}

/// A table as a grid, which a word processor's table must be.
extension ExportTable {
    /// Its columns: the most cells any row has.
    package var columnCount: Int {
        rows.lazy.map(\.count).max() ?? 0
    }

    /// The cells of `row`, a shorter row padded with empty cells to
    /// `columns`, the table's `columnCount`, so that every row fits the same
    /// grid.
    package static func cells(of row: [String], columns: Int) -> [String] {
        row + [String](repeating: "", count: max(columns - row.count, 0))
    }
}
