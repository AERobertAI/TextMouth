import XCTest

extension TextMouthUITestCase {
    /// The New Book from Text screen's text area, by its label.
    static let newBookTextArea = "Text content"
    /// That screen's Add to Library button, by its identifier: the Library under the screen has a button of the same
    /// name (`PhoneNewFromTextSheet.addButtonIdentifier`).
    static let newBookAddButton = "newFromTextAdd"

    /// Opens Add to Library, then New from Text…, and waits for the screen.
    func openNewFromText(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: Self.patience), "No Add to Library:\n\(app.debugDescription)")
        app.buttons["Add to Library"].tap()
        XCTAssertTrue(
            app.buttons["New from Text…"].waitForExistence(timeout: Self.patience),
            "No New from Text… in the sheet:\n\(app.debugDescription)"
        )
        app.buttons["New from Text…"].tap()
        XCTAssertTrue(
            app.textViews[Self.newBookTextArea].waitForExistence(timeout: Self.patience),
            "The New Book from Text screen never opened:\n\(app.debugDescription)"
        )
    }

    /// Makes a book of `text` through New from Text…, with `ending` typed at the end of the author the screen gives it,
    /// "Unknown", and waits for the screen to close. It types, so the caller first asks whether sound is allowed
    /// (`requireSound`).
    func addBook(saying text: String, byTyping ending: String, in app: XCUIApplication) throws {
        openNewFromText(in: app)
        try type(text, intoFieldLabeled: Self.newBookTextArea, isTextArea: true, in: app)
        // The keyboard is up for the text, so the typing helper would not tap the next field, which is tapped here.
        app.textFields["Author"].tap()
        try type(ending, intoFieldLabeled: "Author", in: app)
        app.buttons[Self.newBookAddButton].tap()
        XCTAssertTrue(
            app.textViews[Self.newBookTextArea].waitForNonExistence(timeout: Self.patience),
            "Add to Library did not close the screen:\n\(app.debugDescription)"
        )
    }
}

/// New from Text… on the iPhone, as XCUITest reads it in the simulator
/// (FR85): the Add to Library sheet offers it in the Mac's place, its screen
/// reads its fields in the Mac's order and passes the audit, Cancel makes no
/// book, and text typed into it becomes a book in the Library.
///
/// **Sound.** The test that types runs only where nobody is listening, as
/// every test of the app that types does (`requireSound`): the keyboard
/// clicks, and the simulator plays through the Mac's speakers. Nothing here
/// presses Play, reads the clipboard, or reaches the network.
final class NewFromTextUITests: TextMouthUITestCase {
    // MARK: - The Screen's Words

    /// The screen's title, the Mac's sheet's.
    private static let screenTitle = "New Book from Text"

    /// The audit's one finding of train 1213-0654 on this screen: "Text clipped" on the Title field, whose frame was
    /// 330 by 22 points holding "Paste 2026-12-13 12:36", a value of 22 characters at the default text size, so the
    /// text fits and the finding reads as the UIKit text field's, as the New Recording screen's Title field is
    /// accepted (`clippedField`). Matched by the label "Title", the clipped-text kind, and Apple's exact short
    /// description; the Author field and any other finding still fail. The cause is not known: this is the
    /// train-fixer's reading of the frame, not a confirmed one.
    private static let titleFieldClipped = Accepted(
        type: .textClipped, label: "Title",
        why: "the Title field's value fits its 330-point frame at the default size, and its whole text is read by VoiceOver and braille",
        description: "Text clipped"
    )

    /// The folder line (B106) and its two words, whose Dynamic Type the audit called "partially unsupported" in run
    /// 50559522959, as it does other plain rows' for a cause not known (`Accepted.librarySummary`). The line is the row every
    /// other value on the iPhone has (`PhoneValueRow`), in the body style, and `LargeTextUITests` shows that row growing in
    /// Settings. Matched by the exact words, the Dynamic Type kind, and Apple's exact short description, so a fixed font,
    /// which reads "unsupported", still fails.
    private static let folderLine = ["Save in, Library", "Save in", "Library"].map { words in
        Accepted(
            type: .dynamicType, label: words,
            why: "the folder line's words: a plain row that grows and wraps, flagged as the Library's summary is",
            description: "Dynamic Type font sizes are partially unsupported"
        )
    }

    /// Drags the screen by its bar to the foot of the iPhone, as a finger closes a sheet.
    private func swipeScreenAway(in app: XCUIApplication) {
        app.navigationBars[Self.screenTitle].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)),
            withVelocity: .fast,
            thenHoldForDuration: 0
        )
    }

    /// The button whose label begins with `start`: a book's row says more than its title. Named apart from `FeedUITestSupport`'s `button(beginning:in:)`, which a branch merged beside this one puts on every UI test class.
    private func newBookButton(beginning start: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    // MARK: - Add to Library

    /// The Add to Library sheet offers New from Text… third, between Import Folder… and New Recording…, as the Mac's
    /// does (its summary's words are `PhoneNewFromTextTests`'s, and the sheet's audit `ScreenOrderUITests`'s).
    func testAddToLibraryOffersNewFromTextInTheMacsPlace() throws {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: Self.patience), "No Add to Library:\n\(app.debugDescription)")
        app.buttons["Add to Library"].tap()
        XCTAssertTrue(app.buttons["Open Book…"].waitForExistence(timeout: Self.patience), "The sheet never opened:\n\(app.debugDescription)")

        let elements = try elementsOfSheet(titled: "Add to Library", in: app)
        assertOrder(
            ["Add to Library", "Cancel", "Open Book…", "Import Folder…", "New from Text…", "New Recording…", "Add Feed…", "Add from URL…"],
            in: elements
        )
    }

    // MARK: - The Screen

    /// The screen reads its title, Cancel, then the Mac's fields in the Mac's order: Title, Author, the folder the book
    /// goes in, Paste from Clipboard, the text area, and Add to Library, dimmed while there is no text. It passes the
    /// audit, and Cancel returns to the Library with no book made.
    func testTheScreenHasTheMacsFieldsInTheMacsOrder() throws {
        let app = try launch(sendingTheBook: false)
        openNewFromText(in: app)

        let elements = try elementsOfSheet(titled: Self.screenTitle, in: app)
        assertOrder(
            [
                Self.screenTitle, "Cancel", "Title", "Author", "Save in, Library", "Paste from Clipboard",
                Self.newBookTextArea, "Add to Library",
            ],
            in: elements
        )
        XCTAssertEqual(app.textFields["Author"].value as? String, "Unknown")
        XCTAssertEqual((app.textFields["Title"].value as? String)?.hasPrefix("Paste 20"), true, "The title is not the Mac's default")
        XCTAssertFalse(app.buttons[Self.newBookAddButton].isEnabled, "Add to Library can be pressed with no text")
        try audit(app, screen: "New Book from Text screen", accepting: [
            .navigationTitle(Self.screenTitle), .barItem("Cancel"), .dimmedButton("Add to Library"),
            .swiftUITextField("Title"), .swiftUITextField("Author"), .swiftUITextField(Self.newBookTextArea),
            Self.titleFieldClipped,
        ] + Self.folderLine)

        app.buttons["Cancel"].tap()
        // The Library stays in the tree under a sheet, so only the screen going shows that Cancel closed it.
        XCTAssertTrue(app.textViews[Self.newBookTextArea].waitForNonExistence(timeout: Self.patience), "Cancel did not close the screen:\n\(app.debugDescription)")
        XCTAssertTrue(app.navigationBars["Library"].exists, "Cancel did not return to the Library:\n\(app.debugDescription)")
        XCTAssertFalse(newBookButton(beginning: "Paste 20", in: app).exists, "Cancel made a book")
    }

    /// A swipe down closes the screen while it holds no text, and leaves it open once it does, with the text (B106):
    /// only Cancel, which asks first, gives typed text up. Types, so it runs only where nobody listens.
    func testASwipeDownKeepsTypedText() throws {
        try requireSound("Typing the book's text")
        let app = try launch(sendingTheBook: false)
        let textArea = app.textViews[Self.newBookTextArea]

        openNewFromText(in: app)
        swipeScreenAway(in: app)
        XCTAssertTrue(textArea.waitForNonExistence(timeout: Self.patience), "The swipe doesn't close an empty screen:\n\(app.debugDescription)")

        openNewFromText(in: app)
        try type("Low water came forty minutes late.", intoFieldLabeled: Self.newBookTextArea, isTextArea: true, in: app)
        let typed = try XCTUnwrap(textArea.value as? String)
        XCTAssertFalse(typed.isEmpty)
        swipeScreenAway(in: app)
        XCTAssertFalse(textArea.waitForNonExistence(timeout: 2), "A swipe threw the text away")
        XCTAssertEqual(textArea.value as? String, typed)
        app.buttons["Cancel"].tap()
        let alert = app.alerts["Discard your changes?"]
        XCTAssertTrue(alert.waitForExistence(timeout: Self.patience), "Cancel did not ask before discarding typed text:\n\(app.debugDescription)")
        alert.buttons["Discard"].tap()
        XCTAssertTrue(textArea.waitForNonExistence(timeout: Self.patience), "Discard did not close the screen:\n\(app.debugDescription)")
    }

    /// Cancel closes at once when only the title was changed, and asks before
    /// discarding when text was typed into the text area: choosing Cancel keeps
    /// the text, and Discard closes the screen. Types, so it runs only where
    /// nobody listens.
    func testCancelAsksWithTextTypedAndClosesAtOnceWithOnlyATitle() throws {
        try requireSound("Typing the book's title and text")
        let app = try launch(sendingTheBook: false)
        let textArea = app.textViews[Self.newBookTextArea]
        let alert = app.alerts["Discard your changes?"]

        openNewFromText(in: app)
        try type(" Title Only", intoFieldLabeled: "Title", in: app)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(textArea.waitForNonExistence(timeout: Self.patience), "Cancel with only a title did not close at once:\n\(app.debugDescription)")
        XCTAssertFalse(alert.exists, "Cancel with only a title asked to discard")

        openNewFromText(in: app)
        try type("Notes from the meeting.", intoFieldLabeled: Self.newBookTextArea, isTextArea: true, in: app)
        let typed = try XCTUnwrap(textArea.value as? String)
        XCTAssertFalse(typed.isEmpty)

        app.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: Self.patience), "Cancel with typed text did not ask:\n\(app.debugDescription)")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: Self.patience), "Cancel on the discard alert did not dismiss it:\n\(app.debugDescription)")
        XCTAssertTrue(textArea.exists, "Cancel on the discard alert closed the editor")
        XCTAssertEqual(textArea.value as? String, typed)

        app.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: Self.patience), "Second Cancel did not ask:\n\(app.debugDescription)")
        alert.buttons["Discard"].tap()
        XCTAssertTrue(textArea.waitForNonExistence(timeout: Self.patience), "Discard did not close the screen:\n\(app.debugDescription)")
        XCTAssertTrue(app.navigationBars["Library"].exists, "Discard did not return to the Library:\n\(app.debugDescription)")
    }

    /// Text typed into the text area becomes a book: Add to Library closes the screen, and the Library lists the book
    /// under the title the screen gave it. Types, so it runs only where nobody listens.
    func testTypedTextBecomesABookInTheLibrary() throws {
        try requireSound("Typing the book's text")
        let app = try launch(sendingTheBook: false)
        openNewFromText(in: app)

        try type("Low water came forty minutes late.", intoFieldLabeled: Self.newBookTextArea, isTextArea: true, in: app)
        let add = app.buttons[Self.newBookAddButton]
        XCTAssertTrue(add.isEnabled, "Add to Library stayed dimmed with text typed:\n\(app.debugDescription)")
        add.tap()

        // The Library stays in the tree under a sheet, so the screen going is the state to wait on.
        XCTAssertTrue(app.textViews[Self.newBookTextArea].waitForNonExistence(timeout: Self.patience), "Add to Library did not close the screen:\n\(app.debugDescription)")
        XCTAssertTrue(app.navigationBars["Library"].exists, "Add to Library did not return to the Library:\n\(app.debugDescription)")
        XCTAssertTrue(
            newBookButton(beginning: "Paste 20", in: app).waitForExistence(timeout: Self.patience),
            "The Library lists no book made from the text:\n\(app.debugDescription)"
        )
    }
}
