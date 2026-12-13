import Foundation
import TextMouthBase
import TextMouthParsers

/// What VoiceOver hears when a feed item's download ends on the iPhone (FR53,
/// phase F1), in the item row's own words, so a download the listener asked for
/// is spoken twice and no more: once as it starts ("Downloading …", the Mac's
/// command saying it) and once as it ends, as a row's state would read it,
/// "A map you can touch, Downloaded" or "A map you can touch, Download Failed,
/// the server says the file is gone".
///
/// The Mac says neither: a listener there sees the row change. A listener on
/// the iPhone, with VoiceOver and often away from the screen, hears it. Left
/// out are the downloads the newest-N rule made by itself (nothing asked for
/// them, so nothing is said), and those Open asked for, whose end is the
/// reader opening on the item, which says itself.
///
/// A change of the "List and download" choice is said as it takes effect, in
/// the Mac's sentence (FR53, phase F2), since the note under the choice, in
/// Settings and in Feed Info, promises that VoiceOver announces it then.
///
/// A download the listener asks for on cellular data, with Download on
/// cellular off, is handed to the system, which holds it until Wi-Fi (FR53,
/// phase F3). Its row says only "Downloading", so VoiceOver says as it begins
/// that it waits for Wi-Fi, and why.
///
/// Nothing is said while TextMouth is in the background (FR53, phases F2 and
/// F3): a refresh the system started, and a download that ends with the
/// screen locked, say nothing aloud, by the iPhone spec's rule that the book
/// is the feedback. The row says how the download ended when it is next read.
///
/// The end of a refresh of every feed (`FeedEvent.refreshedAll`) says nothing
/// here, whoever asked for it (FR53, phase F4). A refresh the listener asked
/// for, with Refresh All Feeds Now, is said by the Mac's own runner, once as
/// it starts and once with what came (`PhoneFeedsHub.refreshAll(in:)`), so
/// saying it here too would say it twice. A refresh TextMouth made by itself,
/// at launch, on the interval, or in the background, says nothing aloud at
/// all: the feed's rows say what came when they are next read. The Mac's
/// alert and notification for such a refresh (`FeedArrivals`) are not on the
/// iPhone.
///
/// A plain type that compiles on both apps, so the Mac's test host tests it.
enum PhoneFeedAnnouncements {
    /// An item of a feed, as the engine names it.
    struct ItemKey: Hashable, Sendable {
        /// The feed.
        let feedID: UUID
        /// The item's identity.
        let itemID: FeedItem.ID
    }

    /// What `event` says to a listener, or nil when it says nothing: the end of
    /// a download the listener asked for, that did not open the item.
    ///
    /// - Parameters:
    ///   - event: What the engine announced.
    ///   - center: The engine, which keeps each item's title and who asked for its download.
    ///   - opening: The items the listener opened, whose downloads open them when they end.
    ///   - isInBackground: Whether TextMouth is in the background, where nothing is said.
    ///   - isHeldOffCellular: Whether an episode's download begun now can only wait: this iPhone is on cellular data, and
    ///     Download on cellular is off.
    @MainActor
    static func words(
        for event: FeedEvent,
        in center: FeedCenter,
        opening: Set<ItemKey>,
        isInBackground: Bool = false,
        isHeldOffCellular: Bool = false
    ) -> String? {
        guard !isInBackground else { return nil }
        switch event {
        case .downloadStarted(let feedID, let itemID):
            // Only an episode's file is held, and only the listener's own download is said: the download under way is it.
            guard isHeldOffCellular, let item = center.store.record(of: feedID)?.item(itemID), item.enclosure?.isPlayable == true,
                  let underWay = center.downloads.current, underWay.feedID == feedID, underWay.itemID == itemID,
                  underWay.origin == .listener else { return nil }
            return waitsForWiFi(title: item.title)
        case .downloadFinished(let feedID, let itemID, let bookID):
            guard let item = askedFor(itemID, of: feedID, in: center), !opening.contains(ItemKey(feedID: feedID, itemID: itemID)) else {
                return nil
            }
            return SentenceWording.commaJoined([item.title, FeedItemState.downloaded(bookID: bookID).visibleNote])
        case .downloadFailed(let feedID, let itemID, let reason):
            guard let item = askedFor(itemID, of: feedID, in: center) else { return nil }
            let failed = FeedItemState.failed(reason)
            return SentenceWording.commaJoined([item.title, failed.visibleNote, failed.reason].compactMap { $0 })
        case .itemPolicyApplied(let global, let feedIDs):
            return FeedWording.itemPolicyApplied(global: global, feedIDs: feedIDs, in: center)
        case .subscribed, .refreshed, .refreshedAll, .downloadCancelled:
            return nil
        }
    }

    /// What VoiceOver hears as the download of the episode titled `title` begins on cellular data with Download on cellular
    /// off: that it waits for Wi-Fi, and which switch says so.
    static func waitsForWiFi(title: String) -> String {
        // Translators: What VoiceOver says on an iPhone when an episode's download begins while the iPhone is on cellular (mobile) data and the "Download on cellular" switch is off. The first %@ is the episode's title; the second is the switch's name, "Download on cellular". "Settings" is TextMouth's own Settings screen.
        InterfaceText.line("phoneFeed.waitsForWiFi", "\(title) waits for Wi-Fi: \(PhoneSettingsWording.downloadOnCellular) is off in Settings.")
    }

    /// The item `itemID` of the feed `feedID` when the listener asked for its download (Download or Open, or a download made
    /// before the newest-N rule existed, which counts as the listener's), else nil: the rule's own downloads are silent.
    @MainActor
    private static func askedFor(_ itemID: FeedItem.ID, of feedID: UUID, in center: FeedCenter) -> FeedItem? {
        guard let item = center.store.record(of: feedID)?.item(itemID), item.downloadOrigin != .window else { return nil }
        return item
    }
}
