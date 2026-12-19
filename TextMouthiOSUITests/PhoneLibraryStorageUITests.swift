import XCTest

/// What Settings' Storage section opens on the iPhone (FR91, FR93), by the
/// words VoiceOver reads: `PhoneLibraryStorageUITests` and
/// `PhoneLibraryStorageVoiceOverUITests` press and find these.
enum StorageScreen {
    /// Settings' buttons, by their labels.
    static let findDuplicates = "Find duplicate books"
    static let redoExtraction = "Redo text extraction"
    static let filterPresets = "Filter Presets…"

    /// Find Duplicate Books: its title, its scan button, the button that
    /// deletes the one book selected, and the question that asks first.
    static let finder = "Find Duplicate Books"
    static let scan = "Scan for Duplicates"
    static let deleteSelected = "Delete 1 selected book permanently"
    static let deleteQuestion = "Delete Book Permanently?"
    static let deleteAnswer = "Delete Permanently"

    /// Redo Text Extraction's question and the answer that starts it.
    static let redoQuestion = "Redo Text Extraction?"
    static let redoAnswer = "Re-extract All"

    /// Filter Presets: its title, its two buttons, the second also the title
    /// of its question and the answer that resets, and its first preset, whose
    /// row goes on to say its chain.
    static let presets = "Filter Presets"
    static let addPreset = "Add Preset"
    static let resetPresets = "Reset All to Defaults"
    static let firstPreset = "Remove Rumble"
    /// The titles of a preset's editor, for a new one and for one listed.
    static let newPreset = "New Filter Preset"
    static let editPreset = "Edit Filter Preset"
}

extension TextMouthUITestCase {
    /// Opens Settings from the Library of `app`.
    func openSettings(in app: XCUIApplication) {
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
    }

    /// Swipes Settings, which is showing, to the button labeled `label`, and
    /// presses it until `expected` shows. It looks toward the list's end and
    /// then back toward its start, since the list can stand past the button:
    /// Apple's audit of a sheet tries every text size, and leaves the list
    /// behind it at another place (run 50548322853).
    func pressInSettings(_ label: String, until expected: XCUIElement, in app: XCUIApplication) throws {
        let button = app.buttons[label]
        for towardTheEnd in [true, false] {
            try swipeThroughTheList(of: app, towardTheEnd: towardTheEnd) { button.exists && button.isHittable }
        }
        tap(button, until: expected, in: app, what: label)
    }

    /// Checks that `question` offers Cancel and `answer` alone. Their order
    /// is iOS's own: Cancel comes first where the two are side by side, and
    /// last where longer words or larger text stack them.
    func assertOffersCancel(
        and answer: String, in question: XCUIElement, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(
            question.buttons.allElementsBoundByIndex.map { $0.label }.sorted(), ["Cancel", answer].sorted(),
            "The question's buttons", file: file, line: line
        )
    }

    /// Makes two books by one author, opens Find Duplicate Books, and scans
    /// by author alone, which lists the two as one group; returns their rows.
    /// It types the books, so the caller first asks whether sound is allowed
    /// (`requireSound`).
    func findTwoBooksByOneAuthor(in app: XCUIApplication) throws -> XCUIElementQuery {
        for text in ["Low water came late.", "High water came early."] {
            try addBook(saying: text, byTyping: " Vane", in: app)
        }
        openSettings(in: app)
        try pressInSettings(StorageScreen.findDuplicates, until: app.navigationBars[StorageScreen.finder], in: app)
        press(switch: app.switches["Identical File (MD5)"], expecting: false, in: app)
        press(switch: app.switches["Same Author"], expecting: true, in: app)
        app.buttons[StorageScreen.scan].tap()
        let found = app.staticTexts["1 duplicate group found"]
        XCTAssertTrue(found.waitForExistence(timeout: Self.patience), "The scan did not find the two books:\n\(app.debugDescription)")
        // Both titles are the New Book from Text screen's own, "Paste" and the date.
        return app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Paste 20"))
    }
}

/// Settings' Storage section on the iPhone (FR91, FR93), driven from outside:
/// Find Duplicate Books, Redo Text Extraction's question, and Filter Presets
/// each read in the order VoiceOver meets them, pass the audit, and are left
/// again; a duplicate goes only once its question is answered; and a filter
/// preset is added and deleted.
///
/// The app runs in a sandbox of its own (TEXTMOUTH_UI_TEST), with no book but
/// those a test makes. Nothing here plays; the two tests that type run only
/// where sound is allowed. Where VoiceOver is as each screen closes is
/// `PhoneLibraryStorageVoiceOverUITests`'.
final class PhoneLibraryStorageUITests: TextMouthUITestCase {
    /// What the finder says of a scan that finds nothing.
    private static let nothingFound = "No duplicates found with the selected criteria"

    // MARK: - Library Maintenance

    /// Find Duplicate Books reads its title and Done, the Mac's four
    /// criteria under their heading, the scan button, and the line saying
    /// there has been no scan, and passes the audit. A scan of an empty
    /// library says it found nothing, with nothing to delete. Done returns to
    /// Settings, whose Redo Text Extraction asks first.
    func testTheFinderReadsInOrderAndRedoAsksFirst() throws {
        let app = try launch(sendingTheBook: false)
        openSettings(in: app)
        let finder = app.navigationBars[StorageScreen.finder]
        try pressInSettings(StorageScreen.findDuplicates, until: finder, in: app)

        let criteria = "Match criteria (checked filters are combined):"
        assertOrder([
            StorageScreen.finder, "Done", criteria, "Identical File (MD5)", "Same ISBN", "Same Title", "Same Author",
            StorageScreen.scan, "Check the criteria above, then Scan for Duplicates.",
        ], in: try elementsOfSheet(titled: StorageScreen.finder, in: app))
        // Dynamic Type is reported and not failed, as for Settings (`ScreenOrderUITests.testSettingsPassesTheAudit`).
        try audit(app, screen: "Find Duplicate Books", informing: .dynamicType, accepting: [
            .navigationTitle(StorageScreen.finder), .barItem("Done"), .firstHeader(criteria),
        ])

        app.buttons[StorageScreen.scan].tap()
        XCTAssertTrue(
            app.staticTexts[Self.nothingFound].waitForExistence(timeout: Self.patience), "The scan said nothing:\n\(app.debugDescription)"
        )
        XCTAssertFalse(app.buttons["Delete 0 selected books permanently"].exists, "A delete button is shown with nothing found")
        app.buttons["Done"].tap()
        XCTAssertTrue(finder.waitForNonExistence(timeout: Self.patience), "Done left the finder open:\n\(app.debugDescription)")

        let question = app.alerts[StorageScreen.redoQuestion]
        try pressInSettings(StorageScreen.redoExtraction, until: question, in: app)
        assertOffersCancel(and: StorageScreen.redoAnswer, in: question)
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience), "Cancel left the question up")
    }

    /// Two books by one author are a group. Cancel in the question keeps
    /// both and the selection; the other answer deletes the book selected and
    /// says so, and the one that stays is no group any more. Settings then
    /// counts one book. Types, so it runs only where nobody listens.
    func testADuplicateGoesOnlyOnceTheQuestionIsAnswered() throws {
        try requireSound("Typing the books")
        let app = try launch(sendingTheBook: false)
        let copies = try findTwoBooksByOneAuthor(in: app)
        let copy = copies.element(boundBy: 0)
        try swipeThroughTheList(of: app, towardTheEnd: true) { copy.exists && copy.isHittable }
        press(switch: copy, expecting: true, in: app)

        let delete = app.buttons[StorageScreen.deleteSelected]
        let question = app.alerts[StorageScreen.deleteQuestion]
        try swipeThroughTheList(of: app, towardTheEnd: false) { delete.exists && delete.isHittable }
        tap(delete, until: question, in: app, what: StorageScreen.deleteSelected)
        assertOffersCancel(and: StorageScreen.deleteAnswer, in: question)
        keepScreenshot(of: app, named: "Find Duplicate Books, its question")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience), "Cancel left the question up")
        XCTAssertTrue(delete.exists, "Cancel dropped the selection, or the book:\n\(app.debugDescription)")

        tap(delete, until: question, in: app, what: StorageScreen.deleteSelected)
        question.buttons[StorageScreen.deleteAnswer].tap()
        XCTAssertTrue(
            app.staticTexts[Self.nothingFound].waitForExistence(timeout: Self.patience),
            "The book that stays is still listed as a duplicate:\n\(app.debugDescription)"
        )
        XCTAssertEqual(copies.count, 0, "A row stayed:\n\(app.debugDescription)")
        let outcome = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Deleted “Paste 20", "” permanently.")
        ).firstMatch
        XCTAssertTrue(outcome.exists, "Nothing says which book was deleted:\n\(app.debugDescription)")

        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars[StorageScreen.finder].waitForNonExistence(timeout: Self.patience), "Done left the finder open")
        // Found by its name and its number, since XCUITest can list the name inside the row as an element of its own.
        let oneBook = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ AND value == %@", "Books", "1")
        ).firstMatch
        try swipeThroughTheList(of: app, towardTheEnd: false) { oneBook.exists }
        XCTAssertTrue(oneBook.exists, "Deleting one copy did not leave the other in the library:\n\(app.debugDescription)")
    }

    // MARK: - Filter Presets

    /// Filter Presets reads its title and Done, what the presets are, Add
    /// Preset, Reset All to Defaults, and TextMouth's presets in their order,
    /// and passes the audit. Add Preset opens an empty editor, in order and
    /// audited too, which Cancel closes. Reset All to Defaults asks first.
    /// Done returns to Settings.
    func testFilterPresetsReadInOrderAndResetAsksFirst() throws {
        let app = try launch(sendingTheBook: false)
        openSettings(in: app)
        let presets = app.navigationBars[StorageScreen.presets]
        try pressInSettings(StorageScreen.filterPresets, until: presets, in: app)
        assertOrder([
            StorageScreen.presets, "Done", "Apply Filter lists these in this order.…", StorageScreen.addPreset,
            StorageScreen.resetPresets, "\(StorageScreen.firstPreset)…", "Clearer Voice: …", "Even Out the Level: …",
        ], in: try elementsOfSheet(titled: StorageScreen.presets, in: app))
        try audit(app, screen: "Filter Presets", informing: .dynamicType, accepting: [
            .navigationTitle(StorageScreen.presets), .barItem("Done"),
        ])

        let editor = app.navigationBars[StorageScreen.newPreset]
        tap(app.buttons[StorageScreen.addPreset], until: editor, in: app, what: StorageScreen.addPreset)
        assertOrder(
            [StorageScreen.newPreset, "Cancel", "Save", "Name", "Chain", "Type a chain of filters."],
            in: try elementsOfSheet(titled: StorageScreen.newPreset, in: app)
        )
        try audit(app, screen: "New Filter Preset", informing: .dynamicType, accepting: [
            .navigationTitle(StorageScreen.newPreset), .barItem("Cancel"), .barItem("Save"),
        ])
        app.buttons["Cancel"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: Self.patience), "Cancel left the editor open:\n\(app.debugDescription)")

        let question = app.alerts[StorageScreen.resetPresets]
        tap(app.buttons[StorageScreen.resetPresets], until: question, in: app, what: StorageScreen.resetPresets)
        assertOffersCancel(and: StorageScreen.resetPresets, in: question)
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience), "Cancel left the question up")
        app.buttons["Done"].tap()
        XCTAssertTrue(presets.waitForNonExistence(timeout: Self.patience), "Done left Filter Presets open:\n\(app.debugDescription)")
    }

    /// A preset typed into the editor is listed last, its name and chain in
    /// one row exactly as typed, and its menu deletes it. The line under the
    /// chain says that TextMouth runs it. Types, so it runs only where nobody
    /// listens.
    func testAFilterPresetIsAddedAsTypedAndDeletedFromItsMenu() throws {
        try requireSound("Typing the preset")
        let app = try launch(sendingTheBook: false)
        openSettings(in: app)
        try pressInSettings(StorageScreen.filterPresets, until: app.navigationBars[StorageScreen.presets], in: app)
        let editor = app.navigationBars[StorageScreen.newPreset]
        tap(app.buttons[StorageScreen.addPreset], until: editor, in: app, what: StorageScreen.addPreset)

        let chain = "highpass=f=90,volume=3dB"
        try type("Kitchen", intoFieldLabeled: "Name", in: app)
        // The keyboard is up for the name, so the typing helper would not tap the chain's field, which is tapped here.
        app.textFields["Chain"].tap()
        try type(chain, intoFieldLabeled: "Chain", in: app)
        XCTAssertTrue(
            app.staticTexts["TextMouth's own filters run this chain."].waitForExistence(timeout: Self.patience),
            "The chain typed is not one TextMouth runs:\n\(app.debugDescription)"
        )
        app.buttons["Save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: Self.patience), "Save left the editor open:\n\(app.debugDescription)")

        let added = app.buttons["Kitchen: \(chain)"]
        try swipeThroughTheList(of: app, towardTheEnd: true) { added.exists && added.isHittable }
        XCTAssertTrue(added.exists, "No row for the preset as typed:\n\(app.debugDescription)")
        added.press(forDuration: 1.2)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: Self.patience), "The row's menu has no Delete:\n\(app.debugDescription)")
        delete.tap()
        XCTAssertTrue(added.waitForNonExistence(timeout: Self.patience), "The preset is still listed:\n\(app.debugDescription)")
    }
}
