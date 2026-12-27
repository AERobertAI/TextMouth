import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds

/// What Feed Settings… on the iPhone says with no engine behind it (FR53, phase
/// F4): the switches that name the global setting a feed follows, the feed's
/// own choices worded for its items, the folder row's value, and the rows a
/// list of choices returns focus to. The hints name the phone and its
/// switches where the Mac's would name another device or control. Both
/// apps check the words. The Mac host runs `PhoneFeedInfoTests` too.
@MainActor
final class PhoneFeedInfoWordingTests: XCTestCase {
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

    /// The shared announcement joins a download clause only when something stays. French braille needs
    /// the no-break space before both punctuation marks, whatever the feed calls its items.
    func testUnsubscribeSeparatesTheDownloadsThatStay() {
        InterfaceLanguage.$scopedLanguage.withValue("fr") {
            let cases: [(FeedWording.ItemNoun, Int, String)] = [
                (.episode, 0, "épisodes."),
                (.episode, 1, "épisodes\u{a0}; son épisode téléchargé reste."),
                (.article, 2, "articles\u{a0}; ses 2 articles téléchargés restent."),
                (.item, 1, "éléments\u{a0}; son élément téléchargé reste.")
            ]
            for (noun, count, ending) in cases {
                let outcome = FeedUnsubscribeOutcome(downloadCount: count, deletedKeptCount: 0)
                XCTAssertEqual(
                    FeedWording.unsubscribed(title: "Radio", outcome: outcome, noun: noun),
                    "Désabonné de Radio\u{a0}: TextMouth n’y recherche plus de nouveaux " + ending
                )
            }
        }
    }

    /// The only listening hint that names the device is the enabled
    /// download switch's. Check both versions and the running app's choice.
    func testDownloadHintNamesTheDeviceOnlyWhenListeningGoesOn() {
        let cases: [(FeedWording.ItemNoun, String)] = [(.episode, "episode"), (.article, "article"), (.item, "item")]
        for (kind, name) in cases {
            let noun = ListeningOptionsWording.Noun(kind)
            let phone = "When 10 minutes or less are left, downloads the next \(name) if it is not on this iPhone yet"
            let mac = "When 10 minutes or less are left, downloads the next \(name) if it is not on this Mac yet"
            XCTAssertEqual(ListeningOptionsWording.predownloadHint(noun, enabled: true, isPhone: true), phone)
            XCTAssertEqual(ListeningOptionsWording.predownloadHint(noun, enabled: true, isPhone: false), mac)
            XCTAssertEqual(ListeningOptionsWording.predownloadHint(noun, enabled: true), ThisDevice.isPhone ? phone : mac)
            XCTAssertEqual(
                ListeningOptionsWording.predownloadHint(noun, enabled: false, isPhone: true),
                "Available only while this feed's \(name)s go on to another \(name) when one ends"
            )
        }
    }

    /// The phone's Feed Settings button can now name the episode choice
    /// when the heading says Episodes. An article feed has no such row.
    func testFeedSettingsMentionsEpisodesOnlyForAnEpisodeListing() {
        let target = LibraryFolderSettingsTarget.feed(feedID: UUID(), title: "Dispatch")
        XCTAssertEqual(
            target.accessibilityHint(for: .episode),
            "Opens the feed's settings: where its downloads go, what it lists and downloads, and what happens when an episode ends"
        )
        let short = "Opens the feed's settings: where its downloads go, and what it lists and downloads"
        XCTAssertEqual(target.accessibilityHint(for: .article), short)
        XCTAssertEqual(target.accessibilityHint(for: .item), short)
        XCTAssertEqual(target.accessibilityHint(for: nil), short)
    }

    // MARK: - The Folder

    /// A feed whose folder has gone says so in the row, in the Mac's words, until one is chosen.
    func testAFeedWhoseFolderHasGoneAsksForOne() {
        XCTAssertEqual(PhoneFeedInfo.folderValue(path: "", options: []), "Choose a folder")
        let options = [LibraryFolderOption(label: "Choose a folder", path: ""), LibraryFolderOption(label: "Podcasts", path: "Podcasts")]
        XCTAssertEqual(PhoneFeedInfo.folderValue(path: "", options: options), "Choose a folder")
        XCTAssertEqual(PhoneFeedInfo.folderValue(path: "Podcasts", options: options), "Podcasts")
    }

    // MARK: - The Rows a List of Choices Returns To

    /// Each row that opens a list of choices has an identity of its own, so focus returns to the one that opened it.
    func testTheChoiceRowsAreToldApart() {
        XCTAssertNotEqual(PhoneFeedInfo.ChoiceRow.folder.id, PhoneFeedInfo.ChoiceRow.itemPolicy.id)
        XCTAssertEqual(Set([PhoneFeedInfo.ChoiceRow.folder, .itemPolicy]).count, 2)
    }
}
