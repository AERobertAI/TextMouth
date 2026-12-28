import Foundation

/// Writes text into Markdown as literal characters: the cache reader
/// (cmark, which parses CommonMark with GitHub tables, strikethrough,
/// and task lists, plus smart punctuation) reads the result back as exactly
/// the input's characters, in order. Both Markdown writers whose output the
/// cache reader parses use it: `PlainTextParser.markdown(text:)` and
/// `HTMLToMarkdownConverter`.
///
/// Every ASCII punctuation character is backslash-escaped, the one form
/// CommonMark reads literally anywhere in a paragraph or heading. That
/// disarms emphasis, code spans, links, images, autolinks, raw HTML and its
/// comments, entity references, strikethrough, tables, inline attributes,
/// block markers at the start of a line, and the smart quotes, dashes, and
/// ellipses the reader would otherwise substitute. Escapes apply per Unicode
/// scalar, because a quote followed by a combining mark is one Swift
/// `Character` but still a quote to the parser. U+FEFF is written as a
/// character reference: the parser drops it as a byte-order mark when it
/// begins the document.
///
/// Whitespace remains the caller's concern. Markdown strips spaces and tabs
/// at the ends of a line and treats a line break as structure, so callers
/// escape single lines already trimmed of surrounding whitespace.
package enum MarkdownLiteral {

    /// The text with every character Markdown could interpret made literal.
    ///
    /// Written a UTF-8 byte at a time, which the scalars it escapes allow
    /// (PERF23: one scalar at a time took six times as long). Every
    /// escaped scalar is ASCII, a single byte that UTF-8 never uses inside
    /// another scalar's bytes, and U+FEFF is the only scalar whose bytes are
    /// EF BB BF, since EF can only begin a scalar. Every other byte is
    /// copied, so each other scalar is copied whole.
    package static func escaped(_ text: String) -> String {
        var source = text
        return source.withUTF8 { bytes in
            var output: [UInt8] = []
            output.reserveCapacity(bytes.count + bytes.count / 8)
            var index = 0
            while index < bytes.count {
                let byte = bytes[index]
                if isASCIIPunctuation(Unicode.Scalar(byte)) {
                    output.append(UInt8(ascii: "\\"))
                    output.append(byte)
                    index += 1
                } else if byte == byteOrderMark[0], bytes[index...].starts(with: byteOrderMark) {
                    output.append(contentsOf: byteOrderMarkReference)
                    index += byteOrderMark.count
                } else {
                    output.append(byte)
                    index += 1
                }
            }
            return String(decoding: output, as: UTF8.self)
        }
    }

    // MARK: Addresses

    /// A link or image destination for the text cache. Import collapses
    /// whitespace in the source address as it does in the surrounding text.
    package static func destination(_ url: String) -> String {
        exactDestination(HTMLReadingText.collapsingWhitespace(url).trimmingCharacters(in: .whitespaces))
    }

    /// The address of a link in angle brackets, including its spaces and
    /// parentheses. Export already has the address as the parser read it.
    /// Escape a delimiter even when a combining mark belongs to it, and
    /// protect a literal character reference from being decoded again.
    package static func exactDestination(_ address: String) -> String {
        let scalars = Array(address.unicodeScalars)
        var escaped = String.UnicodeScalarView()
        for index in scalars.indices {
            let scalar = scalars[index]
            // A reference can have put a line break in an address, but
            // the Markdown destination itself must fit on one line.
            if scalar == "\r" || scalar == "\n" {
                escaped.append(contentsOf: "&#\(scalar.value);".unicodeScalars)
                continue
            }
            // cmark decodes character references before removing backslashes
            // from addresses. A backslash here would still let it read ©.
            if scalar == "&", startsCharacterReferenceBody(scalars, after: index, inAddress: true) {
                escaped.append(contentsOf: "&amp;".unicodeScalars)
                continue
            }
            if scalar == "<" || scalar == ">" || scalar == "\\" {
                escaped.append("\\")
            }
            escaped.append(scalar)
        }
        return "<" + String(escaped) + ">"
    }

    // MARK: Minimal Escaping (for the exported Markdown)

    /// One piece of one line of text, escaped for a Markdown reader to read it
    /// back as exactly its characters, wherever in a line it stands, with only
    /// the backslashes that needs: the form of the Markdown an export writes
    /// (`MarkdownExportWriter`), which people and other programs read, where
    /// `escaped` (content.md's form, for TextMouth's own cache) escapes every
    /// ASCII punctuation character. The reader meant is CommonMark with
    /// GitHub's tables, strikethrough, and task lists. `text` has no line
    /// feed: the caller splits lines, and applies `guardingLineStart(_:)` to
    /// each line it writes.
    ///
    /// Backslash-escaped, by these rules:
    /// - always: `` ` ``, `*`, `[`, `]`, `|`, `~`, and `<` (raw HTML, comments,
    ///   and autolinks: an email address's autolink can begin with a digit or
    ///   with most of the ASCII punctuation, as in `<12345@example.com>` and
    ///   `<+44@x.co>`, so no character after the `<` makes it safe to leave);
    /// - `_`, unless the characters on both sides of it in the piece are
    ///   letters, digits, or marks (`isFlankingSafe`): an underscore inside a
    ///   word never makes emphasis;
    /// - `\`, when the next character in the piece is ASCII punctuation, or
    ///   it ends the piece;
    /// - `&`, when what follows it is a character reference's body: `#` and
    ///   one to seven digits and `;`, `#x` or `#X` and one to six hex digits
    ///   and `;`, or an ASCII letter, then ASCII letters or digits, and `;`
    ///   ("AT&T" and "Q&A" stay as they are, "&amp;" becomes "\&amp;");
    /// - `#`, when it is the first `#` of a run of `#` that ends the piece
    ///   (with only spaces or tabs after it) and has a space or tab, or
    ///   nothing, before it: an ATX heading's closing sequence ("Issue #"
    ///   becomes "Issue \#"; "C#" and "#378" stay);
    /// - with `smartPunctuation`, for a reader that substitutes curly quotes,
    ///   dashes, and ellipses (TextMouth's own): also `"` and `'` always, and
    ///   `-` or `.` when the character before or after it in the piece is the
    ///   same character (a lone hyphen or period, and a line's last period,
    ///   are never changed, so "Done." stays). A piece is a whole line or a
    ///   stretch between emphasis delimiters, which `MarkdownEmphasis` keeps
    ///   dashes and dots out of, so a run of them is never split across
    ///   pieces.
    ///
    /// U+FEFF is written as a character reference, as `escaped` writes it.
    /// Nothing else is escaped: never `,` `.` `:` `;` `?` `!` `(` `)` `/` `%`
    /// `$` `@` `^` `{` `}` `=` `+` `-` `>` `'` or `"` mid-line, quotes and
    /// dashes aside under `smartPunctuation`. Escapes apply per Unicode
    /// scalar, as in `escaped`.
    package static func minimallyEscaped(_ text: String, smartPunctuation: Bool = false) -> String {
        let scalars = Array(text.unicodeScalars)
        var result = String.UnicodeScalarView()
        for index in scalars.indices {
            let scalar = scalars[index]
            // The parser drops U+FEFF as a byte-order mark at a document's
            // start, so it is written as a reference, as `escaped` does.
            if scalar == "\u{FEFF}" {
                result.append(contentsOf: "&#xFEFF;".unicodeScalars)
                continue
            }
            if needsEscape(at: index, in: scalars, smartPunctuation: smartPunctuation) {
                result.append("\\")
            }
            result.append(scalar)
        }
        return String(result)
    }

    /// Whether the scalar at `index` of `scalars`, one piece of a line, needs
    /// a backslash before it (`minimallyEscaped(_:smartPunctuation:)` gives
    /// the rules).
    private static func needsEscape(at index: Int, in scalars: [Unicode.Scalar], smartPunctuation: Bool) -> Bool {
        let scalar = scalars[index]
        let previous = index > 0 ? scalars[index - 1] : nil
        let next = index + 1 < scalars.count ? scalars[index + 1] : nil
        switch scalar {
        case "`", "*", "[", "]", "|", "~", "<":
            return true
        case "_":
            // Inside a word (a letter, digit, or mark on both sides) it
            // never makes emphasis.
            guard let previous, let next else { return true }
            return !(isFlankingSafe(previous) && isFlankingSafe(next))
        case "\\":
            guard let next else { return true }
            return isASCIIPunctuation(next)
        case "&":
            return startsCharacterReferenceBody(scalars, after: index)
        case "#":
            return isStartOfClosingHashRun(at: index, in: scalars)
        case "\"", "'":
            return smartPunctuation
        case "-", ".":
            return smartPunctuation && (previous == scalar || next == scalar)
        default:
            return false
        }
    }

    /// Whether the scalars after the `&` at `index` are the body of a
    /// character reference: `#` and one to seven digits and `;`, `#x` or
    /// `#X` and one to six hex digits and `;`, or an ASCII letter, then
    /// ASCII letters or digits, and `;`. In an address cmark's URL decoder
    /// accepts up to eight digits in either base.
    private static func startsCharacterReferenceBody(
        _ scalars: [Unicode.Scalar], after index: Int, inAddress: Bool = false
    ) -> Bool {
        var position = index + 1
        guard position < scalars.count else { return false }
        /// The number of scalars from `position` on that satisfy `matches`.
        func run(of matches: (Unicode.Scalar) -> Bool) -> Int {
            var length = 0
            while position + length < scalars.count, matches(scalars[position + length]) { length += 1 }
            return length
        }
        let length: Int
        let allowed: ClosedRange<Int>
        if scalars[position] == "#" {
            position += 1
            if position < scalars.count, scalars[position] == "x" || scalars[position] == "X" {
                position += 1
                allowed = 1...(inAddress ? 8 : 6)
                length = run { $0.properties.isASCIIHexDigit }
            } else {
                allowed = 1...(inAddress ? 8 : 7)
                length = run { ("0"..."9").contains($0) }
            }
        } else if isASCIILetter(scalars[position]) {
            allowed = 1...Int.max
            length = run { isASCIILetter($0) || ("0"..."9").contains($0) }
        } else {
            return false
        }
        let end = position + length
        return allowed.contains(length) && end < scalars.count && scalars[end] == ";"
    }

    /// Whether the `#` at `index` is the first of a run of `#` that ends the
    /// piece (only spaces or tabs after it) and has a space or tab, or
    /// nothing, before it: what an ATX heading reads as its closing sequence.
    private static func isStartOfClosingHashRun(at index: Int, in scalars: [Unicode.Scalar]) -> Bool {
        if index > 0, scalars[index - 1] != " ", scalars[index - 1] != "\t" { return false }
        var position = index
        while position < scalars.count, scalars[position] == "#" { position += 1 }
        return scalars[position...].allSatisfy { $0 == " " || $0 == "\t" }
    }

    /// Whether `scalar` is an ASCII letter.
    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar)
    }

    /// `line`, a line already written (from pieces `minimallyEscaped` wrote,
    /// and emphasis or link syntax), with the one backslash its start needs
    /// so that it cannot begin a block:
    /// - before a leading run of one to six `#` followed by a space, a tab,
    ///   or the end (an ATX heading);
    /// - before a leading `-` or `+` followed by a space, a tab, or the end
    ///   (a bullet);
    /// - before a leading `-` or `=` when the whole line is that character
    ///   with spaces or tabs (a thematic break or a setext underline);
    /// - before the first character of a table's delimiter row of one column
    ///   (`delimiterRowStart(of:)`): one or more `-` with a `:` before them,
    ///   after them, or both, as in `:-`, `-:`, and `:-:`. GitHub's tables
    ///   need no pipe in such a row, so after a hard break it would turn the
    ///   line before it into a table's header;
    /// - before a leading `>` (a quote);
    /// - before the `.` or `)` that follows one to nine leading digits when a
    ///   space, a tab, or the end comes after it (a numbered item): "2019.
    ///   That" becomes "2019\. That", and "1.5 million" stays.
    ///
    /// A line that begins with spaces is the caller's concern, as for
    /// `escaped`.
    package static func guardingLineStart(_ line: String) -> String {
        var scalars = Array(line.unicodeScalars)
        guard let position = lineGuard(in: scalars) else { return line }
        scalars.insert("\\", at: position)
        return String(String.UnicodeScalarView(scalars))
    }

    /// The backslash to add when writing a line, or to keep when Edit
    /// Text shortens one already written.
    private static func lineGuard(in scalars: [Unicode.Scalar]) -> Int? {
        guard let first = scalars.first else { return nil }
        /// Whether the scalar at `position` is a space or a tab, or none is left.
        func isBlankOrEnd(_ position: Int) -> Bool {
            position >= scalars.count || scalars[position] == " " || scalars[position] == "\t"
        }
        // A delimiter row, whatever its start (a hyphen, a colon, or a blank
        // the table scanner counts), before the starts below are looked at.
        if let start = delimiterRowStart(of: scalars) { return start }
        switch first {
        case "#":
            let run = scalars.prefix { $0 == "#" }.count
            return run <= 6 && isBlankOrEnd(run) ? 0 : nil
        case "-", "+", "=":
            // A bullet is `-` or `+` and a blank; an underline or thematic
            // break is a line of `-` or of `=` and blanks.
            let isBullet = first != "=" && isBlankOrEnd(1)
            let isUnderline = first != "+" && scalars.allSatisfy { $0 == first || $0 == " " || $0 == "\t" }
            return isBullet || isUnderline ? 0 : nil
        case ">":
            return 0
        case "0"..."9":
            let digits = scalars.prefix { ("0"..."9").contains($0) }.count
            let delimiter = digits < scalars.count ? scalars[digits] : nil
            let isNumberedItem = digits <= 9 && (delimiter == "." || delimiter == ")") && isBlankOrEnd(digits + 1)
            return isNumberedItem ? digits : nil
        default:
            return nil
        }
    }

    /// The position of the first scalar of `scalars`, a line, that is not a
    /// blank, when the line is a table's delimiter row of one column; nil
    /// when it is not. Such a row is blanks, an optional `:`, one or more
    /// `-`, an optional `:`, and blanks: the form GitHub's table scanner
    /// (cmark-gfm's) reads without a pipe. Beneath a line of the same
    /// paragraph, as a hard break puts one, it makes that line the header of a
    /// table. A blank to the scanner is a space, a tab, a vertical tab, or a
    /// form feed, so a row of hyphens with no colon is a delimiter row too
    /// when one of the last two stands beside it, which the thematic break
    /// and the setext underline that guard the same hyphens do not allow.
    /// A row of more than one column holds a pipe, which a written line never
    /// holds unescaped.
    private static func delimiterRowStart(of scalars: [Unicode.Scalar]) -> Int? {
        /// Whether `scalar` is a blank to the table scanner.
        func isBlank(_ scalar: Unicode.Scalar) -> Bool {
            scalar == " " || scalar == "\t" || scalar == "\u{0B}" || scalar == "\u{0C}"
        }
        guard let start = scalars.firstIndex(where: { !isBlank($0) }) else { return nil }
        var position = start
        if scalars[position] == ":" { position += 1 }
        let hyphens = scalars[position...].prefix { $0 == "-" }.count
        guard hyphens > 0 else { return nil }
        position += hyphens
        if position < scalars.count, scalars[position] == ":" { position += 1 }
        return scalars[position...].allSatisfy(isBlank) ? start : nil
    }

    /// U+FEFF in UTF-8.
    private static let byteOrderMark = Array("\u{FEFF}".utf8)

    /// The character reference written for U+FEFF, in UTF-8.
    private static let byteOrderMarkReference = Array("&#xFEFF;".utf8)

    /// CommonMark's escapable characters: U+0021–U+002F, U+003A–U+0040,
    /// U+005B–U+0060, and U+007B–U+007E. A backslash before any other
    /// character is itself literal text, so nothing else may be escaped.
    package static func isASCIIPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x21...0x2F, 0x3A...0x40, 0x5B...0x60, 0x7B...0x7E:
            return true
        default:
            return false
        }
    }

    /// Letters, digits, and marks. CommonMark counts none of them as
    /// whitespace or punctuation, so an emphasis delimiter beside one is
    /// flanking on that side whatever stands on its other side. Both
    /// writers of emphasis keep their delimiters beside such characters:
    /// `HTMLToMarkdownConverter` and `MarkdownEmphasis`.
    package static func isFlankingSafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber,
             .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }
}

// MARK: - Existing Markdown in Edit Text (V06)

extension MarkdownLiteral {
    /// Edit Text starts with Markdown, possibly already edited by hand.
    /// Only take backslashes away. Escaping the whole text again would
    /// turn its real headings, links, tables and hard breaks into prose.
    /// A change anywhere that affects the reading rules out the whole copy.
    package static func forEditing(
        _ markdown: String, tables: TableReading? = nil, onDifference: (String) -> Void
    ) -> String {
        guard let shorter = removingExtraEscapes(in: markdown) else { return markdown }
        if let reason = difference(markdown, shorter, tables: tables) {
            onDifference(reason)
            return markdown
        }
        return shorter
    }

    /// A line's literal characters and the positions of just the escapes
    /// that were there. Reuse the buffers from one line to the next.
    private struct Piece {
        var scalars: [Unicode.Scalar] = []
        var escapes: [(position: Int, byte: Int)] = []

        /// Decide with the same neighbors as `minimallyEscaped`, so that
        /// `\&amp\;` keeps its first escape, and consecutive escaped dots
        /// still count as a run. Leave literal backslashes as written.
        mutating func shorten(_ bytes: ArraySlice<UInt8>, removing: (Int) -> Void) {
            guard bytes.contains(UInt8(ascii: "\\")) else { return }
            scalars.removeAll(keepingCapacity: true)
            escapes.removeAll(keepingCapacity: true)
            var byte = bytes.startIndex
            var slash = false
            for scalar in String(decoding: bytes, as: UTF8.self).unicodeScalars {
                if slash {
                    if MarkdownLiteral.isASCIIPunctuation(scalar) {
                        if scalar != "\\" { escapes.append((scalars.count, byte - 1)) }
                    } else {
                        scalars.append("\\")
                    }
                    slash = false
                } else if scalar == "\\" {
                    slash = true
                    byte += 1
                    continue
                }
                scalars.append(scalar)
                byte += scalar.utf8.count
            }
            if slash { scalars.append("\\") }
            let guardAt = MarkdownLiteral.lineGuard(in: scalars)
            for (position, byte) in escapes where position != guardAt {
                // Next to real brackets a literal !, ^, ( or : could
                // introduce a picture, an attribute, a note or a link.
                let scalar = scalars[position]
                if (scalar == "!" || scalar == "^"), byte + 2 < bytes.endIndex,
                   bytes[byte + 2] == UInt8(ascii: "[") { continue }
                if byte > bytes.startIndex {
                    let previous = bytes[byte - 1]
                    if (scalar == "(" || scalar == ":"), previous == UInt8(ascii: "]") { continue }
                    if scalar == "^", previous == UInt8(ascii: "[") { continue }
                }
                if !MarkdownLiteral.needsEscape(at: position, in: scalars, smartPunctuation: true) {
                    removing(byte)
                }
            }
        }
    }

    /// Skip a footnote name after `[^` or a destination or attribute
    /// after `](`. Backticks and angle brackets within a name must not
    /// split it into prose. A missing end holds at most one line.
    private static func endOfReference(at start: Int, in bytes: [UInt8]) -> Int {
        let note = bytes[start] == UInt8(ascii: "[")
        var index = start + 2
        var depth = 1
        var closingQuote: UInt8?
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            switch byte {
            case UInt8(ascii: "\\"):
                if index < bytes.count, isASCIIPunctuation(Unicode.Scalar(bytes[index])) { index += 1 }
            case UInt8(ascii: "\n"), UInt8(ascii: "\r"):
                return index
            case _ where closingQuote != nil:
                if byte == closingQuote { closingQuote = nil }
            case Ascii.singleQuote, Ascii.doubleQuote, Ascii.lessThan:
                // A quoted title, attribute or angle-bracketed address
                // can contain a closing parenthesis. A quote in the
                // middle of an unquoted address is part of the address.
                let previous = bytes[index - 2]
                if !note, index == start + 3 || Ascii.isSpaceOrTab(previous) || previous == UInt8(ascii: ":") {
                    closingQuote = byte == Ascii.lessThan ? Ascii.greaterThan : byte
                }
            case UInt8(ascii: "]") where note:
                // Let the caller see a possible destination at this ].
                return index - 1
            case UInt8(ascii: "(") where !note:
                depth += 1
            case UInt8(ascii: ")") where !note:
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
        }
        return index
    }

    /// Copy untouched ranges straight from the original UTF-8. Code has
    /// literal backslashes. Comments hold chapter names, pages, times and
    /// other marks. Don't try to shorten either as prose.
    static func removingExtraEscapes(in markdown: String) -> String? {
        let slash = UInt8(ascii: "\\")
        let lineFeed = UInt8(ascii: "\n")
        let carriageReturn = UInt8(ascii: "\r")
        let openBracket = UInt8(ascii: "[")
        let closeBracket = UInt8(ascii: "]")
        guard markdown.utf8.contains(slash) else { return nil }
        let bytes = Array(markdown.utf8)
        var markup = MarkupScanner(bytes: bytes)
        var result: [UInt8] = []
        var copied = 0
        var piece = Piece()
        // The parser can still drop an initial U+FEFF at the start of
        // the document. Guard a list number just after it as a line start.
        let beginning = bytes.starts(with: byteOrderMark) ? byteOrderMark.count : 0
        var index = beginning
        while index < bytes.count {
            if index == beginning || bytes[index - 1] == lineFeed {
                if let end = PictureMarkdown.endOfFencedBlock(startingAtLine: index, in: bytes) {
                    index = end
                    continue
                }
                // Four spaces or a tab can begin an indented code block.
                let indent = bytes[index...].prefix(4).prefix(while: Ascii.isSpaceOrTab)
                if indent.count == 4 || indent.contains(UInt8(ascii: "\t")) {
                    index = PictureMarkdown.endOfLine(from: index, in: bytes)
                    continue
                }
                index += indent.count
            }
            let start = index
            while index < bytes.count {
                let byte = bytes[index]
                if byte == slash, index + 1 < bytes.count, isASCIIPunctuation(Unicode.Scalar(bytes[index + 1])) {
                    index += 2
                } else if byte == lineFeed || byte == carriageReturn || byte == Ascii.backtick || byte == Ascii.lessThan {
                    break
                } else if byte == closeBracket, index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "(") {
                    break
                } else if byte == openBracket, index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "^") {
                    break
                } else {
                    index += 1
                }
            }
            // A footnote starts a new piece. Let a preceding \! or \^
            // still see its bracket so it can't introduce other markup.
            let end = index < bytes.count && bytes[index] == openBracket ? index + 1 : index
            piece.shorten(bytes[start..<end]) { offset in
                if result.isEmpty { result.reserveCapacity(bytes.count) }
                result.append(contentsOf: bytes[copied..<offset])
                copied = offset + 1
            }
            guard index < bytes.count else { break }
            switch bytes[index] {
            case openBracket, closeBracket:
                index = endOfReference(at: index, in: bytes)
            case Ascii.backtick:
                index = PictureMarkdown.endOfCodeSpan(openingAt: index, in: bytes)
            case Ascii.lessThan:
                index = markup.pastMarkdownMarkup(at: index)
            default:
                index += 1
            }
        }
        guard copied != 0 else { return nil }
        result.append(contentsOf: bytes[copied...])
        return String(decoding: result, as: UTF8.self)
    }

    /// Compare one chapter at a time with the reader's own walk. The text
    /// is byte-exact, including spaces, combining marks and line ends, so
    /// every UTF-16 place, note and timed word still addresses the same text.
    /// The structure also checks the destinations and spans a plain reading
    /// would miss. No word counts, indexes or place moves are needed.
    static func difference(_ original: String, _ shorter: String, tables: TableReading?) -> String? {
        let original = ContentMarkdown.restoringTableMarker(in: original, tables: tables)
        let shorter = ContentMarkdown.restoringTableMarker(in: shorter, tables: tables)
        let reading = ContentMarkdown.TableLines(of: original)
        guard reading == ContentMarkdown.TableLines(of: shorter) else { return "tables" }
        let left = ContentMarkdown.splitChapters(original)
        let right = ContentMarkdown.splitChapters(shorter)
        guard left.count == right.count else { return "chapters" }
        /// A book without chapter markers has one chapter.
        func compare(_ before: String, _ after: String) -> String? {
            guard !before.utf8.elementsEqual(after.utf8) else { return nil }
            do {
                let a = try MarkdownDocParser.parseChapterWithStructure(
                    markdown: before, includeNavigationHeadings: true, tables: reading
                )
                let b = try MarkdownDocParser.parseChapterWithStructure(
                    markdown: after, includeNavigationHeadings: true, tables: reading
                )
                if a.chapter.headings != b.chapter.headings { return "headings" }
                if a.chapter.pages != b.chapter.pages { return "pages" }
                if a.chapter.pictures != b.chapter.pictures { return "pictures" }
                if a.chapter.columnNames != b.chapter.columnNames { return "tables" }
                if !a.chapter.text.utf8.elementsEqual(b.chapter.text.utf8) { return "reading text" } // l10n: no (debug log category)
                if a.structure != b.structure {
                    // The same words can point elsewhere, or be in a
                    // different cell. Name the kind of change in the log.
                    for (left, right) in zip(a.structure.events, b.structure.events) where left != right {
                        for event in [left, right] {
                            switch event {
                            case .open(.link): return "links"
                            case .open(.image): return "pictures"
                            case .open(.table), .open(.tableRow), .open(.tableCell): return "tables"
                            default: break
                            }
                        }
                    }
                    return "formatting"
                }
                return nil
            } catch {
                return "unreadable chapter" // l10n: no (debug log category)
            }
        }
        if left.isEmpty { return compare(original, shorter) }
        for (a, b) in zip(left, right) {
            guard a.title.utf8.elementsEqual(b.title.utf8) else { return "chapter titles" } // l10n: no (debug log category)
            if let reason = compare(a.content, b.content) { return reason }
        }
        return nil
    }
}
