import Foundation

/// TextMouth's own readers of rich text, Word 97-2003 (and Word 6 and 95),
/// OpenDocument text, and Word 2003 XML, on both apps (the user, November 4,
/// 2026: "small Text Mouth readers for .doc /odt etc might be good for both
/// so formatting extraction is under our control").
///
/// A reader turns a file into one HTML document, which
/// `DocumentHTMLReader` reads. The document:
/// - names in its head the title (`<title>`) and the author
///   (`<meta name="author" content="…">`) the file gives, when it gives
///   them, which `DocumentHTMLReader.metadata(in:)` reads;
/// - holds in its body the headings as `h1` to `h6`, the paragraphs as `p`,
///   emphasis as `em` and `strong`, links as `a`, lists as `ul`, `ol` (whose
///   `start` is its first number), and `li`, tables as `table`, `tr`, and `td`,
///   and a line between two parts of the text as `hr`, all text escaped;
/// - marks, when `includesPages` is true, each page with an empty
///   `<span role="doc-pagebreak" aria-label="N"></span>`
///   (`PageBreakMarkup.pageBreakSpan(_:)`): page 1 at the start of the
///   body of any document that holds a letter or digit, whether or not it
///   has a page break, and each later page, numbered on from 2, right before
///   its first letter or digit; a break with no letter or digit after it
///   begins no page, and a document with more than
///   `PageBreakMarkup.maximumPages` breaks is read without pages.
package enum OwnDocumentReaders {

    /// The characters that begin a bullet paragraph when a tab follows; the
    /// readers turn such paragraphs into list items.
    package static let bulletCharacters: Set<Character> = [
        "•", "◦", "▪", "▫", "‣", "⁃", "∙", "●", "○", "■", "□", "–", "-", "*"
    ]

    /// The HTML document TextMouth's own reader makes of the file at `url`,
    /// read as `format` (the format its bytes showed, which can differ from
    /// its name's: `DocumentHTMLReader`'s first step).
    /// - Parameter onBreakOff: called when the file ends in the middle of its
    ///   text, and what it holds was read.
    /// - Throws: what the format's reader throws for a file it cannot read.
    package static func html(
        of url: URL, as format: ReaderDocumentFormat, includesPages: Bool, onBreakOff: () -> Void = {}
    ) throws -> String {
        switch format {
        case .rtf, .rtfd:
            return try RTFDocumentReader.html(of: url, as: format, includesPages: includesPages, onBreakOff: onBreakOff)
        case .doc:
            // Word 6 to Word 2003 (.doc and .dot).
            return try WordDocumentReader.html(of: url, includesPages: includesPages)
        case .odt:
            // OpenDocument text (.odt, the .ott template, and the flat .fodt).
            return try ODTDocumentReader.html(of: url, includesPages: includesPages)
        case .wordml:
            // Word 2003 XML.
            return try WordMLDocumentReader.html(of: url, includesPages: includesPages)
        }
    }
}
