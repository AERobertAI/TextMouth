import XCTest

/// The Interface Language picker on the iPhone (FR39): Settings has a Language section whose row opens the choices; choosing
/// Spanish words the screen in Spanish at once, without a restart, and choosing System puts English back; choosing Arabic
/// words it in Arabic and lays it out from right to left.
///
/// The app runs in a sandbox of its own (TEXTMOUTH_UI_TEST), so the choice is kept in its sandboxed store, never in the
/// real domain. Nothing here makes sound: no book is sent, nothing is played or typed.
@MainActor
final class LanguagePickerUITests: TextMouthUITestCase {
    /// The words the picker should leave on the open screen. System on the runner means English.
    private struct Language: Sendable {
        let title: String
        let row: String
        let value: String

        static let system = Language(title: "Settings", row: "Interface Language", value: "System (English)")
        static let spanish = Language(title: "Ajustes", row: "Idioma de la interfaz", value: "Español")
        static let arabic = Language(title: "الإعدادات", row: "لغة الواجهة", value: "العربية")

        /// System comes first in the sheet. Its translated name still ends in the system language.
        var isSystem: Bool { row == Self.system.row }

        /// The other choices start with the language's own name, in any interface language.
        func matches(_ label: String) -> Bool {
            isSystem ? label.hasSuffix("(English)") : label.hasPrefix(value)
        }
    }

    /// Start Settings at Interface Language in the test sandbox. Keep the normal search as a fallback
    /// if the form hasn't laid out that row when it first receives the scroll request.
    private func openSettingsAtTheLanguageRow() throws -> XCUIApplication {
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_LANGUAGE_PICKER": "1"])
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        try scrollToTheLanguageRow(in: app)
        return app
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
        matching matcher: Language,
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
    private func scrollToTheLanguageRow(in app: XCUIApplication, row: String = Language.system.row) throws {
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

    /// Open the picker in the current language and tap the requested choice. Return only when the
    /// sheet is gone and the new title and Language button are present together without scrolling.
    private func choose(_ matcher: Language, in app: XCUIApplication, from current: Language = .system) throws -> [Element] {
        let row = current.row
        tap(app.buttons[row], until: app.navigationBars[row], in: app, what: "the \"\(row)\" row")
        // The list makes its rows lazily, sorts the languages by their own names, and opens at the current choice, so the row
        // wanted may be above or below. Each look takes one snapshot of the sheet instead of repeating predicate queries:
        // a row counts as ready only when it is below the sheet's navigation bar and inside the list (train 1123-0731 tapped
        // a row scrolled under the bar and chose nothing). The swipe is made on the sheet's own list (looked up once, only if
        // scrolling is needed), not on the whole app, whose swipe can drag the sheet itself, and stops if the sheet is gone.
        var cachedList: XCUIElement?
        var state = try inspectSheet(in: app, row: row, matching: matcher, cachedList: cachedList)
        var direction = ScrollDirection(goingUp: !matcher.isSystem)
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
            XCTFail("No tappable choice for \(matcher.value) in \(row). Frame \(String(describing: state.matchFrame)), "
                    + "bar bottom \(String(describing: state.barMaxY)), list bottom \(state.listMaxY). Saw \(app.debugDescription)")
            return []
        }
        target.tap()
        return try waitForSwitch(in: app, from: current, to: matcher)
    }

    /// The app applies the choice in onDismiss. A snapshot can still show the old bar, a sheet
    /// whose title changed, or just the new title. Require one coherent screen, without waiting
    /// a separate minute for each piece. Allow two of the shared tap helper's five-second waits.
    private func waitForSwitch(in app: XCUIApplication, from current: Language, to wanted: Language) throws -> [Element] {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            let root = try app.snapshot()
            var bars: [String] = []
            var hasTitle = false
            var elements: [Element] = []
            Self.walkSnapshots(of: root) { node in
                if node.elementType == .navigationBar {
                    bars.append(node.identifier)
                    // A matching identifier alone doesn't prove that the title is spoken.
                    Self.walkSnapshots(of: node) { child in
                        bars.append(child.label)
                        if child.label == wanted.title { hasTitle = true }
                    }
                }
                guard !node.label.isEmpty else { return }
                elements.append(Element(type: node.elementType, label: node.label, value: node.value.map { "\($0)" },
                                        frame: node.frame, identifier: node.identifier))
            }
            let row = elements.first { $0.type == .button && $0.label == wanted.row }
            let closed = !bars.contains(current.row) && !bars.contains(wanted.row)
            if closed, hasTitle, row?.value == wanted.value { return elements }
            if Date() >= deadline {
                XCTFail("Expected \(current.row) and \(wanted.row) sheets closed, title \(wanted.title), "
                        + "button \(wanted.row) saying \(wanted.value). Saw bars \(bars), "
                        + "button value \(row?.value ?? "<missing>"), elements \(Self.describe(elements))")
                return elements
            }
        } while true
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
        let withRow = try choose(.spanish, in: app)
        keepScreenshot(of: app, named: "Settings in Spanish")
        // "About" and "Version" in the catalog's Spanish, right below Interface Language.
        let spanish = try ensureLabel("Acerca de", startingFrom: withRow, in: app)
        XCTAssertTrue(spanish.contains { $0.label == "Versión" || $0.label.hasPrefix("Versión") }, "Spanish Settings: \(Self.describe(spanish))")

        try scrollToTheLanguageRow(in: app, row: Language.spanish.row)
        let englishTitle = try choose(.system, in: app, from: .spanish)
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

        let withRow = try choose(.arabic, in: app)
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
        try scrollToTheLanguageRow(in: app, row: Language.arabic.row)
        let english = try choose(.system, in: app, from: .arabic)
        XCTAssertFalse(english.contains { $0.label == "الإعدادات" }, "Still Arabic: \(Self.describe(english))")
        XCTAssertLessThan(app.navigationBars.buttons.element(boundBy: 0).frame.midX, app.frame.midX, "Back returned to the left in English")
        let restored = try ensureLabel("About", startingFrom: english, in: app)
        XCTAssertTrue(restored.contains { $0.label == "About" && $0.identifier == "about-ltr" },
                      "Expected left-to-right About (about-ltr). Saw \(Self.describe(restored))")
    }
}
