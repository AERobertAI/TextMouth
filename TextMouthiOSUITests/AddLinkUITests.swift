import XCTest

/// The link by which another program hands TextMouth a web address (FR73), `textmouth://add?url=ADDRESS`, opened as the
/// system opens one for a shortcut or a web page. It only fills in Add from URL: the listener presses Add. Which links
/// give an address is `AddLinkTests`'; only a run like this one tells whether the iPhone hands the link to TextMouth and
/// the sheet comes up over the Library.
final class AddLinkUITests: TextMouthUITestCase {
    /// The Add from URL sheet's bar, and its address field.
    private func sheet(in app: XCUIApplication) -> (bar: XCUIElement, field: XCUIElement) {
        (app.navigationBars["Add from URL"], app.textFields["Web address"])
    }

    /// Launches into the empty Library, and hands the app the link written as `text`. `XCUIApplication.open(_:)` ends
    /// the app that runs and starts it anew with the link (measured on January 2, 2027, part link-iphone-b4-r2), so the
    /// sheet that comes up is that of a launch for a link.
    private func launch(opening text: String) throws -> XCUIApplication {
        let app = try launch(sendingTheBook: false)
        XCTAssertTrue(app.buttons["Add to Library"].becomesHittable(within: Self.patience), "No Library:\n\(app.debugDescription)")
        app.open(try XCTUnwrap(URL(string: text), text))
        return app
    }

    /// Hands the link written as `text` to the app that runs, as the system does for a shortcut or a web page, without
    /// starting it anew.
    private func send(_ text: String) throws {
        XCUIDevice.shared.system.open(try link(text))
    }

    /// The link written as `text`.
    private func link(_ text: String) throws -> URL {
        try XCTUnwrap(URL(string: text), text)
    }

    /// The address is filled in, Add waits for a press, and a second link to the running app leaves the open sheet as
    /// it is.
    func testALinkFillsInAddFromURLAndAddsNothingByItself() throws {
        let app = try launch(opening: "textmouth://add?url=https%3A%2F%2Fnews.example%2Fdaily%3Fpart%3D2")
        let (bar, field) = sheet(in: app)
        XCTAssertTrue(bar.appears(within: Self.patience), "The link opened no sheet:\n\(app.debugDescription)")
        XCTAssertTrue(field.appears(within: Self.patience))
        XCTAssertEqual(field.value as? String, "https://news.example/daily?part=2")
        XCTAssertTrue(app.buttons["Add"].isEnabled)

        try send("textmouth://add?url=https%3A%2F%2Fother.example%2F")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: Self.patience), "TextMouth left the screen")
        // Long enough for a fetch of either address to fail and say so, or for a second sheet to come up.
        XCTAssertFalse(bar.waitForNonExistence(timeout: 5), "The sheet closed by itself")
        XCTAssertEqual(field.value as? String, "https://news.example/daily?part=2", "A second link changed the open sheet")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Error'")).firstMatch.exists,
                       "Something was fetched without a press of Add:\n\(app.debugDescription)")

        closeSheet(titled: "Add from URL", with: "Cancel", in: app)
        XCTAssertTrue(app.buttons["Add to Library"].becomesHittable(within: Self.patience))
    }

    /// The whole way: a link fills in the address of a page on the tests' own server, nothing is added until the listener
    /// presses Add, and then the page is listed in the Library.
    func testAPressOfAddAfterALinkAddsThePage() throws {
        let app = try launchWithTheStandInFeed(episodeSeconds: 1)
        XCTAssertTrue(app.buttons["Add to Library"].becomesHittable(within: Self.patience), "No Library:\n\(app.debugDescription)")
        app.open(try XCTUnwrap(URL(string: "textmouth://add?url=https%3A%2F%2Ffeeds.textmouth.test%2Fhours.html")))
        let (bar, field) = sheet(in: app)
        XCTAssertTrue(bar.appears(within: Self.patience), "The link opened no sheet:\n\(app.debugDescription)")
        XCTAssertEqual(field.value as? String, "https://feeds.textmouth.test/hours.html")
        let row = button(beginning: "Depot hours", in: app)
        XCTAssertFalse(row.waitForExistence(timeout: 3), "The page was added before Add was pressed")

        app.buttons["Add"].tap()
        XCTAssertTrue(row.appears(within: Self.patience), "The page was never listed:\n\(app.debugDescription)")
    }

    /// A link to the app that runs, with no sheet open, fills in the sheet there: the app is not started anew, so the
    /// book that is open stays open behind it.
    func testALinkToTheRunningAppOpensItsSheetOverTheReader() throws {
        let app = try launchIntoTheReader()
        try send("textmouth://add?url=https%3A%2F%2Fnews.example%2Fdaily")
        let (bar, field) = sheet(in: app)
        XCTAssertTrue(bar.appears(within: Self.patience), "The link opened no sheet:\n\(app.debugDescription)")
        XCTAssertEqual(field.value as? String, "https://news.example/daily")
        closeSheet(titled: "Add from URL", with: "Cancel", in: app)
        XCTAssertTrue(app.buttons["Play"].appears(within: Self.patience), "The reader is gone:\n\(app.debugDescription)")
    }

    /// A link whose address is a file's opens the sheet empty, which says why, and Add can't be pressed.
    func testALinkThatHoldsNoWebAddressSaysSoInAnEmptySheet() throws {
        let app = try launch(opening: "textmouth://add?url=file%3A%2F%2F%2Fetc%2Fpasswd")
        let (bar, field) = sheet(in: app)
        XCTAssertTrue(bar.appears(within: Self.patience), "The link opened no sheet:\n\(app.debugDescription)")
        XCTAssertTrue(field.appears(within: Self.patience))
        let why = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "isn't a web address TextMouth can open")).firstMatch
        XCTAssertTrue(why.appears(within: Self.patience), "The sheet doesn't say why:\n\(app.debugDescription)")
        XCTAssertFalse((field.value as? String ?? "").contains("passwd"), "The refused address was filled in")
        XCTAssertFalse(app.buttons["Add"].isEnabled)
        closeSheet(titled: "Add from URL", with: "Cancel", in: app)
    }
}
