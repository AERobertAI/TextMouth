import XCTest

/// Book Settings on the iPhone (FR112), opened as a person opens it: from the
/// reader's Book Actions, and from a book's row in the Library. They check what
/// stands under which heading, that a speed counts as soon as its slider moves,
/// and Edit Details…, cancelled and saved.
///
/// Nothing plays, and Preview Voice is never pressed. The test that types runs
/// only where nobody listens (`requireSound`).
final class BookSettingsUITests: TextMouthUITestCase {
    /// Only settled screens are looked at (`TextMouthUITestCase.showsAnimations`).
    override class var showsAnimations: Bool { false }

    /// What the app calls the control it brings VoiceOver to (`voiceOverFocusID`).
    private static let landingMark = "vo-focus-target"
    /// The voice's row, where VoiceOver lands for a book read aloud.
    private static let voice = "Select voice for this book"

    // MARK: - From the Reader

    /// An EPUB's sheet from the top down: how it is read aloud, then what it
    /// is, with Edit Details…, and its file. VoiceOver is brought to the voice.
    /// Where the simulator has no voices, one sentence stands for the three
    /// rows about them. The top of the sheet passes the audit.
    func testTheReadersBookSettingsFromTheTopDown() throws {
        let app = try appToRead(on: .reader)
        try openBookSettings(in: app)
        keepScreenshot(of: app, named: "Book Settings from the reader")
        try audit(
            app, screen: "Book Settings", informing: .dynamicType,
            accepting: Accepted.bookSettings(under: "Voice and Speed"), acceptingTextCutByTheScroll: true
        )

        let elements = try elementsOfBookSettings(in: app)
        let hasVoices = !elements.contains { $0.label.hasPrefix("No voices are installed") }
        assertOrder(
            [Self.bookSettings, "Done", "Voice and Speed"]
                + (hasVoices ? ["Voice language filter", Self.voice, "Preview selected voice"] : ["No voices are installed…"])
                + [
                    "Speed", "Pitch", "Pause between headings", "End of book behavior for this book",
                    "Save this book's voice, speed, and pitch as the global defaults",
                    "Reset this book's voice, speed, and pitch to the global defaults",
                    "Details", "Title, \(Self.bookTitle)", "Author, \(Self.bookAuthor)", Self.editDetailsButton,
                    "File", "Format, EPUB", "Added, …", "Last Opened, …", "Word Count, …",
                ],
            in: elements
        )
        assertInheritedPause(in: elements)
        XCTAssertEqual(elements.first { $0.identifier == Self.landingMark }?.label, hasVoices ? Self.voice : nil, "Where VoiceOver lands")
        closeSheet(titled: Self.bookSettings, with: "Done", in: app)
        handBack(app, on: .reader)
    }

    /// An audiobook's sheet begins with its own speed, where VoiceOver lands,
    /// and its pitch, and has no voice.
    func testAnAudiobooksSettingsBeginWithItsSpeed() throws {
        let app = try launchIntoTheReader(sendingBookAt: writeSilentWAV(named: "\(Self.audiobookTitle).wav", seconds: 6))
        try openBookSettings(in: app)
        let elements = try elementsOfBookSettings(in: app)
        assertOrder(
            [
                Self.bookSettings, "Done", "Audio", "Audio speed", "Audio pitch", "Pause between headings", "End of book behavior for this book",
                "Save this book's audio speed and pitch as the global defaults", "Reset to normal audio speed and pitch",
                "Details", "Title, \(Self.audiobookTitle)", Self.editDetailsButton, "File", "Format, …", "Added, …",
            ],
            in: elements
        )
        assertInheritedPause(in: elements)
        XCTAssertFalse(elements.contains { $0.label == Self.voice }, Self.describe(elements))
        XCTAssertEqual(elements.first { $0.identifier == Self.landingMark }?.label, "Audio speed", "Where VoiceOver lands")
        closeSheet(titled: Self.bookSettings, with: "Done", in: app)
    }

    /// Playback offers the same adjustable row as the book, starting at None.
    func testTheHeadingPauseInSettingsStartsAtNone() throws {
        let app = try appToRead(on: .emptyLibrary)
        openSettings(in: app)
        let pause = app.otherElements["Pause between headings"]
        try swipeThroughSettings(of: app) { pause.exists }
        XCTAssertEqual(pause.value as? String, "None", app.debugDescription)
        leaveSettings(in: app)
    }

    /// An EPUB's text fields, the title first, which pass the audit, and under
    /// them the Mac's choice to write the details into the file too (FR90): one
    /// switch, off when the sheet opens. Turned on, it reads on and the Mac's
    /// warning shows under it; Save then closes the fields, which a refused
    /// write would keep open. Nothing is typed, so the book keeps its details.
    func testAnEPUBsEditDetailsOffersToWriteTheFileToo() throws {
        let app = try launchIntoTheReader()
        try openBookSettings(in: app)
        let editor = try openEditDetails(in: app)
        /// Audits the rows on the screen, the only ones an audit sees.
        /// Dynamic Type is reported and not failed, as for every sheet.
        func auditRows(at place: String) throws {
            try audit(
                app, screen: "Edit Details, \(place)", informing: .dynamicType,
                accepting: [.navigationTitle(Self.editDetails), .barItem("Cancel"), .barItem("Save")]
                    + Accepted.editDetailsFields + Accepted.editDetailsLastRows,
                acceptingTextCutByTheScroll: true
            )
        }
        try auditRows(at: "its start")
        assertOrder(
            [Self.editDetails, "Cancel", "Save", "Book title", "Author", "Series", "Number in Series",
             "Add Translator", "Publisher", "Publication date", "Description", "Language", "ISBN",
             "Add Subject", "Add Editor", "Add Contributor"],
            in: try elementsOfLongSheet(in: app) { try elementsOfSheet(titled: Self.editDetails, in: app) }
        )
        try auditRows(at: "its end")

        let choice = app.switches["Also write to the library's copy of the EPUB file"]
        try scrollToTheRun(from: choice, through: choice, in: app)
        XCTAssertEqual(choice.value as? String, "0", "The choice should be off when the sheet opens")
        let warning = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Warning: This will rewrite the library's copy")).firstMatch
        XCTAssertFalse(warning.exists, "The warning shows while the choice is off")
        press(switch: choice, expecting: true, in: app)
        // The choice is the sheet's last row, so the warning comes in under
        // the bottom of the screen, where a list has made no row yet (train
        // 1213-0129): the list is moved up until both show.
        try scrollToTheRun(from: choice, through: warning, in: app)
        XCTAssertTrue(warning.appears(within: Self.patience), "No warning under the choice once it is on:\n\(app.debugDescription)")

        closeSheet(titled: Self.editDetails, with: "Save", in: app)
        XCTAssertFalse(editor.exists)
        XCTAssertTrue(app.navigationBars[Self.bookSettings].exists, "Save closed Book Settings too:\n\(app.debugDescription)")
    }

    // MARK: - From the Library

    /// A speed set from the book's row counts as soon as its slider moves: it
    /// is there after Done, in the reader and in its Book Settings.
    func testASpeedSetFromTheLibraryIsKeptAfterDone() throws {
        let app = try launchIntoTheReader()
        let row = openFromTheLibrary("\(Self.bookTitle), by \(Self.bookAuthor)", in: app)
        keepScreenshot(of: app, named: "Book Settings from the Library")
        // The global speed, 200 words a minute, stands a quarter of the way from 50 to 650.
        let chosen = try drag(slider: app.otherElements["Speed"], from: 0.27, to: 0.5, in: app)
        XCTAssertTrue(chosen.hasSuffix(" words per minute"), chosen)
        closeSheet(titled: Self.bookSettings, with: "Done", in: app)

        tap(row, until: readersOwnButton(in: app), in: app, what: "the book's row")
        waitForTheReader(in: app)
        XCTAssertEqual(try elementsInOrder(of: app).first { $0.label == "Speed" }?.value, chosen, "The reader's speed")
        try openBookSettings(in: app)
        try waitUntilStill(app)
        let again = try elementsOfSheet(titled: Self.bookSettings, in: app)
        // The words above the slider have its name too, and no value.
        XCTAssertEqual(
            again.first { $0.label == "Speed" && $0.value != nil }?.value, chosen,
            "The speed in Book Settings opened again: " + again.map { "\($0.label)=\($0.value ?? "none")" }.joined(separator: " | ")
        )
        closeSheet(titled: Self.bookSettings, with: "Done", in: app)
    }

    /// Edit Details…, opened from the Library's sheet: Cancel leaves the title
    /// as it was, and Save gives the book the new one, in the sheet, which
    /// stays open, and in the book's row.
    func testEditDetailsIsCancelledAndThenSaved() throws {
        try requireSound("Typing a title")
        let words = Data("The ferry leaves the north pier at seven.\n".utf8)
        let app = try launchIntoTheReader(sendingBookAt: writeFileToSend(named: "Harbour Notes.txt", data: words))
        _ = openFromTheLibrary("Harbour Notes", in: app)
        for (answer, title) in [("Cancel", "Harbour Notes"), ("Save", "Pier Notes")] {
            let editor = try openEditDetails(in: app)
            let named = NSPredicate(format: "label BEGINSWITH 'Book title'")
            // A field that grows with its text is a text view to XCUITest, and one of a single line a text field.
            let area = app.textViews.matching(named).firstMatch
            let field = area.exists ? area : app.textFields.matching(named).firstMatch
            try emptyText(of: field, named: "book's title", until: !editor.buttons["Save"].isEnabled, in: app)
            try type("Pier Notes", into: field, named: "book's title", in: app)
            editor.buttons[answer].tap()
            XCTAssertTrue(editor.waitForNonExistence(timeout: Self.patience), "\(answer) left Edit Details open:\n\(app.debugDescription)")
            XCTAssertTrue(app.navigationBars[Self.bookSettings].exists, "\(answer) closed Book Settings too:\n\(app.debugDescription)")
            XCTAssertTrue(fact("Title, \(title)", in: app).appears(within: Self.patience), "After \(answer):\n\(app.debugDescription)")
        }
        closeSheet(titled: Self.bookSettings, with: "Done", in: app)
        XCTAssertTrue(button(beginning: "Pier Notes", in: app).appears(within: Self.patience), "The row has the old title:\n\(app.debugDescription)")
    }

    // MARK: - A Talking Book's Chapter Names (FMT63)

    /// A talking book whose chapters are numbers has both buttons, the one
    /// that puts the book's names back dimmed. The simulator has no speech
    /// model, so naming says how to get one, changes nothing, and leaves the
    /// sheet open with its button as before.
    func testATalkingBooksChapterNamesButtons() throws {
        // An archive may hold several books, so its import ends in the Library.
        let app = try launch(sendingBookAt: numberedTalkingBook())
        let row = button(beginning: "Harbor Soundings", in: app)
        XCTAssertTrue(row.appears(within: Self.patience), "The book never came into the Library:\n\(app.debugDescription)")
        row.tap()
        waitForTheReader(in: app)
        try openBookSettings(in: app)

        let name = app.buttons["Name Chapters from the Speech"]
        let restore = app.buttons["Use the Book’s Own Chapter Names"]
        try scrollToTheRun(from: name, through: restore, in: app)
        XCTAssertTrue(name.isEnabled, app.debugDescription)
        XCTAssertFalse(restore.isEnabled, "There are no names to give back:\n\(app.debugDescription)")

        name.tap()
        let message = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "No speech model")).firstMatch
        XCTAssertTrue(message.appears(within: Self.patience), "Nothing was said:\n\(app.debugDescription)")
        XCTAssertTrue(app.navigationBars[Self.bookSettings].exists, "The sheet closed:\n\(app.debugDescription)")
        XCTAssertTrue(name.appears(within: Self.patience), "The button kept another label:\n\(app.debugDescription)")
        XCTAssertTrue(name.isEnabled, app.debugDescription)
        closeSheet(titled: Self.bookSettings, with: "Done", in: app)
    }

    /// A DAISY 2.02 talking book in a ZIP, its two headings named only with
    /// numbers, over a silent recording.
    private func numberedTalkingBook() throws -> String {
        let track = try writeSilentWAV(named: "reading.wav", seconds: 8)
        let folder = URL(fileURLWithPath: track).deletingLastPathComponent()
        let ncc = """
        <html><head><title>Harbor Soundings</title><meta name="dc:title" content="Harbor Soundings"/>
        <meta name="dc:language" content="en"/><meta name="ncc:multimediaType" content="audioNcc"/></head><body>
        <h1><a href="reading.smil#one">1</a></h1>
        <h1><a href="reading.smil#two">2</a></h1>
        </body></html>
        """
        let smil = """
        <smil><body><seq>
        <par id="one"><audio src="reading.wav" clip-begin="npt=0s" clip-end="npt=4s"/></par>
        <par id="two"><audio src="reading.wav" clip-begin="npt=4s" clip-end="npt=8s"/></par>
        </seq></body></smil>
        """
        try Data(ncc.utf8).write(to: folder.appendingPathComponent("ncc.html"))
        try Data(smil.utf8).write(to: folder.appendingPathComponent("reading.smil"))
        return try writeZipToSend(ofFolder: folder, named: "Harbor Soundings.zip")
    }

    // MARK: - At the Largest Text

    /// At the largest text size the sheet's words grow and none is cut: at its
    /// top, around Edit Details…, and at its end.
    func testBookSettingsHoldAtTheLargestText() throws {
        let app = try launchIntoTheReader(textSize: Self.largestText)
        try openBookSettings(in: app)
        let button = app.buttons[Self.editDetailsButton]
        let places: [(name: String, reach: () throws -> Void)] = [
            ("its top", {}),
            ("its details", { try self.scrollToTheRun(from: button, through: button, in: app) }),
            ("its end", { try self.swipeThroughTheList(of: app, towardTheEnd: true) }),
        ]
        for place in places {
            try place.reach()
            try waitUntilStill(app)
            keepScreenshot(of: app, named: "Book Settings at the largest text, \(place.name)")
            try audit(
                app, screen: "Book Settings at the largest text, \(place.name)", types: [.dynamicType, .textClipped],
                accepting: Accepted.bookSettings(under: "Voice and Speed")
                    + [.scrolledPastTheEdge, .unnamedUnsupported, .unnamedPartlyUnsupported],
                acceptingTextCutByTheScroll: true, attempts: 3, acceptingMeasuredText: true
            )
        }
    }

    // MARK: - Support

    /// Look for the adjustable row, skipping any printed label above it.
    private func assertInheritedPause(in elements: [Element], file: StaticString = #filePath, line: UInt = #line) {
        let slider = elements.first { $0.label == "Pause between headings" && $0.value != nil }
        XCTAssertEqual(slider?.value, "Same as in Settings (None)", file: file, line: line)
    }

    /// Goes back from the reader to the Library, holds the row that begins with
    /// `start`, chooses Book Settings in its menu, and returns the row.
    private func openFromTheLibrary(_ start: String, in app: XCUIApplication) -> XCUIElement {
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        let row = button(beginning: start, in: app)
        XCTAssertTrue(row.appears(within: Self.patience), "No row for the book:\n\(app.debugDescription)")
        row.press(forDuration: 1.5)
        tap(app.buttons[Self.bookSettings], until: app.navigationBars[Self.bookSettings], in: app, what: "Book Settings in the row's menu")
        return row
    }
}

extension TextMouthUITestCase {
    /// The title of Book Settings, and of what opens it.
    static let bookSettings = "Book Settings"
    /// The title of its text fields, and the button that opens them.
    static let editDetails = "Edit Details"
    static let editDetailsButton = "Edit Details…"

    /// Opens Book Settings over the reader, and returns its elements in order,
    /// as far down as its list has made them.
    @discardableResult
    func openBookSettings(in app: XCUIApplication) throws -> [Element] {
        try openReaderSheet(Self.bookSettings, titled: Self.bookSettings, waitingFor: "Done", in: app)
    }

    /// Drags the thumb of the slider whose row is `row` from `start`, where it must stand, to `end`, both as shares of the
    /// row's width, and returns the value it then has.
    ///
    /// The list is moved on first until the row stands whole on the screen, by its frame: XCUITest never counts a slider's
    /// row as one that can be touched, since the slider inside it takes the touch (run 50968448763).
    func drag(slider row: XCUIElement, from start: Double, to end: Double, in app: XCUIApplication) throws -> String {
        let window = app.windows.firstMatch.frame
        let shows = try Self.repeatUntil(row.exists && window.contains(row.frame), atMost: 10) {
            dragTheList(in: app)
            try waitUntilStill(app)
        }
        XCTAssertTrue(shows, "\(row) never showed whole:\n\(app.debugDescription)")
        let before = try XCTUnwrap(row.value as? String, app.debugDescription)
        let hasMoved = try Self.repeatUntil(row.value as? String != before, atMost: 3) {
            let thumb = row.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
            thumb.press(forDuration: 0.2, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5)))
            try waitUntilStill(app)
        }
        XCTAssertTrue(hasMoved, "The slider never moved from \(before):\n\(app.debugDescription)")
        return try XCTUnwrap(row.value as? String)
    }

    /// Every element of Book Settings, which is open at its top, in order to its
    /// end, where it is left.
    func elementsOfBookSettings(in app: XCUIApplication) throws -> [Element] {
        try elementsOfLongSheet(in: app) { try elementsOfSheet(titled: Self.bookSettings, in: app) }
    }

    /// Opens Edit Details… of Book Settings, which is open, and returns the bar
    /// of its text fields.
    func openEditDetails(in app: XCUIApplication) throws -> XCUIElement {
        let editor = app.navigationBars[Self.editDetails]
        let button = app.buttons[Self.editDetailsButton]
        try scrollToTheRun(from: button, through: button, in: app)
        tap(button, until: editor, in: app, what: Self.editDetailsButton)
        return editor
    }

    /// The row read as `words`, its name and its value in one: "Title, Pier Notes".
    func fact(_ words: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", words)).firstMatch
    }
}

extension TextMouthUITestCase.Accepted {
    /// What the audit says of Book Settings' bar, of its first heading, and of
    /// its reset, which is dimmed while the book has nothing of its own.
    static func bookSettings(under heading: String) -> [Self] {
        [.navigationTitle("Book Settings"), .barItem("Done"), .firstHeader(heading)] + [
            "Reset this book's voice, speed, and pitch to the global defaults", "Reset to normal audio speed and pitch",
        ].map(dimmedButton)
    }
}
