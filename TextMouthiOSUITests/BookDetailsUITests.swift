import XCTest

/// The series in Book Information on the iPhone (FR110), typed as a person
/// types it and kept with the book, and its count of the book's pictures (FR62).
final class BookDetailsUITests: TextMouthUITestCase {
    /// Only settled screens are looked at (`TextMouthUITestCase.showsAnimations`).
    override class var showsAnimations: Bool { false }

    /// A series typed into Book Information is there when the sheet is opened
    /// again, in a field that says "edited by hand". The number beside it,
    /// left alone, does not say so, and a text book that names no narrator
    /// has no line for one (FR114).
    func testATypedSeriesStaysWithTheBook() throws {
        try requireSound("Typing a series")
        let file = try writeFileToSend(named: "Harbour Notes.txt", data: Data("The ferry leaves the north pier at seven.\n".utf8))
        let app = try launchIntoTheReader(sendingBookAt: file)
        let sheet = app.navigationBars["Book Information"]

        let opened = try openBookInformation(holding: "Series", in: app)
        assertOrder(["Book Information", "Cancel", "Save", "Book title", "Book author", "Series", "Number in Series", "Format"], in: opened)
        XCTAssertFalse(opened.contains { $0.label.hasPrefix("Narrator") }, Self.describe(opened))

        // A field that grows with its text is a text view to XCUITest, and
        // one of a single line a text field.
        let area = app.textViews["Series"]
        try type("Quay Papers", into: area.exists ? area : app.textFields["Series"], named: "Series field", in: app)
        keepScreenshot(of: app, named: "Book Information, a series typed")
        sheet.buttons["Save"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Save left the sheet open:\n\(app.debugDescription)")

        let again = try openBookInformation(holding: "Series, edited by hand", in: app)
        let series = try XCTUnwrap(again.first { $0.label == "Series, edited by hand" }, Self.describe(again))
        XCTAssertEqual(series.value, "Quay Papers")
        XCTAssertTrue(again.contains { $0.label == "Number in Series" }, Self.describe(again))
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Cancel left the sheet open:\n\(app.debugDescription)")
    }

    /// Book Information says how many pictures a web page has and how many of
    /// them have no description, in one row; decoration is not counted.
    func testBookInformationCountsTheBooksPictures() throws {
        let page = "<html><head><title>Harbour Plates</title></head><body><h1>Harbour Plates</h1><p>The ferry leaves the north pier.</p>"
            + "<p><img src=\"pier.png\" alt=\"The north pier\"></p><p>It calls at the mole.</p><p><img src=\"mole.png\"></p>"
            + "<p>It is back by noon.</p><p><img src=\"rule.png\" alt=\"\"></p></body></html>"
        let file = try writeFileToSend(named: "Harbour Plates.html", data: Data(page.utf8))
        let app = try launchIntoTheReader(sendingBookAt: file)
        _ = try openBookInformation(holding: "Series", in: app)

        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Pictures")).firstMatch
        try scrollToTheRun(from: row, through: row, in: app)
        XCTAssertTrue(row.appears(within: Self.patience), "No Pictures row:\n\(app.debugDescription)")
        XCTAssertTrue("\(row.label) \(row.value as? String ?? "")".contains("2, 1 without a description"), row.debugDescription)
        app.navigationBars["Book Information"].buttons["Cancel"].tap()
    }

    /// Opens Book Information from the reader, and returns its elements in
    /// order once the field labeled `label` is there: the sheet shows its
    /// title and Cancel while the book's file is read.
    private func openBookInformation(holding label: String, in app: XCUIApplication) throws -> [Element] {
        _ = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Cancel", in: app)
        let field = app.descendants(matching: .any)[label].firstMatch
        XCTAssertTrue(field.appears(within: Self.patience), "No field labeled \"\(label)\":\n\(app.debugDescription)")
        return try elementsOfSheet(titled: "Book Information", in: app)
    }
}
