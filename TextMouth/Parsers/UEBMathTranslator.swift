import Foundation

/// Stored Presentation MathML to six-dot Unified English Braille. GTM refers
/// to ICEB's Guidelines for Technical Material (2014, §3 revised October 2018,
/// §1.7 July 2025) and RUEB to The Rules of Unified English Braille (2024).
package struct UEBMathTranslator {
    private typealias Frame = EquationReader.Frame
    private struct Unsupported: Error {}

    /// A word starts at offset zero. A division precedes any indicator
    /// that has to travel with the first sign on the next line.
    package enum Break: Equatable, Sendable {
        case comparison, sequence
        case division(rank: Int, continuation: Bool)
    }
    package typealias Breaks = [Int: Break]
    package typealias Word = (cells: String, breaks: Breaks, printWord: String?, terminator: String)

    /// Just the cells, for checking a transcription against a printed example.
    package static func braille(_ mathML: Data, contracted: Bool) -> String? {
        translation(mathML, contracted: contracted)?.map { $0.cells + $0.terminator }.joined(separator: "⠀")
    }

    /// Keep the ordinary reading if any part cannot be transcribed.
    package static func translation(_ mathML: Data, contracted: Bool) -> [Word]? {
        guard let root = EquationXML.parsed(mathML, forSpeech: true)?.reader.root else { return nil }
        var writer = Self()
        guard (try? writer.emit(root)) != nil else { return nil }
        return writer.render(contracted: contracted)
    }

    /// Keep the print letters until we know if contractions are allowed.
    private enum Kind {
        case blank, latin, function, text, typeform, number, sign, punctuation
        case open, close, group, end, operation, comparison, line, script
        var letters: Bool { self == .latin || self == .function || self == .text }
    }
    private typealias Part = (value: String, kind: Kind, needsGrade1: Bool)
    private var parts: [Part] = []

    /// A trailing ! in the tables flags a sign with a contracted meaning (GTM 11.3).
    private mutating func add(_ value: String, _ kind: Kind = .sign, spaced: Bool = false) {
        if spaced { add("", .blank) }
        if kind == .blank && parts.last?.kind == .blank { return }
        let marked = value.last == "!"
        parts.append((marked ? String(value.dropLast()) : value, kind, marked))
        if spaced { add("", .blank) }
    }

    /// Read alternating print signs and their braille.
    private static func signTable(_ text: String) -> [String: String] {
        let fields = text.unicodeScalars.split(separator: " ")
        var table: [String: String] = [:]
        for i in stride(from: 0, to: fields.count - 1, by: 2) { table[String(fields[i])] = String(fields[i + 1]) }
        return table
    }

    /// ASCII letters a-z -> UEB cells (RUEB 1.1) and digits 0-9 (RUEB 6.1).
    private static let letterCells = Dictionary(uniqueKeysWithValues: zip("abcdefghijklmnopqrstuvwxyz", "⠁⠃⠉⠙⠑⠋⠛⠓⠊⠚⠅⠇⠍⠝⠕⠏⠟⠗⠎⠞⠥⠧⠺⠭⠽⠵".map(String.init)))
    private static let digitCells = Dictionary(uniqueKeysWithValues: zip("1234567890.,/ ", "⠁⠃⠉⠙⠑⠋⠛⠓⠊⠚⠲⠂⠌⠐".map(String.init)))

    // GTM 11.7. Variant forms share their Greek letter's cell.
    private static let greek = signTable(
        "α ⠁ β ⠃ γ ⠛ δ ⠙ ε ⠑ ϵ ⠑ ζ ⠵ η ⠱ θ ⠹ ϑ ⠹ ι ⠊ κ ⠅ λ ⠇ μ ⠍ µ ⠍ ν ⠝ ξ ⠭ ο ⠕ π ⠏ ϖ ⠏ ρ ⠗ ϱ ⠗ σ ⠎ ς ⠎ τ ⠞ υ ⠥ φ ⠋ ϕ ⠋ χ ⠯ ψ ⠽ ω ⠺" // l10n: no (Greek braille cells)
    )

    /// Signs of operation, unspaced by default (GTM 3 [2018], GTM 6.3, 10, 11).
    private static let operationSigns = signTable(
        "+ ⠐⠖ - ⠐⠤ − ⠐⠤ × ⠐⠦ ⨯ ⠐⠦ ⋅ ⠐⠲ · ⠐⠲ ∙ ⠐⠲ ÷ ⠐⠌ ± ⠸⠖ ∓ ⠸⠤ : ⠒ ∶ ⠒ ∘ ⠐⠴ ∗ ⠐⠔ * ⠐⠔ / ⠸⠌ ∪ ⠨⠖ ∩ ⠨⠦ ∨ ⠈⠖ ∧ ⠈⠦"
    )

    /// Signs of comparison and arrows, spaced on baseline and unspaced in scripts (GTM 3 [2018], 10, 13, 16).
    private static let comparisonSigns = signTable(
        "= ⠐⠶ ≠ ⠐⠶⠈⠱ < ⠈⠣ > ⠈⠜ ≤ ⠸⠈⠣ ⩽ ⠸⠈⠣ ≥ ⠸⠈⠜ ⩾ ⠸⠈⠜ ≪ ⠨⠈⠣ ≫ ⠨⠈⠜ ≡ ⠸⠿ ⦀ ⠼⠸⠇ ⫴ ⠼⠸⠇ ⫼ ⠼⠸⠇ "
        + "∼ ⠈⠔ ~ ⠈⠔ ≃ ⠸⠔ ≈ ⠘⠔ ≉ ⠘⠔⠈⠱ ≅ ⠐⠸⠔ ≑ ⠨⠐⠶ ≏ ⠘⠐⠶ ∝ ⠸⠐⠶ ∷ ⠒⠒ ∥ ⠼⠇ ⊥ ⠼⠤ ⟂ ⠼⠤ "
        + "∈ ⠘⠑ ∉ ⠘⠑⠈⠱ ∋ ⠈⠘⠑ ⊂ ⠘⠣ ⊃ ⠘⠜ ⊆ ⠸⠘⠣ ⊇ ⠸⠘⠜ ⊊ ⠨⠘⠣ ⊋ ⠨⠘⠜ ⊲ ⠈⠸⠣ ⊳ ⠈⠸⠜ ⊴ ⠸⠸⠣ ⊵ ⠸⠸⠜ "
        + "⊢ ⠸⠒ ⊣ ⠈⠸⠒ ⊨ ⠘⠸⠒ ⫤ ⠨⠸⠒ "
        + "⟶ ⠳⠒⠒⠒⠕! ⟵ ⠳⠒⠒⠒⠪! ⟷ ⠳⠺⠒⠒⠒⠗⠕! ⟹ ⠳⠶⠶⠶⠕! ⟸ ⠳⠶⠶⠶⠪! ⟺ ⠳⠺⠶⠶⠶⠗⠕! "
        + "⇀ ⠳⠈⠗⠕! → ⠳⠕! ← ⠳⠪! ↑ ⠳⠬! ↓ ⠳⠩! ↗ ⠳⠎! ↘ ⠳⠣! ↖ ⠳⠱! ↙ ⠳⠜! ⇒ ⠳⠶⠶⠕! ⇐ ⠳⠶⠶⠪! "
        + "↔ ⠳⠺⠗⠕! ⇔ ⠳⠺⠶⠶⠗⠕! ↦ ⠳⠳⠗⠕! ⇄ ⠳⠕⠻⠳⠪! ⇋ ⠳⠈⠗⠪⠻⠳⠠⠗⠕! ⇌ ⠘⠸⠶ ⥂ ⠐⠸⠶ ⥄ ⠈⠸⠶"
    )

    /// Standalone, prefix, and postfix symbols (GTM 2.10, 10, 11; RUEB 3.11, 3.15).
    private static let miscSymbols = signTable(
        "∞ ⠼⠿ ∅ ⠈⠚ ¬ ⠈⠹ ∀ ⠘⠁ ∃ ⠘⠢ ∂ ⠈⠙ ∇ ⠘⠙ ∫ ⠮! ∮ ⠈⠮ ∑ ⠠⠨⠎ ∏ ⠠⠨⠏ ∴ ⠠⠡! ∵ ⠈⠌ "
        + "∠ ⠸⠪ ∡ ⠨⠸⠪ ⦜ ⠼⠸⠪ ⊾ ⠼⠸⠪ % ⠨⠴ ° ⠘⠚ ′ ⠶! ″ ⠶⠶! ‴ ⠶⠶⠶! ¢ ⠈⠉ $ ⠈⠎ £ ⠈⠇ € ⠈⠑ ¥ ⠈⠽ Å ⠠⠘⠫⠁ \\ ⠸⠡ & ⠈⠯ @ ⠈⠁ # ⠸⠹"
    )

    // An isolated letter before an exclamation mark can be read as a
    // wordsign, even when the mark means factorial (RUEB 2.6.3).
    private static let punctuation = ["!": "⠖", "…": "⠲⠲⠲", "⋯": "⠲⠲⠲", ".": "⠲", "?": "⠦", ",": "⠂", ";": "⠆", "\u{2063}": "⠂"]

    /// Grouping fences (GTM 5).
    private static let openFences = ["(": "⠐⠣", "[": "⠨⠣", "{": "⠸⠣", "⟨": "⠈⠣", "〈": "⠈⠣"]
    private static let closeFences = [")": "⠐⠜", "]": "⠨⠜", "}": "⠸⠜", "⟩": "⠈⠜", "〉": "⠈⠜"]

    /// Function names and Grade 2 contracted forms outside Grade 1 mode (GTM 9.3–9.8, RUEB 10.6.5, 10.12).
    private static let functionContracted = signTable(
        "sin ⠎⠔ sinh ⠎⠔⠓ cosh ⠉⠕⠩ sech ⠎⠑⠡ cosech ⠉⠕⠎⠑⠡ csch ⠉⠎⠡ coth ⠉⠕⠹ arcsin ⠜⠉⠎⠔ arccos ⠜⠉⠉⠕⠎ arctan ⠜⠉⠞⠁⠝ arcsec ⠜⠉⠎⠑⠉ arccosec ⠜⠉⠉⠕⠎⠑⠉ arccot ⠜⠉⠉⠕⠞ min ⠍⠔ inf ⠔⠋ arg ⠜⠛ ker ⠅⠻" // l10n: no (UEB function contractions)
    )
    private static let functionNames = Set(functionContracted.keys).union(
        "cos tan cot sec csc cosec tanh log ln lg exp lim limit lm lt max sup det dim mod gcd cis re im pr prob".split(separator: " ").map(String.init) // l10n: no (math function names)
    )

    /// RUEB 10.9 and Appendix 1. The 49 all-letter shortforms and the
    /// listed compounds which also use only letters can collide with a
    /// product. An internal shortform needs word mode. Three exclude s.
    private static func products(_ codes: String) -> Set<String> {
        let terms = codes.split(separator: " ").map(String.init)
        return Set(terms + terms.filter { !["ab", "alm", "hm"].contains($0) }.map { $0 + "s" })
    }
    private static let shortforms = products(
        "ab abv ac acr af afn afw ag al alm alr alt alw bl brl cd dcl dclg dcv dcvg ei fr gd grt hm hmf imm ll lr myf nec nei pd qk rcv rcvg rjc rjcg sd td tgr tm tn wd xf xs yr yrf yrvs " // l10n: no (UEB shortforms)
        + "abface abturn acly afbattle afburn afclap afdamp afdeck afgame aflife aflives afntea afpiece afplay afsale aftax aftaxes aftea cda dcld dclr dcvd dcvr gdafn gdie gdun gdy hmbo hmboes immly qkie qky rcvd rcvr rjcd rjcgly rjcr wda" // l10n: no (initial shortforms)
    )
    private static let internalShortforms = products(
        "bloodlr boyfr colorbl defr feelgd gadab galfr girlfr guyfr hatelr illpd knockab ladyfr layab lovelr manfr midafn missd newslr poorlypd prcv prcvg prcvr prepd purbl purblly relr repd runab turnab " // l10n: no (internal shortforms)
        + "unac unacly unblfold undcl undcld undcv undcvd undcvg undcvr unfr unfrly unnec unpd unqk unrcvd unrepd unrjc unrjcd unrjcg unrjcgly unrjcr unsd walkab wellpd womanfr" // l10n: no (internal shortforms)
    )
    /// GTM 1.7.5. A word can change the indicators for its whole expression.
    /// Admit short labels and known units. Leave longer prose to liblouis.
    private static let units = Set("mph kph rpm lbs tsp tbsp mol mmol kcal kwh khz mhz kpa mpa hpa mmhg".split(separator: " ").map(String.init)) // l10n: no (unit abbreviations, RUEB 10.12.1)
    private static let contractedPairs = Set("as be do go it of so us ch gh sh th wh ed er ou ow st ar en in".split(separator: " ").map(String.init)) // l10n: no (RUEB 10.1–6)

    // MARK: Reading the tree

    /// Flatten rows without disturbing the arguments of fractions and scripts.
    private func flattened(_ nodes: [Frame]) -> [Frame] {
        let row = nodes.flatMap { $0.name == "mrow" ? flattened($0.children) : [$0] }
        // RUEB 6.6. Across separate tokens only join groups of three
        // digits. Other spaces may separate independent numbers.
        return row.reduce(into: [Frame]()) { result, next in
            let i = result.count - 2
            guard i >= 0, next.name == "mn", result[i].name == "mn", unitSpace(result[i + 1]),
                  next.text.wholeMatch(of: /[0-9]{3}(?:\s+[0-9]{3})*/) != nil,
                  result[i].text.wholeMatch(of: /(?:[0-9]{1,3}|[0-9]*[.,][0-9]{3})(?:\s+[0-9]{3})*/) != nil
            else { result.append(next); return }
            result.removeLast()
            result[i].text += " " + next.text
        }
    }

    /// GTM 6.1. Only unsigned decimals can share a numeric fraction line.
    private func decimal(_ node: Frame) -> String? {
        if node.name == "mrow" {
            let row = flattened(node.children)
            return row.count == 1 ? decimal(row[0]) : nil
        }
        return node.name == "mn" || node.name == "mi" ? number(node.text) : nil
    }

    /// Dot 5 and the digit after a numeric space form one sign (RUEB 6.6.1).
    private func number(_ text: String) -> String? {
        let s = text.whitespaceCollapsed
        return s.wholeMatch(of: /[.,]*[0-9][0-9.,]*(?: [0-9][0-9.,]*)*/) == nil ? nil : s
    }

    /// Roots have their own terminators. Fractions with a line take either
    /// one numeric indicator or general fraction indicators (GTM 6, 8, 11.5.3).
    private mutating func emit(_ node: Frame, script: Bool = false) throws {
        let children = node.children
        switch node.name {
        case "math", "mrow": try row(children, script: script)
        case "mfrac" where children.count == 2:
            if node.options["type"] == "noBar" {
                try item(children[0], script: script)
                add("⠻!", .line)
                try item(children[1], script: script)
            } else if let top = decimal(children[0]), let bottom = decimal(children[1]) {
                add(top + "/" + bottom, .number)
            } else {
                add("⠷!", .group)
                try emit(children[0], script: script)
                add("⠨⠌", .line)
                try emit(children[1], script: script)
                add("⠾!", .end)
            }
        case "msqrt" where !children.isEmpty, "mroot" where children.count == 2:
            add("⠩!", .group)
            if node.name == "mroot" {
                add("⠔!", .script)
                try item(children[1])
                try emit(children[0], script: script)
            } else { try row(children, script: script) }
            add("⠬!", .end)
        case "msub", "msup", "msubsup", "munder", "mover", "munderover", "mmultiscripts":
            try scripts(node, script: script)
        case "mspace": if node.options["width"]?.hasPrefix("-") != true { add("", .blank) }
        case "mi", "mn", "mo", "mtext": try token(node, script: script)
        default: throw Unsupported() // In particular, spatial matrices and systems (GTM 15).
        }
    }

    /// A positive mspace becomes blank mtext in the saved equation.
    private func unitSpace(_ part: Frame) -> Bool {
        part.name == "mspace" && part.options["width"]?.hasPrefix("-") != true
            || part.name == "mtext" && !part.text.isEmpty && part.text.allSatisfy(\.isWhitespace)
    }

    /// Spacing depends on neighbours. Only sibling identifiers can share
    /// capital word mode (GTM 1.6), never the base of an adjacent modifier.
    private mutating func row(_ children: [Frame], script: Bool) throws {
        let flat = flattened(children)
        var braces = 0, inBars = false
        for (i, child) in flat.enumerated() {
            let start = parts.count
            if child.name == "mo" {
                if child.text == "{" { braces += 1; inBars = false }
                if child.text == "}" { braces -= 1 }
                // GTM 10. Space the bar in a set definition, not absolute values.
                if ["|", "∣"].contains(child.text) {
                    let divides = braces > 0 && !inBars && flat[(i + 1)...].first { ["|", "∣", "}"].contains($0.text) }?.text == "}"
                    if !divides { inBars.toggle() }
                    add("⠸⠳", divides ? .comparison : .sign, spaced: divides)
                    continue
                }
                // GTM 3.1.5 allows spaces either side of a spaced quantity and unit.
                let spaced = !script && i > 0 && (
                    (i >= 3 && flat[i - 3].name == "mn" && unitSpace(flat[i - 2]) && flat[i - 1].name == "mtext")
                    || (i + 3 < flat.count && flat[i + 1].name == "mn" && unitSpace(flat[i + 2]) && flat[i + 3].name == "mtext")
                )
                try token(child, script: script, spaced: spaced)
            } else if child.name == "mi" {
                try token(child, script: script, joins: i > 0 && flat[i - 1].name == "mi")
            } else { try emit(child, script: script) }
            // Print may attach a superscript just to the last digit of 10.
            // Join adjacent digits, never a mixed number or two indices.
            if i > 0, flat[i - 1].name == "mn", child.name != "mfrac", start > 0, start < parts.count,
               parts[start - 1].kind == .number, parts[start].kind == .number, !parts[start].value.contains("/") {
                let digits = parts.remove(at: start).value
                parts[start - 1].value += digits
            }
        }
    }

    /// A limit may be tagged as an operator, infinity as a number. Preserve
    /// meaningful blanks around text and leave contractible prose to liblouis.
    private mutating func token(_ node: Frame, script: Bool, spaced: Bool = false, joins: Bool = false) throws {
        guard node.children.isEmpty else { throw Unsupported() }
        let raw = node.text, text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if node.name == "mtext", raw.first?.isWhitespace == true { add("", .blank) }
        defer { if node.name == "mtext", raw.last?.isWhitespace == true { add("", .blank) } }
        let op = node.name == "mo"
        if text.isEmpty || ["\u{2061}", "\u{2062}", "\u{2064}"].contains(text) { return }
        if let number = decimal(node) { add(number, .number); return }
        // A Word number can include its sign or factorial. Neither belongs
        // on a numeric fraction line, so decimal(_:) excludes both.
        if node.name == "mn", let first = text.first, "+-−".contains(first) || text.last == "!" {
            let signed = "+-−".contains(first), factorial = text.last == "!"
            let digits = text.dropFirst(signed ? 1 : 0).dropLast(factorial ? 1 : 0)
            guard let value = number(String(digits)) else { throw Unsupported() }
            if signed { add(first == "+" ? "⠐⠖" : "⠐⠤", .operation) }
            add(value, .number)
            if factorial { add("⠖", .punctuation) }
            return
        }
        if let cells = Self.miscSymbols[text] { add(cells); return }
        // Layout space before punctuation must not strand it on the next line.
        if let cells = Self.punctuation[text] {
            if [".", ",", ";"].contains(text), parts.last?.kind == .blank { parts.removeLast() }
            add(cells, .punctuation)
            if cells == "⠂" || cells == "⠆" { add("", .blank) }
            return
        }
        if op {
            if ["|", "∣"].contains(text) { add("⠸⠳"); return }
            if let cells = Self.openFences[text] { add(cells, cells == "⠈⠣" ? .group : .open); return }
            if let cells = Self.closeFences[text] {
                if parts.last?.kind == .blank { parts.removeLast() }
                add(cells, cells == "⠈⠜" ? .end : .close)
                return
            }
            if let cells = Self.comparisonSigns[text] {
                // A leading tilde negates its operand (GTM 11.1).
                let prefix = ["~", "∼"].contains(text) && [.operation, .comparison, .open, .group, .script, .blank].contains(parts.last?.kind ?? .blank)
                add(cells, prefix ? .sign : .comparison, spaced: !prefix && !script)
                return
            }
            if let cells = Self.operationSigns[text] { add(cells, .operation, spaced: spaced); return }
        }
        if let cell = Self.greek[text.lowercased()] { add((text.first?.isUppercase == true ? "⠠⠨" : "⠨") + cell); return }
        // Encoded vector and set letters retain their distinction from ordinary
        // variables. Restrict compatibility decomposition to these alphabets
        // so no other mathematical symbol is simplified (GTM 1.5, 11.6, 15.6).
        if let scalar = text.unicodeScalars.first, !scalar.isASCII, text.unicodeScalars.count == 1 {
            let bold = (0x1D400...0x1D433).contains(scalar.value)
            if bold || "ℂℍℕℙℚℝℤ".contains(text) { // l10n: no (double-struck set letters)
                add(bold ? "⠘⠆" : "⠈⠆", .typeform)
                add(text.decomposedStringWithCompatibilityMapping, .text)
                return
            }
        }
        let period = text.last == "."
        let word = text == "ⅆ" ? "d" : String(text.dropLast(period ? 1 : 0))
        let lower = word.lowercased(), function = Self.functionNames.contains(lower)
        guard !word.isEmpty, word.allSatisfy({ $0.isASCII && $0.isLetter }),
              node.name == "mi" || node.name == "mtext" || (node.name == "mn" && word.count == 1) || function else { throw Unsupported() }
        if node.name == "mtext", !function, lower.count > 2, !Self.units.contains(lower) { throw Unsupported() }
        // GTM 9.3. Separate function names from lowercase letters.
        if let last = parts.last?.kind, last.letters, word.first?.isLowercase == true,
           function || last == .function { add("", .blank) }
        // A separate in after a number denotes inches. Joined variables
        // i and n must keep both letters.
        let inches = word == "in" && parts.last?.kind == .blank && parts.dropLast().last?.kind == .number
        if joins, !function, parts.last?.kind == .latin { parts[parts.count - 1].value += word }
        else { add(word, function ? .function : node.name == "mi" && !inches ? .latin : .text) }
        if period { add("⠲", .punctuation) }
    }

    /// A script applies to one item. Add grouping only if no existing
    /// pair already spans that item (GTM 7.1, 12.1–2).
    private mutating func item(_ node: Frame, script: Bool = true, force: Bool = false) throws {
        let flat = flattened([node])
        guard let first = flat.first, let last = flat.last else { throw Unsupported() }
        var single = flat.count == 1 && (decimal(first) != nil || (first.children.isEmpty && first.text.count == 1)
            || first.name == "msqrt" || first.name == "mroot" || (first.name == "mfrac" && first.options["type"] != "noBar"))
        if ["(": ")", "[": "]", "{": "}"][first.text] == last.text {
            var depth = 0
            single = flat.dropLast().allSatisfy {
                if $0.text == first.text { depth += 1 }
                if $0.text == last.text { depth -= 1 }
                return depth > 0
            } && depth == 1
        }
        if !single || force { add("⠣!", .group) }
        try emit(node, script: script)
        if !single || force { add("⠜!", .end) }
    }

    /// Special over- and undersigns (GTM 12). A leading comma in BRF
    /// distinguishes the undersign, including bar under (RUEB Appendix 3).
    private static let accents = signTable(
        "¯ ⠱! ‾ ⠱! _ ⠱! \u{305} ⠱! \u{332} ⠱! → ⠘⠱! \u{20D7} ⠘⠱! ˙ ⠘⠲ . ⠘⠲ · ⠘⠲ ⋅ ⠘⠲ \u{307} ⠘⠲ "
        + "~ ⠸⠱ ˜ ⠸⠱ \u{303} ⠸⠱ ^ ⠐⠱! ˆ ⠐⠱! \u{302} ⠐⠱!"
    )

    /// GTM 7.7–7.9 and 16.3. Left indices precede the base. At each
    /// position the lower index comes first. Integral limits use side signs.
    private mutating func scripts(_ node: Frame, script: Bool) throws {
        let args = node.children, name = node.name
        guard let base = args.first, args.count >= 2 else { throw Unsupported() }
        let split = node.prescripts ?? args.count
        if name == "mmultiscripts" {
            guard split > 0, split <= args.count, split % 2 == 1, args.count % 2 == 1 else { throw Unsupported() }
        } else if args.count != (["msubsup", "munderover"].contains(name) ? 3 : 2) { throw Unsupported() }
        let upper = name == "msup" || name == "mover"
        let direct = ["mover", "munder", "munderover"].contains(name) && !["∫", "∮"].contains(base.text)
        let marks = flattened([args[1]])
        let mark = marks.count == 1 ? marks[0].text : ""
        if direct && args.count == 2 {
            let arc = upper && ["⌢", "⌒", "\u{361}"].contains(mark)
            if let cells = arc ? "⠨⠸⠱" : Self.accents[mark] {
                // A dot on the recurring part must not mark the entire number.
                try item(base, script: script, force: parts.last?.kind == .number && decimal(base) != nil)
                // An underbar already has a prefix (GTM 15.6, vector p).
                add(upper ? cells : cells == "⠱!" ? "⠠⠱" : "⠠" + cells)
                return
            }
            if upper && ["¨", "\u{308}"].contains(mark) {
                try item(base, script: script)
                add("⠨⠔", .script)
                add("⠣!", .group)
                add("⠲⠲")
                add("⠜!", .end)
                return
            }
        }
        try levels(args[split...], direct: false, upper: false)
        if direct && !["∑", "∏", "lim", "limit", "lm", "lt"].contains(base.text.lowercased()) {
            try item(base, script: script)
        } else { try emit(base, script: script) }
        // A raised prime or degree is already a postfix sign (GTM 11.5.1, RUEB 3.11).
        if name == "msup" {
            if mark == "°" || mark == "∘" && decimal(base) != nil { add("⠘⠚"); return }
            let prime = mark.replacingOccurrences(of: "'", with: "′")
            if ["′", "″", "‴", "′′", "′′′"].contains(prime) {
                add(String(repeating: "⠶", count: prime == "″" ? 2 : prime == "‴" ? 3 : prime.count) + "!")
                return
            }
        }
        try levels(args[1..<split], direct: direct, upper: upper)
    }

    /// A missing index is <none/> on input and an empty row after import.
    private mutating func levels(_ args: ArraySlice<Frame>, direct: Bool, upper: Bool) throws {
        for (i, operand) in args.enumerated() {
            if operand.name == "none" || (operand.name == "mrow" && operand.children.isEmpty) { continue }
            let up = upper || !i.isMultiple(of: 2)
            add(direct ? (up ? "⠨⠔" : "⠨⠢") : (up ? "⠔!" : "⠢!"), .script)
            try item(operand)
        }
    }

    // MARK: Numeric and grade 1 modes

    private enum Indicator: Equatable { case symbol(Int), word }

    /// A number sets grade 1 for the rest of the sequence. Before it,
    /// count signs which could be read as contractions (RUEB 2.6, 5.7, 6.5).
    private func indicator(_ word: ArraySlice<Part>) -> Indicator? {
        let first = word.firstIndex { $0.kind != .open && $0.kind != .typeform }
        let last = word.lastIndex { $0.kind != .close && $0.kind != .punctuation && $0.value != "⠒" }
        if let i = first, i == last, parts[i].kind.letters {
            let letters = parts[i].value, lower = letters.lowercased()
            if lower.count == 1 { return "aio".contains(lower) ? nil : .symbol(i) }
            // A capital inside a shortform interrupts it. One beside it
            // can leave it intact (RUEB 10.9.3–4).
            let code = letters.allSatisfy(\.isUppercase) ? lower : letters
            let whole = code.dropFirst().allSatisfy(\.isLowercase)
            let anywhere = ["brl", "Brl", "grt", "Grt"] // l10n: no (RUEB 10.9.3 shortforms)
            if whole && Self.internalShortforms.contains(lower) || anywhere.contains(where: code.dropFirst().contains) { return .word }
            if whole && Self.shortforms.contains(lower) || anywhere.contains(where: code.hasPrefix) { return .symbol(i) }
            if code.dropFirst().first?.isLowercase == true, ["bl", "fr", "gd", "lr", "ll", "qk"].contains(lower.prefix(2)),
               let third = lower.dropFirst(2).first, !"aeiouy".contains(third) { return .symbol(i) }
            return nil
        }
        var mark: Indicator?
        for i in word.prefix(while: { $0.kind != .number }).indices {
            let ratio = parts[i].value == "⠒" && i > word.startIndex && i + 1 < word.endIndex
                && parts[i - 1].kind.letters && parts[i + 1].kind.letters
            if parts[i].needsGrade1 || ratio {
                if mark != nil { return .word }
                mark = .symbol(i)
            }
        }
        return mark
    }

    /// GTM 1.7.3. Choose a passage for three or more sequences needing
    /// indicators, a word for two or more signs, otherwise a single symbol.
    private func render(contracted: Bool) -> [Word]? {
        let words = parts.split { $0.kind == .blank }
        guard !words.isEmpty else { return nil }
        let marks = words.map { contracted ? indicator($0) : nil }
        let passage = marks.compactMap { $0 }.count >= 3
        var result: [Word] = [], depth = 0
        for (word, mark) in zip(words, marks) {
            var cells = passage && result.isEmpty ? "⠰⠰⠰" : ""
            var breaks: Breaks = [0: word.first?.kind == .comparison ? .comparison : .sequence]
            let arithmetic = word.allSatisfy { $0.kind == .number || $0.kind == .operation }
            var grade1 = !contracted || passage || mark == .word
            if !passage && mark == .word { cells += "⠰⠰" }
            // RUEB 10.5.3–4. Let liblouis see the word beside any
            // punctuation outside the equation before choosing its form.
            if !grade1, word.count == 1, word.first?.kind == .text, word.first?.value == "in" {
                result.append(("⠔", breaks, "in", ""))
                continue
            }
            var numeric = false, beginning = true
            for i in word.indices {
                let part = parts[i], value = part.value
                // GTM 1.4.2–3. Prefer the outside of a group to anything
                // inside it. Preserve word mode with dot 5 across a division.
                let kind = part.kind
                if kind == .end || kind == .close { depth = max(depth - 1, 0) }
                if i > word.startIndex, let rank = division(at: i, depth: depth) {
                    breaks[cells.utf8.count / 3] = .division(rank: rank, continuation: !arithmetic)
                }
                if kind == .group || kind == .open { depth += 1 }
                // An initial question mark needs the indicator even in
                // uncontracted text (RUEB 5.11, 7.5). It precedes capitals.
                if (!grade1 && mark == .symbol(i)) || (beginning && value == "⠦") { cells += "⠰" }
                if part.kind == .number {
                    cells += "⠼" + value.compactMap { Self.digitCells[$0] }.joined()
                    grade1 = true
                } else if part.kind.letters {
                    // Mandatory a–j after a digit never count towards word mode.
                    if numeric, let first = value.first, ("a"..."j").contains(first) { cells += "⠰" }
                    if !grade1 && kind == .text && value != "in" && Self.contractedPairs.contains(value.lowercased()) { return nil }
                    cells += letters(part, grade1: grade1)
                } else { cells += value }
                numeric = part.kind == .number || (numeric && value == "⠲")
                if part.kind != .open { beginning = false }
            }
            let terminator = passage && result.count + 1 == words.count ? "⠰⠄" : ""
            result.append((cells, breaks, nil, terminator))
        }
        return result
    }

    /// GTM 1.4.2. Start before a relation, operation, or new unit. A
    /// fraction line belongs to the fraction, outside the numerator.
    private func division(at i: Int, depth: Int) -> Int? {
        let previous = parts[i - 1].kind
        guard ![.script, .group, .open, .typeform, .operation, .comparison, .line].contains(previous) else { return nil }
        switch parts[i].kind {
        case .comparison: return depth * 4
        case .operation: return depth * 4 + 1
        case .group, .open, .function: return depth * 4 + 2
        case .line: return max(depth - 1, 0) * 4 + 3
        case .latin where parts.indices.contains(i + 1) && parts[i + 1].kind == .script: return depth * 4 + 2
        default: return nil
        }
    }

    /// GTM 1.6, 9.3 and 16.2. Contract functions only outside grade 1.
    private func letters(_ part: Part, grade1: Bool) -> String {
        let word = part.value, lower = word.lowercased()
        if word.count > 1 && word.allSatisfy(\.isUppercase) { return "⠠⠠" + lower.compactMap { Self.letterCells[$0] }.joined() }
        if part.kind == .function, !grade1, let short = Self.functionContracted[lower], word.dropFirst().allSatisfy(\.isLowercase) {
            return (word.first?.isUppercase == true ? "⠠" : "") + short
        }
        return word.map { ($0.isUppercase ? "⠠" : "") + (Self.letterCells[Character($0.lowercased())] ?? "") }.joined()
    }
}
