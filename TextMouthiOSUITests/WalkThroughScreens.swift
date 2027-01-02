import os
import XCTest

/// Why a step of a walk can't be taken, in words for the log.
struct Missing: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) { self.description = description }
}

/// What the walks of a run keep from one test method to the next.
@MainActor
enum WalkedScreens {
    /// TextMouth, launched anew by each test method and after each screen that ended it.
    static var app: XCUIApplication!

    /// The screens and the preparations that this run has tried, by their group and name.
    static var tried: Set<String> = []

    /// The groups whose walk came to its end.
    static var finished: Set<String> = []

    /// When the running test method begins no screen more, and whether it left one out for that.
    static var end = Date.distantFuture
    static var isCutShort = false

    /// The screen being opened and read, by which the next test method knows where the one before was cut off.
    static var current: String?

    /// The words of the run's last failure: why XCTest cut a test method off. They may come from any thread.
    private nonisolated static let words = OSAllocatedUnfairLock(initialState: "")

    /// What the run's last failure said.
    nonisolated static var lastFailure: String { words.withLock { $0 } }

    /// Keeps the words of a failure. A test case calls it from `record(_:)`.
    nonisolated static func keep(_ issue: XCTIssue) {
        let line = oneLine(issue.compactDescription)
        words.withLock { $0 = line }
    }

    /// The first line of an error's words, as far as a line of the log holds it.
    nonisolated static func oneLine(_ words: String) -> String { String(words.prefix { $0 != "\n" }.prefix(300)) }
}

/// A walk through a group of TextMouth's screens, the Mac's (`ScreenWalk`) or the iPhone's (`PhoneScreenWalk`): each is opened as
/// a person opens it, read whole from this process, as VoiceOver reads it, and closed.
///
/// Reading Settings on the Mac ended TextMouth twice, by a row whose label SwiftUI and AppKit asked each other for without end
/// (B500, B502), and no test had read those tabs. So every screen leaves one line in the log: how many elements were read,
/// TEXTMOUTH ENDED when its process is gone, or NOT SHOWN with the reason. All but the first fail the test.
///
/// A group is a class that says in `walk()` which screens it goes through. Each opens from the group's own starting place and
/// leaves it as it was, so one that fails doesn't spoil the next. XCTest ends a test whose app it has lost, and one that touches
/// or asks an element that isn't there. So each step waits for its element and throws when it doesn't come, and after a loss the
/// walk goes on in the next of the class's test methods, past the screens tried already. So does one whose time is up.
@MainActor
protocol WalkThroughScreens: XCTestCase {
    /// How long a test method of the class may run, as the runner's script allows it.
    static var secondsForATest: TimeInterval { get }

    /// Launches TextMouth, after an end by force if it still runs, and waits for the place that the group's screens open from.
    func launchForTheWalk() throws -> XCUIApplication

    /// The group's screens, each by a call of `read`. It runs again from its start after a crash, when what was tried is passed over.
    func walk() throws

    /// How many elements a screen has: those of `shown`, which show now, and on the iPhone those below the fold.
    func count(_ shown: [any XCUIElementSnapshot]) throws -> Int

    /// Brings a TextMouth that answers back to where the next screen opens from, after one that didn't come or didn't go.
    func settle() throws
}

extension WalkThroughScreens {
    /// TextMouth as it runs now.
    var app: XCUIApplication { WalkedScreens.app }

    /// The group's name. `Self` would be the class that calls the walk, which is the same for every group.
    private var group: String { String(describing: type(of: self)) }

    /// Walks on from where this run's walk of the group stands. The class's last test method `mustFinish` it.
    func goOn(mustFinish: Bool = false) throws {
        if let current = WalkedScreens.current {
            say(current, hasEnded ? nil : "NOT SHOWN, \(WalkedScreens.lastFailure)")
            WalkedScreens.current = nil
        }
        guard !WalkedScreens.finished.contains(group) else { return print("WALK \(group): every screen has been tried") }
        executionTimeAllowance = Self.secondsForATest
        // The screen begun last has the time that remains: XCTest would end the whole process, and what it knows, with the test.
        WalkedScreens.end = Date(timeIntervalSinceNow: Self.secondsForATest - 100)
        WalkedScreens.isCutShort = false
        try start()
        try walk()
        if !WalkedScreens.isCutShort {
            WalkedScreens.finished.insert(group)
        } else if mustFinish {
            XCTFail("The walk \(group) has more screens than its test methods have time for: move some to another group")
        }
    }

    /// Has TextMouth run anew, where the group's screens open from.
    func start() throws { WalkedScreens.app = try launchForTheWalk() }

    // MARK: Reading a screen

    /// Opens the screen `name` with `open`, reads it whole and closes it with `close`, unless what follows starts from it. `own` is
    /// what shows there and nowhere else: a label, title, value or identifier, or a part of one if `partly`. A screen that
    /// `showsAlready` needs no opening.
    func read(
        _ name: String, showing own: String, partly: Bool, showsAlready: Bool = false,
        opening open: () throws -> Void, closing close: (() throws -> Void)?
    ) throws {
        guard isNew(name) else { return }
        let isRead = try attempt(name, orSay: "NOT SHOWN") {
            // What shows already can't tell that the screen came.
            if !showsAlready, (try? screen(showing: own, partly: partly)) != nil { XCTFail("\(own) shows before \(name) is opened") }
            try open()
            var elements: [any XCUIElementSnapshot] = []
            let isShown = try wait { elements = try screen(showing: own, partly: partly) ?? []; return !elements.isEmpty }
            guard isShown else { throw Missing("no \(own)") }
            say(name, "\(try count(elements)) elements read")
        }
        guard isRead, let close else { return }
        try attempt(name, orSay: "STAYS OPEN") {
            try close()
            guard try wait(until: { try screen(showing: own, partly: partly) == nil }) else { throw Missing("\(own) still shows") }
        }
    }

    /// The elements that show are all there are, unless the class says otherwise.
    func count(_ shown: [any XCUIElementSnapshot]) throws -> Int { shown.count }

    /// Whether the group's screen or preparation `name` is to be tried now: once in a run, and while the test has time for it.
    func isNew(_ name: String) -> Bool {
        let step = "\(group): \(name)"
        guard !WalkedScreens.tried.contains(step) else { return false }
        guard Date() < WalkedScreens.end else {
            WalkedScreens.isCutShort = true
            return false
        }
        WalkedScreens.tried.insert(step)
        return true
    }

    /// Takes the steps of the screen `name`. When one fails, it says whether TextMouth ended there or else `words` and the reason,
    /// and leaves a TextMouth that the next screen can start from. Returns whether all went well.
    @discardableResult
    func attempt(_ name: String, orSay words: String, _ steps: () throws -> Void) throws -> Bool {
        WalkedScreens.current = name
        do {
            try steps()
            WalkedScreens.current = nil
            return true
        } catch {
            let ended = hasEnded
            say(name, ended ? nil : "\(words), \(WalkedScreens.oneLine("\(error)"))")
            WalkedScreens.current = nil
            XCTFail("\(name): \(ended ? "TextMouth ended" : "\(error). What shows:\n\(whatShows())")")
            if ended || !answers { try start() } else { try settle() }
            return false
        }
    }

    /// The log's line about the screen `name`: what became of it, or nil when TextMouth ended there.
    func say(_ name: String, _ outcome: String?) { print("SCREEN \(name): \(outcome ?? "TEXTMOUTH ENDED")") }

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

    /// What shows now, without the menu bar: a line for each element with words, the first hundred and fifty.
    private func whatShows() -> String {
        guard let tree = try? app.snapshot() else { return "TextMouth doesn't answer" }
        let elements = tree.children.filter { $0.elementType != .menuBar }.flatMap(FormattedTreeSample.elements(from:))
        return FormattedTreeSample.described(elements.filter { !FormattedTreeSample.words(of: $0).isEmpty }.prefix(150).map { $0 })
    }

    /// Asks `isDone` until it says yes, for as long as a screen may take. Returns whether it did. A TextMouth that is too busy to
    /// answer is asked again.
    private func wait(until isDone: () throws -> Bool) throws -> Bool {
        let end = Date(timeIntervalSinceNow: 20)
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

    // MARK: Steps

    /// Lets `seconds` go by.
    func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    /// `element` once it is there. XCTest ends a whole test that touches or asks one that isn't; an error ends one step.
    @discardableResult
    func found(_ element: XCUIElement, _ what: String, within seconds: TimeInterval = 20) throws -> XCUIElement {
        guard element.waitForExistence(timeout: seconds) else { throw Missing("no \(what)") }
        return element
    }
}
