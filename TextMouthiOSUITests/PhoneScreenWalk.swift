import XCTest

/// A walk through a group of the iPhone app's screens, as `WalkThroughScreens` describes it: those that no other test reads whole.
///
/// Each launch starts with an empty library, so a group makes what its screens need in `launchTheGroup()`, and a screen that fails
/// costs a new launch. Names are typed, so the walks run on a GitHub runner alone (`requireSound`).
class PhoneScreenWalk: TextMouthUITestCase, WalkThroughScreens {
    /// Only settled screens are read.
    override class var showsAnimations: Bool { false }

    static let secondsForATest: TimeInterval = 300

    func test1TheWalk() throws { try goOn() }
    func test2TheWalkGoesOnAfterACrash() throws { try goOn() }
    func test3TheWalkGoesOnAfterASecondCrash() throws { try goOn() }
    func test4TheWalkComesToItsEnd() throws { try goOn(mustFinish: true) }

    /// Launches TextMouth with what the group needs, and goes to the place that its screens open from.
    func launchTheGroup() throws -> XCUIApplication { throw XCTSkip("The groups of screens are the subclasses.") }

    /// The group's screens. This class itself has none.
    func walk() throws {}

    func launchForTheWalk() throws -> XCUIApplication {
        try requireSound("Typing the names of a walk")
        let app = try launchTheGroup()
        // A screen that fails is no reason to leave out the next one.
        continueAfterFailure = true
        return app
    }

    /// A list makes its rows as they come onto the screen, so the walk scrolls through them. Under the keyboard it doesn't: the
    /// swipe would type.
    func count(_ shown: [any XCUIElementSnapshot]) throws -> Int {
        app.keyboards.firstMatch.exists ? shown.count : try elementsScrolling(in: app, limit: 40).count
    }

    /// A launch is the one way back that works from every screen.
    func settle() throws { try start() }

    /// Keeps the words of each failure, for the test method after one that the failure cut off.
    override nonisolated func record(_ issue: XCTIssue) {
        WalkedScreens.keep(issue)
        super.record(issue)
    }

    // MARK: What a person does

    /// Reads the screen `name`, which `open` opens, and leaves it by the buttons `buttons`, one after the other
    /// (`read(_:showing:partly:showsAlready:opening:closing:)`).
    func read(
        _ name: String, showing own: String, partly: Bool = false, leavingBy buttons: String..., opening open: () throws -> Void
    ) throws {
        try read(name, showing: own, partly: partly, opening: open) { for button in buttons { try self.tap(button) } }
    }

    /// Taps the button called `title`: the one that can be touched, when the screen under a sheet has one of that name as well.
    func tap(_ title: String) throws {
        let buttons = app.buttons.matching(identifier: title)
        let first = try found(buttons.firstMatch, "button \(title)")
        (buttons.allElementsBoundByIndex.first { $0.isHittable } ?? first).tap()
    }

    /// Holds the row whose words begin with `title`, and taps `command` in the menu that comes.
    func choose(_ command: String, of title: String) throws {
        try found(button(beginning: title, in: app), "row of \(title)").press(forDuration: 1.5)
        try tap(command)
    }

    /// Goes back to the screen called `title`, by the first button of the bar.
    func goBack(to title: String) throws {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        try found(app.navigationBars[title], title)
    }
}
