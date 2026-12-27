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
        let app = try launch(sendingBookAt: nil, settingsAt: .interfaceLanguage)
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], in: app, what: "Settings")
        return app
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

    /// Rows in a lazy list can move without a change in which ones exist. Compare their frames
    /// too, and re-read an unchanged snapshot once before treating it as the end of the list.
    private struct ScrollDirection {
        private var goingUp: Bool
        private var turned = false
        private var previous: [String]?
        private var confirming = false

        /// Begin toward the known end of the list for this search.
        init(goingUp: Bool) {
            self.goingUp = goingUp
        }

        /// Return false only after searching in both directions. Slow down on the return pass
        /// so a row skipped between two snapshots on the first pass can be found.
        @MainActor
        mutating func advance(_ list: XCUIElement, positions: [String]) -> Bool {
            if positions == previous {
                if !confirming {
                    confirming = true
                    return true
                }
                guard !turned else { return false }
                goingUp.toggle()
                turned = true
            }
            confirming = false
            previous = positions
            if goingUp {
                list.swipeUp(velocity: turned ? .slow : .default)
            } else {
                list.swipeDown(velocity: turned ? .slow : .default)
            }
            return true
        }
    }

    /// The same geometry applies to Settings and the sheet. A button behind a navigation bar
    /// can report itself hittable (train 1123-0731). Require the whole button inside the list.
    private struct ButtonState {
        let top: CGFloat
        let bottom: CGFloat
        let frame: CGRect?
        let positions: [String]
        let ready: XCUIElement?

        /// Swipe toward a distant row (System when the sheet opens at Arabic). For a clipped
        /// row use the quarter-screen drag from scrollToTheRun to avoid a second overshoot.
        @MainActor
        func moveToward(_ target: CGRect, in list: XCUIElement) {
            let up = target.midY > (top + bottom) / 2
            let margin = (bottom - top) / 2
            if target.maxY < top - margin {
                list.swipeDown()
            } else if target.minY > bottom + margin {
                list.swipeUp()
            } else {
                let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 : 0.45))
                let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.45 : 0.7))
                from.press(forDuration: 0.1, thenDragTo: to)
            }
        }
    }

    /// Take one snapshot per look. A sheet's list is the last collection view, above Settings.
    /// During presentation the bar can precede the list, so don't swipe until both are present.
    private func inspectButton(_ language: Language, in app: XCUIApplication, sheet: String?) throws -> ButtonState? {
        let root = try app.snapshot()
        var bar: (any XCUIElementSnapshot)?
        var list: (any XCUIElementSnapshot)?
        Self.walkSnapshots(of: root) { node in
            if node.elementType == .navigationBar, !node.frame.isEmpty {
                if let sheet, node.identifier != sheet, node.label != sheet,
                   !node.children.contains(where: { $0.label == sheet }) { return }
                bar = node
            }
            if node.elementType == .collectionView { list = node }
        }
        // Inspect all of Settings, even if a row has its own nested collection view.
        guard let bar, let scope = sheet == nil ? root : list, !scope.frame.isEmpty else { return nil }
        let top = max(bar.frame.maxY, scope.frame.minY)
        let bottom = min(root.frame.maxY, scope.frame.maxY)
        var positions: [String] = []
        var button: (any XCUIElementSnapshot)?
        Self.walkSnapshots(of: scope) { node in
            guard !node.label.isEmpty else { return }
            positions.append("\(node.label)@\(node.frame)")
            guard node.elementType == .button, button == nil else { return }
            if sheet == nil ? node.label == language.row : language.matches(node.label) { button = node }
        }
        var ready: XCUIElement?
        if let button, !button.frame.isEmpty, button.frame.minY >= top, button.frame.maxY <= bottom + 1 {
            let candidate = app.buttons[button.label].firstMatch
            if candidate.isHittable { ready = candidate }
        }
        return ButtonState(top: top, bottom: bottom, frame: button?.frame, positions: positions, ready: ready)
    }

    /// Find the Language button in Settings or a choice in the named sheet. Only swipe the
    /// sheet's own list, since swiping the app can dismiss it. System is always the first choice.
    private func findButton(_ language: Language, in app: XCUIApplication, sheet: String? = nil) throws -> XCUIElement {
        var direction = ScrollDirection(goingUp: sheet == nil || !language.isSystem)
        var list: XCUIElement? = sheet == nil ? app : nil
        var state = try inspectButton(language, in: app, sheet: sheet)
        let deadline = Date().addingTimeInterval(Self.patience)
        try Self.repeatUntilOrStopped(state?.ready != nil, atMost: sheet == nil ? 20 : 15) {
            guard Date() < deadline else { return false }
            if let current = state {
                if list == nil { list = app.collectionViews.allElementsBoundByIndex.last }
                guard let list else { return false }
                if let frame = current.frame, !frame.isEmpty {
                    current.moveToward(frame, in: list)
                } else if !direction.advance(list, positions: current.positions) {
                    return false
                }
            }
            state = try inspectButton(language, in: app, sheet: sheet)
            return true
        }
        let wanted = sheet == nil ? language.row : language.value
        return try XCTUnwrap(state?.ready, "Expected a tappable \(wanted) in \(sheet ?? "Settings"). "
                             + "Frame \(String(describing: state?.frame)), top \(String(describing: state?.top)), "
                             + "bottom \(String(describing: state?.bottom)). Saw \(app.debugDescription)")
    }

    /// Open the picker in the current language and tap the requested choice. Return only when the
    /// sheet is gone and the new title and Language button are present together without scrolling.
    private func choose(_ language: Language, in app: XCUIApplication, from current: Language = .system) throws -> [Element] {
        let row = try findButton(current, in: app)
        tap(row, until: app.navigationBars[current.row], in: app, what: "the \"\(current.row)\" row")
        let choice = try findButton(language, in: app, sheet: current.row)
        // Exclude launch and scrolling. The switch can finish while XCTest is still waiting for the tap.
        let began = ContinuousClock.now
        choice.tap()
        return try waitForSwitch(in: app, from: current, to: language, since: began)
    }

    /// The app applies the choice in onDismiss. A snapshot can still show the old bar, a sheet
    /// whose title changed, or just the new title. Require one coherent screen, without waiting
    /// a separate minute for each piece. All 40 choices in ten GitHub logs took at most 3.74 seconds
    /// including the tap. Allow one of the shared tap helper's five-second waits (Q69).
    private func waitForSwitch(
        in app: XCUIApplication, from current: Language, to wanted: Language, since began: ContinuousClock.Instant
    ) throws -> [Element] {
        let limit: Duration = .seconds(5)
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
            let elapsed = began.duration(to: .now)
            if closed, hasTitle, row?.value == wanted.value {
                // A late first snapshot can already show the right words. Check its time too.
                print("Interface language \(current.value) to \(wanted.value) in \(elapsed)")
                XCTAssertLessThanOrEqual(elapsed, limit, "Slow switch from \(current.value) to \(wanted.value)")
                return elements
            }
            if elapsed >= limit {
                XCTFail("After \(elapsed) expected \(current.row) and \(wanted.row) sheets closed, title \(wanted.title), "
                        + "button \(wanted.row) saying \(wanted.value). Saw bars \(bars), "
                        + "button value \(row?.value ?? "<missing>"), elements \(Self.describe(elements))")
                return elements
            }
        } while true
    }

    /// Read About and its version together, or just the requested heading. The lazy form can
    /// expose a heading before making the next row, so finding the heading alone isn't enough.
    @discardableResult
    private func readSection(
        _ heading: String,
        version: String? = nil,
        startingFrom initial: [Element],
        in app: XCUIApplication,
        goingUp: Bool = true
    ) throws -> [Element] {
        var elements = initial
        var direction = ScrollDirection(goingUp: goingUp)

        /// Spanish starts the combined label with Versión. Arabic can put the number first.
        func complete() -> Bool {
            guard elements.contains(where: { $0.label == heading }) else { return false }
            guard let version else { return true }
            return elements.contains { version == "Versión" ? $0.label.hasPrefix(version) : $0.label.contains(version) }
        }

        let deadline = Date().addingTimeInterval(Self.patience)
        let found = try Self.repeatUntilOrStopped(complete(), atMost: 20) {
            guard Date() < deadline else { return false }
            let positions = elements.map { "\($0.label)@\($0.frame)" }
            guard direction.advance(app, positions: positions) else { return false }
            elements = try elementsInOrder(of: app)
            return true
        }
        let expected = version.map { "\(heading) with \($0)" } ?? heading
        XCTAssertTrue(found, "Expected \(expected) in one Settings snapshot. Saw \(Self.describe(elements))")
        return elements
    }

    /// Settings has one navigation button. Require it to exist before reading its position,
    /// since the zero frame of a missing button would otherwise be on the left.
    private func checkBack(in app: XCUIApplication, language: Language, onRight: Bool) throws {
        let bar = app.navigationBars[language.title]
        let button = bar.buttons.firstMatch
        let back = try XCTUnwrap(Self.snapshot(of: button), "Expected Back in \(language.title). Saw \(app.debugDescription)")
        let middle = app.frame.midX
        let side = onRight ? "right" : "left"
        XCTAssertTrue(!back.frame.isEmpty && (onRight ? back.frame.midX > middle : back.frame.midX < middle),
                      "Expected Back on the \(side) in \(language.title). Saw \(back.label) at \(back.frame), screen middle \(middle)")
    }

    /// Spanish and back: Settings' own headings read in Spanish after the choice, with no restart and the screen kept, and
    /// System puts English back. The Language row says the chosen language by its own name.
    func testSpanishAndBackToSystem() throws {
        let app = try openSettingsAtTheLanguageRow()
        let withRow = try choose(.spanish, in: app)
        keepScreenshot(of: app, named: "Settings in Spanish")
        // "About" and "Version" in the catalog's Spanish, right below Interface Language.
        try readSection("Acerca de", version: "Versión", startingFrom: withRow, in: app)

        let englishTitle = try choose(.system, in: app, from: .spanish)
        let english = try readSection("About", startingFrom: englishTitle, in: app)
        XCTAssertFalse(english.contains { $0.label == "Acerca de" }, "Still Spanish: \(Self.describe(english))")
    }

    /// Arabic: Settings' headings read in Arabic, and the screen reads from right to left: the navigation bar's Back button
    /// is at the right edge and the form itself gives the distant Times heading a right-to-left layout.
    func testArabicLaysTheScreenOutFromRightToLeft() throws {
        let app = try openSettingsAtTheLanguageRow()
        try checkBack(in: app, language: .system, onRight: false)

        let withRow = try choose(.arabic, in: app)
        keepScreenshot(of: app, named: "Settings in Arabic")
        let arabic = try readSection("حول", version: "الإصدار", startingFrom: withRow, in: app)
        // Times is several sections above Language. Read a heading the form has to make afresh
        // in Arabic, without first swiping to the bottom and waiting there to turn around.
        let times = try readSection("الأوقات", startingFrom: arabic, in: app, goingUp: false)
        XCTAssertTrue(times.contains { $0.label == "الأوقات" && $0.identifier == "times-rtl" },
                      "Expected right-to-left Times (الأوقات, times-rtl). Saw \(Self.describe(times))")
        try checkBack(in: app, language: .arabic, onRight: true)

        // Back to System, which puts English and the left-to-right layout back. The row is worded in Arabic now.
        let english = try choose(.system, in: app, from: .arabic)
        XCTAssertFalse(english.contains { $0.label == "الإعدادات" }, "Still Arabic: \(Self.describe(english))")
        try checkBack(in: app, language: .system, onRight: false)
        let restored = try readSection("About", startingFrom: english, in: app)
        XCTAssertTrue(restored.contains { $0.label == "About" && $0.identifier == "about-ltr" },
                      "Expected left-to-right About (about-ltr). Saw \(Self.describe(restored))")
    }
}
