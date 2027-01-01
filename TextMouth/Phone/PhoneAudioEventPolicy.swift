import Foundation

/// Why the audio route changed, in the audio session's own terms
/// (`AVAudioSession.RouteChangeReason`, `AVAudioSessionTypes.h:375-404`),
/// named here so that the policy, which uses no iOS-only API, is tested on the
/// Mac.
enum PhoneAudioRouteChangeReason: Equatable, Sendable, CaseIterable {
    /// The system gave no reason.
    case unknown
    /// A new output arrived, as when headphones are plugged in.
    case newDeviceAvailable
    /// The output in use went away, as when AirPods leave.
    case oldDeviceUnavailable
    /// The category changed, as `PhoneAudioSession.configure()` changes it.
    case categoryChange
    /// The route was overridden.
    case override
    /// The device woke from sleep.
    case wakeFromSleep
    /// No route suits the category.
    case noSuitableRouteForCategory
    /// The same ports, configured another way.
    case routeConfigurationChange
}

/// Something the system did to the iPhone's audio.
enum PhoneAudioEvent: Equatable, Sendable {
    /// An interruption began, and the system took the audio session away. The
    /// header's `routeDisconnected` reason (iOS 17, `AVAudioSessionTypes.h:602`)
    /// is one output's going, which arrives with a route change, in an order
    /// nothing states.
    case interruptionBegan(becauseRouteDisconnected: Bool)
    /// An interruption ended, with the system's word on whether to play on.
    case interruptionEnded(shouldResume: Bool)
    /// The audio route changed.
    case routeChanged(PhoneAudioRouteChangeReason)
    /// The speech engine stopped itself over a change of hardware format
    /// (`AVAudioEngineConfigurationChangeNotification`).
    case engineConfigurationChanged
    /// The system's media services restarted, and every audio object the app
    /// held is dead (Apple's QA1749).
    case mediaServicesReset
}

/// What the app does about an event.
enum PhoneAudioResponse: Equatable, Sendable {
    /// Nothing.
    case nothing
    /// The book counts as paused where it stopped, and the place is saved.
    case pauseAndSave
    /// Only the reader paused by the interruption may play on.
    case resumeReader(readerID: UUID)
    /// The book's output went away as it played: it pauses through the Mac's
    /// own `pauseForAudioRouteChange()`, so that the Mac's rewind on resume
    /// applies, and the next Play starts cold.
    case pauseForLostRoute
    /// The output went away while the book was not playing: nothing to pause,
    /// but the next Play starts cold, on the output that's left.
    case noteLostRoute
    /// The next Play starts cold, on the output there is by then. Nothing
    /// changes now.
    case invalidateBackend
    /// A natural break: nothing is being heard, so the speech engine plays on
    /// from the place, with no chapter ended and no word lost.
    case restartFromPlace
    /// Everything that makes sound is made anew: the category is set again,
    /// the reader closes, and the same book opens again, paused at its place,
    /// since a reader's `close()` and `init` already let go of every audio
    /// object and make it afresh (the engineer's review, F26). Apple: "Don't
    /// restart playback, recording, or processing until the user initiates it."
    case rebuildAudioObjects
}

/// Decides, for each thing the system does to the iPhone's audio and for
/// whether the book counts as playing, what happens (the iPhone interface
/// spec, "What pauses and what resumes").
///
/// It keeps what a later event needs to know, and nothing more, so that each
/// answer can be tested on the Mac with no audio session. Every answer is
/// idempotent, since one disconnect gives both an interruption and a route
/// change, in an order `AVAudioSession.h:492-494` doesn't state: whichever comes
/// first pauses the book, the other finds it paused, and neither of them lets
/// the interruption's end play it on through the speaker.
struct PhoneAudioEventPolicy: Equatable, Sendable {
    /// How long, in seconds, the speech engine waits after a configuration
    /// change before it plays on. The change and the route change that caused
    /// it arrive in no stated order, and when the route change says the
    /// AirPods have gone, playing on would speak aloud through the speaker
    /// until it arrived. Nothing is heard meanwhile. A guess until a first
    /// run logs the order.
    static let engineRestartDelay: TimeInterval = 0.25

    /// The reader the interruption paused, while it may still play on. A
    /// reader has its own ID even when it opens the same book again (B481).
    private(set) var interruptedReaderID: UUID?

    /// Whether the system has taken the audio away and not given it back:
    /// from an interruption's beginning or a media reset until the
    /// interruption's end, or until an activation succeeds, since "there is no
    /// guarantee that a begin interruption will have a corresponding end"
    /// (Apple's guide). While this holds, a speech synthesizer's cancel that
    /// the app didn't ask for is the interruption's doing, and no refusal of
    /// the text.
    private(set) var isInterrupted = false

    /// Whether the app holds an active audio session, as far as it was told:
    /// from an activation that succeeded until the session is let go, the
    /// system takes it, or its media services are reset. A short sound joins
    /// the session that is there, and never activates one (B49).
    private(set) var isActive = false

    /// What happens on `event`.
    ///
    /// - Parameters:
    ///   - event: What the system did.
    ///   - bookCountsAsPlaying: Whether the book is playing, or about to,
    ///     as the reader counts it for the system's media commands.
    ///   - readerID: The playing reader at the start of an interruption and
    ///     the current media owner at its end. Without one, never resume.
    ///   - isFadingToSleep: Whether a sleep timer is fading the book out. An
    ///     interruption's pause ends that timer, so the book played on after a
    ///     call with none, all night.
    mutating func respond(
        to event: PhoneAudioEvent, bookCountsAsPlaying: Bool, readerID: UUID? = nil, isFadingToSleep: Bool = false
    ) -> PhoneAudioResponse {
        switch event {
        case .interruptionBegan(let becauseRouteDisconnected):
            isInterrupted = true
            isActive = false
            if becauseRouteDisconnected {
                return respondToLostRoute(bookCountsAsPlaying: bookCountsAsPlaying)
            }
            guard bookCountsAsPlaying else { return .nothing }
            interruptedReaderID = isFadingToSleep ? nil : readerID
            return .pauseAndSave

        case .interruptionEnded(let shouldResume):
            isInterrupted = false
            // Even a refused end consumes the request, so a late second
            // end cannot start a book the listener has since returned to.
            defer { interruptedReaderID = nil }
            guard shouldResume, !bookCountsAsPlaying, let readerID, readerID == interruptedReaderID else {
                return .nothing
            }
            return .resumeReader(readerID: readerID)

        case .routeChanged(let reason):
            switch reason {
            case .oldDeviceUnavailable, .noSuitableRouteForCategory:
                // With no route for the category, nothing can be heard either.
                return respondToLostRoute(bookCountsAsPlaying: bookCountsAsPlaying)
            case .newDeviceAvailable, .wakeFromSleep, .routeConfigurationChange:
                return .invalidateBackend
            case .override, .categoryChange, .unknown:
                // Apple: media apps "should not" pause for an override. A
                // category change is this app's own, at launch and after a
                // media reset.
                return .nothing
            }

        case .engineConfigurationChanged:
            return bookCountsAsPlaying ? .restartFromPlace : .invalidateBackend

        case .mediaServicesReset:
            isInterrupted = true
            isActive = false
            interruptedReaderID = nil
            return .rebuildAudioObjects
        }
    }

    /// The listener paused during an interruption, as Siri's remote commands
    /// can: Apple's guide says to keep track of those, and the book then waits
    /// for Play when the interruption ends.
    mutating func listenerPaused() {
        interruptedReaderID = nil
    }

    /// The session became active, so the audio is the app's again, whether or
    /// not the end of an interruption was ever told. A late end changes nothing.
    mutating func activationSucceeded() {
        isActive = true
        isInterrupted = false
        interruptedReaderID = nil
    }

    /// The session became active for a sound's preview, mixing with another
    /// app's audio (`PhoneSoundPreview.mix`). That gives the book nothing
    /// back: one that the other app interrupted still waits for the end of it.
    mutating func previewActivated() {
        isActive = true
    }

    /// The session is no longer the app's, or may not be: the app let it go,
    /// a recorder took it over, or iOS may have taken it from the suspended
    /// app without a word. Only the next activation makes it active again.
    mutating func sessionLetGo() {
        isActive = false
    }

    /// The output went away: the interruption that came with it, or came
    /// before it, can no longer play the book on, since that would be through
    /// the speaker. Apple's guide says to pause here, and only Play starts
    /// the book.
    private mutating func respondToLostRoute(bookCountsAsPlaying: Bool) -> PhoneAudioResponse {
        interruptedReaderID = nil
        return bookCountsAsPlaying ? .pauseForLostRoute : .noteLostRoute
    }
}

/// How the iPhone's Settings play a short sound that the listener asks to
/// hear (B49). Every other short sound is part of audio the app already holds;
/// a preview has to be heard without any, and still stops no other app.
enum PhoneSoundPreview: Equatable, Sendable {
    /// The app holds the audio already: the sound is part of it.
    case join
    /// Another app plays: the sound mixes with it, and it plays on.
    case mix
    /// Nothing plays: the audio is asked for as the voice's preview asks for
    /// it, which is refused, with a word, while a recording holds it.
    case ask

    /// The way for the session as it is now.
    init(isActive: Bool, isHeldForRecording: Bool, anotherAppPlays: Bool) {
        if isHeldForRecording {
            self = .ask
        } else if isActive {
            self = .join
        } else {
            self = anotherAppPlays ? .mix : .ask
        }
    }
}
