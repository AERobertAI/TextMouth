import XCTest
@testable import TextMouth

/// The keeper's actual queue on both platforms, with objects that
/// identify a synthesizer or an utterance and can do nothing else.
final class SynthesizerQueueTests: XCTestCase {
    private typealias Queue = SynthesizerQueue<NSObject, NSObject>

    /// Count the synthesizers kept after 70 stalls, with no other strong
    /// references. Releasing their queues must release all 64 survivors.
    func testReplacementsCannotAccumulateWithoutLimit() {
        let alive = NSHashTable<NSObject>.weakObjects()
        var queue = Queue()
        autoreleasepool {
            for _ in 0..<70 {
                let system = NSObject()
                alive.add(system)
                queue.hand(NSObject(), to: system)
            }
        }
        autoreleasepool {
            XCTAssertEqual(alive.allObjects.count, 64)
            for system in alive.allObjects { queue.discard(system) }
        }
        XCTAssertEqual(alive.allObjects.count, 0)
    }

    /// A finish can be the only report of the first stop. A second
    /// stop and the new words after it must keep their own lifetimes.
    func testAFinishClearsOnlyTheQueueItsStopReached() {
        var queue = Queue()
        let system = NSObject()
        let first = NSObject()
        let second = NSObject()
        let next = NSObject()
        queue.hand(first, to: system)
        queue.hand(NSObject(), to: system)
        queue.recordStop(true, on: system)
        queue.hand(second, to: system)
        queue.recordStop(true, on: system)
        queue.hand(next, to: system)

        XCTAssertEqual(queue.ended(first, on: system, cancelled: false), .guardLateStart)
        XCTAssertEqual(queue.entries.map(\.utterance), [second, next])
        XCTAssertEqual(queue.ended(second, on: system, cancelled: true), .ordinary)
        XCTAssertEqual(queue.entries.map(\.utterance), [next])
        XCTAssertEqual(queue.ended(next, on: system, cancelled: false), .ordinary)
        XCTAssertTrue(queue.entries.isEmpty)
    }

    /// Two stops can have only one end to report. Once the owner goes,
    /// release both stopped groups, but leave another system alone.
    func testClosingDuringTwoStopsNeedsOnlyOneEnd() {
        for cancelled in [false, true] {
            var queue = Queue()
            let system = NSObject()
            let other = NSObject()
            let first = NSObject()
            let unrelated = NSObject()
            queue.hand(first, to: system)
            queue.recordStop(true, on: system)
            queue.hand(unrelated, to: other)
            XCTAssertTrue(queue.abandon(other))
            queue.recordStop(true, on: other)
            queue.hand(NSObject(), to: system)
            XCTAssertTrue(queue.abandon(system))
            queue.recordStop(true, on: system)

            XCTAssertEqual(queue.ended(first, on: system, cancelled: cancelled), .guardLateStart)
            XCTAssertEqual(queue.entries.map(\.utterance), [unrelated])
        }
    }

    /// A system cancel abandons the rest of only that system's queue.
    /// A duplicate end does nothing, even after a different start.
    func testSystemCancellationLeavesTheReplacementAlone() {
        var queue = Queue()
        let old = NSObject()
        let current = NSObject()
        let first = NSObject()
        let next = NSObject()
        queue.hand(first, to: old)
        queue.hand(NSObject(), to: old)
        queue.hand(next, to: current)
        XCTAssertEqual(queue.ended(first, on: old, cancelled: true), .systemCancel)
        XCTAssertTrue(queue.started(next, on: current))
        XCTAssertEqual(queue.ended(first, on: old, cancelled: true), .ordinary)
        XCTAssertEqual(queue.entries.map(\.utterance), [next])
    }

    /// Retiring a system after a refused stop must release both its
    /// old words and the passage that now belongs to its replacement.
    func testRetiringAfterARefusalLeavesOnlyTheReplacement() {
        var queue = Queue()
        let old = NSObject()
        let fresh = NSObject()
        let stale = NSObject()
        let requested = NSObject()
        queue.hand(stale, to: old)
        queue.recordStop(false, on: old)
        queue.hand(requested, to: old)
        XCTAssertTrue(queue.started(stale, on: old))
        queue.recordStop(false, on: old)
        queue.discard(old)
        queue.hand(requested, to: fresh)
        XCTAssertFalse(queue.started(requested, on: old))
        XCTAssertEqual(queue.ended(stale, on: old, cancelled: true), .ordinary)
        XCTAssertEqual(queue.entries.map(\.synthesizer), [fresh])
        XCTAssertTrue(queue.started(requested, on: fresh))
    }

    /// A new start passes earlier words on that synthesizer. Only words
    /// left behind by their owner need another stop after a refusal.
    func testAWordNeedsAStopOnlyUntilTheAbandonedSystemAcceptsIt() {
        var queue = Queue()
        let old = NSObject()
        let current = NSObject()
        let late = NSObject()
        let live = NSObject()
        queue.hand(NSObject(), to: old)
        queue.hand(live, to: current)
        queue.hand(late, to: old)
        XCTAssertFalse(queue.needsStop(atWordOf: late, on: old))
        XCTAssertTrue(queue.abandon(old))
        XCTAssertTrue(queue.started(late, on: old))
        XCTAssertEqual(queue.entries.map(\.utterance), [live, late])
        XCTAssertFalse(queue.needsStop(atWordOf: live, on: current))
        XCTAssertTrue(queue.needsStop(atWordOf: late, on: old))
        queue.recordStop(true, on: old)
        XCTAssertFalse(queue.needsStop(atWordOf: late, on: old))
        queue.recordStop(false, on: old)
        XCTAssertTrue(queue.needsStop(atWordOf: late, on: old))
        queue.recordStop(true, on: old)
        XCTAssertFalse(queue.needsStop(atWordOf: late, on: old))
    }
}
