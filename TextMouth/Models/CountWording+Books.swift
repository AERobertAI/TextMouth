import Foundation
import TextMouthBase

/// The counts of the library's own rows (`Book`): books, episodes, and articles, told apart as a Library view tells
/// them apart. They stay in the app, above TextMouthBase, which holds the rest of `CountWording` (FR76).
extension CountWording {
    /// The books, episodes, and articles among `rows`, with `feeds` feeds,
    /// as `listItems(books:episodes:articles:feeds:)` says them: a feed
    /// item is an episode when it is audio and an article otherwise, and
    /// every other row is a book.
    static func listItems(of rows: [Book], feeds feedCount: Int = 0) -> String {
        let counts = ListCounts(rows)
        return listItems(books: counts.books, episodes: counts.episodes, articles: counts.articles, feeds: feedCount)
    }

    /// The header of the section listing `rows`: "Books (743)", or, where
    /// episodes and articles are listed beside the books, as in Recently
    /// Opened and the Reading List (FR11), each kind under its own name, so
    /// no episode is counted as a book: "Books (2), Episodes (5)",
    /// "Episodes (3), Articles (1)". A list of nothing is "Books (0)".
    static func booksHeader(of rows: [Book]) -> String {
        let counts = ListCounts(rows)
        var parts: [String] = []
        if counts.books > 0 || counts.episodes + counts.articles == 0 {
            // Translators: The header of a list's books, with their count: "Books (743)". %lld is the number of books.
            parts.append(InterfaceText.line("common.booksCount", "Books (\(number: counts.books))"))
        }
        if counts.episodes > 0 {
            // Translators: The header of a list's podcast episodes, with their count: "Episodes (5)". %lld is the number of episodes.
            parts.append(InterfaceText.line("common.episodesCount", "Episodes (\(number: counts.episodes))"))
        }
        if counts.articles > 0 {
            // Translators: The header of a list's news articles, with their count: "Articles (3)". %lld is the number of articles.
            parts.append(InterfaceText.line("common.articlesCount", "Articles (\(number: counts.articles))"))
        }
        return joinedCounts(parts)
    }

    /// How many of a list's rows are books of the library's own, episodes,
    /// and articles (FR11), told apart as a Library view tells them apart
    /// (`Book.listedKind`).
    private struct ListCounts {
        /// Rows of the library's own books.
        var books = 0
        /// Feed items whose format is audio.
        var episodes = 0
        /// Every other feed item.
        var articles = 0

        /// The counts of `rows`.
        init(_ rows: [Book]) {
            for row in rows {
                switch row.listedKind {
                case .books:
                    books += 1
                case .episodes:
                    episodes += 1
                case .articles:
                    articles += 1
                case .feeds:
                    // Only a feed's own row is a feed, never a book's.
                    break
                }
            }
        }
    }
}
