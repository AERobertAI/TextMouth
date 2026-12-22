import XCTest
@testable import TextMouthParsers

/// The one rule that finds the series and the narrator among an audio file's
/// tags, whatever its container (`AudiobookTags`, FR110, FR114).
final class AudiobookTagsTests: XCTestCase {
    /// The details `tags` name in a file listed under Odile Banerjee.
    private func details(_ tags: [AudiobookTags.Tag], fileExtension: String = "mp3") -> NamedDetails {
        AudiobookTags.details(of: tags, author: "Odile Banerjee", fileExtension: fileExtension)
    }

    /// Tags made for a narrator and a series are read in any file, however
    /// a program writes their names, and come before every other.
    func testTheirOwnTagsComeFirst() {
        for (narrator, part) in [("NARRATOR", "SERIES-PART"), ("©nrt", "series_part"), ("Narrated By", "Series Part")] {
            let named = details([
                ("composer", "Somebody Else"), (narrator, " Benedikt Vandersloot "), ("MovementName", "Another Series"),
                ("Movement", "9"), ("SERIES", "Harbour Notices"), (part, "2.5"),
            ])
            XCTAssertEqual(named, NamedDetails(series: "Harbour Notices", number: "2.5", narrators: ["Benedikt Vandersloot"]), narrator)
        }
        XCTAssertEqual(details([("narrator", "First Reader"), ("narrator", "Second Reader")]).narrator, "First Reader, Second Reader")
        XCTAssertEqual(details([("narrator", "Odile Banerjee")]).narrator, "Odile Banerjee", "an author may read their own book")
    }

    /// In an audiobook the performer is the narrator, else the composer,
    /// unless they are the author again; and the movement is the series,
    /// "2/5" its second book and 0 no number.
    func testAnAudiobooksPerformerComposerAndMovement() {
        let audiobook: AudiobookTags.Tag = ("GENRE", "Audiobook")
        XCTAssertEqual(details([audiobook, ("COMPOSER", "Ute Halvorsen"), ("PERFORMER", "Benedikt Vandersloot")]).narrator, "Benedikt Vandersloot")
        XCTAssertEqual(details([audiobook, ("PERFORMER", "ODILE BANERJEE"), ("©wrt", "Ute Halvorsen")]).narrator, "Ute Halvorsen")
        XCTAssertEqual(details([audiobook, ("composer", "Odile Banerjee")]).narrator, "")
        XCTAssertEqual(details([audiobook, ("©mvn", "Harbour Notices"), ("©mvi", "2/5")]), NamedDetails(series: "Harbour Notices", number: "2"))
        XCTAssertEqual(details([audiobook, ("movementname", "Harbour Notices"), ("movement", "0")]), NamedDetails(series: "Harbour Notices"))
        XCTAssertEqual(details([("series", "Harbour Notices"), ("movement", "3")]).seriesNumber, "3")
    }

    /// A file says that it is an audiobook by its extension, its media kind,
    /// or its genre, in a word or by its number; any other file's performer,
    /// composer, and movement are those of a piece of music.
    func testMusicHasNoNarratorAndNoSeries() {
        let music: [AudiobookTags.Tag] = [
            ("performer", "A Quartet"), ("composer", "A Composer"), ("movementname", "Allegro"), ("movement", "1"),
        ]
        XCTAssertTrue(details(music).isEmpty)
        XCTAssertTrue(details(music + [("genre", "Classical"), ("stik", "1"), ("genre", "(24)")]).isEmpty)
        XCTAssertEqual(details(music, fileExtension: "M4B").narrator, "A Quartet")
        let signs: [AudiobookTags.Tag] = [
            ("stik", "2"), ("ITUNESMEDIATYPE", "Audiobook"), ("genre", "Spoken Word"), ("©gen", "Hörbuch"), ("genre", "(101)"), ("genre", "183"),
        ]
        for sign in signs {
            XCTAssertEqual(details(music + [sign]), NamedDetails(series: "Allegro", number: "1", narrators: ["A Quartet"]), "\(sign)")
        }
    }

    /// Empty tags name nothing, and an empty one hides no other.
    func testEmptyTagsNameNothing() {
        XCTAssertTrue(details([]).isEmpty)
        XCTAssertTrue(details([("narrator", "  "), ("series", ""), ("series-part", "2")]).isEmpty)
        XCTAssertEqual(details([("narrator", ""), ("genre", "Speech"), ("composer", "Ute Halvorsen")]).narrator, "Ute Halvorsen")
    }
}
