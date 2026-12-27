import AVFoundation
import SwiftUI
import XCTest
@testable import TextMouth

/// FU38: what Where Am I, Speak Info, and the voice previews speak through
/// (`StoppableSynthesizer`), and the keeper that is its system synthesizers'
/// delegate (`SynthesizerKeeper`), which the speech service's synthesizers
/// report to as well.
///
/// A real synthesizer refuses a stop sent before it has started what it was
/// handed, then speaks it to its end (B53). Here the system synthesizers play
/// nothing (`SilentSystemSynthesizer`): each answers a stop as the test says,
/// and the test reports starts and ends in the synthesizer's place.
/// `StoppableSynthesizerSpeechTests` holds the same promises with real
/// synthesizers, on GitHub's runners only.
@MainActor
final class StoppableSynthesizerTests: XCTestCase {

    // MARK: - A Stop Before the Start

    /// Both stop logs round down to milliseconds and handle a clock
    /// reading later than the one used when writing the log.
    func testStopTimeNeverUnderflows() {
        XCTAssertEqual(SynthesizerKeeper.milliseconds(since: .max), 0)
    }

    /// Both delegates deliver a report synchronously on the main thread,
    /// and a worker's report on the next turn there.
    func testSpeechReportsReturnToMainInOrder() async {
        var heard: [Int] = []
        let report: @MainActor @Sendable (Int) -> Void = { heard.append($0) }
        SynthesizerKeeper.onMainThread { report(1) }
        XCTAssertEqual(heard, [1])
        await OffMainWork.run { SynthesizerKeeper.onMainThread { report(2) } }
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(heard, [1, 2])
    }

    /// Whatever the first stop answered, a start and a word can still
    /// follow. The latest refusal has to trigger a retry at that word.
    func testAStopRefusedAtTheStartIsSentAtTheNextWordOnlyUntilTaken() throws {
        try checkRefusalAtStart(firstStopTaken: false)
        try checkRefusalAtStart(firstStopTaken: true)
    }

    /// Refuse the stop at the start and accept the retry at the word.
    private func checkRefusalAtStart(firstStopTaken: Bool) throws {
        let systems = SilentSystemSynthesizers()
        let preview = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
        let ears = OwnerEars()
        preview.delegate = ears
        let words = Self.utterance("one two")
        preview.speak(words)
        let system = try XCTUnwrap(systems.made.first)
        system.takesStops = firstStopTaken
        XCTAssertEqual(preview.stopSpeaking(at: .immediate), firstStopTaken)
        system.takesStops = false
        report(.start, of: words, on: system)
        XCTAssertEqual(system.stops, 2)
        system.takesStops = true
        report(.word, of: words, on: system)
        XCTAssertEqual(system.stops, 3, "The refused stop left the preview playing")
        report(.word, of: words, on: system)
        XCTAssertEqual(system.stops, 3, "A stop the system took was repeated")
        report(.cancel, of: words, on: system)
        XCTAssertTrue(ears.heard.isEmpty, "The owner heard \(ears.heard) after stopping")
        XCTAssertNil(system.delegate)
    }

    /// A stop sent before the synthesizer has started is refused; the start
    /// that follows all the same is stopped, and neither it nor the cancel
    /// reaches the owner. Done with, the synthesizer reports to no one.
    func testAStopBeforeTheStartIsSentAgainAtTheStart() throws {
        let systems = SilentSystemSynthesizers()
        let stoppable = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
        let ears = OwnerEars()
        stoppable.delegate = ears
        let first = Self.utterance("first")

        stoppable.speak(first)
        let system = try XCTUnwrap(systems.made.first)
        XCTAssertFalse(stoppable.stopSpeaking(at: .immediate), "the synthesizer took a stop before its start")
        XCTAssertEqual(system.stops, 1)

        // Started, it takes a stop, as a real one does.
        system.takesStops = true
        report(.start, of: first, on: system)
        XCTAssertEqual(system.stops, 2, "the start of what was stopped was not stopped")
        report(.cancel, of: first, on: system)

        XCTAssertEqual(ears.heard, [], "the owner heard what it had stopped")
        XCTAssertNil(system.delegate, "the synthesizer still reports after the end of all it held")
    }

    /// After a stop, the next utterance goes to a fresh synthesizer, which the
    /// owner hears, so it never waits behind one a refused stop left to speak.
    func testTheNextUtteranceGoesToAFreshSynthesizerAfterAStop() throws {
        let systems = SilentSystemSynthesizers()
        let stoppable = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
        let ears = OwnerEars()
        stoppable.delegate = ears
        let first = Self.utterance("first")
        let second = Self.utterance("second")

        stoppable.speak(first)
        stoppable.stopSpeaking(at: .immediate)
        stoppable.speak(second)

        XCTAssertEqual(systems.made.count, 2, "the second utterance went to the synthesizer just stopped")
        let stopped = try XCTUnwrap(systems.made.first)
        let fresh = try XCTUnwrap(systems.made.last)
        XCTAssertEqual(stopped.handed, [first])
        XCTAssertEqual(fresh.handed, [second])
        XCTAssertEqual(fresh.stops, 0)

        stopped.takesStops = true
        report(.start, of: first, on: stopped)
        report(.start, of: second, on: fresh)
        XCTAssertEqual(stopped.stops, 2, "the stopped utterance's start was not stopped")
        XCTAssertEqual(fresh.stops, 0, "the live utterance was stopped")
        XCTAssertEqual(ears.heard, ["start second"])
        report(.cancel, of: first, on: stopped)
        report(.finish, of: second, on: fresh)
    }

    /// A stop with nothing speaking sends none, and the next utterance goes to
    /// the same synthesizer: one that spoke to its end is still good.
    func testAStopWithNothingSpeakingKeepsTheSynthesizer() throws {
        let systems = SilentSystemSynthesizers()
        let stoppable = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
        let first = Self.utterance("first")
        let second = Self.utterance("second")

        XCTAssertFalse(stoppable.stopSpeaking(at: .immediate))
        XCTAssertEqual(systems.made.count, 0, "a synthesizer was made before anything was spoken")

        stoppable.speak(first)
        let system = try XCTUnwrap(systems.made.first)
        report(.start, of: first, on: system)
        report(.finish, of: first, on: system)
        XCTAssertFalse(stoppable.stopSpeaking(at: .immediate))
        stoppable.speak(second)

        XCTAssertEqual(system.stops, 0, "a stop was sent with nothing to stop")
        XCTAssertEqual(systems.made.count, 1, "a fresh synthesizer was made with nothing stopped")
        XCTAssertEqual(system.handed, [first, second])
        report(.finish, of: second, on: system)
    }

    /// Both voice pickers reuse their preview between presses. An
    /// unsolicited cancel must retire just that system synthesizer.
    func testASecondPreviewAfterASystemCancelUsesAFreshSynthesizer() throws {
        let systems = SilentSystemSynthesizers()
        let preview = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
        let ears = OwnerEars()
        preview.delegate = ears
        let first = Self.utterance("first")
        let next = Self.utterance("next")
        preview.speak(first)
        let cancelled = try XCTUnwrap(systems.made.first)
        report(.cancel, of: first, on: cancelled)
        XCTAssertNil(preview._currentSystemSynthesizerForTesting)
        XCTAssertNil(cancelled.delegate)
        preview.speak(next)
        let fresh = try XCTUnwrap(systems.made.last)
        XCTAssertFalse(fresh === cancelled, "The system cancelled this voice. It may never speak again.")
        report(.finish, of: next, on: fresh)
        XCTAssertEqual(ears.heard, ["cancel first", "finish next"])
    }

    /// Hold both the view and its sample speaker across a window close,
    /// as SwiftUI can. Neither deinitialization can stand in for a stop.
    func testClosingSettingsStopsAPreviewEvenIfTheWindowIsKept() throws {
        let systems = SilentSystemSynthesizers()
        let preview = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false,
            userDefaults: makeSandboxedPreferences("SilentSettingsPreview"),
            voiceCatalog: VoiceCatalog(notificationCenter: NotificationCenter(), listVoices: { [] })
        )
        let size = SettingsView.windowSize
        let view = VoiceSettingsView(previewSynthesizer: preview)
            .environmentObject(settings)
            .formStyle(.grouped)
            .frame(width: size.width, height: size.height)
        let (window, host) = hostOffscreen(view, size: size)
        let words = Self.utterance("sample")
        preview.speak(words)
        let system = try XCTUnwrap(systems.made.first)
        system.takesStops = true
        XCTAssertEqual(system.stops, 0)
        window.close()
        withExtendedLifetime((window, host, preview)) {
            XCTAssertEqual(system.stops, 1, "The preview was left speaking in a closed Settings window")
            report(.cancel, of: words, on: system)
        }
    }

    /// A stop the synthesizer takes, of an utterance that has started, says
    /// so, and its cancel reaches no one.
    func testAStopAfterTheStartIsTaken() throws {
        let systems = SilentSystemSynthesizers()
        let stoppable = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
        let ears = OwnerEars()
        stoppable.delegate = ears
        let first = Self.utterance("first")

        stoppable.speak(first)
        let system = try XCTUnwrap(systems.made.first)
        report(.start, of: first, on: system)
        system.takesStops = true
        XCTAssertTrue(stoppable.stopSpeaking(at: .immediate))
        report(.cancel, of: first, on: system)

        XCTAssertEqual(ears.heard, ["start first"])
        XCTAssertEqual(system.stops, 1)
        XCTAssertNil(system.delegate, "the synthesizer still reports after the end of all it held")
    }

    // MARK: - What the Owner Hears

    /// Everything the synthesizer reports of what the owner holds reaches the
    /// owner, in order.
    func testTheOwnerHearsEverythingOfWhatItHolds() throws {
        let systems = SilentSystemSynthesizers()
        let stoppable = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
        let ears = OwnerEars()
        stoppable.delegate = ears
        let first = Self.utterance("first")

        stoppable.speak(first)
        let system = try XCTUnwrap(systems.made.first)
        for report in [Report.start, .word, .pause, .resume, .finish] {
            self.report(report, of: first, on: system)
        }

        XCTAssertEqual(ears.heard, ["start first", "word first", "pause first", "continue first", "finish first"])
        XCTAssertTrue(stoppable.delegate === ears)
        XCTAssertTrue(system.delegate === stoppable._keeperForTesting, "the synthesizer reports to the owner directly")
    }

    /// The owner is held weakly: freed, it is told nothing, and nothing
    /// fails, where a system synthesizer leaves a freed delegate in place,
    /// which crashes whatever reads it.
    func testTheOwnerIsHeldWeakly() throws {
        let systems = SilentSystemSynthesizers()
        let stoppable = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
        let first = Self.utterance("first")
        weak var freedEars: OwnerEars?
        // A pool, so nothing an Objective-C call left in the test's own pool keeps what is freed.
        autoreleasepool {
            let ears = OwnerEars()
            stoppable.delegate = ears
            freedEars = ears
        }

        stoppable.speak(first)
        let system = try XCTUnwrap(systems.made.first)
        report(.start, of: first, on: system)
        report(.finish, of: first, on: system)

        XCTAssertNil(freedEars, "the owner's delegate was kept")
        XCTAssertNil(stoppable.delegate)
    }

    // MARK: - An Owner Freed

    /// Count attachments with the keeper still alive. Looking up the
    /// delegate only after it was freed could crash on a broken system.
    func testIdleSynthesizersLoseTheirDelegatesBeforeTheirKeeperGoes() {
        let keeper = SynthesizerKeeper()
        let first = SilentSystemSynthesizer()
        let next = SilentSystemSynthesizer()
        keeper.attach(first)
        keeper.attach(next)
        withExtendedLifetime(keeper) {
            XCTAssertNil(first.delegate, "The idle synthesizer replaced by speech could still report")
            XCTAssertTrue(next.delegate === keeper)
            keeper.letGoAsTheOwnerGoes()
            XCTAssertNil(next.delegate, "The last idle synthesizer could outlive its delegate")
        }
    }

    /// Replacing a system that has yet to report its end must keep the
    /// delegate for that report, then clear it even if the owner lives.
    func testAReplacedSynthesizerDetachesAtItsLastReport() {
        let keeper = SynthesizerKeeper()
        let first = SilentSystemSynthesizer()
        let next = SilentSystemSynthesizer()
        let words = Self.utterance("first")
        keeper.attach(first)
        keeper.speak(words, on: first)
        keeper.attach(next)
        XCTAssertTrue(first.delegate === keeper)
        report(.finish, of: words, on: first)
        XCTAssertNil(first.delegate, "No report remains for the old synthesizer")
        XCTAssertTrue(next.delegate === keeper)
        keeper.letGoAsTheOwnerGoes()
    }

    /// One stall and 64 more handoffs once left 65 entries, even though
    /// speech had forgotten the first. Its late start must still stop.
    func testAStalledSynthesizerFallsOutAtTheSameLimitAsSpeech() {
        let keeper = SynthesizerKeeper()
        let old = SilentSystemSynthesizer()
        let current = SilentSystemSynthesizer()
        let stalled = Self.utterance("stalled")
        keeper.attach(old)
        keeper.speak(stalled, on: old)
        keeper.attach(current)
        let first = Self.utterance("current")
        keeper.speak(first, on: current)
        for _ in 1..<63 { keeper.speak(Self.utterance("queued"), on: current) }
        XCTAssertTrue(keeper.holdsAnything(on: old))
        keeper.speak(Self.utterance("last"), on: current)
        XCTAssertFalse(keeper.holdsAnything(on: old), "A replaced synthesizer that never reports would stay forever")
        XCTAssertTrue(keeper.holdsAnything(on: current))
        report(.start, of: stalled, on: old)
        XCTAssertEqual(old.stops, 1)
        old.takesStops = true
        report(.word, of: stalled, on: old)
        XCTAssertEqual(old.stops, 2)
        XCTAssertNil(old.delegate)
        XCTAssertEqual(current.stops, 0)
        report(.cancel, of: first, on: current)
        keeper.letGoAsTheOwnerGoes()
    }

    /// Closing a reader must leave no stalled replacements retained,
    /// even below the limit and with no reports from either synthesizer.
    func testAReaderGoingAwayReleasesEveryStalledReplacement() throws {
        let keeper = SynthesizerKeeper()
        let systems = [SilentSystemSynthesizer(), SilentSystemSynthesizer()]
        for system in systems {
            keeper.attach(system)
            keeper.speak(Self.utterance("late"), on: system)
        }
        let idle = SilentSystemSynthesizer()
        keeper.attach(idle)
        XCTAssertEqual(systems.filter { keeper.holdsAnything(on: $0) }.count, 2)
        keeper.letGoAsTheOwnerGoes()
        XCTAssertEqual(systems.filter { keeper.holdsAnything(on: $0) }.count, 0)
        for system in systems {
            system.takesStops = true
            let words = try XCTUnwrap(system.handed.first)
            report(.start, of: words, on: system)
            XCTAssertEqual(system.stops, 2)
            XCTAssertNil(system.delegate)
        }
        XCTAssertEqual(idle.stops, 0)
    }

    /// Closing an idle preview clears its system delegate. Hold the keeper
    /// separately until the assertion so the old failure is safe to inspect.
    func testACompletedPreviewDetachesWhenItsOwnerGoes() throws {
        let systems = SilentSystemSynthesizers()
        let keeper = try autoreleasepool {
            let preview = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
            let words = Self.utterance("sample")
            preview.speak(words)
            report(.finish, of: words, on: try XCTUnwrap(systems.made.first))
            return preview._keeperForTesting
        }
        withExtendedLifetime(keeper) {
            XCTAssertNil(systems.made.first?.delegate)
        }
    }

    /// A stopped preview can give no more reports. Its owner no longer
    /// has a current synthesizer, but its keeper still has those systems.
    func testClosingAfterStoppingEveryPreviewReleasesAllUnreportedStops() throws {
        let systems = SilentSystemSynthesizers()
        let keeper = autoreleasepool {
            let preview = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
            for _ in 0..<3 {
                preview.speak(Self.utterance("sample"))
                preview.stopSpeaking(at: .immediate)
            }
            let keeper = preview._keeperForTesting
            withExtendedLifetime(preview) {
                XCTAssertEqual(systems.made.filter { keeper.holdsAnything(on: $0) }.count, 3)
            }
            return keeper
        }
        XCTAssertEqual(systems.made.filter { keeper.holdsAnything(on: $0) }.count, 0)
        // Hold the original delegate until after the simulated reports so
        // a regression can never read a dangling delegate.
        try withExtendedLifetime(keeper) {
            for system in systems.made {
                XCTAssertEqual(system.stops, 1)
                system.takesStops = true
                report(.start, of: try XCTUnwrap(system.handed.first), on: system)
                XCTAssertEqual(system.stops, 2)
                XCTAssertNil(system.delegate)
            }
        }
    }

    /// Freed while its synthesizer has yet to start, it stops it; the keeper
    /// stays, stops the start that comes all the same, and goes on the turn
    /// after the synthesizer reports the end of all it held.
    func testFreedBeforeTheStartItsKeeperStaysUntilTheEnd() throws {
        let systems = SilentSystemSynthesizers()
        let first = Self.utterance("first")
        weak var keeper: SynthesizerKeeper?
        // Pools, so nothing an Objective-C call, such as the synthesizer's
        // `delegate`, left in the test's own pool keeps the keeper.
        autoreleasepool {
            let stoppable = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
            stoppable.speak(first)
            keeper = stoppable._keeperForTesting
        }
        let system = try XCTUnwrap(systems.made.first)

        XCTAssertEqual(system.stops, 1, "freed, it did not stop what it held")
        guard keeperStayed(keeper, "the keeper went while its synthesizer could still start what it held") else { return }
        autoreleasepool {
            XCTAssertTrue(system.delegate === keeper, "the synthesizer no longer reports to the keeper")
            system.takesStops = true
            report(.start, of: first, on: system)
            XCTAssertEqual(system.stops, 2, "the start of what the freed owner held was not stopped")
            report(.cancel, of: first, on: system)
            XCTAssertNil(system.delegate, "the synthesizer still reports after the end of all it held")
        }
        // A report the synthesizer had begun before its delegate was cleared still finds the keeper.
        XCTAssertNotNil(keeper, "the keeper went in the turn of the last report")

        waitForMainQueueTurn()
        XCTAssertNil(keeper, "the keeper stayed after the end of all it held")
    }

    /// Freed with nothing speaking, it lets go of nothing, and its keeper goes
    /// with it; one that never spoke made no synthesizer at all.
    func testFreedWithNothingSpeakingItsKeeperGoesWithIt() throws {
        let systems = SilentSystemSynthesizers()
        let first = Self.utterance("first")
        weak var keeper: SynthesizerKeeper?
        weak var unused: SynthesizerKeeper?
        // A pool, so nothing an Objective-C call left in the test's own pool keeps the keepers.
        try autoreleasepool {
            let stoppable = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
            stoppable.speak(first)
            keeper = stoppable._keeperForTesting
            let system = try XCTUnwrap(systems.made.first)
            report(.start, of: first, on: system)
            report(.finish, of: first, on: system)
            unused = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)._keeperForTesting
        }

        XCTAssertNil(keeper, "a keeper holding nothing was kept")
        XCTAssertNil(unused, "a keeper that never spoke was kept")
        XCTAssertEqual(systems.made.count, 1, "a synthesizer was made for one that never spoke")
        XCTAssertEqual(systems.made.first?.stops, 0, "a stop was sent with nothing to stop")
    }

    /// A report the synthesizer sends after the keeper is done with it, as
    /// one it had begun before its delegate was cleared, reaches no one.
    func testAReportFromASynthesizerDoneWithReachesNoOne() throws {
        let systems = SilentSystemSynthesizers()
        let stoppable = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)
        let ears = OwnerEars()
        stoppable.delegate = ears
        let first = Self.utterance("first")
        stoppable.speak(first)
        let system = try XCTUnwrap(systems.made.first)
        system.takesStops = true
        report(.start, of: first, on: system)
        stoppable.stopSpeaking(at: .immediate)
        report(.cancel, of: first, on: system)

        let keeper = stoppable._keeperForTesting
        keeper.speechSynthesizer(system, didCancel: first)
        keeper.speechSynthesizer(system, didStart: first)

        XCTAssertEqual(ears.heard, ["start first"])
        XCTAssertEqual(system.stops, 1, "a synthesizer done with was stopped again")
    }

    // MARK: - What an Owner Hands and Stops Itself

    /// The speech service as a listener stops it, its window closing later:
    /// it handed an utterance through the keeper, and one queued behind it,
    /// and stopped the synthesizer through it once the first had started.
    /// The stop took the queued one from the synthesizer's queue, which so
    /// never reports it, and the cancel of the one speaking ends both. Freed
    /// then, the owner leaves its keeper nothing to keep, and stops nothing
    /// again.
    func testAStopTheOwnerSentEndsWhatItTookFromTheQueueAtItsCancel() throws {
        let system = SilentSystemSynthesizer()
        let speaking = Self.utterance("speaking")
        let queued = Self.utterance("queued")
        let ears = OwnerEars()
        weak var freedKeeper: SynthesizerKeeper?
        // A pool, so nothing an Objective-C call left in the test's own pool keeps the keeper.
        autoreleasepool {
            let keeper = SynthesizerKeeper()
            keeper.owner = ears
            keeper.attach(system)
            keeper.speak(speaking, on: system)
            keeper.speak(queued, on: system)
            report(.start, of: speaking, on: system)
            system.takesStops = true
            XCTAssertTrue(keeper.stop(system, at: .immediate), "the synthesizer did not take the owner's stop")
            report(.cancel, of: speaking, on: system)
            XCTAssertFalse(keeper.holdsAnything(on: system), "the queued utterance, which the stop took, is still held")
            keeper.letGoAsTheOwnerGoes()
            freedKeeper = keeper
        }

        XCTAssertNil(freedKeeper, "the keeper outlived its owner with nothing left to be reported")
        XCTAssertEqual(system.handed, [speaking, queued])
        XCTAssertEqual(system.stops, 1, "a synthesizer with nothing left was stopped again as its owner went")
        XCTAssertEqual(ears.heard, ["start speaking", "cancel speaking"])
    }

    /// The speech service freed as it is stopped, as a reader closed on the
    /// iPhone frees it: the stop it sent through the keeper was taken, and
    /// the keeper stays until its cancel, which ends both the utterance
    /// speaking and the one the stop took from the queue.
    func testAnOwnerFreedAsItStopsKeepsItsKeeperUntilTheCancel() throws {
        let system = SilentSystemSynthesizer()
        let speaking = Self.utterance("speaking")
        let queued = Self.utterance("queued")
        let ears = OwnerEars()
        weak var freedKeeper: SynthesizerKeeper?
        // Pools, so nothing an Objective-C call left in the test's own pool keeps the keeper.
        autoreleasepool {
            let keeper = SynthesizerKeeper()
            keeper.owner = ears
            keeper.attach(system)
            keeper.speak(speaking, on: system)
            keeper.speak(queued, on: system)
            report(.start, of: speaking, on: system)
            system.takesStops = true
            XCTAssertTrue(keeper.stop(system, at: .immediate), "the synthesizer did not take the owner's stop")
            keeper.letGoAsTheOwnerGoes()
            freedKeeper = keeper
        }

        guard keeperStayed(freedKeeper, "the keeper went before the cancel of what its owner stopped") else { return }
        autoreleasepool {
            report(.cancel, of: speaking, on: system)
            XCTAssertNil(system.delegate, "the queued utterance, which the stop took, is still held")
        }
        waitForMainQueueTurn()

        XCTAssertNil(freedKeeper, "the keeper stayed after the end of all it held")
        XCTAssertEqual(ears.heard, ["start speaking"], "the owner was told of what it had let go of")
    }

    /// The speech service as a listener moves the place: it stopped its
    /// synthesizer through the keeper once the utterance speaking had
    /// started, and handed the text from the new place to the same
    /// synthesizer at once, before the cancel of the one stopped came. That
    /// cancel ends only what the stop reached: the utterance handed after
    /// it is held until its own end, so the owner, freed before it starts,
    /// lets go of the synthesizer, and the keeper stays to stop that start.
    func testTheCancelOfAStopEndsNothingHandedAfterIt() throws {
        let system = SilentSystemSynthesizer()
        let stopped = Self.utterance("stopped")
        let next = Self.utterance("next")
        let ears = OwnerEars()
        weak var freedKeeper: SynthesizerKeeper?
        // Pools, so nothing an Objective-C call left in the test's own pool keeps the keeper.
        autoreleasepool {
            let keeper = SynthesizerKeeper()
            keeper.owner = ears
            keeper.attach(system)
            keeper.speak(stopped, on: system)
            report(.start, of: stopped, on: system)
            system.takesStops = true
            XCTAssertTrue(keeper.stop(system, at: .immediate), "the synthesizer did not take the owner's stop")
            keeper.speak(next, on: system)
            report(.cancel, of: stopped, on: system)
            XCTAssertTrue(keeper.holdsAnything(on: system), "the cancel of what the stop reached ended what was handed after it")
            // Freed before the synthesizer has started the next utterance, so
            // the stop sent as the owner goes is refused, as a real one is.
            system.takesStops = false
            keeper.letGoAsTheOwnerGoes()
            freedKeeper = keeper
        }

        guard keeperStayed(freedKeeper, "the keeper went while its synthesizer could still start what was handed after the stop") else {
            return
        }
        autoreleasepool {
            system.takesStops = true
            report(.start, of: next, on: system)
            XCTAssertEqual(system.stops, 3, "the start of what was handed after the stop was not stopped")
            report(.cancel, of: next, on: system)
            XCTAssertNil(system.delegate, "the synthesizer still reports after the end of all it held")
        }
        waitForMainQueueTurn()

        XCTAssertNil(freedKeeper, "the keeper stayed after the end of all it held")
        XCTAssertEqual(system.handed, [stopped, next])
        XCTAssertEqual(ears.heard, ["start stopped", "cancel stopped"], "the owner was told of what it had let go of")
    }

    /// A cancel the system made, of an utterance no stop reached, as when the
    /// engine refuses its text: such a synthesizer never speaks again, so the
    /// utterance queued behind it ends too, and the owner, told of the
    /// cancel, leaves its keeper nothing to keep as it goes.
    func testACancelTheSystemMadeEndsEverythingTheSynthesizerHeld() throws {
        let system = SilentSystemSynthesizer()
        let refused = Self.utterance("refused")
        let queued = Self.utterance("queued")
        let ears = OwnerEars()
        weak var freedKeeper: SynthesizerKeeper?
        // A pool, so nothing an Objective-C call left in the test's own pool keeps the keeper.
        autoreleasepool {
            let keeper = SynthesizerKeeper()
            keeper.owner = ears
            keeper.attach(system)
            keeper.speak(refused, on: system)
            keeper.speak(queued, on: system)
            report(.start, of: refused, on: system)
            report(.cancel, of: refused, on: system)
            XCTAssertFalse(keeper.holdsAnything(on: system), "what a synthesizer the system cancelled never speaks is still held")
            keeper.letGoAsTheOwnerGoes()
            freedKeeper = keeper
        }

        XCTAssertNil(freedKeeper, "the keeper outlived its owner, holding what a cancelled synthesizer never speaks")
        XCTAssertEqual(system.stops, 0, "a synthesizer was stopped with nothing left to stop")
        XCTAssertEqual(ears.heard, ["start refused", "cancel refused"])
    }

    /// No cancel follows when the speaking utterance finished just as
    /// the stop cleared the queue. Count both objects before and after
    /// that finish, without another report to release them.
    func testAFinishRacingAStopFreesTheAbandonedSystemAndKeeper() {
        weak var heldSystem: SilentSystemSynthesizer?
        weak var heldKeeper: SynthesizerKeeper?
        autoreleasepool {
            let keeper = SynthesizerKeeper()
            let system = SilentSystemSynthesizer()
            heldSystem = system
            heldKeeper = keeper
            keeper.attach(system)
            let first = Self.utterance("speaking")
            keeper.speak(first, on: system)
            keeper.speak(Self.utterance("queued"), on: system)
            report(.start, of: first, on: system)
            system.takesStops = true
            keeper.letGoAsTheOwnerGoes()
            XCTAssertTrue(keeper.holdsAnything(on: system))
            report(.finish, of: first, on: system)
            XCTAssertFalse(keeper.holdsAnything(on: system), "The stop took the rest of the queue")
        }
        waitForMainQueueTurn()
        XCTAssertNil(heldSystem, "The keeper retained one synthesizer instead of none")
        XCTAssertNil(heldKeeper)
    }

    /// A stop as the reader closes can clear the next passage before
    /// the first stop reports. A late word must still get a stop even
    /// after the first cancel releases the whole abandoned queue.
    func testClosingBeforeTheFirstCancelGuardsALateWordWithoutKeepingTheSecondStop() {
        let keeper = SynthesizerKeeper()
        let system = SilentSystemSynthesizer()
        keeper.attach(system)
        system.takesStops = true
        let first = Self.utterance("first")
        let next = Self.utterance("next")
        keeper.speak(first, on: system)
        XCTAssertTrue(keeper.stop(system, at: .immediate))
        keeper.speak(next, on: system)
        keeper.letGoAsTheOwnerGoes()
        XCTAssertEqual(system.stops, 2)
        XCTAssertTrue(keeper.holdsAnything(on: system))
        report(.cancel, of: first, on: system)
        XCTAssertFalse(keeper.holdsAnything(on: system))
        report(.word, of: next, on: system)
        XCTAssertEqual(system.stops, 3)
        XCTAssertNil(system.delegate)
        report(.cancel, of: next, on: system)
    }

    /// A finish for the first stop must not end a second stop's work or
    /// a new utterance. The live owner hears each report exactly once.
    func testAFinishRacingAStopReleasesOnlyThatStopsQueue() {
        let keeper = SynthesizerKeeper()
        let system = SilentSystemSynthesizer()
        let ears = OwnerEars()
        keeper.owner = ears
        keeper.attach(system)
        system.takesStops = true
        let first = Self.utterance("first")
        let second = Self.utterance("second")
        let live = Self.utterance("live")
        keeper.speak(first, on: system)
        keeper.speak(Self.utterance("queued"), on: system)
        XCTAssertTrue(keeper.stop(system, at: .immediate))
        keeper.speak(second, on: system)
        XCTAssertTrue(keeper.stop(system, at: .immediate))
        keeper.speak(live, on: system)
        report(.finish, of: first, on: system)
        report(.cancel, of: second, on: system)
        XCTAssertTrue(keeper.holdsAnything(on: system))
        report(.start, of: live, on: system)
        report(.finish, of: live, on: system)
        XCTAssertEqual(system.stops, 2)
        XCTAssertEqual(ears.heard, ["finish first", "cancel second", "start live", "finish live"])
        XCTAssertFalse(keeper.holdsAnything(on: system))
        keeper.letGoAsTheOwnerGoes()
    }

    /// A queued start can already be on its way when the previous
    /// finish arrives. The delegate must stop it even if the owner has
    /// gone and the original keeper is no longer holding that queue.
    func testAFinishFromBeforeTheStopEndsOnlyWhatCameBefore() throws {
        let system = SilentSystemSynthesizer()
        let speaking = Self.utterance("speaking")
        let queued = Self.utterance("queued")
        let keeper = SynthesizerKeeper()
        keeper.attach(system)
        keeper.speak(speaking, on: system)
        keeper.speak(queued, on: system)
        system.takesStops = true
        keeper.letGoAsTheOwnerGoes()

        report(.finish, of: speaking, on: system)
        XCTAssertNotNil(system.delegate, "No one remains to stop the late start")
        report(.start, of: queued, on: system)
        XCTAssertEqual(system.stops, 2, "the start of the queued utterance was not stopped")
        report(.cancel, of: queued, on: system)

        XCTAssertFalse(keeper.holdsAnything(on: system))
        XCTAssertNil(system.delegate)
    }

    /// Reports of a synthesizer the owner never handed through the keeper,
    /// as the speech service's while it lives, reach the owner, all of them.
    func testReportsOfWhatTheKeeperDoesNotHoldReachTheOwner() throws {
        let system = SilentSystemSynthesizer()
        let first = Self.utterance("first")
        let keeper = SynthesizerKeeper()
        let ears = OwnerEars()
        keeper.owner = ears
        keeper.attach(system)

        for report in [Report.start, .word, .pause, .resume, .cancel] {
            self.report(report, of: first, on: system)
        }

        XCTAssertEqual(ears.heard, ["start first", "word first", "pause first", "continue first", "cancel first"])
        XCTAssertEqual(system.stops, 0)
        XCTAssertTrue(system.delegate === keeper)
    }

    // MARK: - Helpers

    /// Whether `keeper` is still there, failing the test with `message` when
    /// it is not. A test that frees the keeper's owner ends at that failure,
    /// before it reads the synthesizer's delegate: a system synthesizer does
    /// not clear a delegate that has been freed, and reading it then crashed
    /// the process (SIGSEGV, in a check outside the suite on macOS 27.2,
    /// December 18, 2026), which would take the test host and the tests
    /// after this one with it.
    private func keeperStayed(
        _ keeper: SynthesizerKeeper?,
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        XCTAssertNotNil(keeper, message, file: file, line: line)
        return keeper != nil
    }

    /// What a synthesizer reports of an utterance.
    private enum Report {
        case start, word, pause, resume, finish, cancel
    }

    /// Tell `system`'s delegate that `utterance` did `report`, as the
    /// synthesizer does, on the main thread. A synthesizer whose delegate was
    /// cleared tells no one.
    private func report(_ report: Report, of utterance: AVSpeechUtterance, on system: AVSpeechSynthesizer) {
        let delegate = system.delegate
        switch report {
        case .start: delegate?.speechSynthesizer?(system, didStart: utterance)
        case .word:
            delegate?.speechSynthesizer?(system, willSpeakRangeOfSpeechString: NSRange(location: 0, length: 1), utterance: utterance)
        case .pause: delegate?.speechSynthesizer?(system, didPause: utterance)
        case .resume: delegate?.speechSynthesizer?(system, didContinue: utterance)
        case .finish: delegate?.speechSynthesizer?(system, didFinish: utterance)
        case .cancel: delegate?.speechSynthesizer?(system, didCancel: utterance)
        }
    }

    /// An utterance of `text`, which the reports name it by.
    private static func utterance(_ text: String) -> AVSpeechUtterance {
        AVSpeechUtterance(string: text)
    }
}

// MARK: - Synthesizers That Play Nothing

/// A system synthesizer that plays nothing: it keeps what it is handed and
/// counts the stops it is sent, each answered as the test says, as a real
/// one refuses a stop sent before its start and takes one sent after.
final class SilentSystemSynthesizer: AVSpeechSynthesizer {
    /// Every utterance it was handed, in order.
    private(set) var handed: [AVSpeechUtterance] = []
    /// How many stops it was sent.
    private(set) var stops = 0
    /// Whether it takes each stop sent: false, as before a start, by default.
    var takesStops = false

    override func speak(_ utterance: AVSpeechUtterance) {
        handed.append(utterance)
    }

    override func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        stops += 1
        return takesStops
    }
}

/// Makes the silent system synthesizers a `StoppableSynthesizer` speaks
/// through, and keeps each.
private final class SilentSystemSynthesizers {
    /// Every synthesizer made, in order.
    private(set) var made: [SilentSystemSynthesizer] = []

    /// A fresh silent synthesizer.
    func make() -> AVSpeechSynthesizer {
        let synthesizer = SilentSystemSynthesizer()
        made.append(synthesizer)
        return synthesizer
    }
}

/// The owner's delegate: what it hears, in order, each as the report's kind
/// and the utterance's text ("start first"). `@unchecked Sendable`, as a
/// synthesizer's delegate must be: it is used on the main thread only.
private final class OwnerEars: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    /// Everything heard, oldest first.
    private(set) var heard: [String] = []

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        heard.append("start \(utterance.speechString)")
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        heard.append("word \(utterance.speechString)")
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        heard.append("pause \(utterance.speechString)")
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        heard.append("continue \(utterance.speechString)")
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        heard.append("finish \(utterance.speechString)")
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        heard.append("cancel \(utterance.speechString)")
    }
}
