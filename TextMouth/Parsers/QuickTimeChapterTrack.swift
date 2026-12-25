import Foundation

/// Reads the chapters of an MPEG-4 or QuickTime file's chapter track from the
/// file's own bytes, for a file no Apple framework may open: one that holds
/// Opus or Vorbis, whose chapters a conversion keeps (FU81). AVFoundation
/// reads the same track of every other file.
///
/// A chapter track is a text track that a sound track names (`tref` >
/// `chap`): each of its samples is one chapter's title, and lasts as long as
/// the chapter. Only the header and those titles are read, never the sound.
/// Whatever the bytes are, nothing here may trap or loop without a bound; a
/// malformed track has no chapters.
package enum QuickTimeChapterTrack {
    /// The most rows read of one of a track's tables, and so the most chapters.
    package static let mostChapters = 10_000

    /// The chapters of the file at `url`, in the track's order: those of the
    /// first chapter track that has any, as a file may name several.
    package static func read(at url: URL) -> [NeroChapterReader.Chapter] {
        guard let bytes = OwnAudioBytes(path: url.path) else { return [] }
        let boxes = MPEG4Boxes(bytes)
        guard let movie = boxes.first(["moov"])?.content,
              let movieScale = numberAfterDates("mvhd", in: movie, of: boxes), movieScale > 0 else { return [] }
        let tracks = boxes.contents(["trak"], in: movie)
        let ids = tracks.map { numberAfterDates("tkhd", in: $0, of: boxes) }
        // Each once: a malformed list can name one track tens of thousands of times.
        var tried = Set<Int>()
        for id in tracks.flatMap({ numbers(["tref", "chap"], in: $0, of: boxes) }) where tried.insert(id).inserted {
            guard let track = ids.firstIndex(of: id) else { continue }
            let chapters = chapters(of: tracks[track], in: boxes, movieScale: movieScale)
            if !chapters.isEmpty { return chapters }
        }
        return []
    }

    // MARK: - One Track

    /// The chapters of `track`, the content of a `trak`: none when it holds
    /// no text, as a track of the chapters' pictures doesn't, or when its
    /// titles take more room than a Nero list may.
    private static func chapters(of track: Range<Int>, in boxes: MPEG4Boxes, movieScale: Int) -> [NeroChapterReader.Chapter] {
        guard let media = boxes.first(["mdia"], in: track)?.content,
              // The track's kind, "text" or "sbtl", follows the flags and QuickTime's component type.
              let kind = numbers(["hdlr"], in: media, of: boxes).dropFirst(2).first, [0x7465_7874, 0x7362_746C].contains(kind),
              let scale = numberAfterDates("mdhd", in: media, of: boxes), scale > 0,
              let table = boxes.first(["minf", "stbl"], in: media)?.content else { return [] }
        let sizes = sampleSizes(in: table, of: boxes)
        guard sizes.reduce(0, +) <= NeroChapterReader.maxPayloadLength else { return [] }
        let samples = Array(zip(samplePlaces(sizes, in: table, of: boxes), sizes))
        let shift = editShift(of: track, in: boxes, scale: scale, movieScale: movieScale)

        var chapters: [NeroChapterReader.Chapter] = []
        var sample = 0
        var time = 0
        // Each row is a number of samples in a row, and how long each lasts.
        for row in rows(["stts"], of: 2, in: table, of: boxes) {
            for _ in 0..<min(row[0], samples.count - sample) {
                let start = Double(time) / Double(scale) + shift
                time += row[1]
                // A chapter that an edit cuts off the start whole is none.
                if Double(time) / Double(scale) + shift > 0 {
                    let title = title(boxes.bytes.readUpTo(at: samples[sample].0, count: samples[sample].1))
                    chapters.append(NeroChapterReader.Chapter(title: title, start: max(0, start)))
                }
                sample += 1
            }
        }
        return chapters
    }

    /// A text sample's title: its length in two bytes, then the text, which
    /// is UTF-16 when it starts with a byte order mark and is otherwise read
    /// as a Nero list's titles are. What follows the text says how it looks.
    private static func title(_ sample: [UInt8]) -> String {
        guard sample.count >= 2 else { return "" }
        let text = sample.dropFirst(2).prefix(Int(BigEndianBytes.uint16(sample, at: 0)))
        guard text.starts(with: [0xFE, 0xFF]) || text.starts(with: [0xFF, 0xFE]) else { return NeroChapterReader.decodeTitle(text) }
        return (String(data: Data(text), encoding: .utf16) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// How many seconds after its own times `track` plays, by its edit list:
    /// the length of the empty edits it starts with, which FFmpeg writes when
    /// the first chapter doesn't start the file, less the place in its media
    /// where the next edit begins.
    private static func editShift(of track: Range<Int>, in boxes: MPEG4Boxes, scale: Int, movieScale: Int) -> TimeInterval {
        // A row is a length in the movie's time, a place in the media's (-1
        // for an empty edit), and a rate; version 1 has eight bytes for each time.
        let isLong = numbers(["edts", "elst"], in: track, of: boxes).first.map { $0 >> 24 == 1 } ?? false
        var shift = 0.0
        for row in rows(["edts", "elst"], of: isLong ? 5 : 3, in: track, of: boxes) {
            let length = isLong ? row[0] << 32 | row[1] : row[0]
            let place = isLong ? row[2] << 32 | row[3] : Int(Int32(truncatingIfNeeded: row[1]))
            guard place == -1 else { return shift - Double(place) / Double(scale) }
            shift += Double(length) / Double(movieScale)
        }
        return shift
    }

    // MARK: - A Track's Tables

    /// The size of each sample of the sample table `table`: one for all of
    /// them, then their number, then a size for each when the first is 0.
    private static func sampleSizes(in table: Range<Int>, of boxes: MPEG4Boxes) -> [Int] {
        let list = numbers(["stsz"], in: table, of: boxes)
        guard list.count >= 3 else { return [] }
        let count = min(list[2], mostChapters)
        return list[1] == 0 ? Array(list.dropFirst(3).prefix(count)) : Array(repeating: list[1], count: count)
    }

    /// Where each sample of the sample table `table` starts in the file, the
    /// samples being of `sizes`: they lie one after another in chunks, whose
    /// places take four bytes (`stco`) or eight (`co64`).
    private static func samplePlaces(_ sizes: [Int], in table: Range<Int>, of boxes: MPEG4Boxes) -> [Int] {
        let chunks = rows(["stco"], of: 1, in: table, of: boxes).map { $0[0] }
            + rows(["co64"], of: 2, in: table, of: boxes).map { $0[0] << 32 | $0[1] }
        // Each row is the first chunk, from 1, of a run of them, and the samples each holds.
        let runs = rows(["stsc"], of: 3, in: table, of: boxes)
        var run = 0
        var places: [Int] = []
        for (index, chunk) in chunks.enumerated() {
            while run + 1 < runs.count, runs[run + 1][0] <= index + 1 { run += 1 }
            guard run < runs.count, (0..<boxes.bytes.count).contains(chunk) else { return places }
            var place = chunk
            for size in sizes.dropFirst(places.count).prefix(runs[run][1]) {
                places.append(place)
                place += size
            }
        }
        return places
    }

    /// The number a header of the type `type` in `parent` gives after its two
    /// dates: a track's ID, or the ticks to a second of a movie or a media.
    /// Version 1 has eight bytes for each date.
    private static func numberAfterDates(_ type: String, in parent: Range<Int>, of boxes: MPEG4Boxes) -> Int? {
        let header = numbers([type], in: parent, of: boxes)
        return header.first.flatMap { header.dropFirst($0 >> 24 == 1 ? 5 : 3).first }
    }

    /// The rows, of `columns` numbers each, of the table reached by `path`
    /// from `parent`: after its version and flags, it says how many it has.
    private static func rows(_ path: [String], of columns: Int, in parent: Range<Int>, of boxes: MPEG4Boxes) -> [[Int]] {
        let list = numbers(path, in: parent, of: boxes)
        guard list.count >= 2 else { return [] }
        return (0..<min(list[1], mostChapters, (list.count - 2) / columns)).map { Array(list[(2 + $0 * columns)...].prefix(columns)) }
    }

    /// The content of the box reached by `path` from `parent`, as the
    /// four-byte numbers it is laid out in, the version and the flags being
    /// the first; no more of them than `mostChapters` rows of the widest
    /// table have. None without the box.
    private static func numbers(_ path: [String], in parent: Range<Int>, of boxes: MPEG4Boxes) -> [Int] {
        guard let content = boxes.first(path, in: parent)?.content else { return [] }
        let bytes = boxes.bytes.readUpTo(at: content.lowerBound, count: min(content.count, (3 + 5 * mostChapters) * 4))
        return stride(from: 0, to: bytes.count - 3, by: 4).map { Int(BigEndianBytes.uint32(bytes, at: $0)) }
    }
}
