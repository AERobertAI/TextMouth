import Foundation
import TextMouthBase

// MARK: - The System's Completion Handler (FR53, phase F3)

/// Keeps the handler the system gives the app when it wakes or launches it
/// for the background session's events
/// (`application(_:handleEventsForBackgroundURLSession:completionHandler:)`),
/// and calls it, once, on the main actor, when the app has handled them.
///
/// Apple's rule: the handler is called once the session's delegate has heard
/// `urlSessionDidFinishEvents(forBackgroundURLSession:)`, which says that every
/// event the session held is delivered, and not before; calling it tells the
/// system the app may be suspended again. A file that arrived is first
/// imported into its item's package, which takes a moment more than the
/// delegate's own methods do, so the handler also waits until no arrived file
/// is still being imported (`isBusy`), though never longer than `limit` after
/// the events were delivered: the system allows the app only so long, and an
/// import cut off by a suspension goes on when the app next runs. No limit
/// runs before the events are delivered, however long that takes.
///
/// Plain logic, with the wait injected, so the Mac's test host runs it.
@MainActor
final class FeedBackgroundEvents {
    /// The longest the handler is kept for an import after the events were
    /// delivered. A guess, not a documented figure: Apple's documentation
    /// gives none for how long the system lets the app run after waking it
    /// for its session's events.
    static let limit: Duration = .seconds(20)

    /// Whether an arrived file is still being imported.
    var isBusy: @MainActor () -> Bool = { false }

    /// The system's handlers kept, in the order given: more than one only
    /// when the system woke the app again before the events of an earlier
    /// wake were delivered. UIKit's own closures, which are not Sendable:
    /// each is given, kept, and called on the main actor.
    private var handlers: [() -> Void] = []
    /// Whether the session said its events are all delivered, since the
    /// latest handler kept was given.
    private var eventsAreDelivered = false
    /// Counts the deliveries and the calls, so a limit that runs out late
    /// never calls a handler given since it began.
    private var generation = 0
    /// Waits for a duration; a test's own ends when the test says.
    private let wait: @MainActor (Duration) async -> Void
    /// The longest a handler is kept after the events were delivered.
    private let limit: Duration

    /// Bookkeeping that keeps a handler for `limit` at most after the events
    /// are delivered, measured by `wait`.
    init(
        limit: Duration = FeedBackgroundEvents.limit,
        wait: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.limit = limit
        self.wait = wait
    }

    /// Whether a handler is kept, not yet called.
    var isHolding: Bool {
        !handlers.isEmpty
    }

    /// Keeps `handler`, the system's, until the events are delivered and
    /// nothing is being imported, or the limit after their delivery passes.
    /// Handlers kept from an earlier wake whose events were delivered are
    /// called first: the system woke the app again. Those whose events were
    /// not delivered yet wait with this one.
    func hold(_ handler: @escaping () -> Void) {
        if eventsAreDelivered {
            callHandlers(because: "the system gave another after the events were delivered") // l10n: no (debug log text)
        }
        handlers.append(handler)
        // A limit counting for the earlier wake never calls this handler.
        generation += 1
    }

    /// The session's delegate heard that every event was delivered
    /// (`urlSessionDidFinishEvents`): the handlers are called once nothing is
    /// being imported, or when the limit passes. With no handler kept, as
    /// when the app was running all along, there is nothing to note.
    func sessionFinishedEvents() {
        guard !handlers.isEmpty else { return }
        eventsAreDelivered = true
        generation += 1
        let delivered = generation
        Task { @MainActor [weak self, wait, limit] in
            await wait(limit)
            guard let self, self.generation == delivered else { return }
            self.callHandlers(because: "the limit passed") // l10n: no (debug log text)
        }
        reconsider()
    }

    /// Calls the handlers if the app has now handled everything: asked again
    /// whenever an import ends.
    func reconsider() {
        guard eventsAreDelivered, !isBusy() else { return }
        callHandlers(because: "every event is handled") // l10n: no (debug log text)
    }

    /// Calls the handlers kept, if any, in the order given, and forgets them.
    private func callHandlers(because reason: String) {
        guard !handlers.isEmpty else { return }
        let called = handlers
        handlers = []
        eventsAreDelivered = false
        generation += 1
        DiagnosticLog.trace(.feeds, "background downloads: the system's completion handler called, since \(reason)")
        for handler in called {
            handler()
        }
    }
}
