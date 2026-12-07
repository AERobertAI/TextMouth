import AVFAudio
import Foundation
import TextMouthBase

// MARK: - The System's Audio Session, for Recording

/// The system's audio session, as recording uses it (FR53, phase R1).
///
/// - **The category** is `playAndRecord` in the `default` mode, the one mode
///   iOS 26's high-quality Bluetooth recording works in
///   (`AVAudioSessionTypes.h`, `bluetoothHighQualityRecording`).
/// - **Its options:** `bluetoothHighQualityRecording`, so AirPods that offer
///   it record in full bandwidth, with `allowBluetoothHFP` as the fallback
///   the header names for headsets that don't (the user's answer 16 of
///   November 27, 2026); `allowBluetoothA2DP`, so that with the iPhone's own
///   microphone chosen, headphones still play in full quality; and
///   `defaultToSpeaker`, without which this category plays through the
///   earpiece, where VoiceOver would be all but inaudible.
/// - **System alerts:** while a take records, an incoming call's ringing
///   does not interrupt it (`setPrefersNoInterruptionsFromSystemAlerts`,
///   which the same header recommends beside high-quality recording);
///   answering the call does, and the take is then paused and kept.
///
/// Nothing here has run on an iPhone: every call is written from the iOS SDK's
/// headers.
struct PhoneSystemRecordingSession: PhoneRecordingSessioning {
    /// The options every recording asks for, beside high-quality Bluetooth.
    private static let baseOptions: AVAudioSession.CategoryOptions = [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]

    func setRecordingCategory() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: Self.baseOptions.union(.bluetoothHighQualityRecording)
            )
        } catch {
            // Where high-quality recording is refused outright, the take
            // still records, in the quality the headset's fallback gives.
            try session.setCategory(.playAndRecord, mode: .default, options: Self.baseOptions)
        }
    }

    func activate() throws {
        let session = AVAudioSession.sharedInstance()
        // A refusal changes nothing else: the ringing then interrupts, and
        // the take is paused and kept.
        try? session.setPrefersNoInterruptionsFromSystemAlerts(true)
        try session.setActive(true)
    }

    func chooseInput(uid: String?) throws -> Bool {
        let session = AVAudioSession.sharedInstance()
        guard let uid else {
            try session.setPreferredInput(nil)
            return true
        }
        guard let port = session.availableInputs?.first(where: { $0.uid == uid }) else { return false }
        try session.setPreferredInput(port)
        return true
    }

    func deactivate() {
        let session = AVAudioSession.sharedInstance()
        try? session.setPrefersNoInterruptionsFromSystemAlerts(false)
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            DiagnosticLog.event(.playback, "RECORDING_SESSION: the session was not let go (\(RecordingCaptureFormat.describe(error)))")
        }
    }
}

// MARK: - The System's Audio Engine

/// An `AVAudioEngine` whose input node is tapped: each buffer the microphone
/// fills goes to the recording. A new one is made for each start, so that it
/// reads the input's format as it is then: the format changes with the
/// microphone, and an engine keeps the one it first saw.
final class PhoneInputEngine: PhoneRecordingEngine {
    /// The engine.
    private let engine = AVAudioEngine()
    /// The observer of the engine stopping itself, while it runs.
    private var observer: NSObjectProtocol?

    /// How many frames each buffer is asked to hold; the system may give
    /// another size.
    private static let bufferSize: AVAudioFrameCount = 4_096

    func start(
        deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        hardwareChanged: @escaping @Sendable () -> Void
    ) throws -> Double {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // With no permission, or no input at all, the format is empty, and a
        // tap in it raises an exception that would end the app.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw RecordingCaptureError.didNotStart("the input has no audio format") // l10n: no (debug log text)
        }
        var startFailure: Error?
        // Installing a tap raises an Objective-C exception for a format the
        // node refuses; the recording fails to start instead.
        let raised = ObjCException.catching {
            input.installTap(onBus: 0, bufferSize: Self.bufferSize, format: format) { buffer, _ in
                deliver(buffer)
            }
            engine.prepare()
            do {
                try engine.start()
            } catch {
                startFailure = error
            }
        }
        if let raised {
            throw RecordingCaptureError.didNotStart(ObjCException.Raised(raised).summary)
        }
        if let startFailure {
            input.removeTap(onBus: 0)
            throw RecordingCaptureError.didNotStart(RecordingCaptureFormat.describe(startFailure))
        }
        // The engine stops itself when the hardware's format changes, as it
        // does when headphones arrive or leave: the Record screen hears of
        // it and starts capture again, or pauses the take.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { _ in
            hardwareChanged()
        }
        return format.sampleRate
    }

    var isRunning: Bool {
        engine.isRunning
    }

    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

// MARK: - The App's Source

extension PhoneRecordingAudioSource {
    /// The app's source: the system's audio session, a new audio engine for
    /// each start, and the Record screen told when an engine stops itself
    /// over a change of the audio hardware (`RecordingWindowController`), and
    /// the audio editor too, whose punch-ins record through a source of
    /// their own (`PhoneAudioEditorHub.heard(_:)`). Each acts only on a take
    /// of its own.
    static func system() -> PhoneRecordingAudioSource {
        PhoneRecordingAudioSource(
            session: PhoneSystemRecordingSession(),
            makeEngine: { PhoneInputEngine() },
            hardwareChanged: {
                Task { @MainActor in
                    RecordingWindowController.shared.heard(.engineConfigurationChanged)
                    PhoneAudioEditorHub.shared.heard(.engineConfigurationChanged)
                }
            }
        )
    }
}
