import Foundation

// MARK: - A File an Item Links To

/// A file an item links to besides its enclosure: a transcript or a
/// chapters file (Podcasting 2.0).
struct FeedResource: Codable, Equatable, Sendable {
    /// Where the file is.
    var url: URL
    /// Its MIME type, such as "text/vtt" or "application/json+chapters".
    var mimeType: String?
}
