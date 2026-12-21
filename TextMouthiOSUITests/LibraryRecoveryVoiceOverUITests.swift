import XCTest

/// VoiceOver on the iPhone's library index recovery (B98), driven through Xcode 27's `XCUIDevice.shared.voiceOverService`
/// as TL50's probe is: which element VoiceOver is on after a Try Again that fails, once Continue Reading has closed the
/// sheet, over a book that waited for it and over the Library, and after a rebuild and its result's Close. The sheet
/// opens where iOS puts VoiceOver (B104): the log says where that is. `LibraryUITests` reads the words and their order
/// from the accessibility tree, which can't say where VoiceOver is.
///
/// **It turns VoiceOver on**, so it follows the probe's rule to the letter (`VoiceOverProbeUITests`): it skips unless the
/// probe's variable is 1, which only a run sent by hand with the probe's request key sets, on a GitHub runner; it leaves
/// VoiceOver alone when it is on already; and it turns it off in a teardown added before it is turned on. It plays and
/// types nothing.
///
/// Every call is written as it returns, on a line that begins `VOPROBE index-recovery` (`VoiceOverProbeRecord`), so the
/// job's log keeps what VoiceOver said.
final class LibraryRecoveryVoiceOverUITests: TextMouthUITestCase {
    /// How long VoiceOver is listened to after each step, before its place is read: focus is sent about a third of a
    /// second after a sheet changes or has gone.
    private static let listenSeconds: TimeInterval = 4

    /// More moves forward than the recovery sheet has elements, its scroll bar included.
    private static let movesThroughTheSheet = 14

    /// What the record's lines are written under.
    private static let place = "index-recovery"

    /// The button in the Library's notice that brings the sheet back.
    private static let recoveryOptions = "Recovery Options..."

    /// Listens to what VoiceOver says by itself after `step`, then reads where it is, and returns both. The log keeps them.
    ///
    /// The place is read by a move forward and a move back again, since `currentSpeech` gives only the last thing said:
    /// the sheet's heading and its result each come first on their screen, with nothing before them to come back from.
    @available(iOS 27.0, *)
    @discardableResult
    private func readPlace(
        after step: String, service: XCUIVoiceOverService, record: VoiceOverProbeRecord
    ) -> (words: String?, heard: [String]) {
        let heard = listen(service, record: record, after: step, for: Self.listenSeconds)
        record.speech("moveForward to read VoiceOver's place") { try service.moveForward() }
        return (record.speech("moveBackward to read VoiceOver's place") { try service.moveBackward() }, heard)
    }

    /// Fails unless VoiceOver is on the element whose words hold `place` after `step`.
    @available(iOS 27.0, *)
    private func assertVoiceOver(
        isOn place: String,
        after step: String,
        service: XCUIVoiceOverService,
        record: VoiceOverProbeRecord,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let (words, heard) = readPlace(after: step, service: service, record: record)
        XCTAssertEqual(
            words?.contains(place), true,
            "VoiceOver is not on \"\(place)\" after \(step), but on \"\(words ?? "nothing")\". By itself it said: \(heard)",
            file: file, line: line
        )
    }

    /// Moves VoiceOver forward to the sheet's button `name` and presses it until `isDone`. The sheet is longer than the
    /// display: VoiceOver's move scrolls the button into view, as it does for a listener, where a swipe would be
    /// VoiceOver's own gesture.
    @available(iOS 27.0, *)
    private func moveToAndPress(
        _ name: String,
        in app: XCUIApplication,
        until isDone: () -> Bool,
        service: XCUIVoiceOverService,
        record: VoiceOverProbeRecord
    ) throws {
        guard record.moveForward(service, untilWordsBegin: name, limit: Self.movesThroughTheSheet) != nil else {
            throw VoiceOverTestStopped(what: "VoiceOver never reached \(name)", lines: record.lines)
        }
        try pressUnderVoiceOver(app.buttons[name], called: name, until: isDone, service: service, record: record)
    }

    /// Launches the app with an index that can't be read and a book that another app sent, and waits for the sheet.
    private func launchOnTheSheet() throws -> XCUIApplication {
        let app = try launch(sendingBookAt: Self.bookPath(), environment: LibraryUITests.damagedIndex)
        XCTAssertTrue(
            app.staticTexts[LibraryUITests.recoveryTitle].waitForExistence(timeout: Self.patience),
            "The recovery sheet never came:\n\(app.debugDescription)"
        )
        // `launch` has a test end at its first failure. From here on one wrong place hides no other: a whole run on
        // GitHub is the price of each answer.
        continueAfterFailure = true
        return app
    }

    /// Continue Reading on the sheet a launch brings leads to Play in the book that waited under it. Then Back, to the
    /// Library, whose notice has the button that brings the sheet back.
    @available(iOS 27.0, *)
    private func continueReadingAndGoBack(
        in app: XCUIApplication, service: XCUIVoiceOverService, record: VoiceOverProbeRecord
    ) throws {
        let inTheReader = readersOwnButton(in: app)
        try moveToAndPress("Continue Reading", in: app, until: { inTheReader.exists }, service: service, record: record)
        assertVoiceOver(isOn: "Play Button", after: "Continue Reading with a book open", service: service, record: record)
        let options = app.buttons[Self.recoveryOptions], back = app.navigationBars.buttons.element(boundBy: 0)
        try pressUnderVoiceOver(back, called: "Back", until: { options.exists }, service: service, record: record)
    }

    /// Recovery Options in the Library's notice, pressed until the sheet is there again.
    @available(iOS 27.0, *)
    private func reopenTheSheet(in app: XCUIApplication, service: XCUIVoiceOverService, record: VoiceOverProbeRecord) throws {
        let title = app.staticTexts[LibraryUITests.recoveryTitle]
        try pressUnderVoiceOver(
            app.buttons[Self.recoveryOptions], called: "Recovery Options", until: { title.exists }, service: service, record: record
        )
    }

    /// From where iOS puts VoiceOver in the sheet, its choices are ahead, at launch too; a failed Try Again leads to what it
    /// says; and Continue Reading leads to Play in the book that waited, and in the Library to the button that brings the
    /// sheet back.
    func testVoiceOverGoesWhereTryAgainAndContinueReadingLead() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: Self.place)
        // The first launch of a job on GitHub is slow, and with VoiceOver just on it outlasted XCUITest's own wait (run
        // 50580734774). So the app is launched once before VoiceOver is turned on.
        let library = try launch(sendingTheBook: false).navigationBars["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: Self.patience), "No Library at the first launch")

        // On before the launch with the sheet: where VoiceOver lands as the app first shows is a question too.
        try turnOn(service, record: record)
        let app = try launchOnTheSheet()
        readPlace(after: "the launch", service: service, record: record)

        // Moving forward reaches it only from inside the sheet, never from the Library behind it.
        let lastAttempt = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Last attempt'")).firstMatch
        try moveToAndPress("Try Again", in: app, until: { lastAttempt.exists }, service: service, record: record)
        assertVoiceOver(isOn: "Last attempt", after: "a Try Again that failed", service: service, record: record)

        try continueReadingAndGoBack(in: app, service: service, record: record)
        try reopenTheSheet(in: app, service: service, record: record)
        readPlace(after: "Recovery Options", service: service, record: record)
        let title = app.staticTexts[LibraryUITests.recoveryTitle]
        try moveToAndPress("Continue Reading", in: app, until: { !title.exists }, service: service, record: record)
        assertVoiceOver(isOn: "Recovery Options", after: "Continue Reading in the Library", service: service, record: record)
    }

    /// A rebuild leads to its result, whose Close leads to the first book. A test of its own, since one test's time for
    /// calling VoiceOver isn't enough for both.
    func testVoiceOverGoesFromARebuildToItsResultAndTheFirstBook() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: Self.place)
        let app = try launchOnTheSheet()
        try turnOn(service, record: record)
        try continueReadingAndGoBack(in: app, service: service, record: record)
        try reopenTheSheet(in: app, service: service, record: record)

        let rebuild = "Rebuild Library Index"
        let question = app.alerts[rebuild]
        let result = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'The library index was rebuilt'")).firstMatch
        try moveToAndPress(rebuild, in: app, until: { question.exists }, service: service, record: record)
        try pressUnderVoiceOver(
            question.buttons[rebuild], called: "\(rebuild) in its question", until: { result.exists }, service: service, record: record
        )
        assertVoiceOver(isOn: "rebuilt with 1 book", after: "the rebuild", service: service, record: record)
        try pressUnderVoiceOver(app.buttons["Close"], called: "Close", until: { !result.exists }, service: service, record: record)
        assertVoiceOver(isOn: Self.bookTitle, after: "the result's Close", service: service, record: record)
    }
}
