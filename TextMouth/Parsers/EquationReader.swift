import Foundation
import SwiftSoup
import TextMouthBase

/// Receives the same events from the Office and DTBook delegates and the
/// guarded HTML tree. A level costs a frame on the heap, never a Swift call.
/// On overflow count through the matching close and resume with the next word.
final class EquationReader {
    static let maximumBytes = 65_536
    private static let maximumText = 16_384
    private static let maximumNodes = 2_048
    private var stack: [Frame] = []
    private var depth = 0
    private var nodes = 0
    private var bytes = 0
    private var office = false
    private(set) var alternative = ""
    /// Speech needs the original operands, including invisible operators.
    var forSpeech = false
    private(set) var root: Frame?
    private var exceeded = false
    var isOpen: Bool { depth > 0 }

    /// Start an equation or a child inside one. Outside it, leave the
    /// caller's own element handling entirely alone.
    func start(_ qualifiedName: String, _ attributes: [String: String]) -> Bool {
        // The stored MathML that speech reads always uses unprefixed tags.
        let name = forSpeech ? qualifiedName : ParserUtilities.stripNamespacePrefix(qualifiedName)
        /// A MathML attribute can be unqualified or share the element's
        /// prefix. Preserve the prefix of an Office property for val too.
        func attribute(_ key: String) -> String? {
            if let value = attributes[key] ?? attributes["math:" + key] { return value }
            guard let colon = qualifiedName.firstIndex(of: ":") else { return nil }
            return attributes[String(qualifiedName[...colon]) + key]
        }
        if !isOpen {
            guard name == "oMath" || name == "math" else { return false }
            office = name == "oMath"
            let alt = attribute("alttext") ?? ""
            alternative = alt.utf8.count <= Self.maximumText ? alt.whitespaceCollapsed : ""
            exceeded = false
            nodes = 0
            bytes = 0
        }
        depth += 1
        nodes += 1
        guard !exceeded, depth <= 48, nodes <= Self.maximumNodes else {
            exceeded = true
            return true
        }
        // Skip whole subtrees (including nested annotations and deletions).
        guard depth == stack.count + 1 else { return true }
        // A Word phantom reserves space for a hidden expression only if
        // m:show is explicitly off. Its absence leaves the term visible.
        if office, let parent = stack.last, parent.name == "phant",
           !DOCXOnOff.isOn(parent.options["show"]) { return true }
        switch name {
        case "annotation", "annotation-xml", "mphantom", "script", "style", "del", "moveFrom": return true
        default: break
        }
        if !office, name == "mprescripts", let parent = stack.indices.last, stack[parent].name == "mmultiscripts" {
            // The divider is not itself an index. A second divider makes
            // the positions of all subsequent pairs ambiguous.
            if stack[parent].prescripts != nil { exceeded = true }
            stack[parent].prescripts = forSpeech ? stack[parent].children.count : stack[parent].parts.count
        } else if office, name.hasSuffix("Pr") {
            // Without barPr a bar is above its base. Inside barPr an
            // omitted position, like an empty m:pos, means below.
            if name == "barPr", let owner = stack.indices.last { stack[owner].options["pos"] = "bot" }
            stack.append(Frame(name: name))
        } else if office, stack.last?.name.hasSuffix("Pr") == true {
            // OMML properties live one level below their owner's property
            // element. Take just the scalar values we use, never layout.
            if stack.count > 1 {
                // Empty character properties suppress that character.
                // The presence of an on/off property still turns it on.
                let value = attributes["m:val"] ?? attributes["w:val"] ?? attribute("val") ?? ""
                if value.utf8.count <= 16 { stack[stack.count - 2].options[name] = value }
            }
        } else {
            var frame = Frame(name: name)
            if name == "mfrac", !attributes.isEmpty, let width = attribute("linethickness"),
               width.utf8.count <= 32, width.wholeMatch(of: /\s*(?:0+(?:\.0+)?|\.0+)(?:[a-zA-Z]+|%)?\s*/) != nil {
                // Keep the same property as Office's m:fPr/m:type.
                frame.options["type"] = "noBar"
            } else if name == "mspace", let width = attribute("width"), width.utf8.count <= 32 {
                frame.options["width"] = width
            } else if name == "mfenced" {
                for key in ["open", "close", "separators"] {
                    if let value = attribute(key), value.utf8.count <= 128 {
                        frame.options[key] = value
                    }
                }
            }
            stack.append(frame)
        }
        return true
    }

    /// The parser can split a token at any character reference. Charge
    /// before appending, including the parts we will eventually discard.
    func characters(_ text: String) {
        guard !exceeded, depth == stack.count, let last = stack.indices.last else { return }
        bytes += text.utf8.count
        guard bytes <= Self.maximumText else { exceeded = true; return }
        stack[last].text += text
    }

    /// Only the outer close returns a reading. Missing arguments refuse the
    /// whole expression, so an author's alternative wins over a wrong answer.
    func end() -> Equation? {
        guard isOpen else { return nil }
        defer { depth -= 1 }
        if !exceeded, depth == stack.count, let frame = stack.popLast() {
            // Capture only stored MathML, under the same text, node and depth bounds.
            if forSpeech {
                if let parent = stack.indices.last { stack[parent].children.append(frame) }
                else if !office { root = frame }
                return nil
            }
            if office && frame.name.hasSuffix("Pr") { return nil }
            // Word may split a term anywhere for a change of font. Put
            // the tokens of consecutive runs in their enclosing row before
            // deciding which signs are binary and where to add spaces.
            if office, let parent = stack.indices.last, frame.name == "t" || frame.name == "r" {
                if frame.flag("vanish") || frame.flag("webHidden") { return nil }
                if frame.name == "t" {
                    // In an array of equations Word marks where the lines
                    // align with an ampersand that nobody sees.
                    let words = stack.contains { $0.name == "eqArr" } ? frame.text.replacingOccurrences(of: "&", with: "") : frame.text
                    let run = stack[parent]
                    let isUpright = run.flag("nor") || run.options["sty"] == "p"
                    let tokens = Equation.tokens(HTMLReadingText.collapsingWhitespace(words), isUpright: isUpright)
                    nodes += tokens.count
                    guard nodes <= Self.maximumNodes else { exceeded = true; return nil }
                    stack[parent].parts.append(contentsOf: tokens)
                } else { stack[parent].parts.append(contentsOf: frame.parts) }
                return nil
            }
            if let part = frame.finish(office: office, hasAlternative: !alternative.isEmpty),
               part.content.utf8.count <= Self.maximumBytes, part.reading.utf8.count <= Self.maximumText {
                if let parent = stack.indices.last {
                    stack[parent].parts.append(part)
                    return nil
                }
                // The whole expression, including a sole mtext, must
                // match its trimmed alttext when read back from a marker.
                let root = Equation(reading: part.reading.whitespaceCollapsed, content: part.content, form: part.form)
                if !root.reading.isEmpty, root.mathML.utf8.count <= Self.maximumBytes { return root }
            }
            exceeded = true
        }
        guard depth == 1 else { return nil }
        stack.removeAll()
        return fallback
    }

    /// Never let a fallback expand unboundedly when escaped as XML.
    private var fallback: Equation? {
        guard !alternative.isEmpty else { return nil }
        let part = Equation.token(alternative, "mtext")
        return part.mathML.utf8.count <= Self.maximumBytes ? part : nil
    }

    /// An HTML document has already been parsed on MarkupGuard's stack.
    /// Use its nodes directly, including prefixed MathML from XHTML. A nil
    /// entry in the work list closes the last opening element.
    static func read(_ root: Element) -> Equation? {
        let reader = EquationReader()
        var pending: [Node?] = [root]
        while let visit = pending.popLast() {
            if let element = visit as? Element {
                let name = element.tagName().lowercased()
                var attributes: [String: String] = [:]
                for attribute in element.getAttributes()?.asList() ?? [] {
                    let key = attribute.getKey().lowercased()
                    switch ParserUtilities.stripNamespacePrefix(key) {
                    case "alttext", "open", "close", "separators", "linethickness", "width":
                        attributes[key] = attribute.getValue()
                    default: break
                    }
                }
                guard reader.start(name, attributes) else { return nil }
                let children = element.getChildNodes()
                guard !reader.exceeded, children.count + pending.count <= maximumNodes else { return reader.fallback }
                pending.append(nil)
                pending.append(contentsOf: children.reversed().map { $0 })
            } else if let text = visit as? TextNode {
                reader.characters(text.getWholeText())
            } else if visit == nil, let done = reader.end() {
                return done
            }
        }
        return nil
    }

    /// One node whose children have been reduced in document order.
    struct Frame {
        let name: String
        var text = ""
        var children: [Frame] = []
        var parts: [Equation] = []
        /// The first index to the left of the base, when there is a divider.
        var prescripts: Int?
        var options: [String: String] = [:]

        /// Office on/off flags with an omitted value mean on.
        func flag(_ key: String) -> Bool {
            guard let value = options[key] else { return false }
            return DOCXOnOff.isOn(value)
        }

        /// Missing operands can change the value even when their wrapper
        /// is present. Only Office's explicitly optional slots may be
        /// empty, and the base of an index: LaTeX sets those before a
        /// symbol, as in ¹⁴C, and those of a formula beside an empty one.
        func hasOperands(_ count: Int, besidesBase: Bool = false) -> Bool {
            parts.count == count && !parts.dropFirst(besidesBase ? 1 : 0).contains(where: \.isBlank)
        }

        /// Map both vocabularies to the same constructors. The argument
        /// wrappers of OMML, including an empty degree, each give one row.
        func finish(office: Bool, hasAlternative: Bool) -> Equation? {
            let word = text.whitespaceCollapsed
            switch name {
            case "mi", "mn", "mo", "ms": return .token(word, name == "ms" ? "mtext" : name)
            // In a text run the spaces on either side of a word (or a
            // space alone) separate it from adjacent mathematical tokens.
            case "mtext": return .token(HTMLReadingText.collapsingWhitespace(text), "mtext")
            // A negative space draws two signs closer together.
            case "mspace": return options["width"]?.hasPrefix("-") == true ? .row([]) : .token(" ", "mtext")
            case "f", "mfrac":
                guard hasOperands(2) else { return nil }
                return parts[0].over(parts[1], hasBar: options["type"] != "noBar")
            case "rad":
                guard let base = parts.last, !base.reading.isEmpty else { return nil }
                return base.root(degree: parts.count > 1 && !flag("degHide") ? parts.first : nil)
            case "msqrt":
                let base = Equation.row(parts)
                return base.isBlank ? nil : base.root(degree: nil)
            case "mroot": return hasOperands(2) ? parts[0].root(degree: parts[1]) : nil
            case "sSup", "msup", "sSub", "msub", "limLow", "limUpp", "munder", "mover":
                let below = name == "sSub" || name == "msub" || name == "limLow" || name == "munder"
                let limit = name == "mover" || name == "munder" || name.hasPrefix("lim")
                // Phantoms on all sides only keep room for an isotope's indices.
                if parts.count == 2, parts.allSatisfy(\.isBlank) { return .row([]) }
                guard hasOperands(2, besidesBase: !limit) else { return nil }
                if limit, let accented = parts[0].accent(parts[1], below: below) { return accented }
                return parts[0].scripts(lower: below ? parts[1] : nil, upper: below ? nil : parts[1], limits: limit)
            case "msubsup", "sSubSup", "munderover":
                if parts.count == 3, parts.allSatisfy(\.isBlank) { return .row([]) }
                guard hasOperands(3, besidesBase: name != "munderover") else { return nil }
                return parts[0].scripts(lower: parts[1], upper: parts[2], limits: name == "munderover")
            case "sPre":
                guard parts.count == 3 else { return nil }
                return parts[2].multiscripts(before: parts.prefix(2), after: [])
            case "none": return .row([])
            case "mmultiscripts":
                let split = prescripts ?? parts.count
                guard let base = parts.first, split > 0 else { return nil }
                return base.multiscripts(before: parts[split...], after: parts[1..<split])
            case "nary":
                guard parts.count == 3 else { return nil }
                let sign = Equation.token(options["chr"] ?? "∫")
                return .row([sign.scripts(
                    lower: flag("subHide") || parts[0].reading.isEmpty ? nil : parts[0],
                    upper: flag("supHide") || parts[1].reading.isEmpty ? nil : parts[1]
                ), parts[2]])
            case "acc", "bar", "groupChr":
                guard let base = parts.first else { return nil }
                let usual = switch name {
                case "acc": "\u{302}"
                case "groupChr": "⏟"
                default: "¯"
                }
                let character = options["chr"] ?? usual
                guard !character.isEmpty else { return base }
                let mark = Equation.token(character)
                let below = options["pos"].map { $0 != "top" } ?? (name == "groupChr")
                return base.accent(mark, below: below)
                    ?? base.scripts(lower: below ? mark : nil, upper: below ? nil : mark, limits: true)
            case "mfenced", "d":
                return .fenced(parts, open: options["open"] ?? options["begChr"] ?? "(",
                               close: options["close"] ?? options["endChr"] ?? ")",
                               separators: options["separators"] ?? options["sepChr"] ?? (office ? "|" : ","))
            case "mtd": return .table("mtd", [.row(parts)])
            case "mr": return .table("mtr", parts.map { .table("mtd", [$0]) })
            case "mtr", "mlabeledtr": return .table("mtr", parts)
            case "eqArr": return .table("mtable", parts.map { .table("mtr", [.table("mtd", [$0])]) })
            case "m", "mtable": return .table("mtable", parts)
            case "semantics", "maction": return parts.first
            case "func":
                // MathML uses the invisible function application operator
                // for the boundary Word marks with m:fName and m:e.
                guard hasOperands(2) else { return .row(parts) }
                var function = Equation.row([parts[0], .token("\u{2061}"), parts[1]])
                function.opensWithName = true
                return function
            case "oMath", "math", "r", "num", "den", "e", "sub", "sup", "lim", "deg", "fName",
                 "box", "borderBox", "mrow", "mstyle", "mpadded", "menclose", "merror":
                break
            default:
                // MathML Core treats an unknown group as a row. Prefer a
                // supplied alternative to guessing what its notation means.
                if office { return .row(parts) }
                if hasAlternative { return nil }
            }
            if parts.isEmpty && !word.isEmpty { return .token(word, "mtext") }
            return .row(parts)
        }
    }
}

/// A single XML equation outside a document. Use the same guarded XML
/// reader as Office parts, including its ban on DTDs and external entities.
final class EquationXML: OfficeXMLReader {
    let reader = EquationReader()
    private var result: Equation?

    /// Older LibreOffice objects (including those in OpenDocument 1.3
    /// part 4) have this exact prefix. Discard it before parsing. A
    /// different DTD or any internal subset still fails OfficeXMLReader's
    /// normal check. Never apply the exception to a book's edited marker.
    private static let legacyPrefix = Data((
        #"<?xml version="1.0" encoding="UTF-8"?>"# + "\n" // l10n: no (XML declaration)
        + #"<!DOCTYPE math:math PUBLIC "-//OpenOffice.org//DTD Modified W3C MathML 1.01//EN" "math.dtd">"# // l10n: no (literal MathML signature)
    ).utf8)

    /// One bounded content.xml of an OpenDocument formula.
    static func openDocument(_ data: Data) -> Equation? {
        guard data.count <= EquationReader.maximumBytes else { return nil }
        return equation(in: data.starts(with: legacyPrefix) ? Data(data.dropFirst(legacyPrefix.count)) : data)
    }

    /// Parse one bounded part. A broken XML document has no trusted result.
    static func parsed(_ data: Data, forSpeech: Bool = false) -> EquationXML? {
        guard data.count <= EquationReader.maximumBytes else { return nil }
        let part = EquationXML(data: data, file: "math", format: .odt, usualPrefixes: [:])
        part.reader.forSpeech = forSpeech
        do { try part.read() } catch { return nil }
        return part
    }

    /// For display, keep only the markup made by Equation's constructors.
    static func equation(in data: Data, keepingReading: Bool = false) -> Equation? {
        guard let part = parsed(data) else { return nil }
        // A saved limit may have been read in another interface language.
        // Rebuild every element, retaining only the original plain reading.
        guard keepingReading, let result = part.result else { return part.result }
        guard !part.reader.alternative.isEmpty else { return nil }
        let restored = Equation(reading: part.reader.alternative, content: result.content, form: result.form)
        return restored.mathML.utf8.count <= EquationReader.maximumBytes ? restored : nil
    }

    /// No surrounding package markup belongs to this part.
    override func startElement(_ name: String, attributes: [String: String]) {
        if !reader.start(name, attributes) { skipSubtree() }
    }

    /// Only the equation's final close gives an answer.
    override func endElement(_ name: String) { result = reader.end() }

    /// XML references can split a token into several strings.
    override func characters(_ text: String) { reader.characters(text) }
}

extension Equation {
    /// An original page's selection starts with prose, then repeats
    /// (MathML, WebKit's literal text, following prose). Keep the exact
    /// words selected if a formula exceeds the standalone reader's limits.
    package static func readingOfSelection(_ pieces: [String]) -> String? {
        var parts = pieces.makeIterator()
        guard var text = parts.next() else { return nil }
        while let source = parts.next() {
            guard let literal = parts.next(), let following = parts.next() else { return nil }
            if source.utf8.count <= EquationReader.maximumBytes,
               let equation = EquationXML.equation(in: Data(source.utf8)) {
                text += equation.reading
            } else {
                text += literal
            }
            text += following
        }
        return text
    }
}

/// A candidate, even after an edit. The reading ends at this UTF-16 offset.
package struct EquationMark: Hashable, Codable, Sendable {
    package var end: Int
    package let payload: String

    /// Compare bytes, since a canonically equal edit can move the cursor.
    package static func matches(_ reading: String, before bytes: some BidirectionalCollection<UInt8>) -> Bool {
        bytes.suffix(reading.utf8.count).elementsEqual(reading.utf8)
    }
}

extension MarkdownNode {
    /// Only the exact reading just before its comment is an equation. A
    /// deleted line, stale marker or damaged payload leaves ordinary text.
    /// This one check serves both Formatted Text and the export walk.
    package var endingEquation: Equation? {
        equationPayload.flatMap(endingEquation(_:))
    }

    /// The formatted walk has already kept this payload for speech.
    func endingEquation(_ payload: String) -> Equation? {
        guard let data = Data(base64Encoded: payload),
              let equation = EquationXML.equation(in: data, keepingReading: true),
              EquationMark.matches(equation.reading, before: literalBytes) else { return nil }
        return equation
    }

    /// Keep only the bounded field. The reading walk need not open any XML.
    var equationPayload: String? {
        guard kind == .text, let mark = next, mark.kind == .inlineHTML else { return nil }
        let prefix = Equation.markerPrefix, suffix = MarkdownPageMarker.suffix
        let bytes = mark.literalBytes
        guard bytes.count <= Equation.maximumPayloadBytes + prefix.utf8.count + suffix.utf8.count,
              bytes.starts(with: prefix.utf8), bytes.suffix(suffix.utf8.count).elementsEqual(suffix.utf8) else { return nil }
        return String(decoding: bytes.dropFirst(prefix.utf8.count).dropLast(suffix.utf8.count), as: UTF8.self)
    }
}
