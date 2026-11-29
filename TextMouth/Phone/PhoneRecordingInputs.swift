import Foundation

/// One input the iPhone's audio session offers for recording
/// (`AVAudioSession.availableInputs`), in plain values, so that what the
/// Microphone list makes of it is tested on the Mac, which has no audio
/// session.
struct PhoneRecordingPort: Equatable, Sendable {
    /// What kind of microphone a port is, as far as its name in the list
    /// depends on it.
    enum Kind: Equatable, Sendable, CaseIterable {
        /// The iPhone's own microphone.
        case builtIn
        /// A Bluetooth headset that records only over the hands-free profile
        /// (HFP), in the narrow sound of a phone call.
        case bluetoothCallQuality
        /// A Bluetooth headset that offers iOS 26's high-quality recording,
        /// as recent AirPods do.
        case bluetoothHighQuality
        /// Any other microphone: a wired headset, a USB microphone, a car.
        case other
    }

    /// The port's identifier, the same each time it connects
    /// (`AVAudioSessionPortDescription.uid`).
    let uid: String
    /// Its name, as iOS names it, such as "iPhone Microphone" or "AirPods Pro".
    let name: String
    /// What kind of microphone it is.
    let kind: Kind
}

/// What the iPhone's Microphone list makes of the audio session's inputs
/// (FR53, phase R1; the user's answer 16 of November 27, 2026: AirPods in
/// high quality where iOS offers it, and the call-quality fallback named
/// plainly).
enum PhoneRecordingInputs {
    /// `ports` as the microphones the Record screen lists, in iOS's own
    /// order and under iOS's own names, except that a headset which can only
    /// record in call quality says so after its name, "AirPods Pro, call
    /// quality", so nobody picks it expecting more.
    static func devices(for ports: [PhoneRecordingPort]) -> [AudioInputDevice] {
        ports.map { port in
            let name = port.kind == .bluetoothCallQuality ? RecordingWording.callQualityMicrophone(port.name) : port.name
            return AudioInputDevice(id: port.uid, name: name)
        }
    }

    /// The identifier of the microphone a recording uses when none was
    /// chosen: the input the session's route has now, `routed`, when it is
    /// among `ports`; otherwise the iPhone's own microphone; otherwise the
    /// first; nil when there is none.
    static func defaultDeviceID(among ports: [PhoneRecordingPort], routed: String?) -> String? {
        if let routed, ports.contains(where: { $0.uid == routed }) {
            return routed
        }
        return (ports.first { $0.kind == .builtIn } ?? ports.first)?.uid
    }
}
