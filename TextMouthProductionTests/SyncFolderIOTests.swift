import os
import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

/// The folder's shared file work (FR43): a coordinated call that cannot finish is cancelled at its limit, and the
/// Debug-only folder seam of the iPhone's interface test.
final class SyncFolderIOTests: XCTestCase {
    /// A presenter that never lets a writer in, so a coordinated write on its file waits for it for ever: only a
    /// cancel gets the caller out.
    private final class StubbornPresenter: NSObject, NSFilePresenter {
        let presentedItemURL: URL?
        let presentedItemOperationQueue = OperationQueue()
        init(file: URL) { presentedItemURL = file }
        func relinquishPresentedItem(toWriter writer: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
            // Never calls `writer`: the coordinator waits on this.
        }
    }

    /// A coordinated write that can't start is cancelled at its limit: the body never runs, the caller is told the
    /// folder was busy, never that a file hasn't downloaded (B54: a write downloads nothing, and the old report named
    /// the file's folder as a device), and it takes about the limit, not for ever.
    func testACoordinationThatCannotStartIsCancelledAtItsLimit() throws {
        let file = try makeSandboxDirectory("folder-io-cancel").appendingPathComponent("held.json")
        try Data("x".utf8).write(to: file)
        let presenter = StubbornPresenter(file: file)
        NSFileCoordinator.addFilePresenter(presenter)
        defer { NSFileCoordinator.removeFilePresenter(presenter) }

        let started = ContinuousClock.now
        XCTAssertThrowsError(try SyncFolderIO.coordinated(writing: file, replacing: true, within: 0.5) { _ in
            XCTFail("the body ran though the coordination never began")
            return 1
        }) { error in
            XCTAssertEqual(error as? SyncProblem, .folderBusy)
        }
        let took = started.duration(to: ContinuousClock.now)
        XCTAssertLessThan(took, .seconds(10), "the call gave up at its limit")
        XCTAssertGreaterThanOrEqual(took, .milliseconds(400), "and not before it")
    }

    /// A coordination granted only after its caller gave up at the limit never runs its body: the caller was told the
    /// folder was busy, so the file must stay as it was. On GitHub's iPhone simulator a starved write began 23 seconds
    /// after its coordinator was cancelled (B54, "made on an already-cancelled NSFileCoordinator instance"); here a
    /// stand-in coordination grants its accessor after the limit, as that one would have.
    func testABodyGrantedAfterItsCallerGaveUpNeverRuns() throws {
        let file = URL(fileURLWithPath: "/Users/reader/TextMouth Sync/late.json")
        let ran = OSAllocatedUnfairLock(initialState: false)
        let granted = DispatchSemaphore(value: 0)
        XCTAssertThrowsError(try SyncFolderIO.run(within: 0.2, at: file, { _ in ran.withLock { $0 = true } }) { _, _, accessor in
            Thread.sleep(forTimeInterval: 0.6)
            accessor(file)
            granted.signal()
        }) { error in
            XCTAssertEqual(error as? SyncProblem, .folderBusy)
        }
        XCTAssertEqual(granted.wait(timeout: .now() + 10), .success, "the late grant came")
        XCTAssertFalse(ran.withLock { $0 }, "the body ran after its caller had been told the folder was busy")
    }

    /// A body that began before its caller's limit is changing the file already, so its caller waits one more limit
    /// for it and gets what it returns: never `.folderBusy` for a write that then lands (B54). The body here outlasts
    /// the first limit by half of it, and ends half a limit before the second.
    func testABodyThatBeganBeforeItsLimitIsWaitedFor() throws {
        let file = URL(fileURLWithPath: "/Users/reader/TextMouth Sync/slow.json")
        let started = ContinuousClock.now
        let value = try SyncFolderIO.run(within: 1, at: file, { _ in
            Thread.sleep(forTimeInterval: 1.5)
            return 7
        }) { _, _, accessor in accessor(file) }
        XCTAssertEqual(value, 7)
        XCTAssertGreaterThanOrEqual(started.duration(to: ContinuousClock.now), .seconds(1), "the body outlasted the first limit")
    }

    /// A body still going a limit after its caller's limit ran out is given up as busy, so no caller waits for ever;
    /// the body, let go afterwards, ends by itself, and what it returns reaches no one.
    func testABodyStillGoingAfterASecondLimitIsGivenUpAsBusy() throws {
        let file = URL(fileURLWithPath: "/Users/reader/TextMouth Sync/stuck.json")
        let release = DispatchSemaphore(value: 0)
        let ended = DispatchSemaphore(value: 0)
        let started = ContinuousClock.now
        XCTAssertThrowsError(try SyncFolderIO.run(within: 0.3, at: file, { _ in
            _ = release.wait(timeout: .now() + 10)
            return 1
        }) { _, _, accessor in
            accessor(file)
            ended.signal()
        }) { error in
            XCTAssertEqual(error as? SyncProblem, .folderBusy)
        }
        let took = started.duration(to: ContinuousClock.now)
        XCTAssertGreaterThanOrEqual(took, .milliseconds(550), "the body had its second limit")
        XCTAssertLessThan(took, .seconds(5), "and no more")
        release.signal()
        XCTAssertEqual(ended.wait(timeout: .now() + 10), .success, "the body ended once let go")
    }

    /// A coordinated call begins at once even while the process's shared pool of GCD threads is full, as a busy test
    /// host's was (B54): until the fix every call waited in that pool, at utility QoS, and on GitHub's iPhone
    /// simulator one began 53 seconds late. The pool is filled with blocks that wait on a gate, as many as the kernel
    /// lets one process run (`kern.wq_max_constrained_threads`), and a further block of it proves it full by not
    /// starting while the call runs.
    func testACoordinatedCallNeverWaitsForTheSharedThreadPool() throws {
        let file = try makeSandboxDirectory("folder-io-pool").appendingPathComponent("a.json")
        try Data("x".utf8).write(to: file)
        let gate = DispatchSemaphore(value: 0)
        let blockers = Self.sharedPoolSize()
        // Every blocker lets go at the end, or by itself after 20 seconds, so nothing outlives the test for long.
        defer { for _ in 0..<blockers { gate.signal() } }
        let waiting = OSAllocatedUnfairLock(initialState: 0)
        for _ in 0..<blockers {
            DispatchQueue.global(qos: .utility).async {
                waiting.withLock { $0 += 1 }
                _ = gate.wait(timeout: .now() + 20)
            }
        }
        // Until every blocker waits, or for 5 seconds: fewer start only when the process holds some of the pool already.
        let filling = ContinuousClock.now
        while waiting.withLock({ $0 }) < blockers, filling.duration(to: ContinuousClock.now) < .seconds(5) { usleep(10_000) }
        let probeRan = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.global(qos: .utility).async { probeRan.withLock { $0 = true } }

        let started = ContinuousClock.now
        let written = try SyncFolderIO.coordinated(writing: file, replacing: true, within: 10) { _ in true }
        let took = started.duration(to: ContinuousClock.now)
        XCTAssertTrue(written)
        XCTAssertFalse(probeRan.withLock { $0 }, "the pool was not full, so this test proved nothing")
        XCTAssertLessThan(took, .seconds(5), "the call waited for a thread")
    }

    /// How many threads GCD runs at once for one process's shared queues: the kernel's `kern.wq_max_constrained_threads`,
    /// or its long-standing 64 where the value can't be read.
    private static func sharedPoolSize() -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.wq_max_constrained_threads", &value, &size, nil, 0) == 0, value > 0 else { return 64 }
        return Int(value)
    }

    /// A virtual clock for the wait: sleeping moves it on at once, so no real time decides a test.
    ///
    /// `@unchecked Sendable`: `offset` is read and changed only under `lock`.
    private final class VirtualTime: @unchecked Sendable {
        private let lock = NSLock()
        private let origin = ContinuousClock.now
        private var offset = Duration.zero
        var now: ContinuousClock.Instant { lock.lock(); defer { lock.unlock() }; return origin + offset }
        func advance(_ duration: Duration) { lock.lock(); offset += duration; lock.unlock() }
    }

    /// A download that stays `.downloading` with no byte arriving is stalled and times out; one whose bytes move is not.
    /// Time is virtual: each poll moves the clock 30 ms, and nothing waits for real.
    func testADownloadStuckInDownloadingTimesOutButOneThatMovesDoesNot() async throws {
        let file = URL(fileURLWithPath: "/Users/reader/Scratch/stuck.bin")
        let time = VirtualTime()
        let polls = OSAllocatedUnfairLock(initialState: 0)
        // Stuck: the state says downloading for ever, the bytes never change.
        do {
            try await SyncFolderIO.waitUntilHere(
                file, within: .milliseconds(300), items: UbiquitousItemStatusProvider(), reachability: .online, pollInterval: .milliseconds(30),
                state: { _ in polls.withLock { $0 += 1; return $0 == 1 ? .notDownloaded : .downloading } }, progress: { _ in 100 },
                now: { time.now }, sleep: { time.advance($0) }
            )
            XCTFail("a stuck download must time out")
        } catch { XCTAssertEqual(error as? SyncProblem, .notDownloaded(device: "Scratch")) }

        // Moving: bytes grow at every look, so the clock restarts, until the file is here (far past the 300 ms limit in virtual time).
        let looks = OSAllocatedUnfairLock(initialState: 0)
        try await SyncFolderIO.waitUntilHere(
            file, within: .milliseconds(300), items: UbiquitousItemStatusProvider(), reachability: .online, pollInterval: .milliseconds(30),
            state: { _ in looks.withLock { $0 += 1; return $0 < 30 ? (($0 == 1) ? .notDownloaded : .downloading) : .downloaded } },
            progress: { _ in Int64(looks.withLock { $0 }) },
            now: { time.now }, sleep: { time.advance($0) }
        )
    }

    /// A file that is `.downloading` before the wait begins (iCloud Drive started it on its own) is waited for by the progress
    /// rule: one that moves slowly finishes, and one that does not move times out.
    func testAFileAlreadyDownloadingIsWaitedForByItsProgress() async throws {
        let file = URL(fileURLWithPath: "/Users/reader/Scratch/started.bin")
        let time = VirtualTime()
        let looks = OSAllocatedUnfairLock(initialState: 0)
        try await SyncFolderIO.waitUntilHere(
            file, within: .milliseconds(300), items: UbiquitousItemStatusProvider(), reachability: .online, pollInterval: .milliseconds(30),
            state: { _ in looks.withLock { $0 += 1; return $0 < 40 ? .downloading : .downloaded } },
            progress: { _ in Int64(looks.withLock { $0 }) },
            now: { time.now }, sleep: { time.advance($0) }
        )
        XCTAssertGreaterThanOrEqual(looks.withLock { $0 }, 40, "it waited past the 300 ms limit, as the bytes kept arriving")

        do {
            try await SyncFolderIO.waitUntilHere(
                file, within: .milliseconds(300), items: UbiquitousItemStatusProvider(), reachability: .online, pollInterval: .milliseconds(30),
                state: { _ in .downloading }, progress: { _ in 5 }, now: { time.now }, sleep: { time.advance($0) }
            )
            XCTFail("a download that never moves must time out")
        } catch { XCTAssertEqual(error as? SyncProblem, .notDownloaded(device: "Scratch")) }
    }

    /// The network going while a download waits is said at once, not at the limit.
    func testGoingOfflineInsideTheWaitIsReportedAtOnce() async throws {
        let file = URL(fileURLWithPath: "/Users/reader/Scratch/stuck.bin")
        let asks = OSAllocatedUnfairLock(initialState: 0)
        let reachability = NetworkReachability(isOnline: { asks.withLock { $0 += 1; return $0 < 3 } })
        do {
            try await SyncFolderIO.waitUntilHere(
                file, within: .seconds(30), items: UbiquitousItemStatusProvider(), reachability: reachability, pollInterval: .milliseconds(10),
                state: { _ in .notDownloaded }, progress: { _ in 1 }
            )
            XCTFail("offline")
        } catch { XCTAssertEqual(error as? SyncProblem, .offline) }
    }

    /// The test seam names a folder only in a Debug build, and a folder inside it counts.
    func testTheSeamFolder() {
        #if DEBUG
        let environment = ["TEXTMOUTH_SYNC_FOLDER": "/Users/reader/Scratch/sync"]
        XCTAssertNotNil(SyncCenter.seamFolder(environment: environment))
        XCTAssertTrue(SyncCenter.isSeamFolder(URL(fileURLWithPath: "/Users/reader/Scratch/sync"), environment: environment))
        XCTAssertTrue(SyncCenter.isSeamFolder(URL(fileURLWithPath: "/Users/reader/Scratch/sync/TextMouth Sync"), environment: environment))
        XCTAssertFalse(SyncCenter.isSeamFolder(URL(fileURLWithPath: "/Users/reader/Scratch/syncing"), environment: environment))
        XCTAssertNil(SyncCenter.seamFolder(environment: [:]))
        XCTAssertFalse(SyncCenter.isSeamFolder(URL(fileURLWithPath: "/Users/reader/Scratch/sync"), environment: [:]))
        #else
        XCTAssertNil(SyncCenter.seamFolder(environment: ["TEXTMOUTH_SYNC_FOLDER": "/x"]), "a Release build never reads it")
        #endif
    }

    /// The upload rule: a folder that carries no sync flags reports nothing.
    func testALocalFileReportsNoUploadState() throws {
        let file = try makeSandboxDirectory("folder-io-upload").appendingPathComponent("a.json")
        try Data("x".utf8).write(to: file)
        XCTAssertEqual(SyncFolderIO.uploadState(of: file, items: UbiquitousItemStatusProvider()), .notReported)
    }
}
