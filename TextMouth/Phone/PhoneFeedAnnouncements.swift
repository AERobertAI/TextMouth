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
/// Settings and in Feed Settings, promises that VoiceOver announces it then.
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
/// Automatic checks use the same event listener, but reach the library's
/// alert or a single background notification, never a second spoken result.
/// Refresh All Feeds Now still answers the listener through its own runner.
///
/// A plain type that compiles on both apps, so the Mac's test host tests it.
enum PhoneFeedAnnouncements {
    /// A check shared by several callers can finish several summaries.
    /// Keep only automatic work and take each new identity once per run.
    /// The record handles later checks and launches.
    static func take(
        _ summary: FeedRefreshSummary, handled: inout Set<ItemKey>
    ) -> FeedRefreshSummary? {
        guard summary.origin.isDiscretionary else { return nil }
        var result = summary
        result.reports = summary.reports.compactMap { report in
            guard report.origin.isDiscretionary else { return nil }
            let ids = report.newItemIDs.filter { handled.insert(ItemKey(feedID: report.feedID, itemID: $0)).inserted }
            guard !ids.isEmpty else { return nil }
            var kept = report
            kept.outcome = .updated(newItemIDs: ids)
            return kept
        }
        return result.reports.isEmpty ? nil : result
    }

    /// The target is the first named feed, or its only new item if there
    /// was exactly one overall. A GUID can be a private URL, so use its digest.
    struct Destination: Equatable, Sendable {
        let feedID: UUID
        let itemDigest: String?

        /// Make a destination from a nonempty batch.
        init?(arrivals: [FeedArrival]) {
            guard let first = arrivals.first else { return nil }
            feedID = first.feedID
            itemDigest = arrivals.count == 1 && first.count == 1 ? first.latestID.map(WebFetcher.digest(ofText:)) : nil
        }

        /// Restore the same target from a local notification.
        init?(info: [AnyHashable: Any]) {
            guard let value = info["feed"] as? String, let id = UUID(uuidString: value) else { return nil }
            feedID = id
            itemDigest = info["item"] as? String
        }

        /// The only metadata iOS needs to return.
        var info: [String: String] {
            var result = ["feed": feedID.uuidString]
            result["item"] = itemDigest
            return result
        }

        /// A missing or deleted item falls back to its folder.
        func item(in record: FeedRecord) -> FeedItem.ID? {
            guard record.feed.id == feedID, let itemDigest else { return nil }
            return record.items.first { $0.deletedDate == nil && WebFetcher.digest(ofText: $0.id) == itemDigest }?.id
        }
    }

    /// Use the Mac's precise single-feed words or its whole alert for
    /// multiple feeds. The interface language resolves even without a scene.
    static func notification(for arrivals: [FeedArrival], at date: Date) -> FeedNotification? {
        guard let target = Destination(arrivals: arrivals), let first = arrivals.first else { return nil }
        var notification: FeedNotification
        if arrivals.count == 1 {
            notification = FeedWording.notification(for: first, refreshedAt: date)
        } else {
            let alert = FeedArrivalAlert(arrivals: arrivals)
            notification = FeedNotification(
                identifier: alert.id.uuidString, title: alert.title, body: alert.message, threadID: "feeds"
            )
        }
        notification.destination = target.info
        return notification
    }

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
