import Foundation

/// Reads a Nero chapter list (the `chpl` atom) from an MPEG-4 file's own
/// bytes. AVFoundation reads a QuickTime chapter track but not a `chpl` atom
/// on its own, and some audiobook tools write only that atom, so such a book
/// would show no headings. The atom lives at `moov` > `udta` > `chpl`.
///
/// This reader opens no Apple audio API: it steps over the file's boxes by
/// their headers (`MPEG4Boxes`), never reading the media data, and reads the
/// one small atom. Whatever the bytes are, nothing here may trap or loop
/// without a bound, and a malformed file simply has no chapters.
package enum NeroChapterReader {
    /// One chapter of a Nero list.
    package struct Chapter: Equatable, Sendable {
        /// The chapter's title; empty when the file gave none.
        package let title: String
        /// Where the chapter starts, in seconds from the file's start.
        package let start: TimeInterval

        /// Makes one from each stored property, as the initializer Swift writes does; written
        /// out so that code outside this module can call it (FR76).
        package init(title: String, start: TimeInterval) {
            self.title = title
            self.start = start
        }
    }

    // MARK: - Limits

    /// The largest `chpl` payload read; a larger atom is refused.
    package static let maxPayloadLength = 1_048_576
    /// One `chpl` start tick is 100 nanoseconds: ten million to the second.
    private static let ticksPerSecond = 10_000_000.0

    // MARK: - Reading a file

    /// The extensions (lower case) of the MPEG-4 files that may hold a `chpl` atom.
    private static let mpeg4Extensions: Set<String> = ["m4a", "m4b", "mp4", "m4v", "mov"]

    /// Whether `url`'s extension (in any case) names an MPEG-4 file.
    package static func mayHoldChapterList(_ url: URL) -> Bool {
        mpeg4Extensions.contains(url.pathExtension.lowercased())
    }

    /// The Nero chapters of the MPEG-4 file at `url`, in the atom's order;
    /// empty when the file has no `chpl` atom, cannot be read, or is malformed
    /// (a box on the way to the atom, or the atom, runs past what holds it).
    package static func read(at url: URL) -> [Chapter] {
        guard let bytes = OwnAudioBytes(path: url.path) else { return [] }
        let boxes = MPEG4Boxes(bytes)
        // Walk down: the top level to `moov`, `moov` to `udta`, `udta` to `chpl`.
        var range = 0..<bytes.count
        for type in ["moov", "udta", "chpl"] {
            guard let box = boxes.first([type], in: range), !box.isCut else { return [] }
            range = box.content
        }
        // The payload is bounded before it is read.
        guard range.count <= maxPayloadLength else { return [] }
        return parse(chpl: bytes.readUpTo(at: range.lowerBound, count: range.count))
    }

    /// The chapters of the MPEG-4 file at `url` as a conversion of it keeps
    /// them (B88): its chapter track's (`QuickTimeChapterTrack`), or else its
    /// Nero list's, the order a book's are looked for in
    /// (`AudioPlaybackService.extractChapters`). The earliest is taken to
    /// begin at 0, as a book's is (`bookChapters(from:fileDuration:)`), so the
    /// file written has the chapters the book has, and none before them.
    package static func chaptersToKeep(of url: URL) -> [Chapter] {
        var chapters = QuickTimeChapterTrack.read(at: url)
        if chapters.isEmpty { chapters = read(at: url) }
        guard let earliest = chapters.indices.min(by: { chapters[$0].start < chapters[$1].start }) else { return [] }
        chapters[earliest] = Chapter(title: chapters[earliest].title, start: 0)
        return chapters
    }

    // MARK: - Reading the payload

    /// The chapters of a `chpl` payload (the bytes after the box header), as
    /// FFmpeg's `mov_read_chpl` reads it: a version byte and three flag bytes,
    /// four more bytes when the version is not 0, a one-byte count, then per
    /// chapter a 64-bit big-endian start in 100-nanosecond units, a one-byte
    /// title length, and the title. A payload that ends partway keeps the
    /// chapters read whole before the break.
    package static func parse(chpl payload: [UInt8]) -> [Chapter] {
        guard let version = payload.first else { return [] }
        // The version and flags, then (version 1 and later) four reserved bytes.
        var position = version == 0 ? 4 : 8
        guard position < payload.count else { return [] }
        let count = Int(payload[position])
        position += 1

        var chapters: [Chapter] = []
        for _ in 0..<count {
            // A start and a title length must fit before the title is read.
            guard payload.count - position >= 9 else { break }
            let start = BigEndianBytes.uint64(payload, at: position)
            let titleLength = Int(payload[position + 8])
            position += 9
            guard payload.count - position >= titleLength else { break }
            let title = decodeTitle(payload[position..<(position + titleLength)])
            position += titleLength
            chapters.append(Chapter(title: title, start: Double(start) / ticksPerSecond))
        }
        return chapters
    }

    /// A title cut at its first NUL byte (as FFmpeg reads one: the rest is
    /// padding or garbage), then read as UTF-8, or as Windows-1252 when the
    /// bytes are not valid UTF-8 (the shared rule of `TextFileDecoder`, which
    /// gives the curly quotes a Windows tool writes at 0x93 and 0x94), with
    /// white space trimmed from both ends.
    static func decodeTitle(_ bytes: ArraySlice<UInt8>) -> String {
        // Stop at the first NUL; a title that starts with one is empty.
        let data = Data(bytes.prefix(while: { $0 != 0 }))
        let text = String(data: data, encoding: .utf8) ?? TextFileDecoder.windows1252Text(data)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - The book's chapters

    /// Makes a book's chapters, in the shape `AudioPlaybackService.extractChapters`
    /// returns, from a Nero list and the file's length:
    /// - none when the length is not known (not a finite number above zero):
    ///   the last chapter's end would be unknown, and a damaged start could
    ///   give a chapter of any length, so the book keeps one chapter, as
    ///   without a list;
    /// - sorted by start, equal starts keeping their file order;
    /// - a chapter at or past the file's end dropped, and so is a repeat of
    ///   a start already taken;
    /// - the first chapter taken to begin at 0, so the chapters cover the file;
    /// - each lasting until the next one's start, the last until the file's end;
    /// - an empty title named "Chapter N", N being the chapter's place from 1.
    package static func bookChapters(from chapters: [Chapter], fileDuration: TimeInterval)
        -> [(title: String, startTime: TimeInterval, duration: TimeInterval)] {
        guard fileDuration.isFinite, fileDuration > 0 else { return [] }
        let ordered = chapters.enumerated()
            .sortedStably { $0.element.start != $1.element.start ? $0.element.start < $1.element.start : $0.offset < $1.offset }
            .map(\.element)

        // Drop what lies past the end and repeated starts (the list is sorted).
        var kept: [Chapter] = []
        for chapter in ordered {
            if chapter.start >= fileDuration { continue }
            if let last = kept.last, last.start == chapter.start { continue }
            kept.append(chapter)
        }

        return kept.enumerated().map { index, chapter in
            let start = index == 0 ? 0 : chapter.start
            let next = index + 1 < kept.count ? kept[index + 1].start : fileDuration
            return (title: chapter.title.isEmpty ? "Chapter \(index + 1)" : chapter.title, // l10n: no (stored id: a chapter title the book keeps as written, question 9)
                    startTime: start,
                    duration: max(0, next - start))
        }
    }
}
