import Foundation

/// Translates stored Presentation MathML (`EquationXML`) into six-dot Unicode
/// Unified English Braille (UEB) cells, or returns `nil` for any structure or
/// symbol it cannot transcribe surely.
///
/// Every rule cites its ICEB source:
/// - GTM: *Guidelines for Technical Material* (August 2014), with revised
///   Section 1.7 (July 2025) and revised Section 3 (October 2018);
/// - RUEB: *Rules of Unified English Braille* (Third Edition, 2024).
package enum UEBMathTranslator {
    /// Translates `mathML` to six-dot Unicode UEB cells (`U+2800`...`U+283F`),
    /// or `nil` on an unsupported structure or symbol so the caller keeps the
    /// plain reading. `contracted` is `true` for Grade 2 UEB and `false` for
    /// Grade 1 UEB (RUEB 5.11.1).
    package static func braille(_ mathML: Data, contracted: Bool) -> String? {
        guard let root = EquationXML.parsed(mathML, forSpeech: true)?.reader.root else { return nil }
        var atoms: [Atom] = []
        guard (try? Emitter().emit(root, into: &atoms, inScript: false)) != nil, !atoms.isEmpty else { return nil }
        return render(atoms, contracted: contracted)
    }

    /// Whether a braille sign needs a Grade 1 indicator in Grade 2 UEB (GTM 1.7, 11.3; RUEB 5.1).
    private enum G1Need { case never, always, colonBetweenLetters, whenStandalone }

    /// A semantic token before function spacing, capitalisation and Grade 1 placement.
    private enum Atom {
        case space, number(String), latin(String, isFunction: Bool, mergeable: Bool), greek(String, upper: Bool)
        case symbol(String, G1Need), openFence(String), closeFence(String), punct(String, G1Need)
    }

    // MARK: - ICEB Tables

    /// Parses alternating `"key cells"` tokens; trailing `!` marks `.always` and `:` marks `.colonBetweenLetters`.
    private static func signTable(_ spec: String) -> [String: (String, G1Need)] {
        let parts = spec.split(separator: " ")
        var map: [String: (String, G1Need)] = [:]
        for i in stride(from: 0, to: parts.count - 1, by: 2) {
            var val = String(parts[i + 1])
            let need: G1Need = val.last == "!" ? (val.removeLast(), .always).1
                : val.last == ":" ? (val.removeLast(), .colonBetweenLetters).1 : .never
            map[String(parts[i])] = (val, need)
        }
        return map
    }

    /// ASCII letters a-z -> UEB cells (RUEB 1.1) and digits 0-9 (RUEB 6.1).
    private static let letterCells = Dictionary(uniqueKeysWithValues: zip("abcdefghijklmnopqrstuvwxyz", "⠁⠃⠉⠙⠑⠋⠛⠓⠊⠚⠅⠇⠍⠝⠕⠏⠟⠗⠎⠞⠥⠧⠺⠭⠽⠵".map(String.init)))
    private static let digitCells = Dictionary(uniqueKeysWithValues: zip("1234567890", "⠁⠃⠉⠙⠑⠋⠛⠓⠊⠚".map(String.init)))

    /// Greek letters -> (letter cell after dots 46, isUppercase) (GTM 11.7).
    private static let greekLetters: [Character: (String, Bool)] = {
        let lower = "α β γ δ εϵ ζ η θϑ ι κ λ μµ ν ξ ο πϖ ρϱ σς τ υ φϕ χ ψ ω".split(separator: " ") // l10n: no (Greek table)
        let cells = Array("⠁⠃⠛⠙⠑⠵⠱⠹⠊⠅⠇⠍⠝⠭⠕⠏⠗⠎⠞⠥⠋⠯⠽⠺"), upper = Array("ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ") // l10n: no (Greek table)
        var map: [Character: (String, Bool)] = [:]
        for i in lower.indices {
            let cell = String(cells[i])
            for ch in lower[i] { map[ch] = (cell, false) }
            map[upper[i]] = (cell, true)
        }
        return map
    }()

    /// Signs of operation, unspaced by default (GTM 3 [2018], GTM 6.3, 10, 11).
    private static let operationSigns = signTable(
        "+ ⠐⠖ - ⠐⠤ − ⠐⠤ × ⠐⠦ ⋅ ⠐⠲ · ⠐⠲ ∙ ⠐⠲ ÷ ⠐⠌ ± ⠸⠖ ∓ ⠸⠤ : ⠒: ∶ ⠒: ∘ ⠐⠴ ∗ ⠐⠔ * ⠐⠔ / ⠸⠌ ∪ ⠨⠖ ∩ ⠨⠦ ∨ ⠈⠖ ∧ ⠈⠦"
    )

    /// Signs of comparison and arrows, spaced on baseline and unspaced in scripts (GTM 3 [2018], 10, 13, 16).
    private static let comparisonSigns = signTable(
        "= ⠐⠶ ≠ ⠐⠶⠈⠱ < ⠈⠣ > ⠈⠜ ≤ ⠸⠈⠣ ⩽ ⠸⠈⠣ ≥ ⠸⠈⠜ ⩾ ⠸⠈⠜ ≪ ⠨⠈⠣ ≫ ⠨⠈⠜ ≡ ⠸⠿ ⦀ ⠼⠸⠇ ⫴ ⠼⠸⠇ ⫼ ⠼⠸⠇ "
        + "∼ ⠈⠔ ~ ⠈⠔ ≃ ⠸⠔ ≈ ⠘⠔ ≅ ⠐⠸⠔ ≑ ⠨⠐⠶ ≏ ⠘⠐⠶ ∝ ⠸⠐⠶ ∷ ⠒⠒ ∥ ⠼⠇ ⊥ ⠼⠤ ⟂ ⠼⠤ "
        + "∈ ⠘⠑ ∉ ⠘⠑⠈⠱ ∋ ⠈⠘⠑ ⊂ ⠘⠣ ⊃ ⠘⠜ ⊆ ⠸⠘⠣ ⊇ ⠸⠘⠜ ⊊ ⠨⠘⠣ ⊋ ⠨⠘⠜ ⊲ ⠈⠸⠣ ⊳ ⠈⠸⠜ ⊴ ⠸⠸⠣ ⊵ ⠸⠸⠜ "
        + "⊢ ⠸⠒ ⊣ ⠈⠸⠒ ⊨ ⠘⠸⠒ ⫤ ⠨⠸⠒ "
        + "→ ⠳⠕! ← ⠳⠪! ↑ ⠳⠬! ↓ ⠳⠩! ↗ ⠳⠎! ↘ ⠳⠣! ↖ ⠳⠱! ↙ ⠳⠜! ⇒ ⠳⠶⠶⠕! ⟹ ⠳⠶⠶⠕! ⇐ ⠳⠶⠶⠪! "
        + "↔ ⠳⠺⠗⠕! ⇔ ⠳⠺⠶⠶⠗⠕! ↦ ⠳⠳⠗⠕! ⇄ ⠳⠕⠻⠳⠪! ⇋ ⠳⠈⠗⠪⠻⠳⠠⠗⠕! ⇌ ⠘⠸⠶ ⥂ ⠐⠸⠶ ⥄ ⠈⠸⠶"
    )

    /// Standalone, prefix, and postfix symbols (GTM 2.10, 10, 11; RUEB 3.11, 3.15).
    private static let miscSymbols = signTable(
        "∞ ⠼⠿ ∅ ⠈⠚ ¬ ⠈⠹ ∀ ⠘⠁ ∃ ⠘⠢ ∂ ⠈⠙ ∇ ⠘⠙ ∫ ⠮! ∮ ⠈⠮ ∑ ⠠⠨⠎ ∏ ⠠⠨⠏ ∴ ⠠⠡! ∵ ⠈⠌ "
        + "∠ ⠸⠪ ∡ ⠨⠸⠪ ⦜ ⠼⠸⠪ ⊾ ⠼⠸⠪ ! ⠖ % ⠨⠴ ° ⠘⠚ ′ ⠶! ″ ⠶⠶! ‴ ⠶⠶⠶! ¢ ⠈⠉ $ ⠈⠎ £ ⠈⠇ € ⠈⠑ ¥ ⠈⠽ Å ⠠⠘⠫⠁ \\ ⠸⠡ & ⠈⠯ @ ⠈⠁ # ⠸⠹"
    )

    /// Grouping fences (GTM 5).
    private static let openFences = ["(": "⠐⠣", "[": "⠨⠣", "{": "⠸⠣", "⟨": "⠈⠣", "〈": "⠈⠣"]
    private static let closeFences = [")": "⠐⠜", "]": "⠨⠜", "}": "⠸⠜", "⟩": "⠈⠜", "〉": "⠈⠜"]

    /// Function names and Grade 2 contracted forms outside Grade 1 mode (GTM 9.3–9.8).
    private static let functionContracted: [String: String] = {
        let p = "sin ⠎⠔ sinh ⠎⠔⠓ cosh ⠉⠕⠩ sech ⠎⠑⠡ cosech ⠉⠕⠎⠑⠡ coth ⠉⠕⠹ arcsin ⠜⠉⠎⠔ arccos ⠜⠉⠉⠕⠎ arctan ⠜⠉⠞⠁⠝ arcsec ⠜⠉⠎⠑⠉ arccosec ⠜⠉⠉⠕⠎⠑⠉ arccot ⠜⠉⠉⠕⠞ min ⠍⠔ inf ⠔⠋ arg ⠜⠛ ker ⠅⠻".split(separator: " ") // l10n: no (UEB function contractions)
        return Dictionary(uniqueKeysWithValues: stride(from: 0, to: p.count - 1, by: 2).map { (String(p[$0]), String(p[$0 + 1])) })
    }()
    private static let functionNames = Set(functionContracted.keys).union(
        "cos tan cot sec csc cosec tanh csch log ln lg exp lim limit lm lt max sup det dim mod gcd cis re im pr prob".split(separator: " ").map(String.init) // l10n: no (math function names)
    )

    /// UEB shortforms that collide with standalone variable products (RUEB 5.7.2) and prose groupsigns (RUEB 10).
    private static let shortforms = Set("ab abv ac acr af afn afw ag agst al alm alr alt alth alw bl brl cd dcl dclg ei fr fst gd grt hm hmf hself imm ll lr mch mst myf nec nei pd percv perh qk rcv rjc sd shd sch td tgr tm tn wd xf yr yrf yrs yrvs".split(separator: " ").map(String.init)) // l10n: no (UEB shortforms)
    private static let proseGroupsigns = "ch gh sh th wh ed er ou ow st ar ing en in of the and for with ea bb cc dd ff gg be con dis".split(separator: " ").map(String.init) // l10n: no (UEB groupsigns)

    /// Modifiers directly over/under an item (GTM 12; RUEB 10.7: `⠐⠱`="where", `⠘⠱`="whose").
    private static func accentIndicator(_ mark: String, below: Bool) -> (String, G1Need)? {
        switch mark {
        case "¯", "‾", "_", "\u{305}", "\u{332}": return below ? ("⠠⠱", .never) : ("⠱", .always)
        case "→", "\u{20D7}": return (below ? "⠠⠘⠱" : "⠘⠱", .always)
        case "˙", ".", "·", "⋅", "\u{307}": return (below ? "⠠⠘⠲" : "⠘⠲", .never)
        case "~", "˜", "\u{303}": return (below ? "⠠⠸⠱" : "⠸⠱", .never)
        case "^", "ˆ", "\u{302}": return (below ? "⠠⠐⠱" : "⠐⠱", .always)
        case "⌢", "⌒", "\u{361}": return below ? nil : ("⠨⠸⠱", .never)
        default: return nil
        }
    }

    // MARK: - Stage 1: MathML Tree -> Semantic Atoms

    /// Walks an `EquationReader.Frame` tree and emits semantic atoms, throwing
    /// `Unsupported` on any construct it cannot transcribe surely.
    private struct Emitter {
        private struct Unsupported: Error {}

        /// Emits `frame` into `out`; `mergeable` allows sibling `<mi>` letters to share capital word mode.
        func emit(_ frame: EquationReader.Frame, into out: inout [Atom], inScript: Bool, mergeable: Bool = false) throws {
            switch frame.name {
            case "math", "mrow": try emitRow(frame.children, into: &out, inScript: inScript)
            case "mspace": if frame.options["width"]?.hasPrefix("-") != true { out.append(.space) }
            case "mn": try emitNumber(frame.text, into: &out)
            case "mi": try emitIdentifier(frame.text, into: &out, mergeable: mergeable)
            case "mtext": try emitText(frame.text, into: &out)
            case "mo": try emitOperator(frame.text, into: &out, inScript: inScript, spacedOp: false, isSetBar: false)
            case "mfrac":
                guard frame.children.count == 2 else { throw Unsupported() }
                try emitFraction(frame.children[0], frame.children[1], noBar: frame.options["type"] == "noBar", into: &out, inScript: inScript)
            case "msqrt": // GTM 8.1, RUEB 11.5.1
                guard !frame.children.isEmpty else { throw Unsupported() }
                out.append(.symbol("⠩", .always)); try emitRow(frame.children, into: &out, inScript: inScript); out.append(.symbol("⠬", .always))
            case "mroot": // GTM 8.2, RUEB 11.5.2
                guard frame.children.count == 2 else { throw Unsupported() }
                out.append(contentsOf: [.symbol("⠩", .always), .symbol("⠔", .always)])
                try emitItem(frame.children[1], into: &out, inScript: true); try emit(frame.children[0], into: &out, inScript: inScript)
                out.append(.symbol("⠬", .always))
            case "msub", "msup", "msubsup": try emitScripts(frame, into: &out, inScript: inScript)
            case "mmultiscripts": try emitMultiscripts(frame, into: &out, inScript: inScript)
            case "munder", "mover", "munderover": try emitOverUnder(frame, into: &out, inScript: inScript)
            default: throw Unsupported() // Including `<mtable>` (spatial matrices/systems, GTM 15).
            }
        }

        /// Flattens nested `mrow`s and handles spacing around comparisons, bars, units, and sibling `<mi>` runs.
        private func emitRow(_ children: [EquationReader.Frame], into out: inout [Atom], inScript: Bool) throws {
            let flat = children.flatMap { $0.name == "mrow" ? $0.children : [$0] }
            // The stored tree has a blank mtext for a positive mspace.
            func unitSpace(_ part: EquationReader.Frame) -> Bool {
                part.name == "mspace" && part.options["width"]?.hasPrefix("-") != true
                    || part.name == "mtext" && part.text.allSatisfy(\.isWhitespace)
            }
            var openBarDepth = 0, openBraceDepth = 0
            for (index, child) in flat.enumerated() {
                if child.name == "mo", ["\u{2061}", "\u{2062}", "\u{2064}"].contains(child.text) { continue }
                if child.name == "mo", child.text == "{" { openBraceDepth += 1 }
                if child.name == "mo", child.text == "}" { openBraceDepth = max(openBraceDepth - 1, 0) }
                // GTM 3.1.5: space operation signs when adjacent to a spaced quantity+unit.
                let spacedOp = !inScript && index > 0 && (
                    (index >= 3 && flat[index - 3].name == "mn" && unitSpace(flat[index - 2]) && flat[index - 1].name == "mtext")
                    || (index + 3 < flat.count && flat[index + 1].name == "mn" && unitSpace(flat[index + 2]) && flat[index + 3].name == "mtext")
                )
                if child.name == "mo", child.text == "|" || child.text == "∣" {
                    let isSetBar = openBraceDepth > 0 && openBarDepth == 0
                        && flat[(index + 1)...].first { $0.name == "mo" && ["|", "∣", "}"].contains($0.text) }?.text == "}"
                    if !isSetBar { openBarDepth = openBarDepth == 0 ? 1 : 0 }
                    try emitOperator(child.text, into: &out, inScript: inScript, spacedOp: false, isSetBar: isSetBar)
                } else if child.name == "mo" {
                    try emitOperator(child.text, into: &out, inScript: inScript, spacedOp: spacedOp, isSetBar: false)
                } else {
                    try emit(child, into: &out, inScript: inScript, mergeable: child.name == "mi")
                }
            }
        }

        /// Emits `<mn>` including an optional leading sign (RUEB 6.1–6.2).
        private func emitNumber(_ raw: String, into out: inout [Atom]) throws {
            var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.first == "-" || text.first == "−" { out.append(.symbol("⠐⠤", .never)); text.removeFirst() }
            else if text.first == "+" { out.append(.symbol("⠐⠖", .never)); text.removeFirst() }
            guard !text.isEmpty, text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }),
                  text.contains(where: \.isNumber) else { throw Unsupported() }
            out.append(.number(text))
        }

        /// Emits `<mi>`: ASCII Latin identifier, function name, Greek letter, or known symbol.
        private func emitIdentifier(_ raw: String, into out: inout [Atom], mergeable: Bool) throws {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw Unsupported() }
            if text == "ⅆ" { out.append(.latin("d", isFunction: false, mergeable: mergeable)); return }
            if text.count == 1, let ch = text.first, let (cell, upper) = greekLetters[ch] { out.append(.greek(cell, upper: upper)); return }
            if let (cells, g1) = miscSymbols[text] { out.append(.symbol(cells, g1)); return }
            guard text.allSatisfy({ $0.isASCII && $0.isLetter }) else { throw Unsupported() }
            out.append(.latin(text, isFunction: functionNames.contains(text.lowercased()), mergeable: mergeable))
        }

        /// Emits `<mtext>`: whitespace or uncontractible ASCII unit/word (throws on contractable prose).
        private func emitText(_ raw: String, into out: inout [Atom]) throws {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { out.append(.space); return }
            guard trimmed.allSatisfy({ $0.isASCII && $0.isLetter }) else { throw Unsupported() }
            let lower = trimmed.lowercased()
            if functionNames.contains(lower) { out.append(.latin(trimmed, isFunction: true, mergeable: false)); return }
            if lower.count > 1, shortforms.contains(lower) || proseGroupsigns.contains(where: lower.contains) { throw Unsupported() }
            out.append(.latin(trimmed, isFunction: false, mergeable: false))
        }

        /// Emits `<mo>`: fences, punctuation, comparisons, operations, vertical bars, or misc symbols.
        private func emitOperator(_ raw: String, into out: inout [Atom], inScript: Bool, spacedOp: Bool, isSetBar: Bool) throws {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !["\u{2061}", "\u{2062}", "\u{2064}"].contains(text) else { return }
            if text == "," || text == "\u{2063}" { out.append(contentsOf: [.punct("⠂", .never), .space]); return }
            if text == ";" { out.append(contentsOf: [.punct("⠆", .never), .space]); return }
            if text == "?" { out.append(.punct("⠦", .whenStandalone)); return }
            if text == "|" || text == "∣" {
                out.append(contentsOf: isSetBar ? [.space, .symbol("⠸⠳", .never), .space] : [.symbol("⠸⠳", .never)]); return
            }
            if let open = openFences[text] { out.append(.openFence(open)); return }
            if let close = closeFences[text] { if case .space = out.last { out.removeLast() }; out.append(.closeFence(close)); return }
            if let (cells, g1) = comparisonSigns[text] { // GTM 3.1.1, 3.1.3
                out.append(contentsOf: inScript ? [.symbol(cells, g1)] : [.space, .symbol(cells, g1), .space]); return
            }
            if let (cells, g1) = operationSigns[text] {
                out.append(contentsOf: spacedOp ? [.space, .symbol(cells, g1), .space] : [.symbol(cells, g1)]); return
            }
            if let (cells, g1) = miscSymbols[text] { out.append(.symbol(cells, g1)); return }
            throw Unsupported()
        }

        /// Emits `<mfrac>`: binomial (GTM 11.5.3), simple numeric (GTM 6.1), or general fraction (GTM 6.4).
        private func emitFraction(_ num: EquationReader.Frame, _ den: EquationReader.Frame, noBar: Bool, into out: inout [Atom], inScript: Bool) throws {
            if noBar { try emitItem(num, into: &out, inScript: inScript); out.append(.symbol("⠻", .always)); try emitItem(den, into: &out, inScript: inScript); return }
            if let top = plainNumber(num), let bottom = plainNumber(den) { out.append(.number("\(top)/\(bottom)")); return }
            out.append(.symbol("⠷", .always)); try emit(num, into: &out, inScript: inScript)
            out.append(.symbol("⠨⠌", .never)); try emit(den, into: &out, inScript: inScript); out.append(.symbol("⠾", .always))
        }

        /// Emits `<msub>`, `<msup>`, `<msubsup>` (GTM 7.1–7.7, RUEB 11.4).
        private func emitScripts(_ frame: EquationReader.Frame, into out: inout [Atom], inScript: Bool) throws {
            guard frame.children.count == (frame.name == "msubsup" ? 3 : 2) else { throw Unsupported() }
            let base = frame.children[0]
            let sub = frame.name != "msup" ? frame.children[1] : nil
            let sup = frame.name == "msup" ? frame.children[1] : frame.name == "msubsup" ? frame.children[2] : nil
            if sub == nil, let sup, let direct = directSuperscriptSign(sup, baseIsNumber: plainNumber(base) != nil) {
                try emit(base, into: &out, inScript: inScript); out.append(.symbol(direct.0, direct.1)); return
            }
            if !isEmptyBase(base) { try emit(base, into: &out, inScript: inScript) }
            if let sub { out.append(.symbol("⠢", .always)); try emitItem(sub, into: &out, inScript: true) }
            if let sup { out.append(.symbol("⠔", .always)); try emitItem(sup, into: &out, inScript: true) }
        }

        /// Emits `<mmultiscripts>`: left prescripts, base, then right postscripts (GTM 7.8, 16.3).
        private func emitMultiscripts(_ frame: EquationReader.Frame, into out: inout [Atom], inScript: Bool) throws {
            let split = frame.prescripts ?? frame.children.count
            guard let base = frame.children.first, split > 0, split % 2 == 1,
                  (frame.children.count - split).isMultiple(of: 2) else { throw Unsupported() }
            func emitPair(_ sub: EquationReader.Frame, _ sup: EquationReader.Frame) throws {
                if sub.name != "none" && !isEmptyBase(sub) { out.append(.symbol("⠢", .always)); try emitItem(sub, into: &out, inScript: true) }
                if sup.name != "none" && !isEmptyBase(sup) { out.append(.symbol("⠔", .always)); try emitItem(sup, into: &out, inScript: true) }
            }
            for i in stride(from: split, to: frame.children.count, by: 2) { try emitPair(frame.children[i], frame.children[i + 1]) }
            try emit(base, into: &out, inScript: inScript)
            for i in stride(from: 1, to: split, by: 2) { try emitPair(frame.children[i], frame.children[i + 1]) }
        }

        /// Emits `<munder>`, `<mover>`, `<munderover>` (GTM 7.9, 11.5.2, 12.1–12.2).
        private func emitOverUnder(_ frame: EquationReader.Frame, into out: inout [Atom], inScript: Bool) throws {
            guard frame.children.count == (frame.name == "munderover" ? 3 : 2) else { throw Unsupported() }
            let base = frame.children[0]
            let below = frame.name != "mover" ? frame.children[1] : nil
            let above = frame.name == "mover" ? frame.children[1] : frame.name == "munderover" ? frame.children[2] : nil
            if frame.name != "munderover", let mark = (above ?? below)?.text.trimmingCharacters(in: .whitespacesAndNewlines) {
                if frame.name == "mover", mark == "¨" || mark == "\u{308}" { // GTM 12.1 double dot over
                    try emitItem(base, into: &out, inScript: inScript)
                    out.append(contentsOf: [.symbol("⠨⠔", .never), .symbol("⠣", .always), .symbol("⠲⠲", .never), .symbol("⠜", .always)]); return
                }
                if let (cells, g1) = accentIndicator(mark, below: frame.name == "munder") {
                    // GTM 12.1: a dot or bar may cover just the repeating
                    // part of a decimal. Otherwise it governs the whole number.
                    if case .number = out.last, let digits = plainNumber(base) {
                        out += [.symbol("⠣", .always), .number(digits), .symbol("⠜", .always)]
                    } else { try emitItem(base, into: &out, inScript: inScript) }
                    out.append(.symbol(cells, g1))
                    return
                }
            }
            let isIntegral = base.text == "∫" || base.text == "∮"
            let isLimitOp = isIntegral || base.text == "∑" || base.text == "∏" || ["lim", "limit", "lm", "lt"].contains(base.text.lowercased())
            if isLimitOp { try emit(base, into: &out, inScript: inScript) } else { try emitItem(base, into: &out, inScript: inScript) }
            if let below { out.append(.symbol(isIntegral ? "⠢" : "⠨⠢", isIntegral ? .always : .never)); try emitItem(below, into: &out, inScript: true) }
            if let above { out.append(.symbol(isIntegral ? "⠔" : "⠨⠔", isIntegral ? .always : .never)); try emitItem(above, into: &out, inScript: true) }
        }

        /// Emits `frame` as a UEB item, wrapping in `⠣...⠜` when required (GTM 7.1, 12.1; RUEB 11.4.1).
        private func emitItem(_ frame: EquationReader.Frame, into out: inout [Atom], inScript: Bool) throws {
            if isSingleItem(frame) { try emit(frame, into: &out, inScript: inScript) }
            else { out.append(.symbol("⠣", .always)); try emit(frame, into: &out, inScript: inScript); out.append(.symbol("⠜", .always)) }
        }

        /// Whether `frame` is a single UEB item (GTM 7.1 / RUEB 11.4.1).
        private func isSingleItem(_ frame: EquationReader.Frame) -> Bool {
            switch frame.name {
            case "mn": return plainNumber(frame) != nil
            case "mi": return frame.text.trimmingCharacters(in: .whitespacesAndNewlines).count == 1
            case "mo":
                let t = frame.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return operationSigns[t] != nil || comparisonSigns[t] != nil || miscSymbols[t] != nil
            case "mfrac": return frame.options["type"] != "noBar"
            case "msqrt", "mroot": return true
            case "mrow":
                let flat = frame.children.flatMap { $0.name == "mrow" ? $0.children : [$0] }
                if flat.count == 1, let only = flat.first { return isSingleItem(only) }
                guard flat.count >= 2, let open = flat.first?.text, let close = ["(": ")", "[": "]", "{": "}"][open],
                      flat.last?.text == close else { return false }
                var depth = 0
                for (i, part) in flat.enumerated() {
                    if part.name == "mo", part.text == open { depth += 1 }
                    else if part.name == "mo", part.text == close { depth -= 1 }
                    if depth == 0 && i < flat.count - 1 { return false }
                }
                return depth == 0
            default: return false
            }
        }

        /// Unsigned digits/decimal/comma literal of `frame`, or `nil` (GTM 6.1).
        private func plainNumber(_ frame: EquationReader.Frame) -> String? {
            if frame.name == "mrow", frame.children.count == 1, let only = frame.children.first { return plainNumber(only) }
            guard frame.name == "mn" else { return nil }
            let t = frame.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !t.isEmpty && t.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }) && t.contains(where: \.isNumber) ? t : nil
        }

        /// Whether `frame` is an empty `<mrow/>` placeholder base.
        private func isEmptyBase(_ frame: EquationReader.Frame) -> Bool {
            frame.name == "mrow" && frame.children.isEmpty && frame.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        /// Prime or degree in `<msup>` mapping directly to a UEB postfix sign (GTM 10, 11.5.1; RUEB 3.11, 3.15).
        private func directSuperscriptSign(_ sup: EquationReader.Frame, baseIsNumber: Bool) -> (String, G1Need)? {
            switch sup.text.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "′", "'": return ("⠶", .always)
            case "″", "′′", "''": return ("⠶⠶", .always)
            case "‴", "′′′", "'''": return ("⠶⠶⠶", .always)
            case "°": return ("⠘⠚", .never)
            case "∘" where baseIsNumber: return ("⠘⠚", .never)
            default: return nil
            }
        }
    }

    // MARK: - Stage 2: Function Spacing, Capitals, Numeric Mode & Grade 1 (GTM 1.7, 2025)

    /// Normalizes function spacing, merges sibling Latin runs, and renders UEB cells with GTM 1.7.3 Grade 1 indicators.
    private static func render(_ raw: [Atom], contracted: Bool) -> String? {
        var atoms: [Atom] = []
        for atom in raw {
            if case .space = atom { if case .space = atoms.last { continue }; if !atoms.isEmpty { atoms.append(.space) }; continue }
            // GTM 9.3.3: space before lowercase function after Latin letter; GTM 9.3.2: space after function before lowercase letter.
            if case let .latin(word, true, _) = atom, word.first?.isLowercase == true, case .latin = atoms.last { atoms.append(.space) }
            if case let .latin(word, false, _) = atom, word.first?.isLowercase == true, case .latin(_, true, _) = atoms.last { atoms.append(.space) }
            if case let .latin(word, false, true) = atom, case let .latin(prev, false, true) = atoms.last {
                atoms[atoms.count - 1] = .latin(prev + word, isFunction: false, mergeable: true)
            } else { atoms.append(atom) }
        }
        while case .space = atoms.last { atoms.removeLast() }
        guard !atoms.isEmpty else { return nil }

        // Split into symbols-sequences separated by blank cells (RUEB 2.1, GTM 1.7.3).
        var sequences: [[Atom]] = [[]]
        for atom in atoms { if case .space = atom { sequences.append([]) } else { sequences[sequences.count - 1].append(atom) } }
        sequences.removeAll(where: \.isEmpty)

        // Apply GTM 1.7.3(a)-(b): 1 need -> ⠰, >=2 needs -> ⠰⠰, >=3 needing sequences -> ⠰⠰⠰...⠰⠄.
        let needsPerSeq = sequences.map { contracted ? grade1NeedIndices(in: $0) : [] }
        let usePassage = contracted && needsPerSeq.filter { !$0.isEmpty }.count >= 3
        let body = zip(sequences, needsPerSeq).map { seq, needs -> String in
            let wordMode = !usePassage && needs.count >= 2
            let singleAt = (!usePassage && needs.count == 1) ? needs[0] : nil
            return (wordMode ? "⠰⠰" : "") + renderSequence(seq, inGrade1: !contracted || usePassage || wordMode, singleG1At: singleAt)
        }.joined(separator: "⠀")
        return usePassage ? "⠰⠰⠰" + body + "⠰⠄" : body
    }

    /// Indices in `seq` needing a Grade 1 indicator in Grade 2 mode, excluding mandatory a-j after digits (GTM 1.7.3 Note).
    private static func grade1NeedIndices(in seq: [Atom]) -> [Int] {
        var needs: [Int] = [], numericG1 = false
        for (i, atom) in seq.enumerated() {
            switch atom {
            case .number: numericG1 = true // RUEB 6.5.1
            case let .latin(word, isFunction, _):
                guard !numericG1, !isFunction, isStandingAlone(i, in: seq) else { continue }
                let lower = word.lowercased()
                if (lower.count == 1 && !"aio".contains(lower)) || (lower.count > 1 && shortforms.contains(lower)) { needs.append(i) }
            case let .symbol(cells, g1), let .punct(cells, g1):
                if cells == "⠤" || cells == "⠠⠤" || cells == "⠐⠠⠤" { numericG1 = false; continue } // RUEB 6.5.1
                guard !numericG1 else { continue }
                if g1 == .always || (g1 == .whenStandalone && isStandingAlone(i, in: seq))
                    || (g1 == .colonBetweenLetters && i > 0 && i + 1 < seq.count && isLatin(seq[i - 1]) && isLatin(seq[i + 1])) { needs.append(i) }
            default: break
            }
        }
        return needs
    }

    /// Whether `atom` is a Latin identifier or function atom.
    private static func isLatin(_ atom: Atom) -> Bool { if case .latin = atom { return true }; return false }

    /// Whether `seq[index]` satisfies RUEB 2.6.1–2.6.3 "standing alone" within its symbols-sequence.
    private static func isStandingAlone(_ index: Int, in seq: [Atom]) -> Bool {
        let before = seq[..<index].allSatisfy { if case let .openFence(c) = $0 { return ["⠐⠣", "⠨⠣", "⠸⠣"].contains(c) }; return false }
        let after = seq[(index + 1)...].allSatisfy {
            if case let .closeFence(c) = $0 { return ["⠐⠜", "⠨⠜", "⠸⠜"].contains(c) }
            if case .punct = $0 { return true }; return false
        }
        return before && after
    }

    /// Renders one symbols-sequence to six-dot Unicode braille cells.
    private static func renderSequence(_ seq: [Atom], inGrade1: Bool, singleG1At: Int?) -> String {
        var out = "", numericMode = false, localG1 = inGrade1
        for (i, atom) in seq.enumerated() {
            if singleG1At == i { out += "⠰" } // RUEB 5.8.1: Grade 1 precedes capital indicator
            switch atom {
            case let .number(text):
                out += "⠼" + text.compactMap { digitCells[$0] ?? ($0 == "." ? "⠲" : $0 == "," ? "⠂" : $0 == "/" ? "⠌" : nil) }.joined()
                numericMode = true; localG1 = true
            case let .latin(word, isFunction, _):
                if numericMode, let first = word.first, first.isLowercase, ("a"..."j").contains(first) { out += "⠰" } // RUEB 6.5.2
                numericMode = false; out += renderLatin(word, isFunction: isFunction, inGrade1: localG1)
            case let .greek(cell, upper): numericMode = false; out += (upper ? "⠠⠨" : "⠨") + cell
            case let .openFence(c), let .closeFence(c): numericMode = false; out += c
            case let .symbol(c, _), let .punct(c, _):
                if c == "⠤" || c == "⠠⠤" || c == "⠐⠠⠤" { numericMode = false; localG1 = inGrade1 }
                else if c != "⠲" && c != "⠂" { numericMode = false }
                out += c
            case .space: break
            }
        }
        return out
    }

    /// Renders a Latin run with UEB capitalisation (GTM 1.6, RUEB 8.3–8.4) and function contractions (GTM 9.3–9.4).
    private static func renderLatin(_ word: String, isFunction: Bool, inGrade1: Bool) -> String {
        let lower = word.lowercased()
        let allUpper = word.count >= 2 && word.allSatisfy(\.isUppercase)
        let title = word.count >= 2 && word.first?.isUppercase == true && word.dropFirst().allSatisfy(\.isLowercase)
        if isFunction, !inGrade1, let contracted = functionContracted[lower], allUpper || title || word.allSatisfy(\.isLowercase) {
            return (allUpper ? "⠠⠠" : title ? "⠠" : "") + contracted
        }
        if allUpper { return "⠠⠠" + lower.compactMap { letterCells[$0] }.joined() }
        return word.compactMap { ch in (ch.isUppercase ? "⠠" : "") + (letterCells[Character(ch.lowercased())] ?? "") }.joined()
    }
}
