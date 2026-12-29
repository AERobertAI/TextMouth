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

    /// One possible use of a label. A definition's range includes its colon.
    private struct Candidate {
        let range: Range<Int>
        let label: String
        let isDefinition: Bool
        /// The first byte of the note's words, nil for an empty definition.
        let body: Int?
    }

    /// A quick way to leave an ordinary book out of the launch comparison
    /// and an ordinary chapter out of the extra parse.
    package static func mayHaveDefinition(_ source: String) -> Bool {
        source.containsUTF8Byte(UInt8(ascii: "^")) && source.contains("[^") && source.contains("]:")
    }

    /// Make the reading copy on the walk's stack, before the walk begins.
    /// Only the launch comparison needs the former reading of these bytes.
    package init(_ source: String, limits: MarkupGuard.Limits, enabled: Bool = true) throws {
        guard enabled, Self.mayHaveDefinition(source) else {
            markdown = source
            prefix = ""
            return
        }
        let bytes = Array(source.utf8)
        let candidates = Self.candidates(in: bytes)
        guard candidates.contains(where: \.isDefinition) else {
            markdown = source
            prefix = ""
            return
        }
        // A private spelling also keeps a link the author wrote, even an
        // empty one, from ever being mistaken for a generated destination.
        let name = "tmfn\(UUID().uuidString.prefix(8))" // l10n: no (temporary Markdown label)
        let prose = try Self.inProse(candidates, in: bytes, name: name, limits: limits)
        var definitions: [String: Int] = [:]
        for (index, candidate) in candidates.enumerated() where prose.contains(index) && candidate.body != nil {
            if definitions[candidate.label] == nil { definitions[candidate.label] = index }
        }
        var numbers: [String: Int] = [:]
        for (index, candidate) in candidates.enumerated() where prose.contains(index) && !candidate.isDefinition {
            if definitions[candidate.label] != nil, numbers[candidate.label] == nil {
                numbers[candidate.label] = numbers.count + 1
            }
        }

        var result: [UInt8] = []
        var next = 0
        for (index, candidate) in candidates.enumerated() where prose.contains(index) {
            let start = candidate.range.lowerBound
            guard start >= next else { continue }
            result += bytes[next..<start]
            next = candidate.range.upperBound
            let number = numbers[candidate.label]
            if candidate.isDefinition, let number, definitions[candidate.label] == index, let body = candidate.body {
                // A fresh list takes this number even after another list.
                // The writers join adjoining numbered parts again.
                result += "\n\n<!-- -->\n\n\(number). [](#\(name)-d\(number))".utf8
                next = body
            } else if !candidate.isDefinition, let number {
                // An exclamation point before the empty link must remain
                // punctuation, not turn the link into a picture.
                if result.last == UInt8(ascii: "!") || result.last == UInt8(ascii: "^") { result += "<!-- -->".utf8 }
                result += "[](#\(name)-r\(number))".utf8
            } else {
                // Keep orphaned and duplicate definitions out of cmark's
                // link map. A stray reference needs no change.
                if candidate.isDefinition { result.append(UInt8(ascii: "\\")) }
                result += bytes[candidate.range]
            }
        }
        result += bytes[next...]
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
                                   body: definition ? bodyStart(in: bytes, after: i) : nil))
        }
        return found
    }

    /// A definition can begin on the next line if it is indented. Leave
    /// the next paragraph alone when the definition has no words.
    private static func bodyStart(in bytes: [UInt8], after colon: Int) -> Int? {
        var i = colon
        while i < bytes.count, bytes[i] == 32 || bytes[i] == 9 { i += 1 }
        if i < bytes.count, bytes[i] == 13 || bytes[i] == 10 {
            if bytes[i] == 13 { i += 1 }
            if i < bytes.count, bytes[i] == 10 { i += 1 }
            let start = i
            while i < bytes.count, bytes[i] == 32 || bytes[i] == 9 { i += 1 }
            guard i > start else { return nil }
        }
        return i < bytes.count && bytes[i] != 13 && bytes[i] != 10 ? i : nil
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
        /// cmark has already separated fenced, indented and inline code,
        /// raw markup and destinations from ordinary text.
        func look(in node: MarkdownNode) {
            switch node.kind {
            case .link, .image: return
            case .text:
                // Walk the bytes once. Repeated NSString searches of a
                // shrinking substring would copy a long paragraph per mark.
                let text = node.literalBytes
                for i in text.indices where text[i] == UInt8(ascii: "[") && text[i...].starts(with: start) {
                    let digits = text[(i + start.count)...].prefix { (48...57).contains($0) }
                    if digits.endIndex < text.count, text[digits.endIndex] == UInt8(ascii: "]"),
                       let index = Int(String(decoding: digits, as: UTF8.self)) { found.insert(index) }
                }
            default:
                for child in node.children { look(in: child) }
            }
        }
        try MarkdownTree.read(String(decoding: marked, as: UTF8.self), within: limits, look)
        return found
    }
}
