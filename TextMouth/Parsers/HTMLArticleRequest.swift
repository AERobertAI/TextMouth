import Foundation

/// What reading a page in reader mode needs besides the page: the web
/// address it came from, for the "From example.com" line and the link at
/// its end; nil for a page that is a file of the listener's own. Passed to
/// the two readers of an HTML book (`BookParser.parse`, the Markdown
/// cache's `extractCache`); no request reads the whole page.
package struct HTMLArticleRequest: Equatable, Sendable {
    /// The address the page was added from, if any.
    package var sourceURL: URL?
    /// Whether the search goes on past the most text reader mode searches
    /// on its own (`HTMLReaderMode.longestPageCharacters`), up to the most
    /// it searches when asked (`longestChosenPageCharacters`).
    package var searchesLongPages = false

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(sourceURL: URL? = nil, searchesLongPages: Bool = false) {
        self.sourceURL = sourceURL
        self.searchesLongPages = searchesLongPages
    }
}
