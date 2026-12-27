import Darwin
import Foundation
import os
import TextMouthBase

/// Runs a command-line tool as a child process that a watchdog can kill
/// (B09). Whatever the tool does, a hang or a runaway in it costs the app a
/// child process and never the app itself: on October 14, 2026 Apple's
/// Vorbis decoder spun at 100% CPU inside TextMouth for good, and no
/// in-process call can be stopped once it does.
///
/// Four times a second (`Limits.pollInterval`) the watchdog kills the child, with SIGKILL, when
/// it has run longer than allowed, its resident memory has passed the limit,
/// the file it writes has not grown for too long, or that file has grown
/// past its cap. The child's standard input, output and errors go to the
/// null device unless captured. Each pipe drains while the child runs.
///
/// Four more guards keep a runaway child from outliving its watcher:
/// - the kernel ends a bundled or system helper (SIGXCPU) at its CPU
///   allowance, `ulimit -t`. The installed ffmpeg starts directly, so its
///   CPU time is checked with its resident memory instead;
/// - when the output has a cap, the kernel ends the child (SIGXFSZ) the
///   moment a write would pass it, `ulimit -f`: the watchdog looks only
///   four times a second, and a fast writer can put gigabytes on the disk between two
///   looks. That holds only for a child that writes the file itself (`run`):
///   a streaming run's child writes a pipe, which `ulimit -f` never limits,
///   so there the cap is the watchdog's look at the file the reader writes,
///   each quarter second, and the reader's own count before each block it writes
///   (`FFmpegAudioConverter`);
/// - a tiny reaper shell kills the child as soon as TextMouth's own process
///   is gone, however it went (quit, force-quit, or the memory guard's
///   `_exit`);
/// - `terminateAll()` kills every running child at once, for the app's
///   termination.
/// The watchdog's clock is the monotonic system uptime, so a sleep or a
/// change of the wall clock never ages a healthy child.
enum WatchedProcess {
    /// What the watchdog allows a child.
    struct Limits: Equatable, Sendable {
        /// The longest the child may run, in seconds.
        var maximumSeconds: TimeInterval
        /// The most resident memory the child may hold, in bytes.
        var maximumResidentBytes: Int64
        /// The longest the watched file may go without growing, in seconds.
        var maximumStalledSeconds: TimeInterval
        /// How often the watchdog looks, in seconds: a quarter of a second,
        /// so that a child that grows without bound (FFmpeg asking for memory
        /// at the speed of a decode) is seen well before it has used much
        /// more than its limit. A look is a `proc_pidinfo` call and a file
        /// size.
        var pollInterval: TimeInterval = 0.25
        /// The most processor time the child may use, in seconds.
        /// Nil means four times `maximumSeconds`:
        /// a few cores' work for the whole wall-clock allowance.
        var maximumCPUSeconds: TimeInterval?
        /// The most the watched file may grow to, in bytes. Nil means no cap.
        /// A child whose output passes it is killed (`wroteTooMuch`): a
        /// header that lies about a file's length can make a converter
        /// reserve and write gigabytes the disk does not have.
        var maximumOutputBytes: Int64?

        /// The CPU allowance in force: the explicit one, else four times
        /// `maximumSeconds`.
        var effectiveMaximumCPUSeconds: TimeInterval {
            maximumCPUSeconds ?? maximumSeconds * 4
        }
    }

    /// Why the watchdog killed a child: what the failure that tells of it
    /// holds, for the listener and for the debug log.
    typealias KillReason = StopReason

    /// How a child ended.
    enum Outcome: Equatable, Sendable {
        /// It ended by itself with this exit status (0 is success).
        case exited(status: Int32)
        /// The watchdog killed it, for this reason.
        case killed(KillReason)
        /// It could not be started.
        case couldNotStart
    }

    /// How a child ended, with what `Outcome` leaves out: the signal that
    /// ended it, when one did that the watchdog did not send. `run` and
    /// `runCapturingOutput` report such an end as an exit with the signal's
    /// number, as before; `runStreaming` tells the two apart, so a crashed
    /// helper can be named as one (FMT50).
    struct Ending: Equatable, Sendable {
        /// How it ended, as `run` reports it.
        var outcome: Outcome
        /// The signal that ended it (a crash, or a kill from outside the
        /// watchdog: the reader's own, when it stopped reading); nil when it
        /// exited, was killed by the watchdog, or never started.
        var signal: Int32?
    }

    /// The resident memory of the process `pid` in bytes, or nil when it
    /// cannot be read (it has just ended): one `proc_pidinfo` call.
    static func residentMemory(of pid: pid_t) -> Int64? {
        taskInfo(of: pid).map { Int64($0.pti_resident_size) }
    }

    /// One snapshot gives both resident bytes and processor time.
    private static func taskInfo(of pid: pid_t) -> proc_taskinfo? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        return info
    }

    /// The shell sets a helper's CPU limit. Start an installed program
    /// directly so an invalid executable cannot be interpreted as shell text.
    enum Launch: Sendable {
        case helper(@Sendable (pid_t) -> Int64?)
        case installed

        /// A helper has its own memory reader, which can also record its peak.
        /// An installed program needs both limits checked from the same sample.
        fileprivate func exceededLimit(of pid: pid_t, under limits: Limits) -> KillReason? {
            let memory: Int64?
            var cpu: TimeInterval?
            switch self {
            case .helper(let read):
                memory = read(pid)
            case .installed:
                guard let info = taskInfo(of: pid) else { return nil }
                memory = Int64(info.pti_resident_size)
                cpu = (Double(info.pti_total_user) + Double(info.pti_total_system)) * Self.secondsPerTick
            }
            if let memory, memory > limits.maximumResidentBytes {
                return .usedTooMuchMemory(bytes: limits.maximumResidentBytes)
            }
            if let cpu, cpu > limits.effectiveMaximumCPUSeconds {
                return .usedTooMuchProcessorTime(seconds: limits.effectiveMaximumCPUSeconds)
            }
            return nil
        }

        /// proc_taskinfo gives Mach ticks, whose length depends on the Mac.
        private static let secondsPerTick: TimeInterval = {
            var scale = mach_timebase_info_data_t()
            mach_timebase_info(&scale)
            return Double(scale.numer) / Double(scale.denom) / 1e9
        }()
    }

    /// The size of the file at `url` in bytes, 0 when it is not there yet or
    /// there is no file to watch (nil).
    private static func size(of url: URL?) -> Int64 {
        guard let url else { return 0 }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: - Cancelling, and the children that are running

    /// The child's pid and whether its task was cancelled, under one lock, so
    /// that a cancellation and the child's start can meet in either order and
    /// the child is killed all the same: `cancel()` kills a published pid,
    /// and `publish(_:)` kills at once a pid published after the
    /// cancellation. The kill is injected so a test can drive both orders.
    final class ChildGate: Sendable {
        /// What the lock guards.
        private struct State {
            var pid: pid_t?
            var isCancelled = false
        }

        private let state = OSAllocatedUnfairLock(initialState: State())
        private let kill: @Sendable (pid_t) -> Void

        /// A gate that ends a child with `kill` (SIGKILL by default).
        init(kill: @escaping @Sendable (pid_t) -> Void = { _ = Darwin.kill($0, SIGKILL) }) {
            self.kill = kill
        }

        /// Whether the task has been cancelled.
        var isCancelled: Bool { state.withLock { $0.isCancelled } }

        /// The task was cancelled: remember it, and kill the child when it
        /// is already published. The kill runs inside the lock so it can
        /// never hit a pid that `clear()` has since released.
        func cancel() {
            state.withLock { state in
                state.isCancelled = true
                if let pid = state.pid { kill(pid) }
            }
        }

        /// The child has started as `pid`: publish it and read the flag in
        /// the same critical section, killing the child at once when the
        /// task was cancelled first. Returns whether it was cancelled.
        @discardableResult
        func publish(_ pid: pid_t) -> Bool {
            state.withLock { state in
                state.pid = pid
                if state.isCancelled { kill(pid) }
                return state.isCancelled
            }
        }

        /// The child has ended: a later cancellation must not signal its pid.
        func clear() {
            state.withLock { $0.pid = nil }
        }
    }

    /// Every child that is running, from the moment its pid is published
    /// until it ends, for `terminateAll()`. `Process` is not `Sendable`, so
    /// the lock is the unchecked kind; every access goes through it.
    private static let registry = OSAllocatedUnfairLock<[pid_t: Process]>(uncheckedState: [:])

    /// How many children are running now (for tests).
    static var runningChildCount: Int { registry.withLockUnchecked { $0.count } }

    /// How many children have been launched in this process (for tests).
    /// It only ever grows, so a test can tell that no child started at all,
    /// which `runningChildCount` cannot: a child started and killed at once
    /// leaves it as it was.
    static var launchCount: Int { launches.withLock { $0 } }

    /// Backs `launchCount`: each child is counted as it is registered. An
    /// `Int` is `Sendable`, so the lock is the checked kind.
    private static let launches = OSAllocatedUnfairLock(initialState: 0)

    /// Kills every running child with SIGKILL, checking first that it still
    /// runs. Callable from any thread; takes only a short lock and never
    /// waits for a child: the app's termination calls it.
    static func terminateAll() {
        registry.withLockUnchecked { children in
            for (pid, process) in children where process.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }

    // MARK: - The reaper

    /// The reaper's script: `$1` is the pid whose death kills the tool, `$2`
    /// the tool's pid. It ends by itself when the tool has ended.
    private static let reaperScript = """
    while kill -0 "$2" 2>/dev/null; do
        if ! kill -0 "$1" 2>/dev/null; then
            kill -9 "$2" 2>/dev/null
            exit 0
        fi
        sleep 1
    done
    """ // l10n: no (a shell script, never shown)

    /// Starts a shell that kills `child` as soon as `parent` is gone, so a
    /// runaway tool dies with TextMouth however TextMouth ends. It ends by
    /// itself when the child ends first. Nil when it could not start, which
    /// is not an error for the run it guards. `parent` is TextMouth's own
    /// pid except in tests.
    static func startReaper(watching child: pid_t, parent: pid_t = getpid()) -> Process? {
        let reaper = Process()
        reaper.executableURL = URL(fileURLWithPath: "/bin/sh")
        reaper.arguments = ["-c", reaperScript, "sh", String(parent), String(child)]
        reaper.standardInput = FileHandle.nullDevice
        reaper.standardOutput = FileHandle.nullDevice
        reaper.standardError = FileHandle.nullDevice
        do {
            try reaper.run()
        } catch {
            return nil
        }
        return reaper
    }

    // MARK: - Running

    /// Whether `path` is an executable file, including a link to one.
    /// A searchable directory alone passes the executable check.
    static func canExecute(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.isExecutableFile(atPath: path)
            && FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
    }

    /// The whole seconds `ulimit -t` is given for `seconds` of processor
    /// time: rounded up, at least 1, and clamped so a huge limit cannot
    /// overflow.
    private static func cpuSecondsForShell(_ seconds: TimeInterval) -> Int {
        Int(min(max(seconds.rounded(.up), 1), 1_000_000_000))
    }

    /// What `ulimit -f` is given for an output cap of `bytes`: whole
    /// kilobytes (the unit of `/bin/sh`'s `ulimit -f`, measured: 3 stops a
    /// writer at 3,072 bytes), rounded up, at least 1; "unlimited" without a
    /// cap. A cap above a petabyte is given as a petabyte: the shell refuses
    /// a number whose bytes overflow, and the child could not start.
    static func fileSizeLimitForShell(_ bytes: Int64?) -> String {
        guard let requested = bytes else { return "unlimited" }
        let bytes = min(requested, 1 << 50)
        let kilobyte: Int64 = 1_024
        return String(max(1, bytes / kilobyte + (bytes % kilobyte > 0 ? 1 : 0)))
    }

    /// Runs `executable` with `arguments` and waits for it, off the main
    /// thread, under `limits`, watching the growth of the file `output`.
    /// - Parameters:
    ///   - residentMemory: How the watchdog reads a child's memory; tests
    ///     replace it.
    ///   - uptime: The watchdog's clock, in seconds, which must never run
    ///     backwards (the system uptime); tests replace it.
    /// - Throws: `CancellationError` when the task is cancelled, which kills
    ///   the child; a task already cancelled starts no child.
    static func run(
        _ executable: URL,
        arguments: [String],
        watching output: URL,
        limits: Limits,
        residentMemory: @escaping @Sendable (pid_t) -> Int64? = WatchedProcess.residentMemory(of:),
        uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) async throws -> Outcome {
        try await runWatched(
            executable, arguments: arguments, watching: output,
            launch: .helper(residentMemory), limits: limits, uptime: uptime
        ).outcome
    }

    /// Runs `executable` as `run` does, and keeps what the child prints
    /// (FMT09): its standard output goes to a new hidden file,
    /// `.<UUID>.watched-output`, in the temporary directory, which the
    /// watchdog watches. The file is removed however the run ends: an exit, a
    /// kill, a failure to start, or a cancellation.
    ///
    /// Output is not progress here: a child that prints without end must
    /// still end at its time limit, and one that prints only when it ends
    /// (afinfo) must not be killed for being silent, so the stall clock runs
    /// from the child's start whatever it prints.
    /// - Parameters:
    ///   - maximumOutputBytes: How much of the output is returned, and the
    ///     most the file may grow to: a child that writes more is killed
    ///     (`wroteTooMuch`) and the bytes up to the cap are still returned.
    ///   - outputFolder: Where the hidden file is made: the temporary
    ///     directory, unless a test gives its own.
    /// - Returns: How the child ended, and the first `maximumOutputBytes`
    ///   bytes it printed (empty when it printed nothing or never started).
    /// - Throws: `CancellationError`, as `run` does.
    static func runCapturingOutput(
        _ executable: URL,
        arguments: [String],
        limits: Limits,
        maximumOutputBytes: Int = 1 << 20,
        outputFolder: URL = FileManager.default.temporaryDirectory,
        residentMemory: @escaping @Sendable (pid_t) -> Int64? = WatchedProcess.residentMemory(of:),
        uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) async throws -> (outcome: Outcome, output: Data) {
        let file = outputFolder.appendingPathComponent(".\(UUID().uuidString)\(outputFileSuffix)")
        guard FileManager.default.createFile(atPath: file.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: file)
        else {
            // No place to put the output: the child is not started.
            try? FileManager.default.removeItem(at: file)
            return (.couldNotStart, Data())
        }
        // However the run ends, the file goes (the handle first closes).
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: file)
        }
        // The file itself is capped at the number of bytes that come back.
        var cappedLimits = limits
        cappedLimits.maximumOutputBytes = min(limits.maximumOutputBytes ?? .max, Int64(maximumOutputBytes))
        let outcome = try await runWatched(
            executable, arguments: arguments, watching: file, standardOutput: handle,
            launch: .helper(residentMemory), limits: cappedLimits, uptime: uptime
        ).outcome
        return (outcome, firstBytes(of: file, upTo: maximumOutputBytes))
    }

    /// What every captured-output file's name ends with (the launch sweeps
    /// look for it).
    static let outputFileSuffix = ".watched-output"

    /// The first `count` bytes of the file at `url`; empty when it cannot be
    /// read.
    private static func firstBytes(of url: URL, upTo count: Int) -> Data {
        guard count > 0, let reader = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? reader.close() }
        return (try? reader.read(upToCount: count)) ?? Data()
    }

    /// Runs the child under the watchdog. Growth of its output file resets
    /// the stall clock, except when that file captures standard output.
    /// For an installed program keep the first 64 KiB of standard error.
    static func runWatched(
        _ executable: URL,
        arguments: [String],
        watching output: URL,
        standardOutput: FileHandle? = nil,
        launch: Launch,
        limits: Limits,
        uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) async throws -> (outcome: Outcome, errors: Data) {
        try Task.checkCancellation()
        let pipe: Pipe? = if case .installed = launch { Pipe() } else { nil }
        let reader = pipe.map { PipeReader($0.fileHandleForReading) }
        let writeEnd = pipe?.fileHandleForWriting
        let gate = ChildGate()
        return try await withTaskCancellationHandler {
            async let ended: Ending = withCheckedContinuation { continuation in
                DispatchQueue.global(qos: reader != nil ? .userInitiated : .utility).async {
                    let ending = watch(
                        executable, arguments: arguments, output: output,
                        standardOutput: standardOutput, standardError: writeEnd,
                        closingAfterLaunch: writeEnd, progress: nil,
                        outputIsProgress: standardOutput == nil, limits: limits,
                        launch: launch, uptime: uptime, gate: gate
                    )
                    reader?.childEnded()
                    continuation.resume(returning: ending)
                }
            }
            let errors = await reader?.readErrors() ?? Data()
            let ending = await ended
            try Task.checkCancellation()
            return (ending.outcome, errors)
        } onCancel: {
            gate.cancel()
            reader?.childEnded()
        }
    }

    /// Starts the child and watches it until it ends or is killed; blocks
    /// its thread, so call it on a background queue.
    ///
    /// The installed ffmpeg starts directly. For other tools `/bin/sh` sets
    /// the CPU and file-size limits and replaces itself with the tool
    /// (`exec`). Either way we measure and kill the tool's own pid.
    ///
    /// - Parameters:
    ///   - closingAfterLaunch: this process's copy of a pipe's write end that
    ///     captures output or errors, closed exactly once, as soon as the child
    ///     holds its own (or when it never starts), so that the pipe's reader
    ///     sees its end when the child's ends.
    ///   - progress: what the stall clock follows, when given (the bytes read
    ///     from the child's pipe): it runs from the child's start and is reset
    ///     whenever this grows. The output file's size is the progress
    ///     otherwise, and the output cap is that file's either way.
    private static func watch(
        _ executable: URL,
        arguments: [String],
        output: URL?,
        standardOutput: FileHandle?,
        standardError: FileHandle? = nil,
        closingAfterLaunch: FileHandle?,
        progress: (@Sendable () -> Int64)?,
        outputIsProgress: Bool,
        limits: Limits,
        launch: Launch,
        uptime: @Sendable () -> TimeInterval,
        gate: ChildGate
    ) -> Ending {
        // A tool that cannot run, or a task cancelled already, starts nothing.
        guard canExecute(executable.path), !gate.isCancelled else {
            try? closingAfterLaunch?.close()
            return Ending(outcome: .couldNotStart)
        }
        let maximumCPU = limits.effectiveMaximumCPUSeconds
        let process = Process()
        switch launch {
        case .installed:
            // Let Process report a missing interpreter as a launch failure.
            process.executableURL = executable
            process.arguments = arguments
        case .helper:
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [
                "-c", "ulimit -t \"$1\" || exit 126; ulimit -f \"$2\" || exit 126; shift 2; exec \"$@\"", "sh",
                String(cpuSecondsForShell(maximumCPU)), fileSizeLimitForShell(limits.maximumOutputBytes),
                executable.path,
            ] + arguments
        }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = standardOutput ?? FileHandle.nullDevice
        process.standardError = standardError ?? FileHandle.nullDevice
        // Signalled as the child ends, so the loop below wakes at once.
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do {
            try process.run()
        } catch {
            try? closingAfterLaunch?.close()
            return Ending(outcome: .couldNotStart)
        }
        // The child holds its own copy of the pipe's write end now: this
        // process's copy goes, or the reader would never see the pipe's end.
        try? closingAfterLaunch?.close()
        let pid = process.processIdentifier
        // One memory reading the moment the child exists, before anything
        // else is started (Q15). The loop below reads only after the first
        // wait, and starting the reaper takes several milliseconds, so a
        // child that ends within them (a table's check on a small table)
        // would otherwise end with no reading at all, and a measured run
        // would record a peak of 0. The reading is kept by the caller's
        // `residentMemory`; the limit is judged by the loop's own readings.
        if case .helper(let read) = launch { _ = read(pid) }
        // Registered and published together: a cancellation that came first
        // kills the child now, one that comes later finds the pid. It is
        // counted as it is registered (`launchCount`).
        registry.withLockUnchecked { $0[pid] = process }
        launches.withLock { $0 += 1 }
        gate.publish(pid)
        // The reaper kills the child if TextMouth dies before this watch ends.
        let reaper = startReaper(watching: pid)
        defer {
            gate.clear()
            registry.withLockUnchecked { _ = $0.removeValue(forKey: pid) }
            // However the child ended, the reaper has nothing left to do.
            if let reaper, reaper.isRunning { reaper.terminate() } // quit-ok: ends a helper Process, not TextMouth
        }

        let started = uptime()
        var lastProgress = progress?() ?? size(of: output)
        var lastGrowth = started
        while ended.wait(timeout: .now() + limits.pollInterval) == .timedOut {
            let now = uptime()
            let reason: KillReason?
            let currentSize = size(of: output)
            // The progress is the output file's size unless the caller gives
            // its own measure; it counts only when the caller says so.
            let currentProgress = progress?() ?? currentSize
            if currentProgress > lastProgress {
                lastProgress = currentProgress
                if outputIsProgress { lastGrowth = now }
            }
            if now - started > limits.maximumSeconds {
                reason = .tookTooLong(seconds: limits.maximumSeconds)
            } else if let exceeded = launch.exceededLimit(of: pid, under: limits) {
                reason = exceeded
            } else if let cap = limits.maximumOutputBytes, currentSize > cap {
                reason = .wroteTooMuch(bytes: cap)
            } else if now - lastGrowth > limits.maximumStalledSeconds {
                reason = .madeNoProgress(seconds: limits.maximumStalledSeconds)
            } else {
                reason = nil
            }
            if let reason {
                kill(pid, SIGKILL)
                // SIGKILL cannot be caught; wait for the system to reap it.
                _ = ended.wait(timeout: .now() + 10)
                return Ending(outcome: .killed(reason))
            }
        }
        // The kernel's own limits ended it: say so rather than "exited".
        if process.terminationReason == .uncaughtSignal {
            if process.terminationStatus == SIGXCPU {
                return Ending(outcome: .killed(.usedTooMuchProcessorTime(seconds: maximumCPU)))
            }
            if process.terminationStatus == SIGXFSZ, let cap = limits.maximumOutputBytes {
                return Ending(outcome: .killed(.wroteTooMuch(bytes: cap)))
            }
            // Any other signal: reported as the exit it always was, and named.
            return Ending(outcome: .exited(status: process.terminationStatus), signal: process.terminationStatus)
        }
        return Ending(outcome: .exited(status: process.terminationStatus))
    }

    // MARK: - Reading a child's output while it runs

    /// The reading end of a child's pipe for its errors or its standard
    /// output (FMT50: the FFmpeg helper's stream of samples,
    /// which can be gigabytes, so it is never written to a file). It reads on
    /// a queue of its own, never on Swift's cooperative threads, and counts
    /// what it reads, which the stall clock follows for standard output.
    ///
    /// Its reads end at the pipe's end (every writer gone), and also once the
    /// child has ended and nothing is left to read, or the run was stopped:
    /// no other process can then hold the pipe open and keep a read waiting.
    final class PipeReader: Sendable {
        /// What the lock guards.
        private struct State {
            var bytesRead: Int64 = 0
            var childEnded = false
        }

        /// How long one wait for the pipe lasts before the flags are looked
        /// at again, in milliseconds.
        static let pollMilliseconds: Int32 = 100

        /// The pipe's reading end, which this reader keeps open.
        private let handle: FileHandle
        /// The queue the blocking reads run on, one at a time.
        private let queue = DispatchQueue(label: "WatchedProcess.PipeReader", qos: .utility)
        private let state = OSAllocatedUnfairLock(initialState: State())

        /// A reader of the pipe whose reading end is `handle`.
        init(_ handle: FileHandle) {
            self.handle = handle
        }

        /// How many bytes have been read so far.
        var bytesRead: Int64 { state.withLock { $0.bytesRead } }

        /// The child has ended, or the run was stopped: once the pipe holds
        /// nothing more, reads give the end.
        func childEnded() {
            state.withLock { $0.childEnded = true }
        }

        /// Keep the start of a refusal. Drain the rest so a long diagnostic
        /// cannot block the child. Once it exits, no other writer can keep
        /// the reader here beyond the cap.
        fileprivate func readErrors() async -> Data {
            let limit = 64 * 1_024
            var errors = Data()
            while errors.count < limit || !state.withLock({ $0.childEnded }) {
                guard let bytes = try? await read(upTo: limit), !bytes.isEmpty else { break }
                errors.append(contentsOf: bytes.prefix(limit - errors.count))
            }
            return errors
        }

        /// The next bytes in the pipe, at most `count` (at least 1); empty at
        /// the end.
        /// - Throws: `POSIXError` when reading fails.
        func read(upTo count: Int) async throws -> [UInt8] {
            let wanted = max(count, 1)
            return try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Result { try self.readWaiting(upTo: wanted) })
                }
            }
        }

        /// `read(upTo:)`'s work, blocking its thread: waits (`poll`) for the
        /// pipe to hold bytes or end, looking at the flags between waits. The
        /// bytes are read straight into the array returned, never zeroed
        /// first: a pipe gives far less than is asked at a time, and a
        /// stream of samples is gigabytes.
        private func readWaiting(upTo count: Int) throws -> [UInt8] {
            let descriptor = handle.fileDescriptor
            while true {
                var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                let ready = poll(&waiting, 1, Self.pollMilliseconds)
                if ready > 0 {
                    var failure: Int32 = 0
                    let bytes = [UInt8](unsafeUninitializedCapacity: count) { buffer, initialized in
                        let got = Darwin.read(descriptor, buffer.baseAddress, count)
                        failure = got < 0 ? errno : 0
                        initialized = max(got, 0)
                    }
                    if !bytes.isEmpty {
                        state.withLock { $0.bytesRead += Int64(bytes.count) }
                        return bytes
                    }
                    if failure == 0 { return [] }
                    if failure == EINTR || failure == EAGAIN { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
                }
                if ready == 0 {
                    // Nothing waits in the pipe: once the child has ended, nothing will.
                    if state.withLock({ $0.childEnded }) { return [] }
                    continue
                }
                if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
        }
    }

    /// How long a child run by `runStreaming` may keep running after its
    /// reader has returned, in seconds: a helper that has written all it has
    /// ends in a few milliseconds, so this is generous.
    static let defaultEndGraceSeconds: TimeInterval = 2

    /// Runs `executable` as `run` does, with its standard output a pipe that
    /// `read` reads while it runs (FMT50: the FFmpeg helper's stream, which
    /// the import writes into an .m4a as it comes). The watchdog's stall
    /// clock follows the bytes read from the pipe; its output cap follows
    /// the file `output`, which `read` writes, when there is one (a probe
    /// writes none), as the watchdog's look at it, four times a second. The
    /// kernel's file-size limit (`ulimit -f`) never applies here: the child
    /// writes a pipe, not that file, so a reader that writes a file fast
    /// checks the cap itself, as `FFmpegAudioConverter` does. When `read`
    /// fails, the child is killed at once. A crash is told from an exit
    /// (`Ending.signal`).
    ///
    /// A reader that returns has all it wants (the FFmpeg import returns once
    /// it has read and checked the stream's END record): the child then has
    /// `endGraceSeconds` to end by itself, and is killed when it does not.
    /// That kill is not the watchdog's: its `Ending` is a SIGKILL signal,
    /// never `.killed`, so a helper that hangs after a whole stream costs
    /// the import nothing, where only the stall limit (a minute) would have
    /// ended it, as a failure.
    /// - Parameter endGraceSeconds: how long a child may keep running after
    ///   `read` has returned, in seconds.
    /// - Returns: How the child ended, and what `read` returned or threw.
    /// - Throws: `CancellationError` when the task is cancelled, which kills
    ///   the child; a task already cancelled starts no child.
    static func runStreaming<Value: Sendable>(
        _ executable: URL,
        arguments: [String],
        watching output: URL?,
        limits: Limits,
        residentMemory: @escaping @Sendable (pid_t) -> Int64? = WatchedProcess.residentMemory(of:),
        uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        endGraceSeconds: TimeInterval = WatchedProcess.defaultEndGraceSeconds,
        reading read: (PipeReader) async throws -> Value
    ) async throws -> (ending: Ending, read: Result<Value, any Error>) {
        try Task.checkCancellation()
        let pipe = Pipe()
        let writeEnd = pipe.fileHandleForWriting
        let reader = PipeReader(pipe.fileHandleForReading)
        let gate = ChildGate()
        return try await withTaskCancellationHandler {
            async let ended: Ending = withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    let ending = watch(
                        executable, arguments: arguments, output: output,
                        standardOutput: writeEnd, closingAfterLaunch: writeEnd, progress: { reader.bytesRead },
                        outputIsProgress: true, limits: limits,
                        launch: .helper(residentMemory), uptime: uptime, gate: gate
                    )
                    reader.childEnded()
                    continuation.resume(returning: ending)
                }
            }
            let result: Result<Value, any Error>
            do {
                result = .success(try await read(reader))
            } catch {
                result = .failure(error)
            }
            // A reader that gave up leaves a child that may still be writing:
            // it is killed, rather than left to stall until the watchdog.
            // One that returned has all it wants: the child has the grace to
            // end by itself, then it is killed (not the watchdog's kill, so
            // no failure) instead of waiting out the stall limit.
            var endsTheChild: Task<Void, Never>?
            switch result {
            case .failure:
                gate.cancel()
            case .success:
                endsTheChild = Task {
                    try? await Task.sleep(for: .seconds(endGraceSeconds))
                    if !Task.isCancelled { gate.cancel() }
                }
            }
            let ending = await ended
            endsTheChild?.cancel()
            try Task.checkCancellation()
            return (ending, result)
        } onCancel: {
            gate.cancel()
            reader.childEnded()
        }
    }
}
