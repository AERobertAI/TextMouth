import XCTest
@testable import TextMouth
@testable import TextMouthBase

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
        let lists: [[TimeInterval]] = [[], [1], [1, 4], take.markers, take.markers + [7]]
        for saved in lists {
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

    /// Cleanup may remove a take and its own files. A folder at any of
    /// their names, for example after a failed repair, is never ours.
    func testCleanupLeavesFoldersAndAnUndeletedTakesMarkersAlone() async throws {
        let files = FileManager.default
        let take = try take(markers: [1, 2])
        let markers = RecordingTakeFiles.markersURL(for: take.url)
        let encoded = RecordingTakeFiles.encodingURL(for: take.url)
        let scratch = RecordingTakeFiles.chapteredEncodingURL(for: take.url)
        var random = SeededGenerator(state: 479)
        for name in [take.url, markers, encoded, scratch].shuffled(using: &random) {
            try files.createDirectory(at: name, withIntermediateDirectories: false)
            let other = name.appendingPathComponent("Unrelated notes")
            try Data([1]).write(to: other)

            if name == take.url {
                _ = try XCTUnwrap(RecordingTakeFiles.writeMarkers(take.markers, for: take.url))
                RecordingTakeFiles.remove(take.url)
                XCTAssertEqual(RecordingTakeFiles.markers(for: take.url), take.markers)
                try files.removeItem(at: markers)
            } else if name == markers {
                try Data([2]).write(to: take.url)
                RecordingTakeFiles.remove(take.url)
                XCTAssertFalse(files.fileExists(atPath: take.url.path))
            } else if name == scratch {
                let written = await RecordingEncoder.addChapters(
                    for: take.markers, to: encoded, through: scratch, lasting: take.duration, title: "Lessons"
                ) { _, _, _, _, _ in false }
                XCTAssertFalse(written)
            } else {
                RecordingTakeFiles.remove(name)
            }
            XCTAssertEqual(try Data(contentsOf: other), Data([1]))
            try files.removeItem(at: name)
        }
    }

    /// FU168. A thousand markers used to replace the file a thousand
    /// times, serializing 500,500 numbers. Every append now extends the
    /// same file by the length of one line. Both apps read all of them.
    func testAThousandMarkersExtendOneFileOneLineAtATime() throws {
        let times = (1...1_000).map { Double($0) / 48_000 }
        let take = try take(markers: times)
        let file = RecordingTakeFiles.markersURL(for: take.url)
        let first = try XCTUnwrap(times.first)
        var offset = try XCTUnwrap(RecordingTakeFiles.writeMarkers([first], for: take.url))
        let identity = try XCTUnwrap(FileIdentity(of: file))
        for time in times.dropFirst() {
            let end = try RecordingTakeFiles.appendMarker(time, for: take.url, after: offset)
            XCTAssertEqual(end - offset, "\(time)\n".utf8.count)
            offset = end
        }
        XCTAssertEqual(FileIdentity(of: file), identity)
        let bytes = try Data(contentsOf: file)
        XCTAssertEqual(bytes.count, offset)
        XCTAssertEqual(bytes.filter { $0 == 10 }.count, 1_000)
        XCTAssertEqual(RecordingTakeFiles.markers(for: take.url), times)
    }

    /// Every possible cut, including inside the exponent of a number. The
    /// reference keeps only markers the writer finished. Try the cuts in
    /// seeded order so the previous read cannot supply a missing marker.
    func testEveryCutRecoversExactlyTheCompletedMarkers() throws {
        let times = [1e-8, 0.125, 1.0, 3.75, 12.125, 299.0, 12_345.625]
        let take = try take(markers: times)
        let file = RecordingTakeFiles.markersURL(for: take.url)
        let first = try XCTUnwrap(times.first)
        var end = try XCTUnwrap(RecordingTakeFiles.writeMarkers([first], for: take.url))
        var ends = [end]
        for time in times.dropFirst() {
            end = try RecordingTakeFiles.appendMarker(time, for: take.url, after: end)
            ends.append(end)
        }
        let all = try Data(contentsOf: file)
        var random = SeededGenerator(state: 168)
        for cut in (0...all.count).shuffled(using: &random) {
            try all.prefix(cut).write(to: file)
            let count = ends.prefix { $0 <= cut }.count
            XCTAssertEqual(RecordingTakeFiles.markers(for: take.url), Array(times.prefix(count)), "cut at byte \(cut)")
        }
    }

    /// Read previous recordings too, and skip invalid lines without
    /// treating the unfinished number at the end as another time.
    func testLegacyAndDamagedMarkerFiles() throws {
        let take = try take(markers: [])
        let file = RecordingTakeFiles.markersURL(for: take.url)
        try Data(" [3.25, -2, 1.0]\n".utf8).write(to: file)
        XCTAssertEqual(RecordingTakeFiles.markers(for: take.url), [1, 3.25])
        try Data("1.0\nbad\nnan\n-2\ninf\n3.25\n99".utf8).write(to: file)
        XCTAssertEqual(RecordingTakeFiles.markers(for: take.url), [1, 3.25])
    }

    /// A link to an unrelated list of the same times is not a lasting
    /// copy of our markers. A failed chapter pass must repair it.
    func testRecoveryDoesNotRelyOnASymbolicLinkForMarkers() async throws {
        let take = try take(markers: [1, 3.75])
        let file = RecordingTakeFiles.markersURL(for: take.url)
        let other = take.url.appendingPathExtension("other")
        let original = Data("1.0\n3.75\n".utf8)
        try original.write(to: other)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)

        XCTAssertTrue(RecordingTakeFiles.markers(for: take.url).isEmpty)
        try await RecordingTakeFiles.ensureMarkers(for: take)
        XCTAssertEqual(try Data(contentsOf: other), original)
        try FileManager.default.removeItem(at: other)
        XCTAssertEqual(RecordingTakeFiles.markers(for: take.url), take.markers)
    }

    /// An unexpected link, even to another file of exactly the right
    /// length, must never direct a marker into the other file.
    func testAnAppendRefusesLinks() throws {
        let take = try take(markers: [])
        let file = RecordingTakeFiles.markersURL(for: take.url)
        let other = take.url.appendingPathExtension("other")
        let original = Data("1.0\n".utf8)
        try original.write(to: other)
        for symbolic in [true, false] {
            if symbolic {
                try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
            } else {
                try FileManager.default.linkItem(at: other, to: file)
            }
            XCTAssertThrowsError(try RecordingTakeFiles.appendMarker(2, for: take.url, after: original.count))
            XCTAssertEqual(try Data(contentsOf: other), original)
            try FileManager.default.removeItem(at: file)
        }
    }
}
