import Combine
import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds
@testable import TextMouthParsers

/// What the iPhone adds to the feed reader (FR53, phase F1): the hub that opens
/// the Add Feed sheet once the Add to Library sheet has closed and hands a row's
/// command to the Mac's runner, and, in debug builds, the stand-in feed server
/// a UI test subscribes to. The Mac's models and words are tested on the Mac
/// (`PhoneFeedRowsTests`, `FeedUIAddFeedTests`); these test what only the
/// iPhone compiles. Nothing here reaches the network, plays, or speaks.
@MainActor
final class PhoneFeedsHubTests: XCTestCase {
    // MARK: - Fixtures

    /// A library of folders at `paths`, with no services running and no book.
    private func library(folders paths: [String]) -> LibraryViewModel {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(folders: paths.map { BookFolder(name: $0) })
        return model
    }

    /// Lets the main queue run what was put on it before now, where the hub puts the sheet it opens. Only for a test that
    /// isn't `async`, where this would block the queue it waits for: there, `waitForMainQueueTurnAsync()`.
    private func drainMainQueue() {
        let drained = expectation(description: "the main queue ran")
        DispatchQueue.main.async { drained.fulfill() } // lint-ok: one block, so fulfilled once
        wait(for: [drained], timeout: 5)
    }

    /// Notification center with no system access, including at launch.
    private final class Notices: FeedNotifying {
        var allowed = true
        var notes: [FeedNotification] = []

        /// Simulate permission being withdrawn while the app was away.
        func authorization() async -> FeedNotificationAuthorization { allowed ? .allowed : .denied }

        /// An automatic check must never prompt.
        func requestAuthorization() async -> FeedNotificationAuthorization {
            XCTFail("An automatic refresh requested permission")
            return .denied
        }

        /// Keep one entry per post so a duplicate is visible.
        func post(_ notification: FeedNotification) async { notes.append(notification) }
    }

    /// Restore offline registers while the feed folder is already showing.
    /// VoiceOver and braille keep the same row as its detail gains the place.
    func testAnUndownloadedEpisodeGainsItsSyncedPlaceInTheOpenFolder() throws {
        var environment = FeedEnvironment.app
        environment.records = .folder(try makeSandboxDirectory("SyncedEpisode"))
        environment.preferences = makeSandboxedPreferences("SyncedEpisode")
        environment.fetchStateFolder = nil
        environment.failureCenter = PersistenceFailureCenter()
        environment.finishedBooksSource = nil
        let center = makeFeedEngine(on: environment)
        let model = library(folders: ["Reports"])
        model.feedEngine = center
        let folder = try XCTUnwrap(model.library.folders.first)
        let url = try XCTUnwrap(URL(string: "https://example.org/reports"))
        let feed = Feed(feedURL: url, folderID: folder.id, subscribedDate: Date())
        let file = try XCTUnwrap(URL(string: "https://audio.example.org/recording.mp3"))
        let item = FeedItem(id: "guid:one", title: "Part One", firstSeen: feed.subscribedDate,
                            enclosure: FeedEnclosure(url: file, mimeType: "audio/mpeg", length: nil))
        center.store.add(FeedRecord(feed: feed, items: [item]))
        let rows = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .folders, folderPath: folder.fullPath))
        let original = try XCTUnwrap(rows.sections.first?.rows.first)
        XCTAssertEqual(original.id, .feedItem(feedID: feed.id, itemID: item.id))
        let episode = SyncEpisode(feedID: feed.id, itemID: item.id)
        // The wire format counts tenths of a second. No player is needed.
        let place = ReadingPosition(characterOffset: 12 * 60 * 10)
        let entry = SyncTestFixtures.entry(.feedItem(episode, .position), SyncValueCoding.json(place), wall: 7)
        model.setWaitingEpisodes(SyncMerge.waitingEpisodes(in: SyncTestFixtures.registers([entry])))
        drainMainQueue()
        let changed = try XCTUnwrap(rows.sections.first?.rows.first)
        XCTAssertEqual(changed.id, original.id)
        XCTAssertTrue(changed.label.contains("Not Downloaded, 12 minutes in"), changed.label)
        XCTAssertTrue(changed.detail?.contains("Not Downloaded, 12 minutes in") == true)
        XCTAssertFalse(center.downloads.isDownloading(item.id, of: feed.id))
        model.setWaitingEpisodes([:])
        drainMainQueue()
        XCTAssertEqual(rows.sections.first?.rows.first?.label, original.label)
    }

    /// Deliver through the actual event subscription with no phone scene.
    /// No audio, network or global feed store participates.
    func testAutomaticNewsUsesOneChannelAndWaitsForTheBook() async throws {
        var environment = FeedEnvironment.app
        environment.records = .folder(try makeSandboxDirectory("News"))
        environment.preferences = makeSandboxedPreferences("News")
        environment.finishedBooksSource = nil
        let center = makeFeedEngine(on: environment)
        let model = library(folders: [])
        model.feedEngine = center
        let notices = Notices()
        let hub = PhoneFeedsHub(notifier: notices)
        hub.listen(to: model)
        hub.listen(to: model)
        let now = Date()
        let url = try XCTUnwrap(URL(string: "https://example.org/articles"))
        let feed = Feed(feedURL: url, folderID: UUID(), subscribedDate: now.addingTimeInterval(-60))
        let items = ["Off", "Away", "Denied", "Expired", "Withdrawn", "Read", "Here"].map { FeedItem(id: $0, title: $0, firstSeen: now) }
        center.store.add(FeedRecord(feed: feed, items: items))
        /// Deliver an automatic report as the engine does at launch.
        func check(_ ids: [String]) {
            let report = FeedRefreshReport(feedID: feed.id, feedTitle: "Notes", origin: .launch, outcome: .updated(newItemIDs: ids))
            center.events.send(.refreshedAll(FeedRefreshSummary(origin: .launch, reports: [report])))
        }
        hub.inBackground = { true }
        check(["Off"])
        XCTAssertNil(hub.posting)
        FeedSettings.notificationsPreference.write(true, to: environment.preferences)
        FeedSettings.refreshAlertPreference.write(true, to: environment.preferences)
        check(["Expired"])
        hub.cancelPendingNotifications()
        await hub.posting?.value
        XCTAssertTrue(notices.notes.isEmpty, "The expired check still posted")
        check(["Away"])
        check(["Away"])
        await hub.posting?.value
        XCTAssertEqual(notices.notes.map(\.body), ["New article: “Away”"])
        XCTAssertFalse(model.showError)
        notices.allowed = false
        check(["Denied"])
        await hub.posting?.value
        XCTAssertEqual(notices.notes.count, 1)
        hub.inBackground = { false }

        // A listener can change their mind while the book is still going.
        hub.isBusy = { true }
        check(["Withdrawn"])
        FeedSettings.refreshAlertPreference.write(false, to: environment.preferences)
        hub.isBusy = { false }
        hub.offerAlert(in: model)
        XCTAssertFalse(model.showError)

        // The next batch may only include items still new at presentation.
        FeedSettings.refreshAlertPreference.write(true, to: environment.preferences)
        hub.isBusy = { true }
        check(["Read"])
        check(["Here"])
        XCTAssertFalse(model.showError)
        center.store.updateItem("Read", of: feed.id) { $0.playedDate = now }
        hub.isBusy = { false }
        var finish: (@MainActor (Bool) -> Void)?
        model.importResults = AnnouncementResults(
            reports: { true }, playing: { false },
            wait: { _, done in finish = done; return true }
        )
        model.importResults.say("Import finished.", post: { _ in })
        hub.offerAlert(in: model)
        XCTAssertFalse(model.showError, "Feed news interrupted the import")
        finish?(true)
        XCTAssertFalse(model.showError, "The alert left no pause for the listener")
        let appeared = await eventually(timeout: 10) { model.showError }
        XCTAssertTrue(appeared)
        XCTAssertEqual(model.errorTitle, "New Articles")
        XCTAssertEqual(model.errorMessage, "Notes: 1 new article.")
        XCTAssertEqual(notices.notes.count, 1)
        await center.store.flush()
    }

    /// A tap can reach both delegates before startup reads the feed.
    /// A removed item lands at its folder instead of starting a download.
    func testTapWaitsForRecordsAndOpensItsFolderOnce() async throws {
        let model = library(folders: ["Moved"])
        var environment = FeedEnvironment.app
        environment.records = .folder(try makeSandboxDirectory("Tap"))
        environment.preferences = makeSandboxedPreferences("Tap")
        environment.finishedBooksSource = nil
        let center = makeFeedEngine(on: environment)
        model.feedEngine = center
        let hub = PhoneFeedsHub(notifier: Notices())
        let folder = try XCTUnwrap(model.library.folders.first)
        let url = try XCTUnwrap(URL(string: "https://example.org/feed"))
        let feed = Feed(feedURL: url, folderID: folder.id, subscribedDate: Date())
        let info = ["feed": feed.id.uuidString, "item": WebFetcher.digest(ofText: "gone")]
        let target = try XCTUnwrap(PhoneFeedAnnouncements.Destination(info: info))
        var paths: [String] = []
        hub.audioIsBusy = { true }
        hub.open(target, requestID: "tap", in: model) { paths.append($0) }
        XCTAssertTrue(hub.hasOpenedNotification)
        XCTAssertTrue(paths.isEmpty)
        center.store.add(FeedRecord(feed: feed))
        await center.store.flush()
        await center.store.load()
        await waitForMainQueueTurnAsync()
        XCTAssertTrue(paths.isEmpty, "A tap displaced playback or a recording")
        hub.audioIsBusy = { false }
        hub.offerAlert(in: model)
        XCTAssertEqual(paths, ["Moved"])
        hub.open(target, requestID: "tap", in: model) { paths.append($0) }
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(paths, ["Moved"])
    }

    // MARK: - Add Feed…

    /// Add Feed… opens its sheet, once the Add to Library sheet has closed, with the feed's folder first going in
    /// the folder the Library showed; before that, and after, nothing opens.
    func testAddFeedOpensOnceAfterItWasChosen() {
        let model = library(folders: ["Podcasts"])
        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())

        hub.showRequestedAddFeed(in: model)
        drainMainQueue()
        XCTAssertNil(hub.presenter.addFeed, "A sheet opened that nobody chose")

        hub.requestAddFeed(parentPath: "Podcasts")
        XCTAssertNil(hub.presenter.addFeed, "The sheet opened while the Add to Library sheet was still open")
        hub.showRequestedAddFeed(in: model)
        drainMainQueue()
        XCTAssertEqual(hub.presenter.addFeed?.parentPath, "Podcasts")

        hub.presenter.cancelAddFeed()
        hub.showRequestedAddFeed(in: model)
        drainMainQueue()
        XCTAssertNil(hub.presenter.addFeed, "The same choice opened the sheet twice")
    }

    /// Back can change the Library beneath the cover while Add Feed
    /// closes. Only a subscription on the new visit can confirm there.
    func testSubscriptionBelongsToTheVisitBeforeDismissal() async throws {
        let model = library(folders: [])
        let presenter = LibraryFeedsPresenter()
        let screen = SheetConfirmations()
        let heard = AnnouncementCapture(includingResults: true)
        defer { heard.stop() }
        let url = try XCTUnwrap(URL(string: "https://feeds.textmouth.test/podcasts.xml"))
        var feed = Feed(feedURL: url, folderID: UUID(), subscribedDate: Date())
        feed.title = "First subscription"
        presenter.addFeedSubscribed(feed, canConfirm: screen.stillOpen)
        screen.close()
        presenter.addFeedDidClose(in: nil, center: model.feeds)

        feed.title = "Second subscription"
        presenter.addFeedSubscribed(feed, canConfirm: screen.stillOpen)
        presenter.addFeedDidClose(in: nil, center: model.feeds)
        let expected = FeedWording.subscribed(title: feed.title, counts: model.feeds.counts(of: feed.id))
        let delivered = await eventually(timeout: 5) { heard.messages.contains(expected) }
        XCTAssertTrue(delivered)
        XCTAssertEqual(heard.messages, [expected])
    }

    /// A folder the sheet can't put a feed in, a feed's own or one that has gone, gives the top.
    func testAFolderThatCannotHoldAFeedGivesTheTop() {
        let model = library(folders: ["Podcasts"])
        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())

        hub.requestAddFeed(parentPath: "Gone")
        hub.showRequestedAddFeed(in: model)
        drainMainQueue()

        XCTAssertEqual(hub.presenter.addFeed?.parentPath, "")
    }

    // MARK: - What the Commands Say

    /// What a command says goes to VoiceOver through the phone's announcer, queued after VoiceOver's own speech.
    func testACommandsWordsGoThroughThePhonesAnnouncer() {
        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())
        let previous = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = previous }
        let before = VoiceOverAnnouncer.recordedAnnouncements.count

        hub.presenter.announce("Downloading First map.", nil)

        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before + 1)
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.last?.message, "Downloading First map.")
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.last?.priority, .low)
    }

    /// A command for a feed or an item that is gone does nothing and says nothing.
    func testACommandForAFeedThatIsGoneDoesNothing() {
        let model = library(folders: [])
        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())
        let before = VoiceOverAnnouncer.recordedAnnouncements.count

        hub.perform(.checkFeed, feedID: UUID(), in: model)
        hub.perform(.feedInfo, feedID: UUID(), in: model)
        hub.perform(.markPlayed, feedID: UUID(), itemID: "guid:none", in: model)

        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before)
        XCTAssertFalse(hub.isShowingFeedInfo, "the Library would wait for a sheet that never opened")
        XCTAssertNil(hub.presenter.confirmation)
    }

    // MARK: - Every Feed (Phase F4)

    /// Refresh All Feeds Now, which the person asked for, is said through the phone's announcer, after VoiceOver's own
    /// speech: first that it started, then what came, each once. The engine here is the test host's own, which reaches
    /// no network.
    func testARefreshAskedForIsSaidThroughThePhonesAnnouncer() async {
        let model = library(folders: [])
        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())
        let previous = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = previous }
        let before = VoiceOverAnnouncer.recordedAnnouncements.count

        await hub.refreshAll(in: model).value

        let said = Array(VoiceOverAnnouncer.recordedAnnouncements.dropFirst(before))
        XCTAssertEqual(said.count, 2, "\(said.map(\.message))")
        XCTAssertEqual(said.first?.message, FeedSettingsWording.refreshing)
        XCTAssertTrue(said.allSatisfy { $0.priority == .low }, "a refresh's words interrupted VoiceOver")
    }

    // MARK: - Import OPML… and Export OPML… (Phase F4)

    /// On the iPhone, Import OPML… opens no panel: the presenter keeps the request, with the folder to offer first,
    /// for the system's file importer to show, and the file that comes back opens the Import sheet, as the Mac's does.
    func testImportOPMLAsksThroughThePresenterAndReadsTheFileThatComesBack() async throws {
        let model = library(folders: ["Podcasts"])
        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())
        let context = hub.context(in: model)

        hub.presenter.chooseOPMLFile(in: context, parentPath: "Podcasts")

        XCTAssertEqual(hub.presenter.opmlFileRequest?.parentPath, "Podcasts")
        XCTAssertNil(hub.presenter.opmlImport, "the sheet opened before a file was chosen")

        // A list written by the app's own writer, as another reader's export.
        let feedURL = try XCTUnwrap(URL(string: "https://feeds.textmouth.test/atlas.xml"))
        var feed = Feed(feedURL: feedURL, folderID: UUID(), subscribedDate: Date())
        feed.title = "The Tactile Atlas"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("PhoneFeedsHubTests-\(UUID().uuidString).opml")
        let groups = ["Café", "Maps & routes"]
        try FeedOPML.document(listing: [feed], title: "Mine", date: Date(), folders: { _ in groups }).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }

        await hub.presenter.opmlFileChosen(.success(file), in: context, parentPath: "Podcasts")?.value

        XCTAssertEqual(hub.presenter.opmlImport?.subscriptions.map(\.title), ["The Tactile Atlas"])
        XCTAssertEqual(hub.presenter.opmlImport?.subscriptions.first?.folders, groups)
        XCTAssertEqual(hub.presenter.opmlImport?.parentPath, "Podcasts")
        XCTAssertNil(hub.presenter.notice)
    }

    /// On the iPhone, Export OPML… either hands the presenter the subscriptions for the system's file exporter, or,
    /// with none to export, shows the Mac's alert and asks for no exporter: never both, and never neither.
    func testExportOPMLHandsOverTheSubscriptionsOrSaysThereAreNone() throws {
        let model = library(folders: [])
        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())
        let subscribed = model.feeds.feeds.filter(\.isSubscribed).count

        hub.presenter.chooseOPMLDestination(in: hub.context(in: model))

        if subscribed == 0 {
            XCTAssertNil(hub.presenter.opmlExportRequest, "an exporter was asked for with nothing to export")
            XCTAssertEqual(hub.presenter.notice?.title, FeedWording.exportFailedTitle)
        } else {
            let export = try XCTUnwrap(hub.presenter.opmlExportRequest)
            XCTAssertEqual(export.count, subscribed)
            XCTAssertNil(hub.presenter.notice)
            XCTAssertEqual(try FeedOPML.subscriptions(in: OPMLExportDocument(export).data).count, subscribed)
        }
    }

    /// The actual iPhone exporter follows the feed's folder ID after a
    /// rename. Its enclosing folders, without the feed's own folder,
    /// reach the file supplied to Files.
    func testOPMLExporterUsesTheCurrentParentFolders() async throws {
        let model = library(folders: ["Talk"])
        let parent = try XCTUnwrap(model.library.folders.first)
        let group = try model.library.createFolderThrowing(name: "夜", parentPath: parent.fullPath)
        let leaf = try model.library.createFolderThrowing(name: "Weekly", parentPath: group.fullPath)
        let sandbox = try makeSandboxDirectory("PhoneOPMLFolders")
        var environment = FeedEnvironment.app
        environment.records = .folder(sandbox.appendingPathComponent("Records"))
        environment.fetchStateFolder = nil
        environment.downloadsFolder = sandbox.appendingPathComponent("Downloads")
        environment.resumeFolder = sandbox.appendingPathComponent("Resume")
        environment.preferences = makeSandboxedPreferences("PhoneOPMLFolders")
        environment.finishedBooksSource = nil
        environment.worksOnItsOwn = false
        environment.transfers = nil
        let center = makeFeedEngine(on: environment)
        model.feedEngine = center
        await center.start(library: model)?.value
        let address = try XCTUnwrap(URL(string: "https://example.test/weekly"))
        var feed = Feed(feedURL: address, folderID: leaf.id, subscribedDate: Date())
        feed.title = "Weekly"
        center.store.add(FeedRecord(feed: feed))
        try model.library.renameFolderThrowing(id: parent.id, to: "Café")

        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())
        hub.presenter.chooseOPMLDestination(in: hub.context(in: model))
        let export = try XCTUnwrap(hub.presenter.opmlExportRequest)
        let read = try FeedOPML.subscriptions(in: OPMLExportDocument(export).data)
        XCTAssertEqual(read.map(\.folders), [["Café", "夜"]])
        XCTAssertEqual(read.map(\.feedURL), [address])
    }

    /// A file written into the test's own temporary folder, removed when the test ends.
    private func temporaryFile(named name: String, holding contents: Data) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("PhoneFeedsHubTests-\(UUID().uuidString)-\(name)")
        try contents.write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    /// On the iPhone as on the Mac, a file that is no list of subscriptions, an empty one, and one far too large each
    /// open no sheet and say why in the alert, in the Mac's words; the large one, 64 MB long and sparse, is never read
    /// whole. An importer closed with no file chosen says nothing, and one that fails says the system's reason.
    func testFilesThatAreNoListAreRefusedInTheMacsWords() async throws {
        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())
        let context = hub.context(in: library(folders: []))
        let before = VoiceOverAnnouncer.recordedAnnouncements.count

        let notAList = try temporaryFile(named: "feed.xml", holding: Data("<rss version=\"2.0\"><channel/></rss>".utf8))
        await hub.presenter.opmlFileChosen(.success(notAList), in: context, parentPath: "")?.value
        XCTAssertEqual(hub.presenter.notice?.title, FeedWording.importFailedTitle)
        XCTAssertEqual(hub.presenter.notice?.message, OPMLReadError.notOPML.message)

        hub.presenter.notice = nil
        let empty = try temporaryFile(named: "empty.opml", holding: Data())
        await hub.presenter.opmlFileChosen(.success(empty), in: context, parentPath: "")?.value
        XCTAssertEqual(hub.presenter.notice?.message, OPMLReadError.empty.message)

        hub.presenter.notice = nil
        let large = try temporaryFile(named: "large.opml", holding: Data("<opml version=\"2.0\"><body>".utf8))
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: 64 * 1_024 * 1_024)
        try handle.close()
        XCTAssertEqual(FeedOPML.boundedContents(ofFileAt: large)?.count, FeedOPML.maximumBytes + 1, "a large file was read whole")
        await hub.presenter.opmlFileChosen(.success(large), in: context, parentPath: "")?.value
        XCTAssertEqual(
            hub.presenter.notice?.message,
            OPMLReadError.damaged(problem: "the file is larger than TextMouth reads", line: 1).message
        )

        hub.presenter.notice = nil
        XCTAssertNil(hub.presenter.opmlFileChosen(.failure(CocoaError(.userCancelled)), in: context, parentPath: ""))
        XCTAssertNil(hub.presenter.notice, "a cancelled importer was shown as a failure")
        let failure = CocoaError(.fileReadNoPermission)
        XCTAssertNil(hub.presenter.opmlFileChosen(.failure(failure), in: context, parentPath: ""))
        XCTAssertEqual(hub.presenter.notice?.message, failure.localizedDescription)

        XCTAssertNil(hub.presenter.opmlImport, "a refused file opened the Import sheet")
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before, "an alert's words were announced too")
    }

    /// Once the file exporter has saved the subscriptions, VoiceOver hears how many went into which file, in the Mac's
    /// words, through the phone's announcer, after its own speech. An exporter closed with nothing saved says nothing,
    /// and one that fails says why in an alert, which speaks for itself.
    func testWhatAnExportSaysGoesThroughThePhonesAnnouncer() {
        let original = VoiceOverAnnouncer.results
        var finish: (@MainActor (Bool) -> Void)?
        VoiceOverAnnouncer.results = AnnouncementResults(
            reports: { true }, playing: { false },
            wait: { _, done in finish = done; return true },
            settle: { $0() }
        )
        defer { VoiceOverAnnouncer.results = original }
        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())
        let context = hub.context(in: library(folders: []))
        let previous = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = previous }
        let before = VoiceOverAnnouncer.recordedAnnouncements.count
        let export = OPMLExport(data: Data("<opml version=\"2.0\"/>".utf8), count: 2, unsubscribedCount: 1)

        hub.presenter.opmlExportEnded(.failure(CocoaError(.userCancelled)), export, in: context)
        XCTAssertNil(hub.presenter.notice, "a cancelled exporter was shown as a failure")
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before, "a cancelled exporter said something")

        let screen = SheetConfirmations()
        let canConfirm = screen.stillOpen
        let destination = URL(fileURLWithPath: "/Files/My feeds.opml")
        let complete = OPMLExport(data: export.data, count: 2, unsubscribedCount: 0)
        hub.presenter.opmlExportEnded(.success(destination), complete, in: context, canConfirm: canConfirm)
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before + 1)
        screen.close()
        finish?(false)
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before + 1, "A stale export retried")

        // An export with omissions still needs the full report, even
        // if the picker returns after the listener has left Settings.
        hub.presenter.opmlExportEnded(.success(destination), export, in: context, canConfirm: canConfirm)
        let said = Array(VoiceOverAnnouncer.recordedAnnouncements.dropFirst(before + 1))
        XCTAssertEqual(said.count, 1)
        XCTAssertEqual(said.first?.priority, .low, "the export's words interrupted VoiceOver")
        XCTAssertNil(hub.presenter.notice)

        let failure = CocoaError(.fileWriteOutOfSpace)
        hub.presenter.opmlExportEnded(.failure(failure), export, in: context, canConfirm: canConfirm)
        XCTAssertEqual(hub.presenter.notice?.title, FeedWording.exportFailedTitle)
        XCTAssertEqual(hub.presenter.notice?.message, FeedWording.exportFailed(failure.localizedDescription))
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before + 2, "the alert's words were announced too")
        finish?(false)
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before + 3, "the export never retried")
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.last, said.first)
        finish?(true)
        let heard = VoiceOverAnnouncer.recordedAnnouncements.dropFirst(before + 2)
        XCTAssertEqual(heard.map(\.message).joined(separator: " "), FeedWording.exported(
            count: 2, fileName: "My feeds.opml", unsubscribedCount: 1
        ))
        XCTAssertTrue(heard.allSatisfy { $0.priority == .low })
    }

    // MARK: - Move to Library…'s Sheet (Phase F4)

    /// The reader's Move to Library… (FR101) opens the sheet its book's row opens, and the reader alone is told when that
    /// sheet closes, so focus returns to Book Actions. A book that is no longer its feed's download, as from a menu opened
    /// before a rule deleted it, opens no sheet, says why, and leaves the next closing, a row's, to the Library.
    func testTheReadersMoveIsToldOfItsOwnSheetsClosingAlone() async throws {
        let model = library(folders: ["Saved"])
        var environment = FeedEnvironment.app
        environment.records = .folder(try makeSandboxDirectory("ReaderMove"))
        environment.finishedBooksSource = nil
        model.feedEngine = makeFeedEngine(on: environment)
        let feed = Feed(
            feedURL: try XCTUnwrap(URL(string: "https://feeds.textmouth.test/reader.xml")),
            folderID: UUID(), subscribedDate: Date()
        )
        let link = FeedBookLink(feedID: feed.id, itemID: "guid:fares")
        let article = Book(
            title: "Fares", format: .txt, filePath: "/nowhere/Fares.tmb/fares.txt", md5Hash: "fares",
            tmbDirectoryName: "Fares.tmb", feedLink: link
        )
        model.library.books.append(article)
        let item = FeedItem(id: link.itemID, title: article.title, firstSeen: Date(), state: .downloaded(bookID: article.id))
        let store = model.feeds.store
        store.add(FeedRecord(feed: feed, items: [item]))
        await store.flush()

        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())
        // How many closings the reader was told of, and what the Library's screens were told.
        var readerClosings = 0
        var rowClosings: [Bool] = []
        let hearing = [
            hub.readerMoveClosings.sink { readerClosings += 1 },
            hub.moveToLibrarySheetClosings.sink { rowClosings.append($0) },
        ]
        defer { hearing.forEach { $0.cancel() } }
        var said: [String] = []
        hub.presenter.announce = { message, _ in said.append(message) }

        hub.moveFromReader(article, in: model)
        let request = try XCTUnwrap(hub.presenter.moveToLibrary, "no sheet opened")
        XCTAssertEqual(request.books.map(\.id), [article.id])
        XCTAssertEqual(request.hint, FeedWording.moveToLibraryHint(count: 1, noun: .article))
        XCTAssertEqual(readerClosings, 0, "the reader was told before the sheet had closed")
        hub.presenter.moveToLibrary = nil
        hub.moveToLibrarySheetClosed()
        XCTAssertEqual(readerClosings, 1)
        XCTAssertEqual(rowClosings, [], "the Library was told of the reader's sheet")
        XCTAssertEqual(said, [])

        // The item's download is another book by now.
        store.updateItem(link.itemID, of: feed.id) { $0.state = .downloaded(bookID: UUID()) }
        await store.flush()
        hub.moveFromReader(article, in: model)
        XCTAssertFalse(hub.isMovingToLibrary)
        XCTAssertEqual(said, [FeedWording.nothingToMoveToLibrary])
        hub.moveToLibrarySheetClosed()
        XCTAssertEqual(readerClosings, 1, "a row's sheet returned focus to the reader")
        XCTAssertEqual(rowClosings, [false])
    }

    /// The hub tells the Library screens of each closing of Move to Library…'s sheet once, and whether the sheet moved
    /// anything; focus follows the moved row on this word, the sheet's own closing, and never on a delay. What the
    /// move did is said only after that closing, once, through the phone's announcer, so VoiceOver reads the row focus
    /// lands on first. A cancelled sheet is told as one that moved nothing, and says nothing.
    func testAClosingOfMoveToLibrarysSheetIsToldOnceAndItsSentenceSaidAfter() {
        let hub = PhoneFeedsHub(presenter: LibraryFeedsPresenter())
        var closings: [Bool] = []
        let listening = hub.moveToLibrarySheetClosings.sink { closings.append($0) }
        defer { listening.cancel() }
        let previous = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = previous }
        let before = VoiceOverAnnouncer.recordedAnnouncements.count
        let sentence = "Moved “Episode 1” into Keepers. It's a library book now, and its feed lists it In Library."
        XCTAssertFalse(hub.isMovingToLibrary)
        /// The announcements of the move's sentence so far: its own alone, since the app hosting the tests may say other things.
        func saidOfTheMove() -> [VoiceOverAnnouncement] {
            VoiceOverAnnouncer.recordedAnnouncements.dropFirst(before).filter { $0.message == sentence }
        }

        hub.moveToLibrarySheetMoved(saying: sentence)
        XCTAssertEqual(closings, [], "the closing was told before the sheet had closed")
        XCTAssertEqual(saidOfTheMove().count, 0, "the move was said under its sheet")

        hub.moveToLibrarySheetClosed()
        XCTAssertEqual(closings, [true])
        XCTAssertEqual(saidOfTheMove().count, 0, "the move was said with the closing, before focus could move")

        // A cancelled sheet, closed at once after: told as no move, with nothing to say.
        hub.moveToLibrarySheetClosed()
        XCTAssertEqual(closings, [true, false], "a cancelled sheet was told as a move")

        // The sentence waits `afterSheetDelay` on the main queue, where this block, put there after it with a later
        // deadline, runs after it.
        let waited = expectation(description: "the moment after the sheet closed has passed")
        DispatchQueue.main.asyncAfter(deadline: .now() + VoiceOverAnnouncer.afterSheetDelay + 0.5) { waited.fulfill() } // lint-ok: one block, so fulfilled once
        wait(for: [waited], timeout: 10)
        XCTAssertEqual(saidOfTheMove().count, 1, "the move was not said once")
        XCTAssertEqual(saidOfTheMove().first?.priority, .low, "the move's words interrupted VoiceOver")
    }

    /// The document the file exporter writes holds the export's bytes as they are, as an OPML file.
    func testTheExportDocumentHoldsTheExportsBytes() {
        let bytes = Data("<opml version=\"2.0\"/>".utf8)
        let document = OPMLExportDocument(OPMLExport(data: bytes, count: 0, unsubscribedCount: 0))

        XCTAssertEqual(document.data, bytes)
        XCTAssertEqual(OPMLExportDocument.readableContentTypes, [OPMLFileType.written])
    }

    // The stand-in feed server is a debug build's alone.
    #if DEBUG

    // MARK: - The Stand-In Feed Server

    /// The stand-in answers its own host and no other, so it can never answer a real feed.
    func testTheStandInAnswersItsOwnHostOnly() throws {
        let ours = URLRequest(url: try XCTUnwrap(URL(string: PhoneUITestFeedStub.feedAddress)))
        let other = URLRequest(url: try XCTUnwrap(URL(string: "https://example.com/atlas.xml")))

        XCTAssertTrue(PhoneUITestFeedStub.canInit(with: ours))
        XCTAssertFalse(PhoneUITestFeedStub.canInit(with: other))
    }

    /// It is on only in a sandboxed launch that named an episode file.
    func testTheStandInIsOnOnlyWhenAskedFor() {
        let sandbox = PhoneLaunchRequest.sandboxVariable
        let episode = PhoneLaunchRequest.feedEpisodeVariable
        XCTAssertTrue(PhoneUITestFeedStub.isOn([sandbox: "1", episode: "/tone.wav"]))
        XCTAssertFalse(PhoneUITestFeedStub.isOn([sandbox: "1"]), "no episode file named")
        XCTAssertFalse(PhoneUITestFeedStub.isOn([episode: "/tone.wav"]), "no sandbox")
        XCTAssertFalse(PhoneUITestFeedStub.isOn([sandbox: "1", episode: "tone.wav"]), "a relative path")
    }

    /// The feed it serves is one the app's own parser reads, with the two episodes, newest first, each with its audio.
    func testTheStandInsFeedParsesWithTheAppsParser() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PhoneUITestFeedStub.self]
        let session = URLSession(configuration: configuration)
        let url = try XCTUnwrap(URL(string: PhoneUITestFeedStub.feedAddress))

        let (data, response) = try await session.data(from: url)

        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let parsed = try FeedParser.parse(data, baseURL: url)
        XCTAssertEqual(parsed.title, PhoneUITestFeedStub.feedTitle)
        XCTAssertEqual(parsed.items.map(\.title), PhoneUITestFeedStub.episodeTitles)
        XCTAssertTrue(parsed.items.allSatisfy { $0.enclosure?.url.host == PhoneUITestFeedStub.host })
    }

    /// An address the stand-in doesn't know fails, as a missing file does.
    func testTheStandInFailsAnUnknownAddress() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PhoneUITestFeedStub.self]
        let session = URLSession(configuration: configuration)
        let url = try XCTUnwrap(URL(string: "https://\(PhoneUITestFeedStub.host)/nothing.xml"))

        do {
            _ = try await session.data(from: url)
            XCTFail("An unknown address was answered")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .fileDoesNotExist)
        }
    }

    #endif
}
