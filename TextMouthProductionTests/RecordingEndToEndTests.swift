import AVFoundation
import XCTest
@testable import TextMouth

/// Recording from end to end (FR04): a take recorded in the Record window,
/// with a recorder that needs no microphone, is saved through the library's
/// own import into a playable audiobook that keeps its take, and the take
/// leaves on the policy's schedule while the book plays on; a take cut off
/// as a crash cuts one off is still saved; and, only when asked for, a few
/// seconds from this Mac's own microphone are recorded as 16-bit mono PCM.
/// Nothing is played aloud. Each test saves into a library folder of its
/// own and puts the library index back afterwards.
final class RecordingEndToEndTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// The library folder this test saves into.
    private var folderPath = ""

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        folderPath = "Recording End to End \(UUID().uuidString.prefix(8))"
    }

    override func tearDownWithError() throws {
        sandbox?.restore()
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
    }

    // MARK: - From the Window to the Library

    /// A take recorded in the Record window is saved through the library
    /// into the folder chosen: the book is in the library, plays for the
    /// take's length, and keeps the take, and the Recordings folder is left
    /// empty. A day later the policy's sweep removes the take, and the book
    /// still plays.
    @MainActor
    func testARecordingBecomesABookAndItsTakeLeavesOnSchedule() async throws {
        let takes = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let backend = FakeCaptureBackend(sampleRate: 24_000)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        let store = makeSandboxedPreferences("recording-end-to-end")
        let folderPath = self.folderPath
        let model = RecordingWindowModel(
            service: RecordingService(
                backend: backend,
                permission: FakeMicrophonePermission(.authorized).permission,
                takesFolder: takes,
                pollInterval: nil
            ),
            catalog: FakeRecordingInputCatalog([TestMicrophones.builtIn]),
            store: store,
            saver: RecordingWindowModel.librarySaver(library),
            folderPaths: { [folderPath] },
            announce: { _ in },
            openBook: { _ in },
            announcementLead: .zero
        )
        model.title = "Ridge Survey: Day 2"
        model.folderPath = folderPath

        await model.record()
        await backend.record(seconds: 3)
        await model.stop()

        guard case .saved(let book) = model.phase else {
            return XCTFail("the recording was not saved: \(model.phase)")
        }
        XCTAssertEqual(library.library.books.map(\.id), [book.id])
        XCTAssertEqual(book.folderPath, folderPath)
        XCTAssertEqual(book.format, .audio)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: takes.path), [], "the Recordings folder kept files")
        let package = book.tmbDirectory
        let take = package.appendingPathComponent(BookOrigin.originalTakeFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: take.path))
        let origin = try XCTUnwrap(try BookOrigin.load(fromPackage: package))
        XCTAssertEqual(origin.inputDeviceName, "MacBook Air Microphone")
        XCTAssertEqual(origin.duration, 3, accuracy: 0.01)
        let audio = AVURLAsset(url: book.bookFileURL)
        let playable = try await audio.load(.isPlayable)
        XCTAssertTrue(playable)
        let length = try await audio.load(.duration).seconds
        XCTAssertEqual(length, 3, accuracy: 0.1)

        // A day after saving, the standard policy's day is up.
        let swept = expectation(description: "the sweep finished")
        swept.assertForOverFulfill = false
        let dayLater = try XCTUnwrap(origin.originalTake?.lastEditedAt).addingTimeInterval(24 * 60 * 60 + 1)
        library.sweepAudioOriginalsInBackground(now: dayLater) { _ in swept.fulfill() }
        await fulfillment(of: [swept], timeout: 20)

        XCTAssertFalse(FileManager.default.fileExists(atPath: take.path), "the take outlived its day")
        XCTAssertNil(try BookOrigin.load(fromPackage: package)?.originalTake)
        let stillPlayable = try await AVURLAsset(url: book.bookFileURL).load(.isPlayable)
        XCTAssertTrue(stillPlayable)
    }

    /// A take whose audiobook came out shorter than it is stays in the book
    /// for good, though Settings deletes originals at once: it is the only
    /// whole copy of the recording (B270). The encoder here writes one second
    /// of a three-second take, whose markers must not make up for the rest.
    @MainActor
    func testATakeStaysWithAnAudiobookThatLacksSomeOfIt() async throws {
        let takes = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let url = takes.appendingPathComponent("Ridge Survey.caf")
        try RecordingAudioFixtures.writeTake(to: url, duration: 3)
        let recorded = try Data(contentsOf: url)
        let part = takes.appendingPathComponent("Part.caf")
        try RecordingAudioFixtures.writeTake(to: part, duration: 1)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        let save = RecordingWindowModel.librarySaver(library, encodingWith: { _, file, title in
            try await RecordingEncoder.encode(take: part, to: file, title: title)
        })
        let take = RecordedTake(url: url, startedAt: Date(), duration: 3, deviceName: "MacBook Air Microphone", markers: [0.5, 2])

        let saved = try await save(take, "Ridge Survey", folderPath, .delete) { _ in }

        XCTAssertTrue(saved.lacksSound, "nobody was told that two seconds are missing")
        XCTAssertTrue(saved.lacksMarkers, "the second marker is past the short encoding")
        let found = await RecordingTakeFiles.readLeftBehind(in: takes)
        XCTAssertEqual(found.first { $0.url.lastPathComponent == url.lastPathComponent }?.take?.markers, take.markers)
        let package = saved.book.tmbDirectory
        let kept = package.appendingPathComponent(BookOrigin.originalTakeFileName)
        XCTAssertEqual(try Data(contentsOf: kept), recorded, "the only whole copy of the recording is gone")
        XCTAssertEqual(try XCTUnwrap(library.bookByID(saved.book.id)?.audioDuration), 1, accuracy: 0.1)

        // Nor does any later sweep take it.
        let swept = expectation(description: "the sweep finished")
        swept.assertForOverFulfill = false
        library.sweepAudioOriginalsInBackground(now: Date().addingTimeInterval(400 * 24 * 60 * 60)) { _ in swept.fulfill() }
        await fulfillment(of: [swept], timeout: 20)
        XCTAssertEqual(try Data(contentsOf: kept), recorded, "a sweep deleted the only whole copy of the recording")
    }

    /// B479. The chapter writer fails after the audio is complete. Keep the
    /// playable book, speak the loss and offer the original both now and on
    /// reopening, even with no originals kept in the library.
    @MainActor
    func testFailedChapterTrackLeavesEveryMarkerForAnotherSave() async throws {
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        let save = RecordingWindowModel.librarySaver(library, writingChaptersWith: { _, _, _, _, _ in
            throw CocoaError(.fileWriteOutOfSpace)
        })
        let harness = try RecordingWindowHarness(test: self, savingWith: save)
        let model = harness.model
        AudioOriginalPolicy.choicePreference.write(.delete, to: harness.store)
        model.folderPath = folderPath
        model.title = "Field notes"
        await model.record()
        await harness.backend.record(seconds: 0.5)
        await model.togglePause()
        await model.addMarker()
        await model.togglePause()
        await harness.backend.record(seconds: 1)
        await model.addMarker()
        await harness.backend.record(seconds: 0.5)
        await model.stop()

        guard case .saved(let book) = model.phase else { return XCTFail("\(model.phase)") }
        let playable = try await AVURLAsset(url: book.bookFileURL).load(.isPlayable)
        XCTAssertTrue(playable)
        XCTAssertEqual(try XCTUnwrap(book.audioDuration), 2, accuracy: 0.1)
        XCTAssertNil(try BookOrigin.load(fromPackage: book.tmbDirectory)?.originalTake)
        let warning = "Saved Recording as Field notes. The audiobook is missing markers. "
            + "You can find the recording with its markers under Recovered recordings."
        XCTAssertEqual(model.status, warning)
        XCTAssertEqual(harness.announcements.sentences.last, warning)
        XCTAssertEqual(model.recoveredTakes.map(\.markers), [[0.5, 1.5]])
        XCTAssertTrue(model.canHandleRecoveredTakes)
        model.windowClosed()

        // A new window reads from disk alone. Its second save writes a
        // real track. Only then may the CAF and its marker file go.
        let retry = try RecordingWindowHarness(
            test: self, takesFolder: harness.takesFolder, savingWith: RecordingWindowModel.librarySaver(library)
        )
        retry.model.folderPath = folderPath
        await retry.model.refreshRecoveredTakes()
        let recovered = try XCTUnwrap(retry.model.recoveredTakes.first)
        XCTAssertEqual(recovered.take?.duration, 2)
        XCTAssertEqual(recovered.take?.markers, [0.5, 1.5])
        await retry.model.saveRecovered(recovered)
        guard case .saved(let complete) = retry.model.phase else { return XCTFail("\(retry.model.phase)") }
        let chapters = await AudioPlaybackService.extractChapters(from: complete.bookFileURL)
        XCTAssertEqual(chapters.dropFirst().map(\.title), ["Marker 1", "Marker 2"])
        for (chapter, time) in zip(chapters.dropFirst(), [0.5, 1.5]) {
            XCTAssertEqual(chapter.startTime, time, accuracy: 0.01)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: harness.takesFolder.path), [])
    }

    /// Retry the same marked take, reopening it after each failure. The
    /// reference is the sound and list just before the first save. A failed
    /// attempt may publish nothing and must leave exactly those two files.
    @MainActor
    func testInterruptedSavesPreserveAudioAndMarkersAtEveryStep() async throws {
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let url = try RecordingTakeFiles.newTakeURL(startedAt: Date(), in: folder)
        try RecordingAudioFixtures.writeTake(to: url, duration: 2)
        let original = try Data(contentsOf: url)
        let markers = [0.25, 0.75, 1.5]
        RecordingTakeFiles.writeMarkers(markers, for: url)
        var random = SeededGenerator(state: 479)
        let queue = library.importOperationQueue
        defer { queue.stepObserver = nil }
        // The two nil entries stand for a failed encode and unreadable
        // encoder output. All other failures run through the real import,
        // which tells of its steps once it has a package.
        let steps: [ImportStep?] = [nil, nil, .copying, .readingAudio, .savingRecord, .publishing]
        for (index, step) in steps.enumerated().shuffled(using: &random) {
            let left = await RecordingTakeFiles.readLeftBehind(in: folder)
            let take = try XCTUnwrap(left.first?.take)
            let save = RecordingWindowModel.librarySaver(library, encodingWith: { source, file, title in
                if index == 0 { throw CocoaError(.fileWriteOutOfSpace) }
                if index == 1 { return try Data("interrupted".utf8).write(to: file) }
                try await RecordingEncoder.encode(take: source, to: file, title: title)
            })
            queue.stepObserver = { current, _ in
                if current == step { throw CocoaError(.fileWriteOutOfSpace) }
            }
            do {
                _ = try await save(take, "Corrections", folderPath, .delete) { _ in }
                XCTFail("save \(index) unexpectedly succeeded")
            } catch {
                if let step { XCTAssertEqual((error as? ImportFailure)?.step, step) }
                if index == 1 { XCTAssertTrue(error is RecordingEncodingError) }
            }
            let reopened = await RecordingTakeFiles.readLeftBehind(in: folder)
            XCTAssertEqual(reopened.compactMap { $0.take?.markers }, [markers], "step \(index)")
            XCTAssertEqual(reopened.first?.take?.duration, 2, "step \(index)")
            XCTAssertEqual(try Data(contentsOf: url), original, "step \(index)")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
            XCTAssertTrue(library.library.books.isEmpty)
        }
    }

    // MARK: - A Take Cut Off

    /// A take cut off before its file was finished, as a crash or a power
    /// loss leaves one, its audio size never written, still reads to its
    /// full length and still becomes a book's audio: the reason takes are
    /// 16-bit PCM in a CAF file.
    func testATakeCutOffBeforeItsFileWasFinishedIsStillSaved() async throws {
        let takes = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let take = takes.appendingPathComponent("Cut Off.caf")
        try RecordingAudioFixtures.writeTake(to: take, duration: 3)
        try Self.forgetAudioSize(of: take)

        XCTAssertEqual(try XCTUnwrap(RecordingTakeFiles.duration(of: take)), 3, accuracy: 0.01)
        let encoded = takes.appendingPathComponent("Cut Off.m4a")
        try await RecordingEncoder.encode(take: take, to: encoded, title: "Cut Off")
        let length = try await AVURLAsset(url: encoded).load(.duration).seconds
        XCTAssertEqual(length, 3, accuracy: 0.1)
    }

    // MARK: - This Mac's Microphone (opt-in)

    /// Records a few seconds from this Mac's default microphone, with a
    /// pause, through AVFoundation's capture session, and checks the take:
    /// 16-bit integer PCM, one channel, as long as was recorded, the levels
    /// read while recording. Run only when asked
    /// (TEST_RUNNER_TEXTMOUTH_MICROPHONE=1), since it records the room and
    /// may show macOS's microphone prompt the first time.
    @MainActor
    func testThisMacsMicrophoneRecordsSixteenBitMonoPCM() async throws {
        guard ProcessInfo.processInfo.environment[AudioInputPermission.microphoneTestVariable] == "1" else {
            throw XCTSkip("Records from this Mac's microphone only when run with TEST_RUNNER_TEXTMOUTH_MICROPHONE=1")
        }
        let catalog = SystemRecordingInputCatalog()
        guard let device = RecordingInputChoice.resolve(
            remembered: "",
            among: catalog.devices(),
            systemDefault: catalog.systemDefaultDeviceID()
        ).device else {
            throw XCTSkip("No microphone is connected")
        }
        let service = RecordingService(
            backend: CaptureSessionRecordingBackend(),
            permission: .system,
            takesFolder: try RecordingAudioFixtures.makeTakesFolder(for: self)
        )

        await service.start(from: device)
        guard service.state == .recording else {
            return XCTFail("recording from \(device.name) did not start: \(service.state)")
        }
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertNotNil(service.levels, "no levels were read")
        await service.pause()
        try await Task.sleep(for: .seconds(1))
        await service.resume()
        try await Task.sleep(for: .seconds(1.5))
        await service.stop()

        guard case .finished(let take) = service.state else {
            return XCTFail("the take did not finish: \(service.state)")
        }
        defer { RecordingTakeFiles.remove(take.url) }
        let file = try AVAudioFile(forReading: take.url)
        XCTAssertEqual(file.fileFormat.channelCount, 1)
        XCTAssertEqual(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int, 16)
        XCTAssertEqual(file.fileFormat.settings[AVLinearPCMIsFloatKey] as? Bool, false)
        XCTAssertEqual(take.duration, 3, accuracy: 0.5, "the pause was recorded, or the take was cut short")
    }

    // MARK: - Helpers

    /// Makes the CAF file at `url` look as a recording cut off leaves one:
    /// its audio data chunk's size is -1, "unknown", as CAF writes it until
    /// the file is finished, so the audio runs to the end of the file. A
    /// CAF file is an 8-byte header and chunks, each a 4-byte type, an
    /// 8-byte big-endian size, and its content.
    private static func forgetAudioSize(of url: URL) throws {
        var bytes = [UInt8](try Data(contentsOf: url))
        var offset = 8
        while offset + 12 <= bytes.count {
            let type = String(decoding: bytes[offset..<(offset + 4)], as: UTF8.self)
            if type == "data" {
                bytes.replaceSubrange((offset + 4)..<(offset + 12), with: [UInt8](repeating: 0xFF, count: 8))
                try Data(bytes).write(to: url)
                return
            }
            let size = bytes[(offset + 4)..<(offset + 12)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard size < UInt64(bytes.count) else { break }
            offset += 12 + Int(size)
        }
        throw CocoaError(.fileReadCorruptFile)
    }
}
