import Foundation

/// A single text substitution rule.
struct SubstitutionRule: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var pattern: String
    var replacement: String  // Empty string = skip/delete the match
    var isRegex: Bool
    var isEnabled: Bool
    var caseSensitive: Bool
    /// When true (and the rule is plain text, and the pattern contains no
    /// whitespace), the match must not be adjacent to a letter, digit, or
    /// underscore on either side. This is the "Match whole word only"
    /// behaviour from find/replace dialogs — useful for pronunciation
    /// rules where the pattern itself may be a non-word character (e.g.
    /// OCR'd "|" → "I"), so standard regex `\b` is not sufficient.
    /// The stored value is preserved across edits; whether it actually
    /// affects matching is gated by `isWholeWordEffective`.
    var wholeWord: Bool

    init(
        id: UUID = UUID(),
        name: String = "",
        pattern: String,
        replacement: String = "",
        isRegex: Bool = false,
        isEnabled: Bool = true,
        caseSensitive: Bool = false,
        wholeWord: Bool = false
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.replacement = replacement
        self.isRegex = isRegex
        self.isEnabled = isEnabled
        self.caseSensitive = caseSensitive
        self.wholeWord = wholeWord
    }

    /// Decode with backward compatibility — older rule files (and the
    /// seeded defaults from previous app versions) don't carry the
    /// `wholeWord` key, so missing means false.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        pattern = try container.decode(String.self, forKey: .pattern)
        replacement = try container.decode(String.self, forKey: .replacement)
        isRegex = try container.decode(Bool.self, forKey: .isRegex)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        caseSensitive = try container.decode(Bool.self, forKey: .caseSensitive)
        wholeWord = try container.decodeIfPresent(Bool.self, forKey: .wholeWord) ?? false
    }

    /// Whether the wholeWord setting actually influences matching for
    /// this rule's current configuration. The UI uses the same predicate
    /// to decide when to show the toggle and the badge, so the displayed
    /// state stays consistent with behaviour.
    /// - Regex rules use `\b` directly in the pattern; the toggle is N/A.
    /// - Patterns with internal whitespace are treated as phrases for
    ///   which a single "word" boundary doesn't make sense.
    /// - Empty patterns are skipped at the matcher level anyway.
    var isWholeWordEffective: Bool {
        wholeWord
            && !isRegex
            && !pattern.isEmpty
            && !pattern.contains(where: { $0.isWhitespace })
    }
}
