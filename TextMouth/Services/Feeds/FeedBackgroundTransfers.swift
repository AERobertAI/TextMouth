import Foundation
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

// MARK: - Episode Downloads That Outlive the App's Run (FR53, phase F3)

/// The iPhone's transport of episodes' files (FR53, phase F3): every one a
/// task of one background session, which the system carries on while
/// TextMouth is suspended, and after it has ended TextMouth to make room.
///
/// A background session has one delegate for all its tasks and outlives the
/// process that started them, so nothing here ties a task to the code that
/// asked for it. Each task carries its item's name instead
/// (`FeedTransferName`, in the task's description), and this type keeps, by
/// item:
/// - the task under way (`running`), started for the download manager or
///   ahead of it, or found again after a launch;
/// - the download waiting for it (`waiters`), when the manager has reached
///   the item;
/// - the file that arrived while nobody waited (`arrived`), kept in the
///   folder of arrived downloads until the manager takes it.
///
/// What the manager sees is unchanged: it asks for one file at a time and
/// awaits it (`download(_:resumingFrom:to:progress:)`), and imports it
/// through its one import path. What is new:
/// - **Ahead of the manager.** Apple advises handing the system several
///   transfers at once, since one started from the background is put off at
///   the system's discretion. So the files of the items waiting in the
///   manager's queue are started early, `aheadLimit` at once at most
///   (`keep(_:)`), and each is handed over as the manager reaches its item.
/// - **After a launch.** The tasks still running, the files that arrived
///   meanwhile, and the transfers the system ended, as it ends every one when
///   the person closes the app from the app switcher, are told to the
///   manager (`activate(adopting:)`), which asks for their items again: a
///   running task is joined, an arrived file handed over, and an ended one
///   goes on from its resume data.
/// - **Networks.** A download the listener asked for uses cellular data only
///   when Settings' Download on cellular allows; otherwise the system holds
///   it until Wi-Fi. A change of the switch reaches the transfers under way
///   too (`followTheCellularChoice()`). One nobody asked for never uses
///   cellular data, and is not handed to the system at all on a network
///   with data limits, since the system would hold it rather than refuse
///   it, and the manager's queue behind it with it.
///
/// Everything here runs on the main actor; the session's delegate, on the
/// session's own queue, only moves each finished file to safety before it
/// tells of it (`FeedBackgroundSessionDelegate`).
@MainActor
final class FeedBackgroundTransfers: FeedEpisodeTransport {
    /// What the transfers work with.
    struct Environment {
        /// The feed network: how a request is made, whether this device is
        /// online, and the servers that asked to be left alone.
        var network: FeedNetwork
        /// This device's folder for files that arrived while nobody waited.
        var arrivedFolder: URL
        /// This device's folder for resume data, the download manager's own.
        var resumeFolder: URL
        /// Whether a download the listener asked for may use cellular data
        /// now (Settings' Download on cellular), read as each transfer
        /// begins and whenever the switch changes (`cellularChoiceChanged()`).
        var allowsCellular: @MainActor () -> Bool
        /// How many transfers run at once at most. A guess, not a measured
        /// limit: enough that the queue keeps moving while the app is
        /// suspended, few enough that a long queue cannot fill the disk
        /// before the manager has imported anything.
        var aheadLimit = 4
        /// Makes the session, which tells `FeedTransferEvents` what its
        /// tasks do: the system's background session, or a test's stand-in.
        var makeSession: @MainActor (FeedTransferEvents) -> any FeedTransferSession
    }

    /// A task under way, with the name it carries.
    private struct Running {
        let task: any FeedTransferTask
        let name: FeedTransferName
    }

    /// A download of the manager's that waits for its item's task.
    private struct Waiter {
        /// Tells this wait from an earlier one for the same item, so the
        /// cancellation of that one, arriving late, never ends this one.
        let id: Int
        /// The episode's file the download is of, from which a task that
        /// must start over is made again (`followTheCellularChoice()`).
        let ticket: FeedTransferTicket
        /// The wait, resumed once.
        let continuation: FeedOnceContinuation<FeedDownloadedFile>
        /// Where the manager wants the file.
        let destination: URL
        /// Hears the bytes written and expected.
        let progress: @Sendable (Int64, Int64) -> Void
    }

    /// What the transfers work with.
    private let environment: Environment
    /// The system's completion handler, kept until the app has handled what
    /// the system woke it for.
    let events: FeedBackgroundEvents
    /// The session, once `activate(adopting:)` has made it.
    private var session: (any FeedTransferSession)?
    /// Whether the transfers an earlier run left have been found again:
    /// until then nothing is started or stopped.
    private(set) var isReady = false
    /// The downloads waiting for `isReady`.
    private var readyWaits: [CheckedContinuation<Void, Never>] = []
    /// Whether the manager is being told of transfers to ask for again:
    /// meanwhile nothing is stopped, since the manager's list grows one item
    /// at a time.
    private var isAdopting = false
    /// Told the names of transfers nobody waits for.
    private var adopt: (@MainActor ([FeedTransferName]) -> Void)?
    /// The task under way of each item.
    private var running: [FeedTransferKey: Running] = [:]
    /// The manager's download waiting for each item's task.
    private var waiters: [FeedTransferKey: Waiter] = [:]
    /// The file of each item that arrived while nobody waited.
    private var arrived: [FeedTransferKey: FeedArrivedFile] = [:]
    /// The items no task is started for ahead of the manager: one whose
    /// task, started ahead, failed, so the manager hears why when it asks
    /// itself; and one whose download the manager just cancelled, which it
    /// still lists as wanted until its own download has ended.
    private var failedAhead: Set<FeedTransferKey> = []
    /// The episodes' files the manager wants now, in its order.
    private var wanted: [FeedTransferTicket] = []
    /// The items whose file arrived and is not imported yet, as far as the
    /// manager has said (`settled(_:)`).
    private var unsettled: Set<FeedTransferKey> = []
    /// The ends told before the earlier run's tasks were listed.
    private var earlyEnds: [FeedTransferEnd] = []
    /// How many waits there have been, which numbers each (`Waiter.id`).
    private var waitCount = 0
    /// Hears Download on cellular change, once `watchCellularChoice(_:in:)`
    /// has begun watching it.
    private var cellularWatch: PreferenceObserver?

    /// Transfers working with `environment`, idle until `activate(adopting:)`.
    init(environment: Environment, events: FeedBackgroundEvents = FeedBackgroundEvents()) {
        self.environment = environment
        self.events = events
        events.isBusy = { [weak self] in self?.unsettled.isEmpty == false }
    }

    // MARK: Where Things Stand

    /// The items with a task under way.
    var runningKeys: Set<FeedTransferKey> { Set(running.keys) }
    /// The items a download of the manager's waits for.
    var awaitedKeys: Set<FeedTransferKey> { Set(waiters.keys) }
    /// The items whose file arrived and waits for the manager.
    var arrivedKeys: Set<FeedTransferKey> { Set(arrived.keys) }

    // MARK: Beginning

    func activate(adopting adopt: @escaping @MainActor ([FeedTransferName]) -> Void) {
        self.adopt = adopt
        guard session == nil else { return }
        // The files an earlier run received are listed before the session
        // exists, so none it is about to deliver is taken for a stray.
        let leftBehind = FeedTransferArrivals.parked(in: environment.arrivedFolder)
        let session = environment.makeSession(FeedTransferEvents(
            progressed: { [weak self] identifier, written, expected in
                self?.taskProgressed(identifier, written: written, expected: expected)
            },
            ended: { [weak self] end in self?.taskEnded(end) },
            finishedEvents: { [weak self] in self?.events.sessionFinishedEvents() }
        ))
        self.session = session
        Task { @MainActor [weak self] in
            let tasks = await session.tasks()
            self?.becomeReady(tasks: tasks, leftBehind: leftBehind)
        }
    }

    /// Takes up what an earlier run left: the tasks still running, the files
    /// that arrived, and the ends told while the tasks were being listed.
    /// The manager is told every name, and what it does not ask for again
    /// is stopped and forgotten.
    private func becomeReady(tasks: [any FeedTransferTask], leftBehind: [FeedArrivedFile]) {
        var names: [FeedTransferName] = []
        for task in tasks {
            guard let name = FeedTransferName(taskDescription: task.transferDescription), running[name.key] == nil else {
                // A task without a name of this app's, or a second one for
                // its item, is nobody's.
                task.cancel()
                continue
            }
            running[name.key] = Running(task: task, name: name)
            names.append(name)
        }
        for file in leftBehind {
            if arrived[file.name.key] == nil {
                arrived[file.name.key] = file
                unsettled.insert(file.name.key)
                names.append(file.name)
            } else {
                FeedTransferArrivals.discard(file)
            }
        }
        isReady = true
        isAdopting = true
        for end in earlyEnds {
            names += handle(end)
        }
        earlyEnds = []
        if !names.isEmpty {
            DiagnosticLog.event(.feeds, "FEED_TRANSFERS_FOUND: \(names.count) download(s) from before this launch are asked for again")
            adopt?(names)
        }
        isAdopting = false
        reconcile()
        for wait in readyWaits {
            wait.resume()
        }
        readyWaits = []
    }

    /// Returns once the earlier run's transfers have been found again,
    /// beginning without the manager's word when it never gave it. A test
    /// awaits it rather than a guessed time.
    func ready() async {
        if session == nil {
            activate(adopting: adopt ?? { _ in })
        }
        guard !isReady else { return }
        await withCheckedContinuation { readyWaits.append($0) }
    }

    // MARK: One Download

    func download(
        _ ticket: FeedTransferTicket,
        resumingFrom resumeData: Data?,
        to destination: URL,
        progress: @escaping @Sendable (_ written: Int64, _ expected: Int64) -> Void
    ) async throws -> FeedDownloadedFile {
        // Cancelled already, the download ends here, before any task exists,
        // as one in the app's own session does (`FeedNetwork.download`).
        if Task.isCancelled {
            throw FeedTransferFailure(error: .cancelled, resumeData: resumeData)
        }
        await ready()
        let key = ticket.key
        // The manager asks itself now: whatever a task started ahead failed
        // with, this one says its own.
        failedAhead.remove(key)
        if let file = arrived.removeValue(forKey: key) {
            return try hand(file, to: destination, original: ticket.url)
        }
        if running[key] == nil {
            // The item's resume data is read again now the transfers are
            // ready: that of a transfer the system ended in an earlier run,
            // as it ends every one when the person closes the app from the
            // app switcher, is kept as the transfers are found
            // (`becomeReady(tasks:leftBehind:)`), which can be after the
            // manager read the item's resume data for this download.
            try start(ticket, resumingFrom: (try? Data(contentsOf: resumeDataFile(for: key))) ?? resumeData)
        }
        waitCount += 1
        let waitID = waitCount
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<FeedDownloadedFile, Error>) in
                waiters[key] = Waiter(
                    id: waitID,
                    ticket: ticket,
                    continuation: FeedOnceContinuation(continuation),
                    destination: destination,
                    progress: progress
                )
                // Cancelled since the check above, it ends at once.
                if Task.isCancelled {
                    cancelAwaited(key, wait: waitID)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancelAwaited(key, wait: waitID) }
        }
    }

    /// Stops the download the manager awaits for `key`, as Cancel means to:
    /// the wait ends as cancelled, with nothing to go on from, and the task
    /// is cancelled, so the system forgets what it downloaded. Only the wait
    /// numbered `wait` is stopped: one that has ended since, with a later
    /// download of the item waiting in its place, is left alone.
    private func cancelAwaited(_ key: FeedTransferKey, wait: Int) {
        guard waiters[key]?.id == wait, let waiter = waiters.removeValue(forKey: key) else { return }
        stopTask(of: key)
        // The manager still names the item as wanted until its download has
        // ended: no task is started for it ahead meanwhile.
        failedAhead.insert(key)
        waiter.continuation.resume(throwing: FeedTransferFailure(error: .cancelled, resumeData: nil))
    }

    /// Stops the task under way of `key`'s item, if there is one, so the
    /// system forgets what it downloaded, and removes the item's resume data
    /// with it. A task made from resume data takes over the partial file the
    /// resume data names, and cancelling it removes that file (Apple's DTS
    /// engineer, developer forums thread 792482), so resume data kept after
    /// its task stopped would name a file that is gone, and the next
    /// download of the item, going on from it, would fail.
    private func stopTask(of key: FeedTransferKey) {
        guard let stopped = running.removeValue(forKey: key) else { return }
        stopped.task.cancel()
        try? FileManager.default.removeItem(at: resumeDataFile(for: key))
    }

    /// Starts the task of `ticket`, going on from `resumeData` when given,
    /// after the checks a download in the app's own session makes before it
    /// is sent, and one more: a download nobody asked for is not started on a
    /// network with data limits.
    /// - Throws: `FeedTransferFailure`, when the download cannot start now.
    private func start(_ ticket: FeedTransferTicket, resumingFrom resumeData: Data?) throws {
        guard let session else {
            throw FeedTransferFailure(error: .cancelled, resumeData: resumeData)
        }
        // A background session takes only http and https addresses, and
        // TextMouth fetches nothing else in any session.
        guard FeedTransport.isWebAddress(ticket.url) else {
            throw FeedTransferFailure(error: .notAWebAddress, resumeData: nil)
        }
        let network = environment.network
        guard network.reachability.isOnline() else {
            throw FeedTransferFailure(error: .offline, resumeData: resumeData)
        }
        if let until = network.hostWaits.wait(for: ticket.url) {
            throw FeedTransferFailure(
                error: .tooManyRequests(host: FeedHost.of(ticket.url), retryAfter: until),
                resumeData: resumeData
            )
        }
        if ticket.isDiscretionary, let path = network.reachability.latestPath(), path.isExpensive || path.isConstrained {
            throw FeedTransferFailure(error: .constrainedNetwork, resumeData: resumeData)
        }
        launch(ticket, resumingFrom: resumeData, in: session)
    }

    /// Makes the task of `ticket` in `session`, names it by its item, and
    /// starts it: from `resumeData` when that was made under the cellular
    /// choice in force, and from the beginning otherwise.
    ///
    /// Resume data holds the request its transfer first sent, and a task made
    /// from it sends that request again, cellular choice and all. Resume data
    /// made while Download on cellular said otherwise, or by the app's own
    /// session before phase F3, whose requests always allow cellular data,
    /// would not follow the switch; so its task is cancelled before it
    /// starts, which removes the partial file the resume data names (Apple's
    /// DTS engineer, developer forums thread 792482), the resume data goes
    /// with it, and the item starts over.
    private func launch(_ ticket: FeedTransferTicket, resumingFrom resumeData: Data?, in session: any FeedTransferSession) {
        let allowsCellular = allowsCellular(for: ticket.name)
        var task = resumeData.map { session.makeTask(resumingFrom: $0) }
        if let resumed = task, resumed.requestAllowsCellular != allowsCellular {
            resumed.cancel()
            try? FileManager.default.removeItem(at: resumeDataFile(for: ticket.key))
            task = nil
            DiagnosticLog.event(.feeds, "FEED_TRANSFER_STARTS_OVER: resume data made under another cellular choice is not used")
        }
        let started = task ?? session.makeTask(for: request(for: ticket, allowsCellular: allowsCellular))
        started.transferDescription = ticket.name.taskDescription
        running[ticket.key] = Running(task: started, name: ticket.name)
        started.resume()
    }

    /// The request for `ticket`'s file: the feed network's, using cellular
    /// data only when `allowsCellular`.
    private func request(for ticket: FeedTransferTicket, allowsCellular: Bool) -> URLRequest {
        var request = environment.network.request(for: ticket.url, discretionary: ticket.isDiscretionary)
        request.allowsCellularAccess = allowsCellular
        return request
    }

    /// Whether the transfer of `name`'s item may use cellular data now: one
    /// the listener asked for when Download on cellular is on; one nobody
    /// asked for never, as the switch's hint promises. The request of a
    /// download nobody asked for already stays off expensive networks
    /// (`FeedNetwork.request(for:discretionary:)`), but iOS counts most
    /// cellular networks as expensive, not all (Apple's documentation of
    /// `allowsExpensiveNetworkAccess`).
    private func allowsCellular(for name: FeedTransferName) -> Bool {
        !name.isDiscretionary && environment.allowsCellular()
    }

    /// Hands the arrived file `file` to the manager at `destination`. Its
    /// item counts as not yet imported until the manager says so
    /// (`settled(_:)`).
    /// - Throws: `FeedTransferFailure`, when the file could not be moved.
    private func hand(_ file: FeedArrivedFile, to destination: URL, original: URL?) throws -> FeedDownloadedFile {
        do {
            try FeedTransferArrivals.hand(file, to: destination)
        } catch {
            unsettled.remove(file.name.key)
            let host = (file.finalURL ?? original).map(FeedHost.of) ?? FeedHost.serverName
            throw FeedTransferFailure(error: .connectionFailed(host: host, reason: error.localizedDescription), resumeData: nil)
        }
        unsettled.insert(file.name.key)
        return FeedDownloadedFile(file: destination, mimeType: file.mimeType, finalURL: file.finalURL ?? original ?? destination)
    }

    // MARK: What the Session Tells

    /// A task wrote more of its file: the download waiting for it hears.
    private func taskProgressed(_ identifier: Int, written: Int64, expected: Int64) {
        guard let key = running.first(where: { $0.value.task.transferIdentifier == identifier })?.key else { return }
        waiters[key]?.progress(written, expected)
    }

    /// A task ended, as the session's delegate tells it. Before the earlier
    /// run's tasks are listed, the end is kept for that moment.
    func taskEnded(_ end: FeedTransferEnd) {
        guard isReady else {
            earlyEnds.append(end)
            return
        }
        let unasked = handle(end)
        if !unasked.isEmpty {
            isAdopting = true
            adopt?(unasked)
            isAdopting = false
        }
        reconcile()
    }

    /// Takes one task's end: the download waiting for its item gets the file
    /// or the failure; with none waiting, a file is kept for the manager, and
    /// a failure's resume data is kept for the next download of the item.
    /// - Returns: The name to tell the manager, when the manager is not
    ///   asking for the item: a transfer from before this launch.
    private func handle(_ end: FeedTransferEnd) -> [FeedTransferName] {
        guard let name = end.name else {
            discardFile(of: end)
            return []
        }
        let key = name.key
        if let current = running[key] {
            guard current.task.transferIdentifier == end.taskIdentifier else {
                // The end of an earlier task of the item, stopped since, or
                // ended by the system in an earlier run and told after
                // another task of the item began: the one under way now is
                // the item's. Nothing will go on from what the earlier one
                // left, so its file goes, and the partial file its resume
                // data names is let go.
                discardFile(of: end)
                if case .failed(_, let resumeData?, _) = end.result {
                    releasePartialFile(of: resumeData)
                }
                return []
            }
            running[key] = nil
        }
        switch end.result {
        case .arrived(let file):
            if let waiter = waiters.removeValue(forKey: key) {
                do {
                    waiter.continuation.resume(returning: try hand(file, to: waiter.destination, original: nil))
                } catch {
                    waiter.continuation.resume(throwing: error)
                }
                return []
            }
            if let earlier = arrived.updateValue(file, forKey: key), earlier.file != file.file {
                FeedTransferArrivals.discard(earlier)
            }
            unsettled.insert(key)
        case .failed(let failure, let resumeData, let endedBySystem):
            if let waiter = waiters.removeValue(forKey: key) {
                waiter.continuation.resume(throwing: FeedTransferFailure(error: failure, resumeData: resumeData))
                return []
            }
            // A transfer this app cancelled, with nobody waiting, was
            // stopped on purpose: nothing of it is kept or asked for again.
            if failure == .cancelled, !endedBySystem {
                return []
            }
            if let resumeData {
                saveResumeData(resumeData, for: key)
            }
            if isWanted(key) {
                failedAhead.insert(key)
            }
        }
        return isWanted(key) ? [] : [name]
    }

    /// Removes the file an end brought that nobody takes.
    private func discardFile(of end: FeedTransferEnd) {
        if case .arrived(let file) = end.result {
            FeedTransferArrivals.discard(file)
        }
    }

    // MARK: What the Manager Wants

    func keep(_ tickets: [FeedTransferTicket]) {
        wanted = tickets
        reconcile()
    }

    func settled(_ key: FeedTransferKey) {
        unsettled.remove(key)
        events.reconsider()
    }

    /// Whether the manager wants the file of `key` now, or awaits it.
    private func isWanted(_ key: FeedTransferKey) -> Bool {
        waiters[key] != nil || wanted.contains { $0.key == key }
    }

    /// Brings what runs and what is kept in line with what the manager
    /// wants: every task and arrived file of an item it no longer wants
    /// goes, its resume data with its task (`stopTask(of:)`), and the first
    /// of the wanted files not yet under way are started, `aheadLimit` at
    /// once at most. Nothing is done before the earlier run's transfers are
    /// found, or while the manager is being told of them.
    private func reconcile() {
        guard isReady, !isAdopting else { return }
        for key in Array(running.keys) where !isWanted(key) {
            stopTask(of: key)
        }
        followTheCellularChoice()
        for key in Array(arrived.keys) where !isWanted(key) {
            if let file = arrived.removeValue(forKey: key) {
                FeedTransferArrivals.discard(file)
            }
            unsettled.remove(key)
        }
        failedAhead = failedAhead.filter(isWanted)
        for ticket in wanted {
            guard running.count < environment.aheadLimit else { break }
            let key = ticket.key
            guard running[key] == nil, arrived[key] == nil, !failedAhead.contains(key) else { continue }
            // One that cannot start now is left for the manager, which hears
            // why when it reaches the item.
            try? start(ticket, resumingFrom: try? Data(contentsOf: resumeDataFile(for: key)))
        }
        events.reconsider()
    }

    // MARK: Download on Cellular

    /// Begins watching Download on cellular, kept under `key` in
    /// `preferences`, the store the environment's `allowsCellular` reads, so
    /// that a change of the switch reaches the transfers under way as it is
    /// made. The caller names the key: it is the iPhone's own preference,
    /// which a file outside the iPhone's folders names only in an iOS branch.
    func watchCellularChoice(_ key: String, in preferences: UserDefaults) {
        cellularWatch = PreferenceObserver(keys: [key], in: preferences) { [weak self] _ in
            self?.cellularChoiceChanged()
        }
    }

    /// Download on cellular changed: every transfer under way whose request
    /// says otherwise starts over under the new choice.
    func cellularChoiceChanged() {
        reconcile()
    }

    /// Starts over each transfer under way whose request no longer says what
    /// Download on cellular says (`allowsCellular(for:)`): one started while
    /// the switch said otherwise, or before this launch, or made from resume
    /// data under another choice. A task's request is fixed for its life,
    /// and the session's own `allowsCellularAccess` can only narrow it, so
    /// the task is stopped, its resume data with it (`stopTask(of:)`), and a
    /// new one asked for in its place, from the beginning: going on from
    /// what it had downloaded would send the old request again. Turning the
    /// switch off keeps every transfer off cellular data from then on, at
    /// the cost of what each had downloaded; turning it on lets a transfer
    /// held for Wi-Fi go on over cellular data.
    ///
    /// The new task skips `start(_:resumingFrom:)`'s checks, which the
    /// transfer it replaces passed: it is the same download, and one that
    /// cannot go on now, as while offline, waits in the session as its task
    /// did. A download waiting for the item waits on, for the new task.
    private func followTheCellularChoice() {
        guard let session else { return }
        let stale = running.keepingEntries { $0.value.task.requestAllowsCellular != allowsCellular(for: $0.value.name) }
        for key in stale.keys {
            stopTask(of: key)
            // Every task under way is of an item the manager wants or awaits
            // (`reconcile()` stops the others first), so its ticket is known.
            if let ticket = waiters[key]?.ticket ?? wanted.first(where: { $0.key == key }) {
                launch(ticket, resumingFrom: nil, in: session)
            }
        }
        if !stale.isEmpty {
            DiagnosticLog.event(.feeds, "FEED_TRANSFERS_FOLLOW_CELLULAR: \(stale.count) transfer(s) started over under Download on cellular's new choice")
        }
    }

    // MARK: Resume Data

    /// Lets the system remove the partial file the resume data at `file`
    /// names, as the manager removes that resume data for good: a task made
    /// from resume data takes over that file, and cancelling it removes it
    /// (Apple's DTS engineer, developer forums thread 792482), so a task is
    /// made from it and cancelled before it starts. Nothing is done while a
    /// transfer of the same item is under way, which may have been made from
    /// this very resume data and own the file, and is stopped on its own; nor
    /// before the earlier run's transfers are found, any of which could be
    /// such a transfer. Then the file stays in the system's care.
    func releasePartialFile(ofResumeDataAt file: URL) {
        guard isReady else { return }
        let stem = file.deletingPathExtension().lastPathComponent
        guard !running.keys.contains(where: { $0.fileStem == stem }), let resumeData = try? Data(contentsOf: file) else { return }
        releasePartialFile(of: resumeData)
    }

    /// Lets the system remove the partial file `resumeData` names, which
    /// nothing will go on from: a task made from it takes the file over, and
    /// is cancelled before it starts. The task carries no name of this
    /// app's, so its end is nobody's.
    private func releasePartialFile(of resumeData: Data) {
        session?.makeTask(resumingFrom: resumeData).cancel()
    }

    /// Where the resume data of `key`'s item is kept: the download manager's
    /// own file for it (`FeedDownloadManager.resumeDataFile(for:of:)`).
    private func resumeDataFile(for key: FeedTransferKey) -> URL {
        FeedDownloadManager.resumeDataFile(for: key, in: environment.resumeFolder)
    }

    /// Keeps `data` as the resume data of `key`'s item, where the manager's
    /// next download of it reads it; a failure only means that download
    /// starts over.
    private func saveResumeData(_ data: Data, for key: FeedTransferKey) {
        let file = resumeDataFile(for: key)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? SavedFile.write(data, to: file)
    }
}
