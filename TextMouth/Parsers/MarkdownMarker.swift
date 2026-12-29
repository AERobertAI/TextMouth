import Foundation

/// A marker of TextMouth's own that content.md carries as an inert HTML
/// comment: a heading annotation, a page marker (PG01) and its optional
/// print name (FR68), or the mark after a
/// picture whose words came from the book's picture descriptions.
///
/// Everything that reads content.md's markers asks this one type, so the
/// reader (`MarkdownDocParser`) and the exporters (`ExportDocumentWalker`)
/// find exactly the same markers in exactly the same places, including a
/// line that holds markers followed by words (ST05).
package enum MarkdownMarker {
    /// A heading annotation: a navigation destination that is no heading.
    case heading(MarkdownHeadingAnnotation)
    /// The start of a page.
    case page(MarkdownPageMarker)
    /// An alternate name for a braille page at the same place.
    case printPage(String)
    /// The mark after a picture that says who wrote its words.
    case picture(MarkdownPictureMarker)

    /// The exact opening of a print name in content.md, in every language.
    private static let printPagePrefix = "<!-- print page: " // l10n: no (Markdown marker syntax)

    /// A braille page's print number consists only of letters, digits and
    /// hyphens. Keep it separate so older versions still read the page.
    package static func printPageComment(_ label: String) -> String {
        printPagePrefix + label + MarkdownPageMarker.suffix
    }

    /// The marker a complete comment holds, or nil for any other text.
    package static func decode(_ comment: String) -> MarkdownMarker? {
        if let annotation = MarkdownHeadingAnnotation.decode(comment) {
            return .heading(annotation)
        }
        if let page = MarkdownPageMarker.decode(comment) {
            return .page(page)
        }
        if comment.hasPrefix(printPagePrefix), comment.hasSuffix(MarkdownPageMarker.suffix) {
            let label = comment.dropFirst(printPagePrefix.count).dropLast(MarkdownPageMarker.suffix.count)
            guard label.utf8.count <= MarkdownPageMarker.maximumLabelLength,
                  label.wholeMatch(of: /[a-zA-Z0-9]+(?:-[a-zA-Z0-9]+){0,2}/) != nil else { return nil }
            return .printPage(String(label))
        }
        return MarkdownPictureMarker.decode(comment).map(MarkdownMarker.picture)
    }

    /// The markers of ours that an HTML block begins with, in order, and the
    /// Markdown after them (ST05); nil unless at least one marker is followed
    /// by something other than whitespace, or a print name follows a page.
    ///
    /// CommonMark makes a line that begins with `<!--` an HTML block, the
    /// whole line included, so words that follow a marker on that line belong
    /// to the block. A marker is a comment from `<!--` to its first `-->`;
    /// markers are separated only by spaces or tabs, and the block may be
    /// indented up to three spaces, as CommonMark allows. The markers are
    /// peeled in a loop, never by recursion, so a line of ten thousand of
    /// them cannot deepen the stack.
    /// - Parameter withColumnNames: Whether the text has marks of columns'
    ///   names (`ColumnNameMark`): one begins a line where the name before it
    ///   was deleted in Edit Text, and the row after it is still read.
    package static func leading(
        of rawHTML: String, withColumnNames: Bool = false
    ) -> (markers: [MarkdownMarker], rest: Substring)? {
        var rest = Substring(rawHTML)
        // At most three leading spaces precede an HTML block's first character.
        var indent = 0
        while indent < 3, rest.first == " " {
            rest = rest.dropFirst()
            indent += 1
        }
        var markers: [MarkdownMarker] = []
        var hasPagePair = false
        // A deleted newline after a time or list style must not turn the
        // paragraph into silent HTML. Neither has a navigation destination.
        var foundFormatting = false
        while rest.hasPrefix("<!--"), let close = rest.firstRange(of: "-->") {
            let comment = String(rest[..<close.upperBound])
            if let found = decode(comment) {
                // A line holding just the pair is a single HTML block.
                // Return both even though there is no following Markdown.
                if case .printPage = found, case .page? = markers.last { hasPagePair = true }
                markers.append(found)
            } else if case .page? = markers.last, comment.starts(with: printPagePrefix.dropLast()) {
                // Match up to the colon. Deleting the number may take
                // the space too. Leaving that comment in the rest would
                // make the whole line raw HTML and hide its words (FR68).
                hasPagePair = true
            } else if Equation.isComment(comment, leading: true) || MarkdownTranscriptTime.milliseconds(in: comment) != nil
                        || NumberedListParts.Style(comment: comment) != nil
                        || (withColumnNames && ColumnNameMark(comment) != nil) {
                foundFormatting = true
            } else {
                break
            }
            rest = rest[close.upperBound...].drop(while: { $0 == " " || $0 == "\t" })
        }
        guard foundFormatting || !markers.isEmpty else { return nil }
        if !rest.contains(where: { !$0.isWhitespace }) { return hasPagePair ? (markers, "") : nil }
        return (markers, rest)
    }
}
