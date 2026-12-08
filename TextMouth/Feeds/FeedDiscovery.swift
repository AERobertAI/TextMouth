import Foundation
import SwiftSoup
import TextMouthParsers

// MARK: - Feeds a Web Page Names (FR03)

/// A feed a web page names, which a listener can subscribe to.
package struct FeedLink: Equatable, Sendable {
    /// The feed's address.
    package var url: URL
    /// The page's title for the feed, when it gives one, such as "Comments
    /// Feed".
    package var title: String?
    /// The feed's MIME type, as the page gives it.
    package var mimeType: String
}

/// Finds the feeds a web page names (FR03): its `link` elements whose
/// relation is "alternate" and whose type is an RSS, Atom, or JSON feed's,
/// as RSS autodiscovery, JSON Feed 1.1, and the HTML standard describe
/// them, in the page's order, the first being the site's main feed.
///
/// The page's elements are walked directly, as `HTMLToMarkdownConverter`
/// walks a document, rather than through a SwiftSoup selector, whose cached
/// results hold on to the document. Nothing the page links to is fetched.
package enum FeedDiscovery {
    /// The MIME types of the feeds TextMouth reads. A JSON Feed's is
    /// application/feed+json; plain application/json is left out, since
    /// pages use it for other alternates, such as WordPress's REST API.
    package static let feedTypes: Set<String> = [
        "application/rss+xml", "application/atom+xml", "application/rdf+xml", "application/feed+json",
    ]

    /// How deep a page discovery reads may nest: deeper than any page the
    /// converter reads (`MarkupGuard.Limits.standard`), since discovery walks
    /// the page with a stack of its own, below, and converts nothing. What
    /// still calls itself for each level is SwiftSoup's own (marking a node's
    /// ancestors changed, finding its document), and on the 512 KiB stack of
    /// an import that reads 3,002 levels at the least in the app's Release
    /// build and 2,002 in a debug build (measured November 7, 2026). A tree
    /// can go twice as deep as the count, and two more: at 512 the deepest is
    /// 1,026 levels, about a third of Release's least and half of debug's.
    /// Real pages nest 10 to 36 levels.
    package static let deepestNesting = 512

    /// The feeds the page `html`, fetched from `pageURL`, names, each once,
    /// with relative addresses resolved from the page's base address.
    package static func feedLinks(inPage html: String, pageURL: URL) -> [FeedLink] {
        guard let document = try? MarkupGuard.parse(html, baseURI: pageURL.absoluteString, deepestNesting: deepestNesting) else { return [] }
        var links: [FeedLink] = []
        var seen = Set<String>()
        FeedHTMLWalk.visit(document) { element in
            if element.tagName().lowercased() == "link", let link = feedLink(element, pageURL: pageURL),
               seen.insert(link.url.absoluteString).inserted {
                links.append(link)
            }
            return true
        }
        return links
    }

    /// The feed the `link` element names, or nil when it names none: its
    /// relation must include "alternate", its type must be a feed's, and its
    /// address must be http or https.
    private static func feedLink(_ element: Element, pageURL: URL) -> FeedLink? {
        let relations = ((try? element.attr("rel")) ?? "").lowercased().split(whereSeparator: \.isWhitespace)
        let type = ((try? element.attr("type")) ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        guard relations.contains("alternate"), feedTypes.contains(type) else { return nil }
        let resolved = (try? element.absUrl("href")).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        let href = ((try? element.attr("href")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = resolved ?? URL(string: href, relativeTo: pageURL)?.absoluteURL,
              FeedTransport.isWebAddress(url) else { return nil }
        let title = ((try? element.attr("title")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return FeedLink(url: url, title: title.isEmpty ? nil : title, mimeType: type)
    }
}

// MARK: - Addresses Listeners Type

/// Reads an address a listener types or pastes for a feed (FR03).
package enum FeedAddress {
    /// The http or https address `text` names, or nil when it names none.
    ///
    /// Subscribe links on some sites use the feed, pcast, or itpc schemes,
    /// which mean http; "feed:https://…" wraps a whole address. An address
    /// without a scheme ("example.com/feed") is taken as https.
    package static func normalized(_ text: String) -> URL? {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, !address.contains(where: { $0.isWhitespace }) else { return nil }
        let lower = address.lowercased()
        for scheme in ["feed:", "pcast:", "itpc:"] where lower.hasPrefix(scheme) {
            address.removeFirst(scheme.count)
            if address.hasPrefix("//") {
                address = "https:" + address
            }
            break
        }
        if !address.lowercased().hasPrefix("http://"), !address.lowercased().hasPrefix("https://") {
            guard !address.contains("://") else { return nil }
            address = "https://" + address
        }
        guard let url = URL(string: address), FeedTransport.isWebAddress(url) else { return nil }
        return url
    }
}

extension FeedAddress {
    /// What two addresses of one feed share whatever their scheme, letter
    /// case of host, or trailing slash: its host, path, and query.
    package static func comparisonKey(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        var path = url.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        return host + path + (url.query.map { "?" + $0 } ?? "")
    }
}
