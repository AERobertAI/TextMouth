import XCTest

/// Clean Up Transcript (Experimental)… on the iPhone (FR96): Book Actions opens the Clean Up sheet over the reader, its
/// elements in order and past Apple's audit; Edit Rules… opens the rules in the app's own editor over the sheet, and
/// each closes to what was under it. Rules typed there change the text the reader shows, and Undo Cleanup puts it back.
///
/// The book is a silent recording with a transcript beside it, sent as a folder, in the app's own sandbox
/// (TEXTMOUTH_UI_TEST). The tests that type or press a key make sound (the keyboard's clicks), and skip where sound
/// isn't allowed. What the sheet says in every state, and what a cleanup saves, are the shared tests'
/// (`TranscriptCleanupSheetTests`, `PhoneCleanupRulesEditingTests`).
@MainActor
final class CleanUpTranscriptUITests: TextMouthUITestCase {
    /// The command's name in Book Actions.
    private static let command = "Clean Up Transcript (Experimental)…"
    /// The sheet's title, which names the book.
    private static let sheetTitle = "Clean Up the Transcript of Harbour Survey"
    /// The button that opens the rules.
    private static let editRules = "Edit Rules…"
    /// The editor's title over the rules.
    private static let editorTitle = "Cleanup Rules"

    /// Opens the reader on a silent audiobook of six seconds, whose transcript is two sentences.
    private func launchIntoATranscribedBook() throws -> XCUIApplication {
        let recording = URL(fileURLWithPath: try writeSilentWAV(named: "Harbour Survey.wav", seconds: 6))
        // Inside the recording's own folder, which goes as the test ends.
        let folder = recording.deletingPathExtension()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try FileManager.default.moveItem(at: recording, to: folder.appendingPathComponent(recording.lastPathComponent))
        let transcript = """
        WEBVTT

        00:00:00.000 --> 00:00:03.000
        The breakwater needs painting.

        00:00:03.000 --> 00:00:05.500
        The harbour master keeps the key.

        """
        try transcript.write(to: folder.appendingPathComponent("Harbour Survey.vtt"), atomically: true, encoding: .utf8)
        return try launchIntoTheReader(sendingBookAt: folder.path)
    }

    /// Opens the Clean Up sheet from the reader's Book Actions, and returns its title bar once the sheet has read the
    /// transcript and the rules.
    private func openTheSheet(in app: XCUIApplication) -> XCUIElement {
        let command = app.buttons[Self.command]
        tap(app.buttons["Book Actions"], until: command, in: app, what: "Book Actions")
        tap(command, until: app.buttons[Self.editRules], in: app, what: "the Clean Up command")
        return app.navigationBars[Self.sheetTitle]
    }

    /// Opens the rules from the sheet, and returns the editor's title bar.
    private func openTheRules(in app: XCUIApplication) -> XCUIElement {
        let editor = app.navigationBars[Self.editorTitle]
        tap(app.buttons[Self.editRules], until: editor, in: app, what: Self.editRules)
        return editor
    }

    /// Types `text` in the place of everything the editor's text view holds: a tap gives the view the keyboard,
    /// Command-A selects its text, and the typing replaces what is selected. `type(_:into:named:in:)` is no use here: it
    /// taps the view again when a hardware key has put the keyboard on the screen away, and a tap lets the selection go.
    private func replaceTheRules(with text: String, in app: XCUIApplication) throws {
        try requireSound("Typing")
        let area = textView(in: app)
        XCTAssertTrue(area.appears(within: Self.patience), "The editor has no text view:\n\(app.debugDescription)")
        area.tap()
        XCTAssertTrue(app.keyboards.firstMatch.appears(within: Self.patience), "The tap raised no keyboard")
        dismissKeyboardIntroduction(in: app)
        app.typeKey("a", modifierFlags: .command)
        area.typeText(text)
        XCTAssertEqual(area.value as? String, text, "The editor does not hold what was typed, and that alone")
    }

    /// Waits for the reader's text to hold `words`, which follows a cleanup a moment later.
    private func waitForTheText(toHold words: String, in app: XCUIApplication) throws {
        var text = try bookContent(in: app)
        try Self.repeatUntil(text.contains(words), atMost: 20) {
            Thread.sleep(forTimeInterval: 0.5)
            text = try bookContent(in: app)
        }
        XCTAssertTrue(text.contains(words), "The reader's text never held \"\(words)\": \(text)")
    }

    /// The sheet reads its title, Cancel and Apply, the lines about the rules with Edit Rules…, and what they would
    /// change, which is nothing: TextMouth comes with no rule. The rules open over it, and Cancel leaves the editor for
    /// the sheet and the sheet for the reader.
    func testTheSheetHasItsOrderAndTheRulesOpenOverIt() throws {
        let app = try launchIntoATranscribedBook()

        let sheet = openTheSheet(in: app)

        assertStaysOpen(sheet, in: app)
        assertOrder(
            [
                Self.sheetTitle, "Cancel", "Apply", "Experimental.…", "Rules: TextMouth's own…", "TextMouth has no rules of its own…",
                Self.editRules, "No rule changes this transcript.",
            ],
            in: try elementsOfSheet(titled: Self.sheetTitle, in: app)
        )
        XCTAssertFalse(sheet.buttons["Apply"].isEnabled, "Apply can be pressed with nothing to change")
        XCTAssertFalse(app.buttons["Undo Cleanup"].exists, "Undo Cleanup is offered for a transcript never cleaned up")
        keepScreenshot(of: app, named: "Clean Up sheet")
        // Dynamic Type's findings are kept and don't fail, as on the other sheets made of plain lines: Apple's check names
        // some of their last ones "partially unsupported", though they grow and wrap (`testTheTranscribeAudioSheetHasItsOrder`).
        try audit(
            app, screen: "Clean Up sheet", informing: .dynamicType,
            accepting: [.navigationTitle(Self.sheetTitle), .barItem("Cancel"), .barItem("Apply")]
        )

        let editor = openTheRules(in: app)
        assertStaysOpen(editor, in: app)
        XCTAssertEqual(
            (textView(in: app).value as? String)?.contains("\"rules\""), true, "The editor does not hold the rules:\n\(app.debugDescription)"
        )
        editor.buttons["Cancel"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: Self.patience), "Cancel left the editor open:\n\(app.debugDescription)")
        assertStaysOpen(sheet, in: app)

        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Cancel left the sheet open:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Book Actions"].appears(within: Self.patience), "The reader is not under the sheet:\n\(app.debugDescription)")
    }

    /// A keyboard's Escape leaves one screen at a time: the rules for the sheet, and the sheet for the reader.
    func testEscapeLeavesTheRulesAndThenTheSheet() throws {
        try requireSound("Sending Escape to the Clean Up sheet")
        let app = try launchIntoATranscribedBook()
        let sheet = openTheSheet(in: app)
        let editor = openTheRules(in: app)
        assertStaysOpen(editor, in: app)

        try pressHardwareEscape()

        XCTAssertTrue(editor.waitForNonExistence(timeout: Self.patience), "Escape left the editor open:\n\(app.debugDescription)")
        assertStaysOpen(sheet, in: app)

        try pressHardwareEscape()

        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Escape left the sheet open:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Book Actions"].appears(within: Self.patience), "The reader is not under the sheet:\n\(app.debugDescription)")
    }

    /// The reader shows the transcript. A rule typed over TextMouth's own file and saved shows what it changes; Apply
    /// changes the text the reader shows; and Undo Cleanup, offered then, puts it back.
    func testATypedRuleCleansUpTheTranscriptAndUndoPutsItBack() throws {
        try requireSound("Typing")
        let app = try launchIntoATranscribedBook()
        try waitForTheText(toHold: "The breakwater needs painting.", in: app)
        let sheet = openTheSheet(in: app)
        let editor = openTheRules(in: app)
        try replaceTheRules(
            with: #"{"version":2,"date":"2026-12-21","rules":[{"pattern":"breakwater","replacement":"pier"}]}"#, in: app
        )

        editor.buttons["Save"].tap()

        XCTAssertTrue(editor.waitForNonExistence(timeout: Self.patience), "Save left the editor open:\n\(app.debugDescription)")
        XCTAssertTrue(
            app.staticTexts["1 correction in 1 sentence."].appears(within: Self.patience),
            "The sheet does not say what the rule changes:\n\(app.debugDescription)"
        )
        assertOrder(
            ["Rules: your copy…", Self.editRules, "1 correction in 1 sentence.", "Changes by rule", "“breakwater” becomes “pier”: 1 correction.…"],
            in: try elementsOfSheet(titled: Self.sheetTitle, in: app)
        )
        sheet.buttons["Apply"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Apply left the sheet open:\n\(app.debugDescription)")
        try waitForTheText(toHold: "The pier needs painting.", in: app)

        _ = openTheSheet(in: app)
        app.buttons["Undo Cleanup"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Undo Cleanup left the sheet open:\n\(app.debugDescription)")
        try waitForTheText(toHold: "The breakwater needs painting.", in: app)
    }
}
