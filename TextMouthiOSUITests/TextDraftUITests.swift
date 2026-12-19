import XCTest

/// The question the iPhone asks as TextMouth opens about a text typed in New from Text that never became a book (B106): how
/// it reads, and that its answers do what they say.
///
/// Each launch finds the text it asks for (`PhoneLaunchRequest.textDraftVariable`), so nothing is typed and nothing sounds.
///
/// The test named for VoiceOver turns it on, by the probe's rule (`VoiceOverProbeUITests`): it skips unless the probe's
/// variable is 1, which only a run sent by hand with the probe's request key sets.
final class TextDraftUITests: TextMouthUITestCase {
    /// The text each launch finds, and the title it was typed under (`PhoneLaunchRequest.textLeftBehind(_:)`).
    private static let text = "Coil the line and dry it before stowing."
    private static let title = "Left Behind"
    /// The question's heading, and what it asks.
    private static let heading = "New Book from Text"
    private static let question = "Continue editing your unsaved text?"

    /// The question reads in the order of its answers and passes the audit. Continue opens the editor on the text, its title
    /// and its folder, and Add to Library makes the book.
    func testContinueOpensTheTextAndAddMakesItsBook() throws {
        let app = try launchFindingTheText()
        assertOrder([Self.heading, Self.question, "Continue", "Not Now"], in: try elementsOfSheet(titled: Self.heading, in: app))
        try audit(app, screen: "The question about unsaved text", accepting: [.navigationTitle(Self.heading)])

        app.buttons["Continue"].tap()
        let textArea = app.textViews["Text content"]
        XCTAssertTrue(textArea.appears(within: Self.patience), "The text never opened:\n\(app.debugDescription)")
        XCTAssertEqual(textArea.value as? String, Self.text)
        XCTAssertEqual(app.textFields["Title"].value as? String, Self.title)
        assertOrder(["Title", "Author", "Save in, Library", "Text content"], in: try elementsOfSheet(titled: Self.heading, in: app))

        app.buttons["newFromTextAdd"].tap()
        XCTAssertTrue(
            button(beginning: Self.title, in: app).waitForExistence(timeout: Self.patience),
            "The text never became a book:\n\(app.debugDescription)"
        )
        XCTAssertFalse(app.staticTexts[Self.question].exists, "The question came back:\n\(app.debugDescription)")
    }

    /// Not Now leaves the Library, with no editor and no book.
    func testNotNowLeavesTheLibrary() throws {
        let app = try launchFindingTheText()
        app.buttons["Not Now"].tap()
        XCTAssertTrue(
            app.staticTexts[Self.question].waitForNonExistence(timeout: Self.patience), "Not Now left the question up:\n\(app.debugDescription)"
        )
        // An editor would be up within a second or so.
        XCTAssertFalse(app.textViews["Text content"].waitForExistence(timeout: 3), "The text opened all the same:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Add to Library"].exists, "The Library is not back:\n\(app.debugDescription)")
        XCTAssertFalse(button(beginning: Self.title, in: app).exists, "Not Now made a book:\n\(app.debugDescription)")
    }

    /// VoiceOver hears what the question asks as it comes up, wherever iOS puts it (B104). Where it goes as the text then
    /// opens is only written down.
    func testVoiceOverHearsTheQuestionAboutUnsavedText() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "text-draft")
        try turnOn(service, record: record)
        let app = try launchFindingTheText()
        let heard = listen(service, record: record, after: "the question came up", for: 8)
        try pressUnderVoiceOver(
            app.buttons["Continue"], called: "Continue", until: { app.textViews["Text content"].exists }, service: service, record: record
        )
        _ = listen(service, record: record, after: "Continue", for: 6)

        let lines = record.lines.joined(separator: "\n")
        XCTAssertTrue(heard.contains { $0.contains(Self.question) }, "The question was not heard:\n\(lines)")
    }

    /// Launches the app on a text left behind and waits for the question about it.
    private func launchFindingTheText() throws -> XCUIApplication {
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_TEXT_DRAFT": Self.text])
        XCTAssertTrue(
            app.staticTexts[Self.question].appears(within: Self.patience), "The question never came up:\n\(app.debugDescription)"
        )
        return app
    }
}
