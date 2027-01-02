import Foundation
import os
import TextMouthBase
import TextMouthFeeds

// SyncSeams.swift: the engine's seams, the library's side, and the app's one
// sync (FR43): the last two parts of section 9 of
// research/CLOUD-SYNC-BUILD-PLAN-2026-11-25.md. Owned by sync-store. At
// `sync/base` every body is inert: it does nothing or returns an empty or
// default value, and never traps.

// MARK: - The engine's seams

/// How the engine reaches the sync folder; the Mac's and the iPhone's differ.
protocol SyncFolderAccess: Sendable {
    func withFolder<T: Sendable>(_ body: @Sendable (URL) async throws -> T) async throws -> T
    /// Lists a folder without downloading anything.
    func list(_ folder: URL) throws -> [SyncFolderItem]
    /// Reads `file`: `.offline` at once, `.notDownloaded` when its download stalls for the limit, `.folderBusy` when its
    /// coordinated read does not begin within it (or, begun, has not ended a limit later).
    func read(_ file: URL, within limit: Duration) async throws -> Data
    /// Writes `data` staged and coordinated.
    func write(_ data: Data, to file: URL, replacing: Bool) throws
    /// Copies `local` in, as a clone where the volume allows. `replacing` puts it in the place of the file there in one
    /// step: only for one whose bytes aren't those of its name (`StoreBackup.sendDamagedFilesAgain`, B259).
    func copyIn(_ local: URL, to file: URL, replacing: Bool) throws
    /// Whether iCloud Drive has uploaded `file`.
    func uploadState(of file: URL) -> SyncUploadState
    /// Evicts the local copy; a refusal is a wait.
    func evictLocalCopy(of file: URL) throws
    /// Removes the hidden half-made files a crash left in `folder` (one level), older than `age` seconds.
    /// A default does nothing.
    func sweepPartialFiles(in folder: URL, olderThan age: TimeInterval)
    /// Copies `file` out of the sync folder to the local `destination`, waiting for it to download,
    /// within `limit`: `.offline` at once, `.notDownloaded` or `.folderBusy` at the limit, as `read`. Unlike `read`, a large
    /// blob never sits in memory whole. A default does it through `read` and `write`.
    func fetch(_ file: URL, to destination: URL, within limit: Duration) async throws
}

extension SyncFolderAccess {
    /// `copyIn` that never writes over a file: one that is there is `.exists` (R4).
    func copyIn(_ local: URL, to file: URL) throws { try copyIn(local, to: file, replacing: false) }

    /// `copyIn`, run on a thread of its own at the task's QoS and awaited (`SyncFolderIO.awaitDetached`), so a stuck
    /// iCloud Drive call holds neither the engine actor nor a cooperative thread for the 30 seconds it may take (R2).
    func copyInOffActor(_ local: URL, to file: URL) async throws {
        try await SyncFolderIO.awaitDetached { try self.copyIn(local, to: file) }
    }

    /// `write`, run the same way and awaited.
    func writeOffActor(_ data: Data, to file: URL, replacing: Bool) async throws {
        try await SyncFolderIO.awaitDetached { try self.write(data, to: file, replacing: replacing) }
    }

    /// An access that stages nothing has nothing to sweep.
    func sweepPartialFiles(in folder: URL, olderThan age: TimeInterval) {}

    /// Removes the half-made files a crash left in `folder` an hour ago or longer: a later one may still be in the making.
    func sweepPartialFiles(in folder: URL) { sweepPartialFiles(in: folder, olderThan: 3_600) }

    /// The default fetch: reads the file whole, then writes it. An access that can copy by streaming overrides this.
    func fetch(_ file: URL, to destination: URL, within limit: Duration) async throws {
        let data = try await read(file, within: limit)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SavedFile.write(data, to: destination)
    }
}

/// One entry of a folder listing.
struct SyncFolderItem: Equatable, Sendable {
    var name: String
    var size: Int64?
    var isOnThisDevice: Bool
}

/// Whether iCloud Drive has uploaded a file.
enum SyncUploadState: Equatable, Sendable { case uploaded, uploading, failed(SyncProblem), notReported }

/// Why sync cannot go on; each has its spoken form in `SyncWording`.
enum SyncProblem: Error, Equatable, Sendable {
    case offline, folderMissing, notASyncFolder, anotherStore, laterVersion, outOfSpace
    case notDownloaded(device: String), exists, damaged(file: String)
    /// Set Up Sync was given a folder outside iCloud Drive, or the library is itself kept in a cloud folder (R6).
    case notInICloudDrive, libraryNotLocal
    /// A coordinated read or write of a file in the folder did not begin within its limit: the system's file
    /// coordination, iCloud Drive, or another app held the file. Never a download not come (B54).
    case folderBusy
    /// TextMouth's own files of the sync, on this device, can't be read or made (B419).
    case cannotOpen
    /// This device's disk has no room for what the sync writes (B504): never iCloud Drive's room, which is `.outOfSpace`.
    case deviceFull

    /// What `error`, of a read or write on this device that names no problem itself, means: a full disk, or files that
    /// can't be opened.
    init(onThisDevice error: any Error) {
        self = ErrorLogDescription.isOutOfSpace(error) ? .deviceFull : .cannotOpen
    }
}

/// What started a sync.
enum SyncReason: String, Sendable { case launch, active, hourly, networkBack, afterChange, syncNow, background, quit, feedRefresh }

/// What the Sync section shows.
struct SyncStatus: Equatable, Sendable {
    var isOn = false, isSyncing = false, isOffline = false, pendingChanges = 0
    var lastSynced: Date?, lastHeard: [String: Date] = [:], problem: SyncProblem?
    var booksBackedUp: Int?, booksToBackUp: Int?
    /// How many book removals were held back, not sent, as a mass removal (index recovery, a wrong folder).
    var heldRemovals = 0
    /// How many feed removals were held back the same way (FR56).
    var heldFeedRemovals = 0
    /// How many books the setting "Books you open or keep" would take off this device but kept, because their copies in
    /// iCloud Drive are not confirmed yet (FR45); never a count of what was removed.
    var removalsWaiting = 0
    /// How many books "All books", or keeping them, would download but cannot, for want of room on this device (FR45).
    var booksShortOfRoom = 0
    /// How many books of this device keep their old files, for want of room for the ones another device made (FU109).
    var updatesShortOfRoom = 0
    /// What of the library doesn't sync, since this version can't read it (B134).
    var unreadable = SyncUnreadableParts()
    /// The titles of the books whose newest files the backup could not copy: refused for this launch, replaced here by a
    /// file that can't go up while the sync folder's own copy can't be read (B255), or waiting with a file that can't be
    /// told from a damaged one yet (FU94).
    var booksNotCopied: [String] = []
    /// The titles of the books that never went up, because their files hold nothing (B174, FU94).
    var booksEmptied: [String] = []
    /// The titles of the books whose new file, of the other kind, text or audio, has yet to go up. Their reading positions,
    /// bookmarks, and skipped headings wait for it (B250).
    var booksAwaitingUpload: [String] = []
}

/// Makes the folder access for a bookmark; the iPhone sets its own.
enum SyncFolderAccessFactory {
    @MainActor static var make: (_ bookmark: Data) -> any SyncFolderAccess = { PlainSyncFolderAccess(bookmark: $0) }
    /// Makes the bookmark of the folder a person chose; the iPhone sets its own (a folder picked in Files).
    @MainActor static var makeBookmark: (_ folder: URL) -> Data? = { DataDirectoryPreferences.makeBookmark(of: $0) }
    /// A fresh bookmark for `bookmark` when the system found it stale (the folder moved or was renamed, and the
    /// bookmark still found it), nil when it is current; the center keeps the fresh one in `SyncPreferences`.
    /// The iPhone sets its own, which opens the folder's scope to make it.
    ///
    /// Read when it is called, from any thread, so an override set after the center was built is used.
    static var renewedBookmark: @Sendable (_ bookmark: Data) -> Data? {
        get { renewal.withLock { $0 } }
        set { renewal.withLock { $0 = newValue } }
    }

    private static let renewal = OSAllocatedUnfairLock<@Sendable (Data) -> Data?>(initialState: { bookmark in
        guard let resolved = PlainSyncFolderAccess.resolve(bookmark), resolved.isStale else { return nil }
        return DataDirectoryPreferences.makeBookmark(of: resolved.url)
    })
}

// MARK: - The library's side, and the app's one sync

/// Whether sync is on, readable from any thread: the book storage answers for a placeholder only while it is
/// (R1: a library that never set sync up never has its packages' pointers read).
enum SyncActivity {
    private static let flag = OSAllocatedUnfairLock(initialState: false)
    /// Whether sync is on now.
    static var isOn: Bool { flag.withLock { $0 } }
    /// Set by `SyncCenter` when it turns sync on or off.
    static func set(_ on: Bool) { flag.withLock { $0 = on } }

    /// What decides whether a download waits for a cheaper network (FU27).
    private struct Network {
        /// The last path report; nil before the first.
        var path: NetworkPathReport?
        /// This device's Sync setting "Any connection" (`SyncDeviceSettings.usesAnyConnection`).
        var usesAnyConnection = false
        /// Whether the last sync that read was Sync Now: what it brings was asked for, until the next sync.
        var wasAsked = false
    }

    private static let network = OSAllocatedUnfairLock(initialState: Network())
    /// Whether the network path is expensive (cellular, a hotspot) or constrained (Low Data Mode): a fetch that
    /// stalls then adds section 7's hint about cellular data.
    static var pathIsCostly: Bool { network.withLock { $0.path.map { $0.isExpensive || $0.isConstrained } ?? false } }
    /// Whether the path's cost holds back the downloads a sync starts (`NetworkPathReport.costHoldsDownloads`):
    /// never after Sync Now, always in Low Data Mode otherwise, and on cellular data unless the setting is
    /// "Any connection". False before the first path report, as `pathIsCostly` is.
    static var costHoldsDownloads: Bool {
        network.withLock { state in
            state.path?.costHoldsDownloads(asked: state.wasAsked, anyConnection: state.usesAnyConnection) ?? false
        }
    }
    /// Whether a download nobody asked for may start now (`NetworkPathReport.allowsDownloads`): a reported,
    /// satisfied path whose cost holds back no unasked download under this device's setting. What Sync Now
    /// asked for does not count, so the sweep of unopened downloads, which nobody asks for, never proves a
    /// removal over cellular data because a Sync Now came before it. False before the first path report.
    static var allowsUnaskedDownloads: Bool {
        network.withLock { state in
            state.path?.allowsDownloads(asked: false, anyConnection: state.usesAnyConnection) ?? false
        }
    }
    /// Whether the network has reported its path yet.
    static var pathIsKnown: Bool { network.withLock { $0.path != nil } }
    /// Set by `SyncCenter` from each path report.
    static func setPath(_ report: NetworkPathReport?) { network.withLock { $0.path = report } }
    /// Set by `SyncCenter` when sync turns on and before each run, and by `SyncSpaceSettings` at each change.
    static func setUsesAnyConnection(_ any: Bool) { network.withLock { $0.usesAnyConnection = any } }
    /// Set by `SyncCenter` as each sync that reads ends: true for Sync Now, false for any other.
    static func setWasAsked(_ asked: Bool) { network.withLock { $0.wasAsked = asked } }
}

/// What the library offers the sync; `LibraryViewModel` conforms (sync-mac).
@MainActor protocol SyncLibraryHost: AnyObject {
    /// The live host uses its indexed lookup for each completed backup.
    func bookByID(_ id: UUID) -> Book?
    var library: Library { get }
    /// False while storage work is held, or the library is unavailable or recovering.
    var maySyncNow: Bool { get }
    /// Whether the library is being moved to another place. Its end installs the sync again (`SyncCenter.install`).
    var isLibraryMoving: Bool { get }
    /// Applies a merge, which was computed from `start`: the library as the center read it, recorded exactly as it
    /// was. The host applies field by field onto its library as it is now, keeping any field changed since `start`;
    /// returns the keys that landed. A key it left alone (a row it didn't touch, an open book's removal) is
    /// applied again at the next sync.
    func applySync(_ application: SyncApplication, from start: Library) async -> Set<SyncKey>
    /// Puts back those of the books `ids`, which a merge adds, that this device removed and still has the files of
    /// (the iPhone's Recently Deleted, FR103). Returns whether any is in the library now: the merge is then made
    /// again, from its row.
    func returnRemovedBooks(_ ids: Set<UUID>) async -> Bool
    /// Gives each book of `contents`, the synced books' files, whose whole package is gone from this device its
    /// placeholder again (B173): it then reads as not downloaded.
    /// - Parameters:
    ///   - storeID: The sync folder's store, which the placeholders name.
    ///   - staging: Where the placeholders are made.
    ///   - deletedInFinder: Whether only a deletion by hand can have taken the packages: the books then stay in the
    ///     cloud until they are opened or downloaded, as after Remove Download.
    func returnLostPackages(of contents: [UUID: SyncContent], storeID: UUID, staging: URL, deletedInFinder: Bool) async
    /// Called after each run with the books kept on all devices; `mayDownload` is true on a satisfied
    /// path that is neither expensive nor constrained (section 16).
    func syncDidApply(keptBookIDs: Set<UUID>, mayDownload: Bool)
    /// Called after a placeholder's files were fetched: `contentPath` is the name in the package that opens the
    /// book, as the store has it (`StoreManifest.rowNames`: the name it had where it was backed up), which the host
    /// sets as the row's `filePath` if that differs. Nil when the manifest names no content file.
    func syncDidFetch(bookID: UUID, contentPath: String?)
    /// The IDs of the voices this device has, or nil for all: a voice a device lacks isn't applied to a row.
    var availableVoiceIDs: Set<String>? { get }
    /// The subscriptions (FR56), or nil while the host has none to give (its feed store not loaded):
    /// then no feed key is recorded or applied, and nothing reads as a feed removed. The host's
    /// `applySync` carries out `SyncApplication.feeds`.
    var syncFeeds: [Feed]? { get }
    /// The episode marks in those same records, before the recorder yields.
    var syncFeedRecords: [UUID: FeedRecord] { get }
    /// What of the library and the feeds can't be saved now, as on a full disk: the next start won't find it.
    var syncUnsavedRecords: SyncUnsavedRecords { get }
    /// Release the items a short list kept for this recording. Nil ends sync.
    func syncDidRecordFeeds(_ records: [UUID: FeedRecord]?)
    /// Restore the registers' view before the first online sync and clear it at Stop Syncing.
    func setWaitingEpisodes(_ episodes: [SyncEpisode: SyncEpisodeState])
    /// The lists of rules (FR117), as they are at this moment: they are read with the library, with nothing
    /// awaited in between, so no record takes what a merge has just written for a change made here. The host's
    /// `applySync` carries out `SyncApplication.rules`.
    var syncRules: SyncRuleFiles { get }
    /// Where `book`'s package is on this device; the library's own place for it by default.
    func syncPackage(of book: Book) -> BookPackage
    /// Whether the book `id` is in use now (open in a reader, being edited, exported, transcribed, or
    /// fetched): the sync then neither uploads a change to its files nor takes another device's (B37).
    func isBookBusyForSync(_ id: UUID) -> Bool
    /// Called after a book this device holds was brought to another device's version (B37), with the
    /// content that won and what the update did, for the host to set what the row says of the file.
    func syncDidUpdateContent(bookID: UUID, content: SyncContent, outcome: StoreUpdateOutcome)
    /// Writes the library to the disk now, before the sync notes that its rows hold what another device wrote.
    /// - Returns: Whether the rows are on the disk.
    func syncSaveRows() async -> Bool
    /// Finds `places` in the recording that the book `id` is here (B250). A listener saved them in the book's text, before
    /// that file came, and they are a reading position, bookmarks, and skipped headings, as the sync has them.
    /// - Returns: Those it found, as places in the recording; none while the recording's own files are away.
    func syncPlacesInRecording(_ places: [SyncKey: JSONValue], of id: UUID) async -> [SyncKey: JSONValue]
    /// Fetches the book `id`, which this device has yet to fetch from its web address (FR69), as the
    /// listener's own work: Download Now, or the reader's download view. Throws why it could not.
    func loadWebBookForSync(_ id: UUID) async throws
    /// Brings a book this device holds to a shared value another device chose for it (FU25): a text
    /// encoding, a braille table, braille file characters, an HTML book's reading, or how a book's
    /// tables are read (`BookSharedValues.choices`). A book never read here takes the value for its first
    /// reading; one read here is read again with it, its places moving with the text, when it is free
    /// and its file is here.
    func syncApplySharedValue(_ update: SyncSharedValueUpdate) async -> SyncSharedValueOutcome
    /// Reconciles each text book's edit with the edit that travels in its package (FU26,
    /// `EditedTextTravel`), before the backup looks at the books: an edit made here is written to
    /// travel, and one made on another device is taken as the book's text, its places moving with it.
    func syncReconcileEditedTexts() async
}

extension SyncLibraryHost {
    /// A stand-in host need not maintain a list index.
    func bookByID(_ id: UUID) -> Book? { library.books.first { $0.id == id } }

    /// A host that can't move its library never does.
    var isLibraryMoving: Bool { false }

    /// A host that doesn't say has every voice.
    var availableVoiceIDs: Set<String>? { nil }

    /// A host that keeps no feeds leaves them alone.
    var syncFeeds: [Feed]? { nil }

    /// A host without episode records publishes no played or deleted dates.
    var syncFeedRecords: [UUID: FeedRecord] { [:] }

    /// A host that keeps its rows in memory has nothing to save.
    var syncUnsavedRecords: SyncUnsavedRecords { SyncUnsavedRecords() }

    /// A host without feed rows has none to release.
    func syncDidRecordFeeds(_ records: [UUID: FeedRecord]?) {}

    /// A host without feed rows has nothing to display.
    func setWaitingEpisodes(_ episodes: [SyncEpisode: SyncEpisodeState]) {}

    /// A host that keeps no rules has none to sync.
    var syncRules: SyncRuleFiles { SyncRuleFiles() }

    /// A host that keeps no removed books has none to put back.
    func returnRemovedBooks(_ ids: Set<UUID>) async -> Bool { false }

    /// A host that keeps no packages can't have lost one.
    func returnLostPackages(of contents: [UUID: SyncContent], storeID: UUID, staging: URL, deletedInFinder: Bool) async {}

    /// A host that keeps the row's file name as it made it has nothing to do.
    func syncDidFetch(bookID: UUID, contentPath: String?) {}

    /// A host that keeps its packages where the library does.
    func syncPackage(of book: Book) -> BookPackage { BookPackage(book) }

    /// A host that opens no book has none in use.
    func isBookBusyForSync(_ id: UUID) -> Bool { false }

    /// A host that keeps nothing of a book's file in its rows has nothing to do.
    func syncDidUpdateContent(bookID: UUID, content: SyncContent, outcome: StoreUpdateOutcome) {}

    /// A host that keeps its rows in memory has nothing to write.
    func syncSaveRows() async -> Bool { true }

    /// A host that reads no recording finds no place in one.
    func syncPlacesInRecording(_ places: [SyncKey: JSONValue], of id: UUID) async -> [SyncKey: JSONValue] { [:] }

    /// A host without books from web addresses has none to fetch.
    func loadWebBookForSync(_ id: UUID) async throws {}

    /// A host that reads no book has nothing to read again: the value counts as followed.
    func syncApplySharedValue(_ update: SyncSharedValueUpdate) async -> SyncSharedValueOutcome { .landed }

    /// A host that keeps no text of its books has no edit to reconcile.
    func syncReconcileEditedTexts() async {}
}

