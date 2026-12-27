import XCTest

extension TextMouthUITestCase {
    /// The label of the first standard rule's row on the Text screen: the
    /// whole rule, as VoiceOver reads it.
    static let firstStandardRule = "Mr., Pattern: \\bMr\\., Replace with: Mister, Regular expression"
    /// How the Text row of Settings counts the standard rules, and the Text
    /// screen's count line under them.
    static let standardRuleCount = "15 rules (15 enabled)"
    /// The Reset to Defaults button's label on the Text screen.
    static let resetTextRules = "Reset all rules to factory defaults"

    /// Opens Settings from the library of `app`, swipes up until the Text
    /// row can be touched, and presses it, leaving the Text screen open
    /// (DR32). The swipes stop at the row or at the list's end, never at a
    /// count (`swipe(to:towardTheEnd:in:)`). Nothing here makes sound.
    func openTheTextScreen(in app: XCUIApplication) throws {
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        let row = app.buttons["Text"]
        try swipe(to: row, towardTheEnd: true, in: app)
        tap(row, until: app.navigationBars["Text"], in: app, what: "the Text row")
    }
}

/// The iPhone's Text screen (DR32): its order, the Mac's Text tab's; Apple's
/// audit; a rule's row opens its editor, whose fields and switches read in
/// order with the Mac's labels; Reset to Defaults asks first, in the Mac's
/// words; a rule is turned off from its menu, and the row and Settings say
/// so; and a rule is added by typing.
///
/// The app runs in a sandbox of its own (TEXTMOUTH_UI_TEST), whose rules are
/// the standard ones at every launch. Nothing here plays. The tests that
/// type run only where sound is allowed. None opens the system's file
/// picker or exporter. What VoiceOver does on this screen is
/// `PhoneTextRulesVoiceOverUITests`'.
@MainActor
final class PhoneTextRulesUITests: TextMouthUITestCase {
    /// Read settled rows, counts, prompts and editor values. Keep motion when a field takes the keyboard.
    override class var showsAnimations: Bool { false }

    /// The editor's fields and switches, by the Mac's labels.
    private enum Editor {
        static let title = "Edit Substitution Rule"
        static let pattern = "Search pattern"
        static let replacement = "Replacement text. Leave empty to skip matched text."
    }

    /// The label the threshold's number field and its stepper share, as on
    /// the Mac.
    private static let threshold = "Collapse runs of at least"

    // MARK: - The Screen's Order and Audit

    /// The Text screen, pushed from Settings' Text row, passes Apple's audit
    /// as it first appears, with Dynamic Type reported and not failed, as
    /// for Settings (`ScreenOrderUITests.testSettingsPassesTheAudit`), and
    /// reads in the Mac's Text tab's order: the switch that turns the rules
    /// on, Add Rule, Import Rules…, Export Rules…, and Reset to Defaults by
    /// the Mac's labels; the Rules heading and the standard rules, each one
    /// element that says the whole rule, with On as its value; the count
    /// and the help on reordering; then the Repeated Symbols heading and
    /// its controls, the threshold as the Mac's pair of a number field and
    /// a stepper. The list is longer than the screen, so it is read a page
    /// at a time. Last, the Text row of Settings says how many rules there
    /// are and how many are on as its value. One test, so the screen is
    /// launched once for all three.
    func testTheTextScreenPassesTheAuditAndHasTheMacsOrder() throws {
        let app = try appToRead(on: .emptyLibrary, settingsAt: .text)
        try openTheTextScreen(in: app)
        try audit(app, screen: "Text", informing: .dynamicType, accepting: [.navigationTitle("Text")])

        let elements = try elementsScrolling(in: app)
        assertOrder([
            "Text",
            "Enable text substitutions",
            "Add a new substitution rule",
            "Import rules from a pronunciation lexicon file",
            "Export rules as a pronunciation lexicon file",
            Self.resetTextRules,
            "Rules",
            Self.firstStandardRule,
            "Mrs., Pattern: \\bMrs\\., Replace with: Missus, Regular expression",
            "Dr., Pattern: \\bDr\\., Replace with: Doctor, Regular expression",
            "Skip footnote brackets, Pattern: \\[\\d+\\], Action: skip, Regular expression",
            Self.standardRuleCount,
            "Use Move Up and Move Down, or drag, to reorder. Rules apply top to bottom.",
            "Repeated Symbols",
            "Repeated symbol style",
            Self.threshold,
            Self.threshold,
            "Never collapse: read every symbol",
            "Symbols that form runs",
            "Reset symbols to default",
            "A run is one symbol repeated…",
        ], in: elements)

        // Each rule is one element, a button, whose value says it is on.
        let rule = try XCTUnwrap(elements.first { $0.label == Self.firstStandardRule }, Self.describe(elements))
        XCTAssertEqual(rule.type, .button)
        XCTAssertEqual(rule.value, "On")
        // The style row says the standard style as its value.
        let style = try XCTUnwrap(elements.first { $0.label == "Repeated symbol style" }, Self.describe(elements))
        XCTAssertEqual(style.value, "Say how many: runs of 4 or more are read as a count")
        // The threshold is two controls under one label, the Mac's pair: a field holding the number, to type it,
        // then a stepper that says it with its unit, to move it by one.
        // The visible caption under the same label is hidden from VoiceOver in the app. Train 1213-0012's log shows
        // a third, valueless element there but not its type, so this says the guess out loud: the caption is the one
        // static text under the label, and a failure here names every element's type.
        let kinds = elements.filter { $0.label == Self.threshold }.map { "\($0.type.rawValue):\($0.value ?? "nil")" }
        XCTAssertEqual(elements.filter { $0.label == Self.threshold && $0.type == .staticText }.count, 1, "Types and values under the threshold label: \(kinds)")
        let thresholds = elements.filter { $0.label == Self.threshold && $0.type != .staticText }
        XCTAssertEqual(thresholds.map(\.value), ["4", "4 symbols"], Self.describe(elements))
        XCTAssertEqual(thresholds.first?.type, .textField, "The threshold has no number field: \(Self.describe(elements))")

        // Back in Settings, the Text row counts the rules.
        let back = app.navigationBars["Text"].buttons.element(boundBy: 0)
        XCTAssertTrue(back.appears(within: Self.patience), "No Back button:\n\(app.debugDescription)")
        back.tap()
        let row = app.buttons["Text"]
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No Text row after leaving the screen:\n\(app.debugDescription)")
        XCTAssertEqual(row.value as? String, Self.standardRuleCount)
        leaveSettings(in: app)
    }

    /// Goes back from the Text screen through Settings to the Library, and leaves the app there for the next test.
    private func leaveTheTextScreen(in app: XCUIApplication) {
        tap(app.navigationBars["Text"].buttons.element(boundBy: 0), until: app.navigationBars["Settings"], in: app, what: "Back")
        leaveSettings(in: app)
    }

    // MARK: - The Editor

    /// A rule's row is a button whose value says the rule is on; pressing it
    /// opens the editor, which reads its title, Cancel and Save, the three
    /// fields, the switches, and the Test group in order; Cancel closes it
    /// with the rule as it was.
    func testARuleOpensItsEditorAndCancelLeavesItAsItWas() throws {
        let app = try appToRead(on: .emptyLibrary, settingsAt: .text)
        try openTheTextScreen(in: app)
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
        XCTAssertTrue(app.navigationBars[Editor.title].disappears(within: Self.patience), "Cancel left the editor open")
        XCTAssertTrue(app.buttons[Self.firstStandardRule].appears(within: Self.patience), "The rule changed though the editor was cancelled")
        leaveTheTextScreen(in: app)
    }

    // MARK: - Reset to Defaults

    /// Reset to Defaults asks first, with the Mac's title and its sentence
    /// naming how many rules it replaces; Cancel changes nothing.
    func testResetAsksFirstAndCancelChangesNothing() throws {
        let app = try appToRead(on: .emptyLibrary, settingsAt: .text)
        try openTheTextScreen(in: app)
        let reset = app.buttons[Self.resetTextRules]
        XCTAssertTrue(reset.appears(within: Self.patience), "No Reset to Defaults:\n\(app.debugDescription)")
        reset.tap()

        let question = app.alerts["Reset Text Rules to Defaults?"]
        XCTAssertTrue(question.waitForExistence(timeout: Self.patience), "Reset asked nothing:\n\(app.debugDescription)")
        let message = "The 15 rules in the list will be replaced by TextMouth's 15 default rules. Rules you added or changed will be lost."
        XCTAssertTrue(question.staticTexts[message].exists, "The question does not name the counts:\n\(app.debugDescription)")
        XCTAssertTrue(question.buttons["Reset"].exists, "No Reset in the question")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.disappears(within: Self.patience), "Cancel left the question up")
        XCTAssertTrue(
            app.buttons[Self.firstStandardRule].appears(within: Self.patience),
            "The rules changed though the question was cancelled"
        )
        leaveTheTextScreen(in: app)
    }

    // MARK: - A Rule's Menu

    /// A long press on a rule shows its commands; Disable turns the rule
    /// off, the row's value says Off, the count line counts one fewer on,
    /// and so does the Text row of Settings when the screen is left.
    func testARuleIsTurnedOffFromItsMenuAndTheCountsFollow() throws {
        // Only the menu's commands and the new values matter. With motion XCTest can wait a minute on each
        // side of the same open menu, even though the long press is well past the launch's first touch.
        let app = try launch(sendingBookAt: nil, settingsAt: .text)
        try openTheTextScreen(in: app)
        let rule = app.buttons[Self.firstStandardRule]
        XCTAssertTrue(rule.appears(within: Self.patience), "No row for the first standard rule:\n\(app.debugDescription)")

        rule.press(forDuration: 1.2)
        let disable = app.buttons["Disable"]
        XCTAssertTrue(disable.appears(within: Self.patience), "The row's menu has no Disable:\n\(app.debugDescription)")
        // The first rule cannot move up, and can move down.
        XCTAssertTrue(app.buttons["Move Down"].appears(within: Self.patience), "The row's menu has no Move Down")
        XCTAssertTrue(app.buttons["Delete"].appears(within: Self.patience), "The row's menu has no Delete")
        disable.tap()

        let off = NSPredicate(format: "value == %@", "Off")
        expectation(for: off, evaluatedWith: rule)
        waitForExpectations(timeout: Self.patience)

        // Back to Settings, whose Text row counts the rules that are on.
        let back = app.navigationBars["Text"].buttons.element(boundBy: 0)
        XCTAssertTrue(back.appears(within: Self.patience), "No Back button:\n\(app.debugDescription)")
        back.tap()
        let row = app.buttons["Text"]
        XCTAssertTrue(row.appears(within: Self.patience), "No Text row after leaving the screen:\n\(app.debugDescription)")
        let counted = NSPredicate(format: "value == %@", "15 rules (14 enabled)")
        expectation(for: counted, evaluatedWith: row)
        waitForExpectations(timeout: Self.patience)
    }

    // MARK: - Add Rule

    /// Add Rule opens an empty editor whose Add is dimmed until a pattern is
    /// typed; a pattern and a replacement typed and Add pressed put the rule
    /// at the end of the list, whole as VoiceOver reads it.
    func testARuleIsAddedByTyping() throws {
        try requireSound("Typing")
        let app = try launch(sendingBookAt: nil, environment: Self.withAnimations, settingsAt: .text)
        try openTheTextScreen(in: app)
        let title = "Add Substitution Rule"
        tap(app.buttons["Add a new substitution rule"], until: app.navigationBars[title], in: app, what: "Add Rule")
        let add = app.buttons["Add"]
        XCTAssertTrue(add.waitForExistence(timeout: Self.patience), "No Add in the editor:\n\(app.debugDescription)")
        XCTAssertFalse(add.isEnabled, "Add takes a rule with no pattern")

        try type("Okafor", intoFieldLabeled: Editor.pattern, in: app)
        // Add is waited for: the field's text reaches the rule a turn after the last key.
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: add)
        waitForExpectations(timeout: Self.patience)
        // The keyboard is up for the pattern, so the typing helper would not tap the next field: the replacement is
        // tapped here to take the keyboard, and the helper then types into it.
        app.textFields[Editor.replacement].tap()
        try type("Oh-kah-for", intoFieldLabeled: Editor.replacement, in: app)
        add.tap()
        XCTAssertTrue(app.navigationBars[title].disappears(within: Self.patience), "Add left the editor open")

        // The new rule is the list's last, and the count line is under it: the list is swiped until the count line is
        // made (it is made after the rule above it), or to the list's end.
        let added = app.buttons["Pattern: Okafor, Replace with: Oh-kah-for"]
        let count = app.staticTexts["16 rules (16 enabled)"]
        try swipeThroughTheList(of: app, towardTheEnd: true) { added.exists && count.exists }
        XCTAssertTrue(added.exists, "No row for the rule typed:\n\(app.debugDescription)")
        XCTAssertEqual(added.value as? String, "On")
        XCTAssertTrue(count.exists, "The count line does not count the new rule:\n\(app.debugDescription)")
    }

    /// A pattern keeps the straight quotes and the two hyphens typed into it.
    /// The iPhone's keyboard can put curly quotes and a dash in their place,
    /// and the rule would then match nothing the listener typed (B132). The
    /// filter chain's field in Filter Presets is set up as this one is.
    func testAPatternKeepsTheQuotesAndHyphensTyped() throws {
        try requireSound("Typing")
        let app = try launch(sendingBookAt: nil, environment: Self.withAnimations, settingsAt: .text)
        try openTheTextScreen(in: app)
        let title = "Add Substitution Rule"
        tap(app.buttons["Add a new substitution rule"], until: app.navigationBars[title], in: app, what: "Add Rule")
        let typed = "say \"a\" -- 'b' end"
        try type(typed, intoFieldLabeled: Editor.pattern, in: app)
        XCTAssertEqual(app.textFields[Editor.pattern].value as? String, typed, "The keyboard changed what was typed")
    }
}
