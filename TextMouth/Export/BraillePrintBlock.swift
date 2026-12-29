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
/// One equation inside a `BraillePrintBlock`'s print: its Unicode scalar range
/// in `block.text` and its stored Presentation MathML.
package struct BrailleMathSpan: Equatable, Sendable {
    /// Unicode scalar offsets of the equation's reading inside `block.text`.
    package var range: Range<Int>
    /// Stored Presentation MathML for `UEBMathTranslator`.
    package var mathML: String

    /// Creates one equation span for `range` and `mathML`.
    package init(range: Range<Int>, mathML: String) {
        self.range = range
        self.mathML = mathML
    }
}

package struct BraillePrintBlock: Equatable, Sendable {
    /// The block: its kind, its level or depth, and its print.
    package private(set) var block: BrailleBlock
    /// The emphasis of each Unicode scalar of the block's print, in order;
    /// empty when none has any.
    package private(set) var emphasis: [BrailleEmphasis]
    /// Equations inside the block's print, in non-overlapping scalar order;
    /// empty when the block holds no equation.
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
        self.init(block: block, emphasis: [], equations: [])
    }

    /// The block itself, with `emphasis` for its print's scalars and any equations.
    private init(block: BrailleBlock, emphasis: [BrailleEmphasis], equations: [BrailleMathSpan]) {
        self.block = block
        self.emphasis = emphasis
        self.equations = equations
    }

    /// A heading of `level` holding `print`.
    package static func heading(level: Int, _ print: EmphasizedText, equations: [BrailleMathSpan] = []) -> BraillePrintBlock {
        BraillePrintBlock(block: .heading(level: level, text: print.text), emphasis: print.emphasis, equations: equations)
    }

    /// A paragraph holding `print`.
    package static func paragraph(_ print: EmphasizedText, equations: [BrailleMathSpan] = []) -> BraillePrintBlock {
        BraillePrintBlock(block: .paragraph(text: print.text), emphasis: print.emphasis, equations: equations)
    }

    /// A list item at `depth` holding `print`.
    package static func listItem(depth: Int, _ print: EmphasizedText, equations: [BrailleMathSpan] = []) -> BraillePrintBlock {
        BraillePrintBlock(block: .listItem(depth: depth, text: print.text), emphasis: print.emphasis, equations: equations)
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
        let shift = prefix.unicodeScalars.count
        var result = self
        result.block = block.withText(prefixed.text)
        result.emphasis = prefixed.emphasis
        if shift > 0, !result.equations.isEmpty {
            result.equations = result.equations.map {
                BrailleMathSpan(range: ($0.range.lowerBound + shift)..<($0.range.upperBound + shift), mathML: $0.mathML)
            }
        }
        return result
    }
}
