import Foundation

// MARK: - Headings by Size

/// Finds the headings of a Rich Text Format document that names none
/// (FMT47): the paragraphs that are larger than the body text, or bold
/// throughout at the body's size.
///
/// A document written by TextEdit or textutil has no style sheet names:
/// its headings are only bold, larger text. The rule is the one
/// `TextutilHTMLStructure` applies to textutil's HTML, so the same document
/// has the same headings whichever reads it:
/// - the body size is the size with the most characters (a tie goes to the
///   smaller), counted over the whole body;
/// - a paragraph of body text of 1 to 120 characters (not a single letter)
///   is a heading when its own size, the one with the most of its
///   characters, is larger than the body's. The larger sizes in use, largest
///   first, give levels 1, 2, 3, and so on, down to 6;
/// - or, when the body is not mostly bold, when every character is bold and
///   all are at the body's size: the level after the larger sizes' last.
///
/// It is used only when no paragraph is a heading by its style or its
/// outline level: a document that names its headings keeps exactly those.
package enum RTFSizeHeadings {
    /// The longest paragraph, in characters, that can be a heading.
    private static let longestHeading = 120

    /// Counts the non-whitespace characters of `paragraphs` by font size and weight.
    private static func census(of paragraphs: [RTFParagraph]) -> SizeCensus<Int> {
        var result = SizeCensus<Int>()
        for paragraph in paragraphs {
            for inline in paragraph.inlines {
                guard case .text(let words, let bold, _, let size, _) = inline else { continue }
                result.add(size: size, count: nonWhitespaceCharacterCount(of: words), isBold: bold)
            }
        }
        return result
    }

    /// `blocks` with each paragraph of body text that is a heading by size
    /// or weight made a heading.
    package static func apply(to blocks: [RTFBlock]) -> [RTFBlock] {
        let body = census(of: RTFHTMLWriter.paragraphs(of: blocks).filter { !$0.isMargin })
        guard !body.isEmpty else { return blocks }

        // First find the candidates: the larger sizes need all of them
        // before any level can be given.
        var candidates: [(index: Int, census: SizeCensus<Int>)] = []
        for (index, block) in blocks.enumerated() {
            guard case .paragraph(let paragraph) = block, !paragraph.isMargin, isHeadingLength(paragraph) else { continue }
            candidates.append((index, census(of: [paragraph])))
        }
        let levels = WordHeadingGuess.levels(of: candidates.map(\.census), in: body)
        guard levels.contains(where: { $0 != nil }) else { return blocks }

        var result = blocks
        for (candidate, level) in zip(candidates, levels) {
            if let level, case .paragraph(let paragraph) = blocks[candidate.index] {
                result[candidate.index] = .heading(paragraph, level: level)
            }
        }
        return result
    }

    /// How many Characters of `text` are not white space, as
    /// `text.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) }` counts them, which
    /// looked up the Unicode properties of every character of the book (49%
    /// of an RTF import before the November 14, 2026 speed-up, H1). The
    /// Characters are stepped by `String.forEachCharacter(_:)`, which reads
    /// only a Character beyond ASCII whole.
    package static func nonWhitespaceCharacterCount(of text: String) -> Int {
        var count = 0
        text.forEachCharacter { _, isWhitespace in
            if !isWhitespace { count += 1 }
        }
        return count
    }

    /// The bytes of a paragraph's beginning that can settle it is too long to
    /// be a heading: a paragraph whose first `beginningBytes` bytes already
    /// hold more than `longestHeading` characters (once white space is
    /// collapsed) is too long, since a longer text never has fewer
    /// characters than its first part. Four bytes a character is the most
    /// any script takes, so the beginning is ample for every script's text.
    private static let beginningBytes = 4 * longestHeading

    /// Whether `paragraph`'s words are short enough to be a heading and are
    /// not a decorative initial: not empty, at most `longestHeading`
    /// characters, and not a single letter (a single digit may be).
    ///
    /// A long paragraph is judged by its beginning when that alone is too
    /// long, which is nearly every paragraph that is not a heading; building
    /// and splitting the whole text of each cost 4% of an RTF import. When
    /// the beginning is not too long (most of it is white space, which counts
    /// for nothing) the whole text decides, as it always did.
    package static func isHeadingLength(_ paragraph: RTFParagraph) -> Bool {
        let beginning = paragraph.plainText(stoppingAfter: beginningBytes)
        // The beginning stops only once it has `beginningBytes` bytes: any
        // shorter is the whole text already.
        let isWhole = beginning.utf8.count < beginningBytes
        let beginningLabel = beginning.whitespaceCollapsed
        if !isWhole, beginningLabel.count > longestHeading { return false }
        let label = isWhole ? beginningLabel : paragraph.plainText.whitespaceCollapsed
        guard !label.isEmpty, label.count <= longestHeading else { return false }
        return !(label.count == 1 && label.first?.isLetter == true)
    }
}
