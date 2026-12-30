import os
import XCTest
@testable import TextMouth

/// The estimate of the time left that the import overlay and the feed
/// downloads section share (FR10, `TimeLeftEstimate`): each item left of
/// known size at the rate the items timed by size took their bytes, any
/// other at the average time of the items timed without a size, and the
/// result said in steps that suit its size.
final class TimeLeftEstimateTests: XCTestCase {

    // MARK: - The Estimate

    /// Nothing is estimated before an item has been timed, nor with nothing
    /// left.
    func testNoEstimateBeforeAnItemIsTimedOrWithNothingLeft() {
        var timing = WorkTiming()
        XCTAssertNil(TimeLeftEstimate.secondsLeft(after: timing, for: [.init(bytes: 1_000_000)]))
        timing.add(seconds: 30, bytes: 60_000_000)
        XCTAssertNil(TimeLeftEstimate.secondsLeft(after: timing, for: []))
    }

    /// An item of known size takes its bytes at the rate the items timed by
    /// size took theirs, the one under way only its bytes still to come.
    func testSizedItemsTakeTheirBytesAtTheRateSoFar() throws {
        var timing = WorkTiming()
        // 60 MB in 30 seconds: 2 MB a second.
        timing.add(seconds: 30, bytes: 60_000_000)

        let seconds = try XCTUnwrap(TimeLeftEstimate.secondsLeft(after: timing, for: [
            .init(bytes: 30_000_000, elapsed: 15),
            .init(bytes: 120_000_000),
        ]))

        XCTAssertEqual(seconds, 75, accuracy: 0.001)
        XCTAssertEqual(ImportProgressWording.timeLeft(seconds), "About 1 minute left")
    }

    /// An item without a size, an article or an audiobook's file, takes the
    /// average time of the items timed without one, less the time it has
    /// run, however long the sized items beside it took; before any such
    /// item was timed, it takes the average of every item timed, as an item
    /// of known size does before any was timed by size. Until October 10,
    /// 2026 it always took the average of every item, so an article left
    /// in a run of long episodes promised minutes.
    func testItemsWithoutASizeTakeTheirOwnAverageTime() throws {
        var timing = WorkTiming()
        // Only a sized item timed: no unsized average yet, so the overall
        // average, 30 seconds, serves an article left.
        timing.add(seconds: 30, bytes: 60_000_000)
        XCTAssertEqual(try XCTUnwrap(TimeLeftEstimate.secondsLeft(after: timing, for: [.init(bytes: nil)])), 30, accuracy: 0.001)

        // An article timed at 2 seconds: articles left take 2 seconds each,
        // less what they have run, and the episode left its bytes at 2 MB a
        // second.
        timing.add(seconds: 2, bytes: 0)
        let seconds = try XCTUnwrap(TimeLeftEstimate.secondsLeft(after: timing, for: [
            .init(bytes: nil, elapsed: 0.5),
            .init(bytes: nil),
            .init(bytes: 60_000_000),
        ]))
        XCTAssertEqual(seconds, 1.5 + 2 + 30, accuracy: 0.001)

        // An item that has run past the average counts as nothing more.
        XCTAssertEqual(try XCTUnwrap(TimeLeftEstimate.secondsLeft(after: timing, for: [.init(bytes: nil, elapsed: 600)])), 0, accuracy: 0.001)
    }

    /// An item of known size, before any item was timed by size, takes the
    /// average time, there being no rate yet.
    func testSizedItemsBeforeAnyRateTakeTheAverageTime() throws {
        var timing = WorkTiming()
        timing.add(seconds: 2, bytes: 0)
        XCTAssertEqual(try XCTUnwrap(TimeLeftEstimate.secondsLeft(after: timing, for: [.init(bytes: 50_000_000)])), 2, accuracy: 0.001)
    }

    /// A clock that moved back, or a time that is no number, is timed as no
    /// time; each item is counted, by size or without.
    func testTimesThatMakeNoSenseCountAsNone() {
        var timing = WorkTiming()
        timing.add(seconds: -5, bytes: 1_000)
        timing.add(seconds: .nan, bytes: 0)
        XCTAssertEqual(timing.items, 2)
        XCTAssertEqual(timing.seconds, 0)
        XCTAssertEqual(timing.sizedItems, 1)
        XCTAssertEqual(timing.sizedBytes, 1_000)
        XCTAssertEqual(timing.sizedSeconds, 0)
        XCTAssertEqual(timing.unsizedItems, 1)
        XCTAssertEqual(timing.unsizedSeconds, 0)
        // No seconds for any sized bytes: no rate, so the average, 0.
        XCTAssertEqual(TimeLeftEstimate.secondsLeft(after: timing, for: [.init(bytes: 5_000)]), 0)
        XCTAssertNil(TimeLeftEstimate.secondsLeft(after: WorkTiming(), for: [.init(bytes: nil)]))
    }

    // MARK: - Rounding

    /// The time left is rounded to steps that suit its size, under a minute
    /// to nothing, which is said as less than a minute; a time that is no
    /// number rounds to nothing too.
    func testTheTimeLeftIsRoundedToStepsThatSuitItsSize() {
        XCTAssertEqual(TimeLeftEstimate.rounded(59), 0)
        XCTAssertEqual(TimeLeftEstimate.rounded(89), 60)
        XCTAssertEqual(TimeLeftEstimate.rounded(12 * 60 + 30), 15 * 60)
        XCTAssertEqual(TimeLeftEstimate.rounded(70 * 60), 75 * 60)
        XCTAssertEqual(TimeLeftEstimate.rounded(.infinity), 0)
        XCTAssertEqual(TimeLeftEstimate.rounded(.nan), 0)
    }

    // MARK: - An Import That Stood Still

    /// The hours TextMouth stood still, on a sleeping Mac or suspended on the
    /// iPhone, count neither as time on the book under way nor in the time
    /// left. The clock is the iPhone's, its heartbeat played by the test.
    @MainActor
    func testTheTimeTextMouthStoodStillCountsForNoBook() {
        let uptime = OSAllocatedUnfairLock<TimeInterval>(initialState: 100)
        let progress = ImportProgress(clock: RunningClock(uptime: { uptime.withLock { $0 } }, longestStep: 1, tick: nil))
        /// TextMouth runs for `seconds`, its clock read each second.
        func run(for seconds: Int) {
            for _ in 0..<seconds {
                uptime.withLock { $0 += 1 }
                _ = progress.now()
            }
        }
        progress.showArchive("Harbor Shelf.zip")
        progress.receive(.importingBook(number: 1, total: 11, book: "Tide Tables.epub", step: .readingSource))
        run(for: 40)
        progress.receive(.importing(done: 1, total: 11, skippedDuplicate: false))
        XCTAssertEqual(progress.state.details(at: progress.now()), ["About 7 minutes left"])

        progress.receive(.importingBook(number: 2, total: 11, book: "Ferry Notes.epub", step: .readingSource))
        run(for: 15)
        uptime.withLock { $0 += 8 * 3_600 }
        XCTAssertEqual(progress.state.details(at: progress.now()), ["15 seconds on this book", "About 7 minutes left"])
        run(for: 24)
        progress.receive(.importing(done: 2, total: 11, skippedDuplicate: false))
        // 40 seconds a book, 9 books left. The night counted as a second.
        XCTAssertEqual(progress.state.details(at: progress.now()), ["About 6 minutes left"])
    }

    /// The clock is held from the first import queued until none is left, so
    /// a book that reports nothing for a minute still took a minute.
    @MainActor
    func testTheClockIsHeldWhileImportsRun() async throws {
        let readings = OSAllocatedUnfairLock(initialState: 0)
        let progress = ImportProgress(clock: RunningClock(
            uptime: { readings.withLock { $0 += 1 }; return ProcessInfo.processInfo.systemUptime }, longestStep: 1, tick: 0.05
        ))
        /// Whether something reads the clock while the test only waits.
        func isRead() async throws -> Bool {
            let before = readings.withLock { $0 }
            try await Task.sleep(for: .milliseconds(400))
            return readings.withLock { $0 } > before + 1
        }
        progress.noteImportsQueued(2)
        progress.noteImportsQueued(1)
        let whileImporting = try await isRead()
        XCTAssertTrue(whileImporting, "Nothing read the clock between two reports")
        progress.noteImportsQueued(0)
        // The heartbeat ends at its next tick.
        try await Task.sleep(for: .milliseconds(300))
        let afterwards = try await isRead()
        XCTAssertFalse(afterwards, "The clock went on after the last import")
    }
}
