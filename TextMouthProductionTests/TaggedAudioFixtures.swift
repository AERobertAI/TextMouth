import Foundation
import XCTest

/// Audio files of silence whose tags a test chooses, byte by byte: nothing
/// macOS offers writes a narrator or a series into an MP3 or an iTunes tag.
/// Unlike `MPEG4TestFile`'s own, these files hold sound, so they import.
enum TaggedAudioFixtures {
    /// A tag's name and its value.
    typealias Tag = (name: String, value: String)

    // MARK: - MPEG-4

    /// `tag` as an item of iTunes' list (`MPEG4TestFile`): a name of four
    /// characters, such as "©nam", is that item, and any other a name its
    /// writer chose. "©mvi" holds a whole number, and every other text.
    private static func item(_ tag: Tag) -> [UInt8] {
        guard tag.name.count == 4 else { return MPEG4TestFile.ownTag(tag.name, tag.value) }
        guard tag.name == "©mvi" else { return MPEG4TestFile.iTunesTag(tag.name, tag.value) }
        return MPEG4TestFile.iTunesTag(tag.name, [0, UInt8(tag.value) ?? 0], type: 21)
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
        file += MPEG4TestFile.box("moov", Array(content), MPEG4TestFile.box("udta", MPEG4TestFile.iTunesList(tags.map(item))))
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
            frames += Data((isText ? tag.name : "TXXX").utf8) + MPEG4TestFile.words(UInt32(content.count)) + Data(count: 2) + content
        }
        let size = [21, 14, 7, 0].map { UInt8((frames.count >> $0) & 0x7F) }
        var file = Data("ID3".utf8) + Data([3, 0, 0]) + Data(size) + frames
        for _ in 0..<80 { file += Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413) }
        try file.write(to: url)
    }
}
