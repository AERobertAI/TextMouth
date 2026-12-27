import AppKit
import Combine
import XCTest
@testable import TextMouth

/// The press dispatcher (FR12, section 2.3 of the design): the four kinds of
/// key, a single action only, a double action only, a single action with a
/// double that escalates it, and a single action with an unrelated double;
/// and the rules for every key: the boundary of the double-press time,
/// another key while a single press waits, a second window, a text field,
/// a held key's repeats, the presses after a double, and the window a
/// waiting press keeps. The test passes the clock and fires the timers
/// itself, so nothing here waits.
@MainActor
final class ShortcutPressDispatcherTests: XCTestCase {

    // MARK: - Keys Used Below

    private let plainJ = KeyBinding(key: "j")
    private let jTwice = KeyBinding(key: "j", isDoublePress: true)
    private let plainW = KeyBinding(key: "w")
    private let wTwice = KeyBinding(key: "w", isDoublePress: true)
    private let plainK = KeyBinding(key: "k")
    private let commandI = KeyBinding(key: "i", command: true)
    private let commandITwice = KeyBinding(key: "i", command: true, isDoublePress: true)

    /// The double-press time every test uses, in seconds.
    private let time: TimeInterval = 0.5

    // MARK: - A Single Action Only

    /// A key with a single action only acts at once on every press, however
    /// quick: no default key waits.
    func testASingleActionActsAtOnceOnEveryPress() {
        let harness = Harness([.whereAmI: [plainW]])

        XCTAssertTrue(harness.press(plainW, at: 10))
        XCTAssertTrue(harness.press(plainW, at: 10.1))

        XCTAssertEqual(harness.performed, [.whereAmI, .whereAmI])
        XCTAssertEqual(harness.timers.count, 0, "a key with no double action never starts a timer")
    }

    // MARK: - A Double Action Only

    /// A key with a double action only takes its first press and does
    /// nothing with it; a second press within the time runs the double
    /// action, and with no second press nothing happens.
    func testADoubleActionOnlyActsOnTheSecondPressAlone() {
        let harness = Harness([.goToLibrary: [jTwice]])

        XCTAssertTrue(harness.press(plainJ, at: 10), "the first press is taken")
        XCTAssertEqual(harness.performed, [])
        XCTAssertTrue(harness.press(plainJ, at: 10.3))
        XCTAssertEqual(harness.performed, [.goToLibrary])

        XCTAssertTrue(harness.press(plainJ, at: 20))
        harness.fireTimers()
        XCTAssertFalse(harness.press(KeyBinding(key: "q"), at: 21), "another key goes on")
        XCTAssertEqual(harness.performed, [.goToLibrary], "a lone first press did nothing")
        XCTAssertEqual(harness.timers.count, 0, "nothing waits on a timer")
    }

    // MARK: - A Double Action That Escalates the Single One

    /// With a double action that escalates the single one, the first press
    /// acts at once and a second within the time runs the double action;
    /// a third quick press is ignored rather than starting over.
    func testAnEscalatingDoubleLetsTheFirstPressActAtOnce() {
        let harness = Harness([.speakInfo: [plainW], .showBookInfo: [wTwice]], escalations: [.showBookInfo: .speakInfo])

        harness.press(plainW, at: 10)
        XCTAssertEqual(harness.performed, [.speakInfo], "the first press acts at once")
        harness.press(plainW, at: 10.3)
        XCTAssertEqual(harness.performed, [.speakInfo, .showBookInfo])
        XCTAssertTrue(harness.press(plainW, at: 10.6))
        XCTAssertEqual(harness.performed, [.speakInfo, .showBookInfo], "the third quick press is ignored")
        XCTAssertEqual(harness.timers.count, 0, "nothing waits")
    }

    /// An action on both presses of one key is its own escalation: the
    /// first press acts at once, and the second runs it again.
    func testAnActionOnBothPressesOfOneKeyIsItsOwnEscalation() {
        let harness = Harness([.whereAmI: [plainW, wTwice]])

        harness.press(plainW, at: 10)
        harness.press(plainW, at: 10.2)

        XCTAssertEqual(harness.performed, [.whereAmI, .whereAmI])
        XCTAssertEqual(harness.index.waitingKeys, [])
    }

    /// The full summaries alone escalate (FR12's branch C): Where Am I? Full
    /// Summary escalates Where Am I?, Speak Full Info escalates Speak Info,
    /// and no other action escalates any.
    func testOnlyTheFullSummariesEscalateTheirBriefOnes() {
        XCTAssertEqual(ShortcutAction.escalations, [.whereAmIFull: .whereAmI, .speakFullInfo: .speakInfo])
        XCTAssertEqual(ShortcutAction.whereAmIFull.escalates, .whereAmI)
        XCTAssertEqual(ShortcutAction.speakFullInfo.escalates, .speakInfo)
        let others = ShortcutAction.allCases.filter { $0 != .whereAmIFull && $0 != .speakFullInfo }
        XCTAssertTrue(others.allSatisfy { $0.escalates == nil }, others.filter { $0.escalates != nil }.map(\.rawValue).joined(separator: ", "))
    }

    // MARK: - The Full Summaries' Keys (FR12's Branch C)

    /// With the default keys, the first W and the first Shift-Command-I act
    /// at once, as the brief summaries, and a second press within the
    /// double-press time switches to the full one; a third quick press is
    /// ignored, and a press after the time is the brief action again, which
    /// stops a summary speaking (question 3). Nothing ever waits on a timer.
    func testShiftCommandIAndWTwiceSwitchToTheFullSummariesWithoutWaiting() {
        let harness = Harness(ShortcutAction.defaultBindings, escalations: ShortcutAction.escalations)
        let shiftCommandI = KeyBinding(key: "i", command: true, shift: true)

        for (key, brief, full) in [(plainW, ShortcutAction.whereAmI, ShortcutAction.whereAmIFull), (shiftCommandI, .speakInfo, .speakFullInfo)] {
            let start = harness.now + 10
            harness.press(key, at: start)
            XCTAssertEqual(harness.performed.suffix(1), [brief], "\(key.configText): the first press acts at once")
            harness.press(key, at: start + 0.3)
            XCTAssertEqual(harness.performed.suffix(2), [brief, full], "\(key.configText) twice")
            XCTAssertTrue(harness.press(key, at: start + 0.6))
            XCTAssertEqual(harness.performed.suffix(2), [brief, full], "\(key.configText): the third quick press is ignored")
            harness.press(key, at: start + 2)
            XCTAssertEqual(harness.performed.suffix(3), [brief, full, brief], "\(key.configText) after the time")
        }
        XCTAssertEqual(harness.timers.count, 0, "nothing waits")
        XCTAssertEqual(harness.index.waitingKeys, [])
    }

    /// Through the manager, W twice in a reader posts Where Am I? at once
    /// and then Where Am I? Full Summary, and Shift-Command-I twice in a
    /// Library window Speak Info and then Speak Full Info, each with the
    /// window pressed in, as the reader and the Library window take them.
    func testTheManagerPostsTheBriefSummaryThenTheFullOne() throws {
        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("press-dispatcher-full-summaries"),
            installsEventMonitor: false,
            notificationCenter: center,
            clock: { 10 },
            startTimer: { delay, fire in HandFiredTimer(delay: delay, fire: fire) }
        )
        var posted: [(name: Notification.Name, window: NSWindow?)] = []
        let names: [Notification.Name] = [.whereAmI, .whereAmIFull, .speakInfo, .speakFullInfo]
        let subscription = Publishers.MergeMany(names.map { center.publisher(for: $0) }).sink { notification in
            posted.append((notification.name, notification.userInfo?["sourceWindow"] as? NSWindow))
        }
        defer { subscription.cancel() }
        // W is a reader's, and Shift-Command-I a Library window's: a letter
        // alone is the Library list's letter navigation.
        let reader = makeShortcutWindow(.reader)
        let library = makeShortcutWindow(.library)

        XCTAssertTrue(manager.handleKeyEvent(try keyDown("w", keyCode: 13, at: 10), keyWindow: reader, firstResponder: nil))
        XCTAssertEqual(posted.map(\.name), [.whereAmI], "W speaks the brief summary at once")
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("w", keyCode: 13, at: 10.2), keyWindow: reader, firstResponder: nil))
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("i", keyCode: 34, at: 20, modifiers: [.shift, .command]), keyWindow: library, firstResponder: nil))
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("i", keyCode: 34, at: 20.2, modifiers: [.shift, .command]), keyWindow: library, firstResponder: nil))

        XCTAssertEqual(posted.map(\.name), [.whereAmI, .whereAmIFull, .speakInfo, .speakFullInfo])
        XCTAssertEqual(posted.map { $0.window === reader }, [true, true, false, false], "a summary was posted without its window")
        XCTAssertEqual(posted.map { $0.window === library }, [false, false, true, true], "a summary was posted without its window")
    }

    // MARK: - An Unrelated Double Action

    /// With an unrelated double action, the first press waits: a second
    /// within the time runs the double action alone, and the single action
    /// never runs.
    func testAnUnrelatedDoubleMakesTheFirstPressWait() throws {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])

        harness.press(plainJ, at: 10)
        XCTAssertEqual(harness.performed, [], "the single press waits")
        let timer = try XCTUnwrap(harness.timers.last)
        XCTAssertEqual(timer.delay, time, accuracy: 1e-9)
        harness.press(plainJ, at: 10.4)

        XCTAssertEqual(harness.performed, [.goToLibrary])
        XCTAssertTrue(timer.isCancelled)
        harness.fireTimers()
        XCTAssertEqual(harness.performed, [.goToLibrary], "the single action never ran")
    }

    /// With no second press, the waiting single action runs once the time
    /// is up, and only once.
    func testAWaitingSinglePressActsWhenTheTimeIsUp() throws {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])
        // The press is handed over a tenth of a second after the key went down.
        harness.now = 10.1

        harness.dispatcher.handle(harness.makePress(plainJ, at: 10))

        XCTAssertEqual(try XCTUnwrap(harness.timers.last).delay, 0.4, accuracy: 1e-9, "the wait counts from the key press")
        harness.fireTimers()
        harness.fireTimers()
        XCTAssertEqual(harness.performed, [.skipBackward])
    }

    /// Another key pressed while a single press waits runs it at once, then
    /// acts itself: the order the keys were pressed in.
    func testAnotherKeyRunsTheWaitingSinglePressAtOnce() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice], .togglePlayback: [plainK]])

        harness.press(plainJ, at: 10)
        harness.press(plainK, at: 10.1)

        XCTAssertEqual(harness.performed, [.skipBackward, .togglePlayback])
        XCTAssertTrue(harness.timers.allSatisfy(\.isCancelled))
    }

    /// A key no shortcut has, pressed while a single press waits, runs it at
    /// once too, and goes on to the window.
    func testAKeyThatIsNoShortcutRunsTheWaitingSinglePressToo() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])

        harness.press(plainJ, at: 10)
        XCTAssertFalse(harness.press(KeyBinding(key: "q"), at: 10.1))
        XCTAssertEqual(harness.performed, [.skipBackward])

        harness.press(plainJ, at: 20)
        XCTAssertFalse(harness.press(nil, at: 20.1), "a key no binding names")
        XCTAssertEqual(harness.performed, [.skipBackward, .skipBackward])
    }

    // MARK: - The Boundary

    /// A second press at exactly the double-press time is a single press:
    /// the first one's single action runs, and the second press waits in its
    /// turn; just inside the time, it is the double press.
    func testAPressAtExactlyTheTimeIsASinglePress() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])

        harness.press(plainJ, at: 10)
        harness.press(plainJ, at: 10 + time)
        XCTAssertEqual(harness.performed, [.skipBackward])
        harness.fireTimers()
        XCTAssertEqual(harness.performed, [.skipBackward, .skipBackward])

        harness.press(plainJ, at: 20)
        harness.press(plainJ, at: 20 + time - 0.001)
        XCTAssertEqual(harness.performed, [.skipBackward, .skipBackward, .goToLibrary])
    }

    /// The double-press time is read at each press, so a change of it
    /// counts from the next press.
    func testTheTimeIsReadAtEachPress() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])
        harness.doublePressTime = 1.5

        harness.press(plainJ, at: 10)
        harness.press(plainJ, at: 11.2)

        XCTAssertEqual(harness.performed, [.goToLibrary])
    }

    // MARK: - A Second Window

    /// The same key pressed in another window within the time is no double
    /// press: the first press's single action runs in its own window, and
    /// the second press waits in the other.
    func testTheSameKeyInAnotherWindowIsNoDoublePress() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])
        let first = makeWindow()
        let second = makeWindow()

        harness.press(plainJ, at: 10, in: first)
        harness.press(plainJ, at: 10.2, in: second)
        XCTAssertEqual(harness.triggers.map(\.action), [.skipBackward])
        XCTAssertTrue(harness.triggers.first?.window === first)

        harness.fireTimers()
        XCTAssertEqual(harness.triggers.map(\.action), [.skipBackward, .skipBackward])
        XCTAssertTrue(harness.triggers.last?.window === second)
    }

    /// A waiting single press acts in the window it was pressed in, even
    /// when the time is up after another window has become key; a double
    /// press acts in its window.
    func testAWaitingPressKeepsItsWindow() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])
        let window = makeWindow()

        harness.press(plainJ, at: 10, in: window)
        harness.fireTimers()
        harness.press(plainJ, at: 20, in: window)
        harness.press(plainJ, at: 20.2, in: window)

        XCTAssertEqual(harness.triggers.map(\.action), [.skipBackward, .goToLibrary])
        XCTAssertTrue(harness.triggers.allSatisfy { $0.window === window })
    }

    /// A waiting single press whose window has closed and gone meanwhile
    /// acts nowhere, rather than in whichever window is key.
    func testAWaitingPressWhoseWindowHasGoneActsNowhere() throws {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])
        weak var pressedIn: NSWindow?
        autoreleasepool {
            let window = makeWindow(releasedByTheTest: true)
            pressedIn = window
            harness.press(plainJ, at: 10, in: window)
        }
        guard pressedIn == nil else {
            throw XCTSkip("AppKit kept the window alive after the test let it go")
        }

        harness.fireTimers()

        XCTAssertEqual(harness.performed, [])
    }

    // MARK: - Text Fields

    /// A plain key typed in a focused text field never counts as a press:
    /// it goes on to the field, and runs a waiting single press at once, as
    /// any other key does; it never makes the second press of a double.
    func testAKeyTypedInAFieldNeverCountsAsAPress() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])

        harness.press(plainJ, at: 10)
        XCTAssertFalse(harness.press(plainJ, at: 10.1, inTextField: true), "the field keeps its J")
        XCTAssertEqual(harness.performed, [.skipBackward])

        XCTAssertFalse(harness.press(plainJ, at: 20, inTextField: true))
        XCTAssertFalse(harness.press(plainJ, at: 20.1, inTextField: true))
        XCTAssertEqual(harness.performed, [.skipBackward], "two J's typed are no double press")
        XCTAssertEqual(harness.timers.count, 1)
    }

    /// A double binding with Command acts from a text field, as single ones
    /// do; a key the field edits with, such as Command-A, never counts.
    func testACommandDoublePressActsFromAField() {
        let harness = Harness([
            .showBookInfo: [commandI], .goToLibrary: [commandITwice],
            .selectAll: [KeyBinding(key: "a", command: true, isDoublePress: true)],
        ])

        harness.press(commandI, at: 10, inTextField: true)
        harness.press(commandI, at: 10.2, inTextField: true)
        XCTAssertEqual(harness.performed, [.goToLibrary])

        let commandA = KeyBinding(key: "a", command: true)
        XCTAssertFalse(harness.press(commandA, at: 20, inTextField: true))
        XCTAssertFalse(harness.press(commandA, at: 20.1, inTextField: true))
        XCTAssertEqual(harness.performed, [.goToLibrary], "Command-A stays the field's")
    }

    // MARK: - Repeats

    /// A held key's repeats are taken and ignored for a key with a double
    /// action: they never make a double press, and the waiting single
    /// press still acts when the time is up.
    func testRepeatsOfAKeyWithADoubleActionAreIgnored() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])

        harness.press(plainJ, at: 10)
        XCTAssertTrue(harness.press(plainJ, at: 10.3, isRepeat: true))
        XCTAssertTrue(harness.press(plainJ, at: 10.4, isRepeat: true))
        harness.fireTimers()
        XCTAssertTrue(harness.press(plainJ, at: 10.6, isRepeat: true))

        XCTAssertEqual(harness.performed, [.skipBackward])
    }

    /// Any other key repeats its action as it always has.
    func testRepeatsOfAKeyWithoutADoubleActionAct() {
        let harness = Harness([.skipBackward: [plainJ]])

        harness.press(plainJ, at: 10)
        harness.press(plainJ, at: 10.4, isRepeat: true)
        harness.press(plainJ, at: 10.45, isRepeat: true)

        XCTAssertEqual(harness.performed, [.skipBackward, .skipBackward, .skipBackward])
    }

    // MARK: - After a Double Press

    /// After a double press acts, each further press of its key within the
    /// time of the one before is ignored, held or pressed; a press after
    /// that starts over.
    func testFurtherPressesAfterADoubleAreIgnored() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])

        harness.press(plainJ, at: 10)
        harness.press(plainJ, at: 10.3)
        XCTAssertTrue(harness.press(plainJ, at: 10.6))
        XCTAssertTrue(harness.press(plainJ, at: 11.0))
        XCTAssertTrue(harness.press(plainJ, at: 11.2, isRepeat: true))
        XCTAssertEqual(harness.performed, [.goToLibrary])

        harness.press(plainJ, at: 12)
        harness.fireTimers()
        XCTAssertEqual(harness.performed, [.goToLibrary, .skipBackward])
    }

    /// Another key ends the run of ignored presses at once.
    func testAnotherKeyEndsTheIgnoredPresses() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice], .togglePlayback: [plainK]])

        harness.press(plainJ, at: 10)
        harness.press(plainJ, at: 10.2)
        harness.press(plainK, at: 10.3)
        harness.press(plainJ, at: 10.4)
        harness.fireTimers()

        XCTAssertEqual(harness.performed, [.goToLibrary, .togglePlayback, .skipBackward])
    }

    // MARK: - Scopes

    /// A key is one key in one scope: the same key in an audio editor
    /// window is the editor's, and no press in a sheet over an editor is a
    /// shortcut, though it runs a waiting single press at once.
    func testScopesKeepTheirKeysApart() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice], .editorSkipBack: [plainJ]])

        harness.press(plainJ, at: 10, kind: .audioEditor)
        XCTAssertEqual(harness.performed, [.editorSkipBack], "the editor's J has no double action")

        harness.press(plainJ, at: 20)
        XCTAssertFalse(harness.press(plainJ, at: 20.1, kind: nil))
        XCTAssertEqual(harness.performed, [.editorSkipBack, .skipBackward])
    }

    // MARK: - The Index

    /// The index is built in the order Settings lists the actions, so the
    /// same bindings always make the same index: were one key on two
    /// actions, the one Settings lists first would have it, at every
    /// launch, where the walk through a dictionary took whichever came
    /// first in an order that can change.
    func testTheIndexNeverDependsOnADictionarysOrder() {
        let shiftCommandB = KeyBinding(key: "b", command: true, shift: true)
        for _ in 0..<20 {
            var bindings: [ShortcutAction: [KeyBinding]] = [:]
            for action in ShortcutAction.allCases.shuffled() {
                bindings[action] = ShortcutAction.defaultBindings[action] ?? []
            }
            bindings[.nextBookmark] = [shiftCommandB]

            let index = ShortcutPressDispatcher.Index(bindings)

            XCTAssertEqual(index.actions(for: shiftCommandB, in: .reader)?.single, .nextBookmark)
        }
    }

    /// Each key's single and double actions, by scope; a single and a double
    /// press of one key are its two actions, never a clash.
    func testTheIndexHoldsEachKeysTwoActionsByScope() {
        let index = ShortcutPressDispatcher.Index([
            .skipBackward: [plainJ, KeyBinding(key: "leftArrow", command: true)],
            .goToLibrary: [jTwice],
            .editorSkipBack: [plainJ],
        ])

        XCTAssertEqual(index.actions(for: plainJ, in: .reader), .init(single: .skipBackward, double: .goToLibrary, singleWaits: true))
        XCTAssertEqual(index.actions(for: jTwice, in: .reader), index.actions(for: plainJ, in: .reader), "looked up by its stroke")
        XCTAssertNil(index.actions(for: plainJ, in: .library), "a letter alone is the Library list's letter navigation")
        XCTAssertEqual(index.actions(for: plainJ, in: .audioEditor), .init(single: .editorSkipBack, double: nil, singleWaits: false))
        XCTAssertNil(index.actions(for: plainK, in: .library))
        // J waits in a reader alone: a letter alone is the list's in a Library
        // window, and it skips nothing where no book is in front (B229).
        XCTAssertEqual(index.waitingKeys, [.init(kind: .reader, stroke: plainJ, single: .skipBackward, double: .goToLibrary)])
        XCTAssertEqual(index.actions(for: plainJ, in: .readerSheet), .init(single: nil, double: .goToLibrary, singleWaits: false))
    }

    // MARK: - Through the Manager

    /// The manager hands each key press to the dispatcher with its
    /// timestamp, window, and whether it repeats, and posts what it decides,
    /// with the window; a waiting single press posts when the timer fires.
    /// The manager's index follows its bindings as they change.
    func testTheManagerPostsWhatTheDispatcherDecides() throws {
        let center = NotificationCenter()
        var timers: [HandFiredTimer] = []
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("press-dispatcher-manager"),
            installsEventMonitor: false,
            notificationCenter: center,
            clock: { 10 },
            startTimer: { delay, fire in
                let timer = HandFiredTimer(delay: delay, fire: fire)
                timers.append(timer)
                return timer
            }
        )
        manager.addBinding(jTwice, to: .goToLibrary)
        var posted: [(action: String, window: NSWindow?)] = []
        let names = Set(ShortcutAction.allCases.map(\.notificationName))
        let subscription = Publishers.MergeMany(names.map { center.publisher(for: $0) }).sink { notification in
            posted.append((notification.userInfo?["action"] as? String ?? "", notification.userInfo?["sourceWindow"] as? NSWindow))
        }
        defer { subscription.cancel() }
        // A reader window: in a Library window a plain J is the list's.
        let window = makeShortcutWindow(.reader)

        XCTAssertTrue(manager.handleKeyEvent(try keyDown("j", keyCode: 38, at: 10), keyWindow: window, firstResponder: nil))
        XCTAssertTrue(posted.isEmpty, "J waits: Skip Backward's single press and Go to Library's double")
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("j", keyCode: 38, at: 10.2), keyWindow: window, firstResponder: nil))
        XCTAssertEqual(posted.map(\.action), [ShortcutAction.goToLibrary.rawValue])
        XCTAssertTrue(posted.first?.window === window)

        XCTAssertTrue(manager.handleKeyEvent(try keyDown("j", keyCode: 38, at: 20), keyWindow: window, firstResponder: nil))
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("j", keyCode: 38, at: 20.3, isRepeat: true), keyWindow: window, firstResponder: nil))
        timers.forEach { $0.fire() }
        XCTAssertEqual(posted.map(\.action), [ShortcutAction.goToLibrary.rawValue, ShortcutAction.skipBackward.rawValue])

        manager.resetToDefault(.goToLibrary)
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("j", keyCode: 38, at: 30), keyWindow: window, firstResponder: nil))
        XCTAssertEqual(posted.last?.action, ShortcutAction.skipBackward.rawValue, "J acts at once again")
        XCTAssertEqual(posted.count, 3)
    }

    /// A change of the bindings runs a waiting single press at once, since
    /// its key may mean something else from then on.
    func testAChangeOfTheBindingsRunsAWaitingPress() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])

        harness.press(plainJ, at: 10)
        harness.dispatcher.rebuild(from: [.skipBackward: [plainJ]])
        harness.press(plainJ, at: 10.2)

        XCTAssertEqual(harness.performed, [.skipBackward, .skipBackward])
    }

    // MARK: - No Default Key Waits

    /// No default key has a single action and an unrelated double action in
    /// one scope, so no default key waits before it acts: the wait the user
    /// accepted on October 7 (question 2) falls only on keys the user sets
    /// up so. Every default key with both a single and a double action has
    /// a double that escalates the single one, or is the same action.
    func testNoDefaultKeyWaits() {
        let defaults = ShortcutAction.defaultBindings
        let index = ShortcutPressDispatcher.Index(defaults)

        XCTAssertEqual(index.waitingKeys, [])
        for action in ShortcutAction.allCases {
            // In every kind of window where the action's default scope has it act.
            for binding in defaults[action] ?? [] {
                for kind in ShortcutWindowKind.allCases where action.defaultScope.windowKinds(of: action).contains(kind) {
                    let label = "\(action.rawValue)'s \(binding.configText) in \(kind)"
                    // A letter alone in a Library window is the list's letter
                    // navigation: no index holds it there (October 17).
                    if kind.navigatesByLetter && binding.isLetterAlone {
                        XCTAssertNil(index.actions(for: binding, in: kind), label)
                        XCTAssertFalse(index.isKeyEquivalent(binding, in: kind), label)
                        continue
                    }
                    // A key equivalent's key goes on to its menu item or
                    // button (FR12's branch D).
                    if action.isKeyEquivalent {
                        XCTAssertTrue(index.isKeyEquivalent(binding, in: kind), label)
                        continue
                    }
                    guard let actions = index.actions(for: binding, in: kind) else {
                        XCTFail("\(label) is in no index")
                        continue
                    }
                    XCTAssertFalse(actions.singleWaits, "\(label) waits")
                    if let single = actions.single, let double = actions.double {
                        XCTAssertTrue(double == single || double.escalates == single, label)
                    }
                }
            }
        }
    }

    /// This user's shortcuts, the defaults with Shift-R on Release Media
    /// Controls, as the record holds them, wait nowhere: every key of the
    /// manager loading them acts at once.
    func testThisUsersShortcutsWaitNowhere() {
        let store = makeSandboxedPreferences("press-dispatcher-this-user")
        let shiftR = KeyBinding(key: "r", shift: true)
        KeyboardShortcutManager.editsPreference.write(ShortcutEdits([.releaseMediaControls: [shiftR]]), to: store)
        let manager = KeyboardShortcutManager(userDefaults: store, installsEventMonitor: false)

        XCTAssertEqual(manager.bindingsFor(.releaseMediaControls), [shiftR])
        XCTAssertEqual(ShortcutPressDispatcher.Index(manager.bindings).waitingKeys, [])
        for action in ShortcutAction.allCases {
            for binding in manager.bindingsFor(action) {
                XCTAssertNil(manager.waitingAction(for: binding, in: action.defaultScope), "\(action.rawValue)'s \(binding.configText)")
            }
        }
    }

    // MARK: - Shift Beyond a Binding's Own (Finding 4)

    /// Shift held with a key that has no Shift binding of its own matches
    /// its binding without Shift and says Shift was held, so both skip
    /// directions reach the Playback tab's Shift units, by letter and by
    /// arrow; without Shift the same keys skip by the usual units.
    func testShiftWithASkipKeySkipsByTheShiftUnit() {
        let harness = Harness(ShortcutAction.defaultBindings)
        let presses: [(key: KeyBinding, action: ShortcutAction)] = [
            (KeyBinding(key: "l", shift: true), .skipForward),
            (KeyBinding(key: "j", shift: true), .skipBackward),
            (KeyBinding(key: "rightArrow", command: true, shift: true), .skipForward),
            (KeyBinding(key: "leftArrow", command: true, shift: true), .skipBackward),
        ]

        for (offset, press) in presses.enumerated() {
            XCTAssertTrue(harness.press(press.key, at: Double(10 + offset)), press.key.configText)
        }
        harness.press(KeyBinding(key: "l"), at: 20)

        XCTAssertEqual(harness.performed, presses.map(\.action) + [.skipForward])
        XCTAssertEqual(harness.triggers.map(\.shiftHeld), [true, true, true, true, false])
        XCTAssertEqual(harness.triggers.first?.binding, KeyBinding(key: "l"), "it matched L's binding")
    }

    /// In a focused text field Shift is the field's: with an arrow it
    /// selects text, and with a letter it types a capital, so no press falls
    /// back to its binding without Shift there. A Command binding with Shift
    /// of its own still acts from a field, as Show Sleep Timer's does.
    func testShiftNeverFallsBackInATextField() {
        let harness = Harness(ShortcutAction.defaultBindings)

        XCTAssertFalse(harness.press(KeyBinding(key: "j", shift: true), at: 10, inTextField: true))
        XCTAssertFalse(harness.press(KeyBinding(key: "rightArrow", command: true, shift: true), at: 11, inTextField: true))
        XCTAssertFalse(harness.press(KeyBinding(key: "l", command: true, shift: true), at: 12, inTextField: true), "Go to Library is Command-L alone")
        XCTAssertEqual(harness.performed, [])

        XCTAssertTrue(harness.press(KeyBinding(key: "t", command: true, shift: true), at: 13, inTextField: true))
        XCTAssertEqual(harness.performed, [.showSleepTimer])
        XCTAssertEqual(harness.triggers.last?.shiftHeld, false)
    }

    /// A Shift binding of its own always wins: this user's Shift-R is
    /// Release Media Controls', and Shift-Command-Up Arrow is Move Book Up's,
    /// never Up One Level's with Shift held; neither says Shift was held.
    func testAShiftBindingOfItsOwnWins() {
        var bindings = ShortcutAction.defaultBindings
        bindings[.releaseMediaControls] = [KeyBinding(key: "r", shift: true)]
        let harness = Harness(bindings)

        harness.press(KeyBinding(key: "r", shift: true), at: 10)
        harness.press(KeyBinding(key: "upArrow", command: true, shift: true), at: 11)

        XCTAssertEqual(harness.performed, [.releaseMediaControls, .moveBookUp])
        XCTAssertEqual(harness.triggers.map(\.shiftHeld), [false, false])
    }

    /// In an audio editor's window a press with Shift matches only a binding
    /// with Shift, as it always has: the editor's Shift keys are actions of
    /// their own, and Shift-R and Shift-T there never fall back to Punch In
    /// and Trim to Selection.
    func testAnAudioEditorMatchesShiftExactly() {
        let harness = Harness(ShortcutAction.defaultBindings)

        XCTAssertTrue(harness.press(KeyBinding(key: "j", shift: true), at: 10, kind: .audioEditor))
        XCTAssertFalse(harness.press(KeyBinding(key: "r", shift: true), at: 11, kind: .audioEditor))
        XCTAssertFalse(harness.press(KeyBinding(key: "t", shift: true), at: 12, kind: .audioEditor))

        XCTAssertEqual(harness.performed, [.editorSkipBackLong])
        XCTAssertFalse(ShortcutAction.allCases.contains { $0.defaultScope == .audioEditor && $0.takesShiftAlong })
    }

    /// Shift reaches only the actions that take it along: Skip Forward and
    /// Skip Backward, by letter and by arrow, and Increase Speed, whose
    /// Command-Plus a US keyboard types as Shift-Command-Equals. Through the
    /// manager, real key presses with Shift and no binding of their own
    /// (Shift-Command-Delete, Shift-Space, Shift-Return, Shift-K, Shift-W,
    /// Shift-I, Shift-Command-L, -I, -E, and -A) post nothing and go on to
    /// the window, while Shift-J, Shift-L, Shift-Command with the arrows, and
    /// Shift-Command-Equals still act, saying Shift was held.
    func testShiftReachesOnlyTheActionsThatTakeIt() throws {
        XCTAssertEqual(ShortcutAction.actionsTakingShiftAlong, [.skipForward, .skipBackward, .increaseSpeed])
        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("press-dispatcher-shift-narrow"),
            installsEventMonitor: false,
            notificationCenter: center
        )
        let posted = PostedShortcutActions(on: center)
        let ignored: [KeyBinding] = [
            KeyBinding(key: "delete", command: true, shift: true),
            KeyBinding(key: "space", shift: true),
            KeyBinding(key: "return", shift: true),
            KeyBinding(key: "k", shift: true),
            KeyBinding(key: "w", shift: true),
            KeyBinding(key: "i", shift: true),
            KeyBinding(key: "l", command: true, shift: true),
            KeyBinding(key: "e", command: true, shift: true),
            KeyBinding(key: "a", command: true, shift: true),
        ]
        // In the windows where the keys without Shift act.
        let library = makeShortcutWindow(.library)
        let reader = makeShortcutWindow(.reader)
        for (offset, key) in ignored.enumerated() {
            let event = try ShortcutKeyPresses.keyPress(of: key, at: Double(10 + offset))
            for window in [library, reader] {
                XCTAssertFalse(manager.handleKeyEvent(event, keyWindow: window, firstResponder: nil), key.configText)
            }
        }
        XCTAssertEqual(posted.names, [])

        // Shift-Command-I is Speak Info's own key, not Book Settings' with Shift
        // along: it acts in a Library window.
        let speakInfoKey = try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "i", command: true, shift: true), at: 20)
        XCTAssertTrue(manager.handleKeyEvent(speakInfoKey, keyWindow: library, firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.speakInfo.rawValue])

        let acting: [(characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags, action: ShortcutAction)] = [
            ("J", 38, [.shift], .skipBackward),
            ("L", 37, [.shift], .skipForward),
            ("\u{F702}", 123, [.shift, .command, .numericPad, .function], .skipBackward),
            ("\u{F703}", 124, [.shift, .command, .numericPad, .function], .skipForward),
            ("+", 24, [.shift, .command], .increaseSpeed),
        ]
        for (offset, press) in acting.enumerated() {
            let event = try keyDown(press.characters, keyCode: press.keyCode, at: Double(30 + offset), modifiers: press.modifiers)
            XCTAssertTrue(manager.handleKeyEvent(event, keyWindow: reader, firstResponder: nil), press.action.rawValue)
        }
        XCTAssertEqual(posted.names, [ShortcutAction.speakInfo.rawValue] + acting.map(\.action.rawValue), "Speak Info first, then the Shift ones")
    }

    /// A waiting single press keeps whether Shift was held: Shift-J, with
    /// J's double press another action's that takes Shift along too, Skip
    /// Forward's, waits, then skips back by the Shift unit in its window
    /// when the time is up; Shift held for both presses makes the double
    /// press, with Shift.
    func testAWaitingPressKeepsItsShift() {
        let harness = Harness([.skipBackward: [plainJ], .skipForward: [jTwice]])
        let window = makeWindow()
        let shiftJ = KeyBinding(key: "j", shift: true)

        harness.press(shiftJ, at: 10, in: window)
        XCTAssertEqual(harness.performed, [])
        harness.fireTimers()
        XCTAssertEqual(harness.performed, [.skipBackward])
        XCTAssertEqual(harness.triggers.last?.shiftHeld, true)
        XCTAssertTrue(harness.triggers.last?.window === window)

        harness.press(shiftJ, at: 20, in: window)
        harness.press(shiftJ, at: 20.2, in: window)
        XCTAssertEqual(harness.performed, [.skipBackward, .skipForward])
        XCTAssertEqual(harness.triggers.last?.shiftHeld, true)

        harness.press(plainJ, at: 30, in: window)
        harness.press(shiftJ, at: 30.2, in: window)
        XCTAssertEqual(harness.performed, [.skipBackward, .skipForward, .skipBackward], "J then Shift-J is no double press")
    }

    // MARK: - A Dialog's Own Keys (Review Item B)

    /// While a sheet is the key window, no shortcut takes the keys its own
    /// buttons answer: Return, Open Selected Book's elsewhere, and the
    /// keypad's Enter go on to its default button, and Escape and
    /// Command-Period, given to actions here, to its Cancel button. In any
    /// other window the same keys act, and in the sheet every other key
    /// still reaches its shortcut. Each press goes through the manager's own
    /// event handling; the sheet is a panel styled as AppKit styles every
    /// sheet, never shown.
    func testADialogKeepsReturnAndEscapeForItsButtons() throws {
        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("press-dispatcher-dialog"),
            installsEventMonitor: false,
            notificationCenter: center
        )
        let keypadEnter = KeyBinding(key: "\u{3}")
        manager.addBinding(keypadEnter, to: .openSelectedBook)
        manager.updateBindings(for: .whereAmI, to: [KeyBinding(key: "escape")])
        manager.updateBindings(for: .goToLibrary, to: [KeyBinding(key: ".", command: true)])
        let posted = PostedShortcutActions(on: center)
        let dialog = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 120),
            styleMask: [.titled, .docModalWindow],
            backing: .buffered,
            defer: true
        )
        dialog.isReleasedWhenClosed = false
        defer { dialog.close() }
        let window = makeWindow()
        XCTAssertTrue(KeyboardShortcutManager.isDialog(dialog))
        XCTAssertFalse(KeyboardShortcutManager.isDialog(window))
        XCTAssertFalse(KeyboardShortcutManager.isDialog(nil))
        let presses: [(event: NSEvent, action: ShortcutAction)] = [
            (try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "return")), .openSelectedBook),
            (try ShortcutKeyPresses.keyDown(keyCode: 76, characters: "\u{3}", modifiers: [.numericPad]), .openSelectedBook),
            (try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "escape")), .whereAmI),
            (try ShortcutKeyPresses.keyPress(of: KeyBinding(key: ".", command: true)), .goToLibrary),
        ]

        for press in presses {
            XCTAssertFalse(manager.handleKeyEvent(press.event, keyWindow: dialog, firstResponder: nil), press.action.rawValue)
        }
        XCTAssertEqual(posted.names, [], "the dialog's buttons took every one")

        for press in presses {
            XCTAssertTrue(manager.handleKeyEvent(press.event, keyWindow: window, firstResponder: nil), press.action.rawValue)
        }
        XCTAssertEqual(posted.names, presses.map(\.action.rawValue))

        let bookInfo = try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "i", command: true))
        XCTAssertTrue(manager.handleKeyEvent(bookInfo, keyWindow: dialog, firstResponder: nil))
        XCTAssertEqual(posted.names.last, ShortcutAction.showBookInfo.rawValue)
        // Control-Tab and Control-Shift-Tab are a dialog's too (FR78;
        // `FormattedTextCommandsTests.testASheetKeepsControlTab`), and so is
        // Space (B229; `SheetKeysTests`).
        XCTAssertEqual(
            KeyBinding.dialogKeys,
            Set([KeyBinding(key: "return"), keypadEnter, KeyBinding(key: "escape"), KeyBinding(key: ".", command: true), .space]
                + KeyBinding.contentAndControlsKeys)
        )
    }

    /// An ordinary window keeps the keys a view in it says its buttons
    /// answer (B143), while that view is there: Escape, given to Go to
    /// Library, goes on to the window, once a single press still waiting has
    /// acted, and every other key still reaches its shortcut. No view marks
    /// an audio editor's window, where Escape stays Clear Selection's, which
    /// also discards a punch-in.
    func testAnOrdinaryWindowKeepsTheKeysItsViewsSay() throws {
        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("press-dispatcher-window-keys"),
            installsEventMonitor: false,
            notificationCenter: center
        )
        manager.updateBindings(for: .goToLibrary, to: [KeyBinding(key: "escape")])
        manager.updateBindings(for: .addBookmark, to: [jTwice])
        let posted = PostedShortcutActions(on: center)
        let window = makeShortcutWindow(.reader)
        let mark = KeptWindowKeysView(frame: .zero)
        mark.keys = [KeyBinding(key: "escape")]
        window.contentView?.addSubview(mark)
        let escape = try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "escape"), at: 10.1)

        // J waits to see whether it is pressed twice.
        XCTAssertTrue(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: plainJ, at: 10), keyWindow: window, firstResponder: nil))
        XCTAssertEqual(posted.names, [])
        XCTAssertFalse(manager.handleKeyEvent(escape, keyWindow: window, firstResponder: nil), "Go to Library took the window's Escape")
        XCTAssertEqual(posted.names, [ShortcutAction.skipBackward.rawValue], "the waiting J acted first")

        mark.removeFromSuperview()
        XCTAssertTrue(manager.handleKeyEvent(escape, keyWindow: window, firstResponder: nil), "the view has gone, and its key with it")
        XCTAssertTrue(manager.handleKeyEvent(escape, keyWindow: makeShortcutWindow(.audioEditor), firstResponder: nil))
        XCTAssertEqual(
            posted.names,
            [ShortcutAction.skipBackward, .goToLibrary, .editorClearSelection].map(\.rawValue)
        )
    }

    /// Shift never reaches a double press whose action takes no Shift along:
    /// with J twice Go to Library's, Shift-J acts at once as Skip Backward
    /// with Shift, waiting for nothing, and Shift-J twice skips back twice.
    func testShiftLeavesADoublePressThatTakesNoShift() {
        let harness = Harness([.skipBackward: [plainJ], .goToLibrary: [jTwice]])
        let shiftJ = KeyBinding(key: "j", shift: true)

        harness.press(shiftJ, at: 10)
        harness.press(shiftJ, at: 10.2)

        XCTAssertEqual(harness.performed, [.skipBackward, .skipBackward])
        XCTAssertEqual(harness.triggers.map(\.shiftHeld), [true, true])
        XCTAssertTrue(harness.timers.isEmpty, "no press waited")
    }

    /// Through the manager, real key presses with Shift post the skips with
    /// `shiftHeld`, which the reader reads to choose the Shift unit; and
    /// Shift-Command-Equals, Command-+ as a US keyboard types it, reaches
    /// Increase Speed, whose default, Command with "+", had no Shift and so
    /// never matched it (finding 5).
    func testTheManagerPostsShiftHeldAndIncreaseSpeedMatches() throws {
        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("press-dispatcher-shift"),
            installsEventMonitor: false,
            notificationCenter: center
        )
        var posted: [(action: String, shiftHeld: Bool)] = []
        let names = Set(ShortcutAction.allCases.map(\.notificationName))
        let subscription = Publishers.MergeMany(names.map { center.publisher(for: $0) }).sink { notification in
            posted.append((notification.userInfo?["action"] as? String ?? "", notification.userInfo?["shiftHeld"] as? Bool ?? false))
        }
        defer { subscription.cancel() }
        let presses: [(characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags)] = [
            ("L", 37, [.shift]),
            ("\u{F702}", 123, [.shift, .command, .numericPad, .function]),
            ("+", 24, [.shift, .command]),
            ("-", 27, [.command]),
        ]

        let reader = makeShortcutWindow(.reader)
        for (offset, press) in presses.enumerated() {
            let event = try keyDown(press.characters, keyCode: press.keyCode, at: Double(10 + offset), modifiers: press.modifiers)
            XCTAssertTrue(manager.handleKeyEvent(event, keyWindow: reader, firstResponder: nil), press.characters)
        }

        let actions: [ShortcutAction] = [.skipForward, .skipBackward, .increaseSpeed, .decreaseSpeed]
        XCTAssertEqual(posted.map(\.action), actions.map(\.rawValue))
        XCTAssertEqual(posted.map(\.shiftHeld), [true, true, true, false])
    }

    // MARK: - A Panel's and an Alert's Own Keys (B170)

    /// An alert keeps every key, on its own, over a reader, or over one of
    /// TextMouth's own sheets there: each default key of each action,
    /// pressed twice, goes on to it, and nothing is posted. In that sheet and
    /// in the reader the same keys act, as Shift-Command-T, which closes the
    /// sleep timer's sheet again, and New Folder's Shift-Command-N.
    func testAnAlertKeepsEveryKey() throws {
        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("press-dispatcher-alert"),
            installsEventMonitor: false,
            notificationCenter: center
        )
        let posted = PostedShortcutActions(on: center)
        let reader = makeShortcutWindow(.reader)
        let sheet = makeShortcutSheet(on: reader)
        let alerts = [
            ("on its own", makeShortcutAlert()),
            ("over a reader", makeShortcutAlert(over: reader)),
            ("over a sheet", makeShortcutAlert(over: sheet)),
        ]
        let presses = try Set(manager.bindings.values.joined().map(\.stroke)).map { try ShortcutKeyPresses.keyPress(of: $0) }
        XCTAssertGreaterThan(presses.count, 50, "too few keys to have checked anything")

        for (place, alert) in alerts {
            XCTAssertEqual(KeyboardShortcutManager.windowKind(ofKeyWindow: alert), .panelOrAlert, place)
            for press in presses + presses {
                XCTAssertFalse(
                    manager.handleKeyEvent(press, keyWindow: alert, firstResponder: nil),
                    "\(String(describing: KeyBinding.from(event: press))) in an alert \(place)"
                )
            }
        }
        XCTAssertEqual(posted.names, [])

        for action in [ShortcutAction.showSleepTimer, .newFolder] {
            let press = try ShortcutKeyPresses.keyPress(of: try XCTUnwrap(manager.bindingsFor(action).first))
            for window in [sheet, reader] {
                XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: window, firstResponder: nil), action.rawValue)
                XCTAssertEqual(posted.names.last, action.rawValue)
            }
        }
        XCTAssertEqual(posted.names.count, 4)
    }

    // MARK: - Try a Double Press

    /// A trial measures its next two presses against the double-press time:
    /// one key within the time is a double press, at the time or later too
    /// far apart, two keys different keys; repeats are ignored, and with
    /// fewer than two presses the trial ends when its five seconds are up.
    func testATrialMeasuresTheNextTwoPresses() throws {
        let cases: [(second: KeyBinding?, at: TimeInterval, outcome: DoublePressTrial.Outcome)] = [
            (plainJ, 10.3, .doublePress),
            (plainJ, 10.5, .tooFarApart(0.5)),
            (plainJ, 11.25, .tooFarApart(1.25)),
            (plainK, 10.2, .differentKeys),
            (KeyBinding(key: "j", shift: true), 10.2, .differentKeys),
            (nil, 10.2, .differentKeys),
        ]
        for (second, time, outcome) in cases {
            var outcomes: [DoublePressTrial.Outcome] = []
            let trial = DoublePressTrial(doublePressTime: 0.5, startTimer: { delay, fire in HandFiredTimer(delay: delay, fire: fire) }) {
                outcomes.append($0)
            }
            trial.start()
            XCTAssertTrue(trial.take(plainJ, at: 10, isRepeat: false))
            XCTAssertTrue(trial.take(plainJ, at: 10.1, isRepeat: true), "a repeat is taken and ignored")
            XCTAssertTrue(trial.take(second, at: time, isRepeat: false))
            XCTAssertEqual(outcomes, [outcome], "\(second?.configText ?? "nameless") at \(time)")
            XCTAssertFalse(trial.take(plainJ, at: time + 0.1, isRepeat: false), "an ended trial takes nothing")
        }

        var timers: [HandFiredTimer] = []
        var outcomes: [DoublePressTrial.Outcome] = []
        let lonely = DoublePressTrial(doublePressTime: 0.5, startTimer: { delay, fire in
            let timer = HandFiredTimer(delay: delay, fire: fire)
            timers.append(timer)
            return timer
        }) { outcomes.append($0) }
        lonely.start()
        lonely.take(plainJ, at: 10, isRepeat: false)
        XCTAssertEqual(try XCTUnwrap(timers.first).delay, DoublePressTrial.length)
        timers.forEach { $0.fire() }
        XCTAssertEqual(outcomes, [.noSecondPress])
    }

    /// While a trial runs, the manager hands it every key press and posts
    /// no shortcut, measuring against the double-press time in force; once
    /// it reports, shortcuts act again.
    func testTheManagerHandsATrialItsPressesAndThenActsAgain() throws {
        let center = NotificationCenter()
        let store = makeSandboxedPreferences("press-dispatcher-trial")
        let manager = KeyboardShortcutManager(
            userDefaults: store,
            installsEventMonitor: false,
            notificationCenter: center,
            startTimer: { delay, fire in HandFiredTimer(delay: delay, fire: fire) }
        )
        manager.setDoublePressTime(1.5)
        var posted: [String] = []
        let names = Set(ShortcutAction.allCases.map(\.notificationName))
        let subscription = Publishers.MergeMany(names.map { center.publisher(for: $0) }).sink { notification in
            posted.append(notification.userInfo?["action"] as? String ?? "")
        }
        defer { subscription.cancel() }
        var reports: [DoublePressTrial.Outcome] = []

        manager.tryDoublePress { reports.append($0) }
        XCTAssertTrue(manager.isTryingDoublePress)
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("w", keyCode: 13, at: 10), keyWindow: nil, firstResponder: nil))
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("w", keyCode: 13, at: 11.2), keyWindow: nil, firstResponder: nil))

        XCTAssertEqual(reports, [.doublePress], "1.2 seconds apart is within a time of 1.5")
        XCTAssertEqual(posted, [], "no shortcut acted during the trial")
        XCTAssertFalse(manager.isTryingDoublePress)
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("w", keyCode: 13, at: 20), keyWindow: nil, firstResponder: nil))
        XCTAssertEqual(posted, [ShortcutAction.whereAmI.rawValue])
    }

    /// An alert that comes up while a trial waits keeps its keys (B170), and
    /// the trial goes on to measure the presses made in any other window.
    func testATrialTakesNoKeyOfAnAlert() throws {
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("press-dispatcher-trial-alert"),
            installsEventMonitor: false,
            notificationCenter: NotificationCenter(),
            startTimer: { delay, fire in HandFiredTimer(delay: delay, fire: fire) }
        )
        var reports: [DoublePressTrial.Outcome] = []
        manager.tryDoublePress { reports.append($0) }

        let returnPress = try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "return"), at: 10)
        XCTAssertFalse(manager.handleKeyEvent(returnPress, keyWindow: makeShortcutAlert(), firstResponder: nil))

        XCTAssertTrue(manager.isTryingDoublePress)
        for time in [11, 11.2] {
            XCTAssertTrue(manager.handleKeyEvent(try keyDown("w", keyCode: 13, at: time), keyWindow: nil, firstResponder: nil))
        }
        XCTAssertEqual(reports, [.doublePress])
    }

    /// The two presses Try a Double Press and the Shortcuts tab's recorder
    /// both measure (review item D): the first press's key again within the
    /// double-press time is a double press, at the time or later too late,
    /// and another key or a nameless one another key's; the outcome is
    /// reported once, and its timer, once it has ended, reports nothing.
    func testTwoPressesMeasureTheSecondAgainstTheFirst() {
        var outcomes: [String] = []
        var timers: [HandFiredTimer] = []
        let presses = TwoPresses<String>(
            doublePressTime: 0.5,
            startTimer: { delay, fire in
                let timer = HandFiredTimer(delay: delay, fire: fire)
                timers.append(timer)
                return timer
            },
            finish: { outcomes.append($0) }
        )
        XCTAssertEqual(presses.second(plainW, at: 10), .otherKey, "no first press yet")

        presses.keepFirst(plainW, at: 10)

        XCTAssertEqual(presses.second(plainW, at: 10.4), .doublePress)
        XCTAssertEqual(presses.second(plainW, at: 10.5), .sameKeyTooLate(0.5))
        XCTAssertEqual(presses.second(plainK, at: 10.1), .otherKey)
        XCTAssertEqual(presses.second(nil, at: 10.1), .otherKey)
        presses.startTimer(after: 1) { presses.end("time is up") }
        XCTAssertEqual(timers.map(\.delay), [1])
        presses.end("second press")
        presses.end("another")
        timers.forEach { $0.fire() }
        XCTAssertEqual(outcomes, ["second press"])
        XCTAssertTrue(presses.hasEnded)
    }

    /// The last trial's outcome stays, published, for the Shortcuts tab to
    /// show as text a braille display can read again after VoiceOver has
    /// said it (review item C): nothing before any trial, the prompt while
    /// one waits, then "Last try: " and what it found; a trial cut short by
    /// another keeps the outcome before it.
    func testTheLastTrialsOutcomeStaysToReadAgain() throws {
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("press-dispatcher-trial-status"),
            installsEventMonitor: false,
            notificationCenter: NotificationCenter(),
            startTimer: { delay, fire in HandFiredTimer(delay: delay, fire: fire) }
        )
        var publications = 0
        let subscription = manager.objectWillChange.sink { publications += 1 }
        defer { subscription.cancel() }
        func status() -> String? {
            ShortcutsSettingsWording.trialStatus(isTrying: manager.isTryingDoublePress, lastOutcome: manager.lastDoublePressTrialOutcome)
        }
        XCTAssertNil(status())

        manager.tryDoublePress { _ in }
        XCTAssertEqual(status(), "Press a key twice.")
        XCTAssertEqual(publications, 1)
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("w", keyCode: 13, at: 10), keyWindow: nil, firstResponder: nil))
        XCTAssertTrue(manager.handleKeyEvent(try keyDown("w", keyCode: 13, at: 10.2), keyWindow: nil, firstResponder: nil))

        XCTAssertEqual(manager.lastDoublePressTrialOutcome, .doublePress)
        XCTAssertEqual(status(), "Last try: Double press.")
        XCTAssertEqual(publications, 3, "the trial's end and its outcome")

        manager.tryDoublePress { _ in }
        manager.tryDoublePress { _ in }
        XCTAssertEqual(manager.lastDoublePressTrialOutcome, .doublePress, "a trial cut short reports nothing")
        XCTAssertEqual(status(), "Press a key twice.")
        XCTAssertEqual(
            ShortcutsSettingsWording.trialStatus(isTrying: false, lastOutcome: .tooFarApart(0.7)),
            "Last try: Two presses, 0.7 seconds apart. Set the time above 0.7 seconds to count them as one."
        )
    }

    // MARK: - Letters in Library Windows

    /// The defaults that are a letter alone: W (Where Am I?), J and L (the
    /// skips), K (Play / Pause), and F and B (the navigation-unit cycles).
    private var defaultLetterActions: [(key: String, action: ShortcutAction)] {
        [
            ("w", .whereAmI), ("j", .skipBackward), ("l", .skipForward),
            ("k", .togglePlayback), ("f", .cycleForwardNavigationUnit), ("b", .cycleBackwardNavigationUnit),
        ]
    }

    /// With the defaults, a letter alone matches nothing in a Library window
    /// and is not taken (it goes on to the list's letter navigation), runs
    /// its action in a reader, and Space plays and pauses in both. Shift-J
    /// does not fall back to J there.
    func testADefaultLetterAloneActsInAReaderAndNotInALibraryWindow() {
        // With the real escalations, W acts at once, as it does in the app.
        let harness = Harness(ShortcutAction.defaultBindings, escalations: ShortcutAction.escalations)
        var time: TimeInterval = 10
        // Every action the harness has run so far, oldest first.
        var expected: [ShortcutAction] = []

        for (letter, action) in defaultLetterActions {
            time += 10
            XCTAssertFalse(harness.press(KeyBinding(key: letter), at: time, kind: .library), "\(letter) was taken in a Library window")
            XCTAssertNil(harness.index.actions(for: KeyBinding(key: letter), in: .library), letter)
            XCTAssertEqual(harness.performed, expected, "\(letter) ran an action in a Library window")
            time += 10
            XCTAssertTrue(harness.press(KeyBinding(key: letter), at: time, kind: .reader), "\(letter) was not taken in a reader")
            expected.append(action)
            XCTAssertEqual(harness.performed, expected, letter)
        }
        for kind in [ShortcutWindowKind.library, .reader] {
            time += 10
            XCTAssertTrue(harness.press(KeyBinding(key: "space"), at: time, kind: kind), "Space in \(kind)")
            expected.append(.togglePlayback)
            XCTAssertEqual(harness.performed, expected, "Space in \(kind)")
        }
        time += 10
        XCTAssertFalse(harness.press(KeyBinding(key: "j", shift: true), at: time, kind: .library), "Shift-J fell back to J")
        XCTAssertEqual(harness.performed, expected)
        XCTAssertEqual(harness.index.waitingKeys.filter { $0.kind == .library }, [], "a letter alone never waits in a Library window")
    }

    /// A letter the listener binds alone acts in a reader and not in a
    /// Library window, as the defaults' letters do; the same letter with
    /// Shift or Option acts in both.
    func testALetterTheListenerBindsAloneStaysOutOfLibraryWindows() {
        let plainQ = KeyBinding(key: "q")
        let bindings: [ShortcutAction: [KeyBinding]] = [
            .whereAmI: [plainQ],
            .skipForward: [KeyBinding(key: "q", shift: true)],
            .skipBackward: [KeyBinding(key: "q", option: true)],
        ]
        let harness = Harness(bindings)

        XCTAssertFalse(harness.press(plainQ, at: 10, kind: .library))
        XCTAssertEqual(harness.performed, [])
        XCTAssertTrue(harness.press(plainQ, at: 20, kind: .reader))
        XCTAssertEqual(harness.performed, [.whereAmI])
        var expected: [ShortcutAction] = [.whereAmI]
        for (offset, kind) in [ShortcutWindowKind.library, .reader].enumerated() {
            XCTAssertTrue(harness.press(KeyBinding(key: "q", shift: true), at: Double(30 + 20 * offset), kind: kind), "Shift-Q in \(kind)")
            XCTAssertTrue(harness.press(KeyBinding(key: "q", option: true), at: Double(40 + 20 * offset), kind: kind), "Option-Q in \(kind)")
            expected += [.skipForward, .skipBackward]
            XCTAssertEqual(harness.performed, expected, "in \(kind)")
        }
    }

    /// A letter alone, pressed once or twice, and only that: a non-Latin
    /// letter counts, and Space, a digit, punctuation, or a letter with
    /// Shift or Command does not.
    func testIsLetterAloneIsALetterWithNoModifier() {
        XCTAssertTrue(KeyBinding(key: "w").isLetterAlone)
        XCTAssertTrue(wTwice.isLetterAlone)
        XCTAssertTrue(KeyBinding(key: "\u{E9}").isLetterAlone, "a non-Latin letter such as e with an acute accent")
        XCTAssertTrue(KeyBinding(key: "\u{43F}").isLetterAlone, "a Cyrillic letter")
        for notAlone in [
            KeyBinding(key: "space"), KeyBinding(key: "1"), KeyBinding(key: ","),
            KeyBinding(key: "w", shift: true), KeyBinding(key: "w", command: true),
            KeyBinding(key: "w", option: true), KeyBinding(key: "w", control: true),
            KeyBinding(key: "w", command: true, isDoublePress: true),
        ] {
            XCTAssertFalse(notAlone.isLetterAlone, notAlone.configText)
        }
        XCTAssertEqual(ShortcutWindowKind.allCases.filter(\.navigatesByLetter), [.library])
    }

    /// Through the manager: a plain W in a Library window is left to the
    /// list (not taken, nothing posted); in a reader it is taken and posts
    /// Where Am I?.
    func testThePlainWReachesTheLibraryListAndTheReaderActs() throws {
        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("press-dispatcher-letter-navigation"),
            installsEventMonitor: false,
            notificationCenter: center
        )
        let posted = PostedShortcutActions(on: center)
        let library = makeShortcutWindow(.library)
        let reader = makeShortcutWindow(.reader)
        let plainWPress = try ShortcutKeyPresses.keyPress(of: plainW, at: 10)

        XCTAssertFalse(manager.handleKeyEvent(plainWPress, keyWindow: library, firstResponder: nil))
        XCTAssertEqual(posted.names, [], "a plain W in a Library window posted an action")

        XCTAssertTrue(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: plainW, at: 20), keyWindow: reader, firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.whereAmI.rawValue])
    }

    // MARK: - Helpers

    /// A window the test owns, never shown.
    private func makeWindow(releasedByTheTest: Bool = false) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        // The test owns the window; AppKit must not release it again on close.
        window.isReleasedWhenClosed = false
        if !releasedByTheTest {
            addTeardownBlock { @MainActor in window.close() }
        }
        return window
    }

    /// A key-down event for `characters`, made up for the test, at `time`,
    /// with `modifiers` held.
    private func keyDown(
        _ characters: String,
        keyCode: UInt16,
        at time: TimeInterval,
        modifiers: NSEvent.ModifierFlags = [],
        isRepeat: Bool = false
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: time, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: isRepeat, keyCode: keyCode
        ))
    }
}

// MARK: - The Test's Dispatcher

/// A dispatcher for given bindings, with a clock the test sets and timers it
/// fires by hand, recording every action triggered. The dispatcher's
/// closures capture a record of their own rather than the harness, so none
/// can outlive what it reads.
@MainActor
final class Harness {
    /// What the dispatcher's closures read and write.
    private final class Record {
        /// The time the clock reads.
        var now: TimeInterval = 0
        /// The double-press time, read at each press.
        var doublePressTime: TimeInterval = 0.5
        /// Every timer started, oldest first.
        var timers: [HandFiredTimer] = []
        /// Every action triggered, oldest first.
        var triggers: [ShortcutPressDispatcher.Trigger] = []
    }

    /// The dispatcher under test.
    let dispatcher: ShortcutPressDispatcher
    /// What its closures read and write.
    private let record: Record

    /// The time the clock reads.
    var now: TimeInterval {
        get { record.now }
        set { record.now = newValue }
    }

    /// The double-press time, read at each press.
    var doublePressTime: TimeInterval {
        get { record.doublePressTime }
        set { record.doublePressTime = newValue }
    }

    /// Every timer started, oldest first.
    var timers: [HandFiredTimer] {
        record.timers
    }

    /// Every action triggered, with its window and Shift, oldest first.
    var triggers: [ShortcutPressDispatcher.Trigger] {
        record.triggers
    }

    /// The actions triggered, oldest first.
    var performed: [ShortcutAction] {
        triggers.map(\.action)
    }

    /// The dispatcher's index.
    var index: ShortcutPressDispatcher.Index {
        dispatcher.index
    }

    /// A dispatcher for `bindings`, where each double action of
    /// `escalations` escalates its single action.
    init(_ bindings: [ShortcutAction: [KeyBinding]], escalations: [ShortcutAction: ShortcutAction] = [:]) {
        let record = Record()
        self.record = record
        dispatcher = ShortcutPressDispatcher(
            bindings: bindings,
            doublePressTime: { record.doublePressTime },
            clock: { record.now },
            startTimer: { delay, fire in
                let timer = HandFiredTimer(delay: delay, fire: fire)
                record.timers.append(timer)
                return timer
            },
            escalation: { escalations[$0] },
            perform: { record.triggers.append($0) }
        )
    }

    /// A press of `binding`'s key, as the manager would hand it over; nil
    /// for a key no binding names.
    func makePress(
        _ binding: KeyBinding?,
        at time: TimeInterval,
        in window: NSWindow? = nil,
        kind: ShortcutWindowKind? = .reader,
        inTextField: Bool = false,
        isRepeat: Bool = false
    ) -> ShortcutPressDispatcher.Press {
        ShortcutPressDispatcher.Press(
            stroke: binding?.stroke,
            time: time,
            window: window,
            kind: kind,
            textInputIsFocused: inTextField,
            isRepeat: isRepeat
        )
    }

    /// Presses `binding`'s key at `time`, the clock reading that time, and
    /// returns whether the dispatcher took the press.
    @discardableResult
    func press(
        _ binding: KeyBinding?,
        at time: TimeInterval,
        in window: NSWindow? = nil,
        kind: ShortcutWindowKind? = .reader,
        inTextField: Bool = false,
        isRepeat: Bool = false
    ) -> Bool {
        now = time
        return dispatcher.handle(makePress(binding, at: time, in: window, kind: kind, inTextField: inTextField, isRepeat: isRepeat))
    }

    /// Fires every timer started and not cancelled, as the time running out
    /// would.
    func fireTimers() {
        timers.forEach { $0.fire() }
    }
}

/// A press timer the test fires by hand: firing a cancelled one, or one
/// already fired, does nothing.
@MainActor
final class HandFiredTimer: PressTimer {
    /// The delay it was started with, in seconds.
    let delay: TimeInterval
    /// What it calls when fired.
    private let action: @MainActor @Sendable () -> Void
    /// Whether it was cancelled.
    private(set) var isCancelled = false
    /// Whether it has fired.
    private(set) var hasFired = false

    /// A timer started with `delay`, calling `fire` when fired.
    init(delay: TimeInterval, fire: @escaping @MainActor @Sendable () -> Void) {
        self.delay = delay
        action = fire
    }

    func cancel() {
        isCancelled = true
    }

    /// Calls the timer's action, as its time running out would, unless it
    /// was cancelled or has fired already.
    func fire() {
        guard !isCancelled, !hasFired else { return }
        hasFired = true
        action()
    }
}
