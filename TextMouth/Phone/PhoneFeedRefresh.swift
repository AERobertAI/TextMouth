import Foundation
import os
import TextMouthBase

// PhoneFeedRefresh.swift: the iPhone's refresh of every feed in the background
// (FR53, phase F2), as plain types the Mac's test host runs with a stand-in for
// the system's scheduler and its task. The system's own halves are in
// `PhoneFeedRefreshTask.swift`, on iOS.
//
// What iOS decides: when the task runs, and whether it runs at all. A request
// only names the earliest moment, which is the Mac's refresh interval from now;
// the system then picks a moment by how the app is used, the battery, and the
// network, and never while Low Power Mode is on or Background App Refresh is
// off for TextMouth.

/// One request for the system's refresh task: which task, and the earliest
/// moment it may run.
struct PhoneFeedRefreshRequest: Equatable, Sendable {
    /// The task's identifier, which the iPhone's Info.plist permits.
    let identifier: String
    /// The earliest moment the system may run the task.
    let earliestBegin: Date
}

/// What the schedule asks of the system's scheduler (`BGTaskScheduler`), or of
/// a test's stand-in.
struct PhoneFeedRefreshScheduler {
    /// Submits a request, replacing the one waiting under the same identifier.
    /// It throws when the system takes none, as with Background App Refresh
    /// off, or in the simulator.
    var submit: @MainActor (PhoneFeedRefreshRequest) throws -> Void
    /// Withdraws the request waiting under an identifier, if there is one.
    var cancel: @MainActor (String) -> Void
}

/// Background App Refresh for TextMouth, as iOS reports it
/// (`UIApplication.backgroundRefreshStatus`), in a plain type the Mac's test
/// host runs.
enum PhoneBackgroundRefreshStatus: Equatable, Sendable {
    /// iOS may give TextMouth time in the background.
    case available
    /// Off for TextMouth, or for every app: turned off in the iPhone's
    /// Settings, or by Low Power Mode, which "turns off Background App
    /// Refresh" until it ends (Apple's support article 101604).
    case denied
    /// Off by a restriction the person can't lift, such as parental controls.
    case restricted
}

/// The system's task while it runs, or a test's stand-in: how its end is
/// told, and how the system says its time is up.
protocol PhoneFeedRefreshTaskHandle: Sendable {
    /// Tells the system the task has ended. Called once, from any thread.
    func complete(success: Bool)
    /// Sets what the system calls, on a thread of its own, shortly before the
    /// task's time is up.
    func onExpiration(_ handler: @escaping @Sendable () -> Void)
}

/// The iPhone's background refresh of every feed: the scheduling decision, the
/// moments it is made at, and one run of the task.
@MainActor
enum PhoneFeedRefresh {
    /// The task's identifier, one of the iPhone's
    /// `BGTaskSchedulerPermittedIdentifiers` (`Scripts/ios/sync-info-plist.py`).
    nonisolated static let taskIdentifier = "com.textmouth.TextMouth.iOS.feeds.refresh" // l10n: no (a background task's identifier)

    // MARK: The Decision

    /// The request to make now, or nil for none: the Mac's refresh interval is
    /// the earliest start, so "Only at launch and when I ask" (no interval)
    /// asks for no task, and neither does a library known to hold no
    /// subscribed feed. `subscribedFeeds` is nil while the feeds have not been
    /// read yet, as at launch, which asks all the same: a request already
    /// waiting must not be withdrawn for want of knowing.
    nonisolated static func request(interval: TimeInterval?, subscribedFeeds: Int?, now: Date) -> PhoneFeedRefreshRequest? {
        guard let interval, interval > 0, subscribedFeeds != 0 else { return nil }
        return PhoneFeedRefreshRequest(identifier: taskIdentifier, earliestBegin: now.addingTimeInterval(interval))
    }

    /// Makes the decision and carries it out with `scheduler`: submits the
    /// request, or withdraws the one waiting when none is to be made. A
    /// request the system refuses is noted in the debug log and nothing else:
    /// feeds still refresh while TextMouth is open.
    /// - Returns: The request submitted, or nil when none was, or it was refused.
    @discardableResult
    static func schedule(
        with scheduler: PhoneFeedRefreshScheduler,
        interval: TimeInterval?,
        subscribedFeeds: Int?,
        now: Date
    ) -> PhoneFeedRefreshRequest? {
        guard let request = request(interval: interval, subscribedFeeds: subscribedFeeds, now: now) else {
            scheduler.cancel(taskIdentifier)
            return nil
        }
        do {
            try scheduler.submit(request)
            return request
        } catch {
            DiagnosticLog.trace(.feeds, "the system took no background refresh request: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: The Note in Settings

    /// What the Feeds section says while iOS gives TextMouth no time in the
    /// background, or nil for nothing: Low Power Mode, when it is on, since
    /// it turns Background App Refresh off for every app and TextMouth's own
    /// switch is then as the person left it; otherwise Background App Refresh
    /// itself. A restriction says nothing, by Apple's rule for
    /// `backgroundRefreshStatus`: "Don't warn the user if the value of this
    /// property is set to `UIBackgroundRefreshStatus.restricted`", since the
    /// person "can't enable Background App Refresh".
    nonisolated static func refusalNote(_ status: PhoneBackgroundRefreshStatus, isLowPowerMode: Bool) -> String? {
        guard status == .denied else { return nil }
        return isLowPowerMode ? PhoneSettingsWording.lowPowerModeStopsBackgroundRefresh : PhoneSettingsWording.backgroundRefreshOff
    }

    // MARK: The Moments

    /// Schedules at the moments the plan names: now, which is the run's start,
    /// and each time the app goes to the background; and again whenever
    /// `scheduleNow` is called by another, as a run of the task does for the
    /// run after it.
    static func install(on lifeCycle: PhoneLifeCycle, scheduleNow: @escaping @MainActor () -> Void) {
        scheduleNow()
        lifeCycle.onDidEnterBackground(scheduleNow)
    }

    /// Reserve most of a background refresh for feeds and saving their
    /// records: whether the receipts came within `budget` (`mayCheck`).
    /// Cancelling our waiter must never cancel a shared library exchange.
    static func receiptsReady(
        within budget: Duration = .seconds(5),
        exchange: @escaping @MainActor () async -> Void
    ) async -> Bool {
        let (answers, reply) = AsyncStream<Bool>.makeStream()
        let waiter = Task {
            guard !Task.isCancelled else { return }
            await exchange()
            reply.yield(true)
        }
        let deadline = Task {
            do { try await Task.sleep(for: budget) } catch { return }
            reply.yield(false)
        }
        defer {
            reply.finish()
            deadline.cancel()
            waiter.cancel()
        }
        var iterator = answers.makeAsyncIterator()
        return await iterator.next() == true
    }

    /// Whether an automatic check may begin: once `exchange` has brought the
    /// other devices' receipts, so that an item announced there isn't
    /// announced here too, or, on the screen, once the wait for them is over.
    ///
    /// In the background late receipts put the check off: iOS gives it little
    /// time, and runs another. On the screen there may be no other, as with
    /// "Only at launch and when I ask". A launch whose sync was slow then
    /// checked no feed and said nothing of it, and an episode heard of twice
    /// is better than one that never comes.
    /// - Parameter inBackground: Asked once the wait is over, since TextMouth
    ///   can leave the screen or come to it meanwhile.
    static func mayCheck(
        within budget: Duration = .seconds(5),
        inBackground: @MainActor () -> Bool,
        exchange: @escaping @MainActor () async -> Void
    ) async -> Bool {
        let isReady = await receiptsReady(within: budget, exchange: exchange)
        return isReady || !inBackground()
    }

    // MARK: One Run

    /// Runs the task once: asks for the run after this one, refreshes, and
    /// tells the system how it ended. When the system says the time is up,
    /// the task is completed at once, as not having succeeded, and the refresh
    /// is cut short; whichever end comes first is the one told.
    ///
    /// Nothing here speaks: a background refresh says nothing aloud (the
    /// iPhone spec's rule that the book is the feedback).
    /// - Parameters:
    ///   - task: The system's task, or a test's stand-in.
    ///   - reschedule: Asks for the next run.
    ///   - refresh: Refreshes every feed, returning once it has ended.
    ///   - cutShort: Stops the refresh under way.
    /// - Returns: The refresh's work, which a test may await.
    @discardableResult
    static func run(
        _ task: any PhoneFeedRefreshTaskHandle,
        reschedule: @MainActor () -> Void,
        refresh: @escaping @MainActor () async -> Void,
        cutShort: @escaping @MainActor () -> Void
    ) -> Task<Void, Never> {
        reschedule()
        let end = PhoneFeedRefreshEnd(task)
        let work = Task { @MainActor in
            await refresh()
            end.complete(success: true)
        }
        task.onExpiration {
            // On the system's thread: the end is told before anything else,
            // since the system waits for nothing once the time is up.
            end.complete(success: false)
            Task { @MainActor in
                cutShort()
                work.cancel()
            }
        }
        return work
    }
}

/// The end of one run of the refresh task, told to the system once, by
/// whichever comes first: the refresh ending, or the time running out.
final class PhoneFeedRefreshEnd: Sendable {
    /// The task whose end is told.
    private let task: any PhoneFeedRefreshTaskHandle
    /// Whether the end was told, under a lock, since the system says the time
    /// is up on a thread of its own.
    private let isTold = OSAllocatedUnfairLock(initialState: false)

    /// The end of `task`, not told yet.
    init(_ task: any PhoneFeedRefreshTaskHandle) {
        self.task = task
    }

    /// Tells the system the task ended, unless it was told already.
    func complete(success: Bool) {
        let isFirst = isTold.withLock { told -> Bool in
            defer { told = true }
            return !told
        }
        if isFirst {
            task.complete(success: success)
        }
    }
}
