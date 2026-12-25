import Foundation
import TextMouthBase
import TextMouthParsers
import XCTest
@testable import TextMouth

/// The rules that sync (FR117): what each device sends of its two lists, and
/// what becomes of changes that several devices made before they met. Pure:
/// each test plays its devices with `Device`, without a sync folder.
final class SyncRulesTests: XCTestCase {
    // MARK: - What a List Sends

    /// The standard rules send nothing, whatever IDs they have here.
    func testAnUntouchedListSendsNothing() {
        XCTAssertEqual(SyncRules(text: TextSubstitutionService.defaultRules).values, [:])
        XCTAssertEqual(SyncRules(text: Self.standard.map(Self.withAnotherID)).values, [:])
        XCTAssertEqual(SyncRules(cleanup: Data())?.values, [:])
    }

    /// A list that lacks a standard rule counts as one it was deleted from, so
    /// a rule added to the standard ones would be deleted on every device by a
    /// list made before it. Whoever adds one has to tell such lists apart first.
    func testTheStandardRulesAreTheOnesEveryListStartedWith() {
        XCTAssertEqual(Self.standard.map(\.name), [
            "Mr.", "Mrs.", "Dr.", "Prof.", "St.", "vs.", "etc.", "e.g.", "i.e.", "Skip URLs", "Skip emails",
            "Skip footnote brackets", "Skip footnote parens", "Em dash to pause", "Collapse whitespace",
        ])
    }

    /// One switch sends one entry, and one new rule sends itself and the order.
    func testOneChangeSendsOnlyThatChange() {
        var device = Device("a")
        device.text[2].isEnabled = false
        XCTAssertEqual(device.record().map(\.key), [.rule(.text, id: Self.id(of: Self.standard[2]))])
        device.text.append(Self.rule("Hobbiton", "Hobbit town"))
        XCTAssertEqual(Set(device.record().map(\.key)), [.ruleOrder(.text), .rule(.text, id: Self.id(of: device.text[15]))])
        XCTAssertEqual(device.record(), [])
    }

    // MARK: - Changes on Both Devices

    /// Different rules changed, added, and deleted: every change stands on both.
    func testChangesToDifferentRulesAllStand() {
        var mac = Device("a"), phone = Device("b")
        mac.text[0].replacement = "Mistah"
        mac.text.append(Self.rule("Hobbiton", "Hobbit town"))
        phone.text.remove(at: 1)
        phone.text[1].isEnabled = false
        phone.text.append(Self.rule("Bree", "Bray"))
        Device.meet(&mac, &phone)
        for device in [mac, phone] {
            XCTAssertEqual(device.text.first?.replacement, "Mistah", device.name)
            XCTAssertEqual(device.text.map(\.name).contains("Mrs."), false, device.name)
            XCTAssertEqual(device.text.first { $0.name == "Dr." }?.isEnabled, false, device.name)
            XCTAssertEqual(Set(device.text.suffix(2).map(\.pattern)), ["Hobbiton", "Bree"], device.name)
        }
        XCTAssertEqual(mac.text.map(\.pattern), phone.text.map(\.pattern))
        XCTAssertEqual(mac.versions, [])
    }

    /// The same rule changed on both: both versions stand side by side, the
    /// later one first, and both devices know them for versions of one rule.
    func testTheSameRuleChangedOnBothStandsInBothVersions() {
        var mac = Device("a"), phone = Device("b")
        mac.text[2].replacement = "Doc"
        mac.record()
        phone.text[2].replacement = "Physician"
        Device.meet(&mac, &phone)
        for device in [mac, phone] {
            XCTAssertEqual(device.text[2...3].map(\.replacement), ["Physician", "Doc"], device.name)
            XCTAssertEqual(device.text.count, 16, device.name)
            XCTAssertEqual(device.versions, [device.text[2...3].map(Self.id(of:)).sorted()], device.name)
        }
        // Deleting one settles it on both.
        phone.text.remove(at: 3)
        Device.meet(&mac, &phone)
        XCTAssertEqual(mac.text.map(\.replacement), phone.text.map(\.replacement))
        XCTAssertEqual(mac.text[2].replacement, "Physician")
        XCTAssertEqual(mac.versions + phone.versions, [])
    }

    /// However often a device changed the rule before they met, the versions
    /// are known for the same rule's; three devices keep three.
    func testARuleChangedSeveralTimesOnThreeDevicesStandsInThreeVersions() {
        var devices = [Device("a"), Device("b"), Device("c")]
        for (index, replacement) in ["Doc", "Physician", "Medic"].enumerated() {
            devices[index].text[2].replacement = "Dock"
            devices[index].record()
            devices[index].text[2].replacement = replacement
        }
        for (one, other) in [(0, 1), (1, 2), (0, 2), (0, 1)] {
            var first = devices[one], second = devices[other]
            Device.meet(&first, &second)
            devices[one] = first
            devices[other] = second
        }
        for device in devices {
            XCTAssertEqual(Set(device.text[2...4].map(\.replacement)), ["Doc", "Physician", "Medic"], device.name)
            XCTAssertEqual(device.versions.map(\.count), [3], device.name)
            XCTAssertEqual(device.text.map(\.replacement), devices[0].text.map(\.replacement), device.name)
        }
    }

    /// Changing one of two versions settles them: both rules stay, as two.
    func testChangingOneOfTwoVersionsSettlesThem() {
        var mac = Device("a"), phone = Device("b")
        mac.text[2].replacement = "Doc"
        phone.text[2].replacement = "Physician"
        Device.meet(&mac, &phone)
        mac.text[3].pattern = "\\bDrs\\."
        Device.meet(&mac, &phone)
        XCTAssertEqual(mac.text.count, 16)
        XCTAssertEqual(mac.versions + phone.versions, [])
        XCTAssertEqual(mac.text.map(\.pattern), phone.text.map(\.pattern))
    }

    /// A rule changed on one device and then turned on, or renamed, on the
    /// other stands as both left it, side by side and named, for a standard
    /// rule and one of the listener's own: the earlier text would else be in
    /// force again without a word. Changing or deleting either settles them.
    func testARuleTurnedOnHereAndChangedThereIsNamed() {
        let settling: [(inout [SubstitutionRule], Int) -> Void] = [
            { rules, place in rules[place].replacement = "Settled" }, { rules, place in rules.remove(at: place) },
        ]
        for place in [2, 15] {
            for (version, settle) in settling.flatMap({ [(0, $0), (1, $0)] }) {
                var mac = Device("a"), phone = Device("b")
                mac.text.append(Self.rule("Bree", "Bray"))
                mac.text.append(Self.rule("Hobbiton", "Hobbit town"))
                mac.text[place].isEnabled = false
                Device.meet(&mac, &phone)

                mac.text[place].replacement = "Changed"
                mac.text[place].isEnabled = true
                mac.record()
                phone.text[place].isEnabled = true
                Device.meet(&mac, &phone)
                for device in [mac, phone] {
                    XCTAssertEqual(device.text.count, 18, device.name)
                    XCTAssertTrue(device.text[place...place + 1].contains { $0.replacement == "Changed" }, device.name)
                    XCTAssertEqual(device.versions, [device.text[place...place + 1].map(Self.id(of:)).sorted()], device.name)
                }

                settle(&phone.text, place + version)
                Device.meet(&mac, &phone)
                XCTAssertEqual(mac.versions + phone.versions, [], "rule \(place), version \(version)")
                XCTAssertEqual(mac.text.map(\.replacement), phone.text.map(\.replacement))
            }
        }
    }

    /// A rule added again on the device that changed it is no other device's version of it.
    func testARuleAddedAgainIsNoVersion() {
        var mac = Device("a"), phone = Device("b")
        mac.text[2].replacement = "Doc"
        mac.record()
        mac.text.append(Self.withAnotherID(Self.standard[2]))
        Device.meet(&mac, &phone)
        XCTAssertEqual(phone.text.count, 16)
        XCTAssertEqual(mac.versions + phone.versions, [])
    }

    /// Deleted on one device and changed on the other: the changed rule stays,
    /// whichever came first.
    func testAChangedRuleOutlivesItsDeletionElsewhere() {
        for deletesFirst in [true, false] {
            var mac = Device("a"), phone = Device("b")
            if deletesFirst { mac.text.remove(at: 2); mac.record() }
            phone.text[2].replacement = "Physician"
            phone.record()
            if !deletesFirst { mac.text.remove(at: 2) }
            Device.meet(&mac, &phone)
            XCTAssertEqual(mac.text.map(\.replacement).contains("Physician"), true)
            XCTAssertEqual(mac.text.map(\.replacement).contains("Doctor"), false)
            XCTAssertEqual(mac.text.map(\.replacement), phone.text.map(\.replacement))
        }
    }

    /// Reset to Defaults on one device takes the other's known rules with it,
    /// and leaves a rule added there meanwhile.
    func testAResetLeavesARuleAddedElsewhereMeanwhile() {
        var mac = Device("a"), phone = Device("b")
        mac.text.append(Self.rule("Hobbiton", "Hobbit town"))
        mac.text.remove(at: 0)
        Device.meet(&mac, &phone)
        phone.text.append(Self.rule("Bree", "Bray"))
        mac.text = TextSubstitutionService.defaultRules
        Device.meet(&mac, &phone)
        XCTAssertEqual(phone.text.map(\.name).prefix(15), Self.standard.map(\.name)[...])
        XCTAssertEqual(phone.text.dropFirst(15).map(\.pattern), ["Bree"])
        XCTAssertEqual(mac.text.map(\.pattern), phone.text.map(\.pattern))
    }

    /// The later of two orders holds, on both devices.
    func testTheLaterOrderHolds() {
        var mac = Device("a"), phone = Device("b")
        mac.text.swapAt(0, 1)
        mac.record()
        phone.text.swapAt(5, 6)
        Device.meet(&mac, &phone)
        XCTAssertEqual(mac.text.map(\.name), phone.text.map(\.name))
        XCTAssertEqual(phone.text[5...6].map(\.name), ["etc.", "vs."])
        XCTAssertEqual(phone.text[0].name, "Mr.")
    }

    /// Once two devices have met, neither has anything left to say, and meeting
    /// again changes nothing.
    func testMeetingAgainChangesNothing() {
        var mac = Device("a"), phone = Device("b")
        mac.text[2].replacement = "Doc"
        mac.text.append(Self.rule("Hobbiton", "Hobbit town"))
        phone.text[2].replacement = "Physician"
        phone.text.append(Self.rule("Bree", "Bray"))
        Device.meet(&mac, &phone)
        let settled = mac.text
        XCTAssertEqual(mac.record() + phone.record(), [])
        Device.meet(&mac, &phone)
        XCTAssertEqual(mac.text, settled)
    }

    /// Three devices that change rules and meet at random end with one list,
    /// have nothing left to say, and hold exactly the rules whose last change
    /// anywhere wasn't a deletion.
    func testRandomChangesOnThreeDevicesEndInOneList() {
        var random = KFXSeededGenerator(seed: 117)
        for round in 0..<150 {
            var devices = [Device("a"), Device("b"), Device("c")]
            var stands = Dictionary(uniqueKeysWithValues: Self.standard.map { (Self.id(of: $0), true) })
            for step in 0..<Int.random(in: 1...14, using: &random) {
                let place = Int.random(in: 0..<3, using: &random)
                if Int.random(in: 0..<4, using: &random) == 0 {
                    var one = devices[place], other = devices[(place + 1) % 3]
                    Device.meet(&one, &other)
                    devices[place] = one
                    devices[(place + 1) % 3] = other
                    continue
                }
                Self.changeAtRandom(&devices[place].text, step: "\(round).\(step)", using: &random)
                for entry in devices[place].record() {
                    if case .rule(_, let id) = entry.key { stands[id] = entry.value != .null }
                }
            }
            for (one, other) in [(0, 1), (1, 2), (0, 2), (0, 1), (1, 2)] {
                var first = devices[one], second = devices[other]
                Device.meet(&first, &second)
                devices[one] = first
                devices[other] = second
            }
            let expected = Set(stands.filter(\.value).keys)
            for place in devices.indices {
                XCTAssertEqual(SyncRules(text: devices[place].text), SyncRules(text: devices[0].text), "round \(round), device \(place)")
                XCTAssertEqual(Set(devices[place].text.map(Self.id(of:))), expected, "round \(round), device \(place)")
                XCTAssertEqual(devices[place].record(), [], "round \(round), device \(place)")
            }
        }
    }

    /// Makes one change to `rules` as a person can: a rule added, changed,
    /// deleted, moved, or turned on or off, or, now and then, a reset.
    private static func changeAtRandom(_ rules: inout [SubstitutionRule], step: String, using random: inout KFXSeededGenerator) {
        guard let place = rules.indices.randomElement(using: &random) else {
            rules = TextSubstitutionService.defaultRules
            return
        }
        switch Int.random(in: 0..<11, using: &random) {
        case 0...2: rules.append(rule("new \(step)", "word"))
        case 3...5: rules[place].replacement = "changed \(step)"
        case 6, 7: rules.remove(at: place)
        case 8: rules.swapAt(place, 0)
        case 9: rules[place].isEnabled.toggle()
        default: rules = TextSubstitutionService.defaultRules
        }
    }

    /// A rule keeps its ID on its device through a merge, a rule that stands
    /// twice in a list still does, and one that came from elsewhere is new.
    func testAMergeKeepsWhatIsHere() {
        var mac = Device("a"), phone = Device("b")
        mac.text.append(Self.rule("Bree", "Bray"))
        mac.text.append(Self.rule("Bree", "Bray"))
        let ids = mac.text.map(\.id)
        phone.text.append(Self.rule("Hobbiton", "Hobbit town"))
        Device.meet(&mac, &phone)
        XCTAssertEqual(mac.text.filter { $0.pattern != "Hobbiton" }.map(\.id), ids)
        XCTAssertEqual(phone.text.filter { $0.pattern == "Bree" }.count, 1)
    }

    /// A rule of a later TextMouth that this one can't use is left out, and its
    /// key stays unapplied.
    func testARuleThisTextMouthCannotUseIsLeftOut() {
        let key = SyncKey.rule(.text, id: String(repeating: "a", count: 32))
        let entry = SyncEntry(
            key: key, value: .object(["rule": .object(["pattern": .string("x"), "sounds": .string("ks")])]),
            stamp: SyncStamp(wall: 1, counter: 0, device: "z"), byHand: false
        )
        let merged = SyncRules(text: Self.standard).merged(with: [key: entry])
        XCTAssertTrue(merged.rules.isStandard)
        XCTAssertEqual(merged.applied, [])
    }

    // MARK: - The Names of Several Versions

    /// The line above the rules names each rule once, as its first version
    /// there is named, and no rule of which one version is left. A text rule is
    /// called by its name, or else its pattern, and a cleanup rule by its
    /// pattern.
    func testEachRuleInSeveralVersionsIsNamedOnce() throws {
        let doctors = ["Doc", "Physician"].map { SubstitutionRule(name: "Dr.", pattern: "Dr", replacement: $0) }
        let towns = ["Bray", "Bry", "Brie"].map { Self.rule("Bree", $0) }
        let versions = [doctors, towns].map { $0.map(Self.id(of:)).sorted() }

        XCTAssertEqual(SyncRules.namesOfVersions(versions, among: Self.standard + doctors + towns), ["Dr.", "Bree"])
        XCTAssertEqual(SyncRules.namesOfVersions(versions, among: doctors + towns.dropLast(2)), ["Dr."])
        XCTAssertEqual(SyncRules.namesOfVersions(versions, among: Self.standard + [doctors[0], doctors[0]]), [])
        XCTAssertEqual(SyncRules.namesOfVersions([], among: doctors), [])

        let set = try TranscriptCleanupRuleSet.decoded(Data(#"""
        {"version": 1, "date": "2026-12-21", "rules": [
          {"pattern": "Froddo", "replacement": "Frodo"}, {"pattern": "Froddo", "replacement": "Frodo Baggins"}
        ]}
        """#.utf8))
        let ids = try XCTUnwrap(SyncRules(cleanup: JSONEncoder().encode(set))).rules.map(\.id)
        XCTAssertEqual(SyncRules.namesOfVersions([ids], among: set.rules), ["Froddo"])
        XCTAssertEqual(SyncRules.namesOfVersions([ids], among: Array(set.rules.prefix(1))), [])
    }

    // MARK: - The Cleanup Rules

    /// The cleanup rules merge as the text rules do. The file keeps its other
    /// fields, the user's own fields of a rule included, and reads back as the
    /// same rules.
    func testTheCleanupFileKeepsWhatElseItHolds() throws {
        let mine = Data(#"""
        {"version": 3, "date": "2026-12-01", "about": "Mine", "series": "Shire", "rules": [
          {"pattern": "Froddo", "replacement": "Frodo", "heard": "chapter 1"}, {"pattern": "Bree town", "replacement": "Bree"}
        ]}
        """#.utf8)
        let here = try XCTUnwrap(SyncRules(cleanup: mine))
        let gone = SyncKey.rule(.cleanup, id: here.rules[1].id)
        let other = try XCTUnwrap(SyncRules(cleanup: Data(
            #"{"version": 4, "date": "2026-12-20", "rules": [{"pattern": "Sam wise", "replacement": "Samwise"}]}"#.utf8
        )))
        var winners = other.values
        winners[gone] = .null
        let merged = here.merged(with: Dictionary(uniqueKeysWithValues: winners.map { key, value in
            (key, SyncEntry(key: key, value: value, stamp: SyncStamp(wall: 5, counter: 0, device: "b"), byHand: false))
        })).rules
        let file = try XCTUnwrap(merged.cleanupFile(from: mine))
        XCTAssertEqual(String(decoding: file, as: UTF8.self), #"""
        {
          "version": 4,
          "date": "2026-12-20",
          "about": "Mine",
          "rules": [
            {
              "pattern": "Sam wise",
              "replacement": "Samwise",
              "wholeWord": true
            },
            {
              "pattern": "Froddo",
              "replacement": "Frodo",
              "wholeWord": true,
              "heard": "chapter 1"
            }
          ],
          "series": "Shire"
        }

        """#)
        XCTAssertEqual(SyncRules(cleanup: file), merged)
    }

    /// A file that can't be used, as in the middle of an edit, is no list at
    /// all, so nothing is sent for it.
    func testAnUnusableCleanupFileIsNoList() {
        XCTAssertNil(SyncRules(cleanup: Data(#"{"version": 1, "date": "2026-12-01", "rules": [{"pattern": "Froddo"}]}"#.utf8)))
        XCTAssertNil(SyncRules(cleanup: Data(#"{"version": 1, "date": "2026-12-01", "rules": ["#.utf8)))
    }

    // MARK: - Keys

    /// Each key reads back from its text, and one that names no list or no ID is no key.
    func testTheKeysReadBackFromTheirTexts() {
        for key in [SyncKey.rule(.text, id: Self.id(of: Self.standard[0])), .ruleOrder(.cleanup), .ruleEdition(.cleanup)] {
            XCTAssertEqual(SyncKey(text: key.text), key)
        }
        for text in ["rule/text/Mr", "rule/web/" + Self.id(of: Self.standard[0]), "ruleOrder/web", "rule/text"] {
            XCTAssertNil(SyncKey(text: text), text)
        }
    }

    // MARK: - Two Devices

    /// The standard text rules.
    private static let standard = TextSubstitutionService.defaultRules

    /// The same rule as another device has it.
    private static func withAnotherID(_ rule: SubstitutionRule) -> SubstitutionRule {
        SubstitutionRule(
            name: rule.name, pattern: rule.pattern, replacement: rule.replacement, isRegex: rule.isRegex,
            isEnabled: rule.isEnabled, caseSensitive: rule.caseSensitive, wholeWord: rule.wholeWord
        )
    }

    /// A plain rule that replaces `pattern` with `replacement`.
    private static func rule(_ pattern: String, _ replacement: String) -> SubstitutionRule {
        SubstitutionRule(pattern: pattern, replacement: replacement)
    }

    /// The ID the sync gives `rule`.
    private static func id(of rule: SubstitutionRule) -> String { SyncRules(text: [rule]).rules[0].id }

    /// A device with its text rules, playing the engine's part: it compares its
    /// list with what it last recorded or applied, and stamps what differs.
    private struct Device {
        let name: String
        var text: [SubstitutionRule]
        private var baseline: [SyncKey: JSONValue] = [:]
        private var winners: [SyncKey: SyncEntry] = [:]
        /// One clock for all devices: each change is later than those before it.
        nonisolated(unsafe) private static var clock: Int64 = 0

        /// A device named `name` with the standard rules, under IDs of its own.
        init(_ name: String) {
            self.name = name
            text = SyncRulesTests.standard.map(SyncRulesTests.withAnotherID)
        }

        /// The versions of one rule that stand side by side here.
        var versions: [[String]] { SyncRules.versions(of: .text, in: winners) }

        /// Stamps and keeps what changed since the last time, and returns it.
        @discardableResult
        mutating func record() -> [SyncEntry] {
            let now = SyncRules(text: text).values
            var changes: [SyncKey: JSONValue] = [:]
            for key in Set(now.keys).union(baseline.keys) {
                let before = baseline[key] ?? SyncRules.untouched(key), after = now[key] ?? SyncRules.untouched(key)
                if !SyncValueCoding.isSame(before, after, for: key) { changes[key] = after }
            }
            SyncRules.nameReplaced(in: &changes, of: .text, from: baseline, to: now)
            Self.clock += 1
            let entries = changes.map { key, value in
                SyncEntry(key: key, value: value, stamp: SyncStamp(wall: Self.clock, counter: 0, device: name), byHand: false)
            }
            for entry in entries {
                winners[entry.key] = entry
                baseline[entry.key] = entry.value
            }
            return entries
        }

        /// Takes the other device's entries, puts them in the list, and keeps what the list holds now.
        private mutating func take(_ entries: [SyncKey: SyncEntry]) {
            winners.merge(entries) { mine, theirs in theirs.outranks(mine) ? theirs : mine }
            let merged = SyncRules(text: text).merged(with: winners)
            text = merged.rules.textRules(keeping: text)
            let own = merged.rules.values
            for key in merged.applied {
                let value = own[key] ?? SyncRules.untouched(key)
                let winner = winners[key]?.value ?? .null
                baseline[key] = SyncValueCoding.isSame(value, winner, for: key) ? winner : value
            }
        }

        /// Both devices record what changed, then each takes the other's.
        static func meet(_ one: inout Device, _ other: inout Device) {
            one.record()
            other.record()
            let theirs = other.winners
            other.take(one.winners)
            one.take(theirs)
        }
    }
}
