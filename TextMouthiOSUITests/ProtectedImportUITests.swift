import PDFKit
import UIKit
import XCTest

/// The question the iPhone asks about a book that is protected by a password as it is added (FR107): what its sheet holds and
/// in what order, what a wrong password says, and that its answers work at the largest text too.
///
/// The PDF each test sends is made here, of words written for the tests, and protected by a password of the tests' own.
/// Typing it sounds, so those tests run only on a GitHub runner (`requireSound`).
///
/// The tests named for VoiceOver turn it on, by the probe's rule (`VoiceOverProbeUITests`): each skips unless the probe's
/// variable is 1, which only a run sent by hand with the probe's request key sets.
final class ProtectedImportUITests: TextMouthUITestCase {
    /// The title of the book every test sends, its file's name.
    private static let title = "Harbour Dues"
    /// The password that opens it.
    private static let password = "halyard"
    /// The titles of the two books of the archive the tests of several send.
    private static let batchTitles = [title, "Tide Rolls"]
    /// The heading and the field of the question about both.
    private static let batchHeading = "Unlock 2 protected books"
    private static let batchField = "\(batchHeading), Password"
    /// The question's heading, which names the only protected book being added (Q30).
    private static let heading = "Add “\(title)”"
    /// What a wrong password is answered with.
    private static let refusal = "Wrong password. Try again."
    /// The field as VoiceOver names it when it lands there, and after a wrong password.
    private static let field = "\(heading), Password"
    private static let refusedField = "\(refusal) Password"
    /// The heading and the field of the question a reader asks about a book that came in locked.
    private static let readersHeading = "Unlock “\(title)”"
    private static let readersField = "Password"
    /// How the names of some of the reader's own elements begin, which that question covers.
    private static let covered = ["Play", "Skip forward", "Where Am I", "Book content"]

    /// The question comes up by itself, reads in the order of its answers, and takes Import Locked: the book comes in and
    /// opens as a locked book does, with a question of its own, in the same order and with nothing of the reader behind it.
    ///
    /// Where several views say they are modal, a snapshot of the screen holds only the last of them. An empty view that said
    /// so once hid the reader's question here, though queries and VoiceOver still found it: the question alone may be modal.
    func testTheQuestionReadsInOrderAndImportLockedAddsTheBook() throws {
        let app = try launchSendingAProtectedBook()
        assertOrder(
            [
                Self.heading,
                "This book is protected by a password.",
                Self.field,
                "Show password",
                "Remember this password",
                "Cancel",
                "Import Locked",
                "Unlock",
            ],
            in: try elementsInOrder(of: app)
        )
        keepScreenshot(of: app, named: "A protected book's question")
        importLocked(in: app)
        let lockedReader = try elementsInOrder(of: app)
        assertOrder(
            [
                Self.readersHeading,
                "This book is protected by a password.",
                Self.readersField,
                "Show password",
                "Remember this password",
                "Remove the password from this book",
                "Cancel",
                "Unlock",
            ],
            in: lockedReader
        )
        let behind = lockedReader.map(\.label).filter { Self.isCovered($0) }
        XCTAssertEqual(behind, [], "The reader behind the question can be reached")
        keepScreenshot(of: app, named: "A locked book's question")
    }

    /// The reader's password prompt is an overlay. Escape in its field
    /// must return to the Library just like its Cancel button.
    func testEscapeLeavesTheLockedReader() throws {
        try requireSound("Sending Escape to the password field")
        let app = try launchSendingAProtectedBook()
        importLocked(in: app)
        let heading = app.staticTexts[Self.readersHeading]
        try waitUntilStill(app)
        XCTAssertTrue(heading.exists)
        try pressHardwareEscape()
        XCTAssertTrue(heading.disappears(within: Self.patience), "Escape left the password prompt open")
        XCTAssertTrue(app.navigationBars["Library"].appears(within: Self.patience), "Cancel did not return to the Library")
    }

    /// At the largest text, with the keyboard up, the field is in view, and the question scrolls to each switch and answer:
    /// the sheet's as the book is added, and the reader's own, which has a switch more.
    func testEveryControlIsReachedAtTheLargestText() throws {
        let app = try launchSendingAProtectedBook(textSize: Self.largestText)
        try assertShowsAboveTheKeyboard(app.secureTextFields[Self.field], in: app)
        keepScreenshot(of: app, named: "A protected book's question at the largest text")
        let switches = ["Show password", "Remember this password"].map { app.switches[$0] }
        try assertReachedAboveTheKeyboard(switches + ["Cancel", "Import Locked", "Unlock"].map { app.buttons[$0] }, in: app)

        importLocked(in: app)
        try assertShowsAboveTheKeyboard(app.secureTextFields[Self.readersField], in: app)
        keepScreenshot(of: app, named: "A locked book's question at the largest text")
        let removal = app.switches["Remove the password from this book"]
        try assertReachedAboveTheKeyboard(switches + [removal] + ["Cancel", "Unlock"].map { app.buttons[$0] }, in: app)
    }

    /// What was typed is still there, as dots, after another app was in front. A wrong password keeps the question, with the
    /// reason beside the field and in its name, and the right one closes it and opens the book.
    func testAPasswordSurvivesLeavingTheAppAndAWrongOneSaysWhy() throws {
        try requireSound("Typing a password")
        let app = try launchSendingAProtectedBook()
        try type("mizzen", into: app.secureTextFields[Self.field], named: "password field", in: app)
        press(switch: app.switches["Show password"], expecting: true, in: app)
        XCTAssertTrue(app.textFields[Self.field].appears(within: Self.patience), "Show password showed nothing:\n\(app.debugDescription)")
        XCUIDevice.shared.press(.home)
        _ = app.wait(for: .runningBackground, timeout: 10)
        XCTAssertNotEqual(app.state, .runningForeground, "TextMouth stayed in front")
        app.activate()
        let field = app.secureTextFields[Self.field]
        XCTAssertTrue(field.appears(within: Self.patience), "The password came back in plain text:\n\(app.debugDescription)")
        XCTAssertEqual((field.value as? String)?.count, "mizzen".count, "What was typed is gone")

        try type("\n", into: field, named: "password field", in: app)
        let refused = app.secureTextFields[Self.refusedField]
        XCTAssertTrue(refused.appears(within: Self.patience), "The field doesn't say why:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts[Self.refusal].exists, "No line says why:\n\(app.debugDescription)")
        keepScreenshot(of: app, named: "A protected book's question after a wrong password")

        try type(Self.password + "\n", into: refused, named: "password field", in: app)
        XCTAssertTrue(
            app.staticTexts[Self.heading].disappears(within: Self.patience),
            "The right password never closed the question:\n\(app.debugDescription)"
        )
        // The reader asks again where the simulator's app has no Keychain to remember the password in.
        XCTAssertTrue(
            readersOwnButton(in: app).appears(within: Self.patience) || app.staticTexts[Self.readersHeading].exists,
            "The book never opened:\n\(app.debugDescription)"
        )
    }

    /// VoiceOver hears what the question asks as it comes up, and why a password was refused, wherever iOS puts it (B104).
    func testVoiceOverHearsTheQuestionAndTheRefusal() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "protected-import")
        let app = try launchUnderVoiceOver(service, record: record)
        let atTheQuestion = listen(service, record: record, after: "the question came up", for: 8)
        try typeAWrongPassword(into: app.secureTextFields[Self.field], in: app)
        let atTheRefusal = listen(service, record: record, after: "the refusal", for: 8)
        try type(Self.password + "\n", into: app.secureTextFields[Self.refusedField], named: "password field", in: app)
        // What is heard as the sheet closes and the book opens is only written, for B104, but for one thing: the first
        // launch was closed at the question, and the book that came in again must not be asked for again.
        let afterIt = listen(service, record: record, after: "the right password", for: 12)

        let lines = record.lines.joined(separator: "\n")
        // The marks round the title are left out, since VoiceOver may put its own words in their place.
        XCTAssertTrue(
            atTheQuestion.contains { $0.contains("Add") && $0.contains(Self.title) }, "The question was not heard:\n\(lines)"
        )
        XCTAssertTrue(atTheRefusal.contains { $0.contains("Wrong password") }, "The refusal was not heard:\n\(lines)")
        XCTAssertFalse(afterIt.contains { $0.contains("was stopped") }, "The book that is in is asked for again:\n\(lines)")
    }

    /// Moving through a locked book's question in the reader, VoiceOver meets its controls and never the reader's behind it.
    func testVoiceOverStaysInTheLockedReadersQuestion() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "locked-reader")
        importLocked(in: try launchSendingAProtectedBook())
        try turnOn(service, record: record)
        let heard = (1...14).compactMap { move in record.speech("moveForward \(move)") { try service.moveForward() } }

        let lines = record.lines.joined(separator: "\n")
        XCTAssertTrue(heard.contains { $0.contains("Remember this password") }, "The question was never met:\n\(lines)")
        XCTAssertFalse(heard.contains { Self.isCovered($0) }, "VoiceOver left the question:\n\(lines)")
    }

    /// Walk to Cancel at large text without dragging or dismissing the
    /// keyboard. The list must reveal the actual button in its one row.
    func testVoiceOverBringsCancelAboveTheKeyboard() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "protected-import-scroll")
        let app = try launchSendingAProtectedBook(textSize: Self.largestText)
        try assertShowsAboveTheKeyboard(app.secureTextFields[Self.field], in: app)
        try turnOn(service, record: record)
        XCTAssertNotNil(record.moveForward(service, untilWordsBegin: "Cancel", limit: 14), record.lines.joined(separator: "\n"))
        try assertShowsAboveTheKeyboard(app.buttons["Cancel"], in: app)
        try pressHardwareEscape()
        XCTAssertTrue(app.secureTextFields[Self.field].disappears(within: Self.patience))
    }

    /// With VoiceOver on, a book opened locked puts VoiceOver in its password field as the keyboard comes up, where the app
    /// once froze (B145), so a braille display shows the field: the next element is the one after it. A wrong password is heard
    /// to be refused there, and leaves VoiceOver in the field: the line that says so is the next element then.
    func testVoiceOverLandsInTheLockedReadersField() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "locked-reader-opening")
        let app = try launchUnderVoiceOver(service, record: record)
        try pressUnderVoiceOver(
            app.buttons["Import Locked"], called: "Import Locked", until: { app.staticTexts[Self.readersHeading].exists },
            service: service, record: record
        )
        _ = listen(service, record: record, after: "the locked book opened", for: 8)
        let afterTheField = record.speech("moveForward") { try service.moveForward() }
        record.speech("moveBackward to the field") { try service.moveBackward() }
        try typeAWrongPassword(into: app.secureTextFields[Self.readersField], in: app)
        let atTheRefusal = listen(service, record: record, after: "the refusal", for: 8)
        let afterTheRefusal = record.speech("moveForward after the refusal") { try service.moveForward() }

        let lines = record.lines.joined(separator: "\n")
        XCTAssertEqual(afterTheField?.hasPrefix("Show password"), true, "VoiceOver was not in the field:\n\(lines)")
        XCTAssertTrue(atTheRefusal.contains { $0.contains(Self.refusal) }, "The refusal was not heard:\n\(lines)")
        XCTAssertEqual(afterTheRefusal?.hasPrefix(Self.refusal), true, "The refusal took VoiceOver out of the field:\n\(lines)")
    }

    /// Book Information over the reader of an unlocked protected book has Remove Password… (FU09), which asks first: Cancel
    /// leaves the password on, and Remove Password takes it off. The button then stays, dimmed, and Cancel leaves the sheet.
    func testBookInformationRemovesThePasswordOfAnOpenBook() throws {
        try requireSound("Typing a password")
        let app = try launchSendingAProtectedBook()
        importLocked(in: app)
        try type(Self.password + "\n", into: app.secureTextFields[Self.readersField], named: "password field", in: app)
        XCTAssertTrue(
            app.staticTexts[Self.readersHeading].disappears(within: Self.patience),
            "The right password never closed the question:\n\(app.debugDescription)"
        )
        _ = try openReaderSheet("Book Info", titled: "Book Information", waitingFor: "Cancel", in: app)
        let remove = app.buttons["Remove Password…"]
        try swipeThroughTheList(of: app, towardTheEnd: true) { remove.exists && remove.isHittable }
        XCTAssertTrue(remove.isEnabled, "No Remove Password for an open protected book:\n\(app.debugDescription)")
        keepScreenshot(of: app, named: "Book Information, Remove Password")
        for answer in ["Cancel", "Remove Password"] {
            remove.tap()
            let question = app.alerts.firstMatch
            XCTAssertTrue(question.waitForExistence(timeout: Self.patience), "Nothing asked first:\n\(app.debugDescription)")
            XCTAssertTrue(question.label.hasPrefix("Remove the password from “"), question.label)
            keepScreenshot(of: app, named: "Remove Password, \(answer)")
            question.buttons[answer].tap()
            XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience), "\(answer) left the question up")
            if answer == "Cancel" { XCTAssertTrue(remove.isEnabled, "Cancel took the password off") }
        }
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: remove)], timeout: Self.patience)
        app.navigationBars["Book Information"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Book Information"].disappears(within: Self.patience), "Cancel left the sheet up")
    }

    // MARK: - Several Books

    /// The books an archive brings in locked are asked about once, at the end (FU10): after the archive's own question,
    /// with no Cancel, since they are in the library already, and Import Locked leaves them there, saying Locked.
    func testSeveralLockedBooksAreAskedAboutOnceAndImportLockedKeepsThem() throws {
        let app = try launchSendingTwoProtectedBooks(passwords: [Self.password, Self.password])
        assertOrder(
            [Self.batchHeading, Self.batchField, "Show password", "Remember this password", "Import Locked", "Unlock"],
            in: try elementsInOrder(of: app)
        )
        XCTAssertFalse(app.buttons["Cancel"].exists, "A second way to leave the books locked:\n\(app.debugDescription)")
        keepScreenshot(of: app, named: "The question about several locked books")
        app.buttons["Import Locked"].tap()
        XCTAssertTrue(
            app.staticTexts[Self.batchHeading].waitForNonExistence(timeout: Self.patience),
            "Import Locked left the question up:\n\(app.debugDescription)"
        )
        for title in Self.batchTitles {
            let row = button(beginning: title, in: app)
            XCTAssertTrue(row.appears(within: Self.patience), "\(title) is not in the Library:\n\(app.debugDescription)")
            XCTAssertTrue(row.label.contains("Locked"), row.label)
        }
    }

    /// One password opens what it can and the question says how many, then asks again for the rest; the other password
    /// closes it.
    func testUnlockAsksAgainForTheBooksItDidNotOpen() throws {
        try requireSound("Typing a password")
        let app = try launchSendingTwoProtectedBooks(passwords: [Self.password, "bowline"])
        try type(Self.password + "\n", into: app.secureTextFields[Self.batchField], named: "password field", in: app)
        let again = "Books unlocked: 1 of 2. Try another password, or choose Import Locked."
        XCTAssertTrue(app.staticTexts[again].appears(within: Self.patience), "Nothing says how many opened:\n\(app.debugDescription)")
        keepScreenshot(of: app, named: "The question after one book of two opened")
        // The heading now names the one book left, and the field says why it is still asked.
        let field = app.secureTextFields["\(again) Password"]
        XCTAssertTrue(field.appears(within: Self.patience), "No field for the other password:\n\(app.debugDescription)")
        try type("bowline\n", into: field, named: "password field", in: app)
        XCTAssertTrue(
            field.waitForNonExistence(timeout: Self.patience),
            "The other password left the question up:\n\(app.debugDescription)"
        )
    }

    // MARK: - Helpers

    /// Whether `words`, a label or what VoiceOver said, name one of the reader's elements behind its question.
    private static func isCovered(_ words: String) -> Bool {
        covered.contains { words.hasPrefix($0) }
    }

    /// Launches with the question up and VoiceOver on. A new simulator's keyboard comes up under a page of its own, which a
    /// tap closes only while VoiceOver is off, so a launch before it closes that page.
    @available(iOS 27.0, *)
    private func launchUnderVoiceOver(_ service: XCUIVoiceOverService, record: VoiceOverProbeRecord) throws -> XCUIApplication {
        let before = try launchSendingAProtectedBook()
        try type("m", into: before.secureTextFields[Self.field], named: "password field", in: before)
        try turnOn(service, record: record)
        return try launchSendingAProtectedBook()
    }

    /// Launches the app, sending it the protected book as another app would, and waits for the question about it.
    private func launchSendingAProtectedBook(textSize: String? = nil) throws -> XCUIApplication {
        let app = try launch(sendingBookAt: writeProtectedPDF(), textSize: textSize)
        XCTAssertTrue(
            app.secureTextFields[Self.field].appears(within: Self.patience), "The question never came up:\n\(app.debugDescription)"
        )
        return app
    }

    /// Launches the app, sending it an archive of two books protected by `passwords`, answers the archive's own question
    /// about a folder, and waits for the question about the books.
    private func launchSendingTwoProtectedBooks(passwords: [String]) throws -> XCUIApplication {
        let files = try zip(Self.batchTitles, passwords).map { title, password in
            (name: title + ".pdf", data: try Data(contentsOf: URL(fileURLWithPath: writeProtectedPDF(named: title, password: password))))
        }
        let app = try launch(sendingArchiveOf: files, named: "Harbour Papers.tar")
        let decline = app.buttons["No Thanks"]
        XCTAssertTrue(decline.appears(within: Self.patience), "No question about a folder:\n\(app.debugDescription)")
        decline.tap()
        XCTAssertTrue(
            app.secureTextFields[Self.batchField].appears(within: Self.patience),
            "The question never came up:\n\(app.debugDescription)"
        )
        return app
    }

    /// Presses Import Locked and waits for the book to open as a locked one does: with the reader's own question, whose field
    /// takes the keyboard by itself.
    private func importLocked(in app: XCUIApplication) {
        tap(app.buttons["Import Locked"], until: app.staticTexts[Self.readersHeading], in: app, what: "Import Locked")
        XCTAssertFalse(app.staticTexts[Self.heading].exists, "The question is still up:\n\(app.debugDescription)")
        XCTAssertTrue(app.keyboards.firstMatch.appears(within: Self.patience), "The reader's question raised no keyboard")
    }

    /// Types a wrong password into `field` and waits for the line that refuses it. The field has the keyboard, so nothing is
    /// tapped, and the keys go to it wherever VoiceOver is.
    private func typeAWrongPassword(into field: XCUIElement, in app: XCUIApplication) throws {
        try type("mizzen\n", into: field, named: "password field", in: app)
        XCTAssertTrue(
            app.staticTexts[Self.refusal].appears(within: Self.patience), "The wrong password was not refused:\n\(app.debugDescription)"
        )
    }

    /// Writes a PDF of one page, named `title`, that opens with `password` alone, and returns its path. The page says
    /// the title, so two books are never the same bytes.
    private func writeProtectedPDF(named title: String = ProtectedImportUITests.title, password: String = ProtectedImportUITests.password) throws -> String {
        let plain = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 300)).pdfData { context in
            context.beginPage()
            NSString(string: "\(title): pay the harbour master before noon.").draw(at: CGPoint(x: 20, y: 20), withAttributes: [:])
        }
        let path = try writeFileToSend(named: title + ".pdf", data: plain)
        let document = try XCTUnwrap(PDFDocument(data: plain))
        let options: [PDFDocumentWriteOption: Any] = [.userPasswordOption: password, .ownerPasswordOption: "the tests' own"]
        XCTAssertTrue(document.write(to: URL(fileURLWithPath: path), withOptions: options), "The protected PDF was not written")
        return path
    }
}
