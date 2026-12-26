import XCTest

/// The audio editor on the iPhone, as XCUITest reads it in the simulator
/// (FR53, phases E1 and E2): Edit Audio… on an audiobook's row and in its
/// reader's Book Actions (FR61), the editor's screen in VoiceOver's order
/// with its audit, an edit, the question about unsaved edits as it closes,
/// and an export into a folder.
///
/// **The book.** Each test writes a silent WAV file and sends it to the app
/// as another app would, so the library holds one audiobook in a package of
/// its own, whose audio can be edited.
///
/// **Sound.** The first test, and the one from the reader, press nothing that plays. The others move the
/// cursor, and the editor plays half a second of the audio after a move, so
/// they run only where nobody is listening, as every test that plays does
/// (`requireSound`); the file is silent, but the simulator plays through the
/// Mac's speakers. No test records: Punch In is read, never pressed.
final class AudioEditorUITests: TextMouthUITestCase {
    /// The editor's title: the Mac's window title.
    private static let editorTitle = "Edit Audio: \(TextMouthUITestCase.audiobookTitle)"

    /// Waits for the time display to read `value`.
    private func waitForPosition(_ value: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let position = app.buttons["Position"]
        let reads = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: position)
        XCTAssertEqual(
            XCTWaiter().wait(for: [reads], timeout: Self.patience), .completed,
            "Position reads \"\(position.value ?? "nothing")\", not \"\(value)\"", file: file, line: line
        )
    }

    // MARK: - The Screen

    /// The editor reads its title, Close, the time display with the cursor's time in words, the step, the status
    /// line, then the Mac's commands under the Mac's four headings, Punch In among them (never pressed here: no test
    /// records); it passes the audit; and Close, with nothing edited, returns to the Library at once.
    ///
    /// A hardware keyboard is taken to be connected, so the buttons' hints name their keys (FR111). XCUITest can't read a
    /// hint, but it reads that no name and no value has a key in it.
    func testTheEditorHasItsOrderAndCloses() throws {
        let app = try launchIntoTheEditor(environment: ShortcutKeyNamesUITests.keyboard)

        let elements = try elementsOfSheet(titled: Self.editorTitle, in: app)
        assertOrder([
            Self.editorTitle, "Close", "Position", "Step", "Status",
            "Listen and Move", "Play / Pause", "Stop", "Back One Second", "Forward One Second", "Go to Time…", "Where Am I?",
            "Select and Mark", "Mark In", "Mark Out", "Select All", "Play Selection", "Add Marker", "Markers and Pauses…",
            "Edit", "Undo", "Redo", "Cut", "Copy", "Paste", "Insert Silence…", "Apply Filter…", "Punch In",
            "Save and Export", "Save", "Export…",
        ], in: elements)
        let keyed = elements.filter { element in
            [" + ", "hortcut"].contains { "\(element.label) \(element.value ?? "")".contains($0) }
        }
        XCTAssertTrue(keyed.isEmpty, "A key outside a hint: \(Self.describe(keyed))")
        let position = try XCTUnwrap(elements.first { $0.label == "Position" })
        XCTAssertEqual(position.value, "0 seconds of 6 seconds")
        XCTAssertEqual(elements.first { $0.label == "Step" }?.value, "1 second")
        // The status line is one element, "Status", whose value is the sentence; train 1128-1111's snapshot listed the
        // sentence after the label, so either reading of it is taken.
        let status = "0 seconds of 6 seconds"
        XCTAssertTrue(
            elements.contains { ($0.label == "Status" && $0.value == status) || $0.label == status },
            "The status line does not say \(status): \(Self.describe(elements))"
        )
        // The commands that need a selection, or something to paste, are dimmed without one.
        XCTAssertFalse(app.buttons["Cut"].isEnabled)
        XCTAssertFalse(app.buttons["Paste"].isEnabled)
        XCTAssertTrue(app.buttons["Mark In"].isEnabled)

        // The screen is longer than the phone, so a row may be cut by its edge.
        try audit(
            app, screen: "Audio editor",
            accepting: [.navigationTitle(Self.editorTitle), .barItem("Close")]
                + ["Stop", "Play Selection", "Clear Selection", "Cut", "Copy", "Paste", "Trim to Selection", "Save", "Revert to Original…"]
                .map { Accepted.dimmedButton($0) },
            acceptingTextCutByTheScroll: true
        )

        app.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: Self.patience), "Close did not return to the Library:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Position"].exists)
    }

    /// Exercise the choice sheet inside Apply Filter without playing or
    /// applying anything. Cancel must preserve both the row and its value.
    func testFilterChoiceAndCancelReturnToThePresetRow() throws {
        let app = try launchIntoTheEditor()
        let row = app.buttons["Filter"]
        tap(app.buttons["Apply Filter…"], until: row, in: app, what: "Apply Filter…")
        XCTAssertEqual(row.value as? String, "Remove Rumble")

        let bar = app.navigationBars["Filter"]
        tap(row, until: bar, in: app, what: "Filter")
        assertOrder(["Filter", "Cancel", "Remove Rumble", "Clearer Voice"], in: try elementsOfSheet(titled: "Filter", in: app))
        XCTAssertTrue(app.buttons["Remove Rumble"].isSelected)
        app.buttons["Clearer Voice"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: Self.patience))
        XCTAssertTrue(row.appears(within: Self.patience))
        XCTAssertEqual(row.value as? String, "Clearer Voice")

        tap(row, until: bar, in: app, what: "Filter")
        XCTAssertTrue(app.buttons["Clearer Voice"].isSelected)
        bar.buttons["Cancel"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: Self.patience))
        XCTAssertTrue(row.appears(within: Self.patience))
        XCTAssertEqual(row.value as? String, "Clearer Voice")
    }

    // MARK: - From the Reader

    /// The reader's Book Actions menu offers Edit Audio… for an audiobook, after Export this book (FR61). It closes
    /// the book's reader and opens the same editor as the row's command; Close, with nothing edited, returns to the
    /// Library, where the reader's screen is gone and nothing plays. Nothing here plays: Play is never pressed.
    func testEditAudioInTheReadersBookActionsOpensTheEditor() throws {
        let book = try writeSilentWAV(named: "\(Self.audiobookTitle).wav", seconds: 6)
        let app = try launchIntoTheReader(sendingBookAt: book)

        let command = app.buttons["Edit Audio…"]
        XCTAssertFalse(command.exists, "Edit Audio… is loose on the reader:\n\(app.debugDescription)")
        tap(app.buttons["Book Actions"], until: command, in: app, what: "Book Actions")
        // An audiobook's menu names its settings item differently from a text book's, so only the neighbors are fixed.
        assertOrder(["Search in Book", "Sleep Timer", "Book Info", "Export this book", "Edit Audio…"], in: try elementsInOrder(of: app))
        keepScreenshot(of: app, named: "Book Actions of an audiobook")
        command.tap()

        XCTAssertTrue(
            app.buttons["Position"].waitForExistence(timeout: Self.patience),
            "Edit Audio… in Book Actions never opened the editor:\n\(app.debugDescription)"
        )
        XCTAssertEqual(app.buttons["Position"].value as? String, "0 seconds of 6 seconds")
        _ = try elementsOfSheet(titled: Self.editorTitle, in: app)

        app.buttons["Close"].tap()
        XCTAssertTrue(
            app.navigationBars["Library"].waitForExistence(timeout: Self.patience),
            "Close did not return to the Library:\n\(app.debugDescription)"
        )
        XCTAssertFalse(app.buttons["Position"].exists)
        XCTAssertFalse(app.buttons["Book Actions"].exists, "The reader's screen is still there, with its book closed:\n\(app.debugDescription)")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", Self.audiobookTitle)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No row for the audiobook after the editor:\n\(app.debugDescription)")
    }

    /// Play a little of a silent file so that Continue offers it. The book's own row starts at the top of Folders.
    private func libraryWithContinue() throws -> (XCUIApplication, XCUIElement) {
        try requireSound("Playing a silent file for Continue")
        let book = try writeSilentWAV(named: "\(Self.audiobookTitle).wav", seconds: 60)
        let app = try launchIntoTheReader(sendingBookAt: book)
        try pressPlay(in: app)
        try pressPause(in: app)
        let library = app.navigationBars["Library"]
        tap(app.navigationBars.buttons.element(boundBy: 0), until: library, in: app, what: "Back")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", Self.audiobookTitle)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No row for the audiobook:\n\(app.debugDescription)")
        return (app, row)
    }

    /// Reach the editor through Continue and close it without making an edit.
    private func closeEditorFromContinue(in app: XCUIApplication) {
        let resume = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Continue listening")).firstMatch
        tap(resume, until: app.buttons["Book Actions"], in: app, what: "Continue")
        let command = app.buttons["Edit Audio…"]
        tap(app.buttons["Book Actions"], until: command, in: app, what: "Book Actions")
        command.tap()
        XCTAssertTrue(app.buttons["Position"].waitForExistence(timeout: Self.patience), "The editor never opened:\n\(app.debugDescription)")
        app.buttons["Close"].tap()
    }

    /// A book in a folder, opened from Continue, has no row on the screen the editor returns to: Close shows the folder,
    /// with the book's row (FU28). VoiceOver's focus on that row isn't read here. It types the folder's name.
    func testTheEditorShowsTheFolderOfABookOpenedFromContinue() throws {
        let (app, row) = try libraryWithContinue()
        // The sheet's New Folder... makes the folder and chooses it.
        row.press(forDuration: 1.5)
        let newFolder = app.buttons["New Folder..."]
        tap(app.buttons["Move to Folder..."], until: newFolder, in: app, what: "Move to Folder...")
        let name = app.textFields["Folder name"]
        tap(newFolder, until: name, in: app, what: "New Folder...")
        try type("Shelf", intoFieldLabeled: "Folder name", in: app)
        app.buttons["Create"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: Self.patience), "New Folder never closed:\n\(app.debugDescription)")
        app.buttons["Move"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: Self.patience), "The book never moved:\n\(app.debugDescription)")

        closeEditorFromContinue(in: app)
        XCTAssertTrue(
            app.navigationBars["Shelf"].waitForExistence(timeout: Self.patience), "Close did not show the book's folder:\n\(app.debugDescription)"
        )
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "The folder shows no row for the book:\n\(app.debugDescription)")
    }

    /// The top of Folders and the Reading List have the same empty folder path. The latter has no row to go back to
    /// for a book that isn't on the list (FU28).
    func testTheEditorRevealsAnUnfiledBookOpenedFromContinueAtTheReadingList() throws {
        let (app, row) = try libraryWithContinue()
        showTheReadingList(in: app)
        XCTAssertTrue(row.waitForNonExistence(timeout: Self.patience), "The book is already on the Reading List")

        closeEditorFromContinue(in: app)
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "Close left no book row to focus:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Reading List Options"].exists, "Close left the empty Reading List on screen")
    }

    // MARK: - Editing

    /// Moving, marking In and Out, and Cut: the time display reads each new time, Cut shortens the audio, Undo names
    /// the cut, and Close then asks about the unsaved edits in the Mac's words; Discard returns to the Library. Moves
    /// play half a second of the (silent) audio, so it runs only where nobody listens.
    func testACutAndTheQuestionAboutUnsavedEdits() throws {
        try requireSound("Moving the cursor in the audio editor, which plays half a second")
        let app = try launchIntoTheEditor()

        app.buttons["Forward One Second"].tap()
        waitForPosition("1 second of 6 seconds", in: app)
        app.buttons["Mark In"].tap()
        app.buttons["Forward One Second"].tap()
        app.buttons["Forward One Second"].tap()
        waitForPosition("3 seconds of 6 seconds", in: app)
        app.buttons["Mark Out"].tap()
        let cut = app.buttons["Cut"]
        let canCut = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: cut)
        XCTAssertEqual(XCTWaiter().wait(for: [canCut], timeout: Self.patience), .completed, "Cut stayed dimmed with a selection:\n\(app.debugDescription)")
        cut.tap()

        waitForPosition("1 second of 4 seconds", in: app)
        XCTAssertTrue(app.buttons["Undo Cut 2 Seconds"].waitForExistence(timeout: Self.patience), "Undo does not name the cut:\n\(app.debugDescription)")
        let afterTheCut = try elementsInOrder(of: app)
        XCTAssertTrue(
            afterTheCut.contains { $0.label == "Last message" },
            "No line repeats the last announcement: \(Self.describe(afterTheCut))"
        )

        // Escape belongs to Close on the phone. Keeping the edit must
        // leave the shortened audio and its Undo command in place.
        let discard = app.buttons["Discard"]
        try pressHardwareEscape()
        XCTAssertTrue(discard.appears(within: Self.patience), "Escape did not ask about the cut:\n\(app.debugDescription)")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(discard.waitForNonExistence(timeout: Self.patience))
        waitForPosition("1 second of 4 seconds", in: app)
        XCTAssertTrue(app.buttons["Undo Cut 2 Seconds"].exists)

        app.buttons["Close"].tap()
        XCTAssertTrue(discard.waitForExistence(timeout: Self.patience), "Close did not ask about the unsaved edits:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Save"].exists)
        XCTAssertTrue(app.buttons["Cancel"].exists)
        XCTAssertTrue(app.staticTexts["Save the edits to “\(Self.audiobookTitle)”?"].exists, "The question is not the Mac's:\n\(app.debugDescription)")
        discard.tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: Self.patience), "Discard did not return to the Library:\n\(app.debugDescription)")
    }

    // MARK: - The Sheets

    /// Go to Time… opens the Mac's question as a phone's sheet, with its heading, its field in view above the keyboard,
    /// and its buttons, which fits the phone's width (the audit finds nothing cut, and every element described), and
    /// Cancel returns to the editor. The sheet is the Mac's own view, so its buttons are the system's size and tint: its
    /// contrast, hit regions, and Dynamic Type are not audited here.
    func testGoToTimeOpensItsSheet() throws {
        let app = try launchIntoTheEditor()

        app.buttons["Go to Time…"].tap()
        XCTAssertTrue(app.textFields["Time"].waitForExistence(timeout: Self.patience), "Go to Time… opened no field:\n\(app.debugDescription)")
        let elements = try elementsInOrder(of: app)
        assertOrder(["Go to Time", "Time", "Cancel", "Go"], in: elements)
        try assertShowsAboveTheKeyboard(app.textFields["Time"], in: app)
        try audit(app, screen: "Audio editor, Go to Time", types: [.textClipped, .sufficientElementDescription], accepting: [.clippedField("Time")])

        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.textFields["Time"].waitForNonExistence(timeout: Self.patience), "Cancel left the sheet open")
        XCTAssertTrue(app.buttons["Position"].exists)
    }

    /// A marker's new name is kept by Save Name alone: Cancel, in the same row of the list, leaves the marker as it was. The
    /// field, opened again, holds the name the marker has. The name is typed, which sounds.
    func testCancelLeavesAMarkersNameAsItWas() throws {
        try requireSound("Typing a marker's name")
        let app = try launchIntoTheEditor()
        app.buttons["Add Marker"].tap()
        let rename = app.buttons["Rename Marker 1"]
        let field = app.textFields["Name Marker 1"]
        tap(app.buttons["Markers and Pauses…"], until: rename, in: app, what: "Markers and Pauses…")
        for (button, keepsTheName) in [("Cancel", false), ("Save Name", true)] {
            tap(rename, until: field, in: app, what: "Rename Marker 1")
            try type("Buoy", into: field, named: "marker's name field", in: app)
            app.buttons[button].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: Self.patience), "\(button) left the field open:\n\(app.debugDescription)")
            tap(rename, until: field, in: app, what: "Rename Marker 1")
            let name = field.value as? String
            XCTAssertEqual(name == "Buoy", keepsTheName, "After \(button) the marker's name is \"\(name ?? "")\"")
        }
    }

    // MARK: - Export

    /// Export… exports the audio into the folder the launch names, under the book's name, as a new file, and the
    /// editor says so on its last-message line. Exporting again writes a second file, never over the first.
    /// A third export uses a different format chosen in the sheet. Nothing plays.
    func testExportWritesANewFileIntoTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("editor-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let app = try launchIntoTheEditor(seconds: 2, environment: ["TEXTMOUTH_EXPORT_TO": folder.path])

        for expected in [1, 2, 3] {
            // Tried again if the last sheet was still leaving. The sheet's own Export… is the one after its Cancel.
            let cancel = app.buttons["Cancel"]
            tap(app.buttons["Export…"].firstMatch, until: cancel, in: app, what: "Export…")
            if expected == 3 {
                // A label change alone cannot prove the export uses this choice.
                let row = app.buttons["Format"]
                try waitForValue("M4A (AAC)", of: row, in: app)
                let bar = app.navigationBars["Format"]
                tap(row, until: bar, in: app, what: "Format")
                XCTAssertTrue(app.buttons["M4A (AAC)"].isSelected)
                app.buttons["WAV"].tap()
                XCTAssertTrue(bar.waitForNonExistence(timeout: Self.patience))
                try waitForValue("WAV", of: row, in: app)
            }
            // The editor's own Export… is still in the tree under the sheet, and can't be touched there (train
            // 1128-1429): the sheet's is the one that can.
            let exports = app.buttons.matching(NSPredicate(format: "label == %@", "Export…")).allElementsBoundByIndex
            let inSheet = try XCTUnwrap(exports.first { $0.isHittable }, "No Export… in the sheet can be pressed:\n\(app.debugDescription)")
            inSheet.tap()
            // Written once the progress sheet has gone and the file is there.
            let written = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).count == expected
            }, object: nil)
            XCTAssertEqual(XCTWaiter().wait(for: [written], timeout: Self.patience), .completed, "Export \(expected) wrote no new file")
            XCTAssertTrue(cancel.waitForNonExistence(timeout: Self.patience), "The Export sheet stayed open")
        }

        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(files.count, 3)
        XCTAssertTrue(files.allSatisfy { $0.hasPrefix(Self.audiobookTitle) }, "\(files)")
        XCTAssertTrue(files.contains { $0.hasPrefix("\(Self.audiobookTitle) 2.") }, "The second export was not numbered: \(files)")
        // The renderer can create a file before it finishes writing it.
        let wave = try XCTUnwrap(files.first { $0.hasSuffix(".wav") }, "No WAV export in \(files)")
        try waitForValue("Exported “\(wave)”.", of: app.descendants(matching: .any)["Last message"], in: app)
        // Read only the file signature. No audio framework or playback is needed.
        let file = try FileHandle(forReadingFrom: folder.appendingPathComponent(wave))
        defer { try? file.close() }
        let header = try XCTUnwrap(file.read(upToCount: 12))
        XCTAssertEqual(Data(header.prefix(4)), Data("RIFF".utf8))
        XCTAssertEqual(Data(header.suffix(4)), Data("WAVE".utf8))
    }
}

// MARK: - Into the Editor

extension TextMouthUITestCase {
    /// The title of the silent audiobook the editor is opened with, its file's name without the extension.
    static let audiobookTitle = "Harbour Survey"

    /// Launches with a silent audiobook of `seconds` seconds sent to the app, leaves the reader it opens in for the
    /// Library, and opens the editor from the row's Edit Audio…, waiting for its time display. `environment` is added
    /// to the launch's.
    func launchIntoTheEditor(seconds: Int = 6, environment: [String: String] = [:]) throws -> XCUIApplication {
        let book = try writeSilentWAV(named: "\(Self.audiobookTitle).wav", seconds: seconds)
        let app = try launchIntoTheReader(sendingBookAt: book, environment: environment)
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", Self.audiobookTitle)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No row for the audiobook:\n\(app.debugDescription)")

        // Held down, the row offers its commands, and Edit Audio… is one of them.
        row.press(forDuration: 1.5)
        let command = app.buttons["Edit Audio…"]
        XCTAssertTrue(command.waitForExistence(timeout: Self.patience), "The row's menu has no Edit Audio…:\n\(app.debugDescription)")
        command.tap()
        XCTAssertTrue(
            app.buttons["Position"].waitForExistence(timeout: Self.patience),
            "The editor never opened:\n\(app.debugDescription)"
        )
        return app
    }
}
