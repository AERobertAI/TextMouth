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
        try swipeThroughTheList(of: app, towardTheEnd: true) { row.exists && row.isHittable }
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
        let app = try launch(sendingTheBook: false)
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

    /// A hardware keyboard's Command-slash lists the Library's shortcuts, and the list's Close button closes it. Escape
    /// doesn't yet (FU78): it never reached the app while the list showed (run 50678983438). Command-slash works a
    /// second time: the window once missed every key's release, and refused a key it had taken before.
    func testCommandSlashListsTheShortcuts() throws {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.navigationBars["Library"].appears(within: Self.patience), "No Library:\n\(app.debugDescription)")
        app.typeKey("/", modifierFlags: .command)
        let list = app.navigationBars["Shortcuts"]
        assertStaysOpen(list, in: app)
        keepScreenshot(of: app, named: "The Library's shortcuts")
        list.buttons["Close"].tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: Self.patience), "Close left the list open:\n\(app.debugDescription)")
        // Keys are refused while a screen comes or goes, so the second press waits until the list has gone.
        try waitUntilStill(app)
        app.typeKey("/", modifierFlags: .command)
        XCTAssertTrue(list.waitForExistence(timeout: Self.patience), "A second Command-slash did nothing:\n\(app.debugDescription)")
        list.buttons["Close"].tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: Self.patience), "Close left the list open:\n\(app.debugDescription)")
    }
}

extension TextMouthUITestCase {
    /// Fails unless the screen whose title bar is `bar` opens and is still there three seconds later.
    func assertStaysOpen(_ bar: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(bar.appears(within: Self.patience), "The screen never opened:\n\(app.debugDescription)", file: file, line: line)
        XCTAssertFalse(bar.waitForNonExistence(timeout: 3), "The screen closed by itself:\n\(app.debugDescription)", file: file, line: line)
    }
}
