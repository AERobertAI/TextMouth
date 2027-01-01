import XCTest

/// The iPhone's editor (FR84), which Edit Text…, Edit Manifest…, and Edit
/// Interface Text… share: Book Actions' Edit Text… opens it over the reader
/// with its elements in order (the title, which names the book; Cancel;
/// Save; the text), Cancel without changes
/// closes it back to the reader, Cancel with changes asks first, and
/// Settings' Edit Interface Text… opens it over Settings.
///
/// Apple's accessibility audit passes on the editor's screen. Save takes a
/// typed change, and the editor opens on it again; a save refused leaves the
/// editor open with the text as typed and its reason standing above it.
///
/// The app runs in a sandbox of its own (TEXTMOUTH_UI_TEST). Only the tests
/// that type make sound (the keyboard's clicks), and they skip where sound
/// isn't allowed. What a save does to a book's record is the shared tests'
/// (`PhoneBookTextEditingTests`); that a refusal is said once, and behind
/// VoiceOver's speech, is the model's tests' (`PhoneFileEditorModelTests`).
///
/// A test that looks only at settled screens launches `withoutAnimations`.
/// The tests of Escape and Discard keep the alert and sheet transitions.
@MainActor
final class FileEditorUITests: TextMouthUITestCase {
    /// The command's name in Book Actions, in English.
    fileprivate static let editText = "Edit Text…"
    /// The beginning of the editor's title over a book's text.
    private static let textTitlePrefix = "Text of "
    /// The text view's label.
    fileprivate static let textLabel = "Text"

    /// The text view's identifier (`PhoneFileEditorView.textIdentifier`).
    fileprivate static let textIdentifier = "fileEditor.text"
    /// Letters no book's text holds in this order, typed to make a change.
    private static let typed = "zqxj"

    /// Opens Settings and brings its Edit Interface Text… and Export Interface
    /// Text… buttons onto the screen together, and returns both. The two rows
    /// are neighbours, but a list makes only the rows near the screen: with
    /// Edit in reach, Export below it may not exist yet. `scrollToTheRun`
    /// moves on until the whole run from Edit through Export can be touched,
    /// however long Settings grows.
    private func interfaceTextButtons(in app: XCUIApplication) throws -> (edit: XCUIElement, export: XCUIElement) {
        openSettings(in: app)
        let edit = app.buttons["Edit Interface Text…"]
        let export = app.buttons["Export Interface Text…"]
        try scrollToTheRun(from: edit, through: export, in: app)
        return (edit, export)
    }

    /// The editor's elements in order, from its title on: the last element
    /// that begins as the title does and is no button.
    private func elementsOfTheEditor(in app: XCUIApplication) throws -> [Element] {
        let elements = try elementsInOrder(of: app)
        guard let start = elements.lastIndex(where: { $0.label.hasPrefix(Self.textTitlePrefix) && $0.type != .button }) else {
            XCTFail("No editor titled \"\(Self.textTitlePrefix)…\" in: \(Self.describe(elements))")
            return []
        }
        return Array(elements[start...])
    }

    /// Edit Text… opens the editor over the reader, its elements in the
    /// order VoiceOver reads them, and Cancel, with nothing changed, closes
    /// it back to the reader without a question.
    func testEditTextOpensTheEditorInItsOrderAndCancelClosesIt() throws {
        let app = try launchIntoTheReader(environment: Self.withoutAnimations)

        openTheTextEditor(in: app)

        let elements = try elementsOfTheEditor(in: app)
        // The first-use explanation, which stands between Save and the text, is not asked for: a run that follows
        // another on the same simulator has shown it already.
        assertOrder(["Text of …", "Cancel", "Save", Self.textLabel], in: elements)
        let text = try XCTUnwrap(textView(in: app).value as? String, "the text view has no text")
        XCTAssertFalse(text.isEmpty, "the editor opened with no text")
        // Apple's audit of the screen as it opens, every kind: the title is the navigation bar's, and Cancel and Save are
        // bar items, which iOS shows in the Large Content Viewer.
        // Apple's audit also flagged the first-use explanation "partially unsupported" in train 1213-0012, as it flags the
        // Transcribe Audio sheet's caption and the Add to Library sheet's last rows, for a cause not known: it is the
        // same plain caption `Text` (`PhoneReadableCaption`) in the system's style, which grows and wraps. It is accepted
        // by the start of its words, the Dynamic Type kind, and Apple's exact short description, so a fixed font (which
        // reads "unsupported"), the screen's other elements, and every other kind of finding on it still fail.
        let explanation = Accepted(
            type: .dynamicType, label: "This is the book's text, as Markdown.",
            why: "the first-use explanation: a plain caption Text that grows and wraps, flagged as the sheets' captions are",
            labelIsPrefix: true, description: "Dynamic Type font sizes are partially unsupported"
        )
        try audit(
            app, screen: "File editor on a book's text",
            accepting: [.navigationTitle(Self.textTitlePrefix + Self.bookTitle), .barItem("Cancel"), .barItem("Save"), explanation]
        )

        app.buttons["Cancel"].tap()

        XCTAssertTrue(textView(in: app).disappears(within: Self.patience), "Cancel left the editor open:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Play"].appears(within: Self.patience), "The reader is not under the editor:\n\(app.debugDescription)")
        XCTAssertFalse(app.alerts.firstMatch.exists, "Cancel asked about changes when there were none")
    }

    /// Escape and Cancel both ask before discarding changes. Declining the
    /// question leaves the edits intact. Discard returns to the reader.
    func testCancelWithChangesAsksBeforeItDiscardsThem() throws {
        try requireSound("Typing")
        let app = try launchIntoTheReader()
        openTheTextEditor(in: app)
        let area = textView(in: app)
        try type(Self.typed, into: area, named: "editor's text view", in: app)

        let question = app.alerts["Discard your changes?"]

        /// Check the same safeguards from the focused field and the toolbar.
        func keepChanges(after action: String) {
            XCTAssertTrue(question.appears(within: Self.patience), "\(action) asked nothing with a change typed:\n\(app.debugDescription)")
            question.buttons["Cancel"].tap()
            XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience), "The question stayed up")
            XCTAssertTrue(area.exists, "The question's Cancel closed the editor")
            XCTAssertTrue((area.value as? String)?.contains(Self.typed) == true, "The text typed was lost")
        }

        try pressHardwareEscape()
        keepChanges(after: "Escape")
        app.buttons["Cancel"].tap()
        keepChanges(after: "Cancel")

        app.buttons["Cancel"].tap()
        XCTAssertTrue(question.appears(within: Self.patience), "Cancel did not ask again")
        discardChanges(answering: question, closing: area, returningTo: app.buttons["Play"], in: app)
    }

    /// Save takes a change typed into a book's text: the editor closes back
    /// to the reader, and opened again it holds the change, with nothing
    /// unsaved left, so its Cancel closes it without a question.
    func testSaveTakesATypedChangeAndTheEditorOpensOnItAgain() throws {
        try requireSound("Typing")
        let app = try launchIntoTheReader(environment: Self.withoutAnimations)
        try saveTextEdit(Self.typed, in: app)
        openTheTextEditor(in: app)
        XCTAssertTrue((textView(in: app).value as? String)?.contains(Self.typed) == true, "The saved text does not hold what was typed")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(textView(in: app).waitForNonExistence(timeout: Self.patience), "Cancel left the editor open:\n\(app.debugDescription)")
        XCTAssertFalse(app.alerts.firstMatch.exists, "Cancel asked about changes after they were saved")
    }

    /// A save that is refused leaves the editor open with the text as
    /// typed, and its reason stands above the text as static text, to be
    /// read as often as wanted. Letters typed before the file's first brace
    /// make the person's own lines no JSON, which Save refuses; Cancel then
    /// asks before it throws the change away.
    func testARefusedSaveKeepsTheEditorOpenWithItsReasonAboveTheText() throws {
        try requireSound("Typing")
        let app = try launch(sendingBookAt: nil, settingsAt: .interfaceLanguage)
        let edit = try interfaceTextButtons(in: app).edit
        tap(edit, until: app.navigationBars["Interface Text"], in: app, what: "the Edit Interface Text button")
        let area = textView(in: app)
        XCTAssertTrue(area.appears(within: Self.patience), "The editor has no text view")
        // The top left corner of the text: the insertion point goes before the file's first brace, and the keyboard
        // comes up, so the typing below does not tap again.
        area.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.02)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.appears(within: Self.patience), "The tap raised no keyboard")
        try type(Self.typed, into: area, named: "editor's text view", in: app)

        app.buttons["Save"].tap()

        let reason = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Problem with your file of own lines.")
        ).firstMatch
        XCTAssertTrue(reason.appears(within: Self.patience), "A refused save showed no reason:\n\(app.debugDescription)")
        XCTAssertTrue(reason.label.contains("The file is not valid JSON."), "The reason is not the file's problem: \(reason.label)")
        XCTAssertTrue(area.exists, "A refused save closed the editor")
        XCTAssertTrue((area.value as? String)?.contains(Self.typed) == true, "A refused save lost the text typed")
        XCTAssertFalse(app.alerts.firstMatch.exists, "A refused save put up an alert")
        // The reason stands between Save and the text, where VoiceOver and a braille display come to it.
        assertOrder(["Interface Text", "Cancel", "Save", "Problem with your file…", Self.textLabel], in: try elementsInOrder(of: app))

        app.buttons["Cancel"].tap()
        let question = app.alerts["Discard your changes?"]
        XCTAssertTrue(question.appears(within: Self.patience), "Cancel asked nothing after a refused save:\n\(app.debugDescription)")
        discardChanges(
            answering: question, closing: app.navigationBars["Interface Text"],
            returningTo: app.navigationBars["Settings"].buttons.firstMatch, in: app
        )
    }

    /// With every book gone, the Library still offers Recently Deleted.
    /// Done leaves the draft. Only a confirmed Discard empties the list.
    func testRecentlyDeletedOffersAnErasedBooksDraft() throws {
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_ERASED_BOOK_DRAFT": "1"])
        let deleted = app.buttons["Recently Deleted"]
        XCTAssertTrue(deleted.becomesHittable(within: Self.patience))
        let draft = button(beginning: "Text, Meet at the pier.", in: app)
        tap(deleted, until: draft, in: app, what: "Recently Deleted")
        XCTAssertFalse(app.buttons["More"].isEnabled, "Delete All must not include drafts")
        let share = app.buttons["Share…"]
        tap(draft, until: share, in: app, what: "Unsaved draft")
        XCTAssertFalse(textView(in: app).exists)
        XCTAssertFalse(app.buttons["Save"].exists)
        tap(app.buttons["Done"], until: draft, in: app, what: "Keep the draft")
        tap(draft, until: share, in: app, what: "Reopen the draft")
        let question = app.alerts["Discard your changes?"]
        tap(app.buttons["Discard"], until: question, in: app, what: "Discard")
        discardChanges(answering: question, closing: share, returningTo: app.buttons["Close"], in: app)
        XCTAssertTrue(app.staticTexts["No recently deleted books."].appears(within: Self.patience))
        XCTAssertFalse(draft.exists)
        closeSheet(titled: "Recently Deleted", with: "Close", in: app)
        XCTAssertTrue(deleted.disappears(within: Self.patience))
    }

    /// Recovery offers a copy, never an editor on a truncated draft. Done
    /// leaves it available. Only a confirmed Discard restores normal editing.
    func testAnOversizedDraftCanBeKeptOrDiscardedWithoutOpeningItsText() throws {
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_LARGE_EDITOR_DRAFT": "1"], settingsAt: .interfaceLanguage)
        let edit = try interfaceTextButtons(in: app).edit
        let bar = app.navigationBars["Interface Text"]
        let share = app.buttons["Share…"]
        tap(edit, until: share, in: app, what: "Edit Interface Text with an oversized draft")
        XCTAssertFalse(textView(in: app).exists)
        XCTAssertFalse(app.buttons["Save"].exists)
        assertOrder(["Interface Text", "Done", "Your unsaved draft…", "Share…", "Discard"], in: try elementsInOrder(of: app))
        closeSheet(titled: "Interface Text", with: "Done", in: app)
        XCTAssertTrue(edit.becomesHittable(within: Self.patience))
        tap(edit, until: share, in: app, what: "Edit Interface Text again")
        let question = app.alerts["Discard your changes?"]
        tap(app.buttons["Discard"], until: question, in: app, what: "Discard")
        discardChanges(answering: question, closing: bar, returningTo: edit, in: app)
        tap(edit, until: textView(in: app), in: app, what: "Edit Interface Text after discarding the draft")
        closeSheet(titled: "Interface Text", with: "Cancel", in: app)
    }

    /// Only the GitHub runner may open the system sheet or send Escape.
    /// Press Share once. The notice stays enabled while the copy is being
    /// made, so waiting for it to be covered rules out that transient state.
    private func shareOversizedDraft() throws -> (app: XCUIApplication, edit: XCUIElement, share: XCUIElement, notice: String) {
        try requireSound("Sending a keyboard Escape")
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_LARGE_EDITOR_DRAFT": "1"], settingsAt: .interfaceLanguage)
        let edit = try interfaceTextButtons(in: app).edit
        let share = app.buttons["Share…"]
        tap(edit, until: share, in: app, what: "Oversized Interface Text draft")
        let notice = app.staticTexts["fileEditor.notice"]
        XCTAssertTrue(notice.becomesHittable(within: Self.patience))
        let words = notice.label
        XCTAssertTrue(words.hasPrefix("Your unsaved draft is too large"), words)
        share.tap()
        let covered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == false"), object: notice)
        XCTAssertEqual(XCTWaiter().wait(for: [covered], timeout: Self.patience), .completed, "Share did not cover draft recovery")
        XCTAssertFalse(share.isHittable)
        return (app, edit, share, words)
    }

    /// Use the same drag as Export. Never choose a share destination.
    /// The launch fixture runs only once, so reopening after Escape must
    /// still find the original draft with the exact same byte count.
    func testCancellingShareThenEscapingKeepsTheOversizedDraft() throws {
        let (app, edit, share, words) = try shareOversizedDraft()
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        from.press(forDuration: 0.1, thenDragTo: to)
        XCTAssertTrue(share.becomesHittable(within: Self.patience), "The share sheet stayed open")
        XCTAssertEqual(app.staticTexts["fileEditor.notice"].label, words)
        try pressHardwareEscape()
        XCTAssertTrue(app.navigationBars["Interface Text"].disappears(within: Self.patience))
        XCTAssertTrue(edit.becomesHittable(within: Self.patience))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        tap(edit, until: share, in: app, what: "Reopen the draft after Escape")
        XCTAssertEqual(app.staticTexts["fileEditor.notice"].label, words)
        XCTAssertFalse(textView(in: app).exists)
        XCTAssertFalse(app.buttons["Save"].exists)
        closeSheet(titled: "Interface Text", with: "Done", in: app)
    }

    /// The runner's explicit VoiceOver probe checks the actual landing.
    /// Turn it on inside the system sheet, so no tap on Share just before
    /// dismissal can be mistaken for the return. Move away and back to
    /// distinguish the focused button from an earlier announcement.
    func testVoiceOverReturnsToShareAfterCancellingAnOversizedDraftCopy() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "editor-draft-share")
        let (app, edit, share, _) = try shareOversizedDraft()
        try turnOn(service, record: record)
        // Never activate an activity. Some system versions expose only
        // the sheet itself to this process, so allow keyboard dismissal.
        let close = app.buttons["Close"].firstMatch
        if close.exists && close.isHittable {
            try pressUnderVoiceOver(close, called: "Close", until: { share.isHittable }, service: service, record: record)
        } else {
            try pressHardwareEscape()
        }
        XCTAssertTrue(share.becomesHittable(within: Self.patience), "Recovery did not return after cancelling Share")
        let heard = listen(service, record: record, after: "closing Share", for: 3)
        let previous = record.speech("before Share") { try service.moveBackward() }
        XCTAssertNotNil(previous)
        let returned = record.speech("forward to the returned control") { try service.moveForward() }
        XCTAssertTrue(returned?.hasPrefix("Share") == true, "VoiceOver returned to \(returned ?? "nothing"). Heard \(heard)")
        try pressHardwareEscape()
        XCTAssertTrue(edit.becomesHittable(within: Self.patience))
    }

    /// Settings has Edit Interface Text… above Export Interface Text…; it
    /// opens the editor on the person's own lines, and Cancel closes it back
    /// to Settings with the button still there.
    func testEditInterfaceTextOpensTheEditorOverSettings() throws {
        let app = try launch(sendingBookAt: nil, environment: Self.withoutAnimations, settingsAt: .interfaceLanguage)
        let (edit, export) = try interfaceTextButtons(in: app)
        XCTAssertLessThan(edit.frame.minY, export.frame.minY, "Edit Interface Text… is not above Export Interface Text…")

        tap(edit, until: app.navigationBars["Interface Text"], in: app, what: "the Edit Interface Text button")

        // The file is filled with every line of the language before it opens, so the text view holds it.
        XCTAssertTrue(textView(in: app).appears(within: Self.patience), "The editor has no text view")
        XCTAssertTrue(app.buttons["Save"].exists, "The editor has no Save")

        app.buttons["Cancel"].tap()

        XCTAssertTrue(app.navigationBars["Interface Text"].waitForNonExistence(timeout: Self.patience), "Cancel left the editor open")
        XCTAssertTrue(app.navigationBars["Settings"].exists, "Settings is not under the editor")
        XCTAssertTrue(edit.exists, "The button is gone after the editor closed")
    }
}

// The kept-copy probe edits its own sandbox book before it turns VoiceOver on.
extension TextMouthUITestCase {
    /// The editor's text view, found by its identifier or, where the system
    /// reports none for it, by its label.
    func textView(in app: XCUIApplication) -> XCUIElement {
        app.textViews.matching(
            NSPredicate(format: "identifier == %@ OR label == %@", FileEditorUITests.textIdentifier, FileEditorUITests.textLabel)
        ).firstMatch
    }

    /// Opens the reader's Book Actions menu and chooses Edit Text…, waiting
    /// for the editor's text view.
    func openTheTextEditor(in app: XCUIApplication) {
        let command = app.buttons[FileEditorUITests.editText]
        if !command.exists {
            openBookActions(until: command, in: app)
        }
        tap(command, until: textView(in: app), in: app, what: "the Edit Text command")
    }

    /// Save an edit and wait for the reader underneath it.
    func saveTextEdit(_ text: String, in app: XCUIApplication) throws {
        openTheTextEditor(in: app)
        let area = textView(in: app)
        try type(text, into: area, named: "editor's text view", in: app)

        app.buttons["Save"].tap()

        XCTAssertTrue(area.disappears(within: Self.patience), "Save left the editor open:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Play"].appears(within: Self.patience), "The reader is not under the editor:\n\(app.debugDescription)")
    }
}
