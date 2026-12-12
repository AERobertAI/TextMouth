import Foundation
import Network

// MARK: - Network Reachability (FR02)

/// Whether this Mac can reach the network now, as the cloud services ask it
/// (FR02). A download of a book that is only in the cloud fails at once
/// while this Mac is offline, instead of waiting on a sync service that
/// cannot fetch anything.
///
/// A value wraps the question in a function, so tests answer it themselves
/// (`online`, `offline`, or any function) while the app asks the system
/// through `NWPathMonitor` (`system`).
package struct NetworkReachability: Sendable {
    /// Whether this Mac can reach the network now.
    package let isOnline: @Sendable () -> Bool

    /// Starts telling a handler of each path the system reports, on the
    /// monitor's queue, beginning with the latest one if there is one (FR43:
    /// sync's "the network is back" moment). Does nothing for a test's own
    /// reachability.
    package let observe: @Sendable (_ handler: @escaping @Sendable (NetworkPathReport) -> Void) -> Void

    /// The latest path the system reported, or nil when it has reported none
    /// yet, or for a test's reachability that gives none. The iPhone's feed
    /// downloads ask it before a download nobody asked for is handed to the
    /// system (FR53, phase F3): the system would hold such a download on a
    /// network with data limits rather than refuse it, as it refuses one of
    /// a session in the app.
    package let latestPath: @Sendable () -> NetworkPathReport?

    /// Reachability that answers with `isOnline`.
    package init(
        isOnline: @escaping @Sendable () -> Bool,
        observe: @escaping @Sendable (_ handler: @escaping @Sendable (NetworkPathReport) -> Void) -> Void = { _ in },
        latestPath: @escaping @Sendable () -> NetworkPathReport? = { nil }
    ) {
        self.isOnline = isOnline
        self.observe = observe
        self.latestPath = latestPath
    }

    /// The system's answer: the current network path, followed by one
    /// `NWPathMonitor` that starts on first use and runs for the life of
    /// the app.
    package static let system: NetworkReachability = {
        let monitor = NetworkPathMonitor()
        return NetworkReachability(
            isOnline: { monitor.isOnline },
            observe: { monitor.addObserver($0) },
            latestPath: { monitor.latest }
        )
    }()

    /// Always online: for tests.
    package static let online = NetworkReachability { true }

    /// Always offline: for tests.
    package static let offline = NetworkReachability { false }

    /// Whether a network path with `status` lets this Mac reach the
    /// network, where nil means no path has been reported yet.
    ///
    /// Only an unsatisfied path counts as offline. A path that requires a
    /// connection, such as a VPN that connects on demand, comes up when the
    /// sync service connects. Before the monitor's first report, which
    /// follows its start almost at once, the answer is online: a false
    /// "offline" would refuse a download that could work, while a download
    /// that cannot is still caught when it stalls.
    package static func isOnline(given status: NWPath.Status?) -> Bool {
        status != .unsatisfied
    }
}

// MARK: - What a Path Report Says

/// One report of the network path: whether it is satisfied, and whether it
/// is expensive (cellular or a hotspot) or constrained (Low Data Mode).
package struct NetworkPathReport: Equatable, Sendable {
    package var isSatisfied: Bool
    package var isExpensive: Bool
    package var isConstrained: Bool
    /// Whether the path goes over cellular data, which a hotspot's Wi-Fi,
    /// expensive too, does not: the iPhone says so when a download it may
    /// not make on cellular can only wait (FR53, phase F3).
    package var usesCellular: Bool

    /// The report of an `NWPath`.
    package init(_ path: NWPath) {
        isSatisfied = path.status != .unsatisfied
        isExpensive = path.isExpensive
        isConstrained = path.isConstrained
        usesCellular = path.usesInterfaceType(.cellular)
    }

    /// A report with the given answers.
    package init(isSatisfied: Bool, isExpensive: Bool = false, isConstrained: Bool = false, usesCellular: Bool = false) {
        self.isSatisfied = isSatisfied
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
        self.usesCellular = usesCellular
    }

    /// Whether a download nobody asked for may start: a satisfied path that is neither expensive nor constrained (FR43, section 16).
    package var allowsBackgroundDownloads: Bool {
        allowsDownloads(asked: false, anyConnection: false)
    }

    /// Whether the path's cost holds a download back (FU27), whether or not the path is satisfied:
    /// - a download a person asked for (Sync Now, Download Now, opening a book) is never held;
    /// - Low Data Mode (a constrained path) holds every other download;
    /// - cellular data or a hotspot (an expensive path) holds it unless this device's Sync setting is
    ///   "Any connection" (`SyncDeviceSettings.usesAnyConnection`).
    package func costHoldsDownloads(asked: Bool, anyConnection: Bool) -> Bool {
        !asked && (isConstrained || (isExpensive && !anyConnection))
    }

    /// Whether a download may start on this path: it is satisfied, and its cost does not hold the
    /// download back (`costHoldsDownloads(asked:anyConnection:)`).
    package func allowsDownloads(asked: Bool, anyConnection: Bool) -> Bool {
        isSatisfied && !costHoldsDownloads(asked: asked, anyConnection: anyConnection)
    }
}

// MARK: - The Path Monitor

/// One `NWPathMonitor` and the status of the latest path it reported
/// (https://developer.apple.com/documentation/network/nwpathmonitor).
///
/// `@unchecked Sendable`: the monitor reports on its own queue while any
/// thread asks `isOnline`, so the reported status is guarded by a lock; the
/// monitor itself is a constant.
private final class NetworkPathMonitor: @unchecked Sendable {
    /// The system's monitor of the current network path.
    private let monitor = NWPathMonitor()
    /// Guards `latestStatus`.
    private let lock = NSLock()
    /// The status of the latest path the monitor reported; nil until its
    /// first report.
    private var latestStatus: NWPath.Status?
    /// The latest report and the handlers told of each; guarded by `lock`.
    private var latestReport: NetworkPathReport?
    private var observers: [@Sendable (NetworkPathReport) -> Void] = []

    /// Starts monitoring at once, reporting on a queue of its own.
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            self?.record(path)
        }
        monitor.start(queue: DispatchQueue(label: "com.textmouth.network-path", qos: .utility))
    }

    deinit {
        monitor.cancel()
    }

    /// Whether this Mac can reach the network, by the latest report.
    var isOnline: Bool {
        NetworkReachability.isOnline(given: lock.withLock { latestStatus })
    }

    /// The latest report, or nil before the monitor's first.
    var latest: NetworkPathReport? {
        lock.withLock { latestReport }
    }

    /// Keeps the status of a path the monitor reported, and tells the observers.
    private func record(_ path: NWPath) {
        let report = NetworkPathReport(path)
        let handlers = lock.withLock { () -> [@Sendable (NetworkPathReport) -> Void] in
            latestStatus = path.status
            latestReport = report
            return observers
        }
        for handler in handlers { handler(report) }
    }

    /// Adds a handler, and tells it the latest report at once if there is one.
    func addObserver(_ handler: @escaping @Sendable (NetworkPathReport) -> Void) {
        let latest = lock.withLock { () -> NetworkPathReport? in
            observers.append(handler)
            return latestReport
        }
        if let latest { handler(latest) }
    }
}
