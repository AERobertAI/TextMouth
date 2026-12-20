import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

/// A library host that holds an empty library and notes whether each sync let downloads start.
@MainActor private final class ConnectionHost: SyncLibraryHost {
    var library = Library()
    var maySyncNow = true
    /// `mayDownload` of each sync, in order.
    var mayDownload: [Bool] = []
    func applySync(_ application: SyncApplication, from start: Library) async -> Set<SyncKey> { application.appliedKeys }
    func syncDidApply(keptBookIDs: Set<UUID>, mayDownload: Bool) { self.mayDownload.append(mayDownload) }
}

/// Which connections a sync downloads on (FU27): Sync Now counts as asked and uses any connection;
/// automatic syncing uses Wi-Fi only, or any connection under this device's setting; and Low Data
/// Mode holds automatic syncing back either way. Every folder is in the test's sandbox.
@MainActor
final class SyncConnectionTests: XCTestCase {
    private static let wifi = NetworkPathReport(isSatisfied: true)
    private static let cellular = NetworkPathReport(isSatisfied: true, isExpensive: true)
    private static let lowData = NetworkPathReport(isSatisfied: true, isConstrained: true)
    private static let cellularLowData = NetworkPathReport(isSatisfied: true, isExpensive: true, isConstrained: true)

    override func tearDown() async throws {
        // The shared flags go back to a device that has heard nothing of its network.
        SyncActivity.setPath(nil)
        SyncActivity.setWasAsked(false)
        SyncActivity.setUsesAnyConnection(false)
        try await super.tearDown()
    }

    // MARK: - The rule

    /// The rule, case by case: asked beats everything, Low Data Mode beats the setting, and the
    /// setting lets automatic syncing use cellular data.
    func testTheRuleOfEachPath() {
        // Wi-Fi: always.
        XCTAssertTrue(Self.wifi.allowsDownloads(asked: false, anyConnection: false))
        // Cellular: only when asked, or under "Any connection".
        XCTAssertFalse(Self.cellular.allowsDownloads(asked: false, anyConnection: false))
        XCTAssertTrue(Self.cellular.allowsDownloads(asked: true, anyConnection: false))
        XCTAssertTrue(Self.cellular.allowsDownloads(asked: false, anyConnection: true))
        // Low Data Mode: only when asked, whatever the setting.
        XCTAssertFalse(Self.lowData.allowsDownloads(asked: false, anyConnection: true))
        XCTAssertFalse(Self.cellularLowData.allowsDownloads(asked: false, anyConnection: true))
        XCTAssertTrue(Self.cellularLowData.allowsDownloads(asked: true, anyConnection: false))
        // No network: never, asked or not.
        XCTAssertFalse(NetworkPathReport(isSatisfied: false).allowsDownloads(asked: true, anyConnection: true))
    }

    /// The rule of downloads nobody asked for is the rule as it was before the setting.
    func testUnaskedDownloadsOnWiFiOnlyAreAsBefore() {
        for report in [Self.wifi, Self.cellular, Self.lowData, Self.cellularLowData, NetworkPathReport(isSatisfied: false)] {
            XCTAssertEqual(
                report.allowsBackgroundDownloads,
                report.isSatisfied && !report.isExpensive && !report.isConstrained
            )
        }
    }

    // MARK: - The setting

    /// The setting is off until chosen, is kept in the device's own preferences, and each change is said.
    func testTheSettingIsKeptAndSaid() {
        let store = makeSandboxedPreferences("sync-connection-setting")
        var said: [String] = []
        let settings = SyncSpaceSettings(store: store, isPhone: true, announce: { said.append($0) })
        XCTAssertFalse(settings.settings.usesAnyConnection, "Wi-Fi only until a person chooses")

        settings.setUsesAnyConnection(true)
        XCTAssertTrue(SyncDeviceSettings.read(from: store, isPhone: true).usesAnyConnection)
        XCTAssertEqual(said, [SyncWording.connectionAny])

        settings.setUsesAnyConnection(true)
        XCTAssertEqual(said.count, 1, "choosing what is chosen says nothing")

        settings.setUsesAnyConnection(false)
        XCTAssertFalse(SyncDeviceSettings.read(from: store, isPhone: true).usesAnyConnection)
        XCTAssertEqual(said, [SyncWording.connectionAny, SyncWording.connectionWiFiOnly])
        XCTAssertTrue(SyncPreferences.keys.contains(SyncPreferences.usesAnyConnection.key), "a machine-local key")
    }

    /// The setting's words, which VoiceOver reads as its label, its values, and its hint.
    func testTheSettingsWords() {
        XCTAssertEqual(SyncWording.connectionLabel, "Automatic syncing uses")
        let choices = PhoneSettingsModel.connectionChoices
        XCTAssertEqual(choices.map(\.id), [false, true])
        XCTAssertEqual(choices.map(\.label), ["Wi-Fi only", "Any connection"])
        XCTAssertEqual(SyncWording.connectionHint, "Sync Now always uses any connection. Low Data Mode holds automatic syncing back.")
    }

    // MARK: - The center

    /// On cellular data, automatic syncing starts no download, and Sync Now does.
    func testSyncNowUsesCellularDataAndAutomaticSyncingDoesNot() async throws {
        let world = try await makeWorld(path: Self.cellular)
        let automatic = await world.sync(.active)
        XCTAssertFalse(automatic, "automatic syncing waits for Wi-Fi")
        XCTAssertTrue(SyncActivity.costHoldsDownloads, "the downloads a sync starts wait too")

        let asked = await world.sync(.syncNow)
        XCTAssertTrue(asked, "Sync Now counts as asked")
        XCTAssertFalse(SyncActivity.costHoldsDownloads, "what Sync Now brings downloads on cellular data")
        XCTAssertFalse(SyncActivity.allowsUnaskedDownloads, "the sweep of unopened downloads would prove a removal over cellular data")

        let next = await world.sync(.active)
        XCTAssertFalse(next, "the next automatic sync waits again")
        XCTAssertTrue(SyncActivity.costHoldsDownloads)
    }

    /// Under "Any connection", automatic syncing uses cellular data.
    func testAnyConnectionLetsAutomaticSyncingUseCellularData() async throws {
        let world = try await makeWorld(path: Self.cellular)
        SyncPreferences.usesAnyConnection.write(true, to: world.preferences)
        let automatic = await world.sync(.active)
        XCTAssertTrue(automatic)
        XCTAssertFalse(SyncActivity.costHoldsDownloads)
        XCTAssertTrue(SyncActivity.allowsUnaskedDownloads, "\"Any connection\" is for everything, the sweep's proofs too")
    }

    /// Low Data Mode holds automatic syncing back even under "Any connection"; Sync Now still goes.
    func testLowDataModeHoldsAutomaticSyncingBack() async throws {
        let world = try await makeWorld(path: Self.cellularLowData)
        SyncPreferences.usesAnyConnection.write(true, to: world.preferences)
        let automatic = await world.sync(.active)
        XCTAssertFalse(automatic)
        XCTAssertTrue(SyncActivity.costHoldsDownloads)
        let asked = await world.sync(.syncNow)
        XCTAssertTrue(asked)
    }

    /// On Wi-Fi every sync may download, as before.
    func testWiFiAlwaysDownloads() async throws {
        let world = try await makeWorld(path: Self.wifi)
        let automatic = await world.sync(.active)
        XCTAssertTrue(automatic)
        XCTAssertFalse(SyncActivity.costHoldsDownloads)
        XCTAssertTrue(SyncActivity.allowsUnaskedDownloads)
    }

    // MARK: - Fixture

    /// A center that syncs, with its host and its preferences.
    private struct World {
        var center: SyncCenter
        var host: ConnectionHost
        var preferences: UserDefaults

        /// Runs one sync for `reason` and returns whether it let downloads start.
        @MainActor func sync(_ reason: SyncReason) async -> Bool {
            if reason == .syncNow { center.syncNow() } else { center.moment(reason) }
            await center.waitUntilIdle()
            return host.mayDownload.last ?? false
        }
    }

    /// A center set up in a sandbox whose network reports `path`, after its first sync has ended
    /// and the report has arrived.
    private func makeWorld(path: NetworkPathReport) async throws -> World {
        let sandbox = try makeSandboxDirectory("sync-connection")
        let dataDirectory = sandbox.appendingPathComponent("data", isDirectory: true)
        let parent = sandbox.appendingPathComponent("iCloud Drive", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let preferences = makeSandboxedPreferences("sync-connection")
        let dataPath = dataDirectory.standardizedFileURL.path
        let environment = SyncCenterEnvironment(
            preferences: preferences, deviceName: "Test iPhone", platform: "ios", appVersion: "0.6.4", isPhone: true,
            makeAccess: { PlainSyncFolderAccess(bookmark: $0) },
            locate: { $0.standardizedFileURL.path.hasPrefix(dataPath) ? .local : .cloud(.iCloudDrive) },
            makeBookmark: { DataDirectoryPreferences.makeBookmark(of: $0) },
            reachability: NetworkReachability(isOnline: { true }, observe: { handler in handler(path) }),
            now: { Date(timeIntervalSince1970: 1_700_000_000) },
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
            announce: { _ in },
            freeSpace: { _ in 100_000_000_000 },
            pauseWhileJoining: { _ in }
        )
        let world = World(center: SyncCenter(environment: environment), host: ConnectionHost(), preferences: preferences)
        world.center.install(host: world.host, dataDirectory: dataDirectory)
        try await world.center.setUp(in: parent)
        await world.center.waitUntilIdle()
        // The report reaches the center in a task of its own: let it land before a test's first sync.
        for _ in 0..<200 where !SyncActivity.pathIsKnown { try await Task.sleep(for: .milliseconds(10)) }
        return world
    }
}
