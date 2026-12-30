import Foundation
import TextMouthParsers

// MARK: - Print Blocks

/// A block of print for a braille export, with the emphasis of its text
/// (FMT22; emphasis since October 21, 2026): what `BrailleDocumentWriter`
/// translates. The export model's emphasis and strong emphasis reach
/// liblouis this way (`BrailleExportBlocks.printBlocks(of:)`), and liblouis
/// writes the table's indicators for those it reads back exactly with the
/// table (`check_readable` in the helper): UEB's word, passage, and
/// terminator indicators. EBAE's the helper writes itself, where the braille
/// reads back unchanged with them (DR11). A table whose indicators liblouis
/// would misread, as most of this Mac's, writes plain braille, as a table
/// with no rules for them does.
package struct BraillePrintBlock: Equatable, Sendable {
    /// The block: its kind, its level or depth, and its print.
    package private(set) var block: BrailleBlock
    /// The emphasis of each Unicode scalar of the block's print, in order;
    /// empty when none has any.
    package private(set) var emphasis: [BrailleEmphasis]
    /// Complete equation readings, in order. Partial selections stay as print.
    package var equations: [BrailleMathSpan] = []
    /// The labels of the pages of the book that begin right before the
    /// block's text, in order (PG15): the last is the page the text is on,
    /// and those before it hold no text.
    package var pagesBefore: [String] = []
    /// Whether the text goes on with the text of the block before it, in the
    /// middle of which a page begins.
    package var isContinuation = false

    /// `block`, its print with no emphasis.
    package init(_ block: BrailleBlock) {
        self.init(block: block, emphasis: [])
    }

    /// The block itself, with `emphasis` for its print's scalars.
    private init(block: BrailleBlock, emphasis: [BrailleEmphasis]) {
        self.block = block
        self.emphasis = emphasis
    }

    /// A heading of `level` holding `print`.
    package static func heading(level: Int, _ print: EmphasizedText) -> BraillePrintBlock {
        BraillePrintBlock(block: .heading(level: level, text: print.text), emphasis: print.emphasis)
    }

    /// A paragraph holding `print`.
    package static func paragraph(_ print: EmphasizedText) -> BraillePrintBlock {
        BraillePrintBlock(block: .paragraph(text: print.text), emphasis: print.emphasis)
    }

    /// A list item at `depth` holding `print`.
    package static func listItem(depth: Int, _ print: EmphasizedText) -> BraillePrintBlock {
        BraillePrintBlock(block: .listItem(depth: depth, text: print.text), emphasis: print.emphasis)
    }

    /// The block's print with its emphasis, as the translator takes it.
    package var print: EmphasizedText {
        EmphasizedText(block.text, emphasis: emphasis) ?? EmphasizedText(block.text)
    }

    /// The same block with `prefix`, unemphasized, before its print: an
    /// ordered list's number before its item's words.
    package func prefixed(with prefix: String) -> BraillePrintBlock {
        var prefixed = EmphasizedText(prefix)
        prefixed.append(print)
        var result = self
        result.block = block.withText(prefixed.text)
        result.emphasis = prefixed.emphasis
        let shift = prefix.unicodeScalars.count
        for i in equations.indices {
            let range = equations[i].range
            result.equations[i].range = (range.lowerBound + shift)..<(range.upperBound + shift)
        }
        return result
    }
}

/// Scalar offsets in the same print that the emphasis indexes.
package struct BrailleMathSpan: Equatable, Sendable {
    package var range: Range<Int>
    package let mathML: String
}
