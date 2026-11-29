import AVFAudio
import Combine
import Foundation

// The audio session's half of the iPhone's microphone list: the plain class is in
// `TextMouth/Phone/PhoneRecordingInputCatalog.swift`.

extension PhoneRecordingInputCatalog {
    /// A catalog of the audio session's inputs, which follows its route.
    convenience init() {
        self.init(ports: Self.sessionPorts, routedInput: Self.sessionRoutedInput)
        // A microphone arriving or leaving changes the route. The system
        // posts this "on a secondary thread" (Apple's page for the
        // notification), so it is handed to the main queue.
        routeSubscription = NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange?() }
            }
    }

    // MARK: The Audio Session's

    /// The audio session's available inputs, as plain values.
    private static func sessionPorts() -> [PhoneRecordingPort] {
        (AVAudioSession.sharedInstance().availableInputs ?? []).map { port in
            PhoneRecordingPort(uid: port.uid, name: port.portName, kind: kind(of: port))
        }
    }

    /// The input of the session's route now, if it has one.
    private static func sessionRoutedInput() -> String? {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.uid
    }

    /// What kind of microphone `port` is. A hands-free Bluetooth port is of
    /// high quality when it says it supports iOS 26's high-quality recording
    /// (`bluetoothMicrophoneExtension`), and of call quality otherwise.
    private static func kind(of port: AVAudioSessionPortDescription) -> PhoneRecordingPort.Kind {
        switch port.portType {
        case .builtInMic:
            return .builtIn
        case .bluetoothHFP:
            let isHighQuality = port.bluetoothMicrophoneExtension?.highQualityRecording.isSupported ?? false
            return isHighQuality ? .bluetoothHighQuality : .bluetoothCallQuality
        default:
            return .other
        }
    }
}

/// On the iPhone, "the system's microphones" are the audio session's inputs.
typealias SystemRecordingInputCatalog = PhoneRecordingInputCatalog
