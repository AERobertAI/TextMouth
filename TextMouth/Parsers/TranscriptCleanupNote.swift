import Foundation

// MARK: - What a Cleaned Transcript Records

/// Where a cleanup's rules came from.
package enum TranscriptCleanupRuleSource: String, Sendable {
    /// TextMouth's own rules, in its bundle.
    case builtIn = "built-in"
    /// The user's copy, transcript-cleanup.json in the data directory.
    case user
}

/// What a transcript records of its last cleanup (`Transcript.cleanedUp`):
/// when it was, with which rules, and how many corrections it made.
package struct TranscriptCleanupNote: Codable, Equatable, Sendable {
    /// When the cleanup was applied, in whole seconds.
    package var cleanedAt: Date
    /// The version of the rules it used (`TranscriptCleanupRuleSet.version`).
    package var rulesVersion: Int
    /// The day of those rules, as their file wrote it.
    package var rulesDate: String
    /// Whose rules they were: "built-in" or "user"
    /// (`TranscriptCleanupRuleSource`). Kept as words, so a source a later
    /// TextMouth adds never keeps this one from reading the transcript.
    package var rules: String
    /// How many corrections it made.
    package var corrections: Int

    /// Whose rules they were, when this TextMouth knows the source.
    package var source: TranscriptCleanupRuleSource? {
        TranscriptCleanupRuleSource(rawValue: rules)
    }
}
