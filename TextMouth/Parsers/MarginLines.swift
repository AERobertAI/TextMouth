import Foundation

// MARK: - The Lines of a Header

/// Gathers the lines of one header or footer from the markup of an office
/// document: its paragraphs, each a line, those of a text box in it before
/// the one they are anchored in.
struct MarginLines {
    /// The lines that have ended, in order.
    private(set) var lines: [String] = []
    /// The paragraphs open, outermost first. A hidden paragraph has no
    /// text, even if its hiding field came after some words.
    private var open: [String?] = []
    /// Cap the input before normalizing and splitting paragraphs. A margin
    /// keeps at most 10 KB of words. Allow room for spaces and markup.
    static let inputLimit = 65_536
    private var bytesLeft = Self.inputLimit

    /// A paragraph begins.
    mutating func beginParagraph() { open.append("") }

    /// Discard the paragraph containing a hidden-paragraph field.
    mutating func hideParagraph() {
        if let last = open.indices.last { open[last] = nil }
    }

    /// The paragraph begun last ends.
    mutating func endParagraph() {
        if let finished = open.popLast(), let line = finished, !line.isEmpty { lines.append(line) }
    }

    /// Adds `text` as it stands to the paragraph open: a tab or a line break
    /// in it parts the words on either side. Outside a paragraph it is markup.
    mutating func add(_ text: String) {
        guard let last = open.indices.last, open[last] != nil, bytesLeft > 0 else { return }
        guard text.utf8.count <= bytesLeft else { bytesLeft = 0; return }
        bytesLeft -= text.utf8.count
        open[last]? += text
    }

    /// Adds `text`, the file's own words, in which a line feed or a tab of the
    /// markup is a space.
    mutating func addWords(_ text: String) {
        guard bytesLeft > 0, !open.isEmpty else { return }
        let words = text.utf8.count <= bytesLeft ? text : String(decoding: text.utf8.prefix(bytesLeft), as: UTF8.self)
        add(MarginText.cleaned(String(words.map { $0.isWhitespace ? " " : $0 })))
    }
}

// MARK: - The Fields of a Header

/// Follows the fields of a header or footer of a Word document, in any of its
/// formats (`w:fldSimple`, `w:fldChar` and `w:instrText`; the field characters
/// of a Word 97-2003 document; `\field` in rich text), to say what the words
/// of each are:
/// - the page's number stands between the marks of `MarginText`;
/// - a heading repeated from the text (`STYLEREF`) is left out: it is another
///   on every page, and the file keeps the one Word happened to show last;
/// - any other (a date, the count of the pages) is read as the file last
///   showed it.
struct WordMarginFields {
    /// A field that is open: what it computes, and whether what it shows,
    /// rather than its own code, is being read.
    private struct Field {
        private var name = ""
        private var readName = false
        var isShowing = false
        var isPageNumber = false
        var isHeading = false

        /// The only interesting part of an instruction is its first word.
        /// It may span several runs. A ninth byte rules out either name.
        mutating func addCode(_ text: String) {
            guard !readName else { return }
            for scalar in text.unicodeScalars {
                if scalar.properties.isWhitespace || scalar == "\\" {
                    if !name.isEmpty { readName = true; return }
                } else {
                    name.unicodeScalars.append(scalar)
                    if name.utf8.count > 8 { readName = true; return }
                }
            }
        }

        /// Classify it once, whatever the number of words it shows.
        mutating func show() {
            let field = name.uppercased()
            isPageNumber = field == "PAGE"
            isHeading = field == "STYLEREF"
            isShowing = true
        }
    }

    /// The fields open, outermost first.
    private var fields: [Field] = []
    /// How many open instructions or repeated headings hide their contents.
    /// Field controls in adjacent runs can nest far deeper than the XML.
    private var hiding = 0
    private var skippedDepth = 0
    private static let maximumDepth = 256

    /// Whether the words being read are not shown on the page, or are a
    /// heading's.
    var leavesWordsOut: Bool { hiding > 0 || skippedDepth > 0 }

    /// Whether the code of the innermost field, and not what it shows, is
    /// being read.
    var isInCode: Bool { skippedDepth == 0 && fields.last?.isShowing == false }

    /// Adds `text` to the innermost field's code (`w:instrText`).
    mutating func addCode(_ text: String) {
        guard isInCode, let last = fields.indices.last else { return }
        fields[last].addCode(text)
    }

    /// A `w:fldSimple` whose code is `code` begins; `end()` ends it.
    /// - Returns: what to write where it stands.
    mutating func beginSimple(code: String?) -> String {
        begin()
        if let code { addCode(code) }
        return show()
    }

    /// A `w:fldChar` of the type `type`.
    /// - Returns: what to write where it stands.
    mutating func character(type: String?) -> String {
        switch type {
        case "begin":
            begin()
            return ""
        case "separate":
            return show()
        case "end":
            return end()
        default:
            return ""
        }
    }

    /// A field begins, its code first.
    mutating func begin() {
        guard fields.count < Self.maximumDepth else { skippedDepth += 1; return }
        fields.append(Field())
        hiding += 1
    }

    /// The code of the innermost field ends, and what it shows begins.
    /// - Returns: what to write where it stands.
    mutating func show() -> String {
        guard isInCode, let last = fields.indices.last else { return "" }
        fields[last].show()
        if !fields[last].isHeading { hiding -= 1 }
        return mark(MarginText.pageNumberStart)
    }

    /// The innermost field ends.
    /// - Returns: what to write where it stands. The page has a number even
    ///   where the file never showed one.
    mutating func end() -> String {
        guard skippedDepth == 0 else { skippedDepth -= 1; return "" }
        let start = isInCode ? show() : ""
        let finish = mark(MarginText.pageNumberEnd)
        if fields.popLast()?.isHeading == true { hiding -= 1 }
        return start + finish
    }

    /// `mark` when the innermost field is the page's number and is shown.
    private func mark(_ mark: String) -> String {
        fields.last?.isPageNumber == true && !leavesWordsOut ? mark : ""
    }
}
