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

    /// The user data with iTunes' list of `items`, QuickTime's when `plain`.
    private func iTunes(_ items: [UInt8]..., plain: Bool = false) -> [UInt8] {
        File.box("udta", File.iTunesList(items, plain: plain))
    }

    /// The tags iTunes and most audiobook tools write.
    func testTheTagsOfAnAudiobookAreRead() throws {
        for plain in [false, true] {
            let read = try XCTUnwrap(read(iTunes(
                File.iTunesTag("©nam", "The Slipway"), File.iTunesTag("©ART", "A. Reader"), File.iTunesTag("aART", "The Company"),
                File.iTunesTag("©alb", "Harbour — Tales"), File.iTunesTag("©gen", "Audiobook"), File.iTunesTag("©day", "2019-04-02"),
                File.iTunesTag("covr", [UInt8](repeating: 0xD8, count: 100_000), type: 13), plain: plain
            ), duration: 3_723_500))
            XCTAssertEqual(read.tags, OwnAudioTags(
                title: "The Slipway", artist: "A. Reader", album: "Harbour — Tales", genre: "Audiobook", date: "2019-04-02"
            ))
            XCTAssertEqual(read.duration, 3_723.5)
        }
    }

    /// QuickTime's own texts, each after its length and its language, the
    /// first of a box alone. Text that isn't UTF-8 is read as an older tool
    /// wrote it.
    func testQuickTimeTextsAreRead() throws {
        // The title comes a second time, in another language, in the same box.
        let title = File.box("©nam", [0, 7, 0, 1], Array("Départ".utf8), [0, 5, 0, 0], Array("Start".utf8))
        let author = File.box("©aut", [0, 4, 0, 1], [0x52, 0x65, 0x6E, 0xE9])
        let read = try XCTUnwrap(read(File.box("udta", title, author)))
        XCTAssertEqual(read.tags, OwnAudioTags(title: "Départ", artist: "René"))
        XCTAssertNil(read.duration, "a header that states no length")
    }

    /// The artist is the first the file has of its artist, its author, and
    /// its album's artist; a tag that is empty counts for none, and of two of
    /// a name the first is kept.
    func testTheArtistIsTheFirstTheFileHas() throws {
        let album = File.iTunesTag("aART", "Company"), author = File.iTunesTag("©aut", "Author"), artist = File.iTunesTag("©ART", "Artist")
        XCTAssertEqual(read(iTunes(album))?.tags.artist, "Company")
        XCTAssertEqual(read(iTunes(album, author))?.tags.artist, "Author")
        XCTAssertEqual(read(iTunes(album, author, artist))?.tags.artist, "Artist")
        XCTAssertEqual(read(iTunes(File.iTunesTag("©ART", "  "), album))?.tags.artist, "Company")
        XCTAssertEqual(read(iTunes(artist, File.iTunesTag("©ART", "Second")))?.tags.artist, "Artist")
    }

    /// A value may be UTF-16.
    func testAUTF16ValueIsRead() {
        XCTAssertEqual(read(iTunes(File.iTunesTag("©nam", [0x00, 0x5A, 0x01, 0x7C], type: 2)))?.tags.title, "Zż")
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
