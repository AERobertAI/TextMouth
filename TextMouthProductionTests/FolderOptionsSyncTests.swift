import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The listening options that an ordinary folder has of its own, between devices (FU140): each option is sent and taken
/// by itself, what two devices chose before the options traveled stays on each, and nothing that only got lost is sent as
/// a choice. No network, no iCloud, and no file but those of one test's devices, in a sandbox.
final class FolderOptionsSyncTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// A library with one folder, "Mysteries", that has `options` of its own.
    private func library(_ options: ListeningOptions?, id: UUID = UUID(), named name: String = "Mysteries") -> Library {
        var folder = BookFolder(id: id, name: name, dateCreated: Date(timeIntervalSince1970: 50_000))
        folder.listeningOptions = options
        return Fixtures.library(folders: [folder])
    }

    /// The key of the option `field` of the folder that `library` holds.
    private func key(_ field: SyncFolderField, in library: Library) -> SyncKey { .folder(library.folders[0].id, field) }

    /// The folder options among the changes that a record of `library` finds after `baseline`.
    private func optionChanges(from baseline: SyncProjection, to library: Library) -> [SyncKey: JSONValue] {
        SyncMerge.changes(from: baseline, to: SyncProjection.of(library, contents: [:]), atLaunch: false).filter { $0.key.isFolderOption }
    }

    /// Leaves `device`'s own files as TextMouth 0.6.21 leaves them: without a folder option in them, and with its place in
    /// the other devices' files past those that hold some.
    private func goBack(_ device: SyncTwoDevices.Device) throws {
        try device.files.forgetFirstOptions()
        let registers = device.files.loadRegisters(), cursors = device.files.loadCursors()
        try device.files.saveRegisters(SyncRegisters(entries: registers.entries.filter { !$0.key.isFolderOption }, throughSeq: registers.throughSeq))
        try device.files.saveCursors(SyncCursors(merged: cursors.merged, withEpisodes: cursors.withEpisodes))
    }

    // MARK: Sending

    /// A folder whose options are as in Settings sends nothing about them. Each option it has of its own is sent under a
    /// key of its own; one set back is sent once, as null, and one that can't be read here is neither sent nor set back.
    func testEachOptionIsSentByItself() throws {
        XCTAssertFalse(SyncProjection.of(library(nil), contents: [:]).values.keys.contains(where: \.isFolderOption))

        var held = library(ListeningOptions(continuation: .stop, skipsFinished: false, nextBookWindow: .newWindow))
        var expected: [SyncKey: JSONValue] = [key(.continuation, in: held): .string("stop"), key(.skipsFinished, in: held): .bool(false)]
        #if os(macOS)
        expected[key(.nextBookWindow, in: held)] = .string(NextBookWindow.newWindow.rawValue)
        #endif
        var baseline = SyncProjection.of(held, contents: [:])
        XCTAssertEqual(baseline.values.filter { $0.key.isFolderOption }, expected)

        held.folders[0].listeningOptions?.continuation = nil
        let setBack = optionChanges(from: baseline, to: held)
        XCTAssertEqual(setBack, [key(.continuation, in: held): .null])
        baseline.absorb(setBack.map { Fixtures.entry($0.key, $0.value, wall: 2) })
        XCTAssertEqual(optionChanges(from: baseline, to: held), [:])

        let later = Data(#"{"continuation":"shuffle","skipsFinished":false,"nextBookWindow":"\#(NextBookWindow.newWindow.rawValue)"}"#.utf8)
        held.folders[0].listeningOptions = try JSONDecoder().decode(ListeningOptions.self, from: later)
        XCTAssertEqual(optionChanges(from: baseline, to: held), [:], "a choice of a later TextMouth was sent")
        held.folders[0].listeningOptions = nil
        expected[key(.continuation, in: held)] = nil
        XCTAssertEqual(optionChanges(from: baseline, to: held), expected.mapValues { _ in .null })
    }

    /// An option set back just before TextMouth ended is sent at the next launch, and doesn't come back as a voice missing
    /// at launch does. A folder that is gone takes its options with it, and says nothing of them.
    func testAnOptionSetBackBeforeTextMouthEndedIsSent() {
        var held = library(ListeningOptions(continuation: .stop))
        let baseline = SyncProjection.of(held, contents: [:])
        /// What a launch that finds `library` sends.
        func sent(finding library: Library) -> [SyncKey: JSONValue] {
            var hold = SyncLaunchHold()
            let now = SyncProjection.of(library, contents: [:])
            hold.observeLaunch(baseline: baseline, now: now)
            return SyncMerge.changes(from: baseline, to: now, hold: hold)
        }
        held.folders[0].listeningOptions = nil
        XCTAssertEqual(sent(finding: held), [key(.continuation, in: held): .null])
        XCTAssertEqual(sent(finding: Library()), [:])
    }

    // MARK: Taking

    /// Another device's choice of one option becomes the folder's and leaves the others; null sets it back. A choice that
    /// this TextMouth doesn't know, or that stands where a later one's was saved, changes nothing and is offered again.
    func testAnotherDevicesChoiceOfOneOptionIsTaken() throws {
        let held = library(ListeningOptions(continuation: .stop))
        /// The folder's options once `value` arrives for `field`, and whether it was taken.
        func taking(_ value: JSONValue, for field: SyncFolderField, in library: Library) -> (options: ListeningOptions?, isTaken: Bool) {
            let entry = Fixtures.entry(key(field, in: library), value, wall: 5, device: "b")
            let application = SyncMerge.apply(Fixtures.registers([entry]), to: library, voices: nil)
            return (application.library.folders.first?.listeningOptions, application.appliedKeys.contains(entry.key))
        }
        let skips = taking(.bool(false), for: .skipsFinished, in: held)
        XCTAssertEqual(skips.options, ListeningOptions(continuation: .stop, skipsFinished: false))
        XCTAssertTrue(skips.isTaken)
        let above = taking(.string("playBookAbove"), for: .continuation, in: held)
        XCTAssertEqual(above.options, ListeningOptions(continuation: .playBookAbove))
        let setBack = taking(.null, for: .continuation, in: held)
        XCTAssertNil(setBack.options)
        XCTAssertTrue(setBack.isTaken)
        let unknown = taking(.string("shuffle"), for: .continuation, in: held)
        XCTAssertEqual(unknown.options, ListeningOptions(continuation: .stop))
        XCTAssertFalse(unknown.isTaken)

        var later = held
        later.folders[0].listeningOptions = try JSONDecoder().decode(ListeningOptions.self, from: Data(#"{"continuation":"shuffle"}"#.utf8))
        let kept = taking(.string("stop"), for: .continuation, in: later)
        XCTAssertFalse(kept.isTaken)
        XCTAssertEqual(kept.options?.unreadable.fields["continuation"], .string("shuffle"))

        let window = taking(.string(NextBookWindow.newWindow.rawValue), for: .nextBookWindow, in: held)
        #if os(macOS)
        XCTAssertEqual(window.options, ListeningOptions(continuation: .stop, nextBookWindow: .newWindow))
        #else
        XCTAssertEqual(window.options, ListeningOptions(continuation: .stop), "the Mac's choice of a window came to the iPhone")
        XCTAssertFalse(window.isTaken)
        #endif
    }

    /// A choice without a date was made before the options traveled. It is for a folder that has none of its own; this
    /// device's own choice stays, whichever of the two the store holds.
    func testAnOldChoiceIsOnlyForAFolderWithoutOne() {
        let held = library(ListeningOptions(continuation: .stop))
        let old = [
            Fixtures.entry(key(.continuation, in: held), .string("playBookAbove"), wall: 0, device: "b"),
            Fixtures.entry(key(.skipsFinished, in: held), .bool(false), wall: 0, device: "b"),
        ]
        let application = SyncMerge.apply(Fixtures.registers(old), to: held, voices: nil)
        XCTAssertEqual(application.library.folders.first?.listeningOptions, ListeningOptions(continuation: .stop, skipsFinished: false))
        XCTAssertFalse(application.appliedKeys.contains(old[0].key))

        let since = Fixtures.entry(old[0].key, .string("playBookBelow"), wall: 1, device: "b")
        let newer = SyncMerge.apply(Fixtures.registers(old + [since]), to: held, voices: nil)
        XCTAssertEqual(newer.library.folders.first?.listeningOptions?.continuation, .playBookBelow)
    }

    /// Two devices each made a folder of one name. Folded into the older one, it has the older one's options, old as they
    /// may be; where that one has none, the other's stay, and are not sent as a choice made now.
    func testFoldedFoldersKeepTheOlderOnesOptions() {
        let mine = library(ListeningOptions(continuation: .stop, skipsFinished: false))
        let older = UUID()
        let theirs = [
            Fixtures.entry(.folder(older, .presence), .bool(true), wall: 1, device: "b"),
            Fixtures.entry(.folder(older, .name), .string("Mysteries"), wall: 1, device: "b"),
            Fixtures.entry(.folder(older, .continuation), .string("playBookAbove"), wall: 0, device: "b"),
        ]
        let registers = Fixtures.registers(theirs)
        let application = SyncMerge.apply(registers, to: mine, voices: nil)
        XCTAssertEqual(application.library.folders.map(\.id), [older])
        XCTAssertEqual(application.library.folders.first?.listeningOptions, ListeningOptions(continuation: .playBookAbove, skipsFinished: false))

        var baseline = SyncProjection.of(mine, contents: [:])
        baseline.absorbApplied(application.appliedKeys, from: registers, own: application.ownValues)
        XCTAssertEqual(optionChanges(from: baseline, to: application.library), [:])
    }

    /// Only the younger folder had Skip finished books off. The phone keeps that local choice when it takes the older
    /// folder's ID. Recording the result, even after a restart, must not switch it off on the Mac (FU140).
    func testFoldingDoesNotSendTheYoungerFoldersChoiceUnderTheOlderID() async throws {
        for interrupted in [false, true] {
            try await checkFold(interrupted: interrupted)
        }
    }

    /// With an interruption the library saved the fold but the engine has not yet noted it in the baseline.
    private func checkFold(interrupted: Bool) async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("folder-options-fold-\(interrupted)"))
        let mac = library(ListeningOptions(continuation: .stop))
        let older = try XCTUnwrap(mac.folders.first?.id)
        _ = try await world.sync(world.mac.engine, holding: mac)
        // The Mac brought its folder when it joined. The phone makes a fresh one while offline.
        try await world.phone.engine.record(library: Library())
        let phone = library(ListeningOptions(continuation: .playBookBelow, skipsFinished: false))
        let folded: Library
        if interrupted {
            try await world.phone.engine.record(library: phone)
            _ = try await world.phone.engine.exchange(in: world.folder)
            folded = await world.phone.engine.application(for: phone, voices: nil).library
        } else {
            let result = try await world.sync(world.phone.engine, holding: phone)
            XCTAssertEqual(result.sentBack, 0)
            folded = result.library
        }
        XCTAssertEqual(folded.folders.map(\.id), [older])
        XCTAssertEqual(folded.folders.first?.listeningOptions, ListeningOptions(continuation: .stop, skipsFinished: false))
        try world.restart(\.phone)
        var after = try await world.sync(world.phone.engine, holding: folded).library
        let received = try await world.sync(world.mac.engine, holding: mac)
        XCTAssertEqual(received.library.folders.first?.listeningOptions, mac.folders.first?.listeningOptions, "interrupted: \(interrupted)")
        // Once the listener changes it under the surviving ID, the new choice must travel.
        let index = try XCTUnwrap(after.folders.firstIndex { $0.id == older })
        after.folders[index].listeningOptions?.skipsFinished = true
        _ = try await world.sync(world.phone.engine, holding: after)
        let reset = await world.phone.engine.entry(for: .folder(older, .skipsFinished))
        XCTAssertEqual(reset?.value, .null)
        XCTAssertEqual(reset?.stamp.isUndated, false)
    }

    // MARK: After the library's index was lost

    /// A library made again from the books' own files takes its folders' options from what the sync remembers, the baseline
    /// or, without one, the store's entries, so that their loss is not sent as if they had been set back.
    func testALibraryMadeAgainTakesTheOptionsBack() throws {
        let options = ListeningOptions(continuation: .playBookAbove, skipsFinished: false)
        let held = library(options)
        let entries = SyncProjection.of(held, contents: [:]).values.map { Fixtures.entry($0.key, $0.value, wall: 1) }
        var baseline = SyncProjection()
        baseline.absorb(entries)
        let arranged = try XCTUnwrap(SyncProjection.arrangement(from: Fixtures.registers(entries)))
        for remembered in [baseline, arranged] {
            let restored = remembered.restoringArrangement(of: library(nil), readingList: false)
            XCTAssertEqual(restored.folders.first?.id, held.folders[0].id)
            XCTAssertEqual(restored.folders.first?.listeningOptions, options)
            XCTAssertEqual(optionChanges(from: baseline, to: restored), [:])
        }
    }

    /// An older library.json put back from a backup takes the options that the sync knows, and loses one set back since.
    /// A baseline of before the options traveled says nothing of them: the copy keeps its own.
    func testAnOlderLibraryTakesTheOptionsTheSyncKnows() {
        let now = library(ListeningOptions(continuation: .stop))
        var older = now
        older.folders[0].listeningOptions = ListeningOptions(continuation: .playBookAbove, skipsFinished: false)
        let baseline = SyncProjection.of(now, contents: [:])
        XCTAssertEqual(baseline.restoringArrangement(ofOlder: older).folders.first?.listeningOptions, ListeningOptions(continuation: .stop))

        var without = SyncProjection.of(library(nil, id: now.folders[0].id), contents: [:])
        XCTAssertEqual(without.restoringArrangement(ofOlder: older).folders.first?.listeningOptions, older.folders[0].listeningOptions)
        without.hasFolderOptions = true
        XCTAssertNil(without.restoringArrangement(ofOlder: older).folders.first?.listeningOptions)
    }

    // MARK: The first sync after the update

    /// Before the update, two devices chose differently for one folder, and only one of them for another. Each keeps its
    /// own choice for the first, and the second folder has the one choice on both. The next choice counts on both, and
    /// nothing goes to and fro.
    func testTheFirstSyncKeepsEachDevicesOwnOldChoice() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("folder-options-update"))
        let folders = [BookFolder(name: "Mysteries"), BookFolder(name: "Talks")]
        _ = try await world.sync(world.mac.engine, holding: Fixtures.library(folders: folders))
        _ = try await world.sync(world.phone.engine, holding: Fixtures.library(folders: folders))
        for device in [world.mac, world.phone] { try goBack(device) }
        try world.restart(\.mac)
        try world.restart(\.phone)
        var onMac = Fixtures.library(folders: folders), onPhone = onMac
        onMac.folders[0].listeningOptions = ListeningOptions(continuation: .stop)
        onMac.folders[1].listeningOptions = ListeningOptions(continuation: .playBookAbove, skipsFinished: false)
        onPhone.folders[0].listeningOptions = ListeningOptions(continuation: .playBookBelow)

        for _ in 0..<2 {
            onMac = try await world.sync(world.mac.engine, holding: onMac).library
            onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        }
        XCTAssertEqual(onMac.folders.map(\.listeningOptions?.continuation), [.stop, .playBookAbove])
        XCTAssertEqual(onPhone.folders.map(\.listeningOptions?.continuation), [.playBookBelow, .playBookAbove])
        XCTAssertEqual(onPhone.folders[1].listeningOptions?.skipsFinished, false)
        for (engine, held) in [(world.mac.engine, onMac), (world.phone.engine, onPhone)] {
            let quiet = try await engine.record(library: held)
            XCTAssertEqual(quiet.recorded, 0)
        }

        onPhone.folders[0].listeningOptions = ListeningOptions(continuation: .playBookAbove)
        onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        onMac = try await world.sync(world.mac.engine, holding: onMac).library
        XCTAssertEqual(onMac.folders[0].listeningOptions?.continuation, .playBookAbove)
        onMac.folders[0].listeningOptions = nil
        onMac = try await world.sync(world.mac.engine, holding: onMac).library
        onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        XCTAssertNil(onPhone.folders[0].listeningOptions)
    }

    /// The Mac gets this TextMouth first, and the listener chooses for a folder there. The iPhone's earlier one reads past
    /// those files and leaves the options out. Updated, it reads them once more: its folder has the choice at its first sync.
    func testADeviceUpdatedLaterReadsTheOptionsItLeftOut() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("folder-options-updated-later"))
        let options = ListeningOptions(continuation: .stop, skipsFinished: false)
        var onMac = library(nil), onPhone = onMac
        onMac = try await world.sync(world.mac.engine, holding: onMac).library
        onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        onMac.folders[0].listeningOptions = options
        _ = try await world.sync(world.mac.engine, holding: onMac)
        _ = try await world.phone.engine.exchange(in: world.folder)

        try goBack(world.phone)
        try world.restart(\.phone)
        onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        XCTAssertEqual(onPhone.folders.first?.listeningOptions, options)
    }

    /// Going back to TextMouth 0.6.21 drops this device's note of its first record, and keeps what was recorded. A choice
    /// made there is dated as it is found after the next update, and not as old.
    func testAChoiceMadeInAnEarlierTextMouthCountsAsNew() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("folder-options-downgrade"))
        var onMac = library(ListeningOptions(continuation: .stop))
        onMac = try await world.sync(world.mac.engine, holding: onMac).library
        try world.mac.files.forgetFirstOptions()
        onMac.folders[0].listeningOptions = ListeningOptions(continuation: .playBookBelow)
        try world.restart(\.mac)
        _ = try await world.sync(world.mac.engine, holding: onMac)
        let chosen = await world.mac.engine.entry(for: key(.continuation, in: onMac))
        XCTAssertEqual(chosen?.value, .string("playBookBelow"))
        XCTAssertEqual(chosen?.stamp.isUndated, false)
    }

    // MARK: Random orders

    /// Devices that each held choices of their own before the update, and one that joins later, choose, sync and start again
    /// in random orders. After quiet syncs each folder's option is the last choice made since, on every device. Where there
    /// was none, each device has its own old choice, or one of another's where it had none; then nothing more goes out.
    func testRandomHistoriesEndWithTheLastChoice() async throws {
        for seed in 1...30 {
            let history = try FolderOptionsHistory(seed: UInt64(seed), sandbox: try makeSandboxDirectory("folder-options-\(seed)"))
            let problem = try await history.run()
            if let problem { return XCTFail("seed \(seed): \(problem)\n\(history.log.joined(separator: "\n"))") }
        }
    }
}

private extension SyncLocalFiles {
    /// Drops the baseline's note that the folders' options were recorded with it, as TextMouth 0.6.21 and earlier do.
    func forgetFirstOptions() throws {
        var baseline = loadBaseline()
        baseline.hasFolderOptions = false
        try saveBaseline(baseline)
    }
}

/// One random history of `testRandomHistoriesEndWithTheLastChoice`, with a small model of what should come out.
private final class FolderOptionsHistory {
    private typealias Fixtures = SyncTestFixtures

    /// One device: its engine, its files, and its library, which is always saved.
    private struct Player {
        var device: SyncTwoDevices.Device
        var library: Library
    }

    private let world: SyncTwoDevices
    /// One clock for all devices, which every event moves on.
    private let time = OSAllocatedUnfairLock<TimeInterval>(initialState: 1_800_000_000)
    private var random: SyncSeededGenerator
    private var players: [Player] = []
    private let folders = [BookFolder(id: SyncTestFixtures.id(1), name: "Mysteries"), BookFolder(id: SyncTestFixtures.id(2), name: "Talks")]
    /// What each device chose before the update, by key: none for the device that joins later.
    private var old: [[SyncKey: JSONValue]] = []
    /// The last choice since the update, by key.
    private var last: [SyncKey: JSONValue] = [:]
    /// What happened, for a failure's report.
    private(set) var log: [String] = []

    init(seed: UInt64, sandbox: URL) throws {
        random = SyncSeededGenerator(seed: seed)
        world = try SyncTwoDevices(sandbox: sandbox)
    }

    /// Plays the history. Returns what came out wrong, or nil.
    func run() async throws -> String? {
        for number in 0..<Int.random(in: 2...3, using: &random) {
            players.append(Player(device: try open(number), library: Fixtures.library(folders: folders)))
            old.append([:])
        }
        // All know the folders, and TextMouth 0.6.21 recorded nothing of their options.
        for _ in 0..<2 { for at in players.indices { try await sync(at) } }
        for at in players.indices {
            try players[at].device.files.forgetFirstOptions()
            for key in keys {
                let value = value(for: key)
                if value != .null { old[at][key] = value }
                set(value, for: key, at)
            }
            log.append("\(at) had \(old[at].map { "\($0.key.text.suffix(20)) \($0.value)" }.sorted())")
            players[at].device = try open(at)
            try await record(at)
        }
        let joinsAt = Int.random(in: 0..<40, using: &random)
        for event in 0..<40 {
            if event == joinsAt, players.count == 2 {
                players.append(Player(device: try open(2), library: Library()))
                old.append([:])
                log.append("2 joins")
                try await sync(2)
            }
            let at = Int.random(in: players.indices, using: &random)
            switch Int.random(in: 0..<10, using: &random) {
            case 0..<4: try await choose(at)
            case 4..<9: try await sync(at)
            default:
                log.append("\(at) starts again")
                players[at].device = try open(at)
            }
        }
        for _ in 0..<3 { for at in players.indices { try await sync(at) } }
        return try await problem()
    }

    /// The options of both folders that this platform has.
    private var keys: [SyncKey] { folders.flatMap { folder in SyncFolderOptions.here.map { .folder(folder.id, $0) } } }

    /// A random choice for `key`, null for as in Settings.
    private func value(for key: SyncKey) -> JSONValue {
        guard case .folder(_, let field) = key else { return .null }
        let choices: [JSONValue] = switch field {
        case .continuation: ReadingList.Continuation.allCases.map { .string($0.rawValue) }
        case .nextBookWindow: NextBookWindow.allCases.map { .string($0.rawValue) }
        default: [.bool(false)]
        }
        return Bool.random(using: &random) ? choices.randomElement(using: &random) ?? .null : .null
    }

    /// Gives the folder of `key` the option `value` in the library of the device `at`.
    private func set(_ value: JSONValue, for key: SyncKey, _ at: Int) {
        guard case .folder(let id, let field) = key, let index = players[at].library.folders.firstIndex(where: { $0.id == id }) else { return }
        SyncFolderOptions.set(field, to: value, in: &players[at].library.folders[index].listeningOptions)
    }

    /// What the library of the device `at` has under `key`, or nil without the folder.
    private func held(_ key: SyncKey, _ at: Int) -> JSONValue? {
        guard case .folder(let id, let field) = key, let folder = players[at].library.folders.first(where: { $0.id == id }) else { return nil }
        return SyncFolderOptions.value(of: field, in: folder.listeningOptions)
    }

    /// Starts the device `number` from its own files.
    private func open(_ number: Int) throws -> SyncTwoDevices.Device {
        time.withLock { $0 += 1 }
        let files = SyncLocalFiles(root: world.sandbox.appendingPathComponent("device-\(number)", isDirectory: true))
        let identity = SyncDeviceIdentity(name: "Device \(number)", platform: "test", appVersion: "0.6.22", installID: "install-\(number)")
        let engine = try SyncEngine(local: files, identity: identity, now: { [time] in Date(timeIntervalSince1970: time.withLock { $0 }) })
        return SyncTwoDevices.Device(engine: engine, files: files, identity: identity)
    }

    /// Records the library of the device `at`, as TextMouth does soon after each change.
    private func record(_ at: Int) async throws {
        time.withLock { $0 += 1 }
        try await players[at].device.engine.record(library: players[at].library)
    }

    /// A listener chooses something else for an option on the device `at`.
    private func choose(_ at: Int) async throws {
        let key = keys.randomElement(using: &random) ?? keys[0], value = value(for: key)
        guard let held = held(key, at), held != value else { return }
        set(value, for: key, at)
        last[key] = value
        log.append("\(at) chooses \(key.text.suffix(20)): \(value)")
        try await record(at)
    }

    /// One whole sync of the device `at`.
    private func sync(_ at: Int) async throws {
        time.withLock { $0 += 1 }
        players[at].library = try await world.sync(players[at].device.engine, holding: players[at].library).library
        log.append("\(at) syncs: \(keys.map { held($0, at).map { "\($0)" } ?? "-" })")
    }

    /// What is wrong in the end, or nil.
    private func problem() async throws -> String? {
        for at in players.indices {
            for key in keys {
                let held = held(key, at)
                let others = old.indices.compactMap { old[$0][key] }
                let right: [JSONValue] = if let choice = last[key] { [choice] } else if let own = old[at][key] { [own] } else { others.isEmpty ? [.null] : others }
                if held.map(right.contains) != true {
                    return "device \(at) has \(String(describing: held)) under \(key.text), not one of \(right)"
                }
            }
            let sent = try await players[at].device.engine.record(library: players[at].library).recorded
            if sent > 0 { return "device \(at) still sends \(sent) changes" }
        }
        return nil
    }
}
