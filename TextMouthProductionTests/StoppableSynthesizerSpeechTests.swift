import AVFoundation
import XCTest
@testable import TextMouth

/// FU38, with real synthesizers: what Where Am I, Speak Info, and the voice
/// previews speak through (`StoppableSynthesizer`), and the speech service
/// as it is freed, hold their stops. Nothing stopped is heard, even when the
/// stop came before the synthesizer started, as B53 found it can be lost;
/// the next utterance is not held behind one stopped so; an owner freed
/// with its synthesizer still to start leaves nothing speaking, and nothing
/// calling a freed delegate (five of B53's probes crashed so); and speech
/// stopped while it speaks, then freed, leaves no keeper behind.
///
/// Every test hands a real synthesizer a long text, so a failure is heard:
/// they run on GitHub's runners only (`TestMachine.skipUnlessGitHubRunner`),
/// never on the user's Mac, as B53's own (`SpeechStopSameTurnProbeTests`).
/// Each prints what it watched, every line beginning `STOPPABLE`.
/// `StoppableSynthesizerTests` holds the same promises with synthesizers that
/// play nothing, everywhere.
final class StoppableSynthesizerSpeechTests: XCTestCase {

    /// Everything a test made that a synthesizer may still call, kept until
    /// the test process ends, but what a test frees on purpose: a delegate
    /// freed while its synthesizer spoke crashed B53's probes in teardown.
    @MainActor private static var keptForTheProcess: [AnyObject] = []

    /// Why every test here runs on GitHub's runners only, as its skip says it.
    private static let speaksWhenItFails = "This test hands a real synthesizer speech and is heard when a stop fails"

    /// A text the synthesizer takes about a minute to speak, as B53's probes
    /// used: anything heard of it after a stop is the bug, not its end.
    private static let longText = String(repeating: "Quillwort edges the salt flats beyond the ferry slip. ", count: 18)

    /// A second text, spoken after the first is stopped.
    private static let secondText = String(repeating: "Tide tables hang in the harbor office. ", count: 25)

    /// A text too long to render (`SpeechRenderCoordinator.maximumTextLength`),
    /// which speech speaks straight from its synthesizer, as B53's own did.
    private static let unrenderedText = String(repeating: "Quillwort edges the salt flats beyond the ferry slip. ", count: 2_000)

    /// How long after a synthesizer is first found speaking what was stopped
    /// it may go on, in milliseconds: its start reaches the main queue, the
    /// keeper stops it, and it says it is quiet. Unstopped, it speaks on for
    /// a minute.
    private static let quietAllowance = 1_500

    // MARK: - A Stoppable Synthesizer

    /// A stop in the turn of the speak, before the synthesizer has started:
    /// nothing of the text is heard once the run loop turns, and the owner is
    /// told of no start. A Where Am I pressed twice in a breath, or a Speak
    /// Info stopped at once, stops so.
    @MainActor
    func testAStopInTheTurnOfTheSpeakIsHeld() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        let voice = try warmedUp(nil, printingAs: "STOPPABLE [same-turn]")
        let ears = HeardStarts()
        let stoppable = StoppableSynthesizer()
        Self.keptForTheProcess += [ears, stoppable]
        stoppable.delegate = ears

        stoppable.speak(Self.utterance(Self.longText, voice: voice))
        let system = try XCTUnwrap(stoppable._currentSystemSynthesizerForTesting)
        Self.keptForTheProcess.append(system)
        stoppable.stopSpeaking(at: .immediate)
        let watched = watch(system, name: "same-turn", keeper: { stoppable._keeperForTesting })

        assertNothingHeardAfterTheAllowance(watched, quieting: system)
        XCTAssertEqual(ears.started, [], "the owner was told of the start of what it had stopped")
    }

    /// A stop in the turn of the speak, then a second text, as a second press
    /// of Preview Voice makes: the second starts at once, on a fresh
    /// synthesizer, and the first is not heard. On a bare synthesizer the
    /// second waits behind the first, which speaks to its end.
    @MainActor
    func testAnUtteranceAfterAnEarlyStopStartsAtOnce() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        let voice = try warmedUp(nil, printingAs: "STOPPABLE [second]")
        let ears = HeardStarts()
        let stoppable = StoppableSynthesizer()
        Self.keptForTheProcess += [ears, stoppable]
        stoppable.delegate = ears
        let first = Self.utterance(Self.longText, voice: voice)
        let second = Self.utterance(Self.secondText, voice: voice)

        stoppable.speak(first)
        let firstSystem = try XCTUnwrap(stoppable._currentSystemSynthesizerForTesting)
        stoppable.stopSpeaking(at: .immediate)
        stoppable.speak(second)
        let secondSystem = try XCTUnwrap(stoppable._currentSystemSynthesizerForTesting)
        Self.keptForTheProcess += [firstSystem, secondSystem]
        let started = eventually(within: 5) { ears.started.contains(ObjectIdentifier(second)) }
        let watched = watch(firstSystem, name: "second-first-text", keeper: { stoppable._keeperForTesting })

        XCTAssertTrue(started, "the second text did not start within 5 seconds: it waited behind the first")
        XCTAssertFalse(firstSystem === secondSystem, "the second text went to the synthesizer just stopped")
        assertNothingHeardAfterTheAllowance(watched, quieting: firstSystem)
        // The second has started, so a stop now holds.
        stoppable.stopSpeaking(at: .immediate)
        XCTAssertTrue(eventually(within: 3) { !secondSystem.isSpeaking }, "the second text went on after its stop")
    }

    /// The owner and its delegate freed in the turn of the speak, with no
    /// stop of their own, as a closed window or a dismissed sheet frees them:
    /// nothing of the text is heard, and nothing calls the freed delegate.
    /// On a bare synthesizer the text speaks to its end, calling a delegate
    /// already freed.
    @MainActor
    func testAnOwnerFreedBeforeTheStartLeavesNothingSpeaking() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        let voice = try warmedUp(nil, printingAs: "STOPPABLE [owner-freed]")
        weak var freedEars: HeardStarts?
        weak var freedStoppable: StoppableSynthesizer?
        weak var keeper: SynthesizerKeeper?
        var system: AVSpeechSynthesizer?
        // A pool, so nothing an Objective-C call left in the test's own pool keeps what is freed.
        autoreleasepool {
            let ears = HeardStarts()
            let stoppable = StoppableSynthesizer()
            stoppable.delegate = ears
            stoppable.speak(Self.utterance(Self.longText, voice: voice))
            system = stoppable._currentSystemSynthesizerForTesting
            keeper = stoppable._keeperForTesting
            freedEars = ears
            freedStoppable = stoppable
        }
        let kept = try XCTUnwrap(system)
        Self.keptForTheProcess.append(kept)

        XCTAssertNil(freedStoppable, "the synthesizer outlived its scope, so the test proves nothing")
        XCTAssertNil(freedEars, "the owner's delegate outlived its scope, so the test proves nothing")
        assertNothingHeardAfterTheAllowance(watch(kept, name: "owner-freed", keeper: { keeper }), quieting: kept)
    }

    // MARK: - A Speech Service Freed

    /// The speech service stopped in the turn of its speak, then freed in
    /// that turn too, as a reader closed on the iPhone frees it: what it had
    /// handed its synthesizer is not heard, and nothing calls the freed
    /// service. Before FU38 nothing was left to stop the start that came
    /// all the same.
    @MainActor
    func testSpeechFreedBeforeTheStartLeavesNothingSpeaking() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        weak var freedSpeech: SpeechService?
        weak var keeper: SynthesizerKeeper?
        var system: AVSpeechSynthesizer?
        // A pool, so nothing an Objective-C call left in the test's own pool keeps what is freed.
        try autoreleasepool {
            let speech = SpeechService(userDefaults: makeSandboxedPreferences("stoppable.speech-freed"))
            try warmedUp(speech.currentVoice, printingAs: "STOPPABLE [speech-freed]")
            XCTAssertGreaterThan(Self.unrenderedText.utf16.count, SpeechRenderCoordinator.maximumTextLength)
            speech.speak(Self.unrenderedText)
            XCTAssertTrue(speech.usingDirectMode, "speech did not speak straight from its synthesizer")
            system = speech._directSynthesizerForTesting
            keeper = system?.delegate as? SynthesizerKeeper
            speech.stop()
            freedSpeech = speech
        }
        let kept = try XCTUnwrap(system)
        Self.keptForTheProcess.append(kept)

        XCTAssertNil(freedSpeech, "speech outlived the turn it was freed in, so the test proves nothing")
        assertNothingHeardAfterTheAllowance(watch(kept, name: "speech-freed", keeper: { keeper }), quieting: kept)
    }

    /// The speech service stopped once its synthesizer speaks, as a listener
    /// stops a book, and freed once the stop's cancel has come, as the
    /// book's window then closes: nothing speaks, and the keeper goes with
    /// speech. The stop took the chunk queued behind the one speaking from
    /// the synthesizer's queue, of which it reports nothing; the keeper
    /// forgot that chunk at the cancel, so nothing is left to keep it.
    @MainActor
    func testSpeechStoppedWhileItSpeaksThenFreedLeavesNoKeeper() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.speaksWhenItFails)
        weak var freedSpeech: SpeechService?
        weak var freedKeeper: SynthesizerKeeper?
        var system: AVSpeechSynthesizer?
        // A pool, so nothing an Objective-C call left in the test's own pool keeps what is freed.
        try autoreleasepool {
            let speech = SpeechService(userDefaults: makeSandboxedPreferences("stoppable.speech-stopped"))
            try warmedUp(speech.currentVoice, printingAs: "STOPPABLE [speech-stopped]")
            speech.speak(Self.unrenderedText)
            XCTAssertTrue(speech.usingDirectMode, "speech did not speak straight from its synthesizer")
            let speaking = speech._directSynthesizerForTesting
            system = speaking
            freedKeeper = speaking.delegate as? SynthesizerKeeper
            XCTAssertNotNil(freedKeeper, "speech's synthesizer reports to no keeper, so the test proves nothing")
            XCTAssertTrue(eventually(within: 10) { speaking.isSpeaking }, "speech did not start within 10 seconds")
            // Its start reaches speech, which queues the next chunk behind it (`queueNextDirectChunk()`).
            spinMainRunLoop(for: 0.5)
            speech.stop()
            XCTAssertTrue(eventually(within: 3) { !speaking.isSpeaking }, "speech went on after its stop")
            // The stop's cancel, within 0.2 s on GitHub's runner (B53), reaches the keeper.
            spinMainRunLoop(for: 0.5)
            freedSpeech = speech
        }
        let kept = try XCTUnwrap(system)
        Self.keptForTheProcess.append(kept)
        // A keeper still holding anything let go of would go no sooner than this turn.
        waitForMainQueueTurn()

        XCTAssertNil(freedSpeech, "speech outlived its scope, so the test proves nothing")
        XCTAssertNil(freedKeeper, "the keeper outlived speech, held by what the stop took from the synthesizer's queue")
        assertNothingHeardAfterTheAllowance(watch(kept, name: "speech-stopped", keeper: { freedKeeper }), quieting: kept)
    }

    // MARK: - Watching a Synthesizer

    /// What a synthesizer did while the main run loop turned: when it said
    /// it was speaking and not paused, in milliseconds from the watch's
    /// start, sampled every 50 ms.
    private struct Watched {
        /// The watch's name, which its printed line carries.
        let name: String
        /// The milliseconds of each sample in which the synthesizer spoke.
        var speakingSamples: [Int] = []
        /// How many samples were taken.
        var sampleCount = 0
        /// How long the watch lasted, in milliseconds.
        var milliseconds = 0

        /// The samples in which it spoke more than `quietAllowance` after it
        /// was first found speaking: what a stop that holds would have ended.
        var heardAfterTheAllowance: [Int] {
            guard let first = speakingSamples.first else { return [] }
            return speakingSamples.filter { $0 > first + StoppableSynthesizerSpeechTests.quietAllowance }
        }

        /// Everything watched, in one line.
        var description: String {
            let spoken = speakingSamples.isEmpty
                ? "in none of \(sampleCount) samples"
                : "in \(speakingSamples.count) of \(sampleCount) samples, "
                    + "\(speakingSamples.first ?? 0) to \(speakingSamples.last ?? 0) ms"
            return "[\(name)] synthesizer speaking \(spoken) over \(milliseconds) ms"
        }
    }

    /// Turn the main run loop for up to `seconds`, asking `synthesizer`
    /// every 50 ms whether it speaks, and for 2 seconds more after it is
    /// first found speaking, at most 12 seconds in all; then print what was
    /// watched.
    ///
    /// The watch need go on for only 2 seconds once the synthesizer has
    /// reported the end of all it was handed, which its keeper then forgets
    /// (and is freed, if it was let go of): nothing is left to start. Should
    /// a keeper forget what still speaks, those 2 seconds hear it past its
    /// allowance.
    ///
    /// - Parameter keeper: The keeper `synthesizer` reports to, nil once it
    ///   is freed: the test's own reference to it, weak where it may be. The
    ///   synthesizer is never asked for it, since one whose delegate was
    ///   freed crashes when it is read (`StoppableSynthesizer`), as this
    ///   watch did (SIGSEGV, macOS 27.0.1, December 26, 2026).
    @MainActor
    private func watch(
        _ synthesizer: AVSpeechSynthesizer,
        name: String,
        upTo seconds: TimeInterval = 4,
        keeper: () -> SynthesizerKeeper?
    ) -> Watched {
        var watched = Watched(name: name)
        let start = Date()
        let milliseconds = { Int((Date().timeIntervalSince(start) * 1_000).rounded()) }
        var deadline = start.addingTimeInterval(seconds)
        let limit = start.addingTimeInterval(12)
        var hasEnded = false
        while Date() < deadline {
            spinMainRunLoop(for: 0.05)
            watched.sampleCount += 1
            if !hasEnded, keeper()?.holdsAnything(on: synthesizer) != true {
                hasEnded = true
                deadline = min(deadline, Date().addingTimeInterval(2))
            }
            guard synthesizer.isSpeaking, !synthesizer.isPaused else { continue }
            if watched.speakingSamples.isEmpty {
                // A late start still gets its allowance, and more, in the watch.
                deadline = min(limit, max(deadline, Date().addingTimeInterval(2)))
            }
            watched.speakingSamples.append(milliseconds())
        }
        watched.milliseconds = milliseconds()
        print("STOPPABLE \(watched.description)")
        return watched
    }

    /// Assert that `synthesizer`, as `watched`, was quiet from
    /// `quietAllowance` after it was first found speaking to the watch's
    /// end; then stop it, for the tests after this one, should it still
    /// speak: it has started, so the stop holds.
    @MainActor
    private func assertNothingHeardAfterTheAllowance(
        _ watched: Watched,
        quieting synthesizer: AVSpeechSynthesizer,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            watched.heardAfterTheAllowance,
            [],
            "The synthesizer went on speaking what was stopped: \(watched.description)",
            file: file,
            line: line
        )
        guard synthesizer.isSpeaking else { return }
        synthesizer.stopSpeaking(at: .immediate)
        _ = eventually(within: 3) { !synthesizer.isSpeaking }
    }

    /// An utterance of `text` in `voice`, its assistive settings off, as the
    /// app makes them.
    private static func utterance(_ text: String, voice: AVSpeechSynthesisVoice) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.prefersAssistiveTechnologySettings = false
        return utterance
    }
}

/// The owner's delegate in these tests: the utterances whose start it was
/// told of, by identity. `@unchecked Sendable`, as a synthesizer's delegate
/// must be: the synthesizer calls it on the main thread, which alone reads
/// it.
private final class HeardStarts: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    /// Each utterance whose start it was told of, oldest first.
    private(set) var started: [ObjectIdentifier] = []

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        started.append(ObjectIdentifier(utterance))
    }
}
