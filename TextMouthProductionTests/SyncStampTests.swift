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
            SyncMerge.checkpointStamp(
                for: key, value: place(20), previous: previous, held: wasHere ? previous?.value : nil, recorded: recorded, now: date(90)
            )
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
            SyncMerge.checkpointStamp(for: key, value: .null, previous: nil, held: place(20), recorded: recorded, now: date(90)), recorded
        )
    }

    /// A bookmark that only moved comes right after the store's entry of it (B212), below all that came later. One with a
    /// new name, a new one, and a removal are stamped as they are recorded.
    func testAMovedBookmarkIsAsOldAsItsLastChange() {
        let key = SyncKey.bookmark(book: UUID(), id: UUID())
        let recorded = SyncStamp(wall: 90_000, counter: 0, device: "a")
        /// The bookmark at `offset`, named `label`, made at second 10.
        func bookmark(_ offset: Int, label: String = "Sluice") -> JSONValue {
            SyncValueCoding.json(SyncBookmarkValue(Bookmark(number: 1, chapterIndex: 0, characterOffset: offset, label: label, dateCreated: date(10))))
        }
        /// The stamp, at second 90, of `value`, over the store's entry of `stored`, where this device held `held`.
        func stamp(_ value: JSONValue, over stored: JSONValue, held: JSONValue?) -> SyncStamp {
            SyncMerge.checkpointStamp(
                for: key, value: value, previous: SyncTestFixtures.entry(key, stored, wall: 30_000, device: "b"), held: held,
                recorded: recorded, now: date(90)
            )
        }
        XCTAssertEqual(stamp(bookmark(450), over: bookmark(500), held: bookmark(500)), SyncStamp(wall: 30_000, counter: 1, device: "a"))
        // The other device named or removed it, which has not come to this device's library yet.
        let asOldAsItIs = SyncStamp(wall: 10_000, counter: 0, device: "a")
        XCTAssertEqual(stamp(bookmark(450), over: bookmark(500, label: "Weir"), held: bookmark(500)), asOldAsItIs)
        XCTAssertEqual(stamp(bookmark(450), over: .null, held: bookmark(500)), asOldAsItIs)

        XCTAssertEqual(stamp(bookmark(450, label: "Weir"), over: bookmark(500), held: bookmark(500)), recorded)
        XCTAssertEqual(stamp(bookmark(450), over: .null, held: nil), recorded)
        XCTAssertEqual(stamp(.null, over: bookmark(500), held: bookmark(500)), recorded)
    }

    /// A person's change of an entry comes after a thousand moves of it that the device had not heard of, whichever device's
    /// ID is the later (B278), and a move of the changed one comes after the change. So does the next person's change. It
    /// does so whatever the entry's counter is, also right below a multiple of the gap.
    func testAPersonsChangeComesAfterTheMovesOfTheSameEntry() {
        for (mover, person, counter) in [("a", "b", 7), ("b", "a", 7), ("a", "b", 1_023), ("b", "a", 2_040)] as [(String, String, UInt32)] {
            let made = SyncStamp(wall: 900_000, counter: counter, device: mover)
            let moved = (1...1_000).reduce(made) { stamp, _ in stamp.next(by: mover) }
            let changed = made.nextChoice(by: person)
            XCTAssertGreaterThan(changed, moved)
            XCTAssertEqual(changed.wall, made.wall, "a change is dated later than its clock")
            XCTAssertGreaterThan(changed.next(by: mover), changed)
            XCTAssertGreaterThan(changed.nextChoice(by: mover), changed.next(by: person))
        }
        let carried = SyncStamp(wall: 5, counter: .max, device: "z").nextChoice(by: "a")
        XCTAssertEqual(carried, SyncStamp(wall: 6, counter: SyncStamp.choiceGap - 1, device: "a"))
    }

    /// A book's removal comes after the moves of its bookmarks and of its place that other devices make meanwhile, after a
    /// title or narrator read anew from its file, and right after everything else (B285). It leaves a bookmark's new name
    /// the later one.
    func testARemovalComesAfterWhatOnlyMoves() {
        let book = UUID()
        for key in [
            SyncKey.bookmark(book: book, id: UUID()), .book(book, .skippedHeadings), .book(book, .position), .book(book, .title),
            .bookValue(book, name: "narrator"),
        ] {
            // The third move must lose even when it uses the first tick of the next millisecond.
            for counter: UInt32 in [7, .max - 2, .max] {
                let made = SyncStamp(wall: 900_000, counter: counter, device: "b")
                /// The entry after `count` moves on the device whose ID is last.
                func moved(_ count: Int) -> SyncStamp { (0..<count).reduce(made) { stamp, _ in stamp.next(by: "z") } }
                XCTAssertGreaterThan(made.nextRemoval(following: key, by: "a"), moved(3))
                XCTAssertLessThan(made.nextRemoval(following: key, by: "z"), moved(5))
                XCTAssertGreaterThan(made.nextChoice(by: "a"), made.nextRemoval(following: key, by: "z"))
            }
        }
        let made = SyncStamp(wall: 900_000, counter: 7, device: "b")
        XCTAssertEqual(made.nextRemoval(following: .book(book, .lastOpened), by: "a"), made.next(by: "a"))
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

    /// A change of what this device had from one whose clock is days ahead comes after that, so that no merge undoes
    /// it: another choice, a removal, and a bookmark kept after a removal. A value that this device had not heard of still
    /// loses to the later stamp, or wins over the earlier one. Only what can move by itself leaves room for moves: with room
    /// after a title or an opening, a book removed elsewhere since would come back (B278).
    func testAChangeComesAfterWhatItChangesWhateverTheClocks() {
        let recorded = SyncStamp(wall: 90_000, counter: 0, device: "a")
        /// The stamp, at second 90, of a change of `held` to `value`, over the store's `stored` of `wall`.
        func stamp(_ key: SyncKey, _ value: JSONValue, over stored: JSONValue, held: JSONValue?, wall: Int64 = 900_000) -> SyncStamp {
            SyncMerge.checkpointStamp(
                for: key, value: value, previous: SyncTestFixtures.entry(key, stored, wall: wall, device: "b"), held: held,
                recorded: recorded, now: date(90)
            )
        }
        let after = SyncStamp(wall: 900_000, counter: 1, device: "a")
        let title = SyncKey.book(UUID(), .title), mark = SyncKey.bookmark(book: UUID(), id: UUID())
        let sluice = SyncValueCoding.json(SyncBookmarkValue(Bookmark(number: 1, chapterIndex: 0, characterOffset: 5, label: "Sluice", dateCreated: date(10))))
        XCTAssertEqual(stamp(title, .string("Mill"), over: .string("The Mill"), held: .string("The Mill")), after)
        let opened = SyncValueCoding.json(date: date(20)), openedAgain = SyncValueCoding.json(date: date(90))
        XCTAssertEqual(stamp(.book(UUID(), .lastOpened), openedAgain, over: opened, held: opened), after)
        let afterMoves = SyncStamp(wall: 900_000, counter: SyncStamp.choiceGap, device: "a")
        XCTAssertEqual(stamp(mark, .null, over: sluice, held: sluice), afterMoves)
        XCTAssertEqual(stamp(mark, sluice, over: .null, held: nil), afterMoves)

        XCTAssertEqual(stamp(title, .string("Mill"), over: .string("A Mill"), held: .string("The Mill")), recorded)
        XCTAssertEqual(stamp(title, .string("Mill"), over: .string("The Mill"), held: .string("The Mill"), wall: 30_000), recorded)
    }
}
