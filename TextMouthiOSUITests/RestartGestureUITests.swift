import XCTest

/// The restart gesture's rows in the iPhone's Settings (FR98), under its switch in the Sleep Timer section: the steps of
/// the pattern, Add step, the pattern in words, and the time window. They stand in a class of their own because
/// `ScreenOrderUITests`, which checks the switch's place, already takes most of its job's time. Nothing here sounds.
///
/// Where VoiceOver goes as a step comes or goes, and what it says then, is `PhoneTimerAndMoveVoiceOverUITests`'.
final class RestartGestureUITests: TextMouthUITestCase {
    /// The steps show only while the gesture is on: each a choice that says its event and opens a sheet of them all, which
    /// starts VoiceOver on that event (FR109), with its Remove button after it. The only step left can't be removed. After
    /// the steps come Add step, the whole pattern in words, which follows every change, and the time window, one
    /// adjustable element that says seconds.
    func testTheStepsShowWhileTheGestureIsOnAndThePatternFollowsThem() throws {
        let app = try launch(sendingBookAt: nil, settingsAt: .sleepTimer)
        let first = app.buttons["Step 1"]
        try turnOnTheRestartGesture(in: app) {
            XCTAssertFalse(first.exists, "The steps show while the gesture is off:\n\(app.debugDescription)")
        }
        let removeThird = app.buttons["Remove step 3"]
        try scrollToTheRun(from: first, through: removeThird, in: app)
        assertOrder(
            ["Step 1", "Remove step 1", "Step 2", "Remove step 2", "Step 3", "Remove step 3"], in: try elementsInOrder(of: app)
        )
        XCTAssertEqual(first.value as? String, "Previous track")

        // Two steps go, and the rows left fit one screen with the window after them.
        for (remove, step) in [(removeThird, "Step 3"), (app.buttons["Remove step 2"], "Step 2")] {
            remove.tap()
            XCTAssertTrue(app.buttons[step].disappears(within: Self.patience), "\(step) was not removed:\n\(app.debugDescription)")
        }
        let window = app.descendants(matching: .any)["Gesture time window"].firstMatch
        try scrollToTheRun(from: first, through: window, in: app)
        assertOrder(
            ["Step 1", "Remove step 1", "Add gesture step", "Current pattern: Previous track", "Gesture time window"],
            in: try elementsInOrder(of: app)
        )
        XCTAssertFalse(app.buttons["Remove step 1"].isEnabled, "The only step can be removed")
        XCTAssertEqual(window.value as? String, "2 seconds")

        // Step 1 is made Next track in its sheet, and a step is added after it.
        tap(first, until: app.navigationBars["Step 1"], in: app, what: "Step 1")
        XCTAssertTrue(app.buttons["Previous track"].isSelected, "The event in force is not marked selected:\n\(app.debugDescription)")
        assertListStarts(on: "Previous track", of: "Step 1", in: app)
        app.buttons["Next track"].tap()
        XCTAssertTrue(app.navigationBars["Step 1"].waitForNonExistence(timeout: Self.patience), "Choosing left the sheet open:\n\(app.debugDescription)")
        XCTAssertEqual(first.value as? String, "Next track")
        app.buttons["Add gesture step"].tap()
        XCTAssertTrue(app.buttons["Step 2"].waitForExistence(timeout: Self.patience), "No step was added:\n\(app.debugDescription)")
        XCTAssertTrue(
            app.staticTexts["Current pattern: Next track, then Previous track"].exists,
            "The pattern's words do not follow the steps:\n\(app.debugDescription)"
        )
        keepScreenshot(of: app, named: "Settings, the restart gesture")
    }
}

extension TextMouthUITestCase {
    /// Opens Settings from the Library, scrolls to the restart gesture's switch, which is off in a fresh app, runs
    /// `whileOff`, and turns it on.
    func turnOnTheRestartGesture(in app: XCUIApplication, whileOff: () -> Void = {}) throws {
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        let gesture = app.switches["Enable restart-timer gesture"]
        try scrollToTheRun(from: gesture, through: gesture, in: app)
        XCTAssertEqual(gesture.value as? String, "0", "The gesture is on before the listener turned it on")
        whileOff()
        press(switch: gesture, expecting: true, in: app)
    }
}
