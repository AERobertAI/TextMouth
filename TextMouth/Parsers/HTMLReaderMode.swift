import Foundation
import SwiftSoup

// MARK: - Reader Mode (FR67)

/// Reader mode for HTML books, web archives, and feed articles (FR67): the
/// article a web page holds, without its navigation, sidebars, comments, and
/// the like, found by the vendored SwiftReadability, a Swift port of
/// Firefox's Reader View (`ReaderArticle`, Vendor/SwiftReadability).
///
/// The book's file stays the page as it was fetched or imported. Reader mode
/// is a way of reading that file: both readers of an HTML book
/// (`BookParser.parse` and the Markdown cache's `extractCache`) pass the
/// page through `reading(of:as:)` first, so a change of the Reading choice
/// in Book Information needs no network, and the whole page is always there
/// to go back to.
///
/// Every page is parsed through `MarkupGuard`, as all markup is, so a page
/// nested too deeply is refused before the extractor, which walks the tree
/// recursively, ever sees it.
enum HTMLReaderMode {
    /// The fewest characters of text an article holds: under it, what the
    /// extractor found is a caption or a cookie notice, not an article, and
    /// the page is read whole (Readability's own least paragraph length).
    static let minimumArticleCharacters = 140

    /// The most text a page may hold for the extractor to be run on it, in
    /// characters of its body's text (about 25,000 words, several times a
    /// long article). The extractor's time and memory grow with the square
    /// of a page's text: measured on November 30, 2026, a page of 128,000
    /// characters took 0.7 seconds and 94 MB, one of 256,000 took 2.7
    /// seconds and 344 MB, and one of 1.3 million took over a minute and
    /// 8 GB. A longer page, such as a whole book kept as one HTML file, is
    /// read whole, as a page without an article is.
    static let longestPageCharacters = 150_000

    /// The article found in a page.
    struct Article: Equatable, Sendable {
        /// Its title, when the page names one.
        var title: String?
        /// Who wrote it, when the page says.
        var byline: String?
        /// Its content, as HTML.
        var contentHTML: String
    }

    /// The article the page `html` holds, or nil when it holds none worth
    /// trusting: the page can't be parsed, it holds more text than the
    /// extractor is run on (`longestPageCharacters`), the extractor finds
    /// nothing, the page does not look like an article
    /// (`ReaderArticle.isProbablyReaderable`), or what was found is shorter
    /// than `minimumArticleCharacters`.
    /// `pageURL`, the address the page came from, resolves its relative links.
    static func article(inPage html: String, pageURL: URL? = nil) -> Article? {
        guard let document = try? MarkupGuard.parse(html, baseURI: pageURL?.absoluteString ?? ""),
              let bodyText = try? document.body()?.text(), bodyText.utf16.count <= longestPageCharacters,
              let found = ReaderArticle.extract(from: document),
              found.isProbablyReaderable, found.textLength >= minimumArticleCharacters else { return nil }
        return Article(title: trimmed(found.title), byline: trimmed(found.byline), contentHTML: found.html)
    }

    /// The page `html` as a book reads it under `request`: for reader mode,
    /// a page of the article alone (`articlePage(_:sourceURL:)`), or the
    /// page as it is when no article is found; for no request, the whole
    /// page, untouched.
    static func reading(of html: String, as request: HTMLArticleRequest?) -> String {
        guard let request, let article = article(inPage: html, pageURL: request.sourceURL) else { return html }
        return articlePage(article, sourceURL: request.sourceURL)
    }

    /// The page reader mode reads for `article`: its title as a heading, a
    /// "From example.com" line when it came from the web, its content, and a
    /// link to its page, as a feed's article is written
    /// (`SavedArticleHTML.page`).
    static func articlePage(_ article: Article, sourceURL: URL?) -> String {
        SavedArticleHTML.page(
            title: article.title,
            author: article.byline,
            byline: sourceURL.map { HTMLReadingWording.fromHost(FeedHost.of($0)) },
            body: article.contentHTML,
            link: sourceURL
        )
    }

    /// `text` without the white space around it, or nil when nothing is left.
    private static func trimmed(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - An Article's Page, As TextMouth Saves or Reads It

/// The HTML page TextMouth writes around an article's content: a feed
/// article's book (`FeedEpisodeImporter.articleHTML`), and reader mode's
/// reading of a web page (`HTMLReaderMode.articlePage`), in one place so
/// both read alike.
enum SavedArticleHTML {
    /// A page titled `title`, with `title` as its first heading, the line
    /// `byline` under it, `body` (HTML, written as it is), and a "Read on
    /// the web:" link to `link`. `author` goes in the page's author
    /// metadata, where the HTML reader finds a book's author. Each of
    /// `title`, `author`, `byline`, and `link` is left out when nil.
    static func page(title: String?, author: String?, byline: String?, body: String, link: URL?) -> String {
        let escaped = FeedTextConverter.escaped
        var parts = [
            "<!DOCTYPE html>", // l10n: no (HTML markup of the saved article, not interface text)
            "<html>",
            "<head>",
            "<meta charset=\"utf-8\">", // l10n: no (HTML markup of the saved article, not interface text)
        ]
        if let title {
            parts.append("<title>\(escaped(title))</title>")
        }
        if let author {
            parts.append("<meta name=\"author\" content=\"\(escaped(author))\">") // l10n: no (HTML markup of the saved article, not interface text)
        }
        parts += ["</head>", "<body>"]
        if let title {
            parts.append("<h1>\(escaped(title))</h1>")
        }
        if let byline {
            parts.append("<p>\(escaped(byline))</p>")
        }
        parts.append(body)
        if let link {
            // Translators: The line that starts the link to an article's web page, at the end of the article's text as TextMouth saves it as a book. The article's address follows as a link.
            let readOnTheWeb = InterfaceText.line("feedEpisodeImporter.articleHTML", "Read on the web:")
            parts.append("<p>\(escaped(readOnTheWeb)) <a href=\"\(escaped(link.absoluteString))\">\(escaped(FeedHost.of(link)))</a></p>")
        }
        parts += ["</body>", "</html>", ""]
        return parts.joined(separator: "\n")
    }
}
