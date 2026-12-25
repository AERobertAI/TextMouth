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

    /// An audiobook's own tags, and the customary ones without them.
    func testAnMPEG4FileNamesThem() async throws {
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

    /// An MP3's texts, and its movement, whose frames AVFoundation gives as
    /// bytes alone.
    func testAnMP3NamesThem() async throws {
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
