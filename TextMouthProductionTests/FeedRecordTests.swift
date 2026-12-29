import XCTest
@testable import TextMouth
@testable import TextMouthFeeds
@testable import TextMouthBase

/// The feed engine's models and records (FR03): an item's identity, its
/// download state and how its record writes it, the link from a book's
/// package record to its feed item, and the two stores: the records in the
/// data directory's Feeds folder, which sync, and this Mac's fetch details
/// in Caches, which never do.
@MainActor
final class FeedRecordTests: XCTestCase {

    // MARK: - Identity

    /// An item is known by its guid, else its enclosure's address, else its
    /// link and title, else a digest of its summary, each kind of key with a
    /// prefix of its own; a blank guid counts as none.
    func testIdentityFollowsGuidThenEnclosureThenLinkAndTitle() throws {
        let enclosure = try XCTUnwrap(URL(string: "https://cdn.example/show/7.mp3"))
        let link = try XCTUnwrap(URL(string: "https://show.example/7"))

        XCTAssertEqual(
            FeedItemIdentity.key(guid: " ep-7 ", enclosureURL: enclosure, link: link, title: "Seven", summaryHTML: nil),
            "guid:ep-7"
        )
        XCTAssertEqual(
            FeedItemIdentity.key(guid: "  ", enclosureURL: enclosure, link: link, title: "Seven", summaryHTML: nil),
            "enclosure:https://cdn.example/show/7.mp3"
        )
        XCTAssertEqual(
            FeedItemIdentity.key(guid: nil, enclosureURL: nil, link: link, title: " Seven ", summaryHTML: nil),
            "link:https://show.example/7\u{1F}Seven"
        )
        XCTAssertEqual(
            FeedItemIdentity.key(guid: nil, enclosureURL: nil, link: nil, title: "Seven", summaryHTML: nil),
            "link:\u{1F}Seven"
        )
        let bySummary = FeedItemIdentity.key(guid: nil, enclosureURL: nil, link: nil, title: "", summaryHTML: "<p>Only words</p>")
        XCTAssertTrue(bySummary.hasPrefix("summary:"))
        XCTAssertEqual(bySummary, FeedItemIdentity.key(guid: nil, enclosureURL: nil, link: nil, title: " ", summaryHTML: "<p>Only words</p>"))
        XCTAssertNotEqual(bySummary, FeedItemIdentity.key(guid: nil, enclosureURL: nil, link: nil, title: "", summaryHTML: "<p>Other words</p>"))
    }

    /// A guid that is an address is still a guid: it never matches the same
    /// address as an enclosure, and a link and title split differently never
    /// match each other.
    func testIdentityKindsNeverCollide() throws {
        let address = try XCTUnwrap(URL(string: "https://cdn.example/a.mp3"))
        XCTAssertNotEqual(
            FeedItemIdentity.key(guid: address.absoluteString, enclosureURL: nil, link: nil, title: "", summaryHTML: nil),
            FeedItemIdentity.key(guid: nil, enclosureURL: address, link: nil, title: "", summaryHTML: nil)
        )
        XCTAssertNotEqual(
            FeedItemIdentity.key(guid: nil, enclosureURL: nil, link: URL(string: "https://x.example/a"), title: "bc", summaryHTML: nil),
            FeedItemIdentity.key(guid: nil, enclosureURL: nil, link: URL(string: "https://x.example/ab"), title: "c", summaryHTML: nil)
        )
    }

    // MARK: - Enclosures

    /// An enclosure's kind comes from its MIME type's top level, and from
    /// its address's extension when the type is generic or missing; video
    /// counts as playable, and anything else does not.
    func testEnclosureKindComesFromTypeThenExtension() throws {
        func kind(_ type: String?, _ address: String) throws -> FeedMediaKind {
            FeedEnclosure(url: try XCTUnwrap(URL(string: address)), mimeType: type, length: nil).kind
        }
        XCTAssertEqual(try kind("audio/mpeg", "https://a.example/x"), .audio)
        XCTAssertEqual(try kind("Audio/X-M4A ", "https://a.example/x"), .audio)
        XCTAssertEqual(try kind("video/mp4", "https://a.example/x"), .video)
        XCTAssertEqual(try kind("application/octet-stream", "https://a.example/x.m4b?token=1"), .audio)
        XCTAssertEqual(try kind(nil, "https://a.example/x.MOV"), .video)
        XCTAssertEqual(try kind("application/pdf", "https://a.example/x.pdf"), .other)
        XCTAssertTrue(FeedEnclosure(url: try XCTUnwrap(URL(string: "https://a.example/v.m4v")), mimeType: nil, length: nil).isPlayable)

        let article = FeedItem(id: "guid:1", title: "Notes", firstSeen: Date())
        XCTAssertTrue(article.isArticle)
    }

    // MARK: - Download State

    /// A download's note says only that it downloads, to see and to hear:
    /// how far it has got is the feed downloads section's (FR10). The others
    /// say what they are, the same both ways.
    func testStateNotesSayWhatTheStateIs() {
        XCTAssertEqual(FeedItemState.downloading.visibleNote, "Downloading")
        XCTAssertEqual(FeedItemState.downloading.spokenNote, "Downloading")
        XCTAssertEqual(FeedItemState.notDownloaded.spokenNote, "Not Downloaded")
        XCTAssertEqual(FeedItemState.failed("The server says the file is gone.").visibleNote, "Download Failed")
        XCTAssertEqual(FeedItemState.downloaded(bookID: UUID()).spokenNote, "Downloaded")
        XCTAssertEqual(FeedItemState.failed("Gone.").failureReason, "Gone.")
    }

    /// A record writes a download in progress as not downloaded, and reads
    /// back failures and downloads as they were; a state it can't make sense
    /// of reads as not downloaded instead of failing the record.
    func testStatesRoundTripExceptADownloadInProgress() throws {
        let bookID = UUID()
        for (state, expected) in [
            (FeedItemState.notDownloaded, FeedItemState.notDownloaded),
            (.downloading, .notDownloaded),
            (.failed("The server didn't answer."), .failed("The server didn't answer.")),
            (.downloaded(bookID: bookID), .downloaded(bookID: bookID)),
        ] {
            let data = try JSONEncoder().encode(state)
            XCTAssertEqual(try JSONDecoder().decode(FeedItemState.self, from: data), expected)
        }
        for odd in [#"{"kind": "streaming"}"#, #"{"kind": "downloaded"}"#, #"{}"#] {
            XCTAssertEqual(try JSONDecoder().decode(FeedItemState.self, from: Data(odd.utf8)), .notDownloaded, odd)
        }
    }

    /// A record round-trips through its file with its format version, and
    /// its durable form, which is what the file holds, has no download in
    /// progress.
    func testARecordRoundTripsAndItsDurableFormHasNoDownloadInProgress() throws {
        var record = Self.record(itemCount: 2)
        record.items[0].state = .downloading
        record.items[1].playedDate = Date(timeIntervalSince1970: 1_800_000_000)

        let data = try FeedRecordCoding.encoder().encode(record)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["formatVersion"] as? Int, FeedRecord.currentFormatVersion)
        let decoded = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: data)

        XCTAssertEqual(decoded, record.durable)
        XCTAssertEqual(decoded.items[0].state, .notDownloaded)
        XCTAssertEqual(record.durable.items[1], record.items[1])
    }

    /// A record keeps its feed's size, with whether the feed lists more
    /// entries than TextMouth reads; a record written before TextMouth
    /// recorded the size loads without it, as a new subscription is before
    /// its feed is read. The size exceeds a number kept only when the feed
    /// lists more.
    func testAFeedsSizeRoundTripsAndAnOlderRecordLoadsWithoutIt() throws {
        var record = Self.record(itemCount: 2)
        XCTAssertNil(record.feed.entryTotal, "a subscription knew its feed's size before reading it")
        record.feed.entryTotal = FeedEntryTotal(count: 2_000, listsMore: true)
        let data = try FeedRecordCoding.encoder().encode(record)
        XCTAssertEqual(try FeedRecordCoding.decoder().decode(FeedRecord.self, from: data), record)

        // The same file as a TextMouth that recorded no size wrote it.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var feed = try XCTUnwrap(object["feed"] as? [String: Any])
        XCTAssertNotNil(feed.removeValue(forKey: "entryTotal"), "the record wrote no size")
        object["feed"] = feed
        let older = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(older.feed.entryTotal)
        record.feed.entryTotal = nil
        XCTAssertEqual(older, record)

        XCTAssertTrue(FeedEntryTotal(count: 381).exceeds(10))
        XCTAssertFalse(FeedEntryTotal(count: 10).exceeds(10))
        XCTAssertFalse(FeedEntryTotal(count: 5).exceeds(10), "a feed listing fewer entries than the record keeps")
        XCTAssertTrue(FeedEntryTotal(count: 2_000, listsMore: true).exceeds(2_000))
    }

    /// The items a library lists leave out the ones the listener deleted,
    /// which the record keeps so a refresh never brings them back.
    func testListedItemsLeaveOutDeletedOnes() {
        var record = Self.record(itemCount: 3)
        record.items[1].deletedDate = Date()
        XCTAssertEqual(record.listedItems.map(\.id), [record.items[0].id, record.items[2].id])
    }

    // MARK: - The Link From a Book

    /// A book's package record keeps the feed item it came from through
    /// every save of the book's state, though the library row never holds
    /// it; an ordinary book's record names none, and writes no key for it.
    func testTheFeedLinkSurvivesSavesOfTheBooksState() throws {
        let folder = try makeSandboxDirectory("FeedLink")
        let package = folder.appendingPathComponent("Episode.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let book = Book(
            title: "Episode",
            format: .audio,
            filePath: package.appendingPathComponent("episode.mp3").path,
            md5Hash: "abc",
            folderPath: "",
            tmbDirectoryName: package.lastPathComponent
        )
        var info = book.makeBookInfo()
        XCTAssertNil(info.metadata.feedLink)
        let link = FeedBookLink(feedID: UUID(), itemID: "guid:ep-1")
        info.metadata.feedLink = link
        try info.save(to: package)

        var moved = book
        moved.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 120)
        try moved.saveBookInfoThrowing(inPackageAt: package)

        XCTAssertEqual(try BookInfo.load(from: package).metadata.feedLink, link)

        let ordinary = try FeedRecordCoding.encoder().encode(book.makeBookInfo())
        XCTAssertFalse(String(decoding: ordinary, as: UTF8.self).contains("feedLink"))
    }

    // MARK: - The Record Store

    /// A new subscription's record is written to Feeds/<feed ID>.json, a
    /// download under way alone writes nothing, a durable change writes the
    /// file again, and removing the feed deletes it.
    func testRecordsAreWrittenOnlyWhenTheirDurableFormChanges() async throws {
        let folder = try makeSandboxDirectory("FeedStore").appendingPathComponent("Feeds", isDirectory: true)
        let writes = LockedValue(0)
        let store = Self.countingStore(in: folder, writes: writes)
        // Edit the second item and check both rows in order, in memory and on disk.
        let record = Self.record(itemCount: 2)
        let first = try XCTUnwrap(record.items.first)
        var second = try XCTUnwrap(record.items.last)
        let itemID = second.id
        let file = FeedPaths.recordFile(of: record.feed.id, in: folder)

        store.add(record)
        await store.flush()
        XCTAssertEqual(try FeedRecordCoding.decoder().decode(FeedRecord.self, from: Data(contentsOf: file)), record)
        let written = try Data(contentsOf: file)

        try FileManager.default.removeItem(at: file)
        store.updateItem(itemID, of: record.feed.id) { $0.state = .waiting("network") }
        store.updateItem(itemID, of: record.feed.id) { $0.state = .downloading }
        await store.flush()
        XCTAssertEqual(writes.value, 1, "only the subscription should have written")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "a download under way alone was written")
        second.state = .downloading
        XCTAssertEqual(store.record(of: record.feed.id)?.items, [first, second])

        let played = Date(timeIntervalSince1970: 1_800_000_000)
        store.updateItem(itemID, of: record.feed.id) { $0.playedDate = played }
        store.updateItem(itemID, of: record.feed.id) { $0.playedDate = played }
        await store.flush()
        XCTAssertEqual(writes.value, 2, "only a changed played date should write again")
        XCTAssertNotEqual(try Data(contentsOf: file), written)
        let saved = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: Data(contentsOf: file))
        second.state = .notDownloaded
        second.playedDate = played
        XCTAssertEqual(saved.items, [first, second])

        store.remove(record.feed.id)
        await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(store.record(of: record.feed.id))
    }

    /// If a refresh moved another item into the old slot during a change,
    /// only the refresh may reach the list and the saved record.
    func testAnItemEditCannotOverwriteAReorderedRecord() async throws {
        let folder = try makeSandboxDirectory("ReorderedFeed")
        let writes = LockedValue(0)
        let store = Self.countingStore(in: folder, writes: writes)
        let record = Self.record(itemCount: 2)
        let first = try XCTUnwrap(record.items.first)
        store.add(record)
        store.updateItem(first.id, of: record.feed.id) { item in
            item.playedDate = Date(timeIntervalSince1970: 1_800_000_000)
            store.update(record.feed.id) { $0.items.reverse() }
        }
        await store.flush()
        let file = FeedPaths.recordFile(of: record.feed.id, in: folder)
        let saved = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: Data(contentsOf: file))
        let expected = Array(record.items.reversed())
        XCTAssertEqual(store.record(of: record.feed.id)?.items, expected)
        XCTAssertEqual(saved.items, expected)
        XCTAssertEqual(writes.value, 2)
    }

    /// A queued write owns the record as it was when submitted, even if
    /// the caller edits a copy before the write queue drains.
    func testQueuedWriteKeepsTheSubmittedFeedAndItems() async throws {
        let folder = try makeSandboxDirectory("QueuedFeed")
        let store = Self.countingStore(in: folder, writes: LockedValue(0))
        var submitted = Self.record(itemCount: 2)
        let original = submitted
        store.add(submitted)
        submitted.feed.title = "Changed locally"
        submitted.items.removeAll()
        await store.flush()

        let file = FeedPaths.recordFile(of: original.feed.id, in: folder)
        let saved = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved, original)
        XCTAssertEqual(store.record(of: original.feed.id), original)
        XCTAssertNotEqual(saved, submitted)
    }

    /// Changes that come in a row, as ten presses of a speed key make in an
    /// episode whose feed has a speed of its own (FR23), write the record
    /// once, with the last of them. A quit counts that write among those it
    /// waits for, and begins it at once.
    func testChangesInARowAreWrittenOnce() async throws {
        let folder = try makeSandboxDirectory("FeedStoreSettling").appendingPathComponent("Feeds", isDirectory: true)
        let writes = LockedValue(0)
        let store = Self.countingStore(in: folder, writes: writes)
        let record = Self.record(itemCount: 1), feedID = record.feed.id
        store.add(record)
        await store.flush()
        func press(_ times: ClosedRange<Int>) {
            for time in times {
                store.update(feedID, onceSettled: true) {
                    $0.feed.playbackScope = PlaybackScope(speech: PlaybackChoices(speed: Double(200 + time)))
                }
            }
        }

        press(1...10)
        XCTAssertEqual(writes.value, 1, "written at a press")
        XCTAssertTrue(store.hasChangesUnderWay, "a quit would lose the last speed")
        await store.flush()
        XCTAssertEqual(writes.value, 2)
        XCTAssertFalse(store.hasChangesUnderWay)
        XCTAssertEqual(FeedStore.readRecords(in: folder).records[feedID]?.feed.playbackScope?.speech?.speed, 210)

        // Left alone, the write comes by itself. A change of another kind
        // is written at once, and takes the waiting write's place.
        press(11...12)
        await waitFor("the last speed is written") { writes.value == 3 }
        press(13...13)
        let itemID = try XCTUnwrap(record.items.first?.id)
        store.updateItem(itemID, of: feedID) { $0.playedDate = Date() }
        await store.flush()
        XCTAssertEqual(writes.value, 4)
    }

    /// Loading reads every record named by a feed's ID, takes the ID from
    /// the file's name, leaves a sync service's conflict copy unread, and
    /// preserves a damaged record beside itself, leaving it out.
    func testLoadingReadsRecordsAndPreservesDamagedOnes() async throws {
        let folder = try makeSandboxDirectory("FeedStoreLoad").appendingPathComponent("Feeds", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kept = Self.record(itemCount: 2)
        let encoder = FeedRecordCoding.encoder()
        try encoder.encode(kept).write(to: FeedPaths.recordFile(of: kept.feed.id, in: folder))
        try encoder.encode(Self.record(itemCount: 1))
            .write(to: folder.appendingPathComponent("\(kept.feed.id.uuidString) 2.json"))
        let copiedID = UUID()
        try encoder.encode(kept).write(to: FeedPaths.recordFile(of: copiedID, in: folder))
        let damagedID = UUID()
        let damagedFile = FeedPaths.recordFile(of: damagedID, in: folder)
        let damaged = Data(#"{"formatVersion": 1, "feed": {"id""#.utf8)
        try damaged.write(to: damagedFile)

        let store = FeedStore(location: .folder(folder))
        await store.load()

        XCTAssertTrue(store.hasLoaded)
        XCTAssertEqual(Set(store.records.keys), [kept.feed.id, copiedID])
        XCTAssertEqual(store.record(of: kept.feed.id), kept)
        XCTAssertEqual(store.record(of: copiedID)?.feed.id, copiedID)
        let copies = LibraryIndexQuarantine.existingCopies(of: damagedFile)
        XCTAssertEqual(copies.count, 1, "the damaged record was not preserved")
        XCTAssertEqual(try copies.first.map { try Data(contentsOf: $0) }, damaged)
        XCTAssertFalse(debugLogLines(containing: "FEED_RECORD_UNREADABLE: could not read \(damagedFile.lastPathComponent)").isEmpty)
    }

    /// Only a file named exactly by a feed's ID and ".json" holds a record.
    func testOnlyAFeedsOwnNameHoldsItsRecord() {
        let id = UUID()
        XCTAssertEqual(FeedPaths.feedID(ofRecordNamed: "\(id.uuidString).json"), id)
        XCTAssertNil(FeedPaths.feedID(ofRecordNamed: "\(id.uuidString.lowercased()).json"))
        XCTAssertNil(FeedPaths.feedID(ofRecordNamed: "\(id.uuidString) 2.json"))
        XCTAssertNil(FeedPaths.feedID(ofRecordNamed: "\(id.uuidString).json.unreadable-20261004T101500Z"))
        XCTAssertNil(FeedPaths.feedID(ofRecordNamed: "\(id.uuidString).txt"))
        XCTAssertNil(FeedPaths.feedID(ofRecordNamed: ".json"))
    }

    /// A record written while a data-directory move holds storage work waits
    /// for the move, and lands in the data directory the move published,
    /// never in the old one.
    func testARecordWrittenDuringAMoveLandsInTheNewDataDirectory() async throws {
        let oldRoot = try makeSandboxDirectory("FeedMoveOld")
        let newRoot = try makeSandboxDirectory("FeedMoveNew")
        let boundary = StorageBoundary(root: oldRoot)
        let store = FeedStore(location: Self.location(movingWith: boundary))
        let record = Self.record(itemCount: 1)

        let hold = try boundary.holdWork(for: .movingDataDirectory)
        store.add(record)
        boundary.publish(root: newRoot)
        hold.release()
        await store.flush()

        XCTAssertTrue(FileManager.default.fileExists(
            atPath: FeedPaths.recordFile(of: record.feed.id, in: FeedPaths.recordsFolder(in: newRoot)).path
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: FeedPaths.recordsFolder(in: oldRoot).path))
    }

    /// While the data directory is unavailable a change is kept in memory
    /// and written nowhere; once the data directory is back, it is written.
    func testAChangeWaitsWhileTheDataDirectoryIsUnavailable() async throws {
        let folder = try makeSandboxDirectory("FeedUnavailable").appendingPathComponent("Feeds", isDirectory: true)
        let unavailable = LockedValue(true)
        let location = FeedStore.Location(
            currentFolder: { folder },
            folder: { _ in folder },
            boundary: StorageBoundary(root: folder.deletingLastPathComponent()),
            isUnavailable: { unavailable.value }
        )
        let store = FeedStore(location: location)
        let record = Self.record(itemCount: 1)
        let file = FeedPaths.recordFile(of: record.feed.id, in: folder)

        store.add(record)
        await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(store.unsavedFeedIDs, [record.feed.id])

        unavailable.value = false
        store.saveUnsavedRecords()
        await store.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(store.unsavedFeedIDs, [])
    }

    /// A record that can't be written is reported to the failure center as
    /// every other save is: naming the feed and its file, with a retry, as
    /// an unsaved change. A retry that still fails says so; one that works
    /// writes the record as it is now, settles the failure, and says the
    /// subscriptions are saved. Removing the feed's record, as a Delete
    /// Feed… would (Unsubscribe keeps it since FR11's branch D), withdraws a
    /// failure still outstanding, since nothing is left to save.
    func testARecordThatCannotBeSavedIsReportedAndRetried() async throws {
        let folder = try makeSandboxDirectory("FeedSaveFailure").appendingPathComponent("Feeds", isDirectory: true)
        let center = PersistenceFailureCenter()
        let store = FeedStore(location: .folder(folder), failureCenter: center)
        let record = Self.record(itemCount: 1)
        let feedID = record.feed.id
        let itemID = record.items[0].id
        let file = FeedPaths.recordFile(of: feedID, in: folder)
        store.add(record)
        await store.flush()
        XCTAssertTrue(center.outstandingFailures().isEmpty)

        let obstruction = try WriteObstruction.place(at: file)
        let played = Date(timeIntervalSince1970: 1_790_100_000)
        store.updateItem(itemID, of: feedID) { $0.playedDate = played }
        await store.flush()

        let failure = try XCTUnwrap(center.outstandingFailures().first)
        XCTAssertEqual(failure.subject, .feedRecord(feedID: feedID, title: "The Tactile Atlas"))
        XCTAssertEqual(failure.subsystem, .feedRecords)
        XCTAssertEqual(failure.path, file.path)
        XCTAssertNotNil(failure.retry)
        XCTAssertTrue(
            failure.sentence.hasPrefix("Changes to the feed “The Tactile Atlas” could not be saved: "),
            failure.sentence
        )
        XCTAssertTrue(center.hasUnsavedChanges, "quitting would not ask about the feed")
        XCTAssertEqual(store.unsavedFeedIDs, [feedID])

        let stillFailing = recordingAnnouncements { center.retry(.feedRecords) }
        XCTAssertEqual(center.outstandingFailures().count, 1)
        XCTAssertEqual(stillFailing.announcements.first?.message.hasPrefix("Retry did not succeed."), true)

        obstruction.clear()
        let saved = recordingAnnouncements { center.retry(.feedRecords) }
        XCTAssertTrue(center.outstandingFailures().isEmpty)
        XCTAssertEqual(saved.announcements.map(\.message), ["Feed subscriptions saved."])
        let written = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: Data(contentsOf: file))
        XCTAssertEqual(written.items[0].playedDate, played)
        XCTAssertEqual(store.unsavedFeedIDs, [])

        let again = try WriteObstruction.place(at: file)
        store.updateItem(itemID, of: feedID) { $0.playedDate = nil }
        await store.flush()
        XCTAssertEqual(center.outstandingFailures().count, 1)
        store.remove(feedID)
        XCTAssertTrue(center.outstandingFailures().isEmpty, "a removed feed's failure stayed")
        again.clear()
    }

    // MARK: - A Retry While Storage Work Is Held

    /// A retry pressed while an operation holds the storage work, as a
    /// folder edit moving books does, never holds the main thread, which
    /// that operation needs to end: a change made meanwhile already waits
    /// for the hold, and the retry used to wait behind it on the main thread
    /// for good. The retry says the save waits for that operation and comes
    /// once it ends, nothing is written while the hold lasts, and the record
    /// is written as it is now once the hold ends, which settles the
    /// failure and is heard.
    func testARetryWhileStorageWorkIsHeldNeverHoldsTheMainThread() async throws {
        let folder = try makeSandboxDirectory("FeedRetryHeld").appendingPathComponent("Feeds", isDirectory: true)
        let boundary = StorageBoundary(root: folder.deletingLastPathComponent())
        let failed = try await Self.storeWithAFailedWrite(at: .folder(folder, boundary: boundary))
        let hold = try boundary.holdWork(for: .movingBooksBetweenFolders)
        // Let go however the test ends, so no write waits for good.
        defer { hold.release() }
        let replayed = Date(timeIntervalSince1970: 1_790_200_000)
        failed.store.updateItem(failed.itemID, of: failed.feedID) { $0.playedDate = replayed }

        // A retry that waits on the main thread is freed by the watchdog
        // letting the hold go, so the test fails instead of hanging.
        let watchdog = HoldWatchdog(releasing: hold, after: .seconds(10))
        let retried = recordingAnnouncements { failed.center.retry(.feedRecords) }
        XCTAssertFalse(watchdog.standDown(), "the retry held the main thread until the hold was let go")

        XCTAssertEqual(retried.announcements.map(\.message), [
            "Retry did not succeed. Changes to the feed “The Tactile Atlas” could not be saved: "
                + "TextMouth saves them once it has finished moving books between folders.",
        ])
        XCTAssertNil(try Self.playedDateOnDisk(failed.file), "the record was written while the hold lasted")
        XCTAssertEqual(failed.store.unsavedFeedIDs, [failed.feedID])

        hold.release()
        let landed = await recordingAnnouncementsWhileAwaiting { await failed.store.flush() }

        XCTAssertEqual(landed.announcements.map(\.message), ["Feed subscriptions saved."], "the save the retry promised was silent")
        XCTAssertEqual(try Self.playedDateOnDisk(failed.file), replayed)
        XCTAssertEqual(failed.center.outstandingFailures().map(\.subject), [], "the write once the hold ended settled nothing")
        XCTAssertEqual(failed.store.unsavedFeedIDs, [])
    }

    /// A retry pressed while a data-directory move holds the storage work
    /// writes nothing into the data directory being copied, and the change
    /// stays unsaved until it lands in the data directory the move
    /// published, which is heard. It used to write the old one at once,
    /// from the main thread, and call the change saved, which the moved
    /// library never had.
    func testARetryDuringAMoveLandsInTheDataDirectoryTheMovePublished() async throws {
        let oldRoot = try makeSandboxDirectory("FeedRetryMoveOld")
        let newRoot = try makeSandboxDirectory("FeedRetryMoveNew")
        let boundary = StorageBoundary(root: oldRoot)
        let failed = try await Self.storeWithAFailedWrite(at: Self.location(movingWith: boundary))
        let hold = try boundary.holdWork(for: .movingDataDirectory)
        // Let go however the test ends, so no write waits for good.
        defer { hold.release() }

        let retried = recordingAnnouncements { failed.center.retry(.feedRecords) }

        XCTAssertNil(try Self.playedDateOnDisk(failed.file), "the retry wrote into the data directory being moved")
        XCTAssertEqual(
            failed.center.outstandingFailures().map(\.subject),
            [.feedRecord(feedID: failed.feedID, title: "The Tactile Atlas")],
            "the change was called saved"
        )
        XCTAssertEqual(retried.announcements.map(\.message), [
            "Retry did not succeed. Changes to the feed “The Tactile Atlas” could not be saved: "
                + "TextMouth saves them once the move of its data directory ends.",
        ])

        boundary.publish(root: newRoot)
        hold.release()
        let landed = await recordingAnnouncementsWhileAwaiting { await failed.store.flush() }

        XCTAssertEqual(landed.announcements.map(\.message), ["Feed subscriptions saved."], "the save the retry promised was silent")
        let moved = FeedPaths.recordFile(of: failed.feedID, in: FeedPaths.recordsFolder(in: newRoot))
        XCTAssertEqual(try Self.playedDateOnDisk(moved), failed.played)
        XCTAssertNil(try Self.playedDateOnDisk(failed.file), "the old data directory was written after the move")
        XCTAssertEqual(failed.center.outstandingFailures().map(\.subject), [], "the write in the new data directory settled nothing")
    }

    /// A retry that waited for the storage work, and whose write then fails,
    /// says so once that write has ended, as a retry that runs at once does,
    /// with the write's own reason in place of the wait's: the save the
    /// retry promised is never silently missing.
    func testAWaitingRetryWhoseWriteFailsSaysSoOnceItHasEnded() async throws {
        let folder = try makeSandboxDirectory("FeedRetryHeldFails").appendingPathComponent("Feeds", isDirectory: true)
        let boundary = StorageBoundary(root: folder.deletingLastPathComponent())
        let failed = try await Self.storeWithAFailedWrite(at: .folder(folder, boundary: boundary))
        let hold = try boundary.holdWork(for: .rebuildingDirectory)
        // Let go however the test ends, so no write waits for good.
        defer { hold.release() }
        let retried = recordingAnnouncements { failed.center.retry(.feedRecords) }
        XCTAssertEqual(retried.announcements.map(\.message), [
            "Retry did not succeed. Changes to the feed “The Tactile Atlas” could not be saved: "
                + "TextMouth saves them once it has finished rebuilding its data directory.",
        ])

        let obstruction = try WriteObstruction.place(at: failed.file)
        defer { obstruction.clear() }
        hold.release()
        let ended = await recordingAnnouncementsWhileAwaiting { await failed.store.flush() }

        let heard = ended.announcements.map(\.message)
        XCTAssertEqual(heard.count, 1, "VoiceOver heard \(heard)")
        XCTAssertTrue(
            heard.first?.hasPrefix("Retry did not succeed. Changes to the feed “The Tactile Atlas” could not be saved: ") == true,
            "VoiceOver heard \(heard)"
        )
        XCTAssertFalse(heard.first?.contains("TextMouth saves them") == true, "the wait was still given as the reason: \(heard)")
        XCTAssertEqual(
            failed.center.outstandingFailures().map(\.subject),
            [.feedRecord(feedID: failed.feedID, title: "The Tactile Atlas")]
        )
    }

    /// What a retry that waits for the storage work says, for each
    /// operation that can hold it: when the changes are saved, or, for a
    /// switch of libraries, which begins only with nothing unsaved and ends
    /// with TextMouth opening again elsewhere, that they stay unsaved here.
    func testAWaitingRetrySaysWhenTheChangesAreSaved() {
        let said = StorageHoldReason.allCases.map {
            RetryWaitsForStorageWork(operation: $0, action: .save).localizedDescription
        }

        XCTAssertEqual(said, [
            "TextMouth saves them once the move of its data directory ends.",
            "TextMouth saves them once it has finished rebuilding its data directory.",
            "TextMouth saves them once it has finished moving books between folders.",
            "TextMouth is opening again on another library, so they stay unsaved in this one.",
        ])
    }

    /// A retry pressed while an operation holds the failure center's own
    /// boundary, which in the app the store shares, is kept by the center:
    /// nothing is written while the hold lasts and the row says when the
    /// changes are saved; once the hold ends the center runs the retry,
    /// which writes the record as it is then, and the save is heard once.
    func testTheFailureCenterKeepsAFeedRetryWhileItsBoundaryIsHeld() async throws {
        let folder = try makeSandboxDirectory("FeedRetryKept").appendingPathComponent("Feeds", isDirectory: true)
        let boundary = StorageBoundary(root: folder.deletingLastPathComponent())
        let failed = try await Self.storeWithAFailedWrite(at: .folder(folder, boundary: boundary), sharingTheBoundary: true)
        let hold = try boundary.holdWork(for: .movingBooksBetweenFolders)
        // Let go however the test ends, so no write waits for good.
        defer { hold.release() }

        let retried = recordingAnnouncements { failed.center.retry(.feedRecords) }

        XCTAssertEqual(retried.announcements.map(\.message), [
            "Retry did not succeed. Changes to the feed “The Tactile Atlas” could not be saved: "
                + "TextMouth saves them once it has finished moving books between folders.",
        ])
        XCTAssertNil(try Self.playedDateOnDisk(failed.file), "the record was written while the hold lasted")
        XCTAssertTrue(failed.center.hasUnsavedChanges)

        hold.release()
        let ran = recordingAnnouncements { failed.center.runRetriesKeptForStorageWork() }
        await waitForKeptRetries(of: failed.center)
        await failed.store.flush()

        XCTAssertEqual(ran.announcements.map(\.message), ["Feed subscriptions saved."], "the kept retry's save was not heard once")
        XCTAssertEqual(try Self.playedDateOnDisk(failed.file), failed.played)
        XCTAssertEqual(failed.center.outstandingFailures().map(\.subject), [], "the kept retry settled nothing")
    }

    // MARK: - This Mac's Fetch Details

    /// Fetch details round-trip through this Mac's folder, one file per
    /// feed; a damaged file counts as missing, and removing a feed's details
    /// deletes its file.
    func testFetchDetailsRoundTripThroughThisMacsFolder() async throws {
        let folder = try makeSandboxDirectory("FeedFetchStates")
        let feedID = UUID()
        let checked = Date(timeIntervalSince1970: 1_800_000_000)

        let states = FeedFetchStates(folder: folder)
        states.update(feedID) {
            $0.etag = "\"v1\""
            $0.lastModified = "Wed, 01 Oct 2026 10:00:00 GMT"
            $0.bodyDigest = "00ff"
            $0.lastCheck = checked
            $0.lastError = FeedRefreshFailure(message: "feeds.example didn't answer for 30 seconds.", date: checked)
        }
        await states.flush()
        try Data("not json".utf8).write(to: FeedPaths.recordFile(of: UUID(), in: folder))

        let read = FeedFetchStates(folder: folder)
        await read.load()

        XCTAssertEqual(read.states.count, 1)
        XCTAssertEqual(read.state(of: feedID), states.state(of: feedID))
        XCTAssertEqual(read.state(of: UUID()), FeedFetchState())

        read.remove(feedID)
        await read.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: FeedPaths.recordFile(of: feedID, in: folder).path))
    }

    /// This Mac's feed folders are in its own Caches and Application
    /// Support, never in the data directory, and in the test sandbox here.
    func testThisMacsFeedFoldersAreItsOwn() {
        XCTAssertTrue(MachineLocalPaths.feedCaches.path.hasPrefix(MachineLocalPaths.caches.path + "/"))
        XCTAssertTrue(MachineLocalPaths.feedDownloads.path.hasPrefix(MachineLocalPaths.root.path + "/"))
        XCTAssertTrue(MachineLocalPaths.feedCaches.path.hasPrefix(HostedTestSandbox.home.path))
        XCTAssertFalse(MachineLocalPaths.feedCaches.path.hasPrefix(TextMouthPaths.root.path + "/"))
        XCTAssertEqual(FeedPaths.recordsFolder(in: TextMouthPaths.root).lastPathComponent, "Feeds")
    }

    // MARK: - Fixtures

    /// Count each trip through the store's serial write queue, even for identical bytes.
    private static func countingStore(in folder: URL, writes: LockedValue<Int>) -> FeedStore {
        FeedStore(location: FeedStore.Location(
            currentFolder: { folder },
            folder: { _ in
                writes.value += 1
                return folder
            },
            boundary: .shared,
            isUnavailable: { false }
        ))
    }

    /// A record of a feed with `itemCount` items, newest first.
    static func record(itemCount: Int, folderID: UUID = UUID()) -> FeedRecord {
        let subscribed = Date(timeIntervalSince1970: 1_790_000_000)
        guard let address = URL(string: "https://feeds.example/show.xml") else {
            preconditionFailure("a constant address")
        }
        var feed = Feed(feedURL: address, folderID: folderID, subscribedDate: subscribed)
        feed.title = "The Tactile Atlas"
        let items = (0..<itemCount).map { number in
            FeedItem(
                id: "guid:ep-\(itemCount - number)",
                guid: "ep-\(itemCount - number)",
                title: "Episode \(itemCount - number)",
                published: subscribed.addingTimeInterval(TimeInterval(-86_400 * number)),
                firstSeen: subscribed,
                enclosure: URL(string: "https://cdn.example/\(itemCount - number).mp3")
                    .map { FeedEnclosure(url: $0, mimeType: "audio/mpeg", length: 1_000) }
            )
        }
        return FeedRecord(feed: feed, items: items)
    }

    /// A store's location in whichever data directory `boundary` holds now,
    /// as the app's follows a data-directory move.
    private static func location(movingWith boundary: StorageBoundary) -> FeedStore.Location {
        FeedStore.Location(
            currentFolder: { FeedPaths.recordsFolder(in: boundary.current.root) },
            folder: { FeedPaths.recordsFolder(in: $0.root) },
            boundary: boundary,
            isUnavailable: { false }
        )
    }

    /// A store whose last write of a feed's record failed, outstanding with
    /// its retry: the record as first written is on disk, and the change
    /// that failed, an episode played at `played`, is only in memory.
    private struct FailedWrite {
        /// The store, reporting to `center`.
        let store: FeedStore
        /// Where the failure is outstanding.
        let center: PersistenceFailureCenter
        /// The feed whose record failed.
        let feedID: UUID
        /// Its one episode.
        let itemID: FeedItem.ID
        /// The record's file, which the store last wrote.
        let file: URL
        /// When the episode was played, in the change that failed.
        let played: Date
    }

    /// A store at `location` with one feed's record written, then a change
    /// of it that failed, its file obstructed while it was written and put
    /// back as it was. With `sharingTheBoundary`, the failure center waits
    /// for the store's own boundary, as the app's center and store share one.
    private static func storeWithAFailedWrite(
        at location: FeedStore.Location,
        sharingTheBoundary: Bool = false
    ) async throws -> FailedWrite {
        let center = sharingTheBoundary ? PersistenceFailureCenter(boundary: location.boundary) : PersistenceFailureCenter()
        let store = FeedStore(location: location, failureCenter: center)
        let record = Self.record(itemCount: 1)
        let feedID = record.feed.id
        let itemID = try XCTUnwrap(record.items.first?.id)
        let file = FeedPaths.recordFile(of: feedID, in: location.currentFolder())
        store.add(record)
        await store.flush()
        let obstruction = try WriteObstruction.place(at: file)
        let played = Date(timeIntervalSince1970: 1_790_100_000)
        store.updateItem(itemID, of: feedID) { $0.playedDate = played }
        await store.flush()
        obstruction.clear()
        XCTAssertEqual(
            center.outstandingFailures().map(\.subject),
            [.feedRecord(feedID: feedID, title: "The Tactile Atlas")],
            "the obstructed write did not fail"
        )
        return FailedWrite(store: store, center: center, feedID: feedID, itemID: itemID, file: file, played: played)
    }

    /// When the one episode of the record in `file` was played, as the file
    /// holds it now; throws for a file that is not there or holds no episode.
    private static func playedDateOnDisk(_ file: URL) throws -> Date? {
        let record = try FeedRecordCoding.decoder().decode(FeedRecord.self, from: Data(contentsOf: file))
        return try XCTUnwrap(record.items.first, "the record on disk has no episode").playedDate
    }
}

// MARK: - Holding Work Without Hanging

/// Lets a hold on storage work go from another thread once `limit` has
/// passed without the test standing the watchdog down, so a test whose main
/// thread waits for the held work fails instead of hanging: only the main
/// actor would let it go otherwise.
private final class HoldWatchdog: Sendable {
    /// Signalled when the test stands the watchdog down.
    private let stoodDown = DispatchSemaphore(value: 0)
    /// Whether the watchdog let the hold go.
    private let letTheHoldGo = LockedValue(false)

    /// A watchdog that lets `hold` go after `limit`, unless stood down first.
    init(releasing hold: StorageWorkHold, after limit: DispatchTimeInterval) {
        let stoodDown = stoodDown
        let letTheHoldGo = letTheHoldGo
        DispatchQueue.global(qos: .userInitiated).async {
            guard stoodDown.wait(timeout: .now() + limit) == .timedOut else { return }
            // Noted before the hold goes, so the main thread it frees reads it.
            letTheHoldGo.value = true
            hold.release()
        }
    }

    /// Stands the watchdog down, and returns whether it had let the hold go.
    func standDown() -> Bool {
        stoodDown.signal()
        return letTheHoldGo.value
    }
}
