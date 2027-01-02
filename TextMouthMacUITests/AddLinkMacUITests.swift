import XCTest

/// The link by which another program hands TextMouth a web address (FR73), `textmouth://add?url=ADDRESS`, opened on the
/// Mac as the system opens one. It only fills in Add from URL in a Library window: the listener presses Add. Which links
/// give an address is `AddLinkTests`'; the iPhone's run is `AddLinkUITests`'.
@MainActor
final class AddLinkMacUITests: TextMouthMacUITestCase {
    /// A link that hands over a page's address, and the address.
    private static let address = "https://news.example/daily?part=2"
    private static let link = "textmouth://add?url=https%3A%2F%2Fnews.example%2Fdaily%3Fpart%3D2"

    /// The link written as `text`.
    private func link(_ text: String) throws -> URL {
        try XCTUnwrap(URL(string: text), text)
    }

    /// The Add from URL sheet of `app` once it is up, with its address field.
    private func sheet(in app: XCUIApplication) -> (sheet: XCUIElement, field: XCUIElement) {
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: Self.patience), "The link opened no sheet:\n\(app.debugDescription)")
        let field = sheet.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Self.patience), "The sheet has no address field:\n\(app.debugDescription)")
        return (sheet, field)
    }

    /// With TextMouth running, the address is filled in, Add waits for a press, and a second link leaves the open sheet
    /// as it is.
    func testALinkFillsInAddFromURLAndAddsNothingByItself() throws {
        let app = try launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: Self.patience), "No window:\n\(app.debugDescription)")
        app.open(try link(Self.link))
        let (sheet, field) = sheet(in: app)
        XCTAssertEqual(field.value as? String, Self.address)
        XCTAssertTrue(sheet.buttons["Add"].isEnabled)

        app.open(try link("textmouth://add?url=https%3A%2F%2Fother.example%2F"))
        // Long enough for a fetch of either address to fail and say so, or for a second sheet to come up.
        XCTAssertFalse(sheet.waitForNonExistence(timeout: 5), "The sheet closed by itself")
        XCTAssertEqual(field.value as? String, Self.address, "A second link changed the open sheet")
        XCTAssertEqual(app.sheets.count, 1, "A second sheet came up:\n\(app.debugDescription)")

        sheet.buttons["Cancel"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Cancel left the sheet open")
    }

    /// A link that starts TextMouth waits for the Library window that the launch brings, and fills in its sheet.
    func testALinkThatStartsTextMouthFillsInItsSheet() throws {
        let app = try launch(opening: try link(Self.link))
        let (sheet, field) = sheet(in: app)
        XCTAssertEqual(field.value as? String, Self.address)
        sheet.buttons["Cancel"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "Cancel left the sheet open")
    }

    /// A link whose address is a file's opens the sheet empty, which says why, and Add can't be pressed.
    func testALinkThatHoldsNoWebAddressSaysSoInAnEmptySheet() throws {
        let app = try launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: Self.patience), "No window:\n\(app.debugDescription)")
        app.open(try link("textmouth://add?url=file%3A%2F%2F%2Fetc%2Fpasswd"))
        let (sheet, field) = sheet(in: app)
        let why = sheet.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@",
                                                           "isn't a web address TextMouth can open", "isn't a web address TextMouth can open")).firstMatch
        XCTAssertTrue(why.waitForExistence(timeout: Self.patience), "The sheet doesn't say why:\n\(app.debugDescription)")
        XCTAssertFalse((field.value as? String ?? "").contains("passwd"), "The refused address was filled in")
        XCTAssertFalse(sheet.buttons["Add"].isEnabled)
        sheet.buttons["Cancel"].click()
    }
}
