import XCTest
@testable import TextMouth

/// What the iPhone's Microphone list makes of the audio session's inputs
/// (FR53, phase R1; `PhoneRecordingInputs`), and how the phone's recording is
/// wired into the app, read from its sources, since the Mac's test host
/// cannot draw an iPhone screen. The inputs here are plain values: no test
/// touches an audio session or a microphone.
final class PhoneRecordingInputsTests: XCTestCase {

    private let phone = PhoneRecordingPort(uid: "Built-In Microphone", name: "iPhone Microphone", kind: .builtIn)
    private let oldHeadset = PhoneRecordingPort(uid: "AA:BB:CC:DD:EE:FF-tsco", name: "Car Kit", kind: .bluetoothCallQuality)
    private let airPods = PhoneRecordingPort(uid: "11:22:33:44:55:66-tsco", name: "AirPods Pro", kind: .bluetoothHighQuality)
    private let usb = PhoneRecordingPort(uid: "AppleUSBAudioEngine:Studio", name: "Studio Microphone", kind: .other)

    // MARK: - The List

    /// The microphones are iOS's own, in its order and under its names; a
    /// headset that records only in call quality says so after its name
    /// (the user's answer 16 of November 27, 2026), and AirPods that offer
    /// high-quality recording keep their plain name.
    func testAHeadsetThatOnlyRecordsInCallQualitySaysSo() {
        let devices = PhoneRecordingInputs.devices(for: [phone, oldHeadset, airPods, usb])

        XCTAssertEqual(devices.map(\.name), ["iPhone Microphone", "Car Kit, call quality", "AirPods Pro", "Studio Microphone"])
        XCTAssertEqual(devices.map(\.id), [phone.uid, oldHeadset.uid, airPods.uid, usb.uid])
        XCTAssertEqual(RecordingWording.callQualityMicrophone("AirPods"), "AirPods, call quality")
        XCTAssertEqual(PhoneRecordingInputs.devices(for: []), [])
    }

    /// With none chosen, a recording uses the input the session's route has
    /// now; when that is not offered, the iPhone's own microphone; then the
    /// first; and none when there is none.
    func testTheMicrophoneUsedWhenNoneWasChosen() {
        let ports = [usb, phone, airPods]
        XCTAssertEqual(PhoneRecordingInputs.defaultDeviceID(among: ports, routed: airPods.uid), airPods.uid)
        XCTAssertEqual(PhoneRecordingInputs.defaultDeviceID(among: ports, routed: "gone"), phone.uid)
        XCTAssertEqual(PhoneRecordingInputs.defaultDeviceID(among: ports, routed: nil), phone.uid)
        XCTAssertEqual(PhoneRecordingInputs.defaultDeviceID(among: [usb, airPods], routed: nil), usb.uid)
        XCTAssertNil(PhoneRecordingInputs.defaultDeviceID(among: [], routed: "anything"))
    }

    /// The list feeds the Record screen's own choice of microphone: the one
    /// remembered when it is offered, and otherwise the default, which is
    /// said to stand in for it.
    func testTheListFeedsTheSharedChoiceOfMicrophone() {
        let devices = PhoneRecordingInputs.devices(for: [phone, airPods])
        let systemDefault = PhoneRecordingInputs.defaultDeviceID(among: [phone, airPods], routed: nil)

        let remembered = RecordingInputChoice.resolve(remembered: airPods.uid, among: devices, systemDefault: systemDefault)
        XCTAssertEqual(remembered.device?.name, "AirPods Pro")
        XCTAssertFalse(remembered.rememberedIsMissing)

        let missing = RecordingInputChoice.resolve(remembered: usb.uid, among: devices, systemDefault: systemDefault)
        XCTAssertEqual(missing.device?.name, "iPhone Microphone")
        XCTAssertTrue(missing.rememberedIsMissing)
    }

    // MARK: - How the Phone Is Wired

    /// The text of the app's source file at `path`, under the app's folder.
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AppSourceFile.folder.appendingPathComponent(path), encoding: .utf8)
    }

    /// The root presents the New Recording screen, the Add to Library sheet's
    /// row asks for it and its dismissal shows it, and the magic tap is the
    /// screen's while it shows.
    func testTheRecordScreenIsReachedFromTheAddToLibrarySheet() throws {
        XCTAssertTrue(try source("Platform/iOS/App/PhoneRootView.swift").contains(".phoneRecordingPresentations(model)"))
        let sheet = try source("Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift")
        XCTAssertTrue(sheet.contains("row(for: .newRecording)"))
        XCTAssertTrue(sheet.contains("RecordingWindowController.shared.requestNewRecording(inFolder: request.folderPath)"))
        XCTAssertTrue(
            try source("Platform/iOS/App/PhoneImportPresentations.swift").contains("RecordingWindowController.shared.showRequested()")
        )
        let window = try source("Platform/iOS/App/MagicTapWindow.swift")
        let magicTap = try XCTUnwrap(window.range(of: "RecordingWindowController.shared.performMagicTap()"))
        let playPause = try XCTUnwrap(window.range(of: "session?.performMagicTap()"))
        XCTAssertLessThan(magicTap.lowerBound, playPause.lowerBound, "the book would play before the Record screen is asked")
    }

    /// The Record screen's controls in VoiceOver's order, as the sheet's
    /// source lists them: the recordings left behind, the microphone, title,
    /// and folder, then Record, Stop, Add Marker, the time, and the level,
    /// its switch and interval, and last what is happening.
    func testTheRecordScreensOrder() throws {
        let sheet = try source("Platform/iOS/Views/Recording/PhoneRecordSheet.swift")
        let body = try XCTUnwrap(sheet.range(of: "                Form {"))
        var last = body.lowerBound
        for section in ["recoveredSection", "detailsSection", "controlsSection", "statusSection"] {
            let found = try XCTUnwrap(sheet.range(of: "                    \(section)\n", range: last..<sheet.endIndex)
                ?? sheet.range(of: "                        \(section)\n", range: last..<sheet.endIndex), section)
            last = found.upperBound
        }
        let controls = try XCTUnwrap(sheet.range(of: "private var controlsSection: some View {"))
        last = controls.upperBound
        for control in [
            "PhoneActionButton(title: primary.title)",
            "PhoneActionButton(title: RecordingWording.stopTitle)",
            "PhoneActionButton(title: RecordingWording.addMarkerTitle)",
            ".accessibilityLabel(RecordingWording.elapsedLabel)",
            ".accessibilityLabel(RecordingWording.levelLabel)",
            "isOn: $model.announcesLevel",
            "adjustment: .levelInterval",
            "model.levelAnnouncementInterval = Int",
        ] {
            let found = try XCTUnwrap(sheet.range(of: control, range: last..<sheet.endIndex), control)
            last = found.upperBound
        }
        // The time is an element with a value, with no automatic VoiceOver polling.
        XCTAssertTrue(sheet.contains(".accessibilityValue(RecordingWording.elapsedValue(model.elapsed))"))
        XCTAssertFalse(sheet.contains("updatesFrequently"))
    }

    /// One flick changes the spoken value by one step within the stated range.
    func testLevelIntervalIsOneAdjustmentWithSpokenLimits() {
        let interval = PhoneSettingsAdjustment.levelInterval
        XCTAssertEqual(interval.label, "Seconds between level announcements")
        XCTAssertEqual(interval.hint, "5 seconds to 60 seconds")
        XCTAssertEqual(interval.words(interval.value(after: 10, going: .up)), "15 seconds")
        XCTAssertEqual(interval.value(after: 10, going: .down), 5)
        XCTAssertEqual(interval.value(after: 5, going: .down), 5)
        XCTAssertEqual(interval.value(after: 60, going: .up), 60)
    }

    /// The stand-ins are gone (FR53, phase R2): nothing says recording is
    /// not available on iPhone, and the iPhone's recorder is a real backend.
    func testTheRecordingStandInsAreGone() throws {
        let backend = try source("Services/RecordingCaptureBackend.swift")
        XCTAssertFalse(backend.contains("iOS Stand-In"))
        XCTAssertFalse(backend.contains("IOSUnavailable"))
        let controller = try source("Platform/iOS/Views/Recording/RecordingWindowController+iOS.swift")
        XCTAssertFalse(controller.contains("stand-in"))
        XCTAssertFalse(controller.contains("IOSUnavailable"))
        XCTAssertTrue(try source("Services/RecordingService.swift").contains(
            "RecordingService(backend: AudioEngineRecordingBackend(source: PhoneRecordingAudioSource.system()), permission: .system)"
        ))
    }

    /// Finishing Where Am I waits for the 250 ms end sound on both platforms
    /// and opens the iOS background silent-gap hold so the book never resumes
    /// underneath the end chime.
    func testPhoneWaitsForTheSummaryEndCueWithSilentGap() throws {
        let reader = try source("ViewModels/ReaderViewModel+WhereAmI.swift")
        let finish = try XCTUnwrap(reader.range(of: "func whereAmIAnnouncementFinished()"))
        let end = try XCTUnwrap(reader.range(of: "private func afterWhereAmIEndSound", range: finish.upperBound..<reader.endIndex))
        let code = reader[finish.upperBound..<end.lowerBound]
        XCTAssertTrue(code.contains("isWhereAmIEndSoundPlaying = true"))
        XCTAssertTrue(reader.contains("guard let end = phoneHooks.beginSummary()"))
        XCTAssertFalse(reader.contains("phoneHooks.audioMayStart()"))
        XCTAssertTrue(reader.contains("whereAmIEndSoundDelay: TimeInterval = 0.3"))
        XCTAssertEqual(reader.components(separatedBy: "phoneHooks.takeSummaryEnd()?()").count, 3)
        XCTAssertTrue(code.contains("let endGap = phoneHooks.holdSummaryGap()"))
        XCTAssertTrue(code.contains("defer { endGap() }"))
        XCTAssertTrue(code.contains("let endSummary = phoneHooks.takeSummaryEnd()"))
        let session = try source("Platform/iOS/Services/PhoneAudioSession.swift")
        XCTAssertTrue(session.contains("guard audio.beginSummary(id)"))
        XCTAssertTrue(session.contains("guard beginCue(id, allowed: { true })"))
        XCTAssertTrue(session.contains("return { audio.endCue(id) }"))
        XCTAssertTrue(session.contains("reader.isWhereAmISpeakingOrSoundingItsEnd"))
        XCTAssertTrue(code.contains("afterWhereAmIEndSound {"))
    }

    /// Check the iPhone wiring without playing audio. Effects use AVAudioPlayer
    /// inside the app's audio session (media volume, AirPods routing, audible in
    /// Silent Mode, no temp files), stop on recording holds and idle deactivation,
    /// and never activate AVAudioSession themselves.
    func testEffectsRespectTheEntireRecordingHold() throws {
        let session = try source("Platform/iOS/Services/PhoneAudioSession.swift")
        XCTAssertTrue(session.contains("SoundEffectAccess.shared.setHeld(true)"))
        XCTAssertTrue(session.contains("SoundEffectAccess.shared.setHeld(false)"))
        // Both ownership changes must join the stop before changing hardware.
        for (method, operation) in [("func beginRecordingHold()", "setRecordingCategory()"),
                                    ("func deactivateIfIdle()", "deactivate()")] {
            let start = try XCTUnwrap(session.range(of: method))
            let next = try XCTUnwrap(session.range(of: operation, range: start.upperBound..<session.endIndex))
            let code = session[start.upperBound..<next.lowerBound]
            XCTAssertTrue(code.contains("let stopped = SoundEffectAccess.shared.stopSounding()"))
            XCTAssertTrue(code.contains("await stopped.value"))
        }
        let hub = try source("Phone/PhoneAudioEditorHub.swift")
        let punch = try XCTUnwrap(hub.range(of: "await model.togglePunchIn()"))
        XCTAssertTrue(hub[..<punch.lowerBound].contains("await ready?.value"))
        let service = try source("Services/SoundEffectService.swift")
        XCTAssertTrue(service.contains("guard let allowed = SoundEffectAccess.shared.permission()"))
        XCTAssertTrue(service.contains("guard allowed(), volume.isFinite, volume > 0 else { return }"))
        XCTAssertTrue(service.contains("guard await PhoneAudioSession.shared.beginCue("))
        XCTAssertTrue(session.contains("calls.calls.contains { !$0.hasEnded }"))
        XCTAssertTrue(session.contains("interrupted: policy.blocksCues, inCall: calls.inCall"))
        XCTAssertTrue(service.contains("await PhoneAudioSession.shared.endCue(id)"))
        XCTAssertTrue(session.contains("setCategory(.playback, mode: .default, options: [.mixWithOthers])"))
        let cue = try XCTUnwrap(session.range(of: "func beginCue("))
        let release = try XCTUnwrap(session.range(of: "func endCue(", range: cue.upperBound..<session.endIndex))
        let reservation = session[cue.lowerBound..<release.lowerBound]
        XCTAssertFalse(reservation.contains("setActive(true)"))
        XCTAssertTrue(session.contains("if wasMixing { deactivate() }"))
        XCTAssertTrue(session.contains("if !isConfigured && !isHeldForRecording { configure() }"))
        XCTAssertTrue(session.contains("if !isConfigured { configure() }"))
        XCTAssertTrue(session.contains("guard isConfigured else { return false }"))
        XCTAssertTrue(session.contains("cues.bookBegan()"))
        XCTAssertTrue(session.contains("if cues.ended(id) { deactivate() }"))
        XCTAssertTrue(service.contains("AVAudioPlayer(contentsOf: url)"))
        XCTAssertTrue(service.contains("await self?.stopAll()"))
        XCTAssertFalse(service.contains("AudioServicesPlaySystemSound"))
        XCTAssertFalse(service.contains("temporaryDirectory"))
        XCTAssertFalse(service.contains("AVAudioSession"))
        XCTAssertFalse(service.contains("activateForPlayback("))
    }

    /// While the audio session is held for recording, no book may start, the
    /// session is not let go when the app leaves the screen, a media reset
    /// sets the recording category again, and the Record screen hears the
    /// system's events: read from the session's source, which only the
    /// iPhone compiles and whose unit tests may name no audio session.
    func testTheAudioSessionHeldForRecording() throws {
        let session = try source("Platform/iOS/Services/PhoneAudioSession.swift")
        XCTAssertTrue(session.contains("guard !isHeldForRecording, activateForPlayback() else {"), "a book could start into a recording")
        let letGo = try XCTUnwrap(session.range(of: "func deactivateIfIdle() {"))
        let held = try XCTUnwrap(session.range(of: "guard !isHeldForRecording else {", range: letGo.upperBound..<session.endIndex))
        let idle = try XCTUnwrap(session.range(of: "guard !aBookPlaysOrWaits() else {", range: letGo.upperBound..<session.endIndex))
        XCTAssertLessThan(held.lowerBound, idle.lowerBound, "a take recording with the screen locked would lose the session")
        let configure = try XCTUnwrap(session.range(of: "func configure() {"))
        let playback = try XCTUnwrap(session.range(of: "setCategory(.playback", range: configure.upperBound..<session.endIndex))
        let recording = try XCTUnwrap(session.range(of: "guard !isHeldForRecording else {", range: configure.upperBound..<session.endIndex))
        XCTAssertLessThan(recording.lowerBound, playback.lowerBound, "a media reset would set the reader's category under a take")
        XCTAssertTrue(session.contains("if isHeldForRecording {\n            recordingEventHandler?(event)"))
        // The controller pauses the books before it takes the hold, and gives the hold back as the screen closes.
        let controller = try source("Platform/iOS/Views/Recording/RecordingWindowController+iOS.swift")
        let pause = try XCTUnwrap(controller.range(of: "let pausedBooks = pauseBooks()"))
        let hold = try XCTUnwrap(controller.range(of: "if let ready = beginAudioHold()"))
        XCTAssertLessThan(pause.lowerBound, hold.lowerBound, "the session's category would change under a book that plays")
        XCTAssertTrue(controller.contains("        endAudioHold()\n"))
    }
}
