import Foundation
import TextMouthBase

/// A mark of a table's column names in content.md (FR25): an HTML comment,
/// which is never spoken, beside a cell that the reading says a name before.
///
/// They count only in a text that says it has them, in the lines it begins
/// with (`ContentMarkdown.TableLines.markedNames`). In any other a comment
/// that spells one is only a comment, so a book read without names can't read
/// otherwise for one. That is why they are none of `MarkdownMarker`, which
/// every reader of content.md asks: whoever reads these asks the lines first.
package enum ColumnNameMark: Equatable, Sendable {
    /// The name of the column that a cell of a Markdown table stands in, at
    /// the cell's start. The reading says it before the cell's words, and the
    /// table itself stays as it is, for an export or a page to show.
    case name(String)
    /// The end of a name that a row written as a paragraph says in its own
    /// words, and how many UTF-16 units it takes with its colon and space.
    /// The words are the text's like any others; the mark tells them apart.
    case end(length: Int)

    /// What every mark begins with, and what each kind goes on with.
    private static let opening = "<!-- table column" // l10n: no (Markdown marker syntax)
    private static let nameOpening = opening + ": "
    private static let endOpening = opening + " name ends: " // l10n: no (Markdown marker syntax)
    private static let closing = MarkdownPageMarker.suffix
    /// About how many bytes a mark takes beside the name it goes with.
    static let usualLength = 36

    /// The mark as content.md holds it.
    package var markdown: String {
        switch self {
        // A bar would end the cell the mark stands in.
        case .name(let name): Self.nameOpening + MarkdownPageMarker.escaped(name, alsoEscaping: "|") + Self.closing
        case .end(let length): Self.endOpening + String(length) + Self.closing
        }
    }

    /// The mark that a complete `comment` is; nil for any other, and for a
    /// name or a length that TextMouth never writes.
    package init?(_ comment: String) {
        /// What the comment holds between `opening` and its end. Bytes are
        /// compared, since a name that begins with a combining mark would
        /// make one Character with the opening's last space.
        func held(after opening: String) -> String? {
            let bytes = comment.utf8
            guard bytes.count > opening.utf8.count + Self.closing.utf8.count, bytes.starts(with: opening.utf8),
                  bytes.suffix(Self.closing.utf8.count).elementsEqual(Self.closing.utf8) else { return nil }
            return String(Substring(bytes.dropFirst(opening.utf8.count).dropLast(Self.closing.utf8.count)))
        }
        if let length = held(after: Self.endOpening).flatMap({ Int($0) }), (1...TableColumnNames.maximumLabelLength).contains(length) {
            self = .end(length: length)
        } else if let name = held(after: Self.nameOpening).flatMap(MarkdownPageMarker.percentDecoded),
                  name.utf16Length <= TableColumnNames.maximumLength, !name.contains(where: \.isNewline) {
            self = .name(name)
        } else {
            return nil
        }
    }

    /// `label`, what a row says before a cell (`TableColumnNames`), as the
    /// row's own words and the mark after them; empty for none.
    package static func said(_ label: String) -> String {
        label.isEmpty ? "" : MarkdownLiteral.escaped(label) + Self.end(length: label.utf16Length).markdown
    }

    /// The attribute that tells a label in TextMouth's own HTML. No file's
    /// markup can have it, since it is another at every launch.
    static let attribute = "data-" + UUID().uuidString.lowercased()

    /// `label`, what a row says before a cell, as an element of the HTML that a
    /// reader writes for its rows; empty for none. The converter makes `said(_:)` of it.
    static func element(_ label: String) -> String {
        label.isEmpty ? "" : "<span \(attribute)=\"\(XMLEscaping.attribute(label))\"></span>"
    }

    /// Whether `markdown` holds a mark. A book's own words can't spell one
    /// there, since their punctuation is escaped (`MarkdownLiteral.escaped`),
    /// unless they are a block of code.
    package static func isIn(_ markdown: String) -> Bool {
        markdown.utf8.firstRange(of: opening.utf8) != nil
    }

    /// `markdown` without its marks: for a reading of its lines as they are
    /// written, or an export, to which they say nothing.
    package static func removed(from markdown: String) -> String {
        var kept = ""
        var rest = Substring(markdown)
        while let start = rest.utf8.firstRange(of: opening.utf8)?.lowerBound,
              let end = rest[start...].utf8.firstRange(of: "-->".utf8)?.upperBound {
            let isMark = Self(String(rest[start..<end])) != nil
            kept += rest[..<(isMark ? start : end)]
            rest = rest[end...]
        }
        return kept + rest
    }
}
