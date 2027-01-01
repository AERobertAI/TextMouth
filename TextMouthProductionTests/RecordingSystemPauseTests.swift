import XCTest
@testable import TextMouth

/// What the iPhone asks of the shared recorder and Record screen model
/// (FR53, phase R1), with a capture backend that needs no microphone: a take
/// the system pauses, for a call or a lost microphone, is kept and says why;
/// it resumes only when asked; a Resume that cannot start capture yet leaves
/// it paused and says so; and the screen's first button, its level, and its
/// words on the iPhone. The decisions are shared code, so they are tested on
/// the Mac.
@MainActor
final class RecordingSystemPauseTests: XCTestCase {

    /// What a paused-by-a-call take says, with two seconds recorded.
    private let interrupted = "A call or another app interrupted the recording. It's paused with 2 seconds kept."

    /// A recorder over `backend`, recording into a folder of the test's own.
    private func makeService(
        backend: any RecordingCaptureBackend,
        permission: AudioInputPermission = FakeMicrophonePermission(.authorized).permission
    ) throws -> RecordingService {
        RecordingService(
            backend: backend,
            permission: permission,
            takesFolder: try RecordingAudioFixtures.makeTakesFolder(for: self),
            pollInterval: nil
        )
    }

    // MARK: - The Recorder

    /// A Resume whose capture cannot start again, as during a call, leaves
    /// the take paused with what it holds, and says it did not resume; the
    /// next Resume goes on.
    func testAResumeThatFailsLeavesTheTakePaused() async throws {
        let backend = FakeCaptureBackend()
        let service = try makeService(backend: backend)
        await service.start(from: TestMicrophones.builtIn)
        await backend.record(seconds: 2)
        await service.pause()
        await backend.failResumes(with: RecordingCaptureError.didNotStart("the session is interrupted"))

        let refused = await service.resume()

        XCTAssertFalse(refused)
        XCTAssertEqual(service.state, .paused)
        XCTAssertEqual(service.elapsed, 2, accuracy: 0.001)

        await backend.failResumes(with: nil)
        let resumed = await service.resume()
        XCTAssertTrue(resumed)
        XCTAssertEqual(service.state, .recording)
    }

    /// Resume says no, and changes nothing, when no take is paused.
    func testResumeWithoutAPausedTakeDoesNothing() async throws {
        let backend = FakeCaptureBackend()
        let service = try makeService(backend: backend)

        let idle = await service.resume()
        XCTAssertFalse(idle)
        await service.start(from: TestMicrophones.builtIn)
        let recording = await service.resume()
        XCTAssertFalse(recording)
        XCTAssertEqual(service.state, .recording)
        let calls = await backend.calls
        XCTAssertEqual(calls, ["start \(TestMicrophones.builtIn.id)"], "the backend was asked to resume a take that was not paused")
    }

    /// After the audio hardware changed under a take, the recorder has the
    /// backend start capture again, and the take goes on recording; when
    /// capture cannot start again, the take is paused and kept.
    func testRecoveringCaptureKeepsRecordingOrPausesTheTake() async throws {
        let backend = FakeCaptureBackend()
        let service = try makeService(backend: backend)
        let idle = await service.recoverCapture()
        XCTAssertEqual(idle, .notRecording, "nothing to recover with no take")

        await service.start(from: TestMicrophones.builtIn)
        await backend.record(seconds: 2)
        let recovered = await service.recoverCapture()
        XCTAssertEqual(recovered, .recording)
        XCTAssertEqual(service.state, .recording)

        await backend.failResumes(with: RecordingCaptureError.didNotStart("no input"))
        let lost = await service.recoverCapture()
        XCTAssertEqual(lost, .pausedForFailure)
        XCTAssertEqual(service.state, .paused)
        XCTAssertEqual(service.elapsed, 2, accuracy: 0.001)
        let calls = await backend.calls
        XCTAssertEqual(calls, ["start \(TestMicrophones.builtIn.id)", "resume", "resume", "pause"])
    }

    // MARK: - A Call

    /// A call pauses the take and keeps it: the reason is shown at once,
    /// said once when the call ends, and the take never resumes by itself
    /// (the user's answer 15 of November 27, 2026).
    func testACallPausesTheTakeAndSaysSoWhenItEnds() async throws {
        let harness = try RecordingWindowHarness(test: self)
        await harness.model.record()
        await harness.backend.record(seconds: 2)
        let saidBefore = harness.announcements.sentences

        await harness.model.pauseForSystem(.interruption)

        XCTAssertEqual(harness.model.service.state, .paused)
        XCTAssertEqual(harness.model.status, interrupted)
        XCTAssertEqual(harness.announcements.sentences, saidBefore, "nothing can be heard during a call, so nothing is said yet")
        // The recorder's own "Paused." comes a turn later, and must not replace the reason.
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(harness.model.status, interrupted)

        harness.model.interruptionEnded()
        XCTAssertEqual(harness.announcements.sentences.last, interrupted)
        harness.model.interruptionEnded()
        XCTAssertEqual(harness.announcements.sentences.filter { $0 == interrupted }.count, 1, "said once")
        XCTAssertEqual(harness.model.service.state, .paused, "the take resumed by itself")
        let calls = await harness.backend.calls
        XCTAssertFalse(calls.contains("resume"))
        XCTAssertEqual(harness.model.closeNeed, .stopOrDiscard, "the take is still the screen's to save")
    }

    /// Why a take is paused is said, as the interruption ends or as the
    /// listener comes back to TextMouth, only for a take an interruption
    /// paused, and only when that pause was not said yet (the user's answer
    /// 20 of November 29, 2026: another app that begins to play pauses the
    /// take with no end to wait for). The listener's own pause and a lost
    /// microphone were said at once, in their own sentences; a take that
    /// records, and no take, have nothing to say. Nothing is said while
    /// TextMouth is not the active app, where VoiceOver would not speak it.
    func testOnlyAnInterruptionsPauseIsSaidAndOnce() {
        typealias Pause = RecordingWindowModel.Pause
        XCTAssertTrue(RecordingWindowModel.saysWhyPaused(.byInterruption, alreadySaid: false, appIsActive: true))
        XCTAssertFalse(
            RecordingWindowModel.saysWhyPaused(.byInterruption, alreadySaid: true, appIsActive: true),
            "said twice"
        )
        XCTAssertFalse(
            RecordingWindowModel.saysWhyPaused(.byInterruption, alreadySaid: false, appIsActive: false),
            "said while TextMouth was not the active app"
        )
        for pause in [Pause.none, .byListener, .byLostMicrophone] {
            for alreadySaid in [false, true] {
                for appIsActive in [false, true] {
                    XCTAssertFalse(
                        RecordingWindowModel.saysWhyPaused(pause, alreadySaid: alreadySaid, appIsActive: appIsActive),
                        "\(pause), alreadySaid \(alreadySaid), appIsActive \(appIsActive)"
                    )
                }
            }
        }
        XCTAssertEqual(Pause.allCases.count, 4, "a new kind of pause needs its answer here")
    }

    /// Another app that begins to play pauses the take with no end to wait
    /// for, so nothing says the interruption is over: the reason, which the
    /// status line shows at once, is said when the listener comes back to
    /// TextMouth, once however often they leave and come back (the user's
    /// answer 20 of November 29, 2026). An end that did arrive later says
    /// nothing more, and the take never resumes by itself.
    func testAnotherAppsPlayingIsSaidWhenTheListenerComesBack() async throws {
        let harness = try RecordingWindowHarness(test: self)
        await harness.model.record()
        await harness.backend.record(seconds: 2)
        XCTAssertEqual(harness.model.currentPause, .none)
        let saidBefore = harness.announcements.sentences

        await harness.model.pauseForSystem(.interruption)
        XCTAssertEqual(harness.model.currentPause, .byInterruption)
        XCTAssertEqual(harness.model.status, interrupted)
        XCTAssertEqual(harness.announcements.sentences, saidBefore, "said while the other app still has the audio")

        harness.model.returnedToApp()
        XCTAssertEqual(harness.announcements.sentences, saidBefore + [interrupted])
        XCTAssertEqual(harness.model.status, interrupted)

        harness.model.returnedToApp()
        harness.model.interruptionEnded()
        harness.model.returnedToApp()
        XCTAssertEqual(harness.announcements.sentences, saidBefore + [interrupted], "said more than once")
        XCTAssertEqual(harness.model.service.state, .paused, "the take resumed by itself")
    }

    /// After a call both moments come, the interruption's end and the app
    /// becoming active, in no stated order: the first says why the take is
    /// paused, and the second nothing. A later interruption of the same take
    /// is a new pause, and is said once again.
    func testACallsEndAndTheReturnSayItOnceBetweenThem() async throws {
        let harness = try RecordingWindowHarness(test: self)
        await harness.model.record()
        await harness.backend.record(seconds: 2)
        await harness.model.pauseForSystem(.interruption)

        harness.model.interruptionEnded()
        harness.model.returnedToApp()
        XCTAssertEqual(harness.announcements.sentences.filter { $0 == interrupted }.count, 1, "the end and the return both said it")

        // Resumed by the listener, then interrupted again.
        await harness.model.togglePause()
        XCTAssertEqual(harness.model.service.state, .recording)
        XCTAssertEqual(harness.model.currentPause, .none)
        harness.model.returnedToApp()
        XCTAssertEqual(harness.announcements.sentences.filter { $0 == interrupted }.count, 1, "said of a take that records")
        await harness.model.pauseForSystem(.interruption)
        harness.model.returnedToApp()
        harness.model.returnedToApp()
        XCTAssertEqual(harness.announcements.sentences.filter { $0 == interrupted }.count, 2, "a second interruption is said once more")
    }

    /// Coming back to TextMouth says nothing with no take, of a take the
    /// listener paused, which said "Paused." itself, of one a lost microphone
    /// paused, which was said at once, or of an interruption that was said at
    /// once because it has no end, as a reset of the media services.
    func testComingBackSaysNothingOfAnyOtherPause() async throws {
        let harness = try RecordingWindowHarness(test: self)
        harness.model.returnedToApp()
        XCTAssertEqual(harness.announcements.sentences.filter { $0 == interrupted }, [])

        // The listener's own pause.
        await harness.model.record()
        await harness.backend.record(seconds: 2)
        await harness.model.togglePause()
        XCTAssertEqual(harness.model.currentPause, .byListener)
        var said = harness.announcements.sentences
        harness.model.returnedToApp()
        XCTAssertEqual(harness.announcements.sentences, said)

        // A lost microphone, said as it left.
        await harness.model.togglePause()
        XCTAssertEqual(harness.model.service.state, .recording)
        await harness.model.pauseForSystem(.lostMicrophone)
        XCTAssertEqual(harness.model.currentPause, .byLostMicrophone)
        said = harness.announcements.sentences
        harness.model.returnedToApp()
        XCTAssertEqual(harness.announcements.sentences, said)

        // An interruption said at once.
        await harness.model.togglePause()
        XCTAssertEqual(harness.model.service.state, .recording)
        await harness.model.pauseForInterruptionWithoutEnd()
        XCTAssertEqual(harness.model.currentPause, .byInterruption)
        said = harness.announcements.sentences
        XCTAssertEqual(said.filter { $0.hasPrefix("A call or another app interrupted the recording.") }.count, 1)
        harness.model.returnedToApp()
        XCTAssertEqual(harness.announcements.sentences, said, "said again on return")
    }

    /// An interruption that ends while TextMouth is not the active app, as a
    /// call that ends with the phone locked, says nothing then: VoiceOver is
    /// taken not to speak what an app in the background posts, so the words
    /// would be spent unheard and the return would find them said. The
    /// reason is said once the listener comes back, and once only. A reset
    /// of the media services while the listener is away waits the same way.
    func testAnEndWhileTheListenerIsAwayIsSaidOnTheirReturn() async throws {
        let harness = try RecordingWindowHarness(test: self)
        await harness.model.record()
        await harness.backend.record(seconds: 2)
        await harness.model.pauseForSystem(.interruption)
        let saidBefore = harness.announcements.sentences

        harness.activity.isActive = false
        harness.model.interruptionEnded()
        XCTAssertEqual(harness.announcements.sentences, saidBefore, "said while TextMouth was not the active app")

        harness.activity.isActive = true
        harness.model.returnedToApp()
        harness.model.returnedToApp()
        XCTAssertEqual(harness.announcements.sentences, saidBefore + [interrupted], "not said once on the return")
        XCTAssertEqual(harness.model.service.state, .paused, "the take resumed by itself")

        // Resumed by the listener, then the media services reset while they are away.
        await harness.model.togglePause()
        XCTAssertEqual(harness.model.service.state, .recording)
        harness.activity.isActive = false
        await harness.model.pauseForInterruptionWithoutEnd()
        XCTAssertEqual(harness.model.currentPause, .byInterruption)
        let sentence = "A call or another app interrupted the recording."
        XCTAssertEqual(
            harness.announcements.sentences.filter { $0.hasPrefix(sentence) }.count, 1,
            "a reset was said while TextMouth was not the active app: \(harness.announcements.sentences)"
        )
        harness.activity.isActive = true
        harness.model.returnedToApp()
        harness.model.returnedToApp()
        XCTAssertEqual(
            harness.announcements.sentences.filter { $0.hasPrefix(sentence) }.count, 2,
            "the reset was not said once on the return: \(harness.announcements.sentences)"
        )
    }

    /// The listener resumes the take when they choose, and the status is
    /// the recording's again; a later pause of their own says only "Paused.".
    func testTheListenerResumesATakeACallPaused() async throws {
        let harness = try RecordingWindowHarness(test: self)
        await harness.model.record()
        await harness.backend.record(seconds: 2)
        await harness.model.pauseForSystem(.interruption)

        await harness.model.togglePause()

        XCTAssertEqual(harness.model.service.state, .recording)
        let recording = await eventually { harness.model.status == "Recording from MacBook Air Microphone." }
        XCTAssertTrue(recording, harness.model.status)
        harness.model.interruptionEnded()
        XCTAssertFalse(harness.announcements.sentences.contains(interrupted), "an interruption the listener resumed from was said over")

        await harness.model.togglePause()
        let paused = await eventually { harness.model.status == "Paused." }
        XCTAssertTrue(paused, harness.model.status)
    }

    /// The end of an interruption says nothing about a take the listener
    /// paused themselves, or when nothing is recording.
    func testAnInterruptionsEndSaysNothingOfTheListenersOwnPause() async throws {
        let harness = try RecordingWindowHarness(test: self)
        harness.model.interruptionEnded()
        await harness.model.pauseForSystem(.interruption)
        XCTAssertEqual(harness.model.service.state, .idle, "an interruption with no take changed the recorder")

        await harness.model.record()
        await harness.model.togglePause()
        let said = harness.announcements.sentences
        harness.model.interruptionEnded()
        // A take already paused is not paused again for the system.
        await harness.model.pauseForSystem(.lostMicrophone)

        XCTAssertEqual(harness.announcements.sentences, said)
        XCTAssertEqual(harness.model.status, "Paused.")
    }

    /// While a call still holds the microphone, Resume says the take cannot
    /// continue yet and leaves it paused; once it can, Resume goes on.
    func testAResumeDuringACallSaysItCannotContinueYet() async throws {
        let harness = try RecordingWindowHarness(test: self)
        await harness.model.record()
        await harness.backend.record(seconds: 2)
        await harness.model.pauseForSystem(.interruption)
        await harness.backend.failResumes(with: RecordingCaptureError.didNotStart("the session is interrupted"))

        await harness.model.togglePause()

        let sentence = "The recording can't continue yet: a call or another app is using the microphone. It stays paused."
        XCTAssertEqual(RecordingWording.couldNotResume, sentence)
        XCTAssertEqual(harness.model.service.state, .paused)
        XCTAssertEqual(harness.announcements.sentences.last, sentence)
        XCTAssertEqual(harness.model.status, sentence)

        await harness.backend.failResumes(with: nil)
        await harness.model.togglePause()
        XCTAssertEqual(harness.model.service.state, .recording)
    }

    // MARK: - A Lost Microphone

    /// The microphone in use going away pauses the take, keeps it, and says
    /// so at once. Resume then goes on with the microphone the system gives,
    /// which the screen shows, without forgetting the one the listener chose.
    func testALostMicrophonePausesTheTakeAndResumeUsesAnother() async throws {
        let harness = try RecordingWindowHarness(test: self, remembered: TestMicrophones.airPods.id)
        await harness.model.record()
        await harness.backend.record(seconds: 2)
        XCTAssertTrue(harness.model.chosenMicrophoneIsConnected)

        // The AirPods go into their case before the catalog reports the change.
        harness.catalog.connected = [TestMicrophones.builtIn]
        harness.catalog.systemDefault = TestMicrophones.builtIn.id
        XCTAssertFalse(harness.model.chosenMicrophoneIsConnected)
        await harness.model.pauseForSystem(.lostMicrophone)

        let sentence = "AirPods Pro was disconnected, so the recording is paused with 2 seconds kept. "
            + "Resume continues with another microphone."
        XCTAssertEqual(harness.model.service.state, .paused)
        XCTAssertEqual(harness.announcements.sentences.last, sentence)
        XCTAssertEqual(harness.model.status, sentence)
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(harness.model.status, sentence, "the recorder's own Paused replaced the reason")

        await harness.model.togglePause()

        XCTAssertEqual(harness.model.service.state, .recording)
        XCTAssertEqual(harness.model.selectedDeviceID, TestMicrophones.builtIn.id)
        XCTAssertTrue(harness.model.chosenMicrophoneIsConnected)
        let recording = await eventually { harness.model.status == "Recording from MacBook Air Microphone." }
        XCTAssertTrue(recording, harness.model.status)
        XCTAssertEqual(
            RecordingInputChoice.preference.read(from: harness.store),
            TestMicrophones.airPods.id,
            "the fallback was remembered in the chosen microphone's place"
        )
    }

    /// A microphone that goes away while the listener has the take paused
    /// pauses nothing. Resume then goes on with the one the system gives,
    /// and the screen names that one, not the one that left, without
    /// forgetting the listener's choice.
    func testAMicrophoneLostWhilePausedIsReplacedOnScreenAtResume() async throws {
        let harness = try RecordingWindowHarness(test: self, remembered: TestMicrophones.airPods.id)
        await harness.model.record()
        await harness.backend.record(seconds: 2)
        await harness.model.togglePause()
        XCTAssertEqual(harness.model.service.state, .paused)

        // The AirPods go into their case while the take is paused.
        harness.catalog.connected = [TestMicrophones.builtIn]
        harness.catalog.systemDefault = TestMicrophones.builtIn.id
        await harness.model.togglePause()

        XCTAssertEqual(harness.model.service.state, .recording)
        XCTAssertEqual(harness.model.selectedDeviceID, TestMicrophones.builtIn.id)
        let recording = await eventually { harness.model.status == "Recording from MacBook Air Microphone." }
        XCTAssertTrue(recording, harness.model.status)
        XCTAssertEqual(
            RecordingInputChoice.preference.read(from: harness.store),
            TestMicrophones.airPods.id,
            "the fallback was remembered in the chosen microphone's place"
        )
    }

    /// After a change of the audio hardware with the microphone still there,
    /// the take goes on and nothing is said; when capture cannot start
    /// again, the take is paused for a lost microphone and that is said.
    func testAHardwareChangeGoesOnOrPausesForALostMicrophone() async throws {
        let harness = try RecordingWindowHarness(test: self)
        await harness.model.recoverCapture()
        XCTAssertEqual(harness.model.service.state, .idle)

        await harness.model.record()
        await harness.backend.record(seconds: 2)
        let said = harness.announcements.sentences
        await harness.model.recoverCapture()
        XCTAssertEqual(harness.model.service.state, .recording)
        XCTAssertEqual(harness.announcements.sentences, said)

        await harness.backend.failResumes(with: RecordingCaptureError.didNotStart("no input"))
        await harness.model.recoverCapture()
        XCTAssertEqual(harness.model.service.state, .paused)
        XCTAssertEqual(
            harness.announcements.sentences.last,
            "MacBook Air Microphone was disconnected, so the recording is paused with 2 seconds kept. "
                + "Resume continues with another microphone."
        )
    }

    /// A change of hardware that comes while a take is still starting is
    /// acted on once it has started: capture is started again then, never
    /// before, and never dropped.
    func testAHardwareChangeWhileATakeStartsWaitsForTheStart() async throws {
        let backend = HeldStartBackend()
        let model = RecordingWindowModel(
            service: try makeService(backend: backend),
            catalog: FakeRecordingInputCatalog([TestMicrophones.builtIn]),
            store: makeSandboxedPreferences("recording-held-start"),
            saver: FakeRecordingSaver.savesNothing,
            folderPaths: { [] },
            announce: { _ in },
            openBook: { _ in },
            announcementLead: .zero,
            pauseReaders: { 0 }
        )
        let recording = Task { await model.record() }
        var isHeld = false
        for _ in 0..<500 where !isHeld {
            isHeld = await backend.isHeld
            if !isHeld { try? await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertTrue(isHeld, "the take never began to start")
        XCTAssertEqual(model.service.state, .starting)

        let recovery = Task { await model.recoverCapture() }
        try? await Task.sleep(for: .milliseconds(250))
        let before = await backend.calls
        XCTAssertEqual(before, ["start"], "capture was started again before the take had started")

        await backend.release()
        await recording.value
        await recovery.value
        XCTAssertEqual(model.service.state, .recording)
        let after = await backend.calls
        XCTAssertEqual(after, ["start", "resume"], "the change of hardware was dropped")
    }

    /// A model over `backend` recording, whose start `backend` holds: returns
    /// the model, the work of its Record, and what it said, once the start
    /// is held, with the take still starting.
    private func startHeld(
        _ backend: HeldStartBackend
    ) async throws -> (model: RecordingWindowModel, recording: Task<Void, Never>, said: SentenceLog) {
        let said = SentenceLog()
        let model = try makeModel(backend: backend, announcements: said)
        let recording = Task { await model.record() }
        var isHeld = false
        for _ in 0..<500 where !isHeld {
            isHeld = await backend.isHeld
            if !isHeld { try? await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertTrue(isHeld, "the take never began to start")
        XCTAssertEqual(model.service.state, .starting)
        return (model, recording, said)
    }

    /// An interruption that begins while a take is starting, and is still
    /// in force once it has started, pauses the take and keeps it, as a call
    /// does: shown at once, said when the interruption ends. Before, it was
    /// dropped, and the take counted as recording over stopped capture.
    func testAnInterruptionWhileATakeStartsPausesItOnceStarted() async throws {
        let backend = HeldStartBackend()
        let (model, recording, said) = try await startHeld(backend)

        let waiting = model.interruptionBeganWhileStarting()
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(model.service.state, .starting, "the take was acted on before it had started")

        await backend.release()
        await recording.value
        await waiting.value
        XCTAssertEqual(model.service.state, .paused, "a take interrupted while it started still counts as recording")
        let kept = RecordingWording.pausedByInterruption(kept: model.service.elapsed)
        XCTAssertEqual(model.status, kept)
        XCTAssertFalse(said.sentences.contains(kept), "said during the call")
        let calls = await backend.calls
        XCTAssertEqual(calls, ["start", "pause"])

        model.interruptionEnded()
        XCTAssertEqual(said.sentences.filter { $0 == kept }.count, 1, "the interruption's end was not said once")
        XCTAssertEqual(model.service.state, .paused, "the take resumed by itself")
    }

    /// An interruption that begins and ends while a take is starting leaves
    /// the working take recording: it is not paused, and its capture is
    /// started again in case the interruption stopped it.
    func testAnInterruptionThatEndsWhileATakeStartsLeavesItRecording() async throws {
        let backend = HeldStartBackend()
        let (model, recording, said) = try await startHeld(backend)

        let waiting = model.interruptionBeganWhileStarting()
        let ended = model.interruptionEndedUnderATake()
        await backend.release()
        await recording.value
        await waiting.value
        await ended.value

        XCTAssertEqual(model.service.state, .recording, "a working take was paused for an interruption that was over")
        let calls = await backend.calls
        XCTAssertEqual(calls, ["start", "resume"])
        XCTAssertFalse(said.sentences.contains { $0.contains("interrupted") || $0.contains("was disconnected") })
    }

    /// Q96. The permission prompt can stay up longer than the old ten
    /// seconds. One call is still in progress at permission, another has
    /// ended, and a third input has stopped in a media reset. Share the
    /// delay and bound the whole wait in case a notice never gets through.
    func testInterruptionAndRecoverySurviveASlowPermissionAnswer() async throws {
        let permission = AudioInputPermission(status: { .notDetermined }, request: {
            try? await Task.sleep(for: .seconds(11))
            return true
        })
        let ongoing = FakeCaptureBackend()
        let ended = FakeCaptureBackend()
        let reset = FakeCaptureBackend()
        let call = try makeModel(backend: ongoing, announcements: SentenceLog(), permission: permission)
        let over = try makeModel(backend: ended, announcements: SentenceLog(), permission: permission)
        let lost = try makeModel(backend: reset, announcements: SentenceLog(), permission: permission)
        let models = [call, over, lost]
        let starts = models.map { model in Task { await model.record() } }
        defer { starts.forEach { $0.cancel() } }
        let asking = await eventually { models.allSatisfy { $0.service.state == .starting } }
        guard asking else { return XCTFail("the permission questions never arrived") }

        await ended.stopCapturing()
        await reset.stopCapturing()
        let work = [
            call.interruptionBeganWhileStarting(),
            over.interruptionBeganWhileStarting(),
            over.interruptionEndedUnderATake(),
            Task { await lost.mediaServicesResetWhileStarting() }
        ]
        let settled = expectation(description: "permission answered and each event handled")
        settled.assertForOverFulfill = false
        Task {
            for task in starts + work { await task.value }
            settled.fulfill()
        }
        await fulfillment(of: [settled], timeout: 25)
        let ongoingCalls = await ongoing.calls
        let endedCalls = await ended.calls
        let resetCalls = await reset.calls
        let start = "start \(TestMicrophones.builtIn.id)"
        XCTAssertEqual(ongoingCalls, [start, "pause"])
        XCTAssertEqual(call.service.state, .paused)
        XCTAssertEqual(endedCalls, [start, "resume"])
        XCTAssertEqual(over.service.state, .recording)
        let capturing = await over.service.isCapturing
        XCTAssertTrue(capturing)
        XCTAssertEqual(resetCalls, [start, "pause"])
        XCTAssertEqual(lost.service.state, .paused)
    }

    /// A reset of the media services while a take is starting pauses it
    /// once started, and says so at once, when its capture stopped with
    /// them; a take whose capture runs, built after the reset, goes on.
    func testAResetWhileATakeStartsPausesItOnlyWhenCaptureStopped() async throws {
        for captureStops in [true, false] {
            let backend = HeldStartBackend()
            let (model, recording, said) = try await startHeld(backend)

            let reset = Task { await model.mediaServicesResetWhileStarting() }
            if captureStops {
                await backend.stopCapturing()
            }
            await backend.release()
            await recording.value
            await reset.value

            let kept = RecordingWording.pausedByInterruption(kept: model.service.elapsed)
            if captureStops {
                XCTAssertEqual(model.service.state, .paused, "a take over capture the reset stopped still counts as recording")
                XCTAssertEqual(model.status, kept)
                XCTAssertEqual(said.sentences.last, kept, "no end follows a reset, so it is said at once")
            } else {
                XCTAssertEqual(model.service.state, .recording, "a working take was paused")
                XCTAssertFalse(said.sentences.contains(kept))
            }
        }
    }

    /// A model over `backend` with one microphone, saying what it announces
    /// into `announcements`.
    private func makeModel(
        backend: any RecordingCaptureBackend,
        announcements: SentenceLog,
        permission: AudioInputPermission = FakeMicrophonePermission(.authorized).permission
    ) throws -> RecordingWindowModel {
        RecordingWindowModel(
            service: try makeService(backend: backend, permission: permission),
            catalog: FakeRecordingInputCatalog([TestMicrophones.builtIn]),
            store: makeSandboxedPreferences("recording-held-resume"),
            saver: FakeRecordingSaver.savesNothing,
            folderPaths: { [] },
            announce: { announcements.sentences.append($0) },
            openBook: { _ in },
            announcementLead: .zero,
            pauseReaders: { 0 }
        )
    }

    /// Waits, for five seconds at most, until `backend` holds a resume.
    private func waitForAHeldResume(_ backend: HeldResumeBackend) async -> Bool {
        for _ in 0..<500 {
            if await backend.isHeld { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// One change of hardware arrives twice, as a route change and as the
    /// engine's own notice: capture is started again once at a time, and
    /// when it cannot start, the lost microphone is said once, not twice.
    func testTwoNoticesOfOneHardwareChangeSayALostMicrophoneOnce() async throws {
        let backend = HeldResumeBackend()
        let announcements = SentenceLog()
        let model = try makeModel(backend: backend, announcements: announcements)
        await model.record()
        XCTAssertEqual(model.service.state, .recording)

        await backend.holdResumes(failing: true)
        let first = Task { await model.recoverCapture() }
        let isHeld = await waitForAHeldResume(backend)
        XCTAssertTrue(isHeld, "capture never began to start again")
        let second = Task { await model.recoverCapture() }
        try? await Task.sleep(for: .milliseconds(200))
        let resumesWhileHeld = await backend.resumes
        XCTAssertEqual(resumesWhileHeld, 1, "capture was started twice at once")

        await backend.releaseResumes()
        await first.value
        await second.value
        XCTAssertEqual(model.service.state, .paused)
        let lost = announcements.sentences.filter { $0.contains("was disconnected") }
        XCTAssertEqual(lost.count, 1, "the lost microphone was said \(lost.count) times")
    }

    /// A second notice that comes while capture starts again has it looked
    /// at once more afterwards, so a change that stopped the capture just
    /// started is never dropped.
    func testAHardwareChangeDuringARecoveryIsLookedAtAgain() async throws {
        let backend = HeldResumeBackend()
        let announcements = SentenceLog()
        let model = try makeModel(backend: backend, announcements: announcements)
        await model.record()

        await backend.holdResumes(failing: false)
        let first = Task { await model.recoverCapture() }
        let isHeld = await waitForAHeldResume(backend)
        XCTAssertTrue(isHeld, "capture never began to start again")
        await model.recoverCapture()
        await backend.releaseResumes()
        await first.value

        XCTAssertEqual(model.service.state, .recording)
        let resumes = await backend.resumes
        XCTAssertEqual(resumes, 2, "the second change of hardware was dropped")
    }

    /// Q96. A recovery that took longer than the take belongs to that
    /// take alone. Its failure must not pause the following recording.
    func testFailedRecoveryOfDiscardedTakeLeavesNextTakeRecording() async throws {
        let backend = HeldResumeBackend()
        let announcements = SentenceLog()
        let model = try makeModel(backend: backend, announcements: announcements)
        await model.record()
        await backend.holdResumes(failing: true)
        let recovery = Task { await model.recoverCapture() }
        let held = await waitForAHeldResume(backend)
        XCTAssertTrue(held)
        await model.discard()
        await model.record()
        await backend.releaseResumes()
        await recovery.value

        XCTAssertEqual(model.service.state, .recording)
        XCTAssertFalse(announcements.sentences.contains { $0.contains("was disconnected") })
        await model.discard()
    }

    /// A late successful Resume likewise cannot unpause a newer take.
    func testResumeOfDiscardedTakeLeavesNextTakePaused() async throws {
        let backend = HeldResumeBackend()
        let model = try makeModel(backend: backend, announcements: SentenceLog())
        await model.record()
        await model.togglePause()
        await backend.holdResumes(failing: false)
        let resume = Task { await model.togglePause() }
        let held = await waitForAHeldResume(backend)
        XCTAssertTrue(held)
        await model.discard()
        await model.record()
        await model.togglePause()
        await backend.releaseResumes()
        await resume.value

        XCTAssertEqual(model.service.state, .paused)
        await model.discard()
    }

    /// A take the listener pauses while capture is being started again
    /// keeps the listener's pause: "Paused.", and no lost microphone said.
    func testAPauseDuringARecoveryIsNotCalledALostMicrophone() async throws {
        let backend = HeldResumeBackend()
        let announcements = SentenceLog()
        let model = try makeModel(backend: backend, announcements: announcements)
        await model.record()

        await backend.holdResumes(failing: true)
        let recovery = Task { await model.recoverCapture() }
        let isHeld = await waitForAHeldResume(backend)
        XCTAssertTrue(isHeld, "capture never began to start again")
        await model.togglePause()
        await backend.releaseResumes()
        await recovery.value

        XCTAssertEqual(model.service.state, .paused)
        XCTAssertEqual(model.status, "Paused.")
        XCTAssertEqual(announcements.sentences.last, "Paused.")
        XCTAssertFalse(announcements.sentences.contains { $0.contains("was disconnected") })
    }

    // MARK: - The iPhone's Screen

    /// The first button, and the magic tap: Record, then Pause, then Resume.
    func testTheFirstButtonRecordsThenPausesThenResumes() async throws {
        let harness = try RecordingWindowHarness(test: self)

        await harness.model.recordOrTogglePause()
        XCTAssertEqual(harness.model.service.state, .recording)
        await harness.model.recordOrTogglePause()
        XCTAssertEqual(harness.model.service.state, .paused)
        await harness.model.recordOrTogglePause()
        XCTAssertEqual(harness.model.service.state, .recording)

        let calls = await harness.backend.calls
        XCTAssertEqual(calls, ["start \(TestMicrophones.builtIn.id)", "pause", "resume"])
    }

    /// Only recorded seconds advance the interval. Redraws during a pause
    /// and delayed redraws have no effect on the cadence. Both automatic and
    /// requested levels must go through the same output check during capture.
    func testRecordingLevelsUseThePrivateOutputAndCountOnlyRecordingTime() async throws {
        let store = makeSandboxedPreferences("recording-phone-level")
        RecordingLevelAnnouncements.enabled.write(true, to: store)
        var levels: [String] = []
        let phone = try RecordingWindowHarness(test: self, store: store, announceLevel: {
            levels.append($0)
            return true
        })
        XCTAssertTrue(phone.model.announcesLevel)
        XCTAssertEqual(phone.model.levelAnnouncementInterval, 10)
        await phone.model.record()
        await phone.backend.record(seconds: 9.25, levels: RecordingLevels(average: -24, peak: -12))
        await phone.model.service.refresh()
        for _ in 0..<10 { phone.model.tick() }
        XCTAssertTrue(levels.isEmpty)
        await phone.model.togglePause()
        for _ in 0..<10 { phone.model.tick() }
        XCTAssertTrue(levels.isEmpty)
        await phone.model.togglePause()
        await phone.backend.record(seconds: 0.5)
        await phone.model.service.refresh()
        phone.model.tick()
        XCTAssertTrue(levels.isEmpty, "Only 9.75 seconds reached the file")
        await phone.backend.record(seconds: 0.25, levels: RecordingLevels(average: -24, peak: -15))
        await phone.model.service.refresh()
        phone.model.tick()
        XCTAssertEqual(levels, ["Level minus 15 decibels, good"])
        // Two intervals missed. Say only the latest reading, then resume at 40.
        await phone.backend.record(seconds: 21)
        await phone.model.service.refresh()
        phone.model.tick()
        phone.model.tick()
        XCTAssertEqual(levels.count, 2)
        await phone.backend.record(seconds: 9)
        await phone.model.service.refresh()
        phone.model.tick()
        XCTAssertEqual(levels.count, 3)
        phone.model.speakCurrentLevel()
        XCTAssertEqual(levels.count, 4)
        phone.model.announcesLevel = false
        await phone.backend.record(seconds: 10)
        await phone.model.service.refresh()
        for _ in 0..<10 { phone.model.tick() }
        XCTAssertEqual(levels.count, 4)
        phone.model.announcesLevel = true
        await phone.model.stop()
        for _ in 0..<10 { phone.model.tick() }
        XCTAssertEqual(levels.count, 4)
        XCTAssertFalse(phone.announcements.sentences.contains { $0.hasPrefix("Level") })
    }

    /// A refused level leaves a readable explanation. Hear it once after
    /// pausing or saving, never through the ordinary announcer during a take.
    func testBlockedLevelsAreExplainedOnceAfterCapture() async throws {
        var attempts = 0
        let phone = try RecordingWindowHarness(test: self, announceLevel: { _ in
            attempts += 1
            return false
        })
        phone.model.announcesLevel = true
        await phone.model.record()
        await phone.backend.record(seconds: 10)
        await phone.model.service.refresh()
        let before = phone.announcements.sentences
        phone.model.tick()
        phone.model.speakCurrentLevel()
        XCTAssertTrue(phone.model.skippedLevel)
        XCTAssertEqual(phone.announcements.sentences, before)
        await phone.model.togglePause()
        XCTAssertTrue(phone.announcements.sentences.last?.contains(RecordingWording.levelSkipped) == true)
        phone.model.speakCurrentLevel()
        XCTAssertEqual(attempts, 3, "A paused request must still use the guarded announcer")
        await phone.model.togglePause()
        await phone.model.stop()
        XCTAssertEqual(phone.announcements.sentences.filter { $0.contains(RecordingWording.levelSkipped) }.count, 1)
        XCTAssertFalse(phone.announcements.sentences.contains { $0.hasPrefix("Level") })

        await phone.model.record()
        XCTAssertFalse(phone.model.skippedLevel)
        await phone.backend.record(seconds: 1)
        await phone.model.service.refresh()
        phone.model.speakCurrentLevel()
        await phone.model.stop()
        XCTAssertTrue(phone.announcements.sentences.last?.contains(RecordingWording.levelSkipped) == true)
    }

    // MARK: - The iPhone's Words

    /// The Microphone hint and the privacy button's hint name macOS only on
    /// the Mac.
    func testTheHintsThatNameTheSystem() {
        XCTAssertEqual(
            RecordingWording.microphoneHint(isPhone: false),
            "The microphone to record from. TextMouth remembers it; the input macOS uses elsewhere is unchanged."
        )
        XCTAssertEqual(
            RecordingWording.microphoneHint(isPhone: true),
            "The microphone to record from. TextMouth remembers it."
        )
        XCTAssertEqual(
            RecordingWording.privacySettingsHint(isPhone: false),
            "Opens the Microphone privacy settings in System Settings."
        )
        XCTAssertEqual(
            RecordingWording.privacySettingsHint(isPhone: true),
            "Opens TextMouth's page in Settings, where Microphone can be turned on."
        )
        // The Mac's test host is no iPhone.
        XCTAssertEqual(RecordingWording.microphoneHint(), RecordingWording.microphoneHint(isPhone: false))
        XCTAssertEqual(RecordingWording.privacySettingsHint(), RecordingWording.privacySettingsHint(isPhone: false))
    }

    /// A refused microphone names the place to allow it on each device.
    func testARefusedMicrophoneNamesEachDevicesSettings() {
        XCTAssertEqual(
            AudioInputPermissionError.denied.description(isPhone: false),
            "TextMouth isn't allowed to use the microphone. Turn it on in System Settings, Privacy & Security, Microphone."
        )
        XCTAssertEqual(
            AudioInputPermissionError.denied.description(isPhone: true),
            "TextMouth isn't allowed to use the microphone. Turn it on in Settings, Privacy & Security, Microphone."
        )
        XCTAssertEqual(
            AudioInputPermissionError.restricted.description(isPhone: false),
            "This Mac doesn't allow TextMouth to use the microphone: a device management profile or Screen Time restricts it."
        )
        XCTAssertEqual(
            AudioInputPermissionError.restricted.description(isPhone: true),
            "This iPhone doesn't allow TextMouth to use the microphone: a device management profile or Screen Time restricts it."
        )
        XCTAssertEqual(AudioInputPermissionError.denied.errorDescription, AudioInputPermissionError.denied.description(isPhone: false))
    }

    /// The sentences of a take the system paused.
    func testTheSentencesOfATakeTheSystemPaused() {
        XCTAssertEqual(RecordingWording.pausedByInterruption(kept: 2), interrupted)
        XCTAssertEqual(
            RecordingWording.pausedByInterruption(kept: 724),
            "A call or another app interrupted the recording. It's paused with 12 minutes, 4 seconds kept."
        )
        XCTAssertEqual(
            RecordingWording.pausedForLostMicrophone("AirPods Pro", kept: 64),
            "AirPods Pro was disconnected, so the recording is paused with 1 minute, 4 seconds kept. "
                + "Resume continues with another microphone."
        )
    }
}

/// A capture backend whose start waits until the test lets it go, as a
/// microphone that is slow to open does, and notes what the recorder asked of
/// it. It writes a second of generated tone as it starts; no microphone is
/// opened.
private actor HeldStartBackend: RecordingCaptureBackend {
    /// What the recorder asked, in order.
    private(set) var calls: [String] = []
    /// The start waiting to be let go.
    private var gate: CheckedContinuation<Void, Never>?

    /// Whether a start is waiting.
    var isHeld: Bool { gate != nil }
    /// Whether capture runs, as `isCapturing` reports it: true until a
    /// pause or `stopCapturing()`, and again after a resume.
    private var capturing = true

    /// Capture stops on its own, as a reset of the media services stops the
    /// iPhone's.
    func stopCapturing() {
        capturing = false
    }

    var isCapturing: Bool { capturing }

    func start(
        deviceID: String,
        writingTo url: URL,
        events: @escaping @Sendable (RecordingCaptureEvent) -> Void
    ) async throws {
        calls.append("start")
        try RecordingAudioFixtures.writeTake(to: url, duration: 1)
        await withCheckedContinuation { gate = $0 }
    }

    /// Lets the waiting start return.
    func release() {
        gate?.resume()
        gate = nil
    }

    func pause() async {
        calls.append("pause")
        capturing = false
    }

    func resume() async throws {
        calls.append("resume")
        capturing = true
    }

    func stop() async throws {
        calls.append("stop")
    }

    func snapshot() async -> RecordingCaptureSnapshot {
        RecordingCaptureSnapshot(recordedDuration: 1, levels: nil)
    }
}

/// A capture backend whose resume can be made to wait until the test lets it
/// go, and then to fail, as the iPhone's does when capture cannot start again
/// after a change of the audio hardware. It writes a second of generated tone
/// as it starts; no microphone is opened.
private actor HeldResumeBackend: RecordingCaptureBackend {
    /// How many times a resume was asked for.
    private(set) var resumes = 0
    /// Whether each resume waits for `releaseResumes()`.
    private var holds = false
    /// Whether a resume throws once it goes on.
    private var fails = false
    /// The resumes waiting to be let go.
    private var gates: [CheckedContinuation<Void, Never>] = []

    /// Whether a resume is waiting.
    var isHeld: Bool { !gates.isEmpty }

    /// Every resume from now on waits for `releaseResumes()`, and then
    /// throws when `failing`.
    func holdResumes(failing: Bool) {
        holds = true
        fails = failing
    }

    /// Lets every waiting resume go on, and holds no later one.
    func releaseResumes() {
        holds = false
        let waiting = gates
        gates = []
        waiting.forEach { $0.resume() }
    }

    func start(
        deviceID: String,
        writingTo url: URL,
        events: @escaping @Sendable (RecordingCaptureEvent) -> Void
    ) async throws {
        try RecordingAudioFixtures.writeTake(to: url, duration: 1)
    }

    func pause() async {}

    func resume() async throws {
        resumes += 1
        if holds {
            await withCheckedContinuation { gates.append($0) }
        }
        if fails {
            throw RecordingCaptureError.didNotStart("no input")
        }
    }

    func stop() async throws {}

    func snapshot() async -> RecordingCaptureSnapshot {
        RecordingCaptureSnapshot(recordedDuration: 1, levels: nil)
    }

    /// Always: these tests' capture never stops on its own.
    var isCapturing: Bool { true }
}
