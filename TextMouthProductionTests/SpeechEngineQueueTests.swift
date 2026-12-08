import AVFoundation
import os
import XCTest
@testable import TextMouth

/// The speech engine's calls into the audio hardware run on a serial queue
/// of its own, never on the main thread (B48). The main thread hands each
/// call over and returns at once; the calls keep their order there; and a
/// call that never returns, as a start into macOS's stuck audio output did
/// on December 3, 2026, is noticed once its limit passes, the engine is let
/// go of, and speech pauses where it was, Play then speaking directly.
///
/// The hardware is a stand-in (`StandInSpeechEngineHardware`): AVFAudio's
/// own engine, but for a start that, where a test says so, waits as one
/// into a stuck output does, and then fails rather than start. Nothing is
/// heard: an engine that starts plays silence at volume 0, direct speech
/// goes to a recorder, and every test lets its stand-in's start return and
/// waits for the engine's queue before it ends, so no call of one test runs,
/// or logs, during another.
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

    /// A call that sticks in a step before it starts the player node, as a
    /// seek may in the node's stop, is let go of as a stuck start is, and
    /// once that step returns the call goes no further: the node of the
    /// engine let go of is neither reset nor started again.
    func testACallStuckBeforeItStartsThePlayerGoesNoFurtherOnceLetGo() {
        let hardware = StandInSpeechEngineHardware(start: .stuck)
        let engine = AudioEngineService(hardware: hardware, stuckLimit: StandInSpeechEngineHardware.testStuckLimit)
        let stopGate = DispatchSemaphore(value: 0)
        defer {
            stopGate.signal()
            letGo(of: hardware, and: engine)
        }
        // The play fails to start at once, before the stand-in's stuck start.
        engine._refusesToStartForTesting = true
        engine.setVolume(0)
        engine._installRenderedAudioForTesting(lasting: 1)
        var stuck: [StuckSpeechEngineCall] = []
        engine.onOutputStuck = { stuck.append($0) }
        let nodeCalls = OSAllocatedUnfairLock<[String]>(initialState: [])

        engine.play()
        // For the calls handed over after the play: the seek's. Nothing
        // reaches the real node, so nothing can sound.
        engine._playerStartForTesting { _ in nodeCalls.withLock { $0.append("start") } }
        engine._playerCommandForTesting { command, _ in
            nodeCalls.withLock { $0.append(command.rawValue) }
            if command == .stop {
                _ = stopGate.wait(timeout: .now() + StandInSpeechEngineHardware.longestStuckStart)
            }
        }
        // Still playing on the main thread, as the play's failure has not
        // come back yet, so the seek hands over a play of its own.
        engine.seek(toCharOffset: 0)
        XCTAssertTrue(eventually(within: 5) { !stuck.isEmpty }, "the seek stuck in the node's stop was not noticed")
        stopGate.signal()
        XCTAssertTrue(engine._waitForEngineQueueForTesting(), "the seek did not return once its stop did")

        XCTAssertEqual(stuck.map(\.name), ["a seek"])
        XCTAssertEqual(nodeCalls.withLock { $0 }, [PlayerNodeCommand.stop.rawValue], "the seek went on to the node of the engine let go of")
    }

    // MARK: - Each Call Timed Alone

    /// Calls handed over together are each timed from when the queue
    /// begins them: three that each take well under the limit, the last
    /// returning longer than the limit after it was handed over, are slow,
    /// not stuck, as a cold graph's build (2.5 s, PERF08) and the first
    /// play handed over with it are.
    func testCallsWaitingBehindSlowOnesAreTimedFromTheirOwnStart() {
        let queue = SpeechEngineQueue(stuckLimit: 1)
        let reports = StuckReports(watching: queue)
        for _ in 0..<3 {
            queue.hand("a slow call") { Thread.sleep(forTimeInterval: 0.4) }
        }

        XCTAssertTrue(queue.waitUntilIdle(limit: 5), "the slow calls did not return")
        // Room for a report the watch made meanwhile to reach the main queue.
        spinMainRunLoop(for: 0.2)

        XCTAssertEqual(reports.calls, [], "a call that waited behind slow ones was taken for stuck")
        XCTAssertFalse(queue.isLetGo)
    }

    /// A call that waits behind a slow one and then never returns is
    /// reported once it has been under way for the limit, not once the
    /// limit has passed since it was handed over, and the report counts
    /// only the time it was under way.
    func testAStuckCallIsTimedFromWhenTheQueueBeganIt() {
        let queue = SpeechEngineQueue(stuckLimit: 1)
        let reports = StuckReports(watching: queue)
        let gate = DispatchSemaphore(value: 0)
        defer {
            gate.signal()
            XCTAssertTrue(queue.waitUntilIdle(limit: 5), "the call held up did not return once let go")
        }
        let handedOver = ProcessInfo.processInfo.systemUptime
        queue.hand("a slow call") { Thread.sleep(forTimeInterval: 0.6) }
        queue.hand("a call that never returns") { _ = gate.wait(timeout: .now() + 10) }

        XCTAssertTrue(eventually(within: 5) { !reports.calls.isEmpty }, "the call that never returned was not noticed")

        XCTAssertEqual(reports.calls.map(\.name), ["a call that never returns"])
        let report = reports.all.first
        let sinceHandOver = (report?.at ?? handedOver) - handedOver
        // Begun 0.6 s after its hand-over, behind the slow call.
        XCTAssertGreaterThanOrEqual(sinceHandOver, 1.5, "the call was taken for stuck before it had been under way for the limit")
        XCTAssertGreaterThanOrEqual(sinceHandOver - (report?.call.seconds ?? 0), 0.5, "the report counted the wait behind the slow call")
        XCTAssertTrue(queue.isLetGo)
    }

    // MARK: - Speech on a Stuck Engine

    /// Speech that moved onto rendered audio whose engine's start never
    /// returns pauses once the limit passes, near where the seek landed, the
    /// cursor there, and says so once; it lets go of the engine, and one
    /// line records the pause by its offset. Play speaks on from that place
    /// directly, and makes no engine, whose start would wait on the stuck
    /// output again.
    func testSpeechOnAStuckEnginePausesWhereItWasAndPlaySpeaksDirectly() throws {
        let speech = SpeechService(userDefaults: makeSandboxedPreferences("engine-stuck"))
        defer { speech.stop() }
        var handedOver: [AVSpeechUtterance] = []
        speech._directUtteranceRecorderForTesting = { handedOver.append($0) }
        let hardware = StandInSpeechEngineHardware(start: .stuck)
        speech._makeAudioEngineForTesting = {
            AudioEngineService(hardware: hardware, stuckLimit: StandInSpeechEngineHardware.testStuckLimit)
        }
        speech.speak(Self.longText)
        let engine = installSilentRenderedAudio(of: Self.longText, in: speech)
        defer { letGo(of: hardware, and: engine) }
        let first = try XCTUnwrap(handedOver.first, "nothing was spoken")
        speech.speechSynthesizer(AVSpeechSynthesizer(), didStart: first)
        handleQueuedCallbacks()
        let target = 300

        speech.seek(toCharOffset: target)
        XCTAssertFalse(speech.usingDirectMode, "the seek did not move onto rendered audio")
        var lines: [String] = []
        let announced = recordingAnnouncements {
            lines = logLines(in: .speechTransitions) {
                XCTAssertTrue(eventually(within: 5) { speech.isPaused }, "speech did not pause on the stuck engine")
            }
        }

        XCTAssertTrue(speech.isSpeaking, "speech stopped, rather than pausing")
        XCTAssertTrue(speech.usingDirectMode)
        XCTAssertFalse(speech.hasAudioEngine, "speech kept the engine it let go of")
        let cursor = try XCTUnwrap(speech.currentWordRange, "speech forgot its place")
        let place = cursor.location
        XCTAssertEqual(cursor.length, 0)
        XCTAssertLessThan(abs(place - target), Self.wordReach, "speech paused at \(place), not where the seek landed")
        XCTAssertEqual(announced.announcements.map(\.message), [SpeechService.audioOutputStuckAnnouncement])
        XCTAssertEqual(lines.filter { $0.contains("AUDIO_ENGINE_STUCK: a play did not return in ") }.count, 1, "\(lines)")
        XCTAssertEqual(
            lines.filter {
                $0.contains("SPEECH_PAUSED_AUDIO_OUTPUT_STUCK: offset=\(place) after a play did not return; Play speaks directly from there")
            }.count,
            1,
            "\(lines)"
        )

        let handedBeforePlay = handedOver.count
        XCTAssertTrue(speech.resume(), "Play did not speak")
        XCTAssertFalse(speech.isPaused)
        XCTAssertEqual(handedOver.count, handedBeforePlay + 1, "Play spoke nothing directly")
        XCTAssertEqual(
            handedOver.last?.speechString,
            DirectSpeechChunk.starting(at: place, in: Self.longText, maximumLength: SpeechService.directModeFirstChunkSize)
                .words(of: Self.longText)
        )
        XCTAssertFalse(speech.hasAudioEngine, "Play made an engine, whose start would wait on the stuck output again")
    }

    /// Speech stopped while its engine's start is stuck stays stopped once
    /// the limit passes: the engine is let go of all the same, which one line
    /// records, but nothing pauses and nothing is announced, since nothing
    /// was playing by then.
    func testSpeechStoppedWhileItsEngineIsStuckStaysStoppedAndSaysNothing() throws {
        let speech = SpeechService(userDefaults: makeSandboxedPreferences("engine-stuck-stopped"))
        defer { speech.stop() }
        var handedOver: [AVSpeechUtterance] = []
        speech._directUtteranceRecorderForTesting = { handedOver.append($0) }
        let hardware = StandInSpeechEngineHardware(start: .stuck)
        speech._makeAudioEngineForTesting = {
            AudioEngineService(hardware: hardware, stuckLimit: StandInSpeechEngineHardware.testStuckLimit)
        }
        speech.speak(Self.longText)
        let engine = installSilentRenderedAudio(of: Self.longText, in: speech)
        defer { letGo(of: hardware, and: engine) }
        let first = try XCTUnwrap(handedOver.first, "nothing was spoken")
        speech.speechSynthesizer(AVSpeechSynthesizer(), didStart: first)
        handleQueuedCallbacks()
        speech.seek(toCharOffset: 300)
        XCTAssertFalse(speech.usingDirectMode, "the seek did not move onto rendered audio")

        speech.stop()
        var lines: [String] = []
        let announced = recordingAnnouncements {
            lines = logLines(in: .speechTransitions) {
                XCTAssertTrue(eventually(within: 5) { !speech.hasAudioEngine }, "speech kept the engine whose start stuck")
            }
        }

        XCTAssertFalse(speech.isSpeaking, "speech started again")
        XCTAssertFalse(speech.isPaused, "speech paused, though it was stopped")
        XCTAssertEqual(announced.announcements.map(\.message), [], "a stopped book announced the stuck output")
        XCTAssertEqual(
            lines.filter { $0.contains("ENGINE_LET_GO: a play did not return; speech was off the engine and is left as it was") }.count,
            1,
            "\(lines)"
        )
        XCTAssertFalse(lines.contains { $0.contains("SPEECH_PAUSED_AUDIO_OUTPUT_STUCK") }, "\(lines)")
    }

    // MARK: - Helpers

    /// A text longer than speech ever renders, so speech stays direct until
    /// a test gives its engine audio.
    private static let longText: String = {
        var prose = BenchmarkProse(seed: 48)
        return prose.text(utf16Length: SpeechRenderCoordinator.maximumTextLength + 20_000)
    }()

    /// How far from a seek's offset, in UTF-16 units, the place speech keeps
    /// may be: the engine's estimate of the place lies within the word the
    /// seek landed in, and the cursor goes to that word's start.
    private static let wordReach = 40

    /// Whether `line` holds a match of the regular expression `pattern`.
    private static func matches(_ line: String, _ pattern: String) -> Bool {
        line.range(of: pattern, options: .regularExpression) != nil
    }
}

// MARK: - Reports of a Stuck Call

/// The stuck calls a `SpeechEngineQueue` reported (`whenStuck(_:)`), each
/// with when its report reached the main queue, in seconds of system
/// uptime. Every stored property is a `let` and Sendable.
private final class StuckReports: Sendable {
    /// The reports so far, oldest first.
    private let reports = OSAllocatedUnfairLock<[(call: StuckSpeechEngineCall, at: TimeInterval)]>(initialState: [])

    /// Records every stuck call `queue` reports from now on.
    init(watching queue: SpeechEngineQueue) {
        let reports = self.reports
        queue.whenStuck { call in
            reports.withLock { $0.append((call, ProcessInfo.processInfo.systemUptime)) }
        }
    }

    /// The reports so far, oldest first.
    var all: [(call: StuckSpeechEngineCall, at: TimeInterval)] {
        reports.withLock { $0 }
    }

    /// The calls reported so far, oldest first.
    var calls: [StuckSpeechEngineCall] {
        all.map(\.call)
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
