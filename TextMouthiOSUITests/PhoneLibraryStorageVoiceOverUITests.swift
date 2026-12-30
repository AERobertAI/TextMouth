import XCTest

/// VoiceOver in what Settings' Storage section opens (FR91, FR93), driven
/// through Xcode 27's `XCUIDevice.shared.voiceOverService` as TL50's probe is:
/// where it is each time a question or a sheet closes, and that what was done
/// is heard. A duplicate that is deleted takes the delete button with it, so
/// VoiceOver goes to the scan button instead of nowhere.
///
/// **It turns VoiceOver on**, so it follows the probe's rule to the letter
/// (`VoiceOverProbeUITests`): it skips unless the probe's variable is 1, which
/// only a run sent by hand with the probe's request key sets, on a GitHub
/// runner; it leaves VoiceOver alone when it is on already; and it turns it
/// off in a teardown added before it is turned on. It plays nothing, and
/// types the two books before VoiceOver is on.
///
/// Every call is written as it returns, on a line that begins
/// `VOPROBE duplicates`, `VOPROBE not-imported`, `VOPROBE presets`,
/// `VOPROBE redo`, `VOPROBE rebuild`, `VOPROBE scan`, or `VOPROBE scan-redo`
/// (`VoiceOverProbeRecord`). The service has no rotor, so the actions of a
/// duplicate's row and of a preset's row stay hand checks.
final class PhoneLibraryStorageVoiceOverUITests: TextMouthUITestCase {
    /// How long VoiceOver is listened to after each press. Focus is sent
    /// about a third of a second after the change, and what there is to say
    /// waits behind VoiceOver's reading of the control it lands on, whose
    /// hint alone takes some seconds. Words that the landing cut off come
    /// later still, when they are said again (B100).
    private static let listenSeconds: TimeInterval = 12

    // MARK: - Turning VoiceOver On

    /// Skips the test where nobody asked for VoiceOver by hand, or where it
    /// is on already. Asked before the app is launched.
    @available(iOS 27.0, *)
    private func skipUnlessVoiceOverMayStart() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] == "1", VoiceOverProbeUITests.skipReason
        )
        try XCTSkipIf(XCUIDevice.shared.voiceOverService.isEnabled, VoiceOverProbeUITests.alreadyOnReason)
    }

    /// Turns VoiceOver on until the test ends, and returns the record of
    /// what it says at `place`. The screen is opened first: with VoiceOver
    /// on, a tap only moves VoiceOver. From here on a failure doesn't stop
    /// the test, so that one wrong place hides no other; a press that never
    /// takes still does.
    @available(iOS 27.0, *)
    private func turnOnVoiceOver(at place: String) throws -> VoiceOverProbeRecord {
        let service = XCUIDevice.shared.voiceOverService
        let record = VoiceOverProbeRecord(place: place, budget: VoiceOverProbeUITests.budget)
        turnVoiceOverOffAtTheEnd(service, record: record)
        continueAfterFailure = true
        guard record.action("enable", { try service.enable() }) else {
            throw VoiceOverTestStopped(what: "VoiceOver did not start", lines: record.lines)
        }
        return record
    }

    // MARK: - Pressing

    /// Presses `element` under VoiceOver until `isDone`.
    @available(iOS 27.0, *)
    private func press(_ element: XCUIElement, called name: String, until isDone: () -> Bool, record: VoiceOverProbeRecord) throws {
        try pressUnderVoiceOver(element, called: name, until: isDone, service: XCUIDevice.shared.voiceOverService, record: record)
    }

    /// Presses `element` until `isDone`, and fails unless VoiceOver is then
    /// on the element whose words hold `place`. Returns what VoiceOver said by
    /// itself after the press. Its place is read by a move back and a move
    /// forward again, since `currentSpeech` gives only the last thing said,
    /// which may be an announcement.
    @available(iOS 27.0, *)
    @discardableResult
    private func press(
        _ element: XCUIElement,
        called name: String,
        until isDone: () -> Bool,
        leavesVoiceOverOn place: String,
        record: VoiceOverProbeRecord,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> [String] {
        let service = XCUIDevice.shared.voiceOverService
        try press(element, called: name, until: isDone, record: record)
        let heard = listen(service, record: record, after: name, for: Self.listenSeconds)
        record.speech("moveBackward to read VoiceOver's place") { try service.moveBackward() }
        let words = record.speech("moveForward to read VoiceOver's place") { try service.moveForward() }
        XCTAssertEqual(
            words?.contains(place), true,
            "VoiceOver is not on \"\(place)\" after \(name):\n\(record.lines.joined(separator: "\n"))", file: file, line: line
        )
        return heard
    }

    // MARK: - The Tests

    /// Find Duplicate Books, with two books by one author found and one
    /// selected: Cancel in the question returns VoiceOver to the delete
    /// button. The other answer takes it to the scan button, since the delete
    /// button goes with the last group, and the outcome is heard. Done
    /// returns it to Settings' button.
    func testTheDuplicateFinderKeepsVoiceOversPlace() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        try requireSound("Typing the books")
        let app = try launch(sendingTheBook: false)
        try openTheFinderWithTwoBooksByOneAuthor(in: app)
        let copy = scanByAuthor(in: app).element(boundBy: 0)
        try swipe(to: copy, towardTheEnd: true, in: app)
        press(switch: copy, expecting: true, in: app)
        let delete = app.buttons[StorageScreen.deleteSelected]
        try swipe(to: delete, towardTheEnd: false, in: app)

        let record = try turnOnVoiceOver(at: "duplicates")
        let question = app.alerts[StorageScreen.deleteQuestion]
        try press(delete, called: "the delete button", until: { question.exists }, record: record)
        try press(
            question.buttons["Cancel"], called: "Cancel", until: { !question.exists },
            leavesVoiceOverOn: StorageScreen.deleteSelected, record: record
        )
        try press(delete, called: "the delete button again", until: { question.exists }, record: record)
        let heard = try press(
            question.buttons[StorageScreen.deleteAnswer], called: StorageScreen.deleteAnswer, until: { !question.exists },
            leavesVoiceOverOn: StorageScreen.scan, record: record
        )
        // Only the outcome says the book moved to Recently Deleted.
        XCTAssertTrue(heard.contains { $0.contains("to Recently Deleted") }, "What was deleted was not heard: \(heard)")
        let finder = app.navigationBars[StorageScreen.finder]
        try press(
            app.buttons["Done"], called: "Done", until: { !finder.exists },
            leavesVoiceOverOn: StorageScreen.findDuplicates, record: record
        )
    }

    /// Files Not Imported, with two files (B325): Remove takes VoiceOver to
    /// the other file's row, since the file's own goes with it, and after the
    /// last file to the heading that takes the rows' place. Each time it is
    /// heard that the file is gone.
    func testRemovingAFileNotImportedIsHeardAndKeepsVoiceOversPlace() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        let words = Data("This is no EPUB.".utf8)
        let broken = URL(fileURLWithPath: try writeFileToSend(named: "Broken Log.epub", data: words))
        let torn = broken.deletingLastPathComponent().appendingPathComponent("Torn Chart.epub")
        try words.write(to: torn)
        let app = try launch(sendingBookAt: nil, environment: Self.inbox(of: broken))
        openSettings(in: app)
        try swipeSettings(to: app.buttons[broken.lastPathComponent], in: app)

        let record = try turnOnVoiceOver(at: "not-imported")
        let question = app.alerts["Files Not Imported"]
        for (file, place) in [(broken, torn.lastPathComponent), (torn, StorageScreen.maintenance)] {
            let name = file.lastPathComponent
            try press(app.buttons[name], called: name, until: { question.exists }, record: record)
            let heard = try press(
                question.buttons["Remove"], called: "Remove", until: { !question.exists }, leavesVoiceOverOn: place, record: record
            )
            XCTAssertTrue(heard.contains { $0.contains("Deleted “\(name)” permanently") }, "After Remove, VoiceOver said: \(heard)")
        }
    }

    /// Filter Presets: Cancel in a new preset's editor returns VoiceOver to
    /// Add Preset, and in a listed preset's to its row. Reset All to
    /// Defaults' question returns it to that button, and only the answer that
    /// resets is followed by the words saying so. Done returns it to
    /// Settings' button.
    func testFilterPresetsKeepVoiceOversPlace() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        let app = try launch(sendingTheBook: false)
        openSettings(in: app)
        let presets = app.navigationBars[StorageScreen.presets]
        try pressInSettings(StorageScreen.filterPresets, until: presets, in: app)

        let record = try turnOnVoiceOver(at: "presets")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", StorageScreen.firstPreset)).firstMatch
        // Each way into the editor: the control pressed, the editor's title, and the words of the control to return to.
        for (control, title, place) in [
            (app.buttons[StorageScreen.addPreset], StorageScreen.newPreset, StorageScreen.addPreset),
            (row, StorageScreen.editPreset, StorageScreen.firstPreset),
        ] {
            let editor = app.navigationBars[title]
            try press(control, called: place, until: { editor.exists }, record: record)
            try press(
                editor.buttons["Cancel"], called: "Cancel in \(title)", until: { !editor.exists }, leavesVoiceOverOn: place,
                record: record
            )
        }

        let question = app.alerts[StorageScreen.resetPresets]
        let done = "The filter presets are reset to the defaults."
        for (answer, resets) in [("Cancel", false), (StorageScreen.resetPresets, true)] {
            try press(
                app.buttons[StorageScreen.resetPresets], called: StorageScreen.resetPresets, until: { question.exists }, record: record
            )
            let heard = try press(
                question.buttons[answer], called: "\(answer) in the question", until: { !question.exists },
                leavesVoiceOverOn: StorageScreen.resetPresets, record: record
            )
            XCTAssertEqual(heard.contains { $0.contains(done) }, resets, "After \(answer), VoiceOver said: \(heard)")
        }
        // The button's title, "Filter Presets…", begins with the screen's.
        try press(
            app.buttons["Done"], called: "Done", until: { !presets.exists }, leavesVoiceOverOn: StorageScreen.presets,
            record: record
        )
    }

    /// Redo Text Extraction with one book: Cancel returns VoiceOver to the
    /// button, and so does the answer that starts it, after which the end of
    /// the work is heard.
    func testRedoTextExtractionKeepsVoiceOversPlaceAndSaysItIsDone() throws {
        try checkMaintenanceButton(
            StorageScreen.redoExtraction, question: StorageScreen.redoQuestion, start: StorageScreen.redoAnswer, place: "redo"
        )
    }

    /// A rebuild must be heard even when it finishes as the question closes.
    func testRebuildDirectoryKeepsVoiceOversPlaceAndSaysItIsDone() throws {
        try checkMaintenanceButton(
            StorageScreen.rebuild, question: StorageScreen.rebuildQuestion, start: StorageScreen.rebuildAnswer, place: "rebuild"
        )
    }

    /// Exercise both answers to a maintenance question on the same book.
    private func checkMaintenanceButton(_ title: String, question prompt: String, start: String, place: String) throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        let app = try launchIntoTheReader(settingsAt: .storage)
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        openSettings(in: app)
        let button = app.buttons[title]
        try swipeSettings(to: button, in: app)

        let record = try turnOnVoiceOver(at: place)
        let question = app.alerts[prompt]
        for (answer, starts) in [("Cancel", false), (start, true)] {
            try press(button, called: title, until: { question.exists }, record: record)
            let heard = try press(
                question.buttons[answer], called: answer, until: { !question.exists },
                leavesVoiceOverOn: title, record: record
            )
            XCTAssertEqual(heard.contains { $0.contains("Done.") }, starts, "After \(answer), VoiceOver said: \(heard)")
        }
    }

    /// The questions about a scan's pages over the reader (FU98, B225): the
    /// first is up as VoiceOver starts, the second comes once the pages are
    /// read again, and its answer leaves VoiceOver on Play. Change Nothing
    /// says nothing.
    func testTheReadersQuestionsAboutAScanLeaveVoiceOverOnPlay() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        let (app, readAgain) = try openScan()
        let lessText = app.alerts[ScanQuestionScreen.lessText]

        let record = try turnOnVoiceOver(at: "scan")
        try press(readAgain.buttons[ScanQuestionScreen.read], called: ScanQuestionScreen.read, until: { lessText.exists }, record: record)
        let kept = try press(
            lessText.buttons[ScanQuestionScreen.nothing], called: ScanQuestionScreen.nothing, until: { !lessText.exists },
            leavesVoiceOverOn: "Play", record: record
        )
        XCTAssertFalse(kept.contains { $0.contains("new text") }, "After Change Nothing, VoiceOver said: \(kept)")
    }

    /// Redo Text Extraction's question about pages with less text (B225)
    /// comes as the work ends, returns VoiceOver to the button, and what the
    /// listener chose is heard.
    func testTheQuestionAfterRedoTextExtractionKeepsVoiceOversPlace() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        let (app, readAgain) = try openScan()
        readAgain.buttons[ScanQuestionScreen.leave].tap()
        XCTAssertTrue(readAgain.waitForNonExistence(timeout: Self.patience), "The reader's question stayed:\n\(app.debugDescription)")
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        openSettings(in: app)
        let redo = app.buttons[StorageScreen.redoExtraction]
        try swipe(to: redo, towardTheEnd: true, in: app)
        let lessText = app.alerts[ScanQuestionScreen.lessText]

        let record = try turnOnVoiceOver(at: "scan-redo")
        let question = app.alerts[StorageScreen.redoQuestion]
        try press(redo, called: StorageScreen.redoExtraction, until: { question.exists }, record: record)
        try press(question.buttons[StorageScreen.redoAnswer], called: StorageScreen.redoAnswer, until: { lessText.exists }, record: record)
        let chosen = try press(
            lessText.buttons[ScanQuestionScreen.betterPages], called: ScanQuestionScreen.betterPages, until: { !lessText.exists },
            leavesVoiceOverOn: StorageScreen.redoExtraction, record: record
        )
        XCTAssertTrue(chosen.contains { $0.contains("1 book now has the new text.") }, "VoiceOver said: \(chosen)")
    }
}
