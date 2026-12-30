import XCTest

/// Protect with Password and Change Password in the iPhone reader (FR41).
/// Only a hosted runner that allows keyboard clicks types a password.
extension BookSettingsUITests {
    /// Open the sheet and check both its wording and reading order.
    private func showPasswordSheet(in app: XCUIApplication, changing: Bool = false) throws {
        let name = changing ? "Change Password" : "Protect with Password"
        let command = app.buttons[name + "…"]
        openBookActions(until: command, in: app)
        tap(command, until: app.secureTextFields["protect.new"], in: app, what: name)
        let warning = "TextMouth cannot recover a forgotten password."
        assertOrder([
            warning, Self.bookTitle, "New password", "Repeat new password", "Show password",
            "Remember this password", "Cancel", name
        ], in: try elementsInOrder(of: app))
        XCTAssertFalse(app.secureTextFields["protect.current"].exists, "This reader already has the key")
    }

    /// Turn off Remember before the keyboard covers the switch. Return on
    /// the second field submits the sheet, including a mismatch.
    private func enter(password: String, repeated: String, in app: XCUIApplication) throws {
        let remember = app.switches["Remember this password"]
        try swipeThroughTheList(of: app, towardTheEnd: true) { remember.exists && remember.isHittable }
        press(switch: remember, expecting: false, in: app)
        let first = app.secureTextFields["protect.new"]
        try swipeThroughTheList(of: app, towardTheEnd: false) { first.exists && first.isHittable }
        first.tap()
        try type(password, into: first, named: "new password", in: app)
        let second = app.secureTextFields["protect.repeat"]
        second.tap()
        try type(repeated + "\n", into: second, named: "repeated password", in: app)
    }

    /// Back closes an unplayed reader that has never moved. Opening its
    /// row must now require a password and recover the same passage.
    func testProtectCloseAndReopenWithoutRemembering() throws {
        try requireSound("Typing a new password")
        let app = try launchIntoTheReader()
        let opening = try bookContent(in: app)
        XCTAssertFalse(opening.isEmpty)
        try showPasswordSheet(in: app)
        let password = "pocketful"
        try enter(password: password, repeated: password, in: app)
        XCTAssertTrue(app.staticTexts["protect.warning"].disappears(within: Self.patience))
        XCTAssertTrue(readersOwnButton(in: app).appears(within: Self.patience))
        tap(app.navigationBars.buttons.firstMatch, until: app.navigationBars["Library"], in: app, what: "Back")
        let row = button(beginning: Self.bookTitle, in: app)
        XCTAssertTrue(row.appears(within: Self.patience))
        // The library can be visible before the reader lets go of the
        // key. Wait for the resulting accessibility label as well.
        let locked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Locked"), object: row)
        XCTAssertEqual(XCTWaiter().wait(for: [locked], timeout: Self.patience), .completed, row.label)
        // The same command on the closed book needs its current password.
        row.press(forDuration: 1.5)
        let check = app.secureTextFields["protect.current"]
        tap(app.buttons["Change Password…"], until: check, in: app, what: "Change Password in the Library")
        let wrong = "pocket"
        try type(wrong, into: check, named: "current password", in: app)
        try enter(password: "other", repeated: "other", in: app)
        XCTAssertTrue(app.staticTexts["protect.failure"].appears(within: Self.patience))
        XCTAssertEqual((check.value as? String)?.count, wrong.count)
        // No tap or deletion. Just typing replaces the refused password.
        try type(password, into: check, named: "current password", in: app)
        XCTAssertEqual((check.value as? String)?.count, password.count)
        let close = app.buttons["protect.cancel"]
        try swipeThroughTheList(of: app, towardTheEnd: true) { close.exists && close.isHittable }
        close.tap()
        XCTAssertTrue(check.disappears(within: Self.patience))
        let prompt = app.secureTextFields["Password"]
        tap(row, until: prompt, in: app, what: "the protected book")
        let remember = app.switches["Remember this password"]
        try swipeThroughTheList(of: app, towardTheEnd: true) { remember.exists && remember.isHittable }
        press(switch: remember, expecting: false, in: app)
        try swipeThroughTheList(of: app, towardTheEnd: false) { prompt.exists && prompt.isHittable }
        // The refusal must leave the attempt selected. The next keys
        // replace it without tapping the field or deleting any dots.
        try type(wrong + "\n", into: prompt, named: "book password", in: app)
        XCTAssertTrue(app.staticTexts["unlock.failure"].appears(within: Self.patience))
        XCTAssertEqual((prompt.value as? String)?.count, wrong.count)
        try type(password + "\n", into: prompt, named: "book password", in: app)
        XCTAssertTrue(prompt.disappears(within: Self.patience))
        waitForTheReader(in: app)
        XCTAssertEqual(try bookContent(in: app), opening)

        try showPasswordSheet(in: app, changing: true)
        let cancel = app.buttons["protect.cancel"]
        try swipeThroughTheList(of: app, towardTheEnd: true) { cancel.exists && cancel.isHittable }
        cancel.tap()
        XCTAssertTrue(cancel.disappears(within: Self.patience))
        try openBookSettings(in: app)
        let copy = app.switches["Keep an encrypted copy of this book’s text"]
        try swipeThroughTheList(of: app, towardTheEnd: true) { copy.exists && copy.isHittable }
        press(switch: copy, expecting: false, in: app)
        closeSheet(titled: Self.bookSettings, with: "Done", in: app)
    }

    /// Both fields must change together, without losing their spoken
    /// names. No keyboard clicks or Keychain access are needed.
    func testShowPasswordAppliesToBothFields() throws {
        let app = try launchIntoTheReader()
        try showPasswordSheet(in: app)
        let show = app.switches["Show password"]
        try swipeThroughTheList(of: app, towardTheEnd: true) { show.exists && show.isHittable }
        press(switch: show, expecting: true, in: app)
        for name in ["New password", "Repeat new password"] {
            XCTAssertTrue(app.textFields[name].appears(within: Self.patience))
        }
        press(switch: show, expecting: false, in: app)
        for name in ["New password", "Repeat new password"] {
            XCTAssertTrue(app.secureTextFields[name].appears(within: Self.patience))
        }
        let cancel = app.buttons["protect.cancel"]
        try swipeThroughTheList(of: app, towardTheEnd: true) { cancel.exists && cancel.isHittable }
        cancel.tap()
        XCTAssertTrue(cancel.disappears(within: Self.patience))
    }

    /// Mismatched fields leave the sheet open, and Cancel changes nothing.
    func testMismatchAndCancel() throws {
        try requireSound("Typing different passwords")
        let app = try launchIntoTheReader()
        try showPasswordSheet(in: app)
        try enter(password: "handle", repeated: "hand", in: app)
        XCTAssertTrue(app.staticTexts["The passwords don’t match."].appears(within: Self.patience))
        try pressHardwareEscape()
        XCTAssertTrue(app.buttons["protect.cancel"].disappears(within: Self.patience))
        try showPasswordSheet(in: app)
        app.buttons["protect.cancel"].tap()
        XCTAssertTrue(app.buttons["protect.cancel"].disappears(within: Self.patience))
    }

    /// No fields or keyboard for an audiobook. Close leaves it playable.
    func testAudiobookExplainsTheLimitBeforeAsking() throws {
        let path = try writeSilentWAV(named: "Lecture.wav", seconds: 5)
        let app = try launchIntoTheReader(sendingBookAt: path)
        let command = app.buttons["Protect with Password…"]
        openBookActions(until: command, in: app)
        tap(command, until: app.staticTexts["protect.refusal"], in: app, what: "Protect with Password")
        XCTAssertEqual(app.staticTexts["protect.refusal"].label, "Audiobooks can’t be protected with a password yet.")
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        app.buttons["protect.cancel"].tap()
        XCTAssertTrue(app.staticTexts["protect.refusal"].disappears(within: Self.patience))
    }
}
