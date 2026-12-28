import XCTest

/// VoiceOver where FR98, FR101, and FR118 change the iPhone's screen under it, driven through Xcode 27's
/// `XCUIDevice.shared.voiceOverService` as TL50's probe is: after a step of the restart gesture is added or removed in
/// Settings, after Move to Library… in the reader's Book Actions is cancelled, then done, and then Back, and after the
/// Cancel of a conversion that Play started.
///
/// **It turns VoiceOver on**, so it follows the probe's rule to the letter (`VoiceOverProbeUITests`): it skips unless the
/// probe's variable is 1, which only a run sent by hand with the probe's request key sets, on a GitHub runner; it leaves
/// VoiceOver alone when it is on already; and it turns it off in a teardown added before it is turned on. It plays
/// nothing, and types the stand-in feed's address before VoiceOver is on.
///
/// Every call is written as it returns, on a line that begins `VOPROBE` and the test's place, such as `reader-move`
/// (`VoiceOverProbeRecord`), so the job's log keeps what VoiceOver said.
final class PhoneTimerAndMoveVoiceOverUITests: TextMouthUITestCase {
    /// How long VoiceOver is listened to after each press: focus is sent about a third of a second after the change, and
    /// what there is to say waits behind VoiceOver's reading of the control it lands on, whose hint alone takes some
    /// seconds: within five, none of FR91's tests like these heard its words on iOS 27.2 (GitHub run 50548322853).
    private static let listenSeconds: TimeInterval = 12
    /// The same for two sentences, each of which waits until VoiceOver has said what comes before it (B100): Book
    /// Actions with its hint, the first sentence, then the second, which began after 12 to 13 seconds on iOS 27.2
    /// (GitHub run 50641986289).
    private static let twoSentencesSeconds: TimeInterval = 24

    // MARK: - Turning VoiceOver On

    /// Skips the test where nobody asked for VoiceOver by hand, or where VoiceOver is on already. Asked before the app is
    /// launched.
    @available(iOS 27.0, *)
    private func skipUnlessVoiceOverMayStart() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] == "1", VoiceOverProbeUITests.skipReason
        )
        try XCTSkipIf(XCUIDevice.shared.voiceOverService.isEnabled, VoiceOverProbeUITests.alreadyOnReason)
    }

    /// Turns VoiceOver on until the test ends, and returns the record of what it says at `place`, or stops the test with
    /// the record's lines. The screen is opened first: with VoiceOver on, a tap only moves VoiceOver.
    ///
    /// From here on a failure doesn't stop the test, so that one wrong place or missing sentence hides no other: these
    /// tests run only by hand, and a whole run on GitHub is the price of each answer. A press that never takes still does.
    @available(iOS 27.0, *)
    private func turnOnVoiceOver(at place: String) throws -> VoiceOverProbeRecord {
        let service = XCUIDevice.shared.voiceOverService
        let record = VoiceOverProbeRecord(place: place, budget: VoiceOverProbeUITests.budget)
        turnVoiceOverOffAtTheEnd(service, record: record)
        continueAfterFailure = true
        guard record.action("enable", { try service.enable() }) else {
            throw VoiceOverTestStopped(what: "VoiceOver did not start", lines: record.lines)
        }
        return record
    }

    // MARK: - Where VoiceOver Is, and What It Said

    /// Presses `element` under VoiceOver until `isDone`, and fails unless VoiceOver is then on the element whose words
    /// hold `place` (VoiceOver may put a word of its own first, such as "selected"). Returns everything VoiceOver said by
    /// itself after the press. Its place is read by a move back and a move forward again, since `currentSpeech` gives only
    /// the last thing said, which may be an announcement.
    @available(iOS 27.0, *)
    private func press(
        _ element: XCUIElement,
        called name: String,
        until isDone: () -> Bool,
        leavesVoiceOverOn place: String,
        record: VoiceOverProbeRecord,
        listeningFor seconds: TimeInterval = PhoneTimerAndMoveVoiceOverUITests.listenSeconds,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> [String] {
        let service = XCUIDevice.shared.voiceOverService
        try pressUnderVoiceOver(element, called: name, until: isDone, service: service, record: record)
        let heard = listen(service, record: record, after: name, for: seconds)
        record.speech("moveBackward to read VoiceOver's place") { try service.moveBackward() }
        let words = record.speech("moveForward to read VoiceOver's place") { try service.moveForward() }
        XCTAssertEqual(
            words?.contains(place), true,
            "VoiceOver is not on \"\(place)\" after \(name):\n\(record.lines.joined(separator: "\n"))", file: file, line: line
        )
        return heard
    }

    /// How many of `heard`, VoiceOver's words asked for four times a second, were `words`, or as much of them as the
    /// service gives: it cuts an announcement after 64 characters.
    private func answers(saying words: String, in heard: [String]) -> Int {
        heard.filter { $0 == String(words.prefix(64)) }.count
    }

    /// Fails unless `words` were heard whole after `name`: they are VoiceOver's last words for a second and a half at
    /// least. Words cut off by VoiceOver's landing on another row were so for half a second (GitHub run 50576715853).
    private func assertHeardWhole(
        _ words: String,
        in heard: [String],
        after name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertGreaterThanOrEqual(
            answers(saying: words, in: heard), 6,
            "\"\(words)\" was not heard whole after \(name): \(heard)", file: file, line: line
        )
    }

    // MARK: - The Tests

    /// Remove step 2, pressed while there are three, leaves VoiceOver on Remove step 2, the next step's button now, and the
    /// two steps left are heard. Pressed again it goes with its step, the last one, and VoiceOver goes to Step 1. Add
    /// gesture step leaves VoiceOver on itself, and both steps are heard.
    func testAddingAndRemovingAGestureStepSaysThePatternAndKeepsVoiceOversPlace() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        let app = try launch(sendingTheBook: false)
        let add = app.buttons["Add gesture step"]
        let removeSecond = app.buttons["Remove step 2"]
        let third = app.buttons["Step 3"]
        try turnOnTheRestartGesture(in: app)
        try scrollToTheRun(from: app.buttons["Step 1"], through: add, in: app)

        let record = try turnOnVoiceOver(at: "restart-gesture")
        let oneStep = "Current pattern: Previous track"
        let twoSteps = "Current pattern: Previous track, then Previous track"
        let removed = try press(
            removeSecond, called: "Remove step 2", until: { !third.exists }, leavesVoiceOverOn: "Remove step 2", record: record
        )
        assertHeardWhole(twoSteps, in: removed, after: "Remove step 2")

        let removedLast = try press(
            removeSecond, called: "Remove step 2, the last", until: { !removeSecond.exists }, leavesVoiceOverOn: "Step 1",
            record: record
        )
        assertHeardWhole(oneStep, in: removedLast, after: "Remove step 2, the last")

        let added = try press(
            add, called: "Add gesture step", until: { removeSecond.exists }, leavesVoiceOverOn: "Add gesture step",
            record: record
        )
        assertHeardWhole(twoSteps, in: added, after: "Add gesture step")
    }

    /// VoiceOver says the name of the gesture's time window once each time it comes to the slider: by a touch, by a flick
    /// from either side, and after a step of its value; and the row is one stop, so a flick away from the slider leaves the
    /// name behind (B131, where the name was a stop of its own above it). Every slider of Settings is the same row,
    /// `PhoneSliderRow`. The words are written to the log, so a run shows what is said twice, if anything is.
    func testAnAdjustableRowSaysItsNameOnce() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        let app = try launch(sendingTheBook: false)
        try turnOnTheRestartGesture(in: app)
        let name = "Gesture time window"
        let slider = app.otherElements[name]
        // The adjustable element and the native slider have the same
        // frame. Waiting for XCTest to find a hit point on the former
        // scrolled past both. Bring the controls on either side on screen
        // so VoiceOver can approach the slider from both directions.
        let add = app.buttons["Add gesture step"]
        let next = app.switches["Move VoiceOver to the spoken paragraph"]
        try scrollToTheRun(from: app.buttons["Step 1"], through: add, in: app)
        try scrollToTheRun(from: add, through: next, in: app)
        XCTAssertTrue(slider.exists, "No adjustable row between Add and Reading:\n\(app.debugDescription)")
        let frame = slider.frame
        XCTAssertFalse(frame.isEmpty)
        XCTAssertGreaterThanOrEqual(frame.minY, add.frame.maxY)
        XCTAssertLessThanOrEqual(frame.maxY, next.frame.minY)
        XCTAssertEqual(slider.value as? String, "2 seconds")

        let record = try turnOnVoiceOver(at: "settings-slider")
        let service = XCUIDevice.shared.voiceOverService
        // Only VoiceOver's own words count here: XCTest also lists the words drawn in the row, where VoiceOver never stops.
        record.action("tap \(name)") { slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        var heard = [("a touch", listen(service, record: record, after: "a touch", for: 6))]
        for time in 1...2 {
            for (back, way) in [(true, "a flick back and one forward"), (false, "a flick forward and one back")] {
                let neighbor = record.speech("away, \(way), \(time)") { try back ? service.moveBackward() : service.moveForward() }
                XCTAssertEqual(neighbor?.contains(name), false, "A second stop beside the slider: \(neighbor ?? "nothing said")")
                let words = record.speech("to the slider, \(way), \(time)") { try back ? service.moveForward() : service.moveBackward() }
                heard.append((way, [words ?? ""] + listen(service, record: record, after: way, for: 5)))
            }
        }
        // A finger's slide up anywhere on the screen is VoiceOver's own step up of the slider it is on. Made across the
        // screen, since XCTest's slide across a low element was too short for VoiceOver.
        record.action("swipe up") { app.swipeUp() }
        heard.append(("a step", listen(service, record: record, after: "a step", for: 5)))

        for (way, words) in heard {
            /// How often each of `words` says the slider's name.
            let counts = words.map { $0.components(separatedBy: name).count - 1 }
            XCTAssertLessThanOrEqual(counts.max() ?? 0, 1, "After \(way) the name was said twice: \(words)")
            if way != "a step" {
                XCTAssertTrue(counts.contains(1), "After \(way) VoiceOver was not on the slider: \(words)")
            }
        }
        XCTAssertEqual(slider.value as? String, "2.5 seconds", "The swipe did not adjust the time window by one step")

        // A slide down must undo exactly one step.
        record.action("swipe down") { app.swipeDown() }
        try waitForValue("2 seconds", of: slider, in: app)
    }

    /// Cancel in the reader, while the audio is converted that Play asked for, takes VoiceOver to Play as the strip goes,
    /// and what it came to is heard whole after (FR118).
    func testCancellingTheConversionThatPlayStartedGoesToPlay() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        let app = try launchIntoABookThatMustBeConverted()
        try pressPlay(in: app)
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.appears(within: Self.patience), "No Cancel after Play:\n\(app.debugDescription)")

        let record = try turnOnVoiceOver(at: "reader-conversion")
        let heard = try press(
            cancel, called: "Cancel", until: { !cancel.exists }, leavesVoiceOverOn: "Play", record: record,
            listeningFor: Self.twoSentencesSeconds
        )
        XCTAssertGreaterThan(answers(saying: "Conversion cancelled.", in: heard), 0, "Nothing told of the cancel: \(heard)")
        assertHeardWhole("“\(Self.audiobookTitle)” is unchanged.", in: heard, after: "Cancel")
    }

    /// Move to Library… from Book Actions, with an episode open: cancelled, VoiceOver is back on Book Actions, and
    /// nothing is said of a move; done, VoiceOver is back there too, and hears where the episode went; and Back takes
    /// VoiceOver to the episode's row in its feed's folder, which says In Library.
    func testTheReadersMoveReturnsVoiceOverToBookActionsAndBackToTheEpisode() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        try requireSound("Typing the feed's address")
        let app = try launchWithTheStandInFeed()
        _ = try openTheNewestEpisode(in: app)

        let record = try turnOnVoiceOver(at: "reader-move")
        let service = XCUIDevice.shared.voiceOverService
        let command = app.buttons["Move to Library…"]
        let sheet = app.navigationBars["Move “\(StandInFeed.newestEpisode)” to Library"]
        // B100 posts each sentence separately so an interruption only retries that sentence.
        let moved = [
            "Moved “\(StandInFeed.newestEpisode)” into the top of your library.",
            "It's a library book now, and its feed lists it In Library."
        ]
        // The sheet's two ways out, each after the sheet is opened from the menu.
        for (way, saysItMoved) in [("Cancel", false), ("Move", true)] {
            let menu = app.buttons["Book Actions"]
            try pressUnderVoiceOver(menu, called: "Book Actions", until: { command.exists }, service: service, record: record)
            try pressUnderVoiceOver(command, called: "Move to Library…", until: { sheet.exists }, service: service, record: record)
            let heard = try press(
                app.buttons[way], called: way, until: { !sheet.exists }, leavesVoiceOverOn: "Book Actions", record: record,
                listeningFor: saysItMoved ? Self.twoSentencesSeconds : Self.listenSeconds
            )
            for sentence in moved {
                if saysItMoved {
                    assertHeardWhole(sentence, in: heard, after: way)
                } else {
                    XCTAssertEqual(answers(saying: sentence, in: heard), 0, "After \(way), VoiceOver said it moved: \(heard)")
                }
            }
        }

        let folder = app.navigationBars[StandInFeed.title]
        _ = try press(
            app.navigationBars.buttons.element(boundBy: 0), called: "Back", until: { folder.exists },
            leavesVoiceOverOn: "\(StandInFeed.newestEpisode), In Library", record: record
        )
    }
}
