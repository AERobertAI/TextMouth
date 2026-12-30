import XCTest

/// What Settings' Storage section opens on the iPhone (FR91, FR93), by the
/// words VoiceOver reads: `PhoneLibraryStorageUITests` and
/// `PhoneLibraryStorageVoiceOverUITests` press and find these.
enum StorageScreen {
    /// Settings' buttons, by their labels.
    static let findDuplicates = "Find duplicate books"
    static let redoExtraction = "Redo text extraction"
    static let rebuild = "Rebuild TextMouth directory"
    static let rebuildQuestion = "Rebuild Directory"
    static let rebuildAnswer = "Rebuild"
    static let filterPresets = "Filter Presets…"
    /// The heading over the maintenance commands.
    static let maintenance = "Library Maintenance"

    /// Find Duplicate Books: its title, its scan button, the button that
    /// deletes the one book selected, and the question that asks first.
    static let finder = "Find Duplicate Books"
    static let scan = "Scan for Duplicates"
    static let deleteSelected = "Remove 1 book from the library"
    static let deleteQuestion = "Remove Book?"
    static let deleteAnswer = "Remove"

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

    /// Goes back from Settings to the Library, and leaves the app there for the next test that only reads (`handBack(_:on:)`).
    /// When Settings opens again it starts at the section requested at launch, or at the top.
    func leaveSettings(in app: XCUIApplication) {
        app.navigationBars["Settings"].buttons.element(boundBy: 0).tap()
        handBack(app, on: .emptyLibrary)
    }

    /// Swipes Settings, which is showing, until `isDone`: toward the list's
    /// end, and then back toward its start, since the list can stand past
    /// what is looked for. Apple's audit of a sheet tries every text size,
    /// and leaves the list behind it at another place (run 50548322853).
    func swipeThroughSettings(of app: XCUIApplication, until isDone: () -> Bool) throws {
        for towardTheEnd in [true, false] {
            try swipeThroughTheList(of: app, towardTheEnd: towardTheEnd, until: isDone)
        }
    }

    /// Swipes Settings, which is showing, to `row`, wherever the list stands, until all of it is clear of the bar.
    func swipeSettings(to row: XCUIElement, in app: XCUIApplication) throws {
        try swipeThroughSettings(of: app) { row.exists && row.isHittable }
        try scrollToTheRun(from: row, through: row, in: app)
    }

    /// Swipes Settings, which is showing, to the button labeled `label`, and
    /// presses it until `expected` shows.
    func pressInSettings(_ label: String, until expected: XCUIElement, in app: XCUIApplication) throws {
        let button = app.buttons[label]
        try swipeSettings(to: button, in: app)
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

    /// Makes two books by one author and opens Find Duplicate Books. It types
    /// the books, so the caller first asks whether sound is allowed
    /// (`requireSound`).
    func openTheFinderWithTwoBooksByOneAuthor(in app: XCUIApplication) throws {
        for text in ["Low water came late.", "High water came early."] {
            try addBook(saying: text, byTyping: " Vane", in: app)
        }
        openSettings(in: app)
        try pressInSettings(StorageScreen.findDuplicates, until: app.navigationBars[StorageScreen.finder], in: app)
    }

    /// Scans by author alone in Find Duplicate Books, which lists those two
    /// books as one group; returns their rows.
    func scanByAuthor(in app: XCUIApplication) -> XCUIElementQuery {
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
/// Find Duplicate Books and Filter Presets read in the order VoiceOver meets
/// them and pass the audit; a duplicate goes only once its question is
/// answered; Redo Text Extraction and Reset All to Defaults ask first; and a
/// filter preset is added and deleted.
///
/// Each test starts Settings at Storage, in a sandbox of its own
/// (TEXTMOUTH_UI_TEST) with no book but those the test makes.
/// Nothing here plays. Tests that type run only where sound is
/// allowed. Where VoiceOver is as each screen closes is
/// `PhoneLibraryStorageVoiceOverUITests`'.
final class PhoneLibraryStorageUITests: TextMouthUITestCase {
    // MARK: - Library Maintenance

    /// Hiding a notice leaves its failure available in Settings. The
    /// sandbox stands in for a full disk whose next save will succeed.
    func testRetrySavingAfterDismissingTheLibraryNotice() throws {
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_UNSAVED_BOOK": "Invoices"], settingsAt: .storage)
        let dismiss = app.buttons["Dismiss the notice about changes to books"]
        XCTAssertTrue(dismiss.appears(within: Self.patience))
        dismiss.tap()
        XCTAssertTrue(dismiss.disappears(within: Self.patience))
        openSettings(in: app)
        let retry = app.buttons["Retry Saving"]
        try swipeSettings(to: retry, in: app)
        let detail = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Changes to “Invoices” could not be saved")).firstMatch
        XCTAssertTrue(detail.exists, "Settings did not name the dismissed failure")
        retry.tap()
        XCTAssertTrue(retry.disappears(within: Self.patience), "Retry did not settle the save")
        XCTAssertFalse(detail.exists, "Settings still reports the saved book")
    }

    /// Find Duplicate Books reads its title and Done, the Mac's four
    /// criteria under their heading, the scan button, and the line saying
    /// there has been no scan, and passes the audit. Two books by one author
    /// are a group. Cancel in the question keeps both and the selection; the
    /// other answer deletes the book selected and says so, and with the one
    /// that stays nothing is found, and there is nothing to delete. Settings
    /// then counts one book. Rebuild keeps the removed copy recoverable,
    /// and both Rebuild and Redo Text Extraction ask first.
    func testADuplicateGoesOnlyOnceTheQuestionIsAnswered() throws {
        try requireSound("Typing the books")
        let app = try launch(sendingBookAt: nil, settingsAt: .storage)
        try openTheFinderWithTwoBooksByOneAuthor(in: app)
        let criteria = "Match criteria (checked filters are combined):"
        assertOrder([
            StorageScreen.finder, "Done", criteria, "Identical File (MD5)", "Same ISBN", "Same Title", "Same Author",
            StorageScreen.scan, "Check the criteria above, then Scan for Duplicates.",
        ], in: try elementsOfSheet(titled: StorageScreen.finder, in: app))
        // Dynamic Type is reported and not failed, as for Settings (`ScreenOrderUITests.testSettingsPassesTheAudit`).
        try audit(app, screen: "Find Duplicate Books", informing: .dynamicType, accepting: [
            .navigationTitle(StorageScreen.finder), .barItem("Done"), .firstHeader(criteria),
        ])

        let copies = scanByAuthor(in: app)
        let copy = copies.element(boundBy: 0)
        try swipe(to: copy, towardTheEnd: true, in: app)
        press(switch: copy, expecting: true, in: app)
        let delete = app.buttons[StorageScreen.deleteSelected]
        let question = app.alerts[StorageScreen.deleteQuestion]
        try swipe(to: delete, towardTheEnd: false, in: app)
        tap(delete, until: question, in: app, what: StorageScreen.deleteSelected)
        assertOffersCancel(and: StorageScreen.deleteAnswer, in: question)
        keepScreenshot(of: app, named: "Find Duplicate Books, its question")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience), "Cancel left the question up")
        XCTAssertTrue(delete.exists, "Cancel dropped the selection, or the book:\n\(app.debugDescription)")

        tap(delete, until: question, in: app, what: StorageScreen.deleteSelected)
        question.buttons[StorageScreen.deleteAnswer].tap()
        XCTAssertTrue(
            app.staticTexts["No duplicates found with the selected criteria"].appears(within: Self.patience),
            "The book that stays is still listed as a duplicate:\n\(app.debugDescription)"
        )
        // Waited for, since the list may still be drawing the rows away as the line above comes in.
        XCTAssertTrue(copies.firstMatch.waitForNonExistence(timeout: Self.patience), "A row stayed:\n\(app.debugDescription)")
        let outcome = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Moved “Paste 20", "” to Recently Deleted.")
        ).firstMatch
        XCTAssertTrue(outcome.exists, "Nothing says which book was deleted:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Remove 0 books from the library"].exists, "A delete button is shown with nothing found")

        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars[StorageScreen.finder].disappears(within: Self.patience), "Done left the finder open")
        // Found by its name and its number, since XCUITest can list the name inside the row as an element of its own.
        let oneBook = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ AND value == %@", "Books", "1")
        ).firstMatch
        try swipeThroughSettings(of: app) { oneBook.exists }
        XCTAssertTrue(oneBook.exists, "Deleting one copy did not leave the other in the library:\n\(app.debugDescription)")

        // Rebuilding reconciles packages. It must never take the deleted
        // copy as an unlisted book or leave nothing to recover below.
        let rebuild = app.alerts[StorageScreen.rebuildQuestion]
        let done = app.staticTexts["Done. 1 book in library."]
        try pressInSettings(StorageScreen.rebuild, until: rebuild, in: app)
        assertOffersCancel(and: StorageScreen.rebuildAnswer, in: rebuild)
        rebuild.buttons["Cancel"].tap()
        XCTAssertTrue(rebuild.disappears(within: Self.patience))
        XCTAssertFalse(done.exists, "Cancel rebuilt the directory")
        try pressInSettings(StorageScreen.rebuild, until: rebuild, in: app)
        rebuild.buttons[StorageScreen.rebuildAnswer].tap()
        XCTAssertTrue(rebuild.disappears(within: Self.patience))
        try swipeSettings(to: done, in: app)
        XCTAssertTrue(done.exists, "Rebuild changed the count or failed to finish")

        // The copy is still recoverable. Even the bulk action must ask,
        // and cancelling it must leave the book ready to restore.
        let deleted = app.navigationBars["Recently Deleted"]
        try pressInSettings("Recently Deleted", until: deleted, in: app)
        let menu = app.buttons["More"]
        let eraseAll = app.buttons["Delete All Permanently…"]
        tap(menu, until: eraseAll, in: app, what: "More")
        let finalQuestion = app.alerts["Delete Permanently?"]
        tap(eraseAll, until: finalQuestion, in: app, what: "Delete All Permanently")
        assertOffersCancel(and: "Delete Permanently", in: finalQuestion)
        finalQuestion.buttons["Cancel"].tap()
        XCTAssertTrue(finalQuestion.disappears(within: Self.patience))
        let recover = app.buttons["Recover All"]
        tap(menu, until: recover, in: app, what: "More")
        tap(recover, until: app.staticTexts["No recently deleted books."], in: app, what: "Recover All")
        app.buttons["Close"].tap()
        XCTAssertTrue(deleted.disappears(within: Self.patience))
        let restored = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ AND value == %@", "Books", "2")
        ).firstMatch
        try swipeThroughSettings(of: app) { restored.exists }
        XCTAssertTrue(restored.exists, "The copy did not return to the library")

        let redo = app.alerts[StorageScreen.redoQuestion]
        try pressInSettings(StorageScreen.redoExtraction, until: redo, in: app)
        assertOffersCancel(and: StorageScreen.redoAnswer, in: redo)
        redo.buttons["Cancel"].tap()
        XCTAssertTrue(redo.disappears(within: Self.patience), "Cancel left the question up")
    }

    // MARK: - Filter Presets

    /// Filter Presets reads its title and Done, what the presets are, Add
    /// Preset, Reset All to Defaults, and TextMouth's presets in their order,
    /// and passes the audit, as does the empty editor that Add Preset opens.
    /// The line under a chain typed there says that TextMouth runs it. The
    /// preset is listed last, its name and chain in one row exactly as typed,
    /// and its menu deletes it. Reset All to Defaults asks first. Done
    /// returns to Settings.
    func testAFilterPresetIsAddedAsTypedAndDeletedFromItsMenu() throws {
        try requireSound("Typing the preset")
        let app = try launch(sendingBookAt: nil, settingsAt: .storage)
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
        // Filter syntax needs straight quotes. Check both the keyboard's
        // result and the saved preset's label, even on a fresh phone (B132).
        let chain = "highpass=f=90,volume='3dB'"
        try type("Kitchen", intoFieldLabeled: "Name", in: app)
        // The keyboard is up for the name, so the typing helper would not tap the chain's field, which is tapped here.
        app.textFields["Chain"].tap()
        try type(chain, intoFieldLabeled: "Chain", in: app)
        XCTAssertEqual(app.textFields["Chain"].value as? String, chain)
        XCTAssertTrue(
            app.staticTexts["TextMouth's own filters run this chain."].appears(within: Self.patience),
            "The chain typed is not one TextMouth runs:\n\(app.debugDescription)"
        )
        app.buttons["Save"].tap()
        XCTAssertTrue(editor.disappears(within: Self.patience), "Save left the editor open:\n\(app.debugDescription)")

        let added = app.buttons["Kitchen: \(chain)"]
        try swipe(to: added, towardTheEnd: true, in: app)
        added.press(forDuration: 1.2)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.appears(within: Self.patience), "The row's menu has no Delete:\n\(app.debugDescription)")
        delete.tap()
        XCTAssertTrue(added.waitForNonExistence(timeout: Self.patience), "The preset is still listed:\n\(app.debugDescription)")

        let reset = app.buttons[StorageScreen.resetPresets]
        let question = app.alerts[StorageScreen.resetPresets]
        try swipe(to: reset, towardTheEnd: false, in: app)
        tap(reset, until: question, in: app, what: StorageScreen.resetPresets)
        assertOffersCancel(and: StorageScreen.resetPresets, in: question)
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.disappears(within: Self.patience), "Cancel left the question up")
        app.buttons["Done"].tap()
        XCTAssertTrue(presets.waitForNonExistence(timeout: Self.patience), "Done left Filter Presets open:\n\(app.debugDescription)")
    }
}
