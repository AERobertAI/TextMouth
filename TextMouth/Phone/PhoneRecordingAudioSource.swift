import AVFAudio
import Foundation

// MARK: - What Recording Asks of the Audio Session and the Engine

/// What recording asks of the iPhone's audio session: the system's in the app
/// (`PhoneSystemRecordingSession`), and a stand-in in tests, so no test
/// changes the simulator's session or opens a microphone.
protocol PhoneRecordingSessioning: Sendable {
    /// Sets the record-and-play category, which lists the microphones and
    /// lets one be recorded from. Activates nothing.
    func setRecordingCategory() throws
    /// Makes the session active, which takes the audio from other apps.
    func activate() throws
    /// Prefers the input whose identifier is `uid`, or, for nil, lets the
    /// system choose.
    /// - Returns: false when no input of that identifier is offered now.
    func chooseInput(uid: String?) throws -> Bool
    /// Lets the session go, telling other apps they may play on.
    func deactivate()
}

/// The audio engine's input, as recording uses it: the system's in the app
/// (`PhoneInputEngine`), and a stand-in in tests. Used by one source at a
/// time, inside its actor.
protocol PhoneRecordingEngine: AnyObject {
    /// Starts handing the input's audio to `deliver`, on the engine's own
    /// thread, and tells `hardwareChanged` when the engine stops itself over
    /// a change of the audio hardware.
    /// - Returns: the sample rate of the buffers.
    /// - Throws: `RecordingCaptureError.didNotStart`.
    func start(
        deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        hardwareChanged: @escaping @Sendable () -> Void
    ) throws -> Double
    /// Whether the engine is running.
    var isRunning: Bool { get }
    /// Stops the engine and takes its tap away.
    func stop()
}

// MARK: - The Source

/// The iPhone's microphone as a recording's source of audio (FR53, phase R1):
/// the audio session made active for recording, the chosen input preferred,
/// and an audio engine's input tapped.
///
/// The session and the engine are reached through two protocols, whose
/// system halves only the iPhone compiles (`PhoneSystemRecordingSession`,
/// `PhoneInputEngine`); with stand-ins for both, what the source asks of
/// them, and in which order, is tested on the Mac.
///
/// An actor, so the session's blocking calls (Apple: activating "is a
/// synchronous (blocking) operation", `AVAudioSession.h`) never run on the
/// main thread, and the engine, which is not thread-safe, is touched from one
/// place only.
///
/// The session's category is the Record screen's to set and to set back
/// (`PhoneAudioSession.beginRecordingHold()`); the source sets it too before
/// it activates, which changes nothing when it is already set, so a recorder
/// used without that screen still records.
actor PhoneRecordingAudioSource: RecordingAudioSource {
    /// The audio session.
    private let session: any PhoneRecordingSessioning
    /// Makes the engine of each start.
    private let makeEngine: @Sendable () -> any PhoneRecordingEngine
    /// Told, from any thread, when the engine stopped itself over a change
    /// of the audio hardware.
    private let hardwareChanged: @Sendable () -> Void
    /// The engine running, if one is.
    private var engine: (any PhoneRecordingEngine)?
    /// Whether this source made the session active, and so lets it go.
    private var holdsSession = false

    /// A source over `session`, with an engine from `makeEngine` for each
    /// start. `hardwareChanged` hears the engine stopping itself. The app's
    /// is `system()`, which only the iPhone compiles.
    init(
        session: any PhoneRecordingSessioning,
        makeEngine: @escaping @Sendable () -> any PhoneRecordingEngine,
        hardwareChanged: @escaping @Sendable () -> Void
    ) {
        self.session = session
        self.makeEngine = makeEngine
        self.hardwareChanged = hardwareChanged
    }

    func run(deviceID: String?, deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) async throws -> Double {
        // Started afresh: an engine the system stopped is let go first.
        engine?.stop()
        engine = nil
        do {
            try session.setRecordingCategory()
            try session.activate()
            holdsSession = true
        } catch {
            // During a call the session cannot be made active ('!int').
            throw RecordingCaptureError.didNotStart(RecordingCaptureFormat.describe(error))
        }
        let isOffered: Bool
        do {
            isOffered = try session.chooseInput(uid: deviceID)
        } catch {
            throw RecordingCaptureError.didNotStart(RecordingCaptureFormat.describe(error))
        }
        guard isOffered else { throw RecordingCaptureError.deviceUnavailable }

        let engine = makeEngine()
        let sampleRate = try engine.start(deliver: deliver, hardwareChanged: hardwareChanged)
        self.engine = engine
        return sampleRate
    }

    var isRunning: Bool {
        engine?.isRunning ?? false
    }

    func halt() {
        engine?.stop()
        engine = nil
    }

    func close() {
        halt()
        guard holdsSession else { return }
        holdsSession = false
        session.deactivate()
    }
}
