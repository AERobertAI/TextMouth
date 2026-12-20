import XCTest
@testable import TextMouthBase
@testable import TextMouth

/// How often a controller under test held the phone's sound for a take and
/// gave it back, and how many books it found to pause, in place of the
/// system's own, which no test touches.
@MainActor
private final class HoldCounts {
    var begun = 0
    var ended = 0
    var booksToPause = 0

    /// Whether a hold is in force.
    var isHeld: Bool { begun > ended }
}

/// What only the iPhone compiles of the New Recording screen's opening and
/// closing (FR53, phases R1 and R2): the controller that opens the screen
/// once New Recording… was chosen, holds the phone's sound for it while it
/// shows, and gives it back as it closes. Everything a take does (the
/// backend, the source, the Microphone list, the policy for calls, and the
/// screen's model) is shared code, tested on the Mac.
///
/// No test here records or makes a sound: the controller's hold on the
/// phone's sound is a count of the test's own, the Record button is never
/// pressed, and no take is ever started.
@MainActor
final class PhoneRecordingTests: XCTestCase {

    /// The libraries this test's controllers save into, kept for the test's
    /// length: a controller holds its library weakly, as the Mac's does, and
    /// the app's own library lives as long as the app.
    private var libraries: [LibraryViewModel] = []

    /// A library of folders at `paths`, with no services running and no
    /// book, which lives until the test ends.
    private func library(folders paths: [String]) -> LibraryViewModel {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(folders: paths.map { BookFolder(name: $0) })
        libraries.append(model)
        return model
    }

    /// Lets the test's libraries go.
    override func tearDown() async throws {
        libraries.removeAll()
        try await super.tearDown()
    }

    /// Lets the main queue run what was put on it before now, where the
    /// controller puts the screen it opens.
    private func drainMainQueue() {
        let drained = expectation(description: "the main queue ran")
        DispatchQueue.main.async { drained.fulfill() } // lint-ok: one block, so fulfilled once
        wait(for: [drained], timeout: 5)
    }

    /// A controller whose holds are counted in `counts`, closed again when
    /// the test ends.
    private func makeController(_ counts: HoldCounts) -> RecordingWindowController {
        let controller = RecordingWindowController()
        controller.pauseBooks = { counts.booksToPause }
        controller.beginAudioHold = {
            counts.begun += 1
            return nil
        }
        controller.endAudioHold = { counts.ended += 1 }
        addTeardownBlock { @MainActor in
            controller.close()
            controller.screenClosed()
        }
        return controller
    }

    /// Each supported port may play a level, alone or together. A single
    /// refused output at either end must veto the whole route.
    func testLevelRequiresEveryOutputToSupportHeadphones() {
        typealias Output = PhoneLevelAnnouncer.Output
        let supported: [Output] = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio]
        let refused: [Output] = [
            .builtInSpeaker, .builtInReceiver, .airPlay, .HDMI, .displayPort, .lineOut, .carAudio,
            .virtual, Output(rawValue: "Unknown output")
        ]
        XCTAssertFalse(PhoneLevelAnnouncer.allows(outputs: []))
        for port in supported {
            XCTAssertTrue(PhoneLevelAnnouncer.allows(outputs: [port]), port.rawValue)
        }
        XCTAssertTrue(PhoneLevelAnnouncer.allows(outputs: supported))
        for port in refused {
            XCTAssertFalse(PhoneLevelAnnouncer.allows(outputs: [port]), port.rawValue)
            XCTAssertFalse(PhoneLevelAnnouncer.allows(outputs: supported + [port]), port.rawValue)
            XCTAssertFalse(PhoneLevelAnnouncer.allows(outputs: [port] + supported), port.rawValue)
        }
    }

    /// Keep the warning about speakers and queued speech available on
    /// the switch, and give the skipped reading a short remedy of its own.
    func testPhoneLevelWarnings() {
        XCTAssertEqual(
            RecordingWording.announceLevelPhoneHint,
            "Keep headphones connected until speech ends. Announcements over speakers can be recorded."
        )
        XCTAssertEqual(RecordingWording.levelSkipped, "Level announcement skipped. Check your headphone connection.")
    }

    /// No backlog behind VoiceOver, no interruption and no fallback speech.
    /// A disconnect after a successful reading disallows the next one.
    func testLevelsFollowVoiceOverAndTheCurrentOutput() {
        // Both callbacks see the same live route and speech state.
        @MainActor final class Listener {
            var outputs: [PhoneLevelAnnouncer.Output] = [.bluetoothA2DP]
            var voiceOver = false
            var finished: (@MainActor (Bool) -> Void)?
        }
        let listener = Listener()
        let levels = PhoneLevelAnnouncer(canSpeak: {
            PhoneLevelAnnouncer.allows(outputs: listener.outputs)
        }, watch: { _, done in
            guard listener.voiceOver else { return false }
            listener.finished = done
            return true
        })
        let poster = VoiceOverAnnouncer.poster
        defer { VoiceOverAnnouncer.poster = poster }
        var heard: [VoiceOverAnnouncement] = []
        VoiceOverAnnouncer.poster = { words, _ in heard.append(words) }
        XCTAssertTrue(levels.say("off"))
        listener.voiceOver = true
        levels.say("first")
        levels.say("busy")
        listener.finished?(false)
        listener.outputs = [.builtInSpeaker]
        XCTAssertFalse(levels.say("speaker"))
        listener.outputs = [.usbAudio]
        levels.say("second")
        XCTAssertEqual(heard.map(\.message), ["first", "second"])
        XCTAssertEqual(heard.map(\.priority), [.low, .low])
    }

    /// The real controller must honour the saved switch and interval.
    func testNewRecordingReadsSavedLevelChoices() throws {
        let store = TextMouthRuntime.current.preferences
        let enabled = RecordingLevelAnnouncements.enabled
        let interval = RecordingLevelAnnouncements.interval
        let priorEnabled = enabled.read(from: store)
        let priorInterval = interval.read(from: store)
        defer {
            enabled.write(priorEnabled, to: store)
            interval.write(priorInterval, to: store)
        }
        enabled.write(true, to: store)
        interval.write(15, to: store)
        let controller = makeController(HoldCounts())
        controller.show(library: library(folders: []))
        let model = try XCTUnwrap(controller.screen?.model)
        XCTAssertTrue(model.announcesLevel)
        XCTAssertEqual(model.levelAnnouncementInterval, 15)
        XCTAssertEqual(RecordingWording.announceLevelTitle(seconds: 15), "Announce level every 15 seconds")
    }

    // MARK: - Opening

    /// A pending effect stop must precede the screen and its microphone
    /// list. A second show before completion must not take a second hold.
    func testRecordingWaitsForTheSoundQueue() async throws {
        let counts = HoldCounts()
        let controller = makeController(counts)
        controller.beginAudioHold = {
            counts.begun += 1
            return Task { await Task.yield() }
        }
        controller.show(library: library(folders: []))
        controller.show()
        XCTAssertNil(controller.screen)
        XCTAssertEqual(counts.begun, 1)
        let deadline = ContinuousClock.now + .seconds(5)
        while controller.screen == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(controller.screen)
    }

    /// New Recording… opens its screen once the Add to Library sheet has
    /// closed, saving into the folder the Library showed, with the phone's
    /// sound held for it; before that, and after, nothing opens.
    func testNewRecordingOpensOnceAfterItWasChosen() throws {
        let counts = HoldCounts()
        let controller = makeController(counts)
        controller.attach(library(folders: ["Memos"]))

        controller.showRequested()
        drainMainQueue()
        XCTAssertNil(controller.screen, "A screen opened that nobody chose")
        XCTAssertEqual(counts.begun, 0)

        controller.requestNewRecording(inFolder: "Memos")
        XCTAssertNil(controller.screen, "The screen opened while the Add to Library sheet was still open")
        controller.showRequested()
        drainMainQueue()
        let screen = try XCTUnwrap(controller.screen)
        XCTAssertEqual(screen.model.folderPath, "Memos")
        XCTAssertEqual(screen.model.folders, ["", "Memos"])
        XCTAssertEqual(counts.begun, 1)
        XCTAssertTrue(counts.isHeld)
        XCTAssertFalse(screen.model.announcesLevel, "automatic levels start off")
        XCTAssertEqual(screen.model.closeNeed, RecordingWindowModel.CloseNeed.nothing)

        // A second request while it shows opens no second screen, and takes no second hold.
        controller.show()
        XCTAssertEqual(controller.screen?.id, screen.id)
        XCTAssertEqual(counts.begun, 1)

        controller.showRequested()
        drainMainQueue()
        XCTAssertEqual(controller.screen?.id, screen.id, "The same choice opened the screen twice")
    }

    /// Without a library there is nothing to save into: no screen, and
    /// nothing held. A library that has gone is none: the controller never
    /// keeps one alive.
    func testNoScreenWithoutALibrary() {
        let counts = HoldCounts()
        let controller = makeController(counts)

        controller.show()
        XCTAssertNil(controller.screen)
        XCTAssertEqual(counts.begun, 0)

        // Attached and let go at once, as nothing else holds it.
        controller.attach(LibraryViewModel(initializeServices: false))
        controller.show()
        XCTAssertNil(controller.screen, "the controller kept a library alive")
        XCTAssertEqual(counts.begun, 0)
    }

    /// A folder that is no longer in the library falls back to the top.
    func testAFolderThatIsGoneFallsBackToTheTop() {
        let controller = makeController(HoldCounts())
        controller.attach(library(folders: ["Memos"]))

        controller.requestNewRecording(inFolder: "Gone")
        controller.showRequested()
        drainMainQueue()

        XCTAssertEqual(controller.screen?.model.folderPath, "")
    }

    // MARK: - Closing

    /// Closing gives the phone's sound back, once, however often the sheet
    /// says it has gone; the next opening holds it again.
    func testClosingGivesTheSoundBackOnce() {
        let counts = HoldCounts()
        let controller = makeController(counts)
        controller.attach(library(folders: []))
        controller.show()
        XCTAssertTrue(counts.isHeld)

        controller.close()
        XCTAssertNil(controller.screen)
        controller.screenClosed()
        XCTAssertEqual(counts.ended, 1)
        XCTAssertFalse(counts.isHeld, "the sound stayed held for a screen that had closed")
        controller.screenClosed()
        XCTAssertEqual(counts.ended, 1, "one hold was given back twice")

        controller.show()
        XCTAssertNotNil(controller.screen)
        XCTAssertEqual(counts.begun, 2)
        XCTAssertTrue(counts.isHeld)
    }

    // MARK: - The Magic Tap and the System's Events

    /// The magic tap is the screen's only while it shows: with no screen, or
    /// one that has not appeared yet, it stays the book's. With no take
    /// under way, what the system does to the phone's sound changes nothing.
    func testTheMagicTapIsTheBooksWithoutAScreen() {
        let controller = makeController(HoldCounts())
        XCTAssertFalse(controller.performMagicTap())

        controller.attach(library(folders: []))
        controller.show()
        XCTAssertFalse(controller.performMagicTap(), "a screen that has not appeared took the magic tap")

        let model = controller.screen?.model
        controller.heard(.interruptionBegan(becauseRouteDisconnected: false))
        controller.heard(.interruptionEnded(shouldResume: true))
        controller.heard(.routeChanged(.oldDeviceUnavailable))
        controller.heard(.engineConfigurationChanged)
        controller.heard(.mediaServicesReset)
        XCTAssertEqual(model?.canRecord, model?.selectedDevice != nil, "an event with no take changed what the screen offers")
        XCTAssertEqual(model?.canPause, false)
        XCTAssertEqual(model?.closeNeed, RecordingWindowModel.CloseNeed.nothing)
    }
}
