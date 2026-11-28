import Foundation

/// Where the iPhone's take stands when the system does something to the audio.
enum PhoneRecordingTake: Equatable, Sendable, CaseIterable {
    /// No take is under way.
    case none
    /// A take is recording.
    case recording
    /// A take is paused, by the listener or by an earlier event.
    case paused
}

/// What the Record screen does about something the system did to the audio.
enum PhoneRecordingResponse: Equatable, Sendable {
    /// Nothing.
    case nothing
    /// The take is paused and kept, with the reason shown; it is said when
    /// the interruption ends, since nothing can be heard during a call.
    case pauseForInterruption
    /// The take is paused and kept, and the reason is said at once: for an
    /// interruption that has no end to wait for.
    case pauseAndSayInterrupted
    /// The interruption is over: what happened is said, once, and the take
    /// stays paused.
    case sayInterruptionEnded
    /// The microphone in use has gone: the take is paused and kept, and
    /// that is said at once.
    case pauseForLostMicrophone
    /// The hardware changed under a take whose microphone is still there:
    /// capture is started again if the change stopped it.
    case recoverCapture
}

/// Decides, for each thing the system does to the iPhone's audio while the
/// Record screen is open, what happens to the take (FR53, phase R1). The
/// rule every answer follows is the user's of November 27, 2026 (answer 15):
/// a call pauses the take and keeps it, and it resumes only when asked.
///
/// The events are the ones the reader's policy reads (`PhoneAudioEvent`),
/// as `PhoneAudioSession` reads them from the system's notifications. This
/// keeps nothing from one event to the next, and uses no iOS-only API, so
/// each answer is tested on the Mac with no audio session. Every answer is
/// idempotent, since one disconnect gives an interruption, a route change,
/// and the audio engine's own notice, in an order nothing states: whichever
/// comes first pauses the take, and the others find it paused.
enum PhoneRecordingEventPolicy {
    /// What happens on `event`.
    ///
    /// - Parameters:
    ///   - event: What the system did.
    ///   - take: Where the take stands now.
    ///   - microphoneIsAvailable: Whether the microphone the take records
    ///     from is still among the inputs the system offers.
    static func response(
        to event: PhoneAudioEvent,
        take: PhoneRecordingTake,
        microphoneIsAvailable: Bool
    ) -> PhoneRecordingResponse {
        switch event {
        case .interruptionBegan(let becauseRouteDisconnected):
            guard take == .recording else { return .nothing }
            // An interruption for a route that went away has no call to end
            // it: it is the microphone leaving, and is said as that.
            return becauseRouteDisconnected && !microphoneIsAvailable ? .pauseForLostMicrophone : .pauseForInterruption

        case .interruptionEnded:
            // Never a resume, whatever the system suggests: only the
            // listener resumes a take.
            return take == .paused ? .sayInterruptionEnded : .nothing

        case .routeChanged(let reason):
            guard take == .recording else { return .nothing }
            switch reason {
            case .oldDeviceUnavailable, .noSuitableRouteForCategory, .newDeviceAvailable, .wakeFromSleep,
                 .routeConfigurationChange:
                // A device left or arrived: the take's own microphone has
                // gone, or the engine may have stopped itself over the new
                // hardware and is started again.
                return afterHardwareChange(microphoneIsAvailable: microphoneIsAvailable)
            case .override, .categoryChange, .unknown:
                // The Record screen's own change of category arrives here.
                return .nothing
            }

        case .engineConfigurationChanged:
            guard take == .recording else { return .nothing }
            return afterHardwareChange(microphoneIsAvailable: microphoneIsAvailable)

        case .mediaServicesReset:
            // Every audio object is dead, and no end will follow: the take
            // is paused, said at once, and Resume builds capture anew.
            return take == .recording ? .pauseAndSayInterrupted : .nothing
        }
    }

    /// What a take that is recording does once the audio hardware changed:
    /// goes on, capture started again if it stopped, while its microphone is
    /// still there, and is paused and kept when it has gone.
    private static func afterHardwareChange(microphoneIsAvailable: Bool) -> PhoneRecordingResponse {
        microphoneIsAvailable ? .recoverCapture : .pauseForLostMicrophone
    }
}
