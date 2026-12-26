import Foundation
import TextMouthBase

// MARK: - The Look of a Word Processor's Document (FMT29)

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

    /// The mark of the item `number` of `list`, as text.
    package static func mark(of number: Int, in list: ExportList) -> String {
        list.isOrdered ? "\(number)." : "\u{2022}"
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
    private typealias Level = (blocks: ArraySlice<ExportBlock>, indent: WordProcessorLook.Indent)
    private var title: ExportHeading?
    private var levels: [Level]
    private var remaining: Substring = ""

    /// A few thousand characters bound the work between cancellation
    /// checks even when every tab or newline expands into an XML element.
    private static let pieceLength = 4_096

    /// A whole block, or one paragraph's opening followed by its text
    /// in pieces. Only the final piece closes the paragraph.
    enum Piece {
        case block(ExportBlock, WordProcessorLook.Indent)
        case opening(String, isCode: Bool, WordProcessorLook.Indent)
        case words(String, last: Bool)
    }

    /// Start at the optional book title, then walk the original blocks.
    init(_ document: ExportDocument) {
        title = document.titleHeading
        levels = [(document.blocks[...], .init())]
    }

    /// A paragraph made of a single plain run or a block of code can
    /// fill an entire book. Keep its style, direction and whitespace
    /// across pieces and split only between complete characters.
    mutating func next() -> Piece? {
        if !remaining.isEmpty {
            let part = remaining.prefix(Self.pieceLength)
            remaining = remaining[part.endIndex...]
            if remaining.isEmpty { remaining = "" }
            return .words(String(part), last: remaining.isEmpty)
        }
        if let title = title.take() { return .block(.heading(title), .init()) }
        while let level = levels.indices.last {
            guard let block = levels[level].blocks.popFirst() else {
                levels.removeLast()
                continue
            }
            let indent = levels[level].indent
            switch block {
            case .blockQuote(let quoted):
                levels.append((quoted[...], indent.inQuote))
                continue
            case .codeBlock(let code) where code.utf8.count > Self.pieceLength:
                remaining = code[...]
                return .opening(code, isCode: true, indent)
            case .paragraph(let runs) where runs.count == 1:
                if let run = runs.first, run.text.utf8.count > Self.pieceLength,
                   !run.isStrong, !run.isEmphasis, !run.isCode, run.link == nil {
                    remaining = run.text[...]
                    return .opening(run.text, isCode: false, indent)
                }
            default:
                break
            }
            return .block(block, indent)
        }
        return nil
    }
}

extension ExportListItem {
    /// The item's blocks, the first the paragraph or heading its number or
    /// bullet stands on: an empty paragraph when the item begins with
    /// anything else.
    package var markedBlocks: [ExportBlock] {
        switch blocks.first {
        case .paragraph: blocks
        case .heading(let heading) where XMLEscaping.hasVisibleText(heading.plainText): blocks
        default: [.paragraph([])] + blocks
        }
    }
}

/// A table as a grid, which a word processor's table must be.
extension ExportTable {
    /// Its columns: the most cells any row has.
    package var columnCount: Int {
        rows.map(\.count).max() ?? 0
    }

    /// The cells of `row`, a shorter row padded with empty cells to
    /// `columns`, the table's `columnCount`, so that every row fits the same
    /// grid.
    package static func cells(of row: [String], columns: Int) -> [String] {
        row + [String](repeating: "", count: max(columns - row.count, 0))
    }
}
