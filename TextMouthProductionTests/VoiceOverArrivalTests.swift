import XCTest
@testable import TextMouth

/// `VoiceOverArrival`: when the app asks VoiceOver to move to a place's control, and that it asks once at most (B104).
/// Each test holds one rule, and fails with that rule undone.
final class VoiceOverArrivalTests: XCTestCase {
    /// VoiceOver landed on the control by itself: nothing is asked then, or ever after.
    func testALandingOnTheControlAsksNothing() {
        var arrival = VoiceOverArrival()
        XCTAssertFalse(arrival.placeIsReady())
        XCTAssertFalse(arrival.voiceOverLanded(onTarget: true), "VoiceOver was sent to where it stood")
        XCTAssertTrue(arrival.isOver)
        XCTAssertFalse(arrival.voiceOverLanded(onTarget: false), "The listener moved on and was pulled back")
        XCTAssertFalse(arrival.patienceRanOut())
    }

    /// VoiceOver landed elsewhere in a place that is ready: it is asked then, and never again.
    func testALandingElsewhereIsAnsweredOnce() {
        var arrival = VoiceOverArrival()
        XCTAssertFalse(arrival.placeIsReady(), "Asked before VoiceOver had landed anywhere")
        XCTAssertTrue(arrival.voiceOverLanded(onTarget: false), "VoiceOver was left where the system put it")
        XCTAssertTrue(arrival.isOver)
        XCTAssertFalse(arrival.voiceOverLanded(onTarget: false), "Asked a second time")
        XCTAssertFalse(arrival.patienceRanOut(), "Asked a second time when the wait ended")
    }

    /// VoiceOver came before the control did: the request waits for the place to be ready, and is made then.
    func testALandingBeforeThePlaceIsReadyWaitsForIt() {
        var arrival = VoiceOverArrival()
        XCTAssertFalse(arrival.voiceOverLanded(onTarget: false), "Asked for a control that isn't there yet")
        XCTAssertFalse(arrival.voiceOverLanded(onTarget: false))
        XCTAssertFalse(arrival.isOver)
        XCTAssertTrue(arrival.placeIsReady(), "VoiceOver stood elsewhere and was never asked")
        XCTAssertTrue(arrival.isOver)
    }

    /// The control never comes: whatever VoiceOver does, and however long it takes, nothing is asked.
    func testAPlaceThatIsNeverReadyAsksNothing() {
        var arrival = VoiceOverArrival()
        XCTAssertFalse(arrival.voiceOverLanded(onTarget: false))
        XCTAssertFalse(arrival.patienceRanOut(), "Asked for a control that never came")
        XCTAssertFalse(arrival.isOver)
        arrival.placeLeft()
        XCTAssertFalse(arrival.placeIsReady(), "Asked for a place that has gone")
    }

    /// The listener pressed something: VoiceOver is theirs, wherever it lands afterwards.
    func testTheListenerActingEndsIt() {
        var arrival = VoiceOverArrival()
        XCTAssertFalse(arrival.placeIsReady())
        arrival.listenerActed()
        XCTAssertFalse(arrival.voiceOverLanded(onTarget: false), "VoiceOver was moved after the listener acted")
        XCTAssertFalse(arrival.patienceRanOut())

        var early = VoiceOverArrival()
        XCTAssertFalse(early.voiceOverLanded(onTarget: false))
        early.listenerActed()
        XCTAssertFalse(early.placeIsReady(), "VoiceOver was moved after the listener acted")
    }

    /// With no landing reported at all, the arrival asks once when its wait ends, and only in a place that is ready.
    func testPatienceAsksOnlyWhenNoLandingCame() {
        var silent = VoiceOverArrival()
        XCTAssertFalse(silent.placeIsReady())
        XCTAssertTrue(silent.patienceRanOut(), "A system that reports no landing left VoiceOver where it was")
        XCTAssertFalse(silent.patienceRanOut())
        XCTAssertFalse(silent.voiceOverLanded(onTarget: false))
    }

    /// Every order of up to six events: at most one request, none before the place is ready, and none after VoiceOver
    /// reached the control, the listener acted, or the place went.
    func testNoOrderOfEventsAsksTwiceOrOutOfTurn() {
        let events = Event.allCases
        var orders: [[Event]] = [[]]
        for _ in 1...6 {
            orders = orders.flatMap { order in events.map { order + [$0] } }
            for order in orders {
                var arrival = VoiceOverArrival()
                var asked = 0
                var isReady = false
                var isSettled = false
                for event in order {
                    let asks = event.happen(to: &arrival)
                    if event == .ready { isReady = true }
                    if asks {
                        asked += 1
                        XCTAssertTrue(isReady, "Asked before the place was ready: \(order)")
                        XCTAssertFalse(isSettled, "Asked after the arrival was settled: \(order)")
                    }
                    if event.settles { isSettled = true }
                }
                XCTAssertLessThanOrEqual(asked, 1, "Asked \(asked) times: \(order)")
            }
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

    /// What a request wrote to its state, and what it put off by a turn.
    @MainActor
    private final class RequestRecord {
        var written: [String?] = []
        var turns: [@MainActor () -> Void] = []
    }

    /// What can happen to an arrival.
    private enum Event: CaseIterable {
        case ready, landedOnTarget, landedElsewhere, listenerActed, placeLeft, patienceRanOut

        /// Whether nothing may be asked once this has happened.
        var settles: Bool {
            self == .landedOnTarget || self == .listenerActed || self == .placeLeft
        }

        /// Tells `arrival` of the event, and returns whether it asks.
        func happen(to arrival: inout VoiceOverArrival) -> Bool {
            switch self {
            case .ready: return arrival.placeIsReady()
            case .landedOnTarget: return arrival.voiceOverLanded(onTarget: true)
            case .landedElsewhere: return arrival.voiceOverLanded(onTarget: false)
            case .listenerActed:
                arrival.listenerActed()
                return false
            case .placeLeft:
                arrival.placeLeft()
                return false
            case .patienceRanOut: return arrival.patienceRanOut()
            }
        }
    }
}
