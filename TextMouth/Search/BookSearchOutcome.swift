import Foundation

// MARK: - What a Search Found

/// What one completed search found.
package enum BookSearchOutcome: Equatable, Sendable {
    /// Matches in reading order. `isTruncated` is true when the book holds
    /// more matches than the result limit, so only the first ones are listed.
    case matches([BookSearchResult], isTruncated: Bool)
    /// The query is not a valid regular expression; the text says why.
    case invalidPattern(String)
}
