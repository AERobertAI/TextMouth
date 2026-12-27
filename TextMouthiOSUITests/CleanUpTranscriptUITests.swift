import XCTest

/// Clean Up Transcript (Experimental)… on the iPhone (FR96): Book Actions opens the Clean Up sheet over the reader, its
/// elements in order and past Apple's audit; Edit Rules… opens the rules in the app's own editor over the sheet, and
/// each closes to what was under it. Rules typed there change the text the reader shows, and Undo Cleanup puts it back. A
/// cleanup that fails says why in the place of the sheet's lines, and VoiceOver goes there.
///
/// The book is a silent recording with a transcript beside it, sent as a folder, in the app's own sandbox
/// (TEXTMOUTH_UI_TEST). The tests that type or press a key make sound (the keyboard's clicks), and skip where sound
/// isn't allowed. The one that turns VoiceOver on skips unless a run sent by hand asks for that
/// (`VoiceOverUITestSupport.swift`). What the sheet says in every state, and what a cleanup saves, are the shared tests'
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
    /// What the sheet says of a cleanup whose transcript changed after the sheet showed it.
    private static let failure = "Couldn't clean up the transcript of Harbour Survey: "
        + "The transcript changed since this was shown. Reopen Clean Up Transcript to see the changes."

    /// Opens the reader on a silent audiobook of six seconds, whose transcript is two sentences.
    /// Keep motion for the nested sheets, Escape and VoiceOver. The other tests check the resulting words.
    private func launchIntoATranscribedBook(environment: [String: String] = [:]) throws -> XCUIApplication {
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
        return try launchIntoTheReader(sendingBookAt: folder.path, environment: environment)
    }

    /// An editable audiobook gives the source of its transcript in one
    /// accessible Book Information row, as a downloaded episode does.
    func testBookInformationNamesTheImportedTranscriptOnce() throws {
        let app = try launchIntoATranscribedBook(environment: Self.withoutAnimations)
        let title = "Book Information"
        _ = try openReaderSheet("Book Info", titled: title, waitingFor: "Save", in: app)
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Transcript")).firstMatch
        try scrollToTheRun(from: row, through: row, in: app)
        let details = try elementsOfSheet(titled: title, in: app)
        // The row's label is its name and its value together, as VoiceOver
        // reads it. XCTest also lists the row's two texts below it, and the
        // name alone, "Transcript", isn't a row.
        let rows = details.filter { $0.label.hasPrefix("Transcript, ") }
        XCTAssertEqual(rows.count, 1, Self.describe(details))
        let detail = try XCTUnwrap(rows.first, Self.describe(details))
        let words = detail.label + " " + (detail.value ?? "")
        XCTAssertEqual(words.components(separatedBy: "Harbour Survey.vtt").count - 1, 1, words)
        XCTAssertTrue(words.contains("at import"), words)

        let sheet = app.navigationBars[title]
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), app.debugDescription)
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

    /// Opens the Clean Up sheet, types a rule over TextMouth's own file, and saves it. Returns the sheet's title bar once
    /// the sheet says what the rule changes.
    private func openTheSheetWithARule(in app: XCUIApplication) throws -> XCUIElement {
        let sheet = openTheSheet(in: app)
        let editor = openTheRules(in: app)
        try replaceText(
            of: textView(in: app), named: "text view in the editor",
            with: #"{"version":2,"date":"2026-12-21","rules":[{"pattern":"breakwater","replacement":"pier"}]}"#, in: app
        )
        editor.buttons["Save"].tap()
        XCTAssertTrue(editor.disappears(within: Self.patience), "Save left the editor open:\n\(app.debugDescription)")
        XCTAssertTrue(
            app.staticTexts["1 correction in 1 sentence."].appears(within: Self.patience),
            "The sheet does not say what the rule changes:\n\(app.debugDescription)"
        )
        return sheet
    }

    /// Changes a word of the transcript in the app's library behind the open sheet, as a newer transcript that a sync
    /// brings would, so that the cleanup the sheet offers fails. In the simulator the app's container stands beside the
    /// test runner's, and each can reach the other's files: the app reads the book a test sends it that way. A launch
    /// keeps its library in the app's temporary folder, and this launch's transcript is the newest there.
    private func changeTheTranscriptBehindTheSheet() throws {
        let files = FileManager.default
        let containers = files.temporaryDirectory.deletingLastPathComponent().deletingLastPathComponent()
        var kept: (file: URL, date: Date)?
        for container in try files.contentsOfDirectory(at: containers, includingPropertiesForKeys: nil) {
            let everything = files.enumerator(
                at: container.appendingPathComponent("tmp"), includingPropertiesForKeys: [.contentModificationDateKey]
            )
            while let file = everything?.nextObject() as? URL {
                guard file.lastPathComponent == "transcript.json",
                      let date = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      date > kept?.date ?? .distantPast else { continue }
                kept = (file, date)
            }
        }
        let file = try XCTUnwrap(kept?.file, "No app beside the test runner keeps a transcript in \(containers.path)")
        let transcript = try String(contentsOf: file, encoding: .utf8)
        // The new word is as long as the old one, so the places of the words after it still hold.
        let changed = transcript.replacingOccurrences(of: "painting", with: "cleaning")
        XCTAssertNotEqual(changed, transcript, "The transcript at \(file.path) is not this test's")
        try changed.write(to: file, atomically: true, encoding: .utf8)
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
        XCTAssertTrue(editor.disappears(within: Self.patience), "Cancel left the editor open:\n\(app.debugDescription)")
        assertStaysOpen(sheet, in: app)

        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Cancel left the sheet open:\n\(app.debugDescription)")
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

        XCTAssertTrue(editor.disappears(within: Self.patience), "Escape left the editor open:\n\(app.debugDescription)")
        assertStaysOpen(sheet, in: app)

        try pressHardwareEscape()

        XCTAssertTrue(sheet.disappears(within: Self.patience), "Escape left the sheet open:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Book Actions"].appears(within: Self.patience), "The reader is not under the sheet:\n\(app.debugDescription)")
    }

    /// The reader shows the transcript. A rule typed over TextMouth's own file and saved shows what it changes; Apply
    /// changes the text the reader shows; and Undo Cleanup, offered then, puts it back.
    func testATypedRuleCleansUpTheTranscriptAndUndoPutsItBack() throws {
        try requireSound("Typing")
        let app = try launchIntoATranscribedBook(environment: Self.withoutAnimations)
        try waitForTheText(toHold: "The breakwater needs painting.", in: app)

        let sheet = try openTheSheetWithARule(in: app)

        assertOrder(
            ["Rules: your copy…", Self.editRules, "1 correction in 1 sentence.", "Changes by rule", "“breakwater” becomes “pier”: 1 correction.…"],
            in: try elementsOfSheet(titled: Self.sheetTitle, in: app)
        )
        sheet.buttons["Apply"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Apply left the sheet open:\n\(app.debugDescription)")
        try waitForTheText(toHold: "The pier needs painting.", in: app)

        _ = openTheSheet(in: app)
        app.buttons["Undo Cleanup"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Undo Cleanup left the sheet open:\n\(app.debugDescription)")
        try waitForTheText(toHold: "The breakwater needs painting.", in: app)
    }

    /// A cleanup that fails puts why in the place of the sheet's lines and buttons, with Close, and leaves the text the
    /// reader shows as it was.
    func testACleanupThatFailsSaysWhyAndLeavesTheText() throws {
        try requireSound("Typing")
        let app = try launchIntoATranscribedBook(environment: Self.withoutAnimations)
        let sheet = try openTheSheetWithARule(in: app)
        try changeTheTranscriptBehindTheSheet()

        sheet.buttons["Apply"].tap()

        let close = sheet.buttons["Close"]
        XCTAssertTrue(close.appears(within: Self.patience), "The cleanup did not fail, or Close is not offered:\n\(app.debugDescription)")
        assertOrder([Self.sheetTitle, "Close", Self.failure], in: try elementsOfSheet(titled: Self.sheetTitle, in: app))
        XCTAssertFalse(sheet.buttons["Apply"].exists, "Apply is still offered after the failure")
        XCTAssertFalse(app.buttons[Self.editRules].exists, "Edit Rules… is still offered after the failure")
        keepScreenshot(of: app, named: "Clean Up sheet after a failure")

        close.tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Close left the sheet open:\n\(app.debugDescription)")
        try waitForTheText(toHold: "The breakwater needs painting.", in: app)
    }

    /// VoiceOver goes to why a cleanup failed, reads it there, and stays (the user's answer of December 21). The service
    /// can't tell words said twice in a row from words said once: that is `PhoneTranscriptCleanupSheetTests`' to hold.
    func testVoiceOverGoesToWhyACleanupFailed() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "cleanup-failure")
        try requireSound("Typing")
        // All but the press comes before VoiceOver is on: with it on, a tap only moves VoiceOver.
        let app = try launchIntoATranscribedBook()
        let sheet = try openTheSheetWithARule(in: app)
        try changeTheTranscriptBehindTheSheet()
        try turnOn(service, record: record)
        // One wrong place hides no other: a run on GitHub is the price of each answer.
        continueAfterFailure = true
        let close = sheet.buttons["Close"]
        try pressUnderVoiceOver(sheet.buttons["Apply"], called: "Apply", until: { close.exists }, service: service, record: record)

        let heard = listen(service, record: record, after: "Apply", for: 6)

        record.speech("moveBackward to read VoiceOver's place") { try service.moveBackward() }
        let place = record.speech("moveForward to read VoiceOver's place") { try service.moveForward() }
        // The service cuts VoiceOver's words after 64 characters.
        let beginning = "Couldn't clean up the transcript of Harbour Survey"
        let lines = record.lines.joined(separator: "\n")
        XCTAssertEqual(heard.last?.contains(beginning), true, "The reason is not the last thing VoiceOver said by itself:\n\(lines)")
        XCTAssertEqual(place?.contains(beginning), true, "VoiceOver is not on the reason:\n\(lines)")
    }
}
