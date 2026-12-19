import XCTest

/// VoiceOver in the iPhone's Folder Settings and Feed Settings (FR87), driven through Xcode 27's
/// `XCUIDevice.shared.voiceOverService` as TL50's probe is: what the folder's sheet reads, in order, with each fact one
/// element; that a choice made keeps VoiceOver on its row; and that Done puts VoiceOver back on what opened the sheet,
/// the bottom bar's button or the row whose menu did. New Folder and Sort, the bar's other buttons with a sheet, are
/// held to the same.
///
/// **It turns VoiceOver on**, so it follows the probe's rule to the letter (`VoiceOverProbeUITests`): it skips unless the
/// probe's variable is 1, which only a run sent by hand with the probe's request key sets, on a GitHub runner; it leaves
/// VoiceOver alone when it is on already; and it turns it off in a teardown added before it is turned on. It types a
/// folder's name or the stand-in feed's address before VoiceOver is on, and plays nothing.
///
/// Every call is written as it returns, on a line that begins `VOPROBE folder-settings`, `VOPROBE feed-settings` or
/// `VOPROBE library-bar` (`VoiceOverProbeRecord`), so the job's log keeps what VoiceOver said. The service has no rotor,
/// so a row's command is chosen from the row's menu while VoiceOver is off; and no gesture, so the two-finger scrub,
/// which closes the sheet as Done does, stays a hand check.
final class PhoneFolderSettingsVoiceOverUITests: TextMouthUITestCase {
    /// The folder each test of Folder Settings makes, empty, so a row of it is "Lectures, 0 books".
    private static let folder = "Lectures"

    /// How long VoiceOver is listened to once a sheet has closed, before its place is read: focus is sent back to what
    /// opened the sheet a moment after it has gone.
    private static let settleSeconds: TimeInterval = 3

    /// The moves forward from the sheet's title, where VoiceOver opens it, to its last element: Done, the folder's name,
    /// the two facts, the heading, the four choices, and the switch.
    private static let movesThroughTheSheet = 10

    // MARK: - Turning VoiceOver On

    /// The service that drives VoiceOver; skips the test when VoiceOver is on already.
    @available(iOS 27.0, *)
    private func voiceOverService() throws -> XCUIVoiceOverService {
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled, VoiceOverProbeUITests.alreadyOnReason)
        return service
    }

    /// Skips the test where nobody asked for VoiceOver by hand.
    private func requireVoiceOver() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] == "1", VoiceOverProbeUITests.skipReason
        )
    }

    /// Turns VoiceOver on, or stops the test with the record's lines.
    @available(iOS 27.0, *)
    private func turnOn(_ service: XCUIVoiceOverService, record: VoiceOverProbeRecord) throws {
        guard record.action("enable", { try service.enable() }) else {
            throw VoiceOverTestStopped(what: "VoiceOver did not start", lines: record.lines)
        }
    }

    // MARK: - What VoiceOver Says

    /// Fails unless VoiceOver said each of `expected` in that order, each in one utterance that holds all its words, in
    /// capitals or not: a fact whose label and value were two elements would be two utterances.
    private func assertHeard(
        _ expected: [[String]],
        in heard: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var rest = heard[...]
        for words in expected {
            guard let index = rest.firstIndex(where: { said in words.allSatisfy(said.localizedCaseInsensitiveContains) }) else {
                return XCTFail("VoiceOver never said \(words) there. It said: \(heard)", file: file, line: line)
            }
            rest = rest[(index + 1)...]
        }
    }

    /// Presses the sheet's Done, or its `closing` button, under VoiceOver, lets VoiceOver settle, and fails unless it is
    /// then on the element whose words hold `words`. Its place is read by a move back and a move forward again, since
    /// `currentSpeech` gives only the last thing said, which may be an announcement.
    ///
    /// A failure doesn't stop the test (`continueAfterFailure`), so one way back that fails hides no other: these tests
    /// run only by hand, and a whole run on GitHub is the price of each answer.
    @available(iOS 27.0, *)
    private func assertClosing(
        _ closing: String = "Done",
        returnsVoiceOverTo words: String,
        in app: XCUIApplication,
        service: XCUIVoiceOverService,
        record: VoiceOverProbeRecord,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        continueAfterFailure = true
        let button = app.buttons[closing]
        try pressUnderVoiceOver(button, called: closing, until: { !button.exists }, service: service, record: record)
        _ = listen(service, record: record, after: closing, for: Self.settleSeconds)
        record.speech("moveBackward to read VoiceOver's place") { try service.moveBackward() }
        let place = record.speech("moveForward to read VoiceOver's place") { try service.moveForward() }
        XCTAssertEqual(
            place?.contains(words), true,
            "VoiceOver is not back on \"\(words)\" after \(closing):\n\(record.lines.joined(separator: "\n"))",
            file: file, line: line
        )
    }

    // MARK: - The Tests

    /// A folder's settings: opened by the button in the folder's own screen, the sheet reads its facts, the heading over
    /// the four choices with the one in force selected, and the switch; "Play the book above" chosen keeps VoiceOver on
    /// its row, which is now selected; and Done returns to the button. Opened from the folder's row in the Library, Done
    /// returns to the row.
    func testFolderSettingsReadsInOrderAndDoneReturnsToWhatOpenedIt() throws {
        try requireVoiceOver()
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let service = try voiceOverService()
        try requireSound("Typing a folder's name")

        // The folder is made, and its screen opened, before VoiceOver is on: with it on, a tap only moves VoiceOver.
        let app = try launch(sendingTheBook: false)
        let row = try makeFolder(named: Self.folder, in: app)
        let button = "Folder settings for \(Self.folder)"
        tap(row, until: app.buttons[button], in: app, what: "the folder's row")

        let record = VoiceOverProbeRecord(place: "folder-settings", budget: VoiceOverProbeUITests.budget)
        turnVoiceOverOffAtTheEnd(service, record: record)
        try turnOn(service, record: record)
        let done = app.buttons["Done"]
        try pressUnderVoiceOver(app.buttons[button], called: button, until: { done.exists }, service: service, record: record)
        // What VoiceOver says as the sheet opens, then every element after the one it opened on.
        var heard = listen(service, record: record, after: "the sheet opened", for: Self.settleSeconds)
        for move in 1...Self.movesThroughTheSheet {
            if let words = record.speech("moveForward \(move) in the sheet", { try service.moveForward() }) { heard.append(words) }
        }
        assertHeard(
            [
                ["Location", "Library Root"], ["Books", "0 books"],
                ["When a book ends"], ["Use the global setting", "selected"], ["Play the book below"], ["Play the book above"], ["Stop"],
                ["Skip finished books"],
            ],
            in: heard
        )

        let above = app.buttons["Play the book above"]
        try pressUnderVoiceOver(above, called: "Play the book above", until: { above.isSelected }, service: service, record: record)
        record.speech("moveBackward from the choice") { try service.moveBackward() }
        let choice = record.speech("moveForward to the choice") { try service.moveForward() }
        assertHeard([["Play the book above", "selected"]], in: [choice ?? ""])
        try assertClosing(returnsVoiceOverTo: button, in: app, service: service, record: record)

        // From the row: its menu is opened with VoiceOver off, since the service has no rotor for the row's actions.
        record.action("disable for the row's menu") { try service.disable() }
        tap(app.navigationBars.buttons.element(boundBy: 0), until: row, in: app, what: "Back")
        row.press(forDuration: 1.5)
        tap(app.buttons["Folder Settings"], until: done, in: app, what: "Folder Settings")
        try turnOn(service, record: record)
        try assertClosing(returnsVoiceOverTo: "\(Self.folder), 0 books", in: app, service: service, record: record)
    }

    /// A feed's settings are Feed Info's, whose sheet the root shows: Done returns VoiceOver to the Feed Settings button
    /// of the feed's folder, and, opened by Feed Info… on the feed's row, to the row.
    func testFeedInfosDoneReturnsToWhatOpenedIt() throws {
        try requireVoiceOver()
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let service = try voiceOverService()
        try requireSound("Typing the feed's address")

        let app = try launchWithTheStandInFeed()
        let row = try subscribeToTheStandInFeed(in: app)
        let button = "Feed settings for \(StandInFeed.title)"
        tap(row, until: app.buttons[button], in: app, what: "the feed's row")

        let record = VoiceOverProbeRecord(place: "feed-settings", budget: VoiceOverProbeUITests.budget)
        turnVoiceOverOffAtTheEnd(service, record: record)
        try turnOn(service, record: record)
        let done = app.buttons["Done"]
        try pressUnderVoiceOver(app.buttons[button], called: button, until: { done.exists }, service: service, record: record)
        try assertClosing(returnsVoiceOverTo: button, in: app, service: service, record: record)

        record.action("disable for the row's menu") { try service.disable() }
        tap(app.navigationBars.buttons.element(boundBy: 0), until: row, in: app, what: "Back")
        row.press(forDuration: 1.5)
        tap(app.buttons["Feed Info…"], until: done, in: app, what: "Feed Info…")
        try turnOn(service, record: record)
        try assertClosing(returnsVoiceOverTo: "\(StandInFeed.title), Feed", in: app, service: service, record: record)
    }

    /// The bar's other buttons with a sheet, New Folder and Sort: Cancel returns VoiceOver to the one pressed.
    func testCancelReturnsVoiceOverToNewFolderAndToSort() throws {
        try requireVoiceOver()
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let service = try voiceOverService()

        let app = try launch(sendingTheBook: false)
        let newFolder = app.buttons["Create new folder"]
        let sort = button(beginning: "Sort books by", in: app)
        XCTAssertTrue(sort.waitForExistence(timeout: Self.patience), "The Library has no Sort:\n\(app.debugDescription)")

        let record = VoiceOverProbeRecord(place: "library-bar", budget: VoiceOverProbeUITests.budget)
        turnVoiceOverOffAtTheEnd(service, record: record)
        try turnOn(service, record: record)
        let cancel = app.buttons["Cancel"]
        for (opener, words) in [(newFolder, "Create new folder"), (sort, "Sort books by")] {
            try pressUnderVoiceOver(opener, called: words, until: { cancel.exists }, service: service, record: record)
            try assertClosing("Cancel", returnsVoiceOverTo: words, in: app, service: service, record: record)
        }
    }
}
