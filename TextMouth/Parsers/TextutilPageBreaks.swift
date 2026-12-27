import Foundation

// MARK: - Page Breaks

/// How TextMouth's own readers mark a document's pages in the HTML they write
/// (PG11), and which characters begin a page.
package enum TextutilPageBreaks {

    // MARK: Constants

    /// The most page breaks one document may hold: the limit every page
    /// reader shares (`MarkdownPageMarker.maximumPagesPerBook`). A document
    /// with more is taken as hostile, and is read without pages.
    package static let maximumPages = MarkdownPageMarker.maximumPagesPerBook

    /// The value of the `role` attribute of the element that stands for a page
    /// break; the converter's page-break test (`PublicationSemantics.isPageBreak`).
    package static let pageBreakRole = "doc-pagebreak"

    /// The opening of the empty HTML span that marks a page break.
    package static let pageBreakSpanOpening = "<span role=\"\(pageBreakRole)\"" // l10n: no (generated markup, not interface text)
    /// The empty HTML span that begins page `number`, which
    /// `HTMLToMarkdownConverter` writes as a page marker (PG05) and never
    /// reads aloud.
    package static func pageBreakSpan(_ number: Int) -> String { pageBreakSpanOpening + " aria-label=\"\(number)\"></span>" } // l10n: no (generated markup, not interface text)

    // MARK: Letters and Digits

    /// Whether `scalar` is a letter or a number, one of which a page needs.
    /// This is `Character.isLetter || Character.isNumber` applied to scalars,
    /// so a combining mark (which `Character` would fold into its letter)
    /// never counts, and a page can never begin between a letter and its mark.
    package static func isCounted(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
            return true
        default:
            return scalar.properties.numericType != nil
        }
    }
}
