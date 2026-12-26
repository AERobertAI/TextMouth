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
        guard let last = open.indices.last else { return }
        open[last]? += text
    }

    /// Adds `text`, the file's own words, in which a line feed or a tab of the
    /// markup is a space.
    mutating func addWords(_ text: String) {
        add(MarginText.cleaned(String(text.map { $0.isWhitespace ? " " : $0 })))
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
        var code = ""
        var isShowing = false

        /// The field's own name, the first word of its code.
        private var name: String {
            code.split(whereSeparator: \.isWhitespace).first.map { $0.uppercased() } ?? ""
        }
        var isPageNumber: Bool { name == "PAGE" }
        var isHeading: Bool { name == "STYLEREF" }
    }

    /// The fields open, outermost first.
    private var fields: [Field] = []

    /// Whether the words being read are not shown on the page, or are a
    /// heading's.
    var leavesWordsOut: Bool { fields.contains { !$0.isShowing || $0.isHeading } }

    /// Whether the code of the innermost field, and not what it shows, is
    /// being read.
    var isInCode: Bool { fields.last.map { !$0.isShowing } ?? false }

    /// Adds `text` to the innermost field's code (`w:instrText`).
    mutating func addCode(_ text: String) {
        guard let last = fields.indices.last, !fields[last].isShowing else { return }
        fields[last].code += text
    }

    /// A `w:fldSimple` whose code is `code` begins; `end()` ends it.
    /// - Returns: what to write where it stands.
    mutating func beginSimple(code: String?) -> String {
        fields.append(Field(code: code ?? "", isShowing: true))
        return mark(MarginText.pageNumberStart)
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
        fields.append(Field())
    }

    /// The code of the innermost field ends, and what it shows begins.
    /// - Returns: what to write where it stands.
    mutating func show() -> String {
        guard let last = fields.indices.last, !fields[last].isShowing else { return "" }
        fields[last].isShowing = true
        return mark(MarginText.pageNumberStart)
    }

    /// The innermost field ends.
    /// - Returns: what to write where it stands. The page has a number even
    ///   where the file never showed one.
    mutating func end() -> String {
        let start = isInCode ? show() : ""
        defer { _ = fields.popLast() }
        return start + mark(MarginText.pageNumberEnd)
    }

    /// `mark` when the innermost field is the page's number and is shown.
    private func mark(_ mark: String) -> String {
        fields.last?.isPageNumber == true && !leavesWordsOut ? mark : ""
    }
}
