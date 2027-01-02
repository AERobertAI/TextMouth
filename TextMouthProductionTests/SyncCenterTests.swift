import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// A library host that holds an empty library and applies nothing.
@MainActor private final class StubHost: SyncLibraryHost {
    var library = Library()
    /// A test can finish a storage operation as the host answers the question.
    var checkSyncPermission: (@MainActor () -> Bool)?
    private var available = true
    var maySyncNow: Bool {
        get { checkSyncPermission?() ?? available }
        set { available = newValue }
    }
    var isLibraryMoving = false
    var appliedCount = 0
    var lastKept: Set<UUID>?
    /// The library the last merge was computed from, as the center handed it over.
    var lastStart: Library?
    /// Whether the host leaves every key alone, as a busy library does.
    var defersEverything = false
    /// A pause a test puts in the apply, to look at what happens while it runs.
    var pauseApply: (@MainActor () async -> Void)?
    /// What a test does as the center reads the library for a record, once it has looked whether it may.
    var whileRecording: (@MainActor () -> Void)?
    /// Optional catalogue and last waiting marks for an episode-only exchange.
    var syncFeedRecords: [UUID: FeedRecord] = [:]
    var waitingEpisodes: [SyncEpisode: SyncEpisodeState] = [:]
    /// The snapshot the center has finished recording, until Stop Syncing.
    var recordedFeeds: [UUID: FeedRecord]?
    func syncDidRecordFeeds(_ records: [UUID: FeedRecord]?) { recordedFeeds = records }
    var syncFeeds: [Feed]? {
        whileRecording?()
        return syncFeedRecords.isEmpty ? nil : syncFeedRecords.values.map(\.feed)
    }
    /// The lists of rules the host keeps (FR117).
    var syncRules = SyncRuleFiles()
    /// How often the center asked for the device's voices, and which it has.
    var voiceReads = 0
    var availableVoiceIDs: Set<String>? {
        voiceReads += 1
        return ["voice-1"]
    }
    /// The rows of books removed here whose files the host still has, and the books the last merge added.
    var removedRows: [Book] = []
    var lastAdded: Set<UUID> = []
    func returnRemovedBooks(_ ids: Set<UUID>) async -> Bool {
        let back = removedRows.filter { ids.contains($0.id) }
        removedRows.removeAll { ids.contains($0.id) }
        library.books += back
        return !back.isEmpty
    }
    /// Each time the center had this host look for lost packages: among which books, whether a person must have deleted
    /// them, and how many merges had been applied before.
    var lostPackageLooks: [(books: Set<UUID>, deletedInFinder: Bool, merges: Int)] = []
    func returnLostPackages(of contents: [UUID: SyncContent], storeID: UUID, staging: URL, deletedInFinder: Bool) async {
        lostPackageLooks.append((Set(contents.keys), deletedInFinder, appliedCount))
    }
    /// What another device's reading choice for a book comes to here, and how often the center gave the host one.
    var sharedValueOutcome = SyncSharedValueOutcome.landed
    var sharedValueTries = 0
    /// Whether a choice the host made in memory reached the library on disk.
    var savesRows = true

    /// Return the save result chosen for this run.
    func syncSaveRows() async -> Bool { savesRows }
    /// Without a save, neither library.json nor a book's own record has what the host holds.
    var syncUnsavedRecords: SyncUnsavedRecords {
        savesRows ? SyncUnsavedRecords() : SyncUnsavedRecords(index: true, books: Set(library.books.map(\.id)))
    }

    /// Carry out a reading choice in the row so the next recording can see it.
    func syncApplySharedValue(_ update: SyncSharedValueUpdate) async -> SyncSharedValueOutcome {
        sharedValueTries += 1
        if sharedValueOutcome == .landed, let choice = BookSharedValues.named(update.name) {
            library.edit(update.bookID) { _ = choice.set(update.value, &$0) }
        }
        return sharedValueOutcome
    }
    func applySync(_ application: SyncApplication, from start: Library) async -> Set<SyncKey> {
        appliedCount += 1
        lastStart = start
        lastAdded = application.addedBookIDs
        if let pauseApply { await pauseApply() }
        guard !defersEverything else { return [] }
        waitingEpisodes = application.feeds.waiting
        // Carry out the text rules so the next record finds them (FR117).
        for merged in application.rules.changed where merged.list == .text {
            syncRules.text = merged.textRules(keeping: syncRules.text ?? [])
        }
        return application.appliedKeys
    }
    func syncDidApply(keptBookIDs: Set<UUID>, mayDownload: Bool) { lastKept = keptBookIDs }
    /// The books in use now, whose files the center then leaves alone.
    var booksInUse: Set<UUID> = []
    func isBookBusyForSync(_ id: UUID) -> Bool { booksInUse.contains(id) }
}

/// The app's one sync (FR43): inert until a folder is chosen (R1), refusals
/// that name their reason (R6), set up, join, stop (which deletes nothing),
/// and what Sync Now says. Every folder is in the test's sandbox; the
/// location of a folder is a test's answer, so no iCloud Drive is touched.
@MainActor
final class SyncCenterTests: XCTestCase {
    override func tearDown() async throws {
        SyncActivity.reset()
        try await super.tearDown()
    }

    /// Collects what the center says aloud.
    private final class Spoken: @unchecked Sendable {
        // `@unchecked Sendable`: `lines` is read and changed only on the main actor, where every test and the center run.
        var lines: [String] = []
    }

    /// A center in a sandbox, with the answers a test chooses.
    private struct World {
        var center: SyncCenter
        var host: StubHost
        var dataDirectory: URL
        var parent: URL
        var preferences: UserDefaults
        var spoken: Spoken
    }

    /// The time of a center whose timers a test lets run. It stands still, and every sleep lasts, until `run(sleeps:)`:
    /// then that many sleeps are over at once, each moving the time on by its length. The sleep after them lasts again, so
    /// a timer that never waits can't run on, and a test that has seen it asked for knows that the center is at rest.
    private final class TimerClock: @unchecked Sendable {
        // `@unchecked Sendable`: what it holds is read and changed only under `lock`.
        private let lock = NSLock()
        private var time = Date(timeIntervalSince1970: 1_700_000_000)
        private var sleepsToSkip = 0
        private var asked: [TimeInterval] = []
        /// The time now.
        var now: Date { lock.withLock { time } }
        /// Moves the time on by `seconds`, with no sleep.
        func pass(_ seconds: TimeInterval) { lock.withLock { time += seconds } }
        /// How long each sleep asked for since `run(sleeps:)` was to last, in order.
        var sleeps: [TimeInterval] { lock.withLock { asked } }
        /// Lets the next `count` sleeps be over at once. Call it after what sets the center's timer anew, without a wait
        /// between the two: the timer replaced may not have reached its sleep yet, and is not counted then.
        func run(sleeps count: Int) {
            lock.withLock {
                sleepsToSkip = count
                asked = []
            }
        }
        /// Waits `seconds`, which are over at once while the clock runs. A timer goes to its sleep off the main thread, so
        /// one that was replaced in the meantime can come here late: it is cancelled, and asks for nothing.
        func sleep(_ seconds: TimeInterval) async throws {
            let isOver = try lock.withLock {
                try Task.checkCancellation()
                asked.append(seconds)
                guard sleepsToSkip > 0 else { return false }
                sleepsToSkip -= 1
                time += seconds
                return true
            }
            if !isOver { try await Task.sleep(for: .seconds(3600)) }
        }
    }

    /// What a test does each time a center gets its access to a sync folder: a join gets one to read the folder with, and
    /// then one to sync with, right before its engine opens.
    @MainActor private final class Accesses {
        var made = 0
        var whenMade: ((_ number: Int) -> Void)?
        /// A drive whose reads or writes the test can refuse, even when a bookmark would follow a moved folder.
        var drive: SyncTestDrive?
    }

    /// Makes a center whose library is at `library` and whose iCloud Drive folder is `drive`, by the answers of `locate`;
    /// its time stands still unless `clock` runs.
    private func makeWorld(
        library: StorageLocation = .local, folder: StorageLocation = .cloud(.iCloudDrive),
        isPhone: Bool = false, clock: TimerClock = TimerClock(), accesses: Accesses? = nil,
        renewedBookmark: @escaping @Sendable (Data) -> Data? = { _ in nil }
    ) throws -> World {
        let sandbox = try makeSandboxDirectory("sync-center")
        let dataDirectory = sandbox.appendingPathComponent("data", isDirectory: true)
        let parent = sandbox.appendingPathComponent("iCloud Drive", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let preferences = makeSandboxedPreferences("sync-center")
        let spoken = Spoken()
        let dataPath = dataDirectory.standardizedFileURL.path
        let environment = SyncCenterEnvironment(
            preferences: preferences, deviceName: "Test Mac", platform: "macos", appVersion: "0.6.0", isPhone: isPhone,
            makeAccess: { bookmark in
                accesses?.made += 1
                accesses?.whenMade?(accesses?.made ?? 0)
                if let drive = accesses?.drive { return drive }
                return PlainSyncFolderAccess(bookmark: bookmark)
            },
            locate: { $0.standardizedFileURL.path.hasPrefix(dataPath) ? library : folder },
            makeBookmark: { DataDirectoryPreferences.makeBookmark(of: $0) },
            reachability: .online, now: { clock.now },
            sleep: { try await clock.sleep($0) },
            announce: { spoken.lines.append($0) },
            freeSpace: { _ in 100_000_000_000 },
            pauseWhileJoining: { _ in },
            renewedBookmark: renewedBookmark
        )
        return World(center: SyncCenter(environment: environment), host: StubHost(), dataDirectory: dataDirectory, parent: parent, preferences: preferences, spoken: spoken)
    }

    // MARK: - Inert until set up (R1)

    /// Before a folder is chosen: off, no file or folder made, and a moment does nothing.
    func testInertUntilSetUp() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        world.center.moment(.launch)
        world.center.libraryDidChange()
        world.center.syncNow()
        XCTAssertFalse(world.center.status.isOn)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.dataDirectory.path), [], "no Sync folder, nothing")
        XCTAssertTrue(world.spoken.lines.isEmpty)
        XCTAssertEqual(world.host.appliedCount, 0)
    }

    // MARK: - Refusals (R6)

    /// A library kept in a cloud folder is refused, in the words the section speaks.
    func testALibraryInTheCloudIsRefused() async throws {
        let world = try makeWorld(library: .cloud(.iCloudDrive))
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        do {
            try await world.center.setUp(in: world.parent)
            XCTFail("refused")
        } catch { XCTAssertEqual(error as? SyncProblem, .libraryNotLocal) }
        XCTAssertFalse(world.center.status.isOn)
        XCTAssertNil(SyncPreferences.storeID.read(from: world.preferences))
    }

    /// A folder outside iCloud Drive is refused.
    func testAFolderOutsideICloudDriveIsRefused() async throws {
        let world = try makeWorld(folder: .local)
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        do {
            try await world.center.setUp(in: world.parent)
            XCTFail("refused")
        } catch { XCTAssertEqual(error as? SyncProblem, .notInICloudDrive) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.parent.path), [], "no folder made")
    }

    // MARK: - Set up, join, stop

    /// Set Up Sync makes the folder and its store, joins it, and syncs once.
    func testSetUpMakesTheFolderAndJoinsIt() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        let folder = world.parent.appendingPathComponent("TextMouth Sync")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("store.json").path))
        XCTAssertTrue(world.center.status.isOn)
        XCTAssertNotNil(SyncPreferences.bookmark.read(from: world.preferences))
        XCTAssertNotNil(SyncPreferences.storeID.read(from: world.preferences))
        // The first run publishes this device.
        let deviceFolder = folder.appendingPathComponent("Devices", isDirectory: true)
        await world.center.waitUntilIdle()
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: deviceFolder.path))?.count, 1)
        XCTAssertFalse(world.center.status.isSyncing)
    }

    /// A second Set Up Sync into the same parent is refused (the folder is already there).
    func testSetUpTwiceIsRefused() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        world.center.stop()
        do {
            try await world.center.setUp(in: world.parent)
            XCTFail("refused")
        } catch { XCTAssertEqual(error as? SyncProblem, .exists) }
    }

    #if os(macOS)
    /// How big `makeSyncedSettings()` makes the settings.
    private static let settingsSize = NSSize(width: 600, height: 500)

    /// A world whose sync is on and has run, with Storage settings' section of it. Doesn't suspend.
    private func makeSyncedSettings() throws -> (world: World, settings: some View) {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        // Until the first sync has ended. Sync is on, and not yet syncing, while its engine still opens: a test that began
        // then stopped the sync inside `setUp`, which threw `folderMissing`.
        let hasRun = expectation(description: "Sync was set up and has run")
        Task {
            do { try await world.center.setUp(in: world.parent) } catch { XCTFail("Sync wasn't set up: \(error)") }
            await world.center.waitUntilIdle()
            hasRun.fulfill()
        }
        wait(for: [hasRun], timeout: 10)
        XCTAssertTrue(world.center.status.isOn, "Sync never came on")
        let settings = Form {
            SyncSettingsSection(center: world.center, model: SyncSettingsModel(stop: { world.center.stop() }))
        }
        return (world, settings.frame(width: Self.settingsSize.width, height: Self.settingsSize.height))
    }

    /// The identifiers of what VoiceOver has been asked for since `recordRequests(isFront:)`.
    private var asked: [String] = []

    /// Records what the app asks VoiceOver for, in place of asking, as if VoiceOver ran and each window that `isFront` accepts were in front.
    private func recordRequests(isFront: @escaping @MainActor (NSWindow) -> Bool) {
        let (runs, front, mover) = (VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront, VoiceOverLanding.mover)
        addTeardownBlock { @MainActor in
            (VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront, VoiceOverLanding.mover) = (runs, front, mover)
        }
        VoiceOverLanding.voiceOverRuns = { true }
        VoiceOverLanding.isFront = isFront
        asked = []
        VoiceOverLanding.mover = { [weak self] target, _ in
            self?.asked.append((target as AnyObject).accessibilityIdentifier?() ?? "no identifier")
        }
    }

    /// Storage settings' Stop Syncing… asks in an alert first. There Escape and Return both leave sync on, and only Stop
    /// Syncing turns it off (B183). Then, and only then, VoiceOver is asked for the status line, once the alert has gone (B243).
    /// The test doesn't suspend: the window is looked at between turns of the run loop.
    func testOnlyStopSyncingStopsTheSyncFromItsQuestion() throws {
        let (world, settings) = try makeSyncedSettings()
        recordRequests(isFront: { $0.attachedSheet == nil })
        /// The section's button, as VoiceOver finds it.
        @MainActor func stopButton(in hostingView: NSView) -> AccessibleControl? {
            accessibleControls(in: hostingView).first { $0.label == SyncWording.stopTitle }
        }

        try withHostedView(settings, size: Self.settingsSize, until: { stopButton(in: $0) != nil }) { hostingView in
            try assertOnlyTheAnswerActs(
                "Stop Syncing", to: SyncWording.stopQuestion(isPhone: false), over: hostingView, isDone: { !world.center.status.isOn }
            ) {
                XCTAssertEqual(asked, [], "VoiceOver was asked though sync goes on")
                XCTAssertTrue(try XCTUnwrap(stopButton(in: hostingView)).element.accessibilityPerformPress())
            }
            XCTAssertTrue(waitUntil(timeout: 10) { !asked.isEmpty }, "VoiceOver wasn't asked for the status line")
            XCTAssertEqual(asked, [voiceOverFocusID])
        }
    }

    /// As sync stops, the buttons change under VoiceOver, and the app brings it to the status line, by a request of its own that names only that
    /// (B243). As Settings opens nothing takes it from where macOS puts it.
    func testVoiceOverIsBroughtToTheStatusLineAsSyncStops() throws {
        let (world, settings) = try makeSyncedSettings()
        recordRequests(isFront: { _ in true })

        try withHostedView(settings, size: Self.settingsSize, until: { !clientElements(in: $0).isEmpty }) { hostingView in
            let window = try XCTUnwrap(hostingView.window)
            XCTAssertNil(VoiceOverLanding.markedElement(in: window), "Nothing is asked for as the section opens")
            world.center.stop()
            // VoiceOver lands nowhere here, so the app waits as long as it does for a landing, and then asks.
            XCTAssertTrue(waitUntil(timeout: 10) { !asked.isEmpty }, "VoiceOver wasn't asked for the status line")
            XCTAssertEqual(asked, [voiceOverFocusID])
            let words = accessibilityElements(identified: voiceOverFocusID, in: hostingView).map { $0.accessibilityValue() as? String ?? "" }
            XCTAssertEqual(words.count, 1)
            XCTAssertTrue(words.first?.contains(SyncWording.statusOff) == true, "\(words)")
        }
    }
    #endif

    /// A library move ends by installing the sync again, for the library's new place. One that ends while a join reads the
    /// folder, or in the very moment the join opens its engine, takes nothing from it: the folder stays, and the library
    /// syncs from where it is now (B279).
    func testALibraryMoveThatEndsDuringAJoinKeepsTheFolder() async throws {
        for moment in [1, 2] {
            let accesses = Accesses()
            let world = try makeWorld(accesses: accesses)
            let folder = try SyncFolder.create(in: world.parent, creator: "Another Mac", version: "0.6.0", now: Date()).folder
            let moved = URL(fileURLWithPath: world.dataDirectory.path + " moved", isDirectory: true)
            try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
            world.center.install(host: world.host, dataDirectory: world.dataDirectory)
            accesses.whenMade = { number in
                guard number == moment else { return }
                Task { @MainActor in world.center.install(host: world.host, dataDirectory: moved) }
            }
            try await world.center.join(folder)
            await world.center.waitUntilIdle()
            try assertSyncs(world, from: moved, through: folder)
        }
    }

    /// A library move that begins in the moment the join opens its engine may have copied the data directory before the
    /// join wrote there: the join begins again at the new place (B279).
    func testALibraryMoveThatBeginsDuringAJoinKeepsTheFolder() async throws {
        let accesses = Accesses()
        let world = try makeWorld(accesses: accesses)
        let folder = try SyncFolder.create(in: world.parent, creator: "Another Mac", version: "0.6.0", now: Date()).folder
        let moved = URL(fileURLWithPath: world.dataDirectory.path + " moved", isDirectory: true)
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        accesses.whenMade = { number in
            guard number == 2 else { return }
            world.host.isLibraryMoving = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(200))
                world.host.isLibraryMoving = false
                world.center.install(host: world.host, dataDirectory: moved)
            }
        }
        try await world.center.join(folder)
        await world.center.waitUntilIdle()
        XCTAssertFalse(world.host.isLibraryMoving, "joined before the move ended")
        try assertSyncs(world, from: moved, through: folder)
    }

    /// A join chosen while the library is moving waits for the move, and writes nothing into the place that the library
    /// leaves: the copy may have passed it (B279).
    func testAJoinWaitsForALibraryMove() async throws {
        let world = try makeWorld()
        let folder = try SyncFolder.create(in: world.parent, creator: "Another Mac", version: "0.6.0", now: Date()).folder
        let moved = URL(fileURLWithPath: world.dataDirectory.path + " moved", isDirectory: true)
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        world.host.isLibraryMoving = true
        let join = Task { try await world.center.join(folder) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(world.center.status.isOn, "joined from the place the library leaves")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.dataDirectory.path), [])

        world.host.isLibraryMoving = false
        world.center.install(host: world.host, dataDirectory: moved)
        try await join.value
        await world.center.waitUntilIdle()
        try assertSyncs(world, from: moved, through: folder)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.dataDirectory.path), [])
    }

    /// Checks that `world` syncs its library at `dataDirectory` through `folder`, as one device, and still does once
    /// TextMouth is launched again.
    private func assertSyncs(_ world: World, from dataDirectory: URL, through folder: URL, line: UInt = #line) throws {
        XCTAssertTrue(world.center.status.isOn, "sync is off", line: line)
        XCTAssertNil(world.center.status.problem, line: line)
        XCTAssertNotNil(SyncPreferences.bookmark.read(from: world.preferences), "the folder was forgotten", line: line)
        let storeID = try XCTUnwrap(SyncPreferences.storeID.read(from: world.preferences), "the store was forgotten", line: line)
        let device = SyncLocalFiles(dataDirectory: dataDirectory, storeID: storeID).deviceURL
        XCTAssertTrue(FileManager.default.fileExists(atPath: device.path), "the next launch finds sync off", line: line)
        let devices = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Devices").path)
        XCTAssertEqual(devices.count, 1, line: line)
    }

    /// Joining a folder another device made uses its store; one with no store.json is not a sync folder.
    func testJoinNeedsAStore() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        let empty = world.parent.appendingPathComponent("Not Sync", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        // Join waits a bounded time for a store that has not arrived; the test's pause is instant, so the wait ends at once.
        try Data("{oops".utf8).write(to: empty.appendingPathComponent("store.json"))
        do {
            try await world.center.join(empty)
            XCTFail("not a sync folder")
        } catch { XCTAssertEqual(error as? SyncProblem, .notASyncFolder) }
        XCTAssertFalse(world.center.status.isOn)
    }

    /// Stop forgets the folder and deletes nothing: the folder and the device's own files stay.
    func testStopDeletesNothing() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        let folder = world.parent.appendingPathComponent("TextMouth Sync")
        await world.center.waitUntilIdle()
        world.center.stop()
        XCTAssertFalse(world.center.status.isOn)
        XCTAssertNil(SyncPreferences.bookmark.read(from: world.preferences))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("store.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: world.dataDirectory.appendingPathComponent("Sync").path))
    }

    /// A launch after a join picks the folder up again by itself.
    func testALaterLaunchRejoins() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        let second = SyncCenter(environment: SyncCenterEnvironment(
            preferences: world.preferences, deviceName: "Test Mac", platform: "macos", appVersion: "0.6.0", isPhone: false,
            makeAccess: { PlainSyncFolderAccess(bookmark: $0) }, locate: { _ in .local },
            makeBookmark: { _ in nil }, reachability: .online, now: { Date() },
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, announce: { _ in }, freeSpace: { _ in 100_000_000_000 }, pauseWhileJoining: { _ in }
        ))
        let host = StubHost()
        second.install(host: host, dataDirectory: world.dataDirectory)
        await second.waitUntilIdle()
        XCTAssertTrue(second.status.isOn)
        withExtendedLifetime(host) {}
    }

    /// A feed check cannot spend the entire background grant on a
    /// missing store. Sync Now still uses the ordinary limits.
    func testFeedExchangeReservesTimeForTheFeeds() {
        let limits = SyncCenter.readLimits(for: .feedRefresh)
        XCTAssertLessThan(limits.perFile + limits.perMoment, .seconds(5))
        XCTAssertEqual(SyncCenter.readLimits(for: .syncNow).perMoment, SyncReadLimits().perMoment)
    }

    /// A check after suspension reads pending changes without speaking.
    /// A manual refresh does not make a sync request.
    func testScheduledFeedRefreshMakesASilentExchange() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        world.spoken.lines = []
        let before = world.host.appliedCount
        world.center.applyAtNextSync()
        await world.center.beforeFeedCheck(.listener)
        XCTAssertEqual(world.host.appliedCount, before)
        await world.center.beforeFeedCheck(.scheduled)
        XCTAssertEqual(world.host.appliedCount, before + 1)
        XCTAssertTrue(world.spoken.lines.isEmpty)
    }

    // MARK: - Sync Now

    /// Sync Now says "Syncing." at once, then "Nothing new" when a run finds none.
    func testSyncNowAnnouncesItsOutcome() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        world.spoken.lines = []
        world.center.syncNow()
        XCTAssertEqual(world.spoken.lines.first, SyncWording.announceSyncing)
        try await waitUntil { world.spoken.lines.count >= 2 }
        XCTAssertEqual(world.spoken.lines, [SyncWording.announceSyncing, SyncWording.announceNothingNew])
    }

    /// While the host may not sync, a run does nothing and Sync Now says the state.
    func testNoRunWhileTheLibraryIsBusy() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        world.host.maySyncNow = false
        world.spoken.lines = []
        let before = world.host.appliedCount
        world.center.syncNow()
        try await waitUntil { world.spoken.lines.count >= 2 }
        XCTAssertEqual(world.host.appliedCount, before)
    }

    /// A change waits while the library may not sync, and its sync is tried once a minute: the timer sleeps between the
    /// tries however long that lasts, and the first try after it syncs (B102).
    func testASyncThatCannotBeginIsTriedOnceAMinute() async throws {
        let clock = TimerClock()
        let world = try makeWorld(clock: clock)
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        world.host.maySyncNow = false
        world.center.libraryDidChange()
        clock.run(sleeps: 5)
        try await waitUntil { clock.sleeps.count == 6 }
        XCTAssertEqual(clock.sleeps, [180, 60, 60, 60, 60, 60])

        // The library may sync again: the next try sends what waited, and then nothing is due for an hour.
        world.host.maySyncNow = true
        world.center.libraryDidChange()
        clock.run(sleeps: 1)
        try await waitUntil { clock.sleeps.count == 2 }
        XCTAssertEqual(clock.sleeps, [60, 3600])
        XCTAssertEqual(world.center.status.lastSynced, clock.now)
    }

    /// Keep on All Devices is stamped and shows in `keptBookIDs`.
    func testSetKeepShowsInTheKeptSet() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let book = UUID()
        world.center.setKeep(true, for: [book])
        try await waitUntil { world.center.keptBookIDs == [book] }
    }

    /// Keep on All Devices changes no library row. Quit can follow the command before its task even
    /// starts. Both that choice and the one made just after it must have reached the folder (B299).
    func testQuitJustAfterKeepOnAllDevicesSendsTheFinalChoice() async throws {
        let (world, _) = try await makeDriveWorld()
        let (other, folder) = try anotherDevice(in: world)
        let first = UUID(), second = UUID()
        world.center.setKeep(true, for: [first, second])
        world.center.setKeep(false, for: [second])
        let quit = world.center.quitWork()
        XCTAssertTrue(quit.isRunning())
        if quit.isRunning() { await QuitHold.end(quit) }
        _ = try await other.exchange(in: folder)
        let firstEntry = await other.entry(for: .book(first, .keep))
        let secondEntry = await other.entry(for: .book(second, .keep))
        XCTAssertEqual(firstEntry?.value, .bool(true))
        XCTAssertEqual(secondEntry?.value, .bool(false))
        XCTAssertFalse(quit.isRunning())
    }

    /// The app quits before the delayed recorder. Of three absent rows
    /// only one was deliberately removed. A failed operation must leave
    /// no receipt, and a restored row must be spared too (B136).
    func testRestartReplaysOnlyExplicitSuccessfulRemovals() async throws {
        let world = try makeWorld()
        let gone = SyncTestFixtures.book(), kept = SyncTestFixtures.book()
        let failed = SyncTestFixtures.book(), lost = SyncTestFixtures.book(), hidden = SyncTestFixtures.book()
        world.host.library = library([gone, kept, failed, lost, hidden])
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let files = SyncLocalFiles(dataDirectory: world.dataDirectory, storeID: try XCTUnwrap(world.center.storeID))
        try world.center.removing(gone.id, from: world.host) {
            XCTAssertEqual(try files.removalIDs().count, 1, "before the package moves")
        }
        XCTAssertThrowsError(try world.center.removing(failed.id, from: world.host) {
            throw CocoaError(.fileWriteNoPermission)
        })
        try world.center.removing(kept.id, from: world.host) {}
        XCTAssertEqual(try files.removalIDs().count, 2)
        try world.center.removing(hidden.id, from: world.host) {}
        let second = laterLaunch(world)
        world.host.library = library([kept])
        world.host.library.unreadableRows = [UnreadableLibraryRow(json: .object(["id": .string(hidden.id.uuidString)]))]
        second.install(host: world.host, dataDirectory: world.dataDirectory)
        await second.waitUntilIdle()
        XCTAssertEqual(try presence(of: gone, in: world), .null)
        for book in [kept, failed, lost, hidden] {
            XCTAssertEqual(try presence(of: book, in: world), .bool(true))
        }
        XCTAssertTrue(try files.removalIDs().isEmpty)
        world.host.library = library([])
        await second.recordNow()
        XCTAssertEqual(try presence(of: kept, in: world), .bool(true), "no stale request or inferred deletion")
    }

    /// No device may get a removal for either owner of a shared package,
    /// even when both went at once. A separate book in the batch still syncs.
    func testSharedPackageRemovalsStayLocalEvenAfterRecording() async throws {
        let world = try makeWorld()
        var book = SyncTestFixtures.book()
        book.tmbDirectoryName += ".tmb"
        let other = book.withID(UUID()), separate = SyncTestFixtures.book()
        let model = LibraryViewModel(initializeServices: false)
        model.library = library([book, other, separate, SyncTestFixtures.book()])
        world.host.library = model.library
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let files = SyncLocalFiles(dataDirectory: world.dataDirectory, storeID: try XCTUnwrap(world.center.storeID))
        let shared = RemovalPackages(model.library)
        for row in [book, other, separate] {
            try world.center.removing(row, from: world.host, shared: shared) {
                world.host.library.removeBook(id: row.id)
            }
        }
        XCTAssertEqual(try files.removalIDs().count, 1)
        await world.center.recordNow()
        XCTAssertEqual(try presence(of: separate, in: world), .null)
        for row in [book, other] {
            XCTAssertEqual(try presence(of: row, in: world), .bool(true))
        }
    }

    /// A book removed as the Library appears, while the launch still looks whether this library syncs, is removed on the
    /// other devices like any other. It got no receipt, so they kept it, and offered it to this device again (B228).
    func testARemovalRightAfterLaunchIsNoted() async throws {
        let world = try makeWorld()
        let gone = SyncTestFixtures.book(), kept = SyncTestFixtures.book()
        world.host.library = library([gone, kept])
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let files = SyncLocalFiles(dataDirectory: world.dataDirectory, storeID: try XCTUnwrap(world.center.storeID))

        let second = laterLaunch(world)
        second.install(host: world.host, dataDirectory: world.dataDirectory)
        XCTAssertFalse(second.status.isOn, "nothing has had the main thread since the launch")
        // The question must warn about the very receipt written below, before activation (B314).
        XCTAssertTrue(second.maySendRemovals(from: world.host))
        XCTAssertFalse(second.maySendRemovals(from: StubHost()))
        try second.removing(gone.id, from: world.host) { world.host.library = library([kept]) }
        XCTAssertEqual(try files.removalIDs().count, 1)
        await second.waitUntilIdle()
        XCTAssertTrue(second.maySendRemovals(from: world.host))
        XCTAssertEqual(try presence(of: gone, in: world), .null)
        XCTAssertEqual(try presence(of: kept, in: world), .bool(true))
        XCTAssertTrue(try files.removalIDs().isEmpty)
    }

    /// A launch that finds the library in a cloud folder never syncs (R6), and notes no removal once it has found that.
    func testARemovalInALibraryThatMayNotSyncIsNotNoted() async throws {
        let world = try makeWorld()
        let first = SyncTestFixtures.book()
        world.host.library = library([first])
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let files = SyncLocalFiles(dataDirectory: world.dataDirectory, storeID: try XCTUnwrap(world.center.storeID))

        let second = laterLaunch(world, library: .cloud(.iCloudDrive))
        second.install(host: world.host, dataDirectory: world.dataDirectory)
        await second.waitUntilIdle()
        XCTAssertFalse(second.status.isOn)
        XCTAssertFalse(second.maySendRemovals(from: world.host))
        try second.removing(first.id, from: world.host) {}
        XCTAssertTrue(try files.removalIDs().isEmpty)
    }

    /// An offline launch (the folder lost), and more moments after it, never record a book missing at launch as removed (R7).
    func testAnOfflineLaunchNeverRemovesWhatWasMissing() async throws {
        let world = try makeWorld()
        let book = SyncTestFixtures.book()
        world.host.library = SyncTestFixtures.library(books: [book])
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()

        // The next launch, with the folder lost and the book gone from the library.
        let storeID = try XCTUnwrap(world.center.storeID)
        let lost = SyncTestDrive(root: world.parent.appendingPathComponent("TextMouth Sync", isDirectory: true))
        lost.setFolderLost(true)
        let second = SyncCenter(environment: SyncCenterEnvironment(
            preferences: world.preferences, deviceName: "Test Mac", platform: "macos", appVersion: "0.6.0", isPhone: false,
            makeAccess: { _ in lost }, locate: { _ in .local }, makeBookmark: { _ in nil }, reachability: .online,
            now: { Date() }, sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, announce: { _ in },
            freeSpace: { _ in 100_000_000_000 }, pauseWhileJoining: { _ in }
        ))
        let emptyHost = StubHost()
        second.install(host: emptyHost, dataDirectory: world.dataDirectory)
        await second.waitUntilIdle()
        second.moment(.active)
        await second.waitUntilIdle()
        second.moment(.hourly)
        await second.waitUntilIdle()
        XCTAssertEqual(second.status.problem, .folderMissing)

        let files = SyncLocalFiles(syncFolder: world.dataDirectory.appendingPathComponent("Sync", isDirectory: true), storeID: storeID)
        let presence = files.loadRegisters().entries[.book(book.id, .presence)]
        XCTAssertEqual(presence?.value, .bool(true), "the book is not marked removed")
        withExtendedLifetime(emptyHost) {}
    }

    /// A bookmark the system found stale is replaced by the renewed one, in the preferences, at the next run.
    func testAStaleBookmarkIsRenewedAndKept() async throws {
        let renewed = Renewal()
        let world = try makeWorld(renewedBookmark: { _ in renewed.next() })
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let folder = world.parent.appendingPathComponent("TextMouth Sync", isDirectory: true)
        let fresh = try XCTUnwrap(DataDirectoryPreferences.makeBookmark(of: folder))
        renewed.offer(fresh)
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertEqual(SyncPreferences.bookmark.read(from: world.preferences), fresh)
        XCTAssertNil(world.center.status.problem, "the renewed bookmark still finds the folder")
    }

    // MARK: - Recording (review items 1, 3, 4, 5)

    /// A book, as a one-book library.
    private func library(_ books: [Book]) -> Library { SyncTestFixtures.library(books: books) }

    /// What the registers on disk say about a book's presence: nil when nothing was recorded.
    private func presence(of book: Book, in world: World) throws -> JSONValue? {
        let storeID = try XCTUnwrap(SyncPreferences.storeID.read(from: world.preferences))
        let files = SyncLocalFiles(syncFolder: world.dataDirectory.appendingPathComponent("Sync", isDirectory: true), storeID: storeID)
        return files.loadRegisters().entries[.book(book.id, .presence)]?.value
    }

    /// While the library may not sync (index recovery), nothing is recorded.
    func testNothingIsRecordedWhileTheLibraryMayNotSync() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let book = SyncTestFixtures.book()
        world.host.library = library([book])
        world.host.maySyncNow = false
        await world.center.recordNow()
        XCTAssertNil(try presence(of: book, in: world), "not recorded while the library may not sync")
        XCTAssertFalse(world.center.isRecordingScheduled, "the end of recovery wakes the recorder")
        world.host.maySyncNow = true
        world.center.libraryWasReadAgain()
        await world.center.waitUntilIdle()
        XCTAssertEqual(try presence(of: book, in: world), .bool(true))
    }

    /// A folder edit can finish without another library change. Its release is enough.
    func testARecordingHeldForAStorageOperationRunsOnRelease() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let hold = try StorageBoundary.shared.holdWork(for: .movingBooksBetweenFolders)
        world.host.maySyncNow = false
        var resumed = false
        world.host.whileRecording = { resumed = true }
        await world.center.recordNow()
        XCTAssertTrue(world.center.isRecordingScheduled)
        XCTAssertFalse(resumed)
        world.host.maySyncNow = true
        hold.release()
        try await waitUntil { resumed }
        XCTAssertFalse(world.center.isRecordingScheduled)
    }

    /// The host saw the hold, but the operation released it before the
    /// recorder could register a wait. No further edit wakes it.
    func testAReleaseAsTheHostAnswersDoesNotLoseTheRecording() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let boundary = StorageBoundary.shared
        let hold = try boundary.holdWork(for: .movingBooksBetweenFolders)
        defer { hold.release() }
        world.host.checkSyncPermission = {
            let allowed = boundary.heldFor == nil
            hold.release()
            return allowed
        }
        var resumed = false
        world.host.whileRecording = { resumed = true }
        await world.center.recordNow()
        XCTAssertNil(boundary.heldFor)
        // The scheduled task clears its wait before it opens the engine.
        // Only the host's callback says that recording actually resumed.
        try await waitUntil { resumed }
        XCTAssertFalse(world.center.isRecordingScheduled)
    }

    /// While a merge is applied, a record is put off: the library's change then is the merge's, not the person's.
    func testNothingIsRecordedWhileAMergeIsApplied() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let book = SyncTestFixtures.book()
        let center = world.center
        let host = world.host
        var recordedDuring: JSONValue?
        host.pauseApply = { [self] in
            host.library = library([book])
            await center.recordNow()
            recordedDuring = try? presence(of: book, in: world)
        }
        center.applyAtNextSync()
        center.moment(.active)
        await center.waitUntilIdle()
        XCTAssertNil(recordedDuring, "put off while the merge was applied")
    }

    /// A local deletion must reach the waiting marks even if the other
    /// device sends nothing before the catalogue forgets the old listing.
    func testAnOutgoingEpisodeDeletionWaitsForRelistingWithoutAnotherWriter() async throws {
        let world = try makeWorld()
        let center = world.center, host = world.host
        let folder = BookFolder(name: "Show")
        let date = Date(timeIntervalSince1970: 20)
        let feed = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.org/items")), folderID: folder.id,
                        subscribedDate: Date(timeIntervalSince1970: 1))
        var item = FeedItem(id: "episode", title: "Report", firstSeen: feed.subscribedDate)
        let episode = SyncEpisode(feedID: feed.id, itemID: item.id)
        host.library.folders = [folder]
        host.syncFeedRecords = [feed.id: FeedRecord(feed: feed, items: [item])]
        center.install(host: host, dataDirectory: world.dataDirectory)
        try await center.setUp(in: world.parent)
        await center.waitUntilIdle()
        center.moment(.active)
        await center.waitUntilIdle()
        XCTAssertNil(host.waitingEpisodes[episode])

        item.deletedDate = date
        host.syncFeedRecords[feed.id] = FeedRecord(feed: feed, items: [item])
        await center.recordNow()
        XCTAssertEqual(host.recordedFeeds?[feed.id]?.item(item.id)?.deletedDate, date)
        center.moment(.active)
        await center.waitUntilIdle()
        XCTAssertEqual(host.waitingEpisodes[episode]?.mark, .deleted(date))
        let count = host.appliedCount
        center.moment(.active)
        await center.waitUntilIdle()
        XCTAssertEqual(host.appliedCount, count, "A recorded deletion needs only one extra apply")
        center.stop()
        XCTAssertNil(host.recordedFeeds)
    }

    /// The host asks for the merge again while one is still being applied, as when it finds just then that a row hid a new
    /// book (B269). The end of that apply forgot it. The next sync makes the merge, and the one after it has none to make.
    func testAMergeAskedForDuringAnApplyIsMadeByTheNextSync() async throws {
        let world = try makeWorld()
        let center = world.center, host = world.host
        center.install(host: host, dataDirectory: world.dataDirectory)
        try await center.setUp(in: world.parent)
        await center.waitUntilIdle()
        host.pauseApply = { [weak center] in center?.applyAtNextSync() }
        center.applyAtNextSync()
        center.moment(.active)
        await center.waitUntilIdle()
        host.pauseApply = nil
        let applied = host.appliedCount

        center.moment(.active)
        await center.waitUntilIdle()
        XCTAssertEqual(host.appliedCount, applied + 1)
        center.moment(.active)
        await center.waitUntilIdle()
        XCTAssertEqual(host.appliedCount, applied + 1, "a merge was made that nobody asked for")
    }

    /// What the listener changes while a merge is applied is recorded once the merge is in, though nothing changes
    /// after it and no sync runs: the library's own notice is enough.
    func testAChangeMadeWhileAMergeIsAppliedIsRecordedAfterIt() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let book = SyncTestFixtures.book()
        let center = world.center, host = world.host
        host.pauseApply = { [self] in
            host.library = library([book])
            center.libraryDidChange()
        }
        center.applyAtNextSync()
        center.moment(.active)
        await center.waitUntilIdle()
        XCTAssertNil(try presence(of: book, in: world), "not while the merge is applied")
        // The recorder waits two seconds after a change; a loaded machine gets longer.
        let deadline = ContinuousClock.now + .seconds(30)
        while try presence(of: book, in: world) == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(try presence(of: book, in: world), .bool(true))
    }

    /// The host is handed the library that was recorded, and a deferred key is applied at the next sync.
    func testTheHostGetsTheRecordedLibraryAndDeferredKeysAreAppliedAgain() async throws {
        let world = try makeWorld()
        let book = SyncTestFixtures.book()
        world.host.library = library([book])
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        world.host.defersEverything = true
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.host.lastStart, world.host.library, "the start is the library that was recorded")
        XCTAssertEqual(try presence(of: book, in: world), .bool(true), "and it was recorded before the merge was computed")
        // The host left keys alone (here every key); the next sync applies again although nothing new came.
        let before = world.host.appliedCount
        world.host.defersEverything = false
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertGreaterThan(world.host.appliedCount, before)
        // Nothing was left alone this time: the following sync does not apply.
        let settled = world.host.appliedCount
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.host.appliedCount, settled)
    }

    /// A book that could not be read again with another device's choice is tried again after ten minutes, then after
    /// twenty, however many syncs come between, since each try reads its whole file (B93). Sync Now tries it at once.
    func testABookThatCannotBeReadAgainIsTriedLessAndLess() async throws {
        let clock = TimerClock()
        let world = try makeWorld(clock: clock)
        var book = SyncTestFixtures.book()
        world.host.library = library([book])
        world.host.sharedValueOutcome = .failed
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        book.textEncodingRecord = TextEncodingRecord(identifier: "koi8-r", source: .chosen)
        let (other, folder) = try anotherDevice(in: world)
        try await other.record(library: library([book]))
        _ = try await other.exchange(in: folder)

        /// How often the host is asked in a sync `minutes` after the last one.
        func tries(after minutes: TimeInterval, _ reason: SyncReason = .active) async -> Int {
            let before = world.host.sharedValueTries
            clock.pass(minutes * 60)
            world.center.moment(reason)
            await world.center.waitUntilIdle()
            return world.host.sharedValueTries - before
        }
        // Due at once, then 10 minutes after minute 1, then 20 after minute 12.
        var made: [Int] = []
        for minutes: TimeInterval in [1, 3, 8, 3, 18] { made.append(await tries(after: minutes)) }
        XCTAssertEqual(made, [1, 0, 1, 0, 1])
        let asked = await tries(after: 1, .syncNow)
        XCTAssertEqual(asked, 1)
    }

    /// After a failed library save the recorder can run again before the app is stopped. A remote reading
    /// choice held in memory alone must not go back out as a choice made here (FU109).
    func testAnUnsavedReadingChoiceIsNotSentBack() async throws {
        var book = SyncTestFixtures.book()
        let (world, _) = try await makeDriveWorld(books: [book])
        let files = SyncLocalFiles(dataDirectory: world.dataDirectory, storeID: try XCTUnwrap(world.center.storeID))
        let key = SyncKey.bookValue(book.id, name: BookSharedValues.textEncoding.name)
        let saved = files.loadBaseline().values[key]
        let (other, folder) = try anotherDevice(in: world)
        book.textEncodingRecord = TextEncodingRecord(identifier: "koi8-r", source: .chosen)
        try await other.record(library: library([book]))
        _ = try await other.exchange(in: folder)

        world.host.savesRows = false
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.host.library.books.first?.textEncodingRecord, book.textEncodingRecord)
        XCTAssertEqual(files.loadBaseline().values[key], saved)
        await world.center.recordNow()
        XCTAssertEqual(files.loadBaseline().values[key], saved, "a recording cannot vouch for a failed save")
        XCTAssertEqual(world.center.status.pendingChanges, 0)
    }

    /// Removals held back are reported in the status, and Sync Now, chosen while they are held, sends them.
    func testHeldRemovalsAreReportedAndSyncNowSendsThem() async throws {
        let world = try makeWorld()
        let books = (0..<6).map { _ in SyncTestFixtures.book() }
        world.host.library = library(books)
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        XCTAssertEqual(try presence(of: books[0], in: world), .bool(true))

        // The listener asks to remove every book.
        for book in books { try world.center.removing(book.id, from: world.host) {} }
        world.host.library = library([])
        await world.center.recordNow()
        XCTAssertEqual(world.center.status.heldRemovals, 6)
        XCTAssertEqual(world.spoken.lines.last, SyncWording.heldRemovals(books: 6, device: SyncWording.thisDevice(isPhone: false)))
        XCTAssertEqual(try presence(of: books[0], in: world), .bool(true), "nothing was sent")

        // Sync Now, chosen while they are held, is the person's word.
        world.center.syncNow()
        await world.center.waitUntilIdle()
        XCTAssertEqual(try presence(of: books[0], in: world), .null)
        XCTAssertEqual(world.center.status.heldRemovals, 0)
    }

    /// A phone whose clock is days ahead asked to keep a book before the Mac confirmed removing it. Sync Now is the
    /// listener's later choice, even if this is the Mac's first chance to read the phone's entry (FU109).
    func testAConfirmedRemovalFollowsTheOtherDevicesUnseenChoice() async throws {
        let books = (0..<6).map { _ in SyncTestFixtures.book() }
        let first = try XCTUnwrap(books.first)
        let (world, _) = try await makeDriveWorld(books: books)
        let ahead = TimerClock().now.addingTimeInterval(3 * 86_400)
        let (other, folder) = try anotherDevice(in: world, now: { ahead })
        _ = try await other.exchange(in: folder)

        for book in books { try world.center.removing(book.id, from: world.host) {} }
        world.host.library = library([])
        await world.center.recordNow()
        XCTAssertEqual(world.center.status.heldRemovals, books.count)
        try await other.recordKeep(true, for: [first.id])
        _ = try await other.exchange(in: folder)

        world.center.syncNow()
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.center.status.heldRemovals, 0)
        _ = try await other.exchange(in: folder)
        let heard = await other.entry(for: .book(first.id, .presence))
        let kept = await other.entry(for: .book(first.id, .keep))
        let removal = try XCTUnwrap(heard), choice = try XCTUnwrap(kept)
        XCTAssertEqual(removal.value, .null)
        XCTAssertEqual(choice.value, .bool(true))
        XCTAssertFalse(choice.bringsBack(from: removal))
    }

    /// A folder that could not be read gives no assurance about the other devices' stamps. A later automatic sync
    /// can't spend that failed confirmation. A second batch removed during the next Sync Now needs its own answer.
    func testOnlyTheBatchConfirmedBeforeACompleteReadGoesOut() async throws {
        // The reader can run out of time before it even gets to the other device's folder.
        var cutShort = SyncExchangeResult()
        cutShort.read.ranOutOfTime = true
        XCTAssertEqual(SyncCenter.problem(of: cutShort), .folderBusy)

        let count = SyncEngine.massRemovalLimit + 1
        let first = (0..<count).map { _ in SyncTestFixtures.book() }
        let later = (0..<count).map { _ in SyncTestFixtures.book() }
        let (world, drive) = try await makeDriveWorld(books: first + later)
        for book in first { try world.center.removing(book.id, from: world.host) {} }
        world.host.library = library(later)
        await world.center.recordNow()

        drive.setFolderLost(true)
        world.center.syncNow()
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.center.status.problem, .folderMissing)
        XCTAssertEqual(world.spoken.lines.last, SyncWording.statusFolderMissing(device: SyncWording.thisDevice(isPhone: false)))
        drive.setFolderLost(false)
        // A device file tells which changes should be here, including one the folder does not yet list.
        let (other, folder) = try anotherDevice(in: world)
        _ = try await other.exchange(in: folder)
        drive.setBusy(SyncNames.deviceFile)
        world.center.syncNow()
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.spoken.lines.last, SyncWording.folderBusy, "the folder was busy when the listener tried Sync Now")
        XCTAssertEqual(world.center.status.heldRemovals, count)
        drive.setBusy(SyncNames.deviceFile, false)
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.center.status.heldRemovals, count)
        XCTAssertEqual(try presence(of: XCTUnwrap(first.first), in: world), .bool(true))

        drive.atNextRead(of: SyncNames.storeFile) { [self] in
            do {
                for book in later { try world.center.removing(book.id, from: world.host) {} }
                world.host.library = library([])
                await world.center.recordNow()
                XCTAssertEqual(world.center.status.heldRemovals, count * 2)
            } catch {
                XCTFail("Could not make the second batch: \(error)")
            }
        }
        world.center.syncNow()
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.center.status.heldRemovals, count)
        XCTAssertEqual(try presence(of: XCTUnwrap(first.first), in: world), .null)
        XCTAssertEqual(try presence(of: XCTUnwrap(later.first), in: world), .bool(true))
    }

    /// The status says that a list this version can't read isn't syncing, until the list can be read (B134).
    func testTheStatusFollowsWhatCantBeRead() async throws {
        let world = try makeWorld()
        world.host.library = library([SyncTestFixtures.book()])
        world.host.library.readingList.unreadable.fields["continuation"] = .string("later")
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.center.status.unreadable, SyncUnreadableParts(readingList: true))

        world.host.library.readingList.unreadable = UnreadableFields()
        await world.center.recordNow()
        XCTAssertEqual(world.center.status.unreadable, SyncUnreadableParts())
    }

    /// A batch held back, and never confirmed, is taken back by leaving the store: joined again, it puts the books back.
    func testJoiningAgainPutsHeldBooksBack() async throws {
        let world = try makeWorld()
        let books = (0..<6).map { _ in SyncTestFixtures.book() }
        world.host.library = library(books)
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        // Their files are backed up by another device, so the store can give them back.
        let (other, folder) = try anotherDevice(in: world)
        _ = try await other.exchange(in: folder)
        for book in books { try await other.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
        _ = try await other.exchange(in: folder)

        for book in books { try world.center.removing(book.id, from: world.host) {} }
        world.host.library = library([])
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.center.status.heldRemovals, 6)
        XCTAssertTrue(world.host.lastAdded.isEmpty, "held, they stay away")

        world.center.stop()
        try await world.center.join(world.parent.appendingPathComponent("TextMouth Sync", isDirectory: true))
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.host.lastAdded, Set(books.map(\.id)))
        XCTAssertEqual(world.center.status.heldRemovals, 0)
        XCTAssertEqual(try presence(of: books[0], in: world), .bool(true))
    }

    /// A record that fails during the apply does not leave recording off for good.
    func testARecordThatFailsDoesNotLeaveRecordingOff() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let storeID = try XCTUnwrap(SyncPreferences.storeID.read(from: world.preferences))
        let own = SyncLocalFiles(syncFolder: world.dataDirectory.appendingPathComponent("Sync", isDirectory: true), storeID: storeID)

        // The device's folder cannot be written: the record in the apply throws.
        // Restored however the test ends, so the sandbox can be cleared.
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: own.outboxFolder.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: own.outboxFolder.path)
        let book = SyncTestFixtures.book()
        world.host.library = library([book])
        world.center.libraryDidChange()
        world.center.applyAtNextSync()
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: own.outboxFolder.path)

        // If the listener now quits, the place has not even reached the outbox. Give recording another
        // chance while the disk is writable, as for a copy refused by the sync folder (B299).
        let quit = world.center.quitWork()
        XCTAssertTrue(quit.isRunning())
        if quit.isRunning() { await QuitHold.end(quit) }
        XCTAssertEqual(try presence(of: book, in: world), .bool(true), "recording works again")
        XCTAssertFalse(quit.isRunning())
    }

    // MARK: - A folder in a trash (sync-iphone review item 10)

    /// A folder that was deleted in Files or Finder, and is in a trash, is not a place to set up or join.
    func testAFolderInATrashIsRefused() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        let trashed = world.parent.deletingLastPathComponent().appendingPathComponent(".Trash/Drive", isDirectory: true)
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)
        do {
            try await world.center.setUp(in: trashed)
            XCTFail("a folder in a trash")
        } catch { XCTAssertEqual(error as? SyncProblem, .notInICloudDrive) }
    }

    /// An override of the renewal that is set after the center was built is the one used.
    func testARenewalOverrideSetLaterIsUsed() async throws {
        let original = SyncFolderAccessFactory.renewedBookmark
        addTeardownBlock { SyncFolderAccessFactory.renewedBookmark = original }
        let world = try makeWorld(renewedBookmark: SyncCenterEnvironment.renewalThroughFactory)
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let folder = world.parent.appendingPathComponent("TextMouth Sync", isDirectory: true)
        let fresh = try XCTUnwrap(DataDirectoryPreferences.makeBookmark(of: folder))
        // Set after the center exists, as the iPhone's launch does.
        SyncFolderAccessFactory.renewedBookmark = { _ in fresh }
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertEqual(SyncPreferences.bookmark.read(from: world.preferences), fresh)
    }

    /// A Sync Now that ends early does not leave a confirmation behind: the removals are still held afterwards.
    func testASyncNowThatEndsEarlyConfirmsNothing() async throws {
        let world = try makeWorld()
        let books = (0..<6).map { _ in SyncTestFixtures.book() }
        world.host.library = library(books)
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        for book in books { try world.center.removing(book.id, from: world.host) {} }
        world.host.library = library([])
        await world.center.recordNow()
        XCTAssertEqual(world.center.status.heldRemovals, 6)

        // Sync Now while the library may not sync: the run ends at once.
        world.host.maySyncNow = false
        world.center.syncNow()
        await world.center.waitUntilIdle()
        world.host.maySyncNow = true
        await world.center.recordNow()
        XCTAssertEqual(world.center.status.heldRemovals, 6, "nothing was confirmed")
        XCTAssertEqual(try presence(of: books[0], in: world), .bool(true))
    }

    // MARK: - Installing again (sync-mac review item 9)

    /// A second center over the same preferences, as a later launch is.
    private func laterLaunch(_ world: World, library: StorageLocation = .local) -> SyncCenter {
        SyncCenter(environment: SyncCenterEnvironment(
            preferences: world.preferences, deviceName: "Test Mac", platform: "macos", appVersion: "0.6.0", isPhone: false,
            makeAccess: { PlainSyncFolderAccess(bookmark: $0) }, locate: { _ in library },
            makeBookmark: { _ in nil }, reachability: .online, now: { Date() },
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, announce: { _ in }, freeSpace: { _ in 100_000_000_000 },
            pauseWhileJoining: { _ in }
        ))
    }

    /// A library opened later, whose data directory holds none of this store's files, never joins the store.
    func testAnotherLibraryNeverJoinsTheStore() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let other = try makeSandboxDirectory("sync-center-other-library")
        let later = laterLaunch(world)
        let host = StubHost()
        later.install(host: host, dataDirectory: other)
        await later.waitUntilIdle()
        XCTAssertFalse(later.status.isOn)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: other.path), [], "nothing was made there")
        withExtendedLifetime(host) {}
    }

    /// Installing again for the same library keeps sync on, and a library that is now in a cloud folder is refused (R6).
    func testInstallingAgainChecksTheLibraryAgain() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        await world.center.waitUntilIdle()
        XCTAssertTrue(world.center.status.isOn)

        let moved = laterLaunch(world, library: .cloud(.iCloudDrive))
        let host = StubHost()
        moved.install(host: host, dataDirectory: world.dataDirectory)
        await moved.waitUntilIdle()
        XCTAssertFalse(moved.status.isOn, "a library in a cloud folder is refused")
        withExtendedLifetime(host) {}
    }

    /// Two books arrive from another device. The one removed here, whose files the host still has, is put back by the
    /// host, and the merge is made again from its row: only the other is added as new.
    func testABookRemovedHereIsPutBackBeforeTheMergeIsMade() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let removed = SyncTestFixtures.book(title: "Removed here"), new = SyncTestFixtures.book(title: "New")
        world.host.removedRows = [removed]
        let (other, folder) = try anotherDevice(in: world)
        try await other.record(library: library([removed, new]))
        for book in [removed, new] { try await other.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
        _ = try await other.exchange(in: folder)

        world.center.syncNow()
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.host.lastStart?.books.map(\.id), [removed.id])
        XCTAssertEqual(world.host.lastAdded, [new.id])
    }

    /// Kept Copies deletes no recorded sound while another device's version of the book is still to come, whose edits may use it
    /// (FR127). The center knows of one once it has read the folder, here with the book in use, so that it takes none.
    func testTheCenterKnowsWhetherAnotherDevicesVersionIsStillToCome() async throws {
        let world = try makeWorld(), book = SyncTestFixtures.book()
        world.host.library = library([book])
        world.host.booksInUse = [book.id]
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        let whileOff = await world.center.awaitsVersion(of: book.id)
        XCTAssertFalse(whileOff, "sync is off")
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let ofItsOwn = await world.center.awaitsVersion(of: book.id)
        XCTAssertFalse(ofItsOwn, "no other device has the book")

        let (other, folder) = try anotherDevice(in: world)
        _ = try await other.exchange(in: folder)
        try await other.recordContent(SyncTestFixtures.content(of: book, manifest: "m2"), for: book.id)
        _ = try await other.exchange(in: folder)
        world.center.syncNow()
        await world.center.waitUntilIdle()
        let ofTheOther = await world.center.awaitsVersion(of: book.id)
        XCTAssertTrue(ofTheOther, "the other device's version")
    }

    /// A sync that reads has the host look for lost packages (B173) before the merge, which may move a book: among the
    /// books that no device removed. On the Mac a person must have deleted such a package; on the iPhone a restore lost it.
    func testTheHostLooksForLostPackagesBeforeTheMerge() async throws {
        for isPhone in [false, true] {
            let world = try makeWorld(isPhone: isPhone)
            world.center.install(host: world.host, dataDirectory: world.dataDirectory)
            try await world.center.setUp(in: world.parent)
            await world.center.waitUntilIdle()
            let there = SyncTestFixtures.book(title: "There"), removed = SyncTestFixtures.book(title: "Removed")
            let (other, folder) = try anotherDevice(in: world)
            try await other.record(library: library([there, removed]))
            for book in [there, removed] { try await other.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
            _ = try await other.exchange(in: folder)
            try await other.record(library: library([there]))
            _ = try await other.exchange(in: folder)
            let merges = world.host.appliedCount
            world.host.lostPackageLooks = []

            world.center.syncNow()
            await world.center.waitUntilIdle()

            let looks = world.host.lostPackageLooks
            XCTAssertEqual(looks.map(\.books), [[there.id]])
            XCTAssertEqual(looks.map(\.deletedInFinder), [!isPhone])
            XCTAssertEqual(looks.map(\.merges), [merges], "the merge came first")
            XCTAssertEqual(world.host.appliedCount, merges + 1)
        }
    }

    /// Between two syncs the host looks when a person comes back to TextMouth on a Mac, and before Stop Syncing's question
    /// counts the books only in iCloud Drive. That is no sync: it works with the sync folder gone, and applies nothing. A
    /// sync that can't read the folder looks too. With sync off there is no look.
    func testTheHostLooksForLostPackagesWithoutTheSyncFolder() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        await world.center.returnLostPackages()
        _ = await world.center.countBooksOnlyInTheSyncFolder()
        XCTAssertEqual(world.host.lostPackageLooks.count, 0, "sync is off")
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        // The first sync's backup would say that the folder is gone, if it came to it after this.
        await world.center.waitUntilBackupEnds()
        try FileManager.default.removeItem(at: world.parent.appendingPathComponent("TextMouth Sync"))
        let merges = world.host.appliedCount
        world.host.lostPackageLooks = []

        await world.center.returnLostPackages()
        XCTAssertEqual(world.host.lostPackageLooks.map(\.deletedInFinder), [true])
        _ = await world.center.countBooksOnlyInTheSyncFolder()

        XCTAssertEqual(world.host.lostPackageLooks.map(\.deletedInFinder), [true, true])
        XCTAssertNil(world.center.status.problem, "the look read the sync folder")

        world.center.syncNow()
        await world.center.waitUntilIdle()

        XCTAssertNotNil(world.center.status.problem)
        XCTAssertEqual(world.host.lostPackageLooks.count, 3)
        XCTAssertEqual(world.host.appliedCount, merges)
    }

    /// Stop Syncing's question comes at once, though a sync has been asked for and is about to begin, which could take
    /// minutes. Here that sync still waits to hear whether the folder's bookmark is stale.
    func testStopSyncingsCountWaitsForNoSync() async throws {
        let gate = makeGate()
        let world = try makeWorld(renewedBookmark: { _ in
            // Once open, the gate stays open.
            if gate.wait(timeout: .now() + 10) == .success { gate.signal() }
            return nil
        })
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)

        _ = await world.center.countBooksOnlyInTheSyncFolder()

        XCTAssertEqual(world.host.appliedCount, 0, "the count waited for the sync")
        XCTAssertEqual(world.host.lostPackageLooks.map(\.deletedInFinder), [true])
        gate.signal()
        await world.center.waitUntilIdle()
    }

    /// Another device's engine and the sync folder it writes to.
    private func anotherDevice(
        in world: World, named name: String = "Phone Name", now: @escaping @Sendable () -> Date = { Date() }
    ) throws -> (engine: SyncEngine, folder: SyncFolder) {
        let folder = SyncFolder(root: world.parent.appendingPathComponent("TextMouth Sync"), access: PlainSyncFolderAccess(bookmark: try XCTUnwrap(SyncPreferences.bookmark.read(from: world.preferences))))
        let otherFiles = SyncLocalFiles(root: world.dataDirectory.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true))
        let other = try SyncEngine(local: otherFiles, identity: SyncDeviceIdentity(name: name, platform: "ios", appVersion: "0.6.0", installID: "other-install"), now: now)
        return (other, folder)
    }

    /// A second device writes to the test's local sync folder without
    /// asking the first device to read it yet.
    private func writeKeepFromAnotherDevice(in world: World) async throws -> UUID {
        let storeID = try XCTUnwrap(SyncPreferences.storeID.read(from: world.preferences))
        let (other, folder) = try anotherDevice(in: world)
        let book = UUID()
        try await other.recordKeep(true, for: [book])
        _ = try await other.exchange(in: folder)
        XCTAssertNotNil(storeID)
        return book
    }

    // MARK: - Sync's own files on this device (B416, B419)

    /// The sync's own files of `world`'s device.
    private func ownFiles(of world: World) throws -> SyncLocalFiles {
        let storeID = try XCTUnwrap(SyncPreferences.storeID.read(from: world.preferences))
        return SyncLocalFiles(syncFolder: world.dataDirectory.appendingPathComponent("Sync", isDirectory: true), storeID: storeID)
    }

    /// A launch on a full disk keeps sync closed only until the next request: the status says why, Sync Now answers, and once
    /// its files can be made again the same device syncs on (B419).
    func testAStartThatFailedIsSaidAndTriedAgain() async throws {
        let (world, _) = try await makeDriveWorld()
        let files = try ownFiles(of: world), device = try XCTUnwrap(files.loadDevice()?.deviceID)
        // A file where the outbox's folder belongs refuses it, as a full disk would.
        let away = files.root.appendingPathComponent("away", isDirectory: true)
        try FileManager.default.moveItem(at: files.outboxFolder, to: away)
        try Data().write(to: files.outboxFolder)
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await waitUntil { world.center.status.problem == .cannotOpen }
        await world.center.waitUntilIdle()
        XCTAssertFalse(world.center.status.isSyncing)
        let said = SyncWording.cannotOpen(device: SyncWording.thisDevice(isPhone: false))
        XCTAssertEqual(SyncStatusLine.text(for: world.center.status, isPhone: false), said)
        XCTAssertEqual(world.spoken.lines, [], "only Sync Now is answered aloud")
        world.center.syncNow()
        try await waitUntil { world.spoken.lines.contains(said) }
        await world.center.waitUntilIdle()

        try FileManager.default.removeItem(at: files.outboxFolder)
        try FileManager.default.moveItem(at: away, to: files.outboxFolder)
        world.center.syncNow()
        try await waitUntil { world.spoken.lines.last == SyncWording.announceNothingNew }
        XCTAssertNil(world.center.status.problem)
        XCTAssertEqual(files.loadDevice()?.deviceID, device)
    }

    /// A write refused during a sync is told as what it is: a full disk here, another trouble with the files here, or the
    /// folder, when that went away meanwhile. It was always the folder's, which the listener then looked for (B504). The
    /// next Sync Now sends what waited.
    func testAWriteRefusedDuringASyncNamesItsOwnCause() async throws {
        let book = SyncTestFixtures.book()
        let (world, drive) = try await makeDriveWorld(books: [book])
        // Each sync writes here what it sent.
        let own = try ownFiles(of: world).root.path
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: own) }
        let mac = SyncWording.thisDevice(isPhone: false)
        /// Refuses the next writes as each cause does; the system's own errors, as the Mac's access throws them on.
        let causes: [(problem: SyncProblem, says: String, refuse: () throws -> Void)] = [
            (.deviceFull, ImportFailure.outOfSpaceDescription, {
                drive.failCopies(after: 0, with: CocoaError(.fileWriteOutOfSpace))
            }),
            (.cannotOpen, SyncWording.cannotOpen(device: mac), {
                try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: own)
            }),
            (.folderMissing, SyncWording.statusFolderMissing(device: mac), {
                drive.failCopies(after: 0, with: CocoaError(.fileNoSuchFile))
                drive.atNextRead(of: SyncNames.storeFile) { drive.setFolderLost(true) }
            }),
        ]
        for (index, cause) in causes.enumerated() {
            world.host.library.edit(book.id) { $0.readingPosition = ReadingPosition(characterOffset: 100 + index) }
            world.center.libraryDidChange()
            try cause.refuse()
            world.center.syncNow()
            await world.center.waitUntilIdle()
            XCTAssertEqual(world.center.status.problem, cause.problem)
            XCTAssertEqual(world.spoken.lines.last, cause.says)

            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: own)
            drive.failCopies(after: nil)
            drive.setFolderLost(false)
            world.center.syncNow()
            await world.center.waitUntilIdle()
            XCTAssertNil(world.center.status.problem, "after \(cause.problem)")
            XCTAssertEqual(world.center.status.pendingChanges, 0, "after \(cause.problem)")
            await world.center.waitUntilBackupEnds()
        }
    }

    /// A Keep on All Devices that couldn't be saved is taken back in the rows, the listener hears that it wasn't saved, and
    /// choosing it again works (B416).
    func testAKeepThatCouldNotBeSavedIsTakenBackAndSaid() async throws {
        let book = SyncTestFixtures.book(title: "Tide Tables")
        let (world, _) = try await makeDriveWorld(books: [book])
        let outbox = try ownFiles(of: world).outboxFolder.path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: outbox)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: outbox) }
        world.host.lastKept = nil
        world.center.setKeep(true, for: [book.id])
        try await waitUntil { world.host.lastKept != nil }
        XCTAssertEqual(world.host.lastKept, [], "the rows show what holds")
        XCTAssertEqual(world.center.keptBookIDs, [])
        XCTAssertEqual(world.spoken.lines.count, 1)
        XCTAssertTrue(world.spoken.lines.first?.hasPrefix("Changes to “Tide Tables” could not be saved") == true, "\(world.spoken.lines)")

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: outbox)
        world.center.setKeep(true, for: [book.id])
        try await waitUntil { world.center.keptBookIDs == [book.id] }
        XCTAssertEqual(world.spoken.lines.count, 1)
    }

    /// Sync Now names the devices whose changes came, not one that it only heard from (B417).
    func testSyncNowNamesTheDevicesWhoseChangesCame() async throws {
        let (world, _) = try await makeDriveWorld()
        var others: [(engine: SyncEngine, folder: SyncFolder, name: String, id: String)] = []
        for name in ["Phone", "Tablet"] {
            let (engine, folder) = try anotherDevice(in: world, named: name)
            _ = try await engine.exchange(in: folder)
            others.append((engine, folder, name, await engine.deviceID))
        }
        // The device whose ID came first used to be named, whoever wrote. Here the other one writes.
        others.sort { $0.id < $1.id }
        for writers in [others.suffix(1), others[...]] {
            for writer in writers {
                try await writer.engine.recordKeep(true, for: [UUID()])
                _ = try await writer.engine.exchange(in: writer.folder)
            }
            world.center.syncNow()
            await world.center.waitUntilIdle()
            let names = CountWording.list(writers.map(\.name).sorted())
            XCTAssertEqual(world.spoken.lines.last, SyncWording.announceSynced(changes: writers.count, from: names))
        }
    }

    // MARK: - As the Mac's TextMouth quits (B299)

    /// Joins a drive that the test can take away or make read-only after the first exchange.
    private func makeDriveWorld(books: [Book] = []) async throws -> (World, SyncTestDrive) {
        let accesses = Accesses(), world = try makeWorld(accesses: accesses)
        let folder = try SyncFolder.create(in: world.parent, creator: "Test Mac", version: "0.6.0").folder
        let drive = SyncTestDrive(root: folder)
        accesses.drive = drive
        world.host.library = library(books)
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.join(folder)
        await world.center.waitUntilIdle()
        await world.center.waitUntilBackupEnds()
        return (world, drive)
    }

    /// The drive won't even finish reading the Mac's own last file until the quit has given up. Another quit arrives
    /// meanwhile. Neither request can take a change for sent early or copy the same batch twice (B299).
    func testAStuckFolderLetsQuitGoAndTwoRequestsCopyOnce() async throws {
        let book = SyncTestFixtures.book()
        let (world, drive) = try await makeDriveWorld(books: [book])
        let last = try XCTUnwrap(drive.copiedNames.last)
        let before = drive.copiedPaths
        var release = false, waited = false, gaveUp = false
        drive.atNextRead(of: last) { [self] in
            waited = true
            XCTAssertTrue(world.center.quitWork().isRunning())
            world.center.moment(.quit)
            try? await waitUntil(limit: .seconds(8)) { release }
        }
        world.host.library.edit(book.id) { $0.readingPosition = ReadingPosition(characterOffset: 23) }
        world.center.libraryDidChange()
        var quit = world.center.quitWork()
        quit.gaveUp = { gaveUp = true }
        await QuitHold.end(quit)
        XCTAssertTrue(waited)
        XCTAssertTrue(gaveUp)
        XCTAssertTrue(quit.isRunning())
        XCTAssertEqual(drive.copiedPaths, before)
        release = true
        await world.center.waitUntilIdle()
        XCTAssertFalse(quit.isRunning())
        let copied = drive.copiedPaths.dropFirst(before.count).filter { $0.hasSuffix(".changes.json") }
        XCTAssertEqual(copied.count, 1)
    }

    /// First the drive refuses copies. At quit the folder itself is read-only. The last place must still go
    /// when it can, even if the listener hasn't moved again since the failed attempts (B299).
    func testAQuitRetriesAPlaceThatDidNotReachTheFolder() async throws {
        let book = SyncTestFixtures.book()
        let (world, drive) = try await makeDriveWorld(books: [book])
        let (other, folder) = try anotherDevice(in: world)
        _ = try await other.exchange(in: folder)

        drive.failCopies(after: 0)
        let place = ReadingPosition(characterOffset: 157)
        world.host.library.edit(book.id) { $0.readingPosition = place }
        world.center.libraryDidChange()
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertGreaterThan(world.center.status.pendingChanges, 0)
        drive.failCopies(after: nil)

        let work = world.center.quitWork()
        let local = SyncLocalFiles(dataDirectory: world.dataDirectory, storeID: try XCTUnwrap(world.center.storeID))
        let directory = folder.deviceFolder(try XCTUnwrap(local.loadDevice()).deviceID)
        let before = drive.copiedPaths
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        if work.isRunning() { await QuitHold.end(work) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        XCTAssertEqual(drive.copiedPaths, before)
        XCTAssertTrue(work.isRunning(), "a read-only folder is no receipt")

        drive.setUpload(.uploading)
        // The delegate ignores a piece of work that says it is idle.
        if work.isRunning() { await QuitHold.end(work) }
        _ = try await other.exchange(in: folder)
        let heard = await other.entry(for: .book(book.id, .position))
        XCTAssertEqual(heard?.value, SyncValueCoding.json(place))
        XCTAssertGreaterThan(world.center.status.pendingChanges, 0, "the drive is still uploading the copy")
        XCTAssertFalse(work.isRunning(), "a second quit doesn't wait for iCloud")
    }

    /// A quit sends the last change at once and says nothing. With sync off, or with nothing new, it waits for nothing.
    func testAQuitSendsTheLastChange() async throws {
        let world = try makeWorld(), work = world.center.quitWork()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        world.center.libraryDidChange()
        XCTAssertFalse(work.isRunning(), "sync is off")
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        XCTAssertFalse(work.isRunning(), "nothing is new")
        world.spoken.lines = []

        let book = SyncTestFixtures.book(title: "The Mill")
        world.host.library = library([book])
        world.center.libraryDidChange()
        XCTAssertTrue(work.isRunning())
        await QuitHold.end(work)

        XCTAssertFalse(work.isRunning(), "it went")
        let (other, folder) = try anotherDevice(in: world)
        let heard = try await other.exchange(in: folder).changedKeys
        XCTAssertTrue(heard.contains(.book(book.id, .title)))
        XCTAssertEqual(world.spoken.lines + [work.finishing()], [""])
    }

    /// With the sync folder away, a quit goes on, and the change isn't taken for sent: it goes once the folder is back.
    func testAQuitWithoutTheSyncFolderLosesNoChange() async throws {
        let (world, drive) = try await makeDriveWorld()
        let work = world.center.quitWork(), before = drive.copiedPaths
        // Moving the folder alone would let a bookmark follow it to its new address.
        let away = world.dataDirectory.deletingLastPathComponent().appendingPathComponent("away")
        try FileManager.default.moveItem(at: world.parent, to: away)
        drive.setFolderLost(true)
        let book = SyncTestFixtures.book(title: "The Mill")
        world.host.library = library([book])
        world.center.libraryDidChange()

        XCTAssertEqual(work.longestWait, .seconds(2))
        await QuitHold.end(work)
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.parent.path), "nothing is made where the folder was")
        XCTAssertEqual(drive.copiedPaths, before)
        XCTAssertGreaterThan(world.center.status.pendingChanges, 0)

        try FileManager.default.moveItem(at: away, to: world.parent)
        drive.setFolderLost(false)
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        let (other, folder) = try anotherDevice(in: world)
        let heard = try await other.exchange(in: folder).changedKeys
        XCTAssertTrue(heard.contains(.book(book.id, .title)))
    }

    // MARK: - Rules changed on several devices (FR117)

    /// Once a rule changed here and on another device has come together, the center says so, for the lists' screens to
    /// name it, and it stops when the sync does.
    func testTheCenterTellsWhichRulesStandInSeveralVersions() async throws {
        /// The standard text rules, with "Dr." read as `replacement`.
        func rules(doctor replacement: String) -> SyncRuleFiles {
            SyncRuleFiles(text: TextSubstitutionService.defaultRules.map { rule in
                var rule = rule
                if rule.name == "Dr." { rule.replacement = replacement }
                return rule
            })
        }
        let world = try makeWorld()
        world.host.syncRules = rules(doctor: "Doc")
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.center.ruleVersions[.text] ?? [], [])

        let (other, folder) = try anotherDevice(in: world)
        try await other.record(library: Library(), rules: rules(doctor: "Physician"))
        _ = try await other.exchange(in: folder)
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.center.ruleVersions[.text]?.map(\.count), [2])

        world.center.stop()
        XCTAssertEqual(world.center.ruleVersions, [:])
    }

    // MARK: - A library read again (B98)

    /// Once the index is recovered, the sync reads at once, and silently, what the other devices changed meanwhile.
    func testALibraryReadAgainIsSyncedAtOnce() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        world.center.libraryWasReadAgain()
        XCTAssertFalse(world.center.status.isOn, "with no folder chosen, nothing happens (R1)")
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        world.host.maySyncNow = false
        let book = try await writeKeepFromAnotherDevice(in: world)
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertFalse(world.center.keptBookIDs.contains(book))

        world.host.maySyncNow = true
        world.center.libraryWasReadAgain()
        await world.center.waitUntilIdle()
        XCTAssertTrue(world.center.keptBookIDs.contains(book))
        XCTAssertTrue(world.spoken.lines.isEmpty)
    }

    /// A book missing from a library read again was lost on the disk: no device is told that it was removed, and the merge
    /// that puts it back is applied although nothing new came. What the person removes after that is sent as ever.
    func testWhatALibraryReadAgainLacksIsNotRemoved() async throws {
        let world = try makeWorld()
        let kept = SyncTestFixtures.book(), lost = SyncTestFixtures.book()
        world.host.library = library([kept, lost])
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let applied = world.host.appliedCount

        world.host.library = library([kept])
        world.center.libraryWasReadAgain()
        await world.center.waitUntilIdle()
        XCTAssertEqual(try presence(of: lost, in: world), .bool(true), "missing, not removed")
        XCTAssertGreaterThan(world.host.appliedCount, applied)

        try world.center.removing(kept.id, from: world.host) {}
        world.host.library = library([])
        await world.center.recordNow()
        XCTAssertEqual(try presence(of: kept, in: world), .null, "the person's own removal")
        XCTAssertEqual(try presence(of: lost, in: world), .bool(true))
    }

    /// Leaving during the recorder flush retires a deferred merge. The
    /// old run must not call the host, even though the host can still sync.
    func testLeavingDuringARetryRetiresTheOldApply() async throws {
        let world = try makeWorld()
        let center = world.center
        center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await center.setUp(in: world.parent)
        await center.waitUntilIdle()
        let applied = world.host.appliedCount
        center.applyAtNextSync()
        world.host.whileRecording = { [weak center] in center?.stop() }
        center.moment(.active)
        await center.waitUntilIdle()
        XCTAssertFalse(center.status.isOn)
        XCTAssertEqual(world.host.appliedCount, applied)
    }

    /// Leaving while the host applies a merge ends the old run there: the host hears no more of it, and the status stays the
    /// one of a sync that is off, with no time of a last sync.
    func testLeavingDuringAnApplyEndsTheOldRun() async throws {
        let world = try makeWorld()
        let center = world.center
        center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await center.setUp(in: world.parent)
        await center.waitUntilIdle()
        XCTAssertNotNil(world.host.lastKept, "a run that ends tells the host")
        let applied = world.host.appliedCount
        world.host.lastKept = nil
        center.applyAtNextSync()
        world.host.pauseApply = { [weak center] in center?.stop() }
        center.moment(.active)
        await center.waitUntilIdle()
        XCTAssertEqual(world.host.appliedCount, applied + 1, "the sync was left during this apply")
        XCTAssertNil(world.host.lastKept, "the old run went on to the host")
        XCTAssertEqual(center.status, SyncStatus(), "the old run wrote on the status")
    }

    /// What a sync had read when the library stopped being fit to sync is applied by the next one, which finds nothing new.
    func testWhatWasReadAsTheLibraryStoppedSyncingIsAppliedLater() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        _ = try await writeKeepFromAnotherDevice(in: world)
        let applied = world.host.appliedCount

        let host = world.host
        host.whileRecording = { [weak host] in host?.maySyncNow = false }
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertFalse(host.maySyncNow, "the library stopped during the run")
        XCTAssertEqual(host.appliedCount, applied)

        host.whileRecording = nil
        host.maySyncNow = true
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertEqual(host.appliedCount, applied + 1)
    }

    /// The device that wrote a merged value is named for the host's words.
    func testTheWritersNameIsGivenToTheHost() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        let book = try await writeKeepFromAnotherDevice(in: world)
        world.center.moment(.active)
        await world.center.waitUntilIdle()
        XCTAssertEqual(world.center.deviceName(forKey: .book(book, .keep)), "Phone Name")
    }

    /// `waitUntilIdle` sleeps until a run ends, for as many callers as there are, and returns at once when nothing runs.
    func testWaitUntilIdleSleepsUntilTheRunEnds() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        await world.center.waitUntilIdle()   // nothing runs: it returns at once

        // A run held in its apply, until the test lets it go. The held run says when it is there, through the gate it waits
        // on: the test waits for that signal (with a fixed timeout), and counts nothing.
        var release: CheckedContinuation<Void, Never>?
        let reached = AsyncStream<Void>.makeStream()
        world.host.pauseApply = {
            await withCheckedContinuation { gate in
                release = gate
                reached.continuation.yield()
            }
        }
        world.center.applyAtNextSync()
        world.center.moment(.active)
        let signalled = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in reached.stream { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(60))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        XCTAssertTrue(signalled, "the run never reached its apply")
        // Named `continuation`, the one form of `resume(` the unit tests' sound check lets through (ios_ui_tests.py).
        let continuation = try XCTUnwrap(release, "the held run's gate")

        var finished = 0
        let first = Task { @MainActor in await world.center.waitUntilIdle(); finished += 1 }
        let second = Task { @MainActor in await world.center.waitUntilIdle(); finished += 1 }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(finished, 0, "both wait while the run is held")
        world.host.pauseApply = nil
        continuation.resume()
        await first.value
        await second.value
        XCTAssertEqual(finished, 2)
    }

    /// The host's voices are asked for when a merge is applied.
    func testTheHostsVoicesAreAskedFor() async throws {
        let world = try makeWorld()
        world.center.install(host: world.host, dataDirectory: world.dataDirectory)
        try await world.center.setUp(in: world.parent)
        await world.center.waitUntilIdle()
        XCTAssertGreaterThan(world.host.voiceReads, 0)
    }

    /// Hands out a renewed bookmark once.
    ///
    /// `@unchecked Sendable`: `pending` is read and changed only on the main actor, where the test and the center run.
    private final class Renewal: @unchecked Sendable {
        private var pending: Data?
        func offer(_ data: Data) { pending = data }
        func next() -> Data? {
            defer { pending = nil }
            return pending
        }
    }

    // MARK: - Helpers

    /// Looks at `condition` on every turn of the main queue, up to a limit, never sleeping a guessed time.
    private func waitUntil(limit: Duration = .seconds(30), _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let started = clock.now
        while !condition() {
            if clock.now - started > limit { return XCTFail("the condition never held within \(limit)") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
