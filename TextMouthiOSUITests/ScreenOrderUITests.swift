import XCTest

/// What the screens besides the reader and the Library's top read, in the
/// order the spec gives them, and Apple's accessibility audit of each: the
/// Add to Library sheet, Settings, and the reader's sheets (Bookmarks,
/// Headings, Go To, Sleep Timer, Voice & Speed, Book Information, and the
/// Navigation unit's choice).
///
/// A screen's order is the order of the accessibility tree read depth first
/// (`elementsInOrder`), which is what VoiceOver follows with a flick unless a
/// container orders its own. Each test opens its screen with silent taps
/// only. It never presses Play, Preview Voice, Where Am I?, a sleep timer's
/// presets, or anything that opens the file picker, and it types nothing:
/// what plays or types is in `PlaybackUITests` and `SearchUITests`, which run
/// only where sound is allowed (`TextMouthUITestCase.requireSound`).
/// A failed order prints the whole order found.
final class ScreenOrderUITests: TextMouthUITestCase {

    // MARK: - Add to Library

    /// The Add to Library sheet reads its title, Cancel, "Open Book…" with the
    /// Mac's summary as its hint, "Import Folder…" (the spec, under "Adding a
    /// book"), "New Recording…" and "Add Feed…" in the Mac's order, then the
    /// note on what only the Mac has for now (FR53), and passes the audit.
    func testTheAddToLibrarySheetHasTheSpecsOrder() throws {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: Self.patience), "No Add to Library:\n\(app.debugDescription)")
        app.buttons["Add to Library"].tap()
        XCTAssertTrue(app.buttons["Open Book…"].waitForExistence(timeout: Self.patience), "The sheet never opened:\n\(app.debugDescription)")

        let elements = try elementsOfSheet(titled: "Add to Library", in: app)
        let note = Accepted.onlyOnTheMacNote.label
        assertOrder(
            ["Add to Library", "Cancel", "Open Book…", "Import Folder…", "New Recording…", "Add Feed…", "Add from URL…", note],
            in: elements
        )
        try audit(app, screen: "Add to Library sheet", accepting: [
            .navigationTitle("Add to Library"), .barItem("Cancel"), .onlyOnTheMacNote,
            .newRecordingRow, .newRecordingSummary, .addFeedRow, .addFeedSummary, .addFromURLRow, .addFromURLSummary,
        ])
    }

    // MARK: - Settings

    /// Settings, pushed from the Library, reads its rows in the spec's order
    /// (under "Settings", "VoiceOver's order"). The list is longer than the
    /// screen, so the screen is read, scrolled a page, and read again until
    /// nothing new appears, and the rows found are put in the order met.
    /// Only the rows whose words the spec and the code agree on are listed;
    /// the sections' headings and the captions are not.
    func testSettingsHasTheSpecsOrder() throws {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: Self.patience), "No Settings button:\n\(app.debugDescription)")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: Self.patience), "Settings never opened:\n\(app.debugDescription)")

        let elements = try elementsScrolling(in: app)
        assertOrder([
            "Settings",
            "Voice language", "Select voice", "Preview selected voice", "Default speed", "Default pitch",
            "Navigation unit for text books", "Navigation unit for audiobooks", "Auto-play after navigation",
            "Rewind on resume unit",
            "End of book behavior",
            "Close sleep timer sheet after setting a timer", "Shake to restart the timer",
            "Move VoiceOver to the spoken paragraph", "Highlight each word", "Play from VoiceOver's place",
            "Ask before opening web links", "Use the book's style",
            "Book content height", "Hide skip buttons from VoiceOver",
            "Braille code", "Braille file characters", "Guess the braille code of new books",
            "Confirm before removing a book",
            "Reading Statistics",
            "Version", "Share Logs…",
        ], in: elements)
    }

    /// Settings passes Apple's audit, as it first appears, scrolled to the top.
    func testSettingsPassesTheAudit() throws {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: Self.patience), "No Settings button")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: Self.patience), "Settings never opened")
        // Dynamic Type is reported and not failed here: the audit flags a few
        // plain text nodes ("Auto-play after navigation", its caption, and
        // some other captions) as "partially unsupported", and what it finds
        // repeats within a launch but not from one launch to the next (see
        // `audit`). The first header, "Voice", is accepted for contrast: a
        // false positive (`Accepted.firstHeader`).
        try audit(app, screen: "Settings", informing: .dynamicType, accepting: [.navigationTitle("Settings"), .firstHeader("Voice")])
    }

    // MARK: - The reader's sheets

    /// Bookmarks, with no bookmark yet: the title, Done, Add Bookmark, then
    /// the Mac's empty note (the spec, under "The
    /// Bookmarks sheet"). Nothing is added: Add Bookmark would open a sheet
    /// with a field.
    func testTheBookmarksSheetHasTheSpecsOrder() throws {
        let app = try launchIntoTheReader()
        let elements = try openReaderSheet("Bookmarks", titled: "Bookmarks", waitingFor: "Done", in: app)
        assertOrder(["Bookmarks", "Done", "Add Bookmark", "No bookmarks yet.…"], in: elements)
        try audit(app, screen: "Bookmarks sheet", accepting: [.navigationTitle("Bookmarks"), .barItem("Done")])
    }

    /// Headings: the title, Back to Book, the Display row (and "Show levels"
    /// before it in a book of several levels), then the list (the spec, under
    /// "The Headings sheet"). Choosing nothing, so the book doesn't move.
    func testTheHeadingsSheetHasTheSpecsOrder() throws {
        let app = try launchIntoTheReader()
        let elements = try openReaderSheet("Headings", titled: "Headings", waitingFor: "Back to Book", in: app)
        assertOrder(["Headings", "Back to Book", "Heading info display mode"], in: elements)
        // Show levels, when the book has several levels, comes before Display.
        if let levels = elements.firstIndex(where: { $0.label == "Show levels" }),
           let display = elements.firstIndex(where: { $0.label == "Heading info display mode" }) {
            XCTAssertLessThan(levels, display, "Show levels is after Display")
        }
        try audit(app, screen: "Headings sheet", accepting: [.navigationTitle("Headings"), .barItem("Back to Book")])
    }

    /// Go To: the title, Cancel, then each field and its Jump, in the spec's
    /// order (under "The Go To sheet"). A text book has the percent and time
    /// fields, and a Page field before them when the book has pages. The
    /// sheet puts the keyboard in its first field, which clicks only when a
    /// key is pressed, and none is.
    /// Its audit is the one A11Y-GOTO settled: the audit's Dynamic Type findings
    /// had come and gone from one launch to the next (train 1115-1800 failed,
    /// 1115-1838 passed on the same tree), and the fields' finding is accepted
    /// now (`auditTheGoToSheet`). A separate test launched the app five times
    /// to show that, then once (Q10), and is gone: this test's launch and
    /// audit are the same.
    func testTheGoToSheetHasTheSpecsOrder() throws {
        let app = try launchIntoTheReader()
        let elements = try openReaderSheet("Go To", titled: "Go To", waitingFor: "Cancel", in: app)
        assertOrder([
            "Go To", "Cancel",
            "Percent through the book", "Jump to percent",
            "Time…", "Jump to time",
        ], in: elements)
        // The Page field, in a book of pages, is first of the three.
        if let page = elements.firstIndex(where: { $0.label == "Page" }),
           let percent = elements.firstIndex(where: { $0.label == "Percent through the book" }) {
            XCTAssertLessThan(page, percent, "Page is after Percent through the book")
        }
        try auditTheGoToSheet(app, screen: "Go To sheet")
    }

    /// Audits the Go To sheet showing in `app`. The fields' Dynamic Type finding is accepted
    /// (`Accepted.swiftUITextField`): their text grows (`PhoneTextFieldScalingTests`), and a fixed font, which the audit
    /// words "unsupported", still fails.
    private func auditTheGoToSheet(_ app: XCUIApplication, screen: String) throws {
        let accepted: [Accepted] = [.navigationTitle("Go To"), .barItem("Cancel")] + Accepted.goToFields
        try audit(app, screen: screen, accepting: accepted)
    }

    /// Sleep Timer, with none running: the title, Close, New Timer, the
    /// five presets, the custom minutes field, its stepper and Set, then
    /// Stop At with End of heading and End of book (the spec, under "The
    /// Sleep Timer sheet"). No preset is pressed, since one would start the
    /// book playing.
    func testTheSleepTimerSheetHasTheSpecsOrder() throws {
        let app = try launchIntoTheReader()
        let elements = try openReaderSheet("Sleep Timer", titled: "Sleep Timer", waitingFor: "Close", in: app)
        assertOrder([
            "Sleep Timer", "Close", "New Timer",
            "Set timer for 10 minutes",
            "Set timer for 15 minutes",
            "Set timer for 30 minutes",
            "Set timer for 45 minutes",
            "Set timer for 60 minutes",
            "Custom minutes", "Adjust minutes",
            // The custom timer's Set button is labeled with its 30 minutes.
            "Set timer for 30 minutes",
            "Stop at the end of this heading",
            "Stop at the end of the book",
        ], in: elements)
        // No timer runs, so there is no Current Timer section.
        XCTAssertFalse(elements.contains { $0.label == "Current Timer" }, "Current Timer shows with no timer running")
        // Dynamic Type is reported and not failed: the audit flags the
        // stepper's title, "Adjust minutes" (see Settings). The first header,
        // "New Timer", is accepted for contrast: a false positive
        // (`Accepted.firstHeader`).
        try audit(app, screen: "Sleep Timer sheet", informing: .dynamicType, accepting: [.navigationTitle("Sleep Timer"), .barItem("Close"), .firstHeader("New Timer"), .sleepTimerField])
    }

    /// Voice & Speed for a text book: the title, Close, Language, Voice,
    /// Preview Voice, Speed, Pitch, When this book ends, then Save to Global
    /// Settings and Reset to Global Settings (the spec, under "The Voice &
    /// Speed sheet"). Where the simulator has no voices, the three voice rows
    /// give way to the sentence that says so. Preview Voice is never pressed.
    func testTheVoiceSheetHasTheSpecsOrder() throws {
        let app = try launchIntoTheReader()
        let elements = try openReaderSheet("Voice", titled: "Voice & Speed for This Book", waitingFor: "Close", in: app)
        // Voices load a moment after the sheet opens: Speed is always there.
        if !app.sliders["Speed"].waitForExistence(timeout: Self.patience) {
            // What the sheet showed in its place: every slider by label,
            // identifier, and value, and the whole order with each type.
            let sliders = app.sliders.allElementsBoundByIndex.map {
                "label \"\($0.label)\" id \"\($0.identifier)\" value \"\(String(describing: $0.value))\""
            }
            let order = try elementsInOrder(of: app).map { "\($0.type.rawValue):\($0.label)" }
            XCTFail("The sheet never showed Speed. Sliders: \(sliders). Order (type:label): \(order.joined(separator: " | "))")
            return
        }
        let settled = try elementsOfSheet(titled: "Voice & Speed for This Book", in: app)
        let hasVoices = !settled.contains { $0.label.hasPrefix("No voices are installed") }
        let voiceRows = hasVoices ? ["Voice language filter", "Select voice for this book", "Preview selected voice"] : []
        assertOrder(
            ["Voice & Speed for This Book", "Close"] + voiceRows + [
                "Speed", "Pitch", "End of book behavior for this book",
                "Save this book's voice, speed, and pitch as the global defaults",
                "Reset this book's voice, speed, and pitch to the global defaults",
            ],
            in: settled.isEmpty ? elements : settled
        )
        try audit(app, screen: "Voice & Speed sheet", accepting: [.navigationTitle("Voice & Speed for This Book"), .barItem("Close")])
    }

    /// An EPUB's Book Information ends with the Mac's choice to write the
    /// details into the file too (FR90): one switch named "Also write to the
    /// library's copy of the EPUB file", off when the sheet opens. Turned on,
    /// it reads on and the Mac's warning shows under it; Save then closes the
    /// sheet, which a refused write would keep open. Nothing is typed, so the
    /// book keeps its details.
    func testAnEPUBsBookInformationOffersToWriteTheFileToo() throws {
        let app = try launchIntoTheReader()
        _ = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Cancel", in: app)
        let choice = app.switches["Also write to the library's copy of the EPUB file"]
        try scrollToTheRun(from: choice, through: choice, in: app)
        XCTAssertEqual(choice.value as? String, "0", "The choice should be off when the sheet opens")
        let warning = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Warning: This will rewrite the library's copy")).firstMatch
        XCTAssertFalse(warning.exists, "The warning shows while the choice is off")

        // The switch itself is inside the row; a tap on the row's middle
        // lands on its words, which a switch's row does not answer to.
        let knob = choice.switches.firstMatch
        (knob.exists ? knob : choice).tap()
        if choice.value as? String != "1" {
            choice.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        XCTAssertEqual(choice.value as? String, "1", "The choice did not turn on:\n\(app.debugDescription)")
        // The choice is the sheet's last row, so the warning comes in under
        // the bottom of the screen, where a list has made no row yet (train
        // 1213-0129): the list is moved up until both show.
        try scrollToTheRun(from: choice, through: warning, in: app)
        XCTAssertTrue(warning.appears(within: Self.patience), "No warning under the choice once it is on:\n\(app.debugDescription)")

        app.buttons["Save"].tap()
        XCTAssertTrue(
            app.navigationBars["Book Information"].waitForNonExistence(timeout: Self.patience),
            "Save left the sheet open:\n\(app.debugDescription)"
        )
    }

    /// Book Information, from the reader: the title, Cancel and Save in the
    /// toolbar, "Book title" and the author, then the read-only rows (the
    /// spec, under "The Book Info sheet"). The book is an EPUB, whose form
    /// uses the Mac's metadata editor's words: its author field is "Author",
    /// where a book with no more than a title and author has "Book author".
    func testTheBookInformationSheetHasTheSpecsOrder() throws {
        let app = try launchIntoTheReader()
        let elements = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Cancel", in: app)
        assertOrder(["Book Information", "Cancel", "Save", "Book title", "Author", "Publisher", "Publication date", "Format", "Added", "Last Opened", "Word Count"], in: elements)
        // Dynamic Type is reported and not failed: the audit flags the
        // read-only rows at the bottom, "Last Opened" and "Word Count" and
        // their values (see Settings).
        let accepted: [Accepted] = [.navigationTitle("Book Information"), .barItem("Cancel"), .barItem("Save")] + Accepted.bookInformationFields
        try audit(app, screen: "Book Information sheet", informing: .dynamicType, accepting: accepted)
    }

    /// Book Information of a text book added from a file (FR89): Text
    /// Encoding comes after the rows every book has, one element whose label
    /// names the row and whose value is the encoding. It opens its choices
    /// under its name, the encoding in use selected; another choice asks
    /// first, Cancel leaves the row as it was, and Read Again reads the book
    /// again, after which the row says the choice. Silent taps only: nothing
    /// plays, and nothing is typed.
    func testATextBooksBookInformationReadsItAgainInAnotherEncoding() throws {
        let words = "The ferry leaves the north pier at seven.\n\nTea and poppy-seed rolls are sold on board.\n"
        let app = try launchIntoTheReader(sendingBookAt: writeFileToSend(named: "Harbour Notes.txt", data: Data(words.utf8)))
        _ = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Cancel", in: app)
        let row = app.buttons["Text Encoding"]
        let list = app.navigationBars["Text Encoding"]
        let other = "Windows-1252 (Western European)"
        // The row says "Checking the file" until the file has been looked at, off the main thread.
        try waitForValue("UTF-8", of: row, in: app)
        let elements = try elementsOfSheet(titled: "Book Information", in: app)
        assertOrder(["Book Information", "Cancel", "Save", "Book title", "Format", "Added", "Text Encoding"], in: elements)
        let found = try XCTUnwrap(elements.first { $0.label == "Text Encoding" && $0.type == .button }, Self.describe(elements))
        XCTAssertEqual(found.value, "UTF-8", "The row says the encoding in use as its value")
        keepScreenshot(of: app, named: "Book Information, Text Encoding")

        // Another encoding asks first, and Cancel leaves the row as it was.
        try chooseInBookInformation(other, from: row, listedUnder: list, selected: "UTF-8", in: app)
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: Self.patience), "Nothing asked before reading again:\n\(app.debugDescription)")
        let title = question.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "again as \(other)?")).firstMatch
        XCTAssertTrue(title.exists, "The question does not name the encoding chosen:\n\(question.debugDescription)")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience), "Cancel left the question up")
        XCTAssertEqual(row.value as? String, "UTF-8", "Cancel changed the row")

        // Read Again reads the book again, and the row says the choice.
        try chooseInBookInformation(other, from: row, listedUnder: list, selected: "UTF-8", in: app)
        XCTAssertTrue(question.waitForExistence(timeout: Self.patience), "Nothing asked the second time:\n\(app.debugDescription)")
        question.buttons["Read Again"].tap()
        try waitForValue("\(other), chosen", of: row, in: app)
        let refusals = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Error:"))
        XCTAssertEqual(refusals.count, 0, "The reading was refused: \(refusals.firstMatch.label)")
        // The sheet can be left again once the book is read.
        XCTAssertTrue(app.navigationBars["Book Information"].buttons["Cancel"].isEnabled, "Cancel stayed dimmed after the reading")
    }

    /// Book Information of a braille book (FR33): Braille Code, then Braille
    /// File Characters, after the rows every book has, each one element with
    /// its choice as its value. Braille Code opens the tables TextMouth
    /// carries under their languages, English first, the code in use
    /// selected; Cancel closes the list with the row as it was. The book is
    /// the Mac's grade 2 sample, in North American Braille ASCII.
    func testABrailleBooksBookInformationHasItsBrailleRows() throws {
        let sample = try XCTUnwrap(
            Bundle(for: ScreenOrderUITests.self).url(forResource: "grade2-short", withExtension: "brf"), "grade2-short.brf is not in the bundle"
        )
        let app = try launchIntoTheReader(sendingBookAt: sample.path)
        let elements = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Cancel", in: app)
        assertOrder(
            ["Book Information", "Cancel", "Save", "Book title", "Format", "Added", "Braille Code", "Braille File Characters"], in: elements
        )
        let code = "Unified English Braille, contracted (Grade 2)"
        let codeRow = try XCTUnwrap(elements.first { $0.label == "Braille Code" && $0.type == .button }, Self.describe(elements))
        // A code the import guessed says so after its name.
        XCTAssertTrue((codeRow.value ?? "").hasPrefix(code), "The Braille Code row says \(codeRow.value ?? "nothing")")
        let characters = try XCTUnwrap(
            elements.first { $0.label == "Braille File Characters" && $0.type == .button }, Self.describe(elements)
        )
        XCTAssertEqual(characters.value, "North American Braille ASCII")
        keepScreenshot(of: app, named: "Book Information, braille rows")

        // The list: the pack's tables under their languages, the code in use selected.
        let row = app.buttons["Braille Code"]
        let list = app.navigationBars["Braille Code"]
        tap(row, until: list, in: app, what: "the Braille Code row")
        let current = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(code), in English")).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: Self.patience), "No row for the code in use:\n\(app.debugDescription)")
        XCTAssertTrue(current.isSelected, "The code in use is not marked selected")
        let english = app.staticTexts.matching(NSPredicate(format: "label == %@", "English")).firstMatch
        XCTAssertTrue(english.waitForExistence(timeout: Self.patience), "No English heading:\n\(app.debugDescription)")
        list.buttons["Cancel"].tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: Self.patience), "Cancel left the list open")
        XCTAssertTrue((row.value as? String ?? "").hasPrefix(code), "Cancel changed the row")

        // Braille File Characters lists the three codes, the one in use selected.
        let charactersRow = app.buttons["Braille File Characters"]
        let charactersList = app.navigationBars["Braille File Characters"]
        tap(charactersRow, until: charactersList, in: app, what: "the Braille File Characters row")
        XCTAssertTrue(app.buttons["North American Braille ASCII"].waitForExistence(timeout: Self.patience), app.debugDescription)
        XCTAssertTrue(app.buttons["North American Braille ASCII"].isSelected, "The characters in use are not marked selected")
        XCTAssertTrue(app.buttons["Unicode braille patterns"].exists, "The list lacks Unicode braille patterns")
        charactersList.buttons["Cancel"].tap()
        XCTAssertTrue(charactersList.waitForNonExistence(timeout: Self.patience), "Cancel left the list open")
    }

    /// Waits until `row` of Book Information says `value`, and fails with
    /// what it says instead when it never does.
    private func waitForValue(_ value: String, of row: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No such row:\n\(app.debugDescription)")
        // Not the test case's own expectation, so nothing is left unwaited.
        let said = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: row)
        XCTAssertEqual(
            XCTWaiter().wait(for: [said], timeout: Self.patience), .completed,
            "The row never said \(value); it says \(row.value as? String ?? "nothing"):\n\(app.debugDescription)"
        )
    }

    /// Opens the list of choices of Book Information's `row`, whose bar is
    /// `list`, checks that `selected` is the choice marked, and chooses
    /// `choice`, which closes the list.
    private func chooseInBookInformation(
        _ choice: String, from row: XCUIElement, listedUnder list: XCUIElement, selected: String, in app: XCUIApplication
    ) throws {
        tap(row, until: list, in: app, what: "the \(row.label) row")
        let marked = app.buttons[selected]
        XCTAssertTrue(marked.waitForExistence(timeout: Self.patience), "No row for \(selected):\n\(app.debugDescription)")
        XCTAssertTrue(marked.isSelected, "\(selected) is not marked selected")
        let wanted = app.buttons[choice]
        XCTAssertTrue(wanted.waitForExistence(timeout: Self.patience), "No row for \(choice):\n\(app.debugDescription)")
        wanted.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: Self.patience), "The list stayed open after a choice")
    }

    /// Navigation unit's choice: the title, Cancel, then the Mac's units in
    /// its order, the current one (Sentence) selected (the spec, under
    /// "Navigation unit"). Nothing is chosen, so the unit stays.
    func testTheNavigationUnitChoiceHasTheSpecsOrder() throws {
        let app = try launchIntoTheReader()
        let elements = try openReaderSheet("Navigation unit", titled: "Navigation unit", waitingFor: "Cancel", in: app)
        assertOrder([
            "Navigation unit", "Cancel",
            "10 seconds", "15 seconds", "30 seconds", "60 seconds",
            "Sentence", "Paragraph", "Heading", "Bookmark",
        ], in: elements)
        XCTAssertTrue(app.buttons["Sentence"].isSelected, "Sentence, the current unit, isn't marked selected")
        try audit(app, screen: "Navigation unit choice", accepting: [.navigationTitle("Navigation unit"), .barItem("Cancel")])
    }

    // MARK: - Helpers

    /// Every element of a screen longer than the display: the screen as it
    /// stands, then scrolled a page at a time (a swipe up, which is silent)
    /// until a page adds nothing new, at most `limit` times. Each new element
    /// joins at the end, so the whole is in the order the screen was met.
    private func elementsScrolling(in app: XCUIApplication, limit: Int = 15) throws -> [Element] {
        var all = try elementsInOrder(of: app)
        // What has been met, by kind and label (a scrolled screen shows the
        // same row twice at the edges).
        var met = Set(all.map { "\($0.type.rawValue)|\($0.label)" })
        for _ in 0..<limit {
            app.swipeUp()
            let fresh = try elementsInOrder(of: app).filter { met.insert("\($0.type.rawValue)|\($0.label)").inserted }
            if fresh.isEmpty { break }
            all.append(contentsOf: fresh)
        }
        return all
    }
}
