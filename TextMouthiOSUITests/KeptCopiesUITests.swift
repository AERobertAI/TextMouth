import XCTest

/// Kept Copies on the iPhone (B126): the text an edit left behind when its book was read again, listed from Book
/// Settings. Its sheet once closed as it opened, and the one it was listed in with it, since every row of the section
/// presented it.
final class KeptCopiesUITests: TextMouthUITestCase {
    /// The list stays open until Done. Put Back makes the copy the book's text again, and once the last copy is deleted
    /// Book Settings offers none.
    func testACopyIsPutBackAndDeletedFromAListThatStaysOpen() throws {
        try requireSound("Typing the edit")
        holdFirstBookMenu = true
        let (app, copy) = try openKeptCopies()
        let list = app.navigationBars["Kept Copies"]
        assertStaysOpen(list, in: app)
        keepScreenshot(of: app, named: "Kept Copies")

        try choose("Put Back…", of: copy, answering: "Put Back", in: app)
        try deleteEveryCopy(in: app)

        XCTAssertTrue(list.exists, "The list closed with its last copy:\n\(app.debugDescription)")
        list.buttons["Done"].tap()
        let settings = app.navigationBars["Book Settings"]
        XCTAssertTrue(list.disappears(within: Self.patience), "Done left the list open:\n\(app.debugDescription)")
        XCTAssertTrue(settings.appears(within: Self.patience), "Book Settings closed with the list:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Kept Copies"].waitForNonExistence(timeout: Self.patience), "The row stayed without a copy:\n\(app.debugDescription)")
        settings.buttons["Done"].tap()
        XCTAssertTrue(settings.waitForNonExistence(timeout: Self.patience), "Done left Book Settings open:\n\(app.debugDescription)")
        var text = try bookContent(in: app)
        try Self.repeatUntil(text.contains("Revised"), atMost: 20) {
            Thread.sleep(forTimeInterval: 0.5)
            text = try bookContent(in: app)
        }
        XCTAssertTrue(text.contains("Revised"), "The edit was not put back: \(text)")
    }

    /// Chooses `command` in the menu of `copy`, and then `answer` in its question, and waits until it is done: while
    /// the list works, Done is dimmed.
    private func choose(_ command: String, of copy: XCUIElement, answering answer: String, in app: XCUIApplication) throws {
        let question = app.alerts.firstMatch
        tap(copy, until: app.buttons[command], in: app, what: "the copy")
        tap(app.buttons[command], until: question, in: app, what: command)
        question.buttons[answer].tap()
        XCTAssertTrue(question.disappears(within: Self.patience), "\(answer) left the question open:\n\(app.debugDescription)")
        let done = app.navigationBars["Kept Copies"].buttons["Done"]
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == 1 AND enabled == 1"), object: done)
        XCTAssertEqual(
            XCTWaiter().wait(for: [finished], timeout: Self.patience), .completed, "\(answer) never ended:\n\(app.debugDescription)"
        )
    }

    /// Deletes the copies one by one. Put Back has kept the text it replaced, so there may be two.
    private func deleteEveryCopy(in app: XCUIApplication) throws {
        let copies = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Text,"))
        for left in stride(from: copies.count, to: 0, by: -1) {
            try choose("Delete…", of: copies.firstMatch, answering: "Delete", in: app)
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == %d", left - 1), object: copies)
            XCTAssertEqual(
                XCTWaiter().wait(for: [gone], timeout: Self.patience), .completed, "The copy stayed in the list:\n\(app.debugDescription)"
            )
        }
    }
}

extension TextMouthUITestCase {
    /// Opens Kept Copies in Book Settings of a short text book that was edited and then read again in another
    /// encoding, which keeps the edited text. Returns the app and the copy's row. It types, so the caller first asks
    /// whether sound is allowed (`requireSound`).
    func openKeptCopies() throws -> (app: XCUIApplication, copy: XCUIElement) {
        let file = try writeFileToSend(named: "Agenda.txt", data: Data("The meeting begins at ten.\n".utf8))
        let app = try launchIntoTheReader(sendingBookAt: file)
        try saveTextEdit("Revised ", in: app)
        try openBookSettings(in: app)
        let encoding = app.buttons["Text Encoding"]
        let other = "Windows-1252 (Western European)"
        try scrollToTheRun(from: encoding, through: encoding, in: app)
        try waitForValue("UTF-8", of: encoding, in: app)
        try chooseInBookSettings(other, from: encoding, listedUnder: app.navigationBars["Text Encoding"], selected: "UTF-8", in: app)
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.appears(within: Self.patience), "Nothing asked before reading again:\n\(app.debugDescription)")
        question.buttons["Read Again"].tap()
        try waitForValue("\(other), chosen", of: encoding, in: app)
        let copy = button(beginning: "Text,", in: app)
        // The sheet's last row, which comes once there is a copy.
        let row = app.buttons["Kept Copies"]
        try scrollToTheRun(from: row, through: row, in: app)
        tap(row, until: copy, in: app, what: "Kept Copies")
        return (app, copy)
    }
}
