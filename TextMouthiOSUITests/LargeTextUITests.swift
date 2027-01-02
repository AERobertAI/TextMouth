import XCTest

extension TextMouthUITestCase {
    /// The audit called both Title fields clipped (FU61). At the
    /// default size the full suggested title must fit. A larger one can
    /// scroll horizontally, but one line must always fit vertically.
    func checkTitleField(in app: XCUIApplication, on screen: String, at size: UIContentSizeCategory) throws {
        let field = app.textFields["Title"]
        let title = try XCTUnwrap(field.value as? String, screen)
        // A placeholder or a truncated suggestion also has a width.
        // Require the full timestamp that TextImportPolicy supplies.
        let name = screen == "New Book from Text" ? "Paste" : "Recording"
        let pattern = #"^\#(name) [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}$"#
        XCTAssertNotNil(title.range(of: pattern, options: .regularExpression), "\(screen) suggested “\(title)”")
        let frame = field.frame
        let traits = UITraitCollection(preferredContentSizeCategory: size)
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let width = (title as NSString).size(withAttributes: [.font: font]).width
        print("TITLE_SIZE \(screen) \(size.rawValue) frame \(frame.size), needs \(width) by \(font.lineHeight)")
        XCTAssertGreaterThanOrEqual(frame.height + Self.frameRounding, font.lineHeight, screen)
        if size == .large {
            XCTAssertGreaterThanOrEqual(frame.width + Self.frameRounding, width, screen)
        }
    }

    /// Accept only the specific warning on the suggested title, after
    /// checking that its value fits the field on this run.
    func measuredTitleField(in app: XCUIApplication, on screen: String) throws -> Accepted {
        try checkTitleField(in: app, on: screen, at: .large)
        return Accepted(
            type: .textClipped, label: "Title",
            why: "the suggested title fits the measured field at the default size", description: "Text clipped"
        )
    }
}

/// The screens at the largest text size iOS offers (Accessibility Extra Extra
/// Extra Large), where text must grow and wrap and never be cut: Apple's
/// audit of Dynamic Type and of clipped text on the Library with a book,
/// Settings, and the Add to Library sheet. Clipped text and Dynamic Type both
/// fail a test, except findings accepted by element and kind alone: the
/// Library's summary ("partially unsupported", `Accepted.librarySummary`) and,
/// on the two scrolled screens only, findings that name no element: "Text
/// clipped" for a line the screen's edge cuts (`Accepted.scrolledPastTheEdge`),
/// and the two Dynamic Type wordings (`Accepted.unnamedUnsupported`,
/// `Accepted.unnamedPartlyUnsupported`). The screenshots kept with the results show
/// the text grown and wrapped, nothing cut or overlapped. Any other Dynamic
/// Type finding, such as a fixed font on either screen, fails. The size is set at launch, as the
/// Larger Text setting would set it, so nothing here changes the simulator's
/// own settings. Edit Mode stops at the deletion question. Nothing is
/// typed except in the Search in Book sheet's test,
/// which types a search (so it runs only where sound is allowed, on a GitHub
/// runner) and measures that the sheet's text grows, in place of failing on
/// Dynamic Type findings, which the sheet's own audit (`SearchUITests`) reports
/// without failing.
final class LargeTextUITests: TextMouthUITestCase {
    /// Only settled screens are looked at (`TextMouthUITestCase.showsAnimations`).
    override class var showsAnimations: Bool { false }

    /// The kinds of finding that text size can cause.
    private static let sizeFindings: XCUIAccessibilityAuditType = [.dynamicType, .textClipped]

    /// The Library with a book, at the largest size.
    func testTheLibraryWithABookHoldsAtTheLargestText() throws {
        let app = try launchIntoTheReader(textSize: Self.largestText)
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        let rowStart = "\(Self.bookTitle), by \(Self.bookAuthor)"
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", rowStart)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No row for the book at the largest size:\n\(app.debugDescription)")
        try audit(app, screen: "Library with a book at the largest text", types: Self.sizeFindings, accepting: LibraryUITests.systemParts + [.librarySummary])
        // The summary row, the list's last, is below the first screen at this
        // size: scrolled to, it is audited in place.
        app.swipeUp()
        try audit(app, screen: "Library with a book at the largest text, scrolled", types: Self.sizeFindings, accepting: LibraryUITests.systemParts + [.librarySummary, .scrolledPastTheEdge, .unnamedUnsupported, .unnamedPartlyUnsupported])
        try checkEditMode(in: app, on: row)
    }

    /// Exercise the system's selected trait, the real bars and the destructive
    /// question in the same launch. A tap must never open the reader here.
    private func checkEditMode(in app: XCUIApplication, on row: XCUIElement) throws {
        let enter = app.buttons["Enter edit mode"]
        let done = button(beginning: "Exit edit mode", in: app)
        let deselect = app.buttons["Deselect all books"]
        let actions = button(beginning: "Book Actions", in: app)
        let select = app.buttons["Select all 1 book"]
        tap(enter, until: select, in: app, what: "Enter edit mode")
        tap(select, until: deselect, in: app, what: "Select all")
        // Adding the count can push this last book below the bottom bar.
        try swipeThroughTheList(of: app, towardTheEnd: true) { row.exists && row.isHittable }
        XCTAssertTrue(row.isHittable, "The book must scroll clear of the toolbar")
        XCTAssertTrue(row.isSelected)
        // Both fixed buttons count the checked books, in their labels: a toolbar button's value never reaches VoiceOver.
        let count = "1 of 1 selected"
        XCTAssertEqual(actions.label, "Book Actions, \(count)")
        XCTAssertEqual(done.label, "Exit edit mode, \(count)")
        let order = try elementsInOrder(of: app)
        assertOrder(["Exit edit mode…", "Deselect all books", "Sort books by…", "Move 1 book to folder", "Book Actions…"], in: order)
        assertLast("Book Actions, \(count)", in: order)
        tap(row, until: select, in: app, what: "Deselect the book")
        XCTAssertFalse(row.isSelected)
        tap(row, until: deselect, in: app, what: "Select the book")
        XCTAssertTrue(row.isSelected)
        // The existing Move form must work with the edit bar as opener.
        let destination = app.buttons["Destination folder"]
        tap(app.buttons["Move 1 book to folder"], until: destination, in: app, what: "Move")
        let cancel = app.buttons["Cancel"]
        guard cancel.waitForExistence(timeout: Self.patience) else { return XCTFail("Move has no Cancel") }
        cancel.tap()
        XCTAssertTrue(destination.waitForNonExistence(timeout: Self.patience))
        XCTAssertTrue(row.isSelected)
        let add = app.buttons["Add 1 book to the reading list"]
        tap(actions, until: add, in: app, what: "Book Actions")
        let remove = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Remove")).firstMatch
        let question = app.alerts["Remove Book?"]
        tap(remove, until: question, in: app, what: "Remove from Library")
        XCTAssertTrue(question.buttons["Remove"].exists)
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience))
        XCTAssertTrue(row.isSelected)
        tap(done, until: enter, in: app, what: "Exit edit mode")
        XCTAssertFalse(row.isSelected)
    }

    /// How many times each of Settings' two audits at the largest size may run: Apple's clipped-text and Dynamic Type checks
    /// named a different row, or none, in each train that failed this test (1125-0148, 1127-1844, 1128-0147, 1128-1036,
    /// 1128-1206), on rows the same screen passed in other trains, so only a finding that every attempt makes fails (see `audit`).
    private static let settingsAuditAttempts = 3

    /// Settings, at the largest size, as it first appears.
    func testSettingsHoldsAtTheLargestText() throws {
        let app = try launch(sendingTheBook: false, textSize: Self.largestText)
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        // Every row made once and the screen still, so that the audit reads settled layout, not rows being laid out.
        try scrollThroughTheList(of: app)
        try waitUntilStill(app)
        // The audits measure a caption in the caption font only by its identifier (`measuredTextReason`). The first screen's
        // caption is the Default speed slider's, which VoiceOver hears as the slider's hint and which is hidden from it: it
        // carries the identifier as well (train 1128-1829). Without it, every caption would be measured in the body font.
        XCTAssertTrue(
            app.staticTexts.matching(identifier: Self.captionIdentifier).firstMatch.exists,
            "No caption on Settings carries the identifier \(Self.captionIdentifier) (PhoneReadableCaption)"
        )
        try audit(app, screen: "Settings at the largest text", types: Self.sizeFindings, accepting: [.navigationTitle("Settings"), .brailleCaption, .unnamedUnsupported], attempts: Self.settingsAuditAttempts, acceptingMeasuredText: true)
        // Two screens down, where the sliders' captions and the switches are.
        app.swipeUp()
        app.swipeUp()
        try waitUntilStill(app)
        try audit(
            app, screen: "Settings at the largest text, scrolled", types: Self.sizeFindings,
            accepting: [.navigationTitle("Settings"), .brailleCaption, .scrolledPastTheEdge, .unnamedUnsupported, .unnamedPartlyUnsupported],
            acceptingTextCutByTheScroll: true,
            attempts: Self.settingsAuditAttempts,
            acceptingMeasuredText: true
        )
    }

    /// The sleep timer switch's label, in Settings at the largest text, is taller than its words need at the frame's
    /// width (the audit named it as clipped in trains 1123-0905, 1124-0007, and 1124-0044 with a frame that passed in others).
    /// The words are measured in the body font at the largest size, wrapped at the frame's width: the frame must hold them
    /// all with a point to spare.
    func testTheSleepTimerSwitchLabelIsNeverShorterThanItsWords() throws {
        let app = try launch(sendingTheBook: false, textSize: Self.largestText)
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        let label = app.staticTexts["Close sleep timer sheet after setting a timer"]
        // The row waits among the later ones: swipe until it is made or the list ends (Q62).
        let swipes = try swipeThroughTheList(of: app, towardTheEnd: true) { label.exists }
        print("SLEEP-LABEL after \(swipes) swipes, made: \(label.exists)")
        XCTAssertTrue(label.exists, "No sleep timer switch label in Settings after \(swipes) swipes:\n\(app.debugDescription)")
        try waitUntilStill(app)
        let frame = label.frame
        let needed = Self.wrappedHeight(
            of: "Close sleep timer sheet after setting a timer", style: .body, width: frame.width,
            at: .accessibilityExtraExtraExtraLarge
        )
        print("SLEEP-LABEL frame \(frame), needs \(needed) points at that width")
        // A whole point to spare: before the fix the frame was 249.33 for words measuring 249.25, a fit so exact that the audit
        // read it as clipped in some runs.
        XCTAssertGreaterThanOrEqual(frame.height, needed + 1, "The label's frame \(frame) leaves less than a point over its words, \(needed)")
    }

    /// Add to Library at the largest size: still a button of the Library's bar and the screen's last element, where
    /// VoiceOver's four-finger tap near the bottom lands (iOS 27 had moved it into the bar's overflow menu while the bar's
    /// buttons were words, B41); then its sheet, audited at that size.
    func testAddToLibraryHoldsAtTheLargestText() throws {
        let app = try launch(sendingTheBook: false, textSize: Self.largestText)
        let addToLibrary = app.buttons["Add to Library"]
        XCTAssertTrue(addToLibrary.appears(within: Self.patience), "No Add to Library in the bar at the largest text:\n\(app.debugDescription)")
        assertLast("Add to Library", in: try elementsInOrder(of: app))
        tap(addToLibrary, until: app.buttons["Open Book…"], in: app, what: "Add to Library")
        try audit(app, screen: "Add to Library sheet at the largest text", types: Self.sizeFindings, accepting: [.navigationTitle("Add to Library"), .barItem("Cancel")])
    }

    /// Reach both real Title fields from the later Add to Library rows.
    /// Nothing is pasted, typed, recorded or saved.
    func testTheTitleFieldsHaveRoomAtTheLargestText() throws {
        let app = try launch(sendingTheBook: false, textSize: Self.largestText)
        for (command, screen, close) in [
            ("New from Text…", "New Book from Text", "Cancel"),
            ("New Recording…", "New Recording", "Close")
        ] {
            tap(app.buttons["Add to Library"], until: app.buttons["Open Book…"], in: app, what: "Add to Library")
            let row = app.buttons[command]
            try scrollToTheRun(from: row, through: row, in: app)
            tap(row, until: app.textFields["Title"], in: app, what: command)
            try waitUntilStill(app)
            try checkTitleField(in: app, on: screen, at: .accessibilityExtraExtraExtraLarge)
            closeSheet(titled: screen, with: close, in: app)
        }
    }

    /// A long file name pushes the answers below the screen. Check the
    /// accessibility order and reach every button by touch before answering.
    func testLargeArchiveQuestionScrollsAtTheLargestText() throws {
        let name = "Recordings of the annual meeting, morning and afternoon sessions, including questions from the audience.rar"
        let app = try launch(sendingBookAt: nil, textSize: Self.largestText, environment: ["TEXTMOUTH_UI_LARGE_ARCHIVE": name])
        let heading = app.staticTexts["Large Archive"]
        XCTAssertTrue(heading.appears(within: Self.patience), "Missing archive question:\n\(app.debugDescription)")
        let last = app.buttons["largeCollection.oneAudiobook"]
        assertOrder(["Large Archive", "“\(name)” unpacks to …"], in: try elementsInOrder(of: app))
        XCTAssertFalse(last.exists && last.isHittable, "The fixture must require scrolling")
        try swipeThroughTheList(of: app, towardTheEnd: true) { last.exists && last.isHittable }
        for id in ["largeCollection.cancel", "largeCollection.separateBooks", "largeCollection.oneAudiobook"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.exists && button.isHittable, "Cannot reach \(id):\n\(app.debugDescription)")
        }
        assertOrder(["Cancel", "Separate Books", "One Audiobook"], in: try elementsInOrder(of: app))
        try audit(
            app, screen: "Large Archive answers", types: Self.sizeFindings,
            accepting: [.scrolledPastTheEdge], acceptingTextCutByTheScroll: true
        )
        last.tap()
        XCTAssertTrue(last.disappears(within: Self.patience))
        XCTAssertTrue(app.buttons["Add to Library"].appears(within: Self.patience))
    }

    // MARK: - The Search in Book sheet

    /// What the Search sheet's text sizes are checked on: the search field, the line that says what was found, the
    /// regular-expression switch, and the "Search results" heading. These four were the findings of the sheet's audit that
    /// said "Dynamic Type font sizes are partially unsupported" in run 43032983986 and in none of the three before it.
    private static let searchParts = [TextMouthUITestCase.searchFieldLabel, "the status line", "Use regular expression", "Search results"]

    /// The height in points of each of `searchParts`, as the sheet with results shows them in `app`.
    private func searchPartHeights(in app: XCUIApplication) throws -> [String: CGFloat] {
        let elements = try waitForResults(in: app)
        let labels = [Self.searchFieldLabel, "Use regular expression", "Search results"]
        var heights = Dictionary(uniqueKeysWithValues: labels.compactMap { label in
            elements.first { $0.label == label }.map { (label, $0.frame.height) }
        })
        // The status line is known by how it ends ("7 matches"): the number changes with the book.
        if let status = elements.first(where: { $0.label.hasSuffix(" matches") || $0.label.hasSuffix(" match") }) {
            heights["the status line"] = status.frame.height
        }
        XCTAssertEqual(Set(heights.keys), Set(Self.searchParts), "The sheet is missing a part. The sheet's elements: \(Self.describe(elements))")
        return heights
    }

    /// The least each part must grow, as its height at the largest text size over its height at the default size. Each
    /// bound lies about halfway between what the sheet measures with every part capped at Accessibility 2
    /// (`.accessibility2`, the largest cap that still shows growth) and what it measures uncapped, so that a cap at that
    /// size or at any smaller one fails and the sheet as it is passes, with room on both sides. The heights come from two
    /// GitHub runs of this test: 43066870675 (the sheet as it is) and 43374972739 (the proof branch, which capped the sheet
    /// at `.accessibility2` and was never merged; run 43378144324 of the same branch with these bounds failed this test,
    /// naming all four parts):
    ///
    /// | part                          | default | largest, as is | ratio | largest, capped | ratio | bound |
    /// | ----------------------------- | ------- | -------------- | ----- | --------------- | ----- | ----- |
    /// | the field                     | 22.0    | 65.0           | 2.95  | 41.3            | 1.88  | 2.4   |
    /// | the status line               | 52.0    | 93.3           | 1.79  | 69.7            | 1.34  | 1.55  |
    /// | the regular-expression switch | 52.0    | 155.3          | 2.99  | 109.7           | 2.11  | 2.5   |
    /// | the "Search results" heading  | 40.3    | 83.3           | 2.07  | 59.7            | 1.48  | 1.75  |
    ///
    /// The parts do not share one bound because they do not grow alike: the status line and the heading carry padding
    /// that does not grow, so their ratios are lower, and the field is a single line of text.
    private static let minimumGrowth: [String: CGFloat] = [
        TextMouthUITestCase.searchFieldLabel: 2.4,
        "the status line": 1.55,
        "Use regular expression": 2.5,
        "Search results": 1.75,
    ]

    /// The Search in Book sheet with results, at the largest size: its text grows with the text size (so the findings of
    /// Apple's Dynamic Type audit on it, which `SearchUITests` reports and does not fail, are not that text stays small),
    /// and none of it is cut.
    ///
    /// **Growth** is measured, not left to the audit: each of the four parts the audit named is at least its
    /// `minimumGrowth` times as tall at the largest size as at the default size, in the same test, on the same book and
    /// search. A part drawn in a fixed font would be as tall at both sizes, and one capped at Accessibility 2 or any
    /// smaller size falls short of its bound. Every part's heights and ratio are printed on every run, and the failure
    /// names every part that fell short, not only the first. **Clipping** is the audit's `textClipped` kind, which fails
    /// the test but for the same findings as the other screens accept. Typing makes sound, so the test runs only where
    /// sound is allowed, on a GitHub runner.
    func testTheSearchSheetHoldsAtTheLargestText() throws {
        let normal = try openSearchSheet(typing: SearchUITests.word)
        let normalHeights = try searchPartHeights(in: normal)
        // One app at a time: the second launch is of the same app.
        normal.terminate()

        let large = try openSearchSheet(typing: SearchUITests.word, textSize: Self.largestText)
        let largeHeights = try searchPartHeights(in: large)
        var shortfalls: [String] = []
        for part in Self.searchParts {
            let before = normalHeights[part] ?? 0
            let after = largeHeights[part] ?? 0
            let ratio = before > 0 ? after / before : 0
            let bound = Self.minimumGrowth[part] ?? 0
            // In the log on every run, so that a bound can be read against what the sheet measures.
            let line = "SEARCH-GROWTH \"\(part)\": default \(before) points, largest \(after) points, ratio \(ratio), bound \(bound)"
            print(line)
            NSLog("%@", line)
            if !(ratio >= bound) {
                // Short, with two decimals: the failure line of a run's summary is cut at 300 characters, and it must name
                // every part. The log's SEARCH-GROWTH lines above hold the heights.
                shortfalls.append("\"\(part)\" grew \(String(format: "%.2f", Double(ratio)))x, needs \(bound)x")
            }
        }
        XCTAssertTrue(
            shortfalls.isEmpty,
            "Search sheet text did not grow: " + shortfalls.joined(separator: "; ")
        )
        keepScreenshot(of: large, named: "Search in Book at the largest text")
        // The keyboard's own Search key puts it away, as the sheet's audit test does, so that the audit reads the sheet.
        let searchKey = large.keyboards.buttons["Search"]
        if searchKey.waitForExistence(timeout: 5) {
            searchKey.tap()
        }
        try audit(
            large, screen: "Search in Book sheet at the largest text", types: .textClipped,
            accepting: [.navigationTitle("Search in Book"), .navigationSubtitle(Self.bookTitle), .barItem("Back to Book"), .scrolledPastTheEdge]
        )
    }
}
