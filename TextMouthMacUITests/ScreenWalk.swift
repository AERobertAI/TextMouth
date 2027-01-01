import XCTest

/// A walk through a group of the Mac app's screens, its windows, sheets and questions: each is opened as a person opens it, read
/// whole from this process, as VoiceOver reads it, and closed.
///
/// Reading Settings ended TextMouth twice, by a row whose label SwiftUI and AppKit asked each other for without end (B500, B502),
/// and no test had read those tabs. So every screen leaves one line in the log: how many elements were read, TEXTMOUTH ENDED, or
/// NOT SHOWN. All but the first fail the test.
///
/// A group is a subclass that says in `walk()` which screens it goes through. Each screen opens from the group's own starting
/// place (the Library, a book's window, Settings) and leaves it as it was, so one that fails doesn't spoil the next.
/// XCTest ends a test whose app it has lost, so the walk goes on in the next of the test methods, past the screens tried already.
@MainActor
class ScreenWalk: MacUITestCase {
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

    /// The most seconds a walk may take. `runner_mac_ui.py` allows no test more.
    private static let allowance: TimeInterval = 600

    /// How long a screen has to come, and to go.
    private static let screenPatience: TimeInterval = 20

    /// The screens and the preparations that this run has tried, by their group and name.
    private static var tried: Set<String> = []

    /// The groups whose walk came to its end.
    private static var finished: Set<String> = []

    /// The screen being opened and read, by which the next test method knows where a lost app ended the one before.
    private static var current: String?

    /// The title of each sample's book, as its window said it.
    private static var titles: [String: String] = [:]

    /// TextMouth, launched anew by each test method and after each screen that ended it.
    private(set) var app: XCUIApplication!

    func test1TheWalk() throws { try goOn() }
    func test2TheWalkGoesOnAfterACrash() throws { try goOn() }
    func test3TheWalkGoesOnAfterASecondCrash() throws { try goOn() }
    func test4TheWalkGoesOnAfterAThirdCrash() throws { try goOn() }

    /// The group's screens, each by a call of `read`. It runs again from its start after a crash, when `read` and `once` pass over
    /// what was tried.
    func walk() throws {}

    /// Walks on from where this run's walk of the group stands.
    private func goOn() throws {
        try XCTSkipIf(type(of: self) == ScreenWalk.self, "The groups of screens are its subclasses.")
        let group = String(describing: type(of: self))
        if let current = Self.current {
            print("SCREEN \(current): TEXTMOUTH ENDED")
            Self.current = nil
        }
        guard !Self.finished.contains(group) else { return print("WALK \(group): every screen has been tried") }
        executionTimeAllowance = Self.allowance
        try start()
        try walk()
        Self.finished.insert(group)
    }

    /// Launches TextMouth, after an end by force if it still runs, and waits for the Library.
    private func start() throws {
        app = try launch()
        XCTAssertTrue(library.waitForExistence(timeout: Self.patience), "No Library:\n\(app.debugDescription)")
    }

    // MARK: Reading a screen

    /// Opens the screen `name` with `open`, reads it whole and closes it. `own` is what shows there and nowhere else: a label,
    /// title, value or identifier, or a part of one if `partly`.
    func read(
        _ name: String, showing own: String, partly: Bool = false, closing: Closing = .escape(1), opening open: () throws -> Void
    ) throws {
        guard Self.tried.insert("\(type(of: self)): \(name)").inserted else { return }
        Self.current = name
        // What shows already can't tell that the screen came.
        if (try? screen(showing: own, partly: partly)) != nil { XCTFail("\(own) shows before \(name) is opened") }
        try open()
        var elements: [any XCUIElementSnapshot]?
        do {
            try wait { elements = try screen(showing: own, partly: partly); return elements != nil }
        } catch {
            return try goOnWithoutTextMouth(after: name, error)
        }
        Self.current = nil
        guard let elements else {
            print("SCREEN \(name): NOT SHOWN")
            XCTFail("\(name) doesn't show \(own). What shows:\n\(whatShows())")
            return try settle()
        }
        print("SCREEN \(name): \(elements.count) elements read")
        try close(name, showing: own, partly: partly, closing)
    }

    /// Reads the window in front whole, as it shows after `change`, for a screen that looks like another: a further view of the
    /// Library, say.
    func readFrontWindow(_ name: String, after change: () -> Void = {}) throws {
        guard Self.tried.insert("\(type(of: self)): \(name)").inserted else { return }
        Self.current = name
        change()
        // Nothing says that it has come, so it gets the time to.
        pause(2)
        do {
            let tree = try app.snapshot()
            let window = tree.children.first { $0.elementType == .window }
            let elements = window.map(FormattedTreeSample.elements(from:)) ?? []
            print("SCREEN \(name) (\(window?.title ?? "no window")): \(elements.isEmpty ? "NOT SHOWN" : "\(elements.count) elements read")")
            XCTAssertFalse(elements.isEmpty, "\(name) has no window")
        } catch {
            return try goOnWithoutTextMouth(after: name, error)
        }
        Self.current = nil
    }

    /// Does what the group's next screens need, once in a run: a folder made, a bookmark set.
    func once(_ what: String, _ preparation: () throws -> Void) rethrows {
        guard Self.tried.insert("\(type(of: self)) has \(what)").inserted else { return }
        try preparation()
    }

    /// The screen that shows `own`, with every element in it: the innermost window, sheet, question or popover around the element
    /// that does. Nil when no element outside the menu bar does; an error when TextMouth doesn't answer.
    private func screen(showing own: String, partly: Bool) throws -> [any XCUIElementSnapshot]? {
        let kinds: Set<XCUIElement.ElementType> = [.window, .sheet, .dialog, .alert, .popover]
        let tree = try app.snapshot()
        var stack: [(element: any XCUIElementSnapshot, screen: any XCUIElementSnapshot)] = [(tree, tree)]
        while let (element, around) = stack.popLast() {
            if element.elementType == .menuBar { continue }
            let screen = kinds.contains(element.elementType) ? element : around
            let words = FormattedTreeSample.words(of: element) + [element.identifier]
            if words.contains(where: { partly ? $0.contains(own) : $0 == own }) { return FormattedTreeSample.elements(from: screen) }
            stack += element.children.reversed().map { ($0, screen) }
        }
        return nil
    }

    /// Closes the screen `name`, and checks that it went.
    private func close(_ name: String, showing own: String, partly: Bool, _ closing: Closing) throws {
        switch closing {
        // A sheet that closes needs the time to go before the next one hears the key.
        case .escape(let times): for _ in 0..<times { key(.escape); pause(1) }
        case .closeWindow: key("w", .command)
        case .button(let title): press(title)
        case .stays: return
        }
        var isGone = false
        do {
            try wait { isGone = try screen(showing: own, partly: partly) == nil; return isGone }
        } catch {
            return try goOnWithoutTextMouth(after: "\(name), while it closed", error)
        }
        guard !isGone else { return }
        print("SCREEN \(name): STAYS OPEN")
        XCTFail("\(name) stays open. What shows:\n\(whatShows())")
        try settle()
    }

    /// Says that TextMouth ended at the screen `name`, and starts it again for the next.
    private func goOnWithoutTextMouth(after name: String, _ error: Error) throws {
        // A program that crashed counts as running until its crash report is written.
        let ended = app.wait(for: .notRunning, timeout: 30)
        print("SCREEN \(name): \(ended ? "TEXTMOUTH ENDED" : "NO ANSWER")")
        XCTFail("TextMouth \(ended ? "ended" : "doesn't answer") at \(name): \(error)")
        Self.current = nil
        try start()
    }

    /// Leaves TextMouth with its windows alone, after a screen that didn't come or didn't go: Escape closes a menu or a sheet, and a
    /// launch what stays.
    private func settle() throws {
        for _ in 0..<2 { key(.escape); pause(0.5) }
        if app.sheets.firstMatch.exists || app.dialogs.firstMatch.exists { try start() }
    }

    /// What shows now, without the menu bar: a line for each element with words, the first hundred and fifty.
    private func whatShows() -> String {
        guard let tree = try? app.snapshot() else { return "TextMouth doesn't answer" }
        let elements = tree.children.filter { $0.elementType != .menuBar }.flatMap(FormattedTreeSample.elements(from:))
        return FormattedTreeSample.described(elements.filter { !FormattedTreeSample.words(of: $0).isEmpty }.prefix(150).map { $0 })
    }

    /// Asks `isDone` until it says yes, for as long as a screen may take.
    private func wait(until isDone: () throws -> Bool) rethrows {
        let end = Date(timeIntervalSinceNow: Self.screenPatience)
        while try !isDone(), Date() < end { pause(0.5) }
    }

    /// Lets `seconds` go by.
    func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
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
    func menu(_ titles: String...) {
        let bar = app.menuBars.menuBarItems[titles[0]]
        bar.click()
        for title in titles.dropFirst().dropLast() { bar.menuItems[title].hover() }
        let item = bar.menuItems[titles[titles.count - 1]]
        XCTAssertTrue(item.isEnabled, "\(titles.joined(separator: " > ")) is dimmed")
        item.click()
    }

    /// Chooses an item of an element's context menu.
    func contextMenu(of element: XCUIElement, _ title: String) {
        element.rightClick()
        app.windows.menuItems[title].firstMatch.click()
    }

    /// Clicks the button whose name is `name`, or holds it if `partly`, and scrolls to it first.
    func press(_ name: String, partly: Bool = false) {
        let sign = partly ? "CONTAINS" : "=="
        let named = NSPredicate(format: "label \(sign) %@ OR title \(sign) %@", name, name)
        let button = app.windows.descendants(matching: .any).matching(named).firstMatch
        guard button.waitForExistence(timeout: 10) else { return XCTFail("No button \(name). What shows:\n\(whatShows())") }
        let list = app.windows.scrollViews.containing(named).firstMatch
        for _ in 0..<15 where !button.isHittable && list.exists { list.scroll(byDeltaX: 0, deltaY: -200) }
        button.click()
    }

    /// Types `text` into the field called `name`, in place of what it holds.
    func enter(_ text: String, into name: String) {
        let named = NSPredicate(format: "label == %@ OR title == %@", name, name)
        let field = app.windows.descendants(matching: .any).matching(named).firstMatch
        guard field.waitForExistence(timeout: 10) else { return XCTFail("No field \(name). What shows:\n\(whatShows())") }
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }

    /// Checks every box of the sheet in front, so that the rows show which one brings.
    func checkEveryBox() {
        let boxes = app.sheets.checkBoxes
        XCTAssertTrue(boxes.firstMatch.waitForExistence(timeout: 10), "No box to check")
        for box in boxes.allElementsBoundByIndex where box.isEnabled && "\(box.value ?? "")" == "0" { box.click() }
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

    /// Adds the sample `name` to the library by opening it, as Finder does, closes its window again, and returns the book's title.
    @discardableResult
    func add(_ name: String) -> String {
        if let title = Self.titles[name] { return title }
        app.open(Self.ownBook(name))
        let window = reader(of: app)
        XCTAssertTrue(window.waitForExistence(timeout: Self.patience), "No reader of \(name). What shows:\n\(whatShows())")
        // "Book: ", the title, and " by " with the author if there is one.
        let title = window.title.dropFirst("Book: ".count).components(separatedBy: " by ")[0]
        Self.titles[name] = title
        key("w", .command)
        XCTAssertTrue(window.waitForNonExistence(timeout: Self.screenPatience), "The window of \(name) stays")
        return title
    }

    /// Has the window of the sample `name` in front, opened by its row in the Library when it is closed.
    func showReader(of name: String) {
        let title = add(name)
        let window = reader(of: app)
        if window.exists {
            if window.title.hasPrefix("Book: \(title)") { return }
            key("w", .command)
            _ = window.waitForNonExistence(timeout: Self.screenPatience)
        }
        row(title).doubleClick()
        XCTAssertTrue(window.waitForExistence(timeout: Self.patience), "No reader of \(title). What shows:\n\(whatShows())")
    }
}
