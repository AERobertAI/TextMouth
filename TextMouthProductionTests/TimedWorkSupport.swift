import os
import XCTest
@testable import TextMouthBase

// MARK: - Work With a Time Limit

/// Runs a reader on a thread of its own with a time limit, for the tests of
/// TextMouth's own readers on untrusted files (the OpenDocument text reader's,
/// FMT27, and the slide readers', FMT33 and FMT36): a read that hangs fails
/// its test and does not stop the suite. It was part of ODTTestSupport.swift
/// until November 28, 2026, and has a file of its own so that the iPhone's
/// unit bundle, which shares the slide readers' tests, compiles it without
/// the Mac's text pipeline fixtures.
extension XCTestCase {
    /// Runs `work` on another thread, bound to an import of its own, and
    /// returns what it did; or, if it has not finished in `seconds`, fails the
    /// test, cancels the import (a reader stops at its next check), waits a
    /// little for the thread, and returns nil. A read that hangs fails its
    /// test and does not stop the suite, and every agent behind it.
    func finishing<T>(
        within seconds: Double,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ work: @escaping () throws -> T
    ) -> Result<T, Error>? {
        let cancellation = ImportCancellation()
        let outcome = TimedOutcome<T>()
        let done = DispatchSemaphore(value: 0)
        let carried = CarriedWork(work)
        startOnMainSizedStack {
            outcome.result = Result { try ImportCancellation.$current.withValue(cancellation) { try carried.work() } }
            done.signal()
        }
        if done.wait(timeout: .now() + seconds) == .timedOut {
            cancellation.cancel()
            // Work that asks stops now; work that does not is given a moment.
            _ = done.wait(timeout: .now() + 5)
            XCTFail("\(label) took more than \(seconds) seconds", file: file, line: line)
            return nil
        }
        return outcome.checkedResult(file: file, line: line)
    }

    /// Starts `body` on a thread of its own with a stack as large as the main
    /// thread's (8 MiB), for a test that waits for it on a semaphore. The
    /// thread runs at user-interactive QoS, the waiting thread's priority,
    /// which the Thread Performance Checker asks of a wait: at the default
    /// QoS, below the waiting main thread, every read a test timed this way
    /// was reported as a priority inversion (B39).
    func startOnMainSizedStack(_ body: @escaping @Sendable () -> Void) {
        let thread = Thread(block: body)
        thread.stackSize = 8 << 20
        thread.qualityOfService = .userInteractive
        thread.start()
    }
}

/// A test's work on its way to the thread that runs it. The test waits for that
/// thread, or gives up on it, so nothing else touches the work meanwhile.
private final class CarriedWork<T>: @unchecked Sendable {
    let work: () throws -> T

    init(_ work: @escaping () throws -> T) {
        self.work = work
    }
}

/// The reader writes both values before signalling completion. Only a test
/// that received that signal reads them, including when the read threw.
final class TimedOutcome<T>: @unchecked Sendable {
    private var readerQoS: qos_class_t = QOS_CLASS_UNSPECIFIED
    var result: Result<T, Error>? {
        didSet { readerQoS = qos_class_self() }
    }

    /// Check the thread that actually read the file in both the timed and
    /// cancellation tests. A default-priority reader can return the right
    /// bytes and still make a higher-priority test wait for it (B39).
    func checkedResult(file: StaticString, line: UInt) -> Result<T, Error>? {
        XCTAssertGreaterThanOrEqual(readerQoS.rawValue, qos_class_self().rawValue,
                                    "the reader ran below the waiting test's priority", file: file, line: line)
        return result
    }
}

// MARK: - GCD's Shared Thread Pool, Full

/// GCD's shared pool of threads, filled for a test: as many blocks as the
/// kernel lets one process run on its shared queues at once
/// (`kern.wq_max_constrained_threads`), each waiting at a gate, so a test can
/// show that work it waits for never needs that pool. A coordinated call of
/// the sync folder's (B54) and a fetch of Compare Libraries' (B39) once waited
/// there, at utility QoS: on GitHub's iPhone simulator a write began 53
/// seconds late, its limit long gone. A probe block queued after the blockers
/// says whether the pool stayed full (`isFull`). Every blocker lets go at
/// `release()`, or by itself after 20 seconds, so none outlives its test for
/// long.
final class FilledThreadPool: Sendable {
    /// How many blockers hold the pool.
    let size: Int
    /// The gate every blocker waits at.
    private let gate = DispatchSemaphore(value: 0)
    /// Whether the probe queued after the blockers has run.
    private let probeRan = OSAllocatedUnfairLock(initialState: false)

    /// Fills the pool: queues the blockers, waits until every one waits at
    /// the gate, or for 5 seconds (fewer start only when the process holds
    /// some of the pool already), then queues the probe.
    init() {
        size = Self.sharedPoolSize()
        let waiting = OSAllocatedUnfairLock(initialState: 0)
        for _ in 0..<size {
            DispatchQueue.global(qos: .utility).async { [gate] in
                waiting.withLock { $0 += 1 }
                _ = gate.wait(timeout: .now() + 20)
            }
        }
        let filling = ContinuousClock.now
        while waiting.withLock({ $0 }) < size, filling.duration(to: ContinuousClock.now) < .seconds(5) { usleep(10_000) }
        DispatchQueue.global(qos: .utility).async { [probeRan] in probeRan.withLock { $0 = true } }
    }

    /// Whether the pool is full still: the probe has not run. A test that
    /// finds it false proved nothing.
    var isFull: Bool {
        !probeRan.withLock { $0 }
    }

    /// Lets every blocker go.
    func release() {
        for _ in 0..<size { gate.signal() }
    }

    /// How many threads GCD runs at once for one process's shared queues: the
    /// kernel's `kern.wq_max_constrained_threads`, or its long-standing 64
    /// where the value can't be read.
    private static func sharedPoolSize() -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.wq_max_constrained_threads", &value, &size, nil, 0) == 0, value > 0 else { return 64 }
        return Int(value)
    }
}
