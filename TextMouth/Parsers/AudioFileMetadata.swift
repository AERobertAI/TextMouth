import Foundation
import os
import TextMouthBase

/// What the audiobook parser asks of an audio file that only the app can
/// read: its title and artist, and its chapter markers. The app reads them
/// with AVFoundation, opened as its player opens a file, with the FFmpeg
/// helper for a file only FFmpeg reads, and with TextMouth's own Ogg and
/// chapter-list readers (`AudioPlaybackService.extractMetadata(from:)` and
/// `extractChapters(from:)`). `AudioBookParser` names this seam alone (FR76):
/// the app's reader conforms to `AudioFileMetadataReading`, and
/// `LaunchSeams.install()` installs it first thing at launch (`install(_:)`).
/// Until then a file has no title, artist, or chapter markers, after an
/// `AUDIO_METADATA_READER_MISSING` line in the debug log, so an audiobook
/// read without the app, in a test or a tool, is titled by its file's name
/// and read as one chapter, and nothing traps.
package enum AudioFileMetadata {
    /// A chapter marker: its title, and where it starts and how long it
    /// lasts, in seconds of the file.
    package typealias Chapter = (title: String, startTime: TimeInterval, duration: TimeInterval)

    /// The app's reader, once installed (`install(_:)`); nil before.
    private static let installed = OSAllocatedUnfairLock<(any AudioFileMetadataReading)?>(initialState: nil)

    /// Sets the reader the parser's every question goes to: the app's
    /// (`AudioPlaybackService.ForParsers`), once, at launch
    /// (`LaunchSeams.install()`).
    package static func install(_ reader: any AudioFileMetadataReading) {
        installed.withLockUnchecked { $0 = reader }
    }

    /// The reader installed now, or nil before the app installs one.
    package static var installedReader: (any AudioFileMetadataReading)? {
        installed.withLockUnchecked { $0 }
    }

    /// The title and artist the file at `url` names, each nil when it names
    /// none, by the installed reader.
    package static func metadata(of url: URL) async -> (title: String?, artist: String?) {
        await metadata(of: url, by: installedReader)
    }

    /// The file's chapter markers, in its order, by the installed reader;
    /// none when it has none.
    package static func chapters(of url: URL) async -> [Chapter] {
        await chapters(of: url, by: installedReader)
    }

    /// `metadata(of:)` by `reader`; with none, no title and no artist, after
    /// one debug log line. The installed reader's way in, and a test's,
    /// which passes its own or none.
    package static func metadata(of url: URL, by reader: (any AudioFileMetadataReading)?) async -> (title: String?, artist: String?) {
        guard let reader else {
            logMissingReader(asked: "metadata")
            return (title: nil, artist: nil)
        }
        return await reader.metadata(of: url)
    }

    /// `chapters(of:)` by `reader`; with none, no chapters, after one debug
    /// log line.
    package static func chapters(of url: URL, by reader: (any AudioFileMetadataReading)?) async -> [Chapter] {
        guard let reader else {
            logMissingReader(asked: "chapters")
            return []
        }
        return await reader.chapters(of: url)
    }

    /// The debug log's line for a question asked with no reader installed:
    /// what was asked, never the file, whose name may be a book's title.
    private static func logMissingReader(asked question: String) {
        DiagnosticLog.event(.import, "AUDIO_METADATA_READER_MISSING: \(question): no audio metadata reader is installed")
    }
}

/// What reads an audio file's title, artist, and chapter markers for the
/// parsers: the app's reader (`AudioPlaybackService.ForParsers`), installed
/// at launch (`AudioFileMetadata.install(_:)`).
package protocol AudioFileMetadataReading: Sendable {
    /// The title and artist the file at `url` names, each nil when it names
    /// none.
    func metadata(of url: URL) async -> (title: String?, artist: String?)

    /// The file's chapter markers, in its order; none when it has none.
    func chapters(of url: URL) async -> [AudioFileMetadata.Chapter]
}
