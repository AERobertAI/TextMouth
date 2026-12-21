import XCTest
@testable import TextMouthParsers

/// The title, author, and length of an MPEG-4 file, read from its own bytes
/// (`MPEG4Tags`) for a file that AVFoundation may not open (B88). Every file
/// is a header built here (`MPEG4TestFile`); no Apple audio framework runs.
final class MPEG4TagsTests: XCTestCase {
    private typealias File = MPEG4TestFile

    /// The tags of a file of one Opus track whose movie box ends with `rest`.
    private func read(_ rest: [UInt8], duration: UInt32 = 0) -> MPEG4Tags? {
        MPEG4Tags(OwnAudioBytes(File.fileType("M4B ") + File.movie([File.opus()], duration: duration, rest: rest)))
    }

    /// An iTunes tag: a value of the type `type` (1 for UTF-8), in no
    /// language, in the box named for it.
    private func item(_ name: String, _ value: [UInt8], type: UInt32 = 1) -> [UInt8] {
        File.box(name, File.box("data", File.words(type, 0), value))
    }

    /// The `udta` box with iTunes' list of `items`: MPEG-4's `meta` box
    /// starts with a version and flags, QuickTime's (`plain`) doesn't.
    private func iTunes(_ items: [UInt8]..., plain: Bool = false) -> [UInt8] {
        let handler = File.box("hdlr", File.words(0, 0), Array("mdirappl".utf8), File.words(0, 0), [0])
        return File.box("udta", File.box("meta", plain ? [] : File.words(0), handler, File.box("ilst", Array(items.joined()))))
    }

    /// The tags iTunes and most audiobook tools write.
    func testTheTagsOfAnAudiobookAreRead() throws {
        for plain in [false, true] {
            let read = try XCTUnwrap(read(iTunes(
                item("©nam", Array("The Slipway".utf8)), item("©ART", Array("A. Reader".utf8)), item("aART", Array("The Company".utf8)),
                item("©alb", Array("Harbour — Tales".utf8)), item("©gen", Array("Audiobook".utf8)), item("©day", Array("2019-04-02".utf8)),
                item("covr", [UInt8](repeating: 0xD8, count: 100_000), type: 13), plain: plain
            ), duration: 3_723_500))
            XCTAssertEqual(read.tags, OwnAudioTags(
                title: "The Slipway", artist: "A. Reader", album: "Harbour — Tales", genre: "Audiobook", date: "2019-04-02"
            ))
            XCTAssertEqual(read.duration, 3_723.5)
        }
    }

    /// QuickTime's own texts, each after its length and its language. Text
    /// that isn't UTF-8 is read as an older tool wrote it.
    func testQuickTimeTextsAreRead() throws {
        /// One such text, `bytes`.
        func text(_ name: String, _ bytes: [UInt8]) -> [UInt8] {
            File.box(name, [0, UInt8(bytes.count), 0x55, 0xC4], bytes, [0])
        }
        let read = try XCTUnwrap(read(File.box("udta", text("©nam", Array("Départ".utf8)), text("©aut", [0x52, 0x65, 0x6E, 0xE9]))))
        XCTAssertEqual(read.tags, OwnAudioTags(title: "Départ", artist: "René"))
        XCTAssertNil(read.duration, "a header that states no length")
    }

    /// The artist is the first the file has of its artist, its author, and
    /// its album's artist; a tag that is empty counts for none, and of two of
    /// a name the first is kept.
    func testTheArtistIsTheFirstTheFileHas() throws {
        let album = item("aART", Array("Company".utf8)), author = item("©aut", Array("Author".utf8)), artist = item("©ART", Array("Artist".utf8))
        XCTAssertEqual(read(iTunes(album))?.tags.artist, "Company")
        XCTAssertEqual(read(iTunes(album, author))?.tags.artist, "Author")
        XCTAssertEqual(read(iTunes(album, author, artist))?.tags.artist, "Artist")
        XCTAssertEqual(read(iTunes(item("©ART", Array("  ".utf8)), album))?.tags.artist, "Company")
        XCTAssertEqual(read(iTunes(artist, item("©ART", Array("Second".utf8))))?.tags.artist, "Artist")
    }

    /// A value may be UTF-16.
    func testAUTF16ValueIsRead() {
        XCTAssertEqual(read(iTunes(item("©nam", [0x00, 0x5A, 0x01, 0x7C], type: 2)))?.tags.title, "Zż")
    }

    /// A header with 64-bit times states its length in 64 bits.
    func testALengthIn64BitsIsRead() {
        let header = File.box("mvhd", [1, 0, 0, 0], File.words(0, 0, 0, 0, 600, 0, 720_600), [UInt8](repeating: 0, count: 80))
        XCTAssertEqual(MPEG4Tags(OwnAudioBytes(File.box("moov", header)))?.duration, 1_201)
    }

    /// A file with no tags has empty ones; one with no header has none at all.
    func testAFileWithoutTagsOrAHeader() throws {
        XCTAssertEqual(try XCTUnwrap(read([])).tags, OwnAudioTags())
        XCTAssertNil(MPEG4Tags(OwnAudioBytes(Array("only words".utf8))))
        XCTAssertNil(MPEG4Tags(OwnAudioBytes(File.fileType())))
    }
}
