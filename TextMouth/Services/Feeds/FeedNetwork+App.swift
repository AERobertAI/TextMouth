import Foundation
import TextMouthBase
import TextMouthFeeds

// MARK: - The App's Own Network (FR03)

extension FeedNetwork {
    /// The app's network: the system's reachability, and, in a process
    /// hosting tests, sessions that refuse every request.
    ///
    /// It is the app's, beside the feed engine's network rather than in it,
    /// because the iPhone's debug build puts its interface tests' stand-in
    /// feed server ahead of the refusal, and that server is the iPhone app's
    /// own type (FR53). The feed engine never names it, so it needs nothing
    /// of either app.
    static let app: FeedNetwork = {
        var refusing: [AnyClass] = TextMouthRuntime.current.isHostedTest ? [FeedNetworkRefusal.self] : []
        #if os(iOS)
        #if DEBUG
        // An interface test of the iPhone app (FR53) subscribes to one stand-in feed, which answers its own host and no other,
        // ahead of the refusal of every request.
        if PhoneUITestFeedStub.isOn() {
            refusing.insert(PhoneUITestFeedStub.self, at: 0)
        }
        #endif
        #endif
        return FeedNetwork(protocolClasses: refusing, reachability: .system)
    }()
}

// MARK: - Where the App's Episodes Download (FR53, phase F3)

extension FeedEpisodeTransportChoice {
    /// The app's choice, made here, where its network is made: the system's
    /// background session on an iPhone, and the network's own session on a
    /// Mac, in a process hosting tests, whose requests the network refuses,
    /// and in an iPhone app an interface test drives in its sandbox, whose
    /// feeds a stand-in server answers that no background session can reach.
    static var app: FeedEpisodeTransportChoice {
        var isInterfaceTest = false
        #if os(iOS)
        #if DEBUG
        isInterfaceTest = PhoneLaunchRequest.runsInSandbox(ProcessInfo.processInfo.environment)
        #endif
        #endif
        return choice(
            isPhone: ThisDevice.isPhone,
            isHostedTest: TextMouthRuntime.current.isHostedTest,
            isInterfaceTest: isInterfaceTest
        )
    }
}

extension FeedBackgroundTransfers {
    /// The app's transport of episodes: the iPhone's, through the system's
    /// one background session, or nil where the app's network downloads them
    /// in its own session (`FeedEpisodeTransportChoice.app`), as on the Mac.
    /// The session itself is made as the feed engine starts
    /// (`FeedDownloadManager.adoptTransfers()`), not here.
    static let app: FeedBackgroundTransfers? = {
        #if os(iOS)
        guard FeedEpisodeTransportChoice.app == .backgroundSession else { return nil }
        let network = FeedNetwork.app
        let arrivedFolder = MachineLocalPaths.feedArrivals
        let transfers = FeedBackgroundTransfers(environment: Environment(
            network: network,
            arrivedFolder: arrivedFolder,
            resumeFolder: MachineLocalPaths.feedResumeData,
            // Settings' Download on cellular, read as each transfer begins,
            // and watched below, so a change reaches the transfers under way.
            // The store is read afresh for each: one store held by both the
            // main actor's closure and the observer, which keeps it for any
            // thread, is a data race to Swift's checker (`UserDefaults` is not
            // `Sendable`).
            allowsCellular: { PhoneDefaults.downloadsFeedsOnCellular(in: TextMouthRuntime.current.preferences) },
            makeSession: { events in
                FeedBackgroundSession(arrivedFolder: arrivedFolder, hostWaits: network.hostWaits, events: events)
            }
        ))
        transfers.watchCellularChoice(PhoneDefaults.downloadsFeedsOnCellularKey, in: TextMouthRuntime.current.preferences)
        return transfers
        #else
        // A Mac's episodes download in its network's own session: the switch
        // above is the iPhone's, and the iPhone's types are named only in an
        // iOS branch outside the iPhone's folders.
        return nil
        #endif
    }()
}
