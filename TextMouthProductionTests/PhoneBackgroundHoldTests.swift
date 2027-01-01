import os
import XCTest
@testable import TextMouth

/// `PhoneBackgroundHold`: when the iPhone app is held running through the
/// book's silent gaps, and when the place is flushed as the book stops, over a
/// stand-in for the life cycle's holds that records each one.
@MainActor
final class PhoneBackgroundHoldTests: XCTestCase {
    /// A stand-in for a continued task on both test hosts. Never involve iOS.
    private final class EditorTask: PhoneExportTaskHandle {
        let results = OSAllocatedUnfairLock(initialState: [Bool]())

        /// Finishing, not the position of the bar, is what this test records.
        func update(_ update: PhoneExportTaskMirror.Update) {}

        /// Keep duplicates so that a second completion fails the test.
        func finish(success: Bool) {
            results.withLock { $0.append(success) }
        }
    }

    /// A terminal result followed by the sheet closing ends the task once.
    /// Disappearing without a result must never report success (B464).
    func testEditorTaskNeedsAnExplicitSuccess() {
        let hub = PhoneAudioEditorHub(), handle = EditorTask()
        hub.tasking = PhoneExportTasking { _, _, _ in handle }
        for result in [false, true, nil] as [Bool?] {
            var progress = AudioEditorProgress(title: "Save", detail: "", fraction: 1)
            hub.progressChanged(to: progress, book: "One")
            if let result {
                progress.succeeded = result
                hub.progressChanged(to: progress, book: "One")
            }
            hub.progressChanged(to: nil, book: "One")
        }
        XCTAssertEqual(handle.results.withLock { $0 }, [false, true, false])
    }

    /// Identical progress text can belong to distinct saves. Even an
    /// expiry delivered after the next task starts belongs to the first.
    func testLateEditorTaskExpiryLeavesTheNextTaskAlone() async throws {
        let hub = PhoneAudioEditorHub(), first = EditorTask(), second = EditorTask()
        var savedExpiry: (@Sendable () -> Void)?
        hub.tasking = PhoneExportTasking { _, _, expire in
            savedExpiry = expire
            return first
        }
        var progress = AudioEditorProgress(title: "Save", detail: "", fraction: 0)
        hub.progressChanged(to: progress, book: "One")
        let expire = try XCTUnwrap(savedExpiry)
        progress.succeeded = false
        hub.progressChanged(to: progress, book: "One")
        hub.progressChanged(to: nil, book: "One")
        hub.tasking = PhoneExportTasking { _, _, _ in second }
        progress = AudioEditorProgress(title: "Save", detail: "", fraction: 0)
        hub.progressChanged(to: progress, book: "One")
        expire()
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(first.results.withLock { $0 }, [false])
        XCTAssertEqual(second.results.withLock { $0 }, [])
        progress.succeeded = true
        hub.progressChanged(to: progress, book: "One")
        XCTAssertEqual(second.results.withLock { $0 }, [true])
    }

    /// The names of the holds begun, in order.
    private var begun: [String] = []
    /// The names of the holds ended, in order.
    private var ended: [String] = []
    /// What happened, in order: holds begun and ended, and flushes.
    private var events: [String] = []
    /// Whether the stand-in app is in the background.
    private var inBackground = false

    /// A hold over the test's stand-ins.
    private func makeHold() -> PhoneBackgroundHold {
        // Weak, so a closure the hold keeps can never reach a test case
        // that's gone: it then records nothing, and a test fails, not traps.
        PhoneBackgroundHold(
            beginHold: { [weak self] name in
                self?.begun.append(name)
                self?.events.append("begin \(name)")
                return { [weak self] in
                    self?.ended.append(name)
                    self?.events.append("end \(name)")
                }
            },
            isInBackground: { [weak self] in self?.inBackground ?? false },
            flush: { [weak self] in self?.events.append("flush") }
        )
    }

    // MARK: - Silent Gaps

    /// Where Am I?'s end sound is held by itself: its hold ends with it,
    /// neither begins nor ends a gap of the book's, and leaves the next gap,
    /// the pause between two chapters, to be held as ever.
    func testTheEndSoundsHoldLeavesTheBooksGapsAlone() {
        let hold = makeHold()

        let endTheSoundsHold = hold.holdSummaryGap()
        XCTAssertEqual(begun.count, 1)
        XCTAssertFalse(hold.isHoldingAGap, "the sound's hold passed for a gap of the book's")
        endTheSoundsHold()
        XCTAssertEqual(ended, begun)

        hold.silentGapBegan()
        XCTAssertEqual(begun.count, 2, "the gap between the chapters was not held")
        hold.holdSummaryGap()()
        XCTAssertTrue(hold.isHoldingAGap, "an end sound ended the gap of a chapter still awaited")
        hold.audioMayStartAnswered(true)
        XCTAssertEqual(ended.count, begun.count)
    }

    /// A gap begins one hold, which audio that may start again ends.
    func testAGapIsHeldUntilAudioMayStart() {
        let hold = makeHold()

        hold.silentGapBegan()
        XCTAssertTrue(hold.isHoldingAGap)
        XCTAssertEqual(begun, [PhoneBackgroundHold.gapHoldName])

        hold.audioMayStartAnswered(true)
        XCTAssertFalse(hold.isHoldingAGap)
        XCTAssertEqual(ended, [PhoneBackgroundHold.gapHoldName])
    }

    /// Gaps that begin before audio comes back stay in the one hold, so no
    /// hold is ever left that nothing ends.
    func testGapsBeforeAudioComesBackShareOneHold() {
        let hold = makeHold()

        hold.silentGapBegan()
        hold.silentGapBegan()
        hold.audioMayStartAnswered(true)
        hold.audioMayStartAnswered(true)

        XCTAssertEqual(begun.count, 1)
        XCTAssertEqual(ended.count, 1, "Each hold ended once")
    }

    /// Audio refused, as during a call, leaves the gap held: the reader's own
    /// refusal ends its playback, and with it the hold (`audioEnded`).
    func testARefusedStartLeavesTheGapHeld() {
        let hold = makeHold()
        hold.silentGapBegan()

        hold.audioMayStartAnswered(false)

        XCTAssertTrue(hold.isHoldingAGap)
        XCTAssertEqual(ended, [])
    }

    /// Audio that ends for good ends the gap's hold; in the foreground,
    /// nothing is flushed, as the app is not about to be suspended.
    func testAudioEndingForGoodEndsTheGapWithoutAFlushInFront() {
        let hold = makeHold()
        hold.silentGapBegan()

        hold.audioEnded()

        XCTAssertFalse(hold.isHoldingAGap)
        XCTAssertEqual(events, ["begin \(PhoneBackgroundHold.gapHoldName)", "end \(PhoneBackgroundHold.gapHoldName)"])
    }

    /// Audio that may start with no gap held ends nothing.
    func testAudioStartingWithNoGapEndsNothing() {
        let hold = makeHold()

        hold.audioMayStartAnswered(true)

        XCTAssertEqual(events, [])
    }

    // MARK: - Saving as the Book Stops

    /// The book stopping in the background flushes the place inside a hold of
    /// its own, begun before the flush and ended after it.
    func testAStopInTheBackgroundFlushesInsideAHold() {
        inBackground = true
        let hold = makeHold()

        hold.audioEnded()

        XCTAssertEqual(
            events,
            ["begin \(PhoneBackgroundHold.saveHoldName)", "flush", "end \(PhoneBackgroundHold.saveHoldName)"]
        )
    }

    /// A gap ending as the book stops in the background ends the gap's hold
    /// first, then flushes inside the save's hold.
    func testAGapEndingInTheBackgroundEndsItsHoldThenFlushes() {
        let hold = makeHold()
        hold.silentGapBegan()
        inBackground = true

        hold.audioEnded()

        XCTAssertEqual(events, [
            "begin \(PhoneBackgroundHold.gapHoldName)",
            "end \(PhoneBackgroundHold.gapHoldName)",
            "begin \(PhoneBackgroundHold.saveHoldName)",
            "flush",
            "end \(PhoneBackgroundHold.saveHoldName)",
        ])
    }

    /// The holds' names are the ones the system's diagnostics show.
    func testTheHoldsNames() {
        XCTAssertEqual(PhoneBackgroundHold.gapHoldName, "Waiting for the book's next audio")
        XCTAssertEqual(PhoneBackgroundHold.saveHoldName, "Saving the book's place")
    }
}
