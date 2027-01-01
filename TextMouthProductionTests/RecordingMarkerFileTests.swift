import XCTest
@testable import TextMouth

/// A saved book can be missing its chapter track (B479). Both apps need
/// the marker file beside the take to save it again, even after relaunch.
final class RecordingMarkerFileTests: XCTestCase {
    /// A unique take name in the test sandbox. No audio hardware or files
    /// are needed to check the list kept beside it.
    private func take(markers: [TimeInterval]) throws -> RecordedTake {
        let start = Date()
        let folder = try makeSandboxDirectory("RecordingMarkers")
        return RecordedTake(
            url: try RecordingTakeFiles.newTakeURL(startedAt: start, in: folder),
            startedAt: start, duration: 6, deviceName: "", markers: markers
        )
    }

    /// Before releasing a take for recovery, restore any missed markers.
    /// A retry must leave later markers from a cut-off take alone.
    func testRecoveryRepairsAMissingListAndKeepsAnyLaterMarkers() async throws {
        let take = try take(markers: [1, 3.75, 4])
        for saved in [[], [1], [1, 4], take.markers, take.markers + [7]] {
            if !saved.isEmpty { RecordingTakeFiles.writeMarkers(saved, for: take.url) }
            try await RecordingTakeFiles.ensureMarkers(for: take)
            let expected = saved.count > take.markers.count ? saved : take.markers
            XCTAssertEqual(RecordingTakeFiles.markers(for: take.url), expected)
        }
    }

    /// If neither a track nor a marker file can be written, the caller
    /// must keep the in-memory take for Save Again.
    func testFailedRepairDoesNotClaimTheMarkersAreSafe() async throws {
        let take = try take(markers: [1, 4])
        let file = RecordingTakeFiles.markersURL(for: take.url)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        do {
            try await RecordingTakeFiles.ensureMarkers(for: take)
            XCTFail("reported a usable marker file despite a directory in its place")
        } catch {
            XCTAssertEqual(RecordingTakeFiles.markers(for: take.url), [])
        }
    }
}
