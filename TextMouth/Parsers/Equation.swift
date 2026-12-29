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
        let key = equation.payload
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
    enum Form {
        case atom, product, expression, fraction, script, limits, implied, indices, table, braced
        /// One or more of dx or ∂x.
        case differential
        /// Whether factors alone stand in it, so that it needs no brackets over a fraction bar.
        var isProduct: Bool { self == .product || self == .differential }
    }
    var form: Form = .atom
    /// A function such as sin, which print sets apart from the factor before it.
    var opensWithName = false
    /// The sign or bracket that this is, alone or with its indices, as in
    /// )² or an arrow with a letter over it. Empty for anything longer.
    var core = ""
    private var fence: Character? { core.count == 1 ? core.first.flatMap { Self.fences.contains($0) ? $0 : nil } : nil }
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
    var payload: String { Data(mathML.utf8).base64EncodedString() }
    var marker: String { Self.markerPrefix + payload + MarkdownPageMarker.suffix }
    var markdown: String { MarkdownLiteral.escaped(reading) + marker }

    /// XHTML and DTBook can bind a prefix to the MathML namespace.
    static func isMath(_ tag: String) -> Bool { tag == "math" || tag.hasSuffix(":math") }

    /// MathML Core gives only the case-insensitive value "block" its
    /// own line. A missing or unrecognized value means inline.
    static func isBlock(_ display: String?) -> Bool { display?.lowercased() == "block" }

    /// A token. The tag is a constant of this reader, never the source's name.
    static func token(_ text: String, _ tag: String = "mo") -> Self {
        // A sign struck through can be two characters, which few voices know.
        let line = tag == "mo" ? invisible[text] ?? text.precomposedStringWithCanonicalMapping : text
        // A single token can still contain a signed number or several
        // terms. A power of −3 must read (−3)² however the author split it.
        let compound = line.contains(where: \.isWhitespace)
            || (line.count > 1 && line.contains { isSign($0) || $0 == "/" })
        return Self(reading: line, content: "<\(tag)>\(XMLEscaping.text(text))</\(tag)>",
                    form: tag == "mo" && implied.contains(text) ? .implied : compound ? .expression : .atom,
                    opensWithName: (tag == "mi" || tag == "mo") && line.count > 1 && line.allSatisfy(\.isLowercase),
                    core: line.count < 3 ? line : "")
    }

    /// MathML's invisible application, times, comma and plus operators.
    /// Keep the real signs in MathML. Give each a print equivalent.
    private static let invisible = ["\u{2061}": " ", "\u{2062}": "×", "\u{2063}": ",", "\u{2064}": " "]
    /// Those that print leaves out: sin x, 4ac and 2 1/2 (`row`).
    private static let implied: Set<String> = ["\u{2061}", "\u{2062}", "\u{2064}"]

    /// Names that a Word run can hold in slanted letters like a product.
    static let shortNames: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "log", "ln", "lg", "exp", "lim", "max", "min", "sup", "inf", "det", "dim",
        "ker", "arg", "mod", "gcd", "if"
    ]

    /// A Word run can be a single identifier, several terms, or half a
    /// number. Split at signs so that "i=1" and three MathML tokens agree.
    /// Two or three slanted letters are a product, as in 4ac, while
    /// longer ones are more often a word, as in speed.
    static func tokens(_ text: String, isUpright: Bool = false) -> [Self] {
        var parts: [Self] = []
        var word = ""
        // A decimal point and an apostrophe stay with their number or symbol.
        func finishWord() {
            guard !word.isEmpty else { return }
            let kind = word.first?.isNumber == true ? "mn" : word.contains(" ") ? "mtext" : "mi"
            if !isUpright, 2...3 ~= word.count, word.allSatisfy(\.isLetter), !shortNames.contains(word) {
                parts += word.map { token(String($0), kind) }
            } else {
                parts.append(token(word, kind))
            }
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

    private static let largeOperators = Set("∑∏∐∫∬∭∮∯∰∱∲∳⋀⋁⋂⋃⨀⨁⨂⨃⨄⨅⨆⨌".map(String.init) + ["lim"])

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
        // Nothing outside the fences but factors, as in 2x(a + b).
        var isProduct = true
        // A bar opens where a term is due, and the same bar closes after
        // one. Any other ∣ or ∥ is a relation.
        var openBars: [Character] = []
        for (index, part) in shown.enumerated() {
            // A space of the layout says nothing about the signs beside it,
            // and has no place inside a bracket or before a comma.
            if part.isBlank {
                if words.last.map(opening.contains) == false { words += " " }
                if level == 0 { isProduct = false }
                if part.form == .implied { afterSign = true }
                continue
            }
            var text = part.reading
            let previous = shown[..<index].last { !$0.isBlank }
            let following = shown[(index + 1)...].first { !$0.isBlank }
            let next = following?.reading.first
            // A group between bars, as in (1/2)|x|, multiplies too.
            let isBeforeFactor = next.map(startsFactor) == true
                || (following?.fence == nil && next.map(bars.contains) == true)
            if part.form == .fraction {
                // Leave an integer and a following fraction separate, as
                // in 2 1/2. Give adjacent factors a clear boundary on
                // either side of the division, as in y(1/2)x, and the
                // limits of a sum one from what it adds up.
                let isMixed = previous?.form == .atom && previous?.reading.last.map { $0.isASCII && $0.isNumber } == true
                if isMixed { words += " " }
                let follows = previous?.form == .limits
                    || (!isMixed && !afterSign && (previous?.form == .script || previous?.reading.last.map(endsFactor) == true))
                if follows || isBeforeFactor { text = part.operand() }
            } else if part.form == .table, words.last != "{",
                      !(words.last.map(opensFence) == true && next.map(closesFence) != false) {
                // A matrix takes the fences beside it, cases their one brace.
                text = "[" + text + "]"
            }
            let isOutside = level == 0
            if isOutside && !words.isEmpty { enclosed = false }
            let separates = text == "," || text == ";"
            let closesBar = !afterSign && part.fence != nil && openBars.last == part.fence
            let closes = closesBar || part.fence.map(closing.contains) == true
            let opensBar = afterSign && part.fence.map(bars.contains) == true
            let opens = opensBar || part.fence.map(opening.contains) == true
            if separates || text == "." || (closes && !closesBar) {
                while words.last == " " { words.removeLast() }
            }
            if closesBar { openBars.removeLast() }
            if opensBar, let bar = part.fence { openBars.append(bar) }
            level += opens ? 1 : closes ? -1 : 0
            let sign = !opensBar && !closesBar && !part.core.isEmpty && part.core.allSatisfy(isSign)
            // It has one operand at either end of a row: −3 and the 2+ of an ion.
            let unary = (afterSign || next == nil) && ["+", "-", "−", "±", "∓"].contains(text)
            // The argument of a function can be several factors, as in cos (1/2)(a + b).
            let isLongArgument = previous?.opensWithName == true && text.first == "("
                && (part.form.isProduct || part.form == .expression || (part.form == .fraction && isBeforeFactor))
            let isApart = (sign && !unary) || isLongArgument || needsGap(words, after: previous, before: part, as: text)
            if isApart { words += " " }
            words += text
            if (sign && !unary) || separates || part.form == .limits { words += " " }
            // The gap in x^n y is no more than a help. One at a function's
            // name isn't: sin x/2 could be the sine of a half.
            let isAtFunction = isApart && (part.opensWithName || previous?.opensWithName == true)
            if isOutside, isAtFunction || sign || separates || !(part.form.isProduct || [.atom, .fraction, .script].contains(part.form)) {
                isProduct = false
            }
            // After the bar of P(A|B) a term is due as well.
            afterSign = sign || separates || opens || part.form == .limits || (part.fence.map(bars.contains) == true && !closesBar)
        }
        let form: Form = if enclosed && level == 0 {
            // In (a + b)² the power stands on the closing bracket.
            shown.last { !$0.isBlank }?.form == .script ? .script : .atom
        } else if words.allSatisfy(\.isNumber) { .atom } else {
            !isProduct ? .expression : isDifferential(shown, token: \.reading) ? .differential : .product
        }
        return Self(reading: words.whitespaceCollapsed, content: "<mrow>" + parts.map(\.content).joined() + "</mrow>",
                    form: form, opensWithName: parts.first?.opensWithName == true)
    }

    private static let differentials: Set<String> = ["d", "∂", "ⅆ"]
    /// Printed and spoken derivatives share a sequence of pairs, each
    /// starting with a differential sign, never a name beginning in d.
    static func isDifferential<T>(_ terms: [T], token: (T) -> String, operand: (T) -> Bool = { _ in true }) -> Bool {
        // The printed row already checked for a product. A saved tree
        // must also check that a sign has an operand in the next slot.
        !terms.isEmpty && terms.count.isMultiple(of: 2) && terms.indices.allSatisfy {
            $0.isMultiple(of: 2) ? differentials.contains(token(terms[$0])) : operand(terms[$0])
        }
    }

    /// A bar tells nothing about its side.
    private static let opening = Set("([{⟨⟦⟪⌊⌈〈"), closing = Set(")]}⟩⟧⟫⌋⌉〉"), bars = Set("|‖∣∥")
    private static let fences = opening.union(closing).union(bars)
    private static func opensFence(_ character: Character) -> Bool { opening.contains(character) || bars.contains(character) }
    private static func closesFence(_ character: Character) -> Bool { closing.contains(character) || bars.contains(character) }
    /// What multiplies the term beside it when no sign stands between.
    private static func endsFactor(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || closing.contains(character) || "∞!∗†′″".contains(character)
    }
    private static func startsFactor(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || opening.contains(character) || "√∂∇∞".contains(character)
            || largeOperators.contains(String(character))
    }

    /// The signs between two terms, from the arrows and the mathematical
    /// blocks of Unicode without those that have one operand or none,
    /// such as ∂, √, ∫, ∠ and ⋯.
    private static func isSign(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x2190...0x21FF, 0x2208...0x220D, 0x2212...0x2219, 0x221D, 0x2223...0x222A, 0x2234...0x22A3,
             0x22A5...0x22BD, 0x22C4...0x22ED, 0x22F2...0x22FF, 0x27C2, 0x27F0...0x27FF, 0x2900...0x297F, 0x2A1D...0x2AFF: return true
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
        if next.leadsWithIndices { return (last.isASCII && last.isNumber) || (next.form == .script && endsFactor(last)) }
        return (next.opensWithName || next.form == .limits) && endsFactor(last)
    }

    /// A base or one side of a fraction needs grouping when it contains
    /// several terms, including a nested division.
    private func operand(asBase: Bool = false) -> String {
        let grouped = form.isProduct || [.expression, .fraction, .limits, .table, .braced].contains(form) || (asBase && form == .script)
        return grouped ? "(" + reading + ")" : reading
    }

    /// A product over the bar needs no brackets, as in 2πr/T, nor does what
    /// a derivative has below it, as in dx/dt. Without a bar the terms are
    /// stacked, as in a binomial: read them as in a matrix.
    func over(_ denominator: Self, hasBar: Bool) -> Self {
        let attribute = hasBar ? "" : " linethickness=\"0\""
        let isDerivative = denominator.form == .differential && reading.first == denominator.reading.first
        let line = hasBar ? (form.isProduct ? reading : operand()) + "/" + (isDerivative ? denominator.reading : denominator.operand())
            : "\(reading); \(denominator.reading)"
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
        if form == .braced {
            // The words at a brace name what it gathers. They are no index.
            line = "(" + reading + ": " + [upper, lower].compactMap { $0?.reading }.joined(separator: ", ") + ")"
        } else if large, let lower, let upper {
            line += " " + EquationWording.limits(lower.reading, upper.reading)
        } else {
            // Beside an empty base stand an isotope's, read from the top.
            let slots = [(words: lower?.reading ?? "", isRaised: false), (words: upper?.reading ?? "", isRaised: true)]
            line += Self.indices(isBlank ? slots.reversed() : slots)
        }
        let children = content + (lower?.content ?? "") + (upper?.content ?? "")
        return Self(reading: line, content: "<\(tag)>\(children)</\(tag)>",
                    form: form == .braced ? .atom : large ? .limits : isBlank ? .indices : .script, opensWithName: opensWithName, core: core)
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

    /// Grouping accents whose only words are their optional label.
    static let braces: Set<String> = ["⏞", "⏟", "⎴", "⎵", "︷", "︸"]

    /// A hat, vector arrow, bar, tilde, or dot stays on its base, without
    /// turning an ordinary upper limit into an accent.
    func accent(_ mark: Self, below: Bool) -> Self? {
        let sign: String
        switch mark.reading {
        case "^", "ˆ": sign = "\u{302}"
        case "→": sign = "\u{20D7}"
        case "←": sign = "\u{20D6}"
        case "¯", "‾", "_", "\u{305}", "\u{332}": sign = below ? "\u{332}" : "\u{305}"
        case "~", "˜": sign = "\u{303}"
        case "˙", ".": sign = "\u{307}"
        case "¨": sign = "\u{308}"
        case "´": sign = "\u{301}"
        case "`": sign = "\u{300}"
        case "ˇ": sign = "\u{30C}"
        case "˘": sign = "\u{306}"
        case "˚": sign = "\u{30A}"
        // A brace gathers what the words beside it name (`scripts`).
        case let brace where Self.braces.contains(brace): sign = ""
        default:
            guard mark.reading.unicodeScalars.count == 1, let scalar = mark.reading.unicodeScalars.first,
                  scalar.properties.generalCategory == .nonspacingMark else { return nil }
            sign = mark.reading
        }
        let tag = below ? "munder" : "mover"
        let attribute = below ? "accentunder" : "accent"
        return Self(reading: sign.isEmpty ? reading : operand(asBase: true) + sign,
                    content: "<\(tag) \(attribute)=\"true\">\(content)\(mark.content)</\(tag)>", form: sign.isEmpty ? .braced : .atom)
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

    /// A relation after the first cell marks aligned equations, including for speech.
    static func beginsRelation(_ cell: String) -> Bool {
        cell.first.map { isSign($0) && !"+-−±∓*∗".contains($0) } == true
    }

    /// A column that is blank from top to bottom only makes room.
    static func filledColumns(_ rows: [[String]]) -> Set<Int> {
        Set(rows.flatMap { row in row.indices.filter { !row[$0].isEmpty } })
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
            let isAligned = parts.contains { $0.cells.dropFirst().contains(where: beginsRelation) }
            let filled = filledColumns(parts.map(\.cells))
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

// MARK: - Numbered equations in content.md

extension Equation {
    private static let linePrefix = "<!-- math " // l10n: no (Markdown marker syntax)
    /// Each three bytes of XML occupy four Base64 characters, padding included.
    package static let maximumPayloadBytes = (EquationReader.maximumBytes + 2) / 3 * 4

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

        /// An indented example can start after a blank line. Allow for a list
        /// item's or footnote's own indentation before counting four spaces.
        mutating func endOfBlock() -> Int? {
            let indent = bytes[checked...].prefix(while: Ascii.isSpaceOrTab)
            let first = indent.endIndex
            var columns = 0
            for byte in indent { columns += byte == 9 ? 4 - columns % 4 : 1 }
            if afterBreak, columns >= continuation + 4 {
                return PictureMarkdown.endOfLine(from: checked, in: code)
            }
            let wasAfterBreak = afterBreak
            afterBreak = first == bytes.count || bytes[first] == cr || bytes[first] == lf
            guard !afterBreak, columns < 4 else { return nil }
            if let width = MarkdownNesting.markerWidth(in: bytes, at: first) {
                continuation = columns + width + 1
            } else if isFootnoteDefinition(at: first) {
                continuation = 4
            } else if wasAfterBreak ? columns < continuation : columns == 0 {
                continuation = 0
            }
            guard bytes[first] == Ascii.backtick || bytes[first] == UInt8(ascii: "~") else { return nil }
            // Two runs of three backticks on one line can enclose inline code.
            let line = code[first..<PictureMarkdown.endOfLine(from: first, in: code)]
            if bytes[first] == Ascii.backtick, line.drop(while: { $0 == Ascii.backtick }).contains(Ascii.backtick) { return nil }
            return PictureMarkdown.endOfFencedBlock(startingAtLine: checked, in: code)
        }

        /// A Markdown footnote definition (`[^label]:`) indents its own
        /// continuation paragraphs by four columns, like a list item.
        private func isFootnoteDefinition(at start: Int) -> Bool {
            guard start + 4 < bytes.count,
                  bytes[start] == UInt8(ascii: "["),
                  bytes[start + 1] == UInt8(ascii: "^") else { return false }
            var end = start + 2
            while end < bytes.count, bytes[end] > 32,
                  !(UInt8(ascii: "[")...UInt8(ascii: "]")).contains(bytes[end]) { end += 1 }
            guard end > start + 2, end + 1 < bytes.count,
                  bytes[end] == UInt8(ascii: "]"),
                  bytes[end + 1] == UInt8(ascii: ":") else { return false }
            let label = String(decoding: bytes[(start + 2)..<end], as: UTF8.self)
            return !label.contains(where: \.isWhitespace)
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
