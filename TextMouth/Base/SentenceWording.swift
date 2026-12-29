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

    // MARK: - Labels and Parts

    /// A label and its value on one line, "Elapsed: 1:04". English puts a
    /// colon and a space between them; another language may change it (French
    /// puts a space before the colon).
    package static func labelled(_ label: String, _ value: String) -> String {
        // Translators: Label and value, shortcut group and action, or authorless reader title. %1$@: label/group/prefix. %2$@: value/action/title.
        InterfaceText.line("common.valueColonValue", "\(label): \(value)")
    }

    /// `parts` of a spoken or shown label, in order, joined with commas:
    /// "Mr., Pattern: Mr, Case sensitive". One part is returned as it is.
    package static func commaJoined(_ parts: [String]) -> String {
        parts.dropFirst().reduce(parts.first ?? "") { text, next in
            // Translators: Comma-joins two parts: heading + detail, label parts, view name + counts, or view type + visibility ("always"). %1$@: first part. %2$@: second part.
            InterfaceText.line("sentence.commaJoined", "\(text), \(next)")
        }
    }

    /// `parts` of a status line, in order, joined with semicolons: "212
    /// matches in 31 books; showing up to 20 in each book". One part is
    /// returned as it is.
    package static func semicolonJoined(_ parts: [String]) -> String {
        parts.dropFirst().reduce(parts.first ?? "") { text, next in
            // Translators: Joins text-recognition error groups, status-line parts (distinct from time commas), or filter clauses. %1$@: first. %2$@: next.
            InterfaceText.line("common.valueSemicolonValue", "\(text); \(next)")
        }
    }

    // MARK: - Pairs

    /// `first` and `second` as two sentences of one text.
    private static func pair(_ first: String, _ second: String) -> String {
        // Translators: Joins two sentences. Change only separator (Japanese, Chinese use none). %1$@: first. %2$@: second.
        InterfaceText.line("sentence.pair", "\(first) \(second)")
    }
}
