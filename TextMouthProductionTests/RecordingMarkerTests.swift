import AVFoundation
import XCTest
@testable import TextMouth

/// Markers dropped while recording (FR53, phase R1's Add Marker): the
/// recorder keeps each moment marked and writes the list beside the take, so
/// a take cut off keeps it; the Record screen says which marker it is and
/// where; a take left behind is read with its markers; and saving writes
/// them into the audiobook as chapters, read back here from the file. No
/// test records from a microphone or plays anything: the takes are files of
/// generated tone.
@MainActor
final class RecordingMarkerTests: XCTestCase {

    /// A recorder over `backend`, recording into `folder`.
    private func makeService(backend: FakeCaptureBackend, folder: URL) -> RecordingService {
        RecordingService(
            backend: backend,
            permission: FakeMicrophonePermission(.authorized).permission,
            takesFolder: folder,
            pollInterval: nil
        )
    }

    // MARK: - The Recorder

    /// Each marker is numbered from 1 and timed by how much the take holds
    /// at that moment, read then, not at the last poll; a marker can be
    /// dropped while paused; and the finished take carries them all.
    func testTheRecorderNumbersAndTimesEachMarker() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))
        await service.start(from: TestMicrophones.builtIn)
        XCTAssertEqual(service.markerCount, 0)

        await backend.record(seconds: 2)
        let first = await service.addMarker()
        await backend.record(seconds: 3)
        await service.pause()
        let second = await service.addMarker()

        XCTAssertEqual(first?.number, 1)
        XCTAssertEqual(first?.time ?? -1, 2, accuracy: 0.001)
        XCTAssertEqual(second?.number, 2)
        XCTAssertEqual(second?.time ?? -1, 5, accuracy: 0.001)
        XCTAssertEqual(service.markerCount, 2)

        await service.stop()
        guard case .finished(let take) = service.state else {
            return XCTFail("the take did not finish: \(service.state)")
        }
        XCTAssertEqual(take.markers, [2, 5])
    }

    /// With no take under way there is nothing to mark.
    func testNoMarkerWithoutATake() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))

        let none = await service.addMarker()
        XCTAssertNil(none)

        await service.start(from: TestMicrophones.builtIn)
        await backend.record(seconds: 1)
        await service.stop()
        let afterStop = await service.addMarker()
        XCTAssertNil(afterStop)
        XCTAssertEqual(service.markerCount, 0)
    }

    // MARK: - Kept Beside the Take

    /// The markers are written beside the take as each is dropped, so a take
    /// a crash cuts off keeps them, and they go when the take is discarded.
    func testMarkersAreKeptBesideTheTakeAndGoWithIt() async throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: folder)
        await service.start(from: TestMicrophones.builtIn)
        let take = try XCTUnwrap(service.takeInUse)
        let kept = RecordingTakeFiles.markersURL(for: take)
        XCTAssertEqual(kept.pathExtension, "markers")
        XCTAssertEqual(kept.deletingPathExtension().lastPathComponent, take.deletingPathExtension().lastPathComponent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path), "a take with no marker keeps no list")

        await backend.record(seconds: 1.5)
        _ = await service.addMarker()
        XCTAssertEqual(RecordingTakeFiles.markers(for: take), [1.5])
        await backend.record(seconds: 1)
        _ = await service.addMarker()
        XCTAssertEqual(RecordingTakeFiles.markers(for: take), [1.5, 2.5])

        await service.stop()
        service.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: take.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path), "the markers outlived their take")
    }

    /// FU168. Interrupt a write, lose the file, or block the next write.
    /// The reference is each distinct instant marked. Reopen after every
    /// repair and after both manual and interrupted stops, in seeded order.
    func testMarkerRecoveryAfterFailedWritesPausesAndStops() async throws {
        enum Fault: CaseIterable { case missing, cutOff, blocked }
        enum Ending: CaseIterable { case stop, stopFailure, disconnect, fullDisk }
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: folder)
        var random = SeededGenerator(state: 168)
        for ending in Ending.allCases.shuffled(using: &random) {
            await service.start(from: TestMicrophones.builtIn)
            let url = try XCTUnwrap(service.takeInUse)
            let file = RecordingTakeFiles.markersURL(for: url)
            var expected: [TimeInterval] = []
            var elapsed = 0.0
            // Record an exact number of samples and sometimes try the
            // same marker twice while paused.
            @MainActor
            func mark() async {
                let seconds = Double(Int.random(in: 1...4, using: &random)) / 8
                elapsed += seconds
                await backend.record(seconds: seconds)
                let pause = Bool.random(using: &random)
                if pause { await service.pause() }
                expected.append(elapsed)
                let added = await service.addMarker()
                XCTAssertEqual(added?.number, expected.count)
                if pause {
                    let again = await service.addMarker()
                    XCTAssertEqual(again?.number, expected.count)
                    await service.resume()
                }
            }
            await mark()
            for fault in Fault.allCases.shuffled(using: &random) {
                switch fault {
                case .missing:
                    try FileManager.default.removeItem(at: file)
                case .cutOff:
                    let data = try Data(contentsOf: file)
                    try data.dropLast().write(to: file)
                    XCTAssertEqual(RecordingTakeFiles.markers(for: url), Array(expected.dropLast()))
                case .blocked:
                    try FileManager.default.removeItem(at: file)
                    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
                    await mark()
                    try FileManager.default.removeItem(at: file)
                }
                await mark()
                XCTAssertEqual(RecordingTakeFiles.markers(for: url), expected, "\(fault)")
            }
            // No later marker can repair this failure. Stop itself must.
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            await mark()
            try FileManager.default.removeItem(at: file)
            await backend.record(seconds: 0.125)
            switch ending {
            case .stop: await service.stop()
            case .stopFailure:
                await backend.failNextStop()
                await service.stop()
            case .disconnect: try await backend.disconnect()
            case .fullDisk: try await backend.fillDisk()
            }
            let finished = await eventually {
                switch service.state {
                case .finished, .failed: return true
                default: return false
                }
            }
            guard finished else { return XCTFail("take never finished after \(ending)") }
            service.reset()
            let reopened = await RecordingTakeFiles.readLeftBehind(in: folder)
            XCTAssertEqual(reopened.compactMap { $0.take?.markers }, [expected], "\(ending)")
            RecordingTakeFiles.remove(url)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }

    /// Removing a take's encoding, which a save makes beside it, leaves the
    /// take's markers: the take may be kept for Save Again.
    func testRemovingAnEncodingLeavesTheTakesMarkers() throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let take = folder.appendingPathComponent("Take 2026-10-04 06.30.12 1A2B3C4D.caf")
        try RecordingAudioFixtures.writeTake(to: take, duration: 2)
        RecordingTakeFiles.writeMarkers([1], for: take)
        let encoded = RecordingTakeFiles.encodingURL(for: take)
        try Data("not audio".utf8).write(to: encoded)

        RecordingTakeFiles.remove(encoded)

        XCTAssertFalse(FileManager.default.fileExists(atPath: encoded.path))
        XCTAssertEqual(RecordingTakeFiles.markers(for: take), [1])
        XCTAssertEqual(
            RecordingTakeFiles.chapteredEncodingURL(for: take).lastPathComponent,
            "Take 2026-10-04 06.30.12 1A2B3C4D.chapters.m4a"
        )
    }

    /// A list that is missing, or is not a list of times, gives no markers,
    /// and times that cannot be moments of a take are left out.
    func testOnlyTimesAreReadAsMarkers() throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let take = folder.appendingPathComponent("Take.caf")
        XCTAssertEqual(RecordingTakeFiles.markers(for: take), [], "no file")

        try Data("{\"markers\": true}".utf8).write(to: RecordingTakeFiles.markersURL(for: take))
        XCTAssertEqual(RecordingTakeFiles.markers(for: take), [], "not a list")

        try Data("[3.5, -1, 1.25]".utf8).write(to: RecordingTakeFiles.markersURL(for: take))
        XCTAssertEqual(RecordingTakeFiles.markers(for: take), [1.25, 3.5], "in order, and never before the start")
    }

    /// A take left behind is found with its markers, and offered for saving
    /// with those that lie inside the audio it still holds.
    func testATakeLeftBehindKeepsItsMarkers() async throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let take = folder.appendingPathComponent("Take 2026-10-04 06.30.12 1A2B3C4D.caf")
        try RecordingAudioFixtures.writeTake(to: take, duration: 3)
        // The last marker was dropped after the audio the cut-off file kept.
        RecordingTakeFiles.writeMarkers([1, 2.5, 4], for: take)

        let found = RecordingTakeFiles.leftovers(in: folder)

        XCTAssertEqual(found.count, 1, "the markers' file was taken for a take")
        let recovered = try XCTUnwrap(found.first)
        XCTAssertEqual(recovered.markers, [1, 2.5, 4])
        XCTAssertEqual(recovered.take?.markers, [1, 2.5])
    }

    /// Launch offers the takes no recorder holds: a take a recorder holds,
    /// as an audio editor's punch-in, is none left behind.
    func testLaunchOffersOnlyTakesNoRecorderHolds() async throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let left = folder.appendingPathComponent("Take 2026-10-04 06.30.12 AAAAAAAA.caf")
        let held = folder.appendingPathComponent("Take 2026-10-04 06.31.12 BBBBBBBB.caf")
        try RecordingAudioFixtures.writeTake(to: left, duration: 1)
        try RecordingAudioFixtures.writeTake(to: held, duration: 1)
        // A second name for the live punch-in must not get a Save or
        // Discard button. A folder with a take's extension is no take.
        let link = folder.appendingPathComponent("Linked recording.caf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: held)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Notes.caf"), withIntermediateDirectories: false)

        let offered = await RecordingTakeFiles.readLeftBehind(in: folder, inUse: { [held.standardizedFileURL] })

        XCTAssertEqual(offered.map(\.url.lastPathComponent), [left.lastPathComponent])
        let nothingHeld = await RecordingTakeFiles.readLeftBehind(in: folder, inUse: { [] })
        XCTAssertEqual(nothingHeld.count, 2)
        XCTAssertEqual(nothingHeld.map(\.url.lastPathComponent), [left.lastPathComponent, held.lastPathComponent])
    }

    // MARK: - The Record Screen

    /// Add Marker says which marker it is and where, as the audio editor
    /// says it, and shows the same; the saved take carries the marker.
    func testAddMarkerSaysWhichMarkerAndWhere() async throws {
        let harness = try RecordingWindowHarness(test: self)
        XCTAssertFalse(harness.model.canAddMarker, "nothing to mark before a take")
        await harness.model.addMarker()
        XCTAssertFalse(harness.announcements.sentences.contains { $0.hasPrefix("Marker") })

        await harness.model.record()
        XCTAssertTrue(harness.model.canAddMarker)
        await harness.backend.record(seconds: 2)
        await harness.model.addMarker()
        XCTAssertEqual(harness.announcements.sentences.last, "Marker 1 at 2 seconds.")
        XCTAssertEqual(harness.model.status, "Marker 1 at 2 seconds.")

        await harness.backend.record(seconds: 62)
        await harness.model.addMarker()
        XCTAssertEqual(harness.announcements.sentences.last, "Marker 2 at 1 minute, 4 seconds.")

        await harness.model.stop()
        XCTAssertEqual(harness.saver.calls.first?.take.markers, [2, 64])
        XCTAssertFalse(harness.model.canAddMarker)
    }

    /// B461. Before the first sample, and again while paused at an already
    /// marked moment, a press must not use up a chapter number. Check what
    /// the listener heard against both the recovery file and the audiobook.
    func testSpokenNumbersMatchTheChaptersAfterMarkingTwiceWhilePaused() async throws {
        let harness = try RecordingWindowHarness(test: self)
        let model = harness.model
        defer { model.windowClosed() }
        await model.record()
        await model.addMarker()
        XCTAssertEqual(model.status, "Record some audio before adding a marker.")
        XCTAssertEqual(model.service.markerCount, 0)
        await harness.backend.record(seconds: 2)
        await model.togglePause()
        await model.addMarker()
        await model.addMarker()
        await model.togglePause()
        await harness.backend.record(seconds: 3)
        await model.addMarker()
        await harness.backend.record(seconds: 1)
        XCTAssertEqual(harness.announcements.sentences.filter { $0.hasPrefix("Marker ") }, [
            "Marker 1 at 2 seconds.", "Marker 1 at 2 seconds.", "Marker 2 at 5 seconds."
        ])
        XCTAssertEqual(model.service.markerCount, 2)
        // Stop the stand-in directly to check the file before a save can
        // remove it, then use the real encoder and chapter writer.
        await model.service.stop()
        guard case .finished(let take) = model.service.state else { return XCTFail("take did not finish") }
        XCTAssertEqual(RecordingTakeFiles.markers(for: take.url), [2, 5])
        let file = RecordingTakeFiles.encodingURL(for: take.url)
        try await RecordingEncoder.encode(take: take.url, to: file, title: "Lessons")
        let wrote = await RecordingEncoder.addChapters(
            for: take.markers, to: file, through: RecordingTakeFiles.chapteredEncodingURL(for: take.url),
            lasting: take.duration, title: "Lessons"
        )
        XCTAssertTrue(wrote)
        let chapters = await AudioPlaybackService.extractChapters(from: file)
        XCTAssertEqual(chapters.map(\.title), ["Lessons", "Marker 1", "Marker 2"])
        for (chapter, time) in zip(chapters, [0.0, 2, 5]) {
            XCTAssertEqual(chapter.startTime, time, accuracy: 0.01)
        }
    }

    /// The button's words: the audio editor's command's title, and a hint
    /// that says what a marker becomes.
    func testTheAddMarkerButtonsWords() {
        XCTAssertEqual(RecordingWording.addMarkerTitle, "Add Marker")
        XCTAssertEqual(RecordingWording.addMarkerHint, "Marks this moment. Each marker starts a chapter of the audiobook.")
        XCTAssertEqual(RecordingWording.markerAdded(3, at: 125), "Marker 3 at 2 minutes, 5 seconds.")
    }

    // MARK: - Chapters

    /// The chapters a take's markers make: only moments inside the take, in
    /// order, none twice, each named "Marker N".
    func testMarkersBecomeChaptersInsideTheTake() {
        let chapters = RecordingEncoder.chapters(for: [8, 2, 2, 0, 12, 10], lasting: 10)

        XCTAssertEqual(chapters.map(\.start), [2, 8])
        XCTAssertEqual(chapters.map(\.title), ["Marker 1", "Marker 2"])
        XCTAssertEqual(RecordingEncoder.chapters(for: [], lasting: 10).count, 0)
    }

    /// Saving writes the markers into the encoded audiobook as chapters,
    /// which read back as the reader reads any audiobook's: the sound before
    /// the first marker under the book's title, then each marker. The audio
    /// is copied, so its length is unchanged, and nothing is left beside it.
    func testASavedRecordingsMarkersAreItsChapters() async throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let take = folder.appendingPathComponent("Take 2026-10-04 06.30.12 1A2B3C4D.caf")
        try RecordingAudioFixtures.writeTake(to: take, duration: 3)
        let encoded = RecordingTakeFiles.encodingURL(for: take)
        let scratch = RecordingTakeFiles.chapteredEncodingURL(for: take)
        try await RecordingEncoder.encode(take: take, to: encoded, title: "Trail Notes")

        let kept = await RecordingEncoder.addChapters(for: [1, 2], to: encoded, through: scratch, lasting: 3, title: "Trail Notes")
        XCTAssertTrue(kept)

        let chapters = await AudioPlaybackService.extractChapters(from: encoded)
        XCTAssertEqual(chapters.map(\.title), ["Trail Notes", "Marker 1", "Marker 2"])
        XCTAssertEqual(chapters.count, 3)
        for (chapter, start) in zip(chapters, [0.0, 1, 2]) {
            XCTAssertEqual(chapter.startTime, start, accuracy: 0.05)
        }
        let duration = try await AVURLAsset(url: encoded).load(.duration).seconds
        XCTAssertEqual(duration, 3, accuracy: 0.1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path), "the copy made on the way was left behind")
    }

    /// A take with no marker is saved as it always was: no chapter list, and
    /// the encoding untouched.
    func testATakeWithNoMarkerGetsNoChapters() async throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let take = folder.appendingPathComponent("Take 2026-10-04 06.30.12 1A2B3C4D.caf")
        try RecordingAudioFixtures.writeTake(to: take, duration: 2)
        let encoded = RecordingTakeFiles.encodingURL(for: take)
        try await RecordingEncoder.encode(take: take, to: encoded, title: "Trail Notes")
        let before = try Data(contentsOf: encoded)

        let kept = await RecordingEncoder.addChapters(
            for: [],
            to: encoded,
            through: RecordingTakeFiles.chapteredEncodingURL(for: take),
            lasting: 2,
            title: "Trail Notes"
        )

        XCTAssertTrue(kept, "a take with no markers needs no warning")
        XCTAssertEqual(try Data(contentsOf: encoded), before)
        let chapters = await AudioPlaybackService.extractChapters(from: encoded)
        XCTAssertEqual(chapters.count, 0)
    }

    /// A chapter list that cannot be written never costs the recording: the
    /// encoding stays as it was.
    func testAFailedChapterListLeavesTheEncoding() async throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let notAudio = folder.appendingPathComponent("Take.m4a")
        try Data("not audio at all".utf8).write(to: notAudio)

        let kept = await RecordingEncoder.addChapters(
            for: [1],
            to: notAudio,
            through: folder.appendingPathComponent("Take.chapters.m4a"),
            lasting: 3,
            title: "Trail Notes"
        )

        XCTAssertFalse(kept, "the caller needs to keep the take and its markers")
        XCTAssertEqual(try Data(contentsOf: notAudio), Data("not audio at all".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Take.m4a"])
    }

    /// Both a refusal and a copy that reports success without any chapters
    /// leave the original encoding untouched and report the missing markers.
    func testNoChapterTrackIsNeverMistakenForSuccess() async throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let take = folder.appendingPathComponent("Notes.caf")
        let encoded = RecordingTakeFiles.encodingURL(for: take)
        let scratch = RecordingTakeFiles.chapteredEncodingURL(for: take)
        try RecordingAudioFixtures.writeTake(to: take, duration: 2)
        try await RecordingEncoder.encode(take: take, to: encoded, title: "Notes")
        let before = try Data(contentsOf: encoded)
        for claimedSuccess in [false, true] {
            let kept = await RecordingEncoder.addChapters(
                for: [1], to: encoded, through: scratch, lasting: 2, title: "Notes"
            ) { _, source, destination, _, _ in
                if claimedSuccess { try FileManager.default.copyItem(at: source, to: destination) }
                return claimedSuccess
            }
            XCTAssertFalse(kept, "writer reported \(claimedSuccess)")
            XCTAssertEqual(try Data(contentsOf: encoded), before)
            XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))
        }
    }
}
