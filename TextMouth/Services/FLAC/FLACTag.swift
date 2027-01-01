import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// The tags TextMouth writes in a FLAC file (FMT39): a Vorbis comment block,
/// a list of NAME=value lines, as the FLAC format and the Vorbis comment
/// specification lay it out. The title and artist, the narrator, series, and
/// number under the names audiobook programs give them, and each chapter as
/// the two lines that FFmpeg and AVFoundation read as chapters:
/// CHAPTER001=00:01:02.345 for its start and CHAPTER001NAME for its title.
struct FLACTag: Equatable, Sendable {
    /// The title; empty for none.
    var title = ""
    /// The author, or nil for none.
    var artist: String?
    /// The narrator, the series, and the number there, each empty for none.
    var details = NamedDetails()
    /// Absent on a render that has no library book.
    var publication: ExportBookDetails?
    /// The chapter markers, in order.
    var chapters: [AudioRenderChapter] = []
    /// The optional PICTURE after this block, separate from the comments.
    var cover: AudioExportCover?

    /// The most chapters a FLAC file holds: as many as the three digits of
    /// their names can number from 001.
    static let maximumChapters = 999

    /// The tag's lines, in order.
    var comments: [String] {
        var lines: [String] = []
        /// Adds the line `name`, unless its value is empty.
        func add(_ name: String, _ value: String) {
            if !value.isEmpty { lines.append("\(name)=\(value)") }
        }
        add("TITLE", title) // l10n: no (the name of a tag)
        add("ARTIST", artist ?? "") // l10n: no (the name of a tag)
        for tag in AudiobookTags.customTags(for: details) { add(tag.name, tag.value) }
        if let publication {
            for tag in publication.audioPublicationTags { add(tag.name, tag.value) }
            add("DESCRIPTION", publication.bookDescription ?? "") // l10n: no (FLAC tag)
            for subject in publication.named.subjects ?? [] { add("SUBJECT", subject) } // l10n: no (FLAC tag)
            for person in publication.named.translators ?? [] { add("TRANSLATOR", person) } // l10n: no (FLAC tag)
            for person in publication.named.editors ?? [] { add("EDITOR", person) } // l10n: no (FLAC tag)
        }
        for (index, chapter) in chapters.prefix(Self.maximumChapters).enumerated() {
            let name = "CHAPTER\((index + 1).zeroPadded(toDigits: 3))"
            add(name, Self.time(chapter.start))
            add("\(name)NAME", chapter.title)
        }
        return lines
    }

    /// The block's bytes, without its header: the name of the program that
    /// wrote it, then the lines, each text after its length and the lines after
    /// their count, in 32 bits, the least byte first.
    func encoded() -> Data {
        /// `text` after its length.
        func measured(_ text: String) -> Data { Self.count(text.utf8.count) + Data(text.utf8) }
        let lines = comments
        return lines.reduce(into: measured("TextMouth") + Self.count(lines.count)) { $0 += measured($1) }
    }

    /// `value` in 32 bits, the least byte first.
    private static func count(_ value: Int) -> Data {
        withUnsafeBytes(of: UInt32(clamping: value).littleEndian) { Data($0) }
    }

    /// `seconds` as a chapter line writes a time: hours, minutes, seconds, and
    /// milliseconds, "00:01:02.345".
    static func time(_ seconds: TimeInterval) -> String {
        let milliseconds = Int((max(0, seconds) * 1_000).rounded())
        let whole = milliseconds / 1_000
        let parts = [whole / 3_600, whole / 60 % 60, whole % 60].map { $0.zeroPadded(toDigits: 2) }
        return "\(parts.joined(separator: ":")).\((milliseconds % 1_000).zeroPadded(toDigits: 3))"
    }
}
