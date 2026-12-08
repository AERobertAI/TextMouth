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
