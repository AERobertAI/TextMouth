import XCTest

/// Recording on the iPhone, as XCUITest reads it in the simulator (FR53,
/// phases R1 and R2): New Recording… in the Add to Library sheet, and the New
/// Recording screen's order, labels, values, and audit.
///
/// **Nothing is recorded.** No test presses Record, Pause, Resume, Stop, or
/// Add Marker, so no microphone is opened and iOS's permission question never
/// appears; nothing is typed, and nothing plays. Opening the screen only sets
/// the audio session's category, which activates nothing. What recording
/// does is tested with stand-ins for the microphone, on the Mac
/// (`AudioEngineRecordingBackendTests`, `RecordingSystemPauseTests`) and in
/// the iPhone's unit tests (`PhoneRecordingTests`).
final class RecordingUITests: TextMouthUITestCase {

    /// Opens Add to Library, then New Recording…, and waits for the screen.
    ///
    /// Both taps go through `tap(_:until:in:what:)`, which taps again when a tap does nothing. In the full suite of
    /// November 30 (run 46411195653) the simulator dropped the tap on New Recording…: the Add to Library sheet stayed up
    /// for the whole minute, so the row's action, which closes the sheet first, never ran. The same code passed in two
    /// trains and in every earlier suite. A row that never works still fails, after three taps.
    private func openNewRecording(in app: XCUIApplication) {
        tap(app.buttons["Add to Library"], until: app.buttons["New Recording…"], in: app, what: "Add to Library")
        tap(app.buttons["New Recording…"], until: app.buttons["Record"], in: app, what: "New Recording…")
    }

    /// The words inside the Level button, "Level: not recording", a plain `Text` in the body style that grows and
    /// wraps: the audit called its Dynamic Type "partially unsupported" in train 1128-1206, as it does the Library's
    /// summary row and the Add to Library sheet's note, for a cause not known. Matched by its whole words, the Dynamic
    /// Type kind, and Apple's exact short description, so a fixed font (which reads "unsupported", and
    /// `PhoneFontPolicyTests` refuses in the source) still fails, and so does any other finding on it.
    private static let levelLine = Accepted(
        type: .dynamicType, label: "Level: not recording",
        why: "the Level button's words: a plain Text that grows and wraps, flagged as the Library's summary is",
        description: "Dynamic Type font sizes are partially unsupported"
    )

    /// The New Recording screen reads its heading, Close, the Microphone,
    /// Title, and Save in rows, then Record, Stop, Add Marker, the elapsed
    /// time, and the level, in that order; each control that has a value says
    /// it; and Stop and Add Marker are dimmed until a take is under way.
    func testTheNewRecordingScreenHasItsOrder() throws {
        let app = try launch(sendingTheBook: false)
        openNewRecording(in: app)

        let elements = try elementsOfSheet(titled: "New Recording", in: app)
        assertOrder([
            "New Recording", "Close", "Microphone", "Title", "Save in", "Record", "Stop", "Add Marker", "Elapsed", "Level",
            "Announce level every 10 seconds",
        ], in: elements)
        let levels = app.switches["Announce level every 10 seconds"]
        XCTAssertEqual(levels.value as? String, "0")
        press(switch: levels, expecting: true, in: app)

        // Nothing is recording: the time is zero, the level says so, and the
        // buttons that need a take do nothing yet.
        XCTAssertEqual(app.staticTexts["Elapsed"].value as? String, "0 seconds", "The elapsed time's value:\n\(Self.describe(elements))")
        XCTAssertEqual(app.buttons["Level"].value as? String, "Not recording", "The level's value:\n\(Self.describe(elements))")
        XCTAssertEqual(app.buttons["Save in"].value as? String, "Library","The folder's value:\n\(Self.describe(elements))")
        XCTAssertFalse(app.buttons["Stop"].isEnabled, "Stop could be pressed with nothing recording")
        XCTAssertFalse(app.buttons["Add Marker"].isEnabled, "Add Marker could be pressed with nothing recording")
        let title = app.textFields["Title"].value as? String ?? ""
        XCTAssertTrue(title.hasPrefix("Recording "), "The title a recording starts with: \"\(title)\"")
    }

    /// The New Recording screen passes Apple's audit, and Close returns to
    /// the Library, where a book can be added again.
    func testTheNewRecordingScreenPassesTheAuditAndCloses() throws {
        let app = try launch(sendingTheBook: false)
        openNewRecording(in: app)

        // The buttons that do nothing yet are dimmed in the system's gray. Record is dimmed too where the simulator
        // offers no microphone, and so is the Microphone row.
        let accepted: [Accepted] = [
            .navigationTitle("New Recording"), .barItem("Close"),
            .dimmedButton("Stop"), .dimmedButton("Add Marker"), .dimmedButton("Record"), .dimmedButton("Microphone"),
            .clippedField("Title"), Self.levelLine,
        ]
        try audit(app, screen: "New Recording screen", accepting: accepted)

        app.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: Self.patience), "Close did not return to the Library:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Record"].exists, "The New Recording screen stayed")
        XCTAssertTrue(app.buttons["Add to Library"].isHittable, "The Library's Add to Library button after the screen closed")
    }
}
