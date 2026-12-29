import XCTest
@testable import TextMouth

/// The feed engine and library take subscriptions, settings, places and
/// deletions through their own commands. A change that did not land must
/// wait for another sync. Uses a stub network and sandboxed folders.
@MainActor
final class SyncFeedHostTests: XCTestCase {
    /// The opener itself sees the place, and the package repeats it after
    /// the write queue drains. The sync did not start the download.
    func testWaitingEpisodeOpensAtItsPlaceOnTheFirstDownload() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodeDownload")
        let (show, _) = try await feedWithDownloads(episodes: 1, downloading: 0, in: world)
        let episode = SyncEpisode(feedID: show.id, itemID: "guid:ep-1")
        let mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 2, label: "Note")
        let changes = [
            SyncTestFixtures.entry(.feedItem(episode, .position), SyncValueCoding.json(ReadingPosition(characterOffset: 3)), wall: 3),
            SyncTestFixtures.entry(.feedBookmark(episode, id: mark.id), SyncValueCoding.json(SyncBookmarkValue(mark)), wall: 3)
        ]
        let model = world.library
        let result = SyncMerge.apply(SyncTestFixtures.registers(changes), to: model.library, feeds: model.syncFeeds, voices: nil)
        let applied = await model.applySync(result)
        XCTAssertTrue(applied.isSuperset(of: changes.map(\.key)))
        XCTAssertTrue(model.library.books.isEmpty)
        XCTAssertFalse(world.center.downloads.isDownloading("guid:ep-1", of: show.id))
        var opened: Book?
        model.readerOpener = { [weak model] in opened = model?.bookByID($0) }
        world.center.open("guid:ep-1", of: show.id)
        let book = try await downloadedBook(world, feed: show, item: "guid:ep-1")
        await waitFor("the opener received the download") { opened != nil }
        XCTAssertEqual(opened?.readingPosition?.characterOffset, 3)
        XCTAssertEqual(opened?.bookmarks.map(\.id), [mark.id])
        _ = await model.syncSaveRows()
        let saved = try StoredBookRecord.read(from: book.tmbDirectory).info
        XCTAssertEqual(saved.state.readingPosition?.characterOffset, 3)
        XCTAssertEqual(saved.bookmarks.map(\.id), [mark.id])
    }

    /// Shrinking newest-N removes the file alone. A later remote checkpoint
    /// updates the kept package, and downloading it again keeps the bookmark.
    func testNewestRuleKeepsSyncedPlacesWithoutReportingARemoval() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodeWindow")
        FeedSettings.newestCountPreference.write(2, to: world.preferences)
        let (feed, _) = try await feedWithDownloads(episodes: 2, downloading: 0, in: world)
        _ = await world.center.applyItemPolicy(to: [feed.id])
        _ = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        let id = "guid:ep-2"
        let older = try await downloadedBook(world, feed: feed, item: id)
        let model = world.library
        let mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 1)
        model.updateBook(id: older.id) { row in
            row.lastOpened = world.clock.value
            row.readingPosition = ReadingPosition(characterOffset: 2)
            row.bookmarks = [mark]
        }
        /// The same projection the recorder gets on each side of the rule.
        func snapshot() -> SyncProjection {
            SyncProjection.of(model.library, contents: [:], feeds: model.syncFeeds, feedRecords: model.syncFeedRecords)
        }
        let before = snapshot()
        let episode = SyncEpisode(feedID: feed.id, itemID: id)
        XCTAssertEqual(before.values.keys.filter { $0.episode == episode }.count, 2)
        FeedSettings.newestCountPreference.write(1, to: world.preferences)
        let pass = await world.center.applyItemPolicy(to: [feed.id])
        XCTAssertEqual(pass.keptPackageBookIDs, [older.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: older.filePath))
        XCTAssertTrue(SyncMerge.changes(from: before, to: snapshot(), atLaunch: false).isEmpty)

        let next = SyncTestFixtures.entry(.feedItem(episode, .position), SyncValueCoding.json(ReadingPosition(characterOffset: 4)), wall: 5)
        let change = SyncMerge.apply(SyncTestFixtures.registers([next]), to: model.library, feeds: model.syncFeeds, voices: nil)
        let applied = await model.applySync(change)
        XCTAssertTrue(applied.contains(next.key))
        XCTAssertEqual(model.library.feedShelf.rows.first { $0.id == older.id }?.readingPosition?.characterOffset, 4)
        world.center.download(id, of: feed.id)
        let again = try await downloadedBook(world, feed: feed, item: id)
        XCTAssertEqual(again.id, older.id)
        XCTAssertEqual(again.readingPosition?.characterOffset, 4)
        XCTAssertEqual(again.bookmarks.map(\.id), [mark.id])
    }

    /// A refresh can finish after Mark Unplayed but before the recorder's
    /// delay ends. Keep evidence of the choice until a record sees it.
    func testRefreshKeepsMarkUnplayedUntilTheRecorderSeesIt() async throws {
        let world = try FeedTestWorld(self, label: "SyncUnplayedAndTrimmed")
        FeedSettings.itemsPreference.write(.onlyNewestListed, to: world.preferences)
        FeedSettings.newestCountPreference.write(2, to: world.preferences)
        let first = [FeedXML.Item(guid: "current", title: "Current", published: world.day(-1)),
                     FeedXML.Item(guid: "heard", title: "Heard", published: world.day(-2))]
        let later = [FeedXML.Item(guid: "new", title: "New", published: world.day(0))] + first
        world.server.serve("/list.xml", .feed(FeedXML.rss(items: first)), .feed(FeedXML.rss(items: later)),
                           .feed(FeedXML.rss(title: "Updated", items: later)))
        let show = try await world.subscribe("/list.xml")
        let model = world.library
        let item = "guid:heard"
        world.center.store.updateItem(item, of: show.id) { $0.playedDate = world.clock.value }
        let earlier = model.syncFeedRecords
        let baseline = SyncProjection.of(model.library, contents: [:], feeds: model.syncFeeds, feedRecords: earlier)
        let key = SyncKey.feedItem(SyncEpisode(feedID: show.id, itemID: item), .played)
        XCTAssertNotNil(baseline.values[key])

        let wasOn = SyncActivity.isOn
        defer { SyncActivity.set(wasOn) }
        SyncActivity.set(true)
        world.center.markUnplayed(item, of: show.id)
        model.syncDidRecordFeeds(earlier)
        _ = await world.center.refresh(show.id)
        let recorded = model.syncFeedRecords
        let now = SyncProjection.of(model.library, contents: [:], feeds: model.syncFeeds, feedRecords: recorded)
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: now, atLaunch: false)[key], .null)
        XCTAssertEqual(world.center.listedItems(of: show.id).map(\.id), ["guid:new", "guid:current"])

        model.syncDidRecordFeeds(recorded)
        _ = await world.center.refresh(show.id)
        XCTAssertNil(model.syncFeedRecords[show.id]?.item(item))
    }

    /// A listing that arrives after its dates cannot announce or download
    /// an already deleted item. Later refreshes leave a local unplay alone.
    func testFirstRefreshHonoursWaitingDatesOnlyForNewlyListedItems() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodeListing")
        await world.start()
        let show = try feed(in: world, address: world.server.url("/show.xml").absoluteString)
        world.center.store.add(FeedRecord(feed: show))
        let items = ["heard", "deleted"].map { FeedXML.Item(guid: $0, title: $0, published: world.clock.value) }
        world.server.serve("/show.xml", .feed(FeedXML.rss(items: items)))
        let heard = SyncEpisode(feedID: show.id, itemID: "guid:heard")
        let deleted = SyncEpisode(feedID: show.id, itemID: "guid:deleted")
        let date = SyncValueCoding.json(date: world.clock.value)
        let winners = SyncTestFixtures.registers([
            SyncTestFixtures.entry(.feedItem(heard, .played), date, wall: 1),
            SyncTestFixtures.entry(.feedItem(heard, .position), SyncValueCoding.json(ReadingPosition(characterOffset: 200)), wall: 1),
            SyncTestFixtures.entry(.feedItem(deleted, .deleted), date, wall: 1)
        ])
        world.library.setWaitingEpisodes(SyncMerge.waitingEpisodes(in: winners))
        let first = await world.center.refresh(show.id)
        XCTAssertEqual(first?.newItemIDs, [])
        let record = try XCTUnwrap(world.center.store.record(of: show.id))
        XCTAssertEqual(record.item("guid:heard")?.playedDate, world.clock.value)
        XCTAssertEqual(record.item("guid:deleted")?.deletedDate, world.clock.value)
        XCTAssertEqual(record.listedItems.map(\.id), ["guid:heard"])
        world.center.markUnplayed("guid:heard", of: show.id)
        world.server.serve("/show.xml", .feed(FeedXML.rss(title: "Renamed", items: items)))
        _ = await world.center.refresh(show.id)
        XCTAssertNil(world.center.store.record(of: show.id)?.item("guid:heard")?.playedDate)
        // A short list can drop the row now that it's unplayed. Widening
        // it before another exchange must not restore the old played date.
        world.center.store.update(show.id) { $0.items.removeAll { $0.id == "guid:heard" } }
        world.server.serve("/show.xml", .feed(FeedXML.rss(title: "Wider", items: items)))
        _ = await world.center.refresh(show.id)
        let returned = try XCTUnwrap(world.center.store.record(of: show.id)?.item("guid:heard"))
        XCTAssertNil(returned.playedDate)
        XCTAssertEqual(world.center.store.waitingState(of: returned.id, in: show.id)?.position?.characterOffset, 200)
        world.library.setWaitingEpisodes([:])
        XCTAssertNil(world.center.store.waitingState(of: "guid:deleted", in: show.id))
    }

    /// Each retry takes a fresh snapshot, with exactly the same registers.
    private func applyDeletion(_ winner: SyncEntry, to model: LibraryViewModel) async -> Bool {
        let before = model.library
        let change = SyncMerge.apply(SyncTestFixtures.registers([winner]), to: before, feeds: model.syncFeeds,
                                     voices: nil, feedRecords: model.syncFeedRecords)
        let landed = await model.applySync(change, from: before)
        return landed.contains(winner.key)
    }

    /// Deleting elsewhere waits for the reader. The file still exists and the
    /// deletion is not acknowledged until the same winner can safely land.
    func testSyncedDeleteEpisodeWaitsForTheOpenFileThenRetries() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodeDelete")
        let (show, books) = try await feedWithDownloads(episodes: 1, downloading: 1, in: world)
        let book = try XCTUnwrap(books.first)
        let episode = SyncEpisode(feedID: show.id, itemID: "guid:ep-1")
        let key = SyncKey.feedItem(episode, .deleted)
        let date = world.clock.value.addingTimeInterval(-60)
        let winner = SyncTestFixtures.entry(key, SyncValueCoding.json(date: date), wall: 6)
        let model = world.library
        model.audioEditActivity.setOpenInReaders([book.id])
        let busy = await applyDeletion(winner, to: model)
        XCTAssertFalse(busy)
        XCTAssertTrue(model.isBookOpenNow(book.id))
        XCTAssertNotNil(model.bookByID(book.id))
        XCTAssertNil(world.center.store.record(of: show.id)?.item("guid:ep-1")?.deletedDate)
        XCTAssertTrue(world.removedItems.value.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
        model.audioEditActivity.setOpenInReaders([])
        let free = await applyDeletion(winner, to: model)
        XCTAssertTrue(free)
        XCTAssertNil(model.bookByID(book.id))
        XCTAssertEqual(world.center.store.record(of: show.id)?.item("guid:ep-1")?.deletedDate, date)
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
        let again = await applyDeletion(winner, to: model)
        XCTAssertTrue(again)
        XCTAssertEqual(world.removedItems.value.filter { $0.name == book.tmbDirectoryName }.count, 1)
    }

    /// The deletion of an episode still open waits, and it alone. The bookmark and the played date that came with it for
    /// another episode of the same feed did land, and the sync must know so: a listener who takes them back while the
    /// first stays open would otherwise find both again after the next sync.
    func testAnEpisodeStillOpenHoldsBackNoOtherOfItsFeed() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodeOpenAlone")
        let (show, books) = try await feedWithDownloads(episodes: 2, downloading: 2, in: world)
        let open = try XCTUnwrap(books.first), other = try XCTUnwrap(books.last)
        let openID = try XCTUnwrap(open.feedLink?.itemID), otherID = try XCTUnwrap(other.feedLink?.itemID)
        let deletion = SyncKey.feedItem(SyncEpisode(feedID: show.id, itemID: openID), .deleted)
        let episode = SyncEpisode(feedID: show.id, itemID: otherID)
        let mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 2)
        let date = SyncValueCoding.json(date: world.clock.value)
        let landing = [
            SyncTestFixtures.entry(.feedBookmark(episode, id: mark.id), SyncValueCoding.json(SyncBookmarkValue(mark)), wall: 4),
            SyncTestFixtures.entry(.feedItem(episode, .played), date, wall: 4),
        ]
        let model = world.library
        model.audioEditActivity.setOpenInReaders([open.id])
        defer { model.audioEditActivity.setOpenInReaders([]) }
        let start = model.library
        let change = SyncMerge.apply(
            SyncTestFixtures.registers(landing + [SyncTestFixtures.entry(deletion, date, wall: 4)]), to: start,
            feeds: model.syncFeeds, voices: nil, feedRecords: model.syncFeedRecords
        )
        let applied = await model.applySync(change, from: start)
        XCTAssertTrue(applied.isSuperset(of: landing.map(\.key)))
        XCTAssertFalse(applied.contains(deletion))
        XCTAssertNotNil(model.bookByID(open.id))
        XCTAssertEqual(model.bookByID(other.id)?.bookmarks.map(\.id), [mark.id])
        XCTAssertEqual(world.center.store.record(of: show.id)?.item(otherID)?.playedDate, world.clock.value)
    }

    /// A feed record can be readable while its index is in the cloud, or
    /// can still point at an earlier download. Neither proves which package
    /// can go. Keep the item and retry the same mark after index recovery.
    func testSyncedDeletionWaitsForAnIndexAndAMatchingDownload() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodeIndex")
        let (show, books) = try await feedWithDownloads(episodes: 1, downloading: 1, in: world)
        let book = try XCTUnwrap(books.first)
        let item = try XCTUnwrap(book.feedLink?.itemID)
        let key = SyncKey.feedItem(SyncEpisode(feedID: show.id, itemID: item), .deleted)
        let date = world.clock.value
        let winner = SyncTestFixtures.entry(key, SyncValueCoding.json(date: date), wall: 7)
        let model = world.library
        /// A declined mark leaves both the index and the package untouched.
        func checkPending() async {
            let applied = await applyDeletion(winner, to: model)
            XCTAssertFalse(applied)
            XCTAssertNil(world.center.store.record(of: show.id)?.item(item)?.deletedDate)
            XCTAssertNotNil(model.bookByID(book.id))
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
        }
        let known = model.library.feedShelf
        model.library.feedShelf.leaveIndexAlone(of: show.id)
        await checkPending()
        model.library.feedShelf = known
        world.center.store.updateItem(item, of: show.id) { $0.state = .downloaded(bookID: UUID()) }
        await checkPending()
        // A record saved before the index, or by an older TextMouth, can
        // deny the download altogether. Launch repair needs a live item.
        world.center.store.updateItem(item, of: show.id) { $0.state = .notDownloaded }
        await checkPending()
        XCTAssertEqual(model.markFeedItemsDownloadedAgain(), 1)
        // A package writer can hold the book with no reader open.
        model.booksBeingFreed.begin(book.id)
        await checkPending()
        model.booksBeingFreed.end(book.id)
        let applied = await applyDeletion(winner, to: model)
        XCTAssertTrue(applied)
        XCTAssertEqual(world.center.store.record(of: show.id)?.item(item)?.deletedDate, date)
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.filePath))
    }

    /// Move to Library makes an independent book. Even if an older record
    /// still calls it a download, the other device cannot delete that book.
    func testRemoteDeletionNeverFollowsAnEpisodeMovedToTheLibrary() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodeMoved")
        let (show, books) = try await feedWithDownloads(episodes: 1, downloading: 1, in: world)
        let download = try XCTUnwrap(books.first)
        let item = try XCTUnwrap(download.feedLink?.itemID)
        let model = world.library
        model.persistReadingPosition(bookID: download.id, position: ReadingPosition(characterOffset: 4))
        model.addBookmark(bookID: download.id, chapterIndex: 0, characterOffset: 2, label: "Interview")
        let move = await model.moveToLibraryReturningOutcome([download], toFolder: "")
        XCTAssertEqual(move, .success(nil))
        let book = try XCTUnwrap(model.bookByID(download.id))
        XCTAssertNil(book.feedLink)
        let key = SyncKey.feedItem(SyncEpisode(feedID: show.id, itemID: item), .deleted)
        let deletion = SyncTestFixtures.entry(key, SyncValueCoding.json(date: world.clock.value), wall: 10)

        world.center.store.updateItem(item, of: show.id) { $0.state = .downloaded(bookID: book.id) }
        let stale = await applyDeletion(deletion, to: model)
        XCTAssertFalse(stale)
        XCTAssertNil(world.center.store.record(of: show.id)?.item(item)?.deletedDate)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))

        world.center.store.updateItem(item, of: show.id) { $0.state = .inLibrary(bookID: book.id) }
        let ready = await applyDeletion(deletion, to: model)
        XCTAssertTrue(ready)
        XCTAssertEqual(world.center.store.record(of: show.id)?.item(item)?.deletedDate, world.clock.value)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
        let saved = try StoredBookRecord.read(from: book.tmbDirectory).info
        XCTAssertEqual(saved.state.readingPosition?.characterOffset, 4)
        XCTAssertEqual(saved.bookmarks.map(\.label), ["Interview"])
    }

    /// A download under way is busy. One deferred until there is room or
    /// Wi-Fi can be retired without waiting for it to start.
    func testDeleteWaitsForAnActiveDownloadButRetiresAPostponedOne() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodePutOff")
        await world.start()
        let show = try feed(in: world)
        let item = FeedItem(id: "queued", title: "Test", firstSeen: show.subscribedDate, state: .downloading)
        world.center.store.add(FeedRecord(feed: show, items: [item]))
        let deletion = SyncEpisodeEdit(itemID: item.id, wasPlayed: nil, mark: .deleted(show.subscribedDate))
        let work = SyncFeedApplication(edits: [show.id: [deletion]])
        let refused = await world.center.applySync(work)
        XCTAssertEqual(refused, SyncFeedRefusals(keys: [.feedItem(SyncEpisode(feedID: show.id, itemID: item.id), .deleted)]))
        XCTAssertNil(world.center.store.record(of: show.id)?.item(item.id)?.deletedDate)
        world.center.store.updateItem(item.id, of: show.id) { $0.state = .waiting("Wi-Fi") }
        let done = await world.center.applySync(work)
        XCTAssertEqual(done, SyncFeedRefusals())
        let removed = try XCTUnwrap(world.center.store.record(of: show.id)?.item(item.id))
        XCTAssertEqual(removed.state, .notDownloaded)
        XCTAssertEqual(removed.deletedDate, show.subscribedDate)
        XCTAssertFalse(world.center.downloads.isDownloading(item.id, of: show.id))
    }

    /// Incoming dates belong to the remote event, and a more recent local
    /// mark made while the merge ran is left for the next record.
    func testPlayedAndUnplayedLandWithoutReplacingAConcurrentEdit() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodePlayed")
        await world.start()
        let show = try feed(in: world)
        let item = FeedItem(id: "one", title: "Test", firstSeen: show.subscribedDate)
        world.center.store.add(FeedRecord(feed: show, items: [item]))
        let model = world.library
        let key = SyncKey.feedItem(SyncEpisode(feedID: show.id, itemID: item.id), .played)
        /// The same date-changing key can be cleared to mark an item unplayed.
        func marking(_ date: Date?) -> SyncApplication {
            let winner = SyncTestFixtures.entry(key, SyncValueCoding.json(date: date), wall: 8)
            return SyncMerge.apply(SyncTestFixtures.registers([winner]), to: model.library, feeds: model.syncFeeds,
                                   voices: nil, feedRecords: model.syncFeedRecords)
        }
        let played = await model.applySync(marking(item.firstSeen))
        XCTAssertTrue(played.contains(key))
        XCTAssertEqual(model.syncFeedRecords[show.id]?.item(item.id)?.playedDate, item.firstSeen)
        let undo = marking(nil)
        world.center.markPlayed(item.id, of: show.id)
        let stale = await model.applySync(undo)
        XCTAssertFalse(stale.contains(key))
        XCTAssertEqual(model.syncFeedRecords[show.id]?.item(item.id)?.playedDate, world.clock.value)
        let unplayed = await model.applySync(marking(nil))
        XCTAssertTrue(unplayed.contains(key))
        XCTAssertNil(model.syncFeedRecords[show.id]?.item(item.id)?.playedDate)
    }

    /// Each device keeps its own episodes. One that was heard on another device is played here too, but the download the
    /// listener asked for here stays, however long ago that was, until it has played here. One of the newest-N rule's own
    /// goes by its days, wherever the episode played.
    func testAPlayedMarkFromAnotherDeviceLeavesTheListenersDownload() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodePlayedElsewhere")
        let (show, books) = try await feedWithDownloads(episodes: 2, downloading: 2, in: world)
        let own = try XCTUnwrap(books.first), rules = try XCTUnwrap(books.last)
        let ownID = try XCTUnwrap(own.feedLink?.itemID), rulesID = try XCTUnwrap(rules.feedLink?.itemID)
        world.center.store.updateItem(rulesID, of: show.id) { $0.downloadOrigin = .window }
        FeedSettings.deleteDownloadsDaysAfterPlayedPreference.write(0, to: world.preferences)
        let monthAgo = SyncValueCoding.json(date: world.clock.value.addingTimeInterval(-30 * 86_400))
        let marks = [ownID, rulesID].map {
            SyncTestFixtures.entry(.feedItem(SyncEpisode(feedID: show.id, itemID: $0), .played), monthAgo, wall: 4)
        }
        let model = world.library
        let change = SyncMerge.apply(SyncTestFixtures.registers(marks), to: model.library, feeds: model.syncFeeds,
                                     voices: nil, feedRecords: model.syncFeedRecords)
        let applied = await model.applySync(change)
        XCTAssertTrue(applied.isSuperset(of: marks.map(\.key)))

        var report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.deletedBookIDs, [rules.id])
        XCTAssertFalse(world.center.downloadIsDue(ofBook: own.id))
        XCTAssertNotNil(world.center.store.record(of: show.id)?.item(ownID)?.playedDate)

        world.stats.markBookFinished(bookID: own.id, title: own.title)
        report = await world.center.sweepPlayedDownloads()
        XCTAssertEqual(report.deletedBookIDs, [own.id])
    }

    /// A feed download in an open reader receives the same event as a book,
    /// naming the writer of the episode's key, never the local book ID.
    func testAnOpenEpisodeHearsTheWriterOfItsPlace() async throws {
        let world = try FeedTestWorld(self, label: "SyncEpisodeReader")
        let (show, books) = try await feedWithDownloads(episodes: 1, downloading: 1, in: world)
        let book = try XCTUnwrap(books.first)
        let key = SyncKey.feedItem(SyncEpisode(feedID: show.id, itemID: "guid:ep-1"), .position)
        let entry = SyncTestFixtures.entry(key, SyncValueCoding.json(ReadingPosition(characterOffset: 40)), wall: 10)
        let model = world.library
        let start = model.library
        model.audioEditActivity.setOpenInReaders([book.id])
        defer { model.audioEditActivity.setOpenInReaders([]) }
        model.syncDeviceName = { $0 == key ? "iPhone" : "iPad" }
        var heard: [SyncedReadingState] = []
        let subscription = model.syncedReadingStates.sink { heard.append($0) }
        defer { subscription.cancel() }
        let change = SyncMerge.apply(SyncTestFixtures.registers([entry]), to: start, feeds: model.syncFeeds, voices: nil)
        let applied = await model.applySync(change, from: start)
        XCTAssertTrue(applied.contains(key))
        XCTAssertEqual(heard.map(\.bookID), [book.id])
        XCTAssertEqual(heard.map(\.device), ["iPhone"])
        XCTAssertEqual(model.bookByID(book.id)?.readingPosition?.characterOffset, 40)
    }

    /// A feed of `address` in the world's folder, subscribed a day before the world's clock.
    private func feed(in world: FeedTestWorld, address: String = "https://sync.example/show.xml") throws -> Feed {
        Feed(
            feedURL: try XCTUnwrap(URL(string: address)), folderID: world.bookFolder.id,
            subscribedDate: world.clock.value.addingTimeInterval(-86_400)
        )
    }

    /// The host gives no feeds until the engine's records have loaded, then every feed.
    func testNoFeedsUntilTheRecordsLoad() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostLoad")
        XCTAssertNil(world.library.syncFeeds)
        await world.start()
        XCTAssertEqual(world.library.syncFeeds, [])
        let show = try feed(in: world)
        world.center.store.add(FeedRecord(feed: show))
        XCTAssertEqual(world.library.syncFeeds?.map(\.id), [show.id])
    }

    /// A record that can't be read now is neither a deletion nor an invitation to replace it, so no feed syncs until
    /// every record reads. One that reads and can't be decoded never will: the other feeds go on syncing, and what
    /// brings this one back is their sync.
    func testFeedsSyncUnlessARecordCantBeReadNow() async throws {
        let world = try FeedTestWorld(self, label: "SyncUnreadableFeed")
        let show = try feed(in: world), other = try feed(in: world, address: "https://sync.example/other.xml")
        let files = FileManager.default, file = FeedPaths.recordFile(of: show.id, in: world.recordsFolder)
        /// How many copies of the record's unusable files are kept beside it.
        func copies() throws -> Int {
            try files.contentsOfDirectory(atPath: world.recordsFolder.path).filter { $0.hasPrefix(file.lastPathComponent + ".") }.count
        }
        try files.createDirectory(at: world.recordsFolder, withIntermediateDirectories: true)
        try FeedRecordCoding.encoder().encode(FeedRecord(feed: other)).write(to: FeedPaths.recordFile(of: other.id, in: world.recordsFolder))
        // A folder in the record's place can't be read, as a file can't on a disk that doesn't answer.
        try files.createDirectory(at: file, withIntermediateDirectories: false)
        await world.center.store.load()
        XCTAssertNil(world.center.syncFeeds)

        try files.removeItem(at: file)
        let earlier = try copies()
        let damaged = Data(#"{"feed":"damaged"}"#.utf8)
        try damaged.write(to: file)
        await world.center.store.load()
        XCTAssertEqual(world.center.syncFeeds?.map(\.id), [other.id])
        XCTAssertEqual(try Data(contentsOf: file), damaged)
        XCTAssertEqual(try copies(), earlier + 1, "a copy is kept before the sync writes over it")

        try FeedRecordCoding.encoder().encode(FeedRecord(feed: show)).write(to: file)
        await world.center.store.load()
        XCTAssertEqual(world.center.syncFeeds.map { Set($0.map(\.id)) }, [show.id, other.id])
    }

    /// A feed another device subscribed to gets a record here, its episodes out before it arrived not new.
    func testNewFeedGetsARecord() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostAdd")
        await world.start()
        var show = try feed(in: world)
        let host = try XCTUnwrap(show.feedURL.host)
        show.itemPolicyOverride = FeedItemPolicy(choice: .onlyNewestListed, newestCount: 2)
        let failed = await world.center.applySync(SyncFeedApplication(feedsToAdd: [show]))
        XCTAssertEqual(failed.feeds, [])
        let record = try XCTUnwrap(world.center.store.record(of: show.id))
        XCTAssertEqual(record.feed.feedURL, show.feedURL)
        XCTAssertEqual(record.feed.itemPolicyOverride, show.itemPolicyOverride)
        XCTAssertEqual(record.feed.newestItemDate, world.clock.value)
        XCTAssertEqual(world.center.feed(inFolder: world.bookFolder.id)?.id, show.id)
        let lines = debugLogLines(containing: "FEED_SYNC: added \(show.id.logTag)")
        XCTAssertEqual(lines.count, 1)
        XCTAssertFalse(lines.contains { $0.contains(host) })
    }

    /// A subscribed feed another device added is checked at once by an engine that works on its
    /// own, so its folder lists its episodes without waiting for the next scheduled check.
    func testNewFeedIsCheckedAtOnce() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostCheck", worksOnItsOwn: true)
        FeedSettings.refreshAtLaunchPreference.write(false, to: world.preferences)
        FeedSettings.refreshIntervalHoursPreference.write(0, to: world.preferences)
        world.server.serve("/synced.xml", .feed(FeedXML.rss(items: [FeedXML.Item(guid: "ep-1", title: "The first visit")])))
        await world.start()
        let show = Feed(
            feedURL: world.server.url("/synced.xml"), folderID: world.bookFolder.id,
            subscribedDate: world.clock.value.addingTimeInterval(-86_400)
        )
        let failed = await world.center.applySync(SyncFeedApplication(feedsToAdd: [show]))
        XCTAssertEqual(failed.feeds, [])
        await waitFor("the feed another device added is checked") {
            world.center.store.record(of: show.id)?.item("guid:ep-1") != nil
        }
    }

    /// A refresh landing while sync applied its changes keeps both
    /// identities. Exercise the actual store as well as the pure merge.
    func testIncomingReceiptsNeverReplaceConcurrentLocalArrivals() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedReceipts")
        await world.start()
        let start = try feed(in: world)
        let local = WebFetcher.digest(ofText: "local")
        let remote = WebFetcher.digest(ofText: "remote")
        var here = start
        here.rememberItems([local])
        world.center.store.add(FeedRecord(feed: here))
        var there = start
        there.rememberItems([remote])
        let changes = SyncFeedApplication(feedsToChange: [there], startFeeds: [start.id: start])
        let failed = await world.center.applySync(changes)
        XCTAssertEqual(failed, SyncFeedRefusals())
        XCTAssertEqual(world.center.store.record(of: start.id)?.feed.seenItemDigests, [local, remote])
    }

    /// A synced change of a feed's settings and its subscription lands through the engine.
    func testChangedSettingsLand() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostChange")
        await world.start()
        let show = try feed(in: world)
        world.center.store.add(FeedRecord(feed: show))
        var theirs = show
        theirs.deleteDownloadsDaysAfterPlayedOverride = 5
        theirs.listeningOptions = ListeningOptions(skipsFinished: false)
        theirs.playbackScope = PlaybackScope(audio: PlaybackChoices(speed: 1.5))
        theirs.itemPolicyOverride = FeedItemPolicy(choice: .everyListedDownloadsByHand, newestCount: 4)
        theirs.unsubscribedDate = Date(timeIntervalSince1970: 1_790_000_000)
        let failed = await world.center.applySync(SyncFeedApplication(feedsToChange: [theirs]))
        XCTAssertEqual(failed.feeds, [])
        let changed = try XCTUnwrap(world.center.store.record(of: show.id)?.feed)
        XCTAssertEqual(changed.deleteDownloadsDaysAfterPlayedOverride, 5)
        XCTAssertEqual(changed.listeningOptions, theirs.listeningOptions)
        XCTAssertEqual(changed.playbackScope, theirs.playbackScope)
        XCTAssertEqual(changed.itemPolicyOverride, theirs.itemPolicyOverride)
        // The other device's date, so every device holds one value.
        XCTAssertEqual(changed.unsubscribedDate, theirs.unsubscribedDate)
        XCTAssertFalse(changed.isSubscribed)

        // Subscribed again elsewhere: subscribed here at once.
        theirs.unsubscribedDate = nil
        _ = await world.center.applySync(SyncFeedApplication(feedsToChange: [theirs]))
        XCTAssertEqual(world.center.store.record(of: show.id)?.feed.isSubscribed, true)
    }

    /// A setting a person changed here after the merge was made keeps their value, as a book's
    /// field does, and is offered again, and it alone. The merge's other fields land, and the
    /// sync must know so: the days that came from another device would otherwise go out from
    /// here once that device has chosen others, and undo them.
    func testAPersonsChangeSinceTheMergeStands() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostStale")
        await world.start()
        let show = try feed(in: world)
        world.center.store.add(FeedRecord(feed: show))
        let persons = ListeningOptions(predownloadsNext: false)
        world.center.setListeningOptions(persons, of: show.id)
        var theirs = show
        theirs.listeningOptions = ListeningOptions(skipsFinished: false)
        theirs.deleteDownloadsDaysAfterPlayedOverride = 5
        let failed = await world.center.applySync(SyncFeedApplication(feedsToChange: [theirs], startFeeds: [show.id: show]))
        XCTAssertEqual(failed, SyncFeedRefusals(keys: [.feed(show.id, .listening)]))
        let now = try XCTUnwrap(world.center.store.record(of: show.id)?.feed)
        XCTAssertEqual(now.listeningOptions, persons)
        XCTAssertEqual(now.deleteDownloadsDaysAfterPlayedOverride, 5)
    }

    /// A feed a person changed here after the merge was made is not deleted by it: their change
    /// may bring it back on every device.
    func testFeedChangedSinceTheMergeIsNotDeleted() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostStaleRemove")
        await world.start()
        let show = try feed(in: world)
        world.center.store.add(FeedRecord(feed: show))
        world.center.setDeleteDownloadsDaysAfterPlayed(3, of: show.id)
        let failed = await world.center.applySync(SyncFeedApplication(feedsToRemove: [show.id], startFeeds: [show.id: show]))
        XCTAssertEqual(failed.feeds, [show.id])
        XCTAssertNotNil(world.center.store.record(of: show.id))
    }

    /// A feed another device subscribed to, of an address subscribed here since the merge was
    /// made, is not added as a second feed of one show.
    func testFeedSubscribedHereMeanwhileIsNotAddedTwice() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostSameAddress")
        await world.start()
        let mine = try feed(in: world)
        world.center.store.add(FeedRecord(feed: mine))
        let theirs = try feed(in: world, address: "http://sync.example/show.xml/")
        let failed = await world.center.applySync(SyncFeedApplication(feedsToAdd: [theirs]))
        XCTAssertEqual(failed.feeds, [theirs.id])
        XCTAssertNil(world.center.store.record(of: theirs.id))
    }

    /// A feed deleted on another device, with nothing downloaded, is deleted here.
    func testRemovedFeedIsDeleted() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostRemove")
        await world.start()
        let show = try feed(in: world)
        world.center.store.add(FeedRecord(feed: show))
        let failed = await world.center.applySync(SyncFeedApplication(feedsToRemove: [show.id]))
        XCTAssertEqual(failed.feeds, [])
        XCTAssertNil(world.center.store.record(of: show.id))
        // Its library folder, empty here, is the deleting device's to remove: it may hold a book
        // there that hasn't arrived yet, and the folder's own keys carry what it chose.
        XCTAssertEqual(world.library.library.folders.map(\.id), [world.bookFolder.id])
    }

    /// Before the records load nothing lands, and every feed named is reported not landed.
    func testNothingLandsBeforeTheRecordsLoad() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostEarly")
        let show = try feed(in: world)
        let failed = await world.center.applySync(SyncFeedApplication(feedsToAdd: [show]))
        XCTAssertEqual(failed.feeds, [show.id])
        XCTAssertNil(world.center.store.record(of: show.id))
    }

    /// A feed arriving with a new folder waits, its keys unapplied, when a person changed the
    /// folders meanwhile and the merge's folders were left out: it never lists in no folder.
    func testFeedWaitsForAFolderTheApplyLeftOut() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostStaleFolders")
        await world.start()
        let source = world.library.library
        let arriving = BookFolder(name: "Show")
        var merged = source
        merged.folders.append(arriving)
        // A person makes a folder of their own before the merge lands.
        world.library.library.folders.append(BookFolder(name: "Mine"))
        var show = try feed(in: world)
        show.folderID = arriving.id
        let application = SyncApplication(
            library: merged, booksToAdd: [], booksToRemove: [], movesPackages: true, entriesToRecord: [:],
            appliedKeys: [.feed(show.id, .presence), .folder(arriving.id, .presence)],
            feeds: SyncFeedApplication(feedsToAdd: [show])
        )
        let applied = await world.library.applySync(application, from: source)
        XCTAssertNil(world.center.store.record(of: show.id))
        XCTAssertFalse(applied.contains(.feed(show.id, .presence)))
        XCTAssertFalse(applied.contains(.folder(arriving.id, .presence)))
    }

    /// The library's apply carries out the feeds and reports their keys applied, but not a failed feed's.
    func testLibraryApplyReportsFeedKeys() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostLibrary")
        await world.start()
        let show = try feed(in: world)
        let gone = UUID()
        let keys: Set<SyncKey> = [.feed(show.id, .presence), .feed(gone, .presence)]
        let source = world.library.library
        var changed = try feed(in: world, address: "https://sync.example/changed.xml")
        changed = Feed(id: gone, feedURL: changed.feedURL, folderID: changed.folderID, subscribedDate: changed.subscribedDate)
        let application = SyncApplication(
            library: source, booksToAdd: [], booksToRemove: [], movesPackages: false, entriesToRecord: [:],
            appliedKeys: keys, feeds: SyncFeedApplication(feedsToAdd: [show], feedsToChange: [changed])
        )
        let applied = await world.library.applySync(application, from: source)
        // The new feed landed; the change to a feed this device lacks did not.
        XCTAssertNotNil(world.center.store.record(of: show.id))
        XCTAssertTrue(applied.contains(.feed(show.id, .presence)))
        XCTAssertFalse(applied.contains(.feed(gone, .presence)))
    }

    /// Another device's Unsubscribe counts as applied only once the feed's record on disk has it, at every
    /// sync until then: the next launch would read the old record, and the sync would take its subscription
    /// for one made here, and subscribe every device again.
    func testAFeedsKeysWaitUntilItsRecordIsOnDisk() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedHostUnsaved")
        await world.start()
        let shows = [try feed(in: world), try feed(in: world, address: "https://sync.example/other.xml")]
        shows.forEach { world.center.store.add(FeedRecord(feed: $0)) }
        await world.center.store.flush()
        let file = FeedPaths.recordFile(of: shows[0].id, in: world.recordsFolder)
        let obstruction = try WriteObstruction.place(at: file)
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let source = world.library.library
        let keys = Set(shows.map { SyncKey.feed($0.id, .unsubscribed) })
        /// The merge's landing, with what it does to the feeds.
        func land(_ feeds: SyncFeedApplication) async -> Set<SyncKey> {
            await world.library.applySync(SyncApplication(
                library: source, booksToAdd: [], booksToRemove: [], movesPackages: false, entriesToRecord: [:],
                appliedKeys: keys, feeds: feeds
            ), from: source)
        }

        let landed = await land(SyncFeedApplication(feedsToChange: shows.map { show in
            var theirs = show
            theirs.unsubscribedDate = date
            return theirs
        }))
        XCTAssertEqual(landed, [.feed(shows[1].id, .unsubscribed)])
        // This run of the app holds the change already, so the next merge has nothing left to do to the feed.
        let again = await land(SyncFeedApplication())
        XCTAssertEqual(again, [.feed(shows[1].id, .unsubscribed)])

        obstruction.clear()
        world.center.store.saveUnsavedRecords()
        let once = await land(SyncFeedApplication())
        XCTAssertEqual(once, keys)
        let saved = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved.feed.unsubscribedDate, date)
    }
}
