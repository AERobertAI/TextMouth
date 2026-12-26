import XCTest

/// Waiting on the main run loop for work that arrives there later: observations,
/// callbacks, and main-queue tasks. It names no audio framework, so the
/// iPhone's unit tests share this file with the Mac's (AudioTestFixtures keeps
/// the waits that name an AVPlayerItem).
extension XCTestCase {
    /// Let queued main-queue work, such as AVFoundation observations, run
    /// for `interval` seconds.
    @MainActor
    func spinMainRunLoop(for interval: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    /// Waits for one turn of the main queue: everything queued on it before
    /// the call has run when this returns, such as the library's published
    /// `openBookIDs`, which follows a reader's registration a turn later
    /// (B22). The wait has a limit.
    @MainActor
    func waitForMainQueueTurn() {
        let turn = expectation(description: "a turn of the main queue")
        DispatchQueue.main.async { turn.fulfill() }
        wait(for: [turn], timeout: 5)
    }

    /// The wait for one turn of the main queue, for a test that is `async`:
    /// it suspends instead of blocking the main actor, which the blocking
    /// wait cannot do there (B22).
    @MainActor
    func waitForMainQueueTurnAsync() async {
        // Named `continuation`, the one name the iPhone unit bundle's sound check lets resume
        // (Scripts/agents/ios_ui_tests.py), since a continuation's resume makes no sound.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    /// Runs the main queue until it has done all it was given to do within
    /// the next `seconds`: now, in its next turn, or by `asyncAfter` with a
    /// delay of up to `seconds` that has begun by then.
    ///
    /// The block that ends the wait is given to the queue last, for the same
    /// delay, and the queue does what comes due in the order of its times. So
    /// `seconds` may be the very delay a test waits out: no time to spare is
    /// needed, not even where the Mac is busy, or the run loop's first trip
    /// in a new program takes 0.3 seconds (macOS 27.2). A delay that begins
    /// only as another ends needs a wait of its own after the first.
    @MainActor
    func letTheMainQueueRun(for seconds: TimeInterval) {
        waitForMainQueueTurn()
        let end = expectation(description: "what the main queue does within \(seconds) seconds")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { end.fulfill() }
        wait(for: [end], timeout: seconds + 20)
    }

    /// Run the main run loop until `condition` holds or `timeout` passes.
    ///
    /// - Returns: Whether `condition` came to hold.
    @MainActor
    func eventually(within timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            spinMainRunLoop(for: 0.01)
        }
        return condition()
    }

    /// Waits, letting the main actor run, until `condition` holds or
    /// `timeout` seconds pass, and returns whether it held: for what code
    /// does in tasks of its own, such as the recorder's, or a wait for held
    /// storage work to end, so a wait that never ends fails its test rather
    /// than hanging it.
    @MainActor
    func eventually(timeout: TimeInterval = 5, _ condition: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }
}
