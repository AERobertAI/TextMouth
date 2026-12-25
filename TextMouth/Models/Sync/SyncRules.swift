import CryptoKit
import Foundation
import TextMouthBase
import TextMouthParsers

// SyncRules.swift: the two lists of rules that sync (FR117), the text rules
// and the rules of Clean Up Transcript: how each is read as the sync's values
// and written back, what changed in one, and how several devices' versions are
// put together. Pure: no file and no clock.
//
// A rule travels by itself, under a name made from what it does. Its ID won't
// do: each device makes its IDs at random, those of the standard rules too. A
// changed rule is then one name gone and another one there, so when two
// devices changed the same rule, both versions stand, and neither is lost.

/// A list of rules that syncs (FR117).
enum SyncRuleList: String, Codable, Sendable, CaseIterable {
    /// The text rules: substitutions.json.
    case text
    /// The rules of Clean Up Transcript: the user's copy of transcript-cleanup.json.
    case cleanup
}

/// A list of rules as the sync reads it.
struct SyncRules: Equatable, Sendable {
    /// One rule of the list.
    struct Rule: Equatable, Sendable {
        /// What the rule does, as a digest (`id(pattern:replacement:options:)`).
        let id: String
        /// Its fields, spelled as its file spells them.
        let value: JSONValue
    }

    /// Which list it is.
    let list: SyncRuleList
    /// The rules, in the order they apply. A rule that does the same as an earlier one is left out.
    let rules: [Rule]
    /// The version and the date of the cleanup rules, as one value; nil for the text rules, which have none.
    let edition: JSONValue?

    /// The list `list`, holding `rules`.
    init(_ list: SyncRuleList, rules: [Rule], edition: JSONValue? = nil) {
        self.list = list
        var seen = Set<String>()
        self.rules = rules.filter { seen.insert($0.id).inserted }
        self.edition = edition
    }

    // MARK: - Reading the Two Lists

    /// The text rules `rules`.
    init(text rules: [SubstitutionRule]) {
        self.init(.text, rules: rules.map { rule in
            Rule(id: Self.id(of: rule), value: .object([
                "name": .string(rule.name), "pattern": .string(rule.pattern), "replacement": .string(rule.replacement),
                "isRegex": .bool(rule.isRegex), "isEnabled": .bool(rule.isEnabled),
                "caseSensitive": .bool(rule.caseSensitive), "wholeWord": .bool(rule.wholeWord),
            ]))
        })
    }

    /// The cleanup rules in the file `bytes`; nil when they can't be used, as
    /// while the user is halfway through an edit. No bytes, for no copy, are no
    /// rules.
    init?(cleanup bytes: Data) {
        guard !bytes.isEmpty else {
            self.init(.cleanup, rules: [])
            return
        }
        guard let set = try? TranscriptCleanupRuleSet.decoded(bytes),
              let file = try? JSONDecoder().decode(JSONValue.self, from: bytes),
              case .array(let written)? = file["rules"], written.count == set.rules.count else { return nil }
        let rules = zip(set.rules, written).map { rule, value in
            // The fields TextMouth reads, as it reads them; any other field the user wrote stays with the rule.
            var fields: [String: JSONValue] = [:]
            if case .object(let members) = value { fields = members }
            fields["pattern"] = .string(rule.pattern)
            fields["replacement"] = .string(rule.replacement)
            fields["wholeWord"] = .bool(rule.wholeWord)
            return Rule(id: Self.id(of: rule), value: .object(fields))
        }
        self.init(.cleanup, rules: rules, edition: .object(["version": .integer(Int64(set.version)), "date": .string(set.date)]))
    }

    /// The ID of a rule that replaces `pattern` with `replacement` under
    /// `options`: the same on every device for a rule that does the same.
    private static func id(pattern: String, replacement: String, options: [Bool]) -> String {
        // The pattern's length keeps "ab" to "c" apart from "a" to "bc".
        let text = "\(pattern.utf8.count) \(pattern)\(replacement) \(options.map { $0 ? "1" : "0" }.joined())"
        // Two digits a byte. `String(format:)` takes six times as long, and an imported lexicon can bring thousands of
        // rules, each of which gets its ID several times in one sync.
        return SHA256.hash(data: Data(text.utf8)).prefix(16)
            .map { String($0 >> 4, radix: 16) + String($0 & 15, radix: 16) }.joined()
    }

    /// The ID of a text rule. Its name and whether it is on are no part of what it does.
    private static func id(of rule: SubstitutionRule) -> String {
        id(pattern: rule.pattern, replacement: rule.replacement, options: [rule.isRegex, rule.caseSensitive, rule.wholeWord])
    }

    /// The ID of a cleanup rule. Its evidence and its note are no part of what it does.
    private static func id(of rule: TranscriptCleanupRule) -> String {
        id(pattern: rule.pattern, replacement: rule.replacement, options: [rule.wholeWord])
    }

    /// The ID of the rule of `list` whose fields are `value`; nil when this
    /// TextMouth can't use it.
    private static func id(ofFields value: JSONValue, in list: SyncRuleList) -> String? {
        switch list {
        case .text:
            return textRule(value).map(id(of:))
        case .cleanup:
            guard let rule = SyncValueCoding.decode(TranscriptCleanupRule.self, from: value),
                  rule.validationFailure() == nil else { return nil }
            return id(of: rule)
        }
    }

    /// Whether `text` can be a rule's ID.
    static func isID(_ text: String) -> Bool {
        text.utf8.count == 32 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    // MARK: - Writing Them Back

    /// The text rule whose fields are `value`, with an ID of its own; nil when they are no rule's.
    private static func textRule(_ value: JSONValue) -> SubstitutionRule? {
        guard let pattern = value["pattern"]?.stringValue, let replacement = value["replacement"]?.stringValue else { return nil }
        let isOn = { (field: String) in value[field] == .bool(true) }
        return SubstitutionRule(
            name: value["name"]?.stringValue ?? "", pattern: pattern, replacement: replacement, isRegex: isOn("isRegex"),
            isEnabled: isOn("isEnabled"), caseSensitive: isOn("caseSensitive"), wholeWord: isOn("wholeWord")
        )
    }

    /// These text rules for the rules file. A rule that `current` holds keeps
    /// its ID there, by which an open editor knows it, and a rule that stands
    /// there twice still does.
    func textRules(keeping current: [SubstitutionRule]) -> [SubstitutionRule] {
        let held = Dictionary(grouping: current, by: Self.id(of:))
        return rules.flatMap { rule -> [SubstitutionRule] in
            guard let read = Self.textRule(rule.value) else { return [] }
            return held[rule.id]?.map { kept in
                var kept = kept
                kept.name = read.name
                kept.isEnabled = read.isEnabled
                return kept
            } ?? [read]
        }
    }

    /// The user's copy of the cleanup rules holding these: `file`, their copy
    /// as it is or TextMouth's own file, with the rules, the version, and the
    /// date changed, and everything else in it kept. Nil when `file` is no
    /// rules file.
    func cleanupFile(from file: Data) -> Data? {
        guard case .object(var members)? = try? JSONDecoder().decode(JSONValue.self, from: file) else { return nil }
        members["rules"] = .array(rules.map(\.value))
        if case .object(let edition)? = edition { members.merge(edition) { _, new in new } }
        return Data((Self.text(of: .object(members)) + "\n").utf8)
    }

    /// The fields of the cleanup rules' file and of its rules, in the order TextMouth's own file has them.
    private static let fieldOrder = [
        "format", "version", "date", "about", "rules", "examples", "pattern", "replacement", "wholeWord", "evidence", "note",
    ]

    /// `value` as JSON laid out for a person to read and edit, each field on
    /// a line of its own.
    private static func text(of value: JSONValue, indent: String = "") -> String {
        let inner = indent + "  "
        /// `lines` between two brackets; the brackets alone around none.
        func block(_ open: String, _ lines: [String], _ close: String) -> String {
            lines.isEmpty ? open + close : "\(open)\n\(lines.map { inner + $0 }.joined(separator: ",\n"))\n\(indent)\(close)"
        }
        switch value {
        case .array(let items):
            return block("[", items.map { text(of: $0, indent: inner) }, "]")
        case .object(let members):
            let place = { (field: String) in (fieldOrder.firstIndex(of: field) ?? fieldOrder.count, field) }
            return block("{", members.sorted { place($0.key) < place($1.key) }.map { field, value in
                "\(SyncValueCoding.canonicalText(of: .string(field))): \(text(of: value, indent: inner))"
            }, "}")
        default:
            return SyncValueCoding.canonicalText(of: value)
        }
    }

    // MARK: - As the Sync's Values

    /// The text rules every device starts with. They have been the same ones
    /// since the first TextMouth, so a list that lacks one is a list it was
    /// deleted from (`SyncRulesTests` holds them to that).
    private static let standardText = SyncRules(text: TextSubstitutionService.defaultRules)
    /// TextMouth's own cleanup rules, which are in use while there is no copy.
    private static let standardCleanup = SyncRules(cleanup: TranscriptCleanupRuleFile.builtInBytes() ?? Data())
        ?? SyncRules(.cleanup, rules: [])

    /// The list every device starts with, which nobody has changed.
    static func standard(_ list: SyncRuleList) -> SyncRules {
        switch list {
        case .text: standardText
        case .cleanup: standardCleanup
        }
    }

    /// Whether these are the rules every device starts with, in their order.
    var isStandard: Bool { rules == Self.standard(list).rules }

    /// The standard rules' fields by ID, for each list.
    private static let standardFields: [SyncRuleList: [String: JSONValue]] = Dictionary(
        uniqueKeysWithValues: SyncRuleList.allCases.map { list in
            (list, Dictionary(uniqueKeysWithValues: standard(list).rules.map { ($0.id, $0.value) }))
        }
    )

    /// A rule's fields as its entry holds them, beside the ID of the rule it
    /// replaced, if any (`nameReplaced(in:from:to:)`).
    private static func entryValue(_ fields: JSONValue, replacing old: String? = nil) -> JSONValue {
        var members = ["rule": fields]
        if let old { members["replaces"] = .string(old) }
        return .object(members)
    }

    /// The value of `key`, a rule's, in a list nobody has changed: a standard
    /// rule as it is, and nothing under any other key.
    static func untouched(_ key: SyncKey) -> JSONValue {
        guard case .rule(let list, let id) = key, let fields = standardFields[list]?[id] else { return .null }
        return entryValue(fields)
    }

    /// The list as a projection holds it: only what sets it apart from the
    /// standard one, whose rules need no entry. A standard rule that is gone
    /// is null, and the order is every rule's ID.
    var values: [SyncKey: JSONValue] {
        guard !isStandard else { return [:] }
        var values: [SyncKey: JSONValue] = [:]
        for rule in rules {
            let key = SyncKey.rule(list, id: rule.id), value = Self.entryValue(rule.value)
            if value != Self.untouched(key) { values[key] = value }
        }
        let ids = rules.map(\.id), standard = Self.standard(list).rules.map(\.id)
        for id in Set(standard).subtracting(ids) { values[.rule(list, id: id)] = .null }
        if ids != standard { values[.ruleOrder(list)] = .array(ids.map(JSONValue.string)) }
        if let edition { values[.ruleEdition(list)] = edition }
        return values
    }

    /// The order of the rules of `list` in the projection's `values`.
    private static func order(of list: SyncRuleList, in values: [SyncKey: JSONValue]) -> [String] {
        ids(values[.ruleOrder(list)]) ?? standard(list).rules.map(\.id)
    }

    /// The IDs an order's `value` holds, each once; nil for none.
    private static func ids(_ value: JSONValue?) -> [String]? {
        guard case .array(let items)? = value else { return nil }
        var seen = Set<String>()
        return items.compactMap(\.stringValue).filter { seen.insert($0).inserted }
    }

    // MARK: - What Changed

    /// Says in `changes`, for each new rule of `list` that took another's
    /// place, which rule it replaced, so that two devices' versions of one
    /// rule are known for that.
    ///
    /// A rule changed again keeps the first name: each device has then replaced
    /// the same rule, however often it changed it. Where two versions stand
    /// already, a change to one settles them, and the name is dropped.
    static func nameReplaced(
        in changes: inout [SyncKey: JSONValue], of list: SyncRuleList,
        from baseline: [SyncKey: JSONValue], to now: [SyncKey: JSONValue]
    ) {
        guard changes.keys.contains(where: { $0.ruleList == list }) else { return }
        let before = order(of: list, in: baseline)
        let replaced = { (id: String) in baseline[.rule(list, id: id)]?["replaces"]?.stringValue }
        var versions = Dictionary(before.compactMap(replaced).map { ($0, 1) }, uniquingKeysWith: +)
        // The replaced rule itself is one more, where another device's change kept it.
        for id in before where versions[id] != nil { versions[id]? += 1 }
        /// The rule that `id` stands for, unless two versions of that one are there.
        let settled = { (id: String) in replaced(id).flatMap { versions[$0] == 1 ? $0 : nil } }
        /// Notes under `id`, if it is among the changes, that it replaced `old`.
        func note(_ id: String, replacing old: String) {
            guard id != old, let fields = changes[.rule(list, id: id)]?["rule"] else { return }
            changes[.rule(list, id: id)] = entryValue(fields, replacing: old)
        }
        for id in before { if let old = settled(id) { note(id, replacing: old) } }
        // A rule that others here replaced already is one of several versions: changing it settles them too.
        for (new, old) in replacements(from: before, to: order(of: list, in: now)) where versions[old] == nil {
            note(new, replacing: settled(old) ?? old)
        }
    }

    /// The rules of `after` that stand where one of `before` stood, between
    /// the same neighbors, each with the one it replaced.
    private static func replacements(from before: [String], to after: [String]) -> [String: String] {
        let staying = Set(before).intersection(after)
        /// The rules of `order` that aren't in both, by the one of both they follow.
        func others(in order: [String]) -> [String?: [String]] {
            var groups: [String?: [String]] = [:]
            var last: String?
            for id in order {
                if staying.contains(id) { last = id } else { groups[last, default: []].append(id) }
            }
            return groups
        }
        let gone = others(in: before)
        return others(in: after).reduce(into: [:]) { pairs, group in
            for (new, old) in zip(group.value, gone[group.key] ?? []) { pairs[new] = old }
        }
    }

    // MARK: - Several Devices' Versions Together

    /// This device's list with the merged state `winners` in it, and the keys
    /// that are in it now. Every device makes the same list of the same state.
    ///
    /// A rule that a later TextMouth wrote, and this one can't use, is left
    /// out, its key unapplied.
    func merged(with winners: [SyncKey: SyncEntry]) -> (rules: SyncRules, applied: Set<SyncKey>) {
        var applied = Set<SyncKey>()
        var fields = Dictionary(uniqueKeysWithValues: rules.map { ($0.id, $0.value) })
        var order = rules.map(\.id), edition = edition
        var replaced: [String: String] = [:], stamps: [String: SyncStamp] = [:]
        for (key, entry) in winners where key.ruleList == list {
            switch key {
            case .rule(_, let id) where entry.value == .null:
                fields[id] = nil
            case .rule(_, let id):
                guard let rule = entry.value["rule"], Self.id(ofFields: rule, in: list) == id else { continue }
                fields[id] = rule
                replaced[id] = entry.value["replaces"]?.stringValue
                stamps[id] = entry.stamp
            case .ruleOrder:
                order = Self.ids(entry.value) ?? Self.standard(list).rules.map(\.id)
            case .ruleEdition where entry.value == .null:
                // The list is untouched where this comes from. A copy here keeps its own.
                break
            case .ruleEdition:
                guard Self.isUsable(edition: entry.value) else { continue }
                edition = entry.value
            default:
                continue
            }
            applied.insert(key)
        }
        let ids = Self.arrange(
            Set(fields.keys), along: order, standard: Self.standard(list).rules.map(\.id), replaced: replaced, stamps: stamps
        )
        let merged = ids.compactMap { id in fields[id].map { Rule(id: id, value: $0) } }
        return (SyncRules(list, rules: merged, edition: edition), applied)
    }

    /// The rules `standing` in the order `order` gives them. One it doesn't
    /// name comes from a device that hadn't heard of this order:
    /// - a `standard` rule, brought back by a reset, goes after the standard
    ///   rule before it;
    /// - a changed rule goes right after the rule it replaced or that one's
    ///   other version, the latest first, and a rule that was replaced, but
    ///   kept by another device's change, right after its replacement;
    /// - a rule that replaced none goes to the end, the latest last.
    private static func arrange(
        _ standing: Set<String>, along order: [String], standard: [String],
        replaced: [String: String], stamps: [String: SyncStamp]
    ) -> [String] {
        // Each rule named, and the one it replaced, with the place to follow.
        var places: [String: String] = [:]
        for id in order {
            for name in [id, replaced[id]].compactMap({ $0 }) where places[name] == nil { places[name] = id }
        }
        let earliest = SyncStamp(wall: 0, counter: 0, device: "")
        let latestFirst = standing.subtracting(order).subtracting(standard)
            .sorted { (stamps[$0] ?? earliest, $0) > (stamps[$1] ?? earliest, $1) }
        // What follows each rule of the order, and, under nil, what comes before them all.
        var following: [String?: [String]] = [:], last: [String] = []
        for id in latestFirst {
            let place = places[id] ?? replaced[id].flatMap { places[$0] }
            if let place { following[place, default: []].append(id) } else { last.append(id) }
        }
        let named = Set(order)
        var place: String?
        for id in standard {
            if named.contains(id) { place = id } else if standing.contains(id) { following[place, default: []].append(id) }
        }
        return (following[nil] ?? []) + order.flatMap { id in (standing.contains(id) ? [id] : []) + (following[id] ?? []) }
            + last.reversed()
    }

    /// Whether `value` is a version and a date that the cleanup rules' file can hold.
    private static func isUsable(edition value: JSONValue) -> Bool {
        guard case .integer(let version)? = value["version"], let version = Int(exactly: version),
              let date = value["date"]?.stringValue else { return false }
        return TranscriptCleanupRuleSet(version: version, date: date, rules: []).validationFailure() == nil
    }

    /// The rules of `list` that stand in more than one version in the merged
    /// state `winners`, because devices changed the same rule apart: the IDs
    /// of each rule's versions, sorted.
    ///
    /// The rule they replaced is a version too where it still stands: one
    /// device renamed it or turned it on or off, which keeps its ID, after
    /// another had changed what it does. A device that made both itself, as by
    /// adding the earlier rule again, changed nothing apart.
    static func versions(of list: SyncRuleList, in winners: [SyncKey: SyncEntry]) -> [[String]] {
        var versions: [String: [SyncEntry]] = [:]
        for (key, entry) in winners {
            guard case .rule(list, _) = key, let old = entry.value["replaces"]?.stringValue else { continue }
            versions[old, default: []].append(entry)
        }
        for (old, changed) in versions {
            guard let kept = winners[.rule(list, id: old)], kept.value != .null,
                  changed.contains(where: { $0.stamp.device != kept.stamp.device }) else { continue }
            versions[old]?.append(kept)
        }
        return versions.values.filter { $0.count > 1 }.map { entries in
            entries.compactMap { if case .rule(_, let id) = $0.key { id } else { nil } }.sorted()
        }.sorted { $0[0] < $1[0] }
    }

    /// The names of the text rules among `rules` that stand there in several of `versions`.
    static func namesOfVersions(_ versions: [[String]], among rules: [SubstitutionRule]) -> [String] {
        namesOfVersions(versions, among: rules, id: id(of:), name: \.displayName)
    }

    /// The patterns of the cleanup rules among `rules` that stand there in several of `versions`.
    static func namesOfVersions(_ versions: [[String]], among rules: [TranscriptCleanupRule]) -> [String] {
        namesOfVersions(versions, among: rules, id: id(of:), name: \.pattern)
    }

    /// The name of each rule that stands among `rules` in several of
    /// `versions`: that of its first version there, which applies first. A rule
    /// of which one version is left, since the others were just deleted, is
    /// none of them.
    private static func namesOfVersions<Rule>(
        _ versions: [[String]], among rules: [Rule], id: (Rule) -> String, name: (Rule) -> String
    ) -> [String] {
        // Most lists have none, and a long list's IDs take a moment to make.
        guard !versions.isEmpty else { return [] }
        // Where each rule stands first: the same rule twice is no second version.
        let places = Dictionary(rules.indices.map { (id(rules[$0]), $0) }, uniquingKeysWith: { first, _ in first })
        return versions.compactMap { version in
            let standing = version.compactMap { places[$0] }
            return standing.count > 1 ? standing.min().map { name(rules[$0]) } : nil
        }
    }
}

/// The two lists as this device holds them, for one sync: as their files do,
/// so that the main thread, which gives them, reads nothing out of them.
struct SyncRuleFiles: Equatable, Sendable {
    /// The text rules; nil while the ones in use aren't the user's, as their
    /// file waits in the cloud or the library isn't available.
    var text: [SubstitutionRule]?
    /// Whether standard rules stand in for a text rules file that isn't there
    /// or can't be used. What it held isn't known here, so no rule missing
    /// from the list counts as deleted.
    var textStandsIn = false
    /// The user's copy of the cleanup rules, no bytes for no copy; nil while
    /// it can't be read, or is open in TextMouth's own editor.
    var cleanup: Data?

    /// The lists that can be read now. A copy of the cleanup rules that can't
    /// be used, as in the middle of an edit, is left out: nothing is sent for
    /// it, and nothing written over it.
    var lists: [SyncRules] {
        [text.map(SyncRules.init(text:)), cleanup.flatMap(SyncRules.init(cleanup:))].compactMap { $0 }
    }
}

/// What applying a merge does to the lists of rules, for the host to carry out.
struct SyncRuleApplication: Equatable, Sendable {
    /// The lists the merge was made from: one that was changed since keeps its
    /// change, and its keys are offered again.
    var start = SyncRuleFiles()
    /// The lists that the merge changes, as it leaves them.
    var changed: [SyncRules] = []
}

extension SyncKey {
    /// The list of rules a key is about (FR117), or nil.
    var ruleList: SyncRuleList? {
        switch self {
        case .rule(let list, _), .ruleOrder(let list), .ruleEdition(let list): return list
        default: return nil
        }
    }
}
