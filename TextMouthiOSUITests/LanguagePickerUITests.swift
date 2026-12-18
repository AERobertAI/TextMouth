import XCTest

/// The Interface Language picker on the iPhone (FR39): Settings has a Language section whose row opens the choices; choosing
/// Spanish words the screen in Spanish at once, without a restart, and choosing System puts English back; choosing Arabic
/// words it in Arabic and lays it out from right to left.
///
/// The app runs in a sandbox of its own (TEXTMOUTH_UI_TEST), so the choice is kept in its sandboxed store, never in the
/// real domain. Nothing here makes sound: no book is sent, nothing is played or typed.
@MainActor
final class LanguagePickerUITests: TextMouthUITestCase {
    /// The Language row's label, in English. The row and the choices' title are worded in the interface language, so after
    /// a switch they are found by that language's words.
    private static let row = "Interface Language"
    /// The row's label, and the choices' title, in the catalog's Spanish.
    private static let spanishRow = "Idioma de la interfaz"
    /// The row's label, and the choices' title, in the catalog's Arabic.
    private static let arabicRow = "لغة الواجهة"

    /// Start Settings at Interface Language in the test sandbox. Keep the normal search as a fallback
    /// if the form hasn't laid out that row when it first receives the scroll request.
    private func openSettingsAtTheLanguageRow() throws -> XCUIApplication {
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_LANGUAGE_PICKER": "1"])
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        try scrollToTheLanguageRow(in: app)
        return app
    }

    /// How a choice row in the Interface Language sheet is recognized by its accessibility label, matched in memory against
    /// one snapshot instead of repeating predicate IPC queries across the whole app tree.
    private struct ChoiceMatcher: Sendable {
        /// A short description for failure messages.
        let description: String
        /// Returns whether `label` is the choice wanted.
        let matches: @Sendable (String) -> Bool
        /// Whether the choice is usually further down the list (`true`) or near its top (`false`, for System at row 0).
        let prefersScrollingDownward: Bool

        /// The first choice, System, whose label ends with the name of the language it gives (the simulator's English),
        /// however the word "System" is worded in the interface language.
        static let system = ChoiceMatcher(
            description: "label ENDSWITH \"(English)\"",
            matches: { $0.hasSuffix("(English)") },
            prefersScrollingDownward: false
        )

        /// A language's choice, which begins with the language's own name.
        static func language(_ ownName: String) -> ChoiceMatcher {
            ChoiceMatcher(
                description: "label BEGINSWITH \"\(ownName)\"",
                matches: { $0.hasPrefix(ownName) },
                prefersScrollingDownward: true
            )
        }
    }

    /// One snapshot's view of Settings while scrolling to the Interface Language row.
    private struct SettingsRowState {
        /// Bottom edge of Settings' navigation bar (0 when none is found).
        let barMaxY: CGFloat
        /// Bottom edge of the app window.
        let appMaxY: CGFloat
        /// Frame of the row button, if materialized in this snapshot.
        let rowFrame: CGRect?
        /// Non-empty labels visible in this snapshot, used to detect either end of the list.
        let visibleLabels: [String]
        /// Whether the row is cleanly below the bar, inside the screen, and hittable.
        let isReady: Bool
    }

    /// One snapshot's view of the Interface Language choices sheet.
    private struct SheetChoiceState {
        /// Bottom edge of the sheet's navigation bar, or nil when the sheet is no longer open.
        let barMaxY: CGFloat?
        /// Bottom edge of the sheet's list (or app window).
        let listMaxY: CGFloat
        /// Frame of the matching choice button, if materialized in the sheet's list.
        let matchFrame: CGRect?
        /// Button labels materialized in the sheet's list, for end-of-list detection and failure messages.
        let buttonLabels: [String]
        /// The hittable choice button ready to tap, or nil if scrolling is still needed.
        let readyButton: XCUIElement?

        /// Whether the choice is below the sheet's bar, inside the sheet, and ready to tap.
        var isReady: Bool { readyButton != nil }
    }

    /// Walks `root` depth-first with an explicit stack, visiting every snapshot including empty-label containers such as
    /// navigation bars and collection views.
    private static func walkSnapshots(of root: any XCUIElementSnapshot, visit: (any XCUIElementSnapshot) -> Void) {
        var stack: [any XCUIElementSnapshot] = [root]
        while let node = stack.popLast() {
            visit(node)
            stack.append(contentsOf: node.children.reversed())
        }
    }

    /// Reads Settings once from `app.snapshot()` to locate `row`, the navigation bar edge, and the visible labels.
    /// Only asks XCUITest `isHittable` when the row is already inside the viewport below the bar.
    private func inspectSettingsRow(named row: String, in app: XCUIApplication) throws -> SettingsRowState {
        let root = try app.snapshot()
        var barMaxY: CGFloat = 0
        var rowFrame: CGRect?
        var visibleLabels: [String] = []
        Self.walkSnapshots(of: root) { node in
            if node.elementType == .navigationBar, !node.frame.isEmpty {
                barMaxY = max(barMaxY, node.frame.maxY)
            }
            if rowFrame == nil, node.elementType == .button, node.label == row {
                rowFrame = node.frame
            }
            if !node.label.isEmpty {
                visibleLabels.append(node.label)
            }
        }
        let isReady: Bool
        if let frame = rowFrame, !frame.isEmpty, frame.minY >= barMaxY, frame.maxY <= root.frame.maxY + 1 {
            isReady = app.buttons[row].isHittable
        } else {
            isReady = false
        }
        return SettingsRowState(
            barMaxY: barMaxY,
            appMaxY: root.frame.maxY,
            rowFrame: rowFrame,
            visibleLabels: visibleLabels,
            isReady: isReady
        )
    }

    /// Reads the choices sheet once from `app.snapshot()`, finding its navigation bar, its list (the last collection view
    /// in the tree, over Settings' own form), and any materialized choice button matching `matcher`.
    private func inspectSheet(
        in app: XCUIApplication,
        row: String,
        matching matcher: ChoiceMatcher,
        cachedList: XCUIElement?
    ) throws -> SheetChoiceState {
        let root = try app.snapshot()
        var barMaxY: CGFloat?
        var sheetList: (any XCUIElementSnapshot)?
        Self.walkSnapshots(of: root) { node in
            if node.elementType == .navigationBar,
               node.identifier == row || node.label == row || node.children.contains(where: { $0.label == row }) {
                barMaxY = node.frame.maxY
            }
            if node.elementType == .collectionView {
                sheetList = node
            }
        }
        let listMaxY = sheetList.flatMap { $0.frame.isEmpty ? nil : $0.frame.maxY } ?? root.frame.maxY
        guard let barMaxY else {
            return SheetChoiceState(barMaxY: nil, listMaxY: listMaxY, matchFrame: nil, buttonLabels: [], readyButton: nil)
        }
        var buttonLabels: [String] = []
        var matched: (label: String, frame: CGRect)?
        Self.walkSnapshots(of: sheetList ?? root) { node in
            guard node.elementType == .button, !node.label.isEmpty else { return }
            buttonLabels.append(node.label)
            if matched == nil, matcher.matches(node.label) {
                matched = (node.label, node.frame)
            }
        }
        var readyButton: XCUIElement?
        if let matched, !matched.frame.isEmpty, matched.frame.minY >= barMaxY, matched.frame.maxY <= listMaxY + 1 {
            let container: XCUIElement = cachedList ?? app
            let candidate = container.buttons[matched.label].firstMatch
            if candidate.isHittable {
                readyButton = candidate
            }
        }
        return SheetChoiceState(
            barMaxY: barMaxY,
            listMaxY: listMaxY,
            matchFrame: matched?.frame,
            buttonLabels: buttonLabels,
            readyButton: readyButton
        )
    }

    /// Tracks bidirectional scrolling across a lazy list: reverses once when a swipe leaves visible labels unchanged, and
    /// stops once both ends have been reached.
    private struct ScrollDirection {
        /// Whether the next swipe moves toward the list's end (`swipeUp`); `false` moves toward its start (`swipeDown`).
        var goingUp: Bool
        private var turned = false
        private var previousLabels: [String]?

        /// Records the labels visible before a swipe. Flips direction at an end and returns `false` after both ends.
        mutating func nextTurn(labels: [String]) -> Bool {
            if let previousLabels, previousLabels == labels {
                if turned { return false }
                goingUp.toggle()
                turned = true
            }
            previousLabels = labels
            return true
        }

        /// Clears the last seen labels after a directed nudge so the next search turn does not compare across it.
        mutating func resetHistory() {
            previousLabels = nil
        }
    }

    /// Scrolls Settings until the row labelled `row` is below the navigation bar and can be tapped, inspecting one snapshot
    /// per look. Uses fast swipes to cross the long list quickly toward the Language section, gentle swipes when nudging a
    /// clipped row or returning from the bottom, and stops if both ends are reached.
    private func scrollToTheLanguageRow(in app: XCUIApplication, row: String = LanguagePickerUITests.row) throws {
        var state = try inspectSettingsRow(named: row, in: app)
        var direction = ScrollDirection(goingUp: true)
        let found = try Self.repeatUntilOrStopped(state.isReady, atMost: 20) {
            if let frame = state.rowFrame, !frame.isEmpty {
                // The row is already materialized but clipped under the navigation bar or at the bottom edge:
                // nudge it gently into view instead of flinging past it.
                direction.resetHistory()
                if frame.minY < state.barMaxY {
                    app.swipeDown()
                } else if frame.maxY > state.appMaxY + 1 {
                    app.swipeUp()
                } else if direction.goingUp {
                    app.swipeUp()
                } else {
                    app.swipeDown()
                }
            } else {
                guard direction.nextTurn(labels: state.visibleLabels) else { return false }
                if direction.goingUp { app.swipeUp(velocity: .fast) } else { app.swipeDown() }
            }
            state = try inspectSettingsRow(named: row, in: app)
            return true
        }
        XCTAssertTrue(found, "No \"\(row)\" row in Settings:\n\(app.debugDescription)")
    }

    /// Opens the choices from the row labelled `row`, in the words of the interface language now in use, and taps the one
    /// `matcher` finds. `rowAfter` is the same title in the language the choice switches to: the open choices are worded
    /// again at once, so they have closed only when neither title is left.
    private func choose(
        _ matcher: ChoiceMatcher,
        in app: XCUIApplication,
        from row: String = LanguagePickerUITests.row,
        to rowAfter: String
    ) throws {
        tap(app.buttons[row], until: app.navigationBars[row], in: app, what: "the \"\(row)\" row")
        // The list makes its rows lazily, sorts the languages by their own names, and opens at the current choice, so the row
        // wanted may be above or below. Each look takes one snapshot of the sheet instead of repeating predicate queries:
        // a row counts as ready only when it is below the sheet's navigation bar and inside the list (train 1123-0731 tapped
        // a row scrolled under the bar and chose nothing). The swipe is made on the sheet's own list (looked up once, only if
        // scrolling is needed), not on the whole app, whose swipe can drag the sheet itself, and stops if the sheet is gone.
        var cachedList: XCUIElement?
        var state = try inspectSheet(in: app, row: row, matching: matcher, cachedList: cachedList)
        var direction = ScrollDirection(goingUp: matcher.prefersScrollingDownward)
        let ready = try Self.repeatUntilOrStopped(state.isReady, atMost: 15) {
            guard let barMaxY = state.barMaxY else { return false }
            let list: XCUIElement
            if let existing = cachedList {
                list = existing
            } else {
                guard let found = app.collectionViews.allElementsBoundByIndex.last else { return false }
                cachedList = found
                list = found
            }
            if let frame = state.matchFrame, !frame.isEmpty {
                direction.resetHistory()
                if frame.minY < barMaxY {
                    // Far above the viewport (such as System when opened at Arabic) takes a normal swipe;
                    // a row sitting just under the bar gets a slow nudge so momentum does not carry it past.
                    list.swipeDown(velocity: frame.maxY < 0 ? .default : .slow)
                } else if frame.maxY > state.listMaxY + 1 {
                    list.swipeUp(velocity: .slow)
                } else if direction.goingUp {
                    list.swipeUp(velocity: .slow)
                } else {
                    list.swipeDown(velocity: .slow)
                }
            } else {
                guard direction.nextTurn(labels: state.buttonLabels) else { return false }
                if direction.goingUp { list.swipeUp() } else { list.swipeDown() }
            }
            state = try inspectSheet(in: app, row: row, matching: matcher, cachedList: cachedList)
            return true
        }
        guard ready, let target = state.readyButton else {
            let seen = state.buttonLabels.joined(separator: " | ")
            XCTFail("No such choice \(matcher.description), at \(String(describing: state.matchFrame)) under a bar ending at \(String(describing: state.barMaxY)). The buttons now made: \(seen)")
            return
        }
        target.tap()
        // Checking `exists` first avoids `waitForNonExistence`'s ~1-second polling floor when the sheet has already closed.
        for title in [row, rowAfter] {
            let titleBar = app.navigationBars[title]
            if titleBar.exists, !titleBar.waitForNonExistence(timeout: Self.patience) {
                // What is on the screen, sheet and all, so a failure says whether the choices were left open or only their bar.
                XCTFail("The choices stayed open, as \"\(title)\":\n\(app.debugDescription)")
            }
        }
    }

    /// Waits for Settings' navigation bar title to read `title` after a language switch, then returns the screen's elements
    /// from one snapshot. Checks one snapshot first so an already-reworded screen pays no wait; otherwise waits on the
    /// navigation bar's title element without fixed sleeps or scrolling.
    private func waitForScreenTitle(_ title: String, in app: XCUIApplication) throws -> [Element] {
        let initial = try elementsInOrder(of: app)
        if initial.contains(where: { $0.label == title }) {
            return initial
        }
        let titleElement = app.navigationBars.descendants(matching: .any)[title].firstMatch
        let appeared = titleElement.waitForExistence(timeout: Self.patience)
        let elements = try elementsInOrder(of: app)
        XCTAssertTrue(
            appeared || elements.contains(where: { $0.label == title }),
            "No \"\(title)\" in: \(Self.describe(elements))"
        )
        return elements
    }

    /// Returns `initial` if an element matching `predicate` is already on screen; otherwise scrolls Settings (in the given direction,
    /// reversing once at the list's end) until one appears, with one snapshot per swipe and no fixed sleep.
    private func ensureElement(
        describedAs name: String,
        startingFrom initial: [Element],
        in app: XCUIApplication,
        goingUp: Bool = true,
        matching predicate: (Element) -> Bool
    ) throws -> [Element] {
        var elements = initial
        if elements.contains(where: predicate) {
            return elements
        }
        var direction = ScrollDirection(goingUp: goingUp)
        let found = try Self.repeatUntilOrStopped(elements.contains(where: predicate), atMost: 20) {
            guard direction.nextTurn(labels: elements.map(\.label)) else { return false }
            if direction.goingUp { app.swipeUp() } else { app.swipeDown() }
            elements = try elementsInOrder(of: app)
            return true
        }
        XCTAssertTrue(found, "No \"\(name)\" in: \(Self.describe(elements))")
        return elements
    }

    /// Returns `initial` if `label` is already on screen; otherwise scrolls Settings until it appears.
    private func ensureLabel(_ label: String, startingFrom initial: [Element], in app: XCUIApplication) throws -> [Element] {
        try ensureElement(describedAs: label, startingFrom: initial, in: app) { $0.label == label }
    }

    /// Spanish and back: Settings' own headings read in Spanish after the choice, with no restart and the screen kept, and
    /// System puts English back. The Language row says the chosen language by its own name.
    func testSpanishAndBackToSystem() throws {
        let app = try openSettingsAtTheLanguageRow()
        try choose(ChoiceMatcher.language("Español"), in: app, to: Self.spanishRow)
        // The screen that was open is worded again in place: its title reads "Ajustes" and the Language row, which the
        // screen is still scrolled to, is a button worded in Spanish too, saying the language by its own name.
        let reworded = try waitForScreenTitle("Ajustes", in: app)
        let withRow = try ensureElement(describedAs: "\(Self.spanishRow) button", startingFrom: reworded, in: app) {
            $0.label == Self.spanishRow && $0.type == .button
        }
        let languageRow = try XCTUnwrap(withRow.first { $0.label == Self.spanishRow && $0.type == .button })
        XCTAssertEqual(languageRow.value, "Español", "The row says the language by its own name")
        keepScreenshot(of: app, named: "Settings in Spanish")
        // "About" and "Version" in the catalog's Spanish, right below Interface Language.
        let spanish = try ensureLabel("Acerca de", startingFrom: withRow, in: app)
        XCTAssertTrue(spanish.contains { $0.label == "Versión" || $0.label.hasPrefix("Versión") }, "Spanish Settings: \(Self.describe(spanish))")

        try scrollToTheLanguageRow(in: app, row: Self.spanishRow)
        try choose(ChoiceMatcher.system, in: app, from: Self.spanishRow, to: Self.row)
        let englishTitle = try waitForScreenTitle("Settings", in: app)
        let english = try ensureLabel("About", startingFrom: englishTitle, in: app)
        XCTAssertFalse(english.contains { $0.label == "Acerca de" }, "Still Spanish: \(Self.describe(english))")
    }

    /// Arabic: Settings' headings read in Arabic, and the screen reads from right to left: the navigation bar's Back button
    /// is at the right edge and the form itself gives the distant Times heading a right-to-left layout.
    func testArabicLaysTheScreenOutFromRightToLeft() throws {
        let app = try openSettingsAtTheLanguageRow()
        let backBeforeTheSwitch = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backBeforeTheSwitch.exists)
        XCTAssertLessThan(backBeforeTheSwitch.frame.midX, app.frame.midX, "Back starts at the left, in English")

        try choose(ChoiceMatcher.language("العربية"), in: app, to: Self.arabicRow)
        // The screen that was open is worded again in place: its title reads "الإعدادات", the Language row says "العربية",
        // and the About section right below it reads "حول" and "الإصدار" without scrolling away from the Language row.
        let reworded = try waitForScreenTitle("الإعدادات", in: app)
        let withRow = try ensureElement(describedAs: "\(Self.arabicRow) button", startingFrom: reworded, in: app) {
            $0.label == Self.arabicRow && $0.type == .button
        }
        let languageRow = try XCTUnwrap(withRow.first { $0.label == Self.arabicRow && $0.type == .button })
        XCTAssertEqual(languageRow.value, "العربية", "The row says the language by its own name")
        keepScreenshot(of: app, named: "Settings in Arabic")
        let arabic = try ensureLabel("حول", startingFrom: withRow, in: app)
        XCTAssertTrue(arabic.contains { $0.label.contains("الإصدار") }, "Arabic Settings: \(Self.describe(arabic))")
        // Times is several sections above Language. Read a heading the form has to make afresh
        // in Arabic, without first swiping to the bottom and waiting there to turn around.
        let times = try ensureElement(describedAs: "Times (الأوقات)", startingFrom: arabic, in: app, goingUp: false) {
            $0.label == "الأوقات"
        }
        XCTAssertTrue(times.contains { $0.label == "الأوقات" && $0.identifier == "times-rtl" },
                      "Expected right-to-left Times (الأوقات, times-rtl). Saw \(Self.describe(times))")
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertGreaterThan(back.frame.midX, app.frame.midX, "Back moved to the right, the reading direction of Arabic")

        // Back to System, which puts English and the left-to-right layout back. The row is worded in Arabic now.
        try scrollToTheLanguageRow(in: app, row: Self.arabicRow)
        try choose(ChoiceMatcher.system, in: app, from: Self.arabicRow, to: Self.row)
        // English is back: the title reads "Settings" and no Arabic title remains.
        let english = try waitForScreenTitle("Settings", in: app)
        XCTAssertFalse(english.contains { $0.label == "الإعدادات" }, "Still Arabic: \(Self.describe(english))")
        XCTAssertLessThan(app.navigationBars.buttons.element(boundBy: 0).frame.midX, app.frame.midX, "Back returned to the left in English")
        let restored = try ensureLabel("About", startingFrom: english, in: app)
        XCTAssertTrue(restored.contains { $0.label == "About" && $0.identifier == "about-ltr" },
                      "Expected left-to-right About (about-ltr). Saw \(Self.describe(restored))")
    }
}
