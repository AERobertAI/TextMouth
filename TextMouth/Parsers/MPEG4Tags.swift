import Foundation

/// The title, author, and length of an MPEG-4 or QuickTime file, read from
/// its movie header by hand: for a file that no Apple framework may open,
/// because it holds Opus or Vorbis (`MPEG4SoundTracks`), and that the import
/// is about to convert (B88). Every other file's come from AVFoundation
/// first, and from here what it leaves out
/// (`AudioPlaybackService.extractFullMetadata`).
package struct MPEG4Tags: Equatable, Sendable {
    /// What the file says of itself; a field it leaves out is empty.
    package let tags: OwnAudioTags
    /// How long the movie lasts, in seconds; nil when the header doesn't say,
    /// as a fragmented file's may not.
    package let duration: TimeInterval?

    /// The tags of the file at `url`; nil when it can't be read as a regular
    /// file or has no movie header.
    package init?(at url: URL) {
        guard let bytes = OwnAudioBytes(path: url.path) else { return nil }
        self.init(bytes, fileExtension: url.pathExtension)
    }

    /// The tags of the file `bytes`, whose name ends in `fileExtension`; nil
    /// when it has no movie header.
    ///
    /// iTunes keeps them in `udta` > `meta` > `ilst`, and QuickTime in `udta`
    /// itself, under the same names: "©nam" is the title, and "----" a tag
    /// whose name its writer chose. The first of a name wins. The artist is
    /// the first of the artist, the author, and the album's artist, as in a
    /// file FFmpeg reads (`FFmpegReport.bookTags(in:)`), and the series and
    /// the narrator are those `AudiobookTags` finds.
    package init?(_ bytes: OwnAudioBytes, fileExtension: String = "") {
        let boxes = MPEG4Boxes(bytes)
        guard let movie = boxes.first(["moov"])?.content else { return nil }
        // Every text by its name, in the file's order: a narrator's name given again is another narrator's.
        var found: [AudiobookTags.Tag] = []
        for box in boxes.contents(["udta"], in: movie).flatMap({ boxes.boxes(in: $0) }) {
            if box.type == "meta" {
                // In MPEG-4, a version and flags come before the first box; in QuickTime, nothing does.
                let isPlain = bytes.readUpTo(at: box.content.lowerBound + 4, count: 4) == Array("hdlr".utf8)
                let inside = min(box.content.lowerBound + (isPlain ? 0 : 4), box.content.upperBound)..<box.content.upperBound
                for item in boxes.contents(["ilst"], in: inside).flatMap({ boxes.boxes(in: $0) }) {
                    // A value has its type (1 for UTF-8, 2 for UTF-16, 21 for a whole number) and its language, four
                    // bytes each, before it, and a name of the writer's own its version and flags. An item has several
                    // values where its writer gave it several, as for two narrators.
                    let own = item.type == "----" ? boxes.first(["name"], in: item.content) : nil
                    let name = own.map { String(decoding: Self.start(of: $0.content, in: bytes).dropFirst(4), as: UTF8.self) } ?? item.type
                    for content in boxes.contents(["data"], in: item.content) {
                        let value = Self.start(of: content, in: bytes)
                        guard value.count >= 8 else { continue }
                        if value[3] == 21 {
                            found.append((name, String(value.dropFirst(8).prefix(4).reduce(0) { $0 << 8 | Int($1) })))
                        } else {
                            Self.keep(value.dropFirst(8), as: value[3] == 2 ? .utf16BigEndian : .utf8, named: name, in: &found)
                        }
                    }
                }
            } else if let name = Self.threeGPNames[box.type] {
                // 3GPP TS 26.244 §8. Version and flags, then the two-byte language, then UTF-8
                // or UTF-16 with a byte order mark. A performer may be an audiobook's narrator.
                let value = Self.start(of: box.content, in: bytes)
                guard value.count > 6, value.prefix(4).allSatisfy({ $0 == 0 }) else { continue }
                let text = value.dropFirst(6)
                let wide = text.starts(with: [0xFE, 0xFF]) || text.starts(with: [0xFF, 0xFE])
                Self.keep(text, as: wide ? .utf16 : .utf8, named: name, in: &found)
            } else if box.type.hasPrefix("©") {
                // A text has its length and its language, two bytes each, before it.
                let value = Self.start(of: box.content, in: bytes)
                guard value.count >= 4 else { continue }
                Self.keep(value.dropFirst(4).prefix(Int(BigEndianBytes.uint16(value, at: 0))), as: .utf8, named: box.type, in: &found)
            }
        }
        // The first of a name is the title's, the artist's, and so on.
        let texts = Dictionary(found, uniquingKeysWith: { first, _ in first })
        let artist = texts["©ART"] ?? texts["©aut"] ?? texts["aART"] ?? ""
        tags = OwnAudioTags(
            title: texts["©nam"] ?? "",
            artist: artist,
            album: texts["©alb"] ?? "",
            genre: texts["©gen"] ?? "",
            date: texts["©day"] ?? "",
            details: AudiobookTags.details(of: found, author: artist, fileExtension: fileExtension)
        )
        duration = boxes.first(["mvhd"], in: movie).flatMap { Self.duration(Self.start(of: $0.content, in: bytes)) }
    }

    /// The 3GP user-data boxes under the names our other tag readers use.
    private static let threeGPNames = ["titl": "©nam", "auth": "©aut", "perf": "performer", "gnre": "©gen"]

    /// The bytes at `range`, no more than a tag's text may take
    /// (`OwnAudioTagReader.maximumFieldBytes`): a cover picture is never read.
    private static func start(of range: Range<Int>, in bytes: OwnAudioBytes) -> [UInt8] {
        bytes.readUpTo(at: range.lowerBound, count: min(range.count, OwnAudioTagReader.maximumFieldBytes))
    }

    /// Keeps the text `bytes` spell in `encoding` under `name`, unless it is
    /// empty. Bytes that are not of the encoding are read as Windows-1252,
    /// which older tools wrote.
    private static func keep(
        _ bytes: ArraySlice<UInt8>, as encoding: String.Encoding, named name: String, in found: inout [AudiobookTags.Tag]
    ) {
        let data = Data(bytes)
        let text = (String(data: data, encoding: encoding) ?? TextFileDecoder.windows1252Text(data))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        if !text.isEmpty { found.append((name, text)) }
    }

    /// The length a movie header (`mvhd`) states: its duration divided by its
    /// units in a second, which follow two dates. Version 1 has 64-bit dates
    /// and duration. Nil when it is zero or the header is too short.
    private static func duration(_ header: [UInt8]) -> TimeInterval? {
        guard let version = header.first, header.count >= (version == 1 ? 32 : 20) else { return nil }
        let units = BigEndianBytes.uint32(header, at: version == 1 ? 20 : 12)
        let length = version == 1 ? BigEndianBytes.uint64(header, at: 24) : UInt64(BigEndianBytes.uint32(header, at: 16))
        return units > 0 && length > 0 ? Double(length) / Double(units) : nil
    }
}
