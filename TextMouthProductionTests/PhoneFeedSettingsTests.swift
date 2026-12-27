import XCTest
@testable import TextMouth

/// The Feeds section of the iPhone's Settings (FR53, phases F2 and F3), which
/// can't run here: where it stands, what each of its controls says, in the
/// Mac's words but for the two lines that are the iPhone's own, what each
/// step does, the rules of the two numbers that have an off value, and
/// Download on cellular, off until the listener turns it on. Each test that
/// stores anything has a sandboxed preferences store of its own.
@MainActor
final class PhoneFeedSettingsTests: XCTestCase {

    /// A system answer without any real notification center or prompt.
    private final class Permission: FeedNotifying {
        var current = FeedNotificationAuthorization.notDetermined
        var asks = 0

        /// Simply reading permission is harmless.
        func authorization() async -> FeedNotificationAuthorization { current }

        /// The listener declines the only request.
        func requestAuthorization() async -> FeedNotificationAuthorization {
            asks += 1
            current = .denied
            return current
        }

        /// Settings never sends a notification.
        func post(_ notification: FeedNotification) async { XCTFail("Settings posted a notification") }
    }

    /// Defaults, labels and the refusal heard even with hints off.
    func testArrivalSwitchesUseTheMacsDefaultsAndWords() {
        XCTAssertFalse(FeedSettings.standard.refreshAlert)
        XCTAssertFalse(FeedSettings.standard.notifications)
        XCTAssertEqual(PhoneSettingsSwitch.feedAlert.label, FeedSettingsWording.refreshAlert)
        XCTAssertEqual(PhoneSettingsSwitch.feedAlert.hint, FeedSettingsWording.refreshAlertHint)
        XCTAssertEqual(PhoneSettingsSwitch.feedNotifications(refused: false).label,
                       "Allow notifications about new episodes while TextMouth is in the background")
        XCTAssertEqual(PhoneSettingsSwitch.feedNotifications(refused: false).hint, FeedSettingsWording.notificationsHint)
        XCTAssertTrue(PhoneSettingsSwitch.feedNotifications(refused: true).label.contains(PhoneSettingsWording.notificationsOff))
        XCTAssertEqual(PhoneSettingsWording.openNotificationSettings, "Open Notification Settings")
    }

    /// The listener may grant access in Settings before a queued refusal
    /// can be read. Recheck even when VoiceOver reports no completions.
    func testRefusalCannotOutliveTheDeniedSetting() async {
        let notifier = Permission()
        let permission = PhoneFeedPermission()
        await permission.enable(notifier) { _ in }
        let previous = PhoneAnnouncer.schedule
        var delayed: (@MainActor @Sendable () -> Void)?
        PhoneAnnouncer.schedule = { _, work in delayed = work }
        permission.announceRefusal()
        PhoneAnnouncer.schedule = previous
        XCTAssertNotNil(delayed)
        notifier.current = .allowed
        await permission.refresh(notifier)
        let posts = VoiceOverAnnouncer.collectingAnnouncements { delayed?() }
        XCTAssertTrue(posts.isEmpty)
    }

    /// Viewing Settings never asks. A refusal never appears on, a later
    /// grant allows the switch, and revocation overrides a saved true.
    func testOnlyTurningOnAsksAndRefusalOverridesThePreference() async {
        let notifier = Permission()
        let permission = PhoneFeedPermission()
        var saved = true
        await permission.refresh(notifier)
        XCTAssertFalse(permission.isOn(saved))
        XCTAssertEqual(notifier.asks, 0)
        await permission.enable(notifier) { saved = $0 }
        XCTAssertEqual(notifier.asks, 1)
        XCTAssertFalse(saved)
        XCTAssertEqual(permission.authorization, .denied)
        await permission.enable(notifier) { saved = $0 }
        XCTAssertEqual(notifier.asks, 1)
        notifier.current = .allowed
        await permission.refresh(notifier)
        XCTAssertFalse(permission.isOn(saved))
        await permission.enable(notifier) { saved = $0 }
        XCTAssertTrue(permission.isOn(saved))
        notifier.current = .denied
        await permission.refresh(notifier)
        XCTAssertFalse(permission.isOn(saved))
        XCTAssertEqual(notifier.asks, 1)
    }

    // MARK: - The Section and Its Rows

    /// The section is called what the Mac's tab is, and stands after
    /// Transcription (FU54), which follows Pictures, and before Removal
    /// Behavior.
    func testTheSectionIsFeedsAfterTranscription() throws {
        let sections = PhoneSettingsSection.allCases
        let feeds = try XCTUnwrap(sections.firstIndex(of: .feeds))
        XCTAssertEqual(PhoneSettingsSection.feeds.title, "Feeds")
        // Read through slices, which a section moved to either end makes empty, never out of range.
        XCTAssertEqual(sections.prefix(feeds).last, .transcription)
        XCTAssertEqual(sections.dropFirst(feeds + 1).first, .removalBehavior)
    }

    /// The "List and download" row is called what the Mac's pop-up menu is,
    /// and has no hint of its own: the screen gives it the sentence of the
    /// choice in force.
    func testTheListAndDownloadRowSaysTheMacsLabel() {
        let row = PhoneSettingsRow.feedItemPolicy
        XCTAssertEqual(row.title, "List and download")
        XCTAssertEqual(row.label, "List and download")
        XCTAssertNil(row.hint)
    }

    /// The row's sheet offers the Mac's three choices, in its order, each
    /// titled with the number in force.
    func testTheListAndDownloadChoicesAreTheMacsThree() {
        let choices = PhoneSettingsModel.feedItemPolicyChoices(newestCount: 3)
        XCTAssertEqual(choices.map(\.id), FeedItemPolicy.Choice.allCases)
        XCTAssertEqual(
            choices.map(\.label),
            ["Every item listed, newest 3 downloaded", "Every item listed, downloads by hand", "Only the newest 3 listed"]
        )
    }

    // MARK: - The Steppers

    /// Each stepper is called what the Mac's number is, says its value with
    /// its unit, and moves over the Mac's range a whole number a step.
    func testEachStepperSaysTheMacsWordsOverTheMacsRange() {
        let interval = PhoneSettingsAdjustment.feedRefreshInterval
        XCTAssertEqual(interval.label, "Refresh feeds every")
        XCTAssertEqual(interval.words(1), "1 hour")
        XCTAssertEqual(interval.words(6), "6 hours")
        XCTAssertEqual(interval.range, 1...168)
        XCTAssertEqual(interval.step, 1)

        let newest = PhoneSettingsAdjustment.feedNewestCount
        XCTAssertEqual(newest.label, "How many of the newest")
        XCTAssertEqual(newest.words(5), "5 items")
        XCTAssertEqual(newest.hint, "Newest episodes and articles kept downloaded or listed, from 1 to 2,000")
        XCTAssertEqual(newest.range, 1...2_000)
        XCTAssertEqual(newest.step, 1)

        let days = PhoneSettingsAdjustment.feedDeleteDownloadsDays
        XCTAssertEqual(days.label, "Delete downloads after playing")
        XCTAssertEqual(days.words(0), "at once")
        XCTAssertEqual(days.words(7), "7 days")
        XCTAssertEqual(days.hint, FeedThresholdWording.deleteDownloadsAfterPlaying.hint)
        XCTAssertEqual(days.range, 0...365)
        XCTAssertEqual(days.step, 1)
    }

    /// The refresh interval's hint is the iPhone's own, since iOS picks the
    /// moment of a refresh in the background (the user's answer of November
    /// 27: the interval stays, as a minimum).
    func testTheIntervalsHintSaysIOSPicksTheMoment() {
        XCTAssertEqual(PhoneSettingsAdjustment.feedRefreshInterval.hint, "iOS refreshes no sooner than this, when it allows.")
        XCTAssertNotEqual(PhoneSettingsAdjustment.feedRefreshInterval.hint, FeedThresholdWording.refreshInterval.hint)
    }

    /// A step moves one hour, and never leaves the Mac's range.
    func testAStepOfTheIntervalMovesOneHourWithinTheRange() {
        let interval = PhoneSettingsAdjustment.feedRefreshInterval
        XCTAssertEqual(interval.value(after: 1, going: .up), 2)
        XCTAssertEqual(interval.value(after: 2, going: .down), 1)
        XCTAssertEqual(interval.value(after: 1, going: .down), 1)
        XCTAssertEqual(interval.value(after: 168, going: .up), 168)
    }

    // MARK: - The Switches

    /// Each switch has the Mac's words, or, for Download on cellular, the
    /// iPhone's own, and its hint stands under it for the eye.
    func testEachSwitchSaysItsWords() {
        let expected: [(item: PhoneSettingsSwitch, title: String, hint: String)] = [
            (
                .refreshFeedsAtLaunch, "Refresh every feed when TextMouth opens",
                "Checks every subscribed feed once the library has opened"
            ),
            (.refreshFeedsOnlyWhenAsked, "Only at launch and when I ask", FeedThresholdWording.refreshInterval.offHint),
            (.neverDeletePlayedDownloads, "Never delete played downloads", "Played downloads are kept until you delete them"),
            (
                .downloadFeedsOnCellular, "Download on cellular",
                "Lets an episode you ask for download over cellular data. While this is off, it waits for Wi-Fi, "
                    + "as the episodes TextMouth downloads by itself always do."
            ),
        ]
        for entry in expected {
            XCTAssertEqual(entry.item.title, entry.title)
            XCTAssertEqual(entry.item.label, entry.title, "VoiceOver calls the switch what it shows")
            XCTAssertEqual(entry.item.hint, entry.hint)
            XCTAssertTrue(entry.item.showsHintAsCaption, entry.title)
        }
    }

    /// The note the section shows while the iPhone's own Background App
    /// Refresh is off for TextMouth says what follows from it.
    func testTheBackgroundRefreshNoteSaysWhatFollows() {
        XCTAssertEqual(
            PhoneSettingsWording.backgroundRefreshOff,
            "Background App Refresh is off for TextMouth in the iPhone's Settings, so feeds refresh only while TextMouth is open."
        )
    }

    // MARK: - A Number With an Off Value

    /// The refresh interval's off value is 0: its switch stores it, the
    /// stepper then shows the number from before, dimmed, and turning the
    /// switch off again restores that number.
    func testTheIntervalsSwitchStoresTheOffValueAndRestoresTheNumber() {
        let threshold = PhoneFeedThreshold(rule: SettingsPolicy.feedRefreshIntervalHours)
        XCTAssertFalse(threshold.isOff(6))
        XCTAssertEqual(threshold.shownNumber(6, remembered: nil), 6)

        let off = threshold.value(off: true, remembered: 6)
        XCTAssertEqual(off, 0)
        XCTAssertTrue(threshold.isOff(off))
        XCTAssertEqual(threshold.shownNumber(off, remembered: 6), 6, "the stepper lost the number while the setting is off")
        XCTAssertEqual(threshold.value(off: false, remembered: 6), 6)
    }

    /// With no number remembered, as when the setting was off as the screen
    /// opened, the stepper shows the default, and the switch restores it.
    func testWithNothingRememberedTheDefaultStandsIn() {
        let threshold = PhoneFeedThreshold(rule: SettingsPolicy.feedRefreshIntervalHours)
        XCTAssertEqual(threshold.shownNumber(0, remembered: nil), 1)
        XCTAssertEqual(threshold.value(off: false, remembered: nil), 1)

        let days = PhoneFeedThreshold(rule: SettingsPolicy.feedDeleteDownloadsDaysAfterPlayed)
        XCTAssertTrue(days.isOff(-1))
        XCTAssertFalse(days.isOff(0), "deleting at once is a number, not the off value")
        XCTAssertEqual(days.shownNumber(-1, remembered: nil), 1)
        XCTAssertEqual(days.value(off: true, remembered: 30), -1)
    }

    /// A number the stepper sets is stored as a whole number in the range.
    func testAStepperNumberIsStoredInTheRange() {
        let threshold = PhoneFeedThreshold(rule: SettingsPolicy.feedRefreshIntervalHours)
        XCTAssertEqual(threshold.value(forNumber: 12), 12)
        XCTAssertEqual(threshold.value(forNumber: 11.6), 12)
        XCTAssertEqual(threshold.value(forNumber: 900), 168)
    }

    /// A feed setting changed through the settings model's binding is the
    /// engine's setting at once, as the Mac's Feeds tab changes it.
    func testASettingChangedThroughTheBindingIsTheEnginesSetting() {
        let preferences = makeSandboxedPreferences("PhoneFeedSettings")
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: preferences)

        settings.feedSetting(\.refreshIntervalHours).wrappedValue = 6
        settings.feedSetting(\.refreshAtLaunch).wrappedValue = false
        settings.feedSetting(\.itemPolicy.choice).wrappedValue = .everyListedDownloadsByHand
        settings.feedSetting(\.itemPolicy.newestCount).wrappedValue = 9_000

        let stored = FeedSettings.read(from: preferences)
        XCTAssertEqual(stored.refreshIntervalHours, 6)
        XCTAssertEqual(stored.refreshInterval, 6 * 3_600, "the background refresh's earliest start")
        XCTAssertFalse(stored.refreshAtLaunch)
        XCTAssertEqual(stored.itemPolicy.choice, .everyListedDownloadsByHand)
        XCTAssertEqual(stored.itemPolicy.newestCount, 2_000, "a number past the range was stored as it was set")
    }

    /// From Never through "at once" to 15 days, neither a sweep nor
    /// config.json should see a number passed on the way (B132).
    func testShorterDownloadTimesOnlyReachTheFeedEngineWhenFinished() {
        let store = makeSandboxedPreferences("FeedDaysBeingEdited")
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: store)
        let saved = settings.feedSetting(\.deleteDownloadsDaysAfterPlayed)
        saved.wrappedValue = -1
        let draft = DownloadDaysDraft()
        let days = draft.editing(saved)
        for choice in [0, 1, 15] {
            days.wrappedValue = choice
            XCTAssertEqual(days.wrappedValue, choice)
            XCTAssertEqual(FeedSettings.read(from: store).deleteDownloadsDaysAfterPlayed, -1)
        }
        draft.finish(in: saved)
        XCTAssertEqual(saved.wrappedValue, 15)

        days.wrappedValue = 0
        days.wrappedValue = 20
        XCTAssertEqual(saved.wrappedValue, 20, "keeping files longer must take effect immediately")
        days.wrappedValue = 0
        days.wrappedValue = -1
        XCTAssertEqual(saved.wrappedValue, -1)
        draft.finish(in: saved)
        XCTAssertEqual(saved.wrappedValue, -1, "Never must cancel the pending removal")
    }

    /// A new choice from another device wins over a stale draft.
    func testLeavingDoesNotOverwriteADifferentDownloadTime() {
        let store = makeSandboxedPreferences("FeedDaysChangedElsewhere")
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: store)
        let saved = settings.feedSetting(\.deleteDownloadsDaysAfterPlayed)
        let draft = DownloadDaysDraft()
        let days = draft.editing(saved)
        days.wrappedValue = 0
        saved.wrappedValue = 12
        XCTAssertEqual(days.wrappedValue, 12)
        draft.reconcile(with: saved.wrappedValue)
        saved.wrappedValue = 1
        draft.finish(in: saved)
        XCTAssertEqual(saved.wrappedValue, 1, "the old draft came back")
    }

    /// The feed's own interval travels through sync. The sheet must not
    /// send an intermediate one, nor undo Use the global setting on exit.
    func testAFeedsDraftCannotRestoreAnOverride() throws {
        var environment = FeedEnvironment.app
        environment.records = .folder(try makeSandboxDirectory("FeedDays"))
        environment.preferences = makeSandboxedPreferences("FeedDays")
        environment.finishedBooksSource = nil
        let center = makeFeedEngine(on: environment)
        let url = try XCTUnwrap(URL(string: "https://example.org/episodes"))
        let feed = Feed(feedURL: url, folderID: UUID(), subscribedDate: Date())
        center.store.add(FeedRecord(feed: feed))
        let model = FeedInfoModel(feedID: feed.id, center: center, library: LibraryViewModel(initializeServices: false),
                                  defaults: environment.preferences)
        model.deletesAfterGlobalDays = false
        let draft = DownloadDaysDraft()
        draft.editing(model.ownDays).wrappedValue = 0
        XCTAssertEqual(model.feed?.deleteDownloadsDaysAfterPlayedOverride, 1)
        model.deletesAfterGlobalDays = true
        draft.finish(in: model.ownDays)
        XCTAssertNil(model.feed?.deleteDownloadsDaysAfterPlayedOverride)
    }

    // MARK: - Download on Cellular

    /// Download on cellular is the phone's own preference, off until the
    /// listener turns it on, kept as a Boolean, and reads back either way.
    func testDownloadOnCellularIsOffUntilTurnedOn() {
        let store = makeSandboxedPreferences("PhoneFeedSettingsCellular")
        XCTAssertEqual(PhoneDefaults.downloadsFeedsOnCellularKey, "phoneDownloadsFeedsOnCellular")
        XCTAssertFalse(PhoneDefaults.downloadsFeedsOnCellular(in: store), "episodes download on cellular before the listener allows it")

        PhoneDefaults.setDownloadsFeedsOnCellular(true, in: store)
        XCTAssertTrue(PhoneDefaults.downloadsFeedsOnCellular(in: store))
        XCTAssertEqual(store.object(forKey: "phoneDownloadsFeedsOnCellular") as? Bool, true)

        PhoneDefaults.setDownloadsFeedsOnCellular(false, in: store)
        XCTAssertFalse(PhoneDefaults.downloadsFeedsOnCellular(in: store))
    }
}
