import Foundation
import TextMouthArchives
import TextMouthParsers

// MARK: - What Kind of File an Enclosure Is

/// What kind of file an enclosure is.
package enum FeedMediaKind: String, Equatable, Sendable {
    /// Audio, imported as an audiobook.
    case audio
    /// Video, imported as an audiobook whose sound alone plays (the
    /// listener's decision of October 4).
    case video
    /// Anything else, such as a PDF or an image, which TextMouth does not
    /// download.
    case other

    /// The extensions of video files, which TextMouth imports as audiobooks
    /// whose sound alone plays, from feeds as from Open Book.
    package static let videoExtensions: Set<String> = ["mp4", "m4v", "mov"]

    /// The extensions of audio files: those the import pipeline takes as
    /// audiobooks (`BookFormat.audio`), but for video's, and but for the
    /// formats only an installed ffmpeg converts (`AudioFormatExtensions.ffmpeg`,
    /// FMT31): a feed fetches none of those, so an episode in one, such as
    /// Windows Media Audio, fails before its download, as it always has.
    package static let audioExtensions = Set(BookFormat.audio.fileExtensions)
        .subtracting(videoExtensions)
        .subtracting(AudioFormatExtensions.ffmpeg)

    /// The kind of a file whose MIME type is `mimeType` and whose address is
    /// `url`: by the type's top-level part when it is audio or video, and
    /// otherwise by the address's extension, since feeds often give a
    /// generic type ("application/octet-stream") or none.
    package static func of(mimeType: String?, url: URL) -> FeedMediaKind {
        let type = mimeType?.lowercased().trimmingCharacters(in: .whitespaces) ?? ""
        if type.hasPrefix("audio/") { return .audio }
        if type.hasPrefix("video/") { return .video }
        let fileExtension = url.pathExtension.lowercased()
        if audioExtensions.contains(fileExtension) { return .audio }
        if videoExtensions.contains(fileExtension) { return .video }
        return .other
    }
}
