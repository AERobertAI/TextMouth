import Foundation
import os
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

// MARK: - The App's One Sync (FR43)

/// What the center needs from the world, so a test supplies its own: where
/// preferences live, who this device is, how a bookmark becomes folder
/// access, where a folder lives, how the network is told, and how the
/// clock and the announcer work.
struct SyncCenterEnvironment {
    /// This device's preferences (`SyncPreferences`).
    var preferences: UserDefaults
    /// The device's name, platform, and the app's version; the install ID is added.
    var deviceName: String
    var platform: String
    var appVersion: String
    /// Whether this device is an iPhone: words say "this iPhone".
    var isPhone: Bool
    /// The folder access for a bookmark (`SyncFolderAccessFactory.make` by default).
    var makeAccess: @Sendable @MainActor (Data) -> any SyncFolderAccess
    /// Where a folder lives.
    var locate: @Sendable (URL) -> StorageLocation
    /// Makes a bookmark of the folder.
    var makeBookmark: @Sendable @MainActor (URL) -> Data?
    /// Whether the network is there, and how it reports.
    var reachability: NetworkReachability
    /// The time.
    var now: @Sendable () -> Date
    /// Waits this many seconds before the timers fire, so a test doesn't.
    var sleep: @Sendable (TimeInterval) async throws -> Void
    /// Says words aloud (`VoiceOverAnnouncer.announce`).
    var announce: @Sendable @MainActor (String) -> Void
    /// Free bytes on the device's disk, for the backup's budget.
    var freeSpace: @Sendable (URL) -> Int64
    /// The pause between looks when Join waits for store.json to arrive; a test answers at once.
    var pauseWhileJoining: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    /// A fresh bookmark for a stale one, or nil when it is current (`SyncFolderAccessFactory.renewedBookmark`).
    var renewedBookmark: @Sendable (Data) -> Data? = { _ in nil }

    /// A renewal that asks `SyncFolderAccessFactory` each time it is called, so an override the iPhone sets
    /// after the center was built is used.
    static let renewalThroughFactory: @Sendable (Data) -> Data? = { SyncFolderAccessFactory.renewedBookmark($0) }

    /// Where a folder lives, as sync judges it on this device (R6): from its path, and where the path doesn't tell, from the
    /// file system's word on it (`UbiquitousItemStatusProvider`: iCloud Drive's resource keys, and a Mac's volumes). The
    /// center's checks and the Sync section's refusals (`SyncSettingsModel`) both judge with it, on the Mac and the
    /// iPhone, so the two never differ.
    ///
    /// Never `CloudServices.itemStatus`: only the Mac's launch installs the real one there, and the placeholder an iPhone
    /// keeps calls every folder local, so the iPhone's Sync section refused every folder chosen in Files, iCloud Drive's
    /// own included, as not in iCloud Drive (B40).
    static let liveLocate: @Sendable (URL) -> StorageLocation = { UbiquitousItemStatusProvider().location(of: $0) }

    /// The name this device gives itself in the store: its host name without ".local", or "Mac" or "iPhone".
    @MainActor static func deviceName(isPhone: Bool) -> String {
        let name = LibrarySessionLease.systemComputerName()
        return name.isEmpty ? (isPhone ? "iPhone" : "Mac") : name // l10n: no (a device's name in the store, as the system gives it)
    }

    /// The app's own: the process's preferences, iCloud Drive's location, and the real clock and voice.
    @MainActor static func live() -> SyncCenterEnvironment {
        #if os(iOS)
        let platform = "ios"
        #else
        let platform = "macos"
        #endif
        // Told from the platform's name, so no constant is folded into a warning.
        let phone = platform == "ios"
        return SyncCenterEnvironment(
            preferences: TextMouthRuntime.current.preferences,
            deviceName: Self.deviceName(isPhone: phone),
            platform: platform,
            appVersion: BuildIdentity.current.version,
            isPhone: phone,
            makeAccess: { SyncFolderAccessFactory.make($0) },
            locate: liveLocate,
            makeBookmark: { SyncFolderAccessFactory.makeBookmark($0) },
            reachability: .system,
            now: { Date() },
            sleep: { try await Task.sleep(for: .seconds($0)) },
            announce: { VoiceOverAnnouncer.announce($0) },
            freeSpace: { url in
                let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                return values?.volumeAvailableCapacityForImportantUsage ?? 0
            },
            renewedBookmark: Self.renewalThroughFactory
        )
    }
}

/// The app's one sync: the interfaces and life cycles call it. It owns the
/// engine and the scheduler, runs one sync at a time (moments during a run
/// make one run after it), records changes through the recorder, applies
/// merges through the library's host, and says its state in `status`.
///
/// Rule R1: until a folder is set up or joined it does nothing at all, no
/// task and no file, and `status.isOn` is false.
@MainActor final class SyncCenter: ObservableObject {
    /// The app's center.
    static let shared = SyncCenter()

    /// What the Sync section shows.
    @Published private(set) var status = SyncStatus()
    /// The books kept on all devices, from the registers (section 16).
    @Published private(set) var keptBookIDs: Set<UUID> = []
    /// The rules of each list that stand in more than one version, since several devices changed the same one before
    /// they synced (FR117, `SyncRules.versions(of:in:)`). The lists' screens name them.
    @Published private(set) var ruleVersions: [SyncRuleList: [[String]]] = [:]
    /// The ID of the store this device syncs with, nil while sync is off: what a placeholder's
    /// pointer names (`StoreFetch.placeholderPointer`).
    private(set) var storeID: UUID?

    /// The world; the live one is made on first use, since it needs the process's runtime.
    private var suppliedEnvironment: SyncCenterEnvironment?
    private var environment: SyncCenterEnvironment {
        if let suppliedEnvironment { return suppliedEnvironment }
        let live = SyncCenterEnvironment.live()
        suppliedEnvironment = live
        return live
    }

    private weak var host: (any SyncLibraryHost)?
    private var dataDirectory: URL?
    /// The engine, opened off the main actor: `engineTask` makes it, `readyEngine()` waits for it.
    private var engine: SyncEngine?
    private var engineTask: Task<SyncEngine, any Error>?
    /// Makes `engineTask`, and why the last one could not open the engine, until the next try (B419).
    private var openEngine: (() -> Task<SyncEngine, any Error>)?
    private var openingFailure: (any Error)?
    private var access: (any SyncFolderAccess)?
    /// The bookmark of the sync folder in use, kept in `SyncPreferences`.
    private var bookmark: Data?
    private var local: SyncLocalFiles?
    /// The store's files here while `installTask` looks whether this library may use them; nil before and after.
    private var installing: SyncLocalFiles?
    private var scheduler = SyncScheduler()
    private var recorder: SyncRecorder?
    /// Whether the recorder has arranged another attempt, separately from the sync timer.
    var isRecordingScheduled: Bool { recorder?.isWaiting == true }
    /// Keep on All Devices changes no row. The next send waits for these commands in the order they came.
    private var keepTask: Task<Void, Never>?
    /// A change taken off the timer that has yet to reach the sync folder, even if a run has tried to send it.
    private var needsCopy = false
    /// The run going now, and the moments that came during it, folded into one.
    private var isRunning = false
    private var pendingReason: SyncReason?
    private var runTask: Task<Void, Never>?
    /// Only while a run has recorded its applied rows and is waiting for changed books' files can a send go
    /// ahead beside it. Sends wait for each other, and the run waits for them before it resumes the merge (FU21).
    private var downloading: SyncEngine?
    private var downloadSend: Task<Void, Never>?
    /// The launch's check of R6 and of this store's files, which happens off the main actor.
    private var installTask: Task<Void, Never>?
    /// How often the sync was installed, by which a join tells that it was meanwhile, and the joins that wait for a library
    /// move, which ends with that.
    private var installs = 0
    private var joinsWaitingForMove: [CheckedContinuation<Void, Never>] = []
    /// Callers of `waitUntilIdle` asleep until a run ends.
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var wakeTask: Task<Void, Never>?
    private var backupTask: Task<Void, Never>?
    /// Which backup task is current, so a stale one that ends late never clears a newer task.
    private var backupGeneration = 0
    /// True from launch until the first apply has finished, which settles the engine's launch hold: a book
    /// missing at launch (an offline launch, a change made while the launch sync reads) is never reported
    /// removed before then (R7). The apply runs even when nothing changed while it is true.
    private var firstApplyPending = true
    /// Whether the library was read from the disk again since the last record (`libraryWasReadAgain()`).
    private var wasReadAgain = false
    /// The device name of each applied key's winning writer, for the host to say.
    private var writers: [SyncKey: String] = [:]
    /// The names devices call themselves, by device ID, from what was read.
    private var deviceNames: [String: String] = [:]
    /// The removals in the status, and those a queued Sync Now was asked to send.
    private var heldKeys: Set<SyncKey> = []
    private var pendingConfirmation: Set<SyncKey> = []
    /// Whether the host left keys alone at the last apply (a row it didn't touch, an open book's removal), so the
    /// next sync applies again even when nothing new arrives.
    private var applyAgain = false
    /// Whether the host asked for the merge again (`applyAtNextSync()`) since the last one was made. It can ask while that one
    /// is still being applied, whose end says anew whether to apply again.
    private var hostWantsMerge = false
    /// Whether a record was asked for while a merge was applied, and so must run after it.
    private var recordWantedAfterApply = false
    private var observingNetwork = false
    private var lastPath: NetworkPathReport?
    /// The shared values the host left alone in this run of the app, by key (`applySharedValues`).
    private var sharedValuesLeft: [SyncKey: JSONValue] = [:]
    /// The shared values whose book could not be read again for now, by key: the value, how often it was tried, and when
    /// the next try is due (`applySharedValues`).
    private var sharedValuesFailed: [SyncKey: (value: JSONValue, tries: Int, due: Date)] = [:]
    /// The merge checks books with a new version. The backup checks those whose version an older app
    /// recorded without taking its files. The two checks cover different books (`StoreBackup.look`, FU109).
    private var waitingForRoom = (updates: 0, repairs: 0)
    /// Books whose copy is made and whose upload is awaited, with what they hold.
    private var awaitingUpload: [UUID: AwaitingBook] = [:]
    /// The bytes of them all, kept as they come and go: a first backup asks before each book (FU149).
    private var bytesAwaitingUpload: Int64 = 0
    /// Books refused by the backup (a symbolic link, an error), not tried again this launch.
    private var refusedBackups: Set<UUID> = []
    /// Books whose turn in the last backup came to nothing, though the library shows no reason: replaced here before all
    /// their files were (`StorePointer.replacementVersion`), while what else the sync folder has of them can't be read
    /// (B255), or here with a file that can't be compared with its good copy yet (FU94).
    private var waitingBooks: Set<UUID> = []
    /// When a backup next looks for damaged copies of the books' files (B259), nil once one has: the first
    /// after launch, each after Sync Now, and one after a look that couldn't end, `damageLooksFailed` of them in a row. Every
    /// look lists each book's folder, and waits for each doubtful copy.
    private var damageLookDue: Date? = .distantPast
    private var damageLooksFailed = 0
    /// Books the backup has scanned and not finished with: from the scan to the book's copy being recorded (or
    /// the book refused). A book here has no copy in the registers yet, so its files must stay (FR46).
    private var backupQueued: Set<UUID> = []
    /// Books an update is bringing to another device's version now (B37): a sync's apply and the backup's scan
    /// both ask for updates, and their runs can overlap, so a second update of one package waits for the next.
    private var booksUpdating: Set<UUID> = []

    /// A book copied into the store whose upload is awaited: what the backup made, and what is
    /// needed to finish it without the library.
    private struct AwaitingBook: Sendable {
        var result: StoreBackupResult
        var bytes: Int64
        var package: URL
        var content: SyncContent
        /// The manifest this copy was made to replace: the one the registers named when the backup looked
        /// (B37). Nil for the book's first copy, which the status counts.
        var replaces: String?
        /// Whether a first copy is recorded as old as it is (`BackupCandidate.tracked`).
        var joining: Bool
        /// The time of the scan survives any number of waits for the upload.
        var scanned: SyncStamp
    }

    /// A book chosen for the backup, with what is needed to back it up and finish it off the main actor.
    private struct BackupCandidate: Sendable {
        var bookID: UUID
        var package: URL
        /// The package's size in bytes, scanned once for the run.
        var bytes: Int64
        /// The manifest the registers name for the book already, or nil for a book never backed up.
        var recorded: String?
        /// Whether a book whose content the registers lack holds this store's pointer already: a version
        /// recorded before, as a library restored from a backup holds it, which is recorded as old as it is.
        var tracked: Bool
        /// Whether the recorded version is of the other kind, text or audio, than the row (B250).
        var changesKind: Bool
    }

    /// A center in `environment`; nil means the live one.
    init(environment: SyncCenterEnvironment? = nil) {
        suppliedEnvironment = environment
    }

    // MARK: Installing

    /// Hands the sync its library and data directory. A device that joined a folder before
    /// picks it up again here and syncs at launch; one that has not does nothing (R1).
    ///
    /// It may be called again, as after Move Library Here: R6 is checked again, and sync is on only where
    /// this data directory's `Sync/` holds this store's files, so a library opened later, which has none,
    /// never joins the store another library did. A join under way goes on for the library now in hand (B279).
    func install(host: any SyncLibraryHost, dataDirectory: URL) {
        guard host.library.belongsToSharedLibrary else { return }
        installs += 1
        for join in joinsWaitingForMove { join.resume() }
        joinsWaitingForMove = []
        // A second install starts over for the library now in hand; the preferences stay as they are.
        if status.isOn { deactivate() }
        self.host = host
        self.dataDirectory = dataDirectory
        let preferences = environment.preferences
        installTask?.cancel()
        installing = nil
        guard let bookmark = SyncPreferences.bookmark.read(from: preferences),
              let storeID = SyncPreferences.storeID.read(from: preferences) else { return }
        let files = SyncLocalFiles(dataDirectory: dataDirectory, storeID: storeID)
        installing = files
        // From here on a removal's question says that it counts on every device (`maySendRemovals`).
        let started = environment.now()
        // R6 and this store's files are looked at off the main actor (R2); sync is on once they are found.
        installTask = Task { [weak self] in
            guard let self else { return }
            var mayStart = await self.libraryIsLocal(dataDirectory)
            if mayStart { mayStart = await Task.detached { FileManager.default.fileExists(atPath: files.deviceURL.path) }.value }
            // Whoever cancelled this look has said what comes after it.
            guard !Task.isCancelled else { return }
            self.installing = nil
            guard mayStart, self.activate(bookmark: bookmark, storeID: storeID, started: started) else { return }
            self.moment(.launch)
        }
    }

    /// The question and the removal must agree even before launch has turned sync on (B314).
    /// Another library cannot write receipts for this one.
    func maySendRemovals(from source: any SyncLibraryHost) -> Bool {
        removalFiles(for: source) != nil
    }

    /// Installation already accepts receipts for the engine that is about to start.
    private func removalFiles(for source: any SyncLibraryHost) -> SyncLocalFiles? {
        host === source ? (local ?? installing) : nil
    }

    /// Only a local command writes a removal receipt. The sync applier uses
    /// the same package operations but already has the other device's mark.
    ///
    /// A launch's look at the store's files takes a moment, and a book removed before it ends gets its receipt too: the
    /// engine that opens after it sends the removal (B228).
    func removing<T>(_ book: UUID, from source: any SyncLibraryHost, perform: () throws -> T) throws -> T {
        guard let local = removalFiles(for: source) else { return try perform() }
        return try local.removing(book, at: environment.now(), perform: perform)
    }

    /// Stops what runs for this library, keeping the preferences: the library is changing, not sync.
    private func deactivate() {
        host?.setWaitingEpisodes([:])
        host?.syncDidRecordFeeds(nil)
        wakeTask?.cancel()
        backupTask?.cancel()
        engineTask?.cancel()
        wakeTask = nil
        backupTask = nil
        engineTask = nil
        openEngine = nil
        openingFailure = nil
        recorder?.cancel()
        recorder = nil
        keepTask = nil
        engine = nil
        access = nil
        local = nil
        storeID = nil
        bookmark = nil
        awaitingUpload = [:]
        bytesAwaitingUpload = 0
        // Deferred work belongs only to this engine. The next one starts
        // with its own launch apply, even when the host object is reused.
        pendingReason = nil
        downloading = nil
        downloadSend?.cancel()
        downloadSend = nil
        heldKeys = []
        pendingConfirmation = []
        applyAgain = false
        hostWantsMerge = false
        wasReadAgain = false
        recordWantedAfterApply = false
        writers = [:]
        deviceNames = [:]
        sharedValuesLeft = [:]
        sharedValuesFailed = [:]
        waitingForRoom = (0, 0)
        needsCopy = false
        scheduler.turnOff()
        SyncActivity.set(false)
        status = SyncStatus()
        keptBookIDs = []
        ruleVersions = [:]
    }

    /// Starts the engine (off the main actor) and the timers for the store `storeID` in the folder
    /// `bookmark` leads to. Removals count on every device since `started`.
    @discardableResult
    private func activate(bookmark: Data, storeID: UUID, started: Date) -> Bool {
        guard let dataDirectory else { return false }
        let environment = environment
        let installID = SyncPreferences.installIDCreatingIfNeeded(in: environment.preferences)
        let files = SyncLocalFiles(dataDirectory: dataDirectory, storeID: storeID)
        let identity = SyncDeviceIdentity(name: environment.deviceName, platform: environment.platform, appVersion: environment.appVersion, installID: installID)
        let now = environment.now
        // The engine reads the device's files, megabytes of JSON for a large library: not on the main actor (R2).
        let open = { [weak self] in
            Task {
                let engine = try await SyncEngine.open(local: files, identity: identity, now: now, started: started)
                let episodes = await engine.waitingEpisodes()
                try Task.checkCancellation()
                self?.host?.setWaitingEpisodes(episodes)
                return engine
            }
        }
        openEngine = open
        engineTask = open()
        engine = nil
        local = files
        access = environment.makeAccess(bookmark)
        self.bookmark = bookmark
        self.storeID = storeID
        scheduler.turnOn(at: environment.now())
        let recorder = SyncRecorder { [weak self] in await self?.recordNow() }
        recorder.isOn = true
        self.recorder = recorder
        status.isOn = true
        SyncActivity.set(true)
        status.lastSynced = nil
        firstApplyPending = true
        observeNetwork()
        rearm()
        return true
    }

    /// The engine, once it has opened; nil when it couldn't, or sync is off. One that couldn't, as on a full disk, is tried
    /// again each time it is asked for, and the status says so until then (B419).
    private func readyEngine() async -> SyncEngine? {
        if let engine { return engine }
        if openingFailure != nil {
            openingFailure = nil
            engineTask = openEngine?()
        }
        guard let task = engineTask else { return nil }
        let opened = await task.result
        // Sync may have stopped, or another folder been joined, while it opened.
        guard engineTask == task else { return nil }
        do {
            engine = try opened.get()
        } catch {
            DiagnosticLog.event(.storage, "SYNC_RUN: the sync's own files can't be opened (\(error.logSummary))") // l10n: no (debug log text)
            openingFailure = error
            status.problem = SyncProblem(onThisDevice: error)
        }
        return engine
    }

    // MARK: Setting up, joining, stopping

    /// The folder a Debug build's interface test names in `TEXTMOUTH_SYNC_FOLDER` as one it may sync into (a
    /// sandbox folder, which R6 would refuse), as `TEXTMOUTH_EXPORT_TO` is for export. A Release build never
    /// reads it: nothing here exists there.
    nonisolated static func seamFolder(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        #if DEBUG
        guard let path = environment["TEXTMOUTH_SYNC_FOLDER"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        #else
        return nil
        #endif
    }

    /// Whether `url` is, or is inside, the folder the test seam names.
    nonisolated static func isSeamFolder(_ url: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        guard let seam = seamFolder(environment: environment) else { return false }
        return Library.isPath(url.standardizedFileURL.path, inTreeAt: seam.path)
    }

    /// Refuses what R6 refuses: a library kept in a cloud location or on another volume.
    private func requireLocalLibrary() async throws {
        guard let dataDirectory, await libraryIsLocal(dataDirectory) else { throw SyncProblem.libraryNotLocal }
    }

    /// Whether `dataDirectory` is a place a library may sync from (R6), looked at off the main actor.
    private func libraryIsLocal(_ dataDirectory: URL) async -> Bool {
        // A Debug build's interface test that names a sync folder has chosen to sync in a sandbox: the library is its own.
        if Self.seamFolder() != nil { return true }
        // On the iPhone the app's own container is local: `location(of:)` knows (it never says another volume there).
        let locate = environment.locate
        return await Task.detached { locate(dataDirectory) == .local }.value
    }

    /// Refuses a folder that isn't in iCloud Drive.
    private func requireICloudDrive(_ folder: URL) async throws {
        // A folder in a trash (deleted in Finder or Files) is not a place to sync into.
        let locate = environment.locate
        let inDrive = await Task.detached { Self.isSeamFolder(folder) || locate(folder) == .cloud(.iCloudDrive) }.value
        guard !SyncFolderIO.isDeleted(folder), inDrive else { throw SyncProblem.notInICloudDrive }
    }

    /// Makes TextMouth Sync and its store.json in `parent`, then joins it.
    func setUp(in parent: URL) async throws {
        try await requireLocalLibrary()
        try await requireICloudDrive(parent)
        let creator = environment.deviceName
        let version = environment.appVersion
        let created = environment.now()
        // The folder is made off the main actor.
        let made = try await Task.detached { try SyncFolder.create(in: parent, creator: creator, version: version, now: created) }.value
        try await join(made.folder)
    }

    /// Uses the TextMouth Sync folder another device made, waiting 60 seconds for its store.json and never making one.
    func join(_ folder: URL) async throws {
        try await requireLocalLibrary()
        try await requireICloudDrive(folder)
        guard let bookmark = environment.makeBookmark(folder) else { throw SyncProblem.folderMissing }
        let newAccess = environment.makeAccess(bookmark)
        let pause = environment.pauseWhileJoining
        let store = try await newAccess.withFolder { root in
            try await SyncFolder(root: root, access: newAccess).waitForStore(sleep: pause)
        }
        // A library move copies the data directory and ends by installing the sync again, for the new place. What a join
        // wrote meanwhile for the old place is no use there, so it waits for the move, and one that began or ended while the
        // engine opened has it begin again (B279).
        while true {
            while host?.isLibraryMoving == true { await withCheckedContinuation { joinsWaitingForMove.append($0) } }
            let installed = installs
            try await requireLocalLibrary()
            guard installs == installed, host?.isLibraryMoving != true else { continue }
            stop()
            SyncPreferences.bookmark.write(bookmark, to: environment.preferences)
            SyncPreferences.storeID.write(store.storeID, to: environment.preferences)
            guard activate(bookmark: bookmark, storeID: store.storeID, started: environment.now()) else { throw SyncProblem.folderMissing }
            let isReady = await readyEngine() != nil
            guard installs == installed, host?.isLibraryMoving != true else { continue }
            if isReady { break }
            let problem = openingFailure.map { SyncProblem(onThisDevice: $0) } ?? .cannotOpen
            stop()
            throw problem
        }
        requestRun(.launch)
    }

    /// Forgets the folder; deletes nothing, on this device or in the cloud.
    func stop() {
        installTask?.cancel()
        installing = nil
        // A batch held back was never confirmed. Joining again is then the way to have its books back here.
        local?.forgetHeldRemovals()
        deactivate()
        SyncPreferences.bookmark.write(nil, to: environment.preferences)
        SyncPreferences.storeID.write(nil, to: environment.preferences)
    }

    // MARK: Moments

    /// Sync Now: announces "Syncing." and, when the run ends, its outcome. A run already going
    /// makes one more after it, and this says nothing new.
    func syncNow() {
        guard status.isOn else { return }
        environment.announce(SyncWording.announceSyncing)
        // Only the removals reported at the press, even if another record runs while the folder is being read.
        requestRun(.syncNow, confirming: heldKeys)
    }

    /// A moment to sync at (launch, activation, background, quit); the timed ones come from the scheduler.
    func moment(_ reason: SyncReason) {
        guard status.isOn else { return }
        requestRun(reason)
    }

    /// The longest a quit waits for its last changes to reach the sync folder, in seconds.
    private static let longestQuitWait: TimeInterval = 2

    /// What a quit of the Mac's TextMouth waits for: the last changes, such as the place just left, are recorded and copied
    /// into the sync folder, as when the iPhone's TextMouth leaves the screen (`PhoneSyncLifeCycle`). It is too short to
    /// speak of. A folder that is missing or slow holds the quit no longer, and what it didn't take goes at the next launch,
    /// since a change counts as sent only once its file is there (B299).
    func quitWork() -> QuitHold.Work {
        QuitHold.Work(
            isRunning: { [self] in status.isOn && (scheduler.hasUnsentChange || needsCopy) },
            end: { [self] in
                moment(.quit)
                await waitForSend()
            },
            longestWait: .seconds(Self.longestQuitWait),
            kind: "sync",
            finishing: { "" }
        )
    }

    /// Reserve time for the feed fetch itself. The feed waiter has its
    /// own five-second deadline because file coordination can overrun.
    nonisolated static func readLimits(for reason: SyncReason) -> SyncReadLimits {
        reason == .feedRefresh ? SyncReadLimits(perFile: .seconds(1), perMoment: .seconds(2)) : SyncReadLimits()
    }

    /// A suspended phone can wake for a scheduled check without an
    /// activation. Read the other devices' receipts silently. Launch has
    /// its own exchange, unless that exchange ran before the feeds loaded.
    func beforeFeedCheck(_ origin: FeedRefreshOrigin) async {
        guard origin.isDiscretionary else { return }
        await waitUntilIdle()
        guard status.isOn, !Task.isCancelled, origin == .scheduled || applyAgain else { return }
        moment(.feedRefresh)
        await waitUntilIdle()
    }

    /// Called from `LibraryViewModel.library`'s `didSet`: the recorder runs two seconds later,
    /// and a run three minutes after the first change not yet sent.
    func libraryDidChange() {
        guard status.isOn else { return }
        // A change made while a merge is applied can be the listener's. Recorded as soon as the merge is in, it is dated
        // close to when it was made, so it wins over no later change of another device.
        if recorder?.isApplying == true { recordWantedAfterApply = true }
        recorder?.noteChange()
        scheduler.noteChange(at: environment.now())
        rearm()
    }

    /// The library was read from the disk again while TextMouth runs, or made again from the books there: an index
    /// recovery ended (B98), or a data directory that was away came back. A sync begins now. What the library lacks
    /// was lost on the disk, not removed by the person, so it is held and put back as at launch (R7), and what other
    /// devices changed meanwhile is applied, also when it had been read before the library stopped syncing.
    func libraryWasReadAgain() {
        guard status.isOn else { return }
        wasReadAgain = true
        firstApplyPending = true
        requestRun(.active)
    }

    /// The name of the device that wrote the winning value of `key` in the last merge, for a sentence such as
    /// "Moved to the place saved on iPhone"; nil when it isn't known.
    func deviceName(forKey key: SyncKey) -> String? {
        writers[key]
    }

    /// Asks for the merge to be applied again at the next sync, even when nothing new arrives: for a host
    /// that deferred a key and now can apply it.
    func applyAtNextSync() {
        applyAgain = true
        hostWantsMerge = true
    }

    /// How many of the library's books have files only in the sync folder now (FR46), which Stop Syncing's question
    /// counts: each package whose pointer says a file is away, looked at off the main actor without downloading
    /// anything. Counted from the packages, never from the rows' recorded states, which a launch (an offline one above
    /// all) has not filled yet, and which keep books removed since. A book whose whole package is gone gets its pointer
    /// first (B173), unless a sync is going, which sees to it: the question doesn't wait for one. 0 while sync is off.
    func countBooksOnlyInTheSyncFolder() async -> Int {
        guard status.isOn, let host else { return 0 }
        if !isRunning, let engine = await readyEngine() { await returnLostPackages(with: engine, to: host) }
        let packages = host.library.libraryBooks.filter { !$0.tmbDirectoryName.isEmpty }.map(\.tmbDirectory)
        return await OffMainWork.run { StoreFetch.countMissingFiles(in: packages) }
    }

    /// Whether another device's version of the book `id` is known here and hasn't been taken yet, so that its audio edits may
    /// use a sound this device is about to delete (FR127). True as well while nobody can tell, as during a launch; false
    /// while sync is off.
    func awaitsVersion(of id: UUID) async -> Bool {
        guard local != nil || installing != nil else { return false }
        guard let engine = await readyEngine() else { return true }
        return await engine.contents()[id]?.manifest != engine.heldContents()[id]?.manifest
    }

    /// Says how many books this device's choice of books left undone at the last sweep (FR45): books kept on
    /// the device for want of a proven copy, and books not downloaded for want of room. Nothing changes when
    /// the counts do not.
    func noteSpace(removalsWaiting: Int? = nil, booksShortOfRoom: Int? = nil) {
        if let removalsWaiting, status.removalsWaiting != removalsWaiting { status.removalsWaiting = removalsWaiting }
        if let booksShortOfRoom, status.booksShortOfRoom != booksShortOfRoom { status.booksShortOfRoom = booksShortOfRoom }
    }

    /// Stamps Keep on All Devices on or off for `bookIDs`, as a person chose. The command has said so already: where the
    /// choice couldn't be saved, the listener hears that it wasn't, and the rows show what holds (B416).
    func setKeep(_ keep: Bool, for bookIDs: [UUID]) {
        guard status.isOn, !bookIDs.isEmpty else { return }
        // A quit can follow before the task starts. Make the send due at the command itself (B299).
        scheduler.noteChange(at: environment.now())
        rearm()
        // The same store of the same library, though its engine may have been opened again meanwhile.
        let previous = keepTask, target = local?.root
        keepTask = Task { [weak self] in
            await previous?.value
            guard let self, local?.root == target else { return }
            var failure: (any Error)?
            if let engine = await readyEngine() {
                do { try await engine.recordKeep(keep, for: bookIDs) } catch { failure = error }
                let kept = await engine.keptBookIDs()
                guard self.engine === engine else { return }
                keptBookIDs = kept
            } else {
                failure = openingFailure
            }
            // What the outbox has is sent, even if a save after it failed.
            if let failure, bookIDs.contains(where: { keptBookIDs.contains($0) != keep }) { sayUnsavedKeep(of: bookIDs, failure) }
        }
    }

    /// Takes back the shown choice of `bookIDs`, which couldn't be saved, and says why.
    private func sayUnsavedKeep(of bookIDs: [UUID], _ failure: any Error) {
        host?.syncDidApply(keptBookIDs: keptBookIDs, mayDownload: false)
        guard let first = bookIDs.firstResult({ host?.bookByID($0) }) else { return }
        let reason = PersistenceFailure.sentence(failure.localizedDescription)
        environment.announce(SentenceWording.joined([
            PersistenceFailure.Subject.bookRecord(bookID: first.id, title: first.title).sentence(reason: reason),
            PersistenceSubsystem.bookRecord.othersSentence(count: bookIDs.count - 1)
        ].compactMap { $0 }))
    }

    // MARK: Timers

    /// Arms the timer for the next moment the scheduler will want.
    private func rearm() {
        wakeTask?.cancel()
        wakeTask = nil
        guard let wake = scheduler.nextWake(after: environment.now()) else { return }
        let delay = max(0, wake.timeIntervalSince(environment.now()))
        wakeTask = Task { [weak self] in
            // Set anew before it began, it has nothing to wait for.
            guard let self, !Task.isCancelled else { return }
            try? await self.environment.sleep(delay)
            if Task.isCancelled { return }
            self.fire()
        }
    }

    /// The timer fired: run what is due. The run arms the timer again as it ends, or as it is refused: what is
    /// due stays due until then, and a timer armed for it now would fire at once (B102).
    private func fire() {
        guard let reason = scheduler.nextDue(at: environment.now()) else { return rearm() }
        requestRun(reason)
    }

    /// Notes that a sync could not begin, and arms the timer for the next try.
    private func refuseRun() {
        scheduler.runRefused(at: environment.now())
        rearm()
    }

    /// Starts watching the network path once.
    private func observeNetwork() {
        guard !observingNetwork else { return }
        observingNetwork = true
        environment.reachability.observe { [weak self] report in
            Task { @MainActor in self?.networkReport(report) }
        }
    }

    /// The network path changed: the scheduler decides whether it is "back".
    private func networkReport(_ report: NetworkPathReport) {
        lastPath = report
        SyncActivity.setPath(report)
        scheduler.notePath(satisfied: report.isSatisfied, at: environment.now())
        rearm()
    }

    // MARK: Running

    /// Whether `reason` reads other devices' files; the iPhone's background and the Mac's quit only send.
    private static func reads(_ reason: SyncReason) -> Bool {
        reason != .background && reason != .quit
    }

    /// Folds a moment that came during a run into the one waiting: Sync Now wins, so its outcome is
    /// announced, and a run that reads beats one that only sends.
    static func folded(_ waiting: SyncReason?, _ incoming: SyncReason) -> SyncReason {
        guard let waiting else { return incoming }
        if waiting == .syncNow || incoming == .syncNow { return .syncNow }
        if reads(incoming) { return incoming }
        return reads(waiting) ? waiting : incoming
    }

    /// Keeps a confirmation with the Sync Now that asked for it when two requests meet.
    private func queued(_ reason: SyncReason, confirming keys: Set<SyncKey>) -> Bool {
        guard isRunning else { return false }
        if !Self.reads(reason), let downloading, engine === downloading {
            let earlier = downloadSend
            downloadSend = Task { [weak self] in
                await earlier?.value
                await self?.sendDuringDownload(reason, with: downloading)
            }
            return true
        }
        pendingReason = Self.folded(pendingReason, reason)
        if reason == .syncNow { pendingConfirmation = keys }
        return true
    }

    /// Runs `reason` now, or after the run going now: one run at a time.
    private func requestRun(_ reason: SyncReason, confirming keys: Set<SyncKey> = []) {
        guard !queued(reason, confirming: keys) else { return }
        runTask = Task { await run(reason, confirming: keys) }
    }

    /// The quit or background hold ends when its send does, even if the book is still coming.
    func waitForSend() async {
        if let downloadSend { await downloadSend.value }
        else { await waitUntilIdle() }
    }

    /// Waits until no run is going or waiting, including the one a moment made during another. A test
    /// uses it instead of guessing a time.
    func waitUntilIdle() async {
        // A launch's look at the library and its files comes first: sync is on only after it.
        if let install = installTask {
            await install.value
            if installTask == install { installTask = nil }
        }
        while true {
            if let task = runTask {
                await task.value
                if runTask == task { runTask = nil }
            } else if isRunning {
                // A run is going and is not the one in `runTask`: sleep until it ends, never spin.
                await withCheckedContinuation { idleWaiters.append($0) }
            } else {
                return
            }
        }
    }

    /// Wakes whoever sleeps in `waitUntilIdle` for a run to end.
    private func resumeIdleWaiters() {
        let waiting = idleWaiters
        idleWaiters = []
        for waiter in waiting { waiter.resume() }
    }

    /// Keeps the renewed bookmark when the system found the folder's bookmark stale (the folder was moved
    /// or renamed): the preferences and the access use it from now on. It is checked again against R6: a
    /// renewal that now leads outside iCloud Drive (the Trash, a local copy left at sign-out) is not kept,
    /// and the folder is reported missing.
    @discardableResult
    private func renewBookmarkIfStale() async -> Bool {
        guard let current = bookmark else { return true }
        // Resolving a bookmark can wait on the file system: it is done off the main actor.
        let renew = environment.renewedBookmark
        let locate = environment.locate
        let checked = await Task.detached { () -> (fresh: Data, refused: Bool)? in
            guard let fresh = renew(current) else { return nil }
            if let target = PlainSyncFolderAccess.resolve(fresh)?.url, SyncFolderIO.isDeleted(target) || (!SyncCenter.isSeamFolder(target) && locate(target) != .cloud(.iCloudDrive)) { return (fresh, true) }
            return (fresh, false)
        }.value
        guard let checked, bookmark == current else { return true }
        if checked.refused {
            // The folder now leads outside iCloud Drive or into a trash: this run is not made with the old access.
            status.problem = .folderMissing
            return false
        }
        SyncPreferences.bookmark.write(checked.fresh, to: environment.preferences)
        bookmark = checked.fresh
        access = environment.makeAccess(checked.fresh)
        return true
    }

    /// A merge, storage hold or recovery tells the recorder when it can try again.
    private func mayRecord(_ host: any SyncLibraryHost) -> Bool {
        if recorder?.isApplying == true {
            recordWantedAfterApply = true
            return false
        }
        // A storage operation may finish on another thread just after
        // the host sees it. Count releases before asking the host.
        let seen = StorageBoundary.shared.releases
        guard host.maySyncNow else {
            recorder?.retryAfterHold(after: seen)
            return false
        }
        return true
    }

    /// Records this device's changes now, unless a merge is being applied (those values are not this
    /// device's changes) or the library may not sync (index recovery has emptied it): then it waits.
    func recordNow() async {
        guard let host, status.isOn, mayRecord(host) else { return }
        guard let engine = await readyEngine() else { return }
        // The engine may have taken a while to open: look again, so nothing recorded meanwhile is a merge's.
        guard mayRecord(host) else { return }
        // The library is read after the flags are looked at, and nothing awaits in between.
        let library = host.library
        let feeds = host.syncFeeds, rules = host.syncRules
        // A record that throws leaves what was held as it was.
        try? await record(library, feeds: feeds, rules: rules, with: engine)
        await updateOutboxStatus(of: engine)
    }

    /// The status counts changes waiting for iCloud too. Quit retries just what hasn't made it into the folder.
    private func updateOutboxStatus(of engine: SyncEngine) async {
        let (pending, toCopy) = await engine.outboxStatus()
        guard self.engine === engine else { return }
        status.pendingChanges = pending
        needsCopy = toCopy
    }

    /// Each suspension can let Stop Syncing or another library retire
    /// the engine. Its work must never land on the new host or status.
    private func requireCurrent(_ candidate: SyncEngine) throws {
        guard engine === candidate else { throw CancellationError() }
    }

    /// Records what `library`, `feeds`, and `rules` changed, and reports the removals held back.
    private func record(
        _ library: Library, feeds: [Feed]?, rules: SyncRuleFiles, with engine: SyncEngine, confirming keys: Set<SyncKey> = []
    ) async throws {
        try requireCurrent(engine)
        let readAgain = wasReadAgain
        let records = host?.syncFeedRecords ?? [:]
        let result: SyncRecordResult
        do {
            let requests = try local?.removalIDs() ?? []
            wasReadAgain = false
            result = try await engine.record(
                library: library, feeds: feeds, rules: rules, readAgain: readAgain, removalIDs: requests, confirming: keys,
                feedRecords: records, unsaved: host?.syncUnsavedRecords ?? SyncUnsavedRecords()
            )
        } catch {
            // The change may not even be in the outbox yet. Give the next sync or quit another chance
            // to write it. A library read again still needs its launch hold (B299).
            if self.engine === engine {
                wasReadAgain = wasReadAgain || readAgain
                scheduler.noteChange(at: environment.now())
                rearm()
            }
            throw error
        }
        try requireCurrent(engine)
        if feeds != nil { host?.syncDidRecordFeeds(records) }
        let newlyHeld = result.heldRemovals > 0 && status.heldRemovals != result.heldRemovals
        heldKeys = result.heldKeys
        status.heldRemovals = result.heldRemovals
        status.heldFeedRemovals = result.heldFeedRemovals
        status.unreadable = result.unreadable
        status.booksAwaitingUpload = library.books.filter { result.booksWithoutPlaces.contains($0.id) }.map(\.title)
        if newlyHeld, !status.isSyncing {
            environment.announce(heldRemovalReport)
        }
        // A returned book needs its newer values, and so does what waits for an
        // episode's download, even when the next sync reads nothing new.
        if result.returnsBooks || result.changesWaitingEpisodes { applyAgain = true }
        try await findRuleVersions(with: engine)
    }

    /// Takes up which rules stand in more than one version now (FR117).
    private func findRuleVersions(with engine: SyncEngine) async throws {
        let versions = await engine.ruleVersions()
        try requireCurrent(engine)
        if versions != ruleVersions { ruleVersions = versions }
    }

    /// The same count and next action the Sync section gives.
    private var heldRemovalReport: String {
        SyncWording.heldRemovals(
            books: status.heldRemovals, feeds: status.heldFeedRemovals,
            device: SyncWording.thisDevice(isPhone: environment.isPhone)
        )
    }

    /// Runs `operation`, giving up after `seconds`: nil then.
    private func bounded<T: Sendable>(_ seconds: TimeInterval, _ operation: @escaping @Sendable () async throws -> T) async -> T? {
        let sleep = environment.sleep
        return await withTaskGroup(of: T?.self) { group in
            group.addTask { try? await operation() }
            group.addTask {
                try? await sleep(seconds)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// A send between the two halves of an apply. The normal recorder stays paused throughout the merge. Here
    /// the rows have already been noted in the baseline, so only the listener's own changes will go out.
    private func sendDuringDownload(_ reason: SyncReason, with engine: SyncEngine) async {
        await keepTask?.value
        guard self.engine === engine, let host, host.maySyncNow, !wasReadAgain, let access else { return }
        needsCopy = needsCopy || scheduler.hasUnsentChange
        scheduler.takeChanges()
        try? await record(host.library, feeds: host.syncFeeds, rules: host.syncRules, with: engine)
        guard self.engine === engine else { return }
        await sendOnly(reason, with: engine, through: access)
    }

    /// At quit or on entering the background, only copy what is waiting, with no read of other devices or backup.
    private func sendOnly(_ reason: SyncReason, with engine: SyncEngine, through access: any SyncFolderAccess) async {
        let seconds = reason == .quit ? Self.longestQuitWait : 20
        _ = await bounded(seconds) {
            try await access.withFolder { root in
                try await engine.exchange(in: SyncFolder(root: root, access: access), readsOthers: false)
            }
        }
        await updateOutboxStatus(of: engine)
    }

    /// Sync Now speaks before the run's defer clears its busy flag. Read the outcome, including the reason
    /// a held removal could not go out, instead of saying "Syncing" again (FU109).
    private var outcomeLine: String {
        SyncStatusLine.text(for: status, isPhone: environment.isPhone, outcome: true)
    }

    /// One sync: record, open the folder, copy and read, merge, apply, and let the backup go on.
    private func run(_ reason: SyncReason, confirming keys: Set<SyncKey>) async {
        // The engine may still be opening; nothing is checked before it has, so two requests meet below.
        guard let engine = await readyEngine() else {
            if reason == .syncNow, openingFailure != nil { environment.announce(SyncStatusLine.text(for: status, isPhone: environment.isPhone)) }
            return refuseRun()
        }
        // Two requests made before either began meet here: the later waits for the earlier.
        guard !queued(reason, confirming: keys) else { return }
        guard await renewBookmarkIfStale() else {
            if reason == .syncNow { environment.announce(SyncStatusLine.text(for: status, isPhone: environment.isPhone)) }
            return refuseRun()
        }
        // Another request may have started while the bookmark was looked at.
        guard !queued(reason, confirming: keys) else { return }
        // Reinstalling a library or leaving the store retires the old
        // engine even when the new library uses the same folder.
        guard self.engine === engine else { return }
        guard let access, let storeID, let host else { return refuseRun() }
        guard host.maySyncNow else {
            if reason == .syncNow { environment.announce(SyncStatusLine.text(for: status, isPhone: environment.isPhone)) }
            return refuseRun()
        }
        isRunning = true
        status.isSyncing = true
        // A quit while the recorder is writing must still see the change the scheduler is handing it.
        needsCopy = needsCopy || scheduler.hasUnsentChange
        scheduler.runStarted(for: reason, at: environment.now())
        defer {
            isRunning = false
            status.isSyncing = false
            scheduler.runFinished(at: environment.now())
            rearm()
            if recordWantedAfterApply {
                recordWantedAfterApply = false
                recorder?.noteChange()
            }
            if let next = pendingReason {
                pendingReason = nil
                let confirmed = pendingConfirmation
                pendingConfirmation = []
                requestRun(next, confirming: confirmed)
            }
            resumeIdleWaiters()
        }

        await keepTask?.value
        guard self.engine === engine else { return }
        await recorder?.flush()
        guard self.engine === engine else { return }
        // The iPhone going to the background and the Mac quitting only send, in a bounded time: no store.json
        // read, no apply, no backup (section 7).
        if !Self.reads(reason) {
            await sendOnly(reason, with: engine, through: access)
            return
        }

        let exchange: Result<SyncExchangeResult, any Error>
        do {
            var result = try await access.withFolder { root in
                let folder = SyncFolder(root: root, access: access)
                let limits = Self.readLimits(for: reason)
                _ = try await folder.readStore(expecting: storeID, within: limits.perFile)
                return try await engine.exchange(in: folder, readsOthers: true, limits: limits)
            }
            // A held removal is a choice made now. Read the other devices first, or an older choice made on a
            // clock days ahead can still bring the book back. Keep the batch held if the read was incomplete.
            if !keys.isEmpty, Self.problem(of: result) == nil, self.engine === engine, host.maySyncNow, !wasReadAgain {
                // The read has advanced the cursors. Apply its changes next time even if this second send fails.
                applyAgain = true
                try await record(host.library, feeds: host.syncFeeds, rules: host.syncRules, with: engine, confirming: keys)
                try requireCurrent(engine)
                result.uploadProblem = try await access.withFolder { root in
                    try await engine.exchange(in: SyncFolder(root: root, access: access), readsOthers: false).uploadProblem
                }
            }
            exchange = .success(result)
        } catch {
            exchange = .failure(error)
        }
        await updateOutboxStatus(of: engine)
        guard self.engine === engine else { return }
        // Before the merge, which may move such a book's package or change its record. A folder that can't be read is no
        // reason to wait: on a restored iPhone it may have to be chosen again, and a book in the cloud says so when opened.
        await returnLostPackages(with: engine, to: host)
        guard self.engine === engine else { return }
        var announcement: String
        do {
            announcement = try await finish(exchange.get(), reason: reason, engine: engine, host: host)
        } catch let problem as SyncProblem {
            guard self.engine === engine else { return }
            status.problem = problem
            status.isOffline = problem == .offline
            announcement = outcomeLine
        } catch {
            let problem = await Self.problem(behind: error, through: access)
            guard self.engine === engine else { return }
            status.problem = problem
            announcement = outcomeLine
        }
        if reason == .syncNow {
            let held = status.heldRemovals > 0 || status.heldFeedRemovals > 0
            environment.announce(held && status.problem == nil ? heldRemovalReport : announcement)
        }
    }

    /// The problem behind an error that names none itself. The folder is looked at once more, as it may have gone during the
    /// sync; while it is there, the fault is this device's, whose full disk was told as a missing folder (B504).
    private static func problem(behind error: any Error, through access: any SyncFolderAccess) async -> SyncProblem {
        DiagnosticLog.event(.storage, "SYNC_RUN: the sync stopped (\(error.logSummary))") // l10n: no (debug log text)
        do { try await access.withFolder { _ in } } catch { return .folderMissing }
        return SyncProblem(onThisDevice: error)
    }

    /// The problem of an exchange, in the order the status line speaks them: an upload refused, no
    /// network, a later TextMouth's files, files held busy, files not arrived.
    static func problem(of result: SyncExchangeResult) -> SyncProblem? {
        if let upload = result.uploadProblem { return upload }
        if result.read.sawOffline { return .offline }
        if result.read.laterVersionFrom != nil { return .laterVersion }
        // A file or a whole read that waited too long is no answer to a held removal (B54, FU109).
        if result.read.sawBusy || result.read.ranOutOfTime { return .folderBusy }
        return result.read.notArrived.first.map { SyncProblem.notDownloaded(device: $0) }
    }

    /// Applies a finished exchange to the library and the status; returns what Sync Now says.
    private func finish(_ result: SyncExchangeResult, reason: SyncReason, engine: SyncEngine, host: any SyncLibraryHost) async throws -> String {
        status.problem = Self.problem(of: result)
        status.isOffline = status.problem == .offline
        for (id, date) in result.read.lastHeard { status.lastHeard[result.read.names[id] ?? id] = date }

        // Apply what other devices wrote; until the first apply after launch even when nothing changed, as an older
        // TextMouth left rows unstamped and a book missing at launch is put back by it.
        if !result.changedKeys.isEmpty || firstApplyPending || applyAgain {
            // The flag is set before the library is read, so nothing recorded meanwhile takes applied values for
            // changes. One library is read: it is recorded exactly as it is, the merge is computed from it, and the
            // host gets it as the start, keeping any field changed since.
            // The library may have stopped being fit to sync during the exchange's awaits (an import or an index recovery
            // began). What was read waits for the next sync, which finds nothing new in the folder and must apply it anyway.
            applyAgain = true
            guard host.maySyncNow else {
                return outcomeLine
            }
            let recorder = self.recorder
            recorder?.isApplying = true
            // Reset however this ends: a record that throws must not leave recording off for good.
            defer { recorder?.isApplying = false }
            hostWantsMerge = false
            var source: Library, sourceFeeds: [Feed]?, sourceRules: SyncRuleFiles, application: SyncApplication
            var records: [UUID: FeedRecord], writerIDs: [SyncKey: String]
            repeat {
                source = host.library
                // The feeds are read with the library, so the merge is made from the subscriptions recorded (FR56).
                sourceFeeds = host.syncFeeds
                records = host.syncFeedRecords
                sourceRules = host.syncRules
                try await record(source, feeds: sourceFeeds, rules: sourceRules, with: engine)
                application = await engine.application(
                    for: source, feeds: sourceFeeds, rules: sourceRules, voices: host.availableVoiceIDs, feedRecords: records
                )
                // Ask who wrote each value before the last check for a row
                // just returned (FR103) or an episode that just arrived (FR56).
                writerIDs = await engine.writers(of: application.appliedKeys.union(result.changedKeys))
                try requireCurrent(engine)
            } while await host.returnRemovedBooks(application.addedBookIDs)
                || application.feeds.hasArrival(from: source, to: host.library, before: records, now: host.syncFeedRecords)
            try requireCurrent(engine)
            guard !wasReadAgain, host.maySyncNow else {
                return outcomeLine
            }
            deviceNames.merge(result.read.names) { _, new in new }
            writers = writerIDs.compactMapValues { deviceNames[$0] }
            let applied = await host.applySync(application, from: source)
            try requireCurrent(engine)
            // A long download must not hold a send at quit or in the background behind it (FU21). Note the
            // rows that landed before allowing such a send, so it cannot echo what another device just wrote.
            try await engine.didApply(application, keys: applied)
            try requireCurrent(engine)
            // What the library has of a merge that couldn't be saved is noted before the downloads, which can last minutes:
            // when the listener takes some of it back meanwhile, that is their change (B379).
            if !application.appliedKeys.isSubset(of: applied), host.maySyncNow, !wasReadAgain {
                try? await record(host.library, feeds: host.syncFeeds, rules: host.syncRules, with: engine)
                try requireCurrent(engine)
            }
            let hasDownloads = !application.contentUpdates.isEmpty
            if hasDownloads {
                // A send already waiting goes next. The files are still due at the next full sync.
                if let pendingReason, !Self.reads(pendingReason) {
                    return outcomeLine
                }
                downloading = engine
            }
            // The books another device changed take its files (B37); each one's content key is applied only
            // once they are here, so the baseline keeps saying which version this device holds.
            let updated = await updateContents(application.contentUpdates, host: host, mayDownload: mayDownload(asked: reason == .syncNow))
            try requireCurrent(engine)
            if hasDownloads {
                downloading = nil
                await downloadSend?.value
                downloadSend = nil
                try requireCurrent(engine)
            }
            // The choices another device made of how a book is read (FU25): each key lands once its book
            // follows it, and a book that is busy is asked again at the next sync.
            let values = await applySharedValues(of: application, host: host, asked: reason == .syncNow)
            try requireCurrent(engine)
            // TextMouth may be stopped before the library's own save. With the keys landed, nothing would then tell a row of
            // its book's new file, and the next launch would take the old choice in it for one made here (FU109).
            let landed = updated.union(values.landed)
            var saved = true
            if !landed.isEmpty {
                saved = await host.syncSaveRows()
                try requireCurrent(engine)
                try await engine.didApplyUpdates(landed, saved: saved)
                try requireCurrent(engine)
            }
            // Keys the host left alone are applied again at the next sync, and so are feeds' keys
            // that waited for the host's feeds to load (FR56), and a book's files that could not come yet.
            applyAgain = !saved || !application.appliedKeys.isSubset(of: applied) || application.feeds.waitsForFeeds
                || updated.count < application.contentUpdates.count || values.waiting
                || !application.booksAwaitingFiles.isEmpty || !application.placesInWords.isEmpty || hostWantsMerge
            // The launch hold ends at the first apply, the feeds' at the first apply that had them.
            let feedsAwaitSettle = await engine.launchHoldAwaitsFeeds
            try requireCurrent(engine)
            if firstApplyPending || (sourceFeeds != nil && feedsAwaitSettle) {
                try await engine.settleLaunch(library: host.library, feeds: host.syncFeeds)
                // A library read again during this apply waits for one of its own.
                try requireCurrent(engine)
                firstApplyPending = wasReadAgain
            }
            // The places that waited for a book's new file land now, not at the next sync, and so do those of its text that
            // the recording here has been searched for (B250): the listener can open the book at once.
            let moved = try await movePlaces(application.placesInWords, with: engine, host: host)
            if moved || (saved && application.booksAwaitingFiles.contains(where: { updated.contains(.book($0, .content)) })) {
                applyAgain = true
                return try await finish(result, reason: reason, engine: engine, host: host)
            }
        }
        let kept = await engine.keptBookIDs()
        try requireCurrent(engine)
        keptBookIDs = kept
        // What Sync Now brings was asked for, until the next sync (FU27): the downloads the host starts follow it.
        SyncActivity.setWasAsked(reason == .syncNow)
        host.syncDidApply(keptBookIDs: keptBookIDs, mayDownload: mayDownload(asked: reason == .syncNow))
        if status.problem == nil { status.lastSynced = environment.now() }
        if reason == .syncNow { damageLookDue = .distantPast }
        // A feed check is not time granted for a book backup.
        if reason != .feedRefresh { startBackup() }

        guard status.problem == nil, status.pendingChanges == 0 else { return outcomeLine }
        // "Nothing new" would hide a newer edition that still cannot fit on this device.
        if status.updatesShortOfRoom > 0 {
            return SyncWording.shortOfRoom(books: status.updatesShortOfRoom, device: SyncWording.thisDevice(isPhone: environment.isPhone))
        }
        if result.changedKeys.isEmpty { return SyncWording.announceNothingNew }
        // Each device whose changes came, and none that was only heard from (B417). Where no writer is known by name, its
        // changes came in the files of one that is.
        var senders = Set(result.changedKeys.compactMap { writers[$0] })
        if senders.isEmpty { senders = Set(result.read.names.values) }
        return SyncWording.announceSynced(changes: result.changedKeys.count, from: CountWording.list(senders.sorted()))
    }

    /// Has `host` find `places`, which other devices saved in the texts of books that are recordings here, and records where
    /// they are (B250). Returns whether any was found, for the merge to be made again. The other devices hear of it soon.
    private func movePlaces(
        _ places: [UUID: [SyncKey: JSONValue]], with engine: SyncEngine, host: any SyncLibraryHost
    ) async throws -> Bool {
        var hasMoved = false
        for (id, words) in places {
            let found = await host.syncPlacesInRecording(words, of: id)
            try requireCurrent(engine)
            if try await engine.recordPlaces(found, madeFrom: words) { hasMoved = true }
            try requireCurrent(engine)
        }
        if hasMoved { scheduler.noteChange(at: environment.now()) }
        return hasMoved
    }

    /// Tells the engine which of `rows` turned from a text into a recording or back with the files that a sync has given
    /// them since: what they let go of was no person's change (B250).
    private func noteTurned(_ rows: [Book], with engine: SyncEngine, host: any SyncLibraryHost) async {
        for row in rows {
            guard let now = host.bookByID(row.id), now.format.isAudio != row.format.isAudio else { continue }
            try? await engine.didTurn(now)
        }
    }

    // MARK: Lost packages

    /// Looks for lost packages between two syncs, when a person comes back to TextMouth on a Mac: a book deleted in Finder
    /// then says In Cloud at once, rather than up to an hour later (B173). No other device's files are read.
    func returnLostPackages() async {
        await waitUntilIdle()
        guard status.isOn, let engine = await readyEngine(), let host else { return }
        await returnLostPackages(with: engine, to: host)
    }

    /// Has `host` give each book that the sync folder holds, and whose package is gone from this device, its placeholder
    /// again (B173). An iPhone loses packages only to its restore, a Mac only to Finder.
    private func returnLostPackages(with engine: SyncEngine, to host: any SyncLibraryHost) async {
        guard let storeID, let local else { return }
        let contents = await engine.contentsOfBooksNotRemoved()
        guard self.engine === engine else { return }
        let ofOtherKind = host.library.books.filter { row in contents[row.id].map { $0.format.isAudio != row.format.isAudio } ?? false }
        await host.returnLostPackages(of: contents, storeID: storeID, staging: local.stagingFolder, deletedInFinder: !environment.isPhone)
        await noteTurned(ofOtherKind, with: engine, host: host)
    }

    // MARK: The backup

    /// Lets the backup go on, one book at a time, if it isn't going already (section 8).
    private func startBackup() {
        guard backupTask == nil, status.isOn else { return }
        backupGeneration += 1
        let generation = backupGeneration
        backupTask = Task { [weak self] in
            await self?.backUpBooks()
            // A task that stopped late never clears a newer one.
            if self?.backupGeneration == generation { self?.backupTask = nil }
        }
    }

    /// Backs books up, text books first and smaller first, until all are backed up, the budget is
    /// spent, a problem stops it, or sync stops. Each book is done when its blobs and manifest
    /// have uploaded; its content is then stamped, and the local copies of its blobs evicted. All
    /// file work happens off the main actor.
    private func backUpBooks() async {
        guard let engine = await readyEngine(), let access, let storeID, let local, let dataDirectory else { return }
        let staging = local.stagingFolder
        let free = environment.freeSpace(dataDirectory)
        let budget = StoreBackupBudget.limit(freeSpace: free)
        // The books to back up are found in one scan, off the main actor: the library's rows are read here, and
        // the packages (their pointers, their existence, their sizes) are looked at there, once for the run.
        // An edit of a book's text made here is written to travel, and one another device made is taken,
        // before the books are looked at (FU26): what the reconciling writes is this run's to upload.
        if let host { await host.syncReconcileEditedTexts() }
        let scannedAt = await engine.beginBackup()
        var scan = await scanBooksForBackup(engine: engine)
        let mayDownload = mayDownload(asked: false)
        // A package holding another version than the one recorded (an older TextMouth merged a record without its
        // files) takes the recorded version first, and nothing of it is uploaded (B37).
        guard self.engine === engine else { return }
        if let host {
            // An empty scan clears the last repair count without clearing the merge's count.
            let landed = await updateContents(scan.otherVersions, host: host, mayDownload: mayDownload, repairing: true)
            // What was changed in a package before its book took it over goes up in this run (B328).
            if scan.takesPackageOver, !landed.isEmpty { scan = await scanBooksForBackup(engine: engine) }
            guard self.engine === engine else { return }
        }
        let scanned = scan.candidates
        backupQueued = Set(scanned.map(\.bookID))
        waitingBooks = []
        // Whether a book turned out to have files away.
        var filesWereAway = false
        do {
            filesWereAway = try await access.withFolder { root in
                var filesWereAway = false
                let folder = SyncFolder(root: root, access: access)
                let backup = StoreBackup(folder: folder, storeID: storeID, staging: staging)
                let fetch = StoreFetch(folder: folder, storeID: storeID, staging: staging)
                // Books whose copies have uploaded since the last look are done first.
                for (bookID, waiting) in await self.awaitingUpload {
                    await self.finishUpload(of: bookID, waiting, backup: backup, engine: engine)
                }
                for next in scanned {
                    if Task.isCancelled { break }
                    let held = await self.bytesAwaitingUpload
                    // A book over what is left of the local budget waits, unless nothing is held: then it goes alone.
                    if held > 0, held + next.bytes > budget { break }
                    // Replaced, moved or in use since the scan: the next run looks at the book as it is then.
                    guard let book = await self.rowToCopy(next, with: engine) else {
                        await self.noteBackupDone(next.bookID)
                        continue
                    }
                    do {
                        // Another device's version of a changed book arrived since the scan: it is taken first,
                        // by the next apply, and the two go up together.
                        if let recorded = next.recorded, !(await engine.holdsWinningContent(recorded, of: next.bookID)) {
                            await self.noteBackupDone(next.bookID)
                            continue
                        }
                        // What a power cut left of a file is put right first, or waits: it is no change made here (B174).
                        try await fetch.restoreRemnants(
                            in: next.package,
                            mayFetch: { bytes in mayDownload && bytes <= free - StoreBackupBudget.reserve },
                            mayReplace: { [weak self] in await self?.isFree(next.bookID) ?? false }
                        )
                        let result = try backup.back(
                            up: next.package, bookID: next.bookID, source: book.bookFileURL.lastPathComponent,
                            changesKind: next.changesKind, budget: held == 0 ? .max : budget - held
                        )
                        // None of the book's traveling files differs after all (a file was only touched): the
                        // registers name this version already, and nothing is recorded.
                        if result.manifestName == next.recorded {
                            await self.noteBackupDone(next.bookID)
                            continue
                        }
                        let waiting = AwaitingBook(
                            result: result, bytes: result.bytesCopied, package: next.package,
                            content: SyncContent(manifest: result.manifestName, of: book), replaces: next.recorded, joining: next.tracked, scanned: scannedAt
                        )
                        await self.noteCopied(next.bookID, waiting)
                        await self.finishUpload(of: next.bookID, waiting, backup: backup, engine: engine)
                        await self.noteBackupDone(next.bookID)
                    } catch let problem as SyncProblem where problem == .outOfSpace || problem == .deviceFull {
                        // The drive, or this device, refused for room: the status says so (the local budget is checked
                        // above, not thrown).
                        throw problem
                    } catch where error is StoreBackup.FilesAreAway || error is StoreFetch.UpdateDeferred || error is StoreFetch.PackageGone {
                        // A file of the book was deleted since the scan, or holds nothing, or can't be compared now: the
                        // next run looks at the book as it is then (B38, B174).
                        DiagnosticLog.event(.storage, "SYNC_BACKUP: a book whose files are not all here waits for the next sync") // l10n: no (debug log text)
                        await self.noteBackupDone(next.bookID)
                        // The library shows a book whose files are away, and one in use goes up once it is free. The
                        // status names any other, and one replaced here (B255, FU94).
                        let isReplaced = StoreFetch.storedPointer(in: next.package)?.formatVersion == StorePointer.replacementVersion
                        let isHere = !(error is StoreFetch.PackageGone) && !StoreFetch.isMissingFiles(next.package)
                        let isFree = await self.isFree(next.bookID)
                        if isReplaced || (isHere && isFree) { await self.noteWaiting(next.bookID) }
                        filesWereAway = filesWereAway || error is StoreBackup.FilesAreAway
                    } catch {
                        // Any other error refuses the book for this launch, so a run never stops at it again; it is logged.
                        DiagnosticLog.event(.storage, "SYNC_BACKUP: a book could not be backed up and is passed by for this launch (\(type(of: error)))") // l10n: no (debug log text)
                        await self.refuse(next.bookID)
                        await self.noteBackupDone(next.bookID)
                    }
                }
                if let packages = await self.packagesToLookAtForDamage() {
                    var couldEnd = true
                    for (bookID, package) in packages {
                        do {
                            try Task.checkCancellation()
                            guard try await backup.sendDamagedFilesAgain(of: package, bookID: bookID, mayFetch: {
                                mayDownload && $0 <= free - StoreBackupBudget.reserve
                            }) else { break }
                        } catch { couldEnd = false }
                    }
                    await self.noteLookForDamage(couldEnd: couldEnd)
                }
                return filesWereAway
            }
        } catch let problem as SyncProblem {
            status.problem = status.problem ?? problem
        } catch {
            DiagnosticLog.event(.storage, "SYNC_BACKUP: the backup stopped (\(type(of: error)))") // l10n: no (debug log text)
        }
        // Whatever stopped it, no book is queued now: the next run scans again.
        backupQueued = []
        if status.isOn {
            let notCopied = refusedBackups.union(waitingBooks)
            let books = host?.library.books ?? []
            status.booksNotCopied = books.filter { notCopied.contains($0.id) }.map(\.title)
            status.booksEmptied = books.filter { scan.emptied.contains($0.id) }.map(\.title)
        }
        // A book found with files away says so at once, and downloads again where this device keeps it (B174).
        if filesWereAway, status.isOn { host?.syncDidApply(keptBookIDs: keptBookIDs, mayDownload: mayDownload) }
    }

    /// The backup is done with the book `id` for this run: its copy is recorded or awaited (`awaitingUpload`), or it
    /// was refused.
    private func noteBackupDone(_ id: UUID) {
        backupQueued.remove(id)
    }

    /// Whether the backup's state forbids freeing the book `bookID` now (FR46). Its files must stay while the backup
    /// still has it queued or is awaiting its upload, and unless the registers already hold its content: a manifest
    /// made later from the files left would omit the one that was freed, and be taken for the book's copy everywhere.
    nonisolated static func backupForbidsFreeing(
        _ bookID: UUID, queued: Set<UUID>, awaiting: Set<UUID>, recordedContent: Set<UUID>
    ) -> Bool {
        queued.contains(bookID) || awaiting.contains(bookID) || !recordedContent.contains(bookID)
    }

    /// Remembers a copied book while its upload is awaited, or forgets it for nil.
    private func noteCopied(_ id: UUID, _ waiting: AwaitingBook?) {
        bytesAwaitingUpload += (waiting?.bytes ?? 0) - (awaitingUpload[id]?.bytes ?? 0)
        awaitingUpload[id] = waiting
    }

    /// The packages of the books to look for damaged copies of now, or nil when no look is due (`damageLookDue`). Every book
    /// that the backup copies is among them: one that is open too, whose own files a look only reads, and one with something
    /// new, whose copy leaves out each file that the sync folder has by name.
    private func packagesToLookAtForDamage() -> [(bookID: UUID, package: URL)]? {
        guard let host, let due = damageLookDue, environment.now() >= due else { return nil }
        damageLookDue = nil
        return host.library.libraryBooks.filter { !$0.staysOffSyncBackup }.compactMap { book in
            let package = host.syncPackage(of: book)
            return package.isPackage ? (book.id, package.url) : nil
        }
    }

    /// Notes a look for damaged copies that ended, or that met one it couldn't read or replace: the next is then due after a
    /// while, unless Sync Now has asked for one meanwhile.
    private func noteLookForDamage(couldEnd: Bool) {
        damageLooksFailed = couldEnd ? 0 : damageLooksFailed + 1
        if !couldEnd, damageLookDue == nil { damageLookDue = environment.now().addingTimeInterval(Self.pause(afterFailures: damageLooksFailed)) }
    }

    /// How long something that failed `failures` times in a row waits for its next try: ten minutes, then twenty, and so on
    /// up to a day. A sync comes every few minutes while a person reads.
    private static func pause(afterFailures failures: Int) -> TimeInterval {
        min(TimeInterval(600 << min(failures - 1, 8)), 24 * 60 * 60)
    }

    /// Passes a book by for this launch.
    private func refuse(_ id: UUID) {
        refusedBackups.insert(id)
    }

    /// Notes that a book's newest files wait here, which only the status can say.
    private func noteWaiting(_ id: UUID) {
        waitingBooks.insert(id)
    }

    /// What the library says of a book the backup may take: no file work is needed to read it.
    private struct BackupRow: Sendable {
        var book: Book
        var package: URL
        /// The manifest the registers name for the book, and the one this device holds; nil for none.
        var recorded: String?
        var held: String?
        /// Whether the version the registers name is of the other kind, text or audio, than the row (B250).
        var changesKind: Bool
        var bookID: UUID { book.id }
        var source: String { book.bookFileURL.lastPathComponent }
    }

    /// What the backup's scan found: the books to back up, the books whose package holds another version
    /// than the one recorded, which take that version (`StoreBackupLook.holdsAnotherVersion`), whether any of
    /// those is to take its package over first (`mayTakeOver`), and the books never copied whose files hold
    /// nothing (`StoreBackup.isEmptiedBook`), which stay off the backup (B174).
    private struct BackupScan {
        var candidates: [BackupCandidate] = []
        var otherVersions: [SyncContentUpdate] = []
        var takesPackageOver = false
        var emptied: Set<UUID> = []
    }

    /// The books to back up, text books first and smaller first, not awaited and not refused:
    /// - those whose content isn't in the registers and that are whole here (a first copy);
    /// - those backed up before whose own files changed on this device since (B37,
    ///   `StoreBackup.look(at:)`), unless the book is in use now.
    /// And the books whose package holds another version than the one recorded and held, or is theirs to take over
    /// (B328), each with the content it is to take. The rows are read on the main actor; each package's pointer,
    /// existence, files' sizes and times, and size are looked at once, off it, and no file of an unchanged book is read.
    private func scanBooksForBackup(engine: SyncEngine) async -> BackupScan {
        guard let host, let storeID else { return BackupScan() }
        let contents = await engine.contents()
        let held = await engine.heldContents()
        let rows: [BackupRow] = host.library.libraryBooks.compactMap { book in
            guard awaitingUpload[book.id] == nil, !refusedBackups.contains(book.id) else { return nil }
            // A book reloaded from the web on a schedule stays off the backup, as a feed's items do: each
            // device fetches its address itself (FR69). Set back to manual, it is looked at again.
            if book.staysOffSyncBackup { return nil }
            let recorded = contents[book.id]?.manifest
            // A book in use is looked at once it is free: a file half written is never a version of the book.
            if recorded != nil, host.isBookBusyForSync(book.id) { return nil }
            let package = host.syncPackage(of: book)
            guard package.isPackage else { return nil }
            return BackupRow(
                book: book, package: package.url, recorded: recorded, held: held[book.id]?.manifest,
                changesKind: contents[book.id].map { $0.format.isAudio != book.format.isAudio } ?? false
            )
        }
        let looked = await Task.detached { () async -> (found: [(BackupRow, Int64, Bool)], rest: BackupScan) in
            var found: [(BackupRow, Int64, Bool)] = []
            var rest = BackupScan()
            for row in rows {
                guard FileManager.default.fileExists(atPath: row.package.path) else { continue }
                // Whether a first copy's package names this store's version of the book already.
                var tracked = false
                if let recorded = row.recorded {
                    switch StoreBackup.look(
                        at: row.package, bookID: row.bookID, storeID: storeID, recorded: recorded, held: row.held, source: row.source,
                        rowIsAudio: row.changesKind ? row.book.format.isAudio : nil
                    ) {
                    case .unchanged:
                        if let content = contents[row.bookID],
                           StoreBackup.needsAudioCorrection(content, of: row.book, held: row.held, storeID: storeID) {
                            // A failed write leaves the next scan the same mismatch.
                            try? await engine.correctAudioChecksum(of: row.book, in: content)
                        }
                        continue
                    case .namesAnotherBook(let former):
                        guard await self.mayTakeOver(row.bookID, from: former) else { continue }
                        rest.takesPackageOver = true
                        fallthrough
                    case .holdsAnotherVersion:
                        if let content = contents[row.bookID] {
                            rest.otherVersions.append(SyncContentUpdate(bookID: row.bookID, content: content))
                        }
                        continue
                    case .changed:
                        break
                    }
                } else {
                    guard !StoreFetch.isMissingFiles(row.package) else { continue }
                    if let pointer = StoreFetch.pointer(in: row.package), pointer.storeID == storeID, pointer.bookID == row.bookID {
                        // Even before this device has the register, its
                        // older pointer can name a revision it missed.
                        if pointer.needsSourceCheck(in: row.package, source: row.source) {
                            rest.otherVersions.append(SyncContentUpdate(bookID: row.bookID, content: SyncContent(manifest: pointer.manifest, of: row.book)))
                            continue
                        }
                        tracked = true
                    } else if StoreBackup.isEmptiedBook(row.package) {
                        // A power cut emptied it before its first copy. Recorded as the book's copy, it would keep
                        // another device's good one from ever going up (B174). The status names it (FU94).
                        rest.emptied.insert(row.bookID)
                        continue
                    }
                }
                found.append((row, StoreBackup.bytes(of: row.package, source: row.source), tracked))
            }
            return (found, rest)
        }.value
        let found = looked.found
        var scan = looked.rest
        // The status counts books: a changed book's next version adds none.
        status.booksToBackUp = contents.count + found.filter { $0.0.recorded == nil }.count
        status.booksBackedUp = contents.count
        let ordered = StoreBackup.order(found.map { StoreBackupCandidate(bookID: $0.0.bookID, isText: !$0.0.book.format.isAudio, bytes: $0.1) })
        let byID = found.dictionaryKeepingFirst { ($0.0.bookID, $0) }
        scan.candidates = ordered.compactMap { candidate -> BackupCandidate? in
            guard let (row, bytes, tracked) = byID[candidate.bookID] else { return nil }
            return BackupCandidate(
                bookID: row.bookID, package: row.package, bytes: bytes, recorded: row.recorded, tracked: tracked, changesKind: row.changesKind
            )
        }
        return scan
    }

    /// Once the drive reports a book's blobs uploaded (or reports nothing), stamps its content, notes the
    /// pointer, and evicts the local copies of the blobs; a failure is said in the status. The drive's
    /// states, the pointer, and the evictions are read and done here, off the main actor.
    private nonisolated func finishUpload(of id: UUID, _ waiting: AwaitingBook, backup: StoreBackup, engine: SyncEngine) async {
        let state = backup.uploadState(of: waiting.result, bookID: id)
        switch state {
        case .uploading:
            return
        case .failed(let problem):
            await self.noteBackupProblem(problem)
            return
        case .uploaded, .notReported:
            break
        }
        // A removal can precede the recorder. Check the current row too, then
        // let the engine check for a removal or competing version in one step.
        guard await stillBackingUp(id, in: waiting.package, with: engine) else {
            await self.forgetAwaiting(id)
            return
        }
        // A stop between the record and the pointer isn't to pass for another device's version (B236). A pointer that
        // can't be written now stays as it was, and the version is recorded all the same.
        try? StoreFetch.noteRecording(waiting.result.manifestName, in: waiting.package)
        guard (try? await engine.recordContent(
                  waiting.content, for: id, replacing: waiting.replaces, scanned: waiting.scanned, joining: waiting.joining
              )) == true else {
            await self.forgetAwaiting(id)
            return
        }
        try? backup.markUploaded(package: waiting.package, bookID: id, result: waiting.result)
        // Asked again: Replace Existing can have put a new package in its place while the engine was busy.
        if let package = await package(of: id, with: engine), package != waiting.package {
            try? backup.handOn(waiting.result, bookID: id, to: package)
        }
        // Only blobs the drive reports uploaded are evicted; where it reports nothing the copy stays.
        if state == .uploaded { backup.evictBlobs(of: waiting.result, bookID: id) }
        await self.bookBackedUp(id, isFirstCopy: waiting.replaces == nil, with: engine)
    }

    /// Only the library which started this scan can finish it, and only while the book is still in `package`. Replace
    /// Existing puts a new package in its place: a copy of the old files, recorded after that, would come back as the
    /// book.
    private func stillBackingUp(_ id: UUID, in package: URL, with candidate: SyncEngine) -> Bool {
        self.package(of: id, with: candidate) == package
    }

    /// The row of a book whose turn in the backup has come, or nil where the next run is to look at it: once it isn't in
    /// the scan's package any more, and while a changed one is in use, as at the scan.
    ///
    /// A run can last hours. With the row of the scan, a file that an edit has replaced since would go up with the
    /// checksum of the one before, and on another device the book would pass for a copy of that one, perhaps the last
    /// (B218).
    private func rowToCopy(_ next: BackupCandidate, with candidate: SyncEngine) -> Book? {
        guard stillBackingUp(next.bookID, in: next.package, with: candidate), let host,
              next.recorded == nil || !host.isBookBusyForSync(next.bookID) else { return nil }
        return host.bookByID(next.bookID)
    }

    /// Where the book `id` is now, or nil once it is removed, or once another library than the scan's is here.
    private func package(of id: UUID, with candidate: SyncEngine) -> URL? {
        guard engine === candidate, let host, let book = host.bookByID(id) else { return nil }
        return host.syncPackage(of: book).url
    }

    /// Stops awaiting the upload of the book `id`, whose copy is not recorded after all.
    private func forgetAwaiting(_ id: UUID) {
        noteCopied(id, nil)
    }

    /// Says a backup problem in the status.
    private func noteBackupProblem(_ problem: SyncProblem) {
        status.problem = status.problem ?? problem
    }

    /// A book's backup is complete: its content is recorded. A first copy is counted in the status. A
    /// changed book's next version (B37) makes a sync due as any change does, so its record reaches the
    /// other devices without waiting for the hour. The library is recorded before that sync, since places can have waited
    /// for the version (B250).
    private func bookBackedUp(_ id: UUID, isFirstCopy: Bool, with engine: SyncEngine) {
        guard self.engine === engine else { return }
        noteCopied(id, nil)
        if isFirstCopy {
            // The row can already be in the folder when its first content entry is written. Send that at quit too.
            needsCopy = true
            status.booksBackedUp = (status.booksBackedUp ?? 0) + 1
        } else {
            libraryDidChange()
        }
    }

    /// Waits until the backup going now, if any, has ended. A test uses it instead of guessing a time.
    func waitUntilBackupEnds() async {
        await backupTask?.value
    }

    // MARK: Another device's version of a book (B37)

    /// Brings each book of `updates`, which this device holds, to the version another device uploaded
    /// (`StoreFetch.update`), and tells the host. Returns the content keys that landed; the others are
    /// offered again at the next sync. A book waits while it is in use, while this device's own copy of it
    /// is on its way up, while the files can't be fetched (offline, not downloaded, a costly network, no
    /// room), and while the library may not sync. A book with no package, or whose package this store does
    /// not track, has nothing to update: its key lands, so it is not asked about again.
    /// - Parameter mayDownload: whether the network allows the fetches now (`mayDownload(asked:)`).
    /// - Parameter repairing: the backup's pass over books whose recorded version missed its files.
    private func updateContents(
        _ updates: [SyncContentUpdate], host: any SyncLibraryHost, mayDownload: Bool, repairing: Bool = false
    ) async -> Set<SyncKey> {
        guard let engine else { return [] }
        // Replace only this pass's count. Either pass can finish while the other is waiting on a file.
        var shortOfRoom = 0
        defer {
            if self.engine === engine {
                if repairing { waitingForRoom.repairs = shortOfRoom }
                else { waitingForRoom.updates = shortOfRoom }
                let count = waitingForRoom.updates + waitingForRoom.repairs
                if status.updatesShortOfRoom != count { status.updatesShortOfRoom = count }
            }
        }
        guard !updates.isEmpty, let access, let storeID, let local, let dataDirectory else { return [] }
        let staging = local.stagingFolder
        let freeSpace = environment.freeSpace
        var landed = Set<SyncKey>()
        for update in updates {
            // The library is read anew for each book: the fetch before it took time.
            guard self.engine === engine, host.maySyncNow else { break }
            let key = SyncKey.book(update.bookID, .content)
            // Use the library's index. Filtering every book on the main actor for each file can
            // keep the reader waiting throughout a large batch of updates.
            guard let book = host.bookByID(update.bookID), !book.isFeedItem else { continue }
            let id = book.id
            // A book this device reloads from the web itself takes no other device's files (FR69): whatever
            // version the store still holds of it is from before it was scheduled.
            if book.staysOffSyncBackup {
                landed.insert(key)
                continue
            }
            guard mayReplaceFiles(of: id, with: engine), !booksUpdating.contains(id) else { continue }
            booksUpdating.insert(id)
            defer { booksUpdating.remove(id) }
            let package = host.syncPackage(of: book)
            guard package.isPackage else {
                landed.insert(key)
                continue
            }
            // An audiobook's index says what its files hold (tracks, times, chapters), the same on every device,
            // so it comes with them. A text book's text never does: this device reads the new file itself, from
            // its own old text, so every saved place moves by the words around it.
            let takesDerivedText = update.content.format.isAudio
            let lacksRoom = OSAllocatedUnfairLock(initialState: false)
            // Read for each book: the ones before it may have filled the disk (FU21).
            let mayFetch: @Sendable (Int64) -> Bool = { bytes in
                guard mayDownload else { return false }
                let fits = bytes <= freeSpace(dataDirectory) - StoreBackupBudget.reserve
                lacksRoom.withLock { $0 = !fits }
                return fits
            }
            // What the other books of its package open. Not that of one that takes the new file along with this book, as
            // `syncDidUpdateContent` has it do (B342).
            let sharing = host.library.booksInPackage(of: id)
            let opened = sharing.dropFirst().filter { other in
                update.content.format != book.format || other.format != book.format || other.fileInPackage != book.fileInPackage
            }.map(\.fileInPackage)
            // What every book of the package opens: none of them takes a file along with a book that has left it.
            let staying = sharing.map(\.fileInPackage)
            // Asked again once the files are here: the book may have been opened meanwhile.
            let mayReplace: @Sendable () async -> Bool = { [weak self] in
                await self?.mayReplaceFiles(of: id, with: engine) ?? false
            }
            do {
                var outcome = try await access.withFolder { root -> StoreUpdateOutcome in
                    let fetch = StoreFetch(folder: SyncFolder(root: root, access: access), storeID: storeID, staging: staging)
                    // With its pointer damaged, only the package's files tell which version it holds (FU80).
                    if StoreFetch.isPointerDamaged(in: package.url) {
                        try await fetch.mendPointer(
                            in: package.url, of: id, newest: update.content.manifest, mayFetch: mayFetch, mayReplace: mayReplace
                        )
                    }
                    // Two books can share a package, whose pointer names one of them. Once that one has left it, the
                    // other takes it over. Until then it waits, since the files are of the one that is named (B328).
                    if let pointer = StoreFetch.storedPointer(in: package.url), pointer.storeID == storeID, pointer.bookID != id {
                        guard await self.mayTakeOver(id, from: pointer.bookID) else { throw StoreFetch.UpdateDeferred() }
                        // TextMouth was stopped as a version of the former book came in. The rest of it comes first, as it
                        // would have with that book still here. Else this one went on with files of two versions. A
                        // version that can never be read isn't waited for, and the package is handed over as it is.
                        if pointer.arriving != nil, let former = await engine.contents()[pointer.bookID] {
                            do {
                                _ = try await fetch.update(
                                    package: package.url, to: former.manifest, takesDerivedText: former.format.isAudio,
                                    openedByOthers: staying, mayFetch: mayFetch, mayReplace: mayReplace
                                )
                            } catch SyncProblem.damaged, SyncProblem.laterVersion {}
                        }
                        let newest = update.content.manifest
                        var held = await engine.heldContents()[id]?.manifest
                        // Only where this device made the newest version does it vouch for the files here. Another's also
                        // counts as held where it came for a package without a pointer, and nobody looked at them.
                        if held == newest, await engine.writers(of: [key])[key] != engine.deviceID { held = nil }
                        try await fetch.handOver(
                            package.url, to: id, holding: held, newest: newest, mayFetch: mayFetch, mayReplace: mayReplace
                        )
                    }
                    return try await fetch.update(
                        package: package.url, to: update.content.manifest, takesDerivedText: takesDerivedText,
                        changesKind: takesDerivedText != book.format.isAudio,
                        source: book.bookFileURL.lastPathComponent, openedByOthers: opened, mayFetch: mayFetch, mayReplace: mayReplace
                    )
                }
                // Asked once more: Replace Existing can have put another package in its place as the files moved in. The
                // row must not take a file name from the old one, and the next sync brings this version to the new (B227).
                // A package that only moved to another folder keeps its name, and is up to date.
                guard self.engine === engine, let row = host.bookByID(id), row.tmbDirectoryName == book.tmbDirectoryName else { continue }
                // A stop before the library's save can leave a row behind its file. Checking a large file can
                // take long enough for a replacement to get this ID. Its checksum must stay its own (FU109).
                if !outcome.changedContent, row.md5Hash != update.content.md5Hash {
                    outcome.changedContent = await Self.isBehind(row, update.content)
                    guard self.engine === engine, let current = host.bookByID(id),
                          current.bookFileURL == row.bookFileURL, current.md5Hash == row.md5Hash else { continue }
                }
                host.syncDidUpdateContent(bookID: book.id, content: update.content, outcome: outcome)
                if outcome.keptBothFiles {
                    // A stop before the host was told leaves the notice due. At worst a failed write here
                    // lets the listener hear it again. It must not hold back an otherwise complete update.
                    let currentPackage = host.syncPackage(of: row).url
                    _ = await OffMainWork.run {
                        try? StoreFetch.reportedKeptFiles(in: currentPackage, bookID: id, storeID: storeID, manifest: update.content.manifest)
                    }
                    guard self.engine === engine else { break }
                }
                await noteTurned([book], with: engine, host: host)
                landed.insert(key)
            } catch SyncProblem.notASyncFolder {
                // No pointer: the copy here was never this store's, and stays as it is.
                landed.insert(key)
            } catch {
                if lacksRoom.withLock({ $0 }) { shortOfRoom += 1 }
                DiagnosticLog.event(.storage, "SYNC_RUN: a book another device changed keeps its files for now (\(type(of: error)))") // l10n: no (debug log text)
            }
        }
        return landed
    }

    /// Whether the package of the book `id`, whose pointer names `former`, is that book's to take over (B328): `former`
    /// uses it no longer, and of the books that do and that sync, `id` is the `heir`. A former book in a row that can't be
    /// read may use it still.
    private func mayTakeOver(_ id: UUID, from former: UUID) -> Bool {
        guard let host, let book = host.bookByID(id), !host.library.unreadableBookIDs.contains(former) else { return false }
        // While two books share a package, every sync asks. Then no other row is looked at.
        if let former = host.bookByID(former), host.syncPackage(of: former).url == host.syncPackage(of: book).url { return false }
        let packages = RemovalPackages(host.library)
        guard let key = packages.key(book) else { return false }
        let owners = host.library.books.filter { packages.key($0) == key }
        return !owners.contains { $0.id == former } && owners.filter { !$0.staysOffSyncBackup }.heir?.id == id
    }

    /// A stop after the final pointer was written can leave the library
    /// naming the previous recording. Verify the download before fixing it.
    nonisolated static func isBehind(_ book: Book, _ content: SyncContent) async -> Bool {
        let file = book.bookFileURL
        return await OffMainWork.run {
            guard FolderContents.isFolder(file) else { return (try? FileImportService.md5Hash(of: file)) == content.md5Hash }
            // A folder of tracks has an import checksum plus its saved
            // renders (FU126). The history alone cannot vouch for a local
            // edit, missing track or replacement made after the download.
            let package = book.tmbDirectory
            guard book.format.isAudio, content.format.isAudio, content.audioImportHash == book.audioTrackSourceHash,
                  let pointer = StoreFetch.pointer(in: package), pointer.bookID == book.id,
                  pointer.manifest == content.manifest, !pointer.setsBookAside,
                  let files = try? StoreBackup.files(of: package, source: book.fileInPackage) else { return false }
            let folder = book.fileInPackage + "/"
            let local = Set(files.lazy.map(\.path).filter { $0.hasPrefix(folder) })
            let downloaded = pointer.files.filter { $0.path.hasPrefix(folder) }
            guard !local.isEmpty, local == Set(downloaded.map(\.path)), downloaded.allSatisfy(\.onThisDevice),
                  let changed = try? StoreFetch.changedBookFiles(pointer, in: package), changed.isEmpty,
                  let edits = BookFileReading.editedTracks(in: book), edits.allSatisfy({ local.contains($0.path) }) else { return false }
            return BookFileReading.checksum(of: edits, in: book) == content.md5Hash
        }
    }

    // MARK: Another device's choice of how a book is read (FU25)

    /// Has the host carry out each reading choice in the merge, one at a time.
    /// Returns the keys that landed, and whether any book waits for a later sync. A value
    /// the host left alone (an import's guess for a book already read here, a file the value does not
    /// read) is not offered again in this run of the app, so no sync reads a book again for nothing.
    ///
    /// A sync comes every few minutes while a person reads, and each try reads the book's whole file. So a book that
    /// failed (B93) is due after ten minutes, then twenty, and so on up to a day, and at once with Sync Now, which `asked`
    /// says this is.
    private func applySharedValues(
        of application: SyncApplication, host: any SyncLibraryHost, asked: Bool
    ) async -> (landed: Set<SyncKey>, waiting: Bool) {
        var landed = Set<SyncKey>()
        var waiting = false
        for update in application.sharedValueUpdates where sharedValuesLeft[update.key] != update.value {
            guard status.isOn, host.maySyncNow else {
                waiting = true
                break
            }
            let failed = sharedValuesFailed[update.key].flatMap { $0.value == update.value ? $0 : nil }
            if let failed, !asked, environment.now() < failed.due {
                waiting = true
                continue
            }
            // A send during a download can already have recorded the listener's new choice (FU21).
            // Reading the book again with the earlier one would undo it.
            if let before = application.sharedValuesBefore[update.key], let row = host.bookByID(update.bookID),
               let choice = BookSharedValues.named(update.name), !SyncValueCoding.isSame(before, choice.value(row) ?? .null, for: update.key) {
                waiting = true
                continue
            }
            switch await host.syncApplySharedValue(update) {
            case .landed:
                landed.insert(update.key)
                sharedValuesFailed[update.key] = nil
            case .waits: waiting = true
            case .failed:
                let tries = (failed?.tries ?? 0) + 1
                sharedValuesFailed[update.key] = (update.value, tries, environment.now().addingTimeInterval(Self.pause(afterFailures: tries)))
                waiting = true
            case .left: sharedValuesLeft[update.key] = update.value
            }
        }
        return (landed, waiting)
    }

    /// Whether a sync's downloads may start now (FU27, `NetworkPathReport.allowsDownloads`). What Sync Now
    /// brings was asked for and uses any connection, even before the network has said what kind of path it
    /// is. Any other sync downloads only on a path that is neither costly nor unknown, except that this
    /// device's setting "Any connection" lets it use cellular data; Low Data Mode still holds it back.
    private func mayDownload(asked: Bool) -> Bool {
        let anyConnection = SyncPreferences.usesAnyConnection.read(from: environment.preferences)
        SyncActivity.setUsesAnyConnection(anyConnection)
        guard let lastPath else { return asked }
        return lastPath.allowsDownloads(asked: asked, anyConnection: anyConnection)
    }

    /// Whether the files of the book `id` may change now to another device's version (B37): it is free, and its own
    /// copy is neither queued for the backup nor on its way up. Asked before an update's fetch and again before
    /// its files move in, since a person may open the book while they arrive; a book in use keeps its files, as
    /// Replace Existing leaves a book in use alone, until a later sync.
    private func mayReplaceFiles(of id: UUID, with engine: SyncEngine) -> Bool {
        self.engine === engine && isFree(id) && awaitingUpload[id] == nil && !backupQueued.contains(id)
    }

    /// Whether sync is on, the library may sync, and the book `id` is not in use (open, edited, exported,
    /// transcribed, downloading), nor any other book with the same package, whose files are the same (B342).
    private func isFree(_ id: UUID) -> Bool {
        guard status.isOn, let host, host.maySyncNow, !host.isBookBusyForSync(id) else { return false }
        return !host.library.booksInPackage(of: id).dropFirst().contains { host.isBookBusyForSync($0.id) }
    }

    // MARK: Fetching a book

    /// Fetches the placeholder `package` from the store for `StoreBookStorage`, telling `progress` after each file.
    /// The fetch runs in the caller's task, and this returns or throws only once it has stopped. Cancelling the task
    /// stops it at once while it waits for a file to arrive; otherwise only after the file under way
    /// (`StoreFetch.fetch`): its copy, which gives up at `StoreFetch.perFile`, its check, and its move into the package.
    nonisolated static func fetch(_ package: BookPackage, progress: @escaping @Sendable (BookDownloadProgress) -> Void) async throws {
        try await SyncCenter.shared.fetchBook(package, progress: progress)
    }

    /// Removes `package`'s files from this device once the store holds them, proven (FR46), for `StoreBookStorage`.
    /// Throws a `SyncRemovalRefusal` when it cannot be proven, with the book as it was.
    nonisolated static func removeDownload(_ package: BookPackage, mayDownload: Bool) async throws {
        try await SyncCenter.shared.removeBookDownload(package, mayDownload: mayDownload)
    }

    /// Runs the removal in the sync folder, off the main actor: the files are hashed and read back there.
    ///
    /// Two books can share a package, whose pointer names one of them. Whichever of the two was asked for, the copy to
    /// prove is that one's, since the files are the same. Asked of the other's, the removal was refused for ever (B342).
    func removeBookDownload(_ package: BookPackage, mayDownload: Bool) async throws {
        guard let access, let storeID, let local else { throw SyncRemovalRefusal.folderUnreachable }
        // The library's last word, which the command or sweep set for this call (`FreeingCheck`).
        let lastLook = FreeingCheck.current
        // The backup's own state, on the main actor, before anything is read: a book it has not finished with stays.
        guard let engine = await readyEngine() else { throw SyncRemovalRefusal.folderUnreachable }
        let place = package.url
        let named = await OffMainWork.run { StoreFetch.storedPointer(in: place)?.bookID }
        let copied = bookCopied(in: package, named: named)
        let recorded = Set(await engine.contents().keys), awaiting = Set(awaitingUpload.keys)
        // Neither book's copy may be on its way: both are made of these files.
        if Set([package.bookID, copied]).contains(where: {
            Self.backupForbidsFreeing($0, queued: backupQueued, awaiting: awaiting, recordedContent: recorded)
        }) { throw SyncRemovalRefusal.notUploaded("backup") }
        do {
            _ = try await access.withFolder { root in
                var removal = StoreRemoval(folder: SyncFolder(root: root, access: access), storeID: storeID, staging: local.stagingFolder)
                removal.finalCheck = lastLook
                return try await removal.removeDownload(of: package.url, bookID: copied, mayDownload: mayDownload)
            }
        } catch SyncProblem.folderMissing {
            throw SyncRemovalRefusal.folderUnreachable
        }
    }

    /// The book whose copy in the sync folder holds the files of `package`: the one that its pointer names, `named`, where
    /// that one shares the package with the book that was asked for (B342). Else that book itself.
    private func bookCopied(in package: BookPackage, named: UUID?) -> UUID {
        guard let named, let host, host.library.booksInPackage(of: package.bookID).contains(where: { $0.id == named }) else {
            return package.bookID
        }
        return named
    }

    /// Fetches `package`'s missing files, telling `progress` after each. Changes made to its text by hand come with it, also
    /// those that an older TextMouth sent in the text alone, and the listener hears of ones that couldn't be brought (B275).
    ///
    /// The files come by the package's pointer. Where that names another book, which shares the package, the name that
    /// opens that one is no name for this book's row, which keeps its own (B342).
    func fetchBook(_ package: BookPackage, progress: @escaping @Sendable (BookDownloadProgress) -> Void) async throws {
        // A book to be fetched from its web address is the library's to fetch (FR69): the store holds no copy.
        if SyncPlaceholder.awaitsWebLoad(package.url) {
            guard let host else { throw SyncProblem.folderMissing }
            try await host.loadWebBookForSync(package.bookID)
            return
        }
        guard let access, let storeID, let local else { throw SyncProblem.folderMissing }
        let isNeverRead = host?.bookByID(package.bookID).map { !$0.format.isAudio && !$0.isPasswordProtected && $0.recordsNoReadingHere } ?? false
        let fetched = try await access.withFolder { root -> (contentPath: String?, missesEdit: Bool) in
            let fetch = StoreFetch(folder: SyncFolder(root: root, access: access), storeID: storeID, staging: local.stagingFolder)
            let contentPath = try await fetch.fetch(package: package.url) { files, bytes, totalFiles, totalBytes in
                progress(BookDownloadProgress(completedFiles: files, totalFiles: totalFiles, completedBytes: bytes, totalBytes: totalBytes))
            }
            // The book is here, whatever these looks come to.
            if isNeverRead { try? await fetch.bringEditInTextAlone(in: package.url) }
            let named = StoreFetch.storedPointer(in: package.url)?.bookID ?? package.bookID
            return (named == package.bookID ? contentPath : nil, (try? await fetch.missesEditedText(in: package.url)) ?? false)
        }
        host?.syncDidFetch(bookID: package.bookID, contentPath: fetched.contentPath)
        if fetched.missesEdit, let book = host?.bookByID(package.bookID) {
            environment.announce(SyncWording.missesEditedText(bookTitle: book.title))
        }
    }
}
