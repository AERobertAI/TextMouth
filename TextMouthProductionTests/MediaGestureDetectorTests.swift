import os
import SwiftUI
import XCTest
@testable import TextMouth

final class MediaGestureDetectorTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_000)

    /// Builds an enabled detector so each test only states the behavior that
    /// differs from the normal configured state.
    private func detector(_ pattern: [MediaGestureDetector.EventType]) -> MediaGestureDetector {
        let detector = MediaGestureDetector()
        detector.isEnabled = true
        detector.pattern = pattern
        return detector
    }

    /// Both screens edit the preference itself. Turning the gesture off
    /// must leave the sequence and the window ready for the next time.
    @MainActor
    func testStepEditsAndWindowReachTheSharedSettings() throws {
        let folder = try makeSandboxDirectory("GestureSettings")
        let service = ConfigService(fileURL: folder.appendingPathComponent("config.json"))
        defer { service._dropScheduledSaveForTesting() }
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false,
            userDefaults: makeSandboxedPreferences("GestureSettings"), configService: service
        )
        let editor = GesturePattern(patternString: Binding(
            get: { settings.restartTimerGesturePattern },
            set: { settings.restartTimerGesturePattern = $0 }
        ))
        XCTAssertFalse(settings.restartTimerGestureEnabled)
        XCTAssertEqual(editor.pattern, [.previousTrack, .previousTrack, .previousTrack])
        XCTAssertEqual(settings.restartTimerGestureWindow, 2)
        settings.restartTimerGestureEnabled = true
        XCTAssertTrue(service.config.restartTimerGestureEnabled)

        let stale = editor.bindingForStep(2)
        editor.bindingForStep(1).wrappedValue = .play
        editor.removeStep(0)
        stale.wrappedValue = .pause
        editor.removeStep(2)
        XCTAssertEqual(editor.summary, "Current pattern: Play, then Previous track")
        editor.removeStep(1)
        editor.removeStep(0)
        XCTAssertEqual(editor.pattern, [.play], "the only step cannot be removed")
        editor.addStep()
        XCTAssertEqual(editor.bindingForStep(1).wrappedValue, .previousTrack)
        XCTAssertEqual(PhoneSettingsRow.gestureStep(1).label, "Step 2")

        let window = PhoneSettingsAdjustment.gestureWindow
        XCTAssertEqual(window.label, "Gesture time window")
        XCTAssertEqual(window.value(after: 0.5, going: .down), 0.5)
        XCTAssertEqual(window.value(after: 10, going: .up), 10)
        settings.restartTimerGestureWindow = window.value(after: settings.restartTimerGestureWindow, going: .up)
        XCTAssertEqual(window.words(settings.restartTimerGestureWindow), "2.5 seconds")
        settings.restartTimerGestureEnabled = false
        XCTAssertFalse(service.config.restartTimerGestureEnabled)
        XCTAssertEqual(service.config.restartTimerGestureWindow, 2.5)
        XCTAssertEqual(service.config.restartTimerGesturePattern, "play,previousTrack")

        // Check the stored string itself, since the decoder also truncates.
        for _ in 0...MediaGestureDetector.maxPatternLength { editor.addStep() }
        XCTAssertEqual(settings.restartTimerGesturePattern.split(separator: ",").count, 8)
    }

    /// Drive the real remote-command dispatch without installing any system
    /// handlers. Only the press completing the pattern belongs to the timer.
    @MainActor
    func testOnlyTheMatchingPressIsConsumedAndOffRestoresOrdinaryCommands() {
        let owner = UUID()
        var scheduled: [@MainActor () -> Void] = []
        let service = NowPlayingService(
            installsSystemIntegrations: false, now: { self.origin },
            scheduleRemoteCommandAction: { scheduled.append($0) }
        )
        var actions: [String] = []
        service.setup(
            ownerID: owner, onPlay: { actions.append("play") }, onPause: {},
            onAudioRouteInvalidated: {}, onAudioRouteChangePause: {}, onTogglePlayPause: {},
            onSkipForward: {}, onSkipBackward: { actions.append("back") },
            isCurrentlyPlaying: { false }, bluetoothMonitoring: false
        )
        let restarts = OSAllocatedUnfairLock(initialState: [UUID]())
        let observer = NotificationCenter.default.addObserver(forName: .restartSleepTimer, object: nil, queue: .main) { note in
            if let id = note.userInfo?[NowPlayingService.restartGestureOwnerKey] as? UUID {
                restarts.withLock { $0.append(id) }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        for enabled in [true, false] {
            service.updateGestureSettings(enabled: enabled, pattern: "previousTrack,play", window: 2)
            XCTAssertEqual(service.acceptRemoteCommand(.previousTrack), .success)
            XCTAssertEqual(service.acceptRemoteCommand(.play), .success)
            scheduled.forEach { $0() }
            scheduled.removeAll()
            XCTAssertEqual(actions, enabled ? ["back"] : ["back", "back", "play"])
        }
        // The restart is posted asynchronously on main. Drain past both
        // pairs so a spurious second notification fails the count too.
        let drained = expectation(description: "remote notifications posted")
        DispatchQueue.main.async { drained.fulfill() } // lint-ok: one enqueued block
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(restarts.withLock { $0 }, [owner])
    }

    func testEmptyPatternNeverMatches() {
        XCTAssertFalse(detector([]).recordEvent(.play, at: origin))
    }

    func testDisabledDetectorNeverMatches() {
        let detector = MediaGestureDetector()
        detector.pattern = [.previousTrack, .previousTrack, .previousTrack]

        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin))
        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(0.1)))
        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(0.2)))
    }

    func testMatchOccursOnFinalCorrectEvent() {
        let detector = detector([.previousTrack, .previousTrack, .previousTrack])

        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin))
        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(0.3)))
        XCTAssertTrue(detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(0.6)))
    }

    func testWrongMiddleEventPreventsMatch() {
        let detector = detector([.previousTrack, .previousTrack, .previousTrack])

        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin))
        XCTAssertFalse(detector.recordEvent(.nextTrack, at: origin.addingTimeInterval(0.2)))
        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(0.4)))
    }

    func testExpiredEventsAreExcludedFromWindow() {
        let detector = detector([.previousTrack, .previousTrack, .previousTrack])
        detector.window = 2

        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin))
        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(3)))
        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(3.1)))
        XCTAssertTrue(detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(3.2)))
    }

    func testSuccessfulMatchClearsBuffer() {
        let detector = detector([.nextTrack, .nextTrack])

        XCTAssertFalse(detector.recordEvent(.nextTrack, at: origin))
        XCTAssertTrue(detector.recordEvent(.nextTrack, at: origin.addingTimeInterval(0.1)))
        XCTAssertFalse(detector.recordEvent(.nextTrack, at: origin.addingTimeInterval(0.2)))
        XCTAssertTrue(detector.recordEvent(.nextTrack, at: origin.addingTimeInterval(0.3)))
    }

    func testMixedEventPatternMatchesInOrder() {
        let detector = detector([.previousTrack, .nextTrack, .play])

        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin))
        XCTAssertFalse(detector.recordEvent(.nextTrack, at: origin.addingTimeInterval(0.2)))
        XCTAssertTrue(detector.recordEvent(.play, at: origin.addingTimeInterval(0.5)))
    }

    func testRightEventTypesInWrongOrderDoNotMatch() {
        let detector = detector([.previousTrack, .nextTrack, .play])

        XCTAssertFalse(detector.recordEvent(.nextTrack, at: origin))
        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(0.1)))
        XCTAssertFalse(detector.recordEvent(.play, at: origin.addingTimeInterval(0.2)))
    }

    func testResetDiscardsPartialSequence() {
        let detector = detector([.previousTrack, .previousTrack, .previousTrack])
        _ = detector.recordEvent(.previousTrack, at: origin)
        _ = detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(0.1))

        detector.reset()

        XCTAssertFalse(detector.recordEvent(.previousTrack, at: origin.addingTimeInterval(0.2)))
    }

    func testPatternEncodingRoundTripsEveryEventType() {
        let pattern = MediaGestureDetector.EventType.allCases
        let encoded = MediaGestureDetector.patternToString(pattern)

        XCTAssertEqual(MediaGestureDetector.patternFromString(encoded), pattern)
    }

    func testPatternDecoderCapsExcessSteps() {
        let raw = Array(repeating: "previousTrack", count: 20).joined(separator: ",")

        XCTAssertEqual(
            MediaGestureDetector.patternFromString(raw),
            Array(repeating: .previousTrack, count: MediaGestureDetector.maxPatternLength)
        )
    }

    func testConcurrentSingleEventMatchesAreSerialized() {
        let detector = detector([.play])
        let queue = DispatchQueue(label: "MediaGestureDetectorTests.concurrent", attributes: .concurrent)
        let group = DispatchGroup()
        // The blocks run concurrently, so they take the start time as a
        // value rather than through the test case, and count under a lock.
        let start = origin
        let matches = OSAllocatedUnfairLock(initialState: 0)

        for index in 0..<1_000 {
            group.enter()
            queue.async {
                let matched = detector.recordEvent(
                    .play,
                    at: start.addingTimeInterval(Double(index) / 1_000)
                )
                if matched {
                    matches.withLock { $0 += 1 }
                }
                group.leave()
            }
        }

        XCTAssertEqual(group.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(matches.withLock { $0 }, 1_000)
    }

    func testMalformedPatternDropsUnknownValuesAndKeepsValidOnes() {
        XCTAssertEqual(
            MediaGestureDetector.patternFromString("junk,nextTrack,bogus"),
            [.nextTrack]
        )
    }
}
