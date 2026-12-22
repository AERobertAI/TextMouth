import Foundation
import XCTest

/// Audio files of silence whose tags a test chooses, byte by byte: nothing
/// macOS offers writes a narrator or a series into an MP3 or an iTunes tag.
enum TaggedAudioFixtures {
    /// A tag's name and its value.
    typealias Tag = (name: String, value: String)

    /// `value` as four bytes, the highest first.
    private static func bigEndian(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    // MARK: - MPEG-4

    /// `body` as a box of the type `type`, whose characters are bytes: "©nrt".
    private static func box(_ type: String, _ body: Data) -> Data {
        bigEndian(UInt32(body.count + 8)) + type.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) } + body
    }

    /// `tag` as an iTunes tag: a name of four characters, such as "©nam", is
    /// the tag of that type, and any other a tag under a name its writer
    /// chose. "©mvi" holds a whole number, and every other tag text.
    private static func item(_ tag: Tag) -> Data {
        /// The tag's value, of the well-known type `kind`: 1 is UTF-8 text,
        /// and 21 a whole number.
        func data(_ value: Data, kind: UInt32) -> Data { box("data", bigEndian(kind) + bigEndian(0) + value) }
        let text = data(Data(tag.value.utf8), kind: 1)
        guard tag.name.count == 4 else {
            return box("----", box("mean", bigEndian(0) + Data("com.apple.iTunes".utf8)) + box("name", bigEndian(0) + Data(tag.name.utf8)) + text)
        }
        guard tag.name == "©mvi" else { return box(tag.name, text) }
        return box(tag.name, data(bigEndian(UInt32(tag.value) ?? 0).suffix(2), kind: 21))
    }

    /// Writes a second of silence as an MPEG-4 file with `tags` as its iTunes
    /// tags. The movie's box goes to the end of the file with them, and the
    /// one before becomes free space, so the sound stays where the movie
    /// says it is; so does what the file's writer tagged it with.
    static func writeMPEG4(to url: URL, tags: [Tag]) throws {
        let plain = url.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: plain) }
        try AudioTestFixtures.writeAACSilence(to: plain)
        var file = try Data(contentsOf: plain)
        let type = try XCTUnwrap(file.range(of: Data("moov".utf8)))
        let start = type.lowerBound - 4
        let length = file[start..<type.lowerBound].reduce(0) { $0 << 8 | Int($1) }
        var content = Data(file[type.upperBound..<(start + length)])
        let free = Data("free".utf8)
        if let writers = content.range(of: Data("udta".utf8)) { content.replaceSubrange(writers, with: free) }
        file.replaceSubrange(type, with: free)
        let handler = box("hdlr", bigEndian(0) + bigEndian(0) + Data("mdirappl".utf8) + Data(count: 9))
        let list = box("ilst", tags.map(item).reduce(Data(), +))
        file += box("moov", content + box("udta", box("meta", bigEndian(0) + handler + list)))
        try file.write(to: url)
    }

    // MARK: - MP3

    /// The text frames of ID3v2.3 that `writeMP3` writes by their names.
    private static let textFrames: Set<String> = ["TIT2", "TPE1", "TALB", "TCOM", "TCON", "MVNM", "MVIN"]

    /// Writes two seconds of silent frames as an MP3 with `tags` as its
    /// ID3v2.3 tag, in UTF-16: a name of `textFrames` is that frame, and any
    /// other a text under a name its writer chose (TXXX).
    static func writeMP3(to url: URL, tags: [Tag]) throws {
        /// `text` with its byte order mark.
        func wide(_ text: String) -> Data { Data([0xFF, 0xFE]) + text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } }
        let frames = tags.reduce(into: Data()) { frames, tag in
            let isText = textFrames.contains(tag.name)
            let content = Data([1]) + (isText ? Data() : wide(tag.name) + Data(count: 2)) + wide(tag.value)
            frames += Data((isText ? tag.name : "TXXX").utf8) + bigEndian(UInt32(content.count)) + Data(count: 2) + content
        }
        let size = [21, 14, 7, 0].map { UInt8((frames.count >> $0) & 0x7F) }
        var file = Data("ID3".utf8) + Data([3, 0, 0]) + Data(size) + frames
        for _ in 0..<80 { file += Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413) }
        try file.write(to: url)
    }
}
