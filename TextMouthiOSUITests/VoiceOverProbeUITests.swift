import XCTest

/// TL50's probe on the iPhone: does VoiceOver start in the iOS simulator of GitHub's runner, move, and give back its words,
/// through Xcode 27's `XCUIDevice.shared.voiceOverService`? FR78's page needs tests that VoiceOver's focus never moves
/// under the user, and they can be written only where VoiceOver speaks.
///
/// **It turns VoiceOver on**, so it runs only in a run sent by hand whose request says `"voiceover_probe": true`: then
/// Scripts/agents/run-ios-ui-tests.py, which runs only on a GitHub runner, hands the test runner TEXTMOUTH_VOICEOVER_PROBE=1
/// (Scripts/agents/runner_voiceover_probe.py). No train, suite, scheme, or command on the development Mac sets it, and
/// without it the test skips at once, before it launches anything. It also leaves VoiceOver alone when VoiceOver is on
/// already, and turns VoiceOver off in a teardown block, which runs however the test ends.
///
/// It opens Alice in the reader as the other interface tests do, turns VoiceOver on, and walks it (`VoiceOverProbeRecord`):
/// eight moves forward, the current speech, and one move backward, in, and out. Every call is written as it returns, on a
/// line that begins `VOPROBE iphone`, so the job's log (ios-ui.log) keeps the record even when a call never returns; the
/// whole list is attached as well, kept always, with a screenshot (a job uploads its result bundle only when it fails).
/// Each call is bounded by the service's own time-outs (its errors say "within the timeout"), by the probe's budget, past
/// which no call is made, and by the runner's allowance of 300 seconds for one test (TEST_SECONDS in run-ios-ui-tests.py).
/// The test fails when no call came back with words, so a silent VoiceOver keeps the result bundle for a look.
final class VoiceOverProbeUITests: TextMouthUITestCase {
    /// The variable that lets the probe turn VoiceOver on (see the class's comment).
    static let probeVariable = "TEXTMOUTH_VOICEOVER_PROBE"

    /// Why the probe skips without the variable. It never holds the sound rule's words for a skip, which the runner reads as
    /// a variable that failed to arrive (SOUND_SKIP_MARKER in run-ios-ui-tests.py; a test pins that they differ).
    static let skipReason = "The VoiceOver probe turns VoiceOver on, so it is skipped unless \(probeVariable) is 1, which only a "
        + "run sent by hand with \"voiceover_probe\": true sets (Scripts/agents/runner_voiceover_probe.py)."

    /// How many times VoiceOver is moved forward.
    static let forwardMoves = 8

    /// The probe's budget for calling VoiceOver, in seconds from its start (VoiceOverProbeRecord.budget): the runner's 300
    /// seconds for one test, less the time the app's launch, turning VoiceOver off, and the attachments take.
    static let budget: TimeInterval = 210

    /// VoiceOver starts, moves, and speaks in the simulator: the record says what each call did and how long it took.
    func testVoiceOverStartsMovesAndSpeaksInTheSimulator() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment[Self.probeVariable] == "1", Self.skipReason)
        guard #available(iOS 27.0, *) else {
            throw XCTSkip("XCUIVoiceOverService needs iOS 27, and this simulator runs iOS \(UIDevice.current.systemVersion).")
        }
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled, "VoiceOver was already on when the probe began, so the probe left it alone.")
        let record = VoiceOverProbeRecord(place: "iphone", budget: Self.budget)
        record.note("began: iOS \(UIDevice.current.systemVersion), \(service.debugDescription)")
        let app = try launchIntoTheReader()
        let shown = try elementsInOrder(of: app).prefix(12)
        record.note("the reader is open at \(record.elapsed) s; its first elements: \(Self.describe(Array(shown)))")
        // From here VoiceOver may be on, so this block turns it off however the test ends, then keeps the record.
        addTeardownBlock { [weak self] in
            record.action("disable", ignoringBudget: true) { try service.disable() }
            record.note("after disable: isEnabled \(service.isEnabled); total \(record.elapsed) s")
            self?.keep(record, of: app)
        }
        record.action("enable") { try service.enable() }
        record.note("after enable: isEnabled \(service.isEnabled), \(service.debugDescription)")
        record.walk(service, forwardMoves: Self.forwardMoves)
        XCTAssertTrue(record.spoke, "VoiceOver gave no words in any call:\n" + record.lines.joined(separator: "\n"))
    }

    /// Attaches the record's lines and a screenshot of the app, both kept whatever the outcome.
    @available(iOS 27.0, *)
    private func keep(_ record: VoiceOverProbeRecord, of app: XCUIApplication) {
        let list = XCTAttachment(string: record.lines.joined(separator: "\n"))
        list.name = "VoiceOver probe: every call"
        list.lifetime = .keepAlways
        add(list)
        keepScreenshot(of: app, named: "VoiceOver probe: the screen at the end")
    }
}
