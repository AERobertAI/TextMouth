import XCTest

extension TextMouthUITestCase {
    /// The label of the first standard rule's row on the Text screen: the
    /// whole rule, as VoiceOver reads it.
    static let firstStandardRule = "Mr., Pattern: \\bMr\\., Replace with: Mister, Regular expression"
    /// How the Text row of Settings counts the standard rules, and the Text
    /// screen's count line under them.
    static let standardRuleCount = "15 rules (15 enabled)"

    /// Opens Settings from the library of `app`, swipes up until the Text
    /// row can be touched (at most ten times), and presses it, leaving the
    /// Text screen open (DR32). Nothing here makes sound.
    func openTheTextScreen(in app: XCUIApplication) {
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        let row = app.buttons["Text"]
        for _ in 0..<10 where !(row.exists && row.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(row.exists && row.isHittable, "No Text row in Settings:\n\(app.debugDescription)")
        tap(row, until: app.navigationBars["Text"], in: app, what: "the Text row")
    }
}

/// The iPhone's Text screen (DR32), beyond its order (`ScreenOrderUITests`):
/// a rule's row opens its editor, whose fields and switches read in order
/// with the Mac's labels; Reset to Defaults asks first, in the Mac's words;
/// a rule is turned off from its menu, and the row and Settings say so; and a
/// rule is added by typing.
///
/// The app runs in a sandbox of its own (TEXTMOUTH_UI_TEST), whose rules are
/// the standard ones at every launch. Nothing here plays; the one test that
/// types runs only where sound is allowed. None opens the system's file
/// picker or exporter, which a test cannot drive.
@MainActor
final class PhoneTextRulesUITests: TextMouthUITestCase {
    /// The editor's fields and switches, by the Mac's labels.
    private enum Editor {
        static let title = "Edit Substitution Rule"
        static let pattern = "Search pattern"
        static let replacement = "Replacement text. Leave empty to skip matched text."
    }

    /// The Reset to Defaults button's label.
    private static let reset = "Reset all rules to factory defaults"

    /// A rule's row is a button whose value says the rule is on; pressing it
    /// opens the editor, which reads its title, Cancel and Save, the three
    /// fields, the switches, and the Test group in order; Cancel closes it
    /// with the rule as it was.
    func testARuleOpensItsEditorAndCancelLeavesItAsItWas() throws {
        let app = try launch(sendingTheBook: false)
        openTheTextScreen(in: app)
        let rule = app.buttons[Self.firstStandardRule]
        XCTAssertTrue(rule.waitForExistence(timeout: Self.patience), "No row for the first standard rule:\n\(app.debugDescription)")
        XCTAssertEqual(rule.value as? String, "On")

        tap(rule, until: app.navigationBars[Editor.title], in: app, what: "the rule's row")
        let elements = try elementsOfSheet(titled: Editor.title, in: app)
        assertOrder([
            Editor.title, "Cancel", "Save",
            "Rule name", Editor.pattern, Editor.replacement,
            "Use regular expression matching", "Case sensitive matching",
            "Test", "Test input text", "Test this rule against the input",
        ], in: elements)
        // A regular expression has no Match whole word only switch.
        XCTAssertFalse(elements.contains { $0.label == "Match whole word only" }, Self.describe(elements))
        let pattern = try XCTUnwrap(elements.first { $0.label == Editor.pattern }, Self.describe(elements))
        XCTAssertEqual(pattern.value, "\\bMr\\.")
        keepScreenshot(of: app, named: "Text, the rule editor")

        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars[Editor.title].waitForNonExistence(timeout: Self.patience), "Cancel left the editor open")
        XCTAssertTrue(app.buttons[Self.firstStandardRule].waitForExistence(timeout: Self.patience), "The rule changed though the editor was cancelled")
    }

    /// Reset to Defaults asks first, with the Mac's title and its sentence
    /// naming how many rules it replaces; Cancel changes nothing.
    func testResetAsksFirstAndCancelChangesNothing() throws {
        let app = try launch(sendingTheBook: false)
        openTheTextScreen(in: app)
        let reset = app.buttons[Self.reset]
        XCTAssertTrue(reset.waitForExistence(timeout: Self.patience), "No Reset to Defaults:\n\(app.debugDescription)")
        reset.tap()

        let question = app.alerts["Reset Text Rules to Defaults?"]
        XCTAssertTrue(question.waitForExistence(timeout: Self.patience), "Reset asked nothing:\n\(app.debugDescription)")
        let message = "The 15 rules in the list will be replaced by TextMouth's 15 default rules. Rules you added or changed will be lost."
        XCTAssertTrue(question.staticTexts[message].exists, "The question does not name the counts:\n\(app.debugDescription)")
        XCTAssertTrue(question.buttons["Reset"].exists, "No Reset in the question")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.patience), "Cancel left the question up")
        XCTAssertTrue(app.buttons[Self.firstStandardRule].exists, "The rules changed though the question was cancelled")
    }

    /// A long press on a rule shows its commands; Disable turns the rule
    /// off, the row's value says Off, the count line counts one fewer on,
    /// and so does the Text row of Settings when the screen is left.
    func testARuleIsTurnedOffFromItsMenuAndTheCountsFollow() throws {
        let app = try launch(sendingTheBook: false)
        openTheTextScreen(in: app)
        let rule = app.buttons[Self.firstStandardRule]
        XCTAssertTrue(rule.waitForExistence(timeout: Self.patience), "No row for the first standard rule:\n\(app.debugDescription)")

        rule.press(forDuration: 1.2)
        let disable = app.buttons["Disable"]
        XCTAssertTrue(disable.waitForExistence(timeout: Self.patience), "The row's menu has no Disable:\n\(app.debugDescription)")
        // The first rule cannot move up, and can move down.
        XCTAssertTrue(app.buttons["Move Down"].exists, "The row's menu has no Move Down")
        XCTAssertTrue(app.buttons["Delete"].exists, "The row's menu has no Delete")
        disable.tap()

        let off = NSPredicate(format: "value == %@", "Off")
        expectation(for: off, evaluatedWith: rule)
        waitForExpectations(timeout: Self.patience)

        // Back to Settings, whose Text row counts the rules that are on.
        let back = app.navigationBars["Text"].buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: Self.patience), "No Back button:\n\(app.debugDescription)")
        back.tap()
        let row = app.buttons["Text"]
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No Text row after leaving the screen:\n\(app.debugDescription)")
        XCTAssertEqual(row.value as? String, "15 rules (14 enabled)")
    }

    /// Add Rule opens an empty editor whose Add is dimmed until a pattern is
    /// typed; a pattern and a replacement typed and Add pressed put the rule
    /// at the end of the list, whole as VoiceOver reads it.
    func testARuleIsAddedByTyping() throws {
        try requireSound("Typing")
        let app = try launch(sendingTheBook: false)
        openTheTextScreen(in: app)
        let title = "Add Substitution Rule"
        tap(app.buttons["Add a new substitution rule"], until: app.navigationBars[title], in: app, what: "Add Rule")
        let add = app.buttons["Add"]
        XCTAssertTrue(add.waitForExistence(timeout: Self.patience), "No Add in the editor:\n\(app.debugDescription)")
        XCTAssertFalse(add.isEnabled, "Add takes a rule with no pattern")

        try type("Okafor", intoFieldLabeled: Editor.pattern, in: app)
        XCTAssertTrue(add.isEnabled, "Add stays dimmed with a pattern typed")
        // The keyboard is up for the pattern, so the typing helper would not tap the next field: the replacement is
        // tapped here to take the keyboard, and the helper then types into it.
        app.textFields[Editor.replacement].tap()
        try type("Oh-kah-for", intoFieldLabeled: Editor.replacement, in: app)
        add.tap()
        XCTAssertTrue(app.navigationBars[title].waitForNonExistence(timeout: Self.patience), "Add left the editor open")

        // The new rule is the list's last: swipe up until its row is made, at most ten times.
        let added = app.buttons["Pattern: Okafor, Replace with: Oh-kah-for"]
        for _ in 0..<10 where !added.exists {
            app.swipeUp()
        }
        XCTAssertTrue(added.exists, "No row for the rule typed:\n\(app.debugDescription)")
        XCTAssertEqual(added.value as? String, "On")
        XCTAssertTrue(app.staticTexts["16 rules (16 enabled)"].exists, "The count line does not count the new rule:\n\(app.debugDescription)")
    }
}
