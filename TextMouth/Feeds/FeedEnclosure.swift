import Foundation

// MARK: - The File an Item Offers

/// The file an item offers to download (an RSS enclosure, or an Atom link
/// whose relation is enclosure): its address, its MIME type, and its length.
package struct FeedEnclosure: Codable, Equatable, Sendable {
    /// Where the file is.
    package var url: URL
    /// The file's MIME type as the feed gives it, such as "audio/mpeg"; an
    /// advisory, which the address's extension backs up.
    package var mimeType: String?
    /// The file's length in bytes as the feed gives it, or nil when the feed
    /// gives none or gives 0, as LibriVox does. Often wrong, so it serves
    /// only as an estimate before a download starts.
    package var length: Int64?

    /// What kind of file the enclosure is, from its MIME type, or from its
    /// address's extension when the type says nothing useful.
    package var kind: FeedMediaKind {
        FeedMediaKind.of(mimeType: mimeType, url: url)
    }

    /// Whether the enclosure is audio or video, which TextMouth plays as an
    /// audiobook.
    package var isPlayable: Bool {
        kind != .other
    }

    /// The file an item offers among the files it lists, `candidates`: the
    /// first audio, the smaller download for a listener, else the first
    /// video, else `fallback`. RSS, Atom, and JSON Feed items all choose so.
    package static func preferred(among candidates: [FeedEnclosure], otherwise fallback: FeedEnclosure?) -> FeedEnclosure? {
        candidates.first { $0.kind == .audio } ?? candidates.first { $0.kind == .video } ?? fallback
    }
}
