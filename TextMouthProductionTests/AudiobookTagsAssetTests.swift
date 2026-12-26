import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// What AVFoundation reads and leaves out of its common metadata: the series
/// and the narrator of an MP3 and an MPEG-4 file (FR110, FR114), and
/// everything a FLAC file's comments say (B302).
final class AudiobookTagsAssetTests: XCTestCase {
    /// An audiobook's own tags, and the customary ones without them.
    func testAnMPEG4FileNamesThem() async throws {
        let folder = try makeSandboxDirectory("MPEG4 tags")
        let own = folder.appendingPathComponent("Own.m4a")
        try TaggedAudioFixtures.writeMPEG4(to: own, tags: [
            ("©nam", "Tide Tables"), ("©ART", "Odile Banerjee"), ("©wrt", "Somebody Else"),
            ("NARRATOR", "Benedikt Vandersloot"), ("SERIES", "Harbour Notices"), ("SERIES-PART", "2.5"),
        ])
        let tags = await AudioPlaybackService.extractFullMetadata(from: own)
        XCTAssertEqual(tags.title, "Tide Tables")
        XCTAssertEqual(tags.artist, "Odile Banerjee")
        XCTAssertEqual(tags.details, NamedDetails(series: "Harbour Notices", number: "2.5", narrators: ["Benedikt Vandersloot"]))

        let customary = folder.appendingPathComponent("Customary.m4b")
        try TaggedAudioFixtures.writeMPEG4(to: customary, tags: [
            ("©ART", "Odile Banerjee"), ("©nrt", "Ute Halvorsen"), ("©wrt", "Somebody Else"), ("©mvn", "Harbour Notices"), ("©mvi", "2"),
        ])
        let details = await AudioPlaybackService.extractFullMetadata(from: customary).details
        XCTAssertEqual(details, NamedDetails(series: "Harbour Notices", number: "2", narrators: ["Ute Halvorsen"]))
    }

    /// A FLAC file's title and author, in the sample, which the FLAC project's
    /// own program wrote, and in a copy whose comments have their names in
    /// small letters, as some programs write them (B302).
    func testAFLACFileNamesItsTitleAndAuthor() async throws {
        let folder = try makeSandboxDirectory("FLAC tags")
        let sample = try Data(contentsOf: FLACCueSheetReaderTests.sample)
        var small = sample
        for name in ["TITLE=", "ARTIST="] {
            let place = try XCTUnwrap(small.range(of: Data(name.utf8)), name)
            small.replaceSubrange(place, with: Data(name.lowercased().utf8))
        }
        for (name, data) in [("Capitals.flac", sample), ("Small.flac", small)] {
            let file = folder.appendingPathComponent(name)
            try data.write(to: file)
            let tags = await AudioPlaybackService.extractFullMetadata(from: file)
            XCTAssertEqual(tags.title, "Three Tones", name)
            XCTAssertEqual(tags.artist, "TextMouth Test", name)
        }
    }

    /// Only after reading ARTIST does the reader know the performer is
    /// the author again. The composer then supplies the narrator. Replace
    /// comments in the fixture without changing a block's byte count.
    func testFLACUsesTheAuthorWhenItChoosesTheNarrator() async throws {
        let folder = try makeSandboxDirectory("FLAC details")
        let file = folder.appendingPathComponent("Spoken.flac")
        var bytes = try Data(contentsOf: FLACCueSheetReaderTests.sample)
        for (old, replacement) in [
            ("CHAPTER001=00:00:00.000", "GENRE=Audiobook"),
            ("CHAPTER002=00:00:01.500", "ALBUM=Port Fees"),
            ("CHAPTER003=00:00:03.000", "DATE=1999"),
            ("CHAPTER002NAME=Tone 660 Hz - second", "PERFORMER=TextMouth Test"),
            ("CHAPTER001NAME=Tone 440 Hz", "COMPOSER=Ruth Matos"),
            ("CHAPTER003NAME=Tone 880 Hz (café)", "SERIES=Harbour Notices"),
        ] {
            let range = try XCTUnwrap(bytes.range(of: Data(old.utf8)), old)
            let padded = replacement.padding(toLength: range.count, withPad: " ", startingAt: 0)
            guard padded.utf8.count == range.count, padded.hasPrefix(replacement) else {
                return XCTFail("The comment doesn't fit the fixture")
            }
            bytes.replaceSubrange(range, with: padded.utf8)
        }
        try bytes.write(to: file)
        let tags = await AudioPlaybackService.extractFullMetadata(from: file)
        XCTAssertEqual(tags.artist, "TextMouth Test")
        XCTAssertEqual(tags.album, "Port Fees")
        XCTAssertEqual(tags.genre, "Audiobook")
        XCTAssertEqual(tags.year, "1999")
        XCTAssertEqual(tags.details.series, "Harbour Notices")
        XCTAssertEqual(tags.details.narrators, ["Ruth Matos"])
    }

    /// An MP3's texts, and its movement, whose frames AVFoundation gives as
    /// bytes alone.
    func testAnMP3NamesThem() async throws {
        let folder = try makeSandboxDirectory("MP3 tags")
        let own = folder.appendingPathComponent("Own.mp3")
        try TaggedAudioFixtures.writeMP3(to: own, tags: [
            ("TPE1", "Odile Banerjee"), ("TCOM", "Somebody Else"),
            ("NARRATOR", "Benedikt Vandersloot"), ("SERIES", "Harbour Notices"), ("SERIES-PART", "2.5"),
        ])
        let ownDetails = await AudioPlaybackService.extractFullMetadata(from: own).details
        XCTAssertEqual(ownDetails, NamedDetails(series: "Harbour Notices", number: "2.5", narrators: ["Benedikt Vandersloot"]))

        let customary = folder.appendingPathComponent("Customary.mp3")
        try TaggedAudioFixtures.writeMP3(to: customary, tags: [
            ("TPE1", "Odile Banerjee"), ("TCOM", "Ute Halvorsen"), ("TCON", "Audiobook"), ("MVNM", "Harbour Notices"), ("MVIN", "2/5"),
        ])
        let details = await AudioPlaybackService.extractFullMetadata(from: customary).details
        XCTAssertEqual(details, NamedDetails(series: "Harbour Notices", number: "2", narrators: ["Ute Halvorsen"]))
    }
}
