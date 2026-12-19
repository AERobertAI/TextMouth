import XCTest
@testable import TextMouth

/// What the iPhone does for each thing the system does to its audio, and that
/// each answer holds however the events of one disconnect are ordered.
final class PhoneAudioEventPolicyTests: XCTestCase {
    // MARK: - Session ownership for sounds

    /// A preview, summary and closing cue share one mixing activation.
    /// Whichever finishes last releases it, exactly once.
    func testIdleCuesBorrowOneMixAndRetryFailedConfiguration() {
        var policy = PhoneCuePolicy()
        let preview = UUID(), summary = UUID(), closing = UUID()
        XCTAssertFalse(policy.begin(preview, recording: false, interrupted: false, inCall: false) { false })
        XCTAssertFalse(policy.ended(preview))
        var starts = 0
        for id in [preview, summary, closing] {
            XCTAssertTrue(policy.begin(id, recording: false, interrupted: false, inCall: false) {
                starts += 1
                return true
            })
        }
        XCTAssertEqual(starts, 1)
        XCTAssertFalse(policy.ended(summary))
        XCTAssertFalse(policy.ended(preview))
        XCTAssertTrue(policy.ended(closing))
        XCTAssertFalse(policy.ended(closing))
    }

    /// A playing or paused book keeps its category and its session until
    /// the actual exit, including when Play races a previous preview.
    func testBookTakesOwnershipFromPreviewOrPendingExit() throws {
        var policy = PhoneCuePolicy()
        let preview = UUID()
        XCTAssertTrue(policy.begin(preview, recording: false, interrupted: false, inCall: false) { true })
        policy.bookBegan()
        XCTAssertFalse(policy.ended(preview))
        let pause = UUID()
        XCTAssertTrue(policy.begin(pause, recording: false, interrupted: false, inCall: false) { false })
        XCTAssertFalse(policy.ended(pause))
        let old = try XCTUnwrap(policy.beginExit())
        XCTAssertNil(policy.beginExit())
        XCTAssertFalse(policy.begin(UUID(), recording: false, interrupted: false, inCall: false) { true })
        policy.bookBegan()
        XCTAssertFalse(policy.finishExit(old, bookWaiting: false))
        let waiting = try XCTUnwrap(policy.beginExit())
        XCTAssertFalse(policy.finishExit(waiting, bookWaiting: true))
        XCTAssertTrue(policy.bookActive)
        let idle = try XCTUnwrap(policy.beginExit())
        XCTAssertTrue(policy.finishExit(idle, bookWaiting: false))
        XCTAssertFalse(policy.bookActive)
    }

    /// An exit already stopping the last cue can't leave the mix active
    /// if a book begins waiting, or hand it live to a recorder.
    func testMixIsReleasedEvenIfAnotherRequestArrivesDuringStop() throws {
        var policy = PhoneCuePolicy()
        let id = UUID()
        XCTAssertTrue(policy.begin(id, recording: false, interrupted: false, inCall: false) { true })
        let exit = try XCTUnwrap(policy.beginExit())
        XCTAssertFalse(policy.ended(id))
        XCTAssertTrue(policy.finishExit(exit, bookWaiting: true))
        XCTAssertFalse(policy.takeForRecording())
        XCTAssertTrue(policy.begin(id, recording: false, interrupted: false, inCall: false) { true })
        let old = try XCTUnwrap(policy.beginExit())
        XCTAssertTrue(policy.takeForRecording())
        XCTAssertFalse(policy.finishExit(old, bookWaiting: false))
        XCTAssertFalse(policy.ended(id))
        policy.bookBegan()
        XCTAssertFalse(policy.takeForRecording())
        XCTAssertFalse(policy.bookActive)
    }

    /// Neither an incoming interruption nor a call already in progress
    /// may activate audio. A recording supersedes even a queued exit.
    func testCallsAndRecordingBlockCuesAndForgetOldCompletions() throws {
        var policy = PhoneCuePolicy()
        let old = UUID()
        XCTAssertTrue(policy.begin(old, recording: false, interrupted: false, inCall: false) { true })
        let exit = try XCTUnwrap(policy.beginExit())
        policy.reset()
        XCTAssertFalse(policy.finishExit(exit, bookWaiting: false))
        XCTAssertFalse(policy.ended(old))
        for active in [false, true] {
            if active { policy.bookBegan() }
            XCTAssertFalse(policy.begin(UUID(), recording: true, interrupted: false, inCall: false) { true })
            XCTAssertFalse(policy.begin(UUID(), recording: false, interrupted: true, inCall: false) { true })
            XCTAssertFalse(policy.begin(UUID(), recording: false, interrupted: false, inCall: true) { true })
        }
    }

    /// A call blocks sound until it ends or Play takes the session.
    /// A reset rebuilds the audio objects and has no end notification.
    func testOnlyAnOutstandingInterruptionBlocksCues() {
        var policy = PhoneAudioEventPolicy()
        let call = PhoneAudioEvent.interruptionBegan(becauseRouteDisconnected: false)
        _ = policy.respond(to: call, bookCountsAsPlaying: false)
        XCTAssertTrue(policy.blocksCues)
        _ = policy.respond(to: .interruptionEnded(shouldResume: false), bookCountsAsPlaying: false)
        XCTAssertFalse(policy.blocksCues)
        _ = policy.respond(to: call, bookCountsAsPlaying: false)
        policy.activationSucceeded()
        XCTAssertFalse(policy.blocksCues)
        _ = policy.respond(to: call, bookCountsAsPlaying: false)
        _ = policy.respond(to: .mediaServicesReset, bookCountsAsPlaying: false)
        XCTAssertTrue(policy.isInterrupted)
        XCTAssertFalse(policy.blocksCues)
    }

    // MARK: - Interruptions

    func testAnInterruptionOfAPlayingBookPausesAndSaves() {
        var policy = PhoneAudioEventPolicy()
        XCTAssertEqual(policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true), .pauseAndSave)
        XCTAssertTrue(policy.wasPlayingWhenInterrupted)
        XCTAssertTrue(policy.isInterrupted)
    }

    func testAnInterruptionOfAPausedBookDoesNothing() {
        var policy = PhoneAudioEventPolicy()
        XCTAssertEqual(policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: false), .nothing)
        XCTAssertFalse(policy.wasPlayingWhenInterrupted)
        XCTAssertTrue(policy.isInterrupted, "a cancel during it is still the interruption's")
    }

    func testTheEndWithShouldResumePlaysOnTheBookTheInterruptionPaused() {
        var policy = PhoneAudioEventPolicy()
        _ = policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true)
        XCTAssertEqual(policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .resume)
        XCTAssertFalse(policy.isInterrupted)
        XCTAssertFalse(policy.wasPlayingWhenInterrupted)
    }

    func testTheEndWithoutShouldResumeLeavesTheBookPausedUntilPlay() {
        var policy = PhoneAudioEventPolicy()
        _ = policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true)
        XCTAssertEqual(policy.respond(to: .interruptionEnded(shouldResume: false), bookCountsAsPlaying: false), .nothing)
        XCTAssertFalse(policy.isInterrupted)
        XCTAssertEqual(
            policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .nothing,
            "a later end of the same interruption plays nothing"
        )
    }

    /// F24: a book the listener paused before a call never starts as it ends.
    func testABookPausedBeforeTheCallStaysPausedAfterIt() {
        var policy = PhoneAudioEventPolicy()
        _ = policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: false)
        XCTAssertEqual(policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .nothing)
    }

    func testAnEndWithNoBeginningPlaysNothing() {
        var policy = PhoneAudioEventPolicy()
        XCTAssertEqual(policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .nothing)
    }

    func testABookPlayingAgainByTheEndIsLeftAsItIs() {
        var policy = PhoneAudioEventPolicy()
        _ = policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true)
        XCTAssertEqual(policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: true), .nothing)
    }

    func testASecondBeginningOfTheSameInterruptionChangesNothing() {
        var policy = PhoneAudioEventPolicy()
        _ = policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true)
        XCTAssertEqual(policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: false), .nothing)
        XCTAssertTrue(policy.wasPlayingWhenInterrupted, "the first beginning paused the book, so its end still plays it on")
        XCTAssertEqual(policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .resume)
    }

    /// Siri's Pause during the interruption: Apple's guide says to honor it.
    func testAPauseFromTheListenerDuringTheInterruptionKeepsTheBookPaused() {
        var policy = PhoneAudioEventPolicy()
        _ = policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true)
        policy.listenerPaused()
        XCTAssertEqual(policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .nothing)
    }

    /// An end isn't guaranteed: a Play that activates the session takes the
    /// audio back, and a late end then plays nothing.
    func testAnActivationEndsTheInterruptionAndALateEndChangesNothing() {
        var policy = PhoneAudioEventPolicy()
        _ = policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true)
        policy.activationSucceeded()
        XCTAssertFalse(policy.isInterrupted)
        XCTAssertEqual(policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .nothing)
    }

    // MARK: - One disconnect, two events, either order

    func testRouteLossThenItsInterruption() {
        var policy = PhoneAudioEventPolicy()
        XCTAssertEqual(policy.respond(to: .routeChanged(.oldDeviceUnavailable), bookCountsAsPlaying: true), .pauseForLostRoute)
        XCTAssertEqual(policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: false), .nothing)
        XCTAssertEqual(
            policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .nothing,
            "the book must not play on through the speaker"
        )
    }

    func testInterruptionThenItsRouteLoss() {
        var policy = PhoneAudioEventPolicy()
        XCTAssertEqual(policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true), .pauseAndSave)
        XCTAssertEqual(policy.respond(to: .routeChanged(.oldDeviceUnavailable), bookCountsAsPlaying: false), .noteLostRoute)
        XCTAssertEqual(
            policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .nothing,
            "the book must not play on through the speaker"
        )
    }

    func testAnInterruptionForADisconnectedRouteIsARouteLoss() {
        var policy = PhoneAudioEventPolicy()
        XCTAssertEqual(policy.respond(to: .interruptionBegan(becauseRouteDisconnected: true), bookCountsAsPlaying: true), .pauseForLostRoute)
        XCTAssertTrue(policy.isInterrupted)
        XCTAssertEqual(policy.respond(to: .routeChanged(.oldDeviceUnavailable), bookCountsAsPlaying: false), .noteLostRoute)
        XCTAssertEqual(policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .nothing)
    }

    func testARouteLossOfAPausedBookOnlyNotesIt() {
        var policy = PhoneAudioEventPolicy()
        XCTAssertEqual(policy.respond(to: .routeChanged(.oldDeviceUnavailable), bookCountsAsPlaying: false), .noteLostRoute)
    }

    // MARK: - Route changes by reason

    func testEveryRouteChangeReasonHasItsResponse() {
        let expected: [PhoneAudioRouteChangeReason: (playing: PhoneAudioResponse, paused: PhoneAudioResponse)] = [
            .unknown: (.nothing, .nothing),
            .newDeviceAvailable: (.invalidateBackend, .invalidateBackend),
            .oldDeviceUnavailable: (.pauseForLostRoute, .noteLostRoute),
            .categoryChange: (.nothing, .nothing),
            .override: (.nothing, .nothing),
            .wakeFromSleep: (.invalidateBackend, .invalidateBackend),
            .noSuitableRouteForCategory: (.pauseForLostRoute, .noteLostRoute),
            .routeConfigurationChange: (.invalidateBackend, .invalidateBackend),
        ]
        XCTAssertEqual(Set(expected.keys), Set(PhoneAudioRouteChangeReason.allCases), "every reason is pinned")
        for (reason, responses) in expected {
            var playing = PhoneAudioEventPolicy()
            XCTAssertEqual(playing.respond(to: .routeChanged(reason), bookCountsAsPlaying: true), responses.playing, "\(reason) playing")
            var paused = PhoneAudioEventPolicy()
            XCTAssertEqual(paused.respond(to: .routeChanged(reason), bookCountsAsPlaying: false), responses.paused, "\(reason) paused")
        }
    }

    /// Apple: a media app "should not" pause for an override.
    func testAnOverrideDoesNothingEvenDuringAnInterruption() {
        var policy = PhoneAudioEventPolicy()
        _ = policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true)
        XCTAssertEqual(policy.respond(to: .routeChanged(.override), bookCountsAsPlaying: false), .nothing)
        XCTAssertEqual(
            policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .resume,
            "an override takes nothing away from the interruption's end"
        )
    }

    func testANewDeviceDuringAnInterruptionLeavesItsEndAlone() {
        var policy = PhoneAudioEventPolicy()
        _ = policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true)
        XCTAssertEqual(policy.respond(to: .routeChanged(.newDeviceAvailable), bookCountsAsPlaying: false), .invalidateBackend)
        XCTAssertEqual(policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .resume)
    }

    // MARK: - The engine and media services

    func testTheEnginesConfigurationChangeIsANaturalBreakWhilePlaying() {
        var policy = PhoneAudioEventPolicy()
        XCTAssertEqual(policy.respond(to: .engineConfigurationChanged, bookCountsAsPlaying: true), .restartFromPlace)
        XCTAssertEqual(policy.respond(to: .engineConfigurationChanged, bookCountsAsPlaying: false), .invalidateBackend)
        XCTAssertFalse(policy.isInterrupted)
    }

    func testAMediaResetRebuildsAndNeverResumesByItself() {
        var policy = PhoneAudioEventPolicy()
        _ = policy.respond(to: .interruptionBegan(becauseRouteDisconnected: false), bookCountsAsPlaying: true)
        XCTAssertEqual(policy.respond(to: .mediaServicesReset, bookCountsAsPlaying: false), .rebuildAudioObjects)
        XCTAssertTrue(policy.isInterrupted, "a cancel from the reset is no refusal")
        XCTAssertEqual(
            policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false), .nothing,
            "Apple: don't restart playback until the user initiates it"
        )
    }

    func testAMediaResetWhilePlayingRebuildsToo() {
        var policy = PhoneAudioEventPolicy()
        XCTAssertEqual(policy.respond(to: .mediaServicesReset, bookCountsAsPlaying: true), .rebuildAudioObjects)
        policy.activationSucceeded()
        XCTAssertFalse(policy.isInterrupted)
    }

    func testTheEngineRestartWaitsAMomentForTheRouteChange() {
        XCTAssertGreaterThan(PhoneAudioEventPolicy.engineRestartDelay, 0)
        XCTAssertLessThanOrEqual(PhoneAudioEventPolicy.engineRestartDelay, 0.5, "short enough not to be heard as a gap")
    }
}
