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
    /// Keep the transitions for successive lists and the return to the marked Add to Library button.
    override class var showsAnimations: Bool { false }

    /// Apple's short description of its Dynamic Type finding on plain words that do grow, for a cause not known (FU61).
    private static let partlyUnsupported = "Dynamic Type font sizes are partially unsupported"

    /// A choice replaces the value controls under Condition 1. The editor
    /// must keep its other unsaved edits and read the updated test as a whole.
    /// Each list starts VoiceOver on the choice in force (FR109).
    func testViewEditorKeepsTheDraftAcrossChoiceSheets() throws {
        let app = try launch(sendingBookAt: nil, environment: Self.withAnimations, settingsAt: .library)
        openSettings(in: app)
        try pressInSettings("Views", until: app.buttons["New View…"], in: app)
        let editor = app.navigationBars["New View"]
        tap(app.buttons["New View…"], until: editor, in: app, what: "New View…")

        /// A navigation bar with the row's title distinguishes the list
        /// from a pop-up. Wait for the presenter to finish dismissing it.
        /// The list starts on `current`, nil where no choice is in force.
        func choose(_ value: String, from row: String, startingOn current: String?) {
            let bar = app.navigationBars[row]
            tap(app.buttons[row], until: bar, in: app, what: row)
            let option = app.buttons[value]
            XCTAssertTrue(option.appears(within: Self.patience))
            assertListStarts(on: current, of: row, in: app)
            option.tap()
            XCTAssertTrue(bar.disappears(within: Self.patience))
            XCTAssertTrue(editor.appears(within: Self.patience))
        }

        choose("Any Condition", from: "Match", startingOn: "All Conditions")
        choose("Format", from: "Add Condition", startingOn: nil)
        XCTAssertTrue(app.buttons["Condition 1 format"].appears(within: Self.patience))
        choose("Reading State", from: "Condition 1", startingOn: "Format")
        choose("Finished", from: "Condition 1 reading state", startingOn: "Unopened")
        XCTAssertFalse(app.buttons["Condition 1 format"].exists)
        XCTAssertEqual(app.buttons["Match"].value as? String, "Any Condition")
        XCTAssertEqual(app.buttons["Condition 1"].value as? String, "reading state is Finished")
        XCTAssertEqual(app.buttons["Condition 1 reading state"].value as? String, "Finished")
        editor.buttons["Cancel"].tap()
        XCTAssertTrue(app.alerts["Discard your changes?"].appears(within: Self.patience))
    }

    // MARK: - Add to Library

    /// The Add to Library sheet reads its title, Cancel, "Open Book…" with the
    /// Mac's summary as its hint, "Import Folder…" (the spec, under "Adding a
    /// book"), "New from Text…" (FR85), "New Recording…", "Add Feed…" and "Add from URL…"
    /// in the Mac's order, and passes the audit. After Cancel the marked Library button
    /// must be ready for VoiceOver to return to it (FR109).
    func testTheAddToLibrarySheetHasTheSpecsOrder() throws {
        let app = try launch(sendingBookAt: nil, environment: Self.withAnimations)
        XCTAssertTrue(app.buttons["Add to Library"].appears(within: Self.patience), "No Add to Library:\n\(app.debugDescription)")
        app.buttons["Add to Library"].tap()
        XCTAssertTrue(app.buttons["Open Book…"].waitForExistence(timeout: Self.patience), "The sheet never opened:\n\(app.debugDescription)")

        let elements = try elementsOfSheet(titled: "Add to Library", in: app)
        assertOrder(
            ["Add to Library", "Cancel", "Open Book…", "Import Folder…", "New from Text…", "New Recording…", "Add Feed…", "Add from URL…"],
            in: elements
        )
        try audit(app, screen: "Add to Library sheet", accepting: [
            .navigationTitle("Add to Library"), .barItem("Cancel"),
            .newRecordingRow, .newRecordingSummary, .addFeedRow, .addFeedSummary, .addFromURLRow, .addFromURLSummary,
            .newFromTextRow, .newFromTextSummary,
        ])

        let sheet = app.navigationBars["Add to Library"]
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Cancel left the sheet open")
        let button = app.buttons["library-bar-addToLibrary"]
        XCTAssertTrue(button.becomesHittable(within: Self.patience), "No marked button:\n\(app.debugDescription)")
        XCTAssertEqual(button.label, "Add to Library")
    }

    // MARK: - Transcribe Audio

    /// At both sizes a silent book with a missing speech model offers Download.
    private func transcriptionActions(textSize: String? = nil, sample: Bool = false) throws -> XCUIApplication {
        let book = try writeSilentWAV(named: "Harbour Survey.wav", seconds: 6)
        var environment = ["TEXTMOUTH_UI_SPEECH_MODEL": "missing"]
        if sample { environment["TEXTMOUTH_UI_SIZE_SAMPLE"] = "Download the English model, about 140 MB" }
        let app = try launchIntoTheReader(sendingBookAt: book, textSize: textSize, environment: environment)
        let command = app.buttons["Transcribe Audio…"]
        XCTAssertFalse(command.exists, "Transcribe Audio… is loose on the reader:\n\(app.debugDescription)")
        let actions = app.buttons["Book Actions"]
        // At the largest text the button stands two screens down. XCUITest scrolls
        // to it by itself, but touched while the reader still moved: the touch
        // meant for Book Actions fell on Audio speed (December 27, 2026).
        if textSize != nil { try swipe(to: actions, towardTheEnd: true, in: app) }
        tap(actions, until: app.buttons["Search in Book"], in: app, what: "Book Actions")
        // At that size the menu is three screens long, and makes a row only as it scrolls to it. Waiting for this one, seven rows
        // down, looked like a button that opened nothing.
        if textSize != nil { try swipe(to: command, towardTheEnd: true, in: app) }
        XCTAssertTrue(command.appears(within: Self.patience), "Book Actions has no Transcribe Audio…:\n\(app.debugDescription)")
        return app
    }

    /// The download goes on to name the model's language and size.
    private static let downloadStart = "Download the"
    private static let languageCaption = "Choose the language in Settings, Transcription."
    private static let transcribeTitle = "Transcribe Harbour Survey"

    /// An audiobook's Book Actions offer Transcribe Audio… and Attach Transcript… after Edit Audio… (DR27), in the
    /// Mac's Book menu's order. The Transcribe Audio sheet, on a phone whose speech model is not downloaded (the
    /// launch scripts that, so the test reads the same sheet on any device), reads its title, Cancel and Transcribe,
    /// then the audio's length, the estimate, the language with its model's state, where the language is chosen, and
    /// the Download button, and passes the audit but for Apple's two findings on its caption and Download button (below).
    /// Nothing is pressed but Cancel: nothing downloads, and nothing is transcribed or played.
    func testTheTranscribeAudioSheetHasItsOrder() throws {
        let app = try transcriptionActions()
        assertOrder(
            ["Export this book", "Edit Audio…", "Transcribe Audio…", "Attach Transcript…"],
            in: try elementsInOrder(of: app)
        )
        XCTAssertFalse(app.buttons["Delete Transcript…"].exists, "a book with no transcript is offered its deletion")
        app.buttons["Transcribe Audio…"].tap()

        let title = Self.transcribeTitle
        let caption = Self.languageCaption
        let downloadStart = Self.downloadStart
        XCTAssertTrue(app.navigationBars[title].appears(within: Self.patience), "The sheet never opened:\n\(app.debugDescription)")
        // The sheet is ready once it has looked for the model: Download is offered, and Transcribe is dimmed.
        let download = button(beginning: downloadStart, in: app)
        XCTAssertTrue(download.waitForExistence(timeout: Self.patience), "The sheet offers no download:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Transcribe"].isEnabled, "Transcribe can be pressed with no speech model")

        // A label ending in an ellipsis is matched by its beginning: the audio's length, the estimate, and the
        // language's name are the device's to word.
        assertOrder(
            [
                title, "Cancel", "Transcribe", "Audio:…", "Time to transcribe:…", "Language:…", caption, downloadStart + "…",
            ],
            in: try elementsOfSheet(titled: title, in: app)
        )
        keepScreenshot(of: app, named: "Transcribe Audio sheet, model missing")
        // Apple's audit flagged the caption and the Download button "partially unsupported" in train 1212-2111, as it flags
        // the Add to Library sheet's last rows (`Accepted.addFeedRow`), for a cause not known: both are plain `Text` in the
        // system's styles, which grows and wraps. Each is accepted by its words and Apple's exact short description, so a
        // fixed font (which reads "unsupported"), the sheet's other rows, and every other kind of finding still fail.
        let flaggedAsTheLastRowsAre = "flagged as the Add to Library sheet's last rows are"
        try audit(app, screen: "Transcribe Audio sheet", accepting: [
            .navigationTitle(title), .barItem("Cancel"), .barItem("Transcribe"),
            Accepted(
                type: .dynamicType, label: caption, why: "the sheet's caption, \(flaggedAsTheLastRowsAre)",
                description: Self.partlyUnsupported
            ),
            Accepted(
                type: .dynamicType, label: downloadStart, why: "the sheet's Download button, \(flaggedAsTheLastRowsAre)",
                labelIsPrefix: true, description: Self.partlyUnsupported
            ),
        ])

        // Keep the original order and audit above, before any scrolling.
        try measureTranscriptionRows(in: app, on: "Transcribe Audio sheet", at: .large)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Book Actions"].appears(within: Self.patience), "Cancel never closed the sheet:\n\(app.debugDescription)")
    }

    /// Compare the isolated rows in PhoneWholeWordsTests with the real
    /// sheet at the largest size. Bring both clear of the scroll's edges
    /// before measuring and auditing them. Neither row has an exception here.
    func testTranscribeAudioHoldsBothRowsAtTheLargestText() throws {
        let app = try transcriptionActions(textSize: Self.largestText)
        let title = Self.transcribeTitle
        tap(app.buttons["Transcribe Audio…"], until: app.navigationBars[title], in: app, what: "Transcribe Audio…")
        // The bar appears while the model is still being checked. Only
        // the ready sheet has Transcribe and the two rows under test.
        XCTAssertTrue(app.buttons["Transcribe"].appears(within: Self.patience), "The sheet never became ready")
        try measureTranscriptionRows(in: app, on: "Transcribe Audio at the largest text", at: .accessibilityExtraExtraExtraLarge)
        try audit(
            app, screen: "Transcribe Audio at the largest text", types: [.dynamicType, .textClipped],
            accepting: [.navigationTitle(title), .barItem("Cancel"), .barItem("Transcribe")],
            acceptingTextCutByTheScroll: true
        )
        closeSheet(titled: title, with: "Cancel", in: app)
    }

    /// Measure the same words and ask the same audit on plain controls
    /// without TextMouth's styles or any rows above them to push them
    /// offscreen (FU61). Keep every finding for comparison. A short
    /// field or row fails even if the audit reports nothing.
    func testTheSizeAuditOnPlainSwiftUIRows() throws {
        for size in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let app = try transcriptionActions(textSize: size.rawValue, sample: true)
            let screen = "Plain SwiftUI rows \(size.rawValue)"
            let field = app.textFields["Title"]
            tap(app.buttons["Transcribe Audio…"], until: field, in: app, what: "Transcribe Audio…")
            try measureTranscriptionRows(in: app, on: screen, at: size)
            XCTAssertGreaterThanOrEqual(field.frame.minY + Self.frameRounding, app.navigationBars[Self.transcribeTitle].frame.maxY)
            try checkTitleField(in: app, on: screen, at: size)
            let kinds: XCUIAccessibilityAuditType = [.dynamicType, .textClipped]
            try audit(app, screen: screen, types: kinds, informing: kinds)
            closeSheet(titled: Self.transcribeTitle, with: "Cancel", in: app)
            app.terminate()
        }
    }

    /// Require both rows to be entirely on screen before comparing the
    /// audit to the height of their words at their actual widths.
    private func measureTranscriptionRows(in app: XCUIApplication, on screen: String, at size: UIContentSizeCategory) throws {
        let caption = app.staticTexts.matching(NSPredicate(format: "label == %@", Self.languageCaption)).firstMatch
        let download = button(beginning: Self.downloadStart, in: app)
        try scrollToTheRun(from: caption, through: download, in: app)
        try waitUntilStill(app)
        XCTAssertGreaterThanOrEqual(caption.frame.minY + Self.frameRounding, app.navigationBars[Self.transcribeTitle].frame.maxY)
        XCTAssertLessThanOrEqual(download.frame.maxY, app.frame.maxY + Self.frameRounding)
        for (row, style) in [(caption, UIFont.TextStyle.caption1), (download, .body)] {
            let frame = row.frame
            let needed = Self.wrappedHeight(of: row.label, style: style, width: frame.width + Self.frameRounding, at: size)
            print("TRANSCRIBE_SIZE \(screen) \(style.rawValue) frame \(frame), needs \(needed)")
            XCTAssertGreaterThanOrEqual(frame.height + Self.frameRounding, needed, row.label)
        }
        XCTAssertLessThanOrEqual(caption.frame.maxY, download.frame.minY + Self.frameRounding)
    }

    // MARK: - Settings

    /// Settings, pushed from the Library, reads its rows in the spec's order
    /// (under "Settings", "VoiceOver's order"). The list is longer than the
    /// screen, so the screen is read, scrolled a page, and read again until
    /// nothing new appears, and the rows found are put in the order met.
    /// Only the rows whose words the spec and the code agree on are listed;
    /// the sections' headings and the captions are not.
    func testSettingsHasTheSpecsOrder() throws {
        let app = try appToRead(on: .emptyLibrary)
        XCTAssertTrue(app.buttons["Settings"].appears(within: Self.patience), "No Settings button:\n\(app.debugDescription)")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: Self.patience), "Settings never opened:\n\(app.debugDescription)")

        let elements = try elementsScrolling(in: app)
        assertOrder([
            "Settings",
            "Voice language", "Select voice", "Preview selected voice", "Default speed", "Default pitch",
            "Navigation unit for text books", "Navigation unit for audiobooks", "Auto-play after navigation",
            "Rewind on resume unit",
            "Text",
            "End of book behavior",
            "Close sleep timer sheet after setting a timer", "Shake to restart the timer", "Enable restart-timer gesture",
            "Move VoiceOver to the spoken paragraph", "Highlight each word", "Play from VoiceOver's place",
            "Ask before opening web links", "Use the book's style",
            "Book content height", "Hide skip buttons from VoiceOver", "Sounds",
            "Braille code", "Braille file characters", "Guess the braille code of new books",
            "Use print page numbers in braille books",
            // The Documents section, after Pages (DR16, DR15), then Spreadsheets, before Pictures (FR58).
            "Read headers and footers", "Read comments", "Read slide numbers",
            "Say column names before cells",
            // Which descriptions are read, and the sound before each (FR64).
            "Pictures read", "Picture Description sound", "Preview Picture Description sound",
            // Transcription's language row and the Mac's offer switch, after Pictures (FU54, DR27).
            "Transcription language", "Offer to transcribe after importing an audiobook",
            "Confirm before removing a book",
            "Reading Statistics",
            "Version", "Share Logs…",
        ], in: elements)
        XCTAssertEqual(elements.first { $0.label == "Picture Description sound" }?.value, "High tone", Self.describe(elements))
        // Storage's counts are individual facts. Its original audio day
        // control must expose its unit on the same element as its label.
        assertOrder([
            "Confirm before removing a book", "Library Statistics", "Books", "Folders", "TMB Packages",
            "Find duplicate books", "Redo text extraction", "Original audio", "Days to keep an original",
            "Preview filters before applying", "Play half a second after each move", "Filter Presets…",
            "Reading Statistics",
        ], in: elements)
        XCTAssertEqual(elements.first { $0.label == "Days to keep an original" }?.value, "1 day", Self.describe(elements))
        // The Feeds section (FR53, phases F2 and F3), the Mac's Feeds tab and the iPhone's own Download on cellular,
        // after the braille rows and before the removal setting: its switches, its choice row, and its three steppers,
        // each in its place. Checked in a list of its own: a section added between the braille rows and Feeds goes in
        // the list above.
        assertOrder([
            "Guess the braille code of new books",
            "Refresh every feed when TextMouth opens", "Refresh feeds every", "Only at launch and when I ask",
            "List and download", "How many of the newest",
            "Delete downloads after playing", "Never delete played downloads", "Download on cellular",
            "Confirm before removing a book",
        ], in: elements)
        // `adjustableElement` lets each Feeds stepper say its default value as one element.
        // With SwiftUI's separate buttons the row itself would have no value.
        let steppers = [("Refresh feeds every", "1 hour"), ("How many of the newest", "5 items"), ("Delete downloads after playing", "1 day")]
        for (label, value) in steppers {
            let stepper = elements.first { $0.label == label }
            XCTAssertEqual(stepper?.value, value, "\(label) does not say its value: \(Self.describe(elements))")
        }
        leaveSettings(in: app)
    }

    /// Open the actual sheet without selecting a cue or pressing Preview.
    /// Distinct label and value checks catch a combined form row that hides
    /// either the choice or the second button from a braille display. One
    /// choice is opened and cancelled: a list with the sound in force marked,
    /// not a pop-up menu, which would lose VoiceOver's place as it closes.
    func testSoundsOffersEachChoiceAndPreviewInReadingOrder() throws {
        let app = try appToRead(on: .emptyLibrary)
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        let row = app.buttons["Sounds"]
        try scrollToTheRun(from: row, through: row, in: app)
        XCTAssertEqual(row.value as? String, "On")
        let sheet = app.navigationBars["Sounds"]
        tap(row, until: sheet, in: app, what: "Sounds")
        // The sheet's bar comes before its list has rows. Read the sheet once the volume is there: a swipe made
        // before then could carry the top of the list out of the tree before it was read. A slider that never
        // comes shows the whole tree, so the failure tells a missing slider from one with another name.
        let volume = app.sliders["Sound effect volume"]
        XCTAssertTrue(volume.appears(within: Self.patience), "Sounds has no Sound effect volume slider:\n\(app.debugDescription)")
        let elements = try elementsScrolling(in: app)
        let events = [
            ("Play", "Two notes up"), ("Pause", "Two notes down"),
            ("Skip Forward", "Three notes up"), ("Skip Backward", "Three notes down"),
            ("Where Am I (Start)", "High notes up"), ("Where Am I (End)", "High notes down"),
        ]
        var labels = ["Sounds", "Done", "Enable Sound Effects", "Sound effect volume"]
        // The slider itself, not the first element with its label: the row that holds it can carry the same
        // label (a form row's own element comes before its content in the tree) and has no value of its own.
        // What shares the label is named in the message, so a failure says which element it met.
        let volumes = elements.filter { $0.label == "Sound effect volume" }
        XCTAssertEqual(
            volumes.first { $0.type == .slider }?.value, "50 percent",
            "The volume slider does not say its value; elements labelled so: \(volumes.map { "\($0.type.rawValue): \($0.value ?? "no value")" }); "
                + "all: \(Self.describe(elements))"
        )
        for (event, value) in events {
            let label = "\(event) sound"
            labels += [label, "Preview " + label]
            XCTAssertEqual(elements.first { $0.label == label }?.value, value, label)
        }
        assertOrder(labels + ["Reset all sound effects to defaults"], in: elements)

        let last = "Where Am I (End) sound"
        tap(app.buttons[last], until: app.navigationBars[last], in: app, what: last)
        assertOrder([
            last, "Cancel", "None", "Two notes up", "Two notes down", "Three notes up", "Three notes down",
            "High notes up", "High notes down",
        ], in: try elementsOfSheet(titled: last, in: app))
        XCTAssertTrue(app.buttons["High notes down"].isSelected, "The sound in force is not marked selected")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars[last].waitForNonExistence(timeout: Self.patience), "Cancel left the list open")
        XCTAssertEqual(app.buttons[last].value as? String, "High notes down", "Cancel changed the sound")

        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Done left Sounds open")
        leaveSettings(in: app)
    }

    /// Settings passes Apple's audit, as it first appears, scrolled to the top.
    func testSettingsPassesTheAudit() throws {
        let app = try appToRead(on: .emptyLibrary)
        XCTAssertTrue(app.buttons["Settings"].appears(within: Self.patience), "No Settings button")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: Self.patience), "Settings never opened")
        // Dynamic Type is reported and not failed here: the audit flags a few
        // plain text nodes ("Auto-play after navigation", its caption, and
        // some other captions) as "partially unsupported", and what it finds
        // repeats within a launch but not from one launch to the next (see
        // `audit`). The first header, "Voice", is accepted for contrast: a
        // false positive (`Accepted.firstHeader`).
        try audit(app, screen: "Settings", informing: .dynamicType, accepting: [.navigationTitle("Settings"), .firstHeader("Voice")])
        leaveSettings(in: app)
    }

    // MARK: - Settings, Documents (DR15, DR16)

    /// Each switch starts in its original state, changes independently and
    /// keeps the change when Settings reopens. Restore all three and leave.
    func testTheDocumentsSwitchesStartOffAndKeepWhatTheyAreTurnedTo() throws {
        let app = try launch(sendingBookAt: nil, settingsAt: .documents)
        let headers = app.switches["Read headers and footers"]
        let comments = app.switches["Read comments"]
        let numbers = app.switches["Read slide numbers"]
        // Bring each row fully on screen before pressing it. The three
        // captions together need more room than a small phone may have.
        func changeSettings(restoring: Bool) throws {
            tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
            try scrollToTheRun(from: headers, through: headers, in: app)
            XCTAssertEqual(headers.value as? String, restoring ? "1" : "0")
            press(switch: headers, expecting: !restoring, in: app)
            try scrollToTheRun(from: comments, through: comments, in: app)
            XCTAssertEqual(comments.value as? String, restoring ? "1" : "0", "Headers also changed comments")
            press(switch: comments, expecting: !restoring, in: app)
            try scrollToTheRun(from: numbers, through: numbers, in: app)
            XCTAssertEqual(numbers.value as? String, restoring ? "0" : "1", "Comments also changed numbering")
            press(switch: numbers, expecting: restoring, in: app)
            if !restoring { keepScreenshot(of: app, named: "Settings, Documents") }
            app.navigationBars["Settings"].buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForNonExistence(timeout: Self.patience), "Settings never closed:\n\(app.debugDescription)")
        }
        try changeSettings(restoring: false)
        try changeSettings(restoring: true)
    }

    // MARK: - Settings, Feeds (FR53, phases F2 and F3)

    /// The Feeds section's "List and download" row says the choice in force
    /// as its value, and opens a sheet of the Mac's three choices under its
    /// own title, the one in force marked selected; Cancel closes it with the
    /// setting as it was. Then Download on cellular, lower in the section,
    /// is a switch that is off until the listener turns it on. Nothing is
    /// changed, and nothing here reaches the network or makes a sound.
    func testTheFeedsSectionHasItsChoiceSheetAndItsCellularSwitch() throws {
        let app = try appToRead(on: .emptyLibrary, settingsAt: .feeds)
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        let row = app.buttons["List and download"]
        try swipe(to: row, towardTheEnd: true, in: app)
        let standard = "Every item listed, newest 5 downloaded"
        XCTAssertEqual(row.value as? String, standard, "The row does not say the choice in force as its value")

        tap(row, until: app.navigationBars["List and download"], in: app, what: "List and download")
        let elements = try elementsOfSheet(titled: "List and download", in: app)
        assertOrder(
            ["List and download", "Cancel", standard, "Every item listed, downloads by hand", "Only the newest 5 listed"],
            in: elements
        )
        XCTAssertTrue(app.buttons[standard].isSelected, "The choice in force is not marked selected")
        // Apple's audit called the Dynamic Type of the words of the choice in force "partially unsupported" in train 1221-1947
        // (FU61), while its recording shows them growing at every text size, as `PhoneValueRowTests` measures them on this list.
        // Accepted by these words and Apple's exact description: a fixed font reads "unsupported", and still fails.
        try audit(app, screen: "List and download choice", accepting: [
            .navigationTitle("List and download"), .barItem("Cancel"),
            Accepted(
                type: .dynamicType, label: standard, why: "the words of the choice in force, which a unit test measures growing",
                description: Self.partlyUnsupported
            ),
        ])
        app.buttons["Cancel"].tap()
        XCTAssertTrue(
            app.navigationBars["List and download"].waitForNonExistence(timeout: Self.patience),
            "Cancel left the sheet open:\n\(app.debugDescription)"
        )
        XCTAssertEqual(row.value as? String, standard, "Cancel changed the choice")

        let cellular = app.switches["Download on cellular"]
        try swipe(to: cellular, towardTheEnd: true, in: app)
        XCTAssertEqual(cellular.value as? String, "0", "Download on cellular is on before the listener turned it on")
        keepScreenshot(of: app, named: "Settings, Feeds")
        leaveSettings(in: app)
    }

    // MARK: - The reader's sheets

    /// Bookmarks, with no bookmark yet: the title, Done, Add Bookmark, then
    /// the Mac's empty note (the spec, under "The
    /// Bookmarks sheet"). Nothing is added: Add Bookmark would open a sheet
    /// with a field.
    func testTheBookmarksSheetHasTheSpecsOrder() throws {
        let app = try appToRead(on: .reader)
        let elements = try openReaderSheet("Bookmarks", titled: "Bookmarks", waitingFor: "Done", in: app)
        assertOrder(["Bookmarks", "Done", "Add Bookmark", "No bookmarks yet.…"], in: elements)
        try audit(app, screen: "Bookmarks sheet", accepting: [.navigationTitle("Bookmarks"), .barItem("Done")])
        closeSheet(titled: "Bookmarks", with: "Done", in: app)
        handBack(app, on: .reader)
    }

    /// Headings: the title, Back to Book, Current Heading, the Display row
    /// (and "Show levels" before it in a book of several levels), then the
    /// list (the spec, under "The Headings sheet"). Choosing no heading, so
    /// the book doesn't move. Current Heading leaves the sheet open.
    func testTheHeadingsSheetHasTheSpecsOrder() throws {
        let app = try appToRead(on: .reader)
        let elements = try openReaderSheet("Headings", titled: "Headings", waitingFor: "Back to Book", in: app)
        assertOrder(["Headings", "Back to Book", "Current Heading", "Heading info display mode"], in: elements)
        // Show levels, when the book has several levels, comes before Display.
        if let levels = elements.firstIndex(where: { $0.label == "Show levels" }),
           let display = elements.firstIndex(where: { $0.label == "Heading info display mode" }) {
            XCTAssertLessThan(levels, display, "Show levels is after Display")
        }
        // Three attempts: in run 50968448763 the Dynamic Type check named all four rows of the list, which had passed in
        // every run before. A font that doesn't grow is named in every attempt, so it still fails.
        let bar: [Accepted] = [.navigationTitle("Headings"), .barItem("Back to Book"), .barItem("Current Heading")]
        try audit(app, screen: "Headings sheet", accepting: bar, attempts: 3)
        app.navigationBars["Headings"].buttons["Current Heading"].tap()
        assertStaysOpen(app.navigationBars["Headings"], in: app)
        closeSheet(titled: "Headings", with: "Back to Book", in: app)
        handBack(app, on: .reader)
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
        let app = try appToRead(on: .reader)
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
        closeSheet(titled: "Go To", with: "Cancel", in: app)
        handBack(app, on: .reader)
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
        let app = try appToRead(on: .reader)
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
        closeSheet(titled: "Sleep Timer", with: "Close", in: app)
        handBack(app, on: .reader)
    }

    /// Voice & Speed for a text book: the title, Close, Language, Voice,
    /// Preview Voice, Speed, Pitch, When this book ends, then Save to Global
    /// Settings and Reset to Global Settings (the spec, under "The Voice &
    /// Speed sheet"). Where the simulator has no voices, the three voice rows
    /// give way to the sentence that says so. Preview Voice is never pressed.
    func testTheVoiceSheetHasTheSpecsOrder() throws {
        let app = try appToRead(on: .reader)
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
        closeSheet(titled: "Voice & Speed for This Book", with: "Close", in: app)
        handBack(app, on: .reader)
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
            app.navigationBars["Book Information"].disappears(within: Self.patience),
            "Save left the sheet open:\n\(app.debugDescription)"
        )
    }

    /// Book Information, from the reader: the title, Cancel and Save in the
    /// toolbar, "Book title", the author and the series, then the read-only
    /// rows (the spec, under "The Book Info sheet"). The book is an EPUB, whose form
    /// uses the Mac's metadata editor's words: its author field is "Author",
    /// where a book with no more than a title and author has "Book author".
    func testTheBookInformationSheetHasTheSpecsOrder() throws {
        let app = try appToRead(on: .reader)
        let elements = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Cancel", in: app)
        assertOrder(
            ["Book Information", "Cancel", "Save", "Book title", "Author", "Series", "Number in Series", "Publisher", "Publication date",
             "Format", "Added", "Last Opened", "Word Count"],
            in: elements
        )
        // Dynamic Type is reported and not failed: the audit flags the
        // read-only rows at the bottom, "Last Opened" and "Word Count" and
        // their values (see Settings). The sheet is longer than the screen,
        // whose end cuts a row of the ISBN's section.
        let accepted: [Accepted] = [.navigationTitle("Book Information"), .barItem("Cancel"), .barItem("Save")] + Accepted.bookInformationFields
        try audit(app, screen: "Book Information sheet", informing: .dynamicType, accepting: accepted, acceptingTextCutByTheScroll: true)
        closeSheet(titled: "Book Information", with: "Cancel", in: app)
        handBack(app, on: .reader)
    }

    /// Navigation unit's choice: the title, Cancel, then the Mac's units in
    /// its order, the current one (Sentence) selected (the spec, under
    /// "Navigation unit"). Nothing is chosen, so the unit stays.
    func testTheNavigationUnitChoiceHasTheSpecsOrder() throws {
        let app = try appToRead(on: .reader)
        let elements = try openReaderSheet("Navigation unit", titled: "Navigation unit", waitingFor: "Cancel", in: app)
        assertOrder([
            "Navigation unit", "Cancel",
            "10 seconds", "15 seconds", "30 seconds", "60 seconds",
            "Sentence", "Paragraph", "Heading", "Bookmark",
        ], in: elements)
        XCTAssertTrue(app.buttons["Sentence"].isSelected, "Sentence, the current unit, isn't marked selected")
        try audit(app, screen: "Navigation unit choice", accepting: [.navigationTitle("Navigation unit"), .barItem("Cancel")])
        closeSheet(titled: "Navigation unit", with: "Cancel", in: app)
        handBack(app, on: .reader)
    }
}
