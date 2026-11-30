import Foundation

/// Where the iPhone's take stands when the system does something to the audio.
enum PhoneRecordingTake: Equatable, Sendable, CaseIterable {
    /// No take is under way.
    case none
    /// A take is starting: permission is being asked, or the microphone
    /// opened.
    case starting
    /// A take is recording.
    case recording
    /// A take is paused, by the listener or by an earlier event.
    case paused
}

/// What paused the iPhone's take, as far as saying why goes.
enum PhoneRecordingPause: Equatable, Sendable, CaseIterable {
    /// The take is not paused: there is none, or it records.
    case none
    /// The listener pressed Pause, which says "Paused." itself.
    case byListener
    /// A call, Siri, or another app that began to play took the audio. The
    /// reason is shown at once and said later, since nothing of TextMouth's
    /// can be heard meanwhile.
    case byInterruption
    /// The microphone in use went away, which is said at once.
    case byLostMicrophone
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
    /// The hardware changed under a take whose microphone is still there, or
    /// under one still starting: capture is started again if the change
    /// stopped it, once the take has started.
    case recoverCapture
    /// An interruption began while the take was starting: once the take has
    /// started, it is paused and kept, as a call pauses one, if the
    /// interruption is still in force; one whose interruption ended
    /// meanwhile goes on (`recoverAfterInterruption`).
    case pauseOnceStartedIfStillInterrupted
    /// The system's media services were reset while the take was starting:
    /// once the take has started, it is paused and kept, and that is said at
    /// once, if its capture stopped with them; one whose capture runs goes on.
    case pauseOnceStartedIfCaptureStopped
    /// An interruption ended under a take that is starting or counts as
    /// recording, as one that began while the take started can: it no longer
    /// pauses the take, and capture, which it may have stopped, is started
    /// again once the take has started.
    case recoverAfterInterruption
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
            // An interruption for a route that went away has no call to end
            // it: it is the microphone leaving, and is said as that, or, for
            // a take still starting, looked at as any change of hardware is.
            let microphoneLeft = becauseRouteDisconnected && !microphoneIsAvailable
            switch take {
            case .recording:
                return microphoneLeft ? .pauseForLostMicrophone : .pauseForInterruption
            case .starting:
                // Capture may stop under a take that has not yet started:
                // dropped, the interruption would leave a take that counts as
                // recording and holds nothing.
                return microphoneLeft ? .recoverCapture : .pauseOnceStartedIfStillInterrupted
            case .paused, .none:
                return .nothing
            }

        case .interruptionEnded:
            // Never a resume, whatever the system suggests: only the
            // listener resumes a take. A take that never paused for the
            // interruption, as one starting when it began, has capture
            // looked at instead, since the interruption may have stopped it.
            switch take {
            case .paused: return .sayInterruptionEnded
            case .starting, .recording: return .recoverAfterInterruption
            case .none: return .nothing
            }

        case .routeChanged(let reason):
            switch reason {
            case .oldDeviceUnavailable, .noSuitableRouteForCategory, .newDeviceAvailable, .wakeFromSleep,
                 .routeConfigurationChange:
                // A device left or arrived: the take's own microphone has
                // gone, or the engine may have stopped itself over the new
                // hardware and is started again.
                return afterHardwareChange(take: take, microphoneIsAvailable: microphoneIsAvailable)
            case .override, .categoryChange, .unknown:
                // The Record screen's own change of category arrives here.
                return .nothing
            }

        case .engineConfigurationChanged:
            return afterHardwareChange(take: take, microphoneIsAvailable: microphoneIsAvailable)

        case .mediaServicesReset:
            // Every audio object is dead, and no end will follow: the take
            // is paused, said at once, and Resume builds capture anew. A take
            // still starting may have built its capture after the reset, and
            // is paused only if that capture stopped.
            switch take {
            case .recording: return .pauseAndSayInterrupted
            case .starting: return .pauseOnceStartedIfCaptureStopped
            case .paused, .none: return .nothing
            }
        }
    }

    /// Whether the Record screen now says why its take is paused: that a call
    /// or another app interrupted it, and how much is kept.
    ///
    /// Asked at the two moments the sentence can be heard: when the
    /// interruption ends, and when the listener comes back to TextMouth (the
    /// app becomes active again). The second is for an interruption that has
    /// no end: another app that begins to play pauses the take, and iOS
    /// never says that it stopped, so until the user's answer 20 of November
    /// 29, 2026 only the status line said why.
    ///
    /// - Said once for each pause, whichever moment comes first: after a
    ///   call the two come moments apart, in no stated order.
    /// - Said only while TextMouth is the active app. Words an app posts
    ///   from the background are taken as lost (the iPhone's interface spec,
    ///   under Announcements), so an end that comes while the listener is
    ///   elsewhere, as a call that ends with the phone locked, leaves the
    ///   sentence for their return rather than spending it unheard.
    /// - Never for a take the listener paused, nor for a lost microphone:
    ///   each was said at once, in its own sentence.
    ///
    /// - Parameters:
    ///   - pause: What paused the take, if it is paused.
    ///   - alreadySaid: Whether this pause's sentence was said already.
    ///   - appIsActive: Whether TextMouth is the active app now, whose words
    ///     VoiceOver speaks: always so as the listener comes back.
    static func saysWhyPaused(_ pause: PhoneRecordingPause, alreadySaid: Bool, appIsActive: Bool) -> Bool {
        pause == .byInterruption && !alreadySaid && appIsActive
    }

    /// What a take does once the audio hardware changed.
    ///
    /// - Recording: it goes on, capture started again if it stopped, while
    ///   its microphone is still there, and is paused and kept when that has
    ///   gone.
    /// - Starting: capture is looked at once the take has started. Choosing a
    ///   Bluetooth microphone changes the route a moment after the engine
    ///   read its format, and the engine then stops itself; dropped, that
    ///   notice would leave a take that counts as recording and hears nothing.
    /// - Paused, or none: nothing, since Resume starts capture afresh.
    private static func afterHardwareChange(take: PhoneRecordingTake, microphoneIsAvailable: Bool) -> PhoneRecordingResponse {
        switch take {
        case .none, .paused:
            return .nothing
        case .starting:
            return .recoverCapture
        case .recording:
            return microphoneIsAvailable ? .recoverCapture : .pauseForLostMicrophone
        }
    }
}
