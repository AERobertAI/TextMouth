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
    private(set) var definitions: Set<Int> = []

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
        let isDefinition: Bool
        /// The words and indented continuations, nil for an empty definition.
        let body: Range<Int>?
    }

    /// A quick way to leave an ordinary book out of the launch comparison
    /// and an ordinary chapter out of the extra parse.
    package static func mayHaveDefinition(_ source: String) -> Bool {
        source.containsUTF8Byte(UInt8(ascii: "^")) && source.contains("[^") && source.contains("]:")
    }

    /// The ordinary reading of a chapter without notes, also used at
    /// launch to recover the words a place counted before notes.
    init(unchanged source: String) {
        markdown = source
        prefix = ""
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
        var parts: [(index: Int, marks: [Candidate])] = []
        var labels: Set<String> = []
        for (index, section) in sections.enumerated() where section.content.containsUTF8Byte(UInt8(ascii: "^")) {
            let bytes = Array(section.content.utf8)
            let possible = candidates(in: bytes)
            guard !possible.isEmpty else { continue }
            let prose = try inProse(possible, in: bytes, name: name, limits: limits)
            let marks = possible.indices.compactMap { prose.contains($0) ? possible[$0] : nil }
            for mark in marks where mark.body != nil { labels.insert(mark.label) }
            if !marks.isEmpty { parts.append((index, marks)) }
        }
        var numbers: [String: Int] = [:]
        for part in parts {
            for mark in part.marks where !mark.isDefinition && labels.contains(mark.label) && numbers[mark.label] == nil {
                numbers[mark.label] = numbers.count + 1
            }
        }
        var result: [Int: Self] = [:]
        for part in parts {
            result[part.index] = Self(
                sections[part.index].content, marks: part.marks, name: name, numbers: numbers, remaining: &labels
            )
        }
        return result
    }

    /// Replace only matched marks and the first nonempty definition for
    /// each. Keep all other words in place, even in a duplicate definition.
    private init(_ source: String, marks: [Candidate], name: String, numbers: [String: Int], remaining: inout Set<String>) {
        let bytes = Array(source.utf8)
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
        for candidate in marks {
            let start = candidate.range.lowerBound
            guard start >= next else { continue }
            copy(to: start)
            next = candidate.range.upperBound
            let number = numbers[candidate.label]
            if let number, let body = candidate.body, remaining.remove(candidate.label) != nil {
                definitions.insert(number)
                // A fresh list takes this number even after another list.
                // The writers join adjoining numbered parts again.
                result += divider.utf8
                result += "1.  [](#\(name)-d\(number))".utf8
                next = body.lowerBound
                if body.upperBound < bytes.count { endOfItem = body.upperBound }
            } else if !candidate.isDefinition, let number {
                // Keep the empty brackets separate from a picture, an
                // attribute or the second half of a reference like [Guide][].
                // Otherwise the reader can speak the temporary destination.
                if let last = result.last, "!^]".utf8.contains(last) { result += "<!-- -->".utf8 }
                result += "[](#\(name)-r\(number))".utf8
            } else {
                // Keep orphaned and duplicate definitions out of cmark's
                // link map. A stray reference needs no change.
                if candidate.isDefinition { result.append(UInt8(ascii: "\\")) }
                result += bytes[candidate.range]
            }
        }
        copy(to: bytes.count)
        markdown = String(decoding: result, as: UTF8.self)
        prefix = "#\(name)-"
    }

    /// Scan each line once. An escaped bracket, an empty label or one
    /// running into another bracket or a line end is no mark.
    private static func candidates(in bytes: [UInt8]) -> [Candidate] {
        var found: [Candidate] = []
        var i = 0
        while i + 1 < bytes.count {
            if bytes[i] == UInt8(ascii: "\\") { i += 2; continue }
            guard bytes[i] == UInt8(ascii: "["), bytes[i + 1] == UInt8(ascii: "^") else { i += 1; continue }
            let start = i
            i += 2
            // In ASCII the backslash is between the two brackets.
            while i < bytes.count, bytes[i] > 32, !(UInt8(ascii: "[")...UInt8(ascii: "]")).contains(bytes[i]) { i += 1 }
            guard i < bytes.count, i > start + 2, bytes[i] == UInt8(ascii: "]") else { continue }
            let label = String(decoding: bytes[(start + 2)..<i], as: UTF8.self)
            i += 1
            guard !label.contains(where: \.isWhitespace) else { continue }
            // Up to three spaces can begin a paragraph. Four begin code.
            var line = start
            while line > 0, start - line < 3, bytes[line - 1] == 32 { line -= 1 }
            let definition = i < bytes.count && bytes[i] == UInt8(ascii: ":")
                && (line == 0 || bytes[line - 1] == 10 || bytes[line - 1] == 13)
            if definition { i += 1 }
            found.append(Candidate(range: start..<i, label: label.lowercased(), isDefinition: definition,
                                   body: definition ? body(in: bytes, after: i) : nil))
        }
        return found
    }

    /// As in cmark's footnote blocks, four columns or a tab continue a
    /// note across a line or paragraph break. Up to three spaces can
    /// begin another definition, even after a colon with no words.
    private static func body(in bytes: [UInt8], after colon: Int) -> Range<Int>? {
        var i = colon
        var start: Int?
        while i < bytes.count {
            let line = i
            while i < bytes.count, bytes[i] == 32 || bytes[i] == 9 { i += 1 }
            if i < bytes.count, bytes[i] != 13, bytes[i] != 10 {
                if line != colon, i - line < 4, !bytes[line..<i].contains(9) {
                    return start.map { $0..<line }
                }
                if start == nil { start = i }
                while i < bytes.count, bytes[i] != 13, bytes[i] != 10 { i += 1 }
            }
            if i < bytes.count, bytes[i] == 13 { i += 1 }
            if i < bytes.count, bytes[i] == 10 { i += 1 }
        }
        return start.map { $0..<i }
    }

    /// Give each candidate a distinct plain label, escaping only a
    /// definition's colon. Retain the brackets so a real link stays a link.
    /// Only labels seen in text outside links and pictures count. The
    /// chapter is checked for depth before this walk too.
    private static func inProse(
        _ candidates: [Candidate], in bytes: [UInt8], name: String, limits: MarkupGuard.Limits
    ) throws -> Set<Int> {
        var marked: [UInt8] = []
        var next = 0
        for (index, candidate) in candidates.enumerated() {
            marked += bytes[next..<candidate.range.lowerBound]
            marked += "[^\(name)\(index)]".utf8
            if candidate.isDefinition { marked += "\\:".utf8 }
            next = candidate.range.upperBound
        }
        marked += bytes[next...]
        let start = Array("[^\(name)".utf8)
        var found: Set<Int> = []
        // Inline HTML tags are individual siblings of the words between
        // them. A link or code span written that way is still literal.
        var literalTags: Set<String> = []
        /// cmark has already separated fenced, indented and inline code,
        /// raw markup and destinations from ordinary text.
        func look(in node: MarkdownNode) {
            switch node.kind {
            case .link, .image: return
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
                for child in node.children { look(in: child) }
            }
        }
        try MarkdownTree.read(String(decoding: marked, as: UTF8.self), within: limits, look)
        return found
    }
}
