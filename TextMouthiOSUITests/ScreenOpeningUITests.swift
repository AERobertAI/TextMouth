import UIKit
import XCTest

/// Opens the screens that no other interface test opens, and leaves each again. One that only compiled and passed its
/// unit tests closed by itself as it opened (`KeptCopiesUITests`).
final class ScreenOpeningUITests: TextMouthUITestCase {
    /// Settings: Shortcuts, one command's own screen, and the choices of Original audio.
    func testShortcutsAndOriginalAudioOpenFromSettings() throws {
        let app = try launch(sendingTheBook: false)
        openSettings(in: app)
        let settings = app.navigationBars["Settings"]
        let shortcuts = app.navigationBars["Shortcuts"]
        try pressInSettings("Shortcuts", until: shortcuts, in: app)
        assertStaysOpen(shortcuts, in: app)

        let row = button(beginning: "Skip Forward", in: app)
        try swipe(to: row, towardTheEnd: true, in: app)
        let command = app.navigationBars["Skip Forward"]
        tap(row, until: command, in: app, what: "the row of Skip Forward")
        assertStaysOpen(command, in: app)
        keepScreenshot(of: app, named: "Shortcuts, Skip Forward")
        tap(command.buttons.element(boundBy: 0), until: shortcuts, in: app, what: "Back")
        tap(shortcuts.buttons.element(boundBy: 0), until: settings, in: app, what: "Back")

        let choices = app.navigationBars["Original audio"]
        try pressInSettings("Original audio", until: choices, in: app)
        assertStaysOpen(choices, in: app)
        choices.buttons["Cancel"].tap()
        XCTAssertTrue(choices.waitForNonExistence(timeout: Self.patience), "Cancel left the choices open:\n\(app.debugDescription)")
        XCTAssertTrue(settings.exists, "Settings closed with the choices:\n\(app.debugDescription)")
    }

    /// Settings, Views: a menu opens from the middle of its row, which a short name doesn't reach.
    func testAViewsMenuOpensFromTheMiddleOfItsRow() throws {
        let app = try launch(sendingBookAt: nil, settingsAt: .library)
        openSettings(in: app)
        try pressInSettings("Views", until: app.navigationBars["Views"], in: app)
        let moveDown = app.buttons["Move Down"]
        tap(button(beginning: "Folders, built in, always, 1 of 6", in: app), until: moveDown, in: app, what: "the row of Folders")
        tap(moveDown, until: button(beginning: "Folders, built in, always, 2 of 6", in: app), in: app, what: "Move Down")
    }

    /// The Library: the places of "Search in", and Export… for the books checked in Edit Mode, whose checks stay.
    func testSearchInAndTheExportOfCheckedBooksOpen() throws {
        let app = try launchIntoTheReader()
        let library = app.navigationBars["Library"]
        tap(app.navigationBars.buttons.element(boundBy: 0), until: library, in: app, what: "Back")

        let search = app.navigationBars["Search Library"]
        tap(app.buttons["Search Library"], until: search, in: app, what: "Search Library")
        let places = app.navigationBars["Search in"]
        tap(app.buttons["Search in"], until: places, in: app, what: "Search in")
        assertStaysOpen(places, in: app)
        places.buttons["Cancel"].tap()
        XCTAssertTrue(places.waitForNonExistence(timeout: Self.patience), "Cancel left the places open:\n\(app.debugDescription)")
        tap(search.buttons.element(boundBy: 0), until: library, in: app, what: "Back")

        let select = app.buttons["Select all 1 book"]
        let deselect = app.buttons["Deselect all books"]
        tap(app.buttons["Enter edit mode"], until: select, in: app, what: "Enter edit mode")
        tap(select, until: deselect, in: app, what: "Select all")
        let export = app.buttons["Export…"]
        tap(button(beginning: "Book Actions", in: app), until: export, in: app, what: "Book Actions")
        let sheet = app.navigationBars["Export \(Self.bookTitle)"]
        tap(export, until: sheet, in: app, what: "Export")
        assertStaysOpen(sheet, in: app)
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Cancel left Export open:\n\(app.debugDescription)")
        XCTAssertTrue(deselect.exists, "The book is no longer checked:\n\(app.debugDescription)")
    }

    /// The text area has keyboard focus. A press here asks before
    /// discarding, and declining must leave all the typed text intact.
    func testEscapeKeepsTypedTextUntilDiscardIsConfirmed() throws {
        try requireSound("Typing into New from Text")
        #if targetEnvironment(simulator)
        let folder = try noteFolder()
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_SHEET_ESCAPES": folder.path])
        #else
        let app = try launch(sendingTheBook: false)
        #endif
        openNewFromText(in: app)
        let text = app.textViews[Self.newBookTextArea]
        try type("The typesetter circled the missing comma.", intoFieldLabeled: Self.newBookTextArea, isTextArea: true, in: app)
        let before = try XCTUnwrap(text.value as? String)
        XCTAssertFalse(before.isEmpty)
        try pressHardwareEscape()
        let discard = app.alerts["Discard your changes?"]
        XCTAssertTrue(discard.appears(within: Self.patience), "Escape did not ask about the draft:\n\(app.debugDescription)")
        // The next press is the alert's. UIKit can cancel it or wait for
        // an explicit answer. Neither can invoke the sheet a second time.
        try waitUntilStill(app)
        try pressHardwareEscape()
        try waitUntilStill(app)
        #if targetEnvironment(simulator)
        let actions = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(actions.count, 1, "Escape reached the draft behind its discard question")
        #endif
        if discard.exists { discard.buttons["Cancel"].tap() }
        XCTAssertTrue(discard.waitForNonExistence(timeout: Self.patience))
        XCTAssertEqual(text.value as? String, before)
        // Cancel asks the same question (Q30), and only Discard gives the text up.
        app.navigationBars["New Book from Text"].buttons["Cancel"].tap()
        XCTAssertTrue(discard.appears(within: Self.patience), "Cancel did not ask about the draft:\n\(app.debugDescription)")
        discard.buttons["Discard"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: Self.patience))
    }

    /// Each address field takes focus on arrival. Escape should cancel
    /// the sheet and return to the Library without starting a transfer.
    func testEscapeCancelsTheTwoAddressSheets() throws {
        try requireSound("Sending Escape to an address field")
        let app = try launchWithTheStandInFeed()
        let forms = [("Add Feed", StandInFeed.addressLabel, "Subscribe"), ("Add from URL", "Web address", "Add")]
        for (title, field, confirm) in forms {
            let row = app.buttons[title + "…"]
            tap(app.buttons["Add to Library"], until: row, in: app, what: "Add to Library")
            let sheet = app.navigationBars[title]
            tap(row, until: sheet, in: app, what: title)
            assertStaysOpen(sheet, in: app)
            // A disabled confirmation could hide an incorrect key binding.
            try type(StandInFeed.address, intoFieldLabeled: field, in: app)
            XCTAssertEqual(app.textFields[field].value as? String, StandInFeed.address)
            XCTAssertTrue(app.buttons[confirm].isEnabled, "\(confirm) was never available")
            try pressHardwareEscape()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Escape left \(title) open")
            XCTAssertTrue(app.navigationBars["Library"].appears(within: Self.patience))
        }
        XCTAssertFalse(button(beginning: StandInFeed.title, in: app).exists)
    }

    /// Both ways into Paste open the ordinary sheet. Cancel returns to the
    /// same button without a transfer. The clipboard belongs to this launch.
    func testPasteWebAddressFromAddToLibraryAndTheKeyboard() throws {
        try requireSound("Command-V and the Web address field")
        let address = "news.example/daily"
        let app = try launch(sendingBookAt: nil, environment: [
            "TEXTMOUTH_UI_WEB_CLIPBOARD": address, "TEXTMOUTH_UI_KEYBOARD": "1",
        ])
        let add = app.buttons["Add to Library"]
        XCTAssertTrue(add.becomesHittable(within: Self.patience))
        pressFirstCommandKey(in: app)
        let sheet = app.navigationBars["Add from URL"]
        /// Read what the listener can review, then leave without adding it.
        func checkAndCancel() {
            XCTAssertTrue(sheet.appears(within: Self.patience), "Paste left the Library unchanged:\n\(app.debugDescription)")
            let field = app.textFields["Web address"]
            XCTAssertTrue(field.appears(within: Self.patience))
            XCTAssertEqual(field.value as? String, "https://" + address)
            XCTAssertTrue(app.buttons["Add"].isEnabled)
            closeSheet(titled: "Add from URL", with: "Cancel", in: app)
            XCTAssertTrue(add.becomesHittable(within: Self.patience))
        }
        add.press(forDuration: 1.5)
        tap(app.buttons["Paste Web Address"], until: sheet, in: app, what: "Paste Web Address")
        checkAndCancel()
        try waitUntilStill(app)
        app.typeKey("v", modifierFlags: .command)
        checkAndCancel()
    }

    /// Only a book with a saved address offers Reload from Web. Add a page
    /// from the in-process server, then check both menus on that same book.
    func testWebPageOffersReloadInTheLibraryAndReader() throws {
        try requireSound("Typing a web page address")
        let app = try launchWithTheStandInFeed(episodeSeconds: 1)
        let choice = app.buttons["Add from URL…"]
        tap(app.buttons["Add to Library"], until: choice, in: app, what: "Add to Library")
        tap(choice, until: app.navigationBars["Add from URL"], in: app, what: "Add from URL")
        try type("https://feeds.textmouth.test/hours.html", intoFieldLabeled: "Web address", in: app)
        let row = button(beginning: "Depot hours", in: app)
        app.buttons["Add"].tap()
        guard row.appears(within: Self.patience) else {
            return XCTFail("The page was never listed:\n\(app.debugDescription)")
        }

        let reload = app.buttons["Reload from Web"]
        row.press(forDuration: 1.5)
        XCTAssertTrue(reload.waitForExistence(timeout: Self.patience), "No Library reload:\n\(app.debugDescription)")
        tapBesideMenu(in: app)
        XCTAssertTrue(reload.waitForNonExistence(timeout: Self.patience))

        tap(row, until: app.buttons["Book Actions"], in: app, what: "Depot hours")
        waitForTheReader(in: app)
        openBookActions(until: reload, in: app)
        XCTAssertTrue(reload.isEnabled, "The reader cannot reload its page:\n\(app.debugDescription)")
        tapBesideMenu(in: app)
        XCTAssertTrue(reload.waitForNonExistence(timeout: Self.patience))
        tap(app.navigationBars.buttons.element(boundBy: 0), until: row, in: app, what: "Back")
    }

    /// A full-screen editor still owns its draft when a choice closes.
    /// Declining the discard question must keep the new value and the editor.
    func testEscapeAsksBeforeDiscardingANewView() throws {
        try requireSound("Sending Escape to New View")
        let app = try launch(sendingBookAt: nil, settingsAt: .library)
        openSettings(in: app)
        let add = app.buttons["New View…"]
        try pressInSettings("Views", until: add, in: app)
        let editor = app.navigationBars["New View"]
        tap(add, until: editor, in: app, what: "New View")
        let match = app.buttons["Match"]
        let choices = app.navigationBars["Match"]
        tap(match, until: choices, in: app, what: "Match")
        let any = app.buttons["Any Condition"]
        XCTAssertTrue(any.appears(within: Self.patience))
        any.tap()
        XCTAssertTrue(choices.waitForNonExistence(timeout: Self.patience))
        try waitUntilStill(app)
        XCTAssertEqual(match.value as? String, "Any Condition")
        try pressHardwareEscape()
        let question = app.alerts["Discard your changes?"]
        XCTAssertTrue(question.appears(within: Self.patience), "Escape did not ask about the view:\n\(app.debugDescription)")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience))
        XCTAssertTrue(editor.exists)
        XCTAssertEqual(match.value as? String, "Any Condition")
    }

    /// A key on a nested list must leave the parent in place. The next
    /// Escape belongs to the parent after the list has finished closing.
    func testEscapeClosesOnlyTheFrontSheet() throws {
        try requireSound("Sending Escape to a choice list")
        let app = try appToRead(on: .reader)
        _ = try openReaderSheet("Headings", titled: "Headings", waitingFor: "Back to Book", in: app)
        let button = app.buttons["Heading info display mode"]
        let previous = button.value as? String
        let choices = app.navigationBars["Display"]
        tap(button, until: choices, in: app, what: "the heading display choices")
        try waitUntilStill(app)
        try pressHardwareEscape()
        XCTAssertTrue(choices.waitForNonExistence(timeout: Self.patience), "Escape left Display open")
        let headings = app.navigationBars["Headings"]
        XCTAssertTrue(headings.appears(within: Self.patience), "Escape closed Headings as well")
        XCTAssertEqual(button.value as? String, previous, "Escape made a choice")
        try waitUntilStill(app)
        try pressHardwareEscape()
        XCTAssertTrue(headings.waitForNonExistence(timeout: Self.patience), "Escape left Headings open")
        handBack(app, on: .reader)
    }

    /// A web link in a book asks before it opens the browser, and that
    /// question's Cancel holds Return. Escape has to cancel as well, which
    /// on the Mac it did not (B183). Neither key may open the link.
    func testEscapeAndReturnCancelTheQuestionBeforeAWebLink() throws {
        try requireSound("Sending keys to a web link's question")
        typealias Sample = FormattedTextLinksVoiceOverUITests
        let book = try writeFileToSend(named: "\(Sample.linksTitle).md", data: Data(Sample.linksText.utf8))
        let notes = try noteFolder()
        var read = Set<URL>()
        let app = try launchIntoTheReader(sendingBookAt: book, environment: ["TEXTMOUTH_UI_KEYS": notes.path])
        try press(try showTextAsButton(in: app), expecting: "Formatted text", in: app)
        let link = app.webViews.firstMatch.links[Sample.linkWords]
        let question = app.alerts[Sample.linkQuestion]
        let keys: [(UIKeyboardHIDUsage, String)] = [(.keyboardReturnOrEnter, "Return"), (.keyboardEscape, "Escape")]
        for (key, name) in keys {
            tap(link, until: question, in: app, what: "the web link")
            try waitUntilStill(app)
            XCTAssertTrue(question.buttons[Sample.cancelTitle].isHittable, "No Cancel before \(name)")
            XCTAssertTrue(question.buttons["Open"].isHittable, "No Open before \(name)")
            try pressHardwareKey(key, called: name)
            let closed = question.waitForNonExistence(timeout: Self.patience)
            #if targetEnvironment(simulator)
            // A successful send tells us only that XCTest took the event.
            // Log what arrived even on failure, and count the actual Cancel
            // actions. Dismissal alone could also mean Open failed to launch.
            let met = try newNotes(in: notes, since: &read)
            print("Web link question, \(name) met \(met)")
            XCTAssertEqual(met.filter { $0 == "web link Cancel" }.count, 1,
                           "\(name) did not press Cancel exactly once. The app noted \(met):\n\(app.debugDescription)")
            #endif
            XCTAssertTrue(closed, "\(name) left the question up:\n\(app.debugDescription)")
            // A browser needs a moment to come in front of TextMouth.
            XCTAssertFalse(app.wait(for: .runningBackground, timeout: 3), "\(name) opened the link")
            XCTAssertFalse(question.exists, "\(name) asked again")
        }
    }

    /// A long press opens a heading's menu without following the heading.
    /// Leave the menu before checking the sheet so a hidden title cannot
    /// look like a dismissal.
    func testEscapeDoesNotCloseHeadingsBehindItsContextMenu() throws {
        try requireSound("Sending Escape to a heading's menu")
        let app = try appToRead(on: .reader)
        let rows = try openReaderSheet("Headings", titled: "Headings", waitingFor: "Back to Book", in: app)
        let display = try XCTUnwrap(rows.firstIndex { $0.label == "Heading info display mode" })
        let row = try XCTUnwrap(rows.dropFirst(display + 1).first { $0.type == .button })
        let heading = app.buttons[row.label].firstMatch
        heading.press(forDuration: 1.5)
        let skip = app.buttons["Skip Section"]
        XCTAssertTrue(skip.appears(within: Self.patience), "No menu for \(row.label):\n\(app.debugDescription)")
        try waitUntilStill(app)
        try pressHardwareEscape()
        try waitUntilStill(app)
        if skip.exists { tapBesideMenu(in: app) }
        XCTAssertTrue(skip.waitForNonExistence(timeout: Self.patience))
        let bar = app.navigationBars["Headings"]
        XCTAssertTrue(bar.appears(within: Self.patience), "Escape also closed the sheet")
        XCTAssertTrue(heading.exists, "Escape changed the selected heading")
        try waitUntilStill(app)
        try pressHardwareEscape()
        XCTAssertTrue(bar.waitForNonExistence(timeout: Self.patience), "Escape stopped working after the menu closed")
        handBack(app, on: .reader)
    }

    /// Sounds used to depend on a separate SwiftUI key handler. Escape
    /// must do what Done does without a tap to change the keyboard focus.
    func testEscapeClosesSoundsAndLeavesSettingsOpen() throws {
        try requireSound("Sending Escape to Sounds")
        let app = try launch(sendingBookAt: nil, settingsAt: .reading)
        openSettings(in: app)
        let sheet = app.navigationBars["Sounds"]
        try pressInSettings("Sounds", until: sheet, in: app)
        assertStaysOpen(sheet, in: app)
        XCTAssertTrue(sheet.buttons["Done"].exists)
        try pressHardwareEscape()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Escape left Sounds open:\n\(app.debugDescription)")
        XCTAssertTrue(app.navigationBars["Settings"].appears(within: Self.patience), "Escape also left Settings")
    }

    /// Two sheets that name keys of the screen under them take those keys
    /// themselves, since no key reaches a covered screen (B200). The help of
    /// an empty Bookmarks list names Command-B, which adds a bookmark there.
    /// Add to Library names its keys in hints, which no test can read here,
    /// and Shift-Command-T opens New Book from Text there.
    func testASheetTakesTheKeysItNames() throws {
        try requireSound("Sending two sheets' keyboard shortcuts")
        let app = try launchIntoTheReader(environment: ShortcutKeyNamesUITests.keyboard)
        pressFirstCommandKey(in: app)
        let elements = try openReaderSheet("Bookmarks", titled: "Bookmarks", waitingFor: "Done", in: app)
        XCTAssertTrue(
            elements.contains { $0.label.contains("Command + B adds a bookmark at the current position.") },
            "The empty list names no key: \(Self.describe(elements))"
        )
        keepScreenshot(of: app, named: "Empty Bookmarks list with its key")
        try waitUntilStill(app)
        app.typeKey("b", modifierFlags: .command)
        XCTAssertTrue(
            button(beginning: "Bookmark 1", in: app).appears(within: Self.patience), "Command-B added no bookmark:\n\(app.debugDescription)"
        )
        let bookmarks = app.navigationBars["Bookmarks"]
        bookmarks.buttons["Done"].tap()
        XCTAssertTrue(bookmarks.waitForNonExistence(timeout: Self.patience), "Done left Bookmarks open:\n\(app.debugDescription)")

        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        tap(app.buttons["Add to Library"], until: app.buttons["New from Text…"], in: app, what: "Add to Library")
        try waitUntilStill(app)
        app.typeKey("t", modifierFlags: [.command, .shift])
        assertStaysOpen(app.navigationBars["New Book from Text"], in: app)
    }

    /// A sheet over the reader takes the keys the Mac's sheets take, and no
    /// other (FU89). Play and the skips do nothing there. Command-B adds a
    /// bookmark, a sheet's own key closes it, another sheet's opens that one
    /// in its place, and Command-L closes it and goes to the Library. Escape
    /// still closes a sheet that another sheet's key opened, and one that a
    /// Command key was used in.
    func testASheetOverTheReaderTakesTheMacsKeys() throws {
        try requireSound("Sending the reader's keyboard shortcuts")
        let app = try launchIntoTheReader()
        let play = app.buttons["Play"]
        let timer = app.navigationBars["Sleep Timer"]
        let headings = app.navigationBars["Headings"]
        let bookmarks = app.navigationBars["Bookmarks"]
        /// Presses `key` with `modifiers` once the screen is still: a screen that comes or goes takes no key.
        func press(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags) throws {
            try waitUntilStill(app)
            app.typeKey(key, modifierFlags: modifiers)
        }

        // One at a time: two presses of Play would hide each other.
        for (key, name) in [(UIKeyboardHIDUsage.keyboardSpacebar, "Space"), (.keyboardK, "K"), (.keyboardL, "L")] {
            try press("t", [.command, .shift])
            assertStaysOpen(timer, in: app)
            try pressHardwareKey(key, called: name)
            try press("t", [.command, .shift])
            XCTAssertTrue(timer.waitForNonExistence(timeout: Self.patience), "Its own key left the Sleep Timer open after \(name)")
            XCTAssertTrue(play.appears(within: Self.patience), "\(name) played the book behind the sheet:\n\(app.debugDescription)")
        }

        try press("t", [.command, .shift])
        assertStaysOpen(timer, in: app)
        try press("b", .command)
        try press("h", [.command, .shift])
        assertStaysOpen(headings, in: app)
        XCTAssertFalse(timer.exists, "Headings opened beside the Sleep Timer")
        try press("b", [.command, .shift])
        assertStaysOpen(bookmarks, in: app)
        XCTAssertTrue(
            button(beginning: "Bookmark 1", in: app).appears(within: Self.patience),
            "Command-B in the Sleep Timer added no bookmark:\n\(app.debugDescription)"
        )
        try waitUntilStill(app)
        try pressHardwareEscape()
        XCTAssertTrue(bookmarks.waitForNonExistence(timeout: Self.patience), "Escape left Bookmarks open:\n\(app.debugDescription)")
        XCTAssertTrue(play.appears(within: Self.patience), "Closing Bookmarks left the reader")

        try press("t", [.command, .shift])
        assertStaysOpen(timer, in: app)
        try press("b", .command)
        try waitUntilStill(app)
        try pressHardwareEscape()
        XCTAssertTrue(timer.waitForNonExistence(timeout: Self.patience), "Escape after Command-B left the Sleep Timer open")
        XCTAssertTrue(play.appears(within: Self.patience), "Closing the Sleep Timer left the reader")

        try press("t", [.command, .shift])
        assertStaysOpen(timer, in: app)
        try press("l", .command)
        XCTAssertTrue(app.navigationBars["Library"].appears(within: Self.patience), "Command-L did nothing:\n\(app.debugDescription)")
        XCTAssertFalse(timer.exists, "The Sleep Timer stayed over the Library")
    }

    /// Command-Left Bracket is Go Back in the reader, as on the Mac (FR122).
    /// It undoes the last jump, does nothing behind a sheet, and is in the
    /// reader's list of shortcuts. The Headings button says where the book is.
    func testCommandLeftBracketGoesBackInTheReader() throws {
        try requireSound("Sending the reader's keyboard shortcuts")
        let book = try writeFileToSend(named: "Three Ferries.md", data: Data(PhoneHeadingsVoiceOverUITests.text.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        let timer = app.navigationBars["Sleep Timer"]
        /// Presses `key` with `modifiers` once the screen is still: a screen that comes or goes takes no key.
        func press(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags) throws {
            try waitUntilStill(app)
            app.typeKey(key, modifierFlags: modifiers)
        }
        /// Fails unless the book comes to be at the heading `name`.
        func assertPlace(_ name: String, _ when: String, line: UInt = #line) {
            let there = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value BEGINSWITH %@", name), object: app.buttons["Headings"]
            )
            XCTAssertEqual(
                XCTWaiter().wait(for: [there], timeout: Self.patience), .completed,
                "The book is not at \(name) \(when):\n\(app.debugDescription)", line: line
            )
        }

        assertPlace("Pier", "at first")
        _ = try openReaderSheet("Headings", titled: "Headings", waitingFor: "Back to Book", in: app)
        button(beginning: "Quay", in: app).tap()
        XCTAssertTrue(app.navigationBars["Headings"].waitForNonExistence(timeout: Self.patience), "The heading left its list open")
        assertPlace("Quay", "after the jump")

        try press("t", [.command, .shift])
        assertStaysOpen(timer, in: app)
        try press("[", .command)
        try press("t", [.command, .shift])
        XCTAssertTrue(timer.waitForNonExistence(timeout: Self.patience), "Its own key left the Sleep Timer open")
        assertPlace("Quay", "after Go Back's key behind a sheet")

        try press("[", .command)
        assertPlace("Pier", "after Go Back's key")

        try press("/", .command)
        assertStaysOpen(app.navigationBars["Shortcuts"], in: app)
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Go Back' AND label CONTAINS 'Command + Left Bracket'")).firstMatch
        XCTAssertTrue(
            Self.repeatUntil(row.exists, atMost: 5) { app.swipeUp() }, "The reader's list has no Go Back:\n\(app.debugDescription)"
        )
        keepScreenshot(of: app, named: "Go Back in the reader's shortcuts")
    }

    /// Command-Comma opens Settings from the Library, and does nothing behind
    /// a sheet, whose list of shortcuts names it. Command-Period stops a search
    /// of Search Library with no field in use, and does nothing behind the
    /// sheet of places (FR123, B332).
    func testCommandCommaOpensSettingsAndCommandPeriodStopsASearch() throws {
        let (app, notes) = try launchForSearchKey()
        var read = Set<URL>()
        let library = app.navigationBars["Library"], settings = app.navigationBars["Settings"]
        let shortcuts = app.navigationBars["Shortcuts"]
        /// Presses `key` with Command once the screen is still, since a screen that comes or goes takes no key, and returns
        /// what the app noted of the keys.
        @discardableResult
        func press(_ key: String) throws -> [String] {
            try waitUntilStill(app)
            typeCommandKey(key, in: app)
            let met = try newNotes(in: notes, since: &read)
            print("FR123 Command-\(key) met \(met)")
            XCTAssertEqual(app.state, .runningForeground, "Command-\(key) left TextMouth. The app noted \(met)")
            return met
        }
        try press("/")
        assertStaysOpen(shortcuts, in: app)
        for (name, key) in [
            ("Settings", "Comma"), ("Paste Web Address", "V"), ("Search Library: Stop", "Period"), ("Edit Details: Save", "Return"),
        ] {
            let row = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", name, "Command + \(key)")).firstMatch
            XCTAssertTrue(row.exists, "The Library's list has no \(name):\n\(app.debugDescription)")
        }
        try press(",")
        assertStaysOpen(shortcuts, in: app)
        // A background app still has a Shortcuts bar, but Close has no hit point.
        XCTAssertEqual(app.state, .runningForeground, "Command-Comma left TextMouth with Shortcuts open")
        let close = shortcuts.buttons["Close"]
        XCTAssertTrue(close.isHittable, "Close cannot be pressed:\n\(app.debugDescription)")
        close.tap()
        XCTAssertTrue(shortcuts.waitForNonExistence(timeout: Self.patience), "Close left the list open:\n\(app.debugDescription)")
        XCTAssertTrue(library.exists, "Command-Comma opened Settings behind a sheet:\n\(app.debugDescription)")

        try press(",")
        assertStaysOpen(settings, in: app)
        keepScreenshot(of: app, named: "Settings by its key")
        settings.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(library.appears(within: Self.patience), "Back didn't leave Settings:\n\(app.debugDescription)")

        let stop = try startHeldSearch(in: app)
        let places = app.navigationBars["Search in"]
        tap(app.buttons["Search in"], until: places, in: app, what: "Search in")
        try press(".")
        assertStaysOpen(places, in: app)
        places.buttons["Cancel"].tap()
        XCTAssertTrue(places.waitForNonExistence(timeout: Self.patience), "Cancel left the places open")
        XCTAssertTrue(stop.exists && stop.isEnabled, "Command-Period stopped the search behind a sheet:\n\(app.debugDescription)")

        // Return ends the typing, if the sheet gave the field its keyboard back. With no field in use iOS finds a command
        // another way (B332).
        try pressHardwareKey(.keyboardReturnOrEnter, called: "Return")
        let met = try press(".")
        #if targetEnvironment(simulator)
        XCTAssertTrue(met.contains { $0.hasPrefix("Command + Y:") && $0.contains("typing false") }, "The field kept the keyboard: \(met)")
        #endif
        assertSearchStopped(in: app)
    }

    /// Stop straight from the field, without opening a sheet or moving
    /// the keyboard away and back first (FR123).
    func testCommandPeriodStopsASearchWhileTyping() throws {
        let (app, notes) = try launchForSearchKey()
        _ = try startHeldSearch(in: app)
        try waitUntilStill(app)
        typeCommandKey(".", in: app)
        #if targetEnvironment(simulator)
        // UIKit can dispatch Period as a menu action. The warm-up key
        // immediately before it records which screen has the keyboard.
        var read = Set<URL>()
        let met = try newNotes(in: notes, since: &read)
        XCTAssertTrue(met.contains { $0.hasPrefix("Command + Y:") && $0.contains("typing true") },
                      "The search field didn't have the keyboard: \(met)")
        #endif
        assertSearchStopped(in: app)
    }

    /// Some keys do nothing unless the app's menu has a command for them, and nothing tells of it: Command-Comma (FR123)
    /// and Command-Period (B332) did nothing until it had one. So every other key with Command or Control that a screen
    /// of the iPhone has by default is pressed here once, and the app must hear of it, under its own name. The Library's
    /// list of shortcuts is in front, where none of them does anything.
    func testEveryDefaultKeyReachesTheApp() throws {
        /// The key whose label is `name`: a letter or a digit, whose usages run from A to Z and on from 1 to 9, or a named one.
        func key(_ name: String) -> UIKeyboardHIDUsage? {
            let named: [String: UIKeyboardHIDUsage] = [
                "Left Arrow": .keyboardLeftArrow, "Right Arrow": .keyboardRightArrow, "Up Arrow": .keyboardUpArrow,
                "Down Arrow": .keyboardDownArrow, "Delete": .keyboardDeleteOrBackspace, "Tab": .keyboardTab, "Minus": .keyboardHyphen,
                "Plus": .keyboardEqualSign, "Left Bracket": .keyboardOpenBracket, "Right Bracket": .keyboardCloseBracket,
            ]
            let places = "ABCDEFGHIJKLMNOPQRSTUVWXYZ123456789".map(String.init)
            return named[name] ?? places.firstIndex(of: name).flatMap {
                UIKeyboardHIDUsage(rawValue: UIKeyboardHIDUsage.keyboardA.rawValue + $0)
            }
        }
        /// A chord's modifiers, their names as the app orders them, its letters and digits, and its other keys.
        let chords: [(XCUIElement.KeyModifierFlags, String, String, [String])] = [
            (.command, "Command", "ABCEFIKLOPRSVXZ123456789",
             ["Left Arrow", "Right Arrow", "Up Arrow", "Down Arrow", "Delete", "Minus", "Left Bracket", "Right Bracket"]),
            ([.command, .shift], "Shift + Command", "BEFHIMNOPRTZ", ["Up Arrow", "Down Arrow", "Plus"]),
            ([.command, .option], "Option + Command", "BFGNRSZ", ["Up Arrow", "Down Arrow"]),
            ([.command, .option, .shift], "Option + Shift + Command", "B", []),
            (.control, "Control", "C", ["Tab"]),
            ([.control, .shift], "Control + Shift", "", ["Tab"]),
        ]
        let notes = try noteFolder()
        let app = try launchIntoTheReader(environment: ["TEXTMOUTH_UI_KEYS": notes.path])
        let library = app.navigationBars["Library"], shortcuts = app.navigationBars["Shortcuts"]
        tap(app.navigationBars.buttons.element(boundBy: 0), until: library, in: app, what: "Back")
        try waitUntilStill(app)
        // It also sends the launch's first Command key.
        typeCommandKey("/", in: app)
        assertStaysOpen(shortcuts, in: app)
        try waitUntilStill(app)

        var read = Set<URL>()
        _ = try newNotes(in: notes, since: &read)
        var unheard: [String] = []
        /// Presses the key `name`, whose modifiers are held, and notes it when the app doesn't hear of it as `chord`.
        func press(_ name: String, as chord: String) throws {
            try pressHardwareKey(try XCTUnwrap(key(name), name), called: chord)
            // The app can still be about to get the press.
            var met: [String] = []
            let deadline = Date().addingTimeInterval(3)
            repeat {
                met += try newNotes(in: notes, since: &read)
                if met.isEmpty { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
            } while met.isEmpty && Date() < deadline
            if met.contains(where: { $0.hasPrefix("\(chord):") }) { return }
            let isInFront = app.state == .runningForeground
            unheard.append("\(chord), noted: \(met)\(isInFront ? "" : ", and it left the app")")
            // Left in the background, the app would hear of none of the keys after it.
            if !isInFront { app.activate() }
        }
        for (modifiers, names, letters, others) in chords {
            // XCTest takes eleven seconds to hold and release modifiers, so the keys of a group share one hold.
            var failure: Error?
            XCUIElement.perform(withKeyModifiers: modifiers) {
                do {
                    for name in letters.map(String.init) + others { try press(name, as: "\(names) + \(name)") }
                } catch {
                    failure = error
                }
            }
            if let failure { throw failure }
        }
        XCTAssertEqual(unheard, [], "The app never heard of these keys")
        XCTAssertTrue(shortcuts.exists, "A key closed the list:\n\(app.debugDescription)")
    }

    /// Back to the Library with one book and a search that waits for Stop.
    private func launchForSearchKey() throws -> (XCUIApplication, URL) {
        try requireSound("Typing a search")
        let book = try writeFileToSend(named: "Three Ferries.md", data: Data(PhoneHeadingsVoiceOverUITests.text.utf8))
        let notes = try noteFolder()
        let app = try launchIntoTheReader(sendingBookAt: book, environment: [
            "TEXTMOUTH_UI_HELD_SEARCH": "1", "TEXTMOUTH_UI_KEYS": notes.path
        ])
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Library"].appears(within: Self.patience), "Back didn't reach the Library:\n\(app.debugDescription)")
        return (app, notes)
    }

    /// Start typing and wait for the real Stop row, leaving the field active.
    private func startHeldSearch(in app: XCUIApplication) throws -> XCUIElement {
        tap(app.buttons["Search Library"], until: app.navigationBars["Search Library"], in: app, what: "Search Library")
        try type("ferry", intoFieldLabeled: "Search the library", in: app)
        let stop = app.cells.buttons["Stop"]
        XCTAssertTrue(stop.appears(within: Self.patience), "The search did not go on:\n\(app.debugDescription)")
        return stop
    }

    /// The held search must finish as stopped, with its Stop row gone.
    private func assertSearchStopped(in app: XCUIApplication) {
        let stop = app.cells.buttons["Stop"]
        let stopped = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Stopped after 1 of 1 book'")).firstMatch
        XCTAssertTrue(stopped.appears(within: Self.patience), "Command-Period did not stop the search:\n\(app.debugDescription)")
        XCTAssertFalse(stop.exists, "Stop stayed after the search")
        keepScreenshot(of: app, named: "A search stopped by its key")
    }

    /// Command-Return saves Edit Details while a field is being typed in.
    /// While Save is dimmed for want of a title it does nothing (FR123).
    func testCommandReturnSavesEditDetails() throws {
        try requireSound("Typing a title")
        let file = try writeFileToSend(named: "Harbour Notes.txt", data: Data("The ferry leaves the north pier at seven.\n".utf8))
        let notes = try noteFolder()
        var read = Set<URL>()
        let app = try launchIntoTheReader(sendingBookAt: file, environment: ["TEXTMOUTH_UI_KEYS": notes.path])
        /// The title's field, a text view or a text field, edited by hand or not.
        func title() -> XCUIElement {
            let named = NSPredicate(format: "label BEGINSWITH 'Book title'")
            let area = app.textViews.matching(named).firstMatch
            return area.exists ? area : app.textFields.matching(named).firstMatch
        }
        /// Typist sent only Command for typeKey(.return) on iOS 27.2.
        /// Send Return as a hardware usage, as the web link test does.
        /// Even when Save must do nothing, prove that the chord arrived.
        func pressSave() throws {
            try waitUntilStill(app)
            app.typeKey("y", modifierFlags: .command)
            try pressHardwareKey(.keyboardReturnOrEnter, called: "Command-Return", modifiers: .command)
            #if targetEnvironment(simulator)
            let met = try newNotes(in: notes, since: &read)
            print("FR123 Command-Return met \(met)")
            XCTAssertTrue(met.contains { $0.hasPrefix("Command + Return:") },
                          "No Command-Return reached TextMouth. The app noted \(met):\n\(app.debugDescription)")
            #endif
        }

        try openBookSettings(in: app)
        let editor = try openEditDetails(in: app)
        let field = title(), save = editor.buttons["Save"]
        // Save is dimmed once the title is empty.
        try emptyText(of: field, named: "book's title", until: !save.isEnabled, in: app)
        try pressSave()
        assertStaysOpen(editor, in: app)
        try type("Pier Notes", into: field, named: "book's title", in: app)
        try waitForValue("Pier Notes", of: field, in: app)
        XCTAssertTrue(save.isEnabled, "Save stayed dimmed with a title:\n\(app.debugDescription)")
        try pressSave()
        XCTAssertTrue(editor.waitForNonExistence(timeout: Self.patience), "Command-Return left Edit Details open:\n\(app.debugDescription)")

        // Book Settings stands as it was, and names the book anew.
        XCTAssertTrue(app.navigationBars["Book Settings"].exists, "Command-Return closed Book Settings too:\n\(app.debugDescription)")
        XCTAssertTrue(fact("Title, Pier Notes", in: app).appears(within: Self.patience), "The title wasn't saved:\n\(app.debugDescription)")
        keepScreenshot(of: app, named: "A title saved by its key")
    }

    /// Command-B asks before it removes a bookmark with a note, in a sheet as
    /// in the reader, and Cancel keeps it (FU89).
    func testCommandBInASheetAsksBeforeRemovingANote() throws {
        try requireSound("Typing a bookmark's note")
        let app = try launchIntoTheReader()
        pressFirstCommandKey(in: app)
        _ = try openReaderSheet("Bookmarks", titled: "Bookmarks", waitingFor: "Done", in: app)
        tap(app.navigationBars["Bookmarks"].buttons["Add Bookmark"], until: app.textFields["Bookmark note"], in: app, what: "Add Bookmark")
        try type("Ask Tomasz", into: app.textFields["Bookmark note"], named: "note", in: app)
        app.buttons["Add"].tap()
        let row = button(beginning: "Bookmark 1", in: app)
        XCTAssertTrue(row.appears(within: Self.patience), "No bookmark was added:\n\(app.debugDescription)")

        try waitUntilStill(app)
        app.typeKey("b", modifierFlags: .command)
        let question = app.alerts["Remove Bookmark 1?"]
        XCTAssertTrue(question.appears(within: Self.patience), "Command-B asked nothing:\n\(app.debugDescription)")
        keepScreenshot(of: app, named: "Removing a bookmark with a note by its key")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience))
        XCTAssertTrue(row.exists, "Cancel removed the bookmark")
    }

    /// Open the same timer without the shortcut's Shift and Command, to
    /// separate a keyboard problem from one in the sheet's own controls.
    func testEscapeClosesSleepTimerOpenedFromBookActions() throws {
        try requireSound("Sending Escape to Sleep Timer")
        let app = try appToRead(on: .reader)
        _ = try openReaderSheet("Sleep Timer", titled: "Sleep Timer", waitingFor: "Close", in: app)
        let timer = app.navigationBars["Sleep Timer"]
        assertStaysOpen(timer, in: app)
        try pressHardwareEscape()
        XCTAssertTrue(timer.waitForNonExistence(timeout: Self.patience), "Escape left the timer open")
        XCTAssertTrue(app.buttons["Play"].appears(within: Self.patience))
        handBack(app, on: .reader)
    }

    /// Three different panel buttons have the same key. The reader and its
    /// shortcuts must be ready again after each presentation, including
    /// when Escape has already been pressed once in this launch.
    func testEscapeReturnsToTheReaderFromThreeKeyboardOpenedSheets() throws {
        try requireSound("Sending the reader's keyboard shortcuts")
        #if targetEnvironment(simulator)
        // The runner keeps the app's own log only on failure. Count the
        // handlers as well as checking which screen the listener gets.
        let folder = try noteFolder()
        var previous = Set<URL>()
        let app = try launchIntoTheReader(environment: ["TEXTMOUTH_UI_SHEET_ESCAPES": folder.path])
        #else
        let app = try launchIntoTheReader()
        #endif
        var failures: [String] = []

        /// Wait for both transitions. A sheet that vanished as it opened
        /// would otherwise make a broken shortcut look as if it worked.
        func openAndClose(_ title: String, key: String, button: String) throws {
            try waitUntilStill(app)
            app.typeKey(key, modifierFlags: [.command, .shift])
            let bar = app.navigationBars[title]
            assertStaysOpen(bar, in: app)
            XCTAssertTrue(bar.buttons[button].exists, "Missing \(button) in \(title)")
            try pressHardwareEscape()
            let closed = bar.waitForNonExistence(timeout: Self.patience)
            #if targetEnvironment(simulator)
            // Count before any cleanup. A double answer is a failure even
            // when the intended screen alone appears to have disappeared.
            let routes = try newNotes(in: folder, since: &previous)
            print("FU78 \(title) Escape via \(routes)")
            if routes.count != 1 {
                failures.append("A single Escape ran \(title)'s action \(routes.count) times instead of once")
            }
            #endif
            if !closed {
                // Keep the failure and the tree before tapping. Only the
                // next shortcut benefits from recovering the reader.
                failures.append("Escape left \(title) open:\n\(app.debugDescription)")
                bar.buttons[button].tap()
                XCTAssertTrue(bar.waitForNonExistence(timeout: Self.patience), "Could not leave \(title) after Escape failed")
            }
            XCTAssertTrue(app.buttons["Play"].appears(within: Self.patience), "Leaving \(title) closed the reader")
        }

        try openAndClose("Sleep Timer", key: "t", button: "Close")
        try openAndClose("Headings", key: "h", button: "Back to Book")
        try openAndClose("Bookmarks", key: "b", button: "Done")
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    /// Close, a swipe and Escape all leave the shortcuts. Neither a
    /// missing sheet nor a stale press may block the next Command-slash.
    func testCommandSlashListsTheShortcuts() throws {
        try requireSound("Sending the Library's keyboard shortcuts")
        #if targetEnvironment(simulator)
        let folder = try noteFolder()
        var read = Set<URL>()
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_KEYS": folder.path])
        #else
        let app = try launch(sendingTheBook: false)
        #endif
        XCTAssertTrue(app.navigationBars["Library"].appears(within: Self.patience), "No Library:\n\(app.debugDescription)")
        let list = app.navigationBars["Shortcuts"]

        /// Presses Command-slash and waits for the list. A failure says what
        /// the key met in the app, whether it still counted as held and what
        /// each screen answered. No note at all is a press that XCTest never
        /// got to the app (B168).
        func listTheShortcuts(_ when: String) throws {
            app.typeKey("/", modifierFlags: .command)
            let opened = list.appears(within: Self.patience)
            #if targetEnvironment(simulator)
            let met = try newNotes(in: folder, since: &read)
            #else
            let met = ["only a simulator's app can reach the test's folder"]
            #endif
            print("B168 Command-slash \(when): \(met)")
            XCTAssertTrue(opened, "Command-slash did nothing \(when). The app noted \(met):\n\(app.debugDescription)")
            XCTAssertFalse(met.isEmpty, "The shortcuts opened \(when), but the app noted no key")
        }
        try listTheShortcuts("in the Library")
        assertStaysOpen(list, in: app)
        keepScreenshot(of: app, named: "The Library's shortcuts")
        list.buttons["Close"].tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: Self.patience), "Close left the list open:\n\(app.debugDescription)")
        // Keys are refused while a screen comes or goes, so the second press waits until the list has gone.
        try waitUntilStill(app)
        try listTheShortcuts("after Close")
        try waitUntilStill(app)
        swipeScreenAway(by: list, in: app)
        XCTAssertTrue(list.waitForNonExistence(timeout: Self.patience), "The swipe left the list open")
        try waitUntilStill(app)
        try listTheShortcuts("after a swipe")
        try waitUntilStill(app)
        try pressHardwareEscape()
        XCTAssertTrue(list.waitForNonExistence(timeout: Self.patience), "Escape left the list open:\n\(app.debugDescription)")
    }
}

extension TextMouthUITestCase {
    /// Drag the bar to the foot of the iPhone, as a finger closes a sheet.
    func swipeScreenAway(by bar: XCUIElement, in app: XCUIApplication) {
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)),
            withVelocity: .fast,
            thenHoldForDuration: 0
        )
    }

    /// Fails unless the screen whose title bar is `bar` opens and is still there three seconds later.
    func assertStaysOpen(_ bar: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(bar.appears(within: Self.patience), "The screen never opened:\n\(app.debugDescription)", file: file, line: line)
        XCTAssertFalse(bar.waitForNonExistence(timeout: 3), "The screen closed by itself:\n\(app.debugDescription)", file: file, line: line)
    }
}

/// XCTest's typeKey(.escape) reported a press but sent no key to the app
/// on iOS 27.2 (run 50719219487). Send the keyboard usage itself, as
/// WebDriverAgent does for device buttons. The two selectors are private
/// to the test runner. Neither the app nor a framework it ships uses them.
@objc private protocol KeyboardTestEvent {
    /// Ask XCTest to make a hardware event, independent of text input.
    @objc(deviceEventWithPage:usage:duration:)
    optional func makeTestKey(page: UInt32, usage: UInt32, duration: TimeInterval) -> NSObject

    /// Deliver the event through the same device as the rest of the interface test.
    @objc(performDeviceEvent:error:)
    optional func performTestKey(_ event: NSObject, error: AutoreleasingUnsafeMutablePointer<NSError?>) -> Bool
}

extension TextMouthUITestCase {
    /// A directory specific to this launch counts actions even when a
    /// second invocation would leave the same alert on screen. In another
    /// one the app notes what each key met, and in a third it copies its log.
    /// Only a simulator's app can reach any of them.
    func noteFolder() throws -> URL {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("AppNotes-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// The app's notes in `folder` that are not in `read`, which then has them.
    func newNotes(in folder: URL, since read: inout Set<URL>) throws -> [String] {
        let all = Set(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
        defer { read = all }
        return try all.subtracting(read).map { try String(contentsOf: $0, encoding: .utf8) }
    }

    /// Decline an unavailable or changed test interface before sending
    /// either selector. The type encoding's offset numbers vary by ABI.
    private func keyEventSignature(_ method: Method?) -> String? {
        guard let method, let types = method_getTypeEncoding(method) else { return nil }
        return String(cString: types).filter { !$0.isNumber }
    }

    /// Presses a keyboard's Escape alone, as `pressHardwareKey` does.
    func pressHardwareEscape() throws {
        try pressHardwareKey(.keyboardEscape, called: "Escape")
    }

    /// A single down and up of `key`, on the keyboard's usage page,
    /// 7. `name` is the key's name in a failure. Check both the runner's
    /// answer and the screen.
    func pressHardwareKey(_ key: UIKeyboardHIDUsage, called name: String, modifiers: XCUIElement.KeyModifierFlags = []) throws {
        try requireSound("Sending a keyboard \(name)")
        let type: AnyClass = try XCTUnwrap(NSClassFromString("XCDeviceEvent"))
        let create = #selector(KeyboardTestEvent.makeTestKey(page:usage:duration:))
        let deliver = #selector(KeyboardTestEvent.performTestKey(_:error:))
        let factorySignature = keyEventSignature(class_getClassMethod(type, create))
        let sendSignature = keyEventSignature(class_getInstanceMethod(XCUIDevice.self, deliver))
        guard factorySignature == "@@:IId", sendSignature == "B@:@^@" || sendSignature == "c@:@^@" else {
            XCTFail("XCTest's device key interface changed (\(factorySignature ?? "missing"), \(sendSignature ?? "missing"))")
            return
        }
        let event = try XCTUnwrap((type as AnyObject).makeTestKey?(page: 7, usage: UInt32(key.rawValue), duration: 0.1))
        var reason: NSError?
        var sent: Bool?
        /// Only the key itself belongs inside the modifier hold.
        func send() {
            sent = (XCUIDevice.shared as AnyObject).performTestKey?(event, error: &reason)
        }
        if modifiers.isEmpty { send() }
        else { XCUIElement.perform(withKeyModifiers: modifiers, block: send) }
        XCTAssertEqual(sent, true, "Sending \(name) failed. \(reason?.localizedDescription ?? "No response from XCTest.")")
    }
}
