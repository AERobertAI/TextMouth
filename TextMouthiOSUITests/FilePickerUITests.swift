import XCTest

/// The system's file pickers that the iPhone app opens, each opened and closed in one run of the app (DR27): Attach
/// Transcript…'s, from the reader's Book Actions; Open Book…'s, in the Add to Library sheet; and Set Up Sync…'s, in
/// Settings. SwiftUI is not known to keep two of the system's file dialogs working in one view hierarchy, and DR27 added
/// one, so each is seen to open after the others have been used. (Export Interface Text…'s exporter, beside Sync's
/// picker in Settings, has its own test, `InterfaceTextExportUITests`.)
///
/// A picker is seen by its Cancel: an element labelled Cancel, of any kind, since a document picker in the app's process
/// or another's draws its Cancel as an element that is not always a button. It is closed as a person closes it, by
/// dragging it down from its top, or by its Cancel. Nothing is chosen, so no file is read, copied, or made.
///
/// The app runs in a sandbox of its own (TEXTMOUTH_UI_TEST). Nothing here makes sound or types: the audiobook sent is a
/// silent WAV file, and Play is never pressed.
@MainActor
final class FilePickerUITests: TextMouthUITestCase {
    /// Opens each picker in turn, from the reader, the Library, and Settings, and closes it, finding the control that
    /// opened it again each time.
    func testEachFilePickerOpensAndCloses() throws {
        let book = try writeSilentWAV(named: "Harbour Survey.wav", seconds: 6)
        let app = try launchIntoTheReader(sendingBookAt: book)

        // Attach Transcript…, in the reader's Book Actions.
        let attach = app.buttons["Attach Transcript…"]
        tap(app.buttons["Book Actions"], until: attach, in: app, what: "Book Actions")
        openAndClosePicker(with: attach, in: app, what: "Attach Transcript…")
        XCTAssertTrue(app.buttons["Book Actions"].appears(within: Self.patience), "The reader is gone:\n\(app.debugDescription)")

        // Open Book…, in the Library's Add to Library sheet.
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        let openBook = app.buttons["Open Book…"]
        tap(app.buttons["Add to Library"], until: openBook, in: app, what: "Add to Library")
        openAndClosePicker(with: openBook, in: app, what: "Open Book…")
        XCTAssertTrue(openBook.appears(within: Self.patience), "Closing the picker closed the sheet:\n\(app.debugDescription)")
        // The sheet's own Cancel, the one left now that the picker's has gone.
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(openBook.waitForNonExistence(timeout: Self.patience), "Cancel never closed the sheet:\n\(app.debugDescription)")

        // Set Up Sync…, in Settings' Sync section: with no sandbox folder named, it opens the system's folder picker.
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        let setUp = app.buttons["Set Up Sync…"]
        try scrollToTheRun(from: setUp, through: app.buttons["Join Sync Folder…"], in: app)
        openAndClosePicker(with: setUp, in: app, what: "Set Up Sync…")
        XCTAssertTrue(setUp.appears(within: Self.patience), "Set Up Sync… is gone after its picker closed:\n\(app.debugDescription)")
    }

    // MARK: - Helpers

    /// Every element of `app` labelled Cancel, of any kind.
    private func cancels(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Cancel"))
    }

    /// Looks, about four times a second, until `holds` does, for `timeout` seconds at most, and says whether it did. It
    /// looks on the test's own thread, where every query of the app's elements must be made.
    private func eventually(within timeout: TimeInterval, _ holds: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !holds() {
            guard Date() < deadline else { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return true
    }

    /// Taps `opener`, which opens one of the system's file pickers, and checks that it opened: the screen gained an
    /// element labelled Cancel. Then closes it as a person would, dragging it down from its top, or, if that leaves it,
    /// tapping what it offers as Cancel, the last one that can be tapped first, and checks that it went. `what` names
    /// the picker in a failure and in the screenshot kept of it.
    private func openAndClosePicker(with opener: XCUIElement, in app: XCUIApplication, what: String) {
        let before = cancels(in: app).count
        opener.tap()
        let opened = eventually(within: Self.patience) { cancels(in: app).count > before }
        XCTAssertTrue(opened, "\(what)'s file picker did not open:\n\(app.debugDescription)")
        guard opened else { return }
        keepScreenshot(of: app, named: "\(what)'s file picker")

        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        from.press(forDuration: 0.1, thenDragTo: to)
        /// Whether the picker has gone within `timeout` seconds: no more elements labelled Cancel than before it opened.
        func isClosed(within timeout: TimeInterval) -> Bool {
            eventually(within: timeout) { cancels(in: app).count <= before }
        }
        var closed = isClosed(within: 10)
        let offered = cancels(in: app)
        for index in (0..<offered.count).reversed() where !closed {
            let candidate = offered.element(boundBy: index)
            guard candidate.exists, candidate.isHittable else { continue }
            candidate.tap()
            closed = isClosed(within: 10)
        }
        XCTAssertTrue(closed, "\(what)'s file picker stayed open:\n\(app.debugDescription)")
    }
}
