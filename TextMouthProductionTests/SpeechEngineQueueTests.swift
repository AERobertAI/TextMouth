import AVFoundation
import os
import XCTest
@testable import TextMouth

/// The speech engine's calls into the audio hardware run on a serial queue
/// of its own, never on the main thread (B48). The main thread hands each
/// call over and returns at once; the calls keep their order there; and a
/// call that never returns, as a start into macOS's stuck audio output did
/// on December 3, 2026, is noticed once its limit passes, and the engine is
/// let go of.
///
/// The hardware is a stand-in (`StandInSpeechEngineHardware`): AVFAudio's
/// own engine, but for a start that, where a test says so, waits as one
/// into a stuck output does, and then fails rather than start. Nothing is
/// heard: an engine that starts plays silence at volume 0, and every test
/// lets its stand-in's start return and waits for the engine's queue before
/// it ends, so no call of one test runs, or logs, during another.
@MainActor
final class SpeechEngineQueueTests: XCTestCase {

    /// The longest a call on the main thread may take here, in seconds: far
    /// above what handing a call over takes, and far below a stuck start,
    /// which waits until the test lets it go.
    private static let answerLimit: TimeInterval = 0.5

    // MARK: - The Main Thread Never Waits

    /// While the engine's start waits on hardware that does not answer,
    /// every call the main thread makes of the engine returns at once, and
    /// the main queue goes on turning: Pause, Play, a seek, the speed, the
    /// volume, the place, and Stop. They wait on the engine's queue instead,
    /// behind the start, which is still under way once they have returned.
    func testEveryCallReturnsAtOnceWhileTheHardwareIsStuck() {
        let hardware = StandInSpeechEngineHardware(start: .stuck)
        // A limit this test never reaches: the start stays under way.
        let engine = AudioEngineService(hardware: hardware, stuckLimit: 60)
        defer { letGo(of: hardware, and: engine) }
        engine.setVolume(0)
        engine._installRenderedAudioForTesting(lasting: 1)

        engine.play()
        XCTAssertTrue(eventually(within: 5) { hardware.calls.contains("start") }, "the play never reached the hardware's start")
        let taken = [
            secondsTaken { engine.pause() },
            secondsTaken { _ = engine.resume() },
            secondsTaken { engine.seek(toCharOffset: 0) },
            secondsTaken { engine.setSpeed(wpm: 300) },
            secondsTaken { engine.setVolume(0) },
            secondsTaken { _ = engine.currentCharOffset() },
            secondsTaken { waitForMainQueueTurn() },
            secondsTaken { engine.stop() },
        ]

        XCTAssertLessThan(taken.max() ?? 0, Self.answerLimit, "a call waited for the hardware: \(taken)")
        XCTAssertFalse(hardware.calls.contains("start returned"), "the start returned before the calls were made")
        XCTAssertFalse(engine.isPlaying)
        XCTAssertFalse(engine.isLetGo, "the start was taken for stuck before its limit")
    }

    // MARK: - The Order of Calls

    /// A sleep fade's end stops the engine before its volume is restored,
    /// and the hardware is given them in that order, so no sound left in
    /// the output is heard at full volume.
    func testAFadesStopReachesTheHardwareBeforeTheVolumeIsRestored() {
        let hardware = StandInSpeechEngineHardware()
        let engine = AudioEngineService(hardware: hardware)
        defer { letGo(of: hardware, and: engine) }
        engine.setVolume(0)
        engine._installRenderedAudioForTesting(lasting: 1)
        engine.play()
        settle(engine)
        XCTAssertTrue(engine.isPlaying, "the engine could not start")
        hardware.forgetCalls()

        _ = engine.stopAfterFadePreservingPosition()
        engine.restoreVolume()
        settle(engine)

        XCTAssertEqual(hardware.calls, ["stop", "volume 1.0"])
        XCTAssertFalse(engine.isPlaying)
    }

    // MARK: - A Call That Never Returns

    /// A start that never returns is noticed once its limit passes: the
    /// owner is told once, of the play and how long it waited; one
    /// `AUDIO_ENGINE_STUCK` line says so; and the engine shows itself
    /// stopped. It is let go of: the call waiting behind the start is
    /// skipped and a later one is dropped, so neither reaches the hardware,
    /// even once the start returns, which one line records; a later play
    /// tells its caller it did not start, and a resume is refused.
    func testAStartThatNeverReturnsIsNoticedOnceAndTheEngineIsLetGoOf() {
        let hardware = StandInSpeechEngineHardware(start: .stuck)
        let engine = AudioEngineService(hardware: hardware, stuckLimit: StandInSpeechEngineHardware.testStuckLimit)
        defer { letGo(of: hardware, and: engine) }
        engine.setVolume(0)
        engine._installRenderedAudioForTesting(lasting: 1)
        var stuck: [StuckSpeechEngineCall] = []
        engine.onOutputStuck = { stuck.append($0) }

        let lines = logLines(in: .speechTransitions) {
            engine.play()
            // Waits behind the start.
            engine.setVolume(0.25)
            XCTAssertTrue(eventually(within: 5) { !stuck.isEmpty }, "the start that never returned was not noticed")
            // Handed over once the engine was let go of.
            engine.setVolume(0.5)
            letGo(of: hardware, and: engine)
            // As long again, and nothing more is noticed.
            spinMainRunLoop(for: StandInSpeechEngineHardware.testStuckLimit * 2)
        }

        XCTAssertEqual(stuck.map(\.name), ["a play"])
        XCTAssertGreaterThanOrEqual(stuck.first?.seconds ?? 0, StandInSpeechEngineHardware.testStuckLimit)
        XCTAssertTrue(engine.isLetGo)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertFalse(engine.isPaused)
        XCTAssertEqual(hardware.calls.last, "start returned", "a call reached the hardware after the engine was let go of")
        XCTAssertFalse(hardware.calls.contains { $0 == "volume 0.25" || $0 == "volume 0.5" }, "\(hardware.calls)")
        XCTAssertEqual(
            lines.filter { Self.matches($0, #"AUDIO_ENGINE_STUCK: a play did not return in \d+\.\d s; the engine was let go of$"#) }.count,
            1,
            "\(lines)"
        )
        XCTAssertEqual(
            lines.filter { Self.matches($0, #"AUDIO_ENGINE_START_ENDED: for a play after \d+ ms, once the engine was let go of$"#) }.count,
            1,
            "\(lines)"
        )

        var notStarted = 0
        engine.play { notStarted += 1 }
        waitForMainQueueTurn()
        XCTAssertEqual(notStarted, 1, "a play of the engine let go of did not tell its caller")
        XCTAssertFalse(engine.isPlaying)
        XCTAssertFalse(engine.resume(), "the engine let go of took a resume")
    }

    // MARK: - Helpers

    /// Whether `line` holds a match of the regular expression `pattern`.
    private static func matches(_ line: String, _ pattern: String) -> Bool {
        line.range(of: pattern, options: .regularExpression) != nil
    }
}

// MARK: - The Stand-In Hardware

/// Hardware for the speech engine in hosted tests: AVFAudio's own engine,
/// player node, and time-pitch unit (`AVSpeechEngineHardware`), with each
/// call recorded as the engine's queue makes it, and a start of the test's
/// choosing (`Start`). The calls are recorded in order, by name: "build",
/// "connect", "start", "start returned" (as a stuck start returns), "stop",
/// "pause", and "volume 0.5" for each volume given.
///
/// Every stored property is a `let` and Sendable: what changes is kept
/// under a lock.
final class StandInSpeechEngineHardware: SpeechEngineHardware {
    /// What a start does.
    enum Start: Sendable {
        /// The real engine starts, as in the app; the tests play silence
        /// through it, at volume 0.
        case real
        /// The start waits, as one into macOS's stuck audio output did in
        /// B48, until `release()`, at most `longestStuckStart`, and then
        /// fails without starting anything.
        case stuck
    }

    /// The stuck limit the tests give an engine whose start is stuck, in
    /// seconds: long enough for a play's own work before its start, which
    /// takes milliseconds, and short, so that the tests wait little.
    static let testStuckLimit: TimeInterval = 0.25

    /// The longest a stuck start waits when nothing releases it, in
    /// seconds, so that even a test that fails before its release never
    /// leaves the engine's queue waiting for long.
    static let longestStuckStart: TimeInterval = 10

    /// The hardware every call but a stuck start goes to.
    private let real = AVSpeechEngineHardware()
    /// What a start does.
    private let startBehavior: Start
    /// The calls made so far, oldest first.
    private let recorded = OSAllocatedUnfairLock<[String]>(initialState: [])
    /// Whether `release()` has let stuck starts return.
    private let isReleased = OSAllocatedUnfairLock(initialState: false)
    /// What a stuck start waits on.
    private let startGate = DispatchSemaphore(value: 0)

    /// - Parameter start: What a start does. A stuck start's hardware is
    ///   built as it is made, on the test's thread, so the engine's queue has
    ///   nothing slow to do before the start: a first build with the audio
    ///   system cold takes seconds (PERF08), which the short stuck limit of
    ///   these tests would take for a stuck call.
    init(start: Start = .real) {
        startBehavior = start
        if start == .stuck {
            try? real.buildGraph(onConfigurationChange: {})
        }
    }

    /// The calls made so far, oldest first.
    var calls: [String] {
        recorded.withLock { $0 }
    }

    /// Forgets the calls made so far, so that a test sees only those after.
    func forgetCalls() {
        recorded.withLock { $0.removeAll() }
    }

    /// Lets a stuck start return, now or as soon as it is made; a later
    /// start fails at once.
    func release() {
        let wasReleased = isReleased.withLock { released in
            defer { released = true }
            return released
        }
        if !wasReleased {
            startGate.signal()
        }
    }

    /// Records `call`.
    private func record(_ call: String) {
        recorded.withLock { $0.append(call) }
    }

    // MARK: SpeechEngineHardware

    var playerNode: AVAudioPlayerNode { real.playerNode }

    var isBuilt: Bool { real.isBuilt }

    var isRunning: Bool { real.isRunning }

    func buildGraph(onConfigurationChange: @escaping @Sendable () -> Void) throws {
        record("build")
        try real.buildGraph(onConfigurationChange: onConfigurationChange)
    }

    func connect(format: AVAudioFormat) throws {
        record("connect")
        try real.connect(format: format)
    }

    func start() throws {
        record("start")
        switch startBehavior {
        case .real:
            try real.start()
        case .stuck:
            if !isReleased.withLock({ $0 }) {
                _ = startGate.wait(timeout: .now() + Self.longestStuckStart)
            }
            record("start returned")
            throw CocoaError(.featureUnsupported)
        }
    }

    func stop() {
        record("stop")
        real.stop()
    }

    func pause() throws {
        record("pause")
        try real.pause()
    }

    var outputVolume: Float {
        get { real.outputVolume }
        set {
            record("volume \(newValue)")
            real.outputVolume = newValue
        }
    }

    var rate: Float {
        get { real.rate }
        set { real.rate = newValue }
    }

    var pitch: Float {
        get { real.pitch }
        set { real.pitch = newValue }
    }
}

extension XCTestCase {
    /// Lets `hardware`'s stuck start return, if it waits, and waits for
    /// every call `engine` handed to its queue, and for their results on the
    /// main queue, so that none is left to run, or to log, during another
    /// test.
    @MainActor
    func letGo(
        of hardware: StandInSpeechEngineHardware,
        and engine: AudioEngineService,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        hardware.release()
        settle(engine, file: file, line: line)
    }

    /// How long `body` took, in seconds.
    @MainActor
    func secondsTaken(_ body: () -> Void) -> TimeInterval {
        let began = ProcessInfo.processInfo.systemUptime
        body()
        return ProcessInfo.processInfo.systemUptime - began
    }
}
