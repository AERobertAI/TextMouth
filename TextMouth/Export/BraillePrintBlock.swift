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
    /// For a line of a paragraph that has line breaks, which of the book's such paragraphs it is in; nil for every other block
    /// (`linesApart(in:)`).
    package private(set) var stanza: Int?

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

// MARK: - Line Breaks

extension BraillePrintBlock {
    /// `blocks` with a block for each line of a text that has line breaks, as a poem and an address have.
    ///
    /// The lines of a paragraph have the margins of a list's items, which are also those of verse: "The main entry begins in
    /// cell 1", and runovers "two cells to the right of the farthest indented level" (Braille Formats 2016, §13.3.1). The later
    /// lines of a list's item begin where it runs over. A heading stays one line, and a line with no word is left out.
    package static func linesApart(in blocks: [BraillePrintBlock]) -> [BraillePrintBlock] {
        var result: [BraillePrintBlock] = []
        var stanza = 0
        var start = 0
        while start < blocks.count {
            // A text in the middle of which pages begin is several blocks.
            let end = blocks[(start + 1)...].firstIndex { !$0.isContinuation } ?? blocks.count
            let text = blocks[start..<end]
            start = end
            guard hasLines(text) else {
                result += text
                continue
            }
            stanza += 1
            let firstLine = result.count
            var pages: [String] = []
            // Whether the next words go on with the line before them, after a page's start.
            var goesOn = false
            for part in text {
                pages += part.pagesBefore
                var equations = part.equations[...]
                for (offset, words) in part.print.lines {
                    if offset > 0 { goesOn = false }
                    guard !words.isBlank else { continue }
                    var line: BraillePrintBlock
                    if case .listItem(let depth, _) = part.block {
                        line = .listItem(depth: depth, words)
                        line.isContinuation = result.count > firstLine
                    } else {
                        line = .listItem(depth: 1, words)
                        line.isContinuation = goesOn
                        line.stanza = stanza
                    }
                    // The slice starts a new scalar count for emphasis and equations alike.
                    let end = offset + words.scalarCount
                    while let span = equations.first, span.range.lowerBound < end {
                        equations = equations.dropFirst()
                        guard span.range.lowerBound >= offset, span.range.upperBound <= end else { continue }
                        let range = (span.range.lowerBound - offset)..<(span.range.upperBound - offset)
                        line.equations.append(BrailleMathSpan(range: range, mathML: span.mathML))
                    }
                    line.pagesBefore = pages
                    pages = []
                    goesOn = true
                    result.append(line)
                }
            }
        }
        return result
    }

    /// Whether the text of `parts`, which go on with one another, has a line break between two words, and is no heading.
    private static func hasLines(_ parts: ArraySlice<BraillePrintBlock>) -> Bool {
        if case .heading? = parts.first?.block { return false }
        return parts.map(\.block.text).joined().trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.contains("\n")
    }
}

private extension EmphasizedText {
    /// The text's lines, as its line feeds part them, each with its scalar offset and emphasis.
    var lines: [(Int, EmphasizedText)] {
        let scalars = Array(text.unicodeScalars)
        return scalars.split(separator: "\n", omittingEmptySubsequences: false).map {
            ($0.startIndex, slice($0.indices, scalars: scalars))
        }
    }
}

/// Scalar offsets in the same print that the emphasis indexes.
package struct BrailleMathSpan: Equatable, Sendable {
    package var range: Range<Int>
    package let mathML: String
}
