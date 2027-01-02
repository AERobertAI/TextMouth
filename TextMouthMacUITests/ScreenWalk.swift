import os
import XCTest

/// A walk through a group of the Mac app's screens, its windows, sheets and questions: each is opened as a person opens it, read
/// whole from this process, as VoiceOver reads it, and closed.
///
/// Reading Settings ended TextMouth twice, by a row whose label SwiftUI and AppKit asked each other for without end (B500, B502),
/// and no test had read those tabs. So every screen leaves one line in the log: how many elements were read, TEXTMOUTH ENDED when
/// its process is gone, or NOT SHOWN with the reason. All but the first fail the test.
///
/// A group is a subclass that says in `walk()` which screens it goes through. Each screen opens from the group's own starting
/// place (the Library, a book's window, Settings) and leaves it as it was, so one that fails doesn't spoil the next.
/// XCTest ends a test whose app it has lost, and one that clicks or asks an element that isn't there. So each step waits for its
/// element and throws when it doesn't come, and after a loss the walk goes on in the next of the test methods, past the screens
/// tried already.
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

    /// Why a step can't be taken, in words for the log.
    struct Missing: Error, CustomStringConvertible {
        let description: String

        init(_ description: String) { self.description = description }
    }

    /// The most seconds a walk may take. `runner_mac_ui.py` allows no test more.
    private static let allowance: TimeInterval = 600

    /// How long a screen has to come, and to go.
    private static let screenPatience: TimeInterval = 20

    /// The screens and the preparations that this run has tried, by their group and name.
    private static var tried: Set<String> = []

    /// The groups whose walk came to its end.
    private static var finished: Set<String> = []

    /// The screen being opened and read, by which the next test method knows where the one before was cut off.
    private static var current: String?

    /// The words of the run's last failure: why XCTest cut a test method off. They may come from any thread.
    private nonisolated static let lastFailure = OSAllocatedUnfairLock(initialState: "")

    /// The title of each sample's book, as its window said it.
    private static var titles: [String: String] = [:]

    /// TextMouth, launched anew by each test method and after each screen that ended it. Kept for the run, so that a method can
    /// ask whether the one before lost it.
    private static var launched: XCUIApplication!

    /// TextMouth, from `start()` on.
    var app: XCUIApplication { Self.launched }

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
            say(current, hasEnded ? nil : "NOT SHOWN, \(Self.lastFailure.withLock { $0 })")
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
        Self.launched = try launch()
        XCTAssertTrue(library.waitForExistence(timeout: Self.patience), "No Library:\n\(app.debugDescription)")
    }

    /// Keeps the words of each failure, for the test method after one that the failure cut off.
    override nonisolated func record(_ issue: XCTIssue) {
        let words = Self.oneLine(issue.compactDescription)
        Self.lastFailure.withLock { $0 = words }
        super.record(issue)
    }

    // MARK: Reading a screen

    /// Opens the screen `name` with `open`, reads it whole and closes it. `own` is what shows there and nowhere else: a label,
    /// title, value or identifier, or a part of one if `partly`.
    func read(
        _ name: String, showing own: String, partly: Bool = false, closing: Closing = .escape(1), opening open: () throws -> Void
    ) throws {
        guard isNew(name) else { return }
        let isRead = try attempt(name, orSay: "NOT SHOWN") {
            // What shows already can't tell that the screen came.
            if (try? screen(showing: own, partly: partly)) != nil { XCTFail("\(own) shows before \(name) is opened") }
            try open()
            var elements: [any XCUIElementSnapshot] = []
            let isShown = try wait { elements = try screen(showing: own, partly: partly) ?? []; return !elements.isEmpty }
            guard isShown else { throw Missing("no \(own)") }
            say(name, "\(elements.count) elements read")
        }
        guard isRead else { return }
        try attempt(name, orSay: "STAYS OPEN") { try close(showing: own, partly: partly, closing) }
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

    /// Whether the run hasn't tried the group's screen or preparation `name` yet, which it does now.
    private func isNew(_ name: String) -> Bool { Self.tried.insert("\(type(of: self)): \(name)").inserted }

    /// Takes the steps of the screen `name`. When one fails, it says whether TextMouth ended there or else `words` and the reason,
    /// and leaves a TextMouth that the next screen can start from. Returns whether all went well.
    @discardableResult
    private func attempt(_ name: String, orSay words: String, _ steps: () throws -> Void) throws -> Bool {
        Self.current = name
        do {
            try steps()
            Self.current = nil
            return true
        } catch {
            let ended = hasEnded
            say(name, ended ? nil : "\(words), \(Self.oneLine("\(error)"))")
            Self.current = nil
            XCTFail("\(name): \(ended ? "TextMouth ended" : "\(error). What shows:\n\(whatShows())")")
            try settle()
            return false
        }
    }

    /// The log's line about the screen `name`: what became of it, or nil when TextMouth ended there.
    private func say(_ name: String, _ outcome: String?) { print("SCREEN \(name): \(outcome ?? "TEXTMOUTH ENDED")") }

    /// The first line of an error's words, as far as a line of the log holds it.
    private nonisolated static func oneLine(_ words: String) -> String { String(words.prefix { $0 != "\n" }.prefix(300)) }

    /// Whether TextMouth's process is gone. One that crashed counts as running until its crash report is written, without an answer.
    private var hasEnded: Bool { app.state == .notRunning || (!answers && app.wait(for: .notRunning, timeout: 30)) }

    /// Whether TextMouth shows its elements to this process.
    private var answers: Bool { (try? app.snapshot()) != nil }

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

    /// Closes the screen that shows `own`, and waits until it has gone.
    private func close(showing own: String, partly: Bool, _ closing: Closing) throws {
        switch closing {
        // A sheet that closes needs the time to go before the next one hears the key.
        case .escape(let times): for _ in 0..<times { key(.escape); pause(1) }
        case .closeWindow: key("w", .command)
        case .button(let title): try press(title)
        case .stays: return
        }
        guard try wait(until: { try screen(showing: own, partly: partly) == nil }) else { throw Missing("\(own) still shows") }
    }

    /// Leaves TextMouth with its windows alone, after a screen that didn't come or didn't go: Escape closes a menu or a sheet, and
    /// a launch what stays. A TextMouth that ended or doesn't answer is launched too.
    private func settle() throws {
        guard app.state != .notRunning, answers else { return try start() }
        for _ in 0..<2 { key(.escape); pause(0.5) }
        if app.sheets.firstMatch.exists || app.dialogs.firstMatch.exists { try start() }
    }

    /// What shows now, without the menu bar: a line for each element with words, the first hundred and fifty.
    private func whatShows() -> String {
        guard let tree = try? app.snapshot() else { return "TextMouth doesn't answer" }
        let elements = tree.children.filter { $0.elementType != .menuBar }.flatMap(FormattedTreeSample.elements(from:))
        return FormattedTreeSample.described(elements.filter { !FormattedTreeSample.words(of: $0).isEmpty }.prefix(150).map { $0 })
    }

    /// Asks `isDone` until it says yes, for as long as a screen may take. Returns whether it did. A TextMouth that is too busy to
    /// answer is asked again.
    private func wait(until isDone: () throws -> Bool) throws -> Bool {
        let end = Date(timeIntervalSinceNow: Self.screenPatience)
        while true {
            do {
                if try isDone() { return true }
                if Date() > end { return false }
            } catch {
                if Date() > end || app.state == .notRunning { throw error }
            }
            pause(0.5)
        }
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

    /// `element` once it is there. XCTest ends a whole test that clicks or asks one that isn't; an error ends one step.
    @discardableResult
    func found(_ element: XCUIElement, _ what: String, within seconds: TimeInterval = 20) throws -> XCUIElement {
        guard element.waitForExistence(timeout: seconds) else { throw Missing("no \(what)") }
        return element
    }

    /// Chooses an item of the menu bar by the titles on the way to it. The pointer resting on an item opens its submenu.
    func menu(_ titles: String...) throws {
        // The menu bar is TextMouth's only while TextMouth is in front, and right after a window closed it may not be.
        app.activate()
        let bar = try found(app.menuBars.menuBarItems[titles[0]], "menu \(titles[0])")
        bar.click()
        // A menu may need a moment: on GitHub, TextMouth's own showed no item for the first three seconds.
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
            guard !button.isHittable, list.exists else { break }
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

    /// Closes the book's window in front.
    private func closeReader() throws {
        key("w", .command)
        guard reader(of: app).waitForNonExistence(timeout: Self.screenPatience) else { throw Missing("end of the book's window") }
    }
}
