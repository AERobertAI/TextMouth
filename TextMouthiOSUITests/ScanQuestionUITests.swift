import UIKit
import XCTest

/// The questions about a scan's pages, by the words VoiceOver reads.
enum ScanQuestionScreen {
    /// Asked as a scan opens whose text an older TextMouth read (FU98), with its two answers.
    static let readAgain = "Read This Book's Pages Again?"
    static let read = "Read Again"
    static let leave = "Leave As It Is"

    /// Asked when pages came back with less text (B225), with its three answers.
    static let lessText = "Some Pages Came Back With Less Text"
    static let betterPages = "Use Better Pages"
    static let whole = "Use All New Text"
    static let nothing = "Change Nothing"

    /// What each page of the scan is read as; read again, it has the first word alone (`PhoneUITestRecognizer`).
    static let words = "The ferry timetable changes on Monday"
}

extension TextMouthUITestCase {
    /// Launches the app with a scan of two pages that an older TextMouth read,
    /// and returns it with the question its reader asks.
    func openScan(settingsAt section: SettingsSection? = nil) throws -> (app: XCUIApplication, question: XCUIElement) {
        let page = CGRect(x: 0, y: 0, width: 300, height: 400)
        let scan = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            for _ in 1...2 { context.beginPage() }
        }
        let path = try writeFileToSend(named: "Harbour Notice.pdf", data: scan)
        let app = try launch(
            sendingBookAt: path, environment: ["TEXTMOUTH_UI_SCAN": ScanQuestionScreen.words], settingsAt: section
        )
        let question = app.alerts[ScanQuestionScreen.readAgain]
        XCTAssertTrue(question.appears(within: Self.patience), "The scan's reader asked nothing:\n\(app.debugDescription)")
        return (app, question)
    }
}

/// The questions about a scan's pages, asked over the reader and in Settings
/// (FU98, B225): each opens by itself, and its answer closes it and does what
/// it says. Where VoiceOver is then is `PhoneLibraryStorageVoiceOverUITests`'.
/// Nothing here plays or types.
final class ScanQuestionUITests: TextMouthUITestCase {
    /// Presses `answer` in `question`, which closes with it.
    private func press(_ answer: String, in question: XCUIElement, of app: XCUIApplication) {
        question.buttons[answer].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience), "\(answer) left the question open:\n\(app.debugDescription)")
    }

    /// Left as it is, the book is ready to play with the text it has.
    func testAScanLeftAsItIsKeepsItsText() throws {
        let (app, question) = try openScan()
        // A listener hears when Play is available in the second of three sentences.
        let message = "TextMouth will look for missed text on the scanned pages of “Harbour Notice”. "
            + "You can press Play at once. Closing the book stops the check without changing the text."
        // XCTest looks nothing up by a text of more than 128 characters.
        XCTAssertTrue(question.staticTexts.allElementsBoundByIndex.map(\.label).contains(message), question.debugDescription)
        XCTAssertEqual(
            question.buttons.allElementsBoundByIndex.map(\.label).sorted(), [ScanQuestionScreen.leave, ScanQuestionScreen.read].sorted()
        )
        keepScreenshot(of: app, named: "Read a scan again")

        press(ScanQuestionScreen.leave, in: question, of: app)

        XCTAssertTrue(app.buttons["Play"].isHittable, "Play can't be pressed:\n\(app.debugDescription)")
        XCTAssertTrue(try bookContent(in: app).contains(ScanQuestionScreen.words))
    }

    /// Read again, its pages come back with less text: that is asked about
    /// over the reader, and the book has the new text once it is chosen.
    func testPoorerPagesAreTakenOnlyWhenChosen() throws {
        let (app, question) = try openScan()
        press(ScanQuestionScreen.read, in: question, of: app)

        let lessText = app.alerts[ScanQuestionScreen.lessText]
        XCTAssertTrue(lessText.appears(within: Self.patience), "Nothing asked about the poorer pages:\n\(app.debugDescription)")
        XCTAssertEqual(
            lessText.buttons.allElementsBoundByIndex.map(\.label).sorted(),
            [ScanQuestionScreen.nothing, ScanQuestionScreen.whole, ScanQuestionScreen.betterPages].sorted()
        )
        XCTAssertTrue(
            lessText.staticTexts.allElementsBoundByIndex.contains { $0.label.hasPrefix("2 pages of “Harbour Notice” came back") },
            app.debugDescription
        )
        keepScreenshot(of: app, named: "Pages with less text")
        press(ScanQuestionScreen.whole, in: lessText, of: app)

        var text = try bookContent(in: app)
        try Self.repeatUntil(!text.contains("ferry"), atMost: 20) {
            Thread.sleep(forTimeInterval: 0.5)
            text = try bookContent(in: app)
        }
        XCTAssertTrue(text.contains("The") && !text.contains("ferry"), "The book has not the new text: \(text)")
    }

    /// Redo Text Extraction asks the same in Settings as it ends, and Change
    /// Nothing leaves the listener there.
    func testRedoTextExtractionAsksAboutPoorerPages() throws {
        let (app, question) = try openScan(settingsAt: .storage)
        press(ScanQuestionScreen.leave, in: question, of: app)
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        openSettings(in: app)
        let redo = app.alerts[StorageScreen.redoQuestion]
        try pressInSettings(StorageScreen.redoExtraction, until: redo, in: app)
        press(StorageScreen.redoAnswer, in: redo, of: app)

        let lessText = app.alerts[ScanQuestionScreen.lessText]
        XCTAssertTrue(lessText.appears(within: Self.patience), "Settings asked nothing:\n\(app.debugDescription)")
        press(ScanQuestionScreen.nothing, in: lessText, of: app)

        XCTAssertTrue(app.buttons[StorageScreen.redoExtraction].isHittable, "Settings lost its place:\n\(app.debugDescription)")
    }
}
