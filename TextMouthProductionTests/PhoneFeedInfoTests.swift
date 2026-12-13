import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

/// Feed Info… on the iPhone (FR53, phase F4): what its rows say of the folder
/// a feed's downloads go to and of the feed's two exceptions to the feed
/// settings, and what its controls do to the Mac's own `FeedInfoModel`. Every
/// word is the Mac's. The engine is a test's own, with a stub server: no test
/// reaches the network or plays a sound.
@MainActor
final class PhoneFeedInfoTests: XCTestCase {
    // MARK: - Fixtures

    /// A world subscribed to one feed of one episode, and Feed Info's model for it.
    private func feedInfo(label: String) async throws -> (world: FeedTestWorld, model: FeedInfoModel) {
        let world = try FeedTestWorld(self, label: label)
        let item = FeedXML.Item(guid: "ep-1", title: "A map you can touch", enclosure: "https://atlas.example/1.mp3")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [item])))
        let feed = try await world.subscribe("/atlas.xml")
        return (world, FeedInfoModel(feedID: feed.id, center: world.center, library: world.library, defaults: world.preferences))
    }

    // MARK: - The Switches That Name the Global Setting

    /// Each exception's switch names the global setting it follows, as Settings words it, with the Mac's hint; the
    /// hint is not also drawn under the switch, as the Mac draws none.
    func testEachExceptionsSwitchNamesTheGlobalSettingItFollows() {
        let policy = PhoneFeedInfo.followsGlobalItemPolicy(FeedItemPolicy(choice: .everyListedNewestDownloaded, newestCount: 5))
        XCTAssertEqual(policy.title, "Use the global setting (Every item listed, newest 5 downloaded)")
        XCTAssertEqual(policy.label, policy.title)
        XCTAssertEqual(policy.hint, "When on, this feed follows the setting in Settings, Feeds; turn it off to give the feed its own")
        XCTAssertEqual(policy.hint, PhoneFeedInfo.followsGlobalHint)
        // The Mac's control is a checkbox, and its hint says so; a switch is on or off.
        XCTAssertFalse(PhoneFeedInfo.followsGlobalHint.contains("check"), PhoneFeedInfo.followsGlobalHint)
        XCTAssertTrue(FeedWording.useGlobalHint.contains("uncheck"))
        XCTAssertFalse(policy.showsHintAsCaption)
        XCTAssertEqual(
            PhoneFeedInfo.followsGlobalItemPolicy(FeedItemPolicy(choice: .onlyNewestListed, newestCount: 3)).title,
            "Use the global setting (Only the newest 3 listed)"
        )

        let days = PhoneFeedInfo.followsGlobalDeleteDays(7)
        XCTAssertEqual(days.title, "Use the global setting (Delete downloads after playing: 7 days)")
        XCTAssertEqual(days.hint, PhoneFeedInfo.followsGlobalHint)
        XCTAssertEqual(PhoneFeedInfo.followsGlobalDeleteDays(0).title, "Use the global setting (Delete downloads after playing: at once)")
        XCTAssertEqual(
            PhoneFeedInfo.followsGlobalDeleteDays(SettingsPolicy.feedDeleteDownloadsDaysAfterPlayed.offValue).title,
            "Use the global setting (Delete downloads after playing: never)"
        )
    }

    // MARK: - The Feed's Own Words

    /// The feed's own "List and download" choices and its number are worded with what its items are called, where
    /// Settings words them for every feed.
    func testTheFeedsOwnChoicesNameItsItems() {
        let episodes = PhoneSettingsModel.feedItemPolicyChoices(newestCount: 4, noun: .episode)
        XCTAssertEqual(episodes.map(\.id), FeedItemPolicy.Choice.allCases)
        XCTAssertEqual(episodes.map(\.label), [
            "Every episode listed, newest 4 downloaded", "Every episode listed, downloads by hand", "Only the newest 4 listed",
        ])
        XCTAssertEqual(
            PhoneSettingsModel.feedItemPolicyChoices(newestCount: 4).map(\.label),
            PhoneSettingsModel.feedItemPolicyChoices(newestCount: 4, noun: nil).map(\.label)
        )
        XCTAssertEqual(PhoneSettingsModel.feedItemPolicyChoices(newestCount: 4).first?.label, "Every item listed, newest 4 downloaded")

        let count = PhoneSettingsAdjustment.feedNewestCount(noun: .article)
        XCTAssertEqual(count.label, "How many of the newest")
        XCTAssertEqual(count.hint, "Newest articles kept downloaded or listed, from 1 to 2,000")
        XCTAssertEqual(count.words(3), FeedWording.newestCountValue(3, noun: .article))
        XCTAssertEqual(count.range, 1...2_000)
        XCTAssertEqual(count.value(after: 2_000, going: .up), 2_000, "the number left its range")
        XCTAssertEqual(count.value(after: 5, going: .down), 4)
        // Settings' own number is the same control, worded for every feed.
        XCTAssertEqual(PhoneSettingsAdjustment.feedNewestCount.hint, PhoneSettingsAdjustment.feedNewestCount(noun: nil).hint)
    }

    // MARK: - The Folder

    /// The folder row says the folder the feed's downloads go to, offers every folder but another feed's, and lists the
    /// feed's items in the folder chosen from then on.
    func testTheFolderRowSaysAndChangesWhereDownloadsGo() async throws {
        let (world, model) = try await feedInfo(label: "PhoneFeedInfoFolder")
        XCTAssertTrue(world.library.createFolderReturningOutcome(name: "Keepers", parentPath: world.folder.path).succeeded)
        let keepers = "\(world.folder.path)/Keepers"
        let feedFolders = LibraryFeedFolders(center: world.center)

        let options = model.folderOptions(feedFolders: feedFolders)
        XCTAssertEqual(PhoneFeedInfo.folderValue(path: model.folderPath, options: options), world.folder.path)
        let choices = PhoneFeedInfo.folderChoices(options)
        XCTAssertEqual(choices.map(\.id), options.map(\.path))
        XCTAssertEqual(choices.map(\.label), options.map(\.label))
        XCTAssertTrue(choices.contains { $0.id == keepers })
        XCTAssertFalse(choices.contains { $0.id.isEmpty }, "the top of the library was offered, which holds no feed's downloads")

        model.chooseFolder(atPath: keepers)

        XCTAssertEqual(model.folderPath, keepers)
        XCTAssertEqual(PhoneFeedInfo.folderValue(path: model.folderPath, options: model.folderOptions(feedFolders: feedFolders)), keepers)
    }

    /// A feed whose folder has gone says so in the row, in the Mac's words, until one is chosen.
    func testAFeedWhoseFolderHasGoneAsksForOne() {
        XCTAssertEqual(PhoneFeedInfo.folderValue(path: "", options: []), "Choose a folder")
        let options = [LibraryFolderOption(label: "Choose a folder", path: ""), LibraryFolderOption(label: "Podcasts", path: "Podcasts")]
        XCTAssertEqual(PhoneFeedInfo.folderValue(path: "", options: options), "Choose a folder")
        XCTAssertEqual(PhoneFeedInfo.folderValue(path: "Podcasts", options: options), "Podcasts")
    }

    // MARK: - What the Controls Do

    /// Turning "Use the global setting" off gives the feed the global choice as its own, to change from there; the
    /// feed's own choice and number then follow the rows; and turning it on again drops them.
    func testTheListAndDownloadExceptionIsTheFeedsOwnUntilItFollowsTheGlobalAgain() async throws {
        let (world, model) = try await feedInfo(label: "PhoneFeedInfoPolicy")
        XCTAssertTrue(model.usesGlobalItemPolicy)
        XCTAssertEqual(model.itemPolicy, world.center.settings.itemPolicy)

        model.usesGlobalItemPolicy = false
        XCTAssertFalse(model.usesGlobalItemPolicy)
        XCTAssertEqual(model.feed?.itemPolicyOverride, world.center.settings.itemPolicy)

        // The row's list of choices, then the stepper.
        model.itemPolicy.choice = .onlyNewestListed
        model.itemPolicy.newestCount = Int(PhoneSettingsAdjustment.feedNewestCount(noun: .episode).value(after: 5, going: .down))
        XCTAssertEqual(model.feed?.itemPolicyOverride, FeedItemPolicy(choice: .onlyNewestListed, newestCount: 4))
        XCTAssertEqual(FeedWording.itemPolicyTitle(model.itemPolicy, noun: .episode), "Only the newest 4 listed")
        XCTAssertEqual(world.center.settings.itemPolicy, .standard, "the feed's own choice changed every feed's")

        // "Downloads by hand" counts none, so its number is dimmed, and kept.
        model.itemPolicy.choice = .everyListedDownloadsByHand
        XCTAssertFalse(model.itemPolicy.usesNewestCount)
        XCTAssertEqual(model.itemPolicy.newestCount, 4)

        model.usesGlobalItemPolicy = true
        XCTAssertNil(model.feed?.itemPolicyOverride)
        XCTAssertEqual(model.itemPolicy, world.center.settings.itemPolicy)
    }

    /// The days before a played download is deleted are the feed's own once its switch is off: the stepper's number,
    /// and "Never delete played downloads", which remembers the number it turned off, as in Settings.
    func testTheDeleteDaysExceptionIsTheFeedsOwnWithItsOffSwitch() async throws {
        let (world, model) = try await feedInfo(label: "PhoneFeedInfoDays")
        let rule = SettingsPolicy.feedDeleteDownloadsDaysAfterPlayed
        let threshold = PhoneFeedThreshold(rule: rule)
        let global = world.center.settings.deleteDownloadsDaysAfterPlayed
        XCTAssertTrue(model.deletesAfterGlobalDays)
        XCTAssertEqual(model.deleteDaysAfterPlaying, global)

        model.deletesAfterGlobalDays = false
        XCTAssertEqual(model.feed?.deleteDownloadsDaysAfterPlayedOverride, global)

        // The stepper, a day up; then the switch, off and on again.
        let stepped = PhoneSettingsAdjustment.feedDeleteDownloadsDays.value(after: threshold.shownNumber(model.deleteDaysAfterPlaying, remembered: nil), going: .up)
        model.deleteDaysAfterPlaying = threshold.value(forNumber: stepped)
        XCTAssertEqual(model.deleteDaysAfterPlaying, global + 1)
        let remembered = model.deleteDaysAfterPlaying
        model.deleteDaysAfterPlaying = threshold.value(off: true, remembered: remembered)
        XCTAssertTrue(threshold.isOff(model.deleteDaysAfterPlaying))
        XCTAssertEqual(threshold.shownNumber(model.deleteDaysAfterPlaying, remembered: remembered), Double(remembered), "the dimmed stepper lost its number")
        model.deleteDaysAfterPlaying = threshold.value(off: false, remembered: remembered)
        XCTAssertEqual(model.deleteDaysAfterPlaying, remembered)
        XCTAssertEqual(world.center.settings.deleteDownloadsDaysAfterPlayed, global, "the feed's own days changed every feed's")

        model.deletesAfterGlobalDays = true
        XCTAssertNil(model.feed?.deleteDownloadsDaysAfterPlayedOverride)
        XCTAssertEqual(model.deleteDaysAfterPlaying, global)
    }

    // MARK: - The Rows a List of Choices Returns To

    /// Each row that opens a list of choices has an identity of its own, so focus returns to the one that opened it.
    func testTheChoiceRowsAreToldApart() {
        XCTAssertNotEqual(PhoneFeedInfo.ChoiceRow.folder.id, PhoneFeedInfo.ChoiceRow.itemPolicy.id)
        XCTAssertEqual(Set([PhoneFeedInfo.ChoiceRow.folder, .itemPolicy]).count, 2)
    }
}
