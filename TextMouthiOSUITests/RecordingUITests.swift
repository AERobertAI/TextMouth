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
    private func openNewRecording(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: Self.patience), "No Add to Library:\n\(app.debugDescription)")
        app.buttons["Add to Library"].tap()
        XCTAssertTrue(
            app.buttons["New Recording…"].waitForExistence(timeout: Self.patience),
            "No New Recording… in the sheet:\n\(app.debugDescription)"
        )
        app.buttons["New Recording…"].tap()
        XCTAssertTrue(
            app.buttons["Record"].waitForExistence(timeout: Self.patience),
            "The New Recording screen never opened:\n\(app.debugDescription)"
        )
    }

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
        ], in: elements)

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
            .clippedField("Title"),
        ]
        try audit(app, screen: "New Recording screen", accepting: accepted)

        app.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: Self.patience), "Close did not return to the Library:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Record"].exists, "The New Recording screen stayed")
        XCTAssertTrue(app.buttons["Add to Library"].isHittable, "The Library's Add to Library button after the screen closed")
    }
}
