import Combine
import Foundation

/// The microphones the iPhone offers a recording (FR53, phase R1): the audio
/// session's available inputs, under iOS's own names, so AirPods, a wired
/// headset, and a USB microphone read as they do everywhere else on the
/// phone. A Bluetooth headset that can only record in call quality says so
/// (`PhoneRecordingInputs`).
///
/// The session lists inputs only while its category is one that records
/// (`AVAudioSession.h`), so the Record screen holds the session for recording
/// from when it opens (`PhoneAudioSession.beginRecordingHold()`); before
/// that, the list is empty.
///
/// It takes the Mac's catalog's name on the iPhone (`SystemRecordingInputCatalog`),
/// so shared code that lists "the system's microphones", as the audio
/// editor's Punch In does, lists these.
///
/// The class is plain: it reads its inputs through two closures, so what it
/// makes of them is tested on the Mac. The audio session's half, `init()`,
/// is the iPhone's alone.
@MainActor
final class PhoneRecordingInputCatalog: RecordingInputCatalog {
    var onChange: (@MainActor () -> Void)?

    /// Reads the inputs offered now; the audio session's in the app.
    private let ports: @MainActor () -> [PhoneRecordingPort]
    /// Reads the identifier of the input the session's route has now.
    private let routedInput: @MainActor () -> String?
    /// Follows the route's changes, once the app's catalog has started to
    /// (`init()`, which only the iPhone compiles), and ends when the catalog
    /// goes.
    var routeSubscription: AnyCancellable?

    /// A catalog that reads its inputs from `ports` and the route's input
    /// from `routedInput`, and follows nothing: a test tells it of a change
    /// by calling `onChange` itself.
    init(ports: @escaping @MainActor () -> [PhoneRecordingPort], routedInput: @escaping @MainActor () -> String?) {
        self.ports = ports
        self.routedInput = routedInput
    }

    func devices() -> [AudioInputDevice] {
        PhoneRecordingInputs.devices(for: ports())
    }

    func systemDefaultDeviceID() -> String? {
        PhoneRecordingInputs.defaultDeviceID(among: ports(), routed: routedInput())
    }
}
