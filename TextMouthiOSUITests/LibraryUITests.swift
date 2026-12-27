import XCTest

extension TextMouthUITestCase {
    /// The index recovery sheet's button named `name`, scrolled to where a finger reaches it: the sheet is longer than
    /// the display.
    func recoveryButton(_ name: String, in app: XCUIApplication) throws -> XCUIElement {
        let button = app.buttons[name]
        XCTAssertTrue(button.appears(within: Self.patience), "No \(name) on the sheet:\n\(app.debugDescription)")
        try Self.repeatUntil(button.isHittable, atMost: 6) {
            app.swipeUp()
            try waitUntilStill(app)
        }
        return button
    }
}

/// The Library, as XCUITest reads it in the simulator: its words, their order
/// (the spec, under "The Library's top"), and Apple's accessibility audit,
/// empty, with a book, and with an index that can't be read (B98). Nothing is
/// pressed but a book's row, Back, and the index recovery's choices.
final class LibraryUITests: TextMouthUITestCase {
    /// The row and audit checks read settled screens. Keep motion for cancelling a conversion and for
    /// the book opening as the recovery sheet closes.
    override class var showsAnimations: Bool { false }


    /// The empty Library says what it is and what to do, and its bar at the
    /// bottom comes after it: Settings, then Sort, then Add to Library, the
    /// screen's last element.
    func testTheEmptyLibrarySaysWhatToDo() throws {
        let app = try appToRead(on: .emptyLibrary)
        XCTAssertTrue(app.navigationBars["Library"].appears(within: Self.patience), "No Library:\n\(app.debugDescription)")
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
        handBack(app, on: .emptyLibrary)
    }

    /// The empty Library passes Apple's audit.
    func testTheEmptyLibraryPassesTheAudit() throws {
        let app = try appToRead(on: .emptyLibrary)
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: Self.patience))
        try audit(app, screen: "empty Library", accepting: Self.systemParts)
        handBack(app, on: .emptyLibrary)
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

    /// While a book's audio is converted, the Library says so at its top (B146), in a card of three elements: a heading,
    /// how far the book has come, one element with its progress bar, and Cancel, which the card goes with (FR118).
    func testABookBeingConvertedShowsHowFarItHasCome() throws {
        var environment = Self.withAnimations
        environment["TEXTMOUTH_UI_CONVERSION"] = "Harbor Dramas"
        let app = try launch(sendingBookAt: nil, environment: environment)
        XCTAssertTrue(app.staticTexts["Converting Audio"].appears(within: Self.patience), "No card:\n\(app.debugDescription)")
        let elements = try elementsInOrder(of: app)
        assertOrder(["Library", "Converting Audio", "Progress", "Cancel Audio Conversion", "Settings"], in: elements)
        XCTAssertEqual(elements.filter { $0.label.hasPrefix("Cancel") }.map(\.label), ["Cancel Audio Conversion"])
        XCTAssertEqual(
            elements.filter { $0.label == "Progress" }.map(\.value),
            ["Converting audio: 0 of 12 tracks of “Harbor Dramas”; 0 percent converted"],
            app.debugDescription
        )
        keepScreenshot(of: app, named: "Library, a book being converted")

        app.buttons["Cancel Audio Conversion"].tap()
        XCTAssertTrue(
            app.staticTexts["Converting Audio"].disappears(within: Self.patience),
            "The card stayed after Cancel:\n\(app.debugDescription)"
        )
    }

    // MARK: - An Index That Can't Be Read (B98)

    /// The launch variable that has the library start with an index that can't be read (`PhoneLaunchRequest`).
    static let damagedIndex = ["TEXTMOUTH_UI_DAMAGED_INDEX": "1"]
    /// The recovery sheet's heading.
    static let recoveryTitle = "Library Index Could Not Be Read"

    /// The first element whose label begins with `start`, whatever its kind: the sheet joins a label and its value.
    private func element(beginning start: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    /// The recovery sheet is up as the Library first shows, with its words and choices in order. Try Again, which fails
    /// here, says so on the sheet. The book that another app sent opens once Continue Reading has closed the sheet,
    /// and over it the Library keeps the notice, whose button brings the sheet back. Rebuild Library Index asks, says
    /// what it did, and leaves the Library without the notice and with the book.
    func testAnIndexThatCannotBeReadIsRecovered() throws {
        let environment = Self.damagedIndex.merging(Self.withAnimations) { _, new in new }
        let app = try launch(sendingBookAt: Self.bookPath(), environment: environment)
        let title = app.staticTexts[Self.recoveryTitle]
        XCTAssertTrue(title.waitForExistence(timeout: Self.patience), "No recovery sheet:\n\(app.debugDescription)")
        assertOrder([
            Self.recoveryTitle, "TextMouth could not read its library index…", "Reason…", "Unreadable file…", "Saved copy…",
            "Try Again", "Reads the file again…", "Rebuild Library Index", "Saves the temporary library…",
            "Continue Reading", "Closes these options…",
        ], in: try elementsOfSheet(titled: Self.recoveryTitle, in: app))
        keepScreenshot(of: app, named: "Index recovery, at launch")

        try recoveryButton("Try Again", in: app).tap()
        XCTAssertTrue(
            element(beginning: "Last attempt", in: app).appears(within: Self.patience), "Nothing says Try Again failed:\n\(app.debugDescription)"
        )
        XCTAssertFalse(readersOwnButton(in: app).exists, "The book sent opened under the sheet:\n\(app.debugDescription)")

        try recoveryButton("Continue Reading", in: app).tap()
        XCTAssertTrue(readersOwnButton(in: app).appears(within: Self.patience), "The book sent never opened:\n\(app.debugDescription)")
        let options = app.buttons["Recovery Options..."]
        // The Library and its button are still there while the book slides in; `tap(_:until:)` would take them for the way back.
        XCTAssertTrue(options.disappears(within: Self.patience), "The Library never left the screen:\n\(app.debugDescription)")
        tap(app.navigationBars.buttons.element(boundBy: 0), until: options, in: app, what: "Back to the Library and its notice")
        let rowStart = "\(Self.bookTitle), by \(Self.bookAuthor)"
        assertOrder(
            ["Library", "The library index could not be read…", "Recovery Options...", "Library view", "\(rowStart)…"],
            in: try elementsInOrder(of: app)
        )
        keepScreenshot(of: app, named: "Index recovery, the Library's notice")

        tap(options, until: title, in: app, what: "Recovery Options")
        let question = app.alerts["Rebuild Library Index"]
        tap(try recoveryButton("Rebuild Library Index", in: app), until: question, in: app, what: "Rebuild Library Index")
        question.buttons["Rebuild Library Index"].tap()
        XCTAssertTrue(
            element(beginning: "The library index was rebuilt with 1 book.", in: app).appears(within: Self.patience),
            "Nothing says the index was rebuilt:\n\(app.debugDescription)"
        )
        app.buttons["Close"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", rowStart)).firstMatch
        XCTAssertTrue(row.appears(within: Self.patience), "No row for the book after the rebuild:\n\(app.debugDescription)")
        XCTAssertFalse(options.exists, "The notice is still there after the rebuild")
    }

    /// The recovery sheet passes Apple's audit. Dynamic Type is reported and not failed, as for the Library with a book.
    func testTheIndexRecoverySheetPassesTheAudit() throws {
        let app = try launch(sendingBookAt: nil, environment: Self.damagedIndex)
        XCTAssertTrue(
            app.staticTexts[Self.recoveryTitle].waitForExistence(timeout: Self.patience), "No recovery sheet:\n\(app.debugDescription)"
        )
        try audit(app, screen: "index recovery sheet", informing: .dynamicType, acceptingTextCutByTheScroll: true)
    }
}
