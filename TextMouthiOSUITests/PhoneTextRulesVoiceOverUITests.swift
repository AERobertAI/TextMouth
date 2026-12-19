import XCTest

/// VoiceOver on the iPhone's Text screen (DR32), driven through Xcode 27's `XCUIDevice.shared.voiceOverService` as TL50's
/// probe is: where VoiceOver is once Reset to Defaults' question has closed, and whether the new count of rules is heard
/// after it. The screen asks focus back to the button pressed and queues the count behind VoiceOver's reading of it
/// (`PhoneTextRulesModel.sayOnceFocusIsBack`); neither had been heard on a phone when this was written, so the test
/// writes every call for a person to read and asserts both.
///
/// **It turns VoiceOver on**, so it follows the probe's rule to the letter (`VoiceOverProbeUITests`): it skips unless the
/// probe's variable is 1, which only a run sent by hand with the probe's request key sets, on a GitHub runner; it leaves
/// VoiceOver alone when it is on already; and it turns it off in a teardown added before it is turned on. It plays
/// nothing and types nothing. No train, suite, or command on the development Mac runs it.
///
/// Every call is written as it returns, on a line that begins `VOPROBE text-rules` (`VoiceOverProbeRecord`), so the
/// job's log keeps what VoiceOver said even where the test fails or never ends. The service moves VoiceOver and reads
/// its words; it has no rotor and no press, so a rule's actions (Disable, Move Up, Move Down, Delete) stay hand checks,
/// and a button is pressed by a tap, which with VoiceOver on moves VoiceOver to it, and then the element's own
/// `doubleTap()`.
final class PhoneTextRulesVoiceOverUITests: TextMouthUITestCase {
    /// The question's title, the Mac's.
    static let question = "Reset Text Rules to Defaults?"

    /// How long the test listens to what VoiceOver says by itself once the question has closed, and how often it asks
    /// for its words: the count is said about a second after the close, behind VoiceOver's reading of the button.
    static let listenSeconds: TimeInterval = 5
    static let listenInterval: TimeInterval = 0.25

    /// Why the test stops when VoiceOver cannot be turned on, or a press never takes: thrown, so the test fails with the
    /// record's lines.
    struct Stopped: Error, CustomStringConvertible {
        /// What did not happen.
        let what: String
        /// The record's lines so far.
        let lines: [String]

        var description: String {
            "\(what):\n" + lines.joined(separator: "\n")
        }
    }

    /// Presses `element` as a VoiceOver user does: a tap, which with VoiceOver on moves VoiceOver to it, then a double
    /// tap, which presses what VoiceOver is on; waits for `isDone`. A tap that pressed the element by itself is written,
    /// and no double tap follows it, which would press whatever took its place.
    @available(iOS 27.0, *)
    private func pressUnderVoiceOver(
        _ element: XCUIElement,
        called name: String,
        until isDone: () -> Bool,
        service: XCUIVoiceOverService,
        record: VoiceOverProbeRecord
    ) throws {
        record.action("tap \(name)") { element.tap() }
        record.speech("currentSpeech after the tap on \(name)") { try service.currentSpeech() }
        if Self.wait(1, until: isDone) {
            record.note("the tap on \(name) pressed it by itself")
            return
        }
        record.action("doubleTap \(name)") { element.doubleTap() }
        guard Self.wait(10, until: isDone) else {
            throw Stopped(what: "The press on \(name) never took", lines: record.lines)
        }
    }

    /// Waits at most `seconds` for `isDone`, asking every tenth of a second; returns whether it came.
    private static func wait(_ seconds: TimeInterval, until isDone: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !isDone() {
            guard Date() < end else { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return true
    }

    /// What VoiceOver says by itself for `listenSeconds` after `what`, asked every `listenInterval`: each answer, in
    /// order. `currentSpeech` gives the last thing VoiceOver said, so an answer may repeat the one before it.
    @available(iOS 27.0, *)
    private func listen(_ service: XCUIVoiceOverService, record: VoiceOverProbeRecord, after what: String) -> [String] {
        var heard: [String] = []
        let end = Date().addingTimeInterval(Self.listenSeconds)
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(Self.listenInterval))
            if let words = record.speech("currentSpeech after \(what)", { try service.currentSpeech() }) {
                heard.append(words)
            }
        }
        return heard
    }

    /// VoiceOver's words for the element it is on now, read by a move back and a move forward again, since
    /// `currentSpeech` gives only the last thing said, which may be an announcement.
    @available(iOS 27.0, *)
    private func wordsWhereVoiceOverIs(_ service: XCUIVoiceOverService, record: VoiceOverProbeRecord) -> String? {
        record.speech("moveBackward to read VoiceOver's place") { try service.moveBackward() }
        return record.speech("moveForward to read VoiceOver's place") { try service.moveForward() }
    }

    /// Reset to Defaults under VoiceOver, twice. The question is cancelled first: VoiceOver is back on the Reset
    /// button, and nothing is said of a count. Then it is confirmed: VoiceOver is back on the button, and the new count,
    /// "15 rules (15 enabled)", is among what VoiceOver said by itself after the question closed.
    func testResetReturnsVoiceOverToItsButtonAndTheCountIsHeard() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] == "1", VoiceOverProbeUITests.skipReason
        )
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let record = VoiceOverProbeRecord(place: "text-rules", budget: VoiceOverProbeUITests.budget)
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled, VoiceOverProbeUITests.alreadyOnReason)

        // The screen is opened before VoiceOver is on, since with it on a tap only moves VoiceOver.
        let app = try launch(sendingTheBook: false)
        try openTheTextScreen(in: app)
        let reset = app.buttons[Self.resetTextRules]
        XCTAssertTrue(reset.waitForExistence(timeout: Self.patience), "No Reset to Defaults:\n\(app.debugDescription)")
        turnVoiceOverOffAtTheEnd(service, record: record)
        guard record.action("enable", { try service.enable() }) else {
            throw Stopped(what: "VoiceOver did not start", lines: record.lines)
        }
        let lines = { record.lines.joined(separator: "\n") }
        let alert = app.alerts[Self.question]

        // Cancelled: back on the button, and no count said.
        try pressUnderVoiceOver(reset, called: "Reset to Defaults", until: { alert.exists }, service: service, record: record)
        record.speech("currentSpeech at the question") { try service.currentSpeech() }
        try pressUnderVoiceOver(alert.buttons["Cancel"], called: "Cancel", until: { !alert.exists }, service: service, record: record)
        let afterCancel = listen(service, record: record, after: "Cancel")
        XCTAssertFalse(
            afterCancel.contains { $0.contains(Self.standardRuleCount) },
            "A count was said though nothing was reset:\n\(lines())"
        )
        let placeAfterCancel = wordsWhereVoiceOverIs(service, record: record)
        XCTAssertEqual(
            placeAfterCancel?.hasPrefix(Self.resetTextRules), true,
            "VoiceOver is not back on Reset to Defaults after Cancel:\n\(lines())"
        )

        // Confirmed: the count is heard after the close, and VoiceOver is back on the button.
        try pressUnderVoiceOver(reset, called: "Reset to Defaults", until: { alert.exists }, service: service, record: record)
        try pressUnderVoiceOver(alert.buttons["Reset"], called: "Reset", until: { !alert.exists }, service: service, record: record)
        let afterReset = listen(service, record: record, after: "Reset")
        XCTAssertTrue(
            afterReset.contains { $0.contains(Self.standardRuleCount) },
            "The new count was not heard after the reset:\n\(lines())"
        )
        let placeAfterReset = wordsWhereVoiceOverIs(service, record: record)
        XCTAssertEqual(
            placeAfterReset?.hasPrefix(Self.resetTextRules), true,
            "VoiceOver is not back on Reset to Defaults after the reset:\n\(lines())"
        )
    }
}
