import XCTest

/// A temporary book on the iPhone, as a person meets it (FR131): its reader says what it is, Back from the paused book
/// leaves nothing in the Library, and Save to Library makes it a book there. The book comes in by the launch's own
/// variable, since no listener has a way in yet.
final class TemporaryBookUITests: TextMouthUITestCase {
    /// The book's row in a Library list begins with these words.
    private static let rowStart = "\(TextMouthUITestCase.bookTitle), by"

    /// Launches with Alice opened as a temporary book, and waits for its reader with the book loaded.
    private func launchIntoATemporaryBook() throws -> XCUIApplication {
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_TEMPORARY_BOOK": Self.bookPath()])
        waitForTheReader(in: app)
        return app
    }

    /// The reader's title begins "Temporary Book", the first thing VoiceOver reads of the screen. The book is unchanged,
    /// so Back closes it without a question, and the Library has no row of it.
    func testTheReaderSaysWhatItIsAndBackLeavesNoBook() throws {
        let app = try launchIntoATemporaryBook()
        let title = app.navigationBars["Temporary Book: \(Self.bookTitle)"]
        XCTAssertTrue(title.appears(within: Self.patience), "The reader doesn't say that the book is temporary:\n\(app.debugDescription)")

        let library = app.navigationBars["Library"]
        tap(app.navigationBars.buttons.element(boundBy: 0), until: library, in: app, what: "Back")
        XCTAssertFalse(app.alerts.firstMatch.exists, "An unchanged book was asked about:\n\(app.debugDescription)")
        XCTAssertFalse(button(beginning: Self.rowStart, in: app).exists, "The Library lists the temporary book:\n\(app.debugDescription)")
    }

    /// Save to Library is the first of the Book Actions. After it the reader shows the same book as the library's, with
    /// its plain title, and the Library lists it.
    func testSaveToLibraryMakesItTheLibrarysBook() throws {
        let app = try launchIntoATemporaryBook()
        let save = app.buttons["Save to Library"]
        tap(button(beginning: "Book Actions", in: app), until: save, in: app, what: "Book Actions")
        let saved = app.navigationBars[Self.bookTitle]
        tap(save, until: saved, in: app, what: "Save to Library")
        waitForTheReader(in: app)
        XCTAssertFalse(app.navigationBars["Temporary Book: \(Self.bookTitle)"].exists, "The saved book still says that it is temporary")

        let library = app.navigationBars["Library"]
        tap(app.navigationBars.buttons.element(boundBy: 0), until: library, in: app, what: "Back")
        XCTAssertTrue(
            button(beginning: Self.rowStart, in: app).appears(within: Self.patience),
            "The Library doesn't list the saved book:\n\(app.debugDescription)"
        )
    }
}
