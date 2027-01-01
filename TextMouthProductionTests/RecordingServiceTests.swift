import AVFoundation
import XCTest
@testable import TextMouth

/// The recorder (FR04) with a capture backend that needs no microphone
/// (`FakeCaptureBackend`): it asks permission before anything else, records
/// into a new take in its folder, follows the time and levels, pauses and
/// resumes into the same take, and stops with the take's length read from
/// its file. A lost microphone or a full disk stops the take and keeps what
/// was recorded; a denial records nothing at all.
@MainActor
final class RecordingServiceTests: XCTestCase {

    /// The moment every take in these tests starts.
    private nonisolated static let startDate = Date(timeIntervalSince1970: 1_791_000_000)

    // MARK: - Starting

    /// Start asks macOS's permission, then records from the chosen
    /// microphone into a new CAF take in the recorder's folder.
    func testStartAsksPermissionThenRecordsIntoANewTake() async throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let backend = FakeCaptureBackend()
        let permission = FakeMicrophonePermission(.notDetermined, whenAsked: true)
        let service = makeService(backend: backend, permission: permission, folder: folder)

        await service.start(from: TestMicrophones.usb)

        XCTAssertEqual(service.state, .recording)
        XCTAssertTrue(service.isRecording)
        XCTAssertEqual(permission.questions, 1)
        let calls = await backend.calls
        XCTAssertEqual(calls, ["start \(TestMicrophones.usb.id)"])
        let recordedInto = await backend.url
        let url = try XCTUnwrap(recordedInto)
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(url.pathExtension, "caf")
        XCTAssertTrue(url.lastPathComponent.hasPrefix("Take "), url.lastPathComponent)
    }

    /// A denied microphone records nothing: no capture starts, no file is
    /// made, and the error says why.
    func testADeniedMicrophoneRecordsNothing() async throws {
        for (answer, refusal) in [(AudioInputAuthorization.denied, AudioInputPermissionError.denied),
                                  (.restricted, .restricted)] {
            let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
            let backend = FakeCaptureBackend()
            let service = makeService(backend: backend, permission: FakeMicrophonePermission(answer), folder: folder)

            await service.start(from: TestMicrophones.builtIn)

            XCTAssertEqual(service.state, .failed(.permission(refusal), nil))
            let calls = await backend.calls
            XCTAssertEqual(calls, [], "capture started without permission")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        }
    }

    /// A microphone gone before the take starts is named in the error, and
    /// the file made for it is removed.
    func testAMicrophoneThatIsGoneIsNamed() async throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let backend = FakeCaptureBackend(startError: RecordingCaptureError.deviceUnavailable)
        let service = makeService(backend: backend, folder: folder)

        await service.start(from: TestMicrophones.airPods)

        XCTAssertEqual(service.state, .failed(.deviceUnavailable("AirPods Pro"), nil))
        XCTAssertEqual(
            RecordingFailure.deviceUnavailable("AirPods Pro").errorDescription,
            "AirPods Pro isn't available, so TextMouth can't record from it. Choose another microphone."
        )
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// Any other failure to begin says recording from that microphone
    /// could not start.
    func testAStartThatFailsSaysSo() async throws {
        let backend = FakeCaptureBackend(startError: RecordingCaptureError.didNotStart("no audio"))
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))

        await service.start(from: TestMicrophones.builtIn)

        XCTAssertEqual(service.state, .failed(.couldNotStart("MacBook Air Microphone"), nil))
    }

    // MARK: - While Recording

    /// The time recorded and the levels follow the capture.
    func testTheTimeAndLevelsFollowTheCapture() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))
        await service.start(from: TestMicrophones.builtIn)

        await backend.record(seconds: 2.5, levels: RecordingLevels(average: -30, peak: -12))
        await service.refresh()

        XCTAssertEqual(service.elapsed, 2.5, accuracy: 0.001)
        XCTAssertEqual(service.levels, RecordingLevels(average: -30, peak: -12))
    }

    /// While recording, the recorder reads the time by itself.
    func testTheRecorderReadsTheTimeByItself() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(
            backend: backend,
            folder: try RecordingAudioFixtures.makeTakesFolder(for: self),
            pollInterval: .milliseconds(10)
        )
        await service.start(from: TestMicrophones.builtIn)

        await backend.record(seconds: 1.5)

        let updated = await eventually { service.elapsed == 1.5 }
        XCTAssertTrue(updated, "the time recorded was not read: \(service.elapsed)")
        await service.stop()
    }

    /// Pause stops the take growing and Resume continues it, both on the
    /// same take.
    func testPauseAndResumeContinueTheSameTake() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))
        await service.start(from: TestMicrophones.builtIn)
        await backend.record(seconds: 1)

        await service.pause()
        XCTAssertEqual(service.state, .paused)
        XCTAssertTrue(service.isRecording)
        await backend.record(seconds: 5)
        await service.refresh()
        XCTAssertEqual(service.elapsed, 1, accuracy: 0.001, "a paused take grew")

        await service.resume()
        XCTAssertEqual(service.state, .recording)
        await backend.record(seconds: 2)
        await service.refresh()
        XCTAssertEqual(service.elapsed, 3, accuracy: 0.001)

        let calls = await backend.calls
        XCTAssertEqual(calls, ["start \(TestMicrophones.builtIn.id)", "pause", "resume"])
    }

    // MARK: - Stopping

    /// Stop finishes the take; its length is read from its file.
    func testStopFinishesTheTake() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))
        await service.start(from: TestMicrophones.usb)
        await backend.record(seconds: 3)

        await service.stop()

        guard case .finished(let take) = service.state else {
            return XCTFail("the take did not finish: \(service.state)")
        }
        XCTAssertEqual(take.duration, 3, accuracy: 0.01)
        XCTAssertEqual(take.deviceName, "Studio Microphone")
        XCTAssertEqual(take.startedAt, Self.startDate)
        XCTAssertTrue(FileManager.default.fileExists(atPath: take.url.path))
        XCTAssertEqual(service.elapsed, 3, accuracy: 0.01)
        XCTAssertNil(service.levels)
        XCTAssertFalse(service.isRecording)
        XCTAssertFalse(service.canStart, "a take waiting to be saved blocks another")
    }

    /// A take stopped before any audio was written leaves nothing behind.
    func testStoppingWithNothingRecordedKeepsNothing() async throws {
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let service = makeService(backend: FakeCaptureBackend(), folder: folder)
        await service.start(from: TestMicrophones.builtIn)

        await service.stop()

        XCTAssertEqual(service.state, .failed(.nothingRecorded, nil))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// A take whose file can't be opened was deleted as one with nothing in it, and could hold everything that was said
    /// (B253). It stays, and the Record window finds it. A file of no bytes holds nothing, and goes.
    func testATakeThatCannotBeOpenedStays() async throws {
        for (bytes, isKept) in [(Data("no header that a player knows".utf8), true), (Data(), false)] {
            let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
            let backend = FakeCaptureBackend()
            let service = makeService(backend: backend, folder: folder)
            await service.start(from: TestMicrophones.builtIn)
            await backend.record(seconds: 2)
            await backend.finishFile(with: bytes)

            await service.stop()

            XCTAssertEqual(service.state, .failed(isKept ? .couldNotFinish : .nothingRecorded, nil))
            let recovered = RecordingTakeFiles.leftovers(in: folder)
            XCTAssertEqual(recovered.map(\.duration), isKept ? [nil] : [])
            XCTAssertEqual(try recovered.map { try Data(contentsOf: $0.url) }, isKept ? [bytes] : [])
        }
    }

    /// Discard deletes the take that ended and gets ready for another;
    /// Reset gets ready while leaving the file to whoever saved it.
    func testDiscardDeletesTheTakeAndResetKeepsIt() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))

        await service.start(from: TestMicrophones.builtIn)
        await backend.record(seconds: 1)
        await service.stop()
        let discarded = try XCTUnwrap(finishedTake(of: service))
        service.discard()
        XCTAssertEqual(service.state, .idle)
        XCTAssertTrue(service.canStart)
        XCTAssertFalse(FileManager.default.fileExists(atPath: discarded.url.path))

        await service.start(from: TestMicrophones.builtIn)
        await backend.record(seconds: 1)
        await service.stop()
        let saved = try XCTUnwrap(finishedTake(of: service))
        service.reset()
        XCTAssertEqual(service.state, .idle)
        XCTAssertEqual(service.elapsed, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.url.path))
    }

    /// Nothing new starts while a take is under way, and Discard and Reset
    /// leave one under way alone.
    func testATakeUnderWayIsNeverInterrupted() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))
        await service.start(from: TestMicrophones.builtIn)

        await service.start(from: TestMicrophones.usb)
        service.discard()
        service.reset()

        XCTAssertEqual(service.state, .recording)
        let calls = await backend.calls
        XCTAssertEqual(calls, ["start \(TestMicrophones.builtIn.id)"])
        await service.stop()
    }

    // MARK: - A Take That Ends on Its Own

    /// A microphone lost while recording stops the take with an error that
    /// names it, and keeps what was recorded until then.
    func testALostMicrophoneStopsTheTakeAndKeepsWhatWasRecorded() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))
        await service.start(from: TestMicrophones.airPods)
        await backend.record(seconds: 2)

        try await backend.disconnect()

        let stopped = await eventually {
            if case .failed = service.state { return true }
            return false
        }
        XCTAssertTrue(stopped, "the take did not stop: \(service.state)")
        guard case .failed(let failure, let take?) = service.state else {
            return XCTFail("the take was not kept: \(service.state)")
        }
        XCTAssertEqual(failure, .deviceDisconnected("AirPods Pro"))
        XCTAssertEqual(
            failure.errorDescription,
            "AirPods Pro was disconnected, so recording stopped. What was recorded is kept."
        )
        XCTAssertEqual(take.duration, 2, accuracy: 0.01)
        XCTAssertTrue(FileManager.default.fileExists(atPath: take.url.path))
        XCTAssertFalse(service.canStart, "the kept take must be saved or discarded first")
    }

    /// A microphone lost while the take is still starting is not missed:
    /// the loss is handled as soon as the take is under way, and what was
    /// recorded is kept.
    func testAMicrophoneLostWhileStartingIsNotMissed() async throws {
        let backend = FakeCaptureBackend(losesMicrophoneWhileStarting: true)
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))

        await service.start(from: TestMicrophones.airPods)

        let stopped = await eventually {
            if case .failed(.deviceDisconnected("AirPods Pro"), _?) = service.state { return true }
            return false
        }
        XCTAssertTrue(stopped, "the lost microphone was missed: \(service.state)")
    }

    /// B462. The microphone can report a disconnect before the file output
    /// fails the start. Keep both the sound and the specific reason.
    func testFailedStartKeepsTheReportedDisconnect() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))
        await backend.interruptNextStart(after: 0.5, with: .deviceDisconnected, thenFail: true)
        await service.start(from: TestMicrophones.usb)

        guard case .failed(let reason, let take?) = service.state else { return XCTFail("\(service.state)") }
        XCTAssertEqual(reason, .deviceDisconnected(TestMicrophones.usb.name))
        XCTAssertEqual(RecordingTakeFiles.duration(of: take.url), 0.5)
        service.reset()
        let recovered = await RecordingTakeFiles.readLeftBehind(in: service.takesFolder)
        XCTAssertEqual(recovered.first?.take?.duration, 0.5)
    }

    /// The editor's microphone picker must also be ready for the next
    /// punch-in when a change arrived during the previous one (B460).
    func testPunchInReleasesTheMissingMicrophoneWhenItEnds() async throws {
        let harness = try await openRamp(seconds: 3)
        let model = harness.model
        model.chooseMicrophone(TestMicrophones.airPods.id)
        await model.startPunchIn()
        await harness.backend.record(seconds: 0.5)
        harness.catalog.change(to: [TestMicrophones.builtIn])
        await model.stopPunchIn()
        XCTAssertEqual(model.chosenMicrophone, TestMicrophones.builtIn)
        XCTAssertEqual(RecordingInputChoice.preference.read(from: harness.store), TestMicrophones.airPods.id)
        harness.catalog.change(to: [TestMicrophones.builtIn, TestMicrophones.airPods])
        XCTAssertEqual(model.chosenMicrophone, TestMicrophones.airPods)
    }

    /// B462. The editor used to wait for a start that had already ended.
    /// Read the replacement from its package, then use the same recorder again.
    func testAPunchInInterruptedBeforeStartReturnsKeepsTheTakeOnce() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        model.select(AudioTimeRange(start: 1, end: 2))
        await harness.backend.interruptNextStart(after: 0.5, with: .deviceDisconnected)
        await model.startPunchIn()

        let settled = await eventually { model.punchIn == nil && !model.isWorking }
        XCTAssertTrue(settled, "the interrupted take is stuck in \(model.recorder.service.state)")
        XCTAssertTrue(model.recorder.service.canStart)
        XCTAssertEqual(model.duration, 5.5, accuracy: 0.001)
        let failure = RecordingFailure.deviceDisconnected(TestMicrophones.builtIn.name)
        XCTAssertEqual(harness.announcements.sentences.filter { $0 == failure.errorDescription }.count, 1)
        let file = try XCTUnwrap(model.session.list.nextUndo?.edit.take?.file)
        let saved = harness.fixture.package.appendingPathComponent(file)
        XCTAssertEqual(RecordingTakeFiles.duration(of: saved), 0.5)
        XCTAssertEqual(try AudioEditPackage.allTakes(inPackage: harness.fixture.package), [file])

        let earlierEvents = await harness.backend.events
        await model.startPunchIn()
        XCTAssertEqual(model.punchIn?.isRecording, true)
        // A second notice of the first loss must not stop the next take.
        earlierEvents?(.deviceDisconnected)
        await harness.backend.record(seconds: 1)
        XCTAssertEqual(model.recorder.service.state, .recording)
        await model.stopPunchIn()
        XCTAssertEqual(model.duration, 6, accuracy: 0.001)
        XCTAssertEqual(RecordingTakeFiles.duration(of: saved), 0.5, "the first edit must still be undoable")
    }

    /// B462. Start can fail after writing sound. When the package cannot
    /// take the edit, New Recording must find and open the original instead.
    func testAnInterruptedPunchInTheEditorCannotKeepIsRecoverable() async throws {
        let harness = try await openRamp(seconds: 3)
        let model = harness.model
        let package = harness.fixture.package
        try FileManager.default.createDirectory(at: AudioEditPackage.folder(in: package), withIntermediateDirectories: true)
        let blocked = package.appendingPathComponent(AudioEditPackage.takesFolder)
        try Data("occupied".utf8).write(to: blocked, options: .withoutOverwriting)
        await harness.backend.interruptNextStart(after: 0.75, with: nil)
        await model.startPunchIn()

        XCTAssertNil(model.punchIn)
        XCTAssertTrue(model.recorder.service.canStart)
        XCTAssertEqual(model.duration, 3, accuracy: 0.001)
        let recovered = await RecordingTakeFiles.readLeftBehind(in: model.recorder.service.takesFolder)
        XCTAssertEqual(recovered.compactMap { $0.take?.duration }, [0.75])
        XCTAssertEqual(try Data(contentsOf: blocked), Data("occupied".utf8))
    }

    /// The order of failed starts, interrupted starts, Stop and a failed
    /// finish must not change the sum of the insertions or hide an older one.
    func testSuccessivePunchInsKeepExactlyTheSoundCaptured() async throws {
        let harness = try await openRamp(seconds: 2)
        let model = harness.model
        var random = SeededGenerator(state: 462)
        var expected: [TimeInterval] = []
        enum End: CaseIterable { case empty, disk, capture, start, stop, ordinary }
        for end in End.allCases.shuffled(using: &random) {
            model.clearSelection()
            let seconds = Double(Int.random(in: 1...8, using: &random)) / 8
            switch end {
            case .empty: await harness.backend.interruptNextStart(after: 0, with: .deviceDisconnected)
            case .disk: await harness.backend.interruptNextStart(after: seconds, with: .diskFull)
            case .capture: await harness.backend.interruptNextStart(after: seconds, with: .failed("lost input"))
            case .start: await harness.backend.interruptNextStart(after: seconds, with: nil)
            case .stop: await harness.backend.failNextStop()
            case .ordinary: break
            }
            await model.startPunchIn()
            if end == .ordinary || end == .stop {
                await harness.backend.record(seconds: seconds)
                await model.stopPunchIn()
            }
            if end != .empty { expected.append(seconds) }
            let settled = await eventually { model.punchIn == nil && !model.isWorking }
            guard settled else { return XCTFail("\(end) left the recorder in \(model.recorder.service.state)") }
            XCTAssertTrue(model.recorder.service.canStart, "\(end)")
            XCTAssertEqual(model.duration, 2 + expected.reduce(0, +), accuracy: 0.001, "\(end)")
            let package = harness.fixture.package
            let files = try AudioEditPackage.allTakes(inPackage: package)
            let lengths = files.compactMap { RecordingTakeFiles.duration(of: package.appendingPathComponent($0)) }
            XCTAssertEqual(lengths.sorted(), expected.sorted(), "\(end)")
        }
    }

    /// A disk come near full stops the take the same way, keeping it.
    func testAFullDiskStopsTheTakeAndKeepsIt() async throws {
        let backend = FakeCaptureBackend()
        let service = makeService(backend: backend, folder: try RecordingAudioFixtures.makeTakesFolder(for: self))
        await service.start(from: TestMicrophones.builtIn)
        await backend.record(seconds: 1)

        try await backend.fillDisk()

        let stopped = await eventually {
            if case .failed(.diskFull, _?) = service.state { return true }
            return false
        }
        XCTAssertTrue(stopped, "\(service.state)")
    }

    // MARK: - How Capture Ends, as AVFoundation Reports It

    /// The errors AVFoundation finishes a recording with become what the
    /// recorder hears: a lost device, a full disk, a finish that still left
    /// a complete file, or a failure.
    func testAVFoundationsEndingsAreRecognized() {
        func error(_ code: AVError.Code, finished: Bool? = nil) -> NSError {
            NSError(
                domain: AVFoundationErrorDomain,
                code: code.rawValue,
                userInfo: finished.map { [AVErrorRecordingSuccessfullyFinishedKey: $0] } ?? [:]
            )
        }
        XCTAssertEqual(FileRecordingDelegate.outcome(of: nil), .finished)
        XCTAssertEqual(FileRecordingDelegate.outcome(of: error(.deviceWasDisconnected, finished: true)), .deviceDisconnected)
        XCTAssertEqual(FileRecordingDelegate.outcome(of: error(.diskFull, finished: true)), .diskFull)
        XCTAssertEqual(FileRecordingDelegate.outcome(of: error(.maximumDurationReached, finished: true)), .finished)
        XCTAssertEqual(
            FileRecordingDelegate.outcome(of: error(.unknown)),
            .failed("\(AVFoundationErrorDomain) \(AVError.Code.unknown.rawValue)")
        )
        XCTAssertEqual(FileRecordingDelegate.Outcome.deviceDisconnected.event, .deviceDisconnected)
        XCTAssertEqual(FileRecordingDelegate.Outcome.diskFull.event, .diskFull)
    }

    /// A take is 16-bit linear PCM, one channel, at the microphone's own
    /// rate: the format the research found survives a crash.
    func testATakeIsSixteenBitMonoPCM() {
        let settings = CaptureSessionRecordingBackend.pcmSettings(sampleRate: 24_000)
        XCTAssertEqual(settings[AVFormatIDKey] as? AudioFormatID, kAudioFormatLinearPCM)
        XCTAssertEqual(settings[AVLinearPCMBitDepthKey] as? Int, 16)
        XCTAssertEqual(settings[AVLinearPCMIsFloatKey] as? Bool, false)
        XCTAssertEqual(settings[AVNumberOfChannelsKey] as? Int, 1)
        XCTAssertEqual(settings[AVSampleRateKey] as? Double, 24_000)
    }

    // MARK: - Helpers

    /// A recorder with `backend` and `permission`, recording into `folder`,
    /// reading the time only when asked unless `pollInterval` says, and
    /// starting every take at `startDate`.
    private func makeService(
        backend: FakeCaptureBackend,
        permission: FakeMicrophonePermission = FakeMicrophonePermission(.authorized),
        folder: URL,
        pollInterval: Duration? = nil
    ) -> RecordingService {
        RecordingService(
            backend: backend,
            permission: permission.permission,
            takesFolder: folder,
            pollInterval: pollInterval,
            now: { Self.startDate }
        )
    }

    /// The take `service` finished, if it finished one.
    private func finishedTake(of service: RecordingService) -> RecordedTake? {
        if case .finished(let take) = service.state { return take }
        return nil
    }
}
