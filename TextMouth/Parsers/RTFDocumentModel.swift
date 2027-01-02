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

    /// The destination to keep with a label. A place in the document itself,
    /// a script, a file, and a malformed address keep only the words.
    static func destination(_ address: String?) -> String? {
        guard let address, address.utf8.count <= longestAddress else { return nil }
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .controlCharacters) == nil, hasAllowedScheme(trimmed) else { return nil }
        return trimmed
    }

    /// The destination that a field of a rich text or Word document names, nil
    /// for any but a HYPERLINK field. Word quotes addresses containing spaces.
    /// A switch's text (a tooltip, say) can never become the address.
    /// - Parameter instruction: The field's instruction, its escapes decoded.
    static func address(inField instruction: String) -> String? {
        var rest = instruction.drop(while: \.isWhitespace)
        let keyword = rest.prefix { !$0.isWhitespace && $0 != "\"" }
        guard keyword.uppercased() == "HYPERLINK" else { return nil }
        rest = rest[keyword.endIndex...]

        /// One quoted or unquoted argument. An unfinished quote is no argument.
        /// Between quotes, a quote or a backslash of the text stands after a backslash.
        func argument() -> String? {
            rest = rest.drop(while: \.isWhitespace)
            guard let first = rest.first else { return nil }
            if first == "\"" {
                rest = rest.dropFirst()
                var value = ""
                while var next = rest.popFirst() {
                    if next == "\"" { return value }
                    if next == "\\", let escaped = rest.first, escaped == "\"" || escaped == "\\" { next = rest.removeFirst() }
                    value.append(next)
                }
                return nil
            }
            let value = rest.prefix { !$0.isWhitespace }
            rest = rest[value.endIndex...]
            return String(value)
        }

        var address: String?
        var bookmark: String?
        while !rest.isEmpty {
            rest = rest.drop(while: \.isWhitespace)
            if rest.isEmpty { break }
            guard let token = argument() else { return nil }
            switch token.lowercased() {
            case "\\l": bookmark = argument()
            case "\\o", "\\t", "\\*": _ = argument()
            case "\\m", "\\n": break
            default:
                // The text of a switch not known here could pass for the
                // address, unless that has come.
                if address == nil, token.hasPrefix("\\") { return nil }
                address = address ?? token
            }
        }
        if let bookmark, !bookmark.isEmpty, address?.contains("#") == false { address? += "#" + bookmark }
        return destination(address)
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
    /// digit is (`PageBreakMarkup`).
    case pageBreak(Int)
    /// A picture, chart, or shape, with the words it is read as (DR35), and
    /// the destination of the link it is part of.
    case picture(String, link: String? = nil)
    /// What a table's row that is a paragraph says before its next cell: the
    /// column's name, a colon, and a space (FR25).
    case columnName(String)
}

/// A paragraph's content.
package struct RTFParagraph: Equatable {
    /// The paragraph's content, in order.
    package var inlines: [RTFInline] = []
    /// The number the document gives a list item. Nil for a bullet, or for
    /// an item the writer can count on from the one before.
    package var listNumber: Int?
    /// A slide's letter or Roman numeral, kept out of its spoken words.
    package var numberStyle: NumberedListParts.Style?
    /// Whether a line is drawn above, below, or in it: one without words is
    /// that line (`RTFBlock.line`).
    var hasLine = false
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
            case .pageBreak, .picture, .columnName: break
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
            case .lineBreak, .pageBreak, .columnName: return false
            }
        }
    }
}

extension RTFParagraph {
    /// A table's row that reads as one paragraph, its `cells` joined by
    /// commas, each after what `labels` has for it.
    init(row cells: [String], labels: [String]) {
        for (index, (cell, label)) in zip(cells, labels).enumerated() {
            if !label.isEmpty { inlines.append(.columnName(label)) }
            let words = index + 1 < cells.count ? cell + SheetBookWriter.cellSeparator : cell
            inlines.append(.text(words, bold: false, italic: false, size: 0))
        }
    }
}

/// A table: its rows of cells, each cell the blocks it holds: paragraphs,
/// list items, and the tables nested in it. No block in a cell is a heading.
package struct RTFTable: Equatable {
    package var rows: [[[RTFBlock]]] = []
    /// How many of its first rows are its header, which names the columns
    /// (FR25); 0 where no names are asked for.
    package var headerRows = 0
    /// The columns that its cells stand in, if it has a header
    /// (`DocumentTable.columns`).
    package var columns: [Int: [Int: Range<Int>]] = [:]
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
    /// A line drawn across the page, between two parts of the text.
    case line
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
    /// `PageBreakMarkup.maximumPages - 1` has no pages at all.
    package var pageBreaks = 0
    /// Whether the file broke off in the middle of the document (B505).
    package var breaksOff = false
}
