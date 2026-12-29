import XCTest
@testable import TextMouth

/// `VoiceOverArrival`: when the app asks VoiceOver to move to a place's control, and when it can ask again (B104).
/// Each test holds one rule, and fails with that rule undone.
final class VoiceOverArrivalTests: XCTestCase {
    /// VoiceOver landed on the control by itself: nothing is asked then, or ever after.
    func testALandingOnTheControlAsksNothing() {
        var arrival = VoiceOverArrival()
        XCTAssertFalse(arrival.placeIsReady())
        XCTAssertFalse(arrival.voiceOverLanded(.target), "VoiceOver was sent to where it stood")
        XCTAssertTrue(arrival.isOver)
        XCTAssertFalse(arrival.voiceOverLanded(.title), "The listener moved on and was pulled back")
        XCTAssertFalse(arrival.patienceRanOut())
    }

    /// VoiceOver landed elsewhere in a place that is ready: the first request is immediate. Only the retry deadline can ask again.
    func testALandingElsewhereStartsTheRetryWait() {
        var arrival = VoiceOverArrival()
        XCTAssertFalse(arrival.placeIsReady(), "Asked before VoiceOver had landed anywhere")
        XCTAssertTrue(arrival.voiceOverLanded(.title), "VoiceOver was left where the system put it")
        XCTAssertFalse(arrival.isOver)
        XCTAssertFalse(arrival.voiceOverLanded(.title), "Asked a second time")
        XCTAssertFalse(arrival.patienceRanOut(), "Asked a second time when the wait ended")
    }

    /// VoiceOver came before the control did: the request waits for the place to be ready, and is made then.
    func testALandingBeforeThePlaceIsReadyWaitsForIt() {
        var arrival = VoiceOverArrival()
        XCTAssertFalse(arrival.voiceOverLanded(.title), "Asked for a control that isn't there yet")
        XCTAssertFalse(arrival.voiceOverLanded(.title))
        XCTAssertFalse(arrival.isOver)
        XCTAssertTrue(arrival.placeIsReady(), "VoiceOver stood elsewhere and was never asked")
        XCTAssertFalse(arrival.isOver)
    }

    /// The control never comes: whatever VoiceOver does, and however long it takes, nothing is asked.
    func testAPlaceThatIsNeverReadyAsksNothing() {
        var arrival = VoiceOverArrival()
        XCTAssertFalse(arrival.voiceOverLanded(.title))
        XCTAssertFalse(arrival.patienceRanOut(), "Asked for a control that never came")
        XCTAssertFalse(arrival.isOver)
        arrival.cancel()
        XCTAssertFalse(arrival.placeIsReady(), "Asked for a place that has gone")
    }

    /// The listener pressed something: VoiceOver is theirs, wherever it lands afterwards.
    func testTheListenerActingEndsIt() {
        var arrival = VoiceOverArrival()
        XCTAssertFalse(arrival.placeIsReady())
        arrival.cancel()
        XCTAssertFalse(arrival.voiceOverLanded(.title), "VoiceOver was moved after the listener acted")
        XCTAssertFalse(arrival.patienceRanOut())

        var early = VoiceOverArrival()
        XCTAssertFalse(early.voiceOverLanded(.title))
        early.cancel()
        XCTAssertFalse(early.placeIsReady(), "VoiceOver was moved after the listener acted")
    }

    /// With no landing reported at all, the arrival asks once when its wait ends, and only in a place that is ready.
    func testPatienceAsksOnlyWhenNoLandingCame() {
        var silent = VoiceOverArrival()
        XCTAssertFalse(silent.placeIsReady())
        XCTAssertTrue(silent.patienceRanOut(), "A system that reports no landing left VoiceOver where it was")
        XCTAssertFalse(silent.patienceRanOut())
        XCTAssertFalse(silent.voiceOverLanded(.title))
    }

    /// Walk every prefix once. The reference history records events, independently of the arrival's state.
    /// Check required requests as well as forbidden ones: an implementation that never asks must fail.
    func testEveryOrderThroughSixEvents() {
        func walk(_ order: [Event], _ prior: VoiceOverArrival, first: Event?, asked: Int, stopped: Bool) {
            guard order.count < 6 else { return }
            for event in Event.allCases {
                var arrival = prior
                let didAsk = event.happen(to: &arrival)
                let ready = event == .ready || order.contains(.ready)
                let origin = first ?? (event.isLanding ? event : nil)
                let moved = event.isLanding && event != .title && event != origin
                let ended = stopped || event == .target || event == .cancel || moved
                let expected = !ended && ((asked == 0 && ready && (origin != nil || event == .timeout))
                    || (asked == 1 && event == .retry))
                let count = asked + (didAsk ? 1 : 0)
                let over = ended || count == 2
                guard didAsk == expected, arrival.isOver == over else {
                    XCTFail("Wrong request or completion for \(order + [event])")
                    return
                }
                walk(order + [event], arrival, first: origin, asked: count, stopped: over)
            }
        }
        walk([], VoiceOverArrival(), first: nil, asked: 0, stopped: false)
    }

    /// A late title is harmless. A real landing elsewhere, whether reported or found at the deadline,
    /// prevents a second request. A missing notice for a successful landing must not cause a repeat.
    @MainActor
    func testRetryRechecksTheSystemAndFinishesOnceOnBothPlatforms() {
        XCTAssertEqual(VoiceOverArrival.macRetryDelay, 1.2)
        XCTAssertEqual(VoiceOverArrival.phoneRetryDelay, 2)
        let origin = VoiceOverArrival.Landing.other(1)
        let third = VoiceOverArrival.Landing.other(2)
        for delay in [VoiceOverArrival.macRetryDelay, VoiceOverArrival.phoneRetryDelay] {
            for position in [nil, .target, .title, origin, third] {
                let record = Clock()
                let wait = record.wait(retry: delay, position: position)
                wait.begin(at: nil, patience: 1.5)
                wait.landed(origin)
                wait.landed(.title)
                XCTAssertEqual(record.requests, 1)
                XCTAssertEqual(record.delays, [1.5, delay])
                record.fireAll()
                record.fireAll()
                XCTAssertEqual(record.reads, 1)
                XCTAssertEqual(record.requests, position == third || position == .target ? 1 : 2)
                XCTAssertEqual(record.finishes, 1)
                XCTAssertEqual(record.confirmed, position == .target ? 1 : 0)
            }
        }
    }

    /// Dropped first request, missing notices throughout. Cancel and a third element each disarm the retry.
    @MainActor
    func testUnpromptedRequestAlsoGetsOnlyOneRetry() {
        for stop in [Event.cancel, .target, .other, .retry] {
            let record = Clock()
            let wait = record.wait(retry: 2)
            wait.begin(at: nil, patience: 1.5)
            record.fireAll()
            XCTAssertEqual(record.requests, 1)
            wait.landed(.title)
            switch stop {
            case .cancel: wait.cancel()
            case .target: wait.landed(.target)
            case .other: wait.landed(.other(1))
            default: break
            }
            record.fireAll()
            XCTAssertEqual(record.requests, stop == .retry ? 2 : 1)
        }
    }

    /// The system's own landing often comes only after an early request, and can override it. It is not the
    /// listener's move, whether reported or found at the deadline, so the second request still follows.
    @MainActor
    func testTheSystemsLandingAfterAnEarlyRequestLeavesTheRetry() {
        let system = VoiceOverArrival.Landing.other(1)
        let listener = VoiceOverArrival.Landing.other(2)
        for (landings, requests) in [
            ([], 2), ([system], 2), ([system, system], 2), ([system, .title], 2), ([system, listener], 1), ([system, .target], 1),
        ] {
            let clock = Clock()
            let wait = clock.wait(retry: 2, position: system)
            wait.begin(at: nil, patience: 1.5, immediately: true)
            for landing in landings { wait.landed(landing) }
            clock.fireAll()
            XCTAssertEqual(clock.requests, requests, "after \(landings)")
            XCTAssertEqual(clock.finishes, 1)
        }
    }

    /// Listening must never dismiss a row that already holds focus. After a request, the
    /// binding alone cannot prove that VoiceOver moved away from the element it started on.
    @MainActor
    func testListReturnPreservesAnExistingLandingAndChecksTheElementAfterWriting() {
        let record = RequestRecord()
        record.written = ["row"]
        let row = PhoneListFocus.Row<String>(
            wanted: { "row" }, read: { record.written.last ?? nil }, write: { record.written.append($0) }
        )
        let title = ObjectIdentifier(NSString.self)
        let opener = ObjectIdentifier(NSNumber.self)
        XCTAssertEqual(record.written, ["row"])
        XCTAssertTrue(row.holds(opener))
        record.written.append(nil)
        XCTAssertFalse(row.holds(opener))
        record.written.append("row")
        XCTAssertTrue(row.holds(opener))
        row.ask(from: title, afterATurn: { record.turns.append($0) })
        XCTAssertNil(record.written.last ?? nil)
        for turn in record.turns { turn() }
        XCTAssertFalse(row.holds(title))
        XCTAssertTrue(row.holds(opener))
    }

    /// A row with an associated value must match the whole identifier. A
    /// missing target neither clears the binding nor schedules a focus move.
    @MainActor
    func testListWaitsForTheExactRowAndLeavesAMissingOneAlone() {
        enum Destination: Equatable { case book(Int), folder(Int) }
        let element = ObjectIdentifier(NSString.self)
        let record = RequestRecord()
        let row = PhoneListFocus.Row<Destination>(
            wanted: { record.wanted.map { _ in .book(2) } },
            read: { .folder(2) },
            write: { _ in XCTFail("A missing destination changed the binding") }
        )
        record.wanted = "book"
        XCTAssertFalse(row.holds(element))
        record.wanted = nil
        row.ask(from: element) { _ in XCTFail("A missing row scheduled a request") }
        XCTAssertFalse(row.holds(element))
    }

    /// A return to a list or a replacement can settle before the reader's 350 ms limit.
    @MainActor
    func testListWaitsForTheLandingOrTheReaderDeadline() {
        XCTAssertEqual(PhoneListFocus.settleDelay, 0.35)
        for onRow in [true, false] {
            let clock = Clock()
            let wait = clock.wait(retry: 2)
            wait.begin(at: nil, patience: PhoneListFocus.settleDelay)
            XCTAssertEqual(clock.delays, [0.35])
            XCTAssertEqual(clock.requests, 0)
            wait.landed(onRow ? .target : .title)
            XCTAssertEqual(clock.requests, onRow ? 0 : 1)
            wait.landed(.target)
            clock.fireAll()
            XCTAssertEqual(clock.requests, onRow ? 0 : 1)
            XCTAssertEqual(clock.finishes, 1)
        }
    }

    /// A direct request at dismissal still inspects system focus first. It cannot wait another turn.
    @MainActor
    func testImmediateRequestChecksForASystemReturn() {
        for alreadyThere in [true, false] {
            let clock = Clock()
            let wait = clock.wait(retry: 2)
            wait.begin(at: alreadyThere ? .target : nil, patience: 1.5, immediately: true)
            XCTAssertEqual(clock.requests, alreadyThere ? 0 : 1)
            XCTAssertEqual(clock.delays, alreadyThere ? [] : [2])
        }
    }

    #if os(iOS)
    /// Only these six library targets are drawn by UIKit.
    func testEditModeUsesDistinctBarButtons() {
        let buttons: [PhoneLibraryFocus] = [.moveSelection, .bookActions, .settings, .newFolder, .sort, .addToLibrary]
        XCTAssertTrue(buttons.allSatisfy(\.isBarButton))
        XCTAssertEqual(Set(buttons.map(\.barIdentifier)).count, buttons.count)
        XCTAssertFalse(PhoneLibraryFocus.exportCard.isBarButton)
        XCTAssertFalse(PhoneLibraryFocus.libraryView.isBarButton)
    }

    /// Only its own sheet returns VoiceOver to Add to Library (FR109). New Folder or Folder Settings, opened by a keyboard
    /// shortcut while VoiceOver stood on that button, asks for nothing as it closes; from any other control it returns.
    func testOnlyItsOwnSheetReturnsToAddToLibrary() throws {
        XCTAssertNil(PhoneLibraryFocus.addToLibrary.sheetReturn)
        for opener in [PhoneLibraryFocus.settings, .newFolder, .sort, .bookActions, .libraryView, .row(.book(UUID()))] {
            XCTAssertEqual(opener.sheetReturn, opener)
        }
        // Every way to open a sheet remembers its opener by that rule.
        let library = try XCTUnwrap(AppSourceFile.all().first { $0.name == "PhoneLibraryView.swift" })
        let openers = library.text.components(separatedBy: "sheetOpener = ").dropFirst().map { $0.prefix { $0 != "\n" } }
        XCTAssertEqual(openers, ["opener?.sheetReturn", "nil"])
    }
    #endif

    /// The current selection may itself be nil. Never substitute the first row for a missing selection.
    func testOnlyAnOfferedChoiceInAnAppDirectedSheetIsRevealed() {
        XCTAssertEqual(PhoneListFocus.openingChoice(2, offered: [1, 2], systemFocus: false), 2)
        XCTAssertNil(PhoneListFocus.openingChoice(2, offered: [1], systemFocus: false))
        XCTAssertNil(PhoneListFocus.openingChoice(2, offered: [2], systemFocus: true))
        let selected: Int?? = .some(nil)
        XCTAssertEqual(PhoneListFocus.openingChoice(selected, offered: [nil, 1], systemFocus: false), selected)
    }

    /// Only Edit Mode's Move and Export leave the start of their sheets to iOS. The restart gesture's list of events once
    /// did too, and so was missed when the lists of choices were made to start on the one in force (FR109).
    func testOnlyEditModesSheetsLeaveTheirStartToTheSystem() throws {
        let words = ".environment(\\.systemFocusOnArrival"
        let uses = try AppSourceFile.all().filter { $0.text.holds(words) }.flatMap { source in
            Array(repeating: source.name, count: source.text.components(separatedBy: words).count - 1)
        }
        XCTAssertEqual(uses, ["PhoneLibraryView.swift", "PhoneLibraryView.swift"])
    }

    /// A lazy list must not consume a request before the current row comes on screen.
    @MainActor
    func testRevealedRowRunsOnlyTheLatestPendingRequestOnce() {
        let row = VoiceOverLandingRow()
        let clock = Clock()
        row.whenShown { XCTFail("An obsolete request ran") }
        row.whenShown { clock.requests += 1 }
        XCTAssertEqual(clock.requests, 0)
        row.isShown = true
        row.isShown = true
        XCTAssertEqual(clock.requests, 1)
        row.whenShown { clock.requests += 1 }
        XCTAssertEqual(clock.requests, 2)
    }

    /// A fast export can lose its progress row while SwiftUI clears the old state. Typing can
    /// invalidate the destination altogether during that same turn.
    @MainActor
    func testListRechecksTheReplacementBeforeWritingIt() {
        let record = RequestRecord()
        let row = PhoneListFocus.Row<String>(
            wanted: { record.wanted }, read: { record.written.last ?? nil }, write: { record.written.append($0) }
        )
        for replacement in ["finished", nil] {
            record.wanted = "progress"
            row.ask(from: nil, afterATurn: { record.turns.append($0) })
            record.wanted = replacement
            record.turns.last?()
            XCTAssertEqual(record.written.last ?? nil, replacement)
        }
    }

    /// An iPhone title match becomes invalid as soon as the arrival clears its pending request.
    /// Both requests must write before cleanup, unless new input has invalidated the match.
    @MainActor
    func testRetryKeepsTheTypedMatchUntilItsFinalWrite() {
        for interrupted in [false, true] {
            let clock = Clock()
            let record = RequestRecord()
            record.wanted = "match"
            let row = PhoneListFocus.Row<String>(
                wanted: { record.wanted }, read: { nil }, write: { record.written.append($0) }
            )
            let turn: VoiceOverWait.Reveal = { record.turns.append($0) }
            let wait = VoiceOverWait(
                retryDelay: 2, current: { nil }, ask: { row.ask(from: nil, afterATurn: turn) },
                finish: { _ in record.wanted = nil }, afterRetry: turn,
                schedule: { _, job in clock.jobs.append(job) }
            )
            wait.begin(at: .title, patience: 0.35)
            for job in record.turns { job() }
            record.turns.removeAll()
            clock.fireAll()
            XCTAssertEqual(record.wanted, "match")
            if interrupted { record.wanted = nil }
            for job in record.turns { job() }
            XCTAssertEqual(record.written, interrupted ? [nil, "match", nil] : [nil, "match", nil, "match"])
            XCTAssertNil(record.wanted)
        }
    }

    /// No landing notice does not mean a return failed. Ask UIKit before the fallback too.
    @MainActor
    func testSystemReturnWithoutANotice() {
        let clock = Clock()
        let wait = clock.wait(retry: 2, position: .target)
        wait.begin(at: nil, patience: 1.5)
        clock.fireAll()
        XCTAssertEqual(clock.requests, 0)
        XCTAssertEqual(clock.finishes, 1)
    }

    /// A row made after a flick must not pull the listener back. Otherwise the clock starts
    /// when the list actually makes the row, even if the initial wait expired long before.
    @MainActor
    func testScrollingCannotRaceARetryOrTheListener() {
        for moved in [true, false] {
            let row = VoiceOverLandingRow()
            let clock = Clock()
            let wait = clock.wait(retry: 2, reveal: row.whenShown)
            wait.begin(at: .title, patience: 1.5)
            XCTAssertTrue(clock.delays.isEmpty)
            if moved { wait.landed(.other(1)) }
            row.isShown = true
            XCTAssertEqual(clock.delays, moved ? [] : [2])
            clock.fireAll()
            XCTAssertEqual(clock.requests, moved ? 0 : 2)
        }
    }

    /// Test the immediate path, a queued notice, a lazy row and both deadlines after departure.
    @MainActor
    func testAPlaceThatLeftCannotRequestOrReleaseWords() {
        for step in 0...4 {
            let clock = Clock()
            let row = VoiceOverLandingRow()
            row.isShown = step != 2
            let wait = clock.wait(retry: 2, reveal: row.whenShown)
            clock.present = step != 0
            wait.begin(at: nil, patience: 1.5, immediately: step == 0)
            if step == 2 || step == 4 { wait.landed(.title) }
            clock.present = false
            if step == 1 { wait.landed(.title) }
            row.isShown = true
            clock.fireAll()
            clock.fireAll()
            wait.landed(.target)
            XCTAssertEqual(clock.requests, step == 4 ? 1 : 0, "departure at step \(step)")
            XCTAssertEqual(clock.finishes, 1)
            XCTAssertEqual(clock.confirmed, 0)
        }
    }

    /// Only a real landing can release follow-up speech. Cancellation and a lost request never do.
    @MainActor
    func testOnlyConfirmedLandingsReleaseWords() {
        for ending in [Event.target, .cancel, .other, .retry] {
            let clock = Clock()
            let wait = clock.wait(retry: 2)
            wait.begin(at: .title, patience: 1.5)
            switch ending {
            case .target: wait.landed(.target)
            case .cancel: wait.cancel()
            case .other: wait.landed(.other(1))
            default: break
            }
            clock.fireAll()
            XCTAssertEqual(clock.confirmed, ending == .target ? 1 : 0)
        }
    }

    /// VoiceOver is left where it landed for a moment before it is asked. A landing meanwhile ends the arrival: on the
    /// control nothing is left to ask, and on yet another one the listener has moved.
    @MainActor
    func testTheRequestWaitsWhileVoiceOverSettles() {
        for meanwhile in [nil, VoiceOverArrival.Landing.target, .other(1)] {
            let clock = Clock()
            let wait = clock.wait(retry: 2, settling: 0.35)
            wait.begin(at: nil, patience: 1.5)
            wait.landed(.title)
            XCTAssertEqual(clock.delays, [1.5, 0.35])
            XCTAssertEqual(clock.requests, 0)
            if let meanwhile { wait.landed(meanwhile) }
            clock.fireAll()
            XCTAssertEqual(clock.requests, meanwhile == nil ? 1 : 0)
            XCTAssertEqual(clock.finishes, meanwhile == nil ? 0 : 1)
            XCTAssertEqual(clock.confirmed, meanwhile == .target ? 1 : 0)
        }
    }

    /// In a sheet that comes up right after another one, the system can put VoiceOver on the control first and on the
    /// sheet's title a moment later: that title leads to the one request. Once the first wait is over the title is the
    /// listener's own, as any other control is at once, and as the title is wherever the system decides only once.
    @MainActor
    func testALateTitleLeadsToTheRequestOnlyWhereTheSystemMayMoveOn() {
        for (settling, isLate, next, requests) in [
            (0.35, false, VoiceOverArrival.Landing.title, 1), (0.35, true, .title, 0), (0.35, false, .other(1), 0), (0, false, .title, 0),
        ] {
            let clock = Clock()
            let wait = clock.wait(retry: 2, settling: settling, position: .target)
            wait.begin(at: nil, patience: 1.5)
            wait.landed(.target)
            if isLate { clock.fireAll() }
            wait.landed(next)
            clock.fireAll()
            XCTAssertEqual(clock.requests, requests, "\(next) after \(settling), late: \(isLate)")
            wait.landed(.target)
            XCTAssertEqual(clock.finishes, 1)
            XCTAssertEqual(clock.confirmed, next == .title ? 1 : 0)
        }
    }

    /// A clock whose obsolete timers deliberately still fire.
    @MainActor
    private final class Clock {
        var requests = 0
        var reads = 0
        var finishes = 0
        var confirmed = 0
        var present = true
        var delays: [TimeInterval] = []
        var jobs: [@MainActor () -> Void] = []

        /// Connect the production wait to a recorder in place of the accessibility service.
        func wait(
            retry: TimeInterval, settling: TimeInterval = 0, position: VoiceOverArrival.Landing? = nil,
            reveal: @escaping VoiceOverWait.Reveal = { $0() }
        ) -> VoiceOverWait {
            VoiceOverWait(
                retryDelay: retry,
                settling: settling,
                current: { self.reads += 1; return position },
                ask: { self.requests += 1 },
                finish: { reached in
                    self.finishes += 1
                    if reached { self.confirmed += 1 }
                },
                stillHere: { self.present },
                reveal: reveal,
                schedule: { delay, job in
                    self.delays.append(delay)
                    self.jobs.append(job)
                }
            )
        }

        /// Fire the scheduled jobs, leaving anything they schedule for the next call.
        func fireAll() {
            for job in jobs { job() }
        }
    }

    /// Round 1 disproved "the focus state holds the control's value, so VoiceOver is there": only the landed element's
    /// mark says so, whatever the state holds, and a control without a mark is never taken for landed on.
    func testOnlyTheLandedElementsMarkSaysThatVoiceOverIsOnTheControl() {
        XCTAssertTrue(VoiceOverFocusStateRule.isOnControl(landedIdentifier: "vo-focus-target", mark: "vo-focus-target"))
        XCTAssertFalse(
            VoiceOverFocusStateRule.isOnControl(landedIdentifier: nil, mark: "vo-focus-target"),
            "VoiceOver on the sheet's title was taken to be on the control"
        )
        XCTAssertFalse(VoiceOverFocusStateRule.isOnControl(landedIdentifier: "other", mark: "vo-focus-target"))
        XCTAssertFalse(VoiceOverFocusStateRule.isOnControl(landedIdentifier: nil, mark: nil), "No mark, yet landed on")
    }

    /// Round 1 disproved "setting the state asks for the control": a state that already holds the value changes
    /// nothing. So the request clears it, and writes the value only a turn later.
    @MainActor
    func testARequestClearsTheStateATurnBeforeItSetsTheValue() {
        let record = RequestRecord()
        VoiceOverFocusStateRule.request("row", write: { record.written.append($0) }, afterATurn: { record.turns.append($0) })
        XCTAssertEqual(record.written, [nil], "The value was written at once, which asks for nothing when the state holds it")
        XCTAssertEqual(record.turns.count, 1)
        for turn in record.turns { turn() }
        XCTAssertEqual(record.written, [nil, "row"])
    }

    /// The debug log's line about a request that wasn't followed names what was found, in order, and says so of what wasn't (B240).
    func testTheLineAboutAMissedRequestNamesEachFact() {
        XCTAssertEqual(
            VoiceOverMiss.line(request: 2, in: "sheet", facts: ["landed": "beneath", "openedFrom": nil]),
            "VOICEOVER_NOT_FOLLOWED: request=2 place=sheet landed=beneath openedFrom=none"
        )
    }

    /// What a request wrote to its state, and what it put off by a turn.
    @MainActor
    private final class RequestRecord {
        var wanted: String?
        var written: [String?] = []
        var turns: [@MainActor () -> Void] = []
    }

    /// What can happen to an arrival.
    private enum Event: CaseIterable {
        case ready, target, title, other, third, cancel, timeout, retry

        var isLanding: Bool { self == .title || self == .other || self == .third }

        /// Run this event and report whether it issued a request.
        func happen(to arrival: inout VoiceOverArrival) -> Bool {
            switch self {
            case .ready: return arrival.placeIsReady()
            case .target: return arrival.voiceOverLanded(.target)
            case .title: return arrival.voiceOverLanded(.title)
            case .other: return arrival.voiceOverLanded(.other(1))
            case .third: return arrival.voiceOverLanded(.other(2))
            case .cancel:
                arrival.cancel()
                return false
            case .timeout: return arrival.patienceRanOut()
            case .retry: return arrival.retryIfNeeded(current: nil)
            }
        }
    }
}
