import XCTest

/// Export on the iPhone (FR31), as XCUITest reads it in the simulator: the
/// sheet the reader's Export this book opens, in the Mac's words and in
/// VoiceOver's order, with Apple's audit; the Library row's Export…; the
/// Convert to choices and an export into a folder named at launch; an
/// audiobook's audio converted; and the sheet at the largest text size.
///
/// The tests read each element's label and value, in order. XCUITest cannot read an accessibility hint, so the
/// hints are pinned where the sheet's words are decided, by plain-type tests the Mac's host runs
/// (`PhoneExportOfferTests`, `PhoneExportModelTests`).
///
/// The app runs in a sandbox of its own (TEXTMOUTH_UI_TEST), with the book
/// sent to it. Nothing here makes sound, and nothing is typed. The system's
/// folder picker cannot be driven by a test, so the one export that writes a
/// file names its folder at launch (`TEXTMOUTH_EXPORT_TO`, a debug build's);
/// the files go into a folder of the test's own, and spoken audio's Export is
/// never pressed: it would speak (its rows are read, and audited, switched on).
///
/// Six tests, since each interface test costs the planner 25 seconds, and a
/// third iPhone job begins past 1,600 seconds of tests (`ios_ui_tests.py`).
@MainActor
final class ExportUITests: TextMouthUITestCase {
    /// The sheet's title, the Mac's: "Export" and the book's title.
    private static let sheetTitle = "Export \(TextMouthUITestCase.bookTitle)"

    /// Opens the Export sheet from the reader's Export this book, and returns
    /// the sheet's elements in order.
    private func openTheSheet(in app: XCUIApplication) throws -> [Element] {
        try openReaderSheet("Export this book", titled: Self.sheetTitle, waitingFor: "Cancel", in: app)
    }

    /// The switch of the kind whose label begins `start`: a switch's label
    /// names its kind and its size, as "Text as Markdown, 1.1 MB".
    private func kindSwitch(_ start: String, in app: XCUIApplication) -> XCUIElement {
        app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    /// Turns on the switch of the kind whose label begins `kind`, as every switch is pressed here
    /// (`TextMouthUITestCase.press(switch:expecting:in:)`), and waits until it reads on.
    private func turnOn(_ kind: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        press(switch: kindSwitch(kind, in: app), expecting: true, in: app, file: file, line: line)
    }

    // MARK: - The Sheet

    /// The sheet opens from the reader's Export this book: its title, Cancel
    /// and Share… (Share is the choice until another is made, FR72), the
    /// Share or save choice valued Share, "What to export", a switch for each
    /// kind the iPhone offers (the book's own file, its Markdown, its plain
    /// text, and spoken audio), and no folder row, since a share needs no
    /// folder. Share… can be pressed at once. The sheet passes Apple's audit,
    /// and Cancel closes it, which returns the reader's control.
    func testTheSheetHasTheSpecsOrderPassesTheAuditAndCancels() throws {
        let app = try launchIntoTheReader(environment: Self.withoutAnimations)

        let elements = try openTheSheet(in: app)

        assertOrder(
            [Self.sheetTitle, "Cancel", "Share…", "Share or save", "What to export", "Original file…", "Text as Markdown…", "Text as plain text…", "Text as spoken audio…"],
            in: elements
        )
        XCTAssertTrue(app.buttons["Share…"].exists)
        XCTAssertTrue(app.buttons["Share…"].isEnabled, "Share… is dimmed, though a share needs no folder")
        let mode = app.buttons["Share or save"]
        XCTAssertEqual(mode.value as? String, "Share")
        XCTAssertTrue(mode.isEnabled)
        XCTAssertFalse(app.buttons["Choose Folder…"].exists, "A share shows a folder row")
        XCTAssertFalse(app.buttons["Export"].exists, "Export is on a sheet whose choice is Share")
        XCTAssertEqual(kindSwitch("Original file", in: app).value as? String, "1", "The first kind is not on")
        XCTAssertEqual(kindSwitch("Text as Markdown", in: app).value as? String, "0")
        keepScreenshot(of: app, named: "Export")

        try audit(
            app,
            screen: "Export sheet",
            informing: .dynamicType,
            accepting: [.navigationTitle(Self.sheetTitle), .barItem("Cancel"), .barItem("Share…"), .firstHeader("What to export")]
        )

        // Like Convert to, the mode row opens its own choices and keeps
        // its value when the listener cancels (FU35).
        let modes = app.navigationBars["Share or save"]
        tap(mode, until: modes, in: app, what: "Share or save")
        XCTAssertTrue(app.buttons["Share"].isSelected)
        XCTAssertTrue(app.buttons["Save to a Folder"].exists)
        modes.buttons["Cancel"].tap()
        XCTAssertTrue(modes.disappears(within: Self.patience))
        XCTAssertEqual(mode.value as? String, "Share")
        try readTheSpokenAudioRows(in: app)

        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Book Actions"].appears(within: Self.patience), "The reader's Book Actions, which holds Export, is not back:\n\(app.debugDescription)")
        XCTAssertFalse(app.navigationBars[Self.sheetTitle].exists)
    }

    /// Text as spoken audio, switched on, is followed by its rows in the Mac's order, valued: the format, where the audio
    /// begins and ends (or the line saying the whole book is exported), the speed and the pitch, the playing time and
    /// size, the voice, and the licence line in the iPhone's words. The last ones lie below the screen, where a list makes
    /// no rows, so the sheet is read a page at a time. Its audit passes at its end. Export stays unpressed: it would speak.
    private func readTheSpokenAudioRows(in app: XCUIApplication) throws {
        turnOn("Text as spoken audio", in: app)
        let format = app.buttons["Format"]
        XCTAssertTrue(format.appears(within: Self.patience), "No Format row once spoken audio is on:\n\(app.debugDescription)")
        // A slider's whole row is one element (`PhoneSliderRow`), which XCUITest counts among the others.
        let speed = app.otherElements["Speed"]
        XCTAssertTrue(speed.appears(within: Self.patience), "No Speed slider:\n\(app.debugDescription)")

        let rows = try elementsScrolling(in: app)
        let licence = "Speech from the iPhone's voices is for personal, non-commercial use, under Apple's licence."
        assertOrder(["Text as spoken audio…", "Format", "Speed", "Pitch", "About …", licence], in: rows)
        // A book with headings has From and To after the Format; one without says the whole book is exported.
        if rows.contains(where: { $0.label == "From" }) {
            assertOrder(["Format", "From", "To", "Speed"], in: rows)
        } else {
            XCTAssertTrue(rows.contains { $0.label == "This book has no headings, so all of it is exported." }, "No From, and no line saying why")
        }
        /// What the row called `label` says as its value. Read from the pages above: the row may be gone from the screen.
        func value(of label: String) -> String {
            rows.first { $0.label == label }?.value ?? "nothing"
        }
        XCTAssertTrue(value(of: "Format").hasPrefix("M4B"), "Format says \(value(of: "Format"))")
        XCTAssertTrue(value(of: "Speed").hasSuffix("words per minute"), "Speed says \(value(of: "Speed"))")
        XCTAssertTrue(value(of: "Pitch").contains("x)"), "Pitch says \(value(of: "Pitch"))")
        XCTAssertTrue(app.buttons["Share…"].exists)

        // The sheet stands at its end, so its top edge may cut a row, and the audit would measure the contrast of the part
        // showing. A row crossing an edge is accepted; every row wholly on the screen is still measured.
        try audit(
            app,
            screen: "Export sheet with spoken audio",
            informing: .dynamicType,
            accepting: [.navigationTitle(Self.sheetTitle), .barItem("Cancel"), .barItem("Share…"), .firstHeader("What to export")],
            acceptingTextCutByTheScroll: true
        )
    }

    /// The Library's row has Export… in its context menu, after Move to Folder...,
    /// and it opens the same sheet: held down, the row offers its commands, and
    /// Export… is one of them.
    func testTheLibraryRowsExportCommandOpensTheSheet() throws {
        let app = try launchIntoTheReader()
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        let rowStart = "\(Self.bookTitle), by \(Self.bookAuthor)"
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", rowStart)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No row for the book:\n\(app.debugDescription)")

        row.press(forDuration: 1.5)

        let command = app.buttons["Export…"]
        XCTAssertTrue(command.waitForExistence(timeout: Self.patience), "The row's menu has no Export…:\n\(app.debugDescription)")
        command.tap()
        XCTAssertTrue(app.navigationBars[Self.sheetTitle].waitForExistence(timeout: Self.patience), "The sheet did not open:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Cancel"].exists)
    }

    // MARK: - Convert To, and an Export

    /// Turning on Text as Markdown gives it a Convert to row, valued Markdown
    /// (its hint, which a test cannot read, is pinned by `PhoneExportOfferTests`
    /// and the model's); it opens the choices, the Markdown and then the
    /// iPhone's writers, in the Mac's order, Cancel first, the current one
    /// selected. The two kinds of page numbers can be changed separately.
    /// Word and HTML each name the format in the row and the switch.
    /// With a folder named at launch, Export saves the book's own file
    /// and its HTML there. The bar offers Close and the sheet stays open
    /// saying what it did, in the Mac's words, naming the folder.
    func testConvertToListsTheIPhonesWritersAndExportWritesIntoTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportUITests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let app = try launchIntoTheReader(environment: ["TEXTMOUTH_EXPORT_TO": folder.path])
        let elements = try openTheSheet(in: app)
        assertOrder(["Export to: \(folder.lastPathComponent)"], in: elements)
        XCTAssertEqual(app.buttons["Share or save"].value as? String, "Save to a Folder")
        XCTAssertTrue(app.buttons["Export"].isEnabled, "Export is dimmed with a folder chosen")

        turnOn("Text as Markdown", in: app)
        let row = app.buttons["Convert to"]
        XCTAssertTrue(row.appears(within: Self.patience), "No Convert to row:\n\(app.debugDescription)")
        XCTAssertEqual(row.value as? String, "Markdown")
        tap(row, until: app.navigationBars["Convert to"], in: app, what: "the Convert to row")
        XCTAssertTrue(app.buttons["PEF"].appears(within: Self.patience), "No PEF among the choices:\n\(app.debugDescription)")
        let choices = try elementsOfSheet(titled: "Convert to", in: app)
        assertOrder(
            ["Convert to", "Cancel", "Markdown", "HTML", "RTF", "Word (.docx)", "Word 97-2003 (.doc)", "OpenDocument Text (.odt)", "EPUB", "PDF", "BRF", "PEF"],
            in: choices
        )
        XCTAssertTrue(app.buttons["Markdown"].isSelected, "Markdown, the current choice, is not marked selected")
        // BRF brings the braille rows, in the Mac's order, after the Convert to row.
        app.buttons["BRF"].tap()
        // The choice sheet is still sliding away when the rows beneath it exist: read the order only once it is gone.
        XCTAssertTrue(app.navigationBars["Convert to"].waitForNonExistence(timeout: Self.patience), "The Convert to sheet stayed open after a choice")
        XCTAssertTrue(app.buttons["Braille code"].appears(within: Self.patience), "No Braille code row under BRF:\n\(app.debugDescription)")
        assertOrder(
            [
                "Convert to", "Braille code", "Cells per line", "Lines per page", "Braille page numbers", "Print page numbers",
                "Line ends", "Braille file characters",
            ],
            in: try elementsInOrder(of: app)
        )
        XCTAssertTrue((app.buttons["Braille code"].value as? String ?? "").hasPrefix("Unified English Braille"), "Braille code says \(String(describing: app.buttons["Braille code"].value))")
        // Each row says its value, as the Mac's pop-ups and steppers do.
        let rows = try elementsInOrder(of: app)
        // The first element of the label that has a value: a stepper's words, shown beside it, have none.
        func value(of label: String) -> String? { rows.first { $0.label == label && $0.value != nil }?.value }
        // The rows are named when a value is missing, so the failure shows what the sheet did say.
        let seen = rows.map { "\($0.label)=\($0.value ?? "nil")" }.joined(separator: " | ")
        XCTAssertEqual(value(of: "Cells per line"), "40 cells", "The sheet's elements: \(seen)")
        XCTAssertEqual(value(of: "Lines per page"), "25 lines")
        XCTAssertEqual(value(of: "Line ends"), "CR LF")
        XCTAssertEqual(value(of: "Braille file characters"), "North American Braille ASCII")
        // The three choice rows each open one sheet, with Cancel first and the choices after it.
        tap(app.buttons["Braille code"], until: app.navigationBars["Braille code"], in: app, what: "the Braille code row")
        let codes = try elementsOfSheet(titled: "Braille code", in: app)
        assertOrder(["Braille code", "Cancel"], in: codes)
        XCTAssertTrue(codes.contains { $0.label.hasPrefix("Unified English Braille") }, "No table of Unified English Braille among the choices")
        app.navigationBars["Braille code"].buttons["Cancel"].tap()
        tap(app.buttons["Line ends"], until: app.navigationBars["Line ends"], in: app, what: "the Line ends row")
        assertOrder(["Line ends", "Cancel", "CR LF", "LF"], in: try elementsOfSheet(titled: "Line ends", in: app))
        app.buttons["LF"].tap()
        let lineEnd = NSPredicate(format: "value == %@", "LF")
        XCTAssertEqual(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: lineEnd, object: app.buttons["Line ends"])], timeout: Self.patience),
            .completed, "Line ends does not say LF"
        )
        tap(app.buttons["Braille file characters"], until: app.navigationBars["Braille file characters"], in: app, what: "the Braille file characters row")
        assertOrder(
            ["Braille file characters", "Cancel", "North American Braille ASCII"],
            in: try elementsOfSheet(titled: "Braille file characters", in: app)
        )
        app.navigationBars["Braille file characters"].buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Convert to"].appears(within: Self.patience), "The export sheet is not back")
        // PEF has no line ends or braille file characters. Turning off print
        // pages must leave the braille page numbers on.
        chooseTextFormat("PEF", in: app)
        XCTAssertTrue(app.buttons["Braille code"].appears(within: Self.patience))
        XCTAssertFalse(app.buttons["Line ends"].exists, "A PEF has line ends")
        XCTAssertFalse(app.buttons["Braille file characters"].exists, "A PEF has braille file characters")
        let printPages = kindSwitch("Print page numbers", in: app)
        try scrollTo(printPages, in: app)
        XCTAssertEqual(printPages.value as? String, "1")
        press(switch: printPages, expecting: false, in: app)
        XCTAssertEqual(kindSwitch("Braille page numbers", in: app).value as? String, "1")

        // Word has no braille options. Leave HTML selected for the file check.
        chooseTextFormat("Word (.docx)", in: app)
        XCTAssertFalse(printPages.exists, "Word still offers print page numbers")
        chooseTextFormat("HTML", in: app)

        app.buttons["Export"].tap()

        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Exported 2 items to")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: Self.patience), "The sheet never said what the export did:\n\(app.debugDescription)")
        XCTAssertEqual(done.label, "Exported 2 items to \(folder.lastPathComponent).")
        XCTAssertTrue(app.buttons["Close"].exists, "No Close once the export has ended")
        XCTAssertTrue(app.navigationBars[Self.sheetTitle].exists, "The sheet closed itself")
        let written = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(written.count, 2, "The folder holds \(written)")
        XCTAssertTrue(written.contains("alice.epub"), "The book's own file is missing: \(written)")
        XCTAssertTrue(written.contains { $0.hasSuffix(" - Text.html") }, "The book's HTML is missing: \(written)")

        // Share… follows what the export did, now that it has written files: it opens the system's share sheet over the
        // export sheet, which a drag down from its top closes, leaving Share… where it was.
        let share = app.buttons["Share…"]
        XCTAssertTrue(share.appears(within: Self.patience), "No Share… after an export that wrote files:\n\(app.debugDescription)")
        share.tap()
        let covered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == false"), object: share)
        XCTAssertEqual(XCTWaiter().wait(for: [covered], timeout: Self.patience), .completed, "The share sheet did not open over the sheet:\n\(app.debugDescription)")
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        from.press(forDuration: 0.1, thenDragTo: to)
        let back = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: share)
        XCTAssertEqual(XCTWaiter().wait(for: [back], timeout: Self.patience), .completed, "The share sheet stayed open:\n\(app.debugDescription)")
        XCTAssertTrue(app.navigationBars[Self.sheetTitle].exists, "The export sheet closed with the share sheet")
        keepScreenshot(of: app, named: "Export done")
    }

    /// Selects a writer and checks both places that tell VoiceOver what will be exported.
    private func chooseTextFormat(_ name: String, in app: XCUIApplication) {
        let row = app.buttons["Convert to"]
        let sheet = app.navigationBars["Convert to"]
        Self.repeatUntil(onScreen(row), atMost: 12) { app.swipeDown() }
        tap(row, until: sheet, in: app, what: "the Convert to row")
        app.buttons[name].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: Self.patience), "The Convert to sheet stayed open after choosing \(name)")
        XCTAssertTrue(kindSwitch("Text as \(name)", in: app).appears(within: Self.patience), "The switch does not name \(name):\n\(app.debugDescription)")
        XCTAssertEqual(row.value as? String, name)
    }

    // MARK: - An Audiobook's Audio

    /// Both audio exports read the choices and the files written. Keep motion in the tests of the share sheet,
    /// the Library's context menu and the scrolled-away rows at the largest size.
    private func openAudioExport(of book: String, to folder: URL) throws -> XCUIApplication {
        var environment = Self.withoutAnimations
        environment["TEXTMOUTH_EXPORT_TO"] = folder.path
        let app = try launchIntoTheReader(sendingBookAt: book, environment: environment)
        _ = try openReaderSheet("Export this book", titled: "Export \(Self.audiobookTitle)", waitingFor: "Cancel", in: app)
        return app
    }

    /// An audiobook's Audio, switched on from the start, is followed by its Convert audio to row, valued Unchanged. It
    /// opens the formats, Cancel first, which Cancel leaves with nothing chosen. Choosing FLAC puts FLAC in the row and
    /// in the switch; a book of one file gets no switch for joining tracks. Export then writes that one file, named after
    /// the book, into the folder named at launch, and the sheet says so. The book is silent, and is never played.
    func testAnAudiobooksAudioIsConvertedToTheFormatChosen() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportUITests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let book = try writeSilentWAV(named: "\(Self.audiobookTitle).wav", seconds: 4)
        let app = try openAudioExport(of: book, to: folder)
        XCTAssertTrue(kindSwitch("Audio", in: app).appears(within: Self.patience), "No Audio switch:\n\(app.debugDescription)")
        let row = app.buttons["Convert audio to"]
        XCTAssertTrue(row.appears(within: Self.patience), "No Convert audio to row:\n\(app.debugDescription)")
        XCTAssertEqual(row.value as? String, "Unchanged")

        tap(row, until: app.navigationBars["Convert audio to"], in: app, what: "the Convert audio to row")
        XCTAssertTrue(app.buttons["MP3"].appears(within: Self.patience), "No MP3 among the formats:\n\(app.debugDescription)")
        assertOrder(
            ["Convert audio to", "Cancel", "Unchanged", "M4A (AAC)", "M4B Audiobook (AAC)", "Apple Lossless (M4A)", "FLAC", "WAV", "AIFF", "CAF", "MP3"],
            in: try elementsOfSheet(titled: "Convert audio to", in: app)
        )
        app.navigationBars["Convert audio to"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Convert audio to"].waitForNonExistence(timeout: Self.patience), "Cancel left the formats open")
        XCTAssertEqual(row.value as? String, "Unchanged", "Cancel chose a format")

        tap(row, until: app.navigationBars["Convert audio to"], in: app, what: "the Convert audio to row")
        app.buttons["FLAC"].tap()
        XCTAssertTrue(app.navigationBars["Convert audio to"].waitForNonExistence(timeout: Self.patience), "The formats stayed open after a choice")
        XCTAssertTrue(kindSwitch("Audio as FLAC", in: app).appears(within: Self.patience), "The switch does not name FLAC:\n\(app.debugDescription)")
        XCTAssertEqual(row.value as? String, "FLAC")
        XCTAssertFalse(app.switches["Join the tracks into one file"].exists, "A book of one file offers to join its tracks")

        app.buttons["Export"].tap()

        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Exported 1 item to")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: Self.patience), "The sheet never said what the export did:\n\(app.debugDescription)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["\(Self.audiobookTitle).flac"])
        keepScreenshot(of: app, named: "Audio export done")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Book Actions"].appears(within: Self.patience))
    }

    /// A folder of recordings brings the Join switch just after the format.
    /// Press it and verify both the count VoiceOver reads and the actual two
    /// files. No playback or system folder picker is needed.
    func testTurningOffJoinExportsBothTracksSeparately() throws {
        let files = FileManager.default
        let first = URL(fileURLWithPath: try writeSilentWAV(named: "01.wav", seconds: 2))
        let second = URL(fileURLWithPath: try writeSilentWAV(named: "02.wav", seconds: 3))
        // The fixture's parent and everything under it are removed at teardown.
        let parent = first.deletingLastPathComponent()
        let book = parent.appendingPathComponent(Self.audiobookTitle, isDirectory: true)
        try files.createDirectory(at: book, withIntermediateDirectories: false)
        for track in [first, second] {
            try files.moveItem(at: track, to: book.appendingPathComponent(track.lastPathComponent))
        }
        let folder = parent.appendingPathComponent("Converted", isDirectory: true)
        let app = try openAudioExport(of: book.path, to: folder)
        let title = "Export \(Self.audiobookTitle)"
        let row = app.buttons["Convert audio to"]
        let join = "Join the tracks into one file"
        XCTAssertTrue(row.appears(within: Self.patience))
        XCTAssertEqual(row.value as? String, "Unchanged")
        XCTAssertFalse(app.switches[join].exists)
        let choices = app.navigationBars["Convert audio to"]
        tap(row, until: choices, in: app, what: "the audio formats")
        app.buttons["FLAC"].tap()
        XCTAssertTrue(choices.waitForNonExistence(timeout: Self.patience))

        let control = kindSwitch(join, in: app)
        XCTAssertTrue(control.appears(within: Self.patience))
        XCTAssertEqual(control.value as? String, "1")
        XCTAssertEqual(row.value as? String, "FLAC")
        assertOrder(["Audio as FLAC", "Convert audio to", join], in: try elementsOfSheet(titled: title, in: app))
        press(switch: control, expecting: false, in: app)
        XCTAssertTrue(kindSwitch("Audio as FLAC, 2 files", in: app).appears(within: Self.patience))

        app.buttons["Export"].tap()
        let done = app.staticTexts["Exported 2 items to Converted."]
        XCTAssertTrue(done.waitForExistence(timeout: Self.patience), app.debugDescription)
        let exported = folder.appendingPathComponent(Self.audiobookTitle)
        let names = try files.contentsOfDirectory(atPath: exported.path).sorted()
        XCTAssertEqual(names.count, 2)
        XCTAssertTrue(names.allSatisfy { $0.hasSuffix(".flac") }, "\(names)")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Book Actions"].appears(within: Self.patience))
        XCTAssertFalse(app.navigationBars[title].exists)
    }

    // MARK: - The Largest Text

    /// At the largest text size the sheet still lists its kinds and its
    /// folder row, and nothing in it is clipped (Dynamic Type is reported,
    /// not failed, as the other sheets' audits report it).
    func testTheSheetHoldsAtTheLargestText() throws {
        holdFirstBookMenu = true
        let app = try launchIntoTheReader(textSize: Self.largestText)
        _ = try openTheSheet(in: app)
        XCTAssertTrue(kindSwitch("Original file", in: app).appears(within: Self.patience), "No first switch at the largest size:\n\(app.debugDescription)")

        try audit(
            app,
            screen: "Export sheet at the largest text",
            types: [.dynamicType, .textClipped],
            informing: .dynamicType,
            accepting: [.navigationTitle(Self.sheetTitle), .barItem("Cancel"), .barItem("Share…"), .scrolledPastTheEdge]
        )

        try openTheBrailleChoicesWithTheCodeRowScrolledAway(in: app)
    }

    /// Scrolled to the bottom of the sheet at the largest text, the Braille code row is out of the list, and Line ends
    /// and Braille file characters still open their sheets, each closing with Cancel; scrolled back up, so does Braille
    /// code. The sheets are presented from the list and not from a row, so a row that has scrolled away takes none with it.
    private func openTheBrailleChoicesWithTheCodeRowScrolledAway(in app: XCUIApplication) throws {
        turnOn("Text as Markdown", in: app)
        let convert = app.buttons["Convert to"]
        try scrollTo(convert, in: app)
        tap(convert, until: app.navigationBars["Convert to"], in: app, what: "the Convert to row")
        // The list of formats is longer than the screen at this size, and a row below the screen is made only when the list
        // is scrolled to it, by a finger or by VoiceOver's swipes.
        let braille = app.buttons["BRF"]
        try scrollTo(braille, in: app)
        braille.tap()
        XCTAssertTrue(app.navigationBars["Convert to"].waitForNonExistence(timeout: Self.patience), "The Convert to sheet stayed open after a choice")

        // Scroll down until the last braille row shows and the first has left the list.
        let fileCode = app.buttons["Braille file characters"]
        let code = app.buttons["Braille code"]
        Self.repeatUntil(onScreen(fileCode) && !onScreen(code), atMost: 12) {
            app.swipeUp()
        }
        XCTAssertTrue(onScreen(fileCode), "Braille file characters is not on screen:\n\(app.debugDescription)")
        XCTAssertFalse(onScreen(code), "The Braille code row is still on screen, so the test proves nothing")

        for title in ["Braille file characters", "Line ends"] {
            let row = app.buttons[title]
            if !onScreen(row) { app.swipeUp() }
            tap(row, until: app.navigationBars[title], in: app, what: "the \(title) row, with the Braille code row scrolled away")
            app.navigationBars[title].buttons["Cancel"].tap()
            XCTAssertTrue(app.navigationBars[title].waitForNonExistence(timeout: Self.patience), "\(title)'s sheet stayed open after Cancel")
        }

        Self.repeatUntil(onScreen(code), atMost: 12) {
            app.swipeDown()
        }
        tap(code, until: app.navigationBars["Braille code"], in: app, what: "the Braille code row")
        app.navigationBars["Braille code"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Braille code"].waitForNonExistence(timeout: Self.patience), "Braille code's sheet stayed open after Cancel")
    }

    /// Whether `element` is in the list and can be tapped: a row that has scrolled out of a list is not there at all.
    private func onScreen(_ element: XCUIElement) -> Bool {
        element.exists && element.isHittable
    }

    /// Scrolls the sheet up until `element` is on screen.
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) throws {
        let found = Self.repeatUntil(onScreen(element), atMost: 12) {
            app.swipeUp()
        }
        XCTAssertTrue(found, "\(element) never came on screen:\n\(app.debugDescription)")
    }
}
