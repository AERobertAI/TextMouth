import XCTest

/// B129 and B137. Only the runner's explicit VoiceOver probe can start
/// these tests. The shared helper skips before launch if VoiceOver is on
/// already and registers its teardown before the first enable.
/// The two lists have a required destination. For the command menus the
/// VOPROBE lines record the destination without prescribing one.
final class PhoneChoicesVoiceOverUITests: TextMouthUITestCase {
    /// Sample speech before moving. A pending announcement might be the
    /// last thing said, so also step away and back to read the actual place.
    @available(iOS 27.0, *)
    private func landing(
        after action: String, service: XCUIVoiceOverService, record: VoiceOverProbeRecord
    ) -> (heard: [String], place: String?) {
        let heard = listen(service, record: record, after: action, for: 5)
        let previous = record.speech("back from \(action)") { try service.moveBackward() }
        let place: String?
        if previous != nil {
            place = record.speech("forward again after \(action)") { try service.moveForward() }
        } else {
            // At the first element there may be no previous one.
            place = record.speech("current speech at the boundary") { try service.currentSpeech() }
        }
        record.note("After \(action) VoiceOver reads \(place ?? "no place reported")")
        return (heard, place)
    }

    /// Verify both ways out. The name and value must be heard together
    /// before the test moves VoiceOver. The tapped option also says its
    /// value, so hearing that word alone proves nothing about the return.
    @available(iOS 27.0, *)
    private func checkChoice(
        _ name: String, from old: String, to new: String, in app: XCUIApplication,
        service: XCUIVoiceOverService, record: VoiceOverProbeRecord
    ) throws {
        let row = app.buttons[name]
        let bar = app.navigationBars[name]
        try waitForValue(old, of: row, in: app)
        try turnOn(service, record: record)
        continueAfterFailure = true
        for (answer, selected) in [(new, old), ("Cancel", new)] {
            try pressUnderVoiceOver(row, called: name, until: { bar.exists }, service: service, record: record)
            let marked = app.buttons[selected]
            XCTAssertTrue(marked.appears(within: Self.patience) && marked.isSelected, "Expected \(selected) selected")
            let button = answer == "Cancel" ? bar.buttons[answer] : app.buttons[answer]
            try pressUnderVoiceOver(button, called: answer, until: { !bar.exists }, service: service, record: record)
            let result = landing(after: answer, service: service, record: record)
            try waitForValue(new, of: row, in: app)
            /// Match words irrespective of VoiceOver's capitalization.
            func readsRow(_ words: String) -> Bool {
                words.localizedCaseInsensitiveContains(name) && words.localizedCaseInsensitiveContains(new)
            }
            XCTAssertTrue(result.heard.contains(where: readsRow), "After \(answer), heard \(result.heard)")
            XCTAssertTrue(readsRow(result.place ?? ""), "After \(answer), landed on \(result.place ?? "nothing")")
        }
    }

    /// The Titles section is far down the form. Scroll before VoiceOver
    /// starts so the test's swipes cannot move it away from the row.
    func testLeadingArticlesReturnsToTheUpdatedSetting() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "choices-settings")
        let app = try launch(sendingTheBook: false)
        openSettings(in: app)
        let row = app.buttons["Leading articles"]
        try swipeThroughSettings(of: app) { row.exists && row.isHittable }
        try checkChoice(
            "Leading articles", from: "Part of the Title", to: "Ignored When Typing and Sorting",
            in: app, service: service, record: record
        )
    }

    /// Match belongs to a draft in a full-screen editor over Views.
    func testMatchReturnsToTheUpdatedDraft() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "choices-editor")
        let app = try openViews()
        tap(app.buttons["New View…"], until: app.navigationBars["New View"], in: app, what: "New View…")
        try checkChoice("Match", from: "All Conditions", to: "Any Condition", in: app, service: service, record: record)
    }

    /// Use the same route for the view editor and the built-in row menu.
    private func openViews() throws -> XCUIApplication {
        let app = try launch(sendingTheBook: false)
        openSettings(in: app)
        try pressInSettings("Views", until: app.buttons["New View…"], in: app)
        return app
    }

    /// Escape closes a menu without choosing a command or moving focus to
    /// an outside tap. Require an actual open and close, never a particular
    /// landing. Log the opener too for comparison with the return.
    @available(iOS 27.0, *)
    private func measureMenu(
        _ opener: XCUIElement, offering command: String, in app: XCUIApplication,
        service: XCUIVoiceOverService, record: VoiceOverProbeRecord
    ) throws {
        XCTAssertTrue(opener.appears(within: Self.patience), app.debugDescription)
        let name = opener.label
        let item = app.buttons[command]
        try pressUnderVoiceOver(opener, called: name, until: { item.exists }, service: service, record: record)
        record.note("Escape from \(name) offering \(command)")
        app.typeKey(.escape, modifierFlags: [])
        guard item.waitForNonExistence(timeout: Self.patience) else {
            throw VoiceOverTestStopped(what: "Escape did not close \(name)", lines: record.lines)
        }
        _ = landing(after: "Escape from \(name)", service: service, record: record)
    }

    /// The first built-in view can move down. Leave it where it is.
    func testMeasureViewCommands() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "choices-views")
        let app = try openViews()
        let row = button(beginning: "Folders, built in,", in: app)
        try turnOn(service, record: record)
        try measureMenu(row, offering: "Move Down", in: app, service: service, record: record)
    }

    /// Select only the bundled test book in this launch's empty sandbox.
    private func selectBook() throws -> XCUIApplication {
        let app = try launchIntoTheReader()
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        let select = app.buttons["Select all 1 book"]
        tap(app.buttons["Enter edit mode"], until: select, in: app, what: "Enter edit mode")
        tap(select, until: app.buttons["Deselect all books"], in: app, what: "Select all")
        return app
    }

    /// The menu at the end of Edit Mode's bottom bar.
    func testMeasureBookActions() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "choices-edit")
        let app = try selectBook()
        try turnOn(service, record: record)
        try measureMenu(
            button(beginning: "Book Actions", in: app), offering: "Add 1 book to the reading list", in: app, service: service,
            record: record
        )
    }

    /// Move the fixture to Recently Deleted, then measure both the book
    /// and the toolbar. Never issue a permanent deletion command.
    func testMeasureRecentlyDeletedCommands() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "choices-recent")
        let app = try selectBook()
        let remove = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "from the library")).firstMatch
        tap(button(beginning: "Book Actions", in: app), until: remove, in: app, what: "Book Actions")
        let question = app.alerts[StorageScreen.deleteQuestion]
        tap(remove, until: question, in: app, what: "Remove from Library")
        question.buttons[StorageScreen.deleteAnswer].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience))
        openSettings(in: app)
        try pressInSettings("Recently Deleted", until: app.navigationBars["Recently Deleted"], in: app)
        let row = button(beginning: Self.bookTitle, in: app)
        try turnOn(service, record: record)
        try measureMenu(row, offering: "Recover", in: app, service: service, record: record)
        try measureMenu(app.buttons["More"], offering: "Recover All", in: app, service: service, record: record)
    }

    /// Save a real edit, then replace it by reading the source again.
    /// That preserves the edit in Kept Copies. No file is shared or erased.
    func testMeasureKeptCopyCommands() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "choices-kept")
        try requireSound("Typing the edit")
        let file = try writeFileToSend(named: "Agenda.txt", data: Data("The meeting begins at ten.\n".utf8))
        let app = try launchIntoTheReader(sendingBookAt: file)
        try saveTextEdit("Revised ", in: app)
        _ = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Cancel", in: app)
        let encoding = app.buttons["Text Encoding"]
        let other = "Windows-1252 (Western European)"
        try waitForValue("UTF-8", of: encoding, in: app)
        try chooseInBookInformation(other, from: encoding, listedUnder: app.navigationBars["Text Encoding"], selected: "UTF-8", in: app)
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.appears(within: Self.patience))
        question.buttons["Read Again"].tap()
        try waitForValue("\(other), chosen", of: encoding, in: app)
        let row = button(beginning: "Text,", in: app)
        tap(app.buttons["Kept Copies"], until: row, in: app, what: "Kept Copies")
        try turnOn(service, record: record)
        try measureMenu(row, offering: "Share…", in: app, service: service, record: record)
    }
}
