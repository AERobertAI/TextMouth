import Foundation
import SwiftSoup
import TextMouthBase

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
package enum HTMLReaderMode {
    /// The fewest characters of text an article holds: under it, what the
    /// extractor found is a caption or a cookie notice, not an article, and
    /// the page is read whole (Readability's own least paragraph length).
    package static let minimumArticleCharacters = 140

    /// The most text a page may hold for the extractor to be run on it, in
    /// characters of its body's text: about 330,000 words, a long novel. A
    /// longer page is read whole, as a page without an article is, unless
    /// the listener asked for the search (`longestChosenPageCharacters`).
    ///
    /// Every limit here was measured on November 30, 2026 in a build like
    /// the app's Release build, on an 8 GB Apple silicon Mac, after the
    /// extractor's steps that grew with the square of a page were fixed
    /// (FU23, research/READER-MODE-SPEED-2026-11-30.md): its time and memory
    /// now grow as the page does. A news page of 2.0 million characters and
    /// 18,000 elements took 0.8 seconds and 64 MB; before, 400,000
    /// characters of the same page took 3.7 seconds and 256 MB.
    package static let longestPageCharacters = 2_000_000

    /// The most text a page may hold for the extractor to be run on it when
    /// the listener asked for it (`HTMLArticleRequest.searchesLongPages`: a
    /// file of their own that they set to Article only), about a whole Bible;
    /// the measures of `ExtractorWork` may then be two and a half times
    /// theirs too. In a build like Release on an 8 GB Mac, with FU23's
    /// fixes, a news page of 6.9 million characters took 3.0 seconds and
    /// 182 MB at its peak, and 4.9 million in a page of links (166,000
    /// elements) 8.6 seconds and 357 MB, the most of the pages measured.
    /// Every iPhone iOS 26 runs on has 3 GB or more, which leaves an app
    /// several times that; the wait is the listener's own choice.
    package static let longestChosenPageCharacters = 5_000_000

    /// The most steps SwiftSoup may be set by the taking of nodes out of
    /// one parent (`ExtractorWork.siblingSteps`): about 0.6 seconds. Taking
    /// a child out moves every child after it along, and the extractor
    /// takes out the white space between a div's blocks node by node, and
    /// the line breaks of a div of lines: 12,800 paragraphs with a line
    /// break between them in one div (330 million steps by this count) took
    /// 0.15 seconds there, and as many pairs of `<br>` in one div (980
    /// million) 0.57.
    package static let mostSiblingSteps = 1_000_000_000

    /// The most text the extractor may be set to read again
    /// (`ExtractorWork.nestedTextBytes`), in bytes: about 1.3 seconds. It
    /// reads the whole text of a candidate, and of each div, section,
    /// table, and list it weighs, so text costs once for each element
    /// around it: 44 nanoseconds for each byte at each level, measured on
    /// paragraphs nested a hundred divs deep, in English and in Japanese. A
    /// page of 2 million bytes of text fits when its text lies 15 elements
    /// deep on average, as articles do.
    package static let mostNestedTextBytes = 30_000_000

    /// The most elements a page's body may hold for the extractor to be run
    /// on it (`ExtractorWork.elements`): about 2.7 seconds and 200 MB. Past
    /// the two measures above, its work and memory grow with every element,
    /// by about 27 microseconds and 2 KB a piece (118,000 small elements
    /// took 3.2 seconds and 239 MB). A page of a million characters of
    /// running text holds some 10,000.
    package static let mostElements = 100_000

    /// What the vendored extractor would cost on a page, counted before it
    /// runs, so that a page it would take long over, which can be well
    /// under `longestPageCharacters`, is read whole instead: the elements
    /// it walks (`elements`), and the two costs that depend on how a page
    /// is laid out, not on its length:
    /// - nodes taken out of a parent one by one, each moving the children
    ///   after it along (`siblingSteps`);
    /// - text read again for every element around it (`nestedTextBytes`).
    package struct ExtractorWork: Equatable {
        /// For each element of the body, the body included: its element
        /// children times its child nodes, which the steps of taking nodes
        /// out of it one by one grow with.
        package var siblingSteps: Int
        /// For each element of the body, the body included: the bytes of
        /// text under it.
        package var nestedTextBytes: Int
        /// The elements of the body, the body included.
        package var elements: Int

        /// Work counted already, as a test names it.
        package init(siblingSteps: Int, nestedTextBytes: Int, elements: Int = 0) {
            self.siblingSteps = siblingSteps
            self.nestedTextBytes = nestedTextBytes
            self.elements = elements
        }

        /// The work on `document`'s body, counted in one walk without
        /// recursion, its time and memory linear in the page. Neither sum
        /// can overflow: each is at most the page's nodes times its nodes or
        /// its bytes, which the markup's limits hold far under `Int.max`
        /// (`MarkupGuard.Limits.standard`).
        package init(of document: Document) {
            self.init(siblingSteps: 0, nestedTextBytes: 0)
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
                nestedTextBytes += text
            }
        }

        /// Whether the extractor may run on the page: each measure within
        /// its limit (`mostSiblingSteps`, `mostNestedTextBytes`,
        /// `mostElements`).
        package var fitsTheExtractor: Bool {
            fits(pagesUpTo: HTMLReaderMode.longestPageCharacters)
        }

        /// Whether the extractor may run on the page in a search of pages of
        /// up to `longest` characters: each limit grows with `longest` as a
        /// page's measures do. The products stay far under `Int.max`.
        package func fits(pagesUpTo longest: Int) -> Bool {
            let scaled = { (limit: Int) in limit * longest / HTMLReaderMode.longestPageCharacters }
            return siblingSteps <= scaled(HTMLReaderMode.mostSiblingSteps) && nestedTextBytes <= scaled(HTMLReaderMode.mostNestedTextBytes)
                && elements <= scaled(HTMLReaderMode.mostElements)
        }
    }

    /// The article found in a page.
    package struct Article: Equatable, Sendable {
        /// Its title, when the page names one.
        package var title: String?
        /// Who wrote it, when the page says.
        package var byline: String?
        /// Its content, as HTML.
        package var contentHTML: String
    }

    /// The article the page `html` holds, or nil when it holds none worth
    /// trusting: the page can't be parsed, it holds more text than the
    /// extractor is run on (`longestPageCharacters`) or would set it more
    /// work than it may do (`ExtractorWork`), the extractor finds nothing,
    /// the page does not look like an article
    /// (`ReaderArticle.looksLikeAnArticle`), or what was found is shorter
    /// than `minimumArticleCharacters`. A page that does not look like an
    /// article is not searched for one: the search would be thrown away.
    /// `pageURL`, the address the page came from, resolves its relative links.
    /// `searchingLongPages` raises the limits to those of a search the
    /// listener asked for (`longestChosenPageCharacters`).
    package static func article(inPage html: String, pageURL: URL? = nil, searchingLongPages: Bool = false) -> Article? {
        let request = HTMLArticleRequest(sourceURL: pageURL, searchesLongPages: searchingLongPages)
        return extract(html, as: request, keepingPageTitle: false)?.article
    }

    /// Only a web import needs the page's own title, which can differ from
    /// the article heading. Read it before the extractor rewrites the tree.
    private static func extract(
        _ html: String, as request: HTMLArticleRequest, keepingPageTitle: Bool
    ) -> (article: Article, title: String?)? {
        let longest = request.searchesLongPages ? longestChosenPageCharacters : longestPageCharacters
        // The body's text is counted and let go at once, not held through the search.
        guard let document = try? MarkupGuard.parse(html, baseURI: request.sourceURL?.absoluteString ?? ""),
              let bodyCharacters = (try? document.body()?.text())?.utf16.count, bodyCharacters <= longest,
              ReaderArticle.looksLikeAnArticle(document), ExtractorWork(of: document).fits(pagesUpTo: longest) else { return nil }
        let title = keepingPageTitle ? pageTitle(of: document) : nil
        guard let found = ReaderArticle.extract(from: document),
              found.textLength >= minimumArticleCharacters else { return nil }
        return (Article(title: trimmed(found.title), byline: trimmed(found.byline), contentHTML: found.html), title)
    }

    /// The page `html` as a book reads it under `request`: for reader mode,
    /// a page of the article alone (`articlePage(_:sourceURL:)`), or the
    /// page as it is when no article is found; for no request, the whole
    /// page, untouched.
    package static func reading(of html: String, as request: HTMLArticleRequest?) -> String {
        selectedArticle(in: html, as: request, keepingPageTitle: false)?.html ?? html
    }

    /// A separate page for a trusted article. When a search fails, its tree
    /// can already have lost nodes, so the caller reads the original HTML.
    private static func selectedArticle(
        in html: String, as request: HTMLArticleRequest?, keepingPageTitle: Bool
    ) -> (html: String, title: String?)? {
        guard let request, let found = extract(html, as: request, keepingPageTitle: keepingPageTitle) else { return nil }
        return (articlePage(found.article, sourceURL: request.sourceURL), found.title)
    }

    /// The original title and the text a reload compares. A whole page has
    /// its title read before conversion removes any duplicate navigation.
    package static func webReading(of html: String, as request: HTMLArticleRequest?) throws -> (title: String?, text: String) {
        let article = selectedArticle(in: html, as: request, keepingPageTitle: true)
        let page = article?.html ?? html
        let document = try MarkupGuard.parse(page)
        // A heading found by reader mode cannot supply a missing page title.
        let title = article == nil ? pageTitle(of: document) : article?.title
        let text = try HTMLToMarkdownConverter.convert(
            document: document, readingFlow: PublicationSemantics.ReadingFlow(source: page),
            stripDuplicateNavigation: true, includesPages: false
        )
        return (title, text)
    }

    /// A missing or blank HTML title leaves the book named by its file.
    package static func pageTitle(of document: Document) -> String? {
        trimmed(try? document.title())
    }

    /// The page reader mode reads for `article`: its title as a heading, a
    /// "From example.com" line when it came from the web, its content, and a
    /// link to its page, as a feed's article is written
    /// (`SavedArticleHTML.page`).
    package static func articlePage(_ article: Article, sourceURL: URL?) -> String {
        SavedArticleHTML.page(
            title: article.title,
            author: article.byline,
            byline: sourceURL.map { Self.fromHost(FeedHost.of($0)) },
            body: article.contentHTML,
            link: sourceURL
        )
    }

    /// The line under an article's title in reader mode: where it came from.
    package static func fromHost(_ host: String) -> String {
        // Translators: Line under a web article's title as TextMouth reads it in reader mode. %@ is the web site's host name, such as example.com.
        InterfaceText.line("htmlReading.fromHost", "From \(host)")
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
package enum SavedArticleHTML {
    /// A page titled `title`, with `title` as its first heading, the line
    /// `byline` under it, `body` (HTML, written as it is), and a "Read on
    /// the web:" link to `link`. `author` goes in the page's author
    /// metadata, where the HTML reader finds a book's author. Each of
    /// `title`, `author`, `byline`, and `link` is left out when nil.
    package static func page(title: String?, author: String?, byline: String?, body: String, link: URL?) -> String {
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
