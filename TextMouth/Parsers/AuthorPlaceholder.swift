import Foundation

/// The author a book is listed under when nothing names one, and the test
/// for it. Every import, parser, and recording writes it, so it lives with
/// the parsers, below the app (FR76); `Book.unknownAuthor` and
/// `Book.isUnknownAuthor(_:)` keep their names for the app's callers.
package enum AuthorPlaceholder {
    /// The author a book is listed under when nothing names one: what every
    /// import, parser, and recording writes for it, which a reader leaves
    /// out of its window title and a metadata refresh may replace
    /// (`isUnknownAuthor(_:)`).
    package static let unknownAuthor = "Unknown" // l10n: no (stored id: the library keeps this placeholder as written; the interface shows `displayAuthor`)

    /// Whether `author` is the placeholder for an author nothing named:
    /// empty, or `unknownAuthor`.
    package static func isUnknownAuthor(_ author: String) -> Bool {
        author.isEmpty || author == unknownAuthor
    }
}
