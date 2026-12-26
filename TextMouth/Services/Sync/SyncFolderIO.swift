import Foundation
import os
import TextMouthBase
import TextMouthFeeds

// MARK: - The Folder's File Work, Shared by Both Platforms (FR43)

/// What both platforms' folder accesses do alike (the Mac's `PlainSyncFolderAccess` and the iPhone's): files
/// staged whole under a hidden name and moved in, reads and copies through `NSFileCoordinator`, each on a thread
/// of its own at its caller's QoS and cancelled at a limit as `.folderBusy` (B54), the wait for a file to
/// download, the upload rule, and the sweep of leftovers. One copy, so the two never differ (R2, R4).
enum SyncFolderIO {
    // MARK: Where a folder has gone

    /// Whether `url` is in a trash: a path through `.Trash`, or the iPhone's Recently Deleted. A folder deleted in
    /// Finder or Files moves there and its bookmark follows, so the folder is treated as missing.
    static func isDeleted(_ url: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents
        return parts.contains(".Trash") || parts.contains("Recently Deleted") || parts.contains(".Trashes")
    }

    // MARK: Coordination

    /// How long one coordinated call may take before it is cancelled, in seconds (R2).
    static let coordinationLimit: TimeInterval = 30

    /// A limit in seconds.
    static func seconds(of limit: Duration) -> TimeInterval {
        Double(limit.components.seconds) + Double(limit.components.attoseconds) / 1e18
    }

    // MARK: A thread of its own for each call (B54)

    /// The quality of service of the calling thread, which the work it waits for runs at; `.default` for a thread
    /// that has none of its own.
    static func callerQoS() -> DispatchQoS.QoSClass {
        let qos = DispatchQoS.QoSClass(rawValue: qos_class_self()) ?? .default
        return qos == .unspecified ? .default : qos
    }

    /// Runs `work` on a serial queue of its own at `qos`.
    ///
    /// Until B54, every coordinated call ran on one shared concurrent queue at utility QoS, while its caller waited
    /// at a higher QoS on a semaphore, which lends the waited-on work no priority (B39). GCD starts such a queue's
    /// work only while the process has a core to spare at that QoS and its pool of such threads is not full, so a
    /// busy process held calls back: on GitHub's iPhone simulator a test's coordinated write began 53 seconds after
    /// it was queued, its 30-second limit long gone. A serial queue is given a thread at once, whatever else the
    /// process is doing, and at the caller's QoS the call is never passed over for lesser work.
    static func runDetached(at qos: DispatchQoS.QoSClass, _ work: @escaping @Sendable () -> Void) {
        DispatchQueue(label: "com.textmouth.sync-coordination", qos: DispatchQoS(qosClass: qos, relativePriority: 0)).async(execute: work)
    }

    /// Runs the blocking `work` (a coordinated call, or a write that makes one) on a thread of its own at the
    /// calling task's QoS and awaits it, so a stuck iCloud Drive call holds neither an actor nor a cooperative
    /// thread for the limit it may take (R2).
    static func awaitDetached<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let qos = callerQoS()
        return try await withCheckedThrowingContinuation { continuation in
            runDetached(at: qos) { continuation.resume(with: Result { try work() }) }
        }
    }

    // MARK: Coordinated calls

    /// One coordinated call and its caller's wait: the coordinator the caller cancels at the limit, and where the
    /// call stands, so that a body whose turn comes after its caller gave up never runs (B54).
    ///
    /// `@unchecked Sendable`: `coordinator` is set once, before the call starts, and `NSFileCoordinator.cancel()`
    /// is documented as callable from any thread; `stage` is read and changed only under its own lock.
    private final class CoordinatedCall<T: Sendable>: @unchecked Sendable {
        /// Where the call stands: waiting for its coordination, running its body, given up by its caller, or ended.
        enum Stage: Sendable { case waiting, accessing, abandoned, ended(Result<T, Error>) }

        let coordinator = NSFileCoordinator(filePresenter: nil)
        private let stage = OSAllocatedUnfairLock<Stage>(initialState: .waiting)
        private let endSignal = DispatchSemaphore(value: 0)

        /// Marks the body as begun; false when the caller has given up, so the body must not touch the file.
        func begin() -> Bool {
            stage.withLock { stage in
                guard case .waiting = stage else { return false }
                stage = .accessing
                return true
            }
        }

        /// Ends the call with `result` and wakes its caller; only the first end counts, and none after the caller
        /// gave up.
        func end(_ result: Result<T, Error>) {
            let first = stage.withLock { stage in
                switch stage {
                case .waiting, .accessing:
                    stage = .ended(result)
                    return true
                case .abandoned, .ended:
                    return false
                }
            }
            if first { endSignal.signal() }
        }

        /// Waits for the call's result at most `limit` seconds. At the limit, a call whose body has not begun is
        /// given up and its coordinator cancelled, so its body never runs; it is `.folderBusy`, what it is, never a
        /// download. A body that has begun is changing the file already, so its outcome is waited for one more
        /// limit, then given up the same way.
        func result(within limit: TimeInterval) throws -> T {
            if endSignal.wait(timeout: .now() + limit) == .timedOut {
                // Not begun: given up now. Begun: one more limit for the body to end.
                let gaveUp = giveUpUnlessBegun()
                if gaveUp || endSignal.wait(timeout: .now() + limit) == .timedOut {
                    coordinator.cancel()
                    throw SyncProblem.folderBusy
                }
            }
            guard case .ended(let result) = stage.withLock({ $0 }) else { throw SyncProblem.folderBusy }
            return try result.get()
        }

        /// Gives the call up if its body has not begun; true when it was given up.
        private func giveUpUnlessBegun() -> Bool {
            stage.withLock { stage in
                guard case .waiting = stage else { return false }
                stage = .abandoned
                return true
            }
        }
    }

    /// Runs `body` on the URL that `coordinate` grants, on a thread of its own at the caller's QoS, and waits
    /// for it at most `limit` seconds (`CoordinatedCall.result(within:)`). A coordination that ends without running
    /// the body ends with its error, or without one as `.folderBusy`: nothing was read, so nothing can be called damaged
    /// (FU94). Not private, so a test can pass a `coordinate` of its own.
    static func run<T: Sendable>(
        within limit: TimeInterval,
        _ body: @escaping @Sendable (URL) throws -> T,
        coordinate: @escaping @Sendable (NSFileCoordinator, NSErrorPointer, (URL) -> Void) -> Void
    ) throws -> T {
        let call = CoordinatedCall<T>()
        runDetached(at: callerQoS()) {
            var failure: NSError?
            coordinate(call.coordinator, &failure) { accessed in
                guard call.begin() else { return }
                call.end(Result { try body(accessed) })
            }
            call.end(.failure((failure as Error?) ?? SyncProblem.folderBusy))
        }
        return try call.result(within: limit)
    }

    /// Runs `body` with `url` coordinated for reading, so iCloud Drive's copy is not read mid-change.
    static func coordinated<T: Sendable>(
        reading url: URL, within limit: TimeInterval = coordinationLimit, _ body: @escaping @Sendable (URL) throws -> T
    ) throws -> T {
        try run(within: limit, body) { coordinator, error, accessor in
            coordinator.coordinate(readingItemAt: url, options: [.withoutChanges], error: error, byAccessor: accessor)
        }
    }

    /// Runs `body` with `url` coordinated for writing.
    static func coordinated<T: Sendable>(
        writing url: URL, replacing: Bool, within limit: TimeInterval = coordinationLimit, _ body: @escaping @Sendable (URL) throws -> T
    ) throws -> T {
        try run(within: limit, body) { coordinator, error, accessor in
            coordinator.coordinate(writingItemAt: url, options: replacing ? [.forReplacing] : [], error: error, byAccessor: accessor)
        }
    }

    // MARK: Staged writes

    /// Makes the file at `file` whole under a hidden `.partial-<uuid>` name beside it, then moves it in, so a
    /// crash or an app ended mid-copy never leaves a half file under its final name, nor a power cut one without its
    /// bytes: nothing would ever write a blob again whose name is there (B174). A file already there is `.exists`
    /// unless `replacing`.
    static func stagedPlace(at file: URL, replacing: Bool, _ make: (URL) throws -> Void) throws {
        let fileManager = FileManager.default
        if !replacing, fileManager.fileExists(atPath: file.path) { throw SyncProblem.exists }
        try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let staged = file.deletingLastPathComponent().appendingPathComponent(".partial-" + UUID().uuidString.lowercased())
        do {
            // A copy can run out of room partway through. Clean up that file just as for a failed flush.
            try make(staged)
            try SavedFile.flushAllToDisk(at: staged)
            try coordinated(writing: file, replacing: replacing) { destination in
                let fileManager = FileManager.default
                if replacing {
                    if fileManager.fileExists(atPath: destination.path) {
                        _ = try fileManager.replaceItemAt(destination, withItemAt: staged)
                    } else {
                        try fileManager.moveItem(at: staged, to: destination)
                    }
                } else {
                    // `moveItem` never goes over a file: a second writer finds the name taken.
                    try fileManager.moveItem(at: staged, to: destination)
                }
            }
        } catch {
            try? fileManager.removeItem(at: staged)
            if !replacing, fileManager.fileExists(atPath: file.path) { throw SyncProblem.exists }
            throw error
        }
    }

    /// Removes the hidden half-made files a crash left in `folder` (one level), older than `age` seconds. It downloads nothing.
    static func sweepPartialFiles(in folder: URL, olderThan age: TimeInterval) {
        let fileManager = FileManager.default
        guard let names = DatalessFiles.withoutDownloading({ try? fileManager.contentsOfDirectory(atPath: folder.path) }) else { return }
        for name in names where name.hasPrefix(".partial-") {
            let url = folder.appendingPathComponent(name)
            // Not the content's date: a copy has that of the file it copies, so one being made now could look years old (FU87).
            let changed = (try? url.resourceValues(forKeys: [.attributeModificationDateKey]))?.attributeModificationDate ?? Date()
            // A file still being written is not a leftover.
            if Date().timeIntervalSince(changed) >= age { try? fileManager.removeItem(at: url) }
        }
    }

    // MARK: Waiting for a download

    /// Waits within `limit` until `file` is on this device, asking iCloud Drive for it once. `.offline` at once
    /// when the network is gone; `.notDownloaded` once the file has stalled for `limit`: the limit counts only
    /// time spent not downloading, so a long track that is arriving is never cancelled.
    ///
    /// "Stalled" means no progress: the clock restarts only when the bytes that have arrived change, not whenever
    /// the state says `.downloading`, so a download stuck in that state still times out. `progress` and `state`
    /// are the file system's by default; a test passes its own.
    static func waitUntilHere(
        _ file: URL, within limit: Duration, items: UbiquitousItemStatusProvider, reachability: NetworkReachability, pollInterval: Duration,
        state: ((URL) -> CloudItemState)? = nil, progress: ((URL) -> Int64?)? = nil,
        now: (() -> ContinuousClock.Instant)? = nil, sleep: ((Duration) async throws -> Void)? = nil
    ) async throws {
        let stateOf = state ?? { items.status(of: $0).state }
        let progressOf = progress ?? { SyncFolderIO.allocatedBytes(of: $0) }
        let nowInstant = now ?? { ContinuousClock.now }
        let pause = sleep ?? { try await Task.sleep(for: $0) }
        // A file iCloud Drive is fetching already (it started on its own) is waited for by the same rule as one this call
        // asks for: its progress, not the time since the call. Only a file that is here, or none, returns at once.
        let starting = stateOf(file)
        guard starting == .notDownloaded || starting == .downloading else { return }
        guard reachability.isOnline() else { throw SyncProblem.offline }
        if starting == .notDownloaded { try? items.requestDownload(of: file) }
        var started = nowInstant()
        var seen = progressOf(file)
        while true {
            let now = stateOf(file)
            if now != .notDownloaded, now != .downloading { return }
            try Task.checkCancellation()
            // The network may go while a download waits: the caller is told at once, not at the limit.
            guard reachability.isOnline() else { throw SyncProblem.offline }
            let bytes = progressOf(file)
            if bytes != seen {
                seen = bytes
                started = nowInstant()
            }
            if started.duration(to: nowInstant()) >= limit {
                throw SyncProblem.notDownloaded(device: file.deletingLastPathComponent().lastPathComponent)
            }
            try await pause(pollInterval)
        }
    }

    /// The bytes of `file` that have arrived on this device, as the file system allocates them. Asked through a new
    /// `URL` each time: one that was asked before, off the main thread, goes on giving its first answer.
    static func allocatedBytes(of file: URL) -> Int64? {
        let fresh = URL(fileURLWithPath: file.path)
        return (try? fresh.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize.map(Int64.init)
    }

    /// Reads `file` whole, after waiting for it to be here, on a thread of its own.
    static func read(
        _ file: URL, within limit: Duration, items: UbiquitousItemStatusProvider, reachability: NetworkReachability, pollInterval: Duration
    ) async throws -> Data {
        try await waitUntilHere(file, within: limit, items: items, reachability: reachability, pollInterval: pollInterval)
        let seconds = seconds(of: limit)
        return try await awaitDetached { try coordinated(reading: file, within: seconds) { try Data(contentsOf: $0) } }
    }

    /// Copies `file` to `destination` (a clone where the volume allows, so a large blob is never in memory),
    /// after waiting for it to be here.
    static func copyOut(
        _ file: URL, to destination: URL, within limit: Duration, items: UbiquitousItemStatusProvider, reachability: NetworkReachability, pollInterval: Duration
    ) async throws {
        try await waitUntilHere(file, within: limit, items: items, reachability: reachability, pollInterval: pollInterval)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let seconds = seconds(of: limit)
        try await awaitDetached { try coordinated(reading: file, within: seconds) { try FileManager.default.copyItem(at: $0, to: destination) } }
    }

    // MARK: The upload rule

    /// What iCloud Drive says of a file's upload, in the seam's words. A folder that carries no sync flags
    /// reports nothing at all. Where it does report, a missing upload flag means the file has not uploaded yet,
    /// and a quota refusal is the one failure told apart: the drive is full. Any other error is an upload that
    /// is not done (`.uploading`), never read as offline.
    static func uploadState(of file: URL, items: UbiquitousItemStatusProvider) -> SyncUploadState {
        let flagged = items.flaggedStatus(of: file)
        guard flagged.carriesSyncFlags else { return .notReported }
        guard flagged.status.isUploadReported else { return .uploading }
        if flagged.status.isUploaded { return .uploaded }
        let error = (try? file.resourceValues(forKeys: [.ubiquitousItemUploadingErrorKey]))?.ubiquitousItemUploadingError
        if let error, (error as NSError).code == CocoaError.Code.ubiquitousFileNotUploadedDueToQuota.rawValue {
            return .failed(.outOfSpace)
        }
        return .uploading
    }
}
