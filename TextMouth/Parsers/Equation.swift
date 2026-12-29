import Foundation
import TextMouthBase

/// The slide and OpenDocument readers pass ordinary strings through lists,
/// tables and headings before the rich text writer escapes them. Keep the
/// whole formula there, so copies count in full against their byte budgets.
package struct OfficeEquations: Equatable, Sendable {
    /// XML 1.0 never supplies a unit separator in the source text.
    private static let separator: Character = "\u{1F}"
    private var formulas: [String: Equation] = [:]

    /// Other rich text documents have no generated mathematics.
    package init() {}

    /// Register only markup built from a tree by this import. The key
    /// survives the Office readers' space and soft-hyphen normalization.
    mutating func mark(_ equation: Equation) -> String {
        let key = Data(equation.mathML.utf8).base64EncodedString()
        formulas[key] = equation
        return "\(Self.separator)\(key)\(Self.separator)"
    }

    /// Escape everything except a complete, registered formula, even if
    /// a damaged document supplied the same separator. Repeated column
    /// labels are plain text, so they take only the equation's words.
    func expanded(_ text: String, asHTML: Bool) -> String {
        // All other words obey the destination's usual escaping rules.
        func literal(_ words: String) -> String { asHTML ? XMLEscaping.text(words) : words }
        guard !formulas.isEmpty, text.contains(Self.separator) else { return literal(text) }
        var result = ""
        let parts = text.split(separator: Self.separator, omittingEmptySubsequences: false)
        for (index, piece) in parts.enumerated() {
            let words = String(piece)
            if index % 2 == 1, index + 1 < parts.count, let equation = formulas[words] {
                result += asHTML ? equation.mathML : equation.reading
            } else { result += literal(words) }
        }
        return result
    }
}

/// One presentation tree, folded from the leaves up. Each finished subtree
/// has both its linear reading and its safe Presentation MathML. Only the
/// constructors here choose tag names. Neither a book nor an edited marker
/// can supply markup, styles, URLs or event handlers to the web view.
package struct Equation: Equatable, Sendable {
    package let reading: String
    let content: String
    /// What the parent needs to know before adjoining another term.
    /// Do not guess this from the parentheses or the serialized markup.
    enum Form { case atom, expression, fraction, script, limits }
    var form: Form = .atom

    /// The root of the equation, including the fallback for a text reader.
    package var mathML: String {
        "<math xmlns=\"http://www.w3.org/1998/Math/MathML\" alttext=\"\(XMLEscaping.attribute(reading))\">\(content)</math>"
    }

    /// The comment follows its words, so it cannot start an HTML block.
    /// Base64 has neither a comment end, a table bar nor a line break.
    static let markerPrefix = "<!-- math: "
    var marker: String { Self.markerPrefix + Data(mathML.utf8).base64EncodedString() + MarkdownPageMarker.suffix }
    var markdown: String { MarkdownLiteral.escaped(reading) + marker }

    /// XHTML and DTBook can bind a prefix to the MathML namespace.
    static func isMath(_ tag: String) -> Bool { tag == "math" || tag.hasSuffix(":math") }

    /// MathML Core gives only the case-insensitive value "block" its
    /// own line. A missing or unrecognized value means inline.
    static func isBlock(_ display: String?) -> Bool { display?.lowercased() == "block" }

    /// A token. The tag is a constant of this reader, never the source's name.
    static func token(_ text: String, _ tag: String = "mo") -> Self {
        let line = tag == "mo" ? invisible[text] ?? text : text
        // A single token can still contain a signed number or several
        // terms. A power of −3 must read (−3)² however the author split it.
        let compound = line.contains(where: \.isWhitespace)
            || (line.count > 1 && line.contains { operators.contains($0) || $0 == "/" })
        return Self(reading: line, content: "<\(tag)>\(XMLEscaping.text(text))</\(tag)>",
                    form: compound ? .expression : .atom)
    }

    /// MathML's invisible application, times, comma and plus operators.
    /// Keep the real signs in MathML. Give each a print equivalent.
    private static let invisible = ["\u{2061}": " ", "\u{2062}": "×", "\u{2063}": ",", "\u{2064}": "+"]

    /// A Word run can be a single identifier, several terms, or half a
    /// number. Split at signs so that "i=1" and three MathML tokens agree.
    static func tokens(_ text: String) -> [Self] {
        var parts: [Self] = []
        var word = ""
        // A decimal point and an apostrophe stay with their number or symbol.
        func finishWord() {
            guard !word.isEmpty else { return }
            let kind = word.first?.isNumber == true ? "mn" : word.contains(" ") ? "mtext" : "mi"
            parts.append(token(word, kind))
            word = ""
        }
        for letter in text {
            if operators.contains(letter) || "()[]{};,|\u{2061}\u{2062}\u{2063}\u{2064}".contains(letter) {
                finishWord()
                parts.append(token(String(letter)))
            } else {
                // Separate a coefficient from its variable. Both factors
                // belong to the base in (2x)², even inside a single m:t.
                if letter.isLetter && word.first?.isNumber == true { finishWord() }
                word.append(letter)
            }
        }
        finishWord()
        return parts
    }

    private static let operators = Set("+-−±∓×÷⋅·*=≠≈≡≤≥<>→↔⇒⇔∈∉⊂⊃∪∩∧∨∝")
    private static let largeOperators: Set<String> = ["∑", "∏", "∐", "∫", "∬", "∭", "∮", "⋃", "⋂", "lim"]

    /// Leave adjacent factors together, put spaces around binary signs and
    /// keep a unary sign with its operand. Never read XML indentation.
    static func row(_ children: [Self]) -> Self {
        let parts = children.filter { !$0.reading.isEmpty }
        if parts.count == 1, let only = parts.first { return only }
        var words = ""
        var afterSign = true
        // A pair of fences already groups the whole row unless it closes
        // early, as in (a)(b). Adjacent digits can be split across runs.
        var level = 0
        var enclosed = true
        for (index, part) in parts.enumerated() {
            var text = part.reading
            if part.form == .fraction {
                // Leave an integer and a following fraction separate, as
                // in 2 1/2. Give adjacent factors a clear boundary on
                // either side of the division, as in y(1/2)x.
                if words.last?.isNumber == true { words += " " }
                let next = index + 1 < parts.count ? parts[index + 1].reading.first : nil
                if words.last.map({ $0.isLetter || ")]}".contains($0) }) == true
                    || next.map({ $0.isLetter || $0.isNumber || "([{√".contains($0) }) == true {
                    text = part.operand()
                }
            }
            if level == 0 && !words.isEmpty { enclosed = false }
            if ["(", "[", "{"].contains(text) { level += 1 }
            if [")", "]", "}"].contains(text) { level -= 1 }
            let sign = text.count == 1 && text.first.map(operators.contains) == true
            let unary = afterSign && (text == "-" || text == "−" || text == "+")
            if sign && !unary { words += " " }
            words += text
            if (sign && !unary) || text == "," || text == ";" || part.form == .limits { words += " " }
            afterSign = sign || text == "(" || text == "[" || text == "{"
        }
        let atomic = (enclosed && level == 0) || words.allSatisfy(\.isNumber)
        return Self(reading: words.whitespaceCollapsed, content: "<mrow>" + parts.map(\.content).joined() + "</mrow>",
                    form: atomic ? .atom : .expression)
    }

    /// A base or one side of a fraction needs grouping when it contains
    /// several terms, including a nested division.
    private func operand(asBase: Bool = false) -> String {
        let grouped = form == .expression || form == .fraction || form == .limits || (asBase && form == .script)
        return grouped ? "(" + reading + ")" : reading
    }

    /// Without a bar the two terms are stacked, as in a binomial.
    /// Read the rows as in a matrix without assuming an operation.
    func over(_ denominator: Self, hasBar: Bool) -> Self {
        let attribute = hasBar ? "" : " linethickness=\"0\""
        let line = hasBar ? operand() + "/" + denominator.operand() : "[\(reading); \(denominator.reading)]"
        return Self(reading: line, content: "<mfrac\(attribute)>\(content)\(denominator.content)</mfrac>",
                    form: hasBar ? .fraction : .atom)
    }

    /// An ordinary square root, or a radical with a degree.
    func root(degree: Self?) -> Self {
        if let degree, !degree.reading.isEmpty {
            let index = Self.script(degree.reading, raised: true)
            return Self(reading: index + "√(" + reading + ")", content: "<mroot>\(content)\(degree.content)</mroot>")
        }
        return Self(reading: "√(" + reading + ")", content: "<msqrt>\(content)</msqrt>")
    }

    /// Single-character <super> and <sub> pairs from UnicodeData 17 for
    /// digits, signs and basic Latin, Greek and Cyrillic letters. A mixed
    /// expression stays on one level. Never substitute a lookalike.
    private static let raised = Dictionary(uniqueKeysWithValues: zip(
        "0123456789+-=()abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWβγδθφχ"
            + "абвгдежзиклмнопрстуфхцчшъыьэюіј",
        "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖ𐞥ʳˢᵗᵘᵛʷˣʸᶻᴬᴮꟲᴰᴱꟳᴳᴴᴵᴶᴷᴸᴹᴺᴼᴾꟴᴿ꟱ᵀᵁⱽᵂᵝᵞᵟᶿᵠᵡ"
            + "𞀰𞀱𞀲𞀳𞀴𞀵𞀶𞀷𞀸𞀹𞀺𞀻ᵸ𞀼𞀽𞀾𞀿𞁀𞁁𞁂𞁃𞁄𞁅𞁆ꚜ𞁇ꚝ𞁈𞁉𞁌𞁍"
    ))
    private static let lowered = Dictionary(uniqueKeysWithValues: zip(
        "0123456789+-=()aehijklmnoprstuvxβγρφχабвгдежзиклопсуфхцчшъыѕіџ",
        "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓᵦᵧᵨᵩᵪ𞁑𞁒𞁓𞁔𞁕𞁖𞁗𞁘𞁙𞁚𞁛𞁜𞁝𞁞𞁟𞁠𞁡𞁢𞁣𞁤𞁥𞁦𞁩𞁨𞁪"
    ))

    /// Use one unambiguous notation for the entire index.
    private static func script(_ text: String, raised: Bool) -> String {
        let table = raised ? Self.raised : lowered
        var result = ""
        var spaceAfterWord = false
        for character in text {
            // Spaces around a sign may go. Joining two words or two
            // numbers would change the index, so keep that one in full.
            if character.isWhitespace {
                spaceAfterWord = result.last.map { $0.isLetter || $0.isNumber } ?? false
                continue
            }
            guard !(spaceAfterWord && (character.isLetter || character.isNumber)),
                  let small = table[character == "−" ? "-" : character] else {
                return (raised ? "^(" : "_(") + text + ")"
            }
            result.append(small)
            spaceAfterWord = false
        }
        return result
    }

    /// Both Office and MathML can put a sum's limits either above and below
    /// the operator or beside it. Preserve the indices even when only one
    /// exists. Ordinary powers and indices never need interface words.
    func scripts(lower: Self?, upper: Self?, limits: Bool = false) -> Self {
        guard lower != nil || upper != nil else { return self }
        let large = Self.largeOperators.contains(reading)
        let tag: String
        if large || limits {
            tag = lower == nil ? "mover" : upper == nil ? "munder" : "munderover"
        } else {
            tag = lower == nil ? "msup" : upper == nil ? "msub" : "msubsup"
        }
        var line = operand(asBase: true)
        if large, let lower, let upper {
            line += " " + EquationWording.limits(lower.reading, upper.reading)
        } else {
            if let lower { line += Self.script(lower.reading, raised: false) }
            if let upper { line += Self.script(upper.reading, raised: true) }
        }
        let children = content + (lower?.content ?? "") + (upper?.content ?? "")
        return Self(reading: line, content: "<\(tag)>\(children)</\(tag)>", form: large ? .limits : .script)
    }

    /// Each pair is stored lower first. Read a left pair from the top,
    /// as in an isotope, and a right pair like an ordinary subscript and
    /// power. Empty rows occupy their slots without contributing a digit.
    func multiscripts(before: ArraySlice<Self>, after: ArraySlice<Self>) -> Self? {
        guard !reading.isEmpty, before.count.isMultiple(of: 2), after.count.isMultiple(of: 2) else { return nil }
        /// Read the pairs on one side of the base, preserving their order.
        func indices(_ slots: ArraySlice<Self>, left: Bool) -> String {
            var iterator = slots.makeIterator()
            var text = ""
            while let lower = iterator.next(), let upper = iterator.next() {
                let sub = Self.script(lower.reading, raised: false)
                let sup = Self.script(upper.reading, raised: true)
                text += left ? sup + sub : sub + sup
            }
            return text
        }
        let line = indices(before, left: true) + operand(asBase: true) + indices(after, left: false)
        let prefix = before.isEmpty ? "" : "<mprescripts/>" + before.map(\.content).joined()
        let children = content + after.map(\.content).joined() + prefix
        return Self(reading: line, content: "<mmultiscripts>\(children)</mmultiscripts>", form: .script)
    }

    /// A hat, vector arrow, bar, tilde, or dot stays on its base, without
    /// turning an ordinary upper limit into an accent.
    func accent(_ mark: Self, below: Bool) -> Self? {
        let sign: String
        switch mark.reading {
        case "^", "ˆ", "\u{302}": sign = "\u{302}"
        case "→", "⃗": sign = "\u{20D7}"
        case "¯", "‾", "_", "\u{305}", "\u{332}": sign = below ? "\u{332}" : "\u{305}"
        case "~", "˜", "\u{303}": sign = "\u{303}"
        case "˙", ".", "\u{307}": sign = "\u{307}"
        case "¨", "\u{308}": sign = "\u{308}"
        default: return nil
        }
        let tag = below ? "munder" : "mover"
        let attribute = below ? "accentunder" : "accent"
        return Self(reading: operand(asBase: true) + sign, content: "<\(tag) \(attribute)=\"true\">\(content)\(mark.content)</\(tag)>")
    }

    /// Expand the old mfenced shorthand into MathML Core's row and signs.
    /// A missing separator repeats the last one, an empty list means none.
    static func fenced(_ parts: [Self], open: String, close: String, separators: String) -> Self {
        var row: [Self] = []
        // The legacy StarMath font has its own stretchy parentheses.
        if !open.isEmpty { row.append(token(open == "\u{E09E}" ? "(" : open)) }
        let signs = separators.filter { !$0.isWhitespace }
        var next = signs.makeIterator()
        for (index, part) in parts.enumerated() {
            if index > 0, let sign = next.next() ?? signs.last { row.append(token(String(sign))) }
            row.append(part)
        }
        if !close.isEmpty { row.append(token(close == "\u{E09F}" ? ")" : close)) }
        return Self.row(row)
    }

    /// Matrix cells, rows and the complete matrix, in row-major order.
    static func table(_ tag: String, _ parts: [Self]) -> Self {
        let words = parts.map(\.reading).joined(separator: tag == "mtable" ? "; " : ", ")
        let line = tag == "mtable" ? "[" + words + "]" : words
        return Self(reading: line, content: "<\(tag)>" + parts.map(\.content).joined() + "</\(tag)>")
    }
}

// MARK: - Numbered equations in content.md

extension Equation {
    private static let linePrefix = "<!-- math " // l10n: no (Markdown marker syntax)
    /// Each three bytes of XML occupy four Base64 characters, padding included.
    static let maximumPayloadBytes = (EquationReader.maximumBytes + 2) / 3 * 4

    /// Give each distinct MathML payload one line at the end of the book.
    /// Only fresh readings come here. An edit owns its spelling and numbers.
    package static func storedText(from markdown: String) -> String {
        var marks: [String: String] = [:]
        var lines = ""
        var book = replacingComments(in: markdown) { _, payload in
            if let mark = marks[payload] { return mark }
            guard isMathPayload(payload) else { return nil }
            let number = marks.count + 1
            let mark = markerPrefix + String(number) + MarkdownPageMarker.suffix
            marks[payload] = mark
            lines += "\n\(linePrefix)\(number): \(payload)\(MarkdownPageMarker.suffix)"
            return mark
        }
        // Insert before any final line endings so the separator is always
        // one blank line and removing it recovers even a missing final LF.
        guard !lines.isEmpty, let last = book.lastIndex(where: { $0 != "\n" && $0 != "\r\n" && $0 != "\r" }) else { return markdown }
        book.insert(contentsOf: "\n" + lines, at: book.index(after: last))
        return book
    }

    /// Resolve the whole book before splitting it into chapters. A copied
    /// mark can precede or follow its line, even in a different chapter.
    package static func workingText(from stored: String) -> String {
        var definitions: [Int: String] = [:]
        let book = replacingComments(in: stored, lines: true) { number, payload in
            guard let number, isMathPayload(payload) else { return nil }
            if definitions[number] == nil { definitions[number] = payload }
            return ""
        }
        guard !definitions.isEmpty else { return stored }
        // An edit can repeat a short number arbitrarily often. Bound the
        // expansion, leaving excess marks silent and their words intact.
        var room = DocumentByteLimit.current
        return replacingComments(in: book) { _, number in
            guard number.utf8.allSatisfy(Ascii.isDigit), let key = Int(number),
                  let payload = definitions[key], payload.utf8.count <= room else { return nil }
            room -= Int64(payload.utf8.count)
            return markerPrefix + payload + MarkdownPageMarker.suffix
        }
    }

    /// Leave an author's similar comment alone. The bounded XML reader
    /// still rebuilds each equation and checks the reading at its mark.
    private static func isMathPayload(_ payload: String) -> Bool {
        Data(base64Encoded: payload)?.starts(with: "<math".utf8) == true
    }

    /// Raw chapters keep the author's other comments. At the start of an
    /// HTML block even a damaged mark must let the words after it through.
    static func isComment(_ comment: String, leading: Bool = false) -> Bool {
        let line = comment.hasPrefix(linePrefix)
        guard line || comment.hasPrefix(markerPrefix) else { return false }
        if leading && !line { return true }
        return replacingComments(in: comment, lines: line) { _, value in
            if !line, !value.isEmpty, value.utf8.allSatisfy(Ascii.isDigit) { return "" }
            return isMathPayload(value) ? "" : nil
        }.isEmpty
    }

    /// Code can show the same mark a real equation uses. Consult the
    /// surrounding Markdown only after finding a candidate in the book.
    private struct Examples {
        let bytes: UnsafeBufferPointer<UInt8>
        // The picture reader scans for LF. Keep every byte offset even in a CR-only edit.
        lazy var code = bytes.map { $0 == cr ? lf : $0 }
        var checked = 0, continuation = 0
        var afterBreak = true

        /// A backslash or code can carry the scan past the candidate.
        mutating func contains(_ start: Int) -> Bool {
            while checked < start {
                let byte = bytes[checked]
                let beginsLine = checked == 0 || bytes[checked - 1] == lf || (bytes[checked - 1] == cr && byte != lf)
                if beginsLine, let end = endOfBlock() {
                    checked = end
                    afterBreak = true
                } else if byte == Ascii.backtick {
                    checked = PictureMarkdown.endOfCodeSpan(openingAt: checked, in: code)
                } else {
                    checked += byte == UInt8(ascii: "\\") ? 2 : 1
                }
            }
            return checked > start
        }

        /// An indented example can start after a blank line. Allow for
        /// the list item's own indentation before counting four spaces.
        mutating func endOfBlock() -> Int? {
            let indent = bytes[checked...].prefix(while: Ascii.isSpaceOrTab)
            let first = indent.endIndex
            let columns = indent.contains(9) ? max(4, indent.count) : indent.count
            if afterBreak, columns >= continuation + 4 {
                return PictureMarkdown.endOfLine(from: checked, in: code)
            }
            afterBreak = first == bytes.count || bytes[first] == cr || bytes[first] == lf
            guard !afterBreak, columns < 4 else { return nil }
            if let width = MarkdownNesting.markerWidth(in: bytes, at: first) {
                continuation = columns + width + 1
            } else if columns < continuation { continuation = 0 }
            guard bytes[first] == Ascii.backtick || bytes[first] == UInt8(ascii: "~") else { return nil }
            // Two runs of three backticks on one line can enclose inline code.
            let line = code[first..<PictureMarkdown.endOfLine(from: first, in: code)]
            if bytes[first] == Ascii.backtick, line.drop(while: { $0 == Ascii.backtick }).contains(Ascii.backtick) { return nil }
            return PictureMarkdown.endOfFencedBlock(startingAtLine: checked, in: code)
        }
    }

    private static let lf = UInt8(ascii: "\n"), cr = UInt8(ascii: "\r")

    /// Scan only '<' bytes until the exact prefix occurs. The field ends
    /// at the first space, so a damaged comment cannot swallow another.
    /// Copy untouched bytes only when the caller accepts a replacement.
    private static func replacingComments(
        in text: String, lines: Bool = false, replace: (Int?, String) -> String?
    ) -> String {
        var source = text
        return source.withUTF8 { bytes in
            let prefix = lines ? linePrefix : markerPrefix
            let suffix = MarkdownPageMarker.suffix
            var examples = Examples(bytes: bytes)
            var result = ""
            var copied = 0, next = 0
            while let start = ByteSearch.firstIndex(of: Ascii.lessThan, in: bytes, from: next) {
                next = start + 1
                guard bytes[start...].starts(with: prefix.utf8) else { continue }
                var value = start + prefix.utf8.count
                var number: Int?
                if lines {
                    guard start == 0 || bytes[start - 1] == lf || bytes[start - 1] == cr else { continue }
                    let digits = bytes[value...].prefix(while: Ascii.isDigit)
                    guard digits.count <= String(Int.max).utf8.count,
                          let key = Int(String(decoding: digits, as: UTF8.self)), key > 0,
                          bytes[digits.endIndex...].starts(with: ": ".utf8) else { continue }
                    number = key
                    value = digits.endIndex + 2
                }
                guard let space = ByteSearch.firstIndex(of: UInt8(ascii: " "), in: bytes, from: value),
                      space - value <= maximumPayloadBytes, bytes[space...].starts(with: suffix.utf8), !examples.contains(start),
                      let replacement = replace(number, String(decoding: bytes[value..<space], as: UTF8.self)) else { continue }
                next = space + suffix.utf8.count
                examples.checked = next
                var keep = start
                if lines, keep > copied, next == bytes.count || bytes[next] == lf || bytes[next] == cr {
                    // Remove a whole definition line. If words follow
                    // the comment on that line, keep their line break.
                    keep -= 1
                    if keep > copied, bytes[keep] == lf, bytes[keep - 1] == cr { keep -= 1 }
                }
                result += String(decoding: bytes[copied..<keep], as: UTF8.self)
                result += replacement
                copied = next
            }
            guard copied > 0 else { return text }
            if lines, bytes[copied...].allSatisfy({ $0 == lf || $0 == cr }),
               result.last == "\n" || result.last == "\r\n" || result.last == "\r" {
                result.removeLast()
            }
            result += String(decoding: bytes[copied...], as: UTF8.self)
            return result
        }
    }
}

/// The only words added to an equation, in the interface language at import.
enum EquationWording {
    /// A whole phrase so a language may put the words after either limit.
    static func limits(_ lower: String, _ upper: String) -> String {
        // Translators: Part of the reading of a sum or integral. %1$@ is the lower limit (such as i = 1), %2$@ the upper limit (such as n).
        InterfaceText.line("equation.limits", "from \(lower) to \(upper)")
    }
}
