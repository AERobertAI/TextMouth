import Foundation

/// One arrival of VoiceOver at a place, and the one decision it holds: whether the app asks VoiceOver to move to the place's
/// control, and when (B104). A place is a window, a sheet or a screen that has just opened, or the one a sheet has just
/// closed over. Both apps run every arrival through this value; `VoiceOverLanding` feeds it on each.
///
/// The system moves VoiceOver by itself when a place opens or closes, and tells the app where it landed. So the app waits
/// for that landing and never guesses at a time:
/// - A landing on the control ends the arrival with nothing asked: VoiceOver's own memory of where it was, or the
///   keyboard's focus, which it follows, has done it.
/// - A landing elsewhere, once the place is ready, is answered by one request. One made before the place is ready would
///   name a control that isn't there yet, so it waits for `placeIsReady()`.
/// - Whatever follows a request is the listener's or the system's, and is never answered: an arrival asks once at most.
/// - Once the listener has pressed a key or the mouse, the arrival is over, asked or not.
/// - If VoiceOver runs and has reported no landing at all `patience` after the place was ready, the arrival asks once: the
///   only wait there is, for a system that never says where VoiceOver went.
///
/// A plain value with no clock, so a test drives it by calls alone. Each call that can ask returns whether to ask now.
struct VoiceOverArrival: Equatable, Sendable {
    /// How long after the place is ready an arrival waits for VoiceOver's own landing before it asks unprompted, in
    /// seconds. Longer than VoiceOver took to land by itself where that was measured (up to 1 second after a sheet had
    /// closed on the iPhone simulator, GitHub run 50486748610); how much longer is a guess.
    static let patience: TimeInterval = 1.5

    /// Whether the place can be asked for its control: it has appeared, and the control is in it.
    private var isReady = false
    /// Whether VoiceOver stands in the place, on something that is not the control.
    private var hasStrayed = false
    /// Whether the arrival has ended: it asked, VoiceOver reached the control, the listener acted, or the place went.
    private(set) var isOver = false

    /// An arrival at a place that isn't ready yet, with VoiceOver not yet in it.
    init() {}

    /// The place has appeared with its control in it. Returns whether to ask now: only when VoiceOver got there first and
    /// stands elsewhere.
    mutating func placeIsReady() -> Bool {
        guard !isOver, !isReady else { return false }
        isReady = true
        return hasStrayed ? ask() : false
    }

    /// VoiceOver landed in the place: on its control (`onTarget`) or elsewhere. Returns whether to ask now.
    mutating func voiceOverLanded(onTarget: Bool) -> Bool {
        guard !isOver else { return false }
        if onTarget {
            isOver = true
            return false
        }
        hasStrayed = true
        return isReady ? ask() : false
    }

    /// The listener pressed a key or the mouse in the place: from here on VoiceOver is theirs.
    mutating func listenerActed() {
        isOver = true
    }

    /// The place or its control has gone: nothing is left to ask for.
    mutating func placeLeft() {
        isOver = true
    }

    /// `patience` has passed since the place was ready. Returns whether to ask now: only while VoiceOver has reported
    /// no landing in the place at all.
    mutating func patienceRanOut() -> Bool {
        guard !isOver, isReady else { return false }
        return ask()
    }

    /// The arrival's one request: it ends the arrival, so nothing can ask again.
    private mutating func ask() -> Bool {
        isOver = true
        return true
    }
}

/// How a control that SwiftUI draws is told from others and asked for, where VoiceOver's focus is held in an
/// `AccessibilityFocusState` (the iPhone's screens). Both rules are what round 1 of B104's focus bench disproved the
/// opposite of, kept apart from the views so that a test holds them.
enum VoiceOverFocusStateRule {
    /// Whether VoiceOver, landed on an element whose accessibility identifier is `landedIdentifier`, is on the control
    /// marked `mark`. Only the landed element says so: the focus state can hold the control's value while VoiceOver
    /// stands elsewhere, so it is not asked. A control with no mark is never known to be landed on.
    static func isOnControl(landedIdentifier: String?, mark: String?) -> Bool {
        mark != nil && landedIdentifier == mark
    }

    /// Asks for the control bound to `value`: clears the state with `write`, lets a turn pass with `afterATurn`, and
    /// writes the value. Writing the value alone asks for nothing when the state already holds it.
    @MainActor
    static func request<Value>(
        _ value: Value,
        write: @escaping @MainActor (Value?) -> Void,
        afterATurn: (@escaping @MainActor () -> Void) -> Void
    ) {
        write(nil)
        afterATurn { write(value) }
    }
}
