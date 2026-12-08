import Foundation

// MARK: - Plain http

/// Which addresses travel in the clear (FR03). TextMouth may load plain http
/// feeds and enclosures (App Transport Security allows them), and a feed
/// that uses any is flagged so the listener can be warned.
package enum FeedTransport {
    /// Whether `url` is fetched over plain http rather than https.
    package static func isInsecure(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "http"
    }

    /// Whether `url` is an address TextMouth fetches at all: an http or
    /// https address with a host. Nothing else, such as a file address a
    /// feed names, is ever loaded.
    package static func isWebAddress(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host?.isEmpty == false
    }
}
