import Foundation
import TextMouthBase

/// The saved alternative identifies the span. Only the tree supplies the words.
package enum EquationSpeech {
    /// A damaged or unfamiliar structure leaves the original signs in place.
    package static func words(_ mathML: Data, language: String) -> (reading: String, words: String)? {
        guard PluralRules.categories[language] != nil, let reader = EquationXML.parsed(mathML, forSpeech: true)?.reader,
              !reader.alternative.isEmpty, let root = reader.root, var words = try? root.say(language),
              !words.isEmpty else { return nil }
        // Foundation surrounds inserted text with directional isolates in a right-to-left locale.
        if ["ar", "fa", "he", "ur"].contains(language) { words.unicodeScalars.removeAll { (0x2066...0x2069).contains($0.value) } }
        return (reader.alternative, words)
    }
}

private extension EquationReader.Frame {
    typealias W = EquationSpeechWording
    static let invalid = CocoaError(.fileReadCorruptFile)
    var compound: Bool { name == "mrow" && children.count > 1 }
    var stacked: Bool { name == "mtable" || options["type"] == "noBar" }
    var braced: Bool { (name == "munder" || name == "mover") && Equation.braces.contains(children.last?.text ?? "") }
    var firstToken: String { children.first?.firstToken ?? text }
    /// A row supplies neighbours, even when a writer groups the fences separately.
    var terms: [Self] { name == "mrow" ? children.flatMap(\.terms) : [self] }
    /// Ignore layout and implied products when pairing terms.
    var rowTerms: [Self] { children.flatMap(\.terms).filter { $0.name != "mspace" && !["\u{2062}", "\u{2064}", " "].contains($0.text) } }

    /// A number, name or indexed term can stand alone on a fraction bar.
    var simpleTerm: Bool { ["mn", "mi", "msub", "msup", "msubsup"].contains(name) }
    /// A power on the differential sign counts, a root or fraction containing it does not.
    var differentialSign: String {
        let sign = name == "msup" ? children.first?.text ?? "" : text
        return sign == "ⅆ" ? "d" : sign
    }
    /// The numerator can be just the operator, as in d/dt.
    func isDerivative(over denominator: Self) -> Bool {
        guard denominator.name == "mrow" else { return false }
        let top = name == "mrow" ? rowTerms : [self], bottom = denominator.rowTerms
        return top.first?.differentialSign == bottom.first?.differentialSign
            && Equation.isDifferential(bottom, token: \.differentialSign, operand: \.simpleTerm)
            && (top.count == 1 || Equation.isDifferential(top, token: \.differentialSign, operand: \.simpleTerm))
    }

    /// A power applies to the whole base. Its first fence may close early, as in (x) + y.
    var needsGrouping: Bool {
        if name == "mn", let sign = text.first { return "+−-".contains(sign) }
        guard compound else { return name == "msup" || name == "msubsup" || name == "mfrac" }
        let terms = rowTerms
        guard let first = terms.first?.text else { return false }
        if first == "|" || first == "∣" { return terms.count != 3 || terms.last?.text != first }
        guard let close = ["(": ")", "[": "]", "{": "}"][first], terms.last?.text == close else { return true }
        var depth = 0
        for term in terms.dropLast() {
            if term.text == first { depth += 1 }
            if term.text == close { depth -= 1 }
            if depth == 0 { return true }
        }
        return depth != 1
    }

    /// Only the subset produced by Equation is expected in a saved comment.
    func say(_ language: String, limit: Bool = false) throws -> String {
        switch name {
        case "mspace": return ""
        case "mtext": return text.whitespaceCollapsed
        case "mn":
            guard let sign = text.first, "+−-".contains(sign) else { return text }
            return W.sign(String(sign)).words(language) + " " + text.dropFirst()
        case "mi", "mo":
            if text.utf8.count == 1, text.first?.isLetter == true { return text }
            if text == "ⅆ" { return "d" }
            if let count = Self.primes[text] {
                return Array(repeating: W.sign("′").words(language), count: count).joined(separator: " ")
            }
            if text == "√" { return W.squareRoot("").words(language).whitespaceCollapsed }
            if text == "\u{2063}" { return "," }
            return W.sign(text).words(language)
        case "math", "mrow", "mtd":
            if children.count == 1, let only = children.first { return try only.say(language, limit: limit) }
            return try row(language, limit: limit)
        case "mtable": return try table(language, cases: false)
        default: break
        }
        guard let base = children.first else { throw Self.invalid }
        var a = try base.say(language)
        if name == "mmultiscripts" { return try multiscripts(a, language) }
        let lower = ["msub", "msubsup", "munder", "munderover"].contains(name)
        let both = name == "msubsup" || name == "munderover"
        guard children.count == (both ? 3 : name == "msqrt" ? 1 : 2), let last = children.last else { throw Self.invalid }
        let b = name == "msqrt" ? "2" : try children[1].say(language, limit: base.text == "lim")
        let c = both ? try last.say(language) : b
        guard !b.isEmpty, !c.isEmpty, !a.isEmpty || name.hasPrefix("msu") else { throw Self.invalid }
        let phrase: W
        switch name {
        case "mfrac":
            let short = children.allSatisfy(\.simpleTerm) || base.isDerivative(over: last)
            phrase = stacked ? .choose(a, b) : short ? .simple(a, b) : .fraction(a, b)
        case "msqrt", "mroot":
            let root: W = b == "2" ? .squareRoot(a) : b == "3" ? .cubeRoot(a) : .root(b, a)
            return (base.compound ? W.endRoot(root.words(language)) : root).words(language)
        case "msub", "msup", "msubsup", "munder", "mover", "munderover":
            if a.isEmpty { return both ? c + " " + b : b }
            // The inner accent gathers the terms. Only the outer node labels them.
            if braced { return a }
            if base.braced, name == "munder" || name == "mover" { return W.labelled(a, b).words(language) }
            // A grouped base may have no printed fence in the MathML.
            if base.needsGrouping {
                a = W.sign("(").words(language) + " " + a + " " + W.sign(")").words(language)
            }
            if base.text == "lim" && lower && !both { return W.limitAs(b).words(language) }
            if ["∑", "∏", "∫", "lim"].contains(base.text) {
                phrase = both ? .bounds(a, b, c) : lower ? .lower(a, b) : .upper(a, b)
            } else if name == "mover" || name == "munder" {
                switch last.text {
                case "^", "ˆ", "\u{302}": phrase = .hat(a)
                case "¯", "‾", "_", "\u{305}", "\u{332}": phrase = .bar(a)
                case "~", "˜", "\u{303}": phrase = .tilde(a)
                case "˙", ".", "\u{307}": phrase = .dot(a)
                case "→", "\u{20D7}": phrase = .vector(a)
                default: return a + " " + b
                }
            } else {
                return indexed(a, lower: lower ? (children[1], b) : nil, upper: !lower || both ? (last, c) : nil, language)
            }
        default: throw Self.invalid
        }
        return phrase.words(language)
    }

    /// A double or triple prime can arrive as one sign or a run of primes.
    static let primes = ["″": 2, "′′": 2, "''": 2, "‴": 3, "′′′": 3, "'''": 3]

    /// Close a long index before reading a power, or the next factor.
    func indexed(_ base: String, lower: (Self, String)?, upper: (Self, String)?, _ language: String) -> String {
        var a = base
        if let (part, b) = lower, !b.isEmpty {
            a = W.sub(a, b).words(language)
            if part.compound { a = W.endSub(a).words(language) }
        }
        guard let (part, c) = upper, !c.isEmpty else { return a }
        if part.text == "∘" { return a + " " + W.sign("°").words(language) }
        let suffix = part.children.last?.text ?? part.text
        if Self.primes[suffix] != nil || ["′", "'", "°", "+", "−", "-"].contains(suffix) {
            return a + " " + c
        }
        let power: W = c == "2" ? .squared(a) : c == "3" ? .cubed(a) : .power(a, c)
        return (part.compound ? W.endPower(power.words(language)) : power).words(language)
    }

    /// Read left pairs from the top and right pairs like ordinary indices.
    func multiscripts(_ base: String, _ language: String) throws -> String {
        let split = prescripts ?? children.count
        guard split > 0, split % 2 == 1, (children.count - split).isMultiple(of: 2) else { throw Self.invalid }
        var a = base, left = ""
        for i in stride(from: 1, to: children.count, by: 2) {
            let low = children[i], high = children[i + 1]
            let b = try low.say(language), c = try high.say(language)
            if i < split { a = indexed(a, lower: (low, b), upper: (high, c), language) }
            else { left += c + " " + b + " " }
        }
        return (left + a).whitespaceCollapsed
    }

    /// Consume only unambiguous applications and matching fences. Juxtaposed factors stay separate.
    func row(_ language: String, limit: Bool) throws -> String {
        // A flat sequence of numbers, single letters and arithmetic signs
        // cannot hold a function call, fences or a table.
        if children.allSatisfy({ $0.name == "mn" || ($0.name == "mi" && $0.text.utf8.count == 1)
            || ($0.name == "mo" && ["+", "−", "=", "-"].contains($0.text)) }) {
            return try children.map { try $0.say(language) }.joined(separator: " ")
        }
        var parts = rowTerms[...]
        var result: [String] = [], functions: [String] = []
        while let part = parts.popFirst() {
            let sign = part.text
            var word: String
            if limit, sign == "→", !parts.isEmpty, let left = result.popLast(), let right = parts.popFirst() {
                word = try W.approach(left, right.say(language)).words(language)
            } else if sign == "{", let table = parts.first, table.name == "mtable" {
                word = try table.table(language, cases: true)
                parts = parts.dropFirst()
            } else if let next = parts.first, let end = parts.dropFirst().first,
                      (next.stacked && ((sign == "(" && end.text == ")") || (sign == "[" && end.text == "]")))
                        || (["|", "∣"].contains(sign) && sign == end.text) {
                let words = try next.say(language)
                word = next.stacked ? words : W.absolute(words).words(language)
                parts = parts.dropFirst(2)
            } else {
                let a = try part.say(language)
                let explicit = parts.first?.text == "\u{2061}"
                if explicit { parts = parts.dropFirst() }
                let single = parts.first?.text == "(" && parts.dropFirst(2).first?.text == ")"
                let name = ["msup", "msub", "msubsup"].contains(part.name) ? part.firstToken : sign
                let function = Equation.shortNames.contains(name) && !["lim", "if", "mod"].contains(name)
                    && (parts.first?.name != "mo" || ["(", "−", "-", "|", "∣"].contains(parts.first?.text ?? ""))
                if !parts.isEmpty, explicit || function || (single && ["f", "g", "h"].contains(sign)) {
                    // Resolve a nested call or a pair of bars before applying
                    // the outer function. A long flat row never recurses.
                    guard single, let argument = parts.dropFirst().first else { functions.append(a); continue }
                    word = try W.apply(a, argument.say(language)).words(language)
                    parts = parts.dropFirst(3)
                } else { word = a }
            }
            while let function = functions.popLast() { word = W.apply(function, word).words(language) }
            result.append(word)
        }
        return result.joined(separator: " ")
    }

    /// The same leading relation as in Equation.table joins cells without a row announcement.
    func table(_ language: String, cases: Bool) throws -> String {
        let aligned = children.contains { $0.children.dropFirst().contains { Equation.beginsRelation($0.firstToken) } }
        guard children.allSatisfy({ $0.name == "mtr" }) else { throw Self.invalid }
        let cells = try children.map { row in try row.children.map { try $0.say(language) } }
        let filled = Equation.filledColumns(cells)
        let rows = cells.enumerated().map { index, row in
            let words = row.indices.filter(filled.contains).map { row[$0] }.joined(separator: aligned ? " " : ", ")
            let number = String(index + 1)
            return cases ? W.branch(number, words).words(language) : aligned ? words : W.row(number, words).words(language)
        }
        let body = rows.joined(separator: "; ")
        return cases || aligned ? body : W.matrix(String(rows.count), String(filled.count), body).words(language)
    }
}

/// Keep whole mathematical phrases together so each language can order its operands.
private enum EquationSpeechWording {
    case sign(String)
    case approach(String, String), labelled(String, String)
    case squared(String), cubed(String), endPower(String), endSub(String), squareRoot(String), cubeRoot(String)
    case endRoot(String), limitAs(String), absolute(String), hat(String), bar(String), tilde(String), dot(String)
    case vector(String)
    case simple(String, String), fraction(String, String), choose(String, String), power(String, String)
    case sub(String, String), root(String, String), lower(String, String), upper(String, String)
    case apply(String, String), row(String, String), branch(String, String)
    case bounds(String, String, String), matrix(String, String, String)

    /// Unlisted signs stay literal, even between two known operators.
    func words(_ language: String) -> String {
        switch self {
        // Translators: Spoken math. Addition
        case .sign("+"): InterfaceText.line("equationSpeech.plus", "plus", language: language)
        // Translators: Spoken math. Subtraction or a negative number
        case .sign("-"), .sign("−"): InterfaceText.line("equationSpeech.minus", "minus", language: language)
        // Translators: Spoken math. Two possible signs
        case .sign("±"): InterfaceText.line("equationSpeech.plusMinus", "plus or minus", language: language)
        // Translators: Spoken math. Multiplication
        case .sign("×"), .sign("⋅"), .sign("·"): InterfaceText.line("equationSpeech.times", "times", language: language)
        // Translators: Spoken math. Division sign or slash
        case .sign("÷"), .sign("/"): InterfaceText.line("equationSpeech.divide", "divided by", language: language)
        // Translators: Spoken math. Equality
        case .sign("="): InterfaceText.line("equationSpeech.equals", "equals", language: language)
        // Translators: Spoken math. Inequality
        case .sign("≠"): InterfaceText.line("equationSpeech.unequal", "not equal to", language: language)
        // Translators: Spoken math. Strict inequality
        case .sign("<"): InterfaceText.line("equationSpeech.less", "less than", language: language)
        // Translators: Spoken math. Strict inequality
        case .sign(">"): InterfaceText.line("equationSpeech.more", "greater than", language: language)
        // Translators: Spoken math. Non-strict inequality
        case .sign("≤"), .sign("⩽"): InterfaceText.line("equationSpeech.atMost", "less than or equal to", language: language)
        // Translators: Spoken math. Non-strict inequality
        case .sign("≥"), .sign("⩾"): InterfaceText.line("equationSpeech.atLeast", "greater than or equal to", language: language)
        // Translators: Spoken math. Approximation
        case .sign("≈"): InterfaceText.line("equationSpeech.approx", "approximately equal to", language: language)
        // Translators: Spoken math. Proportionality
        case .sign("∝"): InterfaceText.line("equationSpeech.proportional", "proportional to", language: language)
        // Translators: Spoken math. Arrow between terms
        case .sign("→"): InterfaceText.line("equationSpeech.arrow", "goes to", language: language)
        // Translators: Spoken math. In a limit. %1$@ variable, %2$@ target.
        case .approach(let a, let b): InterfaceText.line("equationSpeech.approach", "\(a) approaches \(b)", language: language)
        // Translators: Spoken math. Logical implication
        case .sign("⇒"), .sign("⟹"): InterfaceText.line("equationSpeech.implies", "implies", language: language)
        // Translators: Spoken math. Set membership
        case .sign("∈"): InterfaceText.line("equationSpeech.member", "in", language: language)
        // Translators: Spoken math. Negated membership
        case .sign("∉"): InterfaceText.line("equationSpeech.notMember", "not in", language: language)
        // Translators: Spoken math. Union of sets
        case .sign("∪"): InterfaceText.line("equationSpeech.union", "union", language: language)
        // Translators: Spoken math. Intersection of sets
        case .sign("∩"): InterfaceText.line("equationSpeech.intersect", "intersect", language: language)
        // Translators: Spoken math. Set inclusion
        case .sign("⊂"), .sign("⊆"): InterfaceText.line("equationSpeech.subset", "subset of", language: language)
        // Translators: Spoken math. Universal quantifier
        case .sign("∀"): InterfaceText.line("equationSpeech.all", "for all", language: language)
        // Translators: Spoken math. Existential quantifier
        case .sign("∃"): InterfaceText.line("equationSpeech.exists", "there is", language: language)
        // Translators: Spoken math. Infinity sign
        case .sign("∞"): InterfaceText.line("equationSpeech.infinity", "infinity", language: language)
        // Translators: Spoken math. After a number or variable
        case .sign("!"): InterfaceText.line("equationSpeech.factorial", "factorial", language: language)
        // Translators: Spoken math. Mark after a variable
        case .sign("′"), .sign("'"): InterfaceText.line("equationSpeech.prime", "prime", language: language)
        // Translators: Spoken math. Unit of angle
        case .sign("°"): InterfaceText.line("equationSpeech.degrees", "degrees", language: language)
        // Translators: Spoken math. Start of a group
        case .sign("("): InterfaceText.line("equationSpeech.open", "open parenthesis", language: language)
        // Translators: Spoken math. End of a group
        case .sign(")"): InterfaceText.line("equationSpeech.close", "close parenthesis", language: language)
        // Translators: Spoken math. Start of a group
        case .sign("["): InterfaceText.line("equationSpeech.openSquare", "open bracket", language: language)
        // Translators: Spoken math. End of a group
        case .sign("]"): InterfaceText.line("equationSpeech.closeSquare", "close bracket", language: language)
        // Translators: Spoken math. Start of a group
        case .sign("{"): InterfaceText.line("equationSpeech.openBrace", "open brace", language: language)
        // Translators: Spoken math. End of a group
        case .sign("}"): InterfaceText.line("equationSpeech.closeBrace", "close brace", language: language)
        // Translators: Spoken math. Trigonometric function
        case .sign("sin"): InterfaceText.line("equationSpeech.sine", "sine", language: language) // l10n: no (MathML name)
        // Translators: Spoken math. Trigonometric function
        case .sign("cos"): InterfaceText.line("equationSpeech.cosine", "cosine", language: language) // l10n: no (MathML name)
        // Translators: Spoken math. Trigonometric function
        case .sign("tan"): InterfaceText.line("equationSpeech.tangent", "tangent", language: language) // l10n: no (MathML name)
        // Translators: Spoken math. Logarithm
        case .sign("log"): InterfaceText.line("equationSpeech.logarithm", "log", language: language) // l10n: no (MathML name)
        // Translators: Spoken math. Logarithm to base e
        case .sign("ln"): InterfaceText.line("equationSpeech.naturalLog", "natural log", language: language) // l10n: no (MathML name)
        // Translators: Spoken math. Summation
        case .sign("∑"): InterfaceText.line("equationSpeech.sum", "sum", language: language)
        // Translators: Spoken math. Product over an index
        case .sign("∏"): InterfaceText.line("equationSpeech.product", "product", language: language)
        // Translators: Spoken math. Integration
        case .sign("∫"): InterfaceText.line("equationSpeech.integral", "integral", language: language)
        // Translators: Spoken math. Partial differential sign before a variable.
        case .sign("∂"): InterfaceText.line("equationSpeech.partial", "partial", language: language)
        // Translators: Spoken math. Limit without bounds
        case .sign("lim"): InterfaceText.line("equationSpeech.limit", "limit", language: language) // l10n: no (MathML name)
        // Translators: Spoken math. Simple fraction. %1$@ numerator, %2$@ denominator.
        case .simple(let a, let b): InterfaceText.line("equationSpeech.simple", "\(a) over \(b)", language: language)
        // Translators: Spoken math. Grouped fraction. %1$@ numerator, %2$@ denominator.
        case .fraction(let a, let b): InterfaceText.line("equationSpeech.fraction", "fraction \(a), over \(b), end fraction", language: language)
        // Translators: Spoken math. Binomial. %1$@ total, %2$@ chosen.
        case .choose(let a, let b): InterfaceText.line("equationSpeech.choose", "\(a) choose \(b)", language: language)
        // Translators: Spoken math. Square. %@ base.
        case .squared(let a): InterfaceText.line("equationSpeech.squared", "\(a) squared", language: language)
        // Translators: Spoken math. Cube. %@ base.
        case .cubed(let a): InterfaceText.line("equationSpeech.cubed", "\(a) cubed", language: language)
        // Translators: Spoken math. Power. %1$@ base, %2$@ exponent.
        case .power(let a, let b): InterfaceText.line("equationSpeech.power", "\(a) to the power of \(b)", language: language)
        // Translators: Spoken math. End of a long power. %@ whole power.
        case .endPower(let a): InterfaceText.line("equationSpeech.endPower", "\(a) end power", language: language)
        // Translators: Spoken math. Index. %1$@ base, %2$@ subscript.
        case .sub(let a, let b): InterfaceText.line("equationSpeech.sub", "\(a) sub \(b)", language: language)
        // Translators: Spoken math. End of a long index. %@ indexed term.
        case .endSub(let a): InterfaceText.line("equationSpeech.endSub", "\(a) end sub", language: language)
        // Translators: Spoken math. Square root. %@ radicand.
        case .squareRoot(let a): InterfaceText.line("equationSpeech.squareRoot", "square root of \(a)", language: language)
        // Translators: Spoken math. Cube root. %@ radicand.
        case .cubeRoot(let a): InterfaceText.line("equationSpeech.cubeRoot", "cube root of \(a)", language: language)
        // Translators: Spoken math. Root. %1$@ degree, %2$@ radicand.
        case .root(let a, let b): InterfaceText.line("equationSpeech.root", "root \(a) of \(b)", language: language)
        // Translators: Spoken math. End of a long root. %@ whole root.
        case .endRoot(let a): InterfaceText.line("equationSpeech.endRoot", "\(a) end root", language: language)
        // Translators: Spoken math. Bounded operator. %1$@ name, %2$@ lower, %3$@ upper.
        case .bounds(let a, let b, let c): InterfaceText.line("equationSpeech.bounds", "\(a) from \(b) to \(c) of", language: language)
        // Translators: Spoken math. Operator. %1$@ name, %2$@ lower bound.
        case .lower(let a, let b): InterfaceText.line("equationSpeech.lower", "\(a) from \(b) of", language: language)
        // Translators: Spoken math. Operator. %1$@ name, %2$@ upper bound.
        case .upper(let a, let b): InterfaceText.line("equationSpeech.upper", "\(a) to \(b) of", language: language)
        // Translators: Spoken math. Limit. %@ approach condition.
        case .limitAs(let a): InterfaceText.line("equationSpeech.limitAs", "limit as \(a) of", language: language)
        // Translators: Spoken math. Function. %1$@ name, %2$@ argument.
        case .apply(let a, let b): InterfaceText.line("equationSpeech.apply", "\(a) of \(b)", language: language)
        // Translators: Spoken math. Absolute value. %@ operand.
        case .absolute(let a): InterfaceText.line("equationSpeech.absolute", "absolute value of \(a)", language: language)
        // Translators: Spoken math. Matrix. %1$@ height, %2$@ width, %3$@ entries.
        case .matrix(let a, let b, let c): InterfaceText.line("equationSpeech.matrix", "\(a) by \(b) matrix, \(c); end matrix", language: language)
        // Translators: Spoken math. Matrix. %1$@ row number, %2$@ entries.
        case .row(let a, let b): InterfaceText.line("equationSpeech.row", "row \(a): \(b)", language: language)
        // Translators: Spoken math. Piecewise function. %1$@ case number, %2$@ terms.
        case .branch(let a, let b): InterfaceText.line("equationSpeech.branch", "case \(a): \(b)", language: language)
        // Translators: Spoken math. Accent. %@ base.
        case .hat(let a): InterfaceText.line("equationSpeech.hat", "\(a) hat", language: language)
        // Translators: Spoken math. Horizontal bar. %@ base.
        case .bar(let a): InterfaceText.line("equationSpeech.bar", "\(a) bar", language: language)
        // Translators: Spoken math. Tilde. %@ base.
        case .tilde(let a): InterfaceText.line("equationSpeech.tilde", "\(a) tilde", language: language)
        // Translators: Spoken math. Time derivative. %@ base.
        case .dot(let a): InterfaceText.line("equationSpeech.dot", "\(a) dot", language: language)
        // Translators: Spoken math. Arrow over a vector. %@ base.
        case .vector(let a): InterfaceText.line("equationSpeech.vector", "vector \(a)", language: language)
        // Translators: Spoken math. %1$@ terms, %2$@ label on the brace.
        case .labelled(let a, let b): InterfaceText.line("equationSpeech.labelled", "\(a), labelled \(b)", language: language)
        case .sign(let other): other
        }
    }
}
