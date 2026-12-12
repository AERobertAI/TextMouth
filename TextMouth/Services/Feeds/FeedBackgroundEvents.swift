import Foundation
import TextMouthBase

// MARK: - The System's Completion Handler (FR53, phase F3)

/// Keeps the handler the system gives the app when it wakes or launches it
/// for the background session's events
/// (`application(_:handleEventsForBackgroundURLSession:completionHandler:)`),
/// and calls it, once, on the main actor, when the app has handled them.
///
/// Apple's rule: the handler is called once the session's delegate has heard
/// `urlSessionDidFinishEvents(forBackgroundURLSession:)`, and calling it tells
/// the system the app may be suspended again. A file that arrived is first
/// imported into its item's package, which takes a moment more than the
/// delegate's own methods do, so the handler also waits until no arrived file
/// is still being imported (`isBusy`), though never longer than `limit` after
/// it was given: the system allows the app only seconds, and an import cut
/// off by a suspension goes on when the app next runs.
///
/// Plain logic, with the wait injected, so the Mac's test host runs it.
@MainActor
final class FeedBackgroundEvents {
    /// The longest the handler is kept after the system gave it. The system
    /// documents no figure for the time it allows; this is a guess well
    /// inside the "few seconds" to half a minute Apple's engineers speak of.
    static let limit: Duration = .seconds(20)

    /// Whether an arrived file is still being imported.
    var isBusy: @MainActor () -> Bool = { false }

    /// The system's handler, while one is kept. It is UIKit's own closure,
    /// which is not Sendable: it is given, kept, and called on the main actor.
    private var handler: (() -> Void)?
    /// Whether the session said its events are all delivered, since the
    /// handler now kept was given.
    private var eventsAreDelivered = false
    /// Counts the handlers given, so a limit that runs out late never calls
    /// a later handler.
    private var generation = 0
    /// Waits for a duration; a test's own ends when the test says.
    private let wait: @MainActor (Duration) async -> Void
    /// The longest a handler is kept.
    private let limit: Duration

    /// Bookkeeping that keeps a handler for `limit` at most, measured by `wait`.
    init(
        limit: Duration = FeedBackgroundEvents.limit,
        wait: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.limit = limit
        self.wait = wait
    }

    /// Whether a handler is kept, not yet called.
    var isHolding: Bool {
        handler != nil
    }

    /// Keeps `handler`, the system's, until the events are delivered and
    /// nothing is being imported, or the limit passes. A handler still kept
    /// from before is called first: the system gave a new one.
    func hold(_ handler: @escaping () -> Void) {
        callHandler(because: "the system gave another") // l10n: no (debug log text)
        self.handler = handler
        eventsAreDelivered = false
        generation += 1
        let held = generation
        Task { @MainActor [weak self, wait, limit] in
            await wait(limit)
            guard let self, self.generation == held else { return }
            self.callHandler(because: "the limit passed") // l10n: no (debug log text)
        }
    }

    /// The session's delegate heard that every event was delivered
    /// (`urlSessionDidFinishEvents`). With no handler kept, as when the app
    /// was running all along, there is nothing to note.
    func sessionFinishedEvents() {
        guard handler != nil else { return }
        eventsAreDelivered = true
        reconsider()
    }

    /// Calls the handler if the app has now handled everything: asked again
    /// whenever an import ends.
    func reconsider() {
        guard eventsAreDelivered, !isBusy() else { return }
        callHandler(because: "every event is handled") // l10n: no (debug log text)
    }

    /// Calls the handler kept, if any, and forgets it.
    private func callHandler(because reason: String) {
        guard let handler else { return }
        self.handler = nil
        eventsAreDelivered = false
        DiagnosticLog.trace(.feeds, "background downloads: the system's completion handler called, since \(reason)")
        handler()
    }
}
