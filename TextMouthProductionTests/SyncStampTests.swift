import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Stamps and the clock (FR43): the order of changes on every device.
final class SyncStampTests: XCTestCase {
    /// A date `seconds` after 1970, to the millisecond.
    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    /// Stamps order by wall time, then counter, then device.
    func testStampOrder() {
        XCTAssertLessThan(SyncStamp(wall: 1, counter: 9, device: "z"), SyncStamp(wall: 2, counter: 0, device: "a"))
        XCTAssertLessThan(SyncStamp(wall: 2, counter: 0, device: "z"), SyncStamp(wall: 2, counter: 1, device: "a"))
        XCTAssertLessThan(SyncStamp(wall: 2, counter: 1, device: "a"), SyncStamp(wall: 2, counter: 1, device: "b"))
    }

    /// A new clock starts below any stamp of a real time.
    func testNextUsesTheClock() {
        var clock = SyncClock(device: "a")
        let stamp = clock.next(at: date(10))
        XCTAssertEqual(stamp, SyncStamp(wall: 10_000, counter: 0, device: "a"))
        XCTAssertEqual(clock.last, stamp)
    }

    /// Two changes in one millisecond are told apart by the counter.
    func testNextInOneMillisecondCounts() {
        var clock = SyncClock(device: "a")
        let first = clock.next(at: date(10))
        let second = clock.next(at: date(10))
        XCTAssertLessThan(first, second)
        XCTAssertEqual(second.wall, first.wall)
        XCTAssertEqual(second.counter, 1)
    }

    /// A clock set back never dates a change before an earlier one.
    func testNextAfterTheClockMovedBackStaysAbove() {
        var clock = SyncClock(device: "a")
        let first = clock.next(at: date(100))
        let second = clock.next(at: date(5))
        XCTAssertLessThan(first, second)
        XCTAssertEqual(second.wall, first.wall)
    }

    /// Observing a later stamp puts the next change above it, even with a slow clock.
    func testObserveRaisesTheClockPastARemoteStamp() {
        var clock = SyncClock(device: "a")
        _ = clock.next(at: date(10))
        let remote = SyncStamp(wall: 50_000, counter: 3, device: "b")
        clock.observe(remote, at: date(11))
        XCTAssertLessThan(remote, clock.next(at: date(11)))
    }

    /// A stamp the clock is already past changes nothing.
    func testObserveOfAnEarlierStampChangesNothing() {
        var clock = SyncClock(device: "a")
        let latest = clock.next(at: date(100))
        clock.observe(SyncStamp(wall: 1, counter: 0, device: "b"), at: date(100))
        XCTAssertEqual(clock.last, latest)
    }

    /// A clock far ahead of a remote stamp starts its counter again.
    func testObserveWithALaterClockResetsTheCounter() {
        var clock = SyncClock(device: "a")
        clock.observe(SyncStamp(wall: 1_000, counter: 7, device: "b"), at: date(500))
        XCTAssertEqual(clock.last, SyncStamp(wall: 500_000, counter: 0, device: "a"))
    }

    /// A clock reads back from the file it was saved in.
    func testClockRoundTrips() throws {
        var clock = SyncClock(device: "a")
        _ = clock.next(at: date(10))
        let data = try SyncFormats.encode(clock)
        XCTAssertEqual(try SyncValueCoding.makeDecoder().decode(SyncClock.self, from: data).last, clock.last)
    }

    /// The stamp that answers another is just above it, whichever device makes it, so it is below all that came later.
    func testTheNextStampIsJustAbove() {
        XCTAssertEqual(SyncStamp(wall: 5, counter: 3, device: "z").next(by: "a"), SyncStamp(wall: 5, counter: 4, device: "a"))
        XCTAssertEqual(SyncStamp(wall: 5, counter: .max, device: "z").next(by: "a"), SyncStamp(wall: 6, counter: 0, device: "a"))
    }

    /// A book's place is stamped with when the listener was there (B109). Over a place in the store that is stamped
    /// later it comes right after that one, unless the store's is the place the listener went on to elsewhere.
    func testAPlaceIsStampedWithItsListening() {
        let key = SyncKey.book(UUID(), .position)
        let recorded = SyncStamp(wall: 90_000, counter: 0, device: "a")
        /// A place left at `seconds`.
        func place(_ seconds: Double) -> JSONValue {
            var place = ReadingPosition(characterOffset: 7)
            place.lastUpdated = date(seconds)
            return SyncValueCoding.json(place)
        }
        /// The store's place, left at `seconds` and stamped `wall`.
        func stored(_ seconds: Double, wall: Int64) -> SyncEntry {
            SyncTestFixtures.entry(key, place(seconds), wall: wall, device: "b")
        }
        /// The stamp, at second 90, of a place left here at second 20.
        func stamp(over previous: SyncEntry?, wasHere: Bool) -> SyncStamp {
            SyncMerge.checkpointStamp(for: key, value: place(20), previous: previous, wasHere: wasHere, recorded: recorded, now: date(90))
        }
        let itsOwn = SyncStamp(wall: 20_000, counter: 0, device: "a")
        XCTAssertEqual(stamp(over: nil, wasHere: false), itsOwn)
        XCTAssertEqual(stamp(over: stored(10, wall: 10_000), wasHere: true), itsOwn)
        // The listener went on elsewhere at second 30, and this device hadn't heard of it.
        XCTAssertEqual(stamp(over: stored(30, wall: 30_000), wasHere: false), itsOwn)
        // This device had that place, whose clock was ahead, and the listener left it for this one.
        XCTAssertEqual(stamp(over: stored(30, wall: 30_000), wasHere: true), SyncStamp(wall: 30_000, counter: 1, device: "a"))
        // An older TextMouth recorded an earlier place at second 80.
        XCTAssertEqual(stamp(over: stored(10, wall: 80_000), wasHere: false), SyncStamp(wall: 80_000, counter: 1, device: "a"))
        // Two places within one second.
        XCTAssertEqual(stamp(over: stored(20, wall: 20_000), wasHere: true), SyncStamp(wall: 20_000, counter: 1, device: "a"))
        // A place that was cleared has no date of its own.
        XCTAssertEqual(
            SyncMerge.checkpointStamp(for: key, value: .null, previous: nil, wasHere: true, recorded: recorded, now: date(90)), recorded
        )
    }

    /// A hand edit outranks a later stamp; then the later stamp wins.
    func testEntriesOutrankByHandThenStamp() {
        let key = SyncKey.book(UUID(), .title)
        let early = SyncEntry(key: key, value: .string("a"), stamp: SyncStamp(wall: 1, counter: 0, device: "a"), byHand: true)
        let late = SyncEntry(key: key, value: .string("b"), stamp: SyncStamp(wall: 9, counter: 0, device: "b"), byHand: false)
        XCTAssertTrue(early.outranks(late))
        XCTAssertFalse(late.outranks(early))
        var later = late
        later.byHand = true
        XCTAssertTrue(later.outranks(early))
        XCTAssertFalse(early.outranks(later))
        XCTAssertFalse(early.outranks(early))
    }

    /// Two entries of one stamp are told apart the same way both ways round.
    func testEqualStampsAreTiedByValue() {
        let key = SyncKey.book(UUID(), .title)
        let stamp = SyncStamp(wall: 1, counter: 0, device: "a")
        let one = SyncEntry(key: key, value: .string("a"), stamp: stamp, byHand: false)
        let two = SyncEntry(key: key, value: .string("b"), stamp: stamp, byHand: false)
        XCTAssertNotEqual(one.outranks(two), two.outranks(one))
    }
}
