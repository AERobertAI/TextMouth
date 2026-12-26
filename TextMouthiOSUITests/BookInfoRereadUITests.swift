import XCTest

/// Book Information's rows that read a book again (FR89's Text Encoding,
/// FR33's Braille Code and Braille File Characters), each opening a list of
/// choices, driven from outside as `ScreenOrderUITests` drives the other
/// sheets: silent taps only, nothing plays and nothing is typed.
///
/// They have a class of their own because each takes about two minutes in
/// the simulator (it opens the reader, the sheet, and each list), which in
/// `ScreenOrderUITests` pushed its job past the runner's time limit and left
/// the tests after them unrun (train 1213-0535).
final class BookInfoRereadUITests: TextMouthUITestCase {
    /// Only settled screens are looked at (`TextMouthUITestCase.showsAnimations`). The question that follows a choice as its
    /// list closes is met with the animations in `KeptCopiesUITests`, which goes the same way (`openKeptCopies`).
    override class var showsAnimations: Bool { false }

    /// Book Information of a text book added from a file (FR89): Text
    /// Encoding comes after the rows every book has, one element whose label
    /// names the row and whose value is the encoding. It opens its choices
    /// under its name, the encoding in use selected; another choice asks
    /// first, Cancel leaves the row as it was, and Read Again reads the book
    /// again, after which the row says the choice. Silent taps only: nothing
    /// plays, and nothing is typed.
    func testATextBooksBookInformationReadsItAgainInAnotherEncoding() throws {
        let words = "The ferry leaves the north pier at seven.\n\nTea and poppy-seed rolls are sold on board.\n"
        let app = try launchIntoTheReader(sendingBookAt: writeFileToSend(named: "Harbour Notes.txt", data: Data(words.utf8)))
        _ = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Cancel", in: app)
        let row = app.buttons["Text Encoding"]
        let list = app.navigationBars["Text Encoding"]
        let other = "Windows-1252 (Western European)"
        // The row says "Checking the file" until the file has been looked at, off the main thread.
        try waitForValue("UTF-8", of: row, in: app)
        let elements = try elementsOfSheet(titled: "Book Information", in: app)
        assertOrder(["Book Information", "Cancel", "Save", "Book title", "Format", "Added", "Text Encoding"], in: elements)
        let found = try XCTUnwrap(elements.first { $0.label == "Text Encoding" && $0.type == .button }, Self.describe(elements))
        XCTAssertEqual(found.value, "UTF-8", "The row says the encoding in use as its value")
        keepScreenshot(of: app, named: "Book Information, Text Encoding")

        // Another encoding asks first, and Cancel leaves the row as it was.
        try chooseInBookInformation(other, from: row, listedUnder: list, selected: "UTF-8", in: app)
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: Self.patience), "Nothing asked before reading again:\n\(app.debugDescription)")
        let title = question.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "again as \(other)?")).firstMatch
        XCTAssertTrue(title.exists, "The question does not name the encoding chosen:\n\(question.debugDescription)")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience), "Cancel left the question up")
        XCTAssertEqual(row.value as? String, "UTF-8", "Cancel changed the row")

        // Read Again reads the book again, and the row says the choice.
        try chooseInBookInformation(other, from: row, listedUnder: list, selected: "UTF-8", in: app)
        XCTAssertTrue(question.appears(within: Self.patience), "Nothing asked the second time:\n\(app.debugDescription)")
        question.buttons["Read Again"].tap()
        try waitForValue("\(other), chosen", of: row, in: app)
        let refusals = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Error:"))
        XCTAssertEqual(refusals.count, 0, "The reading was refused: \(refusals.firstMatch.label)")
        // The sheet can be left again once the book is read.
        XCTAssertTrue(app.navigationBars["Book Information"].buttons["Cancel"].isEnabled, "Cancel stayed dimmed after the reading")
    }

    /// Book Information of a braille book (FR33): Braille Code, then Braille
    /// File Characters, after the rows every book has, each one element with
    /// its choice as its value. Braille Code opens the tables TextMouth
    /// carries under their languages, English first, the code in use
    /// selected; Cancel closes the list with the row as it was. The book is
    /// the Mac's grade 2 sample, in North American Braille ASCII.
    func testABrailleBooksBookInformationHasItsBrailleRows() throws {
        let sample = try XCTUnwrap(
            Bundle(for: BookInfoRereadUITests.self).url(forResource: "grade2-short", withExtension: "brf"), "grade2-short.brf is not in the bundle"
        )
        let app = try launchIntoTheReader(sendingBookAt: sample.path)
        _ = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Cancel", in: app)
        // The braille rows are the sheet's last, and the screen ends before them.
        let elements = try elementsOfSheet(titled: "Book Information", scrolling: true, in: app)
        assertOrder(
            ["Book Information", "Cancel", "Save", "Book title", "Format", "Added", "Braille Code", "Braille File Characters"], in: elements
        )
        let code = "Unified English Braille, contracted (Grade 2)"
        let codeRow = try XCTUnwrap(elements.first { $0.label == "Braille Code" && $0.type == .button }, Self.describe(elements))
        // A code the import guessed says so after its name.
        XCTAssertTrue((codeRow.value ?? "").hasPrefix(code), "The Braille Code row says \(codeRow.value ?? "nothing")")
        let characters = try XCTUnwrap(
            elements.first { $0.label == "Braille File Characters" && $0.type == .button }, Self.describe(elements)
        )
        XCTAssertEqual(characters.value, "North American Braille ASCII")
        keepScreenshot(of: app, named: "Book Information, braille rows")

        // The list: the pack's tables under their languages, the code in use selected.
        let row = app.buttons["Braille Code"]
        let list = app.navigationBars["Braille Code"]
        tap(row, until: list, in: app, what: "the Braille Code row")
        let current = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(code), in English")).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: Self.patience), "No row for the code in use:\n\(app.debugDescription)")
        XCTAssertTrue(current.isSelected, "The code in use is not marked selected")
        let english = app.staticTexts.matching(NSPredicate(format: "label == %@", "English")).firstMatch
        XCTAssertTrue(english.appears(within: Self.patience), "No English heading:\n\(app.debugDescription)")
        list.buttons["Cancel"].tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: Self.patience), "Cancel left the list open")
        XCTAssertTrue((row.value as? String ?? "").hasPrefix(code), "Cancel changed the row")

        // Braille File Characters lists the three codes, the one in use selected.
        let charactersRow = app.buttons["Braille File Characters"]
        let charactersList = app.navigationBars["Braille File Characters"]
        tap(charactersRow, until: charactersList, in: app, what: "the Braille File Characters row")
        XCTAssertTrue(app.buttons["North American Braille ASCII"].waitForExistence(timeout: Self.patience), app.debugDescription)
        XCTAssertTrue(app.buttons["North American Braille ASCII"].isSelected, "The characters in use are not marked selected")
        XCTAssertTrue(app.buttons["Unicode braille patterns"].exists, "The list lacks Unicode braille patterns")
        charactersList.buttons["Cancel"].tap()
        XCTAssertTrue(charactersList.disappears(within: Self.patience), "Cancel left the list open")
    }
}

// Also used to make a kept copy through a real re-read (`openKeptCopies`).
extension TextMouthUITestCase {
    /// Waits until `row` of Book Information says `value`, and fails with
    /// what it says instead when it never does.
    func waitForValue(_ value: String, of row: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(row.appears(within: Self.patience), "No such row:\n\(app.debugDescription)")
        // Not the test case's own expectation, so nothing is left unwaited.
        let said = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: row)
        XCTAssertEqual(
            XCTWaiter().wait(for: [said], timeout: Self.patience), .completed,
            "The row never said \(value); it says \(row.value as? String ?? "nothing"):\n\(app.debugDescription)"
        )
    }

    /// Opens the list of choices of Book Information's `row`, whose bar is
    /// `list`, checks that `selected` is the choice marked, and chooses
    /// `choice`, which closes the list.
    func chooseInBookInformation(
        _ choice: String, from row: XCUIElement, listedUnder list: XCUIElement, selected: String, in app: XCUIApplication
    ) throws {
        tap(row, until: list, in: app, what: "the \(row.label) row")
        let marked = app.buttons[selected]
        XCTAssertTrue(marked.waitForExistence(timeout: Self.patience), "No row for \(selected):\n\(app.debugDescription)")
        XCTAssertTrue(marked.isSelected, "\(selected) is not marked selected")
        let wanted = app.buttons[choice]
        XCTAssertTrue(wanted.appears(within: Self.patience), "No row for \(choice):\n\(app.debugDescription)")
        wanted.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: Self.patience), "The list stayed open after a choice")
    }
}
