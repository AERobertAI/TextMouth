import AVFoundation
import os
import XCTest
@testable import TextMouth

// MARK: - A Source Without a Microphone

/// A recording's source of audio that needs no microphone (FR53, phase R1):
/// the test hands it the audio to deliver, as buffers of a tone it makes, and
/// stops it as the system stops the iPhone's engine. Nothing is ever read
/// from a device, and nothing plays.
actor FakeRecordingAudioSource: RecordingAudioSource {
    /// The microphones each `run` asked for, in order; nil for "whichever
    /// the system gives".
    private(set) var runs: [String?] = []
    /// How many times it was halted, and closed.
    private(set) var halts = 0
    private(set) var closes = 0
    /// Whether it is delivering.
    private(set) var isRunning = false
    /// The sample rate it says it delivers, and makes its buffers at.
    private var sampleRate: Double
    /// The microphones that are not there: asking for one throws.
    private var missing: Set<String> = []
    /// The error every run throws, while set, as activation fails in a call.
    private var runError: Error?
    /// Where the audio goes while it runs.
    private var deliver: (@Sendable (AVAudioPCMBuffer) -> Void)?
    /// Whether each run waits, once asked, until the test lets it go, as
    /// the iPhone's takes a moment over its audio session and engine.
    private var holdsRuns = false
    /// The run waiting to be let go.
    private var heldRun: CheckedContinuation<Void, Never>?

    /// A source delivering at `sampleRate`.
    init(sampleRate: Double = 8_000) {
        self.sampleRate = sampleRate
    }

    func run(deviceID: String?, deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) async throws -> Double {
        runs.append(deviceID)
        if holdsRuns {
            // An actor lets `halt()` and `close()` in while this waits.
            await withCheckedContinuation { heldRun = $0 }
        }
        if let runError { throw runError }
        if let deviceID, missing.contains(deviceID) { throw RecordingCaptureError.deviceUnavailable }
        self.deliver = deliver
        isRunning = true
        return sampleRate
    }

    func halt() async {
        halts += 1
        isRunning = false
        deliver = nil
    }

    func close() async {
        closes += 1
        isRunning = false
        deliver = nil
    }

    // MARK: What the Test Does

    /// Delivers `seconds` of a 440 Hz tone of `amplitude` (0 to 1), in
    /// buffers of a tenth of a second, on `channels` channels, each channel
    /// after the first silent, at the source's sample rate, in 32-bit
    /// floating-point samples, as an audio engine's input delivers. Nothing
    /// is delivered while it is not running.
    func send(seconds: TimeInterval, amplitude: Float = 0.25, channels: AVAudioChannelCount = 1) throws {
        guard let deliver else { return }
        let format = try XCTUnwrap(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: false)
        )
        let chunk = AVAudioFrameCount((sampleRate / 10).rounded())
        var remaining = AVAudioFrameCount((seconds * sampleRate).rounded())
        var written = 0
        while remaining > 0 {
            let count = min(chunk, remaining)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
            buffer.frameLength = count
            let data = try XCTUnwrap(buffer.floatChannelData)
            for index in 0..<Int(count) {
                data[0][index] = amplitude * Float(sin(2 * Double.pi * 440 * Double(written + index) / sampleRate))
                for channel in 1..<Int(channels) {
                    data[channel][index] = 0
                }
            }
            deliver(buffer)
            written += Int(count)
            remaining -= count
        }
    }

    /// The system stops it, as a call or a change of the audio hardware
    /// stops the iPhone's engine: nothing more is delivered until `run`.
    func stopOnItsOwn() {
        isRunning = false
        deliver = nil
    }

    /// Changes the microphone under it: from now on it delivers at `rate`.
    func changeSampleRate(to rate: Double) {
        sampleRate = rate
    }

    /// The microphones in `ids` are not there from now on.
    func lose(_ ids: Set<String>) {
        missing = ids
    }

    /// Every run from now on throws `error`, or, for nil, succeeds again.
    func failRuns(with error: Error?) {
        runError = error
    }

    /// Every run from now on waits for `releaseRun()` before it starts.
    func holdRuns() {
        holdsRuns = true
    }

    /// Whether a run is waiting to be let go.
    var isHoldingARun: Bool { heldRun != nil }

    /// Lets the waiting run go on, and holds no later one.
    func releaseRun() {
        holdsRuns = false
        heldRun?.resume()
        heldRun = nil
    }
}

/// The events a backend reported, kept behind a lock, since it reports from
/// whatever thread writes the audio.
final class CaptureEventLog: Sendable {
    private let events = OSAllocatedUnfairLock<[RecordingCaptureEvent]>(initialState: [])

    /// Every event so far, in order.
    var all: [RecordingCaptureEvent] {
        events.withLock { $0 }
    }

    /// Notes `event`.
    func note(_ event: RecordingCaptureEvent) {
        events.withLock { $0.append(event) }
    }
}

/// How much is free on a made-up disk, which a test changes as a take fills
/// it.
final class FakeDiskSpace: Sendable {
    private let free: OSAllocatedUnfairLock<Int64?>

    /// A disk with `free` bytes free; nil for one that cannot say.
    init(_ free: Int64?) {
        self.free = OSAllocatedUnfairLock(initialState: free)
    }

    /// What is free now.
    var bytes: Int64? {
        free.withLock { $0 }
    }

    /// Changes what is free.
    func set(_ bytes: Int64?) {
        free.withLock { $0 = bytes }
    }
}

// MARK: - The Backend

/// The iPhone's capture backend (FR53, phase R1), `AudioEngineRecordingBackend`,
/// with a source that needs no microphone (`FakeRecordingAudioSource`): the
/// source's buffers become a 16-bit mono CAF take; Pause stops listening to
/// the microphone and Resume starts it again, as it does a source the system
/// stopped, on another microphone when the first has gone and at the file's
/// sample rate whatever the new one delivers; and a disk nearly full ends the
/// take, keeping what it holds. The backend is shared code, so these run on the
/// Mac, and on the iPhone's simulator on GitHub.
final class AudioEngineRecordingBackendTests: XCTestCase {

    /// A file for one test's take, in a folder of the test's own.
    private func takeURL() throws -> URL {
        try RecordingAudioFixtures.makeTakesFolder(for: self).appendingPathComponent("Take.caf")
    }

    /// A backend over `source`, with `space` free on its disk and stopping
    /// below `minimum`.
    private func makeBackend(
        _ source: FakeRecordingAudioSource,
        space: FakeDiskSpace = FakeDiskSpace(nil),
        minimum: Int64 = 1_000
    ) -> AudioEngineRecordingBackend {
        AudioEngineRecordingBackend(source: source, minimumFreeSpace: minimum, freeSpace: { _ in space.bytes })
    }

    /// The samples of the take at `url`, as floating-point numbers.
    private func samples(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0 else { return [] }
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let data = try XCTUnwrap(buffer.floatChannelData)
        return Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
    }

    // MARK: - Recording

    /// What the source delivers is written as a take: 16-bit PCM, one
    /// channel, at the source's rate, as long as the audio delivered.
    func testTheSourcesAudioBecomesA16BitMonoTake() async throws {
        let source = FakeRecordingAudioSource(sampleRate: 8_000)
        let backend = makeBackend(source)
        let url = try takeURL()

        try await backend.start(deviceID: "mic-1", writingTo: url) { _ in }
        try await source.send(seconds: 1.5, amplitude: 0.5)
        let snapshot = await backend.snapshot()
        XCTAssertEqual(snapshot.recordedDuration, 1.5, accuracy: 0.001)
        try await backend.stop()

        let runs = await source.runs
        XCTAssertEqual(runs, ["mic-1"])
        let closes = await source.closes
        XCTAssertEqual(closes, 1, "stop lets go of the microphone")
        let file = try AVAudioFile(forReading: url)
        let stored = file.fileFormat.streamDescription.pointee
        XCTAssertEqual(stored.mFormatID, kAudioFormatLinearPCM)
        XCTAssertEqual(stored.mBitsPerChannel, 16)
        XCTAssertEqual(stored.mChannelsPerFrame, 1)
        XCTAssertEqual(stored.mSampleRate, 8_000)
        XCTAssertEqual(file.length, 12_000)
        XCTAssertEqual(RecordingTakeFiles.duration(of: url) ?? 0, 1.5, accuracy: 0.001)
        let peak = try samples(of: url).map(abs).max() ?? 0
        XCTAssertEqual(peak, 0.5, accuracy: 0.01, "the tone's own level, neither clipped nor scaled")
    }

    /// Several channels are mixed to one: a tone on the first of two, with
    /// the second silent, is stored at half its level.
    func testSeveralChannelsAreMixedToOne() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        let url = try takeURL()

        try await backend.start(deviceID: "mic-1", writingTo: url) { _ in }
        try await source.send(seconds: 0.5, amplitude: 0.8, channels: 2)
        try await backend.stop()

        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.channelCount, 1)
        XCTAssertEqual(file.length, 4_000)
        let peak = try samples(of: url).map(abs).max() ?? 0
        XCTAssertEqual(peak, 0.4, accuracy: 0.01)
    }

    /// 16-bit integer samples, interleaved, are read as well as an engine's
    /// floating-point ones.
    func testInterleaved16BitBuffersAreRead() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 8_000, channels: 2, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        buffer.frameLength = 4
        let data = try XCTUnwrap(buffer.int16ChannelData)
        // Four frames of (left, right): the mix is their average.
        let frames: [(Int16, Int16)] = [(Int16.max, Int16.max), (Int16.max, 0), (0, 0), (-Int16.max, -Int16.max)]
        for (index, frame) in frames.enumerated() {
            data[0][index * 2] = frame.0
            data[0][index * 2 + 1] = frame.1
        }

        let mono = try XCTUnwrap(RecordingTakeWriter.mono(buffer))

        XCTAssertEqual(mono.format.channelCount, 1)
        XCTAssertEqual(mono.format.sampleRate, 8_000)
        let mixed = try XCTUnwrap(mono.floatChannelData)
        let values = (0..<4).map { mixed[0][$0] }
        for (value, expected) in zip(values, [1, 0.5, 0, -1] as [Float]) {
            XCTAssertEqual(value, expected, accuracy: 0.001)
        }
    }

    /// A buffer with no frames is nothing to write.
    func testAnEmptyBufferIsNothing() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8_000, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16))
        buffer.frameLength = 0
        XCTAssertNil(RecordingTakeWriter.mono(buffer))
    }

    /// A second start while a take is under way is refused, and the take
    /// goes on.
    func testASecondStartIsRefused() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        try await backend.start(deviceID: "mic-1", writingTo: try takeURL()) { _ in }

        do {
            try await backend.start(deviceID: "mic-1", writingTo: try takeURL()) { _ in }
            XCTFail("a second take started over the first")
        } catch let error as RecordingCaptureError {
            XCTAssertEqual(error, .setupFailed("a recording is already under way"))
        }
        let runs = await source.runs
        XCTAssertEqual(runs.count, 1)
        try await backend.stop()
    }

    /// A microphone that is not there fails the start as the Mac's backend
    /// does, lets go of the audio session, and leaves no file.
    func testAMissingMicrophoneFailsTheStart() async throws {
        let source = FakeRecordingAudioSource()
        await source.lose(["mic-1"])
        let backend = makeBackend(source)
        let url = try takeURL()

        do {
            try await backend.start(deviceID: "mic-1", writingTo: url) { _ in }
            XCTFail("recording started from a microphone that is not there")
        } catch let error as RecordingCaptureError {
            XCTAssertEqual(error, .deviceUnavailable)
        }
        let closes = await source.closes
        XCTAssertEqual(closes, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let idle = await backend.snapshot()
        XCTAssertEqual(idle, RecordingCaptureSnapshot(recordedDuration: 0, levels: nil))
    }

    // MARK: - Levels

    /// The levels are the audio's own: a full-scale tone of half amplitude
    /// peaks 6 dB below full scale and averages 3 dB below that, and silence
    /// reads as digital silence, which the Record screen warns of.
    func testTheLevelsAreMeasuredFromTheAudio() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        try await backend.start(deviceID: "mic-1", writingTo: try takeURL()) { _ in }
        let before = await backend.snapshot()
        XCTAssertNil(before.levels, "no level before any audio")

        try await source.send(seconds: 0.5, amplitude: 0.5)
        let loud = await backend.snapshot()
        let levels = try XCTUnwrap(loud.levels)
        XCTAssertEqual(levels.peak, -6.02, accuracy: 0.2)
        XCTAssertEqual(levels.average, -9.03, accuracy: 0.3)
        XCTAssertEqual(RecordingWording.loudness(peak: levels.peak), .good)

        // The peak is held for a second, then follows the audio down.
        try await source.send(seconds: 2, amplitude: 0)
        let silent = await backend.snapshot()
        let silence = try XCTUnwrap(silent.levels)
        XCTAssertEqual(silence.average, RecordingTakeWriter.silence)
        XCTAssertEqual(silence.peak, RecordingTakeWriter.silence)
        XCTAssertTrue(RecordingWording.isDigitalSilence(peak: silence.peak))
        try await backend.stop()
    }

    /// A short peak is still read a moment later: it is held for a second.
    func testAPeakIsHeldForAMoment() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        try await backend.start(deviceID: "mic-1", writingTo: try takeURL()) { _ in }

        try await source.send(seconds: 0.1, amplitude: 1)
        try await source.send(seconds: 0.5, amplitude: 0.01)
        let snapshot = await backend.snapshot()
        let levels = try XCTUnwrap(snapshot.levels)
        XCTAssertEqual(levels.peak, 0, accuracy: 0.2, "the loud moment is still shown")
        XCTAssertLessThan(levels.average, -40, "the average follows the quiet audio")
        try await backend.stop()
    }

    // MARK: - Pause and Resume

    /// Pause stops listening to the microphone, keeping the audio session:
    /// nothing more is written or measured, and no level is shown. Resume
    /// starts the microphone again and goes on into the same file.
    func testPauseStopsListeningAndResumeGoesOnInTheSameFile() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        let url = try takeURL()
        try await backend.start(deviceID: "mic-1", writingTo: url) { _ in }
        try await source.send(seconds: 1)

        await backend.pause()
        let halts = await source.halts
        XCTAssertEqual(halts, 1)
        let closes = await source.closes
        XCTAssertEqual(closes, 0, "the audio session was let go at Pause")
        let listening = await source.isRunning
        XCTAssertFalse(listening, "the microphone was still heard while paused")
        try await source.send(seconds: 5, amplitude: 0.9)
        let paused = await backend.snapshot()
        XCTAssertEqual(paused.recordedDuration, 1, accuracy: 0.001, "a paused take grew")
        XCTAssertNil(paused.levels, "a paused take showed a level")

        try await backend.resume()
        try await source.send(seconds: 2)
        let resumed = await backend.snapshot()
        XCTAssertEqual(resumed.recordedDuration, 3, accuracy: 0.001)
        XCTAssertNotNil(resumed.levels)
        try await backend.stop()

        let runs = await source.runs
        XCTAssertEqual(runs, ["mic-1", "mic-1"])
        XCTAssertEqual(RecordingTakeFiles.duration(of: url) ?? 0, 3, accuracy: 0.001)
    }

    /// Waits, for five seconds at most, until `source` holds a run.
    private func waitForAHeldRun(_ source: FakeRecordingAudioSource) async -> Bool {
        for _ in 0..<500 {
            if await source.isHoldingARun { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// A Pause that comes while a Resume is still starting capture wins: the
    /// capture that then starts is stopped, so nothing is heard or written
    /// under a take that counts as paused.
    func testAPauseDuringAResumeLeavesNothingListening() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        let url = try takeURL()
        try await backend.start(deviceID: "mic-1", writingTo: url) { _ in }
        try await source.send(seconds: 1)
        // The system stops capture, as a change of hardware does, and
        // starting it again takes a moment.
        await source.stopOnItsOwn()
        await source.holdRuns()
        let resume = Task { try await backend.resume() }
        let isHeld = await waitForAHeldRun(source)
        XCTAssertTrue(isHeld, "the resume never began to start capture")

        await backend.pause()
        await source.releaseRun()
        try await resume.value

        let listening = await source.isRunning
        XCTAssertFalse(listening, "the microphone was heard under a paused take")
        try await source.send(seconds: 5)
        let paused = await backend.snapshot()
        XCTAssertEqual(paused.recordedDuration, 1, accuracy: 0.001, "a paused take grew")

        // The next Resume goes on in the same file.
        try await backend.resume()
        try await source.send(seconds: 1)
        try await backend.stop()
        XCTAssertEqual(RecordingTakeFiles.duration(of: url) ?? 0, 2, accuracy: 0.001)
    }

    /// A Stop that comes while a Resume is still starting capture wins too:
    /// the capture that then starts is closed, so the microphone is let go
    /// after the take has ended, and the take keeps what it held.
    func testAStopDuringAResumeLetsTheMicrophoneGo() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        let url = try takeURL()
        try await backend.start(deviceID: "mic-1", writingTo: url) { _ in }
        try await source.send(seconds: 1)
        await backend.pause()
        await source.holdRuns()
        let resume = Task { try await backend.resume() }
        let isHeld = await waitForAHeldRun(source)
        XCTAssertTrue(isHeld, "the resume never began to start capture")

        try await backend.stop()
        let closesAtStop = await source.closes
        await source.releaseRun()
        try await resume.value

        let listening = await source.isRunning
        XCTAssertFalse(listening, "the microphone stayed open after Stop")
        let closes = await source.closes
        XCTAssertEqual(closes, closesAtStop + 1, "the capture started after Stop was not closed")
        XCTAssertEqual(RecordingTakeFiles.duration(of: url) ?? 0, 1, accuracy: 0.001)
    }

    /// A buffer the microphone had filled just as the take was paused is
    /// neither written nor measured.
    func testABufferThatArrivesWhilePausedIsDropped() throws {
        let writer = RecordingTakeWriter(minimumFreeSpace: 0, freeSpace: { _ in nil }, events: { _ in })
        try writer.open(try takeURL(), sampleRate: 8_000)
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8_000, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 800))
        buffer.frameLength = 800
        let samples = try XCTUnwrap(buffer.floatChannelData)
        for index in 0..<800 {
            samples[0][index] = 0.5
        }

        writer.write(buffer)
        XCTAssertEqual(writer.snapshot.recordedDuration, 0.1, accuracy: 0.001)
        writer.setPaused(true)
        writer.write(buffer)
        XCTAssertEqual(writer.snapshot.recordedDuration, 0.1, accuracy: 0.001)
        XCTAssertNil(writer.snapshot.levels)
        writer.setPaused(false)
        writer.write(buffer)
        XCTAssertEqual(writer.snapshot.recordedDuration, 0.2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(writer.snapshot.levels).peak, -6.02, accuracy: 0.1)
        try writer.finish()
    }

    /// The backend captures while a take runs from a source that delivers:
    /// not before the take, not while paused, not once the system stopped
    /// the source, as a reset of the media services does, and again after
    /// Resume has started it.
    func testIsCapturingFollowsTheTakeAndTheSource() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        let before = await backend.isCapturing
        XCTAssertFalse(before, "capturing with no take")

        try await backend.start(deviceID: "mic-1", writingTo: try takeURL()) { _ in }
        let started = await backend.isCapturing
        XCTAssertTrue(started)
        await backend.pause()
        let paused = await backend.isCapturing
        XCTAssertFalse(paused, "capturing while paused")
        try await backend.resume()
        await source.stopOnItsOwn()
        let stopped = await backend.isCapturing
        XCTAssertFalse(stopped, "a source the system stopped still counts as capturing")
        try await backend.resume()
        let resumed = await backend.isCapturing
        XCTAssertTrue(resumed)

        try await backend.stop()
        let ended = await backend.isCapturing
        XCTAssertFalse(ended, "capturing after the take ended")
    }

    /// A source the system stopped, as a call stops it, is started again at
    /// Resume, on the take's own microphone, and the take goes on.
    func testResumeStartsAStoppedSourceAgain() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        let url = try takeURL()
        try await backend.start(deviceID: "mic-1", writingTo: url) { _ in }
        try await source.send(seconds: 1)
        await backend.pause()
        await source.stopOnItsOwn()

        try await backend.resume()
        try await source.send(seconds: 1)
        try await backend.stop()

        let runs = await source.runs
        XCTAssertEqual(runs, ["mic-1", "mic-1"])
        XCTAssertEqual(RecordingTakeFiles.duration(of: url) ?? 0, 2, accuracy: 0.001)
    }

    /// When the take's microphone has gone, Resume goes on with whichever
    /// the system gives, from then to the take's end.
    func testResumeGoesOnWithAnotherMicrophoneWhenTheFirstHasGone() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        let url = try takeURL()
        try await backend.start(deviceID: "airpods", writingTo: url) { _ in }
        try await source.send(seconds: 1)
        await backend.pause()
        await source.stopOnItsOwn()
        await source.lose(["airpods"])

        try await backend.resume()
        try await source.send(seconds: 1)
        // A second stop and start asks for the system's choice at once.
        await backend.pause()
        await source.stopOnItsOwn()
        try await backend.resume()
        try await backend.stop()

        let runs = await source.runs
        XCTAssertEqual(runs, ["airpods", "airpods", nil, nil])
        XCTAssertEqual(RecordingTakeFiles.duration(of: url) ?? 0, 2, accuracy: 0.001)
    }

    /// While capture cannot start again, as during a call, Resume throws and
    /// the take stays paused with what it holds; a later Resume goes on.
    func testAResumeThatCannotStartLeavesTheTakePaused() async throws {
        let source = FakeRecordingAudioSource()
        let backend = makeBackend(source)
        let url = try takeURL()
        try await backend.start(deviceID: "mic-1", writingTo: url) { _ in }
        try await source.send(seconds: 1)
        await backend.pause()
        await source.stopOnItsOwn()
        await source.failRuns(with: RecordingCaptureError.didNotStart("the session is interrupted"))

        do {
            try await backend.resume()
            XCTFail("capture resumed during a call")
        } catch let error as RecordingCaptureError {
            XCTAssertEqual(error, .didNotStart("the session is interrupted"))
        }
        let held = await backend.snapshot()
        XCTAssertEqual(held.recordedDuration, 1, accuracy: 0.001)

        await source.failRuns(with: nil)
        try await backend.resume()
        try await source.send(seconds: 1)
        try await backend.stop()
        XCTAssertEqual(RecordingTakeFiles.duration(of: url) ?? 0, 2, accuracy: 0.001)
    }

    /// Audio at another sample rate, as another microphone delivers
    /// mid-take, is converted to the file's rate: the take keeps one rate,
    /// and its length is the time recorded.
    func testAudioAtAnotherSampleRateIsConvertedToTheFiles() async throws {
        let source = FakeRecordingAudioSource(sampleRate: 8_000)
        let backend = makeBackend(source)
        let url = try takeURL()
        try await backend.start(deviceID: "mic-1", writingTo: url) { _ in }
        try await source.send(seconds: 1)
        await backend.pause()
        await source.stopOnItsOwn()
        await source.changeSampleRate(to: 16_000)

        try await backend.resume()
        try await source.send(seconds: 1, amplitude: 0.5)
        let snapshot = await backend.snapshot()
        try await backend.stop()

        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.sampleRate, 8_000)
        // The converter keeps a few frames back for the audio that follows.
        XCTAssertEqual(snapshot.recordedDuration, 2, accuracy: 0.05)
        XCTAssertEqual(Double(file.length) / 8_000, 2, accuracy: 0.05)
        let second = try samples(of: url).dropFirst(9_000)
        XCTAssertEqual(second.map(abs).max() ?? 0, 0.5, accuracy: 0.05, "the converted audio keeps its level")
    }

    // MARK: - A Full Disk

    /// A disk nearly full ends the writing rather than fill it: the event
    /// is reported once, nothing more is written, and Stop finishes the file
    /// with what it holds, without an error.
    func testANearlyFullDiskEndsTheTakeAndKeepsIt() async throws {
        let source = FakeRecordingAudioSource()
        let space = FakeDiskSpace(5_000)
        let backend = makeBackend(source, space: space, minimum: 1_000)
        let events = CaptureEventLog()
        let url = try takeURL()
        try await backend.start(deviceID: "mic-1", writingTo: url) { events.note($0) }
        try await source.send(seconds: 1)
        XCTAssertEqual(events.all, [])

        space.set(999)
        try await source.send(seconds: 3)

        XCTAssertEqual(events.all, [.diskFull], "reported once")
        let snapshot = await backend.snapshot()
        // The space is read every ten buffers, about once a second.
        XCTAssertLessThan(snapshot.recordedDuration, 2.05)
        try await backend.stop()
        let kept = try XCTUnwrap(RecordingTakeFiles.duration(of: url))
        XCTAssertEqual(kept, snapshot.recordedDuration, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(kept, 1)
    }

    /// A disk that cannot say how much is free stops nothing.
    func testAnUnreadableFreeSpaceStopsNothing() async throws {
        let source = FakeRecordingAudioSource()
        let events = CaptureEventLog()
        let backend = makeBackend(source, space: FakeDiskSpace(nil))
        let url = try takeURL()
        try await backend.start(deviceID: "mic-1", writingTo: url) { events.note($0) }
        try await source.send(seconds: 3)
        try await backend.stop()
        XCTAssertEqual(events.all, [])
        XCTAssertEqual(RecordingTakeFiles.duration(of: url) ?? 0, 3, accuracy: 0.001)
    }

    /// Which errors of a write mean a full disk.
    func testWhichErrorsMeanAFullDisk() {
        XCTAssertTrue(RecordingTakeWriter.isDiskFull(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))))
        XCTAssertTrue(RecordingTakeWriter.isDiskFull(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)))
        XCTAssertTrue(RecordingTakeWriter.isDiskFull(NSError(domain: NSOSStatusErrorDomain, code: -34)))
        XCTAssertFalse(RecordingTakeWriter.isDiskFull(NSError(domain: NSOSStatusErrorDomain, code: -50)))
        XCTAssertFalse(RecordingTakeWriter.isDiskFull(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))))
    }

    // MARK: - With the Recorder

    /// The recorder runs a whole take through this backend: start, pause,
    /// a resume that restarts a stopped source, a marker, and stop, ending
    /// with the take measured from its file.
    @MainActor
    func testTheRecorderRecordsATakeThroughTheBackend() async throws {
        let source = FakeRecordingAudioSource()
        let folder = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let service = RecordingService(
            backend: makeBackend(source),
            permission: FakeMicrophonePermission(.authorized).permission,
            takesFolder: folder,
            pollInterval: nil
        )

        await service.start(from: TestMicrophones.builtIn)
        XCTAssertEqual(service.state, .recording)
        try await source.send(seconds: 1)
        let marker = await service.addMarker()
        XCTAssertEqual(marker?.number, 1)
        XCTAssertEqual(marker?.time ?? 0, 1, accuracy: 0.001)
        await service.pause()
        await source.stopOnItsOwn()
        let resumed = await service.resume()
        XCTAssertTrue(resumed)
        try await source.send(seconds: 2)
        await service.stop()

        guard case .finished(let take) = service.state else {
            return XCTFail("the take did not finish: \(service.state)")
        }
        XCTAssertEqual(take.duration, 3, accuracy: 0.001)
        XCTAssertEqual(take.markers.count, 1)
        XCTAssertEqual(take.deviceName, TestMicrophones.builtIn.name)
        let runs = await source.runs
        XCTAssertEqual(runs, [TestMicrophones.builtIn.id, TestMicrophones.builtIn.id])
    }
}
