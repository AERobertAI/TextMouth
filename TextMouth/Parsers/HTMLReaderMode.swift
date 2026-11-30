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
    /// long article). A longer page, such as a whole book kept as one HTML
    /// file, is read whole, as a page without an article is. What the
    /// extractor costs depends on how the text is laid out more than on its
    /// length (`ExtractorWork`): measured on November 30, 2026, 258,000
    /// characters in 100 paragraphs took 0.3 seconds, and 1.3 million in
    /// 3,000 paragraphs side by side over a minute and 8 GB.
    static let longestPageCharacters = 150_000

    /// The most steps the extractor's walk across siblings may take on a
    /// page (`ExtractorWork.siblingSteps`): about a second in a debug
    /// build. Measured on November 30, 2026, 1,000 paragraphs side by side
    /// (1,000,000 steps) took 2.0 seconds in a debug build, 2,000 took 7, and
    /// the same 2,000 in groups of 20 (50,000 steps) took 0.3.
    static let mostSiblingSteps = 1_000_000

    /// The most text the extractor may read again for the parents of a
    /// page's paragraphs (`ExtractorWork.parentTextBytes`), in bytes: about
    /// a second in a debug build, and 200 MB of memory, which the reading
    /// holds until the extraction ends (about 2.5 MB for each million bytes).
    /// Measured on November 30, 2026, 300 paragraphs under one parent over
    /// 129,000 bytes of text (39 million) took 0.56 seconds and 96 MB.
    static let mostParentTextBytes = 80_000_000

    /// The most elements a page's body may hold for the extractor to be run
    /// on it (`ExtractorWork.elements`): past the two steps above, its work
    /// and memory grow with every element, by about 0.15 ms and 5 KB a piece
    /// in a debug build (November 30, 2026: 21,000 elements in small groups
    /// took 4.6 seconds and 122 MB), so a page that is almost all markup,
    /// many elements under a few children each, could take minutes and
    /// gigabytes within both other limits. Real pages hold a few thousand.
    static let mostElements = 50_000

    /// What the vendored extractor would cost on a page, counted before it
    /// runs, so that a page of many small elements, which can be well under
    /// `longestPageCharacters`, is read whole instead of taking minutes and
    /// gigabytes: the elements it walks (`elements`), and its two steps whose
    /// cost grows faster than a page:
    /// - its walk from each element to the next asks SwiftSoup for the
    ///   element's next sibling, which lists the parent's children again
    ///   (`Element.nextElementSibling()`), so a parent costs its element
    ///   children times its child nodes (`siblingSteps`);
    /// - for each paragraph it reads the whole text of the paragraph's
    ///   parent (`isCompactStandaloneBylineParagraph`), so a parent costs
    ///   its element children, each of which may be a paragraph by then,
    ///   times the bytes of text under it (`parentTextBytes`).
    struct ExtractorWork: Equatable {
        /// For each element of the body, the body included: its element
        /// children times its child nodes.
        var siblingSteps: Int
        /// For each element of the body, the body included: its element
        /// children times the bytes of text under it.
        var parentTextBytes: Int
        /// The elements of the body, the body included.
        var elements: Int

        /// Work counted already, as a test names it.
        init(siblingSteps: Int, parentTextBytes: Int, elements: Int = 0) {
            self.siblingSteps = siblingSteps
            self.parentTextBytes = parentTextBytes
            self.elements = elements
        }

        /// The work on `document`'s body, counted in one walk without
        /// recursion, its time and memory linear in the page. Neither sum
        /// can overflow: each is at most the page's nodes times its nodes or
        /// its bytes, which the markup's limits hold far under `Int.max`
        /// (`MarkupGuard.Limits.standard`).
        init(of document: Document) {
            self.init(siblingSteps: 0, parentTextBytes: 0)
            guard let body = document.body() else { return }
            // Every element of the body in document order, each before its
            // children, so the list read backwards meets every element after
            // all of its own.
            var walked: [Element] = []
            FeedHTMLWalk.visit(body) { element in
                walked.append(element)
                return true
            }
            elements = walked.count
            // The bytes of text under each element counted but whose parent
            // is not yet, dropped as the parent takes them.
            var textUnder: [ObjectIdentifier: Int] = [:]
            for element in walked.reversed() {
                let nodes = element.getChildNodes()
                var text = 0
                var elementChildren = 0
                for node in nodes {
                    if let child = node as? Element {
                        elementChildren += 1
                        text += textUnder.removeValue(forKey: ObjectIdentifier(child)) ?? 0
                    } else if let textNode = node as? TextNode {
                        text += textNode.getWholeText().utf8.count
                    }
                }
                textUnder[ObjectIdentifier(element)] = text
                siblingSteps += elementChildren * nodes.count
                parentTextBytes += elementChildren * text
            }
        }

        /// Whether the extractor may run on the page: both steps, and the
        /// elements, within their limits (`mostSiblingSteps`,
        /// `mostParentTextBytes`, `mostElements`).
        var fitsTheExtractor: Bool {
            siblingSteps <= HTMLReaderMode.mostSiblingSteps && parentTextBytes <= HTMLReaderMode.mostParentTextBytes
                && elements <= HTMLReaderMode.mostElements
        }
    }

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
    /// extractor is run on (`longestPageCharacters`) or would set it more
    /// work than it may do (`ExtractorWork`), the extractor finds nothing,
    /// the page does not look like an article
    /// (`ReaderArticle.isProbablyReaderable`), or what was found is shorter
    /// than `minimumArticleCharacters`.
    /// `pageURL`, the address the page came from, resolves its relative links.
    static func article(inPage html: String, pageURL: URL? = nil) -> Article? {
        guard let document = try? MarkupGuard.parse(html, baseURI: pageURL?.absoluteString ?? ""),
              let bodyText = try? document.body()?.text(), bodyText.utf16.count <= longestPageCharacters,
              ExtractorWork(of: document).fitsTheExtractor,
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
