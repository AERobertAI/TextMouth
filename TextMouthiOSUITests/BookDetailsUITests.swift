import XCTest

/// The series in Edit Details… of Book Settings on the iPhone (FR110), typed as
/// a person types it and kept with the book, and the sheet's count of the book's
/// pictures (FR62).
final class BookDetailsUITests: TextMouthUITestCase {
    /// Only settled screens are looked at (`TextMouthUITestCase.showsAnimations`).
    override class var showsAnimations: Bool { false }

    /// Add and reorder a draft row, remove the original author, then leave
    /// without saving. No typing or keyboard clicks are needed.
    func testCancellingAReorderedBylineLeavesTheOriginalAuthor() throws {
        let app = try launchIntoTheReader()
        try openBookSettings(in: app)
        let editor = try openEditDetails(in: app)
        let initial = try fields(holding: "Author", in: app)
        let original = try XCTUnwrap(initial.first { $0.label == "Author" }?.value)
        let move = app.buttons["Move Up: Author, 2 of 2"]
        tap(app.buttons["Add Author"], until: move, in: app, what: "Add Author")
        move.tap()
        try waitUntilStill(app)
        let moved = try fields(holding: "Author, 2 of 2", in: app)
        XCTAssertEqual(moved.first { $0.label == "Author, 2 of 2" }?.value, original, Self.describe(moved))
        tap(app.buttons["Remove: Author, 2 of 2"], until: app.buttons["Remove: Author"], in: app, what: "Remove")
        editor.buttons["Cancel"].tap()
        XCTAssertTrue(editor.disappears(within: Self.patience))
        _ = try openEditDetails(in: app)
        let reopened = try fields(holding: "Author", in: app)
        XCTAssertEqual(reopened.first { $0.label == "Author" }?.value, original, Self.describe(reopened))
        XCTAssertFalse(move.exists)
        closeSheet(titled: "Edit Details", with: "Cancel", in: app)
    }

    /// Adding a coauthor changes the byline even when the first author
    /// stays put. A comma in the added name must survive reopening.
    func testAddingAnAuthorKeepsBothNamesAndMarksTheByline() throws {
        try requireSound("Typing a second author")
        let app = try launchIntoTheReader()
        try openBookSettings(in: app)
        let editor = try openEditDetails(in: app)
        let label = "Author, 2 of 2"
        let field = app.descendants(matching: .any)[label].firstMatch
        tap(app.buttons["Add Author"], until: field, in: app, what: "Add Author")
        try scrollToTheRun(from: field, through: field, in: app)
        let area = app.textViews[label]
        try type("Duval, Jo", into: area.exists ? area : app.textFields[label], named: label, in: app)
        editor.buttons["Save"].tap()
        XCTAssertTrue(editor.disappears(within: Self.patience))
        _ = try openEditDetails(in: app)
        let second = "\(label), edited by hand"
        let reopened = try fields(holding: second, in: app)
        XCTAssertEqual(reopened.first { $0.label == "Author, 1 of 2, edited by hand" }?.value, Self.bookAuthor, Self.describe(reopened))
        XCTAssertEqual(reopened.first { $0.label == second }?.value, "Duval, Jo", Self.describe(reopened))
        closeSheet(titled: "Edit Details", with: "Cancel", in: app)
    }

    /// All credits are in the same form. Even an empty list offers Add,
    /// and leaving after adding a role must not create an empty credit.
    func testAContributorHasASeparateRoleAndCancelLeavesNoDraft() throws {
        let file = try writeFileToSend(named: "List.txt", data: Data("First item.\n".utf8))
        let app = try launchIntoTheReader(sendingBookAt: file)
        try openBookSettings(in: app)
        _ = try openEditDetails(in: app)
        let add = app.buttons["Add Contributor"]
        let role = app.descendants(matching: .any)["Role"].firstMatch
        try scrollToTheRun(from: add, through: add, in: app)
        tap(add, until: role, in: app, what: "Add Contributor")
        try scrollToTheRun(from: role, through: role, in: app)
        XCTAssertTrue(role.exists)
        closeSheet(titled: "Edit Details", with: "Cancel", in: app)
        _ = try openEditDetails(in: app)
        try scrollToTheRun(from: add, through: add, in: app)
        XCTAssertFalse(role.exists)
        closeSheet(titled: "Edit Details", with: "Cancel", in: app)
    }

    /// A series typed into Edit Details stands in Book Settings once it is
    /// saved, and is there when the fields are opened again, in a field that
    /// says "edited by hand". The number beside it, left alone, does not say
    /// so, and a text book that names no narrator has no line for one (FR114).
    func testATypedSeriesStaysWithTheBook() throws {
        try requireSound("Typing a series")
        let file = try writeFileToSend(named: "Harbour Notes.txt", data: Data("The ferry leaves the north pier at seven.\n".utf8))
        let app = try launchIntoTheReader(sendingBookAt: file)
        try openBookSettings(in: app)
        let sheet = try openEditDetails(in: app)
        let opened = try fields(holding: "Series", in: app)
        assertOrder(["Edit Details", "Cancel", "Save", "Book title", "Book author", "Series", "Number in Series"], in: opened)
        XCTAssertFalse(opened.contains { $0.label.hasPrefix("Narrator") }, Self.describe(opened))

        // A field that grows with its text is a text view to XCUITest, and
        // one of a single line a text field.
        let area = app.textViews["Series"]
        try type("Quay Papers", into: area.exists ? area : app.textFields["Series"], named: "Series field", in: app)
        keepScreenshot(of: app, named: "Edit Details, a series typed")
        sheet.buttons["Save"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Save left the sheet open:\n\(app.debugDescription)")

        XCTAssertTrue(fact("Series, Quay Papers", in: app).appears(within: Self.patience), "No Series row:\n\(app.debugDescription)")
        _ = try openEditDetails(in: app)
        let again = try fields(holding: "Series, edited by hand", in: app)
        let series = try XCTUnwrap(again.first { $0.label == "Series, edited by hand" }, Self.describe(again))
        XCTAssertEqual(series.value, "Quay Papers")
        XCTAssertTrue(again.contains { $0.label == "Number in Series" }, Self.describe(again))
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(sheet.disappears(within: Self.patience), "Cancel left the sheet open:\n\(app.debugDescription)")
    }

    /// Book Settings says how many pictures a web page has and how many of
    /// them have no description, in one row; decoration is not counted.
    func testBookSettingsCountsTheBooksPictures() throws {
        let page = "<html><head><title>Harbour Plates</title></head><body><h1>Harbour Plates</h1><p>The ferry leaves the north pier.</p>"
            + "<p><img src=\"pier.png\" alt=\"The north pier\"></p><p>It calls at the mole.</p><p><img src=\"mole.png\"></p>"
            + "<p>It is back by noon.</p><p><img src=\"rule.png\" alt=\"\"></p></body></html>"
        let file = try writeFileToSend(named: "Harbour Plates.html", data: Data(page.utf8))
        let app = try launchIntoTheReader(sendingBookAt: file)
        try openBookSettings(in: app)

        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Pictures")).firstMatch
        try scrollToTheRun(from: row, through: row, in: app)
        XCTAssertTrue(row.appears(within: Self.patience), "No Pictures row:\n\(app.debugDescription)")
        XCTAssertTrue("\(row.label) \(row.value as? String ?? "")".contains("2, 1 without a description"), row.debugDescription)
        closeSheet(titled: "Book Settings", with: "Done", in: app)
    }

    /// The elements of Edit Details, which is open, in order, once the field
    /// labeled `label` is there.
    private func fields(holding label: String, in app: XCUIApplication) throws -> [Element] {
        let field = app.descendants(matching: .any)[label].firstMatch
        XCTAssertTrue(field.appears(within: Self.patience), "No field labeled \"\(label)\":\n\(app.debugDescription)")
        return try elementsOfSheet(titled: "Edit Details", in: app)
    }
}
