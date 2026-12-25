import Foundation
import TextMouthBase
import TextMouthParsers
import XCTest
@testable import TextMouth

/// The lists of rules travelling between two devices (FR117), each with the
/// app's own engine (`SyncTwoDevices`), `TextSubstitutionService`, and
/// `SyncRuleHost`: what is added, changed, or deleted on one reaches the other,
/// and a list that can't be read, or is being edited, is neither taken for a
/// deletion nor written over.
///
/// Each device has a cleanup rules file of its own. Both save their text rules
/// to the test root's one substitutions.json, which is put back afterwards and
/// read only where a test says so.
@MainActor
final class SyncRuleDeviceTests: XCTestCase {
    /// One device and its two lists.
    @MainActor
    private final class Device {
        /// The device's half of the sync.
        var engine: SyncEngine
        /// Its lists, as the app gives them to the sync and takes them back.
        let host: SyncRuleHost
        /// TextMouth's own editor on it, as the iPhone has one.
        let editor = PhoneFileEditorHub()

        /// A device with the standard text rules, and no copy of the cleanup rules at `copy` yet.
        init(engine: SyncEngine, copy: URL) {
            self.engine = engine
            host = SyncRuleHost(
                service: TextSubstitutionService(rules: TextSubstitutionService.defaultRules), copy: copy,
                editorHoldsCopy: { [editor] in editor.holdsCleanupRules }
            )
        }

        /// The text rules' service.
        var service: TextSubstitutionService { host.service }

        /// The text rules called `name`, in the list's order: one, unless it stands there in several versions.
        func rules(_ name: String) -> [SubstitutionRule] { service.rules.filter { $0.name == name } }

        /// The first text rule called `name`.
        func rule(_ name: String) throws -> SubstitutionRule { try XCTUnwrap(rules(name).first, name) }

        /// The patterns of the text rules that are no standard ones, in the list's order.
        var added: [String] {
            let standard = Set(TextSubstitutionService.defaultRules.map(\.pattern))
            return service.rules.map(\.pattern).filter { !standard.contains($0) }
        }

        /// The patterns in the copy of the cleanup rules; nil without a copy that can be used.
        var cleanup: [String]? {
            guard let bytes = try? Data(contentsOf: host.copy) else { return nil }
            return try? TranscriptCleanupRuleSet.decoded(bytes).rules.map(\.pattern)
        }

        /// Saves a copy of the cleanup rules that writes each of `rules`' values for its key.
        func saveCleanup(_ rules: KeyValuePairs<String, String>) throws {
            let list = rules.map { #"{"pattern": "\#($0.key)", "replacement": "\#($0.value)"}"# }.joined(separator: ", ")
            try Data(#"{"version": 2, "date": "2026-12-21", "about": "Mine", "rules": [\#(list)]}"#.utf8).write(to: host.copy)
        }

        /// One whole sync in `folder`, as `SyncCenter` and the library go about one. `meanwhile` is what the listener
        /// does while the merge is made.
        /// - Returns: The lists the merge did not reach.
        @discardableResult
        func sync(in folder: SyncFolder, meanwhile: () throws -> Void = {}) async throws -> Set<SyncRuleList> {
            let library = Library()
            try await engine.record(library: library, rules: host.files())
            _ = try await engine.exchange(in: folder)
            let files = host.files()
            try await engine.record(library: library, rules: files)
            let application = await engine.application(for: library, rules: files, voices: nil)
            try meanwhile()
            let waiting = host.apply(application.rules)
            let keys = application.appliedKeys.filter { key in key.ruleList.map { !waiting.contains($0) } ?? true }
            try await engine.didApply(application, keys: keys)
            return waiting
        }

        /// How many changes the device would send now.
        func unsent() async throws -> Int {
            try await engine.record(library: Library(), rules: host.files()).recorded
        }

        /// The text rules that the settings name as standing in several versions.
        func namesOfVersions() async -> [String] {
            let versions = await engine.ruleVersions()[.text] ?? []
            return SyncRules.namesOfVersions(versions, among: service.rules)
        }
    }

    /// Two devices over one sync folder.
    private func makeDevices() throws -> (world: SyncTwoDevices, mac: Device, phone: Device) {
        let rules = try SubstitutionFileSandbox.capture()
        addTeardownBlock { rules.restore() }
        let sandbox = try makeSandboxDirectory("sync-rules")
        let world = try SyncTwoDevices(sandbox: sandbox)
        return (
            world, Device(engine: world.mac.engine, copy: sandbox.appendingPathComponent("mac-cleanup.json")),
            Device(engine: world.phone.engine, copy: sandbox.appendingPathComponent("phone-cleanup.json"))
        )
    }

    /// Two rules of a listener's own.
    private let bree = SubstitutionRule(pattern: "Bree", replacement: "Bray")
    private let hobbiton = SubstitutionRule(pattern: "Hobbiton", replacement: "Hobbit town")

    // MARK: - There and Back

    /// What the Mac adds reaches the iPhone, which has no copy of the cleanup rules yet, and what the iPhone then turns
    /// off and deletes reaches the Mac, whose copy stays, with everything else in it. Nothing that arrived is sent back.
    func testRulesTravelBothWays() async throws {
        let (world, mac, phone) = try makeDevices()
        mac.service.addRule(bree)
        try mac.saveCleanup(["Froddo": "Frodo"])
        for device in [mac, phone] { try await device.sync(in: world.folder) }

        XCTAssertEqual(phone.added, ["Bree"])
        XCTAssertEqual(phone.cleanup, ["Froddo"])
        let sentByThePhone = try await phone.unsent()
        XCTAssertEqual(sentByThePhone, 0)

        phone.service.toggleRule(id: try XCTUnwrap(phone.service.rules.last).id)
        try phone.saveCleanup([:])
        for device in [phone, mac] { try await device.sync(in: world.folder) }

        XCTAssertEqual(mac.service.rules.last?.isEnabled, false)
        XCTAssertEqual(mac.cleanup, [])
        XCTAssertTrue(try String(contentsOf: mac.host.copy, encoding: .utf8).contains(#""about": "Mine""#))
        let sentByTheMac = try await mac.unsent()
        XCTAssertEqual(sentByTheMac, 0)
    }

    /// Lists made before the devices ever synced are put together: what either added or deleted, and what it turned off.
    func testListsMadeBeforeTheFirstSyncArePutTogether() async throws {
        let (world, mac, phone) = try makeDevices()
        mac.service.addRule(bree)
        mac.service.removeRule(id: try mac.rule("Mrs.").id)
        try mac.saveCleanup(["Froddo": "Frodo"])
        phone.service.addRule(hobbiton)
        phone.service.toggleRule(id: try phone.rule("Dr.").id)
        try phone.saveCleanup(["Sam wise": "Samwise"])
        for device in [mac, phone, mac] { try await device.sync(in: world.folder) }

        for device in [mac, phone] {
            XCTAssertEqual(Set(device.added), ["Bree", "Hobbiton"])
            XCTAssertEqual(device.rules("Mrs."), [])
            XCTAssertEqual(device.rules("Dr.").map(\.isEnabled), [false])
            XCTAssertEqual(Set(device.cleanup ?? []), ["Froddo", "Sam wise"])
        }
    }

    /// Reset to Defaults on one device brings each standard rule back on the other, in its place and turned on, and
    /// takes the rules added on either.
    func testAResetReachesTheOtherDevice() async throws {
        let (world, mac, phone) = try makeDevices()
        mac.service.addRule(bree)
        mac.service.removeRule(id: try mac.rule("Mrs.").id)
        mac.service.toggleRule(id: try mac.rule("Prof.").id)
        for device in [mac, phone] { try await device.sync(in: world.folder) }
        XCTAssertFalse(SyncRules(text: phone.service.rules).isStandard)

        phone.service.resetToDefaults()
        for device in [phone, mac] { try await device.sync(in: world.folder) }
        XCTAssertTrue(SyncRules(text: mac.service.rules).isStandard)
        let sentByTheMac = try await mac.unsent()
        XCTAssertEqual(sentByTheMac, 0)
    }

    /// The same rule changed on both before they met stands on both in both versions, and is named there until one of
    /// them is deleted.
    func testTheSameRuleChangedOnBothIsNamedOnBoth() async throws {
        let (world, mac, phone) = try makeDevices()
        for (device, replacement) in [(mac, "Doc"), (phone, "Physician")] {
            var doctor = try device.rule("Dr.")
            doctor.replacement = replacement
            device.service.updateRule(doctor)
        }
        for device in [mac, phone, mac] { try await device.sync(in: world.folder) }
        for device in [mac, phone] {
            XCTAssertEqual(Set(device.rules("Dr.").map(\.replacement)), ["Doc", "Physician"])
            let names = await device.namesOfVersions()
            XCTAssertEqual(names, ["Dr."])
        }

        phone.service.removeRule(id: try phone.rule("Dr.").id)
        for device in [phone, mac] { try await device.sync(in: world.folder) }
        for device in [mac, phone] {
            XCTAssertEqual(device.rules("Dr.").count, 1)
            let names = await device.namesOfVersions()
            XCTAssertEqual(names, [])
        }
    }

    // MARK: - What Is No Deletion

    /// A device whose rules file is gone shows the standard rules in its place. The rules it lacks then were not
    /// deleted: they come back from the other device, beside one added meanwhile. After that a rule that goes is a
    /// deleted one again.
    func testAListWhoseFileIsGoneGetsItsRulesBack() async throws {
        let (world, mac, phone) = try makeDevices()
        mac.service.addRule(bree)
        for device in [mac, phone] { try await device.sync(in: world.folder) }
        XCTAssertEqual(phone.added, ["Bree"])

        try SubstitutionFileSandbox.capture().removeSavedRules()
        phone.service.loadRules()
        XCTAssertTrue(phone.service.rulesMayLackTheirOwn)
        XCTAssertEqual(phone.added, [])
        phone.service.addRule(hobbiton)
        for device in [phone, mac] { try await device.sync(in: world.folder) }

        for device in [mac, phone] { XCTAssertEqual(Set(device.added), ["Bree", "Hobbiton"]) }
        XCTAssertFalse(phone.service.rulesMayLackTheirOwn)
        phone.service.removeRule(id: try XCTUnwrap(phone.service.rules.first { $0.pattern == "Bree" }).id)
        for device in [phone, mac] { try await device.sync(in: world.folder) }
        XCTAssertEqual(mac.added, ["Hobbiton"])
    }

    /// A device that starts again still knows what its lists held: a rule deleted then is deleted on the other too.
    func testADeletionAfterARestartReachesTheOtherDevice() async throws {
        let devices = try makeDevices()
        let mac = devices.mac, phone = devices.phone
        var world = devices.world
        mac.service.addRule(bree)
        for device in [mac, phone] { try await device.sync(in: world.folder) }

        try world.restart(\.phone)
        phone.engine = world.phone.engine
        phone.service.removeRule(id: try XCTUnwrap(phone.service.rules.last).id)
        for device in [phone, mac] { try await device.sync(in: world.folder) }

        XCTAssertEqual(mac.added, [])
    }

    /// A copy of the cleanup rules that can't be used, as in the middle of an edit, or that is empty, as a write cut
    /// short leaves one, sends nothing, and nothing is written over it. Mended, it syncs again, its edit together with
    /// what came meanwhile.
    func testACopyInTheMiddleOfAnEditIsLeftAlone() async throws {
        let (world, mac, phone) = try makeDevices()
        try mac.saveCleanup(["Froddo": "Frodo", "Sam wise": "Samwise"])
        for device in [mac, phone] { try await device.sync(in: world.folder) }

        try phone.saveCleanup(["Froddo": "Frodo", "Sam wise": "Samwise", "Bree town": "Bree"])
        for unfinished in [#"{"version": 2,"#, ""] {
            try Data(unfinished.utf8).write(to: mac.host.copy)
            for device in [phone, mac, phone] { try await device.sync(in: world.folder) }
            XCTAssertEqual(try String(contentsOf: mac.host.copy, encoding: .utf8), unfinished)
            XCTAssertEqual(phone.cleanup?.count, 3)
        }

        try mac.saveCleanup(["Froddo": "Frodo"])
        for device in [mac, phone] { try await device.sync(in: world.folder) }
        for device in [mac, phone] { XCTAssertEqual(Set(device.cleanup ?? []), ["Froddo", "Bree town"]) }
    }

    // MARK: - Edits Under Way

    /// While the iPhone's editor holds the cleanup rules, whose Save writes their whole file, the other device's rules
    /// wait. They come in once it has closed.
    func testAnOpenEditorKeepsTheCleanupRulesAsTheyAre() async throws {
        let (world, mac, phone) = try makeDevices()
        try mac.saveCleanup(["Froddo": "Frodo"])
        try await mac.sync(in: world.folder)
        let editor = phone.editor
        editor.isCleanUpSheetOpen = true
        _ = await editor.editCleanupRules {
            XCTAssertTrue(editor.holdsCleanupRules, "the rules are being read for the editor")
            return .success(PhoneFileEditorDocument(
                kind: .cleanupRules, title: "Cleanup Rules", text: "", save: { _ in .saved(announcement: nil) }, close: {}
            ))
        }
        XCTAssertNotNil(editor.screen)

        try await phone.sync(in: world.folder)
        XCTAssertNil(phone.cleanup)

        editor.isCleanUpSheetOpen = false
        XCTAssertFalse(editor.holdsCleanupRules)
        try await phone.sync(in: world.folder)
        XCTAssertEqual(phone.cleanup, ["Froddo"])
    }

    /// What the listener changes while a merge is made stands: that list waits for the next sync, which puts both
    /// together.
    func testAListChangedWhileAMergeIsMadeKeepsTheChange() async throws {
        let (world, mac, phone) = try makeDevices()
        mac.service.addRule(bree)
        try mac.saveCleanup(["Froddo": "Frodo"])
        try await mac.sync(in: world.folder)

        let waiting = try await phone.sync(in: world.folder) {
            phone.service.addRule(hobbiton)
            try phone.saveCleanup(["Sam wise": "Samwise"])
        }
        XCTAssertEqual(waiting, [.text, .cleanup])
        XCTAssertEqual(phone.added, ["Hobbiton"])
        XCTAssertEqual(phone.cleanup, ["Sam wise"])

        let stillWaiting = try await phone.sync(in: world.folder)
        XCTAssertEqual(stillWaiting, [])
        XCTAssertEqual(Set(phone.added), ["Bree", "Hobbiton"])
        XCTAssertEqual(Set(phone.cleanup ?? []), ["Froddo", "Sam wise"])
    }

    /// Nothing is written while the library is being moved, since the copy may have passed the lists' files already.
    /// The rules come in at the next sync.
    func testNothingIsWrittenWhileTheLibraryIsBeingMoved() async throws {
        let (world, mac, phone) = try makeDevices()
        mac.service.addRule(bree)
        try mac.saveCleanup(["Froddo": "Frodo"])
        try await mac.sync(in: world.folder)

        do {
            let move = try StorageBoundary.shared.holdWork(for: .movingDataDirectory)
            defer { move.release() }
            let waiting = try await phone.sync(in: world.folder)
            XCTAssertEqual(waiting, [.text, .cleanup])
        }
        XCTAssertEqual(phone.added, [])
        XCTAssertNil(phone.cleanup)

        try await phone.sync(in: world.folder)
        XCTAssertEqual(phone.added, ["Bree"])
        XCTAssertEqual(phone.cleanup, ["Froddo"])
    }

    /// An edit saved after the other device deleted its rule is added at the end of the list, and is never dropped.
    func testAnEditOfARuleDeletedElsewhereIsKept() async throws {
        let (world, mac, phone) = try makeDevices()
        mac.service.addRule(bree)
        for device in [mac, phone] { try await device.sync(in: world.folder) }
        var edited = try XCTUnwrap(phone.service.rules.last)
        mac.service.removeRule(id: bree.id)
        for device in [mac, phone] { try await device.sync(in: world.folder) }
        XCTAssertEqual(phone.added, [])

        edited.replacement = "Brie"
        phone.service.updateRule(edited)
        XCTAssertEqual(phone.service.rules.last?.replacement, "Brie")
    }
}
