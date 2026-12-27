import Foundation

// MARK: - What a Search Found

/// What one completed search found.
package enum BookSearchOutcome: Equatable, Sendable {
    /// A time match, if any, then text matches in reading order.
    /// `isTruncated` says there were more results than the list can hold.
    case matches([BookSearchResult], isTruncated: Bool)
    /// The query is not a valid regular expression; the text says why.
    case invalidPattern(String)
}
