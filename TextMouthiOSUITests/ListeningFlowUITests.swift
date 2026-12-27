import XCTest

/// The iPhone's listening flow as a person reaches it (FR88): the Reading
/// List's options, a book opened from the Reading List, and the reader's
/// buttons that move to another book, Previous in Folder, Next in Folder,
/// Previous in Reading List, and Next in Reading List; and the voice, speed,
/// and pitch that a folder or the Reading List has of its own (FR23).
///
/// Nothing presses Play, so a move only opens its book, and with one book in
/// the library no move finds a book to go to: what a move does between books
/// is tested on the Mac's test host (`PhoneListeningFlowTests`), which has a
/// library of several. Only the tests of Folder Settings type, a folder's
/// name, and only where sound is allowed.
final class ListeningFlowUITests: TextMouthUITestCase {
    /// These tests read the saved choices, labels and order. Keep motion when the folder menu gives way
    /// to the sheet at the largest text size.
    override class var showsAnimations: Bool { false }


    /// The book's row in a Library list begins with these words.
    private static let rowStart = "\(TextMouthUITestCase.bookTitle), by \(TextMouthUITestCase.bookAuthor)"

    /// The four buttons that move to another book, in the reader's order for
    /// a book read from the Reading List.
    private static let moves = ["Previous in Folder", "Next in Folder", "Previous in Reading List", "Next in Reading List"]

    // MARK: - Folder Settings

    /// The sheet's order at the standard text size, opened by the button in
    /// the folder's own screen: the folder's name over its facts, the four
    /// choices under their heading with the one in force selected, then the
    /// switch. It passes the audit.
    func testTheFolderSettingsSheetHasItsOrder() throws {
        try requireSound("Typing a folder name")
        let app = try launch(sendingTheBook: false)
        let settings = app.buttons["Folder settings for Lectures"]
        tap(try makeFolder(named: "Lectures", in: app), until: settings, in: app, what: "Lectures")
        let title = "Folder Settings"
        tap(settings, until: app.navigationBars[title], in: app, what: title)
        assertOrder(
            [
                title, "Done", "Lectures", "Location", "Books",
                "When a book ends", "Use the global setting (Stop)", "Play the book below", "Play the book above", "Stop",
                "Skip finished books",
            ],
            in: try elementsOfSheet(titled: title, in: app)
        )
        XCTAssertTrue(app.buttons["Use the global setting (Stop)"].isSelected, "The choice in force isn't marked selected")
        keepScreenshot(of: app, named: "Folder Settings sheet")
        // The header under the bar is the audit's known false positive (`Accepted.firstHeader`). The choices' header is
        // not: in iOS's own gray, 3.3 to 1 in this sheet's first screenshot, it fails.
        try audit(
            app, screen: "Folder Settings sheet", informing: .dynamicType,
            accepting: [.navigationTitle(title), .barItem("Done"), .firstHeader("Lectures")]
        )
    }

    /// At the largest text size, open an empty folder's settings from its
    /// menu, change both choices, then read them from inside the folder.
    func testFolderSettingsFromTheRowAndTheFolderAtLargestText() throws {
        try requireSound("Typing a folder name")
        let app = try launch(sendingBookAt: nil, textSize: Self.largestText, environment: Self.withAnimations)
        let name = "Lectures"
        let row = try makeFolder(named: name, in: app)
        try scrollToTheRun(from: row, through: row, in: app)

        let title = "Folder Settings"
        let sheet = app.navigationBars[title]
        row.press(forDuration: 1.5)
        tap(app.buttons[title], until: sheet, in: app, what: title)
        try waitUntilStill(app)
        let facts = try elementsOfSheet(titled: title, in: app)
        assertOrder([title, "Done", name, "Location", "Books"], in: facts)
        XCTAssertEqual(facts.filter { $0.label == "Location" }.compactMap(\.value), ["Library Root"])
        XCTAssertEqual(facts.filter { $0.label == "Books" }.compactMap(\.value), ["0 books"])
        keepScreenshot(of: app, named: "Folder Settings sheet, largest text")

        // The form is lazy. Bring the choices into reach before each press.
        // A new folder follows the global setting, which starts as Stop.
        let global = app.buttons["Use the global setting (Stop)"]
        let above = app.buttons["Play the book above"]
        let skip = app.switches["Skip finished books"]
        try scrollToTheRun(from: global, through: global, in: app)
        XCTAssertTrue(global.isSelected, "The choice in force is not selected")
        try scrollToTheRun(from: above, through: above, in: app)
        XCTAssertFalse(above.isSelected, "A choice nobody made is selected")
        above.tap()
        try scrollToTheRun(from: skip, through: skip, in: app)
        XCTAssertEqual(skip.value as? String, "1")
        press(switch: skip, expecting: false, in: app)
        app.buttons["Done"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience))

        let settings = app.buttons["Folder settings for Lectures"]
        tap(row, until: settings, in: app, what: name)
        tap(settings, until: sheet, in: app, what: title)
        try scrollToTheRun(from: above, through: above, in: app)
        XCTAssertTrue(above.isSelected)
        try scrollToTheRun(from: skip, through: skip, in: app)
        XCTAssertEqual(skip.value as? String, "0")
        XCTAssertFalse(app.buttons["Open the next book in"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience))
        XCTAssertTrue(settings.exists)
    }

    // MARK: - Settings of a Place's Own (FR23)

    /// A folder's own speed and pitch, switched on in Folder Settings, bring
    /// their two sliders, which say that the global settings still count; the
    /// other switch stays off. They are there when the sheet is opened again,
    /// and go with the switch.
    func testAFoldersOwnSettingsStayUntilTheyAreSwitchedOff() throws {
        try requireSound("Typing a folder name")
        let app = try launch(sendingTheBook: false)
        let settings = app.buttons["Folder settings for Lectures"]
        tap(try makeFolder(named: "Lectures", in: app), until: settings, in: app, what: "Lectures")
        let sheet = app.navigationBars["Folder Settings"]
        tap(settings, until: sheet, in: app, what: "Folder Settings")
        let voice = app.switches["This folder has its own voice, speed, and pitch"]
        let audio = app.switches["This folder has its own audio speed and pitch"]
        try scrollToTheRun(from: voice, through: audio, in: app)
        press(switch: audio, expecting: true, in: app)
        try assertTheSlidersFollowTheGlobalSettings("Audio speed", "Audio pitch", in: app)
        XCTAssertEqual(voice.value as? String, "0", "One switch turned the other on")
        app.buttons["Done"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Done never closed the sheet")

        tap(settings, until: sheet, in: app, what: "Folder Settings")
        // The switch and both sliders at once: they are seen to be back before they are seen to go.
        let sliders = [adjustable("Audio speed", in: app), adjustable("Audio pitch", in: app)]
        try scrollToTheEnd(showing: sliders, in: app)
        XCTAssertEqual(audio.value as? String, "1", "The switch was not kept")
        press(switch: audio, expecting: false, in: app)
        for slider in sliders {
            XCTAssertTrue(slider.disappears(within: Self.patience), "A slider outlived its switch:\n\(app.debugDescription)")
        }
        app.buttons["Done"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Done never closed the sheet")
    }

    /// The Reading List's own voice, speed, and pitch, from its options to a
    /// book: switched on there, they count in a book opened from the list,
    /// whose Voice sheet says so and lets the book keep its own. The options
    /// then count that book, and one question gives it back to the list. The
    /// options pass the audit with the settings showing. Every tap is silent.
    func testTheReadingListsOwnSettingsCountInABookUntilItKeepsItsOwn() throws {
        let app = try launchIntoTheReader()
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.buttons["Library view"], in: app, what: "Back")
        let row = addTheBookToTheReadingList(in: app)
        showTheReadingList(in: app)

        let title = "Reading List Options"
        let options = app.buttons[title]
        let sheet = app.navigationBars[title]
        tap(options, until: sheet, in: app, what: title)
        let own = app.switches["The Reading List has its own voice, speed, and pitch"]
        try scrollToTheRun(from: own, through: own, in: app)
        press(switch: own, expecting: true, in: app)
        try assertTheSlidersFollowTheGlobalSettings("Speed", "Pitch", in: app)
        keepScreenshot(of: app, named: "Reading List Options sheet, settings of its own")
        // The sheet is scrolled to its end, so a row crosses under its bar.
        try audit(
            app, screen: "Reading List Options sheet, settings of its own", informing: .dynamicType,
            accepting: [.navigationTitle(title), .barItem("Done"), .scrolledPastTheEdge], acceptingTextCutByTheScroll: true
        )
        app.buttons["Done"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Done never closed the sheet")

        // The book follows the list, and says so at Speed and where its voice is chosen.
        tap(row, until: app.navigationBars["Reading List: \(Self.bookTitle)"], in: app, what: "the book's row at the Reading List")
        try assertSpeedIs("for the Reading List", in: app)
        _ = try openReaderSheet("Voice", titled: "Voice & Speed", waitingFor: "Close", in: app)
        XCTAssertTrue(
            app.staticTexts["Changes here are for the Reading List"].appears(within: Self.patience),
            "The sheet does not say whose settings it changes:\n\(app.debugDescription)"
        )
        press(switch: app.switches["This book has its own voice, speed, and pitch"], expecting: true, in: app)
        XCTAssertTrue(
            app.staticTexts["Changes here are for this book only"].appears(within: Self.patience),
            "The sheet does not say that the book keeps its own:\n\(app.debugDescription)"
        )
        app.buttons["Close"].tap()
        XCTAssertTrue(
            app.navigationBars["Voice & Speed for This Book"].disappears(within: Self.patience),
            "Close never closed the sheet"
        )
        try assertSpeedIs("for this book only", in: app)

        // The list counts it, and gives it back after one question.
        tap(app.navigationBars.buttons.element(boundBy: 0), until: options, in: app, what: "Back")
        tap(options, until: sheet, in: app, what: title)
        let remove = app.buttons["Remove Their Own Settings…"]
        try scrollToTheRun(from: app.staticTexts["With settings of their own: 1 book"], through: remove, in: app)
        let question = app.alerts["Remove their own settings?"]
        tap(remove, until: question, in: app, what: "Remove Their Own Settings")
        question.buttons["Remove"].tap()
        XCTAssertTrue(question.disappears(within: Self.patience), "Remove never closed the question")
        XCTAssertTrue(
            app.staticTexts["With settings of their own: 0 books"].appears(within: Self.patience),
            "The book still keeps its own:\n\(app.debugDescription)"
        )
        XCTAssertTrue(remove.exists, "The button is gone from under VoiceOver's cursor")
        XCTAssertFalse(remove.isEnabled, "The button is offered with nothing left to remove")
        app.buttons["Done"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Done never closed the sheet")
    }

    // MARK: - The Reading List's Options

    /// The Reading List's options, reached as a person reaches them: Library
    /// view, Reading List, then the Reading List Options row, which is
    /// directly after Library view, is offered in no other view, and says as
    /// its value what a book opened from the list does when it ends. Its
    /// sheet reads its title, Done, the heading "When a book ends" with its
    /// three choices, the one in force selected, then the two switches, and
    /// passes the audit. Choosing Stop marks it selected and stays on the
    /// sheet, and after Done the row's value says Stop. Every tap is silent:
    /// nothing plays, and nothing is typed.
    func testTheReadingListOptionsSheetHasItsOrder() throws {
        let app = try launchIntoTheReader()
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.buttons["Library view"], in: app, what: "Back")
        let options = app.buttons["Reading List Options"]
        XCTAssertFalse(options.exists, "Reading List Options is offered outside the Reading List:\n\(app.debugDescription)")

        showTheReadingList(in: app)
        XCTAssertEqual(options.value as? String, "Play the book below", "The row does not say the choice a list starts with")
        assertOrder(["Library view", "Reading List Options"], in: try elementsInOrder(of: app))

        let title = "Reading List Options"
        tap(options, until: app.navigationBars[title], in: app, what: "Reading List Options")
        XCTAssertTrue(app.buttons["Done"].appears(within: Self.patience), "The sheet has no Done:\n\(app.debugDescription)")
        assertOrder(
            [
                title, "Done",
                "When a book ends", "Play the book below", "Play the book above", "Stop",
                "Skip finished books", "Remove books when finished",
            ],
            in: try elementsOfSheet(titled: title, in: app)
        )
        XCTAssertTrue(app.buttons["Play the book below"].isSelected, "The choice in force isn't marked selected")
        XCTAssertEqual(app.switches["Skip finished books"].value as? String, "1", "Skip finished books does not start on")
        XCTAssertEqual(app.switches["Remove books when finished"].value as? String, "0", "Remove books when finished does not start off")
        keepScreenshot(of: app, named: "Reading List Options sheet")
        // The first header under the bar is the audit's known false positive (`Accepted.firstHeader`).
        try audit(
            app, screen: "Reading List Options sheet", informing: .dynamicType,
            accepting: [.navigationTitle(title), .barItem("Done"), .firstHeader("When a book ends")]
        )

        // A choice is made where it stands: the sheet stays, and the row says it after Done.
        let stop = app.buttons["Stop"]
        stop.tap()
        // The mark follows the tap a moment later, so it is waited for, with a limit.
        let marked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: stop)
        XCTAssertEqual(
            XCTWaiter.wait(for: [marked], timeout: Self.patience), .completed,
            "Stop isn't marked selected after it was chosen:\n\(app.debugDescription)"
        )
        XCTAssertFalse(app.buttons["Play the book below"].isSelected, "Two choices are selected")
        // The row beneath the sheet is there before Done is pressed, so Done is tapped once outright and the sheet's going waited for.
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars[title].waitForNonExistence(timeout: Self.patience), "Done never closed the sheet")
        XCTAssertEqual(options.value as? String, "Stop", "The row does not say the choice made")
    }

    // MARK: - A Book Opened from the Reading List

    /// A book put on the Reading List by its row's command and opened from
    /// the Reading List is read from the list: its screen is titled "Reading
    /// List:" with the book's title, and Previous in Reading List and Next
    /// in Reading List follow the folder's two buttons, after Book Actions
    /// and before Show text as, each saying where the book stands in the
    /// list as its value. With one book in the list and the folder, each of
    /// the four finds no book to go to: the book stays, and so does every
    /// button, where VoiceOver's focus would be.
    func testABookOpenedFromTheReadingListShowsTheListsMoves() throws {
        let app = try launchIntoTheReader()
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.buttons["Library view"], in: app, what: "Back")
        let listed = addTheBookToTheReadingList(in: app)
        showTheReadingList(in: app)
        let title = app.navigationBars["Reading List: \(Self.bookTitle)"]
        tap(listed, until: title, in: app, what: "the book's row at the Reading List")

        let elements = try elementsInOrder(of: app)
        assertOrder(["Book Actions"] + Self.moves + ["Show text as"], in: elements)
        for move in Self.moves.suffix(2) {
            XCTAssertEqual(
                elements.first { $0.label == move }?.value, "Reading list, book 1 of 1",
                "\(move) does not say where the book stands in the list: \(Self.describe(elements))"
            )
        }
        keepScreenshot(of: app, named: "Reader, a book read from the Reading List")

        // No move has a book to go to: each leaves the book and the buttons as they are.
        for move in Self.moves {
            let button = app.buttons[move]
            XCTAssertTrue(button.appears(within: Self.patience), "No \(move):\n\(app.debugDescription)")
            button.tap()
            XCTAssertTrue(title.exists, "\(move) left the only book:\n\(app.debugDescription)")
            XCTAssertTrue(button.exists, "\(move) is gone after it was pressed:\n\(app.debugDescription)")
        }
        assertOrder(["Book Actions"] + Self.moves + ["Show text as"], in: try elementsInOrder(of: app))
    }

    /// At the largest text size the reader's buttons stand one to a row, and
    /// Previous in Folder and Next in Folder are still there, each one
    /// element of its own, after Book Actions and before Show text as.
    func testTheFoldersMovesHoldAtTheLargestText() throws {
        let app = try launchIntoTheReader(textSize: Self.largestText)
        let elements = try elementsInOrder(of: app)
        assertOrder(ReaderUITests.controls, in: elements)
        // The same layout stacks the skips around Play and the controls in the grid.
        let back = try XCTUnwrap(elements.first { $0.label.hasPrefix("Skip backward") })
        let play = try XCTUnwrap(elements.first { $0.label == "Play" })
        let forward = try XCTUnwrap(elements.first { $0.label.hasPrefix("Skip forward") })
        XCTAssertGreaterThanOrEqual(play.frame.minY, back.frame.maxY)
        XCTAssertGreaterThanOrEqual(forward.frame.minY, play.frame.maxY)
        for move in Self.moves.prefix(2) {
            // A button is read twice by XCUITest, as the button and as the text of its label, so the buttons alone are counted.
            let found = elements.filter { $0.label == move && $0.type == .button }
            XCTAssertEqual(found.count, 1, "\(move) is not one button: \(Self.describe(elements))")
        }
        // The gap within a stacked row is the column's 12 points, allowing for pixel rounding.
        let previous = try XCTUnwrap(elements.first { $0.label == "Previous in Folder" && $0.type == .button })
        let next = try XCTUnwrap(elements.first { $0.label == "Next in Folder" && $0.type == .button })
        XCTAssertEqual(next.frame.minY - previous.frame.maxY, 12, accuracy: 1)
    }

    // MARK: - Support

    /// Puts the book on the Reading List from a Library screen that lists it,
    /// and returns its row, whichever list it stands in.
    private func addTheBookToTheReadingList(in app: XCUIApplication) -> XCUIElement {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", Self.rowStart)).firstMatch
        XCTAssertTrue(row.appears(within: Self.patience), "No row for the book:\n\(app.debugDescription)")

        // Held down, the row offers its commands, and Add to Reading List is one of them.
        row.press(forDuration: 1.5)
        let add = app.buttons["Add to Reading List"]
        XCTAssertTrue(add.appears(within: Self.patience), "The row's menu has no Add to Reading List:\n\(app.debugDescription)")
        add.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: Self.patience), "The row's menu never closed:\n\(app.debugDescription)")
        return row
    }

    /// The speed or pitch named `label` among a place's own settings, as
    /// VoiceOver is given it: one adjustable element with the row's name and
    /// value (`PhoneSteppedAdjustment`). XCUITest counts such an element as
    /// `Other`; the slider inside it has no name, so `sliders[label]` finds
    /// nothing, whether the row shows or not (train 1221-1947).
    private func adjustable(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.otherElements[label]
    }

    /// Scrolls a place's options to their end, where `sliders` stand whole on
    /// the screen, and checks that they do, by their frames. The slider inside
    /// such an element takes its touch, so XCUITest never counts the element
    /// as hittable, and `scrollToTheRun` scrolled until it gave up with both
    /// on the screen (run 50968448763).
    private func scrollToTheEnd(showing sliders: [XCUIElement], in app: XCUIApplication) throws {
        try swipeThroughTheList(of: app, towardTheEnd: true)
        let window = app.windows.firstMatch.frame
        for slider in sliders {
            XCTAssertTrue(slider.exists && window.contains(slider.frame), "\(slider) is not on the screen:\n\(app.debugDescription)")
        }
    }

    /// Checks that the sliders `speed` and `pitch` show, and that each says
    /// its value and that it is the global setting's.
    private func assertTheSlidersFollowTheGlobalSettings(_ speed: String, _ pitch: String, in app: XCUIApplication) throws {
        let sliders = [adjustable(speed, in: app), adjustable(pitch, in: app)]
        try scrollToTheEnd(showing: sliders, in: app)
        for slider in sliders {
            let value = slider.value as? String ?? ""
            XCTAssertTrue(value.hasSuffix(", the global setting"), "\(slider.label) says \"\(value)\"")
        }
    }

    /// Checks that the reader's Speed ends its value with `owner`, whose
    /// speed a step changes: "200 words per minute, for the Reading List".
    private func assertSpeedIs(_ owner: String, in app: XCUIApplication) throws {
        let value = try elementsInOrder(of: app).first { $0.label == "Speed" }?.value ?? ""
        XCTAssertTrue(value.hasSuffix(", \(owner)"), "Speed says \"\(value)\"")
    }
}

extension TextMouthUITestCase {
    /// Shows the Reading List from a Library screen: Library view, then its
    /// Reading List choice, until the Reading List Options row is there.
    func showTheReadingList(in app: XCUIApplication) {
        tap(app.buttons["Library view"], until: app.buttons["Reading List"], in: app, what: "Library view")
        tap(app.buttons["Reading List"], until: app.buttons["Reading List Options"], in: app, what: "the Reading List choice")
        // The Library view sheet is still leaving when the row beneath it is found, and a snapshot taken then reads the sheet's choices
        // instead of the screen: the sheet is waited out first, by its All Items choice, which no other screen has as a button.
        XCTAssertTrue(app.buttons["All Items"].waitForNonExistence(timeout: Self.patience), "The Library view sheet never closed:\n\(app.debugDescription)")
    }
}
