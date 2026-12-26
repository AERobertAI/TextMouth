import Foundation

// MARK: - Links in documents

/// The web and mail links a document can carry between import and export.
/// Opening one still goes through Formatted Text's own checks and question.
package enum DocumentLink {
    /// The schemes the export writers accept, regardless of case.
    package static let allowedSchemes: Set<String> = ["http", "https", "mailto"]

    /// Whether the address has a web or mail scheme, ignoring space at either end.
    package static func hasAllowedScheme(_ address: String) -> Bool {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colon = trimmed.firstIndex(of: ":") else { return false }
        return allowedSchemes.contains(trimmed[..<colon].lowercased())
    }

    /// Limit what an instruction can keep and what a split label can repeat.
    /// Never make a link to a truncated address.
    static let longestAddress = 16_384

    /// The destination to keep with a label, including a bookmark in the
    /// document itself. Scripts, files and malformed addresses keep only the words.
    static func destination(_ address: String?) -> String? {
        guard let address, address.utf8.count <= longestAddress else { return nil }
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .controlCharacters) == nil,
              hasAllowedScheme(trimmed) || (trimmed.hasPrefix("#") && trimmed != "#") else { return nil }
        return trimmed
    }
}

// MARK: - What the Interpreter Reads from a Document

/// One piece of a paragraph's content (FMT47).
package enum RTFInline: Equatable {
    /// Words, with the emphasis and the font size (in half points, `\fsN`)
    /// they were set in. The size is kept for the guess at headings in a
    /// document that names none (`RTFSizeHeadings`).
    /// A link's destination belongs to its words, never to the reading text.
    case text(String, bold: Bool, italic: Bool, size: Int, link: String? = nil)
    /// `\line`: a line break inside the paragraph.
    case lineBreak
    /// The beginning of page `n`, written where the page's first letter or
    /// digit is (`TextutilPageBreaks`).
    case pageBreak(Int)
    /// A picture, chart, or shape, with the words it is read as (DR35).
    case picture(String)
}

/// Where a list item stands in its list.
package struct RTFListPosition: Equatable {
    /// The nesting depth (0 is the outermost list).
    package var level: Int
    /// Whether the list is numbered.
    package var numbered: Bool
}

/// A paragraph's content.
package struct RTFParagraph: Equatable {
    /// The paragraph's content, in order.
    package var inlines: [RTFInline] = []
    /// For a paragraph in a table's cell that is a list item: its place in
    /// its list, so that the cell writes the number or bullet a list item
    /// has outside a table. (A list item outside a table is an
    /// `RTFBlock.listItem` and carries it there.) Nil for any other
    /// paragraph.
    package var listItem: RTFListPosition?
    /// For a numbered item whose program counts its own way (a slide's,
    /// `PPTXListCounter`): the number it shows. Nil, as in documents, for an
    /// item counted after the one before.
    package var listNumber: Int?
    /// Whether it is a header or footer of the document's pages (DR16), which
    /// stands beside the text: the guess at headings by size leaves it out.
    var isMargin = false

    /// The paragraph's words with no markup: what a listener hears of the
    /// document's own text. A picture's description is not of it, so it is
    /// neither counted as the text's size nor ever makes a heading.
    package var plainText: String {
        plainText(stoppingAfter: .max)
    }

    /// The beginning of `plainText`: its pieces in order, up to and including
    /// the one that brings the text to `byteCount` bytes of UTF-8, or all of
    /// it when it stays shorter. Whole pieces are taken, so the result is
    /// always the first part of `plainText`, never a different text.
    /// `RTFSizeHeadings` judges a long paragraph by this beginning, so it
    /// need not build the whole.
    package func plainText(stoppingAfter byteCount: Int) -> String {
        var text = ""
        for inline in inlines {
            switch inline {
            case .text(let words, _, _, _, _): text += words
            case .lineBreak: text += " "
            case .pageBreak, .picture: break
            }
            if text.utf8.count >= byteCount { break }
        }
        return text
    }

    /// Whether the paragraph holds pictures and nothing else that is read. One
    /// between two items of a list, as a screenshot between the steps of a
    /// guide, doesn't end the list.
    package var isPicturesAlone: Bool {
        hasWords && plainText.allSatisfy(\.isWhitespace)
    }

    /// Whether the paragraph holds a character other than white space, or a
    /// picture that is read.
    package var hasWords: Bool {
        inlines.contains { inline in
            switch inline {
            case .text(let words, _, _, _, _): return words.unicodeScalars.contains { !$0.properties.isWhitespace }
            case .picture: return true
            case .lineBreak, .pageBreak: return false
            }
        }
    }
}

/// A table: its rows of cells, each cell the paragraphs it holds.
package struct RTFTable: Equatable {
    package var rows: [[[RTFParagraph]]] = []
}

/// One block of the document's body, in order.
package enum RTFBlock: Equatable {
    /// A paragraph of body text.
    case paragraph(RTFParagraph)
    /// A heading at `level`, 1 to 6.
    case heading(RTFParagraph, level: Int)
    /// A list item at nesting depth `level` (0 is the outermost list).
    case listItem(RTFParagraph, level: Int, numbered: Bool)
    /// A table.
    case table(RTFTable)
}

/// What a whole document read: its blocks and the names its `\info` gives.
package struct RTFDocument {
    /// The body, in order.
    package var blocks: [RTFBlock] = []
    /// The text of the footnotes and endnotes, in the order the file keeps
    /// them: read after the body, with no heading and no page of their own.
    package var notes: [RTFBlock] = []
    /// The `\title` of the document's `\info`, empty when it has none.
    package var title = ""
    /// The `\author` of the document's `\info`, empty when it has none.
    package var author = ""
    /// How many page breaks the body holds (`\page` and the rest), counted
    /// even where no page begins after them. A document with more than
    /// `TextutilPageBreaks.maximumPages - 1` has no pages at all.
    package var pageBreaks = 0
}
