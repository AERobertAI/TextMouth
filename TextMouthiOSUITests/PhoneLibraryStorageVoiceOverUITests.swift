import XCTest

/// B75. Check the actual system commands in a focused editor. The in-process
/// memory tests can set the same ranges but cannot send hardware keys or
/// operate VoiceOver. Avoid logging the text view's multi-megabyte value.
extension FileEditorUITests {
    /// Open just under the editor's 8 MiB limit. Start with the insertion
    /// point in the first line, with the onscreen keyboard already up.
    private func openLargeText() throws -> (XCUIApplication, XCUIElement) {
        try requireSound("Typing in Edit Text")
        let paragraph = "The pilot checked the time of departure in the log and signed below the entry. "
        let entry = String(repeating: paragraph, count: 3) + "\n\n"
        let text = String(repeating: entry, count: ((8 << 20) - 4096) / entry.utf8.count) + "End of log."
        let path = try writeFileToSend(named: "Logbook.md", data: Data(text.utf8))
        let app = try launchIntoTheReader(sendingBookAt: path)
        openTheTextEditor(in: app)
        let field = textView(in: app)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.01)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.appears(within: Self.patience))
        dismissKeyboardIntroduction(in: app)
        return (app, field)
    }

    /// One cold jump. A repeated double tap goes the opposite way, so
    /// bracket just this invocation with XCTest's metric callbacks. The
    /// app's total includes its reader. The unit test gates the editor's
    /// own increase over baseline. Time here includes UI automation.
    private func measureJump(_ route: String, in app: XCUIApplication, perform: () -> Void) throws {
        let memory: XCTMetric = XCTMemoryMetric(application: app)
        memory.willBeginMeasuring?()
        let start = XCTPerformanceMeasurementTimestamp()
        perform()
        let end = XCTPerformanceMeasurementTimestamp()
        memory.didStopMeasuring?()
        let readings = try memory.reportMeasurements(from: start, to: end)
        XCTAssertFalse(readings.isEmpty, "No app memory measurement for \(route)")
        let values = readings.map { "\($0.identifier)=\($0.doubleValue)\($0.unitSymbol)" }.joined(separator: " ")
        print("PHONE_EDITOR_UI route=\(route) seconds=\(end.date.timeIntervalSince(start.date)) \(values)")
    }

    /// Type without a tap, which would move the caret again. Undo must
    /// restore every character, including any trailing Markdown newlines.
    private func verifyEndAndUndo(_ field: XCUIElement, in app: XCUIApplication) throws {
        let original = try XCTUnwrap(field.value as? String)
        XCTAssertGreaterThan(original.utf8.count, 7 << 20)
        XCTAssertTrue(original.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("End of log."))
        // Never let the typing helper have to tap the field to refocus it.
        guard app.keyboards.firstMatch.exists else { return XCTFail("Lost the editor keyboard") }
        try type("zqxj", into: field, named: "editor's text view", in: app)
        XCTAssertTrue((field.value as? String) == original + "zqxj", "Typing missed the end")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue((field.value as? String) == original, "Undo changed the book")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: Self.patience))
    }

    /// The keyboard's own Command-Down, with the editor taking keys.
    func testCommandDownReachesTheEnd() throws {
        let (app, field) = try openLargeText()
        // Warm up delivery of Command as typeCommandKey does, outside
        // the measurement and without changing the document.
        app.typeKey("y", modifierFlags: .command)
        try measureJump("commandDown", in: app) {
            app.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: .command)
        }
        try verifyEndAndUndo(field, in: app)
    }

    /// VoiceOver double-tap in an already editing field moves the insertion
    /// point between the start and end. Turn speech off before typing.
    func testVoiceOverDoubleTapReachesTheEnd() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "editor-end")
        let (app, field) = try openLargeText()
        try turnOn(service, record: record)
        field.tap()
        try measureJump("voiceOver", in: app) { field.doubleTap() }
        try service.disable()
        try verifyEndAndUndo(field, in: app)
    }
}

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
/// `VOPROBE redo`, `VOPROBE scan`, or `VOPROBE scan-redo`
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
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try skipUnlessVoiceOverMayStart()
        let app = try launchIntoTheReader()
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        openSettings(in: app)
        let redo = app.buttons[StorageScreen.redoExtraction]
        try swipe(to: redo, towardTheEnd: true, in: app)

        let record = try turnOnVoiceOver(at: "redo")
        let question = app.alerts[StorageScreen.redoQuestion]
        for (answer, starts) in [("Cancel", false), (StorageScreen.redoAnswer, true)] {
            try press(redo, called: StorageScreen.redoExtraction, until: { question.exists }, record: record)
            let heard = try press(
                question.buttons[answer], called: answer, until: { !question.exists },
                leavesVoiceOverOn: StorageScreen.redoExtraction, record: record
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
