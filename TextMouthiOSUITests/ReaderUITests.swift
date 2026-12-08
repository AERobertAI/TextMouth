import XCTest

/// The reader, as XCUITest reads it in the simulator, opened on a text book
/// sent to the app: its 21 elements in the spec's order (under "VoiceOver's
/// order"), what its controls hold before anything is pressed, and Apple's
/// accessibility audit. Nothing that sounds is pressed here: Play, which plays,
/// is pressed in `PlaybackUITests` (it runs only where sound is allowed), and
/// Where Am I? speaks, so no test presses it. Book Actions and Show text as,
/// which are silent, are pressed.
final class ReaderUITests: TextMouthUITestCase {

    /// The reader's elements after Back and the title, in the spec's order:
    /// Book content, then Skip backward, Play, and Skip forward (FR54), then
    /// the grid, Show text as last (FR78). A skip button's label names the
    /// unit, so only its start is fixed.
    static let controls = [
        "Book content", "Skip backward…", "Play", "Skip forward…",
        "Where Am I?", "Navigation unit", "Speed",
        "Add bookmark", "Bookmarks", "Headings",
        "Go To", "Return to previous reading position", "Book Actions",
        "Show text as",
    ]

    /// Labels gone from the reader: the heading buttons, for everyone (FR54).
    static let goneControls = ["Previous Heading", "Next Heading"]

    /// The items of the Book Actions menu, in its order (FR51, FR54).
    static let bookActionItems = ["Search in Book", "Sleep Timer", "Voice", "Book Info", "Export this book"]

    /// The reader opens on the book, titled with it, with Back first and its
    /// controls in the spec's order after the title.
    func testTheReaderHasTheSpecsOrder() throws {
        let app = try launchIntoTheReader()
        let bar = app.navigationBars[Self.bookTitle]
        XCTAssertTrue(bar.waitForExistence(timeout: Self.patience), "The reader isn't titled with the book:\n\(app.debugDescription)")
        XCTAssertEqual(bar.buttons.firstMatch.label, "Library", "Back is named for where it goes")

        let elements = try elementsInOrder(of: app)
        assertOrder(["Library", Self.bookTitle] + Self.controls, in: elements)
        for gone in Self.goneControls {
            XCTAssertFalse(elements.contains { $0.label == gone }, "\(gone) is still on the reader: \(Self.describe(elements))")
        }
        keepScreenshot(of: app, named: "Reader")
    }

    /// Before anything is pressed: Play says "Play" with no value, a text
    /// book moves by sentence, no timer shows (FR51), no bookmark is counted,
    /// and Book content holds the book's text from its place.
    func testTheControlsHoldTheirFirstValues() throws {
        let app = try launchIntoTheReader()
        let play = app.buttons["Play"]
        XCTAssertEqual(play.label, "Play")
        XCTAssertTrue((play.value as? String ?? "").isEmpty, "Play's value: \(String(describing: play.value))")

        let elements = try elementsInOrder(of: app)
        func value(of label: String) -> String? {
            elements.first { $0.label == label }?.value
        }
        XCTAssertEqual(value(of: "Navigation unit"), "Sentence")
        // Go To says the place, its time at least (FR50).
        XCTAssertFalse((value(of: "Go To") ?? "").isEmpty, "Go To says no place: \(Self.describe(elements))")
        XCTAssertFalse(elements.contains { $0.label == "Sleep Timer" }, "A Sleep Timer shows with no timer running: \(Self.describe(elements))")
        XCTAssertTrue((value(of: "Bookmarks") ?? "").isEmpty, "No bookmark yet: \(value(of: "Bookmarks") ?? "")")
        XCTAssertTrue(elements.contains { $0.label.hasPrefix("Skip forward") && $0.label.hasSuffix("Sentence") }, "The skips don't name the unit")

        let text = try XCTUnwrap(value(of: "Book content"), "Book content holds no text")
        XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Book content is blank")
        XCTAssertLessThanOrEqual(text.count, 20_000, "More than the passage's limit")
    }

    /// Book content is one element, one swipe for VoiceOver (FR48): nothing
    /// labeled stands between it and Play's row, which begins with Skip
    /// backward (FR54), as a paragraph of its own would, and it is the
    /// screen's main area, taller than Play.
    ///
    /// The text view's own scroll bars ("Vertical scroll bar, 5 pages", train
    /// 1127-1548) are in XCUITest's tree, which also lists what lies inside
    /// an element, as it lists a cell's labels. VoiceOver stops at an element
    /// and never visits what is inside it, so the bars are passed over only
    /// where they are Book content's own descendants, as this checks: beside
    /// it, they would be stops of their own.
    func testBookContentIsOneElementAndTheMainArea() throws {
        let app = try launchIntoTheReader()
        let content = try XCTUnwrap(Self.snapshot(labeled: "Book content", in: try app.snapshot()), "No Book content")
        let inside = Self.labeledDescendants(of: content)
        XCTAssertTrue(
            inside.allSatisfy { $0.contains("scroll bar") },
            "Something besides its scroll bars inside Book content: \(inside)"
        )
        let elements = try elementsInOrder(of: app)
        let index = try XCTUnwrap(elements.firstIndex { $0.label == "Book content" }, "No Book content")
        // What follows Book content once its own descendants are passed.
        let next = index + 1 + inside.count
        let after = elements.indices.contains(next) ? elements[next].label : "nothing"
        XCTAssertTrue(after.hasPrefix("Skip backward"), "The element after Book content: \(Self.describe(elements))")
        let play = try XCTUnwrap(elements.first { $0.label == "Play" })
        XCTAssertGreaterThan(elements[index].frame.height, play.frame.height, "Book content is smaller than Play")
    }

    // MARK: - Show Text As (FR78)

    /// The text book Show text as is tried on, its title its file's name.
    /// Alice opens on its cover, a chapter with one picture and no words,
    /// where neither way of showing the text has any to find, so this book's
    /// first chapter is words alone.
    private static let sampleTitle = "Show Text Sample"
    /// Its text: two paragraphs, so the formatted text holds two blocks.
    private static let sampleText = """
        The ferry left the north pier at seven, its deck stacked with crates of oranges.

        On the far bank a brass band was tuning up for the evening.

        """

    /// Show text as starts at "Plain text" and each press shows the book's
    /// text the next way, in Book content's place:
    /// - "Formatted text": a web view holding the book's own words (its
    ///   first text is found in what the plain text held), before Play's row;
    /// - "Hidden": no text at all, and every other control in its place;
    /// - "Plain text" again: the screen as it began.
    /// Play is reached in each. Nothing here sounds: the book stays paused.
    func testShowTextAsGoesThroughItsThreeWays() throws {
        let book = try writeFileToSend(named: "\(Self.sampleTitle).txt", data: Data(Self.sampleText.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        let button = app.buttons["Show text as"]
        XCTAssertTrue(button.appears(within: Self.patience), "No Show text as on the reader:\n\(app.debugDescription)")
        // The choice is kept between launches: put Plain text back whatever
        // happens, so no later test opens a reader without its plain text.
        addTeardownBlock { @MainActor in
            for _ in 0..<3 where button.exists && (button.value as? String) != "Plain text" {
                button.tap()
                _ = Self.waitForChange(of: button)
            }
        }
        XCTAssertEqual(button.value as? String, "Plain text", "Show text as does not start at Plain text")
        let plainElements = try elementsInOrder(of: app)
        let plain = try XCTUnwrap(plainElements.first { $0.label == "Book content" }?.value, "Book content holds no text")

        // Formatted text.
        try press(button, expecting: "Formatted text", in: app)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: Self.patience), "No web view for the formatted text:\n\(app.debugDescription)")
        let firstText = web.staticTexts.firstMatch
        XCTAssertTrue(firstText.waitForExistence(timeout: Self.patience), "The formatted text holds no words:\n\(app.debugDescription)")
        let words = Self.squeezed(firstText.label)
        print("FORMATTED_UI texts=\(web.staticTexts.count) firstLength=\(words.count)")
        XCTAssertFalse(words.isEmpty, "The formatted text's first element has no words")
        XCTAssertTrue(
            Self.squeezed(plain).contains(words),
            "The formatted text's first words are not the book's: \(words.prefix(120))"
        )
        XCTAssertFalse(app.textViews["Book content"].exists, "The plain text shows beside the formatted text")
        let formatted = try elementsInOrder(of: app)
        assertOrder([firstText.label] + Self.controls.dropFirst(), in: formatted)
        XCTAssertTrue(app.buttons["Play"].exists, "No Play under the formatted text")
        XCTAssertGreaterThan(web.frame.height, app.buttons["Play"].frame.height, "The formatted text is smaller than Play")
        keepScreenshot(of: app, named: "Formatted text")

        // Hidden.
        try press(button, expecting: "Hidden", in: app)
        XCTAssertFalse(app.webViews.firstMatch.exists, "The formatted text still shows while hidden")
        XCTAssertFalse(app.textViews["Book content"].exists, "The plain text shows while hidden")
        let hidden = try elementsInOrder(of: app)
        XCTAssertFalse(hidden.contains { $0.label == "Book content" }, "Book content is on the screen while hidden: \(Self.describe(hidden))")
        assertOrder(["Library", Self.sampleTitle] + Self.controls.dropFirst(), in: hidden)
        XCTAssertTrue(app.buttons["Play"].isHittable, "Play cannot be reached with the text hidden")
        keepScreenshot(of: app, named: "Text hidden")

        // Plain text again.
        try press(button, expecting: "Plain text", in: app)
        XCTAssertTrue(app.textViews["Book content"].waitForExistence(timeout: Self.patience), "The plain text did not come back")
        assertOrder(["Library", Self.sampleTitle] + Self.controls, in: try elementsInOrder(of: app))
        XCTAssertTrue(app.buttons["Play"].exists)
    }

    /// Taps `button` and waits for its value to become `value`.
    private func press(_ button: XCUIElement, expecting value: String, in app: XCUIApplication) throws {
        button.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: button)
        XCTAssertEqual(
            XCTWaiter().wait(for: [changed], timeout: Self.patience), .completed,
            "Show text as never said \(value); it says \(String(describing: button.value)):\n\(app.debugDescription)"
        )
    }

    /// Waits up to five seconds for `button`'s value to change from what it
    /// is now; returns whether it did.
    @MainActor
    private static func waitForChange(of button: XCUIElement) -> Bool {
        let before = button.value as? String ?? ""
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before), object: button)
        return XCTWaiter().wait(for: [changed], timeout: 5) == .completed
    }

    /// `text` with each run of white space made one space, and none at its
    /// ends: a paragraph's words whatever its line breaks.
    private static func squeezed(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - Reading the Tree

    /// The first element labeled `label` in `root`'s tree, depth first.
    private static func snapshot(labeled label: String, in root: any XCUIElementSnapshot) -> (any XCUIElementSnapshot)? {
        var stack: [any XCUIElementSnapshot] = [root]
        while let next = stack.popLast() {
            if next.label == label { return next }
            stack.append(contentsOf: next.children.reversed())
        }
        return nil
    }

    /// The labels of `root`'s descendants that have one, depth first, as
    /// `elementsInOrder(of:)` lists them after `root`.
    private static func labeledDescendants(of root: any XCUIElementSnapshot) -> [String] {
        var found: [String] = []
        var stack = Array(root.children.reversed())
        while let next = stack.popLast() {
            if !next.label.isEmpty { found.append(next.label) }
            stack.append(contentsOf: next.children.reversed())
        }
        return found
    }

    /// Book Actions opens a menu of Search in Book, Sleep Timer, Voice, Book
    /// Info, and Export this book, in that order, none of which is on the reader by itself, and
    /// its Book Info opens the Book Information sheet (FR51).
    func testBookActionsOpensItsMenu() throws {
        let app = try launchIntoTheReader()
        let before = try elementsInOrder(of: app)
        for item in Self.bookActionItems {
            XCTAssertFalse(before.contains { $0.label == item }, "\(item) is loose in the reader: \(Self.describe(before))")
        }
        tap(app.buttons["Book Actions"], until: app.buttons["Book Info"], in: app, what: "Book Actions")
        assertOrder(Self.bookActionItems, in: try elementsInOrder(of: app))
        keepScreenshot(of: app, named: "Book Actions")
        app.buttons["Book Info"].tap()
        XCTAssertTrue(
            app.navigationBars["Book Information"].waitForExistence(timeout: Self.patience),
            "Book Info in the menu opened no sheet:\n\(app.debugDescription)"
        )
    }

    /// Each control is big enough to find by touch: at least 44 points tall,
    /// Apple's smallest, as `PhoneControlButton.minimumHeight` holds them.
    func testEveryControlIsBigEnoughToTouch() throws {
        let app = try launchIntoTheReader()
        let elements = try elementsInOrder(of: app)
        for label in Self.controls.dropFirst() {
            let prefix = label.hasSuffix("…") ? String(label.dropLast()) : label
            let control = try XCTUnwrap(elements.first { $0.label.hasPrefix(prefix) }, "No \(label)")
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "\(control.label) is \(control.frame.height) points tall")
        }
    }

    /// The reader passes Apple's audit, with the book loaded and paused.
    func testTheReaderPassesTheAudit() throws {
        let app = try launchIntoTheReader()
        try audit(app, screen: "reader", accepting: [.navigationTitle(Self.bookTitle)])
    }
}
