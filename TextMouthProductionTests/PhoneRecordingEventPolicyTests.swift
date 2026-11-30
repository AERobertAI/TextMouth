import XCTest
@testable import TextMouth

/// What the iPhone's Record screen does about each thing the system does to
/// the audio (FR53, phase R1; `PhoneRecordingEventPolicy`): a call pauses the
/// take and keeps it, and nothing ever resumes it but the listener (the
/// user's answer 15 of November 27, 2026); a microphone that leaves pauses
/// it; any other change of hardware has capture started again. The policy
/// uses no iOS-only API, so every answer is tested here, on the Mac.
final class PhoneRecordingEventPolicyTests: XCTestCase {

    /// The policy's answer.
    private func response(
        to event: PhoneAudioEvent,
        take: PhoneRecordingTake,
        microphone: Bool = true
    ) -> PhoneRecordingResponse {
        PhoneRecordingEventPolicy.response(to: event, take: take, microphoneIsAvailable: microphone)
    }

    // MARK: - Interruptions

    /// A call that begins while recording pauses the take, to be said when
    /// the call ends; a take already paused, and no take, need nothing.
    func testAnInterruptionPausesATakeThatIsRecording() {
        XCTAssertEqual(response(to: .interruptionBegan(becauseRouteDisconnected: false), take: .recording), .pauseForInterruption)
        XCTAssertEqual(response(to: .interruptionBegan(becauseRouteDisconnected: false), take: .paused), .nothing)
        XCTAssertEqual(response(to: .interruptionBegan(becauseRouteDisconnected: false), take: .none), .nothing)
    }

    /// An interruption whose reason is a route that went away is the
    /// microphone leaving, said as that, when the microphone is gone; with
    /// the microphone still there it is an interruption like any other.
    func testAnInterruptionForALostRouteIsALostMicrophone() {
        let lostRoute = PhoneAudioEvent.interruptionBegan(becauseRouteDisconnected: true)
        XCTAssertEqual(response(to: lostRoute, take: .recording, microphone: false), .pauseForLostMicrophone)
        XCTAssertEqual(response(to: lostRoute, take: .recording, microphone: true), .pauseForInterruption)
        XCTAssertEqual(response(to: lostRoute, take: .paused, microphone: false), .nothing)
    }

    /// The end of an interruption never resumes a take, whether or not the
    /// system suggests it: it is only said, for a take that is paused. A
    /// take that never paused for it, as one starting when it began, has
    /// capture looked at, which starts again only capture that stopped.
    func testTheEndOfAnInterruptionNeverResumes() {
        for shouldResume in [true, false] {
            let ended = PhoneAudioEvent.interruptionEnded(shouldResume: shouldResume)
            XCTAssertEqual(response(to: ended, take: .paused), .sayInterruptionEnded)
            XCTAssertEqual(response(to: ended, take: .recording), .recoverAfterInterruption)
            XCTAssertEqual(response(to: ended, take: .none), .nothing)
        }
    }

    /// No event of any kind resumes a paused take, or starts one.
    func testNothingTheSystemDoesResumesOrStartsATake() {
        var events: [PhoneAudioEvent] = [
            .interruptionBegan(becauseRouteDisconnected: false),
            .interruptionBegan(becauseRouteDisconnected: true),
            .interruptionEnded(shouldResume: true),
            .interruptionEnded(shouldResume: false),
            .engineConfigurationChanged,
            .mediaServicesReset,
        ]
        events += PhoneAudioRouteChangeReason.allCases.map(PhoneAudioEvent.routeChanged)
        for event in events {
            for microphone in [true, false] {
                XCTAssertEqual(response(to: event, take: .none, microphone: microphone), .nothing, "\(event) with no take")
                let paused = response(to: event, take: .paused, microphone: microphone)
                XCTAssertTrue([.nothing, .sayInterruptionEnded].contains(paused), "\(event) on a paused take gave \(paused)")
            }
        }
    }

    // MARK: - The Hardware Changing

    /// A device leaving or arriving while recording: the take is paused and
    /// kept when its own microphone has gone, and otherwise capture is
    /// started again, since the audio engine stops itself over new hardware.
    func testAChangeOfHardwareGoesOnOrPausesForALostMicrophone() {
        let reasons: [PhoneAudioRouteChangeReason] = [
            .oldDeviceUnavailable, .noSuitableRouteForCategory, .newDeviceAvailable, .wakeFromSleep, .routeConfigurationChange,
        ]
        for reason in reasons {
            XCTAssertEqual(response(to: .routeChanged(reason), take: .recording, microphone: true), .recoverCapture, "\(reason)")
            XCTAssertEqual(response(to: .routeChanged(reason), take: .recording, microphone: false), .pauseForLostMicrophone, "\(reason)")
        }
        XCTAssertEqual(response(to: .engineConfigurationChanged, take: .recording, microphone: true), .recoverCapture)
        XCTAssertEqual(response(to: .engineConfigurationChanged, take: .recording, microphone: false), .pauseForLostMicrophone)
    }

    /// A change of hardware while a take is still starting has capture
    /// looked at once it has started, whichever microphone is there: the
    /// engine can stop itself in that moment. The screen's own change of
    /// category touches nothing.
    func testAChangeOfHardwareWhileATakeStartsIsLookedAtOnceItHasStarted() {
        for microphone in [true, false] {
            XCTAssertEqual(response(to: .engineConfigurationChanged, take: .starting, microphone: microphone), .recoverCapture)
            XCTAssertEqual(response(to: .routeChanged(.newDeviceAvailable), take: .starting, microphone: microphone), .recoverCapture)
            XCTAssertEqual(response(to: .routeChanged(.oldDeviceUnavailable), take: .starting, microphone: microphone), .recoverCapture)
            XCTAssertEqual(response(to: .routeChanged(.categoryChange), take: .starting, microphone: microphone), .nothing)
        }
        XCTAssertEqual(PhoneRecordingTake.allCases.count, 4, "a new state of a take needs its answers here")
    }

    /// An interruption or a reset of the media services that comes while a
    /// take is starting is never dropped: the take would count as recording
    /// over stopped capture. Once it has started, an interruption still in
    /// force pauses it, a reset pauses it if its capture stopped, and an
    /// interruption that ended has capture looked at. A route that went away
    /// with the microphone is a change of hardware, as it is said while
    /// recording.
    func testAnInterruptionOrAResetWhileATakeStartsIsActedOnOnceItHasStarted() {
        for microphone in [true, false] {
            XCTAssertEqual(
                response(to: .interruptionBegan(becauseRouteDisconnected: false), take: .starting, microphone: microphone),
                .pauseOnceStartedIfStillInterrupted
            )
            for shouldResume in [true, false] {
                XCTAssertEqual(
                    response(to: .interruptionEnded(shouldResume: shouldResume), take: .starting, microphone: microphone),
                    .recoverAfterInterruption
                )
            }
            XCTAssertEqual(response(to: .mediaServicesReset, take: .starting, microphone: microphone), .pauseOnceStartedIfCaptureStopped)
        }
        let lostRoute = PhoneAudioEvent.interruptionBegan(becauseRouteDisconnected: true)
        XCTAssertEqual(response(to: lostRoute, take: .starting, microphone: true), .pauseOnceStartedIfStillInterrupted)
        XCTAssertEqual(response(to: lostRoute, take: .starting, microphone: false), .recoverCapture)
    }

    /// The Record screen's own change of the session's category, an
    /// override, and a change with no reason do nothing to a take.
    func testACategoryChangeDoesNothing() {
        for reason in [PhoneAudioRouteChangeReason.categoryChange, .override, .unknown] {
            for microphone in [true, false] {
                XCTAssertEqual(response(to: .routeChanged(reason), take: .recording, microphone: microphone), .nothing, "\(reason)")
            }
        }
    }

    /// Every reason for a route change is decided: a reason added later
    /// must be given an answer here.
    func testEveryRouteChangeReasonIsDecided() {
        XCTAssertEqual(PhoneAudioRouteChangeReason.allCases.count, 8)
    }

    /// A restart of the system's media services kills every audio object and
    /// has no end to wait for: the take is paused and that is said at once.
    func testAMediaResetPausesAndSaysSoAtOnce() {
        XCTAssertEqual(response(to: .mediaServicesReset, take: .recording), .pauseAndSayInterrupted)
        XCTAssertEqual(response(to: .mediaServicesReset, take: .paused), .nothing)
    }

    // MARK: - Saying Why a Take Is Paused

    /// Why a take is paused is said, as the interruption ends or as the
    /// listener comes back to TextMouth, only for a take an interruption
    /// paused, and only when that pause was not said yet (the user's answer
    /// 20 of November 29, 2026: another app that begins to play pauses the
    /// take with no end to wait for). The listener's own pause and a lost
    /// microphone were said at once, in their own sentences; a take that
    /// records, and no take, have nothing to say. Nothing is said while
    /// TextMouth is not the active app, where VoiceOver would not speak it.
    func testOnlyAnInterruptionsPauseIsSaidAndOnce() {
        XCTAssertTrue(PhoneRecordingEventPolicy.saysWhyPaused(.byInterruption, alreadySaid: false, appIsActive: true))
        XCTAssertFalse(
            PhoneRecordingEventPolicy.saysWhyPaused(.byInterruption, alreadySaid: true, appIsActive: true),
            "said twice"
        )
        XCTAssertFalse(
            PhoneRecordingEventPolicy.saysWhyPaused(.byInterruption, alreadySaid: false, appIsActive: false),
            "said while TextMouth was not the active app"
        )
        for pause in [PhoneRecordingPause.none, .byListener, .byLostMicrophone] {
            for alreadySaid in [false, true] {
                for appIsActive in [false, true] {
                    XCTAssertFalse(
                        PhoneRecordingEventPolicy.saysWhyPaused(pause, alreadySaid: alreadySaid, appIsActive: appIsActive),
                        "\(pause), alreadySaid \(alreadySaid), appIsActive \(appIsActive)"
                    )
                }
            }
        }
        XCTAssertEqual(PhoneRecordingPause.allCases.count, 4, "a new kind of pause needs its answer here")
    }

    // MARK: - One Disconnect, Three Notices

    /// One disconnect gives an interruption, a route change, and the
    /// engine's own notice, in no stated order: whichever comes first pauses
    /// the take, and the others, finding it paused, do nothing more.
    func testTheNoticesOfOneDisconnectPauseOnce() {
        let notices: [PhoneAudioEvent] = [
            .interruptionBegan(becauseRouteDisconnected: true),
            .routeChanged(.oldDeviceUnavailable),
            .engineConfigurationChanged,
        ]
        for first in notices {
            XCTAssertEqual(response(to: first, take: .recording, microphone: false), .pauseForLostMicrophone, "\(first) first")
            for later in notices where later != first {
                XCTAssertEqual(response(to: later, take: .paused, microphone: false), .nothing, "\(later) after \(first)")
            }
        }
    }
}
