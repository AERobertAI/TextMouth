import XCTest

/// Speak Info and Speak Full Info on the iPhone (FR86), as XCUITest reads
/// them in the simulator: a Library row's commands end with both, in the
/// Mac's order. That the reader's Book Actions do too is
/// `ReaderUITests.testBookActionsOpensItsMenu`'s.
///
/// Neither is ever pressed: with VoiceOver off, as it is here, each speaks
/// with the app's own voice, and no test makes a sound. What each says, and
/// that it is said once, is `PhoneSpeakInfoTests`' and
/// `PhoneReaderModelTests`' to show; a row's VoiceOver actions are the same
/// list as its menu (`phoneRowCommands`), which this reads.
final class SpeakInfoUITests: TextMouthUITestCase {
    /// The two commands, in the Mac's order.
    static let commands = ["Speak Info", "Speak Full Info"]

    /// Held down, a book's row in the Library offers its commands, and Speak
    /// Info and Speak Full Info come after the row's own, Export… among them.
    func testALibraryRowsCommandsEndWithSpeakInfoAndSpeakFullInfo() throws {
        let app = try launchIntoTheReader(environment: Self.withoutAnimations)
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        let rowStart = "\(Self.bookTitle), by \(Self.bookAuthor)"
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", rowStart)).firstMatch
        XCTAssertTrue(row.appears(within: Self.patience), "No row for the book:\n\(app.debugDescription)")

        row.press(forDuration: 1.5)

        XCTAssertTrue(
            app.buttons["Speak Full Info"].waitForExistence(timeout: Self.patience),
            "The row's menu has no Speak Full Info:\n\(app.debugDescription)"
        )
        assertOrder(["Book Settings", "Export…"] + Self.commands, in: try elementsInOrder(of: app))
        keepScreenshot(of: app, named: "Library row with Speak Info")
    }
}
