import XCTest

/// The Library, as XCUITest reads it in the simulator: its words, their order
/// (the spec, under "The Library's top"), and Apple's accessibility audit,
/// empty and with a book. Edit Mode stops at the deletion question.
final class LibraryUITests: TextMouthUITestCase {

    /// The empty Library says what it is and what to do, and its bar at the
    /// bottom comes after it: Settings, then Sort, then Add to Library, the
    /// screen's last element.
    func testTheEmptyLibrarySaysWhatToDo() throws {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: Self.patience), "No Library:\n\(app.debugDescription)")
        let empty = "Your library is empty. Add to Library adds a book."
        XCTAssertTrue(app.staticTexts[empty].waitForExistence(timeout: Self.patience), "No empty note:\n\(app.debugDescription)")
        XCTAssertTrue(app.searchFields.firstMatch.exists, "No search field")

        let elements = try elementsInOrder(of: app)
        assertOrder(["Library", empty, "Settings", "Sort books by…", "Add to Library"], in: elements)
        assertLast("Add to Library", in: elements)
        for label in ["Settings", "Add to Library"] {
            XCTAssertTrue(app.buttons[label].isHittable, "\(label) can't be reached by touch")
        }
        // An empty library has no Library view row and no Continue row.
        XCTAssertFalse(elements.contains { $0.label == "Library view" }, "Library view is shown with nothing to list")
        keepScreenshot(of: app, named: "Library, empty")
    }

    /// The empty Library passes Apple's audit.
    func testTheEmptyLibraryPassesTheAudit() throws {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: Self.patience))
        try audit(app, screen: "empty Library", accepting: Self.systemParts)
    }

    /// The Library's finding on a part iOS draws: the search field. The bar
    /// at the bottom has none to accept: its buttons are UIKit's own (B41),
    /// which the audit never flagged. Settings in words was SwiftUI text on
    /// the bar's glass, whose Dynamic Type (iOS 26 and 27) and contrast
    /// (iOS 27) it failed.
    static let systemParts: [Accepted] = [.searchField]

    /// A book sent to the app is imported and opened; Back leaves it for the
    /// Library, whose row for it begins with its title and author and ends
    /// with its format, under the Mac's "Books (1)".
    func testABookSentIsListedByItsRow() throws {
        let app = try launchIntoTheReader()
        let back = app.navigationBars.buttons.element(boundBy: 0)
        let backLabel = back.label
        back.tap()
        if !app.navigationBars["Library"].waitForExistence(timeout: Self.patience) {
            // What came instead: the order, and the bars by identifier.
            let bars = app.navigationBars.allElementsBoundByIndex.map(\.identifier)
            let order = try elementsInOrder(of: app).map { "\($0.type.rawValue):\($0.label)" }
            XCTFail("Back (\"\(backLabel)\") didn't reach the Library. Bars: \(bars). Order: \(order.joined(separator: " | "))")
            return
        }

        let rowStart = "\(Self.bookTitle), by \(Self.bookAuthor)"
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", rowStart)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No row for the book:\n\(app.debugDescription)")
        XCTAssertTrue(row.label.hasSuffix(", EPUB"), row.label)
        XCTAssertTrue(row.isHittable, "The book's row can't be reached by touch")

        let elements = try elementsInOrder(of: app)
        assertOrder(["Library", "Library view", "Books (1)", "\(rowStart)…", "1 book…", "Settings", "Sort books by…", "Add to Library"], in: elements)
        keepScreenshot(of: app, named: "Library, one book")
        try checkEditMode(in: app, on: row)
    }

    /// Exercise the system's selected trait, the real bars and the destructive
    /// question in the same launch. A tap must never open the reader here.
    private func checkEditMode(in app: XCUIApplication, on row: XCUIElement) throws {
        let enter = app.buttons["Enter edit mode"]
        let done = app.buttons["Exit edit mode"]
        let deselect = app.buttons["Deselect all books"]
        let actions = app.buttons["Book Actions"]
        XCTAssertTrue(enter.isHittable)
        row.press(forDuration: 1.5)
        tap(app.buttons["Select"], until: deselect, in: app, what: "Select on the book")
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(actions.value as? String, "Edit mode, 1 of 1 book selected")
        let order = try elementsInOrder(of: app)
        assertOrder(["Exit edit mode", "Deselect all books", "Sort books by…", "Move 1 book to folder", "Book Actions"], in: order)
        assertLast("Book Actions", in: order)
        tap(row, until: app.buttons["Select all 1 book"], in: app, what: "Deselect the book")
        XCTAssertFalse(row.isSelected)
        tap(row, until: deselect, in: app, what: "Select the book")
        XCTAssertTrue(row.isSelected)
        let add = app.buttons["Add 1 book to the reading list"]
        tap(actions, until: add, in: app, what: "Book Actions")
        let remove = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Remove")).firstMatch
        let question = app.alerts["Remove Book?"]
        tap(remove, until: question, in: app, what: "Remove from Library")
        XCTAssertTrue(question.buttons["Delete Permanently"].exists)
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience))
        XCTAssertTrue(row.isSelected)
        tap(done, until: enter, in: app, what: "Exit edit mode")
        XCTAssertFalse(row.isSelected)
    }

    /// The Library with a book in it passes Apple's audit.
    func testTheLibraryWithABookPassesTheAudit() throws {
        let app = try launchIntoTheReader()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let rowStart = "\(Self.bookTitle), by \(Self.bookAuthor)"
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", rowStart)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No row for the book")
        // Dynamic Type is reported and not failed: the audit flags the
        // summary row, the list's last, as "partially unsupported", and its
        // cause is not known (the row is a plain text style that scales).
        // `LargeTextUITests` audits that row in place at the largest size,
        // and fails on it until the cause is found.
        try audit(app, screen: "Library with a book", informing: .dynamicType, accepting: Self.systemParts)
    }
}
