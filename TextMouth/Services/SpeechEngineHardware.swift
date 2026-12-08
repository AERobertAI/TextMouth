import AVFoundation
import os

// MARK: - The Hardware

/// What the speech engine asks of the audio hardware: every call into
/// `AVAudioEngine` and the nodes rendered speech plays through. They are
/// made on the engine's own serial queue (`SpeechEngineQueue`), one at a
/// time, and never on the main thread (B48).
///
/// ## Why none of these calls is made on the main thread (the audit of B48)
///
/// On December 3, 2026, macOS's audio output stuck as the AirPods went
/// away: the speech engine's output unit switched to a virtual device that
/// answered no request for 30 seconds at a time. A Play then ran the
/// resume's engine calls on the main thread, and the window froze until
/// TextMouth was force quit. Before this change the Mac's playback paths
/// made these calls on the main thread:
///
/// - Play (a switch to rendered audio, a chapter rendered ahead): building
///   the graph (`AVAudioEngine()`, `attach`, `connect` to `mainMixerNode`;
///   142 ms, or 2.5 s with the audio system cold, PERF08), connecting the
///   nodes again, `isRunning`, `start()`, the mixer's volume, and, through
///   the feeder's `queue.sync`, the player node's `stop`, `reset`,
///   `scheduleBuffer`, and `play`.
/// - Pause: the player node's `lastRenderTime` and `playerTime(forNodeTime:)`,
///   then its `pause()`, through `queue.sync`.
/// - Resume: the node's times (`currentCharOffset()`), `isRunning`, `start()`,
///   the mixer's volume, and the node's `play()`.
/// - Seek: the node's `stop`, `reset`, `scheduleBuffer`, and `play`.
/// - Stop, a chapter change, and a voice change: the node's `stop()`,
///   `isRunning`, and the engine's `stop()`.
/// - The sleep timer: each fade step sets the mixer's volume; the fade's end
///   reads the node's times, stops the node and the engine, then restores
///   the volume, in that order.
/// - The position timer, ten times a second: the node's times.
/// - Speed and pitch: the time-pitch unit's `rate` and `pitch`.
///
/// None of them must run on the main thread. In the macOS 27.2 SDK every one
/// of these classes is marked `NS_SWIFT_SENDABLE` (`AVAudioEngine.h:172`,
/// `AVAudioNode.h:51`, `AVAudioPlayerNode.h:155`, `AVAudioMixerNode.h:22`,
/// `AVAudioUnitTimePitch.h:18`), and no header names the main thread. The
/// player node's header asks only that calls on it be "synchronised to the
/// same thread/queue" as calls from its completion handlers
/// (`AVAudioPlayerNode.h:71-76`), which one serial queue does. And several
/// of them wait on the hardware by their own account: `start` "starts the
/// audio hardware" and fails when "the driver failed to start the hardware"
/// (`AVAudioEngine.h:435-445`); `pause` and `stop` stop it
/// (`AVAudioEngine.h:454-482`); the main mixer follows the output node's
/// format, which is the device's (`AVAudioEngine.h:581-590`). What they
/// touch of TextMouth's own state (the engine's `isPlaying` and `isPaused`,
/// the speech service's, the reader's flags, all of which SwiftUI reads)
/// stays on the main thread, and is put right from each call's result when
/// it comes back (`AudioEngineService`).
///
/// Two kinds of call outside the engine stay on the main thread: Now
/// Playing's (`MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`), which make
/// no engine call and whose commands MediaPlayer delivers there; and the
/// audio route monitor's CoreAudio reads (`AudioObjectGetPropertyData` on the
/// system object, `NowPlayingService`), which read the HAL's list of devices,
/// not the stuck device, and which answered throughout B48's stall.
///
/// A test stands in for the hardware with one whose start never returns,
/// to show that the window keeps answering and the stuck call is noticed.
protocol SpeechEngineHardware: AnyObject, Sendable {
    /// The player node rendered speech is scheduled on, attached to the
    /// engine by `buildGraph(onConfigurationChange:)`.
    var playerNode: AVAudioPlayerNode { get }

    /// Whether the engine and its graph are built.
    var isBuilt: Bool { get }

    /// Makes the engine and its graph: the player node and the time-pitch
    /// unit attached, and connected to the main mixer in a default format.
    ///
    /// - Parameter onConfigurationChange: Called on AVFAudio's own queue
    ///   whenever the engine stopped itself over a change of hardware format
    ///   (`AVAudioEngineConfigurationChange`); it must only hand the news on,
    ///   since the engine must not be let go of there.
    /// - Throws: `SpeechEngineException` when the connection raised. The
    ///   engine is built all the same, and a play connects the nodes again
    ///   in its own format.
    func buildGraph(onConfigurationChange: @escaping @Sendable () -> Void) throws

    /// Connects the player node to the time-pitch unit, and that to the
    /// main mixer, in `format`, the rendered speech's.
    ///
    /// - Throws: `SpeechEngineException` when AVFAudio raised, as for a
    ///   format the hardware cannot take.
    func connect(format: AVAudioFormat) throws

    /// Whether the engine runs; false before it is built.
    var isRunning: Bool { get }

    /// Starts the engine: the audio hardware starts.
    ///
    /// - Throws: The engine's error, or `SpeechEngineException` when AVFAudio
    ///   raised, as for an output that went away.
    func start() throws

    /// Stops the engine and the audio hardware, keeping the graph.
    func stop()

    /// Pauses the engine, keeping what `start` prepared, as the iPhone's
    /// audio session needs before it is let go.
    ///
    /// - Throws: `SpeechEngineException` when AVFAudio raised.
    func pause() throws

    /// The main mixer's output volume, from 0 to 1.
    var outputVolume: Float { get set }

    /// The time-pitch unit's rate: the listener's speed over the speed
    /// speech was rendered at.
    var rate: Float { get set }

    /// The time-pitch unit's pitch shift, in cents.
    var pitch: Float { get set }
}

/// An exception AVFAudio raised in a call to the speech engine's hardware,
/// as an error whose description is its log line
/// (`ObjCException.logLine(tag:for:)`). Swift cannot catch such an
/// exception, which would otherwise end the app.
struct SpeechEngineException: LocalizedError, Sendable {
    /// The exception's log line, tagged `AUDIO_ENGINE_EXCEPTION`.
    let line: String

    var errorDescription: String? { line }

    /// Runs `body`, a call to AVFAudio, turning an Objective-C exception it
    /// raises into a thrown `SpeechEngineException`.
    static func catching(_ body: () -> Void) throws {
        if let exception = ObjCException.catching(body) {
            throw SpeechEngineException(line: ObjCException.logLine(tag: "AUDIO_ENGINE_EXCEPTION", for: exception))
        }
    }
}

/// The speech engine's hardware in the app: an `AVAudioEngine` with a player
/// node and a time-pitch unit (`SpeechEngineHardware`).
///
/// The engine itself is made on the engine's queue, by
/// `buildGraph(onConfigurationChange:)`, and not on the main thread, where
/// this is made, since making its graph reaches for the output device.
///
/// `@unchecked Sendable`: `engine` and `configurationObservation` are set,
/// read, and changed only on the engine's queue (`SpeechEngineQueue`), which
/// makes every call one at a time; the nodes are `let` and Sendable.
final class AVSpeechEngineHardware: SpeechEngineHardware, @unchecked Sendable {
    let playerNode = AVAudioPlayerNode()
    /// Applies the listener's speed and pitch to the rendered speech.
    private let timePitch = AVAudioUnitTimePitch()
    /// The engine, made by `buildGraph(onConfigurationChange:)`, or nil
    /// before.
    private var engine: AVAudioEngine?
    /// The observation of the engine's configuration changes, removed as
    /// the hardware goes.
    private var configurationObservation: NSObjectProtocol?

    init() {
        timePitch.rate = 1.0
    }

    var isBuilt: Bool { engine != nil }

    func buildGraph(onConfigurationChange: @escaping @Sendable () -> Void) throws {
        let engine = AVAudioEngine()
        self.engine = engine
        engine.attach(playerNode)
        engine.attach(timePitch)
        observeConfigurationChanges(of: engine, handOn: onConfigurationChange)
        guard let defaultFormat = AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1) else { return }
        try connect(format: defaultFormat)
    }

    func connect(format: AVAudioFormat) throws {
        guard let engine else { return }
        let playerNode = self.playerNode
        let timePitch = self.timePitch
        try SpeechEngineException.catching {
            engine.disconnectNodeOutput(playerNode)
            engine.disconnectNodeOutput(timePitch)
            engine.connect(playerNode, to: timePitch, format: format)
            engine.connect(timePitch, to: engine.mainMixerNode, format: format)
        }
    }

    var isRunning: Bool { engine?.isRunning ?? false }

    func start() throws {
        guard let engine else { throw CocoaError(.featureUnsupported) }
        var startError: Error?
        try SpeechEngineException.catching {
            do {
                try engine.start()
            } catch {
                startError = error
            }
        }
        if let startError { throw startError }
    }

    func stop() {
        engine?.stop()
    }

    func pause() throws {
        guard let engine else { return }
        try SpeechEngineException.catching { engine.pause() }
    }

    var outputVolume: Float {
        get { engine?.mainMixerNode.outputVolume ?? 1 }
        set { engine?.mainMixerNode.outputVolume = newValue }
    }

    var rate: Float {
        get { timePitch.rate }
        set { timePitch.rate = newValue }
    }

    var pitch: Float {
        get { timePitch.pitch }
        set { timePitch.pitch = newValue }
    }

    /// Observes `engine`'s configuration changes, handing each on with
    /// `handOn`. Each engine is its own notification's `object`, and there
    /// can be two at once, the speech service's and the look-ahead's (the
    /// engineer's review, F5).
    ///
    /// The header says the callback "happens on an internal dispatch queue",
    /// where the engine "must not be deallocated" (`AVAudioEngine.h:1058-1060`),
    /// so `handOn` does nothing there but hand the change on.
    private func observeConfigurationChanges(of engine: AVAudioEngine, handOn: @escaping @Sendable () -> Void) {
        configurationObservation = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { _ in handOn() }
    }

    deinit {
        if let configurationObservation {
            NotificationCenter.default.removeObserver(configurationObservation)
        }
    }
}

// MARK: - The Engine's Queue

/// A call handed to the speech engine's queue that had not returned when its
/// limit passed (`SpeechEngineQueue`).
struct StuckSpeechEngineCall: Equatable, Sendable {
    /// The call's name, as the log names it: "a resume".
    let name: String
    /// How long it had held up the queue, in seconds: since the queue began
    /// it, or, should the queue never have begun it, since its turn came;
    /// never the time it waited behind the calls before it.
    let seconds: TimeInterval
}

/// The serial queue every call into one speech engine's hardware runs on,
/// and the watch that notices a call that never returns (B48).
///
/// The main thread hands a call over (`hand(_:_:)`) and returns at once: it
/// never waits for the hardware. Calls run one at a time, in the order they
/// were handed over, so the engine's commands keep their order, as a sleep
/// fade's stop keeps its place before the volume is restored. The player
/// node's reports are handed over too, so the queue holds nothing but calls
/// handed over.
///
/// A call that has not returned `stuckLimit` seconds after the queue began
/// it is reported once, on the main queue (`whenStuck(_:)`), and the queue
/// is let go of: every later hand-over is dropped, since it could only wait
/// behind the stuck call, and a call still waiting is skipped should the
/// stuck one ever return, so nothing reaches the old engine after the
/// listener was told it stopped. As with B07's sound effects
/// (`SoundEffectGate`), nothing queues up behind a call that never returns.
///
/// Each call is timed alone: the time it waited behind the calls before it
/// is theirs. So a slow call and one handed over with it, as a cold graph's
/// build and the first play are, never add up to a stuck one.
///
/// Every stored property is a `let` and Sendable: what changes is kept
/// under `state`'s lock, which is never held during a call.
final class SpeechEngineQueue: Sendable {
    /// The longest a call to the speech engine's hardware is waited for
    /// before it counts as stuck, in seconds: twice the slowest the engine
    /// is known to take, its first graph built with the audio system cold
    /// (2.5 s, PERF08), so a slow first start is never taken for a stuck
    /// one. A start of a built engine takes milliseconds. The log records how
    /// long every start took (`AUDIO_ENGINE_START_ENDED`), to check this
    /// against.
    static let defaultStuckLimit: TimeInterval = 5

    /// What the queue knows of the calls handed to it.
    private struct State: Sendable {
        /// One call handed over and not yet returned.
        struct HandedOver: Sendable {
            /// Counts the hand-overs: 1 for the first.
            let number: Int
            /// The call's name.
            let name: String
            /// When it was handed over, in seconds of system uptime.
            let handedOverAt: TimeInterval
            /// When the serial queue began it, in seconds of system uptime,
            /// or nil while it waits its turn.
            var beganAt: TimeInterval?
        }

        /// The calls handed over and not yet returned, oldest first.
        var outstanding: [HandedOver] = []
        /// How many calls have been handed over.
        var handedOverCount = 0
        /// When the last call returned, in seconds of system uptime: a call
        /// waiting its turn has waited on the queue only since then.
        var lastReturnedAt: TimeInterval = 0
        /// Whether a watch is scheduled.
        var isWatching = false
        /// Whether a call stuck and the queue was let go of.
        var isLetGo = false
        /// Told, on the main queue, of the call that stuck.
        var onStuck: (@Sendable (StuckSpeechEngineCall) -> Void)?

        /// Marks call `number` begun by the serial queue at `uptime`.
        mutating func begin(_ number: Int, at uptime: TimeInterval) {
            guard let index = outstanding.firstIndex(where: { $0.number == number }) else { return }
            outstanding[index].beganAt = uptime
        }

        /// Forgets call `number`, which returned at `uptime`. Only that call
        /// is forgotten: a call handed over just before it from another
        /// thread can reach the serial queue just after it, and still waits.
        mutating func finish(_ number: Int, at uptime: TimeInterval) {
            outstanding.removeAll { $0.number == number }
            lastReturnedAt = uptime
        }

        /// The call the watch times, and since when: the call under way,
        /// from when the serial queue began it; between two calls, the
        /// oldest waiting, from when it was handed over or the call before
        /// it returned, whichever came later. Nil while none is outstanding.
        var timedCall: (name: String, since: TimeInterval)? {
            if let underWay = outstanding.first(where: { $0.beganAt != nil }), let beganAt = underWay.beganAt {
                return (underWay.name, beganAt)
            }
            guard let oldest = outstanding.first else { return nil }
            return (oldest.name, max(oldest.handedOverAt, lastReturnedAt))
        }
    }

    /// Where every queue's watch looks, off the main thread, so that a busy
    /// main thread cannot hold it up.
    private static let watchQueue = DispatchQueue(label: "com.textmouth.speech-engine-watch", qos: .utility)

    /// The serial queue the calls run on.
    private let queue = DispatchQueue(label: "com.textmouth.speech-engine", qos: .userInteractive)
    /// The longest a call is waited for, in seconds.
    let stuckLimit: TimeInterval
    /// The queue's state, shared by the threads that hand calls over, the
    /// serial queue, which runs them, and the watch.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// - Parameter stuckLimit: The longest a call is waited for, in seconds.
    init(stuckLimit: TimeInterval = SpeechEngineQueue.defaultStuckLimit) {
        self.stuckLimit = stuckLimit
    }

    /// Whether a call stuck and the queue was let go of. A call checks it
    /// after a step that may have waited, such as the engine's start, and
    /// goes no further once it is true.
    var isLetGo: Bool {
        state.withLock { $0.isLetGo }
    }

    /// Tells `handler`, on the main queue, once, of a call that stuck.
    func whenStuck(_ handler: @escaping @Sendable (StuckSpeechEngineCall) -> Void) {
        state.withLock { $0.onStuck = handler }
    }

    /// Hands `work`, the call named `name`, to the serial queue, and returns
    /// at once; from any thread. Dropped when the queue was let go of.
    ///
    /// - Parameters:
    ///   - name: What the call does, as the log names it: "a stop".
    ///   - work: The call, run on the serial queue.
    func hand(_ name: String, _ work: @escaping @Sendable () -> Void) {
        let now = ProcessInfo.processInfo.systemUptime
        let handOver: (number: Int, startsWatch: Bool)? = state.withLock { state in
            guard !state.isLetGo else { return nil }
            state.handedOverCount += 1
            state.outstanding.append(State.HandedOver(number: state.handedOverCount, name: name, handedOverAt: now))
            let startsWatch = !state.isWatching
            state.isWatching = true
            return (state.handedOverCount, startsWatch)
        }
        guard let handOver else { return }
        let state = self.state
        queue.async {
            // A call left waiting behind one that stuck is skipped, should
            // that call ever return; any other is timed from now.
            let beganAt = ProcessInfo.processInfo.systemUptime
            let begins = state.withLock { state -> Bool in
                guard !state.isLetGo else { return false }
                state.begin(handOver.number, at: beganAt)
                return true
            }
            guard begins else { return }
            work()
            let returnedAt = ProcessInfo.processInfo.systemUptime
            state.withLock { $0.finish(handOver.number, at: returnedAt) }
        }
        if handOver.startsWatch {
            scheduleWatch(after: stuckLimit)
        }
    }

    /// Looks again at the call under way `delay` seconds from now.
    private func scheduleWatch(after delay: TimeInterval) {
        Self.watchQueue.asyncAfter(deadline: .now() + max(0, delay)) { [weak self] in
            self?.watch()
        }
    }

    /// What the watch found.
    private enum Watch {
        /// Nothing is outstanding: the watch rests until the next hand-over.
        case idle
        /// The call under way is younger than the limit: look again once it
        /// reaches it, so many seconds from now.
        case again(after: TimeInterval)
        /// A call stuck, and whom to tell.
        case stuck(StuckSpeechEngineCall, (@Sendable (StuckSpeechEngineCall) -> Void)?)
    }

    /// The watch: whether the call under way (`State.timedCall`) has been
    /// under way for the limit. If it has, it stuck, and the queue is let go
    /// of.
    private func watch() {
        let now = ProcessInfo.processInfo.systemUptime
        let limit = stuckLimit
        let found: Watch = state.withLock { state in
            guard !state.isLetGo, let timed = state.timedCall else {
                state.isWatching = false
                return .idle
            }
            let waited = now - timed.since
            guard waited >= limit else { return .again(after: limit - waited) }
            state.isLetGo = true
            state.isWatching = false
            return .stuck(StuckSpeechEngineCall(name: timed.name, seconds: waited), state.onStuck)
        }
        switch found {
        case .idle:
            return
        case .again(let delay):
            scheduleWatch(after: delay)
        case .stuck(let call, let onStuck):
            DispatchQueue.main.async { onStuck?(call) }
        }
    }

    /// Waits until every call handed over before now has returned or been
    /// skipped, at most `limit` seconds, and says whether they had.
    ///
    /// The app waits so only where Apple requires the hardware to have
    /// stopped before it goes on, which the iPhone's audio session does as
    /// it is let go (`AudioEngineService.pauseEngine()`); hosted tests wait
    /// so to see a call's result.
    func waitUntilIdle(limit: TimeInterval) -> Bool {
        let idle = DispatchSemaphore(value: 0)
        queue.async { idle.signal() }
        return idle.wait(timeout: .now() + limit) == .success
    }
}
