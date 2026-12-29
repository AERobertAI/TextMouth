import SwiftUI
import TextMouthBase
import TextMouthParsers

// MARK: - Preferences, Feeds (FR03)

/// The Feeds tab of Preferences (FR03): the feed settings the listener
/// decided on October 4 and changed on October 7 (FR11), each a labelled
/// control, with the unit in the words of every number (`FeedSettings`,
/// kept through `SettingsViewModel.feedSettings`, which config.json
/// mirrors), and Refresh All Feeds Now.
///
/// What every feed lists and downloads is the "List and download" pop-up
/// menu and its number (`FeedItemPolicyControls`, FR11). The two numbers
/// with an off value are drawn as the Repeated Symbols threshold is, each
/// with its off value as a checkbox (`FeedThresholdControl`): refreshing
/// only at launch and when asked, and never deleting a played download.
struct FeedSettingsView: View {
    @EnvironmentObject var settingsViewModel: SettingsViewModel
    /// The feed engine Refresh All Feeds Now refreshes: the app's, unless a
    /// test shows its own.
    var center: FeedCenter = .shared
    /// Speaks what Refresh All Feeds Now found: through VoiceOver, unless a
    /// test listens instead.
    var announce: @MainActor (String) -> Void = { VoiceOverAnnouncer.announce($0) }
    /// Asks permission for notifications and says whether they are allowed:
    /// the system's notification center, unless a test stands in.
    var notifier: any FeedNotifying = FeedArrivals.shared.notifier

    /// Whether Refresh All Feeds Now is refreshing.
    @State private var isRefreshing = false
    /// Whether TextMouth may post notifications, as last asked.
    @State private var notificationAuthorization: FeedNotificationAuthorization?
    /// Only the final shorter interval reaches the engine and config.json.
    @StateObject private var deletionDays = DownloadDaysDraft()

    var body: some View {
        Form {
            Section {
                Toggle(FeedSettingsWording.refreshAtLaunch, isOn: binding(\.refreshAtLaunch))
                    .accessibilityHint(FeedSettingsWording.refreshAtLaunchHint)
                FeedThresholdControl(
                    rule: SettingsPolicy.feedRefreshIntervalHours,
                    wording: .refreshInterval,
                    value: binding(\.refreshIntervalHours)
                )
                HStack(spacing: 8) {
                    Button(FeedSettingsWording.refreshAllNow) {
                        refreshAll()
                    }
                    .disabled(isRefreshing || center.feeds.isEmpty)
                    .accessibilityHint(FeedSettingsWording.refreshAllNowHint)
                    if isRefreshing {
                        SheetWorkIndicator(label: FeedSettingsWording.refreshing)
                    }
                }
            } header: {
                Text(FeedSettingsWording.refreshingHeading)
            }

            Section {
                FeedItemPolicyControls(policy: binding(\.itemPolicy), noun: nil)
                FeedThresholdControl(
                    rule: SettingsPolicy.feedDeleteDownloadsDaysAfterPlayed,
                    wording: .deleteDownloadsAfterPlaying,
                    value: deletionDays.editing(binding(\.deleteDownloadsDaysAfterPlayed))
                )
                Text(FeedSettingsWording.perFeedNote).secondaryCaption(wraps: true, hierarchical: true)
            } header: {
                Text(FeedSettingsWording.itemsHeading)
            }

            Section {
                Toggle(FeedSettingsWording.refreshAlert, isOn: binding(\.refreshAlert))
                    .accessibilityHint(FeedSettingsWording.refreshAlertHint)
                Toggle(FeedSettingsWording.notifications, isOn: notificationsBinding)
                    .accessibilityHint(notificationsHint)
                    .help(notificationsHint)
                if refusesNotifications {
                    Text(FeedWording.notificationsRefused).secondaryCaption(wraps: true, hierarchical: true)
                }
            } header: {
                Text(FeedSettingsWording.newItemsHeading)
            }
        }
        .padding()
        .savingDownloadDays(deletionDays, in: binding(\.deleteDownloadsDaysAfterPlayed))
        .task {
            notificationAuthorization = await notifier.authorization()
        }
    }

    /// The notifications setting: turning it on asks permission the first
    /// time, and the setting's help then says whether it was refused.
    private var notificationsBinding: Binding<Bool> {
        Binding(
            get: { settingsViewModel.feedSettings.notifications },
            set: { isOn in
                binding(\.notifications).wrappedValue = isOn
                guard isOn else { return }
                let notifier = notifier
                Task {
                    notificationAuthorization = await FeedArrivals.settingTurnedOn(notifier)
                }
            }
        )
    }

    /// Whether notifications are on but TextMouth may not post them.
    private var refusesNotifications: Bool {
        settingsViewModel.feedSettings.notifications && notificationAuthorization == .denied
    }

    /// The notifications setting's help: what it does, and, while
    /// notifications are refused, how to allow them.
    private var notificationsHint: String {
        refusesNotifications
            ? SentenceWording.joined([
                // Translators: Ends sentence or spoken clause with a period. %@: text without period. Use target language's period.
                InterfaceText.line("common.valuePeriod", "\(FeedSettingsWording.notificationsHint)."),
                FeedWording.notificationsRefused,
            ])
            : FeedSettingsWording.notificationsHint
    }

    /// A binding to one feed setting, saved as it changes.
    private func binding<Value>(_ keyPath: WritableKeyPath<FeedSettings, Value>) -> Binding<Value> {
        settingsViewModel.feedSetting(keyPath)
    }

    /// Refreshes every feed now, as the listener asked, and says what came.
    private func refreshAll() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let center = center
        let announce = announce
        Task {
            await center.refreshAllSaying(announce)
            isRefreshing = false
        }
    }
}

extension SettingsViewModel {
    /// A binding to one feed setting, saved as it changes: the Mac's Feeds
    /// tab and the iPhone's Feeds section both draw their controls over it.
    func feedSetting<Value>(_ keyPath: WritableKeyPath<FeedSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.feedSettings[keyPath: keyPath] },
            set: { value in
                var settings = self.feedSettings
                settings[keyPath: keyPath] = value
                self.feedSettings = settings
            }
        )
    }
}

// MARK: - Words

/// The words of the Feeds tab of Preferences (FR03).
enum FeedSettingsWording {
    /// The tab's name.
    static var tabTitle: String { FeedWording.feedsSectionTitle }
    /// The first group's heading.
    static var refreshingHeading: String {
        // Translators: Group heading in Settings, Feeds. Title case.
        InterfaceText.line("feedSettings.refreshingHeading", "Refreshing")
    }
    /// The second group's heading.
    static var itemsHeading: String {
        // Translators: Group heading in Settings, Feeds. Title case.
        InterfaceText.line("feedSettings.itemsHeading", "Episodes and Articles")
    }
    /// The third group's heading.
    static var newItemsHeading: String {
        // Translators: Group heading in Settings, Feeds. Title case.
        InterfaceText.line("feedSettings.newItemsHeading", "When New Episodes Arrive")
    }

    /// Refreshing at launch.
    static var refreshAtLaunch: String {
        // Translators: Switch in Settings, Feeds.
        InterfaceText.line("feedSettings.refreshAtLaunch", "Refresh every feed when TextMouth opens")
    }
    /// Its hint: a feed the listener unsubscribed from is never checked
    /// (FR11, branch D).
    static var refreshAtLaunchHint: String {
        // Translators: Hint of refresh-at-launch switch in Settings, Feeds.
        InterfaceText.line("feedSettings.refreshAtLaunchHint", "Checks every subscribed feed once the library has opened")
    }
    /// Refresh All Feeds Now.
    static var refreshAllNow: String {
        // Translators: Button in Settings, Feeds. Title case.
        InterfaceText.line("feedSettings.refreshAllNow", "Refresh All Feeds Now")
    }
    /// Its hint, which leaves out the feeds unsubscribed from, as Refresh
    /// All does (board #1816).
    static var refreshAllNowHint: String {
        // Translators: Hint of Refresh All Feeds Now button.
        InterfaceText.line("feedSettings.refreshAllNowHint", "Checks every subscribed feed and says what came")
    }
    /// What shows, and VoiceOver hears, while every feed is refreshed.
    static var refreshing: String {
        // Translators: Shown and announced in Settings, Feeds while refreshing.
        InterfaceText.line("feedSettings.refreshing", "Refreshing all feeds…")
    }
    /// The note under the group's settings, naming the two a feed may have
    /// of its own.
    static var perFeedNote: String {
        // Translators: Note in Settings, Feeds. First %@: List and download label; second: Feed Settings sheet name.
        InterfaceText.line("feedSettings.perFeedNote", "A feed can have its own \(FeedWording.listAndDownloadLabel) choice and its own days before deleting played downloads, in its \(FeedWording.feedInfoName).")
    }
    /// The refresh alert.
    static var refreshAlert: String {
        // Translators: Switch in Settings, Feeds (automatic refresh).
        InterfaceText.line("feedSettings.refreshAlert", "Show an alert when a refresh brings new episodes")
    }
    /// Its hint.
    static var refreshAlertHint: String {
        // Translators: Hint of the refresh-alert switch in Settings, Feeds.
        InterfaceText.line("feedSettings.refreshAlertHint", "After an automatic refresh, an alert names the feeds with new episodes and articles")
    }
    /// Notifications.
    static var notifications: String {
        // Translators: Switch in Settings, Feeds.
        InterfaceText.line("feedSettings.notifications", "Post a notification for each feed with new episodes")
    }
    /// Its hint.
    static var notificationsHint: String {
        // Translators: Hint of the notifications switch in Settings, Feeds.
        InterfaceText.line("feedSettings.notificationsHint", "After an automatic refresh, a notification names each feed with new episodes and articles")
    }
}

extension FeedWording {
    /// What VoiceOver hears once every feed has been refreshed because the
    /// listener asked: how many feeds, how many new items, and which feeds
    /// could not be refreshed. `center` names the new items' kind. With no
    /// feed checked it says why: there is none, or every feed is one the
    /// listener unsubscribed from, which is never checked (board #1816).
    @MainActor
    static func refreshedAll(_ summary: FeedRefreshSummary, in center: FeedCenter) -> String {
        guard !summary.reports.isEmpty else {
            return center.feeds.isEmpty ? noFeedsToRefresh : everyFeedUnsubscribed
        }
        let newItems = summary.reports.flatMap { report in
            report.newItemIDs.compactMap { center.store.record(of: report.feedID)?.item($0) }
        }
        let noun = ItemNoun.of(newItems)
        let found = newItemsFound(summary.newItemCount, noun)
        // Translators: Announced after Refresh All Feeds. First %@: feed count ("3 feeds"); second: result with full stop ("2 new episodes.", "nothing new.").
        var sentences = [InterfaceText.line("feed.refreshedAll.withCounts", "Refreshed \(CountWording.feeds(summary.reports.count)): \(found)")]
        if !summary.failedFeedTitles.isEmpty {
            // Translators: End of Refresh All Feeds announcement on partial failure. %@: feed titles.
            sentences.append(InterfaceText.line("feed.refreshedAll.couldnt", "Couldn't refresh \(CountWording.list(summary.failedFeedTitles))."))
        }
        return SentenceWording.joined(sentences)
    }

    /// What a refresh found, as the end of Refresh All Feeds' sentence:
    /// "nothing new." for none, otherwise the count of new items of the kind
    /// `noun` names, as in "1 new episode." and "3 new articles.".
    static func newItemsFound(_ count: Int, _ noun: ItemNoun) -> String {
        guard count > 0 else {
            // Translators: Follows "Refreshed 3 feeds:". Lowercase, keep full stop.
            return InterfaceText.line("feed.newItemsFound.nothing", "nothing new.")
        }
        return noun.choose(
            // Translators: Follows "Refreshed 3 feeds:". %lld: new episodes. Keep full stop.
            episode: InterfaceText.line("feed.newItemsFound.episodes", "\(number: count) new episodes."),
            // Translators: Follows "Refreshed 3 feeds:". %lld: new articles. Keep full stop.
            article: InterfaceText.line("feed.newItemsFound.articles", "\(number: count) new articles."),
            // Translators: Follows "Refreshed 3 feeds:" (mixed). %lld: new items. Keep full stop.
            item: InterfaceText.line("feed.newItemsFound.anyKind", "\(number: count) new items."))
    }

    /// What Refresh All Feeds says with no feed in the library.
    static var noFeedsToRefresh: String {
        // Translators: Announced by Refresh All Feeds when library has no feeds.
        InterfaceText.line("feed.noFeedsToRefresh", "There are no feeds to refresh.")
    }
    /// What Refresh All Feeds says when every feed in the library is one
    /// the listener unsubscribed from, which no refresh checks (FR11,
    /// branch D; board #1816).
    static var everyFeedUnsubscribed: String {
        // Translators: Announced by Refresh All Feeds. First %@: Resubscribe command; second: Feed Settings sheet name.
        InterfaceText.line("feed.everyFeedUnsubscribed", "Every feed is unsubscribed, so none was checked. Choose \(resubscribeTitle) on a feed's row, or in its \(feedInfoName), to check it again.")
    }
}
