import BackgroundTasks
import Foundation
import os
import TextMouthBase
import UIKit

/// The system's halves of the iPhone's background refresh of every feed (FR53,
/// phase F2): its scheduler, its task, and where both are joined to the app.
/// What is asked for, and when, is `PhoneFeedRefresh`'s, in plain types the
/// Mac's test host runs. Nothing here has run on an iPhone.
///
/// Apple's rules this follows: the launch handler is registered "before the
/// end of the app launch sequence", under an identifier the Info.plist names
/// in `BGTaskSchedulerPermittedIdentifiers`, with the `fetch` background mode;
/// a request names only the earliest moment, and the system decides when the
/// task runs; and the task is told its end (`setTaskCompleted`) when the
/// refresh ends or the system says its time is up, whichever is first.
@MainActor
enum PhoneFeedBackgroundRefresh {
    /// Registers the task's handler and makes the first request, once, as the
    /// app launches; each move to the background asks again
    /// (`PhoneFeedRefresh.install(on:scheduleNow:)`). Nothing is registered in
    /// a process hosting tests, which schedules no work of its own.
    static func install(on model: PhoneAppModel) {
        guard !TextMouthRuntime.current.isHostedTest else { return }
        let center = model.library.feeds
        let scheduleNow: @MainActor () -> Void = {
            PhoneFeedRefresh.schedule(
                with: .system,
                interval: center.settings.refreshInterval,
                // Unknown until the records are read, as at launch.
                subscribedFeeds: center.store.hasLoaded ? center.feeds.filter(\.isSubscribed).count : nil,
                now: Date()
            )
        }
        // On the main queue, so the run begins where the engine lives.
        let isRegistered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: PhoneFeedRefresh.taskIdentifier,
            using: .main
        ) { launched in
            // The system's task is not Sendable: it goes behind a lock before
            // anything else sees it.
            let task = PhoneFeedRefreshSystemTask(launched)
            MainActor.assumeIsolated {
                DiagnosticLog.event(.feeds, "FEED_BACKGROUND_REFRESH: the system gave the app time to refresh every feed")
                PhoneFeedRefresh.run(
                    task,
                    reschedule: scheduleNow,
                    refresh: { await center.refreshInBackground() },
                    cutShort: { center.cutRefreshShort() }
                )
            }
        }
        guard isRegistered else {
            DiagnosticLog.event(.feeds, "FEED_BACKGROUND_REFRESH: the system refused the task's handler; feeds refresh only while TextMouth is open")
            return
        }
        PhoneFeedRefresh.install(on: model.lifeCycle, scheduleNow: scheduleNow)
    }

    /// Whether the person, or a restriction, has turned Background App
    /// Refresh off for TextMouth in the iPhone's own Settings: the system
    /// then runs no refresh, whatever is asked, and the Feeds settings say so.
    static var isRefusedBySystem: Bool {
        UIApplication.shared.backgroundRefreshStatus != .available
    }
}

extension PhoneFeedRefreshScheduler {
    /// The system's scheduler.
    @MainActor static var system: PhoneFeedRefreshScheduler {
        PhoneFeedRefreshScheduler(
            submit: { request in
                let systemRequest = BGAppRefreshTaskRequest(identifier: request.identifier)
                systemRequest.earliestBeginDate = request.earliestBegin
                try BGTaskScheduler.shared.submit(systemRequest)
            },
            cancel: { identifier in
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            }
        )
    }
}

/// The system's refresh task, behind a lock: it is not Sendable, and the
/// refresh's end and the system's own expiry reach it from different threads.
/// Only the lock's closures touch it, as `PhoneExportBackgroundTask` keeps its
/// own task.
final class PhoneFeedRefreshSystemTask: PhoneFeedRefreshTaskHandle {
    /// The system's task.
    private let task: OSAllocatedUnfairLock<BGTask>

    /// A handle on `task`, which the system has just launched.
    init(_ task: BGTask) {
        self.task = OSAllocatedUnfairLock(uncheckedState: task)
    }

    func complete(success: Bool) {
        task.withLockUnchecked { $0.setTaskCompleted(success: success) }
    }

    func onExpiration(_ handler: @escaping @Sendable () -> Void) {
        task.withLockUnchecked { $0.expirationHandler = handler }
    }
}
