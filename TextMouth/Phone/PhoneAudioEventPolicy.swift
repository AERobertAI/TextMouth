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
    /// The interruption that paused the book is over: it plays on.
    case resume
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

    /// Whether the book was playing when the interruption under way began, so
    /// that the interruption itself paused it, and no end, route loss, reset,
    /// activation, or Pause from the listener has since said it shouldn't play
    /// on. A book the listener had paused before a call never starts by itself
    /// as the call ends (the engineer's review, F24).
    private(set) var wasPlayingWhenInterrupted = false

    /// Whether the system has taken the audio away and not given it back:
    /// from an interruption's beginning or a media reset until the
    /// interruption's end, or until an activation succeeds, since "there is no
    /// guarantee that a begin interruption will have a corresponding end"
    /// (Apple's guide). While this holds, a speech synthesizer's cancel that
    /// the app didn't ask for is the interruption's doing, and no refusal of
    /// the text.
    private(set) var isInterrupted = false

    /// A media reset still explains a cancelled utterance, but unlike a
    /// call it has no matching end event to unblock the next preview.
    private(set) var blocksCues = false

    /// What happens on `event`.
    ///
    /// - Parameters:
    ///   - event: What the system did.
    ///   - bookCountsAsPlaying: Whether the book is playing, or about to,
    ///     as the reader counts it for the system's media commands.
    mutating func respond(to event: PhoneAudioEvent, bookCountsAsPlaying: Bool) -> PhoneAudioResponse {
        switch event {
        case .interruptionBegan(let becauseRouteDisconnected):
            isInterrupted = true
            blocksCues = true
            if becauseRouteDisconnected {
                return respondToLostRoute(bookCountsAsPlaying: bookCountsAsPlaying)
            }
            guard bookCountsAsPlaying else { return .nothing }
            wasPlayingWhenInterrupted = true
            return .pauseAndSave

        case .interruptionEnded(let shouldResume):
            isInterrupted = false
            blocksCues = false
            let plays = shouldResume && wasPlayingWhenInterrupted && !bookCountsAsPlaying
            wasPlayingWhenInterrupted = false
            return plays ? .resume : .nothing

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
            blocksCues = false
            wasPlayingWhenInterrupted = false
            return .rebuildAudioObjects
        }
    }

    /// The listener paused during an interruption, as Siri's remote commands
    /// can: Apple's guide says to keep track of those, and the book then waits
    /// for Play when the interruption ends.
    mutating func listenerPaused() {
        wasPlayingWhenInterrupted = false
    }

    /// The session became active, so the audio is the app's again, whether or
    /// not the end of an interruption was ever told. A late end changes nothing.
    mutating func activationSucceeded() {
        isInterrupted = false
        blocksCues = false
        wasPlayingWhenInterrupted = false
    }

    /// The output went away: the interruption that came with it, or came
    /// before it, can no longer play the book on, since that would be through
    /// the speaker. Apple's guide says to pause here, and only Play starts
    /// the book.
    private mutating func respondToLostRoute(bookCountsAsPlaying: Bool) -> PhoneAudioResponse {
        wasPlayingWhenInterrupted = false
        return bookCountsAsPlaying ? .pauseForLostRoute : .noteLostRoute
    }
}

/// Ownership of the phone's playback session. A paused book keeps its
/// ordinary nonmixing session until an explicit exit or interruption.
/// Cues and idle summaries may borrow it but may only open a mixing one.
struct PhoneCuePolicy {
    private(set) var bookActive = false
    private var borrowers: Set<UUID> = []
    private(set) var pendingExit: UUID?

    /// A phone call can already be under way when the app launches, so
    /// there may have been no interruption notification for it.
    /// Configure once for overlapping idle cues and summaries. A failure
    /// creates no borrower and a later request tries again. Borrowing the
    /// book's session gives the cue no right to deactivate it.
    mutating func begin(
        _ id: UUID, recording: Bool, interrupted: Bool, inCall: Bool,
        configureMix: () -> Bool
    ) -> Bool {
        guard !recording, !interrupted, !inCall, pendingExit == nil else { return false }
        if bookActive { return true }
        guard !borrowers.isEmpty || configureMix() else { return false }
        borrowers.insert(id)
        return true
    }

    /// Only the last live borrower gives back a mixing session.
    mutating func ended(_ id: UUID) -> Bool {
        // An exit owns the whole mix until the stop completes. Keep its
        // ownership visible even if the timer fires during the stop.
        guard pendingExit == nil else { return false }
        return borrowers.remove(id) != nil && borrowers.isEmpty
    }

    /// Play takes over even midway through a cue. Its late completion
    /// must not clear the book's new Now Playing ownership.
    mutating func bookBegan() {
        reset()
        bookActive = true
    }

    /// Reserve an idle exit before awaiting the sound queue. Joining a
    /// second exit is unnecessary, and a stale exit must not win a race.
    mutating func beginExit() -> UUID? {
        guard pendingExit == nil else { return nil }
        let id = UUID()
        pendingExit = id
        return id
    }

    /// Recheck ownership and new requests after the asynchronous stop.
    mutating func finishExit(_ id: UUID, bookWaiting: Bool) -> Bool {
        guard pendingExit == id else { return false }
        pendingExit = nil
        // Play itself cancels the exit. A queued request that hasn't
        // activated anything cannot inherit a mix whose players stopped.
        guard !bookWaiting || !borrowers.isEmpty else { return false }
        reset()
        return true
    }

    /// A recording must deactivate a live mix after stopping its players,
    /// before switching to the recorder's nonmixing category.
    mutating func takeForRecording() -> Bool {
        let mustDeactivate = !borrowers.isEmpty
        reset()
        return mustDeactivate
    }

    /// Interruptions, media resets and recording invalidate old callbacks.
    mutating func reset() {
        borrowers.removeAll()
        pendingExit = nil
        bookActive = false
    }
}
