import Foundation

/// The one place TextMouth joins whole sentences into a longer text, as a
/// spoken summary or an announcement is made of several (FR34).
///
/// English separates sentences with a space. Japanese and Chinese write them
/// with none, so the separator is part of a localized pattern instead of a
/// `" "` typed at each call site: a translator changes it once for every
/// text that joins sentences.
package enum SentenceWording {
    /// End a title or a spoken phrase only if it needs a stop. The existing mark belongs to the book's language,
    /// while a stop the app adds follows the interface language.
    package static func endingSentence(_ text: String) -> String {
        // Where a text runs right to left, the system wraps what it puts into a line in invisible direction marks,
        // which would hide the stop before them.
        let visible = text.filter { !$0.isDirectionControl }
        guard !visible.isEmpty else { return text }
        // Look inside spaced French quotes and the closing marks of German, as moving by sentence does.
        let end = visible.sentenceWords(before: visible.endIndex).end
        guard !visible[..<end].endsSentence else { return text }
        // Translators: Ends sentence or spoken clause with a period. %@: text without period. Use target language's period.
        return InterfaceText.line("common.valuePeriod", "\(text).")
    }

    /// `sentences` joined into one text, each already ended with its own
    /// full stop, in order. Nothing is joined to nothing: an empty list is
    /// "" and a single sentence is returned as it is, so no stray separator
    /// is ever spoken or brailled. Empty sentences are not skipped here;
    /// the caller leaves out what it does not say.
    package static func joined(_ sentences: [String]) -> String {
        guard let first = sentences.first else { return "" }
        // Fold pairwise, so each pair is joined by the language's own
        // pattern, whichever number of sentences there are.
        return sentences.dropFirst().reduce(first) { text, next in
            pair(text, next)
        }
    }

    // MARK: - Direction Isolation

    /// Wraps `text` in First Strong Isolate (U+2068) and Pop Directional
    /// Isolate (U+2069) when non-empty and not already spanned by a single
    /// isolate pair, so mixed-script pieces (a Latin title, a number, and an
    /// Arabic word on one line, or a search snippet whose ellipses must stay
    /// at its logical ends) keep their own reading direction without disturbing
    /// surrounding text.
    package static func isolated(_ text: String) -> String {
        guard !text.isEmpty, !isSingleIsolate(text) else { return text }
        return "\u{2068}\(text)\u{2069}"
    }

    /// Whether one directional isolate pair (LRI/RLI/FSI ... PDI) opens at the
    /// first scalar of `text` and closes only at its last scalar. A string
    /// holding two separate isolates such as "\u{2068}a\u{2069}: \u{2068}b\u{2069}"
    /// returns false because nesting depth reaches zero before the end.
    private static func isSingleIsolate(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        guard let first = scalars.first, isIsolateOpener(first),
              scalars.last == "\u{2069}" else { return false }
        var depth = 0
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            let next = scalars.index(after: index)
            if isIsolateOpener(scalar) {
                depth += 1
            } else if scalar == "\u{2069}" {
                depth -= 1
                if depth == 0 {
                    return next == scalars.endIndex
                }
            }
            index = next
        }
        return false
    }

    /// Whether `scalar` opens a Unicode directional isolate (LRI, RLI, or FSI).
    private static func isIsolateOpener(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\u{2066}" || scalar == "\u{2067}" || scalar == "\u{2068}"
    }

    /// Isolates `text` with FSI/PDI (U+2068...U+2069) in right-to-left
    /// interfaces, leaving left-to-right interfaces unchanged.
    package static func isolatedInRTL(_ text: String) -> String {
        InterfaceLanguage.current.isRightToLeft ? isolated(text) : text
    }

    // MARK: - Labels and Parts

    /// A label and its value on one line, "Elapsed: 1:04". English puts a
    /// colon and a space between them; another language may change it (French
    /// puts a space before the colon). In right-to-left interfaces, each side
    /// is isolated so a leading Latin title or number does not scramble across
    /// the colon.
    package static func labelled(_ label: String, _ value: String) -> String {
        let lhs = isolatedInRTL(label)
        let rhs = isolatedInRTL(value)
        // Translators: Label and value, shortcut group and action, or authorless reader title. %1$@: label/group/prefix. %2$@: value/action/title.
        return InterfaceText.line("common.valueColonValue", "\(lhs): \(rhs)")
    }

    /// `parts` of a spoken or shown label, in order, joined with commas:
    /// "Mr., Pattern: Mr, Case sensitive". One part is returned as it is. In
    /// right-to-left interfaces, each part is isolated with FSI/PDI so mixed
    /// Latin titles, numbers, and RTL words stay in order across commas.
    package static func commaJoined(_ parts: [String]) -> String {
        guard let first = parts.first else { return "" }
        guard parts.count > 1 else { return first }
        let isRTL = InterfaceLanguage.current.isRightToLeft
        let pattern = InterfaceText.pattern("sentence.commaJoined", Self.commaPairFormat)
        if let separator = Self.simplePairSeparator(in: pattern) {
            return join(parts, separator: separator, isolate: isRTL)
        }
        return parts.dropFirst().reduce(isRTL ? isolated(first) : first) { text, next in
            let item = isRTL ? isolated(next) : next
            // Translators: Comma-joins two parts: heading + detail, label parts, view name + counts, or view type + visibility ("always"). %1$@: first part. %2$@: second part.
            return InterfaceText.line("sentence.commaJoined", "\(text), \(item)")
        }
    }

    /// `parts` of a status line, in order, joined with semicolons: "212
    /// matches in 31 books; showing up to 20 in each book". One part is
    /// returned as it is.
    package static func semicolonJoined(_ parts: [String]) -> String {
        guard let first = parts.first else { return "" }
        guard parts.count > 1 else { return first }
        let isRTL = InterfaceLanguage.current.isRightToLeft
        let pattern = InterfaceText.pattern("common.valueSemicolonValue", Self.semicolonPairFormat)
        if let separator = Self.simplePairSeparator(in: pattern) {
            return join(parts, separator: separator, isolate: isRTL)
        }
        return parts.dropFirst().reduce(isRTL ? isolated(first) : first) { text, next in
            let item = isRTL ? isolated(next) : next
            // Translators: Joins text-recognition error groups, status-line parts (distinct from time commas), or filter clauses. %1$@: first. %2$@: next.
            return InterfaceText.line("common.valueSemicolonValue", "\(text); \(item)")
        }
    }

    /// Format templates for validating two-part separator patterns once per list.
    private static let commaPairFormat = InterfaceText.Format(format: "%@, %@", arguments: [.text(""), .text("")])
    private static let semicolonPairFormat = InterfaceText.Format(format: "%@; %@", arguments: [.text(""), .text("")])

    /// Returns the literal separator between two placeholders when `pattern`
    /// has the simple form `"%@<sep>%@"` or `"%1$@<sep>%2$@"` with no `%`
    /// inside `<sep>`; nil for reordered, escaped, or custom patterns so those
    /// fall back to Foundation's formatter.
    package static func simplePairSeparator(in pattern: String) -> String? {
        let middle: Substring
        if pattern.hasPrefix("%1$@"), pattern.hasSuffix("%2$@"), pattern.utf8.count >= 8 {
            middle = pattern.dropFirst(4).dropLast(4)
        } else if pattern.hasPrefix("%@"), pattern.hasSuffix("%@"), pattern.utf8.count >= 4 {
            middle = pattern.dropFirst(2).dropLast(2)
        } else {
            return nil
        }
        guard !middle.utf8.contains(UInt8(ascii: "%")) else { return nil }
        return String(middle)
    }

    /// Joins `parts` with `separator`, wrapping each non-empty part in a
    /// single FSI/PDI pair when `isolate` is true.
    private static func join(_ parts: [String], separator: String, isolate: Bool) -> String {
        guard isolate else { return parts.joined(separator: separator) }
        var result = ""
        var capacity = separator.utf8.count * (parts.count - 1) + parts.count * 6
        for part in parts { capacity += part.utf8.count }
        result.reserveCapacity(capacity)
        for (index, part) in parts.enumerated() {
            if index > 0 { result += separator }
            if part.isEmpty || isSingleIsolate(part) {
                result += part
            } else {
                result += "\u{2068}"
                result += part
                result += "\u{2069}"
            }
        }
        return result
    }

    // MARK: - Pairs

    /// `first` and `second` as two sentences of one text.
    private static func pair(_ first: String, _ second: String) -> String {
        // Translators: Joins two sentences. Change only separator (Japanese, Chinese use none). %1$@: first. %2$@: second.
        InterfaceText.line("sentence.pair", "\(first) \(second)")
    }
}
