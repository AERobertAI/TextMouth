import AVFoundation
import os
import XCTest
@testable import TextMouth

/// B53: speech stopped before its utterance started must not be heard.
///
/// On December 7, 2026, `LogContentPolicyTests` gave a real `SpeechService` a long text and called `stop()`
/// before the main run loop turned, and the user's Mac read the text aloud until its test host was ended:
/// `stopSpeaking(at: .immediate)` reached the system synthesizer before it had started the utterance, and the
/// synthesizer started it all the same. The probes measured it in train 1207-0325: a stop or a pause sent
/// before the synthesizer reports itself speaking returns false and does nothing, and the synthesizer starts
/// the utterance 4 to 11 ms later and speaks it to its end; sent once it reports itself speaking, the stop
/// returns true and holds.
///
/// Every test here hands a real synthesizer an utterance to speak, so a failure is heard. They run on GitHub's
/// runners only (`TestMachine.skipUnlessGitHubRunner`), never on the user's Mac.
///
/// - The probes measure the system synthesizer alone, with no TextMouth code between: a stop sent in the turn of
///   the speak, a few milliseconds later in that turn, a turn later, and after the start, on a fresh synthesizer
///   and on one that has spoken already; a stop followed by a second text in the same turn; and a pause sent in
///   the turn of the speak. Each prints its timeline to the run's log, every line beginning `SPEECHSTOP`, with
///   the thread each callback came on, and asserts nothing about what the synthesizer does, which is Apple's.
///   What they found is settled (Issues/B53.md) and none can fail, so no suite spends the 48 seconds they take:
///   they run only on request, as after a new macOS changes how speech stops. The request, sent by hand
///   (`github_run.run_remotely`), says `"classes": ["SpeechStopSameTurnProbeTests"]` and
///   `"speech_stop_probes": true`, which `run-on-runner.py` hands to the test host as
///   `TEXTMOUTH_SPEECH_STOP_PROBES`.
/// - The regression tests hold the speech service to its contract: whatever it handed the synthesizer before a
///   `stop()` is not heard once the main run loop turns, a text started again in the same turn is the one heard,
///   and speech paused in the turn it began is not heard until Play. Each prints its timeline too.
final class SpeechStopSameTurnProbeTests: XCTestCase {

    /// Every synthesizer, synthesizer delegate, and speech service a test here made, kept until the test process
    /// ends. In train 1207-0325 the test host crashed five times (`EXC_BAD_ACCESS` in `objc_retain`, called from
    /// TextToSpeech on the main queue), each in a probe that had let go of its synthesizer's delegate while the
    /// synthesizer still spoke: the delegate was declared after the `defer` that stops the synthesizer, and
    /// Swift ends such a local before the `defer` runs. A cancel can also come after the synthesizer says it is
    /// quiet, so nothing a synthesizer may still call back is freed.
    @MainActor private static var keptForTheProcess: [AnyObject] = []

    /// Why every test here runs on GitHub's runners only, as its skip says it.
    private static let speaksWhenItFails = "This test hands a real synthesizer speech and is heard when a stop fails"

    /// A text about as long as direct speech's first chunk (`SpeechService.directModeFirstChunkSize`), which the
    /// synthesizer takes about a minute to speak: anything heard of it after a stop is the bug, not its end.
    private static let firstChunkText = String(repeating: "Quillwort edges the salt flats beyond the ferry slip. ", count: 18)

    /// A second text, for a speak that follows a stopped one, told apart from the first by its words.
    private static let secondChunkText = String(repeating: "Tide tables hang in the harbor office. ", count: 25)

    /// B53's own text: too long to render (`SpeechRenderCoordinator.maximumTextLength`), so speech writes
    /// `RENDER_SKIP` between handing the synthesizer its first chunk and the test's stop.
    private static let unrenderedText = String(repeating: "Quillwort edges the salt flats beyond the ferry slip. ", count: 2_000)

    /// A second unrendered text, for a speech service started again in the same turn.
    private static let secondUnrenderedText = String(repeating: "Tide tables hang in the harbor office. ", count: 3_000)

    // MARK: - Probes of the System Synthesizer

    /// A stop in the very turn of the speak, on a synthesizer that has never spoken.
    @MainActor
    func testProbeAFreshSynthesizerStoppedInTheTurnOfItsSpeak() throws {
        try probe("fresh-same-turn", warm: false, at: .sameTurn)
    }

    /// A stop 20 ms after the speak, the main thread held so the turn does not end, on a synthesizer that has
    /// never spoken: the gap B53's test had, where speech wrote a trace line to a file.
    @MainActor
    func testProbeAFreshSynthesizerStoppedTwentyMillisecondsAfterItsSpeak() throws {
        try probe("fresh-same-turn-20ms", warm: false, at: .sameTurnAfter(0.02))
    }

    /// A stop in the main queue's next turn, on a synthesizer that has never spoken.
    @MainActor
    func testProbeAFreshSynthesizerStoppedOneTurnAfterItsSpeak() throws {
        try probe("fresh-next-turn", warm: false, at: .nextTurn)
    }

    /// The control: a stop once the synthesizer has reported the start, which the fix relies on to end what a
    /// lost stop let through.
    @MainActor
    func testProbeAFreshSynthesizerStoppedAfterItsStart() throws {
        try probe("fresh-after-start", warm: false, at: .afterStart)
    }

    /// A stop in the turn of the speak, then another speak in the same turn, as a book or chapter switch makes:
    /// which of the two texts does the synthesizer speak?
    @MainActor
    func testProbeAFreshSynthesizerStoppedAndGivenASecondTextInOneTurn() throws {
        try probe("fresh-same-turn-then-second", warm: false, at: .sameTurn, thenSpeakAgain: true)
    }

    /// A pause in the turn of the speak, on a synthesizer that has never spoken, then a continue 3.5 seconds on:
    /// whether a pause sent before the start is lost as a stop is.
    @MainActor
    func testProbeAFreshSynthesizerPausedInTheTurnOfItsSpeak() throws {
        try probe("fresh-pause-same-turn", warm: false, at: .sameTurn, pausing: true)
    }

    /// A stop in the turn of the speak, on a synthesizer that has spoken and finished a word first.
    @MainActor
    func testProbeAWarmSynthesizerStoppedInTheTurnOfItsSpeak() throws {
        try probe("warm-same-turn", warm: true, at: .sameTurn)
    }

    /// A stop 20 ms after the speak, in its turn, on a synthesizer that has spoken a word first.
    @MainActor
    func testProbeAWarmSynthesizerStoppedTwentyMillisecondsAfterItsSpeak() throws {
        try probe("warm-same-turn-20ms", warm: true, at: .sameTurnAfter(0.02))
    }

    /// A stop 100 ms after the speak, the run loop turning meanwhile, on a synthesizer that has spoken a word
    /// first: how long after the speak a stop can still be lost.
    @MainActor
    func testProbeAWarmSynthesizerStoppedAHundredMillisecondsAfterItsSpeak() throws {
        try probe("warm-100ms", warm: true, at: .after(0.1))
    }

    /// A stop in the turn of the speak, then another speak in the same turn, on a synthesizer that has spoken a
    /// word first: a chapter move while speech plays hands its synthesizer the new text so.
    @MainActor
    func testProbeAWarmSynthesizerStoppedAndGivenASecondTextInOneTurn() throws {
        try probe("warm-same-turn-then-second", warm: true, at: .sameTurn, thenSpeakAgain: true)
    }

    /// A pause in the turn of the speak, on a synthesizer that has spoken a word first, then a continue.
    @MainActor
    func testProbeAWarmSynthesizerPausedInTheTurnOfItsSpeak() throws {
        try probe("warm-pause-same-turn", warm: true, at: .sameTurn, pausing: true)
    }

    // MARK: - The Speech Service's Contract

    /// B53 as it happened: tracing on, a text too long to render, `speak` then `stop` before the main run loop
    /// turns. Once the run loop turns, the stopped text must not be heard.
    @MainActor
    func testSpeechStoppedInTheTurnItBeganIsNotHeard() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        try TextMouthPaths.ensureDirectoryStructure()
        setAppTracing(true)
        let speech = try makeWarmSpeech("b53-as-it-happened")
        XCTAssertGreaterThan(Self.unrenderedText.utf16.count, SpeechRenderCoordinator.maximumTextLength)

        speech.speak(Self.unrenderedText)
        speech.stop()
        let watched = watch(speech, from: Date(), name: "service-same-turn")

        assertNothingHeardAfterTheStop(watched, speech: speech)
    }

    /// `stop` 20 ms after `speak`, the main thread held so the turn does not end: the stopped text must not be
    /// heard once the run loop turns.
    @MainActor
    func testSpeechStoppedTwentyMillisecondsAfterItBeganIsNotHeard() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        let speech = try makeWarmSpeech("stop-after-20ms")

        speech.speak(Self.unrenderedText)
        Thread.sleep(forTimeInterval: 0.02)
        speech.stop()
        let watched = watch(speech, from: Date(), name: "service-same-turn-20ms")

        assertNothingHeardAfterTheStop(watched, speech: speech)
    }

    /// `stop` in the main queue's next turn, before the synthesizer has had time to start: the stopped text must
    /// not be heard.
    @MainActor
    func testSpeechStoppedOneTurnAfterItBeganIsNotHeard() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        let speech = try makeWarmSpeech("stop-next-turn")

        speech.speak(Self.unrenderedText)
        waitForMainQueueTurn()
        speech.stop()
        let watched = watch(speech, from: Date(), name: "service-next-turn")

        assertNothingHeardAfterTheStop(watched, speech: speech)
    }

    /// A text started again in the same turn, as a book switch or a chapter move does (`speak` stops what was
    /// speaking first): the new text is heard, and the first is not, even should the synthesizer start the
    /// first all the same.
    @MainActor
    func testSpeechStartedAgainInTheSameTurnSpeaksOnlyTheNewText() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        let speech = try makeWarmSpeech("start-again")

        speech.speak(Self.unrenderedText)
        let restarted = Date()
        speech.speak(Self.secondUnrenderedText)
        let watched = watch(speech, from: restarted, name: "service-start-again", upTo: 4, awaitingReplacement: true)

        let staleStart = watched.lines.last { Self.isStaleStart($0.message) }
        let accepted = watched.lines.filter { $0.message.hasPrefix("DIRECT_START_ACCEPTED") }
        XCTAssertFalse(
            accepted.isEmpty,
            "The second text never started within \(watched.milliseconds) ms; the synthesizer spoke something "
                + "else: \(watched.timeline)"
        )
        // A first text whose start came before the second speak's stop was reached by that stop, and one whose
        // start came after it is stopped then (`DIRECT_STALE_STOPPED`); either way the second text starts after it.
        // Unstopped, the first text spoke for a minute and the second never started within the watch.
        if let staleStart, let lastAccepted = accepted.last {
            XCTAssertGreaterThan(
                lastAccepted.milliseconds,
                staleStart.milliseconds,
                "The first text started after the second was accepted: \(watched.timeline)"
            )
        }

        // The second text started, so a stop now reaches it: speech is quiet at once.
        speech.stop()
        let stopped = watch(speech, from: Date(), name: "service-start-again-stop", upTo: 2)
        XCTAssertEqual(
            stopped.speakingSamples.filter { $0 > Self.quietAllowance },
            [],
            "Speech went on after a stop of the text it was speaking: \(stopped.timeline)"
        )
        quiet(speech._directSynthesizerForTesting, name: stopped.name)
    }

    /// `pause` in the turn of `speak`, as Play and Pause pressed together make: nothing is heard while speech
    /// shows itself paused, even should the synthesizer start the text all the same, and Play goes on speaking.
    @MainActor
    func testSpeechPausedInTheTurnItBeganIsNotHeardUntilPlay() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        let speech = try makeWarmSpeech("pause-same-turn")

        speech.speak(Self.unrenderedText)
        speech.pause()
        let paused = watch(speech, from: Date(), name: "service-pause-same-turn")

        let lastStart = paused.lines.last { Self.saysTheSynthesizerStarted($0.message) }?.milliseconds ?? 0
        XCTAssertEqual(
            paused.speakingSamples.filter { $0 > lastStart + Self.quietAllowance },
            [],
            "The synthesizer spoke while speech showed itself paused: \(paused.timeline)"
        )
        XCTAssertTrue(speech.isPaused, "speech no longer shows itself paused: \(paused.timeline)")

        XCTAssertTrue(speech.resume(), "Play did not go on: \(paused.timeline)")
        let resumed = watch(speech, from: Date(), name: "service-pause-same-turn-play", upTo: 3)
        XCTAssertFalse(resumed.speakingSamples.isEmpty, "Nothing was spoken after Play: \(resumed.timeline)")

        speech.stop()
        quiet(speech._directSynthesizerForTesting, name: resumed.name)
    }

    // MARK: - Watching a Speech Service

    /// How long after a start the service may take to quiet the synthesizer, in milliseconds: the start reaches
    /// the main queue, the service stops or pauses the synthesizer, and the synthesizer reports itself quiet.
    private static let quietAllowance = 1_500

    /// What a speech service's synthesizer did while the main run loop turned after a stop or a pause: when it
    /// said it was speaking and not paused, sampled every 50 ms, and the service's transition lines written
    /// meanwhile, each with the milliseconds since the stop.
    private struct WatchedSpeech {
        /// The milliseconds after the stop of each sample in which the synthesizer said it was speaking and not
        /// paused.
        var speakingSamples: [Int] = []
        /// How many samples were taken.
        var sampleCount = 0
        /// How long the watch lasted, in milliseconds.
        var milliseconds = 0
        /// The service's transition lines written after the stop, oldest first.
        var lines: [(milliseconds: Int, message: String)] = []
        /// The watch's name, which its printed lines carry.
        var name = ""

        /// Everything watched, in one line for an assertion's message.
        var timeline: String {
            let written = lines.map { "\($0.milliseconds) ms \($0.message)" }.joined(separator: " | ")
            let spoken = SpeechStopSameTurnProbeTests.describeSamples(speakingSamples, of: sampleCount)
            return "[\(name)] synthesizer speaking \(spoken); "
                + "lines: \(written)"
        }
    }

    /// Whether `message`, a transition line, says the synthesizer started an utterance speech had let go of:
    /// `DIRECT_STALE_STOPPED` when speech stopped it, `DIRECT_START_IGNORED` when it did not, as before the fix,
    /// or not yet, its start checked at the next tick ahead of live speech.
    private static func isStaleStart(_ message: String) -> Bool {
        message.hasPrefix("DIRECT_START_IGNORED") || message.hasPrefix("DIRECT_STALE_STOPPED")
    }

    /// Whether `message`, a transition line, says the synthesizer started an utterance: one speech holds
    /// (`DIRECT_START_ACCEPTED`), or one it had let go of (`isStaleStart(_:)`).
    private static func saysTheSynthesizerStarted(_ message: String) -> Bool {
        message.hasPrefix("DIRECT_START_ACCEPTED") || isStaleStart(message)
    }

    /// Turn the main run loop from `start` on, sampling whether `speech`'s synthesizer speaks every 50 ms; then
    /// print what was watched, each line beginning `SPEECHSTOP`.
    ///
    /// Keep watching for two seconds after a start, past `quietAllowance`
    /// and the playback watchdog's two ticks. When replacing speech, wait
    /// for both the old start and an accepted one before ending early.
    /// One stale utterance can log DIRECT_START_IGNORED at its start and
    /// DIRECT_STALE_STOPPED when the watchdog checks it half a second later.
    ///
    /// - Parameter seconds: How long to watch for a start that does not come.
    @MainActor
    private func watch(
        _ speech: SpeechService,
        from start: Date,
        name: String,
        upTo seconds: TimeInterval = 5,
        awaitingReplacement: Bool = false
    ) -> WatchedSpeech {
        var watched = WatchedSpeech(name: name)
        let milliseconds = { (date: Date) in Int((date.timeIntervalSince(start) * 1_000).rounded()) }
        let withoutStarts = start.addingTimeInterval(seconds)
        var deadline = withoutStarts
        let limit = start.addingTimeInterval(12)
        while Date() < deadline {
            spinMainRunLoop(for: 0.05)
            watched.sampleCount += 1
            let synthesizer = speech._directSynthesizerForTesting
            if synthesizer.isSpeaking, !synthesizer.isPaused {
                watched.speakingSamples.append(milliseconds(Date()))
            }
            let started = speech.recentTransitionLines.lines
                .filter { $0.time >= start && Self.saysTheSynthesizerStarted($0.message) }
            if let last = started.last {
                let quieted = last.time.addingTimeInterval(2)
                let bothStarted = started.contains { Self.isStaleStart($0.message) }
                    && started.contains { $0.message.hasPrefix("DIRECT_START_ACCEPTED") }
                deadline = min(limit, awaitingReplacement && !bothStarted ? max(withoutStarts, quieted) : quieted)
            }
        }
        watched.milliseconds = milliseconds(Date())
        watched.lines = speech.recentTransitionLines.lines
            .filter { $0.time >= start }
            .map { (milliseconds: milliseconds($0.time), message: $0.message) }
        print("SPEECHSTOP \(watched.timeline)")
        return watched
    }

    /// Assert that nothing was heard of what `speech` was stopped from saying: its synthesizer is quiet in every
    /// sample from `quietAllowance` after the last start the service saw (or after the stop, when it saw none)
    /// to the watch's end, and the service shows itself stopped. Then quiet the synthesizer for the tests after
    /// this one, should the assertion have failed.
    ///
    /// A start the service ignored (`DIRECT_START_IGNORED`) fails nothing by itself: one the synthesizer reported
    /// before the stop, and the main queue handled after it, was reached by the stop. Only a synthesizer that
    /// goes on speaking fails the test.
    @MainActor
    private func assertNothingHeardAfterTheStop(
        _ watched: WatchedSpeech,
        speech: SpeechService,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let lastStart = watched.lines.last { Self.saysTheSynthesizerStarted($0.message) }?.milliseconds ?? 0
        XCTAssertEqual(
            watched.speakingSamples.filter { $0 > lastStart + Self.quietAllowance },
            [],
            "The synthesizer went on speaking what speech had stopped: \(watched.timeline)",
            file: file,
            line: line
        )
        XCTAssertFalse(speech.isSpeaking, "speech shows itself speaking after its stop", file: file, line: line)
        XCTAssertFalse(speech.isPaused, "speech shows itself paused after its stop", file: file, line: line)
        quiet(speech._directSynthesizerForTesting, name: watched.name)
    }

    /// A speech service with preferences of its own, stopped when the test ends, whose voice has written a word
    /// first (`write`, which plays nothing), so the synthesizer starts the test's text in a fraction of a second
    /// rather than after a cold voice's few seconds, well inside each watch.
    @MainActor
    private func makeWarmSpeech(_ label: String) throws -> SpeechService {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        let speech = SpeechService(userDefaults: makeSandboxedPreferences("speech-stop.\(label)"))
        Self.keptForTheProcess.append(speech)
        try warmedUp(speech.currentVoice, printingAs: "SPEECHSTOP [\(label)]")
        return speech
    }

    /// Stop `synthesizer`, which has started whatever it speaks, so the stop reaches it, and wait up to 3 seconds
    /// for it to say it is quiet, printing how long that took.
    @MainActor
    private func quiet(_ synthesizer: AVSpeechSynthesizer, name: String) {
        let began = Date()
        let returned = synthesizer.stopSpeaking(at: .immediate)
        let quieted = eventually(within: 3) { !synthesizer.isSpeaking }
        let milliseconds = Int((Date().timeIntervalSince(began) * 1_000).rounded())
        print("SPEECHSTOP [\(name)] final stop returned \(returned); quiet: \(quieted) after \(milliseconds) ms")
    }

    /// `samples`, the milliseconds of each of `count` samples in which something held, in words.
    private static func describeSamples(_ samples: [Int], of count: Int) -> String {
        samples.isEmpty
            ? "in none of \(count) samples"
            : "in \(samples.count) of \(count) samples, \(samples.first ?? 0) to \(samples.last ?? 0) ms"
    }

    // MARK: - Probing the System Synthesizer

    /// When a probe stops or pauses its synthesizer, counted from the speak.
    private enum Timing {
        /// In the turn of the speak, at once.
        case sameTurn
        /// In the turn of the speak, after holding the main thread for the interval.
        case sameTurnAfter(TimeInterval)
        /// In the main queue's next turn.
        case nextTurn
        /// After the main run loop has turned for the interval.
        case after(TimeInterval)
        /// Once the synthesizer has reported the start, or after 12 seconds without one.
        case afterStart
    }

    /// Hand a synthesizer the first chunk's text, stop it as `timing` says, and watch for 3.5 seconds what it
    /// does, then stop it once more and watch it go quiet. With `pausing`, pause it instead of stopping it, and
    /// after the watch continue it and watch 1.5 seconds more; with `thenSpeakAgain`, hand it the second text
    /// right after the stop; with `warm`, it speaks a word to its end first. Prints the timeline.
    @MainActor
    private func probe(
        _ name: String,
        warm: Bool,
        at timing: Timing,
        pausing: Bool = false,
        thenSpeakAgain: Bool = false
    ) throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        guard ProcessInfo.processInfo.environment["TEXTMOUTH_SPEECH_STOP_PROBES"] != nil else {
            throw XCTSkip("The probes of the system synthesizer run only on request: its request says speech_stop_probes")
        }
        let voice = try OfflineRenderProbe.compactVoice()
        let synthesizer = AVSpeechSynthesizer()
        Self.keptForTheProcess.append(synthesizer)
        defer { quiet(synthesizer, name: name) }
        var lines: [String] = []

        if warm {
            let warmUp = SynthesizerTimeline()
            Self.keptForTheProcess.append(warmUp)
            synthesizer.delegate = warmUp
            let word = Self.utterance("Ready.", voice: voice)
            synthesizer.speak(word) // lint-ok: GitHub runner only (skipUnlessGitHubRunner above); B53's probe
            let finished = eventually(within: 10) { warmUp.hasEnded(word) }
            lines.append("warm-up word: \(finished ? "ended" : "did not end in 10 s"); \(warmUp.describe([word: "word"]))")
        }

        let timeline = SynthesizerTimeline()
        Self.keptForTheProcess.append(timeline)
        synthesizer.delegate = timeline
        let first = Self.utterance(Self.firstChunkText, voice: voice)
        let second = Self.utterance(Self.secondChunkText, voice: voice)
        var labels = [first: "first"]

        synthesizer.speak(first) // lint-ok: GitHub runner only (skipUnlessGitHubRunner above); B53's probe
        switch timing {
        case .sameTurn:
            break
        case .sameTurnAfter(let interval):
            Thread.sleep(forTimeInterval: interval)
        case .nextTurn:
            waitForMainQueueTurn()
        case .after(let interval):
            spinMainRunLoop(for: interval)
        case .afterStart:
            let started = eventually(within: 12) { timeline.hasStarted(first) }
            lines.append("waited for the start: \(started ? "started" : "no start in 12 s")")
        }
        let speakingBefore = synthesizer.isSpeaking
        let sentAt = timeline.milliseconds()
        let returned = pausing ? synthesizer.pauseSpeaking(at: .immediate) : synthesizer.stopSpeaking(at: .immediate)
        lines.append(
            "\(pausing ? "pause" : "stop") at \(sentAt) ms returned \(returned); isSpeaking before "
                + "\(speakingBefore), after \(synthesizer.isSpeaking); isPaused after \(synthesizer.isPaused)"
        )
        if thenSpeakAgain {
            labels[second] = "second"
            synthesizer.speak(second) // lint-ok: GitHub runner only (skipUnlessGitHubRunner above); B53's probe
        }

        lines.append("after the \(pausing ? "pause" : "stop"): \(sample(synthesizer, timedOn: timeline, for: 3.5))")
        if pausing {
            let continuedAt = timeline.milliseconds()
            let continued = synthesizer.continueSpeaking()
            lines.append("continue at \(continuedAt) ms returned \(continued)")
            lines.append("after the continue: \(sample(synthesizer, timedOn: timeline, for: 1.5))")
        }
        lines.append(timeline.describe(labels))
        lines.append(timeline.threads())
        for line in lines {
            print("SPEECHSTOP [\(name)] \(line)")
        }
        for event in timeline.eventLines(labels) {
            print("SPEECHSTOP [\(name)] event \(event)")
        }
    }

    /// Turn the main run loop for `seconds`, asking `synthesizer` every 50 ms whether it speaks (says it is
    /// speaking and not paused) and whether it is paused, and describe its answers, timed on `timeline`.
    @MainActor
    private func sample(_ synthesizer: AVSpeechSynthesizer, timedOn timeline: SynthesizerTimeline, for seconds: TimeInterval) -> String {
        var speaking: [Int] = []
        var paused: [Int] = []
        var count = 0
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            spinMainRunLoop(for: 0.05)
            count += 1
            if synthesizer.isPaused {
                paused.append(timeline.milliseconds())
            } else if synthesizer.isSpeaking {
                speaking.append(timeline.milliseconds())
            }
        }
        return "speaking \(Self.describeSamples(speaking, of: count)); paused \(Self.describeSamples(paused, of: count))"
    }

    /// An utterance of `text` in `voice` at the default rate, its assistive settings off, as speech makes them.
    private static func utterance(_ text: String, voice: AVSpeechSynthesisVoice) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.prefersAssistiveTechnologySettings = false
        return utterance
    }
}

// MARK: - The Probe's Ears

/// Hears every callback a synthesizer makes, on whatever thread it makes them, and keeps each with the
/// milliseconds since the timeline was made and whether it came on the main thread. `@unchecked Sendable`: the
/// delegate protocol is `Sendable`, and `events` is read and changed only under its lock.
private final class SynthesizerTimeline: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    /// One callback: when, which, for which utterance, for a word its range, and on which thread. A callback
    /// made on the main thread waits for the main run loop's turn, so its time is when that turn came, not when
    /// the synthesizer acted: the speech service's fix reads a start's time as the synthesizer's only when the
    /// callbacks come on another thread.
    struct Event {
        let milliseconds: Int
        let kind: String
        let utterance: ObjectIdentifier
        let range: NSRange?
        let onMainThread: Bool
    }

    /// When the timeline was made, in the system's uptime.
    private let began = DispatchTime.now().uptimeNanoseconds
    /// Every callback heard, oldest first.
    private let events = OSAllocatedUnfairLock(initialState: [Event]())

    /// The milliseconds since the timeline was made.
    func milliseconds() -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - began) / 1_000_000)
    }

    /// Keep one callback, with the thread it came on.
    private func record(_ kind: String, _ utterance: AVSpeechUtterance, range: NSRange? = nil) {
        let event = Event(
            milliseconds: milliseconds(),
            kind: kind,
            utterance: ObjectIdentifier(utterance),
            range: range,
            onMainThread: Thread.isMainThread
        )
        events.withLock { $0.append(event) }
    }

    /// How many of the callbacks heard came on the main thread, in one line.
    func threads() -> String {
        let all = events.withLock { $0 }
        return "callbacks on the main thread: \(all.filter(\.onMainThread).count) of \(all.count)"
    }

    /// Whether the synthesizer reported `utterance`'s start.
    func hasStarted(_ utterance: AVSpeechUtterance) -> Bool {
        let id = ObjectIdentifier(utterance)
        return events.withLock { $0.contains { $0.utterance == id && $0.kind == "start" } }
    }

    /// Whether the synthesizer reported `utterance`'s finish or cancel.
    func hasEnded(_ utterance: AVSpeechUtterance) -> Bool {
        let id = ObjectIdentifier(utterance)
        return events.withLock { $0.contains { $0.utterance == id && ($0.kind == "finish" || $0.kind == "cancel") } }
    }

    /// For each utterance `labels` names, in one line: when it started, how many words it reported and when the
    /// first and last came, and when it finished, was cancelled, or paused; "none" for what never came.
    func describe(_ labels: [AVSpeechUtterance: String]) -> String {
        let all = events.withLock { $0 }
        return labels.sorted { $0.value < $1.value }.map { entry -> String in
            let mine = all.filter { $0.utterance == ObjectIdentifier(entry.key) }
            let time = { (kind: String) -> String in
                mine.first { $0.kind == kind }.map { "\($0.milliseconds) ms" } ?? "none"
            }
            let words = mine.filter { $0.kind == "word" }
            let wordTimes = words.isEmpty
                ? ""
                : " (first \(words.first?.milliseconds ?? 0) ms, last \(words.last?.milliseconds ?? 0) ms)"
            return "\(entry.value): start \(time("start")), \(words.count) words\(wordTimes), finish \(time("finish")), "
                + "cancel \(time("cancel")), pause \(time("pause")), continue \(time("continue"))"
        }.joined(separator: "; ")
    }

    /// Each callback as a line, the utterance named by its label in `labels`, with the thread it came on: the
    /// first 20 and the last 5, so a minute of words stays readable.
    func eventLines(_ labels: [AVSpeechUtterance: String]) -> [String] {
        let all = events.withLock { $0 }
        let names = Dictionary(uniqueKeysWithValues: labels.map { (ObjectIdentifier($0.key), $0.value) })
        let shown = all.count <= 25 ? all : Array(all.prefix(20)) + Array(all.suffix(5))
        return shown.map { event in
            let range = event.range.map { " \($0.location)+\($0.length)" } ?? ""
            let thread = event.onMainThread ? "main thread" : "another thread"
            return "\(event.milliseconds) ms \(event.kind) \(names[event.utterance] ?? "other")\(range) (\(thread))"
        } + (all.count > 25 ? ["(\(all.count - 25) events between left out)"] : [])
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        record("start", utterance)
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        record("word", utterance, range: characterRange)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        record("finish", utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        record("cancel", utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        record("pause", utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        record("continue", utterance)
    }
}
