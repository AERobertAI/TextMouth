import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The series and the narrator that an MP3's and an MPEG-4 file's tags name,
/// through AVFoundation, which gives none of them a common name (FR110,
/// FR114).
final class AudiobookTagsAssetTests: XCTestCase {
    /// The folder of this test's files.
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = try AudioTestFixtures.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// `body` as a box of the type `type`, whose characters are bytes: "©nrt".
    private func box(_ type: String, _ body: Data) -> Data {
        bigEndian(UInt32(body.count + 8)) + type.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) } + body
    }

    /// `value` as four bytes, the highest first.
    private func bigEndian(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    /// An iTunes tag of `value`, of the well-known type `kind`: 1 is UTF-8
    /// text, and 21 a whole number.
    private func item(_ type: String, _ value: Data, kind: UInt32 = 1) -> Data {
        box(type, box("data", bigEndian(kind) + bigEndian(0) + value))
    }

    /// An iTunes tag under a name its writer chose.
    private func item(named name: String, _ value: String) -> Data {
        box("----", box("mean", bigEndian(0) + Data("com.apple.iTunes".utf8)) + box("name", bigEndian(0) + Data(name.utf8))
            + box("data", bigEndian(1) + bigEndian(0) + Data(value.utf8)))
    }

    /// A second of silence in an MPEG-4 file named `name`, with `items` as
    /// its iTunes tags. The movie's box goes to the end of the file with
    /// them, and the one before becomes free space, so the sound stays where
    /// the movie says it is; so does what the file's writer tagged it with.
    private func movie(_ name: String, tagged items: [Data]) throws -> URL {
        let plain = folder.appendingPathComponent("plain.m4a")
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
        let tags = box("udta", box("meta", bigEndian(0) + handler + box("ilst", items.reduce(Data(), +))))
        file += box("moov", content + tags)
        let url = folder.appendingPathComponent(name)
        try file.write(to: url)
        return url
    }

    /// An audiobook's own tags, and the customary ones without them.
    func testAnMPEG4FileNamesThem() async throws {
        let own = try movie("Own.m4a", tagged: [
            item("©nam", Data("Tide Tables".utf8)), item("©ART", Data("Odile Banerjee".utf8)), item("©wrt", Data("Somebody Else".utf8)),
            item(named: "NARRATOR", "Benedikt Vandersloot"), item(named: "SERIES", "Harbour Notices"), item(named: "SERIES-PART", "2.5"),
        ])
        let tags = await AudioPlaybackService.extractFullMetadata(from: own)
        XCTAssertEqual(tags.title, "Tide Tables")
        XCTAssertEqual(tags.artist, "Odile Banerjee")
        XCTAssertEqual(tags.details, NamedDetails(series: "Harbour Notices", number: "2.5", narrators: ["Benedikt Vandersloot"]))

        let customary = try movie("Customary.m4b", tagged: [
            item("©ART", Data("Odile Banerjee".utf8)), item("©nrt", Data("Ute Halvorsen".utf8)), item("©wrt", Data("Somebody Else".utf8)),
            item("©mvn", Data("Harbour Notices".utf8)), item("©mvi", Data([0, 2]), kind: 21),
        ])
        let details = await AudioPlaybackService.extractFullMetadata(from: customary).details
        XCTAssertEqual(details, NamedDetails(series: "Harbour Notices", number: "2", narrators: ["Ute Halvorsen"]))
    }

    /// An MP3's texts, and its movement, whose frames AVFoundation gives as
    /// bytes alone.
    func testAnMP3NamesThem() async throws {
        /// An ID3v2.3 frame named `name` that holds `content`.
        func frame(_ name: String, _ content: Data) -> Data { Data(name.utf8) + bigEndian(UInt32(content.count)) + Data(count: 2) + content }
        /// `text` in the encoding 1: UTF-16 with a byte order mark.
        func wide(_ text: String) -> Data { Data([1, 0xFF, 0xFE]) + text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } }
        /// An MP3 of silent frames, named `name`, with `frames` before them.
        func file(_ name: String, _ frames: Data) throws -> URL {
            let size = frames.count
            var bytes = Data("ID3".utf8) + Data([3, 0, 0]) + Data([21, 14, 7, 0].map { UInt8((size >> $0) & 0x7F) }) + frames
            for _ in 0..<80 { bytes += Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413) }
            let url = folder.appendingPathComponent(name)
            try bytes.write(to: url)
            return url
        }

        let author = frame("TPE1", wide("Odile Banerjee"))
        let own = try file("Own.mp3", author + frame("TCOM", wide("Somebody Else"))
            + frame("TXXX", Data("\u{0}NARRATOR\u{0}Benedikt Vandersloot".utf8)) + frame("TXXX", Data("\u{0}SERIES\u{0}Harbour Notices".utf8))
            + frame("TXXX", Data("\u{0}SERIES-PART\u{0}2.5".utf8)))
        let ownDetails = await AudioPlaybackService.extractFullMetadata(from: own).details
        XCTAssertEqual(ownDetails, NamedDetails(series: "Harbour Notices", number: "2.5", narrators: ["Benedikt Vandersloot"]))

        let customary = try file("Customary.mp3", author + frame("TCOM", wide("Ute Halvorsen")) + frame("TCON", wide("Audiobook"))
            + frame("MVNM", wide("Harbour Notices")) + frame("MVIN", wide("2/5")))
        let details = await AudioPlaybackService.extractFullMetadata(from: customary).details
        XCTAssertEqual(details, NamedDetails(series: "Harbour Notices", number: "2", narrators: ["Ute Halvorsen"]))
    }
}
