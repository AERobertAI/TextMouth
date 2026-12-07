import Foundation

// MARK: - Text Read From a Feed

/// A summary or content as an item gives it: the HTML (or the plain text,
/// made HTML) the feed holds, read once through the app's HTML readers as
/// plain text, which VoiceOver and a braille display read, and as Markdown,
/// which keeps headings, emphasis, lists, and links.
package struct FeedText: Codable, Equatable, Sendable {
    /// The text as HTML: the feed's own markup, or its plain text with each
    /// line break made a break, so an article's book reads it as written.
    package var html: String
    /// The text as the HTML reader reads it, without markup.
    package var plainText: String
    /// The text as Markdown, as the HTML converter writes it.
    package var markdown: String
}
