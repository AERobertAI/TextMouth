import Foundation
import TextMouthBase

/// A chapter's footnotes for the reading and export walks (FMT66). Only
/// their input changes. Edit Text and the package keep the author's source.
///
/// cmark's footnote option drops definitions without a reference and moves
/// the others. Without that option it can swallow a short definition as a
/// link destination. Ask its ordinary parser which marks belong to prose,
/// then give both walks ordinary numbered items at the definitions' places.
package struct MarkdownFootnotes {
    /// The text to parse, with empty links at either end of each footnote.
    /// They contribute no text to speech, a heading's label or an export.
    package let markdown: String
    /// Only links made by this pass can give Formatted Text a note.
    private let prefix: String
    /// Which notes begin here. A mark elsewhere can find the chapter
    /// to ask for the exact offset without walking every chapter again.
    let definitions: Set<Int>

    /// Recover the two ends of a pair from this chapter's empty links.
    /// No temporary label or destination belongs in the recorded structure.
    func note(at node: MarkdownNode) -> (number: Int, isDefinition: Bool)? {
        guard !prefix.isEmpty, node.kind == .link, node.firstChild == nil,
              let address = node.destination, address.hasPrefix(prefix) else { return nil }
        let suffix = address.dropFirst(prefix.count)
        guard let kind = suffix.first, kind == "d" || kind == "r",
              let number = Int(suffix.dropFirst()), number > 0 else { return nil }
        return (number, kind == "d")
    }

    /// Every note has a four-column list marker so cmark sees the same
    /// indentation even at note 100. Its opening link gives both walks
    /// the real number. A list of the author's takes its own start.
    package func listStart(of list: MarkdownNode) -> Int {
        guard !definitions.isEmpty, let first = list.firstChild?.firstChild?.firstChild,
              let note = note(at: first), note.isDefinition else { return list.listStart }
        return note.number
    }

    /// One possible use of a label. A definition's range includes its colon.
    private struct Candidate {
        let range: Range<Int>
        let label: String
        /// Nil for a reference, empty for a definition without words.
        let body: Range<Int>?
        var isDefinition: Bool { body != nil }
    }

    /// A quick way to leave an ordinary book out of the launch comparison
    /// and an ordinary chapter out of the extra parse.
    package static func mayHaveDefinition(_ source: String) -> Bool {
        source.containsUTF8Byte(UInt8(ascii: "^")) && source.contains("[^") && source.contains("]:")
    }

    /// The ordinary reading of a chapter without notes, also used at
    /// launch to recover the words a place counted before notes.
    init(unchanged source: String) {
        self.init(markdown: source, prefix: "", definitions: [])
    }

    /// Only this walk's own prefix can identify its generated links.
    private init(markdown source: String, prefix: String, definitions: Set<Int>) {
        markdown = source
        self.prefix = prefix
        self.definitions = definitions
    }

    /// Make the reading copy of a single chapter on the walk's stack.
    package init(_ source: String, limits: MarkupGuard.Limits) throws {
        guard Self.mayHaveDefinition(source) else { self.init(unchanged: source); return }
        self = try Self.resolved([(title: "", content: source)], limits: limits)[0] ?? Self(unchanged: source)
    }

    /// One Markdown file can have TextMouth chapter lines. Links and code
    /// end at a chapter, but a note can be cited anywhere in the file.
    /// Ordinary books, and those read as one chapter, need no work here.
    package static func byChapter(_ sections: [(title: String, content: String)]) -> [Int: Self] {
        guard sections.count > 1, sections.contains(where: { mayHaveDefinition($0.content) }) else { return [:] }
        let limits = MarkupGuard.limits
        do {
            return try MarkupGuard.onLargeStack { try resolved(sections, limits: limits) }
        } catch {
            // Let each chapter's own walk report a nesting refusal and
            // apply the reader's or the exporter's rule for that chapter.
            return [:]
        }
    }

    /// Find definitions first, then number only the marks they answer, in
    /// chapter and source order. Never pair an example inside code or a link.
    private static func resolved(
        _ sections: [(title: String, content: String)], limits: MarkupGuard.Limits
    ) throws -> [Int: Self] {
        // A private spelling also keeps a link the author wrote, even an
        // empty one, from ever being mistaken for a generated destination.
        let name = "tmfn\(UUID().uuidString.prefix(8))" // l10n: no (temporary Markdown label)
        var parts: [(chapter: Int, marks: [Candidate], prose: Set<Int>, items: Set<Int>)] = []
        var labels: Set<String> = []
        var references: Set<String> = []
        var continuations: [String: [(part: Int, mark: Int)]] = [:]
        for (index, section) in sections.enumerated() where section.content.containsUTF8Byte(UInt8(ascii: "^")) {
            let bytes = Array(section.content.utf8)
            let possible = candidates(in: bytes)
            guard !possible.isEmpty else { continue }
            let plain = try inProse(possible, in: bytes, name: name, limits: limits)
            guard !plain.isEmpty else { continue }
            var items: Set<Int> = []
            for i in possible.indices where plain.contains(i) {
                let mark = possible[i]
                if mark.body?.isEmpty == false, labels.insert(mark.label).inserted { items.insert(i) }
            }
            // Ask cmark about every possible note body together. A second
            // note may only be cited from the first one's continuation.
            var prose = plain
            if let first = items.min(), let body = possible[first].body,
               possible.indices.contains(first + 1) || body.upperBound < bytes.count {
                prose = try inProse(possible, in: bytes, name: name, limits: limits, items: items, prose: plain)
            }
            var owner: Candidate?
            for i in possible.indices {
                let mark = possible[i]
                if items.contains(i) { owner = mark }
                guard !mark.isDefinition, prose.contains(i) else { continue }
                // Four spaces can mean code until the enclosing note is
                // cited. Keep such a mark literal until that happens.
                if !plain.contains(i), let owner, owner.body?.contains(mark.range.lowerBound) == true {
                    continuations[owner.label, default: []].append((parts.count, i))
                    prose.remove(i)
                } else {
                    references.insert(mark.label)
                }
            }
            parts.append((index, possible, prose, items))
        }
        // Follow citations once per body, including across chapters.
        // Removing the entry before following it also ends a cycle.
        while let label = references.popFirst() {
            for (part, mark) in continuations.removeValue(forKey: label) ?? [] {
                parts[part].prose.insert(mark)
                references.insert(parts[part].marks[mark].label)
            }
        }
        var numbers: [String: Int] = [:]
        for part in parts {
            for i in part.marks.indices where part.prose.contains(i) {
                let mark = part.marks[i]
                guard !mark.isDefinition, labels.contains(mark.label), numbers[mark.label] == nil else { continue }
                numbers[mark.label] = numbers.count + 1
            }
        }
        var result: [Int: Self] = [:]
        for part in parts {
            let bytes = Array(sections[part.chapter].content.utf8)
            let items = part.items.filter { numbers[part.marks[$0].label] != nil }
            let text = rewritten(part.marks, in: bytes, items: items, prose: part.prose) { i, result in
                let mark = part.marks[i]
                if let number = numbers[mark.label], items.contains(i) {
                    result += "[](#\(name)-d\(number))".utf8
                } else if let number = numbers[mark.label], !mark.isDefinition, part.prose.contains(i) {
                    // Otherwise a picture, attribute or shortcut reference
                    // like [Guide][] can consume the generated brackets.
                    if let last = result.last, "!^]".utf8.contains(last) { result += "<!-- -->".utf8 }
                    result += "[](#\(name)-r\(number))".utf8
                } else {
                    // Keep stray and duplicate definitions out of cmark's
                    // link map. Never add a backslash to a literal example.
                    if mark.isDefinition, part.prose.contains(i) { result.append(UInt8(ascii: "\\")) }
                    result += bytes[mark.range]
                }
            }
            let definitions = Set(items.compactMap { numbers[part.marks[$0].label] })
            result[part.chapter] = Self(markdown: text, prefix: "#\(name)-", definitions: definitions)
        }
        return result
    }

    /// Use one layout for the prose check and the final reading. Only
    /// the temporary spelling of a mark differs between them.
    private static func rewritten(
        _ marks: [Candidate], in bytes: [UInt8], items: Set<Int>, prose: Set<Int>, write: (Int, inout [UInt8]) -> Void
    ) -> String {
        var result: [UInt8] = []
        var next = 0
        let divider = "\n\n<!-- -->\n\n" // l10n: no (Markdown block boundary)
        var endOfItem: Int?
        /// Keep the surrounding Markdown outside the generated list. A
        /// blank line alone lets cmark count on into a list of the author's.
        func copy(to stop: Int) {
            if let end = endOfItem, end <= stop {
                result += bytes[next..<end]
                result += divider.utf8
                next = end
                endOfItem = nil
            }
            result += bytes[next..<stop]
        }
        for (i, candidate) in marks.enumerated() {
            let start = candidate.range.lowerBound
            guard start >= next else { continue }
            copy(to: start)
            next = candidate.range.upperBound
            if items.contains(i), let body = candidate.body {
                // A fresh list takes this number even after another list.
                // The writers join adjoining numbered parts again.
                result += divider.utf8
                result += "1.  ".utf8
                next = body.lowerBound
                if body.upperBound < bytes.count { endOfItem = body.upperBound }
            } else if prose.contains(i), let body = candidate.body,
                      bytes[body.upperBound...].prefix(4).drop(while: { $0 == 32 }).first == UInt8(ascii: "[") {
                // Escaping an unused label starts a paragraph. Leave a
                // following reference definition free to name a link.
                endOfItem = body.upperBound
            }
            write(i, &result)
        }
        copy(to: bytes.count)
        return String(decoding: result, as: UTF8.self)
    }

    /// Read a `[^label]` mark starting at `start`, returning its label and the
    /// index right after `]`, or nil if none begins there.
    static func label<Bytes: RandomAccessCollection>(
        in bytes: Bytes, at start: Int
    ) -> (label: String, end: Int)? where Bytes.Element == UInt8, Bytes.Index == Int {
        guard start + 3 < bytes.count,
              bytes[start] == UInt8(ascii: "["), bytes[start + 1] == UInt8(ascii: "^") else { return nil }
        var end = start + 2
        // In ASCII the backslash is between the two brackets.
        while end < bytes.count, bytes[end] > 32, !(UInt8(ascii: "[")...UInt8(ascii: "]")).contains(bytes[end]) { end += 1 }
        guard end > start + 2, end < bytes.count, bytes[end] == UInt8(ascii: "]") else { return nil }
        let label = String(decoding: bytes[(start + 2)..<end], as: UTF8.self)
        guard !label.contains(where: \.isWhitespace) else { return nil }
        return (label, end + 1)
    }

    /// Scan each line once. An escaped bracket, an empty label or one
    /// running into another bracket or a line end is no mark.
    private static func candidates(in bytes: [UInt8]) -> [Candidate] {
        var found: [Candidate] = []
        var i = 0
        while i + 1 < bytes.count {
            if bytes[i] == UInt8(ascii: "\\") { i += 2; continue }
            guard let (label, afterBracket) = label(in: bytes, at: i) else { i += 1; continue }
            let start = i
            i = afterBracket
            // Up to three spaces can begin a paragraph. Four begin code.
            var line = start
            while line > 0, start - line < 3, bytes[line - 1] == 32 { line -= 1 }
            let definition = i < bytes.count && bytes[i] == UInt8(ascii: ":")
                && (line == 0 || bytes[line - 1] == 10 || bytes[line - 1] == 13)
            if definition { i += 1 }
            found.append(Candidate(range: start..<i, label: label.lowercased(), body: definition ? body(in: bytes, after: i) : nil))
        }
        return found
    }

    /// A note can start or wrap at a short indent, but another definition
    /// can begin there too. Four columns or a tab always continue the note.
    private static func body(in bytes: [UInt8], after colon: Int) -> Range<Int> {
        var i = colon
        var start: Int?
        while i < bytes.count {
            let line = i
            while i < bytes.count, bytes[i] == 32 || bytes[i] == 9 { i += 1 }
            if i < bytes.count, bytes[i] != 13, bytes[i] != 10 {
                let word = i
                while i < bytes.count, bytes[i] != 13, bytes[i] != 10 { i += 1 }
                if line != colon, word - line < 4, !bytes[line..<word].contains(9),
                   word == line || (bytes[word] == UInt8(ascii: "[") && bytes[word..<i].firstRange(of: "]:".utf8) != nil) {
                    return (start ?? line)..<line
                }
                if start == nil { start = word }
            }
            if i < bytes.count, bytes[i] == 13 { i += 1 }
            if i < bytes.count, bytes[i] == 10 { i += 1 }
        }
        return (start ?? i)..<i
    }

    /// Give each candidate a distinct plain label, escaping only a
    /// definition's colon. Retain the brackets so a real link stays a link.
    /// Only labels seen in text outside links and pictures count. The
    /// chapter is checked for depth before this walk too.
    private static func inProse(
        _ candidates: [Candidate], in bytes: [UInt8], name: String, limits: MarkupGuard.Limits,
        items: Set<Int> = [], prose: Set<Int> = []
    ) throws -> Set<Int> {
        let marked = rewritten(candidates, in: bytes, items: items, prose: prose) { index, marked in
            marked += "[^\(name)\(index)]".utf8
            if candidates[index].isDefinition { marked += "\\:".utf8 }
        }
        let start = Array("[^\(name)".utf8)
        var found: Set<Int> = []
        // Inline HTML tags are individual siblings of the words between
        // them. A link or code span written that way is still literal.
        var literalTags: Set<String> = []
        /// cmark has already separated fenced, indented and inline code,
        /// raw markup and destinations from ordinary text.
        func look(in node: MarkdownNode, level: Int, onMarkerLine: Bool = false) throws {
            switch node.kind {
            case .link, .image: return
            case .htmlBlock:
                // Both walks read the rest of a marker's line as Markdown
                // once, inside this block's depth limit. Other HTML stays raw.
                guard !onMarkerLine, let (_, rest) = MarkdownMarker.leading(of: node.literal), !rest.isEmpty else { return }
                try MarkdownTree.read(String(rest), within: limits, insideLevel: level) {
                    try look(in: $0, level: level, onMarkerLine: true)
                }
            case .inlineHTML:
                let tag = node.literal
                guard !tag.hasSuffix("/>") else { return }
                let name = tag.dropFirst().prefix { !$0.isWhitespace && $0 != ">" }.lowercased()
                switch name {
                case "a", "code": literalTags.insert(name)
                case "/a", "/code": literalTags.remove(String(name.dropFirst()))
                default: break
                }
            case .text:
                guard literalTags.isEmpty else { return }
                // Walk the bytes once. Repeated NSString searches of a
                // shrinking substring would copy a long paragraph per mark.
                let text = node.literalBytes
                for i in text.indices where text[i] == UInt8(ascii: "[") && text[i...].starts(with: start) {
                    let digits = text[(i + start.count)...].prefix { (48...57).contains($0) }
                    if digits.endIndex < text.count, text[digits.endIndex] == UInt8(ascii: "]"),
                       let index = Int(String(decoding: digits, as: UTF8.self)) { found.insert(index) }
                }
            default:
                // Do not let a missing end tag suppress later paragraphs.
                if node.kind == .paragraph || node.kind == .heading || node.kind == .tableCell {
                    literalTags.removeAll(keepingCapacity: true)
                }
                for child in node.children { try look(in: child, level: level + 1, onMarkerLine: onMarkerLine) }
            }
        }
        try MarkdownTree.read(marked, within: limits) { try look(in: $0, level: 1) }
        return found
    }
}
