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
    enum Form { case atom, expression, fraction, script, limits, implied, indices, table }
    var form: Form = .atom
    /// A function such as sin, which print sets apart from the factor before it.
    var opensWithName = false
    /// The words in the cells of a table's row, until the table is complete.
    var cells: [String] = []
    /// Nothing to see, as an empty group or a phantom leaves.
    var isBlank: Bool { reading.allSatisfy(\.isWhitespace) }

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
    /// In a Word run several letters can also be a product, as in 4ac.
    static func token(_ text: String, _ tag: String = "mo", isWord: Bool = false) -> Self {
        let line = tag == "mo" ? invisible[text] ?? text : text
        // A single token can still contain a signed number or several
        // terms. A power of −3 must read (−3)² however the author split it.
        let compound = line.contains(where: \.isWhitespace)
            || (line.count > 1 && line.contains { isSign($0) || $0 == "/" })
        return Self(reading: line, content: "<\(tag)>\(XMLEscaping.text(text))</\(tag)>",
                    form: tag == "mo" && implied.contains(text) ? .implied : compound ? .expression : .atom,
                    opensWithName: !isWord && (tag == "mi" || tag == "mo") && line.count > 1 && line.allSatisfy(\.isLowercase))
    }

    /// MathML's invisible application, times, comma and plus operators.
    /// Keep the real signs in MathML. Give each a print equivalent.
    private static let invisible = ["\u{2061}": " ", "\u{2062}": "×", "\u{2063}": ",", "\u{2064}": " "]
    /// Those that print leaves out: sin x, 4ac and 2 1/2 (`row`).
    private static let implied: Set<String> = ["\u{2061}", "\u{2062}", "\u{2064}"]

    /// A Word run can be a single identifier, several terms, or half a
    /// number. Split at signs so that "i=1" and three MathML tokens agree.
    static func tokens(_ text: String) -> [Self] {
        var parts: [Self] = []
        var word = ""
        // A decimal point and an apostrophe stay with their number or symbol.
        func finishWord() {
            guard !word.isEmpty else { return }
            let kind = word.first?.isNumber == true ? "mn" : word.contains(" ") ? "mtext" : "mi"
            parts.append(token(word, kind, isWord: true))
            word = ""
        }
        for letter in text {
            if (isSign(letter) && letter != ":") || opening.contains(letter) || closing.contains(letter)
                || ",;|‖\u{2061}\u{2062}\u{2063}\u{2064}".contains(letter) {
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

    private static let largeOperators: Set<String> = ["∑", "∏", "∐", "∫", "∬", "∭", "∮", "⋃", "⋂", "lim"]

    /// Leave adjacent factors together, put spaces around binary signs and
    /// keep a unary sign with its operand. Never read XML indentation.
    static func row(_ children: [Self]) -> Self {
        let parts = children.filter { !$0.reading.isEmpty }
        if parts.count == 1, let only = parts.first { return only }
        // Print shows an implied sign only where two numbers would run
        // together, and leaves no gap before a bracket, as in cos(x).
        let shown = parts.indices.filter { index in
            guard parts[index].form == .implied else { return true }
            guard index + 1 < parts.count, let next = parts[index + 1].reading.first else { return false }
            guard parts[index].reading == "×" else { return next != "(" && parts[index + 1].form != .fraction }
            return next.isNumber && index > 0 && parts[index - 1].reading.last?.isNumber == true
        }.map { parts[$0] }
        var words = ""
        var afterSign = true
        // A pair of fences already groups the whole row unless it closes
        // early, as in (a)(b). Adjacent digits can be split across runs.
        var level = 0
        var enclosed = true
        // A bar opens where a term is due, and the same bar closes after
        // one. Any other ∣ or ∥ is a relation.
        var bars: [Character] = []
        for (index, part) in shown.enumerated() {
            // A space of the layout says nothing about the signs beside it,
            // and has no place inside a bracket or before a comma.
            if part.isBlank {
                if words.last.map(opening.contains) == false { words += " " }
                if part.form == .implied { afterSign = true }
                continue
            }
            var text = part.reading
            let previous = shown[..<index].last { !$0.isBlank }
            let next = shown[(index + 1)...].first { !$0.isBlank }?.reading.first
            if part.form == .fraction {
                // Leave an integer and a following fraction separate, as
                // in 2 1/2. Give adjacent factors a clear boundary on
                // either side of the division, as in y(1/2)x, and the
                // limits of a sum one from what it adds up.
                let isMixed = previous?.form == .atom && previous?.reading.last.map { $0.isASCII && $0.isNumber } == true
                if isMixed { words += " " }
                let follows = previous?.form == .limits || (!isMixed && previous?.reading.last.map(endsFactor) == true)
                if follows || next.map(startsFactor) == true { text = part.operand() }
            } else if part.form == .table, words.last != "{",
                      !(words.last.map(opensFence) == true && next.map(closesFence) != false) {
                // A matrix takes the fences beside it, cases their one brace.
                text = "[" + text + "]"
            }
            let only = text.count == 1 ? text.first : nil
            if level == 0 && !words.isEmpty { enclosed = false }
            if let only { level += opening.contains(only) ? 1 : closing.contains(only) ? -1 : 0 }
            let separates = text == "," || text == ";"
            if separates || text == "." || only.map(closing.contains) == true {
                while words.last == " " { words.removeLast() }
            }
            let closesBar = !afterSign && bars.last != nil && bars.last == only
            if closesBar { bars.removeLast() }
            let opensBar = afterSign && only.map("|‖∣∥".contains) == true
            if opensBar, let only { bars.append(only) }
            let sign = !opensBar && !closesBar && text.count < 3 && text.allSatisfy(isSign)
            // It has one operand at either end of a row: −3 and the 2+ of an ion.
            let unary = (afterSign || next == nil) && only.map("+-−±∓".contains) == true
            if (sign && !unary) || needsGap(words, after: previous, before: part, as: text) { words += " " }
            words += text
            if (sign && !unary) || separates || part.form == .limits { words += " " }
            afterSign = sign || separates || opensBar || only.map(opening.contains) == true || part.form == .limits
        }
        let atomic = (enclosed && level == 0) || words.allSatisfy(\.isNumber)
        return Self(reading: words.whitespaceCollapsed, content: "<mrow>" + parts.map(\.content).joined() + "</mrow>",
                    form: atomic ? .atom : .expression, opensWithName: parts.first?.opensWithName == true)
    }

    private static let opening = Set("([{⟨⌊⌈"), closing = Set(")]}⟩⌋⌉")
    /// A bar or an integral sign tells nothing about its side.
    private static func opensFence(_ character: Character) -> Bool { opening.contains(character) || "|‖∣∥".contains(character) }
    private static func closesFence(_ character: Character) -> Bool { closing.contains(character) || "|‖∣∥".contains(character) }
    /// What multiplies the term beside it when no sign stands between.
    private static func endsFactor(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || closing.contains(character)
    }
    private static func startsFactor(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || opening.contains(character) || "√∂∇∞∑∏∐∫∬∭∮⋃⋂".contains(character)
    }

    /// The signs between two terms, from the arrows and the mathematical
    /// blocks of Unicode without those that have one operand or none,
    /// such as ∂, √, ∫, ∠ and ⋯.
    private static func isSign(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x2190...0x21FF, 0x2208...0x220D, 0x2212...0x2219, 0x221D, 0x2223...0x222A, 0x2234...0x22A3,
             0x22A5...0x22BD, 0x22C4...0x22ED, 0x22F2...0x22FF, 0x27C2, 0x27F0...0x27FF, 0x2900...0x297F, 0x2A7D...0x2AFF: return true
        default: return "+-*<=>:~·×÷±•".unicodeScalars.contains(scalar)
        }
    }

    /// Whether two neighbors would run together. Print sets a gap before
    /// a function's name and a large operator, as in i sin x. An index
    /// without brackets needs one before a letter, as in x^n y, and so do
    /// a factor and the indices of the symbol after it, as in 2 ¹⁴₆C.
    private static func needsGap(_ words: String, after previous: Self? = nil, before next: Self, as text: String) -> Bool {
        guard let last = words.last, let first = text.first else { return false }
        let runsOn = first.isLetter || first.isNumber
        if runsOn, let sign = words.dropLast().last, "^_".contains(sign) { return true }
        if runsOn, let previous, previous.opensWithName, previous.form == .atom || previous.form == .script { return true }
        // Without a base of their own the indices can also belong to the
        // letter before them, as in H₂O. Never to a number.
        if next.leadsWithIndices { return last.isNumber || (next.form == .script && endsFactor(last)) }
        return (next.opensWithName || next.form == .limits) && endsFactor(last)
    }

    /// A base or one side of a fraction needs grouping when it contains
    /// several terms, including a nested division.
    private func operand(asBase: Bool = false) -> String {
        let grouped = [.expression, .fraction, .limits, .table].contains(form) || (asBase && form == .script)
        return grouped ? "(" + reading + ")" : reading
    }

    /// Without a bar the two terms are stacked, as in a binomial.
    /// Read the rows as in a matrix without assuming an operation.
    func over(_ denominator: Self, hasBar: Bool) -> Self {
        let attribute = hasBar ? "" : " linethickness=\"0\""
        let line = hasBar ? operand() + "/" + denominator.operand() : "\(reading); \(denominator.reading)"
        return Self(reading: line, content: "<mfrac\(attribute)>\(content)\(denominator.content)</mfrac>",
                    form: hasBar ? .fraction : .table)
    }

    /// An ordinary square root, or a radical with a degree. The degree
    /// goes behind the sign: in a³√(b) it could be the power of a.
    func root(degree: Self?) -> Self {
        if let degree, !degree.reading.isEmpty {
            return Self(reading: "√[" + degree.reading + "](" + reading + ")", content: "<mroot>\(content)\(degree.content)</mroot>")
        }
        return Self(reading: "√(" + reading + ")", content: "<msqrt>\(content)</msqrt>")
    }

    /// Voices and braille displays give small digits back, and print sets
    /// primes and the degree sign high by themselves. Most voices leave a
    /// small letter or minus sign out, and braille shows some as a code.
    private static let raised = Dictionary(uniqueKeysWithValues: zip("0123456789′″‴'°∘", "⁰¹²³⁴⁵⁶⁷⁸⁹′″‴′°°"))
    private static let lowered = Dictionary(uniqueKeysWithValues: zip("0123456789", "₀₁₂₃₄₅₆₇₈₉"))

    /// The indices on one side of a base, in the order they are read. From
    /// the first without small signs all are written as LaTeX does, x^n and
    /// x_(i + 1): in x_i² the power could be the index's.
    private static func indices(_ slots: [(words: String, isRaised: Bool)]) -> String {
        var areSmall = true
        return slots.map { (words, isRaised) -> String in
            let signs = words.compactMap { (isRaised ? raised : lowered)[$0] }
            areSmall = areSmall && signs.count == words.count
            if areSmall { return String(signs) }
            return words.isEmpty ? "" : (isRaised ? "^" : "_") + (words.count == 1 ? words : "(" + words + ")")
        }.joined()
    }

    /// An isotope's indices, or those that LaTeX sets beside an empty base.
    private var leadsWithIndices: Bool {
        guard form == .script || form == .indices, let first = reading.first else { return false }
        return "^_⁰¹²³⁴⁵⁶⁷⁸⁹₀₁₂₃₄₅₆₇₈₉".contains(first)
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
        // A prime belongs to the whole symbol, as in x₁′.
        let isPrimed = lower == nil && upper?.reading.allSatisfy { !$0.isNumber && Self.raised[$0] != nil } == true
        var line = isBlank ? "" : operand(asBase: !isPrimed)
        if large, let lower, let upper {
            line += " " + EquationWording.limits(lower.reading, upper.reading)
        } else {
            // Beside an empty base stand an isotope's, read from the top.
            let slots = [(words: lower?.reading ?? "", isRaised: false), (words: upper?.reading ?? "", isRaised: true)]
            line += Self.indices(isBlank ? slots.reversed() : slots)
        }
        let children = content + (lower?.content ?? "") + (upper?.content ?? "")
        return Self(reading: line, content: "<\(tag)>\(children)</\(tag)>",
                    form: large ? .limits : isBlank ? .indices : .script, opensWithName: opensWithName)
    }

    /// Each pair is stored lower first. Read a left pair from the top,
    /// as in an isotope, and a right pair like an ordinary subscript and
    /// power. Empty rows occupy their slots without contributing a digit.
    func multiscripts(before: ArraySlice<Self>, after: ArraySlice<Self>) -> Self? {
        guard !reading.isEmpty, before.count.isMultiple(of: 2), after.count.isMultiple(of: 2) else { return nil }
        /// Read the pairs on one side of the base, preserving their order.
        func indices(_ slots: ArraySlice<Self>, left: Bool) -> String {
            var iterator = slots.makeIterator()
            var pairs: [(words: String, isRaised: Bool)] = []
            while let lower = iterator.next(), let upper = iterator.next() {
                let pair = [(words: lower.reading, isRaised: false), (words: upper.reading, isRaised: true)]
                pairs += left ? pair.reversed() : pair
            }
            return Self.indices(pairs)
        }
        let left = indices(before, left: true)
        let base = operand(asBase: true)
        let line = left + (Self.needsGap(left, before: self, as: base) ? " " : "") + base + indices(after, left: false)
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

    /// A cell, a row or a whole table, in row-major order. LaTeX also
    /// aligns equations in a table: there the cells of a line run on, as
    /// in s = 2t. The brackets are up to the row around it.
    static func table(_ tag: String, _ parts: [Self]) -> Self {
        /// Join the words of cells or lines, saying a comma only once.
        func joined(_ words: [String], by separator: String) -> String {
            words.enumerated().map { index, text in
                index + 1 < words.count && [",", ";"].contains(text.last) ? String(text.dropLast()) : text
            }.joined(separator: separator)
        }
        var lines = parts.map(\.reading)
        if tag == "mtable" {
            let isAligned = parts.contains { $0.cells.dropFirst().contains { $0.first.map { isSign($0) && !"+-−±∓*∗".contains($0) } == true } }
            // A column that is blank from top to bottom only makes room.
            let filled = Set(parts.flatMap { row in row.cells.indices.filter { !row.cells[$0].isEmpty } })
            lines = parts.map { row in
                let cells = row.cells.indices.filter(filled.contains).map { row.cells[$0] }
                return row.cells.isEmpty ? row.reading
                    : isAligned ? cells.joined(separator: " ").whitespaceCollapsed : joined(cells, by: ", ")
            }.filter { !$0.isEmpty }
        }
        return Self(reading: joined(lines, by: tag == "mtable" ? "; " : ", "),
                    content: "<\(tag)>" + parts.map(\.content).joined() + "</\(tag)>", form: .table, cells: tag == "mtr" ? lines : [])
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
