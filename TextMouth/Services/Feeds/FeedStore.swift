import Combine
import Foundation
import TextMouthBase
import TextMouthFeeds

// MARK: - Where Feed Files Live (FR03)

/// Where the feed engine keeps its files (FR03).
///
/// - The data directory's Feeds folder, beside library.json, holds one
///   record per subscription, `<feed ID>.json` (`FeedRecord`). It syncs with
///   a library in the cloud and moves with the data directory.
/// - This Mac's Caches folder holds a Feeds folder of what a refresh makes
///   again (`FeedFetchState`) and the resume data of downloads stopped
///   partway; Application Support holds finished downloads waiting to be
///   imported. None of these syncs.
enum FeedPaths {
    /// The name of the data directory's folder of feed records.
    static let recordsFolderName = "Feeds" // l10n: no (a folder name on disk)

    /// The folder of feed records in the data directory at `root`.
    static func recordsFolder(in root: URL) -> URL {
        root.appendingPathComponent(recordsFolderName, isDirectory: true)
    }

    /// The record file of the feed `feedID` in `folder`.
    static func recordFile(of feedID: UUID, in folder: URL) -> URL {
        folder.appendingPathComponent("\(feedID.uuidString).json", isDirectory: false)
    }

    /// The feed whose record a file named `name` holds: a name that is
    /// exactly a feed's ID, as TextMouth writes it, followed by ".json". A
    /// sync service's conflict copy ("<ID> 2.json") and a preserved
    /// unreadable copy name none, so neither is ever read in place of the
    /// record it copies.
    static func feedID(ofRecordNamed name: String) -> UUID? {
        guard name.hasSuffix(".json") else { return nil }
        let stem = String(name.dropLast(".json".count))
        guard let id = UUID(uuidString: stem), id.uuidString == stem else { return nil }
        return id
    }
}

extension MachineLocalPaths {
    /// This Mac's Feeds folder in Caches: each feed's fetch details
    /// (`FeedFetchStates`) and the resume data of downloads stopped partway
    /// (`FeedDownloadManager`). A refresh or a download makes all of it
    /// again, so it lives where macOS may empty it and Time Machine leaves
    /// it out.
    static var feedCaches: URL {
        caches.appendingPathComponent("Feeds", isDirectory: true)
    }

    /// The resume data of downloads stopped partway, in this Mac's Feeds
    /// folder in Caches, which the download manager and the iPhone's
    /// transport of episodes both read and write.
    static var feedResumeData: URL {
        feedCaches.appendingPathComponent("Resume Data", isDirectory: true)
    }

    /// Finished feed downloads waiting to be imported, kept on this Mac's
    /// own disk between the download and its import (`FeedDownloadManager`).
    /// Whatever an interrupted import leaves here is removed at the next
    /// launch.
    static var feedDownloads: URL {
        root.appendingPathComponent("Feed Downloads", isDirectory: true)
    }

    /// Episodes' files the iPhone's background session finished while no
    /// download waited for them (FR53, phase F3), kept on this device's own
    /// disk, beside the finished downloads, until the download manager takes
    /// each for its item (`FeedTransferArrivals`).
    static var feedArrivals: URL {
        root.appendingPathComponent("Feed Arrivals", isDirectory: true)
    }
}

// MARK: - Reading and Writing Records

/// Feed records use sorted keys and ISO 8601 dates. The same reader
/// accepts both indented and compact JSON.
enum FeedRecordCoding {
    /// Omit indentation for full records, whose receipt history can
    /// dwarf the listing. Other files retain their existing layout.
    static func encoder(compact: Bool = false) -> JSONEncoder {
        StoredJSON.encoder(compact ? [.sortedKeys] : [.prettyPrinted, .sortedKeys], isoDates: true)
    }

    /// Reads records.
    static func decoder() -> JSONDecoder {
        StoredJSON.decoder(isoDates: true)
    }
}

// MARK: - The Store

/// Every subscription's record, on the main actor (FR03).
///
/// The store is the live copy of the data directory's Feeds folder: it reads
/// every record once (`load()`), off the main thread, and writes a record
/// whenever its durable form changes (`update(_:_:)`), on a serial queue of
/// its own. A download asked for, under way, or waiting is published but
/// never written (`FeedRecord.durable`), and how far a download has got
/// never reaches the store (FR10, `FeedDownloadProgress`). Each write
/// replaces its file atomically, as
/// storage work (`StorageWork.savingFeeds`): a data-directory move waits for
/// a write under way and holds the next, which then goes to the new data
/// directory, so no record is written into the old one after the copy.
///
/// A record that can't be read or decoded is preserved beside itself and
/// left out; a record only in the cloud is asked of the sync service and
/// read again by `loadRecordsInCloud()`. A write that fails, or that waits
/// while the data directory is unavailable, is tried again with the feed's
/// next change and once the data directory is back. A write that fails is
/// reported to `PersistenceFailureCenter`, as every other save is, with a
/// retry, so the Library window's banner names the feed and quitting asks
/// first; the feed's next write that succeeds settles it, and removing the
/// feed's record (`remove(_:)`, as Delete Feed… does) withdraws it. A quit
/// waits for the writes and removals still on the queue (`quitWork()`).
@MainActor
final class FeedStore: ObservableObject {
    /// Where a store keeps its records.
    struct Location: Sendable {
        /// The Feeds folder of the data directory in use now, for reads.
        let currentFolder: @Sendable () -> URL
        /// The Feeds folder of a generation's data directory, for writes.
        let folder: @Sendable (StorageGeneration) -> URL
        /// The boundary every write runs through as storage work.
        let boundary: StorageBoundary
        /// Whether the data directory in use can't be written now (FR02).
        let isUnavailable: @Sendable () -> Bool

        /// The app's: the Feeds folder of the data directory in use.
        static var app: Location {
            Location(
                currentFolder: { FeedPaths.recordsFolder(in: TextMouthPaths.root) },
                folder: { FeedPaths.recordsFolder(in: $0.root) },
                boundary: .shared,
                isUnavailable: { TextMouthPaths.isDataDirectoryUnavailable }
            )
        }

        /// A folder of a test's own, outside any data directory.
        static func folder(_ folder: URL, boundary: StorageBoundary = .shared) -> Location {
            Location(
                currentFolder: { folder },
                folder: { _ in folder },
                boundary: boundary,
                isUnavailable: { false }
            )
        }
    }

    /// Every subscription's record, by feed ID.
    @Published private(set) var records: [UUID: FeedRecord] = [:]
    /// The last merge's places for episodes not here yet. They remain in the
    /// registers, never in a second file, and arrive before a synced feed refreshes.
    @Published var waitingEpisodes: [SyncEpisode: SyncEpisodeState] = [:]

    /// A short listing can drop a newly unplayed item before the recorder
    /// sees it. Only a row still here can tell sync the date was cleared.
    private(set) var unplayedForSync: [UUID: Set<FeedItem.ID>] = [:]

    /// Release a row when its cleared date reached the recorder, or when
    /// sync stops. An older recording can finish after Mark Unplayed. A
    /// deletion needs one recording, which took the feed as here or as gone.
    func releaseUnplayed(in snapshot: [UUID: FeedRecord]?) {
        deletedForSync = []
        guard let snapshot else {
            unplayedForSync.removeAll()
            return
        }
        for (id, pending) in unplayedForSync {
            guard let recorded = snapshot[id] else { continue }
            let remaining = pending.filter { itemID in
                guard let earlier = recorded.item(itemID) else { return true }
                return earlier.playedDate != nil && records[id]?.item(itemID)?.playedDate == nil
            }
            unplayedForSync[id] = remaining.isEmpty ? nil : remaining
        }
    }

    /// Most feeds have nothing waiting. Avoid hashing an entire listing in that case.
    func waitingState(of itemID: FeedItem.ID, in feedID: UUID) -> SyncEpisodeState? {
        guard !waitingEpisodes.isEmpty else { return nil }
        return waitingEpisodes[SyncEpisode(feedID: feedID, itemID: itemID)]
    }
    /// Built on first use after a bulk read. Item and title changes do
    /// not invalidate the address and folder of every other subscription.
    private var lookup: SubscriptionLookup?
    /// Whether the records have been read from disk.
    @Published private(set) var hasLoaded = false

    /// Where the records are kept.
    let location: Location
    /// The record files found only in the cloud, by feed ID, which
    /// `loadRecordsInCloud()` reads once they are on this Mac.
    private(set) var recordsInCloud: Set<UUID> = []
    /// Whether the folder, or a record in it, could not be read this time.
    /// The sync must not take such a feed for missing, and write a new record
    /// over its own. One that reads and can't be decoded is another case: it
    /// never will, a copy of it is kept, and the sync brings the feed back.
    private var incompleteRead = false

    /// Whether every record there is was read. A missing Feeds folder on
    /// first use is a complete empty set.
    var readIsComplete: Bool { !incompleteRead && recordsInCloud.isEmpty }
    /// Whether the records are read, and all of them, as a sync needs them.
    var canSyncRecords: Bool { hasLoaded && readIsComplete }
    /// The feeds whose latest change is not on disk yet: their write failed
    /// or waited while the data directory was unavailable.
    private(set) var unsavedFeedIDs: Set<UUID> = []
    /// Retire a feed from downloads at once, but keep projecting the
    /// subscription until its record file has actually gone (B128).
    private var removing: [UUID: Feed] = [:]
    let removalSaved = PassthroughSubject<Void, Never>()
    /// The feeds whose deletion landed since a recording last took the subscriptions (`SyncUnsavedRecords`, B381).
    private(set) var deletedForSync: Set<UUID> = []

    /// Only a played or deleted mark needs a record. Download progress and refreshes do not.
    let episodeMarksChanged = PassthroughSubject<Void, Never>()

    /// A queued or failed deletion must never appear in a sync as an absence.
    var feedsForSync: [Feed]? {
        canSyncRecords ? feeds + Array(removing.values) : nil
    }

    /// A sync that began before Delete Feed must leave the record alone.
    func isRemoving(_ id: UUID) -> Bool { removing[id] != nil }

    /// The same problem the persistence banner and Retry describe.
    func removalProblem(_ id: UUID) -> String? {
        guard isRemoving(id) else { return nil }
        return failureCenter.unsavedFailures().first { $0.key == .feed(id) }?.sentence
            ?? FeedRecordQuitWording.stillSaving
    }

    /// The feeds whose retry waited for an operation holding the storage
    /// work (`retryWrite(of:failureID:)`) and whose write has not ended yet.
    /// Once the last has ended, VoiceOver hears how the retry went.
    private var retriesWaiting: Set<UUID> = []
    /// Writes and removes record files in the order asked.
    private let writeQueue = DispatchQueue(label: "com.textmouth.feed-records", qos: .utility)
    /// The writes that wait for a change to settle (`update(_:onceSettled:_:)`),
    /// by feed ID.
    private var settlingWrites: [UUID: Task<Void, Never>] = [:]
    /// How long such a write waits after the last change: as long as a write
    /// of the library's index does.
    private static let settlingDelay: Duration = .milliseconds(500)
    /// The feeds with a write or a removal of their record on the write
    /// queue that has not reported back yet, each with how many and the
    /// feed's title: what a quit waits for (`quitWork()`).
    private var changesUnderWay: [UUID: ChangeUnderWay] = [:]
    /// Where failed writes are reported.
    private let failureCenter: PersistenceFailureCenter
    /// Hears when the data directory is available again.
    private var availabilitySubscription: AnyCancellable?

    /// A store keeping its records at `location`, read by `load()`, and
    /// reporting failed writes to `failureCenter`.
    init(location: Location = .app, failureCenter: PersistenceFailureCenter = .shared) {
        self.location = location
        self.failureCenter = failureCenter
        availabilitySubscription = NotificationCenter.default
            .publisher(for: .dataDirectoryDidBecomeAvailable)
            .sink { [weak self] _ in self?.saveUnsavedRecords() }
    }

    // MARK: Reading

    /// The two questions asked for every OPML entry. Keep IDs, so a
    /// subscription's current title and status always come from its record.
    struct SubscriptionLookup {
        private var byAddress: [String: Set<UUID>] = [:]
        private var byFolder: [UUID: Set<UUID>] = [:]

        /// Index a snapshot once, including feeds kept after Unsubscribe.
        init(_ feeds: some Sequence<Feed>) {
            for feed in feeds { replace(nil, with: feed) }
        }

        /// A redirect or a move frees the old key only for this feed.
        mutating func replace(_ old: Feed?, with new: Feed?) {
            guard old?.feedURL != new?.feedURL || old?.folderID != new?.folderID else { return }
            if let old {
                let address = FeedAddress.comparisonKey(old.feedURL)
                byAddress[address]?.remove(old.id)
                if byAddress[address]?.isEmpty == true { byAddress[address] = nil }
                byFolder[old.folderID]?.remove(old.id)
                if byFolder[old.folderID]?.isEmpty == true { byFolder[old.folderID] = nil }
            }
            if let new {
                byAddress[FeedAddress.comparisonKey(new.feedURL), default: []].insert(new.id)
                byFolder[new.folderID, default: []].insert(new.id)
            }
        }

        /// IDs sharing an address under the same rule as sync.
        func ids(at url: URL) -> Set<UUID> {
            byAddress[FeedAddress.comparisonKey(url)] ?? []
        }

        /// Every feed reserving this folder, even when no longer checked.
        func ids(in folderID: UUID) -> Set<UUID> {
            byFolder[folderID] ?? []
        }
    }

    /// Build only when a subscriber or a library row needs the lookup.
    private var subscriptions: SubscriptionLookup {
        if let lookup { return lookup }
        let built = SubscriptionLookup(records.values.lazy.map(\.feed))
        lookup = built
        return built
    }

    /// Retain the original title order for a shared folder or duplicate
    /// address. The usual single match needs no list or sort.
    private func firstFeed(among ids: Set<UUID>) -> Feed? {
        guard let first = ids.first else { return nil }
        if ids.count == 1 { return records[first]?.feed }
        return feeds.first { ids.contains($0.id) }
    }

    /// Find a subscribed or kept feed without sorting the library.
    func feed(at url: URL) -> Feed? {
        firstFeed(among: subscriptions.ids(at: url))
    }

    #if DEBUG
    /// Count title sorts so a test can catch a lookup sorting every subscription.
    private(set) var titleSortCount = 0
    #endif

    /// Every subscription, by title.
    var feeds: [Feed] {
        #if DEBUG
        titleSortCount += 1
        #endif
        return records.values.map(\.feed).sortedStably {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    /// The record of the feed `feedID`, subscribed or not (FR11, branch D),
    /// if the library has the feed.
    func record(of feedID: UUID) -> FeedRecord? {
        records[feedID]
    }

    /// The feed whose downloads go to the folder `folderID`, if any.
    func feed(inFolder folderID: UUID) -> Feed? {
        firstFeed(among: subscriptions.ids(in: folderID))
    }

    /// The feed and item a book was downloaded from, found by the book's ID.
    func item(downloadedAs bookID: UUID) -> (feed: Feed, item: FeedItem)? {
        for record in records.values {
            if let item = record.item(downloadedAs: bookID) {
                return (record.feed, item)
            }
        }
        return nil
    }

    /// The feed and item linked to a book, found by the book's ID: the
    /// item downloaded as it, or moved into the library as it by Move to
    /// Library… (FR11, branch D, `FeedRecord.item(linkedTo:)`).
    func item(linkedTo bookID: UUID) -> (feed: Feed, item: FeedItem)? {
        for record in records.values {
            if let item = record.item(linkedTo: bookID) {
                return (record.feed, item)
            }
        }
        return nil
    }

    /// Reads every record in the Feeds folder off the main thread and makes
    /// them the store's. A record added meanwhile, by a subscription made
    /// before the folder was read, is kept, and so is one read for a change
    /// (`readNow(_:)`). Records found only in the cloud are asked of the sync
    /// service.
    func load() async {
        let folder = location.currentFolder()
        let read = await OffMainWork.run(on: .global(qos: .utility)) {
            Self.readRecords(in: folder)
        }
        // A read that overlaps an unfinished removal must not recreate its record.
        merge(read)
        recordsInCloud = read.inCloud
        incompleteRead = read.incomplete
        hasLoaded = true
        requestDownloads(of: read.inCloud, in: folder)
    }

    /// Reads again the records `load()` found only in the cloud, adding
    /// each that is on this Mac now. A feed subscribed or changed meanwhile
    /// keeps its record as the store holds it.
    func loadRecordsInCloud() async {
        // Only once `load()` has listed what is in the cloud.
        guard hasLoaded, !recordsInCloud.isEmpty else { return }
        let folder = location.currentFolder()
        let waiting = recordsInCloud
        let read = await OffMainWork.run(on: .global(qos: .utility)) {
            Self.readRecords(in: folder, only: waiting)
        }
        // A read that overlaps an unfinished removal must not recreate its record.
        merge(read)
        incompleteRead = incompleteRead || read.incomplete
        recordsInCloud = read.inCloud
        requestDownloads(of: read.inCloud, in: folder)
    }

    /// Reads the record of the feed `feedID` at once, where no read has
    /// brought it yet, for a change the listener makes to that feed: a speed
    /// key in an episode as TextMouth opens (FU82). The change is then in the
    /// record when it is made, and a read of every record under way keeps it
    /// (`load()`). A record only in the cloud stays there.
    func readNow(_ feedID: UUID) {
        guard records[feedID] == nil, !isRemoving(feedID), !hasLoaded || recordsInCloud.contains(feedID) else { return }
        let read = Self.readRecords(in: location.currentFolder(), only: [feedID])
        if let record = read.records[feedID] { setRecord(record, for: feedID) }
    }

    /// What reading the Feeds folder found: the records read, and the feeds
    /// whose records are only in the cloud.
    struct ReadResult: Sendable {
        var records: [UUID: FeedRecord] = [:]
        var inCloud: Set<UUID> = []
        var incomplete = false
    }

    /// Reads the record files in `folder`, or only those of the feeds in
    /// `only`, with dataless files left in the cloud. A file that can't be
    /// read or decoded is preserved beside itself and left out, with one
    /// FEED_RECORD_UNREADABLE line.
    nonisolated static func readRecords(in folder: URL, only: Set<UUID>? = nil) -> ReadResult {
        var result = ReadResult()
        let names: [String]
        do {
            names = try DatalessFiles.withoutDownloading {
                try FileManager.default.contentsOfDirectory(atPath: folder.path)
            }
        } catch {
            // An absent directory is normal before the first subscription.
            result.incomplete = (error as? CocoaError)?.code != .fileReadNoSuchFile || only != nil
            return result
        }
        let decoder = FeedRecordCoding.decoder()
        if let only {
            // A waiting file can disappear before the directory is read again.
            let present = Set(names.compactMap { FeedPaths.feedID(ofRecordNamed: $0) })
            if !only.isSubset(of: present) { result.incomplete = true }
        }
        for name in names.sortedStably() {
            guard let feedID = FeedPaths.feedID(ofRecordNamed: name), only?.contains(feedID) ?? true else { continue }
            let file = FeedPaths.recordFile(of: feedID, in: folder)
            let unusable: (bytes: Data?, reason: String)
            switch SavedFile.read(file, using: SavedFile.readWithoutDownloading) {
            case .missing:
                // The file disappeared between enumeration and opening.
                result.incomplete = true
                continue
            case .inCloud:
                result.inCloud.insert(feedID)
                DiagnosticLog.event(.feeds, "FEED_RECORD_IN_CLOUD: \(name) is only in the cloud; reading it once it is here")
                continue
            case .contents(let data):
                do {
                    var record = try decoder.decode(FeedRecord.self, from: data)
                    // The file's name decides which feed it holds, so a
                    // record copied under another name is a feed of its own.
                    record.feed.id = feedID
                    result.records[feedID] = record
                    continue
                } catch {
                    unusable = (data, error.localizedDescription)
                }
            case .unreadable(let reason):
                unusable = (nil, reason)
                result.incomplete = true
            }
            SavedFile.preserveUnusable(
                file,
                bytes: unusable.bytes,
                because: unusable.reason,
                logging: "FEED_RECORD_UNREADABLE",
                in: .feeds,
                standIn: "the feed is left out until its record can be read" // l10n: no (debug log text, which stays English)
            )
        }
        return result
    }

    /// Asks the sync service for the record files of `feedIDs`, which a read
    /// found only in the cloud.
    private func requestDownloads(of feedIDs: Set<UUID>, in folder: URL) {
        for feedID in feedIDs {
            SavedFile.requestDownload(of: FeedPaths.recordFile(of: feedID, in: folder))
        }
    }

    // MARK: Changing

    /// A read cannot reinstate a removal or overwrite a newer local edit.
    private func merge(_ read: ReadResult) {
        records = read.records.keepingEntries { !isRemoving($0.key) }.merging(records) { _, kept in kept }
        lookup = nil
    }

    /// Publish one change and keep the two lookups in step with it.
    private func setRecord(_ record: FeedRecord?, for id: UUID) {
        let old = records[id]?.feed
        records[id] = record
        lookup?.replace(old, with: record?.feed)
    }

    /// Adds a new subscription's record and writes it.
    func add(_ record: FeedRecord) {
        // A new local subscription supersedes an old retry for the same ID.
        if removing.removeValue(forKey: record.feed.id) != nil { failureCenter.withdraw(.feed(record.feed.id)) }
        setRecord(record, for: record.feed.id)
        write(record.feed.id)
    }

    /// Removes the feed `feedID` and deletes its record file, and a failed
    /// write of its record no longer needs saving, as Delete Feed… does
    /// (FR14, `FeedCenter.deleteFeed(_:)`) once the feed's downloads and
    /// folder are gone. Any downloads still in the feed's folder would be
    /// returned to the library as books by a later launch, as for any feed
    /// whose record is gone
    /// (`LibraryViewModel.returnDownloadsOfFeedsWithoutRecords`), which is
    /// why Delete Feed… removes the record last. A retry of its record still
    /// waiting for the storage work is dropped, silently: nothing is left to
    /// save, and it no longer holds back what VoiceOver hears of the others.
    func remove(_ feedID: UUID) {
        guard let feed = records[feedID]?.feed else { return }
        unplayedForSync[feedID] = nil
        removing[feedID] = feed
        unsavedFeedIDs.insert(feedID)
        retriesWaiting.remove(feedID)
        failureCenter.withdraw(.feed(feedID))
        setRecord(nil, for: feedID)
        write(feedID)
    }

    /// Changes the record of the feed `feedID` with `change`, and writes it
    /// when its durable form changed. Does nothing for a feed whose record
    /// is gone, such as one deleted while a refresh of it ran (FR14).
    /// - Parameter onceSettled: Whether the write waits until no such change
    ///   has come for a moment. A speed key or a slider makes many in a row,
    ///   and a record, which holds every item's text, can be megabytes.
    func update(_ feedID: UUID, onceSettled: Bool = false, _ change: (inout FeedRecord) -> Void) {
        guard var record = records[feedID] else { return }
        let before = record
        change(&record)
        guard record != before else { return }
        setRecord(record, for: feedID)
        guard record.durable != before.durable else { return }
        guard onceSettled else { return write(feedID) }
        settlingWrites[feedID]?.cancel()
        settlingWrites[feedID] = Task { [weak self] in
            try? await Task.sleep(for: Self.settlingDelay)
            if !Task.isCancelled { self?.write(feedID) }
        }
    }

    /// Begins every write that waits for a change to settle: for a flush, a
    /// quit, and the iPhone app leaving the screen.
    func writeWhatSettles() {
        for feedID in settlingWrites.keys { write(feedID) }
    }

    /// Publish only a changed item. Its feed's address and folder stay the same,
    /// so neither the subscription lookup nor the other items need comparing.
    func updateItem(_ itemID: FeedItem.ID, of feedID: UUID, _ change: (inout FeedItem) -> Void) {
        guard let (index, before) = itemForChange(itemID, of: feedID) else { return }
        var item = before
        change(&item)
        publishItem(item, replacing: before, at: index, id: itemID, of: feedID)
    }

    /// Look up the item and position together, without retaining the whole
    /// record across the edit. Share the lookup across all change closures.
    @inline(never)
    private func itemForChange(_ itemID: FeedItem.ID, of feedID: UUID) -> (Int, FeedItem)? {
        guard let record = records[feedID], let index = record.index(of: itemID) else { return nil }
        return (index, record.items[index])
    }

    /// Every item edit uses the same checks before publication and writing.
    @inline(never)
    private func publishItem(
        _ item: FeedItem, replacing before: FeedItem, at index: Int, id itemID: FeedItem.ID, of feedID: UUID
    ) {
        // The closure can call back into the store. Never replace a different row.
        guard item != before, records[feedID]?.items.indices.contains(index) == true,
              records[feedID]?.items[index].id == itemID else { return }
        records[feedID]?.items[index] = item
        if item.durable != before.durable { write(feedID) }
        // Keep Mark Unplayed through a refresh, then through any later
        // return of the item before a fresh merge replaces the waiting date.
        if before.playedDate != nil, item.playedDate == nil {
            if SyncActivity.isOn { unplayedForSync[feedID, default: []].insert(itemID) }
            if !waitingEpisodes.isEmpty {
                let episode = SyncEpisode(feedID: feedID, itemID: itemID)
                if case .setPlayedDate = waitingEpisodes[episode]?.mark { waitingEpisodes[episode]?.mark = .setPlayedDate(nil) }
            }
        }
        if item.playedDate != before.playedDate || item.deletedDate != before.deletedDate { episodeMarksChanged.send() }
    }

    // MARK: Writing

    /// A write of a record that failed: why, and the file it was for.
    private struct WriteFailure: Sendable {
        let error: any Error
        let path: String
    }

    /// Both the first attempt and every retry use the same operation.
    /// Only a pending Delete Feed has no record. Unsubscribe writes one.
    private final class Change: Sendable {
        let feedID: UUID
        let title: String
        let record: FeedRecord?

        /// Both queues can share the same immutable snapshot. A write
        /// already holds its feed in the record, and a deletion needs
        /// only the ID for the file and the title for a failure.
        init(feed: Feed, record: FeedRecord?) {
            feedID = feed.id
            title = feed.title
            self.record = record
        }

        /// Never recursively delete a directory mistaken for a record file.
        func perform(in folder: URL) -> WriteFailure? {
            if let record { return FeedStore.writeRecord(record, in: folder) }
            let file = FeedPaths.recordFile(of: feedID, in: folder)
            guard unlink(file.path) != 0, errno != ENOENT else { return nil }
            let error = POSIXError(errno: errno)
            DiagnosticLog.event(.feeds, "FEED_RECORD_SAVE_FAILED: could not delete \(file.lastPathComponent): \(error.localizedDescription)")
            return WriteFailure(error: error, path: file.path)
        }
    }

    /// Never infer a deletion merely from a missing record.
    private func change(for id: UUID) -> Change? {
        if let feed = removing[id] { return Change(feed: feed, record: nil) }
        guard let record = records[id]?.durable else { return nil }
        return Change(feed: record.feed, record: record)
    }

    /// Writes the record of the feed `feedID` as it is now, on the write
    /// queue, as storage work. The record is encoded there, so a large one
    /// never holds the main thread. It stands for a write that still waits
    /// for a change to settle.
    private func write(_ feedID: UUID) {
        settlingWrites.removeValue(forKey: feedID)?.cancel()
        guard let change = change(for: feedID) else { return }
        guard !location.isUnavailable() else {
            // A callback already on its way can only describe the
            // record before this edit. Keep the edit for Retry (B423).
            changesUnderWay[feedID]?.superseded = true
            unsavedFeedIDs.insert(feedID)
            return
        }
        let location = location
        noteChangeQueued(of: feedID, title: change.title)
        // The store is kept until the write ends, which reports back to it
        // on the main queue.
        writeQueue.async {
            let failure = location.boundary.perform(.savingFeeds) { generation -> WriteFailure? in
                change.perform(in: location.folder(generation))
            }
            DispatchQueue.main.async {
                if self.noteChangeEnded(of: feedID) {
                    self.noteWrite(change, failure: failure)
                }
            }
        }
    }

    /// Records how a write of the feed `feedID`, titled `title`, ended
    /// (`recordOutcome(of:title:failure:)`), and, when a retry of the feed
    /// waited for the storage work, that its wait is over
    /// (`noteEndOfWaitingRetry(of:)`).
    private func noteWrite(_ change: Change, failure: WriteFailure?) {
        let feedID = change.feedID
        let title = change.title
        // A queued write may report after Delete Feed. Its success must
        // not settle the deletion, nor can its failure retry the old write.
        guard isRemoving(feedID) == (change.record == nil) else { return }
        if change.record == nil, failure == nil {
            removing[feedID] = nil
            deletedForSync.insert(feedID)
            removalSaved.send()
        }
        recordOutcome(of: feedID, title: title, failure: failure)
        noteEndOfWaitingRetry(of: feedID)
    }

    /// Once a write of the feed `feedID` has ended after its retry waited for
    /// the storage work, and no other feed's retry still waits, tells
    /// VoiceOver how the retry went, as a retry that writes at once is told:
    /// "Feed subscriptions saved.", or "Retry did not succeed." and the
    /// banner's row. The write of the latest change answers for the retry.
    private func noteEndOfWaitingRetry(of feedID: UUID) {
        guard retriesWaiting.remove(feedID) != nil, retriesWaiting.isEmpty else { return }
        failureCenter.announceOutcomeOfWaitingRetry(of: .feedRecords)
    }

    /// Records how a write of the feed `feedID`, titled `title`, ended.
    /// One that succeeded settles any failure reported for the feed. One
    /// that failed leaves the feed unsaved, for its next change or the data
    /// directory's return to write again, and is reported to the failure
    /// center with a retry, unless the feed's record was removed meanwhile,
    /// as Delete Feed… removes it.
    private func recordOutcome(of feedID: UUID, title: String, failure: WriteFailure?) {
        guard let failure else {
            unsavedFeedIDs.remove(feedID)
            failureCenter.recordSuccess(.feed(feedID))
            return
        }
        guard records[feedID] != nil || isRemoving(feedID) else { return }
        unsavedFeedIDs.insert(feedID)
        // The failure center keeps the retry while an operation holds the
        // storage work, and runs it once that ends (`retryWrite`).
        failureCenter.recordFailure(
            .feedRecord(feedID: feedID, title: title),
            path: failure.path,
            error: failure.error,
            waitsForStorageWork: true
        ) { [weak self] failureID in
            self?.retryWrite(of: feedID, failureID: failureID)
        }
    }

    /// Writes the record of the feed `feedID` again for a retry of the
    /// failed write `failureID`, and waits for it, as a retry must, so the
    /// failure center can say at once how it went. The record is written as
    /// it is now, after every write asked for before, so an older state
    /// never lands over a newer one. Nothing is written when a later write
    /// has settled that failure meanwhile, the feed is gone, or the data
    /// directory can't be written now, which keeps the feed unsaved for its
    /// return.
    ///
    /// While an operation holds the storage work (a data-directory move,
    /// Rebuild Directory, a folder edit, Move to Library, a switch of
    /// libraries), the failure center keeps the retry and runs it once the
    /// operation ends (`PersistenceFailure.waitsForStorageWork`), so this
    /// runs during a hold only for a store whose boundary is not the
    /// center's, as a test's may be: it is the guard for that case. Then the
    /// retry waits for it as every write does: the failure
    /// now says it waits, and when the changes are saved
    /// (`RetryWaitsForStorageWork`), and the record is written as
    /// `write(_:)` writes it, once the hold ends, in the data directory in
    /// use then, which settles the failure; VoiceOver then hears how it went
    /// (`noteEndOfWaitingRetry(of:)`). Waiting here instead held the main
    /// thread for good behind a write already waiting for the hold, which
    /// only the main actor releases; and writing here, on the main thread,
    /// ran unrecorded across the hold (`StorageBoundary.perform`), into a
    /// data directory a move was copying, and called the change saved. With
    /// no hold, none can begin until the write below ends: every hold is
    /// taken on the main actor, which waits for it. A retry that writes at
    /// once stands in for one of the feed still waiting, and the failure
    /// center tells how it went.
    private func retryWrite(of feedID: UUID, failureID: PersistenceFailure.ID) {
        guard let change = change(for: feedID), !location.isUnavailable() else { return }
        if let operation = location.boundary.heldFor {
            let file = FeedPaths.recordFile(of: feedID, in: location.currentFolder())
            // Recorded as an outcome only: the wait has just begun.
            recordOutcome(
                of: feedID,
                title: change.title,
                failure: WriteFailure(error: RetryWaitsForStorageWork(operation: operation, action: .save), path: file.path)
            )
            retriesWaiting.insert(feedID)
            write(feedID)
            return
        }
        retriesWaiting.remove(feedID)
        let location = location
        let failureCenter = failureCenter
        let attempt: (wrote: Bool, failure: WriteFailure?) = writeQueue.sync {
            guard failureCenter.isOutstanding(failureID) else { return (false, nil) }
            let failure = location.boundary.perform(.savingFeeds) { generation -> WriteFailure? in
                change.perform(in: location.folder(generation))
            }
            return (true, failure)
        }
        if attempt.wrote {
            // This synchronous retry followed every queued write, but
            // their main-queue callbacks may not have run yet.
            changesUnderWay[feedID]?.superseded = true
            noteWrite(change, failure: attempt.failure)
        }
    }

    /// Writes `record` into `folder`, which is made inside its data directory
    /// when missing, replacing the file atomically. Returns why it failed,
    /// having logged it, or nil once it is written.
    nonisolated private static func writeRecord(_ record: FeedRecord, in folder: URL) -> WriteFailure? {
        let file = FeedPaths.recordFile(of: record.feed.id, in: folder)
        do {
            let data = try FeedRecordCoding.encoder(compact: true).encode(record)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            } catch CocoaError.fileWriteFileExists {
                // Already there.
            }
            try SavedFile.write(data, to: file)
            return nil
        } catch {
            DiagnosticLog.event(
                .feeds,
                "FEED_RECORD_SAVE_FAILED: \(record.feed.title): could not write \(file.lastPathComponent): "
                    + error.localizedDescription
            )
            return WriteFailure(error: error, path: file.path)
        }
    }

    /// Writes every record whose latest change is not on disk yet, as when
    /// the data directory is available again.
    func saveUnsavedRecords() {
        for feedID in unsavedFeedIDs {
            write(feedID)
        }
    }

    /// Waits until every write and removal asked for so far has ended, and
    /// the store has heard how each write went.
    func flush() async {
        writeWhatSettles()
        let queue = writeQueue
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            // A write reports on the main queue before it ends, so the main
            // queue's next turn after the write queue drains follows every
            // report.
            queue.async {
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    // MARK: Quitting

    /// A feed's changes on the write queue: how many, and the feed's latest
    /// title, for a report of the changes a quit could not wait for.
    private struct ChangeUnderWay {
        var count: Int
        var title: String
        /// A later edit waited for storage, or a retry wrote it directly.
        /// Queuing a fresh snapshot starts with a clear flag.
        var superseded = false
    }

    /// Notes that a write or removal of the feed `feedID`'s record, titled
    /// `title` now, is on the write queue.
    private func noteChangeQueued(of feedID: UUID, title: String) {
        let count = changesUnderWay[feedID]?.count ?? 0
        changesUnderWay[feedID] = ChangeUnderWay(count: count + 1, title: title)
    }

    /// Drain every callback for Quit. The serial queue reports in order,
    /// so only its last callback can settle the latest outstanding change.
    private func noteChangeEnded(of feedID: UUID) -> Bool {
        guard var change = changesUnderWay[feedID] else { return false }
        change.count -= 1
        changesUnderWay[feedID] = change.count > 0 ? change : nil
        return change.count == 0 && !change.superseded
    }

    /// Whether a write or removal of a record is on the write queue, or a
    /// write waits for a change to settle.
    var hasChangesUnderWay: Bool {
        !changesUnderWay.isEmpty || !settlingWrites.isEmpty
    }

    /// The longest a quit waits for the record changes on the write queue:
    /// a write takes moments, unless an operation holding the storage work
    /// holds it, such as a folder edit or Rebuild Directory, which a quit
    /// waits for this long to end. Past this TextMouth quits anyway, once it
    /// has said what is still unsaved (`reportChangesStillUnderWay()`).
    static let longestQuitWait: Duration = .seconds(10)

    /// The record changes on the write queue as work a quit waits for
    /// (`QuitHold`, review3 item 5): while any is there, until none is, for
    /// at most `longestWait`. A quit used to drop them without a word, since
    /// a change still queued had not failed: a feed change made just before
    /// quitting, or one waiting behind a folder edit's or Rebuild
    /// Directory's hold. When the quit stops waiting, each change still
    /// there is reported unsaved, so the quit asked again asks about it
    /// first; one that lands later settles its report, as any write does.
    func quitWork(longestWait: Duration = FeedStore.longestQuitWait) -> QuitHold.Work {
        QuitHold.Work(
            isRunning: { self.hasChangesUnderWay },
            end: {
                // Changes made during the wait are waited for too.
                while self.hasChangesUnderWay {
                    await self.flush()
                }
            },
            longestWait: longestWait,
            kind: "feed records",
            finishing: { FeedRecordQuitWording.finishing },
            gaveUp: { self.reportChangesStillUnderWay() }
        )
    }

    /// Reports each feed whose change is still on the write queue as
    /// unsaved, when a quit has stopped waiting for it: with the operation
    /// holding the storage work as the reason, in the words of a retry kept
    /// for it (`RetryWaitsForStorageWork`), or else that TextMouth is still
    /// saving it. No retry is offered: the change is queued already, and
    /// lands by itself unless TextMouth quits first; its write then settles
    /// the report, and a removal withdraws it.
    private func reportChangesStillUnderWay() {
        let folder = location.currentFolder()
        let reason: any Error = location.boundary.heldFor.map { RetryWaitsForStorageWork(operation: $0, action: .save) }
            ?? FeedRecordStillBeingSaved()
        for (feedID, change) in changesUnderWay {
            failureCenter.recordFailure(
                .feedRecord(feedID: feedID, title: change.title),
                path: FeedPaths.recordFile(of: feedID, in: folder).path,
                error: reason
            )
        }
    }
}

/// Why a feed's change is not saved when a quit has stopped waiting for its
/// write with no operation holding the storage work: the write is still on
/// the write queue, behind a slow disk (`FeedStore.quitWork()`).
struct FeedRecordStillBeingSaved: LocalizedError, Equatable {
    var errorDescription: String? {
        FeedRecordQuitWording.stillSaving
    }
}

/// The words of a quit that waits for feed records to be written
/// (`FeedStore.quitWork()`).
enum FeedRecordQuitWording {
    /// What the quit is finishing, after "TextMouth is finishing up before
    /// it quits:" (`QuitHoldWording`).
    static var finishing: String {
        // Translators: Follows "TextMouth is finishing up before it quits:". Lowercase, no full stop.
        InterfaceText.line("feedRecordQuit.finishing", "saving the changes to your feed subscriptions")
    }

    /// Why a feed's change is still unsaved when the quit stopped waiting:
    /// the reason that ends "Changes to the feed “Planet Money” could not be
    /// saved:" in the quit's prompt and the banner.
    static var stillSaving: String {
        // Translators: Ends quit prompt/banner after "Changes to the feed … could not be saved:". "Them": the changes.
        InterfaceText.line("feedRecordQuit.stillSaving", "TextMouth is still saving them.")
    }
}
