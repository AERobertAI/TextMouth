import Foundation

// MARK: - Escaping Text for XML (FMT18)

/// Escapes text for XML, which every writer of XML shares: HTML now, and
/// EPUB and braille's PEF later. A book's text comes from files that are
/// untrusted (content.md from a PDF or a text file can hold a form feed),
/// and one forbidden character, or one `&` left bare, makes a whole page
/// unreadable to an XML parser, so a writer puts nothing into its markup
/// that has not passed through here.
package enum XMLEscaping {
    /// `text` made safe for the content of an element: `&` as `&amp;`, `<`
    /// as `&lt;`, and `>` as `&gt;`, and every character XML 1.0 forbids
    /// left out, but for vertical tab and form feed, which are white space
    /// and are each written as a space, so the words they kept apart stay
    /// apart ("page", a form feed, "Start" is "page Start"). Line feeds,
    /// tabs, and carriage returns are kept as they are.
    package static func text(_ text: String) -> String {
        escape(text, replacing: textReplacements)
    }

    /// `text` made safe for the value of an attribute written in double
    /// quotes: what `text(_:)` does, `"` as `&quot;`, and tab, line feed,
    /// and carriage return as `&#9;`, `&#10;`, and `&#13;` (a parser would
    /// otherwise read each of them as a space).
    package static func attribute(_ text: String) -> String {
        escape(text, replacing: attributeReplacements)
    }

    /// `text` made safe for markup that is read by an HTML or an XML parser,
    /// in element content or in a double-quoted attribute, where a tab or a
    /// line break may stay as it is: what `text(_:)` does, and `"` as
    /// `&quot;`. Not for an attribute whose line breaks must read back
    /// (`attribute(_:)`, which writes them as character references).
    package static func markup(_ text: String) -> String {
        escape(text, replacing: markupReplacements)
    }

    /// `text` with only what XML 1.0 forbids dealt with, as `text(_:)` deals
    /// with it, and nothing escaped: for a writer that tidies a name before it
    /// escapes it.
    package static func cleaned(_ text: String) -> String {
        escape(text, replacing: [:])
    }

    /// `text` made safe for the content of an element an HTML parser reads,
    /// with every UTF-16 length kept: the text the parser makes of it is as
    /// long as `text`, unit for unit, so an offset into `text` is an offset
    /// into the parsed text (the formatted Book content's map, FR78). `&`,
    /// `<`, and `>` are escaped as in `text(_:)`; a carriage return is
    /// written as `&#13;`, since the parser turns a raw one into a line feed
    /// and a carriage return with its line feed into one character; and NUL,
    /// which the parser drops, is written as U+FFFD, one unit for one.
    /// Nothing is left out, so this is not for XML, which forbids what it
    /// keeps.
    package static func lengthKeepingHTML(_ text: String) -> String {
        escape(text, replacing: lengthKeepingReplacements, droppingForbidden: false)
    }

    /// Whether `text` has a character a person can see or hear (one that
    /// does not `showsNothing`), once the characters XML forbids are gone.
    /// A heading or a name with none is nothing to a screen reader, and is
    /// written as if empty.
    package static func hasVisibleText(_ text: String) -> Bool {
        cleaned(text).unicodeScalars.contains { !showsNothing($0) }
    }

    /// Whether `scalar` shows nothing: white space of any width (Unicode's
    /// White_Space), or a format character, which takes no room (a
    /// zero-width space, joiner, or non-joiner, a byte order mark, or a
    /// left-to-right or right-to-left mark).
    package static func showsNothing(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || scalar.properties.generalCategory == .format
    }

    // MARK: Private

    /// What `text(_:)` writes in place of the characters it escapes.
    private static let textReplacements: [Unicode.Scalar: String] = [
        "&": "&amp;",
        "<": "&lt;",
        ">": "&gt;",
    ]

    /// What `markup(_:)` writes in place of the characters it escapes: those
    /// of `text(_:)` and the quote.
    private static let markupReplacements: [Unicode.Scalar: String] = textReplacements.merging([
        "\"": "&quot;",
    ]) { _, new in new }

    /// What `attribute(_:)` writes in place of the characters it escapes:
    /// those of `text(_:)` and the quote and the three white-space scalars.
    private static let attributeReplacements: [Unicode.Scalar: String] = textReplacements.merging([
        "\"": "&quot;",
        "\t": "&#9;",
        "\n": "&#10;",
        "\r": "&#13;",
    ]) { _, new in new }

    /// What `lengthKeepingHTML(_:)` writes in place of the characters it
    /// escapes: those of `text(_:)`, the carriage return, and NUL.
    private static let lengthKeepingReplacements: [Unicode.Scalar: String] = textReplacements.merging([
        "\r": "&#13;",
        "\u{0}": "\u{FFFD}",
    ]) { _, new in new }

    /// Whether XML 1.0 forbids `scalar` in a document: U+0000 to U+0008,
    /// U+000B, U+000C, U+000E to U+001F, U+FFFE, and U+FFFF. (A Swift string
    /// holds no lone surrogate, the only other forbidden values.)
    private static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x08, 0x0B, 0x0C, 0x0E...0x1F, 0xFFFE, 0xFFFF:
            return true
        default:
            return false
        }
    }

    /// `text` with each scalar in `replacements` written as its
    /// replacement, and each forbidden scalar left out, or written as a
    /// space when it is white space (vertical tab and form feed). It walks scalars,
    /// not characters, because one Character can hold "\r\n" whole, and an
    /// emoji must pass through in one piece. With `droppingForbidden` false,
    /// what XML forbids is kept, or replaced, like any other scalar: the one
    /// mode that keeps lengths asks for that.
    private static func escape(
        _ text: String,
        replacing replacements: [Unicode.Scalar: String],
        droppingForbidden: Bool = true
    ) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if droppingForbidden, isForbidden(scalar) {
                // White space XML cannot hold still keeps two words apart.
                if scalar.properties.isWhitespace {
                    result.append(" ")
                }
                continue
            }
            if let replacement = replacements[scalar] {
                // One scalar at a time: `append(contentsOf:)` on a scalar view
                // copies the whole result for each call, so a text of many
                // ampersands took time that grew with the square of its length.
                for part in replacement.unicodeScalars { result.append(part) }
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }
}
