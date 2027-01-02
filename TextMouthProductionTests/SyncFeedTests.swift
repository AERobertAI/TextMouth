import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds
@testable import TextMouthParsers

/// Feed sync (FR56) covers subscriptions, folders and the listener's
/// episode marks, including launch recovery and older versions.
final class SyncFeedTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// A feed of `address` listing in folder `folderID`, subscribed at `subscribed` seconds.
    private func feed(
        id: UUID = UUID(), address: String = "https://example.com/show.xml", folderID: UUID, subscribed: TimeInterval = 1_000
    ) -> Feed {
        Feed(
            id: id, feedURL: URL(string: address) ?? URL(fileURLWithPath: "/"), folderID: folderID,
            subscribedDate: Date(timeIntervalSince1970: subscribed)
        )
    }

    /// The entries another device records for `feed`, every field stamped at `wall`.
    private func entries(of feed: Feed, wall: Int64, device: String = "b") -> [SyncEntry] {
        SyncFeedField.allCases.map { field in
            Fixtures.entry(.feed(feed.id, field), SyncFeedValues.value(of: field, in: feed), wall: wall, device: device)
        }
    }

    /// The merge of `entries` into `library` with `feeds` as this device's.
    private func apply(_ entries: [SyncEntry], to library: Library, feeds: [Feed]?) -> SyncApplication {
        SyncMerge.apply(Fixtures.registers(entries), to: library, feeds: feeds, voices: nil)
    }

    /// A record-shaped directory must never be removed recursively. The
    /// listener can retry after fixing it. Until then this feed still
    /// projects as present, with Unsubscribe kept separate (B128).
    @MainActor
    func testFeedDeletionReachesSyncOnlyAfterTheRecordGoes() async throws {
        let root = try makeSandboxDirectory("sync-feed-unlink")
        let folder = root.appendingPathComponent("Feeds", isDirectory: true)
        let failures = PersistenceFailureCenter()
        let store = FeedStore(location: .folder(folder), failureCenter: failures)
        await store.load()
        let subscription = feed(folderID: UUID())
        let id = subscription.id
        store.add(FeedRecord(feed: subscription))
        store.update(id) { $0.feed.unsubscribedDate = Date() }
        await store.flush()
        let file = FeedPaths.recordFile(of: id, in: folder)
        let original = try Data(contentsOf: file)
        XCTAssertEqual(store.feedsForSync?.first?.isSubscribed, false)
        let before = SyncProjection.of(Library(), contents: [:], feeds: store.feedsForSync)

        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let sentinel = file.appendingPathComponent("keep")
        try original.write(to: sentinel)
        store.remove(id)
        XCTAssertEqual(store.feedsForSync?.map(\.id), [id], "still on the queue")
        await store.flush()
        XCTAssertEqual(store.unsavedFeedIDs, [id])
        XCTAssertNotNil(store.removalProblem(id))
        XCTAssertEqual(store.deletedForSync, [])
        let waiting = SyncProjection.of(Library(), contents: [:], feeds: store.feedsForSync)
        XCTAssertTrue(SyncMerge.changes(from: before, to: waiting, atLaunch: false).isEmpty)
        XCTAssertEqual(try Data(contentsOf: sentinel), original)

        try FileManager.default.removeItem(at: file)
        try original.write(to: file)
        failures.retry(.feedRecords)
        await store.flush()
        XCTAssertTrue(store.unsavedFeedIDs.isEmpty)
        XCTAssertNil(store.removalProblem(id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let after = SyncProjection.of(Library(), contents: [:], feeds: store.feedsForSync)
        XCTAssertEqual(SyncMerge.changes(from: before, to: after, atLaunch: false)[.feed(id, .presence)], .null)
        XCTAssertEqual(store.deletedForSync, [id])
        store.releaseUnplayed(in: store.records)
        XCTAssertEqual(store.deletedForSync, [], "one recording has it")
    }

    /// B423. An older success on the main queue cannot stand in for
    /// an edit made while the directory was away. Only a retry saves it.
    @MainActor
    func testDirectoryReturnSavesTheLatestEpisodeEditAfterAnOlderWriteEnds() async throws {
        let root = try makeSandboxDirectory("feed-retry")
        let folder = root.appendingPathComponent("Feeds", isDirectory: true)
        let missingParent = root.appendingPathComponent("missing/Feeds", isDirectory: true)
        let failWrite = LockedValue(false)
        let unavailable = LockedValue(false)
        let location = FeedStore.Location(
            currentFolder: { folder }, folder: { _ in failWrite.value ? missingParent : folder },
            boundary: StorageBoundary(root: root), isUnavailable: { unavailable.value }
        )
        let store = FeedStore(location: location, failureCenter: PersistenceFailureCenter())
        let show = feed(folderID: UUID())
        let item = FeedItem(id: "guid:a", title: "A", firstSeen: show.subscribedDate)
        let file = FeedPaths.recordFile(of: show.id, in: folder)
        store.add(FeedRecord(feed: show, items: [item]))
        // No suspension until both edits have happened. The write of the
        // subscription is guaranteed to report after the played mark.
        unavailable.value = true
        var played: Date? = show.subscribedDate
        store.updateItem(item.id, of: show.id) { $0.playedDate = played }
        await store.flush()
        XCTAssertEqual(store.unsavedFeedIDs, [show.id])

        /// A restart knows only what the record file says.
        @MainActor
        func recover(_ step: Int) async throws {
            await store.flush()
            unavailable.value = false
            failWrite.value = false
            store.saveUnsavedRecords()
            await store.flush()
            XCTAssertTrue(store.unsavedFeedIDs.isEmpty, "step \(step)")
            let disk = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: Data(contentsOf: file))
            let loaded = try XCTUnwrap(disk.item(item.id))
            XCTAssertEqual(loaded.playedDate, played, "step \(step)")
        }

        try await recover(0)
        // Compare with the last listener choice through queued, deferred,
        // failed and retried saves, sometimes draining only between batches.
        var random = SyncSeededGenerator(seed: 423)
        for step in 1...48 {
            unavailable.value = Bool.random(using: &random)
            if Bool.random(using: &random) { store.saveUnsavedRecords() }
            played = Bool.random(using: &random) ? show.subscribedDate.addingTimeInterval(Double(step)) : nil
            var edited = item
            edited.playedDate = played
            store.update(show.id, onceSettled: Bool.random(using: &random)) { $0.items = [edited] }
            if Bool.random(using: &random) {
                await store.flush()
                failWrite.value = Bool.random(using: &random)
            }
            if step.isMultiple(of: 6) { try await recover(step) }
        }
    }

    /// B454. The Reading List on disk and the one a sync rebuilds both
    /// keep an episode while its removal is pending. Other list edits
    /// stand, including moving the book that the episode follows.
    func testReadingListKeepsPendingEpisodesThroughReordersAndReloads() throws {
        let books = (1...4).map { Fixtures.book(id: Fixtures.id($0)) }
        var random = SyncSeededGenerator(seed: 454)
        for step in 0..<32 {
            var source = Fixtures.library(books: books)
            var slots: [UUID: UUID] = [:]
            var order: [UUID] = []
            for (index, book) in books.enumerated() {
                order.append(book.id)
                guard Bool.random(using: &random) else { continue }
                let id = Fixtures.id(100 + index)
                slots[book.id] = id
                source.feedShelf.pendingFileRemovals.insert(id)
                order.append(id)
            }
            source.readingList = ReadingList(bookIDs: order)
            let moved = books.shuffled(using: &random)
            let changes = moved.enumerated().map { index, book in
                Fixtures.entry(.readingList(book: book.id), .string("A\(index + 1)"), wall: 2)
            }
            var list = apply(changes, to: source, feeds: []).library.readingList
            // Only confirmed removals come off the list. A failed
            // removal retains the slot behind its original neighbor.
            let removed = Set(books.compactMap { slots[$0.id] }.filter { _ in Bool.random(using: &random) })
            list.remove(removed)
            let expected = moved.flatMap { book -> [UUID] in
                guard let id = slots[book.id], !removed.contains(id) else { return [book.id] }
                return [book.id, id]
            }
            let data = try JSONEncoder().encode(list)
            let loaded = try JSONDecoder().decode(ReadingList.self, from: data)
            XCTAssertEqual(loaded.bookIDs, expected, "step \(step)")
        }
    }

    // MARK: Keys

    /// A feed's key reads back from its text, and a field this TextMouth doesn't know names no key.
    func testFeedKeyTextRoundTrips() {
        let id = Fixtures.id(7)
        for field in SyncFeedField.allCases {
            let key = SyncKey.feed(id, field)
            XCTAssertEqual(key.text, "feed/00000000-0000-0000-0000-000000000007/\(field.rawValue)")
            XCTAssertEqual(SyncKey(text: key.text), key)
        }
        XCTAssertNil(SyncKey(text: "feed/00000000-0000-0000-0000-000000000007/someLaterField"))
        XCTAssertNil(SyncKey(text: "feed/not-an-id/presence"))
        XCTAssertEqual(SyncKey.feed(id, .presence).feedID, id)
        XCTAssertNil(SyncKey.feed(id, .presence).bookID)
    }

    /// A change file holding a feed field a later TextMouth added reads, leaving that entry out.
    func testLaterFeedFieldIsLeftOutOfAChangeFile() throws {
        let folder = BookFolder(name: "Show")
        let known = try XCTUnwrap(entries(of: feed(folderID: folder.id), wall: 5).first)
        var file = SyncChangeFile(
            formatVersion: 1, deviceID: "b", incarnation: Fixtures.id(1), seq: 1, kind: .changes, count: 2, entries: [known]
        )
        var raw = SyncValueCoding.json(file)
        guard case .object(var members) = raw, case .array(var items)? = members["entries"], case .object(var later)? = items.first else {
            return XCTFail("The change file did not encode as an object")
        }
        later["key"] = .string("feed/00000000-0000-0000-0000-000000000009/someLaterField")
        items.append(.object(later))
        members["entries"] = .array(items)
        raw = .object(members)
        let data = try SyncFormats.encode(raw)
        file = try SyncFormats.decodeChangeFile(data, named: "000000000001.changes.json")
        XCTAssertEqual(file.entries, [known])
        XCTAssertEqual(file.count, 2)
    }

    /// The key reveals neither the GUID nor the enclosure. A reader predating the two new
    /// prefixes can still read the subscription and cannot overwrite an unknown entry.
    func testEpisodeKeysAndAnOlderSnapshot() throws {
        let id = Fixtures.id(8)
        let item = SyncEpisode(feedID: id, itemID: "guid:https://private.example/a/b")
        let keys: [SyncKey] = [
            .feedItem(item, .position), .feedItem(item, .played), .feedItem(item, .deleted), .feedBookmark(item, id: Fixtures.id(2)),
        ]
        XCTAssertEqual(item.digest.count, 32)
        XCTAssertEqual(item.digest, String(WebFetcher.digest(ofText: "guid:https://private.example/a/b").prefix(32)))
        for key in keys {
            XCTAssertEqual(SyncKey(text: key.text), key)
            XCTAssertNil(key.rowPresence)
            XCTAssertNil(SyncKey(text: key.text.replacingOccurrences(of: item.digest, with: "private")))
        }
        XCTAssertEqual(keys.first?.text, "feedItem/\(id.uuidString.lowercased())/\(item.digest)/position")
        XCTAssertEqual(keys.last?.text, "feedBookmark/\(id.uuidString.lowercased())/\(item.digest)/\(Fixtures.id(2).uuidString.lowercased())")
        let known = Fixtures.entry(.feed(id, .presence), .bool(true), wall: 1)
        let entries = [known] + keys.map { Fixtures.entry($0, .integer(7), wall: 2) }
        let file = SyncChangeFile(formatVersion: 1, deviceID: "a", incarnation: id, seq: 1, kind: .changes,
                                  count: entries.count, entries: entries)
        let data = try SyncFormats.encode(file)
        XCTAssertEqual(try SyncFormats.decodeChangeFile(data, named: "changes"), file)
        // Give the current version the older reader's vocabulary by hiding just the new prefixes.
        let older = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "feedItem/", with: "futureItem/")
            .replacingOccurrences(of: "feedBookmark/", with: "futureBookmark/")
        XCTAssertFalse(older.contains("private.example"))
        let read = try SyncFormats.decodeChangeFile(Data(older.utf8), named: "changes")
        XCTAssertEqual(read.count, entries.count)
        XCTAssertEqual(read.entries, [known])
        // The older device writes a snapshot of what it understood. Its
        // omissions are neither null values nor evidence for deleting keys.
        let copy = SyncChangeFile(formatVersion: 1, deviceID: "b", incarnation: Fixtures.id(90), seq: 2,
                                  kind: .snapshot, count: read.entries.count, entries: read.entries)
        let snapshot = try SyncFormats.decodeChangeFile(SyncFormats.encode(copy), named: "snapshot")
        var registers = Fixtures.registers(entries)
        XCTAssertTrue(registers.merge(snapshot.entries).isEmpty)
        XCTAssertEqual(registers.entries.count, entries.count)
    }

    /// A feed can issue the same ID with a composed or combining accent.
    /// The matcher keeps the first spelling it saw, which can differ by device.
    func testEpisodeKeysMatchTheFeedMatchersUnicodeEquality() {
        let feedID = Fixtures.id(8)
        let first = SyncEpisode(feedID: feedID, itemID: "guid:café/東京")
        let second = SyncEpisode(feedID: feedID, itemID: "guid:cafe\u{301}/東京")
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, SyncEpisode(feedID: feedID, itemID: "guid:cafe/東京"))
        XCTAssertNotEqual(first, SyncEpisode(feedID: feedID, itemID: "guid:CAFÉ/東京"))
        let prefix = "feedItem/\(feedID.uuidString)/"
        for invalid in ["", String(repeating: "f", count: 31), String(repeating: "f", count: 33),
                        String(repeating: "é", count: 16), String(repeating: "A", count: 32)] {
            XCTAssertNil(SyncKey(text: prefix + invalid + "/position"))
        }
    }

    /// A bookmark in the transcript can refer to words absent from the
    /// recording. Both references must reach a device before its download.
    func testEpisodeBookmarkKeepsTheRecordingAndPassageInOneEntry() throws {
        let episode = SyncEpisode(feedID: Fixtures.id(8), itemID: "episode")
        var bookmark = Bookmark(number: 3, chapterIndex: 0, characterOffset: 24)
        bookmark.audioPlace = .init(file: .init(book: "recording"), at: bookmark.place)
        bookmark.passage = TranscriptPassageMark(chapter: 0, cursor: 24, entry: 2, offset: 7, words: "digest")
        let key = SyncKey.feedBookmark(episode, id: bookmark.id)
        let value = key.wireValue(SyncValueCoding.json(SyncBookmarkValue(bookmark)))
        XCTAssertNil(key.audioPlaceKey)
        XCTAssertNil(key.passageKey)
        let waiting = SyncMerge.waitingEpisodes(in: Fixtures.registers([Fixtures.entry(key, value, wall: 1)]))
        let received = try XCTUnwrap(waiting[episode]?.bookmarks.first)
        XCTAssertEqual(received.id, bookmark.id)
        XCTAssertEqual(received.number, 1)
        XCTAssertEqual(received.audioPlace, try XCTUnwrap(bookmark.audioPlace))
        XCTAssertEqual(received.passage, try XCTUnwrap(bookmark.passage))
    }

    /// A visit on a fast recorder cannot pass an unseen newer place. Once heard, even an
    /// entry beyond the clock's limit gives way to the next checkpoint, just as a book's does.
    func testEpisodeCheckpointsUseTheBookClock() {
        let id = Fixtures.id(1)
        let episode = SyncEpisode(feedID: id, itemID: "ep")
        var position = ReadingPosition(characterOffset: 80)
        position.lastUpdated = Date(timeIntervalSince1970: 100)
        let previous = SyncValueCoding.json(position)
        position.characterOffset = 20
        position.lastUpdated = Date(timeIntervalSince1970: 50)
        let value = SyncValueCoding.json(position)
        for key in [SyncKey.book(id, .position), .feedItem(episode, .position)] {
            let winner = Fixtures.entry(key, previous, wall: 9_000_000_000)
            let fast = SyncStamp(wall: winner.stamp.wall + 100, counter: 7, device: "z")
            let now = Date(timeIntervalSince1970: 200)
            let old = SyncMerge.checkpointStamp(for: key, value: value, previous: winner, held: nil, recorded: fast, now: now)
            XCTAssertLessThan(old, winner.stamp)
            XCTAssertEqual(old.wall, 50_000)
            let fresh = SyncMerge.checkpointStamp(for: key, value: value, previous: winner, held: previous, recorded: fast, now: now)
            XCTAssertEqual(fresh, winner.stamp.next(by: fast.device))
        }
    }

    // MARK: The projection

    /// The same episode can have different book IDs, or no download on one device.
    private func download(_ episode: String, of show: Feed) -> Book {
        var row = Fixtures.book()
        row.feedLink = FeedBookLink(feedID: show.id, itemID: episode)
        row.readingPosition = ReadingPosition(characterOffset: 420)
        row.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 240, label: "Revisit")]
        return row
    }

    /// The projection that a host with one loaded feed gives the recorder.
    private func projected(_ record: FeedRecord, _ library: Library) -> SyncProjection {
        SyncProjection.of(library, contents: [:], feeds: [record.feed], feedRecords: [record.feed.id: record])
    }

    /// On a first short listing a deleted episode takes no slot. A played
    /// episode outside the window keeps its date when the list later widens.
    func testWaitingDatesCountBeforeTheFirstShortListingIsTrimmed() throws {
        let show = feed(folderID: UUID())
        let date = show.subscribedDate
        var record = FeedRecord(feed: show)
        let waiting = [
            SyncEpisode(feedID: show.id, itemID: "guid:gone"): SyncEpisodeState(mark: .deleted(date)),
            SyncEpisode(feedID: show.id, itemID: "guid:heard"): SyncEpisodeState(mark: .setPlayedDate(date))
        ]
        let xml = """
            <rss version="2.0"><channel><title>Show</title>
            <item><guid>gone</guid><title>Deleted</title></item>
            <item><guid>next</guid><title>Next</title><description>New article</description></item>
            <item><guid>heard</guid><title>Played</title></item>
            <item><guid>extra</guid><title>Older</title></item>
            </channel></rss>
            """
        let parsed = try FeedParser.parse(Data(xml.utf8), baseURL: nil)
        var cache = FeedTextCache()
        FeedReconciler.merge(parsed, into: &record, keepEntries: 1, now: date, texts: &cache, waiting: waiting)
        XCTAssertEqual(record.newestItems(1).map(\.id), ["guid:next"])
        XCTAssertTrue(record.item("guid:next")?.summary?.plainText.contains("New article") == true)
        XCTAssertEqual(record.item("guid:gone")?.deletedDate, date)
        XCTAssertEqual(record.item("guid:heard")?.playedDate, date)
        XCTAssertNil(record.item("guid:extra"))
        XCTAssertEqual(record.feed.seenItemDigests?.count, 3)
    }

    /// A publisher can add a guid to a previously unnumbered listing.
    private func entry(_ title: String, _ url: String, guid: String? = nil, on date: Date? = nil) -> String {
        let tag = (guid.map { "<guid>\($0)</guid>" } ?? "") + (date.map { "<pubDate>\($0.ISO8601Format())</pubDate>" } ?? "")
        return """
            <item><title>\(title)</title>\(tag)
            <enclosure url="\(url)" type="audio/mpeg" length="40"/></item>
            """
    }

    /// Read only the entries in the fixture, including any repeated ones.
    private func parsed(_ entries: [String]) throws -> ParsedFeed {
        let rss = "<rss version=\"2.0\"><channel><title>Show</title>\(entries.joined())</channel></rss>"
        return try FeedParser.parse(Data(rss.utf8), baseURL: nil)
    }

    /// B486. Two devices learned the same guid after a download. The old
    /// sync key still names that episode when its first URL is used again.
    func testAcquiredGUIDKeepsTheOriginalLinkAndLeavesTheNewEpisodeItsOwnSyncKey() throws {
        let show = feed(folderID: UUID())
        let now = show.subscribedDate
        let oldURL = "https://show.example/x.mp3"
        let movedURL = "https://show.example/y.mp3"
        let oldID = "enclosure:" + oldURL
        let original = SyncEpisode(feedID: show.id, itemID: oldID)
        let row = download(oldID, of: show)
        let library = Fixtures.library(books: [row])
        var cache = FeedTextCache()

        var prior = FeedRecord(feed: show)
        FeedReconciler.merge(try parsed([entry("A", oldURL)]), into: &prior, keepEntries: -1, now: now, texts: &cache)
        let slot = try XCTUnwrap(prior.index(of: oldID))
        prior.items[slot].state = .downloaded(bookID: row.id)
        prior.items[slot].playedDate = now
        let numbered = try parsed([entry("A", oldURL, guid: "a")])
        FeedReconciler.merge(numbered, into: &prior, keepEntries: -1, now: now, texts: &cache)
        let moved = entry("A", movedURL, guid: "a")
        let newcomer = entry("B", oldURL)
        let otherDate = now.addingTimeInterval(10)
        var otherID: FeedItem.ID?
        for deleted in [false, true] {
            for entries in [[newcomer, moved, moved], [moved, newcomer, newcomer]] {
                var record = prior
                if deleted {
                    let index = try XCTUnwrap(record.index(of: oldID))
                    record.items[index].state = .notDownloaded
                    record.items[index].deletedDate = now
                }
                // A waiting date for B must reach B on the other device.
                var waiting = [original: SyncEpisodeState(mark: .deleted(now))]
                if let otherID {
                    waiting[SyncEpisode(feedID: show.id, itemID: otherID)] = SyncEpisodeState(mark: .setPlayedDate(otherDate))
                }
                let result = FeedReconciler.merge(
                    try parsed(entries), into: &record, keepEntries: -1, now: now, texts: &cache, waiting: waiting
                )
                let fresh = try XCTUnwrap(record.items.first { $0.title == "B" })
                XCTAssertNotEqual(fresh.id, oldID)
                XCTAssertEqual(result.addedItemIDs, [fresh.id])
                if let otherID { XCTAssertEqual(fresh.id, otherID) }
                XCTAssertNil(fresh.deletedDate)
                XCTAssertEqual(fresh.playedDate, otherID == nil ? nil : otherDate)
                XCTAssertEqual(fresh.state, .notDownloaded)
                otherID = fresh.id

                // The fourth refresh starts from disk, with the opposite order.
                let data = try FeedRecordCoding.encoder().encode(record)
                record = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: data)
                let again = FeedReconciler.merge(
                    try parsed(entries.reversed()), into: &record, keepEntries: -1, now: now, texts: &cache
                )
                XCTAssertTrue(again.addedItemIDs.isEmpty)
                XCTAssertEqual(record.items.count, 2)
                XCTAssertEqual(record.item(fresh.id)?.title, "B")
                let kept = try XCTUnwrap(record.item(oldID))
                XCTAssertEqual(kept.guid, "a")
                XCTAssertEqual(kept.enclosure?.url.absoluteString, movedURL)
                XCTAssertEqual(kept.playedDate, now)
                XCTAssertEqual(kept.deletedDate, deleted ? now : nil)
                XCTAssertEqual(kept.state.bookID, deleted ? nil : row.id)
                if !deleted {
                    let values = projected(record, library).values
                    let other = SyncEpisode(feedID: show.id, itemID: fresh.id)
                    XCTAssertNotNil(values[.feedItem(original, .position)])
                    XCTAssertNil(values[.feedItem(other, .position)])
                }
            }
        }
    }

    /// B430 and B486. The model knows episodes by name alone. Change
    /// addresses only after the publisher has supplied a stable guid.
    func testReorderedAndRepeatedListingsKeepEachEpisodesDownloadMarkAndPlace() throws {
        for seed in 0..<12 {
            var random = SyncSeededGenerator(seed: UInt64(seed))
            let show = feed(folderID: UUID())
            var record = FeedRecord(feed: show)
            var cache = FeedTextCache()
            var firstIDs: [String: FeedItem.ID] = [:]
            var books: [String: Book] = [:]
            var played: [String: Date] = [:]
            var names: [String] = []
            for step in 0..<18 {
                let context = "seed \(seed), step \(step)"
                let now = show.subscribedDate.addingTimeInterval(Double(step))
                let adding = step.isMultiple(of: 2)
                if adding {
                    // The index is the file address. The new episode often
                    // takes over a file used in several earlier listings.
                    names.shuffle(using: &random)
                    names.insert("show-\(step)", at: 0)
                }
                // One edition can omit a known guid at the same address.
                // Never hide a first assignment or move its file on that
                // step, since then the listing would give no clue at all.
                let omitted = adding ? nil : names.dropFirst().randomElement(using: &random)
                var entries = names.enumerated().map { index, name in
                    let unnamed = name == omitted || (adding && index == 0 && Bool.random(using: &random))
                    return entry(name, "https://show.example/\(index).mp3", guid: unnamed ? nil : name)
                }
                entries += entries.prefix(Int.random(in: 0...entries.count, using: &random))
                entries.shuffle(using: &random)
                let listing = try parsed(entries)
                if Bool.random(using: &random) {
                    // A refresh prepared off the main actor failed before
                    // publication. Retry from the last successful save.
                    let saved = try FeedRecordCoding.encoder().encode(record)
                    FeedReconciler.merge(listing, into: &record, keepEntries: -1, now: now, texts: &cache)
                    record = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: saved)
                }
                let result = FeedReconciler.merge(listing, into: &record, keepEntries: -1, now: now, texts: &cache)
                XCTAssertEqual(result.addedItemIDs.count, adding ? 1 : 0, context)
                XCTAssertEqual(record.items.count, names.count, context)
                XCTAssertEqual(Set(record.items.map(\.id)).count, names.count, context)
                let values = projected(record, Fixtures.library(books: Array(books.values))).values
                for name in names {
                    let item = try XCTUnwrap(record.items.first { $0.title == name }, context)
                    if let id = firstIDs[name] {
                        XCTAssertEqual(item.id, id, context)
                    } else {
                        firstIDs[name] = item.id
                    }
                    let book = books[name]
                    XCTAssertEqual(item.state.bookID, book?.id, context)
                    XCTAssertEqual(item.playedDate, played[name], context)
                    let episode = SyncEpisode(feedID: show.id, itemID: item.id)
                    let expected = book?.readingPosition.map { SyncValueCoding.json($0) }
                    XCTAssertEqual(values[.feedItem(episode, .position)], expected, context)
                }
                // Change a random mark and save a new place after the check.
                let name = try XCTUnwrap(names.randomElement(using: &random))
                let slot = try XCTUnwrap(record.items.firstIndex { $0.title == name })
                var book = books[name] ?? download(record.items[slot].id, of: show)
                book.readingPosition = ReadingPosition(characterOffset: step + 1)
                books[name] = book
                played[name] = Bool.random(using: &random) ? now : nil
                record.items[slot].state = .downloaded(bookID: book.id)
                record.items[slot].playedDate = played[name]
            }
        }
    }

    /// A daily show can put each episode in one file and drop the one before.
    /// The newcomer is new, even after the first was deleted, and the first
    /// keeps what the listener did. Another that held nothing goes with its
    /// file. A guid that comes late or changes finds the same episode while
    /// its title or its date is still the same.
    func testEachEpisodePutInOneFileGetsARowOfItsOwn() throws {
        let show = feed(folderID: UUID())
        let file = "https://show.example/latest.mp3"
        let editions: [(title: String, day: Double, guid: String?, isNew: Bool)] = [
            ("Two", 2, "2", true), ("Three", 3, nil, true), ("Three", 3, "3", false), ("Three", 3, "three", false),
            ("Three again", 3, "3a", false), ("Three again", 3.5, "3b", false), ("Four", 4, "4", true)
        ]
        for deleted in [false, true] {
            var record = FeedRecord(feed: show)
            var texts = FeedTextCache()
            /// Merges the edition that lists one episode, and returns how many are new.
            func read(_ title: String, _ day: Double, _ guid: String?) throws -> Int {
                let date = show.subscribedDate.addingTimeInterval(day * 86_400)
                let listing = try parsed([entry(title, file, guid: guid, on: date)])
                return FeedReconciler.merge(listing, into: &record, keepEntries: -1, now: date, texts: &texts).newItemIDs.count
            }
            XCTAssertEqual(try read("One", 1, "1"), 1)
            let slot = try XCTUnwrap(record.index(of: "guid:1"))
            record.items[slot].playedDate = show.subscribedDate
            if deleted { record.items[slot].deletedDate = show.subscribedDate } else { record.items[slot].state = .downloaded(bookID: UUID()) }
            let first = record.items[slot]
            for edition in editions {
                let context = "\(edition), deleted \(deleted)"
                XCTAssertEqual(try read(edition.title, edition.day, edition.guid), edition.isNew ? 1 : 0, context)
                XCTAssertEqual(record.item("guid:1"), first, context)
                XCTAssertEqual(record.items.first?.title, edition.title, context)
                XCTAssertNil(record.items.first?.playedDate, context)
            }
            XCTAssertEqual(record.items.map(\.title), ["Four", "One"])
        }
    }

    /// Two devices can miss different editions. Episodes that find the first
    /// one's key taken must not share theirs, or a mark made for B on one
    /// device would reach C on the other.
    func testDevicesThatMissedEditionsGiveEachEpisodeItsOwnKey() throws {
        let show = feed(folderID: UUID())
        let file = "https://show.example/latest.mp3"
        /// The IDs by title after `names`, each listed alone, first without its guid and then with it, and played.
        func ids(_ names: [String]) throws -> [String: FeedItem.ID] {
            var record = FeedRecord(feed: show)
            var texts = FeedTextCache()
            for name in names {
                let date = show.subscribedDate.addingTimeInterval(Double(name.unicodeScalars.first?.value ?? 0) * 86_400)
                for guid in [nil, name] {
                    let listing = try parsed([entry(name, file, guid: guid, on: date)])
                    FeedReconciler.merge(listing, into: &record, keepEntries: -1, now: date, texts: &texts)
                }
                let slot = try XCTUnwrap(record.items.firstIndex { $0.title == name })
                record.items[slot].playedDate = date
            }
            return Dictionary(uniqueKeysWithValues: record.items.map { ($0.title, $0.id) })
        }
        let whole = try ids(["A", "B", "C"]), missed = try ids(["A", "C"])
        XCTAssertEqual(whole["A"], "enclosure:" + file)
        XCTAssertEqual(Set(whole.values).count, 3)
        XCTAssertEqual(missed, whole.filter { $0.key != "B" })
    }

    /// B430. An older reader forgot the guid when one edition omitted
    /// it. Its original sync ID can still identify it after the move.
    func testAnOlderRecordCanRecoverTheGuidMissingFromOneEdition() throws {
        let show = feed(folderID: UUID())
        let file = "https://show.example/original.mp3"
        let original = "guid:original"
        let book = download(original, of: show)
        var texts = FeedTextCache()
        var saved = FeedRecord(feed: show)
        let first = try parsed([entry("Original", file, guid: "original")])
        FeedReconciler.merge(first, into: &saved, keepEntries: -1, now: show.subscribedDate, texts: &texts)
        let index = try XCTUnwrap(saved.index(of: original))
        saved.items[index].state = .downloaded(bookID: book.id)
        saved.items[index].guid = nil
        let data = try FeedRecordCoding.encoder().encode(saved)
        let moved = entry("Original", "https://show.example/moved.mp3", guid: "original")
        let fresh = entry("New", file)
        for entries in [[fresh, moved], [moved, fresh]] {
            var record = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: data)
            FeedReconciler.merge(try parsed(entries), into: &record, keepEntries: -1, now: show.subscribedDate, texts: &texts)
            XCTAssertEqual(record.item(original)?.title, "Original")
            XCTAssertEqual(record.item(downloadedAs: book.id)?.guid, "original")
            XCTAssertEqual(record.items.first { $0.title == "New" }?.state, .notDownloaded)
        }
    }

    /// A newer file at the same guid and newest-N removing the download are both local.
    /// Even with no row at all, the saved baseline still holds the place and mark.
    func testRefreshMovingAnEnclosureAndLosingTheDownloadWriteNoEpisodeChanges() throws {
        let show = feed(folderID: UUID())
        var record = FeedRecord(feed: show)
        var cache = FeedTextCache()
        /// A real read of the same guid under an updated title and enclosure.
        func refresh(_ name: String) throws {
            let rss = """
                <rss version="2.0"><channel><title>Show</title><item><guid>fixed</guid>
                <title>\(name)</title><enclosure url="https://media.example/\(name).mp3"
                length="40" type="audio/mpeg"/></item></channel></rss>
                """
            let parsed = try FeedParser.parse(Data(rss.utf8), baseURL: nil)
            FeedReconciler.merge(parsed, into: &record, keepEntries: 1, now: show.subscribedDate, texts: &cache)
        }
        try refresh("first")
        let item = try XCTUnwrap(record.item("guid:fixed"))
        let row = download(item.id, of: show)
        let episode = SyncEpisode(feedID: show.id, itemID: item.id)
        var library = Fixtures.library(books: [row])
        let original = projected(record, library)
        XCTAssertEqual(original.values.keys.filter { $0.episode == episode }.count, 2)
        XCTAssertFalse(original.values.keys.contains { $0.bookID == row.id })
        var baseline = SyncProjection()
        baseline.absorb(original.values.map { Fixtures.entry($0.key, $0.value, wall: 1) })
        try refresh("second")
        XCTAssertEqual(record.item(item.id)?.enclosure?.url.lastPathComponent, "second.mp3")
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: projected(record, library), atLaunch: false).isEmpty)
        library.books = []
        library.feedShelf.put(row)
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: projected(record, library), atLaunch: false).isEmpty)
        library.feedShelf = FeedShelf()
        let saved = try SyncFormats.encode(baseline)
        let reopened = try JSONDecoder().decode(SyncProjection.self, from: saved)
        XCTAssertTrue(SyncMerge.changes(from: reopened, to: projected(record, library), atLaunch: false).isEmpty)
        XCTAssertNotNil(reopened.values[.feedItem(episode, .position)])
    }

    /// Only a real row can remove a mark. A played episode can also be deleted
    /// without implicitly marking it unplayed on the way out.
    func testEpisodeRemovalsNeedALocalItemAndExplicitChanges() throws {
        let show = feed(folderID: UUID())
        let untouched = FeedItem(id: "no-book", title: "No download", firstSeen: show.subscribedDate)
        var heard = FeedItem(id: "heard", title: "Private", firstSeen: show.subscribedDate)
        heard.playedDate = show.subscribedDate
        let episode = SyncEpisode(feedID: show.id, itemID: heard.id)
        var row = download(heard.id, of: show)
        let mark = try XCTUnwrap(row.bookmarks.first)
        let record = FeedRecord(feed: show, items: [untouched, heard])
        let original = projected(record, Fixtures.library(books: [row]))
        XCTAssertEqual(original.values.keys.compactMap(\.episode), [episode, episode, episode])
        var baseline = SyncProjection()
        baseline.absorb(original.values.map { Fixtures.entry($0.key, $0.value, wall: 1) })
        var later = record
        later.items = [untouched]
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: projected(later, Library()), atLaunch: false).isEmpty)
        row.bookmarks = []
        heard.playedDate = nil
        later.items = [heard]
        let edited = projected(later, Fixtures.library(books: [row]))
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: edited, atLaunch: false),
                       [.feedBookmark(episode, id: mark.id): .null, .feedItem(episode, .played): .null])
        heard.deletedDate = show.subscribedDate
        later.items = [heard]
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: projected(later, Library()), atLaunch: false),
                       [.feedItem(episode, .deleted): SyncValueCoding.json(date: heard.deletedDate)])
    }

    /// A replacement index may start out empty before a delayed feed load.
    /// The first exchange can restore both marks. Only then can a user clear them.
    func testRebuiltEpisodeDoesNotSendRemovalsBeforeTheFirstMerge() throws {
        let show = feed(folderID: UUID())
        var item = FeedItem(id: "heard", title: "Test", firstSeen: show.subscribedDate)
        let row = download(item.id, of: show)
        let mark = try XCTUnwrap(row.bookmarks.first)
        let episode = SyncEpisode(feedID: show.id, itemID: item.id)
        var rebuilt = row
        rebuilt.bookmarks = []
        let empty = projected(FeedRecord(feed: show, items: [item]), Fixtures.library(books: [rebuilt]))
        item.playedDate = item.firstSeen
        let saved = projected(FeedRecord(feed: show, items: [item]), Fixtures.library(books: [row]))
        var baseline = SyncProjection(), hold = SyncLaunchHold()
        baseline.absorb(saved.values.map { Fixtures.entry($0.key, $0.value, wall: 1) })
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: empty, atLaunch: true).isEmpty)
        hold.observeLaunch(baseline: baseline, now: SyncProjection.of(Library(), contents: [:]))
        for _ in 0..<2 {
            hold.observeLaunch(baseline: baseline, now: empty)
            XCTAssertTrue(SyncMerge.changes(from: baseline, to: empty, hold: hold).isEmpty)
        }
        // The index used for settling has no catalogue dates. Keep those in the baseline.
        let landed = SyncProjection.of(Fixtures.library(books: [row]), contents: [:], feeds: [show])
        hold.appliedEpisodes(Set(saved.values.keys))
        hold.settle(baseline: &baseline, now: landed)
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: saved, hold: hold).isEmpty)
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: empty, hold: hold),
                       [.feedBookmark(episode, id: mark.id): .null, .feedItem(episode, .played): .null])
    }

    /// A package can predate the very first visit. Missing a position is
    /// just as old as having an earlier one, even if a bookmark survived.
    func testAnOlderEpisodeWithNoPositionCannotRenameASavedBookmark() throws {
        let show = feed(folderID: UUID())
        var item = FeedItem(id: "heard", title: "Test", firstSeen: show.subscribedDate)
        let episode = SyncEpisode(feedID: show.id, itemID: item.id)
        var row = download(item.id, of: show)
        item.playedDate = Date(timeIntervalSince1970: 500)
        let saved = projected(FeedRecord(feed: show, items: [item]), Fixtures.library(books: [row]))
        let entries = saved.values.map { Fixtures.entry($0.key, $0.value, wall: 1) }
        var baseline = SyncProjection()
        baseline.absorb(entries)
        var old = try XCTUnwrap(row.bookmarks.first)
        old.label = "Previous label"
        let extra = Bookmark(number: 2, chapterIndex: 0, characterOffset: 120)
        row.bookmarks = [old, extra]
        item.playedDate = Date(timeIntervalSince1970: 400)
        let savedPlace = try XCTUnwrap(row.readingPosition)
        for restored in [nil, savedPlace] {
            row.readingPosition = restored
            let now = projected(FeedRecord(feed: show, items: [item]), Fixtures.library(books: [row]))
            let changes = SyncMerge.changes(from: baseline, to: now, atLaunch: true)
            let held = baseline.olderReadingKeys(in: changes, now: now, winners: Fixtures.registers(entries))
            XCTAssertEqual(held.contains(.feedBookmark(episode, id: old.id)), restored == nil)
            XCTAssertFalse(held.contains(.feedBookmark(episode, id: extra.id)))
            XCTAssertTrue(held.contains(.feedItem(episode, .played)))
        }
    }

    /// A feed projects every field, a person's settings among them, and nothing a refresh reads.
    func testProjectionHoldsTheFeedsFields() {
        let folder = BookFolder(name: "Show")
        var show = feed(folderID: folder.id)
        show.itemPolicyOverride = FeedItemPolicy(choice: .onlyNewestListed, newestCount: 3)
        show.deleteDownloadsDaysAfterPlayedOverride = 4
        show.listeningOptions = ListeningOptions(skipsFinished: false)
        // Its own speeds have a key only while they are on (`PlaybackScopeSyncTests`).
        show.playbackScope = PlaybackScope(speech: PlaybackChoices(speed: 300), audio: PlaybackChoices(speed: 1.5))
        let projection = SyncProjection.of(Fixtures.library(folders: [folder]), contents: [:], feeds: [show])
        XCTAssertEqual(projection.values[.feed(show.id, .presence)], .bool(true))
        XCTAssertEqual(projection.values[.feed(show.id, .address)], .string("https://example.com/show.xml"))
        XCTAssertEqual(projection.values[.feed(show.id, .folder)], SyncValueCoding.id(folder.id))
        XCTAssertEqual(projection.values[.feed(show.id, .unsubscribed)], .null)
        XCTAssertEqual(projection.values[.feed(show.id, .deleteAfterPlayed)], .integer(4))
        XCTAssertEqual(
            SyncValueCoding.decode(SyncFeedItemPolicyValue.self, from: projection.values[.feed(show.id, .itemPolicy)] ?? .null)?.policy,
            show.itemPolicyOverride
        )
        XCTAssertEqual(projection.values.keys.filter { $0.feedID == show.id }.count, SyncFeedField.allCases.count)
        XCTAssertFalse(projection.leavesFeedsAlone)
    }

    /// The other device knows neither the local book UUID nor its filename.
    /// The same changes reach a downloaded row and a kept one, and stay
    /// available after a restart even if there is no row to attach them to.
    func testEpisodeWinnersReachBothIndexesAndWaitWithoutADownload() throws {
        let show = feed(folderID: UUID())
        let row = download("guid:fixed", of: show)
        let old = try XCTUnwrap(row.bookmarks.first)
        let episode = SyncEpisode(feedID: show.id, itemID: "guid:fixed")
        let newer = Bookmark(number: 9, chapterIndex: 0, characterOffset: 501, label: "Revisit later")
        let position = ReadingPosition(characterOffset: 601)
        let changes = [
            Fixtures.entry(.feedItem(episode, .position), SyncValueCoding.json(position), wall: 6),
            Fixtures.entry(.feedBookmark(episode, id: old.id), .null, wall: 6),
            Fixtures.entry(.feedBookmark(episode, id: newer.id), SyncValueCoding.json(SyncBookmarkValue(newer)), wall: 6)
        ]
        for kept in [false, true] {
            var library = Library()
            if kept { library.feedShelf.put(row) } else { library.books = [row] }
            let merged = apply(changes, to: library, feeds: [show])
            XCTAssertTrue(merged.feeds.waiting.isEmpty)
            XCTAssertTrue(merged.appliedKeys.isSuperset(of: changes.map(\.key)))
            let updated = try XCTUnwrap(kept ? merged.library.feedShelf.rows.first : merged.library.books.first)
            XCTAssertEqual(updated.id, row.id)
            XCTAssertEqual(updated.filePath, row.filePath)
            XCTAssertEqual(updated.readingPosition?.characterOffset, 601)
            XCTAssertEqual(updated.bookmarks.map(\.id), [newer.id])
            XCTAssertEqual(updated.bookmarks.first?.number, 1)
            XCTAssertEqual(updated.bookmarks.first?.label, newer.label)
            XCTAssertEqual(merged.feeds.rows[episode], row.id)
        }
        let waiting = apply(changes, to: Library(), feeds: [show])
        XCTAssertTrue(waiting.library.books.isEmpty)
        XCTAssertTrue(waiting.booksToAdd.isEmpty)
        XCTAssertEqual(waiting.feeds.waiting[episode]?.position?.characterOffset, 601)
        XCTAssertEqual(waiting.feeds.waiting[episode]?.bookmarks.map(\.id), [newer.id])
        XCTAssertEqual(SyncMerge.waitingEpisodes(in: Fixtures.registers(changes)), waiting.feeds.waiting)
        let stillLoading = apply(changes, to: Library(), feeds: nil)
        XCTAssertTrue(stillLoading.feeds.waitsForFeeds)
        XCTAssertTrue(stillLoading.appliedKeys.isDisjoint(with: changes.map(\.key)))
    }

    /// Between projecting and applying, a download or a refresh can turn a
    /// waiting change into a live one. A second pass sees the actual row.
    func testAListingOrDownloadThatArrivesDuringTheMergeGetsOneMorePass() throws {
        let show = feed(folderID: UUID())
        let episode = SyncEpisode(feedID: show.id, itemID: "one")
        let changes = [
            Fixtures.entry(.feedItem(episode, .position), SyncValueCoding.json(ReadingPosition(characterOffset: 60)), wall: 1),
            Fixtures.entry(.feedItem(episode, .played), SyncValueCoding.json(date: show.subscribedDate), wall: 2)
        ]
        let waiting = apply(changes, to: Library(), feeds: [show]).feeds
        let unrelated = FeedItem(id: "two", title: "Two", firstSeen: show.subscribedDate)
        var record = FeedRecord(feed: show, items: [unrelated])
        XCTAssertFalse(waiting.hasArrival(from: Library(), to: Library(), before: [:], now: [show.id: record]))
        record.items.append(FeedItem(id: "one", title: "One", firstSeen: show.subscribedDate))
        let listed = [show.id: record]
        XCTAssertTrue(waiting.hasArrival(from: Library(), to: Library(), before: [:], now: listed))
        var row = download("one", of: show)
        row.readingPosition = nil
        let landed = Fixtures.library(books: [row])
        XCTAssertTrue(waiting.hasArrival(from: Library(), to: landed, before: listed, now: listed))
        let next = SyncMerge.apply(Fixtures.registers(changes), to: landed, feeds: [show], voices: nil, feedRecords: listed)
        XCTAssertEqual(next.library.books.first?.readingPosition?.characterOffset, 60)
        XCTAssertEqual(next.feeds.edits[show.id]?.first?.mark, .setPlayedDate(show.subscribedDate))
        XCTAssertFalse(next.feeds.hasArrival(from: landed, to: landed, before: listed, now: listed))
    }

    /// Only a played decision changes a played date. Delete Episode stands
    /// even against a newer checkpoint made while its source was offline.
    func testEpisodeDeletionStandsAgainstLaterPlaybackAndInvalidDatesDoNothing() throws {
        let show = feed(folderID: UUID())
        let item = FeedItem(id: "episode", title: "Test", firstSeen: show.subscribedDate)
        let record = FeedRecord(feed: show, items: [item])
        let row = download(item.id, of: show)
        let episode = SyncEpisode(feedID: show.id, itemID: item.id)
        let deleted = Fixtures.entry(.feedItem(episode, .deleted), SyncValueCoding.json(date: item.firstSeen), wall: 1)
        let played = Fixtures.entry(.feedItem(episode, .played), SyncValueCoding.json(date: item.firstSeen), wall: 2)
        let later = Fixtures.entry(.feedItem(episode, .position), SyncValueCoding.json(ReadingPosition(characterOffset: 600)), wall: 3)
        /// Merge while the download still exists, before the host checks whether it is busy.
        func merging(_ changes: [SyncEntry]) -> SyncApplication {
            SyncMerge.apply(Fixtures.registers(changes), to: Fixtures.library(books: [row]), feeds: [record.feed],
                            voices: nil, feedRecords: [show.id: record])
        }
        let heard = merging([played])
        XCTAssertEqual(heard.feeds.edits[show.id]?.first?.mark, .setPlayedDate(item.firstSeen))
        XCTAssertTrue(heard.feeds.waiting.isEmpty)
        let gone = merging([deleted, played, later])
        XCTAssertEqual(gone.feeds.edits[show.id]?.map(\.mark), [.deleted(item.firstSeen)])
        XCTAssertEqual(gone.library.books.first, row)
        XCTAssertEqual(gone.feeds.waiting[episode]?.mark, .deleted(item.firstSeen))
        XCTAssertNil(gone.feeds.waiting[episode]?.position)
        let unreadable = merging([Fixtures.entry(deleted.key, .string("a future date layout"), wall: 4)])
        XCTAssertFalse(unreadable.appliedKeys.contains(deleted.key))
        XCTAssertTrue(unreadable.feeds.edits.isEmpty)
    }

    /// A local checkpoint while the merge waits wins its field. A row whose
    /// file went just then can still take the place on its shelf.
    func testEpisodeChangingDuringTheMergeKeepsTheListenersCheckpoint() throws {
        let show = feed(folderID: UUID())
        var row = download("episode", of: show)
        let start = Fixtures.library(books: [row])
        let key = SyncKey.feedItem(SyncEpisode(feedID: show.id, itemID: "episode"), .position)
        let entry = Fixtures.entry(key, SyncValueCoding.json(ReadingPosition(characterOffset: 540)), wall: 40)
        let application = apply([entry], to: start, feeds: [show])
        var shelf = Library()
        shelf.feedShelf.put(row)
        let moved = SyncRowMerge.make(applying: application, start: start, current: shelf, added: [])
        XCTAssertEqual(moved.library.feedShelf.rows.first?.readingPosition?.characterOffset, 540)
        XCTAssertTrue(moved.appliedKeys(of: application, failed: []).contains(key))
        row.readingPosition = ReadingPosition(characterOffset: 610)
        let current = Fixtures.library(books: [row])
        let changed = SyncRowMerge.make(applying: application, start: start, current: current, added: [])
        XCTAssertEqual(changed.library.books.first?.readingPosition?.characterOffset, 610)
        XCTAssertFalse(changed.appliedKeys(of: application, failed: []).contains(key))
    }

    /// Standard listening options project as none, as the record stores none.
    func testStandardListeningOptionsProjectAsNone() {
        let folder = BookFolder(name: "Show")
        var show = feed(folderID: folder.id)
        show.listeningOptions = .standard
        let projection = SyncProjection.of(Fixtures.library(folders: [folder]), contents: [:], feeds: [show])
        XCTAssertEqual(projection.values[.feed(show.id, .listening)], .null)
    }

    /// A projection made without the feeds holds no feed key and says so.
    func testProjectionWithoutFeedsLeavesThemAlone() {
        let projection = SyncProjection.of(Fixtures.library(), contents: [:])
        XCTAssertTrue(projection.leavesFeedsAlone)
        XCTAssertFalse(projection.values.keys.contains { $0.feedID != nil })
    }

    /// FU157. An older version can read the smaller JSON and write it
    /// back with indentation. All receipts must still reach sync even
    /// though only one of those episodes remains in the list.
    @MainActor
    func testCompactFeedRecordsKeepEveryReceiptAcrossRestartAndSync() async throws {
        /// The keys the version before merge IDs knew, with its date coding.
        struct PreviousRecord: Codable {
            let formatVersion: Int
            let feed: Feed
            let items: [FeedItem]
        }

        let directory = try makeSandboxDirectory("ReceiptSizes").appendingPathComponent("Feeds", isDirectory: true)
        let folder = BookFolder(name: "Show")
        var show = feed(folderID: folder.id)
        var item = FeedItem(id: "guid:current", title: "Current", firstSeen: show.subscribedDate)
        var receipts = Set((0..<9_999).map { String(format: "%064llx", UInt64($0)) })
        receipts.insert(WebFetcher.digest(ofText: item.id))
        show.rememberItems(receipts)
        item.playedDate = show.subscribedDate
        item.state = .downloaded(bookID: UUID())
        var record = FeedRecord(feed: show, items: [item])
        record.mergeID = UUID()
        let writer = FeedStore(location: .folder(directory), failureCenter: PersistenceFailureCenter())
        await writer.load()
        writer.add(record)
        await writer.flush()

        let file = FeedPaths.recordFile(of: show.id, in: directory)
        let compact = try Data(contentsOf: file)
        let indented = try FeedRecordCoding.encoder().encode(record)
        XCTAssertGreaterThanOrEqual(indented.count - compact.count, 70_000)
        let previous = try FeedRecordCoding.decoder().decode(PreviousRecord.self, from: compact)
        XCTAssertEqual(previous.formatVersion, 1)
        XCTAssertEqual(previous.feed, show)
        XCTAssertEqual(previous.items, [item])
        let oldData = try FeedRecordCoding.encoder().encode(previous)
        let upgraded = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: oldData)
        XCTAssertNil(upgraded.mergeID)
        XCTAssertEqual(upgraded.feed, show)
        XCTAssertEqual(upgraded.items, [item])

        let reader = FeedStore(location: .folder(directory), failureCenter: PersistenceFailureCenter())
        await reader.load()
        XCTAssertEqual(reader.record(of: show.id), record)
        let library = Fixtures.library(folders: [folder])
        let values = SyncProjection.of(library, contents: [:], feeds: reader.feedsForSync).values
        let entries = values.compactMap { key, value -> SyncEntry? in
            guard case .feedSeen = key else { return nil }
            return Fixtures.entry(key, value, wall: 1)
        }
        XCTAssertEqual(entries.count, receipts.count)
        let other = feed(folderID: folder.id)
        let application = apply(entries, to: library, feeds: [other])
        XCTAssertEqual(application.feeds.feedsToChange.first?.seenItemDigests, receipts)
    }

    /// Seen, played and deleted rows travel identically. Independently
    /// subscribed copies share those receipts but unrelated feeds do not.
    func testReceiptsSurviveSeparateSubscriptionsAndNeverReviveAFeed() throws {
        let folder = BookFolder(name: "Show")
        let library = Fixtures.library(folders: [folder])
        let show = feed(folderID: folder.id)
        let rows = ["seen", "played", "removed"].map { id in
            var item = FeedItem(id: id, title: "Private", firstSeen: show.subscribedDate)
            if id == "played" { item.playedDate = show.subscribedDate }
            if id == "removed" { item.deletedDate = show.subscribedDate }
            return item
        }
        let record = FeedRecord(feed: show, items: rows)
        let projected = SyncProjection.of(library, contents: [:], feeds: [record.feed])
        let receipts = projected.values.compactMap { key, value -> SyncEntry? in
            guard case .feedSeen = key else { return nil }
            XCTAssertEqual(SyncKey(text: key.text), key)
            XCTAssertFalse(key.text.contains("example.com"))
            XCTAssertEqual(value, .bool(true))
            return Fixtures.entry(key, value, wall: 9)
        }
        XCTAssertEqual(receipts.count, 3)
        XCTAssertNil(SyncKey(text: "feedSeen/example.com/played"))
        var local = feed(folderID: folder.id)
        local.rememberItems([WebFetcher.digest(ofText: "local")])
        let result = apply(receipts, to: library, feeds: [local])
        let updated = try XCTUnwrap(result.feeds.feedsToChange.first)
        XCTAssertEqual(updated.seenItemDigests?.count, 4)
        XCTAssertTrue(apply(receipts, to: library, feeds: [updated]).feeds.isEmpty)
        XCTAssertTrue(apply(receipts, to: library, feeds: [feed(address: "https://example.org", folderID: folder.id)]).feeds.isEmpty)
        let removal = Fixtures.entry(.feed(show.id, .presence), .null, wall: 5)
        XCTAssertEqual(apply(receipts + [removal], to: library, feeds: [show]).feeds.feedsToRemove, [show.id])
    }

    // MARK: What changed

    /// The baseline of `feeds` in `library`, as a device that recorded them holds it.
    private func baseline(of library: Library, feeds: [Feed]) -> SyncProjection {
        var baseline = SyncProjection()
        let now = SyncProjection.of(library, contents: [:], feeds: feeds)
        baseline.absorb(now.values.map { Fixtures.entry($0.key, $0.value, wall: 1) })
        return baseline
    }

    /// A refresh that changes the feed's own title, size, and newest date changes no key.
    func testRefreshAloneChangesNothing() {
        let folder = BookFolder(name: "Show")
        let library = Fixtures.library(folders: [folder])
        var show = feed(folderID: folder.id)
        let known = baseline(of: library, feeds: [show])
        show.title = "The Show, renamed by its publisher"
        show.entryTotal = FeedEntryTotal(count: 381)
        show.newestItemDate = Date(timeIntervalSince1970: 50_000)
        show.isSerial = true
        let now = SyncProjection.of(library, contents: [:], feeds: [show])
        XCTAssertTrue(SyncMerge.changes(from: known, to: now, atLaunch: false).isEmpty)
    }

    /// A setting a person changed is the one change.
    func testSettingChangeIsRecorded() {
        let folder = BookFolder(name: "Show")
        let library = Fixtures.library(folders: [folder])
        var show = feed(folderID: folder.id)
        let known = baseline(of: library, feeds: [show])
        show.unsubscribedDate = Date(timeIntervalSince1970: 9_000)
        let changes = SyncMerge.changes(from: known, to: SyncProjection.of(library, contents: [:], feeds: [show]), atLaunch: false)
        XCTAssertEqual(Array(changes.keys), [.feed(show.id, .unsubscribed)])
    }

    /// Without the feeds, nothing about them is reported; with none, each is reported removed once.
    func testFeedsNotLoadedReportNoRemoval() {
        let folder = BookFolder(name: "Show")
        let library = Fixtures.library(folders: [folder])
        let show = feed(folderID: folder.id)
        let known = baseline(of: library, feeds: [show])
        XCTAssertTrue(SyncMerge.changes(from: known, to: SyncProjection.of(library, contents: [:]), atLaunch: false).isEmpty)
        let gone = SyncMerge.changes(from: known, to: SyncProjection.of(library, contents: [:], feeds: []), atLaunch: false)
        XCTAssertEqual(gone, [.feed(show.id, .presence): .null])
        XCTAssertTrue(SyncMerge.changes(from: known, to: SyncProjection.of(library, contents: [:], feeds: []), atLaunch: true).isEmpty)
    }

    /// A listening option a later TextMouth added is no change here, so no copy without it is recorded (V04). It doesn't
    /// keep the choices beside it from arriving either.
    func testLaterListeningFieldIsNoChange() {
        let folder = BookFolder(name: "Show")
        let library = Fixtures.library(folders: [folder])
        var show = feed(folderID: folder.id)
        show.listeningOptions = ListeningOptions(skipsFinished: false)
        guard case .object(var members) = SyncFeedValues.value(of: .listening, in: show) else { return XCTFail("No options") }
        members["someLaterOption"] = .bool(true)
        var known = SyncProjection()
        known.absorb(SyncProjection.of(library, contents: [:], feeds: [show]).values.map { Fixtures.entry($0.key, $0.value, wall: 1) })
        known.absorb([Fixtures.entry(.feed(show.id, .listening), .object(members), wall: 2)])
        XCTAssertTrue(SyncMerge.changes(from: known, to: SyncProjection.of(library, contents: [:], feeds: [show]), atLaunch: false).isEmpty)
        // And applying it changes nothing here.
        let application = apply([Fixtures.entry(.feed(show.id, .listening), .object(members), wall: 2)], to: library, feeds: [show])
        XCTAssertTrue(application.feeds.feedsToChange.isEmpty)
        XCTAssertTrue(application.appliedKeys.contains(.feed(show.id, .listening)))

        members["predownloadsNext"] = .bool(false)
        let chosen = apply([Fixtures.entry(.feed(show.id, .listening), .object(members), wall: 3)], to: library, feeds: [show])
        let options = chosen.feeds.feedsToChange.first?.listeningOptions
        XCTAssertEqual(options, ListeningOptions(skipsFinished: false, predownloadsNext: false))
        XCTAssertEqual(options?.unreadable.isEmpty, true, "this feed's options go on syncing")
        XCTAssertTrue(chosen.appliedKeys.contains(.feed(show.id, .listening)))
    }

    /// A baseline holding feed keys saves and reads back as itself.
    func testBaselineWithFeedsRoundTrips() throws {
        let folder = BookFolder(name: "Show")
        let known = baseline(of: Fixtures.library(folders: [folder]), feeds: [feed(folderID: folder.id)])
        let data = try SyncValueCoding.makeEncoder().encode(known)
        XCTAssertEqual(try SyncValueCoding.makeDecoder().decode(SyncProjection.self, from: data), known)
    }

    // MARK: Applying to this device's feeds

    /// Another device's settings reach this device's feed, and are noted as applied.
    func testSettingsAreApplied() throws {
        let folder = BookFolder(name: "Show")
        let mine = feed(folderID: folder.id)
        var theirs = mine
        theirs.itemPolicyOverride = FeedItemPolicy(choice: .everyListedDownloadsByHand, newestCount: 7)
        theirs.deleteDownloadsDaysAfterPlayedOverride = 2
        theirs.listeningOptions = ListeningOptions(predownloadsNext: false)
        theirs.unsubscribedDate = Date(timeIntervalSince1970: 8_000)
        let application = apply(entries(of: theirs, wall: 5), to: Fixtures.library(folders: [folder]), feeds: [mine])
        let changed = try XCTUnwrap(application.feeds.feedsToChange.first)
        XCTAssertEqual(changed.itemPolicyOverride, theirs.itemPolicyOverride)
        XCTAssertEqual(changed.deleteDownloadsDaysAfterPlayedOverride, 2)
        XCTAssertEqual(changed.listeningOptions, theirs.listeningOptions)
        XCTAssertEqual(changed.unsubscribedDate, theirs.unsubscribedDate)
        XCTAssertEqual(changed.title, mine.title)
        for field in SyncFeedField.allCases { XCTAssertTrue(application.appliedKeys.contains(.feed(mine.id, field)), "\(field)") }
        XCTAssertTrue(application.feeds.feedsToAdd.isEmpty)
    }

    /// The same values again change nothing.
    func testSameValuesChangeNothing() {
        let folder = BookFolder(name: "Show")
        let mine = feed(folderID: folder.id)
        let application = apply(entries(of: mine, wall: 5), to: Fixtures.library(folders: [folder]), feeds: [mine])
        XCTAssertTrue(application.feeds.isEmpty)
    }

    /// A choice this TextMouth doesn't know is left alone and offered again.
    func testUnknownChoiceIsNotApplied() {
        let folder = BookFolder(name: "Show")
        let mine = feed(folderID: folder.id)
        for entry in [
            Fixtures.entry(.feed(mine.id, .itemPolicy), .object(["choice": .string("later"), "newestCount": .integer(2)]), wall: 5),
            Fixtures.entry(.feed(mine.id, .listening), .object(["continuation": .string("later"), "skipsFinished": .bool(true)]), wall: 5),
        ] {
            let application = apply([entry], to: Fixtures.library(folders: [folder]), feeds: [mine])
            XCTAssertTrue(application.feeds.feedsToChange.isEmpty, entry.key.text)
            XCTAssertFalse(application.appliedKeys.contains(entry.key), entry.key.text)
        }
    }

    /// Without this device's feeds nothing is applied, and the application says feed keys wait.
    func testFeedsNotLoadedWait() {
        let folder = BookFolder(name: "Show")
        let show = feed(folderID: folder.id)
        let application = apply(entries(of: show, wall: 5), to: Fixtures.library(folders: [folder]), feeds: nil)
        XCTAssertTrue(application.feeds.waitsForFeeds)
        XCTAssertTrue(application.feeds.isEmpty)
        XCTAssertFalse(application.appliedKeys.contains { $0.feedID != nil })
        XCTAssertFalse(apply([], to: Fixtures.library(), feeds: nil).feeds.waitsForFeeds)
    }

    // MARK: Feeds another device added

    /// A feed another device subscribed to is made here from its address, date, folder, and settings.
    func testNewFeedIsAdded() throws {
        let folder = BookFolder(name: "Show")
        var theirs = feed(folderID: folder.id, subscribed: 4_000)
        theirs.itemPolicyOverride = FeedItemPolicy(choice: .onlyNewestListed, newestCount: 5)
        let library = Fixtures.library(folders: [folder])
        let application = apply(entries(of: theirs, wall: 5), to: library, feeds: [])
        let added = try XCTUnwrap(application.feeds.feedsToAdd.first)
        XCTAssertEqual(added.id, theirs.id)
        XCTAssertEqual(added.feedURL, theirs.feedURL)
        XCTAssertEqual(added.folderID, folder.id)
        XCTAssertEqual(added.subscribedDate, theirs.subscribedDate)
        XCTAssertEqual(added.itemPolicyOverride, theirs.itemPolicyOverride)
        XCTAssertTrue(added.isSubscribed)
        for field in SyncFeedField.allCases { XCTAssertTrue(application.appliedKeys.contains(.feed(theirs.id, field)), "\(field)") }
    }

    /// A feed arriving with its folder in the same merge lands in that folder.
    func testNewFeedLandsInItsNewFolder() throws {
        let folderID = Fixtures.id(40)
        let theirs = feed(folderID: folderID)
        let folderEntries = [
            Fixtures.entry(.folder(folderID, .presence), .bool(true), wall: 5, device: "b"),
            Fixtures.entry(.folder(folderID, .name), .string("Show"), wall: 5, device: "b"),
            Fixtures.entry(.folder(folderID, .parent), .null, wall: 5, device: "b"),
        ]
        let application = apply(folderEntries + entries(of: theirs, wall: 5), to: Fixtures.library(), feeds: [])
        XCTAssertEqual(application.library.folders.map(\.id), [folderID])
        XCTAssertEqual(application.feeds.feedsToAdd.map(\.folderID), [folderID])
    }

    /// A feed whose address, date, or folder hasn't arrived waits, its keys unapplied.
    func testIncompleteFeedWaits() {
        let folder = BookFolder(name: "Show")
        let theirs = feed(folderID: folder.id)
        let library = Fixtures.library(folders: [folder])
        for missing in SyncFeedValues.originFields {
            let partial = entries(of: theirs, wall: 5).filter { $0.key != .feed(theirs.id, missing) }
            let application = apply(partial, to: library, feeds: [])
            XCTAssertTrue(application.feeds.feedsToAdd.isEmpty, "\(missing)")
            XCTAssertFalse(application.appliedKeys.contains(.feed(theirs.id, .presence)), "\(missing)")
        }
        // A folder that lands nowhere: a feed needs a folder of its own.
        let elsewhere = feed(folderID: Fixtures.id(99))
        XCTAssertTrue(apply(entries(of: elsewhere, wall: 5), to: library, feeds: []).feeds.feedsToAdd.isEmpty)
    }

    /// A feed whose address this device subscribes already is not added again, whatever its scheme.
    func testSameAddressIsNotAddedTwice() {
        let folder = BookFolder(name: "Show")
        let other = BookFolder(name: "Show Again")
        let mine = feed(address: "https://Example.com/show.xml/", folderID: folder.id)
        let theirs = feed(address: "http://example.com/show.xml", folderID: other.id)
        let application = apply(entries(of: theirs, wall: 5), to: Fixtures.library(folders: [folder, other]), feeds: [mine])
        XCTAssertTrue(application.feeds.feedsToAdd.isEmpty)
        XCTAssertFalse(application.appliedKeys.contains(.feed(theirs.id, .presence)))
    }

    /// Of two new feeds of one address, the older is added, whichever order they come in.
    func testOlderOfTwoNewCopiesIsAdded() {
        let first = BookFolder(name: "One")
        let second = BookFolder(name: "Two")
        let older = feed(id: Fixtures.id(2), folderID: first.id, subscribed: 1_000)
        let younger = feed(id: Fixtures.id(1), folderID: second.id, subscribed: 2_000)
        let library = Fixtures.library(folders: [first, second])
        for order in [[older, younger], [younger, older]] {
            let application = apply(order.flatMap { entries(of: $0, wall: 5) }, to: library, feeds: [])
            XCTAssertEqual(application.feeds.feedsToAdd.map(\.id), [older.id])
            XCTAssertFalse(application.appliedKeys.contains(.feed(younger.id, .presence)))
        }
    }

    /// Independent copies share a redirect, but a later subscription must
    /// never inherit a deleted copy's waiting places or its episode deletions.
    func testSubscriptionAliasesFollowRedirectsAndExcludeRetiredCopies() throws {
        let folder = BookFolder(name: "Show")
        let first = feed(folderID: folder.id, subscribed: 1)
        let second = feed(address: "http://Example.com/show.xml/", folderID: folder.id, subscribed: 2)
        let fresh = feed(folderID: folder.id, subscribed: 3)
        let key = SyncKey.feedItem(SyncEpisode(feedID: second.id, itemID: "same"), .deleted)
        let mark = Fixtures.entry(key, SyncValueCoding.json(date: first.subscribedDate), wall: 9)
        var before = Fixtures.registers(entries(of: first, wall: 1) + entries(of: second, wall: 2) + [mark])
        let aliases = SyncFeedAliases(before)
        let moved = Fixtures.entry(.feed(second.id, .address), .string("https://new.example/show"), wall: 10)
        let sent = aliases.sending([moved], over: before)
        XCTAssertEqual(Set(sent.map(\.key)), [.feed(first.id, .address), moved.key])
        let shared = SyncKey.feedItem(SyncEpisode(feedID: first.id, itemID: "same"), .deleted)
        before.merge(sent)
        XCTAssertEqual(SyncFeedAliases(before).sharing(before).entries[shared]?.value, mark.value)
        let firstEpisode = SyncEpisode(feedID: first.id, itemID: "same")
        let offline = SyncMerge.waitingEpisodes(in: before, for: [first.id])
        XCTAssertEqual(Set(offline.keys), [firstEpisode])
        XCTAssertEqual(offline[firstEpisode]?.mark, .deleted(first.subscribedDate))
        let gone = [first, second].map { Fixtures.entry(.feed($0.id, .presence), .null, wall: 20) }
        var later = Fixtures.registers(entries(of: first, wall: 1) + entries(of: second, wall: 2) + [mark] + gone)
        later.merge(entries(of: fresh, wall: 21))
        XCTAssertTrue(SyncMerge.waitingEpisodes(in: later).isEmpty)
        let merged = SyncMerge.apply(later, to: Fixtures.library(folders: [folder]), feeds: [fresh], voices: nil)
        XCTAssertTrue(merged.feeds.waiting.isEmpty)
        XCTAssertTrue(merged.feeds.edits.isEmpty)
    }

    /// One device retires the older subscription before hearing what the
    /// other just played on the new one. Its handover has the old place
    /// and a bookmark the listener removed. Either outbox may arrive first.
    func testAnOfflineRetirementCannotLoseANewPlaceOrRestoreABookmark() throws {
        let old = feed(folderID: UUID(), subscribed: 1), new = feed(folderID: UUID(), subscribed: 2)
        let first = SyncEpisode(feedID: old.id, itemID: "one"), second = SyncEpisode(feedID: new.id, itemID: "one")
        let mark = UUID()
        let original = Fixtures.registers(entries(of: old, wall: 1) + entries(of: new, wall: 2) + [
            Fixtures.entry(.feedItem(first, .position), .string("12"), wall: 3),
            Fixtures.entry(.feedBookmark(first, id: mark), .string("11"), wall: 4),
        ])
        let aliases = SyncFeedAliases(original)
        let heard = aliases.sending([
            Fixtures.entry(.feedItem(second, .position), .string("49"), wall: 19),
            Fixtures.entry(.feedBookmark(second, id: mark), .null, wall: 21),
        ], over: original)
        let gone = Fixtures.entry(.feed(old.id, .presence), .null, wall: 20, device: "a")
        let retired = aliases.sending([gone], over: original)
        for seed in 1...60 {
            var random = SyncSeededGenerator(seed: UInt64(seed))
            var registers = original
            // Repeat one file, as after an interrupted save of its cursor.
            for batch in [heard, retired, Bool.random(using: &random) ? heard : retired].shuffled(using: &random) {
                registers.merge(batch.shuffled(using: &random))
                if Bool.random(using: &random) {
                    registers = try JSONDecoder().decode(SyncRegisters.self, from: JSONEncoder().encode(registers))
                }
            }
            let shared = SyncFeedAliases(registers).sharing(registers, with: [new.id]).entries
            XCTAssertEqual(shared[.feedItem(second, .position)]?.value, .string("49"), "seed \(seed)")
            XCTAssertEqual(shared[.feedBookmark(second, id: mark)]?.value, .null, "seed \(seed)")
            XCTAssertEqual(shared[gone.key]?.value, .null, "seed \(seed)")
        }
    }

    /// However the copies of one feed come and go, each that stays has what any of them was given last, and none that was
    /// deleted comes back (B381).
    func testWhatCopiesWereGivenOutlivesTheOnesThatGo() {
        for seed in 1...150 {
            var random = SyncSeededGenerator(seed: UInt64(seed))
            var registers = SyncRegisters(), live: [Feed] = [], gone: Set<UUID> = [], given: [GivenToCopy: JSONValue] = [:]
            for wall in Int64(10)...50 {
                var changes: [SyncEntry] = []
                if live.count > 1, Int.random(in: 0..<4, using: &random) == 0 {
                    let copy = live.remove(at: .random(in: 0..<live.count, using: &random))
                    gone.insert(copy.id)
                    changes.append(Fixtures.entry(.feed(copy.id, .presence), .null, wall: wall))
                } else if live.isEmpty || (live.count < 3 && Int.random(in: 0..<4, using: &random) == 0) {
                    let added = feed(folderID: UUID(), subscribed: .random(in: 1...9_000, using: &random))
                    live.append(added)
                    registers.merge(entries(of: added, wall: 1))
                    // It shares a choice made before it was there only as long as the copies that choice was made for.
                    given[.choice] = nil
                }
                // What a copy that stays is given goes in one batch with the removal of another.
                for what in GivenToCopy.allCases where Int.random(in: 0..<4, using: &random) == 0 {
                    guard let copy = live.randomElement(using: &random) else { continue }
                    given[what] = .string("\(wall)")
                    changes.append(Fixtures.entry(what.key(in: copy.id), .string("\(wall)"), wall: wall, device: "z"))
                }
                registers.merge(SyncFeedAliases(registers).sending(changes, over: registers))

                let shared = SyncFeedAliases(registers).sharing(registers, with: Set(live.map(\.id))).entries
                for copy in live {
                    for (what, value) in given {
                        XCTAssertEqual(shared[what.key(in: copy.id)]?.value, value, "seed \(seed), step \(wall), \(what)")
                    }
                }
                let back = registers.entries.values.filter { entry in
                    guard let id = entry.key.feedID, gone.contains(id) else { return false }
                    return registers.entries[.feed(id, .presence)].map { entry.stamp > $0.stamp } ?? true
                }
                XCTAssertEqual(back.map(\.key), [], "seed \(seed), step \(wall)")
            }
        }
    }

    /// What the random test gives a copy: a place in one of two episodes, or a choice for the whole feed.
    private enum GivenToCopy: CaseIterable {
        case one, two, choice

        /// The key it is under in the feed `id`.
        func key(in id: UUID) -> SyncKey {
            self == .choice ? .feed(id, .itemPolicy) : .feedItem(SyncEpisode(feedID: id, itemID: "\(self)"), .position)
        }
    }

    /// A new feed is not put in a folder another feed lists in.
    func testNewFeedIsNotPutInAnotherFeedsFolder() {
        let folder = BookFolder(name: "News")
        let mine = feed(address: "https://one.example/news.xml", folderID: folder.id)
        let theirs = feed(address: "https://two.example/news.xml", folderID: folder.id)
        let application = apply(entries(of: theirs, wall: 5), to: Fixtures.library(folders: [folder]), feeds: [mine])
        XCTAssertTrue(application.feeds.feedsToAdd.isEmpty)
        XCTAssertFalse(application.appliedKeys.contains(.feed(theirs.id, .presence)))
    }

    // MARK: Removals

    /// Delete Feed… elsewhere removes the feed here; a later setting elsewhere brings it back.
    func testRemovalStandsUnlessLater() {
        let folder = BookFolder(name: "Show")
        let mine = feed(folderID: folder.id)
        let library = Fixtures.library(folders: [folder])
        let removal = Fixtures.entry(.feed(mine.id, .presence), .null, wall: 9)
        let removed = apply(entries(of: mine, wall: 5) + [removal], to: library, feeds: [mine])
        XCTAssertEqual(removed.feeds.feedsToRemove, [mine.id])
        XCTAssertTrue(removed.appliedKeys.contains(removal.key))

        let later = Fixtures.entry(.feed(mine.id, .deleteAfterPlayed), .integer(3), wall: 12)
        let revived = apply(entries(of: mine, wall: 5) + [removal, later], to: library, feeds: [mine])
        XCTAssertTrue(revived.feeds.feedsToRemove.isEmpty)
        XCTAssertEqual(revived.entriesToRecord[.feed(mine.id, .presence)], .bool(true))
        XCTAssertEqual(revived.feeds.feedsToChange.first?.deleteDownloadsDaysAfterPlayedOverride, 3)
    }

    /// A feed this device lacks whose removal stands is not added.
    func testRemovedFeedIsNotAdded() {
        let folder = BookFolder(name: "Show")
        let theirs = feed(folderID: folder.id)
        let removal = Fixtures.entry(.feed(theirs.id, .presence), .null, wall: 9)
        let application = apply(entries(of: theirs, wall: 5) + [removal], to: Fixtures.library(folders: [folder]), feeds: [])
        XCTAssertTrue(application.feeds.feedsToAdd.isEmpty)
        XCTAssertTrue(application.feeds.feedsToRemove.isEmpty)
    }

    /// The baseline forgets every key of a feed whose removal it takes.
    func testBaselineForgetsARemovedFeed() {
        let folder = BookFolder(name: "Show")
        let show = feed(folderID: folder.id)
        var known = baseline(of: Fixtures.library(folders: [folder]), feeds: [show])
        known.absorb([Fixtures.entry(.feed(show.id, .presence), .null, wall: 9)])
        XCTAssertFalse(known.values.keys.contains { $0.feedID == show.id })
    }

    // MARK: Folders

    /// Two feeds of one title keep distinct folders on every device. A
    /// previous fold still names the original folder, so it can be repaired.
    func testDifferentFeedsOfOneTitleKeepBothFoldersAndSkipTakenNames() throws {
        let first = BookFolder(id: Fixtures.id(81), name: "News")
        let second = BookFolder(id: Fixtures.id(82), name: "News")
        let occupied = BookFolder(id: Fixtures.id(83), name: "NEWS 2")
        let a = feed(address: "https://one.example/news", folderID: first.id, subscribed: 10)
        let b = feed(address: "https://two.example/news", folderID: second.id, subscribed: 20)
        let shows = entries(of: a, wall: 2) + entries(of: b, wall: 1)
        let folders = [first, second].flatMap { folder in
            [
                Fixtures.entry(.folder(folder.id, .presence), .bool(true), wall: 1),
                Fixtures.entry(.folder(folder.id, .name), .string(folder.name), wall: 1),
                Fixtures.entry(.folder(folder.id, .parent), .null, wall: 1)
            ]
        }
        let previous = Fixtures.entry(.folder(second.id, .presence), SyncValueCoding.id(first.id), wall: 4)
        for olderFold in [false, true] {
            let all = shows + folders + (olderFold ? [previous] : [])
            let result = apply(all, to: Fixtures.library(folders: [occupied]), feeds: [])
            XCTAssertEqual(Set(result.feeds.feedsToAdd.map(\.folderID)), [first.id, second.id])
            XCTAssertEqual(result.library.folders.first { $0.id == first.id }?.name, "News")
            XCTAssertEqual(result.library.folders.first { $0.id == second.id }?.name, "News 3")
            XCTAssertEqual(result.entriesToRecord[.folder(second.id, .name)], .string("News 3"))
            if olderFold { XCTAssertEqual(result.entriesToRecord[.folder(second.id, .presence)], .bool(true)) }
            let writes = result.entriesToRecord.map { Fixtures.entry($0.key, $0.value, wall: 5) }
            let again = apply(all + writes, to: result.library, feeds: result.feeds.feedsToAdd)
            XCTAssertTrue(again.entriesToRecord.isEmpty)
            XCTAssertTrue(again.feeds.isEmpty)
        }
        let normal = apply(shows + folders, to: Library(), feeds: [])
        XCTAssertEqual(normal.library.folders.first { $0.id == second.id }?.name, "News 2")
        // Equal subscription dates use the feed ID, regardless of folder ID or arrival order.
        let laterID = feed(id: Fixtures.id(11), address: "https://one.example/news", folderID: first.id)
        let earlierID = feed(id: Fixtures.id(10), address: "https://two.example/news", folderID: second.id)
        let tied = entries(of: laterID, wall: 1) + entries(of: earlierID, wall: 2)
        let equalDates = apply(tied + folders, to: Library(), feeds: [])
        XCTAssertEqual(equalDates.library.folders.first { $0.id == first.id }?.name, "News 2")
        XCTAssertEqual(equalDates.library.folders.first { $0.id == second.id }?.name, "News")
    }

    /// A local subscription tries names through 99. Sync can meet all
    /// of them and must make room for another digit without splitting a name.
    func testTheHundredthFolderWithAWideTitleStillFitsOnDisk() throws {
        let name = String(repeating: "📻", count: 63)
        let first = BookFolder(name: name), second = BookFolder(name: name)
        let occupied = (2...99).map { BookFolder(name: name + " \($0)") }
        let a = feed(address: "https://one.example/show", folderID: first.id, subscribed: 10)
        let b = feed(address: "https://two.example/show", folderID: second.id, subscribed: 20)
        let other = [
            Fixtures.entry(.folder(second.id, .presence), .bool(true), wall: 1),
            Fixtures.entry(.folder(second.id, .name), .string(name), wall: 1)
        ]
        let library = Fixtures.library(folders: [first] + occupied)
        let result = apply(entries(of: a, wall: 1) + entries(of: b, wall: 2) + other, to: library, feeds: [a])
        let chosen = try XCTUnwrap(result.library.folders.first { $0.id == second.id }?.name)
        XCTAssertEqual(chosen, String(name.dropLast()) + " 100")
        XCTAssertTrue(FileNameLength(of: chosen).fits(in: .limit))
        XCTAssertEqual(result.feeds.feedsToAdd.first?.folderID, second.id)
        XCTAssertEqual(result.entriesToRecord[.folder(second.id, .name)], .string(chosen))
    }

    /// Two copies of one address may still use the ordinary folder fold,
    /// even when one local device has the younger folder.
    func testTwoCopiesOfOneFeedStillFoldTheirFolders() {
        let first = BookFolder(name: "News"), second = BookFolder(name: "News")
        let a = feed(folderID: first.id, subscribed: 10), b = feed(folderID: second.id, subscribed: 20)
        let library = Fixtures.library(folders: [second])
        let remote = [Fixtures.entry(.folder(first.id, .presence), .bool(true), wall: 1),
                      Fixtures.entry(.folder(first.id, .name), .string(first.name), wall: 1)]
        let result = apply(entries(of: a, wall: 1) + entries(of: b, wall: 2) + remote, to: library, feeds: [b])
        XCTAssertEqual(result.library.folders.count, 1)
        XCTAssertTrue(result.feeds.feedsToAdd.isEmpty)
        XCTAssertEqual(result.library.folders.first?.name, "News")
    }

    /// A feed whose folder was folded into another device's same-named folder follows it.
    func testFeedFollowsAFoldedFolder() throws {
        // This device's folder is the younger, so it folds into the other's.
        let mine = BookFolder(name: "Show", dateCreated: Date(timeIntervalSince1970: 50_000))
        let theirsID = Fixtures.id(60)
        let folderEntries = [
            Fixtures.entry(.folder(theirsID, .presence), .bool(true), wall: 1_000, device: "b"),
            Fixtures.entry(.folder(theirsID, .name), .string("Show"), wall: 1_000, device: "b"),
            Fixtures.entry(.folder(theirsID, .parent), .null, wall: 1_000, device: "b"),
        ]
        let show = feed(folderID: mine.id)
        let application = apply(folderEntries, to: Fixtures.library(folders: [mine]), feeds: [show])
        XCTAssertEqual(application.library.folders.map(\.id), [theirsID])
        XCTAssertEqual(try XCTUnwrap(application.feeds.feedsToChange.first).folderID, theirsID)
    }

    /// What the baseline is to hold of feeds where this device ends with another value than the winner's: the
    /// folder its own was folded into, and, for a feed new here, none of a choice this TextMouth doesn't know.
    /// Neither is then sent as a change made here, which would replace the other device's choice.
    func testOwnValuesOfFeeds() {
        let mine = BookFolder(name: "Show", dateCreated: Date(timeIntervalSince1970: 50_000))
        let theirs = BookFolder(id: Fixtures.id(60), name: "Show"), other = BookFolder(name: "Other Show")
        let held = feed(folderID: theirs.id), new = feed(address: "https://example.com/other.xml", folderID: other.id)
        let mark = Fixtures.entry(.folder(mine.id, .presence), SyncValueCoding.id(theirs.id), wall: 9)
        let policy = Fixtures.entry(.feed(new.id, .itemPolicy), .object(["choice": .string("later"), "newestCount": .integer(2)]), wall: 8)
        let application = apply(
            [mark, Fixtures.entry(.feed(held.id, .folder), SyncValueCoding.id(mine.id), wall: 5)] + entries(of: new, wall: 5) + [policy],
            to: Fixtures.library(folders: [theirs, other]), feeds: [held]
        )
        XCTAssertEqual(application.ownValues[.feed(held.id, .folder)], SyncValueCoding.id(theirs.id))
        XCTAssertTrue(application.appliedKeys.contains(.feed(held.id, .folder)))
        XCTAssertEqual(application.feeds.feedsToAdd.map(\.id), [new.id])
        XCTAssertEqual(application.ownValues[policy.key], .null)
        XCTAssertFalse(application.appliedKeys.contains(policy.key))
    }

    /// A feed's folder removed on another device (Delete Folder…, or an older TextMouth's Delete
    /// Feed…) leaves the feed without a folder, as on that device: it never takes over the folder
    /// above, which holds a person's books, nor records a move there for every device to follow.
    func testRemovedFolderLeavesTheFeedWithoutOne() {
        let podcasts = BookFolder(name: "Podcasts")
        let show = BookFolder(name: "Show", parentPath: "Podcasts")
        let mine = feed(folderID: show.id)
        let removal = Fixtures.entry(.folder(show.id, .presence), .null, wall: 9)
        let application = apply(
            [removal, Fixtures.entry(.feed(mine.id, .folder), SyncValueCoding.id(show.id), wall: 5)],
            to: Fixtures.library(folders: [podcasts, show]), feeds: [mine]
        )
        XCTAssertEqual(application.library.folders.map(\.id), [podcasts.id])
        XCTAssertTrue(application.feeds.feedsToChange.isEmpty, "the feed stays where it was, not in Podcasts")
        XCTAssertNil(application.entriesToRecord[.feed(mine.id, .folder)])
    }

    /// A feed another device subscribed to whose folder was removed there arrives without a
    /// folder, as it is there, not in the folder above.
    func testNewFeedWhoseFolderWasRemovedComesWithoutOne() throws {
        let podcasts = BookFolder(name: "Podcasts")
        let show = BookFolder(name: "Show", parentPath: "Podcasts")
        let theirs = feed(folderID: show.id)
        let removal = Fixtures.entry(.folder(show.id, .presence), .null, wall: 9)
        let application = apply(
            entries(of: theirs, wall: 5) + [removal], to: Fixtures.library(folders: [podcasts, show]), feeds: []
        )
        XCTAssertEqual(try XCTUnwrap(application.feeds.feedsToAdd.first).folderID, show.id)
    }

    /// A folder entry naming a folder the plan doesn't know leaves the feed where it is.
    func testUnknownFolderLeavesTheFeed() {
        let folder = BookFolder(name: "Show")
        let mine = feed(folderID: folder.id)
        let entry = Fixtures.entry(.feed(mine.id, .folder), SyncValueCoding.id(Fixtures.id(77)), wall: 5)
        let application = apply([entry], to: Fixtures.library(folders: [folder]), feeds: [mine])
        XCTAssertTrue(application.feeds.feedsToChange.isEmpty)
        XCTAssertFalse(application.appliedKeys.contains(entry.key))
    }

    // MARK: The launch (R7)

    /// A feed missing at launch is not reported removed, even when the feeds load after the first record.
    func testFeedMissingAtLaunchIsHeld() {
        let folder = BookFolder(name: "Show")
        let library = Fixtures.library(folders: [folder])
        let show = feed(folderID: folder.id)
        var known = baseline(of: library, feeds: [show])
        var hold = SyncLaunchHold()
        // The first record has no feeds yet: nothing of them is held or reported.
        let first = SyncProjection.of(library, contents: [:])
        hold.observeLaunch(baseline: known, now: first)
        XCTAssertTrue(SyncMerge.changes(from: known, to: first, hold: hold).isEmpty)
        XCTAssertTrue(hold.awaitsFeeds)
        // The books' settle passes the feeds by.
        hold.settle(baseline: &known, now: first)
        XCTAssertTrue(hold.awaitsFeeds)
        // The feeds load, without the feed: it is held, not removed.
        let loaded = SyncProjection.of(library, contents: [:], feeds: [])
        hold.observeLaunch(baseline: known, now: loaded)
        XCTAssertTrue(hold.held.contains(.feed(show.id, .presence)))
        XCTAssertTrue(SyncMerge.changes(from: known, to: loaded, hold: hold).isEmpty)
        // A settle with the feeds forgets it, silently.
        hold.settle(baseline: &known, now: loaded)
        XCTAssertFalse(hold.awaitsFeeds)
        XCTAssertFalse(known.values.keys.contains { $0.feedID == show.id })
        XCTAssertTrue(SyncMerge.changes(from: known, to: loaded, hold: hold).isEmpty)
    }

    /// A feed removed in the running app, after the launch's hold, is reported removed.
    func testFeedRemovedWhileRunningIsReported() {
        let folder = BookFolder(name: "Show")
        let library = Fixtures.library(folders: [folder])
        let show = feed(folderID: folder.id)
        var known = baseline(of: library, feeds: [show])
        var hold = SyncLaunchHold()
        let atLaunch = SyncProjection.of(library, contents: [:], feeds: [show])
        hold.observeLaunch(baseline: known, now: atLaunch)
        hold.settle(baseline: &known, now: atLaunch)
        let gone = SyncMerge.changes(from: known, to: SyncProjection.of(library, contents: [:], feeds: []), hold: hold)
        XCTAssertEqual(gone, [.feed(show.id, .presence): .null])
    }
}

/// A feed between two real engines over the stand-in cloud folder (FR56): the
/// Mac's subscription reaches the iPhone with its folder and settings, and a
/// setting the iPhone changes comes back. No network and no iCloud.
final class SyncFeedTwoDeviceTests: XCTestCase {
    /// Time the actual first exchange through the sandbox drive, including the
    /// baseline and both devices' registers. No window, network or episode files.
    /// Each feed has 500 receipts, but just one item with a place, bookmark and played date.
    func testFirstSyncOfOneHundredFeedsOfFiveHundredEpisodes() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feed-places-scale"))
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var library = Library(), records: [UUID: FeedRecord] = [:]
        for number in 0..<100 {
            let folder = BookFolder(name: "Show \(number)")
            library.folders.append(folder)
            let url = try XCTUnwrap(URL(string: "https://example.com/show/\(number)"))
            let show = Feed(feedURL: url, folderID: folder.id, subscribedDate: date)
            let items = (0..<500).map { index in
                var item = FeedItem(id: "guid:\(index)", title: "Item", firstSeen: date)
                if index == 0 { item.playedDate = date }
                return item
            }
            records[show.id] = FeedRecord(feed: show, items: items)
            var row = SyncTestFixtures.book()
            row.feedLink = FeedBookLink(feedID: show.id, itemID: "guid:0")
            row.readingPosition = ReadingPosition(characterOffset: 720)
            row.readingPosition?.lastUpdated = date
            row.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 240, label: "Revisit", dateCreated: date)]
            library.books.append(row)
        }
        let feeds = records.values.map(\.feed)
        /// Inspect the newest outbox file before the next exchange can
        /// retire it. The first exchange itself adds a snapshot.
        func bytes(_ kind: SyncChangeFile.Kind) throws -> Int {
            let sequence = try XCTUnwrap(world.mac.files.loadDevice()).lastSeq
            let file = world.mac.files.outboxFolder.appendingPathComponent(SyncNames.changeFile(seq: sequence, kind: kind))
            return try XCTUnwrap(file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        }
        let started = Date()
        let first = try await world.mac.engine.record(library: library, feeds: feeds, feedRecords: records)
        let initial = try bytes(.changes)
        _ = try await world.mac.engine.exchange(in: world.folder)
        let snapshot = try bytes(.snapshot)
        _ = try await world.phone.engine.exchange(in: world.folder)
        let merged = await world.phone.engine.application(for: Library(), feeds: [], voices: nil)
        try await world.phone.engine.didApply(merged, keys: merged.appliedKeys)
        let elapsed = Date().timeIntervalSince(started)

        // Existing receipts, subscription fields and folders account for 51,100.
        XCTAssertEqual(first.recorded, 50_000 + 800 + 300 + 300)
        XCTAssertEqual(merged.feeds.feedsToAdd.count, 100)
        XCTAssertEqual(merged.feeds.waiting.count, 100)
        XCTAssertEqual(merged.appliedKeys.filter { $0.episode != nil }.count, 300)
        XCTAssertTrue(merged.library.books.isEmpty)
        let repeated = try await world.mac.engine.record(library: library, feeds: feeds, feedRecords: records)
        XCTAssertEqual(repeated.recorded, 0)

        // A later checkpoint needs just one small file, even in this library.
        let index = try XCTUnwrap(library.books.indices.first)
        library.books[index].readingPosition = ReadingPosition(characterOffset: 840)
        let changed = try await world.mac.engine.record(library: library, feeds: feeds, feedRecords: records)
        XCTAssertEqual(changed.recorded, 1)
        let checkpoint = try bytes(.changes)
        XCTAssertLessThan(checkpoint, 1_024)
        print("SYNC_TIMING FR56 100 × 500, \(first.recorded) keys in \(elapsed)s, \(initial) bytes plus \(snapshot) snapshot, checkpoint \(checkpoint) bytes")
    }

    /// Both listeners subscribed before joining. A Mac checkpoint predates
    /// that meeting, a later iPhone edit goes under both IDs, and a
    /// bookmark comes back. Neither package nor feed link is renamed.
    func testSeparateSubscriptionsShareEarlierAndLaterPlacesAndSettings() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feed-places-apart"))
        let folder = BookFolder(name: "Show")
        let first = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/show")), folderID: folder.id,
                         subscribedDate: Date(timeIntervalSince1970: 1))
        let second = Feed(feedURL: try XCTUnwrap(URL(string: "http://Example.com/show/")), folderID: folder.id,
                          subscribedDate: Date(timeIntervalSince1970: 2))
        /// Separate book IDs, different places, the same episode.
        func library(_ feed: Feed, at seconds: Int) -> Library {
            var row = SyncTestFixtures.book()
            row.feedLink = FeedBookLink(feedID: feed.id, itemID: "guid:one")
            row.readingPosition = ReadingPosition(characterOffset: seconds)
            row.readingPosition?.lastUpdated = Date(timeIntervalSince1970: Double(seconds))
            return SyncTestFixtures.library(books: [row], folders: [folder])
        }
        let mac = library(first, at: 80), phone = library(second, at: 20)
        try await world.mac.engine.record(library: mac, feeds: [first])
        try await world.phone.engine.record(library: phone, feeds: [second])
        _ = try await world.mac.engine.exchange(in: world.folder)
        _ = try await world.phone.engine.exchange(in: world.folder)
        let joined = await world.phone.engine.application(for: phone, feeds: [second], voices: nil)
        XCTAssertTrue(joined.feeds.feedsToAdd.isEmpty)
        var row = try XCTUnwrap(joined.library.books.first)
        XCTAssertEqual(row.feedLink, phone.books.first?.feedLink)
        XCTAssertEqual(row.id, phone.books.first?.id)
        XCTAssertEqual(row.readingPosition?.characterOffset, 80)
        try await world.phone.engine.didApply(joined, keys: joined.appliedKeys)
        let quiet = try await world.phone.engine.record(library: joined.library, feeds: [second])
        XCTAssertEqual(quiet.recorded, 0)
        try world.restart(\.phone)
        let restored = await world.phone.engine.waitingEpisodes()
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored[SyncEpisode(feedID: second.id, itemID: "guid:one")]?.position?.characterOffset, 80)

        var edited = second
        edited.deleteDownloadsDaysAfterPlayedOverride = 7
        row.readingPosition = ReadingPosition(characterOffset: 120)
        row.readingPosition?.lastUpdated = Date(timeIntervalSince1970: 120)
        var onPhone = joined.library
        onPhone.books = [row]
        let sent = try await world.phone.engine.record(library: onPhone, feeds: [edited])
        XCTAssertEqual(sent.recorded, 4, "the place and setting under the ID of each subscription")
        _ = try await world.phone.engine.exchange(in: world.folder)
        let received = try await world.mac.engine.exchange(in: world.folder)
        let shared = SyncKey.feedItem(SyncEpisode(feedID: first.id, itemID: "guid:one"), .position)
        XCTAssertTrue(received.changedKeys.contains(shared))
        let back = await world.mac.engine.application(for: mac, feeds: [first], voices: nil)
        XCTAssertEqual(back.library.books.first?.readingPosition?.characterOffset, 120)
        XCTAssertEqual(back.library.books.first?.feedLink, mac.books.first?.feedLink)
        let changed = try XCTUnwrap(back.feeds.feedsToChange.first)
        XCTAssertEqual(changed.deleteDownloadsDaysAfterPlayedOverride, 7)
        try await world.mac.engine.didApply(back, keys: back.appliedKeys)
        var marked = back.library
        var book = try XCTUnwrap(marked.books.first)
        let note = Bookmark(number: 1, chapterIndex: 0, characterOffset: 95)
        book.bookmarks = [note]
        marked.books = [book]
        try await world.mac.engine.record(library: marked, feeds: [changed])
        _ = try await world.mac.engine.exchange(in: world.folder)
        _ = try await world.phone.engine.exchange(in: world.folder)
        let heard = await world.phone.engine.application(for: onPhone, feeds: [edited], voices: nil)
        XCTAssertEqual(heard.library.books.first?.bookmarks.map(\.id), [note.id])
        XCTAssertTrue(heard.feeds.feedsToAdd.isEmpty)
    }

    /// The Mac keeps the played downloads of a feed for good, and no longer follows it. The iPhone has the feed by a
    /// subscription of its own, on which nothing was chosen. As one feed they keep the choice and stay subscribed. With the
    /// iPhone's lack of a choice for the last word, the Mac would delete every played download at the first sync. What is
    /// chosen after that reaches both copies, and so do taking a choice back and Unsubscribe.
    func testACopyWithoutAChoiceOfItsOwnTakesTheOthers() async throws {
        let folder = BookFolder(name: "Show")
        let library = SyncTestFixtures.library(folders: [folder])
        for joinsWithTheFeed in [true, false] {
            let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feed-choice-apart-\(joinsWithTheFeed)"))
            var onMac = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/kept")), folderID: folder.id,
                             subscribedDate: Date(timeIntervalSince1970: 1))
            onMac.deleteDownloadsDaysAfterPlayedOverride = -1
            onMac.unsubscribedDate = Date(timeIntervalSince1970: 5)
            var onPhone = Feed(feedURL: try XCTUnwrap(URL(string: "http://example.com/kept/")), folderID: folder.id,
                               subscribedDate: Date(timeIntervalSince1970: 2))
            /// What the next merge on `device` makes of its copy, which then has it.
            func merged(_ feed: Feed, on device: SyncTwoDevices.Device) async throws -> Feed {
                let merge = await device.engine.application(for: library, feeds: [feed], voices: nil)
                try await device.engine.didApply(merge, keys: merge.appliedKeys)
                return merge.feeds.feedsToChange.first ?? feed
            }
            try await world.mac.engine.record(library: library, feeds: [onMac])
            if !joinsWithTheFeed { try await world.phone.engine.record(library: library, feeds: []) }
            try await world.phone.engine.record(library: library, feeds: [onPhone])
            for device in [world.mac, world.phone, world.mac] { _ = try await device.engine.exchange(in: world.folder) }
            onMac = try await merged(onMac, on: world.mac)
            onPhone = try await merged(onPhone, on: world.phone)
            XCTAssertEqual([onMac, onPhone].map(\.deleteDownloadsDaysAfterPlayedOverride), [-1, -1])
            XCTAssertEqual([onMac, onPhone].map(\.unsubscribedDate), [nil, nil])
            for (device, feed) in [(world.mac, onMac), (world.phone, onPhone)] {
                let quiet = try await device.engine.record(library: library, feeds: [feed])
                XCTAssertEqual(quiet.recorded, 0)
            }

            onPhone.deleteDownloadsDaysAfterPlayedOverride = nil
            onPhone.unsubscribedDate = Date(timeIntervalSince1970: 9)
            let sent = try await world.phone.engine.record(library: library, feeds: [onPhone])
            XCTAssertEqual(sent.recorded, 4, "both changes under both IDs")
            for device in [world.phone, world.mac] { _ = try await device.engine.exchange(in: world.folder) }
            onMac = try await merged(onMac, on: world.mac)
            XCTAssertNil(onMac.deleteDownloadsDaysAfterPlayedOverride)
            XCTAssertEqual(onMac.unsubscribedDate, onPhone.unsubscribedDate)
        }
    }

    /// One listener deletes the episode. While offline the other plays it
    /// to the end and bookmarks it. A newer visit cannot revive a deletion,
    /// including after the local catalogue ages the item's row away.
    func testAnOfflineFinishAndBookmarkCannotBringBackADeletedEpisode() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("episode-delete-offline"))
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.org/report")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        var item = FeedItem(id: "guid:a", title: "Report", firstSeen: show.subscribedDate)
        let episode = SyncEpisode(feedID: show.id, itemID: item.id)
        let library = SyncTestFixtures.library(folders: [folder])
        let date = Date(timeIntervalSince1970: 10)
        let listed = FeedRecord(feed: show, items: [item])
        try await world.mac.engine.record(library: library, feeds: [show], feedRecords: [show.id: listed])
        item.deletedDate = date
        let removed = FeedRecord(feed: show, items: [item])
        try await world.mac.engine.record(library: library, feeds: [removed.feed], feedRecords: [show.id: removed])
        _ = try await world.mac.engine.exchange(in: world.folder)

        item.deletedDate = nil
        item.playedDate = Date(timeIntervalSince1970: 50)
        let old = FeedRecord(feed: show, items: [item])
        var row = SyncTestFixtures.book(format: .audio)
        row.feedLink = FeedBookLink(feedID: show.id, itemID: item.id)
        row.readingPosition = ReadingPosition(characterOffset: 600)
        row.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 500)]
        var phone = library
        phone.books = [row]
        try await world.phone.engine.record(library: phone, feeds: [old.feed], feedRecords: [show.id: old])
        _ = try await world.phone.engine.exchange(in: world.folder)
        let offered = await world.phone.engine.application(for: phone, feeds: [old.feed], voices: nil, feedRecords: [show.id: old])
        XCTAssertEqual(offered.feeds.edits[show.id]?.map(\.mark), [.deleted(date)])
        XCTAssertEqual(offered.library.books.first, row, "Only the host can check the file and remove it")

        _ = try await world.mac.engine.exchange(in: world.folder)
        let back = await world.mac.engine.application(for: library, feeds: [removed.feed], voices: nil, feedRecords: [show.id: removed])
        XCTAssertTrue(back.feeds.edits.isEmpty)
        XCTAssertTrue(back.booksToAdd.isEmpty)
        try await world.mac.engine.didApply(back, keys: back.appliedKeys)
        let expired = FeedRecord(feed: removed.feed)
        let quiet = try await world.mac.engine.record(library: library, feeds: [expired.feed], feedRecords: [show.id: expired])
        XCTAssertEqual(quiet.recorded, 0)
        try world.restart(\.mac)
        let restored = await world.mac.engine.waitingEpisodes()
        XCTAssertEqual(restored[episode], SyncEpisodeState(mark: .deleted(date)))
    }

    /// Delete Episode… of an earlier TextMouth was for one device, and another may keep that episode on purpose. Only a
    /// deletion made with sync on takes the other device's download with it, one in the moment before a launch's first
    /// record too.
    func testAnEpisodeDeletedBeforeTheFirstRecordStaysOnOtherDevices() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("episode-deleted-earlier"))
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.org/earlier")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        let library = SyncTestFixtures.library(folders: [folder])
        let listed = ["guid:a", "guid:b"].map { FeedItem(id: $0, title: $0, firstSeen: show.subscribedDate) }
        let whole = FeedRecord(feed: show, items: listed)
        var record = whole
        record.items[0].deletedDate = Date(timeIntervalSince1970: 10)
        let first = try await world.mac.engine.record(library: library, feeds: [show], feedRecords: [show.id: record])
        XCTAssertFalse(first.changesWaitingEpisodes)

        // A new start finds nothing to say of it either. A deletion made since goes out alone.
        try world.restart(\.mac)
        let again = try await world.mac.engine.record(library: library, feeds: [show], feedRecords: [show.id: record])
        XCTAssertEqual(again.recorded, 0)
        try world.restart(\.mac)
        let date = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        record.items[1].deletedDate = date
        let second = try await world.mac.engine.record(library: library, feeds: [show], feedRecords: [show.id: record])
        XCTAssertEqual(second.recorded, 1)
        XCTAssertTrue(second.changesWaitingEpisodes)
        _ = try await world.mac.engine.exchange(in: world.folder)
        try await world.phone.engine.record(library: library, feeds: [show], feedRecords: [show.id: whole])
        _ = try await world.phone.engine.exchange(in: world.folder)
        let merge = await world.phone.engine.application(for: library, feeds: [show], voices: nil, feedRecords: [show.id: whole])
        XCTAssertEqual(merge.feeds.edits[show.id], [SyncEpisodeEdit(itemID: "guid:b", wasPlayed: nil, mark: .deleted(date))])
    }

    /// TextMouth stops between reading what another device saved of an episode and putting it in place. After the next
    /// start the episode is listed and its download lands, with the place and the played mark that waited for them. They
    /// are no news of this device: what the listener did on the other one meanwhile holds.
    func testWhatWaitedForAnEpisodeIsNotSentAgain() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("waiting-not-again"))
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.org/again")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        var row = SyncTestFixtures.book(format: .audio)
        row.feedLink = FeedBookLink(feedID: show.id, itemID: "guid:a")
        /// Records on `device` the episode's download, heard to `offset`, and its played mark, or a feed without episodes.
        func record(
            on device: SyncTwoDevices.Device, heard offset: Int?, played: Date? = nil
        ) async throws -> (sent: Int, library: Library, records: [UUID: FeedRecord]) {
            row.readingPosition = offset.map { ReadingPosition(characterOffset: $0) }
            row.readingPosition?.lastUpdated = Date(timeIntervalSince1970: Double(offset ?? 0))
            let library = SyncTestFixtures.library(books: offset == nil ? [] : [row], folders: [folder])
            let item = FeedItem(id: "guid:a", title: "Part One", firstSeen: show.subscribedDate, playedDate: played)
            let records = [show.id: FeedRecord(feed: show, items: offset == nil ? [] : [item])]
            let result = try await device.engine.record(library: library, feeds: [show], feedRecords: records)
            return (result.recorded, library, records)
        }
        let played = Date(timeIntervalSince1970: 350)
        _ = try await record(on: world.phone, heard: nil)
        _ = try await record(on: world.mac, heard: 300, played: played)
        _ = try await world.mac.engine.exchange(in: world.folder)
        _ = try await world.phone.engine.exchange(in: world.folder)

        // The Mac's listener goes on, and takes the mark back.
        _ = try await record(on: world.mac, heard: 900)
        _ = try await world.mac.engine.exchange(in: world.folder)
        try world.restart(\.phone)
        _ = try await record(on: world.phone, heard: nil)
        let landed = try await record(on: world.phone, heard: 300, played: played)
        XCTAssertEqual(landed.sent, 0)
        _ = try await world.phone.engine.exchange(in: world.folder)
        let merge = await world.phone.engine.application(for: landed.library, feeds: [show], voices: nil, feedRecords: landed.records)
        XCTAssertEqual(merge.library.books.first?.readingPosition?.characterOffset, 900)
        XCTAssertEqual(merge.feeds.edits[show.id]?.map(\.mark), [.setPlayedDate(nil)])
    }

    /// The listener goes on in an episode while a sync puts a bookmark and a later place from the iPhone in its row. The
    /// place keeps theirs, and the bookmark lands. Removed again before the next sync, it goes on the iPhone too, and does
    /// not come back here.
    func testABookmarkThatLandsWhileTheListenerGoesOnCanBeRemoved() async throws {
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/goes-on")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        let episode = SyncEpisode(feedID: show.id, itemID: "guid:one")
        let mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 300, label: "Quote")
        var row = SyncTestFixtures.book(format: .audio)
        row.feedLink = FeedBookLink(feedID: show.id, itemID: "guid:one")
        /// The library with the episode heard to `offset`, `seconds` after the beginning of time, and `bookmarks` in it.
        func library(at offset: Int, seconds: TimeInterval, bookmarks: [Bookmark] = []) -> Library {
            row.readingPosition = ReadingPosition(characterOffset: offset)
            row.readingPosition?.lastUpdated = Date(timeIntervalSince1970: seconds)
            row.bookmarks = bookmarks
            return SyncTestFixtures.library(books: [row], folders: [folder])
        }
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("episode-goes-on"))
        let mac = world.mac.engine, phone = world.phone.engine
        let start = library(at: 10, seconds: 10), there = library(at: 900, seconds: 20, bookmarks: [mark])
        try await mac.record(library: start, feeds: [show])
        try await phone.record(library: there, feeds: [show])
        for engine in [phone, mac] { _ = try await engine.exchange(in: world.folder) }

        let merge = await mac.application(for: start, feeds: [show], voices: nil)
        let rows = SyncRowMerge.make(applying: merge, start: start, current: library(at: 40, seconds: 30), added: [])
        XCTAssertEqual(rows.library.books.first?.readingPosition?.characterOffset, 40)
        XCTAssertEqual(rows.library.books.first?.bookmarks.map(\.id), [mark.id])
        let landed = rows.appliedKeys(of: merge, failed: [])
        XCTAssertEqual(merge.appliedKeys.subtracting(landed), [.feedItem(episode, .position)])
        try await mac.didApply(merge, keys: landed)

        let after = try await mac.record(library: library(at: 40, seconds: 30), feeds: [show])
        XCTAssertEqual(after.recorded, 2, "the place and the removal")
        for engine in [mac, phone] { _ = try await engine.exchange(in: world.folder) }
        let last = await phone.application(for: there, feeds: [show], voices: nil)
        XCTAssertEqual(last.library.books.first?.bookmarks, [])
        XCTAssertEqual(last.library.books.first?.readingPosition?.characterOffset, 40)
    }

    /// Move to Library takes an episode's row along, and a later download makes a new one. That one has no place and no
    /// bookmarks, as the last merge had a row for them and left nothing waiting. It must not delete them on the other
    /// device, whether a record saw the episode without a row or not. What the listener then removes is removed.
    func testADownloadMadeAnewTakesNoBookmarkFromTheOtherDevice() async throws {
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/anew")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        let mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 300, label: "Quote")
        var row = SyncTestFixtures.book(format: .audio)
        row.feedLink = FeedBookLink(feedID: show.id, itemID: "guid:one")
        row.readingPosition = ReadingPosition(characterOffset: 900)
        row.bookmarks = [mark]
        var moved = row
        moved.feedLink = nil
        var anew = SyncTestFixtures.book(format: .audio)
        anew.feedLink = row.feedLink
        for seesItLeave in [true, false] {
            let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("episode-anew-\(seesItLeave)"))
            let engine = world.mac.engine
            try await engine.record(library: SyncTestFixtures.library(books: [row], folders: [folder]), feeds: [show])
            if seesItLeave {
                let left = try await engine.record(library: SyncTestFixtures.library(books: [moved], folders: [folder]), feeds: [show])
                XCTAssertTrue(left.changesWaitingEpisodes)
            }
            let library = SyncTestFixtures.library(books: [moved, anew], folders: [folder])
            let again = try await engine.record(library: library, feeds: [show])
            XCTAssertNotEqual(again.changesWaitingEpisodes, seesItLeave)

            let merge = await engine.application(for: library, feeds: [show], voices: nil)
            let filled = try XCTUnwrap(merge.library.books.first { $0.id == anew.id })
            XCTAssertEqual(filled.readingPosition?.characterOffset, 900)
            XCTAssertEqual(filled.bookmarks.map(\.id), [mark.id])
            try await engine.didApply(merge, keys: merge.appliedKeys)
            var without = filled
            without.bookmarks = []
            let removal = try await engine.record(
                library: SyncTestFixtures.library(books: [moved, without], folders: [folder]), feeds: [show]
            )
            XCTAssertEqual(removal.recorded, 1)
        }
    }

    /// A download takes what the last merge left waiting for its episode. The listener has gone on since, removed a bookmark
    /// and named another, in a row that Move to Library took along. Sent as theirs, what the new row has of before would
    /// take the place back on every device, and bring back the bookmark. A place they reach in the new row is theirs.
    func testADownloadMadeAnewSendsNothingOfBefore() async throws {
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/before")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        let place = { (offset: Int, seconds: Double) in
            var place = ReadingPosition(characterOffset: offset)
            place.lastUpdated = Date(timeIntervalSince1970: seconds)
            return place
        }
        let library = { SyncTestFixtures.library(books: $0, folders: [folder]) }
        let engine = try SyncTwoDevices(sandbox: try makeSandboxDirectory("episode-of-before")).mac.engine
        let removed = Bookmark(number: 1, chapterIndex: 0, characterOffset: 100)
        var named = Bookmark(number: 2, chapterIndex: 0, characterOffset: 200)
        var row = SyncTestFixtures.book(format: .audio)
        row.feedLink = FeedBookLink(feedID: show.id, itemID: "guid:one")
        row.readingPosition = place(300, 10)
        row.bookmarks = [removed, named]
        try await engine.record(library: library([row]), feeds: [show])
        let waited = await engine.waitingEpisodes()

        named.label = "Quote"
        row.readingPosition = place(900, 20)
        row.bookmarks = [named]
        try await engine.record(library: library([row]), feeds: [show])
        row.feedLink = nil
        try await engine.record(library: library([row]), feeds: [show])

        let before = try XCTUnwrap(waited.values.first)
        var anew = SyncTestFixtures.book(format: .audio)
        anew.feedLink = FeedBookLink(feedID: show.id, itemID: "guid:one")
        anew.readingPosition = before.position
        anew.bookmarks = before.bookmarks
        XCTAssertEqual(before.bookmarks.count, 2)
        let again = try await engine.record(library: library([row, anew]), feeds: [show])
        XCTAssertEqual(again.recorded, 0)
        XCTAssertTrue(again.changesWaitingEpisodes)

        let merge = await engine.application(for: library([row, anew]), feeds: [show], voices: nil)
        var filled = try XCTUnwrap(merge.library.books.first { $0.id == anew.id })
        XCTAssertEqual(filled.readingPosition?.characterOffset, 900)
        XCTAssertEqual(filled.bookmarks.map(\.label), ["Quote"])
        try await engine.didApply(merge, keys: merge.appliedKeys)
        filled.readingPosition = place(1_200, 30)
        let onward = try await engine.record(library: library([row, filled]), feeds: [show])
        XCTAssertEqual(onward.recorded, 1)
    }

    /// Each device keeps the time at which its own listener deleted the episode. Sent again by every record, the two
    /// times took turns in the store, and no sync was ever the last.
    func testTwoDeletionsOfOneEpisodeAreQuietAfterTheyMeet() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("episode-deleted-twice"))
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.org/twice")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        let library = SyncTestFixtures.library(folders: [folder])
        let engines = [world.mac.engine, world.phone.engine]
        for engine in engines { try await engine.record(library: library, feeds: [show], feedRecords: [show.id: FeedRecord(feed: show)]) }
        let deleted = [10, 20].map { seconds in
            var item = FeedItem(id: "guid:a", title: "Report", firstSeen: show.subscribedDate)
            item.deletedDate = Date(timeIntervalSince1970: seconds)
            return [show.id: FeedRecord(feed: show, items: [item])]
        }
        for (engine, records) in zip(engines, deleted) {
            let sent = try await engine.record(library: library, feeds: [show], feedRecords: records)
            XCTAssertEqual(sent.recorded, 1, "The listener's own deletion goes out")
        }
        for _ in 0..<2 {
            for (engine, records) in zip(engines, deleted) {
                _ = try await engine.exchange(in: world.folder)
                let merge = await engine.application(for: library, feeds: [show], voices: nil, feedRecords: records)
                XCTAssertTrue(merge.feeds.edits.isEmpty)
                try await engine.didApply(merge, keys: merge.appliedKeys)
            }
        }
        for (engine, records) in zip(engines, deleted) {
            let more = try await engine.record(library: library, feeds: [show], feedRecords: records)
            XCTAssertEqual(more.recorded, 0)
        }
    }

    /// A folder move can refuse the whole first merge. A still-empty index
    /// must not then tell every device to erase both of the listener's marks.
    func testARefusedFirstMergeKeepsRebuiltEpisodeMarksUntilTheyLand() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("refused-episode"))
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/show")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        var item = FeedItem(id: "heard", title: "Test", firstSeen: show.subscribedDate)
        item.playedDate = Date(timeIntervalSince1970: 81)
        let saved = FeedRecord(feed: show, items: [item])
        var row = SyncTestFixtures.book()
        row.feedLink = FeedBookLink(feedID: show.id, itemID: item.id)
        let mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 42)
        row.bookmarks = [mark]
        let library = SyncTestFixtures.library(books: [row], folders: [folder])
        try await world.mac.engine.record(library: library, feeds: [saved.feed], feedRecords: [show.id: saved])
        _ = try await world.mac.engine.exchange(in: world.folder)
        try world.restart(\.mac)

        item.playedDate = nil
        row.bookmarks = []
        var rebuilt = library
        rebuilt.books = [row]
        let records = [show.id: FeedRecord(feed: show, items: [item])]
        let engine = world.mac.engine
        try await engine.record(library: rebuilt, feeds: [saved.feed], feedRecords: records)
        let attempt = await engine.application(for: rebuilt, feeds: [saved.feed], voices: nil, feedRecords: records)
        try await engine.didApply(attempt, keys: [])
        try await engine.settleLaunch(library: rebuilt, feeds: [saved.feed])
        let afterFailure = try await engine.record(library: rebuilt, feeds: [saved.feed], feedRecords: records)
        XCTAssertEqual(afterFailure.recorded, 0)
        let retry = await engine.application(for: rebuilt, feeds: [saved.feed], voices: nil, feedRecords: records)
        XCTAssertEqual(retry.library.books.first?.bookmarks.map(\.id), [mark.id])
        XCTAssertEqual(retry.feeds.edits[show.id]?.first?.mark, .setPlayedDate(saved.items.first?.playedDate))
        try await engine.didApply(retry, keys: retry.appliedKeys)
        let cleared = try await engine.record(library: rebuilt, feeds: [saved.feed], feedRecords: records)
        XCTAssertEqual(cleared.recorded, 2)
    }

    /// Feeds may load after the library. An upgrade that already recorded the
    /// subscription still dates each newly discovered mark at the original event.
    func testFirstEpisodeRecordAfterUpgradeUsesTheSavedDates() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("episode-upgrade"))
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/show")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        var item = FeedItem(id: "episode", title: "Test", firstSeen: show.subscribedDate)
        item.playedDate = Date(timeIntervalSince1970: 81)
        let record = FeedRecord(feed: show, items: [item])
        var library = SyncTestFixtures.library(folders: [folder])
        try await world.mac.engine.record(library: library, feeds: [record.feed])
        try world.restart(\.mac)
        var book = SyncTestFixtures.book()
        book.feedLink = FeedBookLink(feedID: show.id, itemID: item.id)
        book.readingPosition = ReadingPosition(characterOffset: 200)
        book.readingPosition?.lastUpdated = Date(timeIntervalSince1970: 80)
        library.books = [book]
        let before = try await world.mac.engine.record(library: library)
        XCTAssertEqual(before.recorded, 0)
        let ready = try await world.mac.engine.record(library: library, feeds: [record.feed], feedRecords: [show.id: record])
        XCTAssertEqual(ready.recorded, 2)
        _ = try await world.mac.engine.exchange(in: world.folder)
        let entries = world.mac.files.loadRegisters().entries
        let key = SyncEpisode(feedID: show.id, itemID: item.id)
        XCTAssertEqual(entries[.feedItem(key, .position)]?.stamp.wall, 80_000)
        XCTAssertEqual(entries[.feedItem(key, .played)]?.stamp.wall, 81_000)
    }

    /// The Mac gets this TextMouth first and sends every place. The iPhone's earlier one reads those files and leaves the
    /// episodes out. Updated, the iPhone must have the place before its listener starts the episode at the beginning.
    func testAnIPhoneUpdatedLaterStillGetsThePlacesTheMacSentBefore() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("episode-updated-later"))
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/later")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        var row = SyncTestFixtures.book(format: .audio)
        row.feedLink = FeedBookLink(feedID: show.id, itemID: "guid:one")
        row.readingPosition = ReadingPosition(characterOffset: 900)
        try await world.mac.engine.record(library: SyncTestFixtures.library(books: [row], folders: [folder]), feeds: [show])
        _ = try await world.mac.engine.exchange(in: world.folder)
        let before = SyncTestFixtures.library(folders: [folder])
        try await world.phone.engine.record(library: before, feeds: [show])
        _ = try await world.phone.engine.exchange(in: world.folder)

        // What 0.6.19 leaves on the iPhone: the cursors past the Mac's files, and no entry of an episode.
        let files = world.phone.files
        let known = files.loadRegisters()
        let episode = SyncEpisode(feedID: show.id, itemID: "guid:one")
        XCTAssertNotNil(known.entries[.feedItem(episode, .position)])
        try files.saveRegisters(SyncRegisters(entries: known.entries.filter { $0.key.episode == nil }, throughSeq: known.throughSeq))
        try files.saveCursors(SyncCursors(merged: files.loadCursors().merged))
        try world.restart(\.phone)
        try await world.phone.engine.record(library: before, feeds: [show])
        _ = try await world.phone.engine.exchange(in: world.folder)
        let waiting = await world.phone.engine.waitingEpisodes()
        XCTAssertEqual(waiting[episode]?.position?.characterOffset, 900)
    }

    /// The feed store can load after the library's first record, for a listener without a single feed too. The Mac's clock
    /// was ahead when it saved the place and is right again, so what is read now has an earlier date, and still goes out.
    func testFeedsLoadingAfterTheLibraryHoldBackNothingOfABook() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feeds-load-late"))
        var book = SyncTestFixtures.book(title: "Tide Tables")
        /// The library with the book read to `offset` at `seconds`.
        func library(at offset: Int, seconds: TimeInterval) -> Library {
            book.readingPosition = ReadingPosition(characterOffset: offset)
            book.readingPosition?.lastUpdated = Date(timeIntervalSince1970: seconds)
            book.lastOpened = Date(timeIntervalSince1970: seconds)
            return SyncTestFixtures.library(books: [book])
        }
        try await world.mac.engine.record(library: library(at: 100, seconds: 7_600), feeds: [])
        try world.restart(\.mac)
        let launch = try await world.mac.engine.record(library: library(at: 100, seconds: 7_600))
        XCTAssertEqual(launch.recorded, 0)
        let readOn = try await world.mac.engine.record(library: library(at: 200, seconds: 4_000), feeds: [])
        XCTAssertEqual(readOn.recorded, 2, "the place and the last opening")
    }

    /// A merge brings a bookmark, and the library can't be saved. Then the feed store loads, and TextMouth stops: the
    /// library read at the next start lacks the bookmark, which nobody deleted.
    func testFeedsLoadingAfterAnUnsavedMergeDeleteNoBookmark() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feeds-load-unsaved"))
        let book = SyncTestFixtures.book(title: "Tide Tables")
        let saved = SyncTestFixtures.library(books: [book])
        try await world.mac.engine.record(library: saved)
        _ = try await world.mac.engine.exchange(in: world.folder)
        var marked = book
        marked.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 40)]
        try await world.phone.engine.record(library: SyncTestFixtures.library(books: [marked]), feeds: [])
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)
        let merge = await world.mac.engine.application(for: saved, voices: nil)
        XCTAssertEqual(merge.library.books.first?.bookmarks.count, 1)
        try await world.mac.engine.didApply(merge, keys: [])
        let unsaved = try await world.mac.engine.record(library: merge.library, feeds: [], unsaved: .init(index: true, books: [book.id]))
        XCTAssertEqual(unsaved.recorded, 0)

        try world.restart(\.mac)
        let sent = try await world.mac.engine.record(library: saved, feeds: [])
        XCTAssertEqual(sent.recorded, 0, "the bookmark's lack went out as its deletion")
        let again = await world.mac.engine.application(for: saved, feeds: [], voices: nil)
        XCTAssertEqual(again.library.books.first?.bookmarks.count, 1)
    }

    /// A subscription made on the Mac reaches the iPhone, and the iPhone's change of it reaches the Mac.
    func testAFeedAndItsSettingTravelBothWays() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feed-two-devices"))
        let folder = BookFolder(name: "Show")
        let macLibrary = SyncTestFixtures.library(folders: [folder])
        var show = Feed(
            feedURL: try XCTUnwrap(URL(string: "https://example.com/show.xml")), folderID: folder.id,
            subscribedDate: Date(timeIntervalSince1970: 1_000)
        )
        show.itemPolicyOverride = FeedItemPolicy(choice: .onlyNewestListed, newestCount: 3)
        show.rememberItems([WebFetcher.digest(ofText: "guid:prior")])
        try await world.mac.engine.record(library: macLibrary, feeds: [show])
        _ = try await world.mac.engine.exchange(in: world.folder)

        // The iPhone has no library yet and no feeds: both arrive, the folder first.
        _ = try await world.phone.engine.exchange(in: world.folder)
        let empty = Library()
        try await world.phone.engine.record(library: empty, feeds: [])
        let onPhone = await world.phone.engine.application(for: empty, feeds: [], voices: nil)
        XCTAssertEqual(onPhone.library.folders.map(\.id), [folder.id])
        let arrived = try XCTUnwrap(onPhone.feeds.feedsToAdd.first)
        XCTAssertEqual(arrived.id, show.id)
        XCTAssertEqual(arrived.folderID, folder.id)
        XCTAssertEqual(arrived.seenItemDigests, show.seenItemDigests)
        XCTAssertEqual(arrived.itemPolicyOverride, show.itemPolicyOverride)
        try await world.phone.engine.didApply(onPhone, keys: onPhone.appliedKeys)

        // The iPhone stops checking the feed; the applied state records only that.
        var phoneFeed = arrived
        phoneFeed.unsubscribedDate = Date(timeIntervalSince1970: 5_000)
        let recorded = try await world.phone.engine.record(library: onPhone.library, feeds: [phoneFeed])
        XCTAssertEqual(recorded.recorded, 1)
        _ = try await world.phone.engine.exchange(in: world.folder)

        let back = try await world.mac.engine.exchange(in: world.folder)
        XCTAssertTrue(back.changedKeys.contains(.feed(show.id, .unsubscribed)))
        let onMac = await world.mac.engine.application(for: macLibrary, feeds: [show], voices: nil)
        XCTAssertEqual(onMac.feeds.feedsToChange.map(\.unsubscribedDate), [phoneFeed.unsubscribedDate])
        XCTAssertTrue(onMac.feeds.feedsToAdd.isEmpty)
    }

    /// A saved folder must not make an unsaved subscription look like a
    /// fresh local change when the sync records the library again.
    func testAPartlySavedMergeDoesNotPublishTheUnsavedFeed() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feed-partly-saved"))
        let folder = BookFolder(name: "Interviews")
        let library = SyncTestFixtures.library(folders: [folder])
        let show = Feed(
            feedURL: try XCTUnwrap(URL(string: "https://example.com/interviews.xml")), folderID: folder.id,
            subscribedDate: Date(timeIntervalSince1970: 1_000)
        )
        try await world.mac.engine.record(library: library, feeds: [show])
        _ = try await world.mac.engine.exchange(in: world.folder)
        try await world.phone.engine.record(library: Library(), feeds: [])
        _ = try await world.phone.engine.exchange(in: world.folder)
        let landing = await world.phone.engine.application(for: Library(), feeds: [], voices: nil)
        let arrived = try XCTUnwrap(landing.feeds.feedsToAdd.first)
        let saved = landing.appliedKeys.filter { $0.feedID == nil }
        XCTAssertFalse(saved.isEmpty)
        XCTAssertTrue(landing.appliedKeys.contains(.feed(show.id, .presence)))
        try await world.phone.engine.didApply(landing, keys: saved)
        try await world.phone.engine.settleLaunch(library: landing.library, feeds: [arrived])
        let sent = try await world.phone.engine.record(library: landing.library, feeds: [arrived])
        XCTAssertEqual(sent.recorded, 0, "The unsaved subscription was sent as a fresh edit")

        // Only the folder survived the restart. The feed must still come in.
        try world.restart(\.phone)
        let restarted = try await world.phone.engine.record(library: landing.library, feeds: [])
        XCTAssertEqual(restarted.recorded, 0)
        let again = await world.phone.engine.application(for: landing.library, feeds: [], voices: nil)
        XCTAssertEqual(again.feeds.feedsToAdd.map(\.id), [show.id])
    }

    /// The record of a feed can't be saved after two merges in a row, or the library neither. What they brought is in an
    /// episode all the same, and stays the iPhone's: the bookmark removed there goes here too, and the place follows
    /// (B379). What the listener takes back here is gone on both, though no file ever had it.
    func testWhatUnsavedMergesBroughtToAnEpisodeIsNotSentAsMadeHere() async throws {
        /// An episode as one device has it.
        struct Episode {
            var row: Book
            var item: FeedItem
        }
        let folder = BookFolder(name: "Show")
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/unsaved")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        let quote = Bookmark(number: 1, chapterIndex: 0, characterOffset: 100)
        let name = Bookmark(number: 2, chapterIndex: 0, characterOffset: 200)
        for savesRows in [true, false] {
            let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("episode-unsaved-\(savesRows)"))
            /// One sync of `engine`. The merge is then in `episode`, whether it can be saved or not.
            func sync(_ engine: SyncEngine, _ episode: inout Episode, saves: Bool = true) async throws {
                let library = SyncTestFixtures.library(books: [episode.row], folders: [folder])
                let records = [show.id: FeedRecord(feed: show, items: [episode.item])]
                try await engine.record(library: library, feeds: [show], feedRecords: records)
                _ = try await engine.exchange(in: world.folder)
                try await engine.record(library: library, feeds: [show], feedRecords: records)
                let merge = await engine.application(for: library, feeds: [show], voices: nil, feedRecords: records)
                episode.row = try XCTUnwrap(merge.library.books.first)
                if case .setPlayedDate(let date)? = merge.feeds.edits[show.id]?.first?.mark { episode.item.playedDate = date }
                try await engine.didApply(merge, keys: merge.appliedKeys.filter { saves || (savesRows && $0.subscription == nil) })
            }
            var mac = Episode(row: SyncTestFixtures.book(format: .audio),
                              item: FeedItem(id: "guid:one", title: "Test", firstSeen: show.subscribedDate))
            mac.row.feedLink = FeedBookLink(feedID: show.id, itemID: mac.item.id)
            var phone = mac
            try await sync(world.mac.engine, &mac)
            for (offset, bookmarks) in [(300, [quote, name]), (900, [name])] {
                phone.row.readingPosition = ReadingPosition(characterOffset: offset)
                phone.row.readingPosition?.lastUpdated = Date(timeIntervalSince1970: TimeInterval(offset))
                phone.row.bookmarks = bookmarks
                phone.item.playedDate = Date(timeIntervalSince1970: 350)
                try await sync(world.phone.engine, &phone)
                try await sync(world.mac.engine, &mac, saves: false)
                XCTAssertEqual(mac.row.readingPosition?.characterOffset, offset)
                XCTAssertEqual(Set(mac.row.bookmarks.map(\.id)), Set(bookmarks.map(\.id)))
                XCTAssertNotNil(mac.item.playedDate)
            }
            mac.row.bookmarks = []
            mac.item.playedDate = nil
            try await sync(world.mac.engine, &mac)
            try await sync(world.phone.engine, &phone)
            for episode in [mac, phone] {
                XCTAssertEqual(episode.row.readingPosition?.characterOffset, 900)
                XCTAssertEqual(episode.row.bookmarks, [])
                XCTAssertNil(episode.item.playedDate)
            }
        }
    }

    /// The iPhone unsubscribes from a feed. After two merges in a row the Mac can save its library, but not the feed's
    /// record. A start from the record as it was subscribes nobody again (B379).
    func testAnUnsubscribingThatCouldNotBeSavedIsNotUndone() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feed-unsaved-unsubscribing"))
        let folder = BookFolder(name: "Show"), library = SyncTestFixtures.library(folders: [folder])
        let saved = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/left")), folderID: folder.id,
                         subscribedDate: Date(timeIntervalSince1970: 1))
        for device in [world.mac, world.phone, world.mac] {
            try await device.engine.record(library: library, feeds: [saved])
            _ = try await device.engine.exchange(in: world.folder)
        }
        var left = saved
        left.unsubscribedDate = Date(timeIntervalSince1970: 5_000)
        try await world.phone.engine.record(library: library, feeds: [left])
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)
        for feed in [saved, left] {
            let merge = await world.mac.engine.application(for: library, feeds: [feed], voices: nil)
            try await world.mac.engine.didApply(merge, keys: merge.appliedKeys.filter { $0.subscription == nil })
            let unsaved = try await world.mac.engine.record(library: library, feeds: [left], unsaved: .init(feeds: [left.id]))
            XCTAssertEqual(unsaved.recorded, 0)
        }
        try world.restart(\.mac)
        let start = try await world.mac.engine.record(library: library, feeds: [saved])
        XCTAssertEqual(start.recorded, 0)
        let again = await world.mac.engine.application(for: library, feeds: [saved], voices: nil)
        XCTAssertEqual(again.feeds.feedsToChange.map(\.unsubscribedDate), [left.unsubscribedDate])
    }

    /// The Mac can't save the feed that the iPhone's subscription brought, and the listener deletes it there before the next
    /// recording. The iPhone deletes it too, and it doesn't come back (B381).
    func testAFeedThatAnUnsavedMergeBroughtIsDeletedForGood() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feed-unsaved-deleted"))
        let folder = BookFolder(name: "Show"), library = SyncTestFixtures.library(folders: [folder])
        let show = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/deleted")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        let mac = world.mac.engine, phone = world.phone.engine
        try await phone.record(library: library, feeds: [show])
        _ = try await phone.exchange(in: world.folder)
        try await mac.record(library: library, feeds: [])
        _ = try await mac.exchange(in: world.folder)
        let merge = await mac.application(for: library, feeds: [], voices: nil)
        XCTAssertEqual(merge.feeds.feedsToAdd.map(\.id), [show.id])
        try await mac.didApply(merge, keys: merge.appliedKeys.filter { $0.subscription == nil })

        let deletion = try await mac.record(library: library, feeds: [], unsaved: .init(deletedFeeds: [show.id]))
        XCTAssertEqual(deletion.recorded, 1)
        _ = try await mac.exchange(in: world.folder)
        let again = await mac.application(for: library, feeds: [], voices: nil)
        XCTAssertEqual(again.feeds.feedsToAdd, [])
        _ = try await phone.exchange(in: world.folder)
        let onPhone = await phone.application(for: library, feeds: [show], voices: nil)
        XCTAssertEqual(onPhone.feeds.feedsToRemove, [show.id])
    }

    /// Delete Feed… can't remove the old record on the Mac, and the listener subscribes again. What they do in the new
    /// subscription reaches the iPhone, before the old record goes at last and in the moment it does (B381).
    func testWhatIsHeardAfterSubscribingAgainOutlivesTheOldRecord() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feed-subscribed-again"))
        let original = BookFolder(name: "Show"), replacement = BookFolder(name: "Show 2")
        let folders = [original, replacement], mac = world.mac.engine, phone = world.phone.engine
        let address = try XCTUnwrap(URL(string: "https://example.com/again"))
        let old = Feed(feedURL: address, folderID: original.id, subscribedDate: Date(timeIntervalSince1970: 1_000))
        var new = Feed(feedURL: address, folderID: replacement.id, subscribedDate: Date(timeIntervalSince1970: 2_000))
        let items = ["guid:one", "guid:two"].map { id in
            var item = FeedItem(id: id, title: "Test", firstSeen: new.subscribedDate)
            item.playedDate = Date(timeIntervalSince1970: 3_000)
            return item
        }
        let rows = items.enumerated().map { [new] number, item in
            var row = SyncTestFixtures.book(format: .audio)
            row.feedLink = FeedBookLink(feedID: new.id, itemID: item.id)
            row.readingPosition = ReadingPosition(characterOffset: 300 + number)
            row.readingPosition?.lastUpdated = Date(timeIntervalSince1970: 3_000)
            row.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 40 + number)]
            return row
        }
        /// The Mac records with the first `count` episodes heard, and syncs.
        func sync(_ count: Int, feeds: [Feed]) async throws {
            try await mac.record(
                library: SyncTestFixtures.library(books: Array(rows.prefix(count)), folders: folders), feeds: feeds,
                feedRecords: [new.id: FeedRecord(feed: new, items: Array(items.prefix(count)))]
            )
            _ = try await mac.exchange(in: world.folder)
        }
        try await sync(0, feeds: [old])
        try await sync(0, feeds: [old, new])
        try await sync(1, feeds: [old, new])
        new.deleteDownloadsDaysAfterPlayedOverride = 7
        try await sync(2, feeds: [new])

        let empty = Library()
        try await phone.record(library: empty, feeds: [])
        _ = try await phone.exchange(in: world.folder)
        let arrival = await phone.application(for: empty, feeds: [], voices: nil)
        XCTAssertEqual(arrival.feeds.feedsToAdd.map(\.id), [new.id])
        XCTAssertEqual(arrival.feeds.feedsToAdd.first?.deleteDownloadsDaysAfterPlayedOverride, 7)
        for (number, item) in items.enumerated() {
            let waiting = arrival.feeds.waiting[SyncEpisode(feedID: new.id, itemID: item.id)]
            XCTAssertEqual(waiting?.position?.characterOffset, 300 + number, item.id)
            XCTAssertEqual(waiting?.bookmarks.map(\.characterOffset), [40 + number], item.id)
            XCTAssertEqual(waiting?.mark, .setPlayedDate(item.playedDate), item.id)
        }
        let more = try await mac.record(
            library: SyncTestFixtures.library(books: rows, folders: folders), feeds: [new],
            feedRecords: [new.id: FeedRecord(feed: new, items: items)]
        )
        XCTAssertEqual(more.recorded, 0, "sent once")
    }

    /// One show subscribed apart on both devices is one feed on each; Delete Feed… on the Mac
    /// deletes the iPhone's copy too, and the Mac never adds that copy back at its next sync.
    func testDeletingOneCopyDeletesTheOther() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feed-two-copies"))
        let macFolder = BookFolder(name: "Show")
        let phoneFolder = BookFolder(name: "Show on iPhone")
        let macLibrary = SyncTestFixtures.library(folders: [macFolder])
        let phoneLibrary = SyncTestFixtures.library(folders: [phoneFolder])
        let mine = Feed(
            feedURL: try XCTUnwrap(URL(string: "https://example.com/show.xml")), folderID: macFolder.id,
            subscribedDate: Date(timeIntervalSince1970: 1_000)
        )
        let theirs = Feed(
            feedURL: try XCTUnwrap(URL(string: "http://Example.com/show.xml/")), folderID: phoneFolder.id,
            subscribedDate: Date(timeIntervalSince1970: 2_000)
        )
        try await world.mac.engine.record(library: macLibrary, feeds: [mine])
        _ = try await world.mac.engine.exchange(in: world.folder)
        try await world.phone.engine.record(library: phoneLibrary, feeds: [theirs])
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)
        // Each device leaves the other's copy out.
        let first = await world.mac.engine.application(for: macLibrary, feeds: [mine], voices: nil)
        XCTAssertTrue(first.feeds.feedsToAdd.isEmpty)
        try await world.mac.engine.didApply(first, keys: first.appliedKeys)

        // Delete Feed… on the Mac.
        let recorded = try await world.mac.engine.record(library: first.library, feeds: [])
        XCTAssertEqual(recorded.recorded, 2, "the Mac's feed and the iPhone's copy")
        _ = try await world.mac.engine.exchange(in: world.folder)
        let onMac = await world.mac.engine.application(for: first.library, feeds: [], voices: nil)
        XCTAssertTrue(onMac.feeds.feedsToAdd.isEmpty, "the iPhone's copy is not added back")

        _ = try await world.phone.engine.exchange(in: world.folder)
        let onPhone = await world.phone.engine.application(for: phoneLibrary, feeds: [theirs], voices: nil)
        XCTAssertEqual(onPhone.feeds.feedsToRemove, [theirs.id])
    }

    /// The Mac deletes a feed that the iPhone, offline, still uses: later its listener changes a setting there. That
    /// change brings the feed back, and it has to be the iPhone's own subscription, or its downloads would go and a
    /// feed without them would come in its place.
    func testASettingChangedAfterTheOtherCopyWasDeletedKeepsTheFeedHere() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("feed-kept-copy"))
        let folder = BookFolder(name: "Show")
        let library = SyncTestFixtures.library(folders: [folder])
        let mine = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/kept.xml")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1_000))
        var theirs = Feed(feedURL: mine.feedURL, folderID: folder.id, subscribedDate: Date(timeIntervalSince1970: 2_000))
        try await world.mac.engine.record(library: library, feeds: [mine])
        _ = try await world.mac.engine.exchange(in: world.folder)
        try await world.phone.engine.record(library: library, feeds: [theirs])
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)

        // Delete Feed… on the Mac takes both subscriptions. The iPhone hasn't heard of it.
        let recorded = try await world.mac.engine.record(library: library, feeds: [])
        XCTAssertEqual(recorded.recorded, 2)
        _ = try await world.mac.engine.exchange(in: world.folder)
        try await Task.sleep(for: .milliseconds(20))
        theirs.deleteDownloadsDaysAfterPlayedOverride = 7
        try await world.phone.engine.record(library: library, feeds: [theirs])
        _ = try await world.phone.engine.exchange(in: world.folder)
        let onPhone = await world.phone.engine.application(for: library, feeds: [theirs], voices: nil)
        XCTAssertEqual(onPhone.feeds.feedsToRemove, [])
        XCTAssertEqual(onPhone.feeds.feedsToAdd, [])
    }
}
