import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

/// Feed Settings… on the iPhone (FR53, phase F4): what its folder row says and
/// changes, and what its controls do to the Mac's own `FeedInfoModel`. The
/// engine is a test's own, with a stub server: no test reaches the network or
/// plays a sound. The feed test world is the Mac host's, so these run there;
/// what Feed Settings' rows say with no engine is `PhoneFeedInfoWordingTests`,
/// which the iPhone's unit bundle runs too.
@MainActor
final class PhoneFeedInfoTests: XCTestCase {
    // MARK: - Fixtures

    /// A world subscribed to one feed of one episode, and Feed Settings' model for it.
    private func feedInfo(label: String) async throws -> (world: FeedTestWorld, model: FeedInfoModel) {
        let world = try FeedTestWorld(self, label: label)
        let item = FeedXML.Item(guid: "ep-1", title: "A map you can touch", enclosure: "https://atlas.example/1.mp3")
        world.server.serve("/atlas.xml", .feed(FeedXML.rss(title: "The Tactile Atlas", items: [item])))
        let feed = try await world.subscribe("/atlas.xml")
        return (world, FeedInfoModel(feedID: feed.id, center: world.center, library: world.library, defaults: world.preferences))
    }

    // MARK: - The Folder

    /// Only a picker that closed on a feed sheet still open can say
    /// what it made. A late answer must never replace a newer visit's.
    func testNewFolderConfirmationBelongsToOneFeedSheetVisit() async {
        let reply = PhoneFeedFolderReply()
        let heard = AnnouncementCapture(includingResults: true)
        defer { heard.stop() }

        let old = reply.keep
        old("Still choosing")
        reply.close()
        reply.pickerClosed()
        reply.keep("Already queued")
        reply.pickerClosed()
        reply.close()

        reply.keep("Selected")
        old("Came back late")
        reply.pickerClosed()
        reply.pickerClosed()
        let delivered = await eventually(timeout: 5) { heard.messages.contains("Selected") }
        XCTAssertTrue(delivered)
        XCTAssertEqual(heard.messages, ["Selected"])
    }

    /// Add Feed and OPML need a level below the new folder. A feed can
    /// put its downloads there directly. Neither can nest inside a feed.
    func testNewFolderLeavesRoomForTheFeedsOwnFolder() async throws {
        let (world, info) = try await feedInfo(label: "PhoneFeedFolderDepth")
        let library = world.library
        let feeds = LibraryFeedFolders(center: world.center)
        var parent = ""
        // The fixture subscribes directly into its only starting folder.
        XCTAssertEqual(info.folderPath, world.folder.path)
        var allowed = [""]
        for depth in 1...BookFolder.maxDepth {
            // Only the rows are needed to ask for choices.
            let folder = BookFolder(name: "Étage \(depth)", parentPath: parent)
            library.library.folders.append(folder)
            parent = folder.fullPath
            if depth < BookFolder.maxDepth { allowed.append(parent) }
        }
        // Check every legal depth, independent of translated picker labels.
        let subscriptions = Array(allowed.dropLast())
        let cases: [(PhoneFolderPicker, [String])] = [
            (.addFeed(feeds), subscriptions), (.importOPML(feeds), subscriptions), (.feedDownloads(feeds), allowed)
        ]
        for (picker, expected) in cases {
            let model = PhoneFolderSheetModel(task: .newFolderInPicker(picker), library: library)
            let paths = model.destinationOptions.map(\.path)
            XCTAssertFalse(paths.contains(info.folderPath))
            XCTAssertEqual(Set(paths), Set(expected))
            XCTAssertEqual(paths.count, expected.count)
            XCTAssertEqual(paths.first, "")
        }
    }

    /// A feed may take the chosen parent without changing its ID. Recheck
    /// the choices at Create and keep the name for a retry in another folder.
    func testNewFolderRechecksWhetherAFeedTookItsParent() async throws {
        let (world, info) = try await feedInfo(label: "PhoneFeedFolderChange")
        let library = world.library
        // Keep both real directories inside the tree this test removes.
        let receipts = try library.createFolderReturningFolder(name: "Receipts", parentPath: world.folder.path)
        let picker = PhoneFolderPicker.addFeed(LibraryFeedFolders(center: world.center))
        var heard: [String] = []
        let model = PhoneFolderSheetModel(
            task: .newFolderInPicker(picker), library: library,
            announce: { heard.append($0) }, announceAfterClosing: { heard.append($0) }
        )
        model.name = "October"
        model.destination = receipts.fullPath
        info.chooseFolder(atPath: receipts.fullPath)
        XCTAssertEqual(info.folderPath, receipts.fullPath)
        let refused = await model.confirm()
        XCTAssertNil(refused)
        XCTAssertFalse(library.library.folders.contains { $0.fullPath == "\(receipts.fullPath)/October" })
        XCTAssertEqual(model.name, "October")
        XCTAssertEqual(heard, [try XCTUnwrap(model.failureMessage)])

        model.destination = world.folder.path
        let created = await model.confirm()
        let path = "\(world.folder.path)/October"
        XCTAssertEqual(created, .createdFolder(path: path))
        XCTAssertEqual(heard.last, "Folder October created. Folder to hold the feed's own folder: \(path).")
    }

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
}
