import XCTest

/// A walk through a group of the Mac app's screens, its windows, sheets and questions, as `WalkThroughScreens` describes it. A
/// subclass is a group, which starts from the Library, a book's window or Settings.
@MainActor
class ScreenWalk: MacUITestCase, WalkThroughScreens {
    /// How a screen is closed once it has been read.
    enum Closing {
        /// Escape, as often as given: twice for a sheet that came out of another sheet.
        case escape(Int)
        /// Command-W, for a window.
        case closeWindow
        /// A button, by its name.
        case button(String)
        /// Not at all: what follows starts from it.
        case stays
    }

    /// How long a window has to go.
    private static let screenPatience: TimeInterval = 20

    /// The title of each sample's book, as its window said it.
    private static var titles: [String: String] = [:]

    static let secondsForATest: TimeInterval = 600

    func test1TheWalk() throws { try goOn() }
    func test2TheWalkGoesOnAfterACrash() throws { try goOn() }
    func test3TheWalkGoesOnAfterASecondCrash() throws { try goOn() }
    func test4TheWalkComesToItsEnd() throws { try goOn(mustFinish: true) }

    /// The group's screens. This class itself has none.
    func walk() throws {}

    /// Launches TextMouth, and waits for the Library.
    func launchForTheWalk() throws -> XCUIApplication {
        try XCTSkipIf(type(of: self) == ScreenWalk.self, "The groups of screens are its subclasses.")
        let app = try launch()
        XCTAssertTrue(library(of: app).waitForExistence(timeout: Self.patience), "No Library:\n\(app.debugDescription)")
        return app
    }

    /// Closes a question of macOS's own that stands in the way, and says in the log what it asks. On GitHub's Macs one can come up
    /// in front of every window, and it took the clicks meant for what was under it.
    override func setUp() async throws {
        try await super.setUp()
        _ = addUIInterruptionMonitor(withDescription: "a question of macOS's own") { question in
            let words = question.staticTexts.allElementsBoundByIndex.map { "\($0.value ?? $0.label)" }
            let buttons = question.buttons.allElementsBoundByIndex.map(\.title)
            print("SYSTEM QUESTION: \(words.joined(separator: " ")) \(buttons)")
            let refusal = question.buttons["action-button-2"]
            (refusal.exists ? refusal : question.buttons.firstMatch).click()
            return true
        }
    }

    /// Keeps the words of each failure, for the test method after one that the failure cut off.
    override nonisolated func record(_ issue: XCTIssue) {
        WalkedScreens.keep(issue)
        super.record(issue)
    }

    // MARK: Reading a screen

    /// Reads the screen `name`, which `open` opens, and closes it as `closing` says (`read(_:showing:partly:opening:closing:)`).
    func read(
        _ name: String, showing own: String, partly: Bool = false, closing: Closing = .escape(1), opening open: () throws -> Void
    ) throws {
        let close: (() throws -> Void)? = switch closing {
        // A sheet that closes needs the time to go before the next one hears the key.
        case .escape(let times): { for _ in 0..<times { self.key(.escape); self.pause(1) } }
        case .closeWindow: { self.key("w", .command) }
        case .button(let title): { try self.press(title) }
        case .stays: nil
        }
        try read(name, showing: own, partly: partly, opening: open, closing: close)
    }

    /// Reads the window in front whole, as it shows after `change`, for a screen that looks like another: a further view of the
    /// Library, say.
    func readFrontWindow(_ name: String, after change: () throws -> Void = {}) throws {
        guard isNew(name) else { return }
        try attempt(name, orSay: "NOT SHOWN") {
            try change()
            // Nothing says that it has come, so it gets the time to.
            pause(2)
            let window = try app.snapshot().children.first { $0.elementType == .window }
            guard let window else { throw Missing("no window") }
            say("\(name) (\(window.title))", "\(FormattedTreeSample.elements(from: window).count) elements read")
        }
    }

    /// Does what the group's next screens need, once in a run: a folder made, a bookmark set.
    func once(_ what: String, _ preparation: () throws -> Void) throws {
        guard isNew("Preparing \(what)") else { return }
        try attempt("Preparing \(what)", orSay: "NOT DONE", preparation)
    }

    /// Leaves TextMouth with its windows alone: Escape closes a menu or a sheet, and a launch what stays.
    func settle() throws {
        for _ in 0..<2 { key(.escape); pause(0.5) }
        if app.sheets.firstMatch.exists || app.dialogs.firstMatch.exists { try start() }
    }

    // MARK: What a person does

    /// The Library's window.
    var library: XCUIElement { library(of: app) }

    /// Presses a key with its modifiers.
    func key(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags) {
        app.typeKey(key, modifierFlags: modifiers)
    }

    /// Presses a key that has a name, such as Escape.
    func key(_ key: XCUIKeyboardKey) {
        app.typeKey(key, modifierFlags: [])
    }

    /// Chooses an item of the menu bar by the titles on the way to it. The pointer resting on an item opens its submenu.
    func menu(_ titles: String...) throws {
        // The menu bar is TextMouth's only while TextMouth is in front, and right after a window closed it may not be.
        app.activate()
        let bar = try found(app.menuBars.menuBarItems[titles[0]], "menu \(titles[0])")
        bar.click()
        // A menu may need a moment: on GitHub, TextMouth's own showed no item for the first three seconds. A click while the sheet
        // before it still goes can open none.
        if !bar.menuItems.firstMatch.waitForExistence(timeout: 6) {
            key(.escape)
            bar.click()
        }
        for title in titles.dropFirst().dropLast() { try found(bar.menuItems[title], "\(title) in the menu").hover() }
        let path = titles.joined(separator: " > ")
        let item = try found(bar.menuItems[titles[titles.count - 1]], path)
        guard item.isEnabled else { throw Missing("\(path), which is dimmed") }
        item.click()
    }

    /// Clicks the button whose name is `name`, or holds it if `partly`, and scrolls to it first. `window` is where it is, if
    /// another window may show the same words.
    func press(_ name: String, partly: Bool = false, in window: XCUIElement? = nil) throws {
        let sign = partly ? "CONTAINS" : "=="
        let named = NSPredicate(format: "label \(sign) %@ OR title \(sign) %@", name, name)
        let places = window?.descendants(matching: .any) ?? app.windows.descendants(matching: .any)
        let button = try found(places.matching(named).firstMatch, "button \(name)")
        let list = app.windows.scrollViews.containing(named).firstMatch
        for _ in 0..<15 {
            // One that lies half under the list's lower edge counts as hittable, but a click on its middle can land on what is there.
            guard list.exists, !button.isHittable || button.frame.maxY > list.frame.maxY else { break }
            print("PRESS \(name): \(button.frame) isn't whole in \(list.frame)")
            list.scroll(byDeltaX: 0, deltaY: -200)
        }
        button.click()
    }

    /// Types `text` into the field called `name`, in place of what it holds.
    func enter(_ text: String, into name: String) throws {
        let named = NSPredicate(format: "label == %@ OR title == %@", name, name)
        let field = try found(app.windows.descendants(matching: .any).matching(named).firstMatch, "field \(name)")
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }

    /// Checks every box of the sheet in front, so that the rows show which one brings.
    func checkEveryBox() throws {
        let boxes = app.sheets.checkBoxes
        try found(boxes.firstMatch, "box to check")
        for box in boxes.allElementsBoundByIndex where box.isHittable && box.isEnabled && "\(box.value ?? "")" == "0" {
            box.click()
        }
    }

    /// Chooses the file or folder at `path` in the open panel in front, where Shift-Command-G asks for a path.
    func choose(_ path: String) {
        pause(2)
        key("g", [.command, .shift])
        pause(1)
        app.typeText(path)
        key(.return)
        pause(2)
        key(.return)
    }

    // MARK: What the script made

    /// The path of the file `name` among those that `runner_mac_ui.py` made for the walks.
    func fixture(_ name: String) throws -> String { try made("TEXTMOUTH_MAC_UI_FILES") + "/" + name }

    /// The address of the page `name` of the web site that `runner_mac_ui.py` serves on the same computer.
    func page(_ name: String) throws -> String { try made("TEXTMOUTH_MAC_UI_SITE") + "/" + name }

    /// What the script says in the variable `name`.
    private func made(_ name: String) throws -> String {
        try XCTUnwrap(ProcessInfo.processInfo.environment[name], "runner_mac_ui.py sets \(name)")
    }

    /// Quits TextMouth as a person does, and starts it again.
    func restart() throws {
        key("q", .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: Self.patience), "TextMouth doesn't quit")
        try start()
    }

    // MARK: Books

    /// The Library's row whose words begin with `title`.
    func row(_ title: String) -> XCUIElement {
        library.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@ OR title BEGINSWITH %@", title, title)).firstMatch
    }

    /// Clicks the Library's row of `title`, which selects it.
    func select(_ title: String) throws { try found(row(title), "row of \(title)").click() }

    /// Opens the Library's row of `title`, a book, an episode, a folder or a feed, with Return: a click in the middle of a row
    /// only selects it.
    func openRow(_ title: String) throws {
        try select(title)
        key(.return)
    }

    /// Chooses a command of the context menu of the Library's row of `title`.
    func contextMenu(of title: String, _ command: String) throws {
        try found(row(title), "row of \(title)").rightClick()
        try found(app.windows.menuItems[command].firstMatch, "\(command) in the menu of \(title)").click()
    }

    /// Adds the sample `name` to the library, with no window of it left open, and returns the book's title.
    @discardableResult
    func add(_ name: String) throws -> String {
        if let title = Self.titles[name] { return title }
        let title = try openNew(name)
        try closeReader()
        return title
    }

    /// Has the window of the sample `name` in front: opened as a new book, or by its row in the Library when it is closed.
    func showReader(of name: String) throws {
        let window = reader(of: app), title = Self.titles[name]
        if window.exists {
            if let title, window.title.hasPrefix("Book: \(title)") { return }
            try closeReader()
        }
        if let title {
            try openRow(title)
            try found(window, "reader of \(title)", within: Self.patience)
        } else {
            _ = try openNew(name)
        }
    }

    /// Opens the sample `name`, which the library doesn't have yet, as Finder does, and returns the book's title.
    private func openNew(_ name: String) throws -> String {
        app.open(Self.ownBook(name))
        let window = try found(reader(of: app), "reader of \(name)", within: Self.patience)
        // "Book: ", the title, and " by " with the author if there is one.
        let title = window.title.dropFirst("Book: ".count).components(separatedBy: " by ")[0]
        Self.titles[name] = title
        return title
    }

    /// Closes the book's window in front. The menus Library and Book each show only while their window is the one in front.
    func closeReader() throws {
        key("w", .command)
        guard reader(of: app).waitForNonExistence(timeout: Self.screenPatience) else { throw Missing("end of the book's window") }
    }
}
