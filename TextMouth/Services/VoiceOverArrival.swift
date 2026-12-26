import Foundation

/// One arrival at a screen, window or sheet, including the return after dismissal (B104).
/// A reported landing may be silent. Neither app can tell whether VoiceOver spoke, so a landing on the
/// control finishes the arrival. Only a missing landing can lead to a second request.
struct VoiceOverArrival: Equatable, Sendable {
    /// Longer than the measured wait for the system's initial landing (up to one second after dismissal).
    static let patience: TimeInterval = 1.5

    /// In rounds 2–4 a followed request took at most 0.82 seconds on Mac and 1.48 on iPhone.
    /// The margins are estimates. These waits start at the first request, never at presentation.
    static let macRetryDelay: TimeInterval = 1.2
    static let phoneRetryDelay: TimeInterval = 2

    /// The title can arrive late, even after a successful request is on its way. A different control
    /// from the one the system chose is evidence that the listener has moved. Controls are told apart by
    /// their elements' `hash`: AppKit hands out a new object, equal to the last, at each landing on a segment.
    enum Landing: Equatable, Sendable {
        case target, title, other(Int)
    }

    /// Whether the system can still take VoiceOver off the control it chose by itself. In a sheet that comes up right
    /// after another one, it did so in 3 of 8 openings, 0.24 to 0.63 seconds later, for the sheet's title. Until the
    /// first wait is over, such a landing finishes nothing there, and the title leads to the one request.
    var systemMayMoveOn = false

    private var isReady = false
    private var origin: Landing?
    private(set) var requested = false
    private(set) var isOver = false

    /// A place can receive a landing before its control appears.
    mutating func placeIsReady() -> Bool {
        guard !isOver, !isReady else { return false }
        isReady = true
        return origin != nil && origin != .target && patienceRanOut()
    }

    /// Repeated notices for the same element and a late title leave the original deadline alone.
    mutating func voiceOverLanded(_ landing: Landing) -> Bool {
        guard !isOver else { return false }
        if landing == .target, systemMayMoveOn, !requested {
            origin = .target
            return false
        }
        // The first landing elsewhere counts as the system's own, even after a request. It often follows one
        // made early (in 20 of 29 books on the iPhone in round 4), and can override it: then the second request
        // is the cure. Only a landing on yet another control shows that the listener has moved.
        if landing == .target || (landing != .title && origin != nil && landing != origin) {
            isOver = true
            return false
        }
        if origin == nil { origin = landing }
        return patienceRanOut()
    }

    /// A key or mouse press, or the place going away, ends even a pending retry.
    mutating func cancel() {
        isOver = true
    }

    /// Ask once when the system lands elsewhere or the first wait expires.
    mutating func patienceRanOut() -> Bool {
        guard !isOver, isReady, !requested else { return false }
        requested = true
        return true
    }

    /// Check the system again in case its notification was lost or has not been delivered yet.
    mutating func retryIfNeeded(current: Landing?) -> Bool {
        guard !isOver, requested else { return false }
        if let current { _ = voiceOverLanded(current) }
        defer { isOver = true }
        return !isOver
    }
}

/// The two deadlines shared by both apps. Only the owner of the current arrival retains this wait.
/// Superseded timers can neither request focus nor finish the next arrival.
@MainActor
final class VoiceOverWait {
    typealias Reveal = @MainActor (@escaping @MainActor () -> Void) -> Void
    typealias Schedule = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void

    private var arrival = VoiceOverArrival()
    private let retryDelay: TimeInterval
    /// How long after VoiceOver's landing elsewhere it is asked, in a place where the system may move it on.
    private let settling: TimeInterval
    private let current: @MainActor () -> VoiceOverArrival.Landing?
    private let ask: @MainActor () -> Void
    private let finish: @MainActor (Bool) -> Void
    private let stillHere: @MainActor () -> Bool
    private let reveal: Reveal
    /// Run cleanup after a retry has written the binding, even when that takes another turn.
    private let afterRetry: Reveal
    private let schedule: Schedule

    /// Tests provide a clock and record requests without running VoiceOver.
    init(
        retryDelay: TimeInterval,
        settling: TimeInterval = 0,
        current: @escaping @MainActor () -> VoiceOverArrival.Landing?,
        ask: @escaping @MainActor () -> Void,
        finish: @escaping @MainActor (Bool) -> Void,
        stillHere: @escaping @MainActor () -> Bool = { true },
        reveal: @escaping Reveal = { $0() },
        afterRetry: @escaping Reveal = { $0() },
        schedule: @escaping Schedule = { delay, work in DispatchQueue.main.asyncAfter(deadline: .now() + delay) { work() } }
    ) {
        self.retryDelay = retryDelay
        self.settling = settling
        arrival.systemMayMoveOn = settling > 0
        self.current = current
        self.ask = ask
        self.finish = finish
        self.stillHere = stillHere
        self.reveal = reveal
        self.afterRetry = afterRetry
        self.schedule = schedule
    }

    /// Supply an initial landing only for places where the system may already have arrived.
    func begin(at initial: VoiceOverArrival.Landing?, patience: TimeInterval, immediately: Bool = false) {
        if let initial { _ = arrival.voiceOverLanded(initial) }
        if arrival.placeIsReady() || (immediately && arrival.patienceRanOut()) {
            request()
        } else if arrival.isOver {
            finish(initial == .target)
        } else {
            schedule(patience) { [weak self] in
                guard let self, !self.arrival.isOver, !self.arrival.requested else { return }
                guard self.canContinue() else { return }
                self.arrival.systemMayMoveOn = false
                // A notice can be missing even when the system returned to the row on its own.
                if let position = self.current() { self.landed(position) }
                else if self.arrival.patienceRanOut() { self.request() }
            }
        }
    }

    /// A landing may settle either wait, or bring forward the first request.
    func landed(_ landing: VoiceOverArrival.Landing) {
        guard canContinue() else { return }
        if arrival.voiceOverLanded(landing) {
            // Meanwhile another landing can still end the arrival.
            if settling > 0 { schedule(settling) { [weak self] in self?.request() } }
            else { request() }
        } else if arrival.isOver { finish(landing == .target) }
    }

    /// Stop both deadlines when the listener acts or the place goes away.
    func cancel() {
        arrival.cancel()
    }

    /// A sheet can disappear before a notice, during scrolling, or before either deadline.
    /// Abandon the wait once, even if an obsolete callback still holds it.
    private func canContinue() -> Bool {
        guard !arrival.isOver else { return false }
        guard stillHere() else {
            cancel()
            finish(false)
            return false
        }
        return true
    }

    /// Offscreen rows may not exist yet. A reveal cannot outlive the listener's decision,
    /// and time spent making the row is not time spent waiting for VoiceOver.
    private func request() {
        reveal { [weak self] in self?.sendFirstRequest() }
    }

    /// Only sending the request starts the retry clock. A synchronous landing can end the wait inside ask().
    private func sendFirstRequest() {
        guard canContinue() else { return }
        ask()
        guard !arrival.isOver else { return }
        schedule(retryDelay) { [weak self] in
            guard let self, !self.arrival.isOver else { return }
            guard self.canContinue() else { return }
            let position = self.current()
            guard !self.arrival.isOver else { return }
            if self.arrival.retryIfNeeded(current: position) {
                self.ask()
                // The request is final, but its destination must stay live until the deferred write.
                self.afterRetry { [weak self] in self?.finish(false) }
            } else {
                self.finish(position == .target)
            }
        }
    }
}

/// Which of VoiceOver's landings are in a web page, told by when they come (B287, the Mac).
///
/// AppKit has no element for what is in a page. As VoiceOver lands there it names any other one of the app's, such as "Heading 15 of 24" beside
/// the page, or it tells of no landing. Nothing in what it tells says so. But VoiceOver comes to a paragraph with the page's focus: it moves
/// that along with its cursor, and follows it where the app has moved it. Replayed over three runs on GitHub's Mac, with WebKit's taking of the
/// keyboard for the page's own word, this told all of 182 landings in a page from 113 in a sheet over it, judged by what VoiceOver said. No
/// landing in these runs was on a control beside a page that kept the keyboard.
struct VoiceOverPageLandings: Equatable, Sendable {
    /// How long after VoiceOver was brought into the page its landing may come: it took up to 0.2 seconds, and 0.29 once a sheet had closed.
    static let patience: TimeInterval = 0.5
    /// How long after that landing others belong to it. Once a sheet had closed there were up to three, the last up to 0.13 seconds after the first.
    static let echo: TimeInterval = 0.2
    /// How long after a move of its own VoiceOver may land: it took up to 0.03 seconds, and 0.19 to a link that Tab went to.
    static let ownMove: TimeInterval = 0.25

    /// Until when a landing is in the page.
    private var end: TimeInterval = -.infinity
    /// Whether the landings waited for follow a move that was made for VoiceOver, and not one of its own.
    private var follows = false

    /// VoiceOver is brought into the page, or to another place in it.
    mutating func voiceOverIsBrought(at now: TimeInterval) {
        (end, follows) = (now + Self.patience, true)
    }

    /// Whether VoiceOver is on its way to where it was brought.
    func isBrought(at now: TimeInterval) -> Bool { follows && now <= end }

    /// The page says that its focus moved: VoiceOver is where it was brought, or has moved in the page by itself.
    mutating func pageTookFocus(at now: TimeInterval) {
        if isBrought(at: now) { voiceOverIsBrought(at: now) } else { (end, follows) = (now + Self.ownMove, false) }
    }

    /// Whether the landing told of `now` is in the page. After a move of VoiceOver's own only one is: the next can be on a control beside
    /// the page already, where the listener has gone on to.
    mutating func takesLanding(at now: TimeInterval) -> Bool {
        guard now <= end else { return false }
        end = follows ? min(end, now + Self.echo) : -.infinity
        return true
    }
}

/// What the debug log says of a request that VoiceOver didn't follow, so that a failure that happens once explains itself (B240). It holds
/// roles, never an element's words, which can be a book's.
enum VoiceOverMiss {
    /// The line about the `request`th request, 1 or 2, for the control of `place`, a "sheet", "window" or "screen". Each of `facts` is a name and
    /// what was found; one that wasn't found is told as "none".
    static func line(request: Int, in place: String, facts: KeyValuePairs<String, String?>) -> String {
        let told = facts.map { " \($0.key)=\($0.value ?? "none")" }.joined()
        return "VOICEOVER_NOT_FOLLOWED: request=\(request) place=\(place)\(told)"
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
