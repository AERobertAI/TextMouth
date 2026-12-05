import Foundation

// MARK: - What a Cleaned Transcript Records

/// Where a cleanup's rules came from.
enum TranscriptCleanupRuleSource: String, Sendable {
    /// TextMouth's own rules, in its bundle.
    case builtIn = "built-in"
    /// The user's copy, transcript-cleanup.json in the data directory.
    case user
}

/// What a transcript records of its last cleanup (`Transcript.cleanedUp`):
/// when it was, with which rules, and how many corrections it made.
struct TranscriptCleanupNote: Codable, Equatable, Sendable {
    /// When the cleanup was applied, in whole seconds.
    var cleanedAt: Date
    /// The version of the rules it used (`TranscriptCleanupRuleSet.version`).
    var rulesVersion: Int
    /// The day of those rules, as their file wrote it.
    var rulesDate: String
    /// Whose rules they were: "built-in" or "user"
    /// (`TranscriptCleanupRuleSource`). Kept as words, so a source a later
    /// TextMouth adds never keeps this one from reading the transcript.
    var rules: String
    /// How many corrections it made.
    var corrections: Int

    /// Whose rules they were, when this TextMouth knows the source.
    var source: TranscriptCleanupRuleSource? {
        TranscriptCleanupRuleSource(rawValue: rules)
    }
}
