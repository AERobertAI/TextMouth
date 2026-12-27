#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import Foundation
import TextMouthBase
import TextMouthParsers
import UserNotifications

// MARK: - New Items Arriving (FR03)

/// What one feed brought in a refresh (FR03): how many new items, of what
/// kind, and the newest one's title.
struct FeedArrival: Equatable, Sendable {
    /// The feed.
    let feedID: UUID
    /// The feed's title.
    let feedTitle: String
    /// How many items arrived as new.
    let count: Int
    /// What the new items are called.
    let noun: FeedWording.ItemNoun
    /// The newest new item's title, if the record still keeps it.
    let latestTitle: String?
    /// For a notification that opens the single item it names.
    var latestID: FeedItem.ID?

    /// What each feed of `summary` brought, by title, leaving out the feeds
    /// that brought nothing; the items are read from `center`'s records.
    /// A phone can filter a delayed alert against the current rows. The
    /// Mac counts the original report even if a row has since gone.
    @MainActor
    static func arrivals(
        in summary: FeedRefreshSummary, center: FeedCenter,
        including: (@MainActor (Feed, FeedItem) -> Bool)? = nil
    ) -> [FeedArrival] {
        summary.reports.compactMap { report in
            let ids = Set(report.newItemIDs)
            guard !ids.isEmpty else { return nil }
            // The record already has newest first. Walk it once per feed.
            let items: [FeedItem] = center.store.record(of: report.feedID).map { current in
                current.items.filter { ids.contains($0.id) && (including?(current.feed, $0) ?? true) }
            } ?? []
            if including != nil && items.isEmpty { return nil }
            return FeedArrival(
                feedID: report.feedID,
                feedTitle: report.feedTitle,
                count: including == nil ? report.newItemIDs.count : items.count,
                noun: .of(items),
                latestTitle: items.first?.title,
                latestID: items.first?.id
            )
        }
    }
}

/// The alert a Library window shows after a refresh TextMouth made by
/// itself brought new items, with the refresh alert setting on (FR03).
struct FeedArrivalAlert: Identifiable, Equatable {
    /// Tells two alerts apart.
    let id = UUID()
    /// What came, feed by feed.
    let arrivals: [FeedArrival]

    /// The alert's title: "New Episodes", "New Articles", or "New Items".
    var title: String {
        let nouns = Set(arrivals.map(\.noun))
        let noun = nouns.count == 1 ? (nouns.first ?? .item) : .item
        return noun.choose(
            // Translators: Title of the alert shown after a refresh TextMouth made by itself brought new episodes. Title case.
            episode: InterfaceText.line("feedArrivalAlert.title.episodes", "New Episodes"),
            // Translators: Title of the alert shown after a refresh TextMouth made by itself brought new articles. Title case.
            article: InterfaceText.line("feedArrivalAlert.title.articles", "New Articles"),
            // Translators: Title of the alert shown after a refresh TextMouth made by itself brought new episodes and articles, or from several kinds of feed. Title case.
            item: InterfaceText.line("common.newItems", "New Items"))
    }

    /// The alert's message: a sentence for each feed, "Planet Money: 2 new
    /// episodes."
    var message: String {
        SentenceWording.joined(arrivals.map { FeedWording.arrivalSentence($0) })
    }
}

// MARK: - Notifications

/// Whether TextMouth may post notifications.
enum FeedNotificationAuthorization: Equatable, Sendable {
    /// The listener has not been asked yet.
    case notDetermined
    /// The listener refused, or turned them off in System Settings.
    case denied
    /// They are allowed.
    case allowed
}

/// One notification of new items (FR03).
struct FeedNotification: Equatable, Sendable {
    /// Its identity, unique to the refresh that posted it.
    let identifier: String
    /// Its title: the feed's.
    let title: String
    /// Its words: what came.
    let body: String
    /// The thread it joins in Notification Center: one per feed.
    let threadID: String
    /// Opaque destination only. Feed titles and addresses stay out of routing.
    var destination: [String: String] = [:]
}

/// Posts the feed reader's notifications and asks permission for them: the
/// system's notification center in the app, or a test's stand-in.
@MainActor
protocol FeedNotifying: AnyObject {
    /// Whether TextMouth may post notifications now.
    func authorization() async -> FeedNotificationAuthorization
    /// Asks the listener's permission, as the system asks it, and returns
    /// the answer.
    func requestAuthorization() async -> FeedNotificationAuthorization
    /// Posts `notification` at once.
    func post(_ notification: FeedNotification) async
}

/// The system's notification center (FR03). Notifications show as banners
/// even while TextMouth is in front, where feeds refresh, so VoiceOver reads
/// them out.
@MainActor
final class SystemFeedNotifier: FeedNotifying {
    /// Lets banners show while TextMouth is in front.
    private let presenter = FeedNotificationPresenter()
    /// Whether `presenter` is the notification center's delegate yet.
    private var isPresenterInstalled = false

    func authorization() async -> FeedNotificationAuthorization {
        await Self.currentAuthorization()
    }

    func requestAuthorization() async -> FeedNotificationAuthorization {
        installPresenter()
        _ = await Self.askPermission()
        return await Self.currentAuthorization()
    }

    func post(_ notification: FeedNotification) async {
        installPresenter()
        await Self.add(notification)
    }

    /// Makes `presenter` the notification center's delegate, once.
    func installPresenter() {
        guard !isPresenterInstalled else { return }
        isPresenterInstalled = true
        UNUserNotificationCenter.current().delegate = presenter
    }

    /// The authorization the system holds for TextMouth now.
    nonisolated private static func currentAuthorization() async -> FeedNotificationAuthorization {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        default:
            #if os(iOS)
            // A badge or sound alone cannot deliver the words.
            return settings.alertSetting == .enabled || settings.notificationCenterSetting == .enabled
                || settings.lockScreenSetting == .enabled ? .allowed : .denied
            #else
            return .allowed
            #endif
        }
    }

    /// Asks the system to ask the listener; whether they allowed it.
    nonisolated private static func askPermission() async -> Bool {
        #if os(iOS)
        let options: UNAuthorizationOptions = [.alert]
        #else
        let options: UNAuthorizationOptions = [.alert, .sound]
        #endif
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: options)) ?? false
    }

    /// Hands `notification` to the system, to show at once; a failure,
    /// such as notifications turned off, posts nothing.
    nonisolated private static func add(_ notification: FeedNotification) async {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.threadIdentifier = notification.threadID
        content.userInfo = notification.destination
        let request = UNNotificationRequest(identifier: notification.identifier, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}

/// The notification center's delegate, which lets TextMouth's banners show
/// while it is in front (FR03): by default macOS keeps them quiet then.
final class FeedNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        #if os(iOS)
        // An immediate post may catch the app returning to the screen.
        // Keep it in Notification Center without interrupting a book.
        [.list]
        #else
        [.banner, .list, .sound]
        #endif
    }

    #if os(iOS)
    /// A warm tap. Extract only sendable data before crossing actors.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let request = response.notification.request
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let target = PhoneFeedAnnouncements.Destination(info: request.content.userInfo) else { return }
        await PhoneFeedsHub.shared.open(target, requestID: request.identifier, in: TextMouthAppDelegate.model)
    }
    #endif
}

/// A notifier that posts nothing, never asks, and says notifications are
/// not allowed: a process hosting tests uses it, so no test reaches the
/// system's notification center or shows a permission prompt.
@MainActor
final class InertFeedNotifier: FeedNotifying {
    func authorization() async -> FeedNotificationAuthorization { .denied }
    func requestAuthorization() async -> FeedNotificationAuthorization { .denied }
    func post(_ notification: FeedNotification) async {}
}

// MARK: - Announcing Arrivals

/// The feed reader's announcement of new items (FR03): after a refresh
/// TextMouth makes by itself, at launch or on the interval, brings new
/// episodes or articles, an alert naming the feeds and counts, in a Library
/// window once one is in front, when the refresh alert setting is on; and a
/// notification for each feed, when the notifications setting is on. A
/// refresh the listener asks for is answered where it was asked, by
/// VoiceOver, never here. Both read the engine's events (`FeedCenter.events`).
///
/// It also says, through VoiceOver, when a change of the "List and
/// download" choice or its number takes effect (FR11): ten seconds after
/// the last change, wherever it was made (Settings, Feed Settings, or
/// config.json), whichever window is in front by then.
@MainActor
final class FeedArrivals: ObservableObject {
    /// The app's: the app's engine and the system's notification center, or
    /// in a process hosting tests a notifier that posts nothing.
    static let shared = FeedArrivals(center: .shared, notifier: appNotifier())

    /// The notifier the app uses: the system's, except in a process hosting
    /// tests, where none may reach the system's notification center.
    static func appNotifier() -> any FeedNotifying {
        if TextMouthRuntime.current.isHostedTest {
            return InertFeedNotifier()
        }
        return SystemFeedNotifier()
    }

    /// The engine heard.
    let center: FeedCenter
    /// Posts the notifications.
    let notifier: any FeedNotifying
    /// The alert waiting to be shown or showing, if any.
    @Published private(set) var pendingAlert: FeedArrivalAlert?
    /// The Library window showing the alert, once one has taken it.
    @Published private(set) var alertWindow: ObjectIdentifier?
    /// The notifications posting now, which tests await.
    private(set) var posting: Task<Void, Never>?
    /// Speaks what took effect: through VoiceOver, from the window in
    /// front, unless a test listens instead.
    var announce: @MainActor (String) -> Void = { VoiceOverAnnouncer.announce($0) }
    /// Hears the engine's events.
    private var subscription: AnyCancellable?

    /// Arrivals heard from `center`, notified through `notifier`.
    init(center: FeedCenter, notifier: any FeedNotifying) {
        self.center = center
        self.notifier = notifier
        // Sent on the main actor, by the engine.
        subscription = center.events.sink { [weak self] event in
            self?.handle(event)
        }
    }

    /// Announces what a refresh of every feed that TextMouth made by itself
    /// brought, as the settings say, and says when a change of the "List
    /// and download" choice took effect (FR11); anything else changes
    /// nothing.
    func handle(_ event: FeedEvent) {
        switch event {
        case .refreshedAll(let summary) where summary.origin.isDiscretionary:
            announceArrivals(in: summary)
        case let .itemPolicyApplied(global, feedIDs):
            if let sentence = FeedWording.itemPolicyApplied(global: global, feedIDs: feedIDs, in: center) {
                announce(sentence)
            }
        default:
            break
        }
    }

    /// Announces what `summary`, a refresh of every feed that TextMouth made
    /// by itself, brought: an alert, a notification for each feed, or both,
    /// as the settings say; nothing when nothing new came.
    private func announceArrivals(in summary: FeedRefreshSummary) {
        let arrivals = FeedArrival.arrivals(in: summary, center: center)
        guard !arrivals.isEmpty else { return }
        let settings = center.settings
        if settings.refreshAlert {
            // A newer refresh's alert takes the place of one not yet
            // dismissed, in the window already showing it, if any: taking
            // the alert from that window would dismiss it, and the
            // dismissal would forget the new one.
            pendingAlert = FeedArrivalAlert(arrivals: arrivals)
        }
        if settings.notifications {
            let notifier = notifier
            let notifications = arrivals.map { FeedWording.notification(for: $0, refreshedAt: center.environment.now()) }
            posting = Task {
                guard await notifier.authorization() == .allowed else { return }
                for notification in notifications {
                    await notifier.post(notification)
                }
            }
        }
    }

    /// Whether the Library window `windowID` shows the waiting alert: the
    /// first Library window in front to ask takes it, so the alert shows
    /// once, where the listener is, and waits while no Library window is in
    /// front, as at launch before the Library window is up.
    @discardableResult
    func claimAlert(by windowID: ObjectIdentifier?, isKeyWindow: Bool) -> Bool {
        guard pendingAlert != nil, let windowID else { return false }
        if alertWindow == windowID { return true }
        guard alertWindow == nil, isKeyWindow else { return false }
        alertWindow = windowID
        return true
    }

    /// Forgets the alert once it is dismissed.
    func dismissAlert() {
        pendingAlert = nil
        alertWindow = nil
    }

    /// Asks permission for notifications as the setting is turned on, the
    /// first time only (FR03): once asked, the system remembers the answer,
    /// and asking again shows nothing.
    /// - Returns: Whether notifications are allowed now, for the setting's
    ///   help to say so when they are not.
    static func settingTurnedOn(_ notifier: any FeedNotifying) async -> FeedNotificationAuthorization {
        let current = await notifier.authorization()
        guard current == .notDetermined else { return current }
        return await notifier.requestAuthorization()
    }
}

// MARK: - Words

extension FeedWording {
    /// One feed's arrivals as the alert says them: "Planet Money: 2 new
    /// episodes."
    static func arrivalSentence(_ arrival: FeedArrival) -> String {
        let title = arrival.feedTitle
        let count = arrival.count
        return arrival.noun.choose(
            // Translators: A sentence of the alert after a refresh brought new episodes: one feed's arrivals. %@ is the feed's title; %lld is how many new episodes.
            episode: InterfaceText.line("feed.newEpisodes", "\(title): \(number: count) new episodes."),
            // Translators: A sentence of the alert after a refresh brought new articles: one feed's arrivals. %@ is the feed's title; %lld is how many new articles.
            article: InterfaceText.line("feed.newArticles", "\(title): \(number: count) new articles."),
            // Translators: A sentence of the alert after a refresh brought new items, episodes and articles: one feed's arrivals. %@ is the feed's title; %lld is how many new items.
            item: InterfaceText.line("feed.newItems", "\(title): \(number: count) new items."))
    }

    /// The notification of one feed's arrivals: titled with the feed, and
    /// saying "New episode: “How tides are measured”" for one, or "3 new
    /// episodes, the newest “How tides are measured”".
    static func notification(for arrival: FeedArrival, refreshedAt date: Date) -> FeedNotification {
        let body: String
        switch (arrival.count, arrival.latestTitle) {
        case (1, let title?):
            body = arrival.noun.choose(
                // Translators: The body of the notification of one new episode. %@ is its title.
                episode: InterfaceText.line("feed.notification.episode", "New episode: “\(title)”"),
                // Translators: The body of the notification of one new article. %@ is its title.
                article: InterfaceText.line("feed.notification.article", "New article: “\(title)”"),
                // Translators: The body of the notification of one new item, an episode or an article. %@ is its title.
                item: InterfaceText.line("feed.notification.item", "New item: “\(title)”"))
        case (let count, let title?):
            body = arrival.noun.choose(
                // Translators: The body of the notification of new episodes. %lld is how many; %@ is the newest one's title.
                episode: InterfaceText.line("feed.notification.episodesNewest", "\(number: count) new episodes, the newest “\(title)”"),
                // Translators: The body of the notification of new articles. %lld is how many; %@ is the newest one's title.
                article: InterfaceText.line("feed.notification.articlesNewest", "\(number: count) new articles, the newest “\(title)”"),
                // Translators: The body of the notification of new items, episodes and articles. %lld is how many; %@ is the newest one's title.
                item: InterfaceText.line("feed.notification.itemsNewest", "\(number: count) new items, the newest “\(title)”"))
        case (let count, nil):
            body = arrival.noun.choose(
                // Translators: The body of the notification of new episodes when the newest one's title is not known. %lld is how many.
                episode: InterfaceText.line("feed.notification.newEpisodes", "\(number: count) new episodes"),
                // Translators: The body of the notification of new articles when the newest one's title is not known. %lld is how many.
                article: InterfaceText.line("feed.notification.newArticles", "\(number: count) new articles"),
                // Translators: The body of the notification of new items when the newest one's title is not known. %lld is how many.
                item: InterfaceText.line("feed.notification.newItems", "\(number: count) new items"))
        }
        return FeedNotification(
            identifier: "feed-\(arrival.feedID.uuidString)-\(Int(date.timeIntervalSince1970))",
            title: arrival.feedTitle,
            body: body,
            threadID: "feed-\(arrival.feedID.uuidString)"
        )
    }

    /// What the notifications setting's help says while notifications are
    /// not allowed.
    static var notificationsRefused: String {
        // Translators: What the notifications setting's help says while macOS does not allow TextMouth to post notifications. System Settings and Notifications are macOS's own names, in the language of macOS.
        InterfaceText.line("feed.notificationsRefused", "TextMouth isn't allowed to post notifications. Turn them on in System Settings, Notifications, TextMouth.")
    }
}
