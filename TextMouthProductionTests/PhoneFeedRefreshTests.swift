import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds
@testable import TextMouthParsers

/// The iPhone's refresh of every feed in the background (FR53, phase F2), as
/// plain logic: what is asked of the system's scheduler and when, and one run
/// of the task with a stand-in for the system's own, to its end or to the
/// moment the system says its time is up. Nothing here reaches the system's
/// scheduler or network. Only the receipt deadline uses a real clock.
@MainActor
final class PhoneFeedRefreshTests: XCTestCase {
    /// Keep each launch's files and preferences in this test's sandbox.
    /// No background work, notification or real network can start here.
    private func isolatedEnvironment(_ label: String) throws -> FeedEnvironment {
        let root = try makeSandboxDirectory(label)
        var result = FeedEnvironment.app
        result.records = .folder(root.appendingPathComponent("Records"))
        result.fetchStateFolder = root.appendingPathComponent("Checks")
        result.downloadsFolder = root.appendingPathComponent("Downloads")
        result.resumeFolder = root.appendingPathComponent("Resume")
        result.preferences = makeSandboxedPreferences(label)
        result.failureCenter = PersistenceFailureCenter()
        result.finishedBooksSource = nil
        result.worksOnItsOwn = false
        result.transfers = nil
        return result
    }

    /// B453. Simulate choosing Never as the engine asks for its storage
    /// survey, after the selection and before the library changes.
    func testNeverStopsAnAlreadyPlannedSweep() async throws {
        let library = LibraryViewModel(initializeServices: false)
        let address = try XCTUnwrap(URL(string: "https://show.example/feed"))
        var feed = Feed(feedURL: address, folderID: UUID(), subscribedDate: now)
        feed.deleteDownloadsDaysAfterPlayedOverride = 0
        var row = SyncTestFixtures.book()
        row.feedLink = FeedBookLink(feedID: feed.id, itemID: "guid:a")
        library.library.books = [row]
        let item = FeedItem(id: "guid:a", title: "A", firstSeen: now, state: .downloaded(bookID: row.id), playedDate: now)
        var environment = try isolatedEnvironment("FeedSweepChoice")
        environment.now = { [now] in now }
        environment.bookStorage = { [weak library, id = feed.id] in
            library?.feedEngine?.setDeleteDownloadsDaysAfterPlayed(-1, of: id)
            return FakeBookCloudStorage(location: .local)
        }
        let center = makeFeedEngine(on: environment)
        library.feedEngine = center
        await center.start(library: library)?.value
        center.store.add(FeedRecord(feed: feed, items: [item]))
        XCTAssertTrue(center.downloadIsDue(ofBook: row.id))
        let sweep = await center.sweepPlayedDownloads()
        XCTAssertFalse(center.downloadIsDue(ofBook: row.id))
        XCTAssertEqual(center.store.record(of: feed.id)?.feed.deleteDownloadsDaysAfterPlayedOverride, -1)
        XCTAssertTrue(sweep.deletedBookIDs.isEmpty)
        XCTAssertEqual(center.store.record(of: feed.id)?.item(item.id)?.state, item.state)
        XCTAssertNotNil(library.bookByID(row.id))
    }

    /// B430. After a change of guid and a restart, the next refresh must
    /// still find a download by the current guid when its address changes.
    func testRenumberedDownloadSurvivesAddressReuseOutsideTheNewestEntry() throws {
        let url = try XCTUnwrap(URL(string: "https://show.example/feed.xml"))
        var record = FeedRecord(feed: Feed(feedURL: url, folderID: UUID(), subscribedDate: now))
        var texts = FeedTextCache()

        /// Read the episodes in the given order, keeping the newest and any downloads.
        func refresh(_ episodes: [(String, String)]) throws -> [FeedItem.ID] {
            let entries = episodes.map { guid, file in
                """
                <entry><id>\(guid)</id><title>\(guid)</title>
                <link rel="enclosure" type="audio/mpeg" href="https://show.example/\(file).mp3"/></entry>
                """
            }.joined()
            let body = "<feed xmlns=\"http://www.w3.org/2005/Atom\"><title>Show</title>\(entries)</feed>"
            let parsed = try FeedParser.parse(Data(body.utf8), baseURL: url)
            return FeedReconciler.merge(parsed, into: &record, keepEntries: 1, now: now, texts: &texts).newItemIDs
        }

        XCTAssertEqual(try refresh([("original", "x")]), [])
        let index = try XCTUnwrap(record.index(of: "guid:original"))
        let bookID = UUID()
        record.items[index].state = .downloaded(bookID: bookID)
        XCTAssertEqual(try refresh([("a", "x")]), [])
        let saved = try FeedRecordCoding.encoder().encode(record)
        record = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: saved)

        XCTAssertEqual(try refresh([("b", "x"), ("a", "y")]), ["guid:b"])
        XCTAssertEqual(record.listedItems.map(\.id), ["guid:b", "guid:original"])
        XCTAssertEqual(record.item(downloadedAs: bookID)?.guid, "a")
        XCTAssertEqual(record.item(downloadedAs: bookID)?.enclosure?.url.lastPathComponent, "y.mp3")
        XCTAssertEqual(record.item("guid:b")?.state, .notDownloaded)
    }

    /// B422. Save the two files independently, lose a write or relaunch.
    /// Model each changed edition by its unique title. No-op refreshes
    /// must keep the existing edition eligible for conditional requests.
    func testOnlyTheEditionOnDiskCanUseTheCachedValidators() throws {
        let url = try XCTUnwrap(URL(string: "https://show.example/feed.xml"))
        var random = SyncSeededGenerator(seed: 422)
        var record = FeedRecord(feed: Feed(feedURL: url, folderID: UUID(), subscribedDate: now))
        var texts = FeedTextCache()
        var savedRecord = record
        var savedCache = FeedFetchState()
        var cachedTitle: String?
        for step in 1...64 {
            let title = step == 1 || Bool.random(using: &random) ? "Edition \(step)" : record.feed.title
            let data = Data("""
                <rss version="2.0"><channel><title>\(title)</title>
                <item><guid>a</guid><title>First</title></item></channel></rss>
                """.utf8)
            let parsed = try FeedParser.parse(data, baseURL: url)
            FeedReconciler.merge(parsed, into: &record, keepEntries: -1, now: now, texts: &texts)
            var cache = FeedFetchState()
            cache.noteBodyMerged(FeedFetchedBody(data: data, finalURL: url, etag: "v\(step)"), keptEntries: -1, into: record)

            // Either file can reach disk first. A restart loses the rest.
            if step == 1 || Bool.random(using: &random) {
                savedRecord = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: FeedRecordCoding.encoder().encode(record))
            }
            if step == 1 || Bool.random(using: &random) {
                savedCache = try FeedRecordCoding.decoder().decode(FeedFetchState.self, from: FeedRecordCoding.encoder().encode(cache))
                cachedTitle = title
            }
            XCTAssertEqual(savedCache.lastBodyIsMerged(into: savedRecord), savedRecord.feed.title == cachedTitle, "step \(step)")
            if Bool.random(using: &random) { record = savedRecord }
        }
    }

    /// B431. An ID is just a name in both Atom formats. RSS retains
    /// its own permalink default and its explicit opt-out.
    func testOnlyAnRSSGuidDefaultsToAPermalink() throws {
        let url = try XCTUnwrap(URL(string: "https://show.example/feed.xml"))
        let identifier = "https://id.example/7"
        for namespace in [FeedNamespace.atom, FeedNamespace.atom03] {
            let xml = """
                <feed xmlns="\(namespace)"><title>Routes</title><entry>
                <id>\(identifier)</id><title>Arrivals</title><content>Platform seven.</content></entry></feed>
                """
            let feed = try FeedParser.parse(Data(xml.utf8), baseURL: url)
            let item = try XCTUnwrap(feed.items.first)
            XCTAssertEqual(item.identity, "guid:" + identifier)
            XCTAssertNil(item.link)
            XCTAssertEqual(item.content?.text, "Platform seven.")
        }
        let rss = """
            <rss version="2.0"><channel><title>Routes</title>
            <item><guid>\(identifier)</guid><title>Arrivals</title></item>
            <item><guid isPermaLink="false">https://id.example/8</guid><title>Departures</title></item>
            </channel></rss>
            """
        let parsed = try FeedParser.parse(Data(rss.utf8), baseURL: url)
        XCTAssertEqual(parsed.items.count, 2)
        XCTAssertEqual(parsed.items.first?.link?.absoluteString, identifier)
        XCTAssertNil(parsed.items.last?.link)
    }

    /// B432. The strict and repaired readers must resolve the same
    /// absolute and relative bases and pop them before the next sibling.
    func testAtomLinksInheritOnlyTheBasesOfTheirOpenElements() throws {
        let url = try XCTUnwrap(URL(string: "https://fetch.example/feeds/daily.xml"))
        for repaired in [false, true] {
            let xml = """
                <feed xmlns="http://www.w3.org/2005/Atom" xml:base="https://show.example/week/">
                <title>\(repaired ? "Routes & Times" : "Routes")</title><link href="index"/>
                <entry xml:base="../day/"><id>urn:day</id><title>Daily</title>
                <link xml:base="notes/" rel="alternate" href="today"/>
                <link rel="enclosure" href="show.mp3" type="audio/mpeg"/></entry>
                <entry base="https://ignored.example/"><id>urn:week</id><title>Weekly</title>
                <link href="today"/><link xml:base="https://files.example/" rel="enclosure" href="week.mp3"/></entry>
                <entry xml:base="file:///not-a-feed/"><id>urn:file</id><title>Other</title>
                <link href="not-a-page"/><link rel="enclosure" href="not-a-file.mp3"/></entry>
                <entry><id>urn:direct</id><link href="https://other.example/page"/></entry></feed>
                """
            let parsed = try FeedParser.parse(Data(xml.utf8), baseURL: url)
            XCTAssertEqual(parsed.repair != nil, repaired)
            XCTAssertEqual(parsed.siteLink?.absoluteString, "https://show.example/week/index")
            let day = try XCTUnwrap(parsed.items.first { $0.guid == "urn:day" })
            XCTAssertEqual(day.link?.absoluteString, "https://show.example/day/notes/today")
            XCTAssertEqual(day.enclosure?.url.absoluteString, "https://show.example/day/show.mp3")
            let week = try XCTUnwrap(parsed.items.first { $0.guid == "urn:week" })
            XCTAssertEqual(week.link?.absoluteString, "https://show.example/week/today")
            XCTAssertEqual(week.enclosure?.url.absoluteString, "https://files.example/week.mp3")
            let file = try XCTUnwrap(parsed.items.first { $0.guid == "urn:file" })
            XCTAssertNil(file.link)
            XCTAssertNil(file.enclosure)
            XCTAssertEqual(parsed.items.last?.link?.absoluteString, "https://other.example/page")
        }
    }

    /// B421. Keep a single file per feed ID, as on disk. A request can
    /// use its details only at the address that wrote them, even when
    /// just the subscription query changed or the latest write was lost.
    func testSavedFailuresAndValidatorsFollowOnlyTheirOwnAddress() throws {
        let addresses = try ["one", "two", "three"].map { name in
            try XCTUnwrap(URL(string: "https://show.example/feed?edition=\(name)"))
        }
        var saved = try FeedRecordCoding.decoder().decode(FeedFetchState.self, from: Data(#"{"isGone":true,"etag":"legacy"}"#.utf8))
        var savedAddress: URL?
        var savedGone = false
        var savedTag: String?
        var random = SyncSeededGenerator(seed: 421)
        for step in 1...48 {
            let address = try XCTUnwrap(addresses.randomElement(using: &random))
            var state = saved.forAddress(address)
            XCTAssertEqual(state.isGone, savedAddress == address && savedGone, "step \(step)")
            XCTAssertEqual(state.etag, savedAddress == address ? savedTag : nil, "step \(step)")
            if Bool.random(using: &random) {
                state.isGone = Bool.random(using: &random)
                state.etag = "v\(step)"
                let data = try FeedRecordCoding.encoder().encode(state)
                XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("edition="))
                saved = try FeedRecordCoding.decoder().decode(FeedFetchState.self, from: data)
                savedAddress = address
                savedGone = state.isGone
                savedTag = state.etag
            }
        }
    }

    /// The day of the last check is still said when the details come from a
    /// version that noted no address, and after a move. Nothing else would
    /// bring it back for an unsubscribed feed, which is never checked. A
    /// failure stays with its address, so the day is that of the last success.
    func testTheDayOfTheLastCheckOutlastsItsAddress() throws {
        let saved = #"""
            {"lastCheck":"2026-10-09T15:05:00Z","lastSuccess":"2026-10-08T15:05:00Z",
            "lastError":{"message":"The server didn't answer.","date":"2026-10-09T15:05:00Z"}}
            """#
        var state = try FeedRecordCoding.decoder().decode(FeedFetchState.self, from: Data(saved.utf8))
        var checked = FeedFetchState()
        checked.lastCheck = try XCTUnwrap(state.lastSuccess)
        for path in ["feed", "moved"] {
            state = state.forAddress(try XCTUnwrap(URL(string: "https://show.example/\(path)")))
            for subscribed in [true, false] {
                XCTAssertEqual(
                    FeedWording.check(state, isRefreshing: false, isSubscribed: subscribed, now: now),
                    FeedWording.check(checked, isRefreshing: false, isSubscribed: subscribed, now: now), path
                )
            }
        }
    }

    /// The next download can use separate names after a feed refresh,
    /// even when the app quit in between. A byline that the listener
    /// chose must stay one name even when it happens to look identical.
    func testRefreshKeepsTheNamesForTheNextDownload() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/news"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var record = FeedRecord(feed: Feed(feedURL: url, folderID: UUID(), subscribedDate: now))
        var texts = FeedTextCache()

        /// Refresh the same episode from a feed that may change its credits.
        func refresh(_ publishers: String, _ writers: String) throws -> FeedItem {
            let document = """
            <feed xmlns="http://www.w3.org/2005/Atom"><title>Tram Reports</title>
            \(publishers)<entry><id>7</id><title>On board</title>\(writers)</entry></feed>
            """
            let parsed = try FeedParser.parse(Data(document.utf8), baseURL: url)
            FeedReconciler.merge(parsed, into: &record, keepEntries: 1, now: now, texts: &texts)
            let saved = try FeedRecordCoding.encoder().encode(record)
            record = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: saved)
            return try XCTUnwrap(record.items.first)
        }

        let pair = "<author><name>Unknown</name></author><author><name>Diaz, P.</name></author><author><name>R. Park</name></author>"
        let one = "<author><name>T. Addo</name></author>"
        let first = try refresh(pair, one)
        XCTAssertNil(first.authors)
        XCTAssertEqual(FeedEpisodeImporter.bookAuthor(for: first, of: record.feed), "T. Addo")

        // Removing the item's own name falls back to the publishers,
        // whose names remain when the feed omits them on a later refresh.
        let inherited = try refresh("", "")
        let byline = FeedEpisodeImporter.bookAuthor(for: inherited, of: record.feed)
        XCTAssertEqual(byline, "Diaz, P., R. Park")
        let old = Book(title: "On board", author: byline, format: .audio, filePath: "/episode.mp3", md5Hash: "")
        var returning = old
        FeedEpisodeImporter.adoptAuthors(of: inherited, from: record.feed, into: &returning)
        XCTAssertEqual(returning.authorNames, ["Diaz, P.", "R. Park"])

        let listed = try refresh(one, pair)
        XCTAssertNil(record.feed.authors)
        XCTAssertEqual(listed.authors, returning.authorNames)
        var typed = old
        typed.markEditedByHand([.author])
        FeedEpisodeImporter.adoptAuthors(of: listed, from: record.feed, into: &typed)
        XCTAssertEqual(typed.authorNames, [byline])

        // A new single writer replaces every name from the previous issue.
        let revised = try refresh("", one)
        XCTAssertNil(revised.authors)
        XCTAssertEqual(revised.author, "T. Addo")
    }

    /// A cloud exchange that outlasts the budget leaves the feed alone.
    /// No real network or background scheduler is involved.
    @MainActor
    func testSlowReceiptsDeferTheCheck() async {
        let slow = await PhoneFeedRefresh.receiptsReady(within: .milliseconds(10)) {
            try? await Task.sleep(for: .seconds(10))
        }
        XCTAssertFalse(slow)
        let ready = await PhoneFeedRefresh.receiptsReady {}
        XCTAssertTrue(ready)
    }

    /// With TextMouth on the screen a sync that is still going when the wait
    /// ends doesn't cost the listener the check, which may be the only one
    /// until the next launch. In the background the check is put off, and is
    /// made there too when the receipts are in.
    func testACheckOnTheScreenIsMadeWithoutLateReceipts() async {
        let late: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(10)) }
        let onScreen = await PhoneFeedRefresh.mayCheck(within: .milliseconds(10), inBackground: { false }, exchange: late)
        XCTAssertTrue(onScreen, "a launch whose sync is slow checks no feed")
        let away = await PhoneFeedRefresh.mayCheck(within: .milliseconds(10), inBackground: { true }, exchange: late)
        XCTAssertFalse(away, "the check began with little of the background's time left")
        let inTime = await PhoneFeedRefresh.mayCheck(inBackground: { true }, exchange: {})
        XCTAssertTrue(inTime)
    }

    /// A listener's check can be joined by a scheduled one. A second
    /// automatic caller must not announce the first caller's report again.
    func testOnlyNewAutomaticReportsAreTakenOnce() throws {
        var handled = Set<PhoneFeedAnnouncements.ItemKey>()
        var report = FeedRefreshReport(feedID: UUID(), feedTitle: "Index", origin: .listener, outcome: .updated(newItemIDs: ["a"]))
        var summary = FeedRefreshSummary(origin: .scheduled, reports: [report])
        XCTAssertNil(PhoneFeedAnnouncements.take(summary, handled: &handled))
        report.origin = .launch
        report.outcome = .updated(newItemIDs: ["a", "a", "b"])
        summary = FeedRefreshSummary(origin: .listener, reports: [report])
        XCTAssertNil(PhoneFeedAnnouncements.take(summary, handled: &handled))
        summary.origin = .launch
        let first = try XCTUnwrap(PhoneFeedAnnouncements.take(summary, handled: &handled))
        XCTAssertEqual(first.newItemCount, 2)
        XCTAssertNil(PhoneFeedAnnouncements.take(summary, handled: &handled))
    }

    /// Single items open by identity. Several items name one feed, and
    /// several feeds use one mixed summary in the active language.
    func testNotificationGroupsAndRoutesWithoutAWindow() throws {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 100)
        let one = FeedArrival(feedID: id, feedTitle: "Atlas", count: 1, noun: .episode, latestTitle: "Maps", latestID: "private")
        let other = FeedArrival(feedID: UUID(), feedTitle: "Notes", count: 3, noun: .article, latestTitle: "Trams")
        let single = try XCTUnwrap(PhoneFeedAnnouncements.notification(for: [one], at: date))
        XCTAssertEqual(single.title, "Atlas")
        XCTAssertEqual(single.body, "New episode: “Maps”")
        XCTAssertFalse(single.destination.values.contains("private"))
        let target = try XCTUnwrap(PhoneFeedAnnouncements.Destination(info: single.destination))
        let feed = Feed(id: id, feedURL: try XCTUnwrap(URL(string: "https://example.org")), folderID: UUID(), subscribedDate: date)
        var item = FeedItem(id: "private", title: "Maps", firstSeen: date)
        XCTAssertEqual(target.item(in: FeedRecord(feed: feed, items: [item])), item.id)
        item.deletedDate = date
        XCTAssertNil(target.item(in: FeedRecord(feed: feed, items: [item])))
        let multi = try XCTUnwrap(PhoneFeedAnnouncements.notification(for: [one, other], at: date))
        XCTAssertEqual(multi.title, "New Items")
        XCTAssertEqual(multi.body, "Atlas: 1 new episode. Notes: 3 new articles.")
        XCTAssertEqual(multi.destination, ["feed": id.uuidString])
        let two = FeedArrival(feedID: id, feedTitle: "Atlas", count: 2, noun: .episode, latestTitle: "Maps", latestID: "private")
        XCTAssertEqual(PhoneFeedAnnouncements.notification(for: [two], at: date)?.destination, ["feed": id.uuidString])
        XCTAssertNil(PhoneFeedAnnouncements.notification(for: [], at: date))
        let spanish = InterfaceLanguage.$scopedLanguage.withValue("es") {
            PhoneFeedAnnouncements.notification(for: [two, other], at: date)
        }
        XCTAssertNotEqual(spanish?.title, multi.title)
        XCTAssertTrue(spanish?.body.contains("episodios") == true)
    }

    /// What a test's closures did, in order, kept on the main actor where they run.
    @MainActor
    private final class Steps {
        var list: [String] = []
    }

    /// A stand-in for the system's scheduler, which notes what it is asked.
    @MainActor
    private final class FakeScheduler {
        /// The requests submitted, in order.
        var submitted: [PhoneFeedRefreshRequest] = []
        /// The identifiers whose requests were withdrawn, in order.
        var cancelled: [String] = []
        /// Whether a request is refused, as with Background App Refresh off.
        var refuses = false

        /// The scheduler the schedule is given.
        var scheduler: PhoneFeedRefreshScheduler {
            PhoneFeedRefreshScheduler(
                submit: { [self] request in
                    if refuses { throw CocoaError(.featureUnsupported) }
                    submitted.append(request)
                },
                cancel: { [self] identifier in cancelled.append(identifier) }
            )
        }
    }

    /// A stand-in for the system's task: it notes each end told, and keeps
    /// the expiration handler for the test to call, as the system would.
    private final class FakeTask: PhoneFeedRefreshTaskHandle {
        /// What the task was told, under a lock, as the system's own is reached from two threads.
        private struct State {
            var ends: [Bool] = []
            var expire: (@Sendable () -> Void)?
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        /// Each end told, in order: true for a refresh that ran to its end.
        var ends: [Bool] { state.withLock { $0.ends } }

        func complete(success: Bool) {
            state.withLock { $0.ends.append(success) }
        }

        func onExpiration(_ handler: @escaping @Sendable () -> Void) {
            state.withLock { $0.expire = handler }
        }

        /// Says the time is up, as the system does, on the caller's thread.
        func expire() {
            state.withLock { $0.expire }?()
        }
    }

    /// A wait that lasts until the test opens it.
    private final class Gate: Sendable {
        private let stream: AsyncStream<Void>
        private let continuation: AsyncStream<Void>.Continuation

        init() { (stream, continuation) = AsyncStream<Void>.makeStream() }

        /// Returns once `open()` has been called.
        func wait() async { for await _ in stream {} }

        /// Lets every `wait()` return.
        func open() { continuation.finish() }
    }

    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    // MARK: - The Decision

    /// The Mac's interval is the request's earliest start, under the one
    /// identifier the Info.plist permits.
    func testTheIntervalIsTheEarliestStart() {
        let request = PhoneFeedRefresh.request(interval: 2 * 3_600, subscribedFeeds: 3, now: now)
        XCTAssertEqual(
            request,
            PhoneFeedRefreshRequest(identifier: "com.textmouth.TextMouth.iOS.feeds.refresh", earliestBegin: now.addingTimeInterval(7_200))
        )
    }

    /// "Only at launch and when I ask" (no interval) asks for no task, and
    /// neither does a library known to hold no subscribed feed; feeds not
    /// read yet, as at launch, ask all the same.
    func testNoIntervalOrNoFeedAsksForNothing() {
        XCTAssertNil(PhoneFeedRefresh.request(interval: nil, subscribedFeeds: 3, now: now))
        XCTAssertNil(PhoneFeedRefresh.request(interval: 0, subscribedFeeds: 3, now: now))
        XCTAssertNil(PhoneFeedRefresh.request(interval: 3_600, subscribedFeeds: 0, now: now))
        XCTAssertNotNil(PhoneFeedRefresh.request(interval: 3_600, subscribedFeeds: nil, now: now), "feeds not read yet withdrew the request")
    }

    /// A request to make is submitted; none to make withdraws the one
    /// waiting, so turning the interval off stops the system's refreshes.
    func testSchedulingSubmitsOrWithdraws() {
        let scheduler = FakeScheduler()

        let made = PhoneFeedRefresh.schedule(with: scheduler.scheduler, interval: 3_600, subscribedFeeds: nil, now: now)
        XCTAssertEqual(made?.earliestBegin, now.addingTimeInterval(3_600))
        XCTAssertEqual(scheduler.submitted, [made].compactMap { $0 })
        XCTAssertEqual(scheduler.cancelled, [])

        XCTAssertNil(PhoneFeedRefresh.schedule(with: scheduler.scheduler, interval: nil, subscribedFeeds: 2, now: now))
        XCTAssertEqual(scheduler.submitted.count, 1)
        XCTAssertEqual(scheduler.cancelled, [PhoneFeedRefresh.taskIdentifier])
    }

    /// A request the system refuses, as with Background App Refresh off or in
    /// the simulator, is no failure of the app's: nothing is thrown, and
    /// nothing is withdrawn.
    func testARefusedRequestChangesNothing() {
        let scheduler = FakeScheduler()
        scheduler.refuses = true
        XCTAssertNil(PhoneFeedRefresh.schedule(with: scheduler.scheduler, interval: 3_600, subscribedFeeds: 1, now: now))
        XCTAssertEqual(scheduler.submitted, [])
        XCTAssertEqual(scheduler.cancelled, [])
    }

    // MARK: - The Note in Settings

    /// The Feeds section says why no refresh comes in the background only
    /// when the person can change it, and names what to change: Low Power
    /// Mode while it is on, since it turns Background App Refresh off for
    /// every app and TextMouth's own switch may well be on; Background App
    /// Refresh otherwise. A restriction, such as parental controls, says
    /// nothing, by Apple's rule.
    func testTheNoteNamesWhatTheListenerCanTurnBackOn() {
        XCTAssertNil(PhoneFeedRefresh.refusalNote(.available, isLowPowerMode: false))
        XCTAssertNil(PhoneFeedRefresh.refusalNote(.available, isLowPowerMode: true))
        XCTAssertNil(PhoneFeedRefresh.refusalNote(.restricted, isLowPowerMode: false), "a restriction the person can't lift was warned of")
        XCTAssertNil(PhoneFeedRefresh.refusalNote(.restricted, isLowPowerMode: true), "a restriction the person can't lift was warned of")
        XCTAssertEqual(
            PhoneFeedRefresh.refusalNote(.denied, isLowPowerMode: false),
            "Background App Refresh is off for TextMouth in the iPhone's Settings, so feeds refresh only while TextMouth is open."
        )
        XCTAssertEqual(
            PhoneFeedRefresh.refusalNote(.denied, isLowPowerMode: true),
            "Low Power Mode is on, so feeds refresh only while TextMouth is open.",
            "Low Power Mode turned Background App Refresh off, and the note sent the person to TextMouth's own switch"
        )
    }

    // MARK: - The Moments

    /// The schedule is made as the app launches and each time it goes to the
    /// background, and at no other moment of the life cycle.
    func testTheScheduleIsMadeAtLaunchAndAtEachMoveToTheBackground() {
        let lifeCycle = PhoneLifeCycle()
        let made = Steps()
        PhoneFeedRefresh.install(on: lifeCycle) { made.list.append("schedule") }
        XCTAssertEqual(made.list.count, 1, "the run's start")

        lifeCycle.sceneDidBecomeActive()
        lifeCycle.sceneWillEnterForeground()
        XCTAssertEqual(made.list.count, 1, "coming to the screen asked again")

        lifeCycle.sceneDidEnterBackground()
        lifeCycle.sceneDidEnterBackground()
        XCTAssertEqual(made.list.count, 3)
    }

    // MARK: - One Run

    /// A run asks for the run after it before anything else, refreshes, and
    /// tells the system once that it succeeded.
    func testARunReschedulesRefreshesAndCompletes() async {
        let task = FakeTask()
        let steps = Steps()
        let work = PhoneFeedRefresh.run(
            task,
            reschedule: { steps.list.append("reschedule") },
            refresh: { steps.list.append("refresh") },
            cutShort: { steps.list.append("cut short") }
        )
        XCTAssertEqual(steps.list, ["reschedule"], "the next run was not asked for before the refresh began")
        await work.value
        XCTAssertEqual(steps.list, ["reschedule", "refresh"])
        XCTAssertEqual(task.ends, [true])

        // The system's expiry after the end tells nothing more.
        task.expire()
        await Task.yield()
        XCTAssertEqual(task.ends, [true])
    }

    /// When the system says the time is up, the task is completed at once,
    /// as not having succeeded, the refresh is cut short, and the refresh's
    /// own end, which follows, tells the system nothing more.
    func testExpiryCompletesAtOnceAndCutsTheRefreshShort() async {
        let task = FakeTask()
        let gate = Gate()
        let cut = expectation(description: "the refresh is cut short")
        // A second cut is a fault the ends below show; it must not abort the test host.
        cut.assertForOverFulfill = false
        let work = PhoneFeedRefresh.run(
            task,
            reschedule: {},
            refresh: { await gate.wait() }, // lint-ok: the test opens the gate before it awaits the refresh's end
            cutShort: {
                cut.fulfill()
                // Cut short, the engine's refresh returns.
                gate.open()
            }
        )
        XCTAssertEqual(task.ends, [])

        task.expire()
        XCTAssertEqual(task.ends, [false], "the end was not told on the system's own thread, at once")
        await fulfillment(of: [cut], timeout: 5)
        // Opened here too, so a refresh the expiry never cut short still ends and the test can't hang.
        gate.open()
        await work.value
        XCTAssertEqual(task.ends, [false], "the refresh's own end was told after the expiry's")
    }

    /// The end is told once, whichever thread reaches it first.
    func testTheEndIsToldOnce() {
        let task = FakeTask()
        let end = PhoneFeedRefreshEnd(task)
        end.complete(success: false)
        end.complete(success: true)
        XCTAssertEqual(task.ends, [false])
    }
}
