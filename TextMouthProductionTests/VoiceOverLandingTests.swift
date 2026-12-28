import AppKit
import WebKit
import XCTest
@testable import TextMouth

/// `VoiceOverLanding` on the Mac: what it does with VoiceOver's landings, a marked control's coming, the listener's
/// presses, and a sheet's closing (B104). The landings are handed to it as AppKit would hand them, the windows are never
/// shown, and a recorder stands in for what moves VoiceOver, so nothing here reaches a VoiceOver that runs.
@MainActor
final class VoiceOverLandingTests: XCTestCase {
    /// What the recorder was asked to move VoiceOver to, in order.
    private var moves: [NSView] = []
    /// What was given the keyboard for VoiceOver to follow, in order.
    private var keyboardMoves: [NSView] = []
    /// The windows VoiceOver was told it is in, in order.
    private var told: [NSWindow] = []
    /// What the tests replace, put back as each ends.
    private var savedFront: (@MainActor (NSWindow) -> Bool)?
    private var savedMover: VoiceOverLanding.Mover?
    private var savedKeyboardMover: VoiceOverLanding.Mover?
    private var savedTeller: (@MainActor (NSWindow) -> Void)?
    private var savedVoiceOverRuns: (@MainActor () -> Bool)?
    private var savedMissWriter: (@MainActor (String) -> Void)?
    private var savedNow: (@MainActor () -> TimeInterval)?
    /// The time that a page's landings are judged by, once a test has called `stopTheClock()`.
    private var time: TimeInterval = 0
    /// What the debug log would have been told of requests that weren't followed, in order.
    private var misses: [String] = []

    override func setUp() async throws {
        savedFront = VoiceOverLanding.isFront
        VoiceOverLanding.isFront = { _ in true }
        savedMover = VoiceOverLanding.mover
        savedVoiceOverRuns = VoiceOverLanding.voiceOverRuns
        moves = []
        VoiceOverLanding.mover = { [weak self] target, _ in
            if let view = target as? NSView { self?.moves.append(view) }
        }
        savedKeyboardMover = VoiceOverLanding.keyboardMover
        keyboardMoves = []
        VoiceOverLanding.keyboardMover = { [weak self] target, _ in
            if let view = target as? NSView { self?.keyboardMoves.append(view) }
        }
        savedTeller = VoiceOverLanding.windowTeller
        told = []
        VoiceOverLanding.windowTeller = { [weak self] window in self?.told.append(window) }
        VoiceOverLanding.voiceOverRuns = { true }
        savedNow = VoiceOverLanding.now
        savedMissWriter = VoiceOverLanding.missWriter
        misses = []
        VoiceOverLanding.missWriter = { [weak self] line in self?.misses.append(line) }
    }

    override func tearDown() async throws {
        if let savedNow { VoiceOverLanding.now = savedNow }
        if let savedMissWriter { VoiceOverLanding.missWriter = savedMissWriter }
        if let savedFront { VoiceOverLanding.isFront = savedFront }
        if let savedMover { VoiceOverLanding.mover = savedMover }
        if let savedKeyboardMover { VoiceOverLanding.keyboardMover = savedKeyboardMover }
        if let savedTeller { VoiceOverLanding.windowTeller = savedTeller }
        if let savedVoiceOverRuns { VoiceOverLanding.voiceOverRuns = savedVoiceOverRuns }
    }

    /// A window opens: nothing is asked until VoiceOver has landed in it, and a landing elsewhere is answered once.
    func testALandingElsewhereInANewWindowIsAnsweredOnce() {
        let place = Place(takesKeyboard: false)
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        XCTAssertEqual(moves, [], "VoiceOver was asked before it had come to the window")

        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertEqual(moves, [place.marked], "VoiceOver landed elsewhere and was not sent to the marked control")

        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertEqual(moves, [place.marked], "The listener moved away and was sent back")
    }

    /// The system landed VoiceOver on the marked control by itself: nothing is asked, then or after.
    func testALandingOnTheMarkedControlAsksNothing() {
        let place = Place()
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertEqual(moves, [], "VoiceOver was moved though it had landed on the control")
    }

    /// AppKit makes a new object for a segment each time it is asked for one. As Headings opens, VoiceOver lands on
    /// "Duration" three times, through three objects (rounds 3 and 4): that is one control, not the listener moving on.
    func testEveryObjectForOneSegmentIsTheSameControl() throws {
        let place = Place()
        defer { place.window.close() }
        let segments = NSSegmentedControl(labels: ["Duration", "Level"], trackingMode: .selectOne, target: nil, action: nil)
        place.window.contentView?.addSubview(segments)
        func landing(on index: Int) throws -> (element: NSObject, at: VoiceOverArrival.Landing) {
            let element = try XCTUnwrap(segments.cell?.accessibilityChildren()?.dropFirst(index).first as? NSObject)
            return (element, VoiceOverLanding.position(element, target: place.marked, in: place.window))
        }
        let first = try landing(on: 0)
        let again = try landing(on: 0)
        XCTAssertFalse(first.element === again.element, "AppKit keeps its segments' objects now, so this test shows nothing")
        XCTAssertEqual(first.at, again.at, "The same segment passed for another control")
        XCTAssertNotEqual(first.at, try landing(on: 1).at)
    }

    /// The marked control comes into a window VoiceOver is already in, as Play does when a book has loaded: no landing
    /// of VoiceOver's own will follow, so it is asked at once.
    func testAControlThatComesUnderVoiceOverIsAskedForAtOnce() {
        let place = Place(marksControl: false, takesKeyboard: false)
        defer { place.window.close() }
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        place.mark()
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        XCTAssertEqual(moves, [place.marked], "VoiceOver stood in the window and was left off its new control")
    }

    /// The marked control goes while VoiceOver is on it, and another gets the mark, as when a bookmark is deleted from VoiceOver's Actions menu.
    /// The old one, still marked, isn't taken for the new one: VoiceOver is brought there at once, and comes there wherever it lands meanwhile.
    /// The keyboard brings it to a control that takes the keyboard, as the next bookmark does. For any other it is asked.
    func testAMarkedControlThatWentIsNotTakenForTheNewOne() {
        for takesKeyboard in [true, false] {
            (moves, keyboardMoves) = ([], [])
            let place = Place(takesKeyboard: false)
            defer { place.window.close() }
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            place.marked.removeFromSuperview()
            place.other.refusesFirstResponder = !takesKeyboard
            place.other.setAccessibilityIdentifier(voiceOverFocusID)
            VoiceOverLanding.shared.markedElementAppeared(in: place.window)
            let way = takesKeyboard ? "The new control takes the keyboard" : "The new control can't have the keyboard"
            XCTAssertEqual(keyboardMoves, takesKeyboard ? [place.other] : [], way)
            XCTAssertEqual(moves, takesKeyboard ? [] : [place.other], way)
        }
    }

    /// The same where nobody holds the control that went, as the note's field once Save has brought the bookmarks back: VoiceOver is in the
    /// window still, and is asked at once, without a silence. Where the system takes it elsewhere meanwhile, it is asked once more.
    func testVoiceOverIsAskedAtOnceWhereNobodyHoldsWhatItStoodOn() {
        let place = Place(marksControl: false, takesKeyboard: false)
        defer { place.window.close() }
        weak var gone: NSView?
        autoreleasepool {
            let field = NSButton(title: "A note", target: nil, action: nil)
            gone = field
            place.window.contentView?.addSubview(field)
            VoiceOverLanding.shared.voiceOverLanded(on: field)
            field.removeFromSuperview()
        }
        XCTAssertNil(gone, "Somebody holds the control, so this test shows nothing")
        place.mark()
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        XCTAssertEqual(moves, [place.marked], "VoiceOver was left in silence")

        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(moves, [place.marked, place.marked], "VoiceOver was left where the system took it")
    }

    /// The keyboard goes to Play first, and VoiceOver follows it there, so that the window remembers Play. After a request it
    /// broke "Play button" off and VoiceOver began again; without it a sheet that closed left VoiceOver at "Where Am I?" (B241).
    func testTheKeyboardBringsVoiceOverToPlay() {
        let place = Place()
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
        letTheMainQueueRun(for: Self.aTurn)
        XCTAssertEqual(keyboardMoves, [], "The keyboard moved before VoiceOver had landed in the window")
        // As a book opens, VoiceOver lands on the same toolbar several times.
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertEqual(keyboardMoves, [place.marked], "The keyboard did not go to Play at once")
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)

        for _ in 0..<2 { VoiceOverLanding.shared.voiceOverLanded(on: place.marked) }
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(keyboardMoves, [place.marked], "The keyboard moved twice")
        XCTAssertEqual(moves, [], "Play was asked for too, and is said twice then")
        XCTAssertEqual(misses, [], "The debug log was told of a miss that wasn't one")
    }

    /// A download's progress had the mark before Play, and VoiceOver never came to it: Play gets the keyboard at once all the same.
    func testPlayDoesNotWaitAfterAnotherMarkedControl() {
        let place = Place(takesKeyboard: false)
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        VoiceOverLanding.shared.voiceOverLanded(on: place.another)
        place.marked.refusesFirstResponder = false
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
        XCTAssertEqual(keyboardMoves, [place.marked], "The keyboard did not come to Play at once")
    }

    /// Where Play has the keyboard, as after a sheet, moving it there again tells VoiceOver nothing: Play is asked for.
    func testPlayThatHasTheKeyboardIsAskedFor() {
        let place = Place()
        defer { place.window.close() }
        place.marked.hasKeyboard = true
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        letTheMainQueueRun(for: Self.aTurn)
        XCTAssertEqual(moves, [place.marked], "VoiceOver was left off Play")
        XCTAssertEqual(keyboardMoves, [], "The keyboard left Play, or was moved to where it was")
    }

    /// After a sheet, VoiceOver returns to the control it stood on in the book's window. Unless that is Play, it is asked for, as
    /// it always was, and the keyboard stays.
    func testAReturnToAnotherControlThanPlayIsAskedFor() {
        let place = placeLedToPlay(), sheet = Place().returnsVoiceOver()
        defer {
            place.window.close()
            sheet.window.close()
        }
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        VoiceOverLanding.shared.voiceOverLanded(on: place.another)
        VoiceOverLanding.shared.sheetBegins(over: place.window)
        VoiceOverLanding.shared.noteSheet(sheet.window, over: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.other)
        keyboardMoves = []
        VoiceOverLanding.shared.sheetEnded(over: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        letTheMainQueueRun(for: Self.aTurn)
        XCTAssertEqual(moves, [place.another], "VoiceOver was not asked back to where it stood")
        XCTAssertEqual(keyboardMoves, [], "The keyboard left Play")
    }

    /// A VoiceOver that doesn't follow the keyboard, as with its cursor tracking off, is asked for Play once.
    func testAVoiceOverThatDoesNotFollowTheKeyboardIsAskedForPlay() {
        let place = placeLedToPlay()
        defer { place.window.close() }
        XCTAssertEqual(moves, [])
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(moves, [place.marked], "VoiceOver was never asked for Play")
        XCTAssertEqual(keyboardMoves, [place.marked], "The keyboard moved again")
        XCTAssertEqual(misses.count, 1, "\(misses)")
    }

    /// Once VoiceOver has been on Play, the listener's own way back to it moves nothing: with VoiceOver's cursor apart from the
    /// keyboard, the app would take the keyboard out of the text each time VoiceOver passes Play.
    func testPlayGetsTheKeyboardOnlyWhereTheAppBringsVoiceOver() {
        let place = placeLedToPlay()
        defer { place.window.close() }
        for expected in ["as the book opened", "on the listener's own way"] {
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            letTheMainQueueRun(for: Self.aTurn)
            XCTAssertEqual(keyboardMoves, [place.marked], expected)
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        }
    }

    /// Control-Tab from the text brings the keyboard to Play at once, wherever VoiceOver landed last, and VoiceOver follows. If it
    /// doesn't, it is asked.
    func testControlTabBringsTheKeyboardToPlay() {
        for follows in [true, false] {
            let place = placeLedToPlay()
            defer { place.window.close() }
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            moves = []
            keyboardMoves = []
            XCTAssertTrue(VoiceOverLanding.shared.moveToMarkedElement(in: place.window))
            XCTAssertEqual(keyboardMoves, [place.marked], "The keyboard did not go to Play")
            if follows { VoiceOverLanding.shared.voiceOverLanded(on: place.marked) }
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
            XCTAssertEqual(moves, follows ? [] : [place.marked], "VoiceOver followed the keyboard: \(follows)")
            XCTAssertEqual(keyboardMoves, [place.marked], "The keyboard moved again")
        }
    }

    /// Out of the book's text, the keyboard goes to Play half a second after the text lost it, wherever VoiceOver may land by itself
    /// meanwhile. A click in that time leaves VoiceOver where it is.
    func testOutOfTheTextTheKeyboardWaitsBeforeItGoesToPlay() {
        for clicks in [false, true] {
            let place = placeLedToPlay()
            defer { place.window.close() }
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            moves = []
            keyboardMoves = []
            XCTAssertTrue(VoiceOverLanding.shared.moveToMarkedElement(in: place.window, leavesText: true))
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay - 0.2)
            XCTAssertEqual(keyboardMoves, [], "The keyboard did not wait")
            if clicks { VoiceOverLanding.shared.listenerActed(in: place.window) }
            letTheMainQueueRun(for: 0.25)
            XCTAssertEqual(keyboardMoves, clicks ? [] : [place.marked], "The listener clicked: \(clicks)")
            XCTAssertFalse(VoiceOverLanding.shared.isLeavingText(in: place.window), "Control-Tab would go back into the text")
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
            XCTAssertEqual(moves, [], "VoiceOver was asked though it had come")
        }
    }

    /// Until the keyboard goes to Play the listener counts as out of the text, though VoiceOver may still be on it: Control-Tab
    /// again goes back in, and a sheet that opens gives VoiceOver back to Play. No earlier way out makes a later one wait.
    func testWhatComesWhileTheKeyboardWaitsKnowsThatTheListenerHasLeftTheText() {
        for opensASheet in [false, true] {
            let place = placeLedToPlay(), sheet = Place().returnsVoiceOver()
            defer {
                place.window.close()
                sheet.window.close()
            }
            XCTAssertFalse(VoiceOverLanding.shared.isLeavingText(in: place.window), "A book opens")
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            keyboardMoves = []
            VoiceOverLanding.shared.moveToMarkedElement(in: place.window, leavesText: true)
            XCTAssertTrue(VoiceOverLanding.shared.isLeavingText(in: place.window))
            if opensASheet {
                VoiceOverLanding.shared.sheetBegins(over: place.window)
                VoiceOverLanding.shared.noteSheet(sheet.window, over: place.window)
            } else {
                VoiceOverLanding.shared.listenerActed(in: place.window)
            }
            XCTAssertFalse(VoiceOverLanding.shared.isLeavingText(in: place.window), "A sheet opened: \(opensASheet)")
            letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
            XCTAssertEqual(keyboardMoves, [], "The keyboard went to Play, a sheet opened: \(opensASheet)")
            if opensASheet {
                VoiceOverLanding.shared.sheetEnded(over: place.window)
                VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            } else {
                VoiceOverLanding.shared.moveToMarkedElement(in: place.window)
            }
            XCTAssertEqual(keyboardMoves, [place.marked], "Play was not next, a sheet opened: \(opensASheet)")
            XCTAssertFalse(VoiceOverLanding.shared.isLeavingText(in: place.window), "The keyboard is there")
        }
    }

    /// VoiceOver lands on the text in the book's scroll area, never on the area: it is in the area then, also once SwiftUI has put
    /// another text in that one's place, and while VoiceOver is in a menu or another window, until it lands elsewhere in this one (B249).
    func testVoiceOverIsInAnAreaUntilItLandsElsewhereInTheWindow() throws {
        let place = Place(), elsewhere = Place()
        defer { elsewhere.window.close() }
        let area = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
        area.setAccessibilityIdentifier("area")
        place.window.contentView?.addSubview(area)
        func isInTheArea() -> Bool { VoiceOverLanding.shared.isInside("area", in: place.window) }
        XCTAssertFalse(isInTheArea(), "VoiceOver has landed nowhere yet")

        try autoreleasepool {
            let text = NSTextField(labelWithString: "The clerk copied the times out by hand.")
            area.documentView = text
            VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(text.cell))
            XCTAssertTrue(isInTheArea(), "VoiceOver is on the text")
            XCTAssertFalse(VoiceOverLanding.shared.isInside("another area", in: place.window))
            area.documentView = nil
        }
        XCTAssertTrue(isInTheArea(), "Another text took the place of the one VoiceOver is on")
        VoiceOverLanding.shared.voiceOverLanded(on: NSMenuItem(title: "Hidden", action: nil, keyEquivalent: ""))
        VoiceOverLanding.shared.voiceOverLanded(on: elsewhere.other)
        XCTAssertTrue(isInTheArea(), "VoiceOver was in a menu, and then in another window")
        XCTAssertFalse(VoiceOverLanding.shared.isInside("area", in: elsewhere.window))

        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertFalse(isInTheArea(), "VoiceOver has left the area")
        VoiceOverLanding.shared.voiceOverLanded(on: area)
        XCTAssertTrue(isInTheArea(), "VoiceOver is on the area itself")
        VoiceOverLanding.voiceOverRuns = { false }
        XCTAssertFalse(isInTheArea(), "VoiceOver has been turned off")
        VoiceOverLanding.voiceOverRuns = { true }
        place.window.close()
        XCTAssertFalse(isInTheArea(), "The window has closed")
    }

    /// On the way from the plain text to Play, VoiceOver counts as out of the text, also once the keyboard has moved and before it lands: Control-Tab
    /// pressed in between goes back in, as from Formatted Text. If VoiceOver never comes to Play, the next Control-Tab tries again (B249).
    func testVoiceOverIsOutOfTheTextWhileItIsOnItsWayToPlay() {
        let place = placeLedToPlay()
        defer { place.window.close() }
        let area = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
        area.setAccessibilityIdentifier("area")
        place.window.contentView?.addSubview(area)
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        VoiceOverLanding.shared.voiceOverLanded(on: area)
        keyboardMoves = []
        VoiceOverLanding.shared.moveToMarkedElement(in: place.window, leavesText: true)
        XCTAssertFalse(VoiceOverLanding.shared.isInside("area", in: place.window), "The keyboard has yet to move")
        letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
        XCTAssertEqual(keyboardMoves, [place.marked], "The keyboard did not go to Play")
        XCTAssertFalse(VoiceOverLanding.shared.isInside("area", in: place.window), "Control-Tab would go to Play once more")
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(moves, [place.marked], "VoiceOver was not asked once it had not followed the keyboard")
        XCTAssertTrue(VoiceOverLanding.shared.isInside("area", in: place.window), "VoiceOver stayed, and Control-Tab would not lead to Play")
    }

    /// What became of a plain text and of the request for Play, in order: "hidden", "asked", "shown".
    private var steps: [String] = []
    /// Sample the real transitions. A busy main queue can wake the test
    /// too late to observe the interval while the text is hidden.
    private var hiddenAt: DispatchTime?
    private var shownAt: DispatchTime?

    /// `placeLedToPlay()`, whose Play has the keyboard as in a reader, just after Control-Tab has led from its plain text to Play (B249).
    private func placeLeftForPlay() -> Place {
        let place = placeLedToPlay()
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        place.marked.hasKeyboard = true
        steps = []
        VoiceOverLanding.mover = { [weak self] target, _ in self?.steps.append(target as? NSView === place.marked ? "asked" : "asked elsewhere") }
        leaveTheText(of: place)
        return place
    }

    /// Goes from the plain text of `place` to Play, as Control-Tab does.
    private func leaveTheText(of place: Place) {
        hiddenAt = nil
        shownAt = nil
        VoiceOverLanding.shared.moveToMarkedElement(in: place.window, leavesText: true) { [weak self] hidden in
            if hidden { self?.hiddenAt = .now() } else { self?.shownAt = .now() }
            self?.steps.append(hidden ? "hidden" : "shown")
        }
    }

    /// VoiceOver leaves a plain text only while it can't see it, so the text is hidden before Play is asked for. It comes back half a second after
    /// VoiceOver's landing on Play, or on the controls the listener goes on to. If no landing is reported,
    /// the fallback shows it 1.5 seconds after it was hidden (B249).
    func testAPlainTextIsHiddenUntilVoiceOverIsOnPlay() throws {
        // Deriving both the wait and its expected time from the same
        // constant would let a shorter pause pass unnoticed.
        XCTAssertEqual(VoiceOverLanding.keyboardDelay, 0.5)
        XCTAssertEqual(VoiceOverLanding.longestHiding, 1.5)
        for landings in [{ [$0.marked] }, { [$0.another, $0.other] }, { _ in [] }] as [(Place) -> [NSButton]] {
            let place = placeLeftForPlay(), controls = landings(place), what = "Landings on \(controls.map(\.title))"
            defer { place.window.close() }
            DispatchQueue.main.asyncAfter(deadline: .now() + VoiceOverLanding.longestHiding + 0.1) { self.steps.append("time is up") }
            XCTAssertEqual(steps, ["hidden", "asked"], what)
            let landing = DispatchTime.now()
            controls.forEach(VoiceOverLanding.shared.voiceOverLanded(on:))
            letTheMainQueueRun(for: 0.55)
            if !controls.isEmpty { XCTAssertTrue(steps.contains("shown"), what) }
            XCTAssertTrue(eventually { steps.contains("time is up") }, what)
            if controls.isEmpty {
                // With no landing the retry also schedules a show, at 1.2 +
                // 0.5 seconds. The 1.6-second marker alone would miss it.
                letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
            }
            let hidden = try XCTUnwrap(hiddenAt, what)
            let shown = try XCTUnwrap(shownAt, what)
            XCTAssertGreaterThanOrEqual(shown, controls.isEmpty ? hidden + 1.5 : landing + 0.5, "The text came back too soon. " + what)
            XCTAssertEqual(steps.filter { $0 != "asked" }, ["hidden", "shown", "time is up"], what)
        }
    }

    /// Whatever comes between brings the text back at once: Control-Tab into it again, a click, a sheet, another window in front, another book in the
    /// same window, and the window's closing, before VoiceOver has landed on Play and after it. It is shown once, and stays (B249).
    func testAHiddenTextIsBackAtOnceWhenSomethingElseComes() {
        VoiceOverLanding.shared.start()
        let causes: [(String, (Place) -> Void)] = [
            ("into the text again", { VoiceOverLanding.shared.move(toElement: "no text by this name", in: $0.window) }),
            ("a click", { VoiceOverLanding.shared.listenerActed(in: $0.window) }),
            ("a sheet", { VoiceOverLanding.shared.sheetBegins(over: $0.window) }),
            ("another window", { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: $0.window) }),
            ("another book", { VoiceOverLanding.shared.markedElementAppeared(in: $0.window, windowRemembers: true) }),
            ("the window closes", { $0.window.close() }),
        ]
        for hasLanded in [false, true] {
            for (name, comes) in causes {
                let place = placeLeftForPlay(), what = "\(name), VoiceOver is on Play: \(hasLanded)"
                defer { place.window.close() }
                if hasLanded { VoiceOverLanding.shared.voiceOverLanded(on: place.marked) }
                XCTAssertEqual(steps, ["hidden", "asked"], what)
                comes(place)
                XCTAssertEqual(steps.filter { $0 != "asked" }, ["hidden", "shown"], what)
            }
        }
        letTheMainQueueRun(for: VoiceOverLanding.longestHiding)
        XCTAssertEqual(steps.filter { $0 != "asked" }, ["hidden", "shown"], "The last text")
    }

    /// Out, in and out again within the time that a text is hidden: the end of the first time shows nothing of the second. And one window's text
    /// comes back without another's (B249).
    func testEachWayOutHidesItsOwnText() {
        let place = placeLeftForPlay()
        defer { place.window.close() }
        letTheMainQueueRun(for: 0.6)
        VoiceOverLanding.shared.listenerActed(in: place.window)
        leaveTheText(of: place)
        letTheMainQueueRun(for: VoiceOverLanding.longestHiding - 0.5)
        XCTAssertEqual(steps.filter { !$0.hasPrefix("asked") }, ["hidden", "shown", "hidden"], "The first way's time ended the second's")

        let other = Place()
        defer { other.window.close() }
        var shown: [String] = []
        for (name, window) in [("the first", place.window), ("the other", other.window)] {
            VoiceOverLanding.shared.moveToMarkedElement(in: window, leavesText: true) { if !$0 { shown.append(name) } }
        }
        VoiceOverLanding.shared.listenerActed(in: other.window)
        XCTAssertEqual(shown, ["the other"], "The wrong window's text came back")
    }

    /// Where the keyboard leads VoiceOver from the text to Play, the text stays there, unless VoiceOver didn't follow and is asked after all. Without
    /// VoiceOver no text is ever hidden (B249).
    func testATextIsHiddenOnlyWhereVoiceOverIsAsked() {
        for (runs, follows) in [(true, true), (true, false), (false, false)] {
            let place = placeLedToPlay(), what = "VoiceOver runs: \(runs), and follows: \(follows)"
            defer { place.window.close() }
            VoiceOverLanding.voiceOverRuns = { runs }
            keyboardMoves = []
            // Check the text at the request itself. The two waits below can run past
            // the half second after the retry, when the text can already be back.
            var changes: [Bool] = []
            var askedAt: DispatchTime?, shownAt: DispatchTime?
            VoiceOverLanding.mover = { target, _ in
                guard runs else { return }
                XCTAssertEqual(changes, [true], what)
                XCTAssertTrue(target as? NSView === place.marked, what)
                XCTAssertNil(askedAt, what)
                askedAt = .now()
            }
            VoiceOverLanding.shared.moveToMarkedElement(in: place.window, leavesText: true) { hidden in
                changes.append(hidden)
                if !hidden { shownAt = .now() }
            }
            letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
            XCTAssertEqual(changes, [], what)
            XCTAssertEqual(keyboardMoves, runs ? [place.marked] : [], what)
            if follows { VoiceOverLanding.shared.voiceOverLanded(on: place.marked) }
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
            XCTAssertEqual(askedAt != nil, runs && !follows, what)
            if let askedAt, let shownAt {
                XCTAssertEqual(changes, [true, false], what)
                XCTAssertGreaterThanOrEqual(shownAt, askedAt + VoiceOverLanding.keyboardDelay, what)
            } else {
                XCTAssertEqual(changes, runs && !follows ? [true] : [], what)
            }
        }
    }

    /// VoiceOver missed the keyboard to Play and is asked after all, which hides the text only then, and ends the wait. The text comes back half a
    /// second after VoiceOver's landing, not half a second after the request, when VoiceOver may still be on its way. Without any landing its own
    /// time brings it back (B303).
    func testATextHiddenAtTheSecondRequestWaitsForTheLanding() {
        for lands in [true, false] {
            let place = placeLedToPlay(), what = "VoiceOver lands: \(lands)"
            defer { place.window.close() }
            var changes: [Bool] = [], requests = 0
            VoiceOverLanding.mover = { _, _ in requests += 1 }
            VoiceOverLanding.shared.moveToMarkedElement(in: place.window, leavesText: true) { changes.append($0) }
            // The keyboard leads, VoiceOver doesn't follow, and the request comes.
            letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay + VoiceOverArrival.macRetryDelay + 0.1)
            XCTAssertEqual(requests, 1, what)
            XCTAssertEqual(changes, [true], what)
            letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay + 0.1)
            XCTAssertEqual(changes, [true], "The text came back half a second after the request, with no landing. " + what)
            if lands {
                VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
                // Still before the text's own time, which is 0.15 seconds further on. A slow Mac that passes it can't fail here.
                letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay + 0.15)
                XCTAssertEqual(changes, [true, false], "The landing didn't bring the text back")
            }
            letTheMainQueueRun(for: VoiceOverLanding.longestHiding)
            XCTAssertEqual(changes, [true, false], what)
        }
    }

    /// The plain text is asked for once, and VoiceOver's way to another control ends with it. Nothing is asked for without VoiceOver, or when a
    /// sheet or another window has come in front meanwhile, nor for a text that isn't there (B243).
    func testATextIsAskedForOnceAndOnlyInFront() {
        let place = Place()
        defer { place.window.close() }
        let area = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
        area.setAccessibilityIdentifier("area")
        place.window.contentView?.addSubview(area)
        for (runs, isFront) in [(false, true), (true, false)] {
            VoiceOverLanding.voiceOverRuns = { runs }
            VoiceOverLanding.isFront = { _ in isFront }
            VoiceOverLanding.shared.move(toElement: "area", in: place.window)
            XCTAssertEqual(moves, [], "VoiceOver runs: \(runs), the window is in front: \(isFront)")
        }
        VoiceOverLanding.isFront = { _ in true }
        VoiceOverLanding.shared.move(toElement: "another area", in: place.window)
        XCTAssertEqual(moves, [], "A text that isn't there")

        VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
        VoiceOverLanding.shared.move(toElement: "area", in: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: area)
        letTheMainQueueRun(for: VoiceOverArrival.patience)
        XCTAssertEqual(moves, [area])
        XCTAssertEqual(keyboardMoves, [], "The keyboard took VoiceOver out of the text again")
    }

    /// A scroll area called "area" in the window of `place`, holding `words`.
    private func addArea(holding words: NSView, to place: Place) -> NSScrollView {
        let area = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
        area.setAccessibilityIdentifier("area")
        area.documentView = words
        place.window.contentView?.addSubview(area)
        return area
    }

    /// A text field in the window of `place`, as SwiftUI makes one within something called "panel": its cell alone has the name, and is what
    /// VoiceOver lands on. Until December 26 only the field was asked for it, and VoiceOver was in no panel for the app (0 of 82 on GitHub's Mac).
    private func addPanelField(to place: Place) throws -> NSCell {
        let field = NSTextField(string: "54.2")
        let cell = try XCTUnwrap(field.cell)
        cell.setAccessibilityIdentifier("panel")
        place.window.contentView?.addSubview(field)
        XCTAssertEqual(field.accessibilityIdentifier(), "", "The field answers for its cell now, so this test shows nothing")
        return cell
    }

    /// A panel closes that the listener had opened from inside a text. VoiceOver is asked back at once, before the field it is on has gone. That is
    /// all if it lands on the words in there. If it goes to the window's toolbar instead, it is asked a second time, having been told its window (B291).
    func testVoiceOverComesBackIntoATextAsItsPanelCloses() throws {
        for follows in [true, false] {
            let place = Place(marksControl: false)
            defer { place.window.close() }
            let words = NSTextField(labelWithString: "The clerk copied the times out by hand.")
            let area = addArea(holding: words, to: place)
            (moves, told) = ([], [])
            // The panel's field, which is about to go.
            try VoiceOverLanding.shared.voiceOverLanded(on: addPanelField(to: place))
            VoiceOverLanding.shared.comeBack(from: "panel", into: "area", in: place.window)
            XCTAssertEqual(moves, [area], "VoiceOver was left to find its own way")

            try VoiceOverLanding.shared.voiceOverLanded(on: follows ? XCTUnwrap(words.cell) : place.other)
            XCTAssertEqual(moves, [area], "VoiceOver was asked again before it could follow")
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay + 0.2)
            XCTAssertEqual(moves, follows ? [area] : [area, area], "VoiceOver follows: \(follows)")
            XCTAssertEqual(told, follows ? [] : [place.window], "VoiceOver follows: \(follows)")
        }
    }

    /// A VoiceOver that the listener takes elsewhere, by a key or by going on from where it landed, isn't asked back a second time. One that had left
    /// the panel before it closed isn't asked at all (B291).
    func testVoiceOverIsNotAskedBackFromWhereTheListenerGoes() throws {
        for way in ["moved on", "a key", "gone before"] {
            let place = Place(marksControl: false)
            defer { place.window.close() }
            let area = addArea(holding: NSTextField(labelWithString: "The clerk copied the times out by hand."), to: place)
            moves = []
            try VoiceOverLanding.shared.voiceOverLanded(on: addPanelField(to: place))
            if way == "gone before" { VoiceOverLanding.shared.voiceOverLanded(on: place.marked) }
            VoiceOverLanding.shared.comeBack(from: "panel", into: "area", in: place.window)
            if way == "a key" { VoiceOverLanding.shared.keyGoesOn(in: place.window) }
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            if way == "moved on" { VoiceOverLanding.shared.voiceOverLanded(on: place.marked) }
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay + 0.2)
            XCTAssertEqual(moves, way == "gone before" ? [] : [area], way)
        }
    }

    /// A panel closes that the listener had opened by its button: VoiceOver is asked back to that button, also before it had come to the field.
    /// A button that has left the window meanwhile is not asked for, nor a VoiceOver that has gone on elsewhere (B291).
    func testVoiceOverComesBackToTheButtonOfAPanel() throws {
        for way in ["from the field", "quicker than VoiceOver", "without its button", "gone before"] {
            let place = Place(marksControl: false)
            defer { place.window.close() }
            moves = []
            let field = try addPanelField(to: place)
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            let button = try XCTUnwrap(VoiceOverLanding.shared.element(in: place.window))
            if way != "quicker than VoiceOver" { VoiceOverLanding.shared.voiceOverLanded(on: field) }
            if way == "without its button" { place.other.removeFromSuperview() }
            if way == "gone before" { VoiceOverLanding.shared.voiceOverLanded(on: place.marked) }
            VoiceOverLanding.shared.comeBack(from: "panel", to: button, in: place.window)
            let asked: [NSView] = way == "from the field" || way == "quicker than VoiceOver" ? [place.other] : []
            XCTAssertEqual(moves, asked, way)

            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay + 0.2)
            XCTAssertEqual(moves, asked, "asked again, though it had come: \(way)")
        }
    }

    /// Words about the place that VoiceOver is brought to wait until it has landed, and are told whether it is there. A key of the listener's, or a
    /// landing elsewhere that VoiceOver stays at, ends the wait. None wait where nothing is under way, or are left once the window has closed (B343).
    func testWordsAboutAPlaceWaitForTheLanding() throws {
        for (way, heard) in [("there", [true]), ("elsewhere", [false]), ("a key", [false]), ("closed", [])] {
            let place = Place(marksControl: false)
            defer { place.window.close() }
            let words = NSTextField(labelWithString: "The clerk copied the times out by hand.")
            _ = addArea(holding: words, to: place)
            try VoiceOverLanding.shared.voiceOverLanded(on: addPanelField(to: place))
            var arrivals: [Bool] = []
            XCTAssertFalse(VoiceOverLanding.shared.whenArrived(in: place.window) { arrivals.append($0) }, "nothing is under way: \(way)")
            VoiceOverLanding.shared.comeBack(from: "panel", into: "area", in: place.window)
            XCTAssertTrue(VoiceOverLanding.shared.whenArrived(in: place.window) { arrivals.append($0) }, way)

            switch way {
            case "there": VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(words.cell))
            case "elsewhere": [place.other, place.marked].forEach { VoiceOverLanding.shared.voiceOverLanded(on: $0) }
            case "a key": VoiceOverLanding.shared.keyGoesOn(in: place.window)
            default: place.window.close()
            }
            XCTAssertEqual(arrivals, [], "in the moment of the landing: \(way)")
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay + 0.2)
            XCTAssertEqual(arrivals, heard, way)
        }
    }

    /// VoiceOver has gone on out of a panel to a text, which can't have the keyboard: the panel has it still, also where its field is typed in and
    /// the window's editor stands in for that. Before VoiceOver has landed in the window, and without VoiceOver, it isn't known to be outside (B354).
    func testTheKeyboardStaysInAPanelThatVoiceOverHasLeft() throws {
        let place = Place(marksControl: false)
        defer { place.window.close() }
        let landing = VoiceOverLanding.shared
        let cell = try addPanelField(to: place), field = try XCTUnwrap(cell.controlView as? NSTextField)
        XCTAssertFalse(landing.isOutside("panel", in: place.window), "VoiceOver has landed nowhere yet")
        landing.voiceOverLanded(on: cell)
        XCTAssertFalse(landing.isOutside("panel", in: place.window))
        landing.voiceOverLanded(on: place.other)
        XCTAssertTrue(landing.isOutside("panel", in: place.window))
        VoiceOverLanding.voiceOverRuns = { false }
        XCTAssertFalse(landing.isOutside("panel", in: place.window), "VoiceOver has been turned off")

        XCTAssertFalse(VoiceOverLanding.keyboardIsInside("panel", in: place.window), "The keyboard is nowhere")
        XCTAssertTrue(place.window.makeFirstResponder(field))
        XCTAssertNotNil(field.currentEditor(), "The field isn't typed in, so this shows nothing")
        XCTAssertTrue(VoiceOverLanding.keyboardIsInside("panel", in: place.window))
        XCTAssertTrue(place.window.makeFirstResponder(place.another))
        XCTAssertFalse(VoiceOverLanding.keyboardIsInside("panel", in: place.window), "The keyboard is on a button outside")
    }

    /// VoiceOver goes from an open panel, whose field has the keyboard, into the book's text. It stayed on the field as long as it could see that, with or
    /// without the keyboard there. So the keyboard leaves the field, the panel is hidden, and then VoiceOver is asked. The panel is there again half a
    /// second after VoiceOver's landing on the words, or once its time is up. Without VoiceOver nothing changes (B355).
    func testAPanelIsHiddenWhileVoiceOverGoesFromItIntoTheText() throws {
        for follows in [true, false] {
            let place = Place(marksControl: false), what = "VoiceOver follows: \(follows)"
            defer { place.window.close() }
            let words = NSTextField(labelWithString: "The clerk copied the times out by hand.")
            let area = addArea(holding: words, to: place)
            let cell = try addPanelField(to: place), field = try XCTUnwrap(cell.controlView as? NSTextField)
            XCTAssertTrue(place.window.makeFirstResponder(field))
            VoiceOverLanding.shared.voiceOverLanded(on: cell)
            steps = []
            VoiceOverLanding.mover = { [weak self] target, _ in
                self?.steps.append(target as? NSView !== area ? "asked elsewhere" : field.currentEditor() == nil ? "asked" : "asked with the keyboard in the field")
            }
            for runs in [false, true] {
                VoiceOverLanding.voiceOverRuns = { runs }
                XCTAssertNotNil(field.currentEditor(), "The field isn't typed in, so this shows nothing: \(what)")
                VoiceOverLanding.shared.move(toElement: "area", in: place.window) { [weak self] in self?.steps.append($0 ? "hidden" : "shown") }
                XCTAssertEqual(steps, runs ? ["hidden", "asked"] : [], "\(what), it runs: \(runs)")
            }
            if follows {
                VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(words.cell))
                XCTAssertEqual(steps, ["hidden", "asked"], "The panel came back as VoiceOver began to speak")
            }
            XCTAssertTrue(eventually { steps.contains("shown") }, "The panel stayed hidden: \(what)")
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
            // Only a VoiceOver that hasn't followed is asked again.
            XCTAssertEqual(steps.filter { $0 == "asked" }.count, follows ? 1 : 2, what)
            XCTAssertEqual(steps.filter { $0 != "asked" }, ["hidden", "shown"], what)
        }
    }

    /// With VoiceOver off nothing waits as Control-Tab leaves the text.
    func testWithoutVoiceOverPlayIsNotWaitedFor() {
        VoiceOverLanding.voiceOverRuns = { false }
        let place = Place()
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
        XCTAssertTrue(VoiceOverLanding.shared.moveToMarkedElement(in: place.window, leavesText: true))
        XCTAssertTrue(place.window.firstResponder === place.marked, "The keyboard waited")
        XCTAssertFalse(VoiceOverLanding.shared.isLeavingText(in: place.window))
    }

    /// The listener takes the keyboard elsewhere before VoiceOver has come into the window, as into Formatted Text or to Go to
    /// Percent's field: Play leaves it there. A shortcut's key alone, such as Space to play, leaves VoiceOver on its way to Play.
    func testPlayLeavesTheKeyboardWhereTheListenerHasTakenIt() {
        for takesKeyboard in [true, false] {
            let place = Place()
            defer { place.window.close() }
            keyboardMoves = []
            VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
            XCTAssertFalse(VoiceOverLanding.shared.keyComes(in: place.window), "The key went to Play")
            if takesKeyboard { XCTAssertTrue(place.window.makeFirstResponder(place.another)) }
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            XCTAssertEqual(keyboardMoves, takesKeyboard ? [] : [place.marked], "The listener took the keyboard: \(takesKeyboard)")
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
            XCTAssertEqual(moves, [], "The listener took the keyboard: \(takesKeyboard)")
        }
    }

    /// A key that is no shortcut's, or a click, before VoiceOver has come into the window: the listener has begun, and the
    /// keyboard stays where it is. The monitor of the shortcuts sees such a key first, and then the app's other one.
    func testPlayDoesNotTakeTheKeyboardFromAListenerWhoHasBegun() {
        let ways: [@MainActor (NSWindow) -> Void] = [
            { VoiceOverLanding.shared.listenerActed(in: $0) },
            {
                _ = VoiceOverLanding.shared.keyComes(in: $0)
                VoiceOverLanding.shared.listenerActed(in: $0)
            },
        ]
        for press in ways {
            let place = Place()
            defer { place.window.close() }
            VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
            press(place.window)
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
            XCTAssertEqual(moves + keyboardMoves, [], "The listener was interrupted")
        }
    }

    /// The landing's own monitor hears clicks and no key. With keys too, it depended on the launch which of the app's two monitors
    /// AppKit called first, and where it was this one, Space as a book opened left VoiceOver at "Where Am I?", 7 of 12. What the
    /// shortcuts' monitor tells of keys is in `SheetKeysTests`.
    func testTheLandingsOwnMonitorHearsNoKeys() {
        XCTAssertEqual(VoiceOverLanding.watchedPresses, [.leftMouseDown, .rightMouseDown, .otherMouseDown])
    }

    /// A key pressed as a book opens is the reader's: Space, J, K and L must not go to Play in place of the shortcut.
    func testAKeyAsABookOpensIsNotGivenToPlay() {
        let place = Place()
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
        XCTAssertFalse(VoiceOverLanding.shared.keyComes(in: place.window), "The key went to Play before VoiceOver came")
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        XCTAssertFalse(VoiceOverLanding.shared.keyComes(in: place.window), "The key went to Play as VoiceOver came")
    }

    /// A restored reader behind the active window, or one without VoiceOver, must neither ask for Play nor take the keyboard.
    func testPlayLeavesABackgroundReaderAndOneWithoutVoiceOverAlone() {
        for isInFront in [true, false] {
            let place = Place()
            defer { place.window.close() }
            VoiceOverLanding.isFront = { _ in isInFront }
            VoiceOverLanding.voiceOverRuns = { !isInFront }
            place.window.makeFirstResponder(place.other)
            VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            letTheMainQueueRun(for: Self.aTurn)
            XCTAssertTrue(place.window.firstResponder === place.other, "In front: \(isInFront)")
            XCTAssertEqual(moves + keyboardMoves, [], "In front: \(isInFront)")
        }
    }

    /// VoiceOver stands on Play already as its arrival begins: a request, or the keyboard, would only have it read again.
    func testPlayUnderVoiceOverIsNotAskedFor() {
        let place = Place()
        defer { place.window.close() }
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
        letTheMainQueueRun(for: Self.aTurn)
        XCTAssertEqual(moves, [])
        XCTAssertEqual(keyboardMoves, [])
    }

    /// A landing in another window says nothing about this one.
    func testALandingInAnotherWindowIsNotThisWindows() {
        let place = Place()
        let elsewhere = Place()
        defer {
            place.window.close()
            elsewhere.window.close()
        }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: elsewhere.other)
        XCTAssertEqual(moves, [], "A landing in another window moved VoiceOver in this one")
    }

    /// The listener pressed a key or the mouse in the window: VoiceOver is theirs.
    func testAPressOfTheListenersEndsTheArrival() {
        let place = Place()
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        VoiceOverLanding.shared.listenerActed(in: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertEqual(moves, [], "VoiceOver was moved after the listener pressed something")
    }

    /// What waits for the arrival, such as the sentence about a deletion, runs once, a moment after it is over: VoiceOver is on
    /// the control, the listener has gone elsewhere or clicked, another arrival or the window's closing has come between, or
    /// VoiceOver hasn't followed (B326).
    func testWhatWaitsForTheArrivalRunsOnceItIsOver() {
        let ends: [(how: String, comes: (Place) -> Void)] = [
            ("VoiceOver lands on the control", { VoiceOverLanding.shared.voiceOverLanded(on: $0.marked) }),
            ("the listener goes elsewhere", { VoiceOverLanding.shared.voiceOverLanded(on: $0.another) }),
            ("a click", { VoiceOverLanding.shared.listenerActed(in: $0.window) }),
            ("another arrival", { VoiceOverLanding.shared.markedElementAppeared(in: $0.window) }),
            ("the window closes", { $0.window.close() }),
            ("VoiceOver doesn't follow", { _ in self.letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay) }),
        ]
        for (how, comes) in ends {
            let place = Place(takesKeyboard: false)
            var count = 0
            VoiceOverLanding.shared.markedElementAppeared(in: place.window, afterArrival: { count += 1 })
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            letTheMainQueueRun(for: Self.aTurn)
            XCTAssertEqual(count, 0, "It didn't wait, " + how)
            comes(place)
            XCTAssertEqual(count, 0, "It came in the moment of the landing, " + how)
            XCTAssertTrue(waitUntil(timeout: 5) { count == 1 }, how)
            place.window.close()
            letTheMainQueueRun(for: Self.aTurn)
            XCTAssertEqual(count, 1, "It ran again, " + how)
        }
    }

    /// Where there is nothing to wait for, it runs at once: without VoiceOver, or with VoiceOver on the control already. Nothing
    /// says the control's name again then, as it is where the listener asked for that control alone (B326).
    func testWhatWaitsForTheArrivalRunsAtOnceWhereVoiceOverIsThere() {
        for isOn in [false, true] {
            VoiceOverLanding.voiceOverRuns = { isOn }
            let place = Place()
            defer { place.window.close() }
            place.marked.setAccessibilityLabel("Marked")
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            VoiceOverLanding.shared.markedElementAppeared(in: place.window)
            let earlier = VoiceOverAnnouncer.recordedAnnouncements.count
            var count = 0
            VoiceOverLanding.shared.markedElementAppeared(in: place.window, afterArrival: { count += 1 })
            XCTAssertEqual(count, 1, "VoiceOver is on: \(isOn)")
            XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, earlier, "The name was said too")
            VoiceOverLanding.shared.markedElementAppeared(in: place.window)
            XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.dropFirst(earlier).map(\.message), isOn ? ["Marked"] : [])
        }
    }

    /// Neither a switched book nor a disappearing downloads section may reclaim the cursor.
    func testDelayedMovesYieldToInputAndToNewArrivals() {
        let place = Place()
        defer { place.window.close() }
        let landing = VoiceOverLanding.shared
        let interrupted = landing.delayedMove(in: place.window)
        landing.listenerActed(in: place.window)
        XCTAssertFalse(interrupted())
        let overtaken = landing.delayedMove(in: place.window)
        landing.voiceOverLanded(on: place.other)
        XCTAssertFalse(overtaken())
        let replaced = landing.delayedMove(in: place.window)
        let latest = landing.delayedMove(in: place.window)
        XCTAssertFalse(replaced())
        XCTAssertTrue(latest())
        XCTAssertFalse(latest())
        let covered = landing.delayedMove(in: place.window)
        landing.sheetBegins(over: place.window)
        XCTAssertFalse(covered())
    }

    /// With VoiceOver off nothing is asked, and a marked control that is a view still takes the keyboard, 0.15 seconds
    /// after it came.
    func testWithoutVoiceOverOnlyTheKeyboardMoves() {
        VoiceOverLanding.voiceOverRuns = { false }
        let place = Place()
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertEqual(moves, [], "VoiceOver was asked though it is off")
        letTheMainQueueRun(for: 0.3)
        XCTAssertTrue(place.window.firstResponder === place.marked, "The marked view did not take the keyboard")
    }

    /// A sheet closes and VoiceOver comes back elsewhere: it is sent once to where it stood when the sheet began.
    func testAfterASheetVoiceOverGoesBackToWhereItStood() {
        let place = Place()
        let sheet = Place().returnsVoiceOver()
        defer {
            place.window.close()
            sheet.window.close()
        }
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        VoiceOverLanding.shared.sheetBegins(over: place.window)
        VoiceOverLanding.shared.noteSheet(sheet.window, over: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.other)
        VoiceOverLanding.shared.sheetEnded(over: place.window)
        XCTAssertEqual(moves, [], "VoiceOver was asked before it had come back to the window")

        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        XCTAssertEqual(moves, [place.other], "VoiceOver came back elsewhere and was not sent to where it stood")
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        XCTAssertEqual(moves, [place.other], "The listener moved away and was sent back")
    }

    /// A sheet that never asked for it closes: VoiceOver is left wherever it comes back, as before B104.
    func testAfterASheetThatDidNotAskNothingIsAsked() {
        let place = Place()
        let sheet = Place()
        defer {
            place.window.close()
            sheet.window.close()
        }
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        VoiceOverLanding.shared.sheetBegins(over: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.other)
        VoiceOverLanding.shared.sheetEnded(over: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        XCTAssertEqual(moves, [], "A sheet that was not named sent VoiceOver somewhere when it closed")
    }

    /// A sheet closes and VoiceOver comes back by itself to where it stood: nothing is asked.
    func testAfterASheetAReturnByItselfAsksNothing() {
        let place = Place()
        let sheet = Place().returnsVoiceOver()
        defer {
            place.window.close()
            sheet.window.close()
        }
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        VoiceOverLanding.shared.sheetBegins(over: place.window)
        VoiceOverLanding.shared.noteSheet(sheet.window, over: place.window)
        VoiceOverLanding.shared.sheetEnded(over: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertEqual(moves, [], "VoiceOver was sent to where it already stood")
    }

    /// The element VoiceOver stood on left the window while the sheet was open: it goes to the window's marked control.
    func testAfterASheetAGoneElementGivesWayToTheMarkedControl() {
        let place = Place()
        let third = NSButton(title: "Third", target: nil, action: nil)
        place.window.contentView?.addSubview(third)
        let sheet = Place().returnsVoiceOver()
        defer {
            place.window.close()
            sheet.window.close()
        }
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        VoiceOverLanding.shared.sheetBegins(over: place.window)
        VoiceOverLanding.shared.noteSheet(sheet.window, over: place.window)
        place.other.removeFromSuperview()
        VoiceOverLanding.shared.sheetEnded(over: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: third)
        XCTAssertEqual(moves, [place.marked], "VoiceOver was not sent to the marked control when its old place had gone")
    }

    /// A window with a web view in it, as a reader has that shows Formatted Text, and the cell of its zoom button. That cell is what AppKit names as
    /// VoiceOver lands in the web page (run 51685744115).
    private func placeWithAPage() throws -> (place: Place, page: WKWebView, zoom: NSCell) {
        let place = Place(hasTitleBarButtons: true), page = WKWebView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        place.window.contentView?.addSubview(page)
        return (place, page, try XCTUnwrap(place.window.standardWindowButton(.zoomButton)?.cell, "The window has no zoom button"))
    }

    /// Headings closes over Formatted Text, in which VoiceOver was: it isn't sent to the zoom button that AppKit named, nor to Play once a second
    /// sheet has followed before VoiceOver landed. The web view has the keyboard, and macOS gives VoiceOver back to it (FU102). If VoiceOver
    /// had gone on to a control, which can leave the keyboard with the web view, it is seen back there, as over any other text.
    func testAfterASheetVoiceOverIsSentToNoZoomButton() throws {
        let (place, page, zoom) = try placeWithAPage()
        defer { place.window.close() }
        for (hasKeyboard, landed, sheets, expected) in [
            (true, zoom, 1, []), (true, zoom, 2, []), (true, place.other, 1, [place.other]), (false, place.other, 1, [place.other]),
        ] as [(Bool, NSObject, Int, [NSView])] {
            (moves, keyboardMoves) = ([], [])
            XCTAssertTrue(place.window.makeFirstResponder(hasKeyboard ? page : nil))
            VoiceOverLanding.shared.voiceOverLanded(on: landed)
            for _ in 0..<sheets {
                VoiceOverLanding.shared.sheetBegins(over: place.window)
                let sheet = makeShortcutSheet(on: place.window)
                VoiceOverLanding.shared.voiceOverReturns(afterSheet: sheet)
                VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(sheet.contentView))
                VoiceOverLanding.shared.sheetEnded(over: place.window)
            }
            VoiceOverLanding.shared.voiceOverLanded(on: place.another)
            XCTAssertEqual(moves + keyboardMoves, expected, "The page has the keyboard: \(hasKeyboard), VoiceOver on \(landed), sheets: \(sheets)")
        }
    }

    /// A landing that names the zoom button is one in the web page that has the keyboard, so nothing that acts on the element in hand, as Space in
    /// a sheet does, reaches that button. Without a page in hand, VoiceOver is on the button.
    func testInAPageVoiceOverIsOnNoButtonOfTheTitleBar() throws {
        let (place, page, zoom) = try placeWithAPage()
        defer { place.window.close() }
        for hasKeyboard in [true, false] {
            XCTAssertTrue(place.window.makeFirstResponder(hasKeyboard ? page : nil))
            VoiceOverLanding.shared.voiceOverLanded(on: zoom)
            let expected: NSView? = hasKeyboard ? page : zoom.controlView
            XCTAssertTrue(VoiceOverLanding.shared.element(in: place.window) === expected, "The page has the keyboard: \(hasKeyboard)")
        }
    }

    /// `placeWithAPage()`, whose page has the keyboard, with VoiceOver on a control beside it: VoiceOver's own keys can leave the keyboard there.
    /// Time stands still from here on, but for what a test adds to `time`.
    private func placeBesideAPage() throws -> (place: Place, page: WKWebView) {
        VoiceOverLanding.shared.start()
        let (place, page, _) = try placeWithAPage()
        time = ProcessInfo.processInfo.systemUptime
        VoiceOverLanding.now = { [weak self] in self?.time ?? 0 }
        XCTAssertTrue(place.window.makeFirstResponder(page))
        VoiceOverLanding.shared.voiceOverLanded(on: place.another)
        XCTAssertTrue(FormattedTextView.voiceOverIsOutside(page), "VoiceOver is on the control")
        return (place, page)
    }

    /// VoiceOver moves into the page by its own keys, or from one paragraph to the next, and AppKit names a control of the same window, or tells
    /// of no landing. The page tells of the focus that VoiceOver took along, before the landing or after it: VoiceOver is in the page. As it goes on
    /// to that same control, no page tells of it, and it is there, so that a press of Skip Forward leaves it there. Back on the same paragraph,
    /// the page tells again (B287).
    func testVoiceOverIsInThePageThatTellsOfTheFocus() throws {
        let (place, page) = try placeBesideAPage()
        defer { place.window.close() }
        for (what, isToldFirst, lands) in [("before the landing", true, true), ("after it", false, true), ("without a landing", true, false)] {
            for _ in 0..<2 {
                if !isToldFirst { VoiceOverLanding.shared.voiceOverLanded(on: place.other) }
                VoiceOverLanding.shared.pageTookFocus(page)
                time += 0.03
                if isToldFirst, lands { VoiceOverLanding.shared.voiceOverLanded(on: place.other) }
                XCTAssertFalse(FormattedTextView.voiceOverIsOutside(page), "The page told of the focus \(what)")
                XCTAssertTrue(VoiceOverLanding.shared.element(in: place.window) === page, "The page told of the focus \(what)")
                // The next move is at least as long after this one as a landing takes to come.
                time += VoiceOverPageLandings.ownMove
            }
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            XCTAssertTrue(FormattedTextView.voiceOverIsOutside(page), "VoiceOver went on to the control, told \(what)")
        }
    }

    /// The listener's keys may be faster than a landing's time: the page tells of one landing, and the next is on the control that AppKit names.
    func testOnlyOneLandingFollowsAMoveOfVoiceOversOwn() throws {
        let (place, page) = try placeBesideAPage()
        defer { place.window.close() }
        VoiceOverLanding.shared.pageTookFocus(page)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertFalse(FormattedTextView.voiceOverIsOutside(page))
        time += 0.05
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertTrue(FormattedTextView.voiceOverIsOutside(page), "A press of Skip Forward would take VoiceOver into the page")
    }

    /// VoiceOver's own keys take it out of the page to a control, and the keyboard along, and back into the paragraph that it left. The page tells
    /// of no focus then, and AppKit of no landing or of one on that control. But WebKit gives the page the keyboard, so VoiceOver is in the page,
    /// and the next landing is where AppKit says (B287).
    func testVoiceOverIsInThePageThatGetsTheKeyboardBack() throws {
        for lands in [false, true] {
            let (place, _) = try placeBesideAPage(), page = FormattedTextWebView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
            defer { place.window.close() }
            place.window.contentView?.addSubview(page)
            XCTAssertTrue(place.window.makeFirstResponder(place.another))
            XCTAssertTrue(FormattedTextView.voiceOverIsOutside(page), "VoiceOver is on the control")
            XCTAssertTrue(place.window.makeFirstResponder(page))
            if lands { VoiceOverLanding.shared.voiceOverLanded(on: place.another) }
            XCTAssertFalse(FormattedTextView.voiceOverIsOutside(page), "A skip would leave VoiceOver behind, landing: \(lands)")
            time += VoiceOverPageLandings.ownMove + 0.01
            VoiceOverLanding.shared.voiceOverLanded(on: place.another)
            XCTAssertTrue(FormattedTextView.voiceOverIsOutside(page), "A skip would pull VoiceOver off the control, landing: \(lands)")
        }
    }

    /// AppKit tells VoiceOver of the keyboard before WebKit has told the page, and the page's web process answers VoiceOver's question where the
    /// focus is only once it knows: asked earlier, VoiceOver stayed on the page as a whole. So a page that the app hands the keyboard names the
    /// keyboard's old place until it says that it has the keyboard, and then tells VoiceOver itself, once (B290).
    func testAPageNamesTheKeyboardsOldPlaceUntilItHasTheKeyboard() throws {
        let (place, _) = try placeBesideAPage(), page = FormattedTextWebView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        defer { place.window.close() }
        place.window.contentView?.addSubview(page)
        let savedKeyboardTeller = VoiceOverLanding.keyboardTeller
        defer { VoiceOverLanding.keyboardTeller = savedKeyboardTeller }
        var toldOfKeyboard: [NSObject] = []
        VoiceOverLanding.keyboardTeller = { toldOfKeyboard.append($0) }
        /// Hands `page` the keyboard from the control that has it, which the window names as its focused element until then.
        func handOver() {
            XCTAssertTrue(place.window.makeFirstResponder(place.another))
            place.window.focused = place.another
            page.takeKeyboard()
            place.window.focused = nil
        }
        /// Whether `page` still answers with the control.
        func namesOldPlace() -> Bool { page.accessibilityFocusedUIElement as? NSObject === place.another }

        handOver()
        XCTAssertTrue(place.window.firstResponder === page)
        XCTAssertTrue(namesOldPlace(), "VoiceOver's question went to a page that doesn't know of the keyboard yet")
        // A second command before the page has told changes nothing: VoiceOver is still to be told.
        page.takeKeyboard()
        XCTAssertTrue(namesOldPlace(), "A second command sent VoiceOver's question to the page too early")
        XCTAssertEqual(toldOfKeyboard, [])
        page.pageHasKeyboard()
        XCTAssertFalse(namesOldPlace(), "The page has the keyboard, and the control is still named")
        XCTAssertEqual(toldOfKeyboard, [page], "VoiceOver wasn't told of the keyboard once the page could answer")

        // The page tells the same as its window comes back to the front, and a page that has the keyboard is handed it again.
        page.pageHasKeyboard()
        page.takeKeyboard()
        XCTAssertFalse(namesOldPlace(), "The page knew of the keyboard, and the control is named")
        page.pageHasKeyboard()
        XCTAssertEqual(toldOfKeyboard, [page])

        // The listener goes on before the page has told: whoever has the keyboard answers, and VoiceOver is told nothing of the page.
        handOver()
        XCTAssertTrue(place.window.makeFirstResponder(place.other))
        XCTAssertFalse(namesOldPlace())
        page.pageHasKeyboard()
        XCTAssertEqual(toldOfKeyboard, [page])

        // In a window behind another nobody asks, and its page isn't told of the keyboard until the window comes to the front.
        VoiceOverLanding.isFront = { _ in false }
        handOver()
        VoiceOverLanding.isFront = { _ in true }
        XCTAssertTrue(place.window.firstResponder === page)
        XCTAssertFalse(namesOldPlace(), "A page behind another window waits for a word that doesn't come")

        // A page that never tells: the wait runs out, and VoiceOver's question goes through.
        let ranOut = expectation(description: "The wait for the page's word ran out")
        // A second telling fails the count below, and must not abort the host.
        ranOut.assertForOverFulfill = false
        VoiceOverLanding.keyboardTeller = {
            toldOfKeyboard.append($0)
            ranOut.fulfill()
        }
        handOver()
        XCTAssertTrue(namesOldPlace())
        wait(for: [ranOut], timeout: 10)
        VoiceOverLanding.keyboardTeller = { toldOfKeyboard.append($0) }
        XCTAssertFalse(namesOldPlace(), "The page never told, and the control is named for good")
        XCTAssertEqual(toldOfKeyboard, [page, page])
    }

    /// A skip, a heading or Go to Page brings VoiceOver to its paragraph: it counts as in the page at once, since AppKit may tell of no landing, and
    /// after one to three that name a control. The page's own word of the focus gives the landing its full time once more. The landing after these is
    /// where AppKit says (B287).
    func testVoiceOverIsInThePageThatTheAppBroughtItInto() throws {
        let (place, page) = try placeBesideAPage()
        defer { place.window.close() }
        for (pageTells, landings) in [(false, 0), (false, 1), (false, 3), (true, 1), (true, 3)] {
            let what = "The page tells: \(pageTells), landings: \(landings)"
            VoiceOverLanding.shared.voiceOverComes(into: page)
            if pageTells {
                time += VoiceOverPageLandings.patience - 0.01
                VoiceOverLanding.shared.pageTookFocus(page)
            }
            time += 0.2
            for control in [place.other, place.another, place.other].prefix(landings) {
                VoiceOverLanding.shared.voiceOverLanded(on: control)
                time += 0.06
            }
            XCTAssertFalse(FormattedTextView.voiceOverIsOutside(page), what)
            time += landings == 0 ? VoiceOverPageLandings.patience : VoiceOverPageLandings.echo
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            XCTAssertTrue(FormattedTextView.voiceOverIsOutside(page), "VoiceOver went on to a control. " + what)
        }
    }

    /// The window comes back to the front, as after a sheet or another app, and VoiceOver to where it was, which AppKit names as wrongly. If it was in
    /// the page, it is there again. If it was on a control, with the keyboard in the page, WebKit's word that the page has the focus again is no
    /// move of VoiceOver's. While another window is in front, no page's focus is.
    func testVoiceOverIsBackWhereItWasAsTheWindowComesToTheFront() throws {
        for wasInPage in [true, false] {
            let (place, page) = try placeBesideAPage()
            defer { place.window.close() }
            if wasInPage {
                VoiceOverLanding.shared.voiceOverComes(into: page)
                time += VoiceOverPageLandings.patience + 0.1
            }
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: place.window)
            VoiceOverLanding.isFront = { _ in false }
            VoiceOverLanding.shared.pageTookFocus(page)
            VoiceOverLanding.isFront = { _ in true }
            XCTAssertEqual(FormattedTextView.voiceOverIsOutside(page), !wasInPage, "Behind another window")
            // As a sheet begins, VoiceOver can land on the window itself.
            if wasInPage { VoiceOverLanding.shared.voiceOverLanded(on: place.window) }
            time += 60
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: place.window)
            VoiceOverLanding.shared.pageTookFocus(page)
            time += 0.25
            VoiceOverLanding.shared.voiceOverLanded(on: place.another)
            XCTAssertEqual(FormattedTextView.voiceOverIsOutside(page), !wasInPage, "VoiceOver was in the page: \(wasInPage)")
            // From then on the page's word counts again.
            time += VoiceOverPageLandings.patience
            VoiceOverLanding.shared.pageTookFocus(page)
            XCTAssertFalse(FormattedTextView.voiceOverIsOutside(page), "VoiceOver was in the page: \(wasInPage)")
            // The next time the window goes from the front VoiceOver is on a control, and it is back there.
            time += VoiceOverPageLandings.patience
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: place.window)
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: place.window)
            VoiceOverLanding.shared.voiceOverLanded(on: place.another)
            XCTAssertTrue(FormattedTextView.voiceOverIsOutside(page), "VoiceOver was in the page the time before: \(wasInPage)")
        }
    }

    /// VoiceOver has just come into the page as another window comes to the front, or the page's window closes. Its landing in that other window is
    /// where AppKit says, and not in the page.
    func testALandingInAnotherWindowIsNotInThePage() throws {
        let (place, page) = try placeBesideAPage()
        let elsewhere = Place()
        defer { elsewhere.window.close() }
        for (what, leaves) in [
            ("lost the keys", { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: place.window) }),
            ("closed", { place.window.close() }),
        ] as [(String, () -> Void)] {
            VoiceOverLanding.shared.voiceOverComes(into: page)
            leaves()
            VoiceOverLanding.shared.voiceOverLanded(on: elsewhere.other)
            XCTAssertTrue(VoiceOverLanding.shared.element(in: elsewhere.window) === elsewhere.other, "The page's window \(what)")
        }
    }

    /// Control-Tab leads from the page to Play. Half a second before the keyboard is there, VoiceOver lands in the page once or twice more, and
    /// AppKit may name any control, Play itself among them. None of these landings ends the way, and the one on Play afterwards does.
    func testLandingsInThePageDoNotEndTheWayToPlay() throws {
        let (place, page) = try placeBesideAPage()
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
        for named in [[place.marked], [place.other, place.another]] {
            keyboardMoves = []
            XCTAssertTrue(place.window.makeFirstResponder(page))
            ReaderControlsFocus.place(in: place.window)
            XCTAssertTrue(FormattedTextView.webView(holding: place.window.firstResponder) == nil, "The page kept the keyboard")
            for control in named {
                time += 0.06
                VoiceOverLanding.shared.voiceOverLanded(on: control)
            }
            letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
            XCTAssertEqual(keyboardMoves, [place.marked], "The keyboard did not go to Play after landings on \(named.map(\.title))")
            VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            XCTAssertTrue(VoiceOverLanding.shared.element(in: place.window) === place.marked, "VoiceOver is on Play")
        }
        XCTAssertEqual(moves, [], "VoiceOver was asked though it had followed the keyboard")

        // A control that can't have the keyboard is asked for, and VoiceOver's landing there is no longer one in the page.
        place.marked.refusesFirstResponder = true
        VoiceOverLanding.shared.voiceOverComes(into: page)
        VoiceOverLanding.shared.moveToMarkedElement(in: place.window)
        XCTAssertEqual(moves, [place.marked])
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        XCTAssertTrue(VoiceOverLanding.shared.element(in: place.window) === place.marked, "VoiceOver followed the request")
    }

    /// SwiftUI puts a text field's identifier on the field's cell alone, which is also what VoiceOver lands on. Until
    /// December 20 only the field was asked for it, so VoiceOver was never sent to the field of a sheet such as Search
    /// in Book.
    func testAFieldMarkedOnItsCellIsFoundAndLedTo() throws {
        for landsOnTheField in [false, true] {
            let place = Place(marksControl: false)
            defer { place.window.close() }
            let field = NSTextField(string: "quorum")
            let cell = try XCTUnwrap(field.cell)
            cell.setAccessibilityIdentifier(voiceOverFocusID)
            place.window.contentView?.addSubview(field)
            XCTAssertEqual(field.accessibilityIdentifier(), "", "The field answers for its cell now, so this test shows nothing")

            VoiceOverLanding.shared.markedElementAppeared(in: place.window)
            if landsOnTheField { VoiceOverLanding.shared.voiceOverLanded(on: cell) }
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
            XCTAssertEqual(keyboardMoves, landsOnTheField ? [] : [field], "The landing on the field: \(landsOnTheField)")
            keyboardMoves = []
        }
    }

    /// A field that has the keyboard keeps it when it is given the keyboard again, since taking it again would select
    /// what was typed. A key pressed as the sheet opens gives the field the keyboard (`listenerActed(in:)`).
    func testAFieldThatHasTheKeyboardKeepsIt() throws {
        let place = Place(marksControl: false)
        defer { place.window.close() }
        let field = NSTextField(string: "quorum")
        try XCTUnwrap(field.cell).setAccessibilityIdentifier(voiceOverFocusID)
        place.window.contentView?.addSubview(field)
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        VoiceOverLanding.shared.listenerActed(in: place.window)
        let editor = try XCTUnwrap(field.currentEditor(), "The field did not take the keyboard")
        let caret = NSRange(location: 2, length: 0)
        editor.selectedRange = caret
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        VoiceOverLanding.shared.listenerActed(in: place.window)
        XCTAssertEqual(field.currentEditor()?.selectedRange, caret, "The field took the keyboard again, and selected its text")
    }

    /// A control that takes the keyboard is led to by it, and never asked for: where the keyboard came half a second after a request,
    /// VoiceOver began the control's name again (B240). It waits until VoiceOver has come into the window, since VoiceOver drops what it
    /// was about to say when the keyboard moves while it is still arriving (B104's focus bench, December 20).
    func testTheKeyboardBringsVoiceOverToAControlThatTakesIt() {
        let place = Place()
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, takesKeyboard: {})
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay - 0.2)
        XCTAssertEqual(keyboardMoves, [], "The keyboard moved while VoiceOver was still coming in")
        letTheMainQueueRun(for: 0.25)
        XCTAssertEqual(keyboardMoves, [place.marked], "The keyboard did not bring VoiceOver")
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(moves, [], "VoiceOver was asked as well")
        XCTAssertEqual(keyboardMoves, [place.marked], "The keyboard was moved again")
    }

    /// VoiceOver has come to the control by itself: the keyboard comes when it has begun to speak.
    func testTheKeyboardWaitsUntilVoiceOverIsOnTheControl() {
        let place = Place()
        defer { place.window.close() }
        var taken = 0
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, takesKeyboard: { taken += 1 })
        letTheMainQueueRun(for: 0.3)
        XCTAssertEqual(taken, 0, "The keyboard moved while VoiceOver was on its way")
        VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
        XCTAssertEqual(taken, 0, "The keyboard moved in the same moment as VoiceOver")
        letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
        XCTAssertEqual(taken, 1, "The keyboard did not follow VoiceOver to the control")
        XCTAssertEqual(moves + keyboardMoves, [], "VoiceOver was brought to where it was")
    }

    /// A key pressed before VoiceOver has come gives a marked field the keyboard first, so that what is typed goes into it.
    func testAKeyBeforeVoiceOverArrivesGivesTheFieldTheKeyboardAtOnce() throws {
        let place = Place(marksControl: false)
        defer { place.window.close() }
        let field = NSTextField(string: "")
        try XCTUnwrap(field.cell).setAccessibilityIdentifier(voiceOverFocusID)
        place.window.contentView?.addSubview(field)
        var taken = 0
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, takesKeyboard: { taken += 1 })
        XCTAssertNil(field.currentEditor(), "The field took the keyboard before VoiceOver came")

        VoiceOverLanding.shared.listenerActed(in: place.window)
        XCTAssertNotNil(field.currentEditor(), "The key went elsewhere than the field")
        XCTAssertEqual(taken, 1)
        letTheMainQueueRun(for: 0.3)
        XCTAssertEqual(taken, 1, "The keyboard was given twice")
    }

    /// A listener who moves VoiceOver on keeps it and the keyboard where they are, before the keyboard has led and just after it: any later
    /// move of the keyboard would take VoiceOver back.
    func testAListenerWhoMovesOnIsNotTakenBackByTheKeyboard() {
        for hasLed in [false, true] {
            let place = Place()
            defer { place.window.close() }
            var taken = 0
            keyboardMoves = []
            VoiceOverLanding.shared.markedElementAppeared(in: place.window, takesKeyboard: { taken += 1 })
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            if hasLed {
                letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
                VoiceOverLanding.shared.voiceOverLanded(on: place.marked)
            }
            VoiceOverLanding.shared.voiceOverLanded(on: place.another)
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
            XCTAssertEqual(taken, 0, "The keyboard took the listener back; it had led: \(hasLed)")
            XCTAssertEqual(moves + keyboardMoves, hasLed ? [place.marked] : [], "The listener moved on and was sent back; the keyboard had led: \(hasLed)")
        }
    }

    /// With VoiceOver off the keyboard comes as it always did, 0.15 seconds after the control.
    func testWithoutVoiceOverTheKeyboardComesAsBefore() {
        VoiceOverLanding.voiceOverRuns = { false }
        let place = Place()
        defer { place.window.close() }
        var taken = 0
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, takesKeyboard: { taken += 1 })
        XCTAssertEqual(taken, 0)
        letTheMainQueueRun(for: 0.3)
        XCTAssertEqual(taken, 1, "Without VoiceOver the keyboard never came")
        XCTAssertEqual(moves, [])
    }

    /// Opened from another control than Play, a sheet has VoiceOver come over the book's window beneath it. VoiceOver then follows
    /// no request, but the keyboard (B240). Moved at once, it brought VoiceOver to the control without a word, so it waits until
    /// VoiceOver has arrived, and nothing is asked.
    func testInASheetEnteredFromBeneathTheKeyboardComesLaterAndAlone() {
        let (sheet, beneath) = sheetEnteredFromBeneath()
        defer {
            sheet.window.close()
            beneath.close()
        }
        // VoiceOver sets the keyboard to a control it lands on, which is no sign of the listener in a sheet.
        XCTAssertTrue(sheet.window.makeFirstResponder(sheet.other))
        letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay - 0.2)
        XCTAssertEqual(keyboardMoves, [], "The keyboard moved while VoiceOver was still coming in")
        letTheMainQueueRun(for: 0.25)
        XCTAssertEqual(keyboardMoves, [sheet.marked], "The keyboard did not bring VoiceOver")

        // VoiceOver can land on one control several times as it comes to it, and the listener can come back to it.
        for _ in 0..<3 { VoiceOverLanding.shared.voiceOverLanded(on: sheet.marked) }
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.another)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.marked)
        letTheMainQueueRun(for: Self.aTurn)
        XCTAssertEqual(moves, [], "VoiceOver was asked for a control that it says by itself")
        XCTAssertEqual(keyboardMoves, [sheet.marked], "The keyboard was moved again")
        XCTAssertEqual(misses, [], "The debug log was told of a miss that wasn't one")
    }

    /// The control comes into such a sheet a moment after VoiceOver: the keyboard waits all the same.
    func testAControlThatComesAfterVoiceOverFromBeneathWaitsToo() {
        let sheet = Place(marksControl: false), beneath = WindowBeneath(sheet: sheet.window)
        defer {
            sheet.window.close()
            beneath.close()
        }
        VoiceOverLanding.shared.voiceOverLanded(on: beneath.skip)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.other)
        sheet.mark()
        VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
        letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay - 0.2)
        XCTAssertEqual(keyboardMoves, [], "The keyboard moved while VoiceOver was still coming in")
        letTheMainQueueRun(for: 0.25)
        XCTAssertEqual(keyboardMoves, [sheet.marked], "The keyboard did not bring VoiceOver")
    }

    /// The listener goes on before the keyboard has moved: by VoiceOver to another control, by a key, or out of the sheet. The
    /// keyboard stays, or it would take VoiceOver back.
    func testAListenerWhoMovesOnInASheetEnteredFromBeneathIsNotTakenBack() {
        let ways: [(String, @MainActor (Place) -> Void)] = [
            ("another control", { VoiceOverLanding.shared.voiceOverLanded(on: $0.another) }),
            ("a key", { VoiceOverLanding.shared.listenerActed(in: $0.window) }),
            ("another window", { _ in VoiceOverLanding.isFront = { _ in false } }),
            ("closed", { $0.window.close() }),
        ]
        for (name, moveOn) in ways {
            VoiceOverLanding.isFront = { _ in true }
            let (sheet, beneath) = sheetEnteredFromBeneath()
            defer {
                sheet.window.close()
                beneath.close()
            }
            moveOn(sheet)
            letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
            letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
            XCTAssertEqual(moves + keyboardMoves, [], name)
        }
    }

    /// Space, on the button that VoiceOver came to first, is a shortcut's key: the monitor of the shortcuts keeps it from the
    /// app's other monitor. It too ends the wait, or the keyboard would take VoiceOver from the button in hand. The control is
    /// an element that is no view, as SwiftUI's are, so nothing else gives it the keyboard.
    func testAShortcutsKeyEndsTheKeyboardsWaitInASheetEnteredFromBeneath() {
        for isPressed in [true, false] {
            let sheet = Place(marksControl: false), beneath = WindowBeneath(sheet: sheet.window)
            defer {
                sheet.window.close()
                beneath.close()
            }
            let control = DrawnControl()
            control.setAccessibilityParent(sheet.window.contentView)
            sheet.window.contentView?.setAccessibilityChildren([control])
            var led = 0
            VoiceOverLanding.keyboardMover = { target, _ in if target as AnyObject === control { led += 1 } }
            VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
            VoiceOverLanding.shared.voiceOverLanded(on: beneath.skip)
            VoiceOverLanding.shared.voiceOverLanded(on: sheet.other)
            letTheMainQueueRun(for: 0.2)
            if isPressed {
                XCTAssertFalse(VoiceOverLanding.shared.keyComes(in: sheet.window), "The key went to a control that waits for none")
            }
            letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
            XCTAssertEqual(led, isPressed ? 0 : 1, "A key was pressed: \(isPressed)")
        }
    }

    /// A letter typed while the keyboard still waits goes into the sheet's field, which keeps the keyboard: moved to it again, it
    /// would select what was typed.
    func testALetterTypedInASheetEnteredFromBeneathGoesIntoItsField() throws {
        let sheet = Place(marksControl: false), beneath = WindowBeneath(sheet: sheet.window)
        defer {
            sheet.window.close()
            beneath.close()
        }
        let field = NSTextField(string: "")
        try XCTUnwrap(field.cell).setAccessibilityIdentifier(voiceOverFocusID)
        sheet.window.contentView?.addSubview(field)
        VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
        VoiceOverLanding.shared.voiceOverLanded(on: beneath.skip)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.other)
        letTheMainQueueRun(for: 0.2)

        XCTAssertTrue(VoiceOverLanding.shared.keyComes(in: sheet.window), "The letter went to a shortcut")
        let editor = try XCTUnwrap(field.currentEditor(), "The letter did not go into the field")
        editor.string = "q"
        editor.selectedRange = NSRange(location: 1, length: 0)
        letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(moves + keyboardMoves, [], "The listener was interrupted")
        XCTAssertEqual(editor.selectedRange, NSRange(location: 1, length: 0), "The next letter would replace the first")
    }

    /// The control is asked for once more while the keyboard still waits, as by a second Current Heading or by a command that
    /// moves to it: the keyboard moves once.
    func testTwoArrivalsInASheetEnteredFromBeneathMoveTheKeyboardOnce() {
        let ways: [@MainActor (NSWindow) -> Void] = [
            { VoiceOverLanding.shared.markedElementAppeared(in: $0) },
            { VoiceOverLanding.shared.moveToMarkedElement(in: $0) },
        ]
        for (index, askAgain) in ways.enumerated() {
            let (sheet, beneath) = sheetEnteredFromBeneath()
            defer {
                sheet.window.close()
                beneath.close()
            }
            letTheMainQueueRun(for: 0.2)
            askAgain(sheet.window)
            letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
            XCTAssertEqual(keyboardMoves, [sheet.marked], "Way \(index)")
        }
    }

    /// With VoiceOver off since, a command that moves to the control gives a view the keyboard at once, as anywhere else.
    func testWithoutVoiceOverACommandGivesTheKeyboardAtOnce() {
        let (sheet, beneath) = sheetEnteredFromBeneath()
        defer {
            sheet.window.close()
            beneath.close()
        }
        VoiceOverLanding.voiceOverRuns = { false }
        let field = NSTextField(string: "quorum")
        sheet.marked.removeFromSuperview()
        sheet.window.contentView?.addSubview(field)
        field.setAccessibilityIdentifier(voiceOverFocusID)
        XCTAssertTrue(VoiceOverLanding.shared.moveToMarkedElement(in: sheet.window))
        XCTAssertNotNil(field.currentEditor(), "The field did not get the keyboard")
    }

    /// A VoiceOver that doesn't follow the keyboard, as with its cursor tracking off, is told its window and asked, once.
    func testAVoiceOverThatDoesNotFollowTheKeyboardIntoASheetIsAsked() {
        // A sample 0.3 seconds before the retry would miss an early request
        // in that interval. Measure from the actual keyboard move instead.
        let giveKeyboard = VoiceOverLanding.keyboardMover
        let ask = VoiceOverLanding.mover
        var enteredAt: DispatchTime?
        var ledAt: DispatchTime?
        VoiceOverLanding.keyboardMover = { target, window in
            ledAt = .now()
            giveKeyboard(target, window)
        }
        VoiceOverLanding.mover = { target, window in
            if let ledAt {
                XCTAssertGreaterThanOrEqual(DispatchTime.now(), ledAt + VoiceOverArrival.macRetryDelay,
                                            "VoiceOver was asked while it could still be following the keyboard")
            } else {
                XCTFail("VoiceOver was asked before the keyboard moved")
            }
            ask(target, window)
        }
        let (sheet, beneath) = sheetEnteredFromBeneath { enteredAt = .now() }
        defer {
            sheet.window.close()
            beneath.close()
        }
        // The keyboard waits first, and VoiceOver has as long to follow it as it has to follow a request.
        letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
        XCTAssertEqual(keyboardMoves, [sheet.marked])
        if let enteredAt, let ledAt {
            XCTAssertGreaterThanOrEqual(ledAt, enteredAt + 0.5, "The keyboard moved too soon")
        } else {
            XCTFail("A sheet entry or keyboard move went unobserved")
        }
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay + 0.05)
        XCTAssertEqual(moves, [sheet.marked], "A VoiceOver that does not follow the keyboard was never asked")
        XCTAssertEqual(told, [sheet.window])
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.marked)
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(moves, [sheet.marked], "VoiceOver was asked again")
    }

    /// Current Heading, or the row after a Delete, later in a sheet: VoiceOver is in it already, so the keyboard brings it at once. It does so
    /// for a control that takes the keyboard, and for any in a sheet that VoiceOver entered from beneath, where it follows no request (34 of 34
    /// in B240's focus bench). Any other is asked for. The control is an element that is no view, as SwiftUI's are, and can have the keyboard.
    func testALaterRequestLeadsByTheKeyboardAtOnce() {
        for (isFromBeneath, takesKeyboard) in [(true, false), (true, true), (false, true), (false, false)] {
            let sheet = Place(marksControl: false), beneath = WindowBeneath(sheet: sheet.window)
            defer {
                sheet.window.close()
                beneath.close()
            }
            let control = DrawnControl()
            control.setAccessibilityParent(sheet.window.contentView)
            sheet.window.contentView?.setAccessibilityChildren([control])
            var led = 0, asked = 0
            let takes: @MainActor () -> Void = {}
            VoiceOverLanding.keyboardMover = { _, _ in led += 1 }
            VoiceOverLanding.mover = { _, _ in asked += 1 }
            // As the sheet opens, nothing takes the keyboard, as in Headings.
            VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
            if isFromBeneath { VoiceOverLanding.shared.voiceOverLanded(on: beneath.skip) }
            VoiceOverLanding.shared.voiceOverLanded(on: control)
            VoiceOverLanding.shared.voiceOverLanded(on: sheet.another)
            VoiceOverLanding.shared.markedElementAppeared(in: sheet.window, takesKeyboard: takesKeyboard ? takes : nil)
            let isLed = isFromBeneath || takesKeyboard
            XCTAssertEqual([led, asked], isLed ? [1, 0] : [0, 1], "From beneath: \(isFromBeneath), takes the keyboard: \(takesKeyboard)")
        }
    }

    /// The control has the keyboard already, as when the listener has gone on from it to a text. VoiceOver is told only of a
    /// keyboard that moves, so the window takes it for a turn. A field that is typed in keeps it, or its text would be selected.
    func testAControlThatHasTheKeyboardGetsItAnew() throws {
        let (sheet, beneath) = sheetEnteredFromBeneath()
        defer {
            sheet.window.close()
            beneath.close()
        }
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.marked)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.another)
        sheet.marked.hasKeyboard = true
        XCTAssertTrue(sheet.window.makeFirstResponder(sheet.marked))
        VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
        XCTAssertTrue(sheet.window.firstResponder === sheet.window, "The control kept the keyboard, and VoiceOver heard nothing")
        XCTAssertEqual(keyboardMoves, [], "The keyboard came back in the same turn")
        letTheMainQueueRun(for: Self.aTurn)
        XCTAssertEqual(keyboardMoves, [sheet.marked], "The control did not get the keyboard back")

        // The sheet closes, or another comes over it, in that turn.
        VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
        VoiceOverLanding.isFront = { _ in false }
        letTheMainQueueRun(for: Self.aTurn)
        XCTAssertEqual(keyboardMoves, [sheet.marked], "The keyboard moved in a window that isn't in front")
        VoiceOverLanding.isFront = { _ in true }

        let field = TypedField(string: "quorum")
        sheet.marked.removeFromSuperview()
        sheet.window.contentView?.addSubview(field)
        field.setAccessibilityIdentifier(voiceOverFocusID)
        XCTAssertTrue(sheet.window.makeFirstResponder(field))
        XCTAssertNotNil(field.currentEditor(), "The field isn't typed in, so this shows nothing")
        moves = []
        keyboardMoves = []
        VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
        letTheMainQueueRun(for: Self.aTurn)
        XCTAssertNotNil(field.currentEditor(), "The field lost the keyboard")
        XCTAssertEqual(moves, [field], "VoiceOver was not asked, though a keyboard that stays tells it nothing")
        XCTAssertEqual(keyboardMoves, [], "The field was given the keyboard that it has")
    }

    /// A slider that AppKit gives the keyboard as its sheet opens, such as an audiobook's speed in Book Settings, doesn't say that it has it,
    /// since VoiceOver knows it by its cell. The window takes the keyboard for a turn there too, or VoiceOver would hear of nothing (FR112).
    func testASliderThatOpensWithTheKeyboardGetsItAnew() {
        let place = Place(marksControl: false)
        defer { place.window.close() }
        let slider = NSSlider(value: 1, minValue: 0.5, maxValue: 3, target: nil, action: nil)
        slider.setAccessibilityIdentifier(voiceOverFocusID)
        place.window.contentView?.addSubview(slider)
        XCTAssertTrue(place.window.makeFirstResponder(slider))
        XCTAssertFalse(slider.isAccessibilityFocused(), "The slider says now that it has the keyboard, so this shows nothing")
        var hadBeenTaken: [Bool] = []
        VoiceOverLanding.keyboardMover = { target, window in
            if target as AnyObject === slider { hadBeenTaken.append(window.firstResponder === window) }
        }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay + Self.aTurn)
        XCTAssertEqual(hadBeenTaken, [true], "The slider kept the keyboard, and VoiceOver heard nothing")
        XCTAssertEqual(moves, [], "VoiceOver was asked before it could follow the keyboard")
    }

    /// A key pressed in the turn in which the window has the keyboard, as Down Arrow right behind C in Headings: the control gets the
    /// keyboard before the key does, and is not given it again after the key has moved it on.
    func testAKeyInTheTurnWithoutTheKeyboardIsNotUndone() {
        for isPressed in [false, true] {
            let place = Place()
            defer { place.window.close() }
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
            place.marked.hasKeyboard = true
            XCTAssertTrue(place.window.makeFirstResponder(place.marked))
            keyboardMoves = []
            VoiceOverLanding.shared.markedElementAppeared(in: place.window, takesKeyboard: { [window = place.window, marked = place.marked] in
                window.makeFirstResponder(marked)
            })
            XCTAssertTrue(place.window.firstResponder === place.window, "The window did not take the keyboard")
            if isPressed {
                XCTAssertTrue(VoiceOverLanding.shared.keyComes(in: place.window), "The key went to a shortcut")
                XCTAssertTrue(place.window.firstResponder === place.marked, "The key came before the keyboard")
                // What the key does.
                XCTAssertTrue(place.window.makeFirstResponder(place.another))
            }
            letTheMainQueueRun(for: Self.aTurn)
            XCTAssertEqual(keyboardMoves, isPressed ? [] : [place.marked], "A key was pressed: \(isPressed)")
        }
    }

    /// Such a key where nothing gives the control the keyboard first, as in a sheet entered from beneath: the control gets it back.
    func testAControlGetsTheKeyboardBackAfterAKeyInThatTurn() {
        let sheet = Place(marksControl: false), beneath = WindowBeneath(sheet: sheet.window)
        defer {
            sheet.window.close()
            beneath.close()
        }
        let control = DrawnControl()
        control.setAccessibilityParent(sheet.window.contentView)
        control.setAccessibilityFocused(true)
        sheet.window.contentView?.setAccessibilityChildren([control])
        var led = 0
        VoiceOverLanding.keyboardMover = { _, _ in led += 1 }
        VoiceOverLanding.shared.voiceOverLanded(on: beneath.skip)
        VoiceOverLanding.shared.voiceOverLanded(on: control)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.other)
        VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
        XCTAssertEqual(led, 0, "The window did not take the keyboard first")
        XCTAssertFalse(VoiceOverLanding.shared.keyComes(in: sheet.window))
        letTheMainQueueRun(for: Self.aTurn)
        XCTAssertEqual(led, 1, "The control lost the keyboard")
    }

    /// The app has given the sheet's control the keyboard, and VoiceOver doesn't follow, as with its cursor tracking off. The
    /// window names the control as its focused element now, which must not pass for VoiceOver's landing: the second request
    /// comes, and the debug log is told.
    func testTheKeyboardTheAppMovedDoesNotPassForVoiceOver() {
        let sheet = Place(), beneath = WindowBeneath(sheet: sheet.window)
        defer {
            sheet.window.close()
            beneath.close()
        }
        VoiceOverLanding.keyboardMover = { target, window in (window as? FocusNamingWindow)?.focused = target }
        VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
        VoiceOverLanding.shared.voiceOverLanded(on: beneath.skip)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.other)
        letTheMainQueueRun(for: VoiceOverLanding.keyboardDelay)
        XCTAssertTrue(sheet.window.focused as? NSView === sheet.marked, "The keyboard did not move")
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(moves, [sheet.marked], "The keyboard passed for VoiceOver, which was never asked")
        XCTAssertEqual(misses.count, 1, "\(misses)")
    }

    /// A text, a progress bar or a dimmed button can't have the keyboard. In a sheet entered from beneath such a control is
    /// asked for at once, after VoiceOver is told its window, and not only by the second request.
    func testAControlThatCantHaveTheKeyboardIsAskedForAtOnceFromBeneath() {
        let sheet = Place(), beneath = WindowBeneath(sheet: sheet.window)
        defer {
            sheet.window.close()
            beneath.close()
        }
        sheet.marked.refusesFirstResponder = true
        XCTAssertFalse(VoiceOverLanding.canHaveKeyboard(sheet.marked), "The button takes the keyboard, so this test shows nothing")
        VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
        VoiceOverLanding.shared.voiceOverLanded(on: beneath.skip)
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.other)
        XCTAssertEqual(keyboardMoves, [], "The keyboard was given to a control that can't have it")
        XCTAssertEqual(moves, [sheet.marked], "VoiceOver was not asked")
        XCTAssertEqual(told, [sheet.window], "VoiceOver was not told its window before the request")
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.marked)
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(moves, [sheet.marked], "A followed request was made again")
    }

    /// Elsewhere the first request goes alone, as it was measured; a second one, after the first went unfollowed, tells
    /// VoiceOver its window first.
    func testOnlyASecondRequestTellsVoiceOverItsWindow() {
        let place = Place(takesKeyboard: false)
        defer { place.window.close() }
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        XCTAssertEqual(moves, [place.marked])
        XCTAssertEqual(told, [], "The first request told VoiceOver its window")
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(moves, [place.marked, place.marked], "No second request came")
        XCTAssertEqual(told, [place.window], "The second request did not tell VoiceOver its window")
    }

    /// A key that comes before the marked control has the keyboard gives it the keyboard, once; with nothing waiting a
    /// key gives nothing.
    func testAKeyThatComesFirstGivesTheWaitingControlTheKeyboard() throws {
        let place = Place(marksControl: false)
        defer { place.window.close() }
        let field = NSTextField(string: "")
        try XCTUnwrap(field.cell).setAccessibilityIdentifier(voiceOverFocusID)
        place.window.contentView?.addSubview(field)
        XCTAssertFalse(VoiceOverLanding.shared.keyComes(in: place.window), "A key gave the keyboard with nothing waiting")
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        XCTAssertTrue(VoiceOverLanding.shared.keyComes(in: place.window))
        XCTAssertNotNil(field.currentEditor(), "The key went elsewhere than the field")
        XCTAssertFalse(VoiceOverLanding.shared.keyComes(in: place.window), "The keyboard was given twice")
        XCTAssertFalse(VoiceOverLanding.shared.keyComes(in: nil))
    }

    /// A window beneath a sheet, with a button. AppKit's own attached sheet would show both, so this one only says it has one.
    private final class WindowBeneath: SilentTestWindow {
        /// The control that VoiceOver is seen on beneath the sheet.
        let skip = NSButton(title: "Skip forward", target: nil, action: nil)
        private weak var sheetAbove: NSWindow?
        override var attachedSheet: NSWindow? { sheetAbove }

        convenience init(sheet: NSWindow) {
            self.init(contentRect: NSRect(x: 0, y: 0, width: 240, height: 120), styleMask: [.titled], backing: .buffered, defer: true)
            isReleasedWhenClosed = false
            sheetAbove = sheet
            contentView = NSView()
            contentView?.addSubview(skip)
        }
    }

    /// A window that names as its focused element what a test says has the keyboard, or else what AppKit does.
    private final class FocusNamingWindow: SilentTestWindow {
        /// AppKit asks on the main thread, where the tests set it, but doesn't declare so.
        nonisolated(unsafe) var focused: Any?
        override var accessibilityFocusedUIElement: Any? { focused ?? super.accessibilityFocusedUIElement }
    }

    /// The debug log is told of each request that VoiceOver didn't follow, with roles and never with words: B240's two sheets left no line at all.
    /// Two windows wait at once. VoiceOver comes to the control of one after the second request, and never to the other's.
    func testRequestsThatAreNotFollowedAreWrittenToTheLog() throws {
        let missed = Place(takesKeyboard: false), reached = Place(takesKeyboard: false)
        defer {
            missed.window.close()
            reached.window.close()
        }
        for place in [reached, missed] {
            VoiceOverLanding.shared.markedElementAppeared(in: place.window)
            VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        }
        XCTAssertEqual(misses, [], "A request was called missed as it was made")

        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        XCTAssertEqual(misses.count, 2, "\(misses)")
        XCTAssertTrue(misses.allSatisfy { $0.hasPrefix("VOICEOVER_NOT_FOLLOWED: request=1 place=window landed=") }, "\(misses)")

        VoiceOverLanding.shared.voiceOverLanded(on: reached.marked)
        letTheMainQueueRun(for: VoiceOverArrival.macRetryDelay)
        let last = try XCTUnwrap(misses.last)
        XCTAssertEqual(misses.count, 3, "\(misses)")
        XCTAssertTrue(last.hasPrefix("VOICEOVER_NOT_FOLLOWED: request=2 place=window landed=elsewhere on="), last)
        for name in ["Other", "Marked", "VoiceOver landing test"] {
            XCTAssertFalse(misses.joined().contains(name), "The log was told an element's words")
        }
    }

    /// The log's line names the roles of SwiftUI's elements too, which answer without adopting NSAccessibilityProtocol, and says
    /// which of them are in a toolbar.
    func testTheLogNamesTheRoleOfAnyElement() {
        /// An element as SwiftUI's are: it answers and adopts nothing.
        final class Element: NSObject {
            let holder: Element?
            init(in holder: Element?) { self.holder = holder }
            @objc func accessibilityRole() -> NSAccessibility.Role? { holder == nil ? .toolbar : .button }
            @objc func accessibilityParent() -> Any? { holder }
        }
        let element = Element(in: Element(in: nil))
        XCTAssertFalse((element as AnyObject) is NSAccessibilityProtocol, "It adopts the protocol, so this test shows nothing")
        XCTAssertEqual(VoiceOverLanding.roles(of: element), "AXButton/AXToolbar")
        XCTAssertEqual(VoiceOverLanding.roles(of: NSButton(title: "Other", target: nil, action: nil)), "AXButton")
        XCTAssertNil(VoiceOverLanding.roles(of: nil))
    }

    /// Long enough for what waits one turn of the main queue, and far shorter than `keyboardDelay`.
    private static let aTurn: TimeInterval = 0.05

    /// A sheet that VoiceOver has just come into after it was seen on a control of the window beneath, and that window.
    /// Take the start time at the landing itself, since making two windows can take longer than the delay being tested.
    private func sheetEnteredFromBeneath(onEntry: () -> Void = {}) -> (sheet: Place, beneath: WindowBeneath) {
        let sheet = Place(), beneath = WindowBeneath(sheet: sheet.window)
        keyboardMoves = []
        VoiceOverLanding.shared.markedElementAppeared(in: sheet.window)
        VoiceOverLanding.shared.voiceOverLanded(on: beneath.skip)
        XCTAssertEqual(keyboardMoves, [], "The keyboard moved before VoiceOver had come into the sheet")
        onEntry()
        VoiceOverLanding.shared.voiceOverLanded(on: sheet.other)
        return (sheet, beneath)
    }

    /// A window that remembers its marked control, as the reader does Play, in which the app has just brought the keyboard there.
    private func placeLedToPlay() -> Place {
        let place = Place()
        moves = []
        keyboardMoves = []
        VoiceOverLanding.shared.markedElementAppeared(in: place.window, windowRemembers: true)
        VoiceOverLanding.shared.voiceOverLanded(on: place.other)
        return place
    }

    /// Each coming of a marked control is counted, with VoiceOver on or off, and a window with no marked control has
    /// nothing to move VoiceOver to (`SwitchedWindowFocus` goes by both).
    func testArrivalsAreCountedAndAWindowWithoutAMarkHasNoTarget() {
        let place = Place(marksControl: false, takesKeyboard: false)
        defer { place.window.close() }
        XCTAssertEqual(VoiceOverLanding.shared.arrivalCount(of: place.window), 0)
        XCTAssertNil(VoiceOverLanding.markedElement(in: place.window))
        XCTAssertFalse(VoiceOverLanding.shared.moveToMarkedElement(in: place.window))

        place.mark()
        VoiceOverLanding.shared.markedElementAppeared(in: place.window)
        XCTAssertEqual(VoiceOverLanding.shared.arrivalCount(of: place.window), 1)
        XCTAssertTrue(VoiceOverLanding.shared.moveToMarkedElement(in: place.window))
        XCTAssertEqual(moves, [place.marked])
    }

    /// A marked control that is no view and can have the keyboard, as SwiftUI's buttons are.
    private final class DrawnControl: NSAccessibilityElement {
        override func accessibilityIdentifier() -> String { voiceOverFocusID }
        override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool { true }
    }

    /// A field that says that it has the keyboard, as SwiftUI's does.
    private final class TypedField: NSTextField {
        override func isAccessibilityFocused() -> Bool { true }
    }

    /// A button that says whether it has the keyboard as the test wants.
    final class MarkedButton: NSButton {
        var hasKeyboard = false
        override func isAccessibilityFocused() -> Bool { hasKeyboard }
    }

    /// A window that is never shown, with a control to mark and another beside it.
    @MainActor
    private final class Place {
        let window: FocusNamingWindow
        /// The control that carries the mark, or will.
        let marked = MarkedButton(title: "Marked", target: nil, action: nil)
        /// A control VoiceOver can land on that is not the marked one.
        let other = NSButton(title: "Other", target: nil, action: nil)
        /// A third control, for a listener who moves on.
        let another = NSButton(title: "Another", target: nil, action: nil)

        /// A window with both controls, the first marked unless `marksControl` is false. An AppKit control takes the keyboard as it is
        /// marked. With `takesKeyboard` false it can't, and stands for one that doesn't, as most of SwiftUI's buttons. A window that is only titled
        /// has no close, minimize or zoom button (macOS 27.2), so one that needs them says `hasTitleBarButtons`.
        init(marksControl: Bool = true, takesKeyboard: Bool = true, hasTitleBarButtons: Bool = false) {
            window = FocusNamingWindow(
                contentRect: NSRect(x: 0, y: 0, width: 240, height: 120),
                styleMask: hasTitleBarButtons ? [.titled, .closable, .miniaturizable, .resizable] : [.titled], backing: .buffered, defer: true
            )
            // The test owns the window; AppKit must not release it again on close.
            window.isReleasedWhenClosed = false
            window.title = "VoiceOver landing test"
            marked.refusesFirstResponder = !takesKeyboard
            let content = NSView()
            content.addSubview(marked)
            content.addSubview(other)
            content.addSubview(another)
            window.contentView = content
            if marksControl { mark() }
        }

        /// Says that this window is a sheet whose closing sees VoiceOver back, as its marked control does in the app.
        func returnsVoiceOver() -> Place {
            VoiceOverLanding.shared.voiceOverReturns(afterSheet: window)
            return self
        }

        /// Gives the first control the mark `VoiceOverLanding` finds it by.
        func mark() {
            marked.setAccessibilityIdentifier(voiceOverFocusID)
        }
    }
}
