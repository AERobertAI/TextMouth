import XCTest

/// B129, B137 and FR109. Only the runner's explicit VoiceOver probe can start
/// these tests. The shared helper skips before launch if VoiceOver is on
/// already and registers its teardown before the first enable.
/// The lists must start on the choice in force and return to their row, and
/// Add to Library must return to its button. For the command menus the VOPROBE
/// lines record the destination without prescribing one; what a command did
/// must be heard, wherever VoiceOver lands.
final class PhoneChoicesVoiceOverUITests: TextMouthUITestCase {
    /// Sample speech before moving. A pending announcement might be the
    /// last thing said, so also step away and back to read the actual place.
    @available(iOS 27.0, *)
    private func landing(
        after action: String, listeningFor seconds: TimeInterval = 5, service: XCUIVoiceOverService,
        record: VoiceOverProbeRecord
    ) -> (heard: [String], place: String?) {
        let heard = listen(service, record: record, after: action, for: seconds)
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

    /// The list that `name` has just opened must start on `choice`, the one in force (FR109).
    @available(iOS 27.0, *)
    private func checkStart(_ choice: String, of name: String, service: XCUIVoiceOverService, record: VoiceOverProbeRecord) {
        let place = landing(after: "opening \(name)", service: service, record: record).place ?? "nothing"
        XCTAssertTrue(place.localizedCaseInsensitiveContains(choice), "\(name) started on \(place), not on \(choice)")
    }

    /// Verify the start and both ways out. The name and value must be heard together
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
            checkStart(selected, of: name, service: service, record: record)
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
        try swipeSettings(to: row, in: app)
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

    /// CSV is far down the formats, below the screen as their list opens, so the list must also scroll to it.
    func testALongListStartsOnTheChoiceInForce() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "choices-long")
        let app = try openViews()
        tap(app.buttons["New View…"], until: app.buttons["Add Condition"], in: app, what: "New View…")
        let format = app.buttons["Format"]
        tap(app.buttons["Add Condition"], until: format, in: app, what: "Add Condition")
        let name = "Condition 1 format"
        let row = app.buttons[name]
        let list = app.navigationBars[name]
        tap(format, until: row, in: app, what: "Format")
        tap(row, until: list, in: app, what: name)
        let choice = app.buttons["CSV"]
        try swipe(to: choice, towardTheEnd: true, in: app)
        choice.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: Self.patience), "The list stayed open after a choice")
        try waitForValue("CSV", of: row, in: app)
        try turnOn(service, record: record)
        try pressUnderVoiceOver(row, called: name, until: { list.exists }, service: service, record: record)
        checkStart("CSV", of: name, service: service, record: record)
    }

    /// Cancel in Add to Library returns to the button that opened it, the last of the Library's bottom bar (FR109).
    func testCancelInAddToLibraryReturnsToItsButton() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "choices-add")
        let app = try launch(sendingTheBook: false)
        let name = "Add to Library"
        let button = app.buttons[name]
        XCTAssertTrue(button.appears(within: Self.patience), app.debugDescription)
        let sheet = app.navigationBars[name]
        try turnOn(service, record: record)
        try pressUnderVoiceOver(button, called: name, until: { sheet.exists }, service: service, record: record)
        try pressUnderVoiceOver(sheet.buttons["Cancel"], called: "Cancel", until: { !sheet.exists }, service: service, record: record)
        let place = landing(after: "Cancel", service: service, record: record).place ?? "nothing"
        XCTAssertTrue(place.hasPrefix(name), "Cancel left VoiceOver on \(place)")
    }

    /// Use the same route for the view editor and the built-in row menu.
    private func openViews() throws -> XCUIApplication {
        let app = try launch(sendingTheBook: false)
        openSettings(in: app)
        try pressInSettings("Views", until: app.buttons["New View…"], in: app)
        return app
    }

    /// Opens the menu of `opener`, chooses `command`, which does no harm, and records where VoiceOver lands: how a
    /// listener leaves a menu. Nothing else closes one here: with VoiceOver on, Escape left it open (run 50641986289).
    /// Require an actual open and close, and that `answer` is heard, never a particular landing. The answer can come twice:
    /// VoiceOver's return to the screen cuts the first one off.
    @available(iOS 27.0, *)
    private func measureMenu(
        _ opener: XCUIElement, choosing command: String, hearing answer: String?, in app: XCUIApplication,
        service: XCUIVoiceOverService, record: VoiceOverProbeRecord
    ) throws {
        XCTAssertTrue(opener.appears(within: Self.patience), app.debugDescription)
        let item = app.buttons[command]
        try pressUnderVoiceOver(opener, called: opener.label, until: { item.exists }, service: service, record: record)
        try pressUnderVoiceOver(item, called: command, until: { !item.exists }, service: service, record: record)
        let heard = landing(after: command, listeningFor: 12, service: service, record: record).heard
        if let answer {
            XCTAssertTrue(
                heard.contains { $0.contains(answer) }, "After \(command), never heard “\(answer)”: \(Set(heard).sorted())"
            )
        }
    }

    /// The first built-in view can move down.
    func testMeasureViewCommands() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "choices-views")
        let app = try openViews()
        let row = button(beginning: "Folders, built in,", in: app)
        try turnOn(service, record: record)
        try measureMenu(
            row, choosing: "Move Down", hearing: "Folders, 2 of 6", in: app, service: service, record: record
        )
    }

    /// Select only the bundled test book in this launch's empty sandbox, which plays on in the Library when `playing`.
    private func selectBook(playing: Bool = false) throws -> XCUIApplication {
        let app = try launchIntoTheReader()
        if playing { try pressPlay(in: app) }
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        let select = app.buttons["Select all 1 book"]
        tap(app.buttons["Enter edit mode"], until: select, in: app, what: "Enter edit mode")
        tap(select, until: app.buttons["Deselect all books"], in: app, what: "Select all")
        return app
    }

    /// The menu at the end of Edit Mode's bottom bar.
    func testMeasureBookActions() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try measureBookActions(place: "choices-edit")
    }

    /// Over a playing book the answer is said only once, so it must come after VoiceOver's landing (B232).
    func testMeasureBookActionsWhileABookPlays() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try measureBookActions(place: "choices-edit-playing", playing: true)
    }

    /// Adds the book to the reading list by the menu, and hears the answer.
    @available(iOS 27.0, *)
    private func measureBookActions(place: String, playing: Bool = false) throws {
        let (service, record) = try voiceOver(place: place)
        let app = try selectBook(playing: playing)
        try turnOn(service, record: record)
        try measureMenu(
            button(beginning: "Book Actions", in: app), choosing: "Add 1 book to the reading list",
            hearing: "Added to reading list: \(Self.bookTitle)", in: app, service: service, record: record
        )
    }

    /// Move the fixture to Recently Deleted, then recover it. Never issue
    /// a permanent deletion command.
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
        try measureMenu(
            row, choosing: "Recover", hearing: "Recovered “\(Self.bookTitle)”", in: app, service: service, record: record
        )
    }

    /// Space alone presses what VoiceOver is on in a sheet, as on the Mac (FU89), and never plays the book behind it: on
    /// the empty list's words it does nothing, and on the bar's two buttons, one drawn by SwiftUI alone, it does what they do.
    func testSpacePressesWhatVoiceOverIsOnInASheet() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "sheet-space")
        try requireSound("Pressing Space over a book")
        let app = try launchIntoTheReader()
        _ = try openReaderSheet("Bookmarks", titled: "Bookmarks", waitingFor: "Done", in: app)
        let bookmarks = app.navigationBars["Bookmarks"]
        let addSheet = app.navigationBars["Add Bookmark"]
        try turnOn(service, record: record)
        continueAfterFailure = true

        // The words of an empty list can't be pressed, and the sheet stays.
        let empty = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "No bookmarks yet.")).firstMatch
        record.action("tap the empty list's words") { empty.tap() }
        try pressHardwareKey(.keyboardSpacebar, called: "Space")
        assertStaysOpen(bookmarks, in: app)
        try pressSpace(
            on: bookmarks.buttons["Add Bookmark"], called: "Add Bookmark", until: { addSheet.exists }, service: service, record: record
        )
        try pressUnderVoiceOver(app.buttons["Cancel"], called: "Cancel", until: { !addSheet.exists }, service: service, record: record)
        try pressSpace(on: bookmarks.buttons["Done"], called: "Done", until: { !bookmarks.exists }, service: service, record: record)
        XCTAssertTrue(app.buttons["Play"].appears(within: Self.patience), "A Space in the sheet played the book:\n\(app.debugDescription)")
    }

    /// Space turns on the switch VoiceOver is on in a sheet, as a double tap does (FU89). Nothing is exported.
    func testSpaceTurnsOnASwitchInASheet() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "sheet-space-switch")
        try requireSound("Pressing Space over a book")
        let app = try launchIntoTheReader()
        _ = try openReaderSheet("Export this book", titled: "Export \(Self.bookTitle)", waitingFor: "Cancel", in: app)
        let markdown = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Text as Markdown")).firstMatch
        try turnOn(service, record: record)
        try pressSpace(on: markdown, called: "Text as Markdown", until: { markdown.value as? String == "1" }, service: service, record: record)
    }

    /// Moves VoiceOver to `element` with a tap, presses Space, and fails unless `isDone` comes.
    @available(iOS 27.0, *)
    private func pressSpace(
        on element: XCUIElement, called name: String, until isDone: () -> Bool,
        service: XCUIVoiceOverService, record: VoiceOverProbeRecord
    ) throws {
        record.action("tap \(name)") { element.tap() }
        record.speech("currentSpeech before Space on \(name)") { try service.currentSpeech() }
        XCTAssertFalse(isDone(), "The tap alone pressed \(name)")
        try pressHardwareKey(.keyboardSpacebar, called: "Space")
        let end = Date().addingTimeInterval(10)
        while !isDone(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue(isDone(), "Space did nothing on \(name):\n\(record.lines.joined(separator: "\n"))")
    }

    /// Put Back asks first. Its question and the return from Cancel are
    /// measured, and no file is changed.
    func testMeasureKeptCopyCommands() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "choices-kept")
        try requireSound("Typing the edit")
        let (app, copy) = try openKeptCopies()
        try turnOn(service, record: record)
        try measureMenu(copy, choosing: "Put Back…", hearing: nil, in: app, service: service, record: record)
        let question = app.alerts.firstMatch
        try pressUnderVoiceOver(question.buttons["Cancel"], called: "Cancel", until: { !question.exists }, service: service, record: record)
        _ = landing(after: "Cancel", service: service, record: record)
    }
}
