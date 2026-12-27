import Foundation

// MARK: - Escaping Text for XML (FMT18)

/// The XML writers share the same rules for character references. Readers
/// building HTML on the way to Markdown can keep characters XML forbids.
package enum XMLEscaping {
    /// `text` made safe for the content of an element: `&` as `&amp;`, `<`
    /// as `&lt;`, and `>` as `&gt;`, and every character XML 1.0 forbids
    /// left out, but for vertical tab and form feed, which are white space
    /// and are each written as a space, so the words they kept apart stay
    /// apart ("page", a form feed, "Start" is "page Start"). Line feeds,
    /// tabs, and carriage returns are kept as they are.
    package static func text(_ text: String) -> String {
        escape(text, as: .text)
    }

    /// `text` made safe for the value of an attribute written in double
    /// quotes: what `text(_:)` does, `"` as `&quot;`, and tab, line feed,
    /// and carriage return as `&#9;`, `&#10;`, and `&#13;` (a parser would
    /// otherwise read each of them as a space).
    package static func attribute(_ text: String) -> String {
        escape(text, as: .attribute)
    }

    /// `text` made safe for markup that is read by an HTML or an XML parser,
    /// in element content or in a double-quoted attribute, where a tab or a
    /// line break may stay as it is: what `text(_:)` does, and `"` as
    /// `&quot;`. Not for an attribute whose line breaks must read back
    /// (`attribute(_:)`, which writes them as character references).
    package static func markup(_ text: String) -> String {
        escape(text, as: .markup)
    }

    /// `text` with only what XML 1.0 forbids dealt with, as `text(_:)` deals
    /// with it, and nothing escaped: for a writer that tidies a name before it
    /// escapes it.
    package static func cleaned(_ text: String) -> String {
        escape(text, as: .cleaned)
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
        escape(text, as: .lengthKeepingHTML)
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

    /// PEF metadata and pronunciation lexicons omit even forbidden white
    /// space. The lexicon also escapes both kinds of quote in every field.
    package static func omittingForbidden(_ text: String, escapingQuotes: Bool) -> String {
        escape(text, as: escapingQuotes ? .bothQuotes : .text, preservingWordBreaks: false)
    }

    /// Plain text on its way to an HTML parser. Keep controls as supplied
    /// and escape double quotes only for text that can go into an attribute.
    @inlinable
    package static func html(_ text: some StringProtocol, escapingQuotes: Bool) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            appendHTML(scalar, to: &result, escapingQuotes: escapingQuotes)
        }
        return result
    }

    /// The common references, also for readers interleaving tags and text
    /// one scalar at a time. Appending to the String keeps long runs of
    /// ampersands linear even when each expands to several scalars.
    @inlinable
    package static func appendHTML(_ scalar: Unicode.Scalar, to result: inout String, escapingQuotes: Bool) {
        switch scalar {
        case "&": result += "&amp;"
        case "<": result += "&lt;"
        case ">": result += "&gt;"
        case "\"" where escapingQuotes: result += "&quot;"
        default: result.unicodeScalars.append(scalar)
        }
    }

    /// XML allows these four bytes between tokens. HTML also allows form feed.
    @inlinable
    package static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    /// The same test on decoded text, without narrowing a non-ASCII scalar.
    @inlinable
    package static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && isWhitespace(UInt8(scalar.value))
    }

    /// Whether XML 1.0 forbids `scalar` in a document: U+0000 to U+0008,
    /// U+000B, U+000C, U+000E to U+001F, U+FFFE, and U+FFFF. (A Swift string
    /// holds no lone surrogate, the only other forbidden values.)
    @inlinable
    package static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value < 0x20 && !isWhitespace(scalar)) || scalar.value == 0xFFFE || scalar.value == 0xFFFF
    }

    // MARK: Private

    /// The context determines the extra references a writer needs.
    private enum Form {
        case text, markup, bothQuotes, attribute, cleaned, lengthKeepingHTML
    }

    /// Walk scalars so a CR LF pair is two references in an attribute
    /// and a combining accent never hides a markup character.
    private static func escape(_ text: String, as form: Form, preservingWordBreaks: Bool = true) -> String {
        let quotes = form == .markup || form == .attribute || form == .bothQuotes
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            if form != .lengthKeepingHTML, isForbidden(scalar) {
                if preservingWordBreaks, scalar.properties.isWhitespace { result += " " }
                continue
            }
            switch scalar {
            case "\t" where form == .attribute: result += "&#9;"
            case "\n" where form == .attribute: result += "&#10;"
            case "\r" where form == .attribute || form == .lengthKeepingHTML: result += "&#13;"
            case "\u{0}" where form == .lengthKeepingHTML: result += "\u{FFFD}"
            case "'" where form == .bothQuotes: result += "&apos;"
            case _ where form == .cleaned: result.unicodeScalars.append(scalar)
            default: appendHTML(scalar, to: &result, escapingQuotes: quotes)
            }
        }
        return result
    }
}
