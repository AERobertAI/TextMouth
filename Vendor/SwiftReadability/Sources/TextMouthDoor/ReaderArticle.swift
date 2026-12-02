import Foundation

// TextMouth's own file, not SwiftReadability's (Vendor/SwiftReadability/README.md):
// the one public door of the SwiftSoup module to the vendored extractor, whose
// own declarations are all internal, so the compiler drops whatever this door
// never reaches.

/// The article a web page holds, as SwiftReadability (a Swift port of Mozilla's
/// Readability, Firefox's Reader View) finds it: reader mode's reading of a page.
public struct ReaderArticle: Sendable {
    /// The article's title, from the page's metadata or its `title` element.
    public let title: String?
    /// Who wrote it, when the page says.
    public let byline: String?
    /// The article's content as HTML, without the page's navigation, sidebars,
    /// comments, and the like.
    public let html: String
    /// How many characters of text the content reads as.
    public let textLength: Int
    /// Whether the page looks like one that holds an article at all
    /// (Readability's `isProbablyReaderable`): false for a page of links, a
    /// search form, or a page with too little running text, whose "article"
    /// is then a guess not worth trusting.
    public let isProbablyReaderable: Bool

    /// The article in `document`, or nil when the extractor finds none or
    /// fails. `document` is changed by the search (scripts and unlikely
    /// candidates are removed from it), so the caller hands over a tree
    /// parsed for this alone, and one already held to a safe depth: the
    /// extractor walks the tree recursively.
    public static func extract(from document: Document) -> ReaderArticle? {
        guard let found = try? Readability(document: document).parse() else { return nil }
        return ReaderArticle(
            title: found.title,
            byline: found.byline,
            html: found.content,
            textLength: found.length,
            isProbablyReaderable: found.readerable
        )
    }
}
