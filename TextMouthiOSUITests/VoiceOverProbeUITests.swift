import XCTest

/// TL50's probe on the iPhone: does VoiceOver start in the iOS simulator of GitHub's runner, move, and give back its words,
/// through Xcode 27's `XCUIDevice.shared.voiceOverService`? FR78's page needs tests that VoiceOver's focus never moves
/// under the user, and they can be written only where VoiceOver speaks. It did, in run 47746225434: the second test is
/// the model of such a test.
///
/// **They turn VoiceOver on**, so they run only in a run sent by hand whose request says `"voiceover_probe": true`: then
/// Scripts/agents/run-ios-ui-tests.py, which runs only on a GitHub runner, hands the test runner TEXTMOUTH_VOICEOVER_PROBE=1
/// (Scripts/agents/runner_voiceover_probe.py). No train, suite, scheme, or command on the development Mac sets it, and
/// without it each test skips at once, before it launches anything. Each also leaves VoiceOver alone when VoiceOver is on
/// already, and turns VoiceOver off in a teardown block added before VoiceOver is turned on, which runs however the test
/// ends.
///
/// Every call is written as it returns (`VoiceOverProbeRecord`), on a line that begins `VOPROBE iphone` (or
/// `VOPROBE iphone-focus`), so the job's log (ios-ui.log) keeps the record even when a call never returns; the whole list is
/// attached as well, kept always, with a screenshot (a job uploads its result bundle only when it fails). Each call is
/// bounded by the service's own time-outs (its errors say "within the timeout"), by the probe's budget, past which no call
/// is made, and by the runner's allowance of 300 seconds for one test (TEST_SECONDS in run-ios-ui-tests.py).
final class VoiceOverProbeUITests: TextMouthUITestCase {
    /// The variable that lets the probe turn VoiceOver on (see the class's comment).
    static let probeVariable = "TEXTMOUTH_VOICEOVER_PROBE"

    /// Why a test skips without the variable. It never holds the sound rule's words for a skip, which the runner reads as a
    /// variable that failed to arrive (SOUND_SKIP_MARKER in run-ios-ui-tests.py; a test pins that they differ).
    static let skipReason = "The VoiceOver probe turns VoiceOver on, so it is skipped unless \(probeVariable) is 1, which only a "
        + "run sent by hand with \"voiceover_probe\": true sets (Scripts/agents/runner_voiceover_probe.py)."

    /// Why a test skips when VoiceOver is on as it begins.
    static let alreadyOnReason = "VoiceOver was already on when the probe began, so the probe left it alone."

    /// How many times the first test moves VoiceOver forward.
    static let forwardMoves = 8

    /// The budget for calling VoiceOver, in seconds from a test's start (VoiceOverProbeRecord.budget): the runner's 300
    /// seconds for one test, less the time the app's launch, turning VoiceOver off, and the attachments take.
    static let budget: TimeInterval = 210

    /// The control VoiceOver is put on in the focus test: a button whose words stay the same while the book plays.
    static let focusControl = "Skip forward: Sentence"

    /// The element after `focusControl` in VoiceOver's order (run 47746225434), whose words begin so.
    static let elementAfterFocusControl = "Where Am I?"

    /// How long the book plays under VoiceOver in the focus test, in seconds: long enough for the reader to move on a
    /// sentence or more, and Where Am I?'s time left with it.
    static let playSeconds: TimeInterval = 12

    /// The skip for a simulator older than iOS 27, where the service does not exist.
    static func needsIOS27() -> XCTSkip {
        XCTSkip("XCUIVoiceOverService needs iOS 27, and this simulator runs iOS \(UIDevice.current.systemVersion).")
    }

    /// VoiceOver starts, moves, and speaks in the simulator: the record says what each call did and how long it took. The
    /// test fails when no call came back with words, so a silent VoiceOver keeps the result bundle for a look.
    func testVoiceOverStartsMovesAndSpeaksInTheSimulator() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment[Self.probeVariable] == "1", Self.skipReason)
        guard #available(iOS 27.0, *) else { throw Self.needsIOS27() }
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled, Self.alreadyOnReason)
        let record = VoiceOverProbeRecord(place: "iphone", budget: Self.budget)
        record.note("began: iOS \(UIDevice.current.systemVersion), \(service.debugDescription)")
        let app = try launchIntoTheReader()
        let shown = try elementsInOrder(of: app).prefix(12)
        record.note("the reader is open at \(record.elapsed) s; its first elements: \(Self.describe(Array(shown)))")
        turnOffAtTheEnd(service, record: record, app: app)
        record.action("enable") { try service.enable() }
        record.note("after enable: isEnabled \(service.isEnabled), \(service.debugDescription)")
        record.walk(service, forwardMoves: Self.forwardMoves)
        XCTAssertTrue(record.spoke, "VoiceOver gave no words in any call:\n" + record.lines.joined(separator: "\n"))
    }

    /// FR78's model test: while the book plays and the reader changes under it (the sentence read, Where Am I?'s time
    /// left), VoiceOver stays on the control it was put on. It says nothing new (`currentSpeech()` still gives that
    /// control's words), and its next element is the one that came after the control. Play is pressed before VoiceOver
    /// starts, since with VoiceOver on a tap would move VoiceOver's focus itself.
    func testVoiceOverStaysOnItsControlWhileTheBookPlays() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment[Self.probeVariable] == "1", Self.skipReason)
        guard #available(iOS 27.0, *) else { throw Self.needsIOS27() }
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled, Self.alreadyOnReason)
        let record = VoiceOverProbeRecord(place: "iphone-focus", budget: Self.budget)
        let app = try launchIntoTheReader()
        try pressPlay(in: app)
        turnOffAtTheEnd(service, record: record, app: app)
        guard record.action("enable", { try service.enable() }) else {
            return XCTFail("VoiceOver did not start:\n" + record.lines.joined(separator: "\n"))
        }
        let words = try XCTUnwrap(
            record.moveForward(service, untilWordsBegin: Self.focusControl, limit: Self.forwardMoves + 4),
            "VoiceOver never reached \(Self.focusControl):\n" + record.lines.joined(separator: "\n")
        )
        // The reader's own change, read through the accessibility tree, which leaves VoiceOver where it is.
        let whereAmI = app.buttons[Self.elementAfterFocusControl]
        let before = whereAmI.value as? String ?? ""
        RunLoop.current.run(until: Date().addingTimeInterval(Self.playSeconds))
        let after = whereAmI.value as? String ?? ""
        record.note("Where Am I? read \"\(before)\", then \"\(after)\" after \(Int(Self.playSeconds)) seconds of playing")
        XCTAssertNotEqual(before, after, "The reader did not change while the book played, so nothing was tested")
        XCTAssertTrue(app.buttons["Pause"].exists, "The book stopped playing under VoiceOver:\n\(app.debugDescription)")
        let current = record.speech("currentSpeech") { try service.currentSpeech() }
        XCTAssertEqual(current, words, "VoiceOver said something new while the book played: its focus moved")
        let next = record.speech("moveForward after playing") { try service.moveForward() } ?? ""
        XCTAssertTrue(
            next.hasPrefix(Self.elementAfterFocusControl),
            "VoiceOver's next element was not the one after \(Self.focusControl), so its focus had moved: \(next)"
        )
    }

    /// Turns VoiceOver off when the test ends, however it ends, then keeps the record. Called before VoiceOver is turned
    /// on, so that no test can leave it on.
    @available(iOS 27.0, *)
    private func turnOffAtTheEnd(_ service: XCUIVoiceOverService, record: VoiceOverProbeRecord, app: XCUIApplication) {
        addTeardownBlock { [weak self] in
            record.action("disable", ignoringBudget: true) { try service.disable() }
            record.note("after disable: isEnabled \(service.isEnabled); total \(record.elapsed) s")
            self?.keep(record, of: app)
        }
    }

    /// Attaches the record's lines and a screenshot of the app, both kept whatever the outcome.
    @available(iOS 27.0, *)
    private func keep(_ record: VoiceOverProbeRecord, of app: XCUIApplication) {
        let list = XCTAttachment(string: record.lines.joined(separator: "\n"))
        list.name = "VoiceOver probe: every call (\(record.place))"
        list.lifetime = .keepAlways
        add(list)
        keepScreenshot(of: app, named: "VoiceOver probe: the screen at the end (\(record.place))")
    }
}
